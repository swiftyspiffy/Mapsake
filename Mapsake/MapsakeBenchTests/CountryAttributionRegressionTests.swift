//
//  CountryAttributionRegressionTests.swift
//  MapsakeBenchTests
//

import XCTest
import CoreLocation
@testable import Mapsake

// Sort after GeometryBench so these full-geometry checks do not prewarm its cold-decode scenarios.
final class VaticanAttributionRegressionTests: XCTestCase {
    private let vatican = (lat: 41.90268, lon: 12.45414)

    func testVaticanCoordinateOverridesSurroundingItalianGeometry() {
        XCTAssertEqual(
            CountryAttributionResolver.resolve(lat: vatican.lat, lon: vatican.lon),
            CountryAttribution(iso2: "VA", regionCode: nil)
        )
    }

    func testVaticanAtlasOverlaySurvivesDisplaySimplification() {
        let store = CountryGeometryStore.shared
        store.loadIfNeeded()

        XCTAssertFalse(
            store.overlayRings(iso2: "VA").isEmpty,
            "display simplification must never erase a sovereign microstate"
        )
    }

    func testVaticanPhotoCreatesVaticanCountryWithoutItalianRegion() {
        let locales = ImportEngine.resolvePhotoRegions([
            LocatedPoint(lat: vatican.lat, lon: vatican.lon, date: .now,
                         city: nil, state: nil, country: nil)
        ])

        XCTAssertTrue(locales.contains { $0.kind == .country && $0.countryISO2 == "VA" })
        XCTAssertFalse(locales.contains { $0.kind == .region && $0.countryISO2 == "IT" })
    }

    func testNearbyRomeDoesNotBecomeVatican() {
        XCTAssertEqual(
            CountryAttributionResolver.resolve(lat: 41.8902, lon: 12.4922)?.iso2,
            "IT"
        )
    }

    func testAtlasAddChoicesIncludeVaticanCity() {
        let choices = AtlasView.atlasCities(
            latitude: vatican.lat,
            longitude: vatican.lon,
            choiceRadiusKm: 3,
            localeIdentifier: "en_US"
        )

        XCTAssertTrue(choices.contains { $0.place.countryISO2 == "VA" })
    }

    func testVaticanCityCountryNameNormalizesForBeenImports() {
        XCTAssertEqual(GazetteerService.shared.countryISO2(forName: "Vatican City"), "VA")
        XCTAssertEqual(GazetteerService.shared.countryISO2(forName: "Holy See"), "VA")
    }

    func testBeenSameNameCountriesAndCitiesKeepCountryFlagsAndCanonicalCities() throws {
        let text = """
        BEEN - Data export
        COUNTRIES VISITED (2)
        Vatican City
        Singapore
        CITIES VISITED (2)
        Vatican City, Vatican City
        Singapore, Singapore
        TRIPS (2)
        2024-01-02 to 2024-01-03 Vatican City, Vatican City
        2024-02-02 to 2024-02-03 Singapore, Singapore
        """
        let parsed = try XCTUnwrap(BackupService.parseBeenExport(Data(text.utf8)))
        let resolved = BackupService.resolveImportedLocations(parsed).marks
        let cities = resolved.filter { $0.kind == PlaceKind.city.rawValue }

        XCTAssertEqual(resolved.count, parsed.count, "resolution must never discard an import row")
        XCTAssertEqual(resolved.filter { $0.kind == PlaceKind.country.rawValue }
            .reduce(into: [String: String]()) { $0[$1.name] = $1.countryISO2 },
            ["Singapore": "SG", "Vatican City": "VA"])
        XCTAssertEqual(cities.first { $0.name == "Vatican City" }?.countryISO2, "VA")
        XCTAssertEqual(cities.first { $0.name == "Vatican City" }?.gazetteerID, "6691831")
        XCTAssertEqual(cities.first { $0.name == "Singapore" }?.countryISO2, "SG")
        XCTAssertEqual(cities.first { $0.name == "Singapore" }?.gazetteerID, "1880252")
    }

    func testDrawAreaResolverUnionsIndependentAreasWithoutDuplicates() {
        let sanFrancisco = square(latitude: 37.77, longitude: -122.42, radius: 0.35)
        let paris = square(latitude: 48.86, longitude: 2.35, radius: 0.35)
        let places = DrawPlacesResolver.places(inside: [sanFrancisco, paris])
        let countries = Set(places.filter { $0.kind == .country }.compactMap(\.countryISO2))

        XCTAssertTrue(countries.contains("US"))
        XCTAssertTrue(countries.contains("FR"))
        XCTAssertEqual(Set(places.map(\.id)).count, places.count)
    }

    func testOECProductFixtureDecodesAndRanksDeterministically() throws {
        let fixture = Data(#"""
        {"data":[
          {"HS2":"Machinery","Year":2024,"Trade Value":60},
          {"HS2":"Vehicles","Year":2024,"Trade Value":30},
          {"HS2":"Food","Year":2024,"Trade Value":10},
          {"HS2":"Invalid","Year":2024,"Trade Value":-1}
        ]}
        """#.utf8)
        let rows = try OECService.decodeProductRows(fixture)
        let summary = OECService.summarize(rows, limit: 2)

        XCTAssertEqual(summary.total, 100)
        XCTAssertEqual(summary.products.map(\.name), ["Machinery", "Vehicles"])
        XCTAssertEqual(summary.products.map(\.share), [0.6, 0.3])
        XCTAssertEqual(CountryCodes.iso3(fromISO2: "us"), "USA")
    }

    private func square(latitude: Double, longitude: Double, radius: Double)
        -> [CLLocationCoordinate2D] {
        [
            CLLocationCoordinate2D(latitude: latitude - radius, longitude: longitude - radius),
            CLLocationCoordinate2D(latitude: latitude - radius, longitude: longitude + radius),
            CLLocationCoordinate2D(latitude: latitude + radius, longitude: longitude + radius),
            CLLocationCoordinate2D(latitude: latitude + radius, longitude: longitude - radius),
        ]
    }
}
