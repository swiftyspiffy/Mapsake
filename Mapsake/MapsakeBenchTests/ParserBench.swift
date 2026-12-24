//
//  ParserBench.swift
//  MapsakeBenchTests
//
//  Import-parser benchmarks: every third-party export parser parsing small committed sample
//  fixtures (MapsakeBenchTests/Fixtures/) authored in the exact formats the real exports use.
//  The file-based parsers (Visited, Flighty, FlightRadar24, ForeFlight, Tripsy, Polarsteps,
//  Airbnb) parse a fixture URL; NomadList and Skratch expose an offline `parse(_ data:)` seam
//  (split out of their network fetchers) benched against a fixture payload loaded once.
//

import XCTest
@testable import Mapsake

final class ParserBench: XCTestCase {

    /// Fixture files live in MapsakeBenchTests/Fixtures/. The synchronized group copies them
    /// into the test bundle; look in a Fixtures/ subdirectory first, then the bundle root
    /// (Xcode flattens synchronized-group resources on some toolchains).
    private func fixtureURL(_ name: String, _ ext: String) throws -> URL {
        let bundle = Bundle(for: ParserBench.self)
        if let url = bundle.url(forResource: name, withExtension: ext, subdirectory: "Fixtures") {
            return url
        }
        return try XCTUnwrap(bundle.url(forResource: name, withExtension: ext),
                             "fixture \(name).\(ext) is missing from the test bundle")
    }

    func test_tripIt() throws {
        let data = try Data(contentsOf: fixtureURL("tripit-synthetic", "json"))
        var result: BackupService.ParsedImportDocument?
        Bench.measure("parse.tripit@fixture", iterations: 15) {
            result = TripItImport.document(data, now: BenchFixtures.baseDate)
        }
        XCTAssertEqual(result?.tripIt?.groups.count, 2)
        XCTAssertNil(result?.backup)
    }

    /// Airbnb export zip: two JSON members, reservations rejoined to the searches that located
    /// them (exact date+nights match plus the unambiguous same-day fallback).
    func test_airbnb() throws {
        let url = try fixtureURL("airbnb-sample", "zip")
        var places: [InferredPlace] = []
        Bench.measure("parse.airbnb@fixture", iterations: 15) {
            places = AirbnbParser.parse(url)
        }
        // 20 matchable stays (19 exact pair matches + 1 date-fallback); canceled/pending and
        // searchless reservations are dropped.
        XCTAssertGreaterThanOrEqual(places.count, 15, "matched stays should survive the join")
        XCTAssertTrue(places.contains { $0.kind == .city }, "stays should resolve as cities")
        XCTAssertTrue(places.allSatisfy { !$0.days.isEmpty }, "each stay should carry presence days")
    }

    func test_airbnbHTML() throws {
        let url = try fixtureURL("airbnb-html", "zip")
        var places: [InferredPlace] = []
        Bench.measure("parse.airbnbHTML@fixture", iterations: 15) {
            places = AirbnbParser.parse(url)
        }
        XCTAssertEqual(places.map(\.name), ["London", "Vienna"])
    }

    func test_airbnbExcel() throws {
        let url = try fixtureURL("airbnb-excel", "zip")
        var places: [InferredPlace] = []
        Bench.measure("parse.airbnbExcel@fixture", iterations: 15) {
            places = AirbnbParser.parse(url)
        }
        XCTAssertEqual(places.map(\.name), ["London", "Vienna"])
    }

    /// my.flightradar24 flight-diary CSV: header autodetect + "City / Airport (IATA/ICAO)"
    /// extraction, each code resolved through the gazetteer's airport table.
    func test_flightradar24() throws {
        let url = try fixtureURL("flightradar24-sample", "csv")
        var places: [InferredPlace] = []
        Bench.measure("parse.flightradar24@fixture", iterations: 15) {
            places = FlightRadar24Parser.parse(url)
        }
        // 25 flights x 2 endpoints, every IATA verified against the bundled gazetteer.
        XCTAssertGreaterThanOrEqual(places.count, 45, "both endpoints of each flight should resolve")
        XCTAssertTrue(places.allSatisfy { $0.kind == .airport })
    }

    /// Flighty flight-log CSV: From/To IATA pairs resolved through the gazetteer.
    func test_flighty() throws {
        let url = try fixtureURL("flighty-sample", "csv")
        var places: [InferredPlace] = []
        Bench.measure("parse.flightyCSV@fixture", iterations: 15) {
            places = FlightyCSVParser.parse(url)
        }
        // 30 flights x 2 endpoints, every IATA verified against the bundled gazetteer.
        XCTAssertGreaterThanOrEqual(places.count, 55, "both endpoints of each flight should resolve")
        XCTAssertTrue(places.allSatisfy { $0.kind == .airport && $0.countryISO2 != nil })
    }

    /// ForeFlight logbook CSV: skip the Aircraft Table, find the Flights Table header, resolve
    /// ICAO idents (with the IATA fallback) through the gazetteer.
    func test_foreflight() throws {
        let url = try fixtureURL("foreflight-sample", "csv")
        var places: [InferredPlace] = []
        Bench.measure("parse.foreflight@fixture", iterations: 15) {
            places = ForeFlightParser.parse(url)
        }
        // 22 flights x 2 endpoints, every ICAO verified against the bundled gazetteer.
        XCTAssertGreaterThanOrEqual(places.count, 40, "both endpoints of each leg should resolve")
        XCTAssertTrue(places.allSatisfy { $0.kind == .airport })
    }

    /// NomadList / nomads.com API JSON: the offline decode seam (network fetch removed), trips
    /// with a two-letter country_code mapped to city / country inferred places.
    func test_nomadlist() throws {
        let url = try fixtureURL("nomadlist-sample", "json")
        let data = try Data(contentsOf: url)
        var places: [InferredPlace] = []
        Bench.measure("parse.nomadlist@fixture", iterations: 50) {
            places = (try? NomadListParser.parse(data)) ?? []
        }
        // 40 trips resolve (34 cities + 6 placeless countries); a codeless trip and a three-letter
        // code are dropped by the compactMap.
        XCTAssertGreaterThanOrEqual(places.count, 30, "trips with a valid country code should resolve")
        XCTAssertTrue(places.contains { $0.kind == .city && $0.countryISO2 == "FR" })
        XCTAssertTrue(places.contains { $0.kind == .country }, "a placeless trip imports as a country")
    }

    /// Polarsteps export zip: central directory indexed once, three trip/*/trip.json members
    /// decoded, steps deduped by (iso, city, coarse coordinate).
    func test_polarsteps() throws {
        let url = try fixtureURL("polarsteps-sample", "zip")
        var places: [InferredPlace] = []
        Bench.measure("parse.polarsteps@fixture", iterations: 15) {
            places = PolarstepsParser.parse(url)
        }
        // 40 valid steps across 3 trips; the two malformed steps must be skipped.
        XCTAssertGreaterThanOrEqual(places.count, 35, "valid steps should become places")
        XCTAssertTrue(places.contains { $0.countryISO2 == "ME" }, "the Balkans trip should surface")
    }

    /// Skratch shared-map JSON: the offline decode seam (network fetch removed), each lens's ISO3
    /// territory list mapped to ISO2 through CountryCodes.
    func test_skratch() throws {
        let url = try fixtureURL("skratch-sample", "json")
        let data = try Data(contentsOf: url)
        var result: SkratchParser.Result?
        Bench.measure("parse.skratch@fixture", iterations: 50) {
            result = try? SkratchParser.parse(data)
        }
        let r = try XCTUnwrap(result, "the shared map should decode")
        // 37 known ISO3 codes across the lenses (21 visited + 10 next + 6 lived); one unknown code
        // is dropped by the ISO3 to ISO2 map.
        XCTAssertGreaterThanOrEqual(r.visited.count + r.next.count + r.lived.count, 30)
        XCTAssertTrue(r.visited.contains("FR"))
        XCTAssertTrue(r.lived.contains("UA"), "the lived lens should resolve to ISO2")
    }

    /// Tripsy backup zip: extract Tripsy.sqlite, write it to a temp file, query
    /// ZGEOCODEDLOCATION, dedupe by (iso, city).
    func test_tripsy() throws {
        let url = try fixtureURL("tripsy-sample", "zip")
        var places: [InferredPlace] = []
        Bench.measure("parse.tripsy@fixture", iterations: 15) {
            places = TripsyParser.parse(url)
        }
        // 44 rows -> 41 places (1 duplicate, 1 NULL code, 1 three-letter code filtered).
        XCTAssertGreaterThanOrEqual(places.count, 35, "geocoded rows should become places")
        XCTAssertTrue(places.contains { $0.kind == .country }, "an empty-city row imports as a country")
        XCTAssertTrue(places.contains { $0.kind == .city })
    }

    /// Visited (Travel Tracker & Map) sectioned CSV: Country and City sections, Been/Live rows
    /// only, country names resolved to ISO2 through the gazetteer's name index.
    func test_visitedCSV() throws {
        let url = try fixtureURL("visited-sample", "csv")
        var places: [InferredPlace] = []
        Bench.measure("parse.visitedCSV@fixture", iterations: 15) {
            places = VisitedCSVParser.parse(url)
        }
        // 28 Been/Live countries + 20 Been/Live cities; Want rows are skipped.
        XCTAssertGreaterThanOrEqual(places.count, 40, "Been/Live rows should become places")
        XCTAssertTrue(places.contains { $0.kind == .country && $0.countryISO2 == "FR" })
        XCTAssertTrue(places.contains { $0.kind == .city })
    }
}
