//
//  Friend.swift
//  Mapsake
//
//  A person you compare maps with over your own iCloud (CloudKit private sharing).
//  A friend row is either OUTGOING (someone you publish a filtered copy of your map
//  to, with per-lens toggles) or INCOMING (someone whose shared map you accepted, whose
//  snapshot you cache for offline viewing). All fields are additive + optional/defaulted
//  so the record stays CloudKit-mirror-safe.
//

import Foundation
import SwiftUI
import SwiftData
import OSLog

@Model
final class Friend {
    var id: UUID = UUID()
    var displayName: String = ""
    var addedAt: Date = Date.now
    /// Stable hue (0...1) for the friend's circular avatar, derived once at creation.
    var colorHue: Double = 0.5

    // MARK: Outgoing — a friend you share your (filtered) map with.
    var isOutgoing: Bool = false
    /// Which of your lenses this friend can see. Re-publishing applies these.
    var shareVisited: Bool = true
    var shareLived: Bool = true
    var shareNext: Bool = true
    /// The CKShare invite URL backing this friend (nil until first published).
    var cloudShareURL: String?
    /// The custom CloudKit zone + record backing this friend's shared snapshot.
    var shareZoneName: String?
    var shareRecordName: String?

    // MARK: Incoming — a friend whose shared map you accepted.
    var isIncoming: Bool = false
    /// Cached `SharedProfile` JSON for offline viewing of the friend's map.
    var cachedStatsJSON: String?

    /// The friend's public share code (the recordName of their `SharedMap` record). Used to
    /// re-fetch their latest snapshot from the CloudKit public database on refresh. This replaces
    /// the old `cloudShareURL` CKShare path. Additive + optional, so safe across migrations.
    var shareCode: String?

    // MARK: Incoming — per-friend update notifications (additive, default off / opt-in).
    var notifyVisited: Bool = false
    var notifyLived: Bool = false
    var notifyNext: Bool = false
    /// At most one update notification per friend per this many hours.
    var notifyCooldownHours: Int = 12
    var lastNotifiedAt: Date?

    init(id: UUID = UUID(), displayName: String, colorHue: Double = 0.5,
         isOutgoing: Bool = false, shareVisited: Bool = true, shareLived: Bool = true, shareNext: Bool = true,
         cloudShareURL: String? = nil, shareZoneName: String? = nil, shareRecordName: String? = nil,
         isIncoming: Bool = false, cachedStatsJSON: String? = nil, shareCode: String? = nil, addedAt: Date = .now) {
        self.id = id
        self.displayName = displayName
        self.colorHue = colorHue
        self.isOutgoing = isOutgoing
        self.shareVisited = shareVisited
        self.shareLived = shareLived
        self.shareNext = shareNext
        self.cloudShareURL = cloudShareURL
        self.shareZoneName = shareZoneName
        self.shareRecordName = shareRecordName
        self.isIncoming = isIncoming
        self.cachedStatsJSON = cachedStatsJSON
        self.shareCode = shareCode
        self.addedAt = addedAt
    }

    /// The lenses this friend may see, as a set (outgoing).
    var sharedStatuses: Set<TravelStatus> {
        var s = Set<TravelStatus>()
        if shareVisited { s.insert(.visited) }
        if shareLived { s.insert(.lived) }
        if shareNext { s.insert(.next) }
        return s
    }

    /// Whether this friend's updates should notify, for a given lens.
    func notifies(_ status: TravelStatus) -> Bool {
        switch status {
        case .visited: notifyVisited
        case .lived: notifyLived
        case .next: notifyNext
        }
    }
    var anyNotify: Bool { notifyVisited || notifyLived || notifyNext }

    /// The decoded snapshot of an incoming friend's map, if cached.
    var sharedProfile: SharedProfile? { SharedProfile.decode(json: cachedStatsJSON) }

    /// Collapse duplicate friend rows (same `shareCode`, or same name for legacy code-less rows).
    /// Public CloudKit records can't enforce uniqueness, and opening a friend's link can race the
    /// mutual-request poll so each inserts the same person. Keeps the earliest row (merging the richer
    /// cached snapshot + notify prefs into it) and deletes the rest. Returns the number removed.
    @MainActor
    @discardableResult
    static func dedupe(in context: ModelContext) -> Int {
        let all = (try? context.fetch(FetchDescriptor<Friend>())) ?? []
        var keep: [String: Friend] = [:]
        var remove: [Friend] = []
        for f in all.sorted(by: { $0.addedAt < $1.addedAt }) {   // earliest wins (stable identity)
            let key = f.shareCode.map { "c:\($0)" } ?? "n:\(f.displayName.lowercased())"
            if let canonical = keep[key] {
                if canonical.cachedStatsJSON == nil { canonical.cachedStatsJSON = f.cachedStatsJSON }
                if canonical.shareCode == nil { canonical.shareCode = f.shareCode }
                canonical.notifyVisited = canonical.notifyVisited || f.notifyVisited
                canonical.notifyLived = canonical.notifyLived || f.notifyLived
                canonical.notifyNext = canonical.notifyNext || f.notifyNext
                remove.append(f)
            } else {
                keep[key] = f
            }
        }
        for f in remove { context.delete(f) }
        if !remove.isEmpty {
            try? context.save()
            Log.sync.info("Deduped \(remove.count, privacy: .public) duplicate friend row(s)")
        }
        return remove.count
    }
}

/// Device-local evidence, separate from the publisher's snapshot and travel dates.
struct FriendCheckReceipt: Codable, Equatable {
    var checkedAt: Date?
    var publishedAt: Date?
    var failedAt: Date?
    static func key(_ id: UUID) -> String { "friends.check." + id.uuidString }
    static func read(_ id: UUID, defaults: UserDefaults = .standard) -> Self {
        defaults.data(forKey: key(id)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }
    static func record(_ id: UUID, publishedAt: Date?, success: Bool, now: Date = .now,
                       defaults: UserDefaults = .standard) {
        var value = read(id, defaults: defaults)
        if success { value.checkedAt = now; value.publishedAt = publishedAt }
        else { value.failedAt = now }
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key(id)) }
    }
    static func reset(defaults: UserDefaults = .standard) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("friends.check.") {
            defaults.removeObject(forKey: key)
        }
    }
}

struct FriendSnapshotFreshnessView: View {
    let publishedAt: Date
    @AppStorage private var receiptData: Data
    init(id: UUID, publishedAt: Date) {
        self.publishedAt = publishedAt
        _receiptData = AppStorage(wrappedValue: Data(), FriendCheckReceipt.key(id))
    }
    private var receipt: FriendCheckReceipt {
        (try? JSONDecoder().decode(FriendCheckReceipt.self, from: receiptData)) ?? FriendCheckReceipt()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Saved map", systemImage: "internaldrive")
            Text("Map published \(publishedAt.formatted(date: .abbreviated, time: .shortened))")
            if let checked = receipt.checkedAt {
                Text("Last checked \(checked.formatted(date: .abbreviated, time: .shortened))")
            } else { Text("Not checked on this device") }
            if let failed = receipt.failedAt, failed > (receipt.checkedAt ?? .distantPast) {
                Text("The latest check failed. Showing the saved map.")
            }
        }.font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }
}
