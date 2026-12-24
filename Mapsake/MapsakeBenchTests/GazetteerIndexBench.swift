//
//  GazetteerIndexBench.swift
//  MapsakeBenchTests
//
//  GazetteerService memoized-index benchmarks: the first-touch build of the in-memory airport
//  index (~4.5k rows) and country-name index (a full-table SQLite read each), then steady-state
//  nearestAirport batches on the warm index. test_0 is genuinely cold: of the classes that run
//  earlier (AchievementsBench, ConstellationBench, GazetteerBench, and a DNA bench if one
//  exists), none calls nearestAirport or countryISO2(forName:). The other memos stay OUT of the
//  cold body because earlier classes warm them: continentByISO2/continentNames via
//  Achievements.all -> AppState.continentBreakdown, and countryRarity via TravelDNA ->
//  RaritySummary.build. Method names are numbered because XCTest runs them alphabetically.
//

import XCTest
@testable import Mapsake

/// Runs alphabetically before ConstellationBench, whose planner is the first production path
/// that otherwise warms the city index.
final class CityGazetteerIndexBench: XCTestCase {

    func test_nearestCity_index_cold() throws {
        try XCTSkipUnless(BenchTiers.includes(.medium), "medium tier disabled for this run")
        let gaz = GazetteerService.shared
        var paris: GazetteerPlace?
        let result = Bench.measureCold("gazetteer.cityIndex.cold@medium") {
            paris = gaz.nearestCity(lat: 48.8566, lon: 2.3522)
        }
        XCTAssertGreaterThan(result.median, 0)
        XCTAssertEqual(paris?.name.hasPrefix("Paris"), true)
        XCTAssertEqual(paris?.countryISO2, "FR")
    }

    func test_nearestCity_matchesSQLReference() throws {
        try XCTSkipUnless(BenchTiers.includes(.medium), "medium tier disabled for this run")
        let gaz = GazetteerService.shared
        let points = Array(BenchFixtures.photoPoints(tier: .medium).prefix(250))
        for point in points {
            let indexed = gaz.nearestCity(lat: point.lat, lon: point.lon)
            let reference = gaz.nearestCitySQLReference(lat: point.lat, lon: point.lon)
            XCTAssertEqual(indexed?.rawID, reference?.rawID,
                           "nearest-city index drifted at \(point.lat), \(point.lon)")
        }
    }
}

final class GazetteerIndexBench: XCTestCase {

    /// Cold build of the airport index + the country-name index (once per process; every
    /// later call is a dictionary hit).
    func test_0_indexes_cold() {
        let gaz = GazetteerService.shared
        var heathrow: GazetteerPlace?
        var usa: String?
        let result = Bench.measureCold("gazetteer.indexes.cold@medium") {
            heathrow = gaz.nearestAirport(lat: 51.470, lon: -0.454)   // builds the airport index
            usa = gaz.countryISO2(forName: "United States")           // builds the country-name index
        }
        XCTAssertGreaterThan(result.median, 0)
        XCTAssertEqual(heathrow?.rawID, "LHR", "Heathrow should be the nearest airport to its own coordinate")
        XCTAssertEqual(usa, "US", "the country-name index should map United States to US")
    }

    /// The import pipeline's per-place airport check: nearestAirport over fixture photo points
    /// (a bounding-box scan of the warm in-memory index per point).
    func test_1_nearestAirport_batch() throws {
        try XCTSkipUnless(BenchTiers.includes(.medium), "medium tier disabled for this run")
        let gaz = GazetteerService.shared
        let points = Array(BenchFixtures.photoPoints(tier: .medium).prefix(1_000))
        var found = 0
        Bench.measure("gazetteer.nearestAirport.batch@medium", tier: .medium,
                      iterations: 10, warmup: 1) {
            found = 0
            for p in points {
                if gaz.nearestAirport(lat: p.lat, lon: p.lon) != nil { found += 1 }
            }
        }
        XCTAssertLessThan(found, points.count, "most fixture photo points are not at an airport")
        XCTAssertEqual(gaz.nearestAirport(lat: 40.6413, lon: -73.7781)?.rawID, "JFK",
                       "a coordinate on JFK should resolve to JFK")
    }
}
