//
//  ImportBench.swift
//  MapsakeBenchTests
//
//  ImportEngine benchmarks: photo-point clustering and the SwiftData merge (the steady-state
//  re-merge path that every background sync and photo rescan takes).
//

import SwiftData
import XCTest
@testable import Mapsake

final class ImportBench: XCTestCase {

    /// Grid-bucket clustering of located photo points.
    func test_clusterPoints() {
        let sizes: [(BenchFixtures.Tier, Int)] = [(.small, 15), (.medium, 5)]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let points = BenchFixtures.photoPoints(tier: tier)
            var clusters = 0
            Bench.measure("import.clusterPoints@\(tier.rawValue)", tier: tier, iterations: iterations) {
                clusters = ImportEngine.clusterPoints(points).count
            }
            XCTAssertGreaterThan(clusters, 10, "clustering should produce clusters")
            XCTAssertLessThan(clusters, points.count, "clustering should actually cluster")
        }
    }

    /// Planning a broad set of overlapping albums must stay linear. This catches accidental
    /// nested membership checks before they reach the PhotoKit scan on a large library.
    func test_photoAlbumScopePlanning() {
        let albums = (0..<120).map { album in
            (0..<2_000).map { item in "asset-\((album * 1_600 + item) % 120_000)" }
        }
        var unique = 0
        Bench.measure("import.photoAlbumScopePlanning@medium", op: "import.photoAlbumScopePlanning",
                      tier: .medium, iterations: 10, warmup: 2) {
            unique = PhotoAlbumAssetIDPlanner.uniqueIDs(in: albums).count
        }
        XCTAssertGreaterThan(unique, 100_000)
        XCTAssertLessThan(unique, 240_000)
    }

    /// The steady-state merge: re-merging an already-imported world into the store (what every
    /// incremental sync does). First merge is setup; the measured body is the idempotent pass.
    func test_merge() {
        for tier in [BenchFixtures.Tier.small, .medium] where BenchTiers.includes(tier) {
            let container = BenchFixtures.makeInMemoryContainer()
            let context = container.mainContext
            let profile = Profile(displayName: "Bench User")
            context.insert(profile)

            let locales = Self.fixtureLocales(tier: tier)
            // merge returns ONLY newly created marks (production callers accumulate). Keep the
            // full set stable across iterations so every measured pass is genuinely the
            // idempotent re-merge this scenario claims (reassigning from the return would
            // alternate empty-index full inserts with idempotent passes).
            let existing = ImportEngine.merge(locales, into: context, existing: [],
                                              profile: profile, source: .imported)
            XCTAssertGreaterThan(existing.count, locales.count / 2, "first merge should create marks")

            var lastCreated = -1
            Bench.measure("import.merge@\(tier.rawValue)", op: "import.merge", tier: tier,
                          iterations: 10, warmup: 2) {
                lastCreated = ImportEngine.merge(locales, into: context, existing: existing,
                                                 profile: profile, source: .imported).count
            }
            XCTAssertEqual(lastCreated, 0, "re-merge must be idempotent (no new marks)")
            BenchWorld.retain(container)
        }
    }

    /// Resolved locales derived deterministically from the fixture anchors (countries + cities).
    static func fixtureLocales(tier: BenchFixtures.Tier) -> [ResolvedLocale] {
        var out: [ResolvedLocale] = []
        for iso2 in BenchFixtures.countryCodes(tier: tier) {
            out.append(ResolvedLocale(kind: .country, gazetteerID: iso2, name: "Country \(iso2)",
                                      countryISO2: iso2, regionCode: nil, continentCode: nil,
                                      lat: nil, lon: nil,
                                      firstDate: BenchFixtures.baseDate.addingTimeInterval(-86_400 * 30),
                                      lastDate: BenchFixtures.baseDate, photoCount: 24))
        }
        for i in 0..<tier.cityCount {
            let a = BenchFixtures.anchors[i % BenchFixtures.anchors.count]
            out.append(ResolvedLocale(kind: .city, gazetteerID: "bench-city-\(i)", name: "City \(i)",
                                      countryISO2: a.iso2, regionCode: a.region, continentCode: nil,
                                      lat: a.lat, lon: a.lon,
                                      firstDate: BenchFixtures.baseDate.addingTimeInterval(-86_400 * Double(i % 300)),
                                      lastDate: BenchFixtures.baseDate, photoCount: (i * 3) % 60))
        }
        return out
    }
}
