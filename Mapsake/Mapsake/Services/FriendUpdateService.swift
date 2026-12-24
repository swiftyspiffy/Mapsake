//
//  FriendUpdateService.swift
//  Mapsake
//
//  Keeps Friends current over the CloudKit PUBLIC database (on app-foreground and during
//  background sync). Two jobs:
//   1. Refresh each cached friend by re-fetching their `SharedMap[shareCode]`, diff it against
//      the cached copy to find newly-added locations per lens, and post at most one notification
//      per friend per their cooldown (default 12h), for the lenses they've opted into.
//   2. Complete the MUTUAL link: query `FriendRequest where targetCode == myShareCode`, and for
//      each request not already handled, fetch the requester's `SharedMap[fromCode]` and cache
//      them as a friend. Handled request recordNames are remembered in UserDefaults, because we
//      can't delete another user's public record.
//
//  Friend notifications default off (opt-in per friend).
//

import Foundation
import SwiftData
import OSLog

nonisolated enum FriendRefreshCadencePolicy {
    static let automaticMinimumInterval: TimeInterval = 15 * 60

    static func shouldRefresh(
        reason: String,
        lastAutomaticAttempt: Date?,
        now: Date = .now
    ) -> Bool {
        if reason == "pull" || reason == "manual" { return true }
        guard let lastAutomaticAttempt else { return true }
        return now.timeIntervalSince(lastAutomaticAttempt) >= automaticMinimumInterval
    }
}

nonisolated enum FriendRefreshBatchPolicy {
    static let maximumConcurrentRequests = 3

    static func batches<Element>(_ values: [Element]) -> [[Element]] {
        guard !values.isEmpty else { return [] }
        return stride(from: 0, to: values.count, by: maximumConcurrentRequests).map {
            Array(values[$0..<min(values.count, $0 + maximumConcurrentRequests)])
        }
    }
}

private struct FriendRefreshJob: Sendable {
    let friendID: UUID
    let code: String
}

private struct FriendRefreshResult: Sendable {
    let friendID: UUID
    let snapshot: SharedProfile
}

@MainActor
final class FriendUpdateService {
    static let shared = FriendUpdateService()

    private var container: ModelContainer?
    private var running = false
    private var lastAutomaticAttempt: Date?

    /// Persisted set of FriendRequest recordNames we've already turned into friends, so we don't
    /// re-add (or re-notify) on every poll. We can't delete the public records, hence a local set.
    private let handledKey = "friends.handledRequests"

    func configure(container: ModelContainer) { self.container = container }

    /// Refresh every cached friend, then poll for new mutual friends.
    func refreshAll(reason: String, now: Date = .now) async {
        guard !running, let container else { return }
        guard FriendRefreshCadencePolicy.shouldRefresh(
            reason: reason, lastAutomaticAttempt: lastAutomaticAttempt, now: now
        ) else {
            Log.sync.debug(
                "Friend refresh skipped because the automatic cache is still fresh (\(reason, privacy: .public))")
            return
        }
        if reason != "pull" && reason != "manual" { lastAutomaticAttempt = now }
        running = true
        defer { running = false }
        let context = ModelContext(container)

        await Log.measure("friends.refreshAll") {
            await restoreFromRosterIfNeeded(context: context)
            await refreshCachedFriends(context: context, reason: reason)
            await pollIncomingRequests(context: context)
        }
        // Back up the current roster to the synced Keychain so the list can be rebuilt if the CloudKit
        // private-DB copy is ever lost (and so it never resurrects a friend the user removed).
        let incoming = ((try? context.fetch(FetchDescriptor<Friend>())) ?? []).filter(\.isIncoming)
        FriendRoster.save(incoming)
        PerfStore.shared.updateDataCounts(["friends": incoming.count])
    }

    // MARK: Worst-case restore from the synced-Keychain roster

    /// If there are NO local incoming friends but the synced-Keychain roster isn't empty, the private-DB
    /// copy was lost (a reinstall before CloudKit re-synced, or a dropped store). Rebuild each `Friend`
    /// by re-fetching its `SharedMap` by code; if a fetch fails (offline / their map gone) still create a
    /// tappable row that self-heals on open. Duplicates from a concurrent CloudKit re-sync are collapsed
    /// by `Friend.dedupe`. No-op when there's already a list, or the roster is empty (genuinely no friends).
    private func restoreFromRosterIfNeeded(context: ModelContext) async {
        let existing = ((try? context.fetch(FetchDescriptor<Friend>())) ?? []).filter(\.isIncoming)
        guard existing.isEmpty else { return }
        let roster = FriendRoster.load()
        guard !roster.isEmpty else { return }
        Log.sync.info("Rebuilding \(roster.count) friend(s) from the iCloud Keychain roster")
        for entry in roster {
            let snap = try? await FriendShareService.shared.fetchSharedMap(code: entry.code)
            let json: String? = snap.flatMap { String(data: $0.encoded(), encoding: .utf8) }
            let name = snap?.displayName ?? entry.name
            let friend = Friend(displayName: name, colorHue: entry.hue,
                                isIncoming: true, cachedStatsJSON: json, shareCode: entry.code)
            context.insert(friend)
        }
        context.saveLogging()
        Friend.dedupe(in: context)
    }

    // MARK: Refresh existing friends

    private func refreshCachedFriends(context: ModelContext, reason: String) async {
        let friends = ((try? context.fetch(FetchDescriptor<Friend>())) ?? [])
            .filter { $0.isIncoming && $0.shareCode != nil }
        guard !friends.isEmpty else { return }
        Log.sync.info("Refreshing \(friends.count) friend(s) (\(reason, privacy: .public))")

        // CloudKit requests are independent, but SwiftData records are not Sendable. Fetch bounded
        // value snapshots concurrently, then apply every comparison and mutation below on the main
        // actor in the original friend order. Ten friends therefore need four network waves rather
        // than ten serial round trips without introducing concurrent model writes.
        let jobs = friends.compactMap { friend in
            friend.shareCode.map { FriendRefreshJob(friendID: friend.id, code: $0) }
        }
        var snapshotsByFriendID: [UUID: SharedProfile] = [:]
        for batch in FriendRefreshBatchPolicy.batches(jobs) {
            let fetched = await withTaskGroup(of: FriendRefreshResult?.self) { group in
                for job in batch {
                    group.addTask {
                        guard let snapshot = try? await FriendShareService.shared.fetchSharedMap(
                            code: job.code
                        ) else { return nil }
                        return FriendRefreshResult(friendID: job.friendID, snapshot: snapshot)
                    }
                }
                var values: [FriendRefreshResult] = []
                for await result in group {
                    if let result { values.append(result) }
                }
                return values
            }
            for value in fetched { snapshotsByFriendID[value.friendID] = value.snapshot }
        }

        // Feed events accumulate across the loop and write ONCE: FriendFeedStore.record does a
        // whole-file read+decode+encode+write per call, and this used to call it up to twice per
        // friend on every foreground refresh.
        var pendingEvents: [FriendActivity] = []
        let previousValues = Dictionary(friends.map {
            ($0.id, ($0.cachedStatsJSON, $0.displayName, $0.lastNotifiedAt))
        }, uniquingKeysWith: { first, _ in first })
        for friend in friends {
            guard let fresh = snapshotsByFriendID[friend.id] else {
                FriendCheckReceipt.record(friend.id, publishedAt: nil, success: false)
                continue
            }
            let old = friend.sharedProfile
            // Only rewrite the cached snapshot when its CONTENT changed: re-encoding and saving an
            // identical multi-hundred-KB JSON per friend per foreground dirtied the store (and
            // CloudKit) for nothing. The volatile exportedAt field is ignored by comparing fields.
            let changed = old == nil
                || old!.marks != fresh.marks
                || old!.displayName != fresh.displayName
                || old!.achievementUnlocks != fresh.achievementUnlocks
                || old!.avatar != fresh.avatar
                || old!.lenses != fresh.lenses
                || old!.homeLatitude != fresh.homeLatitude
                || old!.homeLongitude != fresh.homeLongitude
                || old!.homeName != fresh.homeName
            if changed {
                friend.cachedStatsJSON = String(data: fresh.encoded(), encoding: .utf8)
                friend.displayName = fresh.displayName
            }

            // Only diff when we had a previous snapshot (the first cache becomes the baseline, so we
            // don't flood the feed/notifications with a friend's whole existing map).
            guard let old, let code = friend.shareCode else { continue }
            let now = Date()   // one timestamp per refresh so a friend's changes group into a burst

            // 1) New places -> feed events for EVERY friend (not gated by notification opt-in).
            let oldKeys = Set(old.marks.map { key($0) })
            let newMarks = fresh.marks.filter { !oldKeys.contains(key($0)) }
            if !newMarks.isEmpty {
                pendingEvents.append(contentsOf: newMarks.map { m in
                    FriendActivity(friendShareCode: code, friendName: fresh.displayName, colorHue: friend.colorHue,
                                   detectedAt: now, placeName: m.name,
                                   countryISO2: m.countryISO2 ?? (m.kind == PlaceKind.country.rawValue ? m.gazetteerID : nil),
                                   kind: m.kind, status: m.status, visitStart: m.startDate, visitEnd: m.endDate)
                })
            }

            // 2) Newly unlocked achievements -> feed events (the snapshot carries unlock dates, so this
            // is a plain key diff; resolve the title/icon from the friend's computed achievement list).
            if let oldUnlocks = old.achievementUnlocks {
                let newIDs = Set((fresh.achievementUnlocks ?? [:]).keys).subtracting(oldUnlocks.keys)
                if !newIDs.isEmpty {
                    let byID = Dictionary(Achievements.all(friend: FriendData(profile: fresh), achievementAppState())
                        .map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                    pendingEvents.append(contentsOf: newIDs.compactMap { id -> FriendActivity? in
                        guard let a = byID[id] else { return nil }
                        return FriendActivity(friendShareCode: code, friendName: fresh.displayName, colorHue: friend.colorHue,
                                              detectedAt: now, achievementTitle: a.title, achievementIcon: a.icon)
                    })
                }
            }

            // Notifications are still opt-in per friend + per lens, with the cooldown.
            if friend.anyNotify, !newMarks.isEmpty {
                let notifiable = newMarks.filter { TravelStatus(rawValue: $0.status).map { friend.notifies($0) } ?? false }.count
                if notifiable > 0, cooldownElapsed(friend) {
                    friend.lastNotifiedAt = .now
                    NotificationService.post(
                        title: String(localized: "\(friend.displayName)'s map grew"),
                        body: String(localized: "\(friend.displayName) added \(notifiable) new places."))
                }
            }
        }
        let saved = context.saveLogging()
        for friend in friends {
            if !saved, let previous = previousValues[friend.id] {
                friend.cachedStatsJSON = previous.0; friend.displayName = previous.1; friend.lastNotifiedAt = previous.2
            }
            if let fresh = snapshotsByFriendID[friend.id] {
                FriendCheckReceipt.record(friend.id, publishedAt: fresh.exportedAt, success: saved)
            }
        }
        if saved { FriendFeedStore.record(pendingEvents) }
    }

    // MARK: Mutual completion (incoming requests)

    private func pollIncomingRequests(context: ModelContext) async {
        // My own share code (the target of any request). No code yet means I've never shared, so
        // nobody can have requested me.
        let profiles = (try? context.fetch(FetchDescriptor<Profile>())) ?? []
        guard let myCode = Profile.preferred(
            in: profiles,
            recoveredShareCode: FriendSharing.recoveredShareCode
        )?.shareCode else { return }

        let requests = await FriendShareService.shared.incomingRequests(forMyCode: myCode)
        guard !requests.isEmpty else { return }

        var handled = Set(UserDefaults.standard.stringArray(forKey: handledKey) ?? [])
        // Public FriendRequest records belong to their creators, so this app cannot delete them.
        // A synced removal tombstone prevents an old request from recreating a deliberately removed
        // friend here or on another one of the user's devices.
        let removedCodes = FriendRemovalRegistry.removedCodes()
        let removedRequests = requests.filter {
            !FriendRemovalRegistry.allowsIncoming($0.fromCode, removedCodes: removedCodes)
        }
        handled.formUnion(removedRequests.map(\.recordName))
        let fresh = requests.filter {
            !handled.contains($0.recordName)
                && FriendRemovalRegistry.allowsIncoming($0.fromCode, removedCodes: removedCodes)
        }
        if !removedRequests.isEmpty {
            UserDefaults.standard.set(Array(handled), forKey: handledKey)
            Log.sync.info("Ignored \(removedRequests.count, privacy: .public) request(s) from removed friends")
        }
        guard !fresh.isEmpty else { return }
        Log.sync.info("Processing \(fresh.count) new friend request(s)")

        let existing = (try? context.fetch(FetchDescriptor<Friend>())) ?? []
        for req in fresh {
            // Don't re-add if we already have this friend cached by code.
            if !existing.contains(where: { $0.isIncoming && $0.shareCode == req.fromCode }) {
                // Try to fetch their snapshot, but add the friend row REGARDLESS: FriendDetailView
                // lazily fetches by shareCode on open, so a momentarily-unfetchable map still leaves a
                // tappable friend that self-heals, instead of the inviter seeing a blank/missing
                // reciprocal profile. The name falls back to the one carried in the request.
                let snapshot = try? await FriendShareService.shared.fetchSharedMap(code: req.fromCode)
                let json: String? = snapshot.flatMap { String(data: $0.encoded(), encoding: .utf8) }
                let name = snapshot?.displayName ?? req.fromName
                let hue = Double(abs(req.fromCode.hashValue) % 1000) / 1000.0
                let friend = Friend(displayName: name, colorHue: hue,
                                    isIncoming: true, cachedStatsJSON: json, shareCode: req.fromCode)
                context.insert(friend)
                Log.sync.info("Mutual friend added from request: \(name, privacy: .public) (map cached: \(snapshot != nil))")
                // Tell me my invite was accepted (I am not in the app when this happens; the
                // acceptor already saw an in-app confirmation, so only I need the push).
                NotificationService.post(
                    title: String(localized: "\(name) accepted your invite"),
                    body: String(localized: "You are now friends. Open the app to see their map."))
            }
            // Invites are time-limited (not single-use), so they're NOT deleted on accept; they expire
            // on their own. Mark handled so we don't re-process this request on every poll.
            handled.insert(req.recordName)
        }
        UserDefaults.standard.set(Array(handled), forKey: handledKey)
        context.saveLogging()
        // This service uses its own ModelContext, so an add here can race the link-open path in
        // RootView and double-insert the same person. Collapse any duplicates by share code.
        Friend.dedupe(in: context)
    }

    private func key(_ m: SharedMark) -> String { "\(m.kind):\(m.gazetteerID ?? ""):\(m.status)" }

    /// A throwaway AppState (reads the user's persisted settings from UserDefaults) used only to build
    /// the achievement catalog so we can resolve a newly-unlocked id to its title/icon. The count mode
    /// doesn't affect a title, so a fresh instance is fine.
    private func achievementAppState() -> AppState { AppState() }

    private func cooldownElapsed(_ f: Friend) -> Bool {
        guard let last = f.lastNotifiedAt else { return true }
        return Date().timeIntervalSince(last) >= Double(max(1, f.notifyCooldownHours)) * 3600
    }
}
