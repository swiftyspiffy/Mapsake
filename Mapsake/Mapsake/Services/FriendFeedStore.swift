//
//  FriendFeedStore.swift
//  Mapsake
//
//  The Friends tab's activity feed: a local log of places friends have newly added to their maps.
//  Friends are snapshot-based (each publishes one `SharedMap`), so there's no event stream from the
//  server. Instead `FriendUpdateService`, which already diffs each refreshed snapshot against the
//  cached one to find new places (for notifications), records those diffs here. Local-only JSON in
//  Application Support (no CloudKit record type, so no schema deploy); per-device, and built going
//  forward from the moment the feature ships (no historical backfill — we only hold current snapshots).
//

import Foundation
import OSLog

/// One feed entry: either a place a friend newly added, or an achievement they newly unlocked. Carries
/// everything the row needs so it renders without re-resolving. `detectedAt` is when WE fetched it
/// (snapshots carry no per-event add time), so events from one refresh of one friend share a timestamp
/// and group into a single burst. All variable fields are optional, so the JSON log decodes across
/// shape changes (a failed decode just resets the local feed).
struct FriendActivity: Codable, Identifiable, Hashable {
    var id = UUID()
    var friendShareCode: String
    var friendName: String
    var colorHue: Double
    var detectedAt: Date
    // A place add:
    var placeName: String? = nil
    var countryISO2: String? = nil
    var kind: String? = nil          // PlaceKind raw
    var status: String? = nil        // TravelStatus raw
    var visitStart: Date? = nil
    var visitEnd: Date? = nil
    // An achievement unlock:
    var achievementTitle: String? = nil
    var achievementIcon: String? = nil

    var isAchievement: Bool { achievementTitle != nil }

    /// Keep the local feed payload locale-independent, then translate geographic reference names
    /// only when a row is presented. Changing the app language must not rewrite feed history.
    var localizedPlaceName: String? {
        guard let placeName else { return nil }
        guard let kind, let placeKind = PlaceKind(rawValue: kind) else { return placeName }
        return PlaceNameLocalization.name(
            placeName, kind: placeKind, countryISO2: countryISO2, locale: .current)
    }
}

extension Notification.Name {
    /// Posted after the feed gains events, so an open Friends tab can reload live.
    static let friendFeedDidUpdate = Notification.Name("friendFeedDidUpdate")
}

enum FriendFeedStore {
    /// Cap so the log can't grow without bound; we keep the most recent.
    private static let maxEntries = 600
    private static let seenIDsKey = "friends.feed.seenEventIDs"
    private static let seenTrackingInitializedKey = "friends.feed.seenTrackingInitialized"

    private static var fileURL: URL? {
        guard let dir = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true) else { return nil }
        return dir.appendingPathComponent("friend-feed.json")
    }

    static func load() -> [FriendActivity] {
        Log.measure("feed.load") {
            guard let url = fileURL, let data = try? Data(contentsOf: url),
                  let items = try? JSONDecoder().decode([FriendActivity].self, from: data) else { return [] }
            return items
        }
    }

    private static func save(_ items: [FriendActivity]) {
        guard let url = fileURL, let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Append newly-detected events (keeping the most recent `maxEntries`) and notify any open feed.
    static func record(_ events: [FriendActivity]) {
        guard !events.isEmpty else { return }
        Log.measure("feed.record") {
            var all = load()
            all.append(contentsOf: events)
            if all.count > maxEntries {
                all = Array(all.sorted { $0.detectedAt > $1.detectedAt }.prefix(maxEntries))
            }
            save(all)
            PerfStore.shared.updateDataCounts(["feedEvents": all.count])
            Log.sync.info("Friend feed: +\(events.count, privacy: .public) event(s), \(all.count, privacy: .public) total")
        }
        NotificationCenter.default.post(name: .friendFeedDidUpdate, object: nil)
    }

    /// Most recent events first.
    static func recent() -> [FriendActivity] {
        load().sorted(by: stableNewestFirst)
    }

    /// A read-only history for one friend, newest first. This deliberately projects the existing
    /// local activity log instead of writing a second timeline or touching the friend's snapshot.
    nonisolated static func timeline(
        for shareCode: String, in activities: [FriendActivity]
    ) -> [FriendActivity] {
        Log.measure("friends.timelineProjection") {
            activities
                .filter { $0.friendShareCode == shareCode }
                .sorted(by: stableNewestFirst)
        }
    }

    static func timeline(for shareCode: String) -> [FriendActivity] {
        timeline(for: shareCode, in: load())
    }

    /// Badge only newly detected places, never achievements. The first launch after this feature is
    /// installed treats the existing feed as a baseline so an update cannot manufacture old unread
    /// activity. This metadata is independent of each friend's notification preference.
    static func unreadPlaceCount() -> Int {
        let items = recent()
        guard UserDefaults.standard.bool(forKey: seenTrackingInitializedKey) else {
            persistSeen(items.map(\.id))
            UserDefaults.standard.set(true, forKey: seenTrackingInitializedKey)
            return 0
        }
        let seen = Set(UserDefaults.standard.stringArray(forKey: seenIDsKey) ?? [])
        return items.lazy.filter { !$0.isAchievement && !seen.contains($0.id.uuidString) }.count
    }

    static func markAllSeen() {
        persistSeen(load().map(\.id))
        UserDefaults.standard.set(true, forKey: seenTrackingInitializedKey)
    }

    /// Drop a removed friend's events (called when you delete a friend) so the feed stays tidy.
    static func removeFriend(shareCode: String) {
        let kept = load().filter { $0.friendShareCode != shareCode }
        save(kept)
        NotificationCenter.default.post(name: .friendFeedDidUpdate, object: nil)
    }

    static func reset() {
        guard let url = fileURL else { return }
        try? FileManager.default.removeItem(at: url)
        UserDefaults.standard.removeObject(forKey: seenIDsKey)
        UserDefaults.standard.removeObject(forKey: seenTrackingInitializedKey)
        Log.sync.info("Friend feed reset")
    }

    nonisolated private static func stableNewestFirst(_ lhs: FriendActivity, _ rhs: FriendActivity) -> Bool {
        if lhs.detectedAt != rhs.detectedAt { return lhs.detectedAt > rhs.detectedAt }
        if lhs.friendShareCode != rhs.friendShareCode { return lhs.friendShareCode < rhs.friendShareCode }
        if lhs.isAchievement != rhs.isAchievement { return !lhs.isAchievement }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func persistSeen<S: Sequence>(_ ids: S) where S.Element == UUID {
        // Keep only IDs still present in the bounded feed, so this preference stays bounded too.
        UserDefaults.standard.set(ids.map(\.uuidString), forKey: seenIDsKey)
    }
}
