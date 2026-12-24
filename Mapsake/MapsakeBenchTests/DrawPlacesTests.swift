//
//  DrawPlacesTests.swift
//  MapsakeBenchTests
//
//  Geometry, population, preference, and performance coverage for manual map drawing.
//

import XCTest
import CoreLocation
@testable import Mapsake

final class DrawPlacesResolverTests: XCTestCase {
    func testRepeatedVisitsInTheSameMonthShowDistinctExactDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let first = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2025, month: 4, day: 10)))
        let second = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2025, month: 4, day: 24)))

        let firstLabel = try XCTUnwrap(PlacesDateRange.string(first, first))
        let secondLabel = try XCTUnwrap(PlacesDateRange.string(second, second))

        XCTAssertNotEqual(firstLabel, secondLabel,
                          "repeat visits need their exact day, not one shared month label")
    }

    func testWhatsNewStartsFreshForANewMinorAndKeepsPriorPatchHistory() throws {
        let latest = try XCTUnwrap(WhatsNew.latest)
        let version = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let minor = version.split(separator: ".").prefix(2).joined(separator: ".")
        XCTAssertEqual(latest.id, minor)
        let announcedVersion = try XCTUnwrap(latest.patchVersion)
        XCTAssertNotEqual(announcedVersion.compare(version, options: .numeric), .orderedDescending,
                          "A fix-only patch may retain the preceding feature announcement")
        XCTAssertEqual(latest.presentationID, "\(minor):\(announcedVersion)")
        XCTAssertTrue(latest.patches.allSatisfy { $0.version?.hasPrefix("\(minor).") == true })
        let prior = WhatsNew.releases.dropFirst().filter {
            $0.patchVersion?.hasPrefix("1.10.") == true
        }
        let uniqueVersions = prior.compactMap(\.patchVersion).reduce(into: [String]()) {
            if !$0.contains($1) { $0.append($1) }
        }
        XCTAssertEqual(uniqueVersions,
                       ["1.10.9", "1.10.8", "1.10.7", "1.10.6", "1.10.5", "1.10.4", "1.10.3", "1.10.2", "1.10.1", "1.10.0"])
    }

    func testAreaPopulationThresholdKeepsCountryAndFiltersCities() {
        let sanFrancisco = square(latitude: 37.7749, longitude: -122.4194, radius: 0.35)
        let broad = DrawPlacesResolver.candidates(
            inside: [sanFrancisco], minimumPopulation: 500_000)
        let strict = DrawPlacesResolver.candidates(
            inside: [sanFrancisco], minimumPopulation: 1_000_000)

        XCTAssertTrue(broad.contains { $0.place.kind == .country && $0.place.countryISO2 == "US" })
        XCTAssertTrue(broad.contains { $0.place.kind == .city && $0.place.name == "San Francisco" })
        XCTAssertTrue(broad.filter { $0.place.kind == .city }
            .allSatisfy { ($0.population ?? 0) >= 500_000 })
        XCTAssertTrue(strict.contains { $0.place.kind == .country && $0.place.countryISO2 == "US" })
        XCTAssertFalse(strict.contains { $0.place.kind == .city && $0.place.name == "San Francisco" })
    }

    func testRouteReturnsPopulationRankedCitiesOnly() {
        let route = [
            CLLocationCoordinate2D(latitude: 37.7749, longitude: -122.4194),
            CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437),
        ]
        let candidates = DrawPlacesResolver.candidates(
            near: route, distanceKilometers: 100, minimumPopulation: 500_000)

        XCTAssertFalse(candidates.isEmpty)
        XCTAssertTrue(candidates.allSatisfy { $0.place.kind == .city })
        XCTAssertTrue(candidates.allSatisfy { ($0.population ?? 0) >= 500_000 })
        XCTAssertTrue(candidates.contains { $0.place.name == "Los Angeles" })
        XCTAssertTrue(candidates.contains { $0.place.name == "San Francisco" })
        let populations = candidates.compactMap(\.population)
        XCTAssertEqual(populations, populations.sorted(by: >))
    }

    func testDistanceToRouteUsesSegmentNotOnlyEndpoints() {
        let route = [
            CLLocationCoordinate2D(latitude: 0, longitude: 0),
            CLLocationCoordinate2D(latitude: 0, longitude: 10),
        ]
        let distance = DrawPlacesResolver.distanceKilometers(
            from: CLLocationCoordinate2D(latitude: 1, longitude: 5), to: route)
        XCTAssertEqual(distance, 111.2, accuracy: 0.8)
    }

    func testDistanceToRouteHandlesAntimeridian() {
        let route = [
            CLLocationCoordinate2D(latitude: 0, longitude: 179),
            CLLocationCoordinate2D(latitude: 0, longitude: -179),
        ]
        let distance = DrawPlacesResolver.distanceKilometers(
            from: CLLocationCoordinate2D(latitude: 0, longitude: 180), to: route)
        XCTAssertLessThan(distance, 0.01)
    }

    func testDistanceToDegenerateSegmentFallsBackToEndpoint() {
        let point = CLLocationCoordinate2D(latitude: 0, longitude: 0)
        let route = [point, point]
        let distance = DrawPlacesResolver.distanceKilometers(
            from: CLLocationCoordinate2D(latitude: 1, longitude: 0), to: route)
        XCTAssertEqual(distance, 111.2, accuracy: 0.8)
    }

    func testDrawPreferencesDefaultClampPersistAndReset() {
        let defaults = UserDefaults.standard
        let keys = [DrawPreferences.modeKey, DrawPreferences.routeStyleKey,
                    DrawPreferences.minimumPopulationKey, DrawPreferences.routeDistanceKey]
        let prior = Dictionary(uniqueKeysWithValues: keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            for key in keys {
                if let value = prior[key] ?? nil { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }

        DrawPreferences.reset()
        XCTAssertEqual(DrawPreferences.mode, .area)
        XCTAssertEqual(DrawPreferences.routeStyle, .freehand)
        XCTAssertEqual(DrawPreferences.minimumPopulation, 100_000)
        XCTAssertEqual(DrawPreferences.routeDistanceKilometers, 100)

        DrawPreferences.mode = .route
        DrawPreferences.routeStyle = .segments
        DrawPreferences.minimumPopulation = 250_000
        DrawPreferences.routeDistanceKilometers = 137
        XCTAssertEqual(DrawPreferences.mode, .route)
        XCTAssertEqual(DrawPreferences.routeStyle, .segments)
        XCTAssertEqual(DrawPreferences.minimumPopulation, 250_000)
        XCTAssertEqual(DrawPreferences.routeDistanceKilometers, 140)

        defaults.set(999, forKey: DrawPreferences.minimumPopulationKey)
        defaults.set(9_999, forKey: DrawPreferences.routeDistanceKey)
        XCTAssertEqual(DrawPreferences.minimumPopulation, 100_000)
        XCTAssertEqual(DrawPreferences.routeDistanceKilometers, 500)
    }

    func testDrawPreferencesStayOutOfSyncedFeaturePayload() throws {
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(SyncedFeatureSettings())) as? [String: Any])
        XCTAssertFalse(payload.keys.contains { $0.lowercased().contains("draw") })
    }

    func testAreaResolverPerformance() throws {
        guard BenchTiers.includes(.small) else { throw XCTSkip("small tier not requested") }
        let area = square(latitude: 37.7749, longitude: -122.4194, radius: 2)
        var resolved: [DrawPlaceCandidate] = []
        Bench.measure("draw.areaResolve@small", op: "draw.areaResolve", tier: .small,
                      iterations: 12, warmup: 1) {
            resolved = DrawPlacesResolver.candidates(inside: [area], minimumPopulation: 100_000)
        }
        XCTAssertFalse(resolved.isEmpty)
    }

    func testRouteResolverPerformance() throws {
        guard BenchTiers.includes(.medium) else { throw XCTSkip("medium tier not requested") }
        let route = interpolatedRoute(count: 100,
                                      start: (37.7749, -122.4194), end: (34.0522, -118.2437))
        var resolved: [DrawPlaceCandidate] = []
        Bench.measure("draw.routeResolve@medium", op: "draw.routeResolve", tier: .medium,
                      iterations: 8, warmup: 1) {
            resolved = DrawPlacesResolver.candidates(
                near: route, distanceKilometers: 100, minimumPopulation: 100_000)
        }
        XCTAssertFalse(resolved.isEmpty)
    }

    func testRouteResolverStressPerformance() throws {
        guard BenchTiers.includes(.stress) else { throw XCTSkip("stress tier not requested") }
        let route = (0..<1_000).map { index in
            let progress = Double(index) / 999
            return CLLocationCoordinate2D(
                latitude: -55 + progress * 110 + sin(progress * 30) * 3,
                longitude: -170 + progress * 340)
        }
        var count = 0
        Bench.measure("draw.routeResolve@stress", op: "draw.routeResolve", tier: .stress,
                      iterations: 3, warmup: 1) {
            count = DrawPlacesResolver.candidates(
                near: route, distanceKilometers: 500, minimumPopulation: 0).count
        }
        XCTAssertGreaterThan(count, 0)
        XCTAssertLessThanOrEqual(count, 500)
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

    private func interpolatedRoute(count: Int, start: (Double, Double), end: (Double, Double))
        -> [CLLocationCoordinate2D] {
        (0..<count).map { index in
            let progress = Double(index) / Double(max(1, count - 1))
            return CLLocationCoordinate2D(
                latitude: start.0 + (end.0 - start.0) * progress,
                longitude: start.1 + (end.1 - start.1) * progress)
        }
    }
}
