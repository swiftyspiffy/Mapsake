//
//  GazetteerBench.swift
//  MapsakeBenchTests
//
//  Gazetteer SQLite benchmarks: FTS search and nearest-city lookups against the bundled
//  gazetteer.sqlite (the exact database the app ships).
//

import XCTest
@testable import Mapsake

final class GazetteerBench: XCTestCase {

    /// The search box's hot path: 25 mixed queries (prefixes, full names, diacritics, IATA codes).
    func test_search_fts() {
        let gaz = GazetteerService.shared
        let queries = [
            "par", "paris", "new ", "new york", "tok", "tokyo", "berl", "reykjavik",
            "sao paulo", "zur", "zurich", "lond", "london", "kyi", "kyiv", "mex",
            "mexico", "istan", "istanbul", "LAX", "JFK", "KEF", "SFO", "amster", "vilni",
        ]
        // No op: the body runs 25 searches per iteration, so the number is not comparable
        // with the per-call gazetteer.search op in field telemetry.
        let result = Bench.measure("gazetteer.search.fts@medium", tier: .medium, iterations: 15) {
            for q in queries {
                _ = gaz.search(q, limit: 40)
            }
        }
        XCTAssertGreaterThan(result.median, 0)
        XCTAssertFalse(gaz.search("paris", limit: 5).isEmpty, "gazetteer returned nothing for a known city")
    }

    /// The first keystrokes of a search. These match up to 42,000 rows each, which the 25 mixed
    /// queries above (3+ letters) never showed.
    func test_search_shortPrefixes() {
        let gaz = GazetteerService.shared
        let queries = ["s", "a", "p", "c", "sa", "la", "st", "san", "new", "saint"]
        var found = 0
        // No op: like gazetteer.search.fts, one iteration runs every query.
        Bench.measure("gazetteer.search.short@medium", tier: .medium, iterations: 15) {
            found = queries.reduce(0) { $0 + gaz.search($1, limit: 40).count }
        }
        XCTAssertEqual(found, queries.count * 40)
    }

    /// Stored short-search results must be exactly what ranking every match would return. A limit
    /// above the stored one takes the live path. Fails if the ranking changes in only one of
    /// GazetteerService and build_gazetteer.py, or the table was not rebuilt after a data change.
    func test_search_storedPrefixesMatchLiveRanking() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "gazetteer", withExtension: "sqlite"))
        let db = try XCTUnwrap(SQLiteDatabase(path: url.path))
        let prefixes = db.query("SELECT DISTINCT prefix FROM prefix_results") { $0.text(0) ?? "" }
        XCTAssertEqual(prefixes.count, 460)
        let gaz = GazetteerService.shared
        let limit = GazetteerService.precomputedSearchLimit
        let clock = ContinuousClock()
        var liveTime = Duration.zero, storedTime = Duration.zero
        for prefix in prefixes {
            var live: [GazetteerPlace] = [], stored: [GazetteerPlace] = []
            liveTime += clock.measure { live = gaz.search(prefix, limit: limit + 1) }
            storedTime += clock.measure { stored = gaz.search(prefix, limit: limit) }
            XCTAssertEqual(stored, Array(live.prefix(limit)), "Stored results differ for \(prefix)")
            XCTAssertEqual(gaz.search(prefix.uppercased(), limit: 12), Array(live.prefix(12)))
        }
        print("gazetteer.search stored prefixes: live \(liveTime), stored \(storedTime)")
    }

    /// The import pipeline's reverse-geocode: nearest city for batches of fixture photo points
    /// (includes deliberate border points near LT/BY, ME/BA, MD).
    func test_nearestCity_batch() {
        let gaz = GazetteerService.shared
        let sizes: [(BenchFixtures.Tier, Int, Int)] = [(.small, 500, 10), (.medium, 2_000, 5)]
        for (tier, count, iterations) in sizes where BenchTiers.includes(tier) {
            let points = Array(BenchFixtures.photoPoints(tier: tier).prefix(count))
            var found = 0
            Bench.measure("gazetteer.nearestCity.batch@\(tier.rawValue)", tier: tier,
                          iterations: iterations, warmup: 1) {
                found = 0
                for p in points {
                    if gaz.nearestCity(lat: p.lat, lon: p.lon) != nil { found += 1 }
                }
            }
            XCTAssertGreaterThan(found, count / 2, "most fixture points should resolve to a city")
        }
    }

    /// The Atlas Add flow's ambiguous-tap lookup around a dense city.
    func test_nearbyCities() throws {
        guard BenchTiers.includes(.medium) else {
            throw XCTSkip("medium tier not requested")
        }
        let gaz = GazetteerService.shared
        var choices: [NearbyGazetteerCity] = []
        Bench.measure(
            "gazetteer.nearbyCities@medium",
            op: "gazetteer.nearbyCities",
            tier: .medium,
            iterations: 20,
            warmup: 1
        ) {
            choices = gaz.nearbyCities(
                lat: 48.8566,
                lon: 2.3522,
                inCountry: "FR",
                withinKm: 8,
                limit: 5)
        }
        XCTAssertGreaterThan(choices.count, 1, "a tap in Paris should offer a nearby-city choice")
        XCTAssertLessThanOrEqual(choices.count, 5)
        XCTAssertTrue(choices.allSatisfy { $0.place.countryISO2 == "FR" })
        XCTAssertTrue(choices.allSatisfy { $0.distanceKilometers <= 8 })
        XCTAssertEqual(
            choices.map(\.distanceKilometers),
            choices.map(\.distanceKilometers).sorted(),
            "nearby cities should be nearest first")
    }

    /// Every country-detail and Next widget gateway lookup, including the capital clock join. This
    /// keeps the complete reviewed mapping cheap enough to use without adding launch or scroll work.
    func test_capitalPassengerGatewayAudit() throws {
        guard BenchTiers.includes(.medium) else {
            throw XCTSkip("medium tier not requested")
        }
        let gazetteer = GazetteerService.shared
        let countries = gazetteer.countries()
        var mapped = 0
        Bench.measure(
            "gazetteer.capitalPassengerGateways@medium",
            tier: .medium,
            iterations: 20,
            warmup: 1
        ) {
            mapped = 0
            for country in countries {
                guard let facts = gazetteer.countryTravelFacts(iso2: country.rawID),
                      let capital = facts.capital,
                      let city = gazetteer.capitalClockCity(
                        countryISO2: country.rawID, capital: capital) else { continue }
                if gazetteer.capitalAreaAirport(
                    countryISO2: country.rawID,
                    capitalCoordinate: (
                        city.place.latitude ?? 0,
                        city.place.longitude ?? 0)) != nil {
                    mapped += 1
                }
            }
        }
        XCTAssertEqual(mapped, 241)
    }
}
