//
//  FriendsBench.swift
//  MapsakeBenchTests
//
//  Friends benchmarks: building the SharedProfile snapshot (what publishing your map does on
//  every share/refresh), decoding a friend's snapshot JSON (the per-friend cost on receive),
//  the compare-page set math between two snapshots, and the FriendFeedStore record/load cycle
//  behind the Friends activity feed.
//

import SwiftData
import XCTest
@testable import Mapsake

final class FriendsBench: XCTestCase {

    func test_activityTimelineFiltersNewestFirstWithoutMutatingFeed() throws {
        let base = BenchFixtures.baseDate
        let targetOld = FriendActivity(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000101")),
            friendShareCode: "TARGET", friendName: "Sample", colorHue: 0.4,
            detectedAt: base, placeName: "Berlin", countryISO2: "DE",
            kind: PlaceKind.city.rawValue, status: TravelStatus.visited.rawValue)
        let other = FriendActivity(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000102")),
            friendShareCode: "OTHER", friendName: "Other", colorHue: 0.2,
            detectedAt: base.addingTimeInterval(120), placeName: "Paris", countryISO2: "FR",
            kind: PlaceKind.city.rawValue, status: TravelStatus.lived.rawValue)
        let targetAchievement = FriendActivity(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000103")),
            friendShareCode: "TARGET", friendName: "Sample", colorHue: 0.4,
            detectedAt: base.addingTimeInterval(60), achievementTitle: "Explorer",
            achievementIcon: "star.fill")
        let targetNewest = FriendActivity(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000104")),
            friendShareCode: "TARGET", friendName: "Sample", colorHue: 0.4,
            detectedAt: base.addingTimeInterval(180), placeName: "Bavaria", countryISO2: "DE",
            kind: PlaceKind.region.rawValue, status: TravelStatus.lived.rawValue)
        let feed = [targetOld, other, targetAchievement, targetNewest]
        let before = feed

        let timeline = FriendFeedStore.timeline(for: "TARGET", in: feed)

        XCTAssertEqual(timeline.map(\.id), [targetNewest.id, targetAchievement.id, targetOld.id])
        XCTAssertTrue(timeline.allSatisfy { $0.friendShareCode == "TARGET" })
        XCTAssertEqual(feed, before, "Opening activity history must never rewrite the local feed")
    }

    func test_activityTimelineProjectionStaysBoundedAtFeedCapacity() {
        let tier = BenchFixtures.Tier.medium
        guard BenchTiers.includes(tier) else { return }
        let feed = (0..<600).map { index in
            FriendActivity(
                friendShareCode: index.isMultiple(of: 3) ? "TARGET" : "OTHER",
                friendName: index.isMultiple(of: 3) ? "Target" : "Other",
                colorHue: 0.4,
                detectedAt: BenchFixtures.baseDate.addingTimeInterval(Double(index)),
                placeName: "Place \(index)", countryISO2: "DE",
                kind: PlaceKind.city.rawValue, status: TravelStatus.visited.rawValue)
        }
        let before = feed
        var result: [FriendActivity] = []
        let measurement = Bench.measure(
            "friends.timelineProjection@medium", op: "friends.timelineProjection",
            tier: tier, iterations: 100, batch: 10
        ) {
            result = FriendFeedStore.timeline(for: "TARGET", in: feed)
        }

        XCTAssertEqual(result.count, 200)
        XCTAssertEqual(result.first?.placeName, "Place 597")
        XCTAssertEqual(result.last?.placeName, "Place 0")
        XCTAssertEqual(feed, before, "Timeline projection must remain read-only at the feed cap")
        XCTAssertLessThan(measurement.p95, 5)
    }

    @MainActor
    func test_feedOrderingAndUnreadPlaceBadgeAreStable() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores,
                          "skipped on a real device: this scenario seeds/resets persistent app stores")
        FriendFeedStore.reset()
        defer { FriendFeedStore.reset() }
        let timestamp = BenchFixtures.baseDate
        let baseline = FriendActivity(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000010")),
            friendShareCode: "B", friendName: "Beta", colorHue: 0.2,
            detectedAt: timestamp, placeName: "Baseline", countryISO2: "FR",
            kind: PlaceKind.city.rawValue, status: TravelStatus.visited.rawValue
        )
        FriendFeedStore.record([baseline])
        XCTAssertEqual(FriendFeedStore.unreadPlaceCount(), 0,
                       "existing activity is the upgrade baseline")

        let place = FriendActivity(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000011")),
            friendShareCode: "A", friendName: "Alpha", colorHue: 0.1,
            detectedAt: timestamp, placeName: "New city", countryISO2: "AT",
            kind: PlaceKind.city.rawValue, status: TravelStatus.visited.rawValue
        )
        let achievement = FriendActivity(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000012")),
            friendShareCode: "A", friendName: "Alpha", colorHue: 0.1,
            detectedAt: timestamp, achievementTitle: "Explorer", achievementIcon: "star.fill"
        )
        FriendFeedStore.record([achievement, place])

        XCTAssertEqual(FriendFeedStore.unreadPlaceCount(), 1,
                       "achievements do not inflate the new-place badge")
        XCTAssertEqual(FriendFeedStore.recent().map(\.id), [place.id, achievement.id, baseline.id])
        FriendFeedStore.markAllSeen()
        XCTAssertEqual(FriendFeedStore.unreadPlaceCount(), 0)
    }

    @MainActor
    func test_profileSelectionConvergesAcrossDevices() throws {
        let blank = Profile(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000001")),
            displayName: "Me"
        )
        let oldShared = Profile(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000002")),
            displayName: "Old profile"
        )
        oldShared.shareCode = "OLD-CODE"
        let established = Profile(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000003")),
            displayName: "Traveler",
            avatarData: Data([1, 2, 3])
        )
        established.shareCode = "SYNCED-CODE"
        established.homeName = "Seattle"
        established.isPublicShareOn = true

        let profiles = [blank, oldShared, established]
        XCTAssertEqual(
            Profile.preferred(in: profiles, recoveredShareCode: "SYNCED-CODE")?.id,
            established.id
        )
        XCTAssertEqual(
            Profile.preferred(in: Array(profiles.reversed()), recoveredShareCode: nil)?.id,
            established.id,
            "the fallback must not depend on SwiftData fetch order"
        )

        XCTAssertTrue(Profile.normalizeActive(established, among: profiles))
        XCTAssertTrue(established.isActive)
        XCTAssertFalse(blank.isActive)
        XCTAssertFalse(oldShared.isActive)
        XCTAssertFalse(Profile.normalizeActive(established, among: profiles),
                       "normalization should become a no-op after convergence")
    }

    /// The compare page's derived sets. FriendCompareView computes them privately inside its
    /// .task (not callable from here), so this measures the same FriendData reads plus the exact
    /// stdlib set expressions it evaluates (intersection / subtracting / union, plus the city
    /// counts from the head-to-head rows). You = a small-tier snapshot, them = medium.
    func test_compareSets() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")

        let you = FriendData(profile: SharedProfile.build(
            from: BenchWorld.seededMarks(tier: .small).marks,
            displayName: "You", lenses: [.visited]))
        let them = FriendData(profile: SharedProfile.build(
            from: BenchWorld.seededMarks(tier: tier).marks,
            displayName: "Them", lenses: [.visited]))

        var common = Set<String>(), youOnly = Set<String>(), themOnly = Set<String>()
        var union = Set<String>()
        var youCities = 0, themCities = 0
        Bench.measure("friends.compare@\(tier.rawValue)", tier: tier, iterations: 50, batch: 20) {
            let y = you.countryCodes(status: .visited)
            let t = them.countryCodes(status: .visited)
            common = y.intersection(t)
            youOnly = y.subtracting(t)
            themOnly = t.subtracting(y)
            union = y.union(t)
            youCities = you.count(kind: .city, status: .visited)
            themCities = them.count(kind: .city, status: .visited)
        }
        XCTAssertFalse(common.isEmpty, "the two seeded worlds share anchor countries")
        XCTAssertFalse(themOnly.isEmpty, "the medium world marks countries the small one lacks")
        XCTAssertEqual(union.count, common.count + youOnly.count + themOnly.count)
        XCTAssertGreaterThan(themCities, youCities, "the medium world has more visited cities")
    }

    /// FriendFeedStore under a refresh storm: recording the tier's events in per-friend-sized
    /// bursts (each record() is a full load + trim + save cycle, like FriendUpdateService does
    /// per refreshed friend), then loading the capped feed back. Real Application Support JSON,
    /// so the store is reset before and after.
    func test_feedRecordAndLoad() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores,
                          "skipped on a real device: this scenario seeds/resets persistent app stores")
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")

        FriendFeedStore.reset()
        defer { FriendFeedStore.reset() }

        var events: [FriendActivity] = []
        events.reserveCapacity(tier.feedEventCount)
        for i in 0..<tier.feedEventCount {
            let friendIndex = i % tier.friendCount
            if i % 25 == 24 {
                events.append(FriendActivity(
                    friendShareCode: "bench-friend-\(friendIndex)",
                    friendName: "Friend \(friendIndex)",
                    colorHue: Double(friendIndex) / Double(tier.friendCount),
                    detectedAt: BenchFixtures.baseDate.addingTimeInterval(Double(i) * 60),
                    achievementTitle: "Achievement \(i)",
                    achievementIcon: "star.fill"))
            } else {
                let a = BenchFixtures.anchors[i % BenchFixtures.anchors.count]
                events.append(FriendActivity(
                    friendShareCode: "bench-friend-\(friendIndex)",
                    friendName: "Friend \(friendIndex)",
                    colorHue: Double(friendIndex) / Double(tier.friendCount),
                    detectedAt: BenchFixtures.baseDate.addingTimeInterval(Double(i) * 60),
                    placeName: "City \(i)",
                    countryISO2: a.iso2,
                    kind: PlaceKind.city.rawValue,
                    status: TravelStatus.visited.rawValue))
            }
        }
        XCTAssertEqual(events.count, tier.feedEventCount)
        let batchSize = 100
        let batches = stride(from: 0, to: events.count, by: batchSize).map {
            Array(events[$0..<min($0 + batchSize, events.count)])
        }

        Bench.measure("feed.record@\(tier.rawValue)", op: "feed.record", tier: tier,
                      iterations: 10, warmup: 1) {
            for batch in batches {
                FriendFeedStore.record(batch)
            }
        }
        let afterRecord = FriendFeedStore.load()
        XCTAssertGreaterThanOrEqual(afterRecord.count, 500, "the feed should hold up to its cap")
        XCTAssertLessThan(afterRecord.count, tier.feedEventCount, "the feed cap should trim the log")

        var loaded: [FriendActivity] = []
        Bench.measure("feed.load@\(tier.rawValue)", op: "feed.load", tier: tier, iterations: 15) {
            loaded = FriendFeedStore.load()
        }
        XCTAssertEqual(loaded.count, afterRecord.count)
        XCTAssertTrue(loaded.contains { $0.isAchievement }, "the fixture mix includes achievement unlocks")
    }

    /// Building the shareable snapshot from the live MarkController (all three lenses), the
    /// work every publish / re-share pays.
    func test_snapshotBuild() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")

        let world = BenchWorld.seededMarks(tier: tier)
        var snapshot: SharedProfile?
        Bench.measure("friends.snapshotBuild@\(tier.rawValue)", op: "friends.snapshotBuild",
                      tier: tier, iterations: 10) {
            snapshot = SharedProfile.build(from: world.marks, displayName: "Bench User",
                                           lenses: [.visited, .lived, .next])
        }
        let built = try XCTUnwrap(snapshot, "build should produce a snapshot")
        XCTAssertGreaterThan(built.marks.count, 1_000, "the medium world should share over 1000 marks")
        XCTAssertEqual(built.lenses.count, 3)
    }

    /// Decoding a snapshot's JSON bytes back into a SharedProfile (paid per friend on every
    /// receive/refresh). Deliberately calls the non-memoized decode(_ data:): the decode(json:)
    /// wrapper memoizes by content in an NSCache, which would turn every measured iteration
    /// after the first into a cache hit.
    func test_snapshotDecode() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")

        let world = BenchWorld.seededMarks(tier: tier)
        let snapshot = SharedProfile.build(from: world.marks, displayName: "Bench User",
                                           lenses: [.visited, .lived, .next])
        let data = snapshot.encoded()
        XCTAssertFalse(data.isEmpty, "the snapshot should encode to JSON bytes")

        var decoded: SharedProfile?
        Bench.measure("friends.decode@\(tier.rawValue)", tier: tier, iterations: 15) {
            decoded = SharedProfile.decode(data)
        }
        let profile = try XCTUnwrap(decoded, "decode should round-trip the snapshot")
        XCTAssertEqual(profile.marks.count, snapshot.marks.count)
        let friend = FriendData(profile: profile)
        XCTAssertGreaterThan(friend.countryCodes(status: .visited).count, 5,
                             "the decoded snapshot should expose visited countries")
    }
}
