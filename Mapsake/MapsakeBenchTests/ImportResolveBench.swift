//
//  ImportResolveBench.swift
//  MapsakeBenchTests
//
//  ImportEngine resolution benchmarks: the gazetteer hierarchy expansion every import takes
//  (resolve, with its polygon border/state fixes), the per-photo polygon region binning of the
//  photo-map rebuild, and the minimum-photo-count filter pass.
//

import XCTest
@testable import Mapsake

final class ImportResolveBench: XCTestCase {

    func test_coordinateLessFlatImportResolvesLocalizedCountryAndCity() {
        let csv = """
        city,country,arrival,departure
        Salzburg,Österreich,1983-07-01,1983-07-15
        Ljubljana,Slowenien,1983-07-16,1983-07-18
        """.data(using: .utf8)!

        let parsed = BackupService.parseCSV(csv)
        let result = BackupService.resolveImportedLocations(parsed)

        XCTAssertEqual(result.marks.count, 2)
        XCTAssertEqual(result.resolvedCoordinates, 2)
        XCTAssertEqual(result.unresolvedCoordinates, 0)
        XCTAssertEqual(result.marks.map(\.countryISO2), ["AT", "SI"])
        XCTAssertTrue(result.marks.allSatisfy {
            $0.kind == PlaceKind.city.rawValue && $0.latitude != nil && $0.longitude != nil
                && $0.gazetteerID != nil && $0.startDate != nil && $0.endDate != nil
        })
    }

    func test_excelSerialDatesAreImportedAsVisitDates() throws {
        let csv = """
        city,country,arrival,departure
        Salzburg,Austria,30498,30519
        """.data(using: .utf8)!

        let mark = try XCTUnwrap(BackupService.parseCSV(csv).first)
        let calendar = Calendar.current
        let start = try XCTUnwrap(mark.startDate)
        let end = try XCTUnwrap(mark.endDate)
        XCTAssertEqual(calendar.component(.year, from: start), 1983)
        XCTAssertEqual(calendar.component(.month, from: start), 7)
        XCTAssertEqual(calendar.component(.day, from: start), 1)
        XCTAssertEqual(calendar.component(.day, from: end), 22)
    }

    func test_coordinateLessImportPerformance() throws {
        try XCTSkipUnless(BenchTiers.includes(.medium), "medium tier disabled for this run")
        let rows = (0..<200).map { index in
            index.isMultiple(of: 2)
                ? "Salzburg,Österreich,1983-07-01,1983-07-15"
                : "Ljubljana,Slowenien,1983-07-16,1983-07-18"
        }
        let csv = (["city,country,arrival,departure"] + rows)
            .joined(separator: "\n").data(using: .utf8)!
        let parsed = BackupService.parseCSV(csv)
        var resolved = BackupService.LocationResolution(
            marks: [], resolvedCoordinates: 0, unresolvedCoordinates: 0)
        Bench.measure("import.resolveNames@medium", op: "import.resolveNames",
                      tier: .medium, iterations: 5, warmup: 1) {
            resolved = BackupService.resolveImportedLocations(parsed)
        }
        XCTAssertEqual(resolved.resolvedCoordinates, 200)
        XCTAssertEqual(resolved.unresolvedCoordinates, 0)
    }

    /// Minimum-photo-count filtering over a resolve output. Zero thresholds short-circuit the
    /// whole pass, so real thresholds are set for the measurement (UserDefaults-backed:
    /// restored afterwards).
    func test_applyMinCounts() throws {
        try XCTSkipUnless(BenchTiers.includes(.medium), "medium tier disabled for this run")
        CountryGeometryStore.shared.loadIfNeeded()
        CountryGeometryStore.shared.loadStatesIfNeeded()

        let saved = RecordSettings.minCounts
        RecordSettings.setMinCount(.country, 2)
        RecordSettings.setMinCount(.region, 3)
        RecordSettings.setMinCount(.city, 5)
        RecordSettings.setMinCount(.airport, 2)
        defer { RecordSettings.minCounts = saved }

        let locales = ImportEngine.resolve(Self.fixtureInferredPlaces(count: 400))
        XCTAssertFalse(locales.isEmpty, "setup resolve should produce locales")
        var filtered: [ResolvedLocale] = []
        Bench.measure("import.applyMinCounts@medium", tier: .medium, iterations: 50, batch: 100) {
            filtered = ImportEngine.applyMinCounts(locales)
        }
        XCTAssertGreaterThan(filtered.count, 0, "thresholds should keep well-photographed places")
        XCTAssertLessThan(filtered.count, locales.count, "thresholds should drop thin places")
    }

    /// The full gazetteer expansion of parsed places (nearest city + region/country lookups +
    /// the polygon border and state fixes + the nearby-airport check).
    func test_resolve() {
        CountryGeometryStore.shared.loadIfNeeded()
        CountryGeometryStore.shared.loadStatesIfNeeded()
        let sizes: [(BenchFixtures.Tier, Int, Int)] = [(.small, 100, 10), (.medium, 400, 5)]
        for (tier, count, iterations) in sizes where BenchTiers.includes(tier) {
            let places = Self.fixtureInferredPlaces(count: count)
            var resolved: [ResolvedLocale] = []
            Bench.measure("import.resolve@\(tier.rawValue)", op: "import.resolve", tier: tier,
                          iterations: iterations, warmup: 1) {
                resolved = ImportEngine.resolve(places)
            }
            XCTAssertGreaterThan(resolved.filter { $0.kind == .country }.count, 5,
                                 "the anchor spread should resolve to many countries")
            XCTAssertTrue(resolved.contains { $0.kind == .city },
                          "city-kind places should resolve to city locales")
        }
    }

    /// Per-photo polygon region binning (the country/region half of the photo-map rebuild,
    /// memoized on a ~2 km grid).
    func test_resolvePhotoRegions() throws {
        try XCTSkipUnless(BenchTiers.includes(.medium), "medium tier disabled for this run")
        CountryGeometryStore.shared.loadIfNeeded()
        CountryGeometryStore.shared.loadStatesIfNeeded()
        let points = Array(BenchFixtures.photoPoints(tier: .medium).prefix(5_000))
        var locales: [ResolvedLocale] = []
        Bench.measure("import.resolvePhotoRegions@medium", tier: .medium,
                      iterations: 3, warmup: 1) {
            locales = ImportEngine.resolvePhotoRegions(points)
        }
        XCTAssertGreaterThan(locales.filter { $0.kind == .country }.count, 10,
                             "the anchor spread should bin into many countries")
        XCTAssertGreaterThan(locales.filter { $0.kind == .region }.count, 10,
                             "the anchor spread should bin into many admin-1 regions")
        let countryPhotos = locales.filter { $0.kind == .country }.reduce(0) { $0 + $1.photoCount }
        XCTAssertGreaterThan(countryPhotos, points.count / 2,
                             "most photos should be attributed to a country")
    }

    /// City-kind inferred places jittered around the fixture anchors: what photo clusters look
    /// like when they reach the resolver (coordinate only, no country), deterministic.
    static func fixtureInferredPlaces(count: Int) -> [InferredPlace] {
        var rng = BenchFixtures.SplitMix64(seed: 0xBEEF_CAFE)
        let day: TimeInterval = 86_400
        var out: [InferredPlace] = []
        out.reserveCapacity(count)
        for i in 0..<count {
            let a = BenchFixtures.anchors[i % BenchFixtures.anchors.count]
            let lat = a.lat + rng.signedUnit() * 0.4
            let lon = a.lon + rng.signedUnit() * 0.4
            let first = BenchFixtures.baseDate.addingTimeInterval(-Double((i * 13) % 900) * day)
            out.append(InferredPlace(name: "", subtitle: "", kind: .city, countryISO2: nil,
                                     lat: lat, lon: lon, geoKey: ImportModel.geoKey(lat, lon),
                                     photoCount: 1 + (i * 7) % 40,
                                     firstDate: first, lastDate: first.addingTimeInterval(2 * day),
                                     days: [first]))
        }
        return out
    }
}
