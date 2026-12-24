//
//  MiscBench.swift
//  MapsakeBenchTests
//
//  Small cross-cutting benchmarks: the WorldCount counting math behind the Atlas / Passport
//  counters, plus the BodyClock jet-lag ledger and the Then & Now pair finder (both computed
//  from the cached photo metadata). BodyClock / ThenAndNow are async by design, so their
//  timings include one small main-run-loop hop per call (see benchAwait below).
//

import XCTest
@testable import Mapsake

/// Holds an async result across the XCTWaiter bridge. Written on the main actor, read on the
/// main thread after the expectation completes. `nonisolated`: a MainActor-isolated generic
/// class deinit crashes the SIL optimizer in the Bench configuration (and isolated deinits
/// also abort at runtime on the iOS 18 target); plain storage needs no isolation.
nonisolated private final class BenchResultBox<T>: @unchecked Sendable {
    var value: T?
}

/// Bridges the app's async-by-design photo forensics into Bench.measure's synchronous body:
/// schedule the call on the main actor, then spin the run loop via XCTWaiter until it lands.
/// The app APIs detach internally; bench code itself never uses Task.detached.
@discardableResult
private func benchAwait<T: Sendable>(timeout: TimeInterval = 60,
                                     _ operation: @escaping @Sendable () async -> T) -> T {
    let box = BenchResultBox<T>()
    let done = XCTestExpectation(description: "bench.await")
    Task { @MainActor in
        box.value = await operation()
        done.fulfill()
    }
    let outcome = XCTWaiter.wait(for: [done], timeout: timeout)
    guard outcome == .completed, let value = box.value else {
        preconditionFailure("bench async operation did not complete within \(timeout)s")
    }
    return value
}

final class MiscBench: XCTestCase {

    /// On This Day joins the asynchronous photo-cache scan with mark presence-day grouping.
    func test_memoriesOnThisDay() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores,
                          "skipped on a real device: this scenario seeds/resets persistent app stores")
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")

        PhotoMetadataStore.reset()
        _ = PhotoMetadataStore.merge(BenchFixtures.photoMetadataPayload(tier: tier))
        defer { PhotoMetadataStore.reset() }

        let marks = BenchWorld.seededMarks(tier: tier).marks.marks
        let components = Calendar.current.dateComponents([.month, .day], from: BenchFixtures.baseDate)
        var years: [MemoryYear] = []
        Bench.measure("memories.onThisDay@\(tier.rawValue)", tier: tier,
                      iterations: 10, warmup: 1) {
            years = benchAwait {
                await Memories.onThisDay(month: components.month ?? 6,
                                         day: components.day ?? 15,
                                         marks: marks)
            }
        }
        XCTAssertFalse(years.isEmpty)
        XCTAssertTrue(years.contains { !$0.photos.isEmpty || !$0.places.isEmpty })
    }

    /// The jet-lag ledger: per-day longitude bucketing + band-change walk over the photo cache.
    /// BodyClock memoizes per (cache generation, home band), so alternating the home longitude
    /// between two bands defeats the memo and every iteration recomputes.
    func test_bodyClock() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores,
                          "skipped on a real device: this scenario seeds/resets persistent app stores")
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")

        PhotoMetadataStore.reset()
        _ = PhotoMetadataStore.merge(BenchFixtures.photoMetadataPayload(tier: tier))
        defer { PhotoMetadataStore.reset() }

        let homes: [Double] = [-122.419, 139.650]   // San Francisco / Tokyo: distinct hour bands
        var call = 0
        var stats = BodyClockStats()
        Bench.measure("misc.bodyClock@\(tier.rawValue)", tier: tier, iterations: 10, warmup: 1) {
            let home = homes[call % homes.count]
            call += 1
            stats = BodyClock.uncachedStatsForBenchmark(
                homeLongitude: home,
                source: .photos,
                addedPlaces: [],
                photoSpots: PhotoMetadataStore.filteredSpots(PhotoMetadataStore.load())
            )
        }
        XCTAssertGreaterThan(stats.daysTracked, 100, "fixture photos span many distinct days")
        XCTAssertGreaterThan(stats.zonesCrossed, 0, "anchor-hopping days should cross bands")
        XCTAssertGreaterThan(stats.bandsVisited.count, 1)
        XCTAssertNotNil(stats.farthestFromHome)
    }

    /// The Then & Now pair finder: ~280m cell bucketing + span filter + spatial dedupe over the
    /// photo cache. ThenAndNow memoizes per cache generation (meta count + exclusion count), so
    /// toggling one nonexistent excluded id in and out changes the generation without changing
    /// the filtered workload, and every iteration recomputes.
    func test_thenAndNow() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores,
                          "skipped on a real device: this scenario seeds/resets persistent app stores")
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")

        PhotoMetadataStore.reset()
        _ = PhotoMetadataStore.merge(BenchFixtures.photoMetadataPayload(tier: tier))
        PhotoMetadataStore.excludedAssetIDs = []
        defer {
            PhotoMetadataStore.excludedAssetIDs = []
            PhotoMetadataStore.reset()
        }

        var toggle = false
        var pairs: [PhotoPair] = []
        Bench.measure("misc.thenAndNow@\(tier.rawValue)", tier: tier, iterations: 10, warmup: 1) {
            toggle.toggle()
            PhotoMetadataStore.excludedAssetIDs = toggle ? ["bench-generation-buster"] : []
            pairs = ThenAndNow.pairsForBenchmark(
                spots: PhotoMetadataStore.filteredSpots(PhotoMetadataStore.load()),
                limit: 30
            )
        }
        XCTAssertFalse(pairs.isEmpty, "fixture cells should yield revisited spots years apart")
        XCTAssertTrue(pairs.allSatisfy { $0.yearsApart >= 2 }, "every pair should honor the minimum span")
        XCTAssertTrue(pairs.allSatisfy { $0.thenDate < $0.nowDate })
    }

    /// The country / continent counting math (counted set, world percent, continent attribution,
    /// per-continent breakdown) across every count mode, over the fixture ISO2 set.
    func test_worldCount() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")

        let visited = Set(BenchFixtures.countryCodes(tier: tier))
        let base = GazetteerService.shared.continentByISO2
        let names = GazetteerService.shared.continentNames
        let choices: [String: String] = [:]   // default transcontinental attribution

        var counted: [CountMode: Int] = [:]
        var percents: [CountMode: Int] = [:]
        var continents = Set<String>()
        var breakdown: [WorldCount.ContinentStat] = []
        Bench.measure("worldcount.recompute@\(tier.rawValue)", tier: tier, iterations: 50, batch: 20) {
            for mode in CountMode.allCases {
                let c = WorldCount.countedCountries(visited, mode: mode)
                counted[mode] = c.count
                percents[mode] = Int((Double(c.count) / Double(mode.denominator) * 100).rounded())
                continents = WorldCount.continents(for: visited, mode: mode,
                                                   base: base, choices: choices)
                breakdown = WorldCount.breakdown(visited: visited, mode: mode, base: base,
                                                 names: names, choices: choices)
            }
        }
        XCTAssertEqual(counted[.all], visited.count, "the all-territories mode counts every marked country")
        XCTAssertLessThanOrEqual(counted[.un] ?? 0, counted[.unPlus] ?? 0)
        XCTAssertLessThanOrEqual(counted[.unPlus] ?? 0, counted[.all] ?? 0)
        XCTAssertGreaterThanOrEqual(continents.count, 3, "fixture countries span several continents")
        XCTAssertFalse(breakdown.isEmpty)
        XCTAssertTrue(breakdown.contains { $0.visited > 0 }, "some continent should show visited countries")
        XCTAssertTrue(percents.values.allSatisfy { (1...100).contains($0) })
    }
}
