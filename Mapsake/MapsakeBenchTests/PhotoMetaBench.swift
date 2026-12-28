//
//  PhotoMetaBench.swift
//  MapsakeBenchTests
//
//  PhotoMetadataStore benchmarks: the steady-state cache persist (encode + atomic write of the
//  10k-entry index, what every incremental photo scan pays) and the cold decode from disk (what
//  the first load() after launch, or after a memory warning drops the memo, pays).
//  Both seed the REAL app-container cache, so both reset it before and after.
//

import XCTest
@testable import Mapsake

final class PhotoMetaBench: XCTestCase {
    func testPhotoPlaceExclusionsCombineCityAndCountryRules() {
        let places = [
            "city:1": ConstellationPlace(key: "city:1", name: "A", countryISO2: "FR", lat: 1, lon: 1),
            "city:2": ConstellationPlace(key: "city:2", name: "B", countryISO2: "FR", lat: 2, lon: 2),
            "city:3": ConstellationPlace(key: "city:3", name: "C", countryISO2: "DE", lat: 3, lon: 3),
            "city:4": ConstellationPlace(key: "city:4", name: "D", countryISO2: "DE", lat: 4, lon: 4)
        ]
        let rules = ["country:fr": "France", "city:3": "C", "invalid": "Ignored"]
        XCTAssertEqual(PhotoIndexCoordinator.excludedPlaceKeys(in: places, by: rules),
                       ["city:1", "city:2", "city:3"])
        XCTAssertTrue(PhotoIndexCoordinator.excludedPlaceKeys(in: places, by: [:]).isEmpty)
    }

    func testUnchangedImmichSnapshotKeepsMetadataTimestamp() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores)
        PhotoMetadataStore.reset()
        defer { PhotoMetadataStore.reset() }
        let meta = PhotoMeta(lat: 1, lon: 2, date: nil, screenshot: false, edited: false)
        let id = PhotoMetadataStore.immichKey("fixture")
        let original = PhotoMetadataStore.merge(["local": meta, id: meta])
        let timestamp = try XCTUnwrap(PhotoMetadataStore.lastIndexedAt)

        XCTAssertTrue(PhotoIndexCoordinator.replaceImmich(with: [id: meta]).isEmpty)
        XCTAssertEqual(PhotoMetadataStore.lastIndexedAt, timestamp)
        XCTAssertEqual(PhotoMetadataStore.load(), original)
    }


    /// The Atlas photo data-map source of truth: decode/filter the photo cache and bin each
    /// distinct asset into a country, with the same geometry-cell memo used in production.
    func test_countryCountIndex() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores,
                          "skipped on a real device: this scenario seeds/resets persistent app stores")
        let sizes: [(BenchFixtures.Tier, Int)] = [(.small, 8), (.medium, 5), (.stress, 3)]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            PhotoMetadataStore.reset()
            _ = PhotoMetadataStore.merge(BenchFixtures.photoMetadataPayload(tier: tier))
            defer {
                PhotoCountIndex.reset()
                PhotoMetadataStore.reset()
            }

            var counts: [String: Int] = [:]
            Bench.measure("datamap.photos@\(tier.rawValue)", tier: tier,
                          iterations: iterations, warmup: 1) {
                PhotoCountIndex.reset()
                counts = PhotoCountIndex.countsByCountry()
            }
            XCTAssertFalse(counts.isEmpty)
            XCTAssertLessThanOrEqual(counts.values.reduce(0, +), tier.photoCount)
        }
    }

    /// Cold decode of the on-disk JSON cache: drop the in-memory memo each pass so loadCache()
    /// re-reads and re-decodes the multi-MB file (the path the field reports time at 0.3-6s).
    func test_decode_fromDisk() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores,
                          "skipped on a real device: this scenario seeds/resets persistent app stores")
        let sizes: [(BenchFixtures.Tier, Int)] = [(.medium, 10), (.stress, 3)]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            PhotoMetadataStore.reset()
            defer { PhotoMetadataStore.reset() }
            _ = PhotoMetadataStore.merge(BenchFixtures.photoMetadataPayload(tier: tier))

            var decoded = 0
            Bench.measure("photoMeta.decode@\(tier.rawValue)", op: "photoMeta.decode", tier: tier,
                          iterations: iterations, warmup: 1) {
                PhotoMetadataStore.releaseMemoryCaches()   // force the next load to hit disk
                decoded = PhotoMetadataStore.load().count
            }
            XCTAssertEqual(decoded, tier.photoCount, "decode should read back every cached asset")
        }
    }

    /// Full-library spots materialization: the copy every tab-appearance path pays today
    /// (Atlas photo pins, PhotoCountIndex prewarm, constellation status). Measures the fresh
    /// filter-and-copy pass over the whole cache; the shared-snapshot memo gets its own
    /// scenario when it lands.
    func test_filteredSpots() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores,
                          "skipped on a real device: this scenario seeds/resets persistent app stores")
        let sizes: [(BenchFixtures.Tier, Int)] = [(.medium, 10), (.stress, 5)]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            PhotoMetadataStore.reset()
            defer { PhotoMetadataStore.reset() }
            _ = PhotoMetadataStore.merge(BenchFixtures.photoMetadataPayload(tier: tier))

            var spots = 0
            Bench.measure("photoMeta.filteredSpots@\(tier.rawValue)", tier: tier,
                          iterations: iterations, warmup: 1) {
                spots = PhotoMetadataStore.filteredSpots(PhotoMetadataStore.load()).count
            }
            XCTAssertGreaterThan(spots, tier.photoCount / 2,
                                 "most fixture photos should survive default filters")

            // The shared snapshot: after one materialization, every caller gets the same
            // immutable array back (the path all tab surfaces now take).
            var shared = 0
            Bench.measure("photoMeta.filteredSpots.shared@\(tier.rawValue)", tier: tier,
                          iterations: iterations, warmup: 1, batch: 50) {
                shared = PhotoMetadataStore.sharedFilteredSpots().count
            }
            XCTAssertEqual(shared, spots, "the shared snapshot must match a fresh materialization")
        }
    }

    /// Steady-state cache persist: after one setup merge, re-merging the identical payload is
    /// idempotent (same dict in, same dict out), so every measured pass encodes + atomically
    /// writes the same 10k-entry cache (the dominant cost, wrapped by the photoMeta.save op).
    func test_save_remerge() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores,
                          "skipped on a real device: this scenario seeds/resets persistent app stores")
        let sizes: [(BenchFixtures.Tier, Int)] = [(.medium, 5), (.stress, 3)]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            PhotoMetadataStore.reset()
            defer { PhotoMetadataStore.reset() }
            let payload = BenchFixtures.photoMetadataPayload(tier: tier)
            _ = PhotoMetadataStore.merge(payload)   // the first merge grows the cache; not measured

            var merged: [String: PhotoMeta] = [:]
            Bench.measure("photoMeta.save@\(tier.rawValue)", op: "photoMeta.save", tier: tier,
                          iterations: iterations, warmup: 1) {
                merged = PhotoMetadataStore.merge(payload)
            }
            XCTAssertEqual(merged.count, payload.count, "re-merge should keep every cached asset")
        }
    }
}
