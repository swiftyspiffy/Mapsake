//
//  StatsBench.swift
//  MapsakeBenchTests
//
//  TravelStats benchmarks: the full photo-metadata cache scan behind the Profile Statistics
//  section (sky / transit / device tally), and the mark-side aggregation over a seeded world.
//

import XCTest
@testable import Mapsake

final class StatsBench: XCTestCase {

    /// The full cache pass: altitude / speed thresholds + device set over every cached photo.
    /// Seeds the real PhotoMetadataStore cache, so it resets it afterwards.
    func test_cacheStats() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores,
                          "skipped on a real device: this scenario seeds/resets persistent app stores")
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")

        PhotoMetadataStore.reset()
        _ = PhotoMetadataStore.merge(BenchFixtures.photoMetadataPayload(tier: tier))
        defer { PhotoMetadataStore.reset() }

        var stats = TravelStats.CacheStats()
        Bench.measure("stats.cache@\(tier.rawValue)", op: "stats.cache", tier: tier,
                      iterations: 50) {
            stats = TravelStats.computeCacheStats()
        }
        XCTAssertEqual(stats.photoCount, tier.photoCount)
        XCTAssertGreaterThan(stats.sky, 0, "the in-flight fixture slice should read as sky shots")
        XCTAssertGreaterThan(stats.transit, 0, "the in-flight fixture slice should read as transit shots")
        XCTAssertEqual(stats.deviceCount, 4, "the fixture payload cycles four devices")
    }

    /// The mark-side aggregation (most photographed, longest stay, top continent by photos).
    /// The cache half only feeds display values, so a fixed CacheStats keeps this scenario
    /// independent of the photo store (test_cacheStats measures the real scan).
    func test_compute() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")

        let world = BenchWorld.seededMarks(tier: tier)
        XCTAssertFalse(world.marks.marks.isEmpty, "the seeded world should hold marks")
        let cache = TravelStats.CacheStats(sky: 137, transit: 245, deviceCount: 4,
                                           photoCount: tier.photoCount)
        var items: [TravelStatItem] = []
        Bench.measure("stats.compute@\(tier.rawValue)", op: "stats.compute", tier: tier,
                      iterations: 50) {
            items = TravelStats.compute(world.marks, cache: cache)
        }
        XCTAssertGreaterThanOrEqual(items.count, 4,
                                    "seeded marks carry photo counts, so the optional items should appear")
        XCTAssertFalse(items.contains { $0.value.isEmpty }, "every stat item should carry a value")
    }
}
