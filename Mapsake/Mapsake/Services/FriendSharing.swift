//
//  FriendSharing.swift
//  Mapsake
//
//  The main-actor glue between the SwiftData side (Profile.shareCode, building a snapshot from
//  the live marks) and the CloudKit public-DB service (FriendShareService). Centralizes the two
//  things several call sites need: (1) get-or-create the user's stable share code (persisted on
//  the synced Profile), and (2) build + publish the user's current snapshot under that code.
//
//  Kept iOS-only (CloudKit) and small, so FriendShareView, the universal-link accept flow in
//  RootView, and Manage Friends all share one definition of "publish my map".
//

import Foundation
import SwiftData
import OSLog

@MainActor
enum FriendSharing {
    /// All three lenses. Friends now share the whole map (a single universal link), so there is
    /// no per-friend lens filtering: the old per-friend toggles are retired with CKShare.
    static let allLenses: Set<TravelStatus> = Set(TravelStatus.allCases)

    /// Get the user's stable share code, generating + persisting one on the Profile if absent.
    /// The code lives on the synced Profile, so it's the same across the user's devices and the
    /// invite link never changes.
    /// Synced-Keychain recovery copy of the share code, so a dropped Profile field doesn't orphan the
    /// user's SharedMap (and break friends' links to their old code) by minting a brand-new code.
    private static let shareCodeKC = "friends.shareCode"

    static var recoveredShareCode: String? { Keychain.get(shareCodeKC, synced: true) }

    static func clearRecoveryIdentity() {
        Keychain.set(nil, for: shareCodeKC, synced: true)
    }

    static func ensureShareCode(profile: Profile?, context: ModelContext) -> String? {
        guard let profile else {
            Log.sync.error("ensureShareCode: no profile")
            return nil
        }
        if let existing = profile.shareCode, !existing.isEmpty {
            Keychain.set(existing, for: shareCodeKC, synced: true)   // keep the recovery copy current
            return existing
        }
        // Restore a previously-issued code from the iCloud Keychain before minting a NEW one.
        if let restored = Keychain.get(shareCodeKC, synced: true), !restored.isEmpty {
            profile.shareCode = restored
            context.saveLogging()
            Log.sync.info("Restored Friends share code from iCloud Keychain")
            return restored
        }
        let code = UUID().uuidString
        profile.shareCode = code
        Keychain.set(code, for: shareCodeKC, synced: true)
        context.saveLogging()
        Log.sync.info("Generated share code for this profile")
        return code
    }

    /// Build the user's current snapshot (all lenses, including their profile photo) and publish it
    /// to the public DB under their share code. Returns the code on success. Throws on a publish
    /// failure so the UI can surface it.
    @discardableResult
    static func publishMyMap(marks: MarkController, profile: Profile?, context: ModelContext) async throws -> String {
        guard let code = ensureShareCode(profile: profile, context: context) else {
            throw FriendShareError.mapNotFound
        }
        let myName = profile?.displayName ?? marks.profile?.displayName ?? String(localized: "Me")
        // Re-downscale the stored avatar (already ≤512px) to ~256px so it travels light in the
        // shared snapshot asset. Falls back to the stored bytes, then to nil (initials).
        let stored = profile?.avatarData ?? marks.profile?.avatarData
        let avatar = stored.flatMap { ProfileEditView.downscaledJPEG($0, maxDimension: 256) ?? $0 }
        let snapshot = SharedProfile.build(from: marks, displayName: myName, avatar: avatar, lenses: allLenses)
        try await FriendShareService.shared.publishMyMap(snapshot, code: code)
        return code
    }

    /// Publish my current map and mint a FRESH invite link for it, valid for `duration`. Each call
    /// creates a new `Invite` token, so every shared link is independent; anyone who opens it before
    /// it expires becomes a mutual friend. Returns the universal link.
    static func createInviteLink(marks: MarkController, profile: Profile?, context: ModelContext,
                                 duration: TimeInterval) async throws -> URL {
        let code = try await publishMyMap(marks: marks, profile: profile, context: context)
        let myName = profile?.displayName ?? marks.profile?.displayName ?? String(localized: "Me")
        let expiresAt = Date().addingTimeInterval(duration)
        let token = try await FriendShareService.shared.createInvite(ownerCode: code, ownerName: myName, expiresAt: expiresAt)
        guard let url = FriendLink.url(for: token) else { throw FriendShareError.linkBuildFailed }
        Log.sync.info("Minted invite link valid for \(Int(duration))s")
        return url
    }
}

/// A compact, synced-Keychain backup of the user's incoming-friend roster (each friend's share code
/// plus a name + hue for an instant placeholder). It's a belt-and-suspenders layer UNDER the friends'
/// primary durability (the CloudKit private-DB `Friend` records) and the public back-link re-add: if
/// both of those are ever lost, the roster still holds enough to re-fetch every friend's `SharedMap`
/// by code and rebuild the list. Kept in step with the live list (saved on refresh / add / remove),
/// so a restore never resurrects a friend the user removed.
enum FriendRoster {
    private static let key = "friends.roster"

    struct Entry: Codable, Sendable { let code: String; let name: String; let hue: Double }

    /// Overwrite the backup with the current incoming friends (deduped by code, stable order).
    @MainActor
    static func save(_ friends: [Friend]) {
        var seen = Set<String>()
        var entries: [Entry] = []
        for f in friends where f.isIncoming {
            guard let c = f.shareCode, !c.isEmpty, !seen.contains(c) else { continue }
            seen.insert(c)
            entries.append(Entry(code: c, name: f.displayName, hue: f.colorHue))
        }
        guard let data = try? JSONEncoder().encode(entries),
              let json = String(data: data, encoding: .utf8) else { return }
        Keychain.set(json, for: key, synced: true)
        Log.sync.debug("Saved friend roster backup (\(entries.count) friend(s))")
    }

    static func load() -> [Entry] {
        guard let json = Keychain.get(key, synced: true), let data = json.data(using: .utf8),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return entries
    }

    static func reset() {
        Keychain.set(nil, for: key, synced: true)
    }
}

/// A synced removal tombstone for public-CloudKit friend codes. SwiftData propagates the deleted
/// Friend row through the user's private iCloud store, while this small iCloud Keychain set stops an
/// old, undeletable public `FriendRequest` from recreating that friend on another device. Opening a
/// fresh invite from the same person explicitly clears their code again.
enum FriendRemovalRegistry {
    private static let key = "friends.removedShareCodes"

    static func contains(_ code: String) -> Bool {
        removedCodes().contains(normalized(code))
    }

    nonisolated static func allowsIncoming(_ code: String, removedCodes: Set<String>) -> Bool {
        !removedCodes.contains(normalized(code))
    }

    nonisolated static func recording(_ code: String, in codes: Set<String>) -> Set<String> {
        var updated = Set(codes.map(normalized).filter { !$0.isEmpty })
        let code = normalized(code)
        if !code.isEmpty { updated.insert(code) }
        return updated
    }

    nonisolated static func allowing(_ code: String, in codes: Set<String>) -> Set<String> {
        var updated = Set(codes.map(normalized).filter { !$0.isEmpty })
        updated.remove(normalized(code))
        return updated
    }

    @discardableResult
    static func record(_ code: String) -> Bool {
        let code = normalized(code)
        guard !code.isEmpty else { return true }
        let codes = recording(code, in: removedCodes())
        let saved = save(codes)
        if saved {
            Log.sync.info("Recorded a synced friend-removal tombstone")
        } else {
            Log.sync.error("Could not save the synced friend-removal tombstone")
        }
        return saved
    }

    @discardableResult
    static func allow(_ code: String) -> Bool {
        let code = normalized(code)
        let existing = removedCodes()
        let codes = allowing(code, in: existing)
        guard codes != existing else { return true }
        let saved = save(codes)
        if saved { Log.sync.info("Cleared a friend-removal tombstone after a new invite") }
        return saved
    }

    static func removedCodes() -> Set<String> {
        decode(Keychain.get(key, synced: true))
    }

    nonisolated static func decode(_ json: String?) -> Set<String> {
        guard let json, let data = json.data(using: .utf8),
              let values = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(values.map(normalized).filter { !$0.isEmpty })
    }

    nonisolated static func encode(_ codes: Set<String>) -> String? {
        let values = Set(codes.map(normalized).filter { !$0.isEmpty }).sorted()
        guard let data = try? JSONEncoder().encode(values) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func reset() {
        Keychain.set(nil, for: key, synced: true)
    }

    private static func save(_ codes: Set<String>) -> Bool {
        guard !codes.isEmpty else { return Keychain.set(nil, for: key, synced: true) }
        guard let json = encode(codes) else { return false }
        return Keychain.set(json, for: key, synced: true)
    }

    nonisolated private static func normalized(_ code: String) -> String {
        code.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The one removal path for every Friends surface. Only matching Friend rows are deleted; travel
/// data, the user's own public map, and every unrelated friend remain untouched.
enum FriendRemovalError: LocalizedError {
    case cannotProtectAcrossDevices

    var errorDescription: String? {
        switch self {
        case .cannotProtectAcrossDevices:
            String(localized: "Mapsake couldn't sync this removal with iCloud. Nothing was removed. Please try again.")
        }
    }
}

@MainActor
enum FriendRemovalService {
    @discardableResult
    static func deleteRecords(for friend: Friend, in context: ModelContext) throws -> [Friend] {
        let code = friend.shareCode
        let all = try context.fetch(FetchDescriptor<Friend>())
        let targets = all.filter { candidate in
            candidate.id == friend.id
                || (code != nil && candidate.isIncoming && candidate.shareCode == code)
        }
        for target in targets { context.delete(target) }
        do {
            try context.save()
        } catch {
            context.rollback()
            Log.sync.error("Friend removal save failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
        Log.sync.info("Deleted \(targets.count, privacy: .public) matching friend record(s)")
        return try context.fetch(FetchDescriptor<Friend>()).filter(\.isIncoming)
    }

    static func remove(_ friend: Friend, in context: ModelContext) throws {
        let code = friend.shareCode
        let name = friend.displayName
        let wasAlreadyRemoved = code.map(FriendRemovalRegistry.contains) ?? false
        if let code, !code.isEmpty, !wasAlreadyRemoved,
           !FriendRemovalRegistry.record(code) {
            // Do not create a deletion that an older public FriendRequest could undo on another
            // device. The local Friend remains intact when the cross-device guard cannot be saved.
            throw FriendRemovalError.cannotProtectAcrossDevices
        }

        let remaining: [Friend]
        do {
            remaining = try deleteRecords(for: friend, in: context)
        } catch {
            // Restore the exact prior tombstone state when the SwiftData transaction fails.
            if let code, !code.isEmpty, !wasAlreadyRemoved,
               !FriendRemovalRegistry.allow(code) {
                Log.sync.error("Could not roll back the friend-removal tombstone")
            }
            throw error
        }
        if let code, !code.isEmpty {
            FriendFeedStore.removeFriend(shareCode: code)
        }
        // The roster is a recovery copy, not a second source of truth. Rewrite it after the durable
        // SwiftData deletion so it cannot restore a person the user deliberately removed.
        FriendRoster.save(remaining)
        Log.sync.info("Removed friend \(name, privacy: .public) from the synced friend list")
    }
}
