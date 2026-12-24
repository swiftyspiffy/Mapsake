//
//  Release11112Tests.swift
//  MapsakeBenchTests
//
//  Photo Route renderer, trip grouping, globe support, and complete widget-city regressions.
//

import XCTest
import MapKit
@testable import Mapsake

final class Release11112Tests: XCTestCase {
    func testMapsakeLinksPreserveExistingShortcutsAndOAuthRouting() throws {
        let url = DeepLink.url(.memories)
        XCTAssertEqual(url.absoluteString, "mapsake://memories")
        for scheme in ["mapsake", "vln", "MAPSAKE", "VLN"] {
            let link = try XCTUnwrap(URL(string: "\(scheme)://memories"))
            XCTAssertEqual(DeepLink.navigation(from: link), .memories)
        }
        XCTAssertNil(DeepLink.navigation(from: try XCTUnwrap(URL(string: "other://memories"))))
        XCTAssertFalse(DeepLink.isYandexOAuth(try XCTUnwrap(URL(string: "mapsake://oauth/yandex"))))
        XCTAssertTrue(DeepLink.isYandexOAuth(try XCTUnwrap(URL(string: "vln://oauth/yandex"))))
    }

    func testExactPlaceAndTripSearchDestinationsRoundTripWithoutLosingUUIDs() {
        let placeID = UUID()
        let tripID = UUID()
        XCTAssertEqual(
            DeepLink.navigation(from: DeepLink.url(.placeRecord(placeID))),
            .placeRecord(placeID))
        XCTAssertEqual(
            DeepLink.navigation(from: DeepLink.url(.trip(tripID))),
            .trip(tripID))
    }

    @MainActor
    func testPhotoRouteRendererInitializesWithoutStoredPropertyTrap() throws {
        var coordinates = [
            CLLocationCoordinate2D(latitude: 42.3314, longitude: -83.0458),
            CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437),
        ]
        let overlay = PhotoRouteOverlay(coordinates: &coordinates, count: coordinates.count)
        overlay.routeKey = "detroit-to-los-angeles"
        overlay.tint = .systemPurple
        overlay.routeStyle = PhotoRouteStyle(
            lineStyle: .dashed, arrowStyle: .chevron, labelStyle: .distance,
            maximumGap: .oneWeek, maximumLegDistanceMeters: 100_000,
            colorHex: "#AF52DEFF",
            directionShading: true, lineWidth: 4)

        let renderer = PhotoRouteRenderer(route: overlay)

        XCTAssertTrue(renderer.overlay === overlay)
        XCTAssertEqual(renderer.lineWidth, 4)
        XCTAssertEqual(renderer.lineDashPattern, [10, 7])
        XCTAssertEqual(overlay.routeKey, "detroit-to-los-angeles")
    }

    func testPhotoRoutesAreSupportedOn2DAnd3DAtlasButNotSpecialLayers() {
        XCTAssertTrue(PhotoRouteVisibility.isEnabled(true, on: .standardMap))
        XCTAssertTrue(PhotoRouteVisibility.isEnabled(true, on: .globe))
        XCTAssertFalse(PhotoRouteVisibility.isEnabled(true, on: .specialMode))
        XCTAssertFalse(PhotoRouteVisibility.isEnabled(true, on: .maplight))
        XCTAssertFalse(PhotoRouteVisibility.isEnabled(false, on: .standardMap))
        XCTAssertFalse(PhotoRouteVisibility.isEnabled(false, on: .globe))
    }

    func testPhotoRouteDistanceDefaultsUseOneHundredPreferredUnitsAndPersistCanonically() throws {
        XCTAssertEqual(
            PhotoRouteDistancePolicy.defaultMaximumMeters(measurementSystem: .metric),
            100_000, accuracy: 0.001)
        XCTAssertEqual(
            PhotoRouteDistancePolicy.displayValue(
                meters: PhotoRouteDistancePolicy.defaultMaximumMeters(
                    measurementSystem: .imperial),
                measurementSystem: .imperial),
            100, accuracy: 0.001)

        let suiteName = "PhotoRouteDistancePolicyTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("imperial", forKey: "rec.units")
        XCTAssertEqual(PhotoRouteDistanceUnitSystem.preferred(from: defaults), .imperial)
        defaults.set("metric", forKey: "rec.units")
        XCTAssertEqual(PhotoRouteDistanceUnitSystem.preferred(from: defaults), .metric)

        XCTAssertEqual(
            PhotoRouteDistancePolicy.load(from: defaults, measurementSystem: .metric),
            100_000, accuracy: 0.001)
        PhotoRouteDistancePolicy.save(321_000, to: defaults)
        XCTAssertEqual(
            PhotoRouteDistancePolicy.load(from: defaults, measurementSystem: .imperial),
            321_000, accuracy: 0.001,
            "Changing display units must not change the saved physical cutoff")
        defaults.set("654000", forKey: PhotoRouteDistancePolicy.defaultsKey)
        XCTAssertEqual(
            PhotoRouteDistancePolicy.load(from: defaults, measurementSystem: .metric),
            654_000, accuracy: 0.001,
            "Numeric launch preferences must exercise the same persisted cutoff")
        defaults.set(Double.nan, forKey: PhotoRouteDistancePolicy.defaultsKey)
        XCTAssertEqual(
            PhotoRouteDistancePolicy.load(from: defaults, measurementSystem: .imperial),
            PhotoRouteDistancePolicy.defaultMaximumMeters(measurementSystem: .imperial),
            accuracy: 0.001)
    }

    func testMaximumDistanceSplitsTimeAndTripRoutesWithoutChangingPhotoMetadata() {
        let base = Date(timeIntervalSince1970: 1_735_689_600)
        let points = [
            PhotoRoutePoint(id: "a", latitude: 0, longitude: 0, date: base),
            PhotoRoutePoint(id: "b", latitude: 0, longitude: 0.5,
                            date: base.addingTimeInterval(3_600)),
            PhotoRoutePoint(id: "c", latitude: 0, longitude: 20,
                            date: base.addingTimeInterval(7_200)),
            PhotoRoutePoint(id: "d", latitude: 0, longitude: 20.5,
                            date: base.addingTimeInterval(10_800)),
        ]
        let before = points
        let maximum = 100_000.0
        let expected = ["a->b", "c->d"]

        XCTAssertEqual(
            PhotoRouteProjection.segments(
                points: points, maximumGap: 86_400, maximumLegMeters: maximum).map(\.id),
            expected)
        XCTAssertEqual(
            PhotoRouteProjection.segments(
                points: points,
                journeyWindows: [PhotoRouteJourneyWindow(
                    id: "trip", start: base, end: base.addingTimeInterval(86_400))],
                maximumLegMeters: maximum).map {
                    String($0.id.split(separator: ":", maxSplits: 1).last ?? "") },
            expected)
        XCTAssertEqual(points, before, "distance filtering must be a read-only projection")

        let exactDistance = PhotoRouteProjection.distanceMeters(
            latitude1: 0, longitude1: 0, latitude2: 0, longitude2: 0.5)
        XCTAssertEqual(PhotoRouteProjection.segments(
            points: Array(points.prefix(2)), maximumGap: 86_400,
            maximumLegMeters: exactDistance).count, 1)
        XCTAssertTrue(PhotoRouteProjection.segments(
            points: Array(points.prefix(2)), maximumGap: 86_400,
            maximumLegMeters: exactDistance - 1).isEmpty)
    }

    func testTripGroupingConnectsOnlyPhotosInsideTheSameExistingTrip() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = Date(timeIntervalSince1970: 1_735_689_600)
        let points = [
            PhotoRoutePoint(id: "paris", latitude: 48.8566, longitude: 2.3522,
                            date: day.addingTimeInterval(10 * 3_600)),
            PhotoRoutePoint(id: "berlin", latitude: 52.52, longitude: 13.405,
                            date: day.addingTimeInterval(2 * 86_400)),
            PhotoRoutePoint(id: "outside", latitude: 41.9028, longitude: 12.4964,
                            date: day.addingTimeInterval(8 * 86_400)),
            PhotoRoutePoint(id: "tokyo", latitude: 35.6762, longitude: 139.6503,
                            date: day.addingTimeInterval(20 * 86_400)),
            PhotoRoutePoint(id: "osaka", latitude: 34.6937, longitude: 135.5023,
                            date: day.addingTimeInterval(21 * 86_400)),
        ]
        let before = points
        let windows = [
            PhotoRouteJourneyWindow(
                id: "europe", start: day, end: day.addingTimeInterval(3 * 86_400)),
            PhotoRouteJourneyWindow(
                id: "japan", start: day.addingTimeInterval(20 * 86_400),
                end: day.addingTimeInterval(22 * 86_400)),
        ]

        let segments = PhotoRouteProjection.segments(
            points: points, journeyWindows: windows, calendar: calendar)

        XCTAssertEqual(segments.map {
            String($0.id.split(separator: ":", maxSplits: 1).last ?? "")
        }, [
            "paris->berlin", "tokyo->osaka",
        ])
        XCTAssertFalse(segments.contains { $0.id.contains("outside") })
        XCTAssertEqual(points, before, "route projection must never alter photo metadata")
    }

    func testOverlappingTripWindowsUseNarrowestStableTripWithoutCrossingBoundaries() {
        let day = Date(timeIntervalSince1970: 1_735_689_600)
        let points = [
            PhotoRoutePoint(id: "a", latitude: 40, longitude: -75,
                            date: day.addingTimeInterval(2 * 86_400)),
            PhotoRoutePoint(id: "b", latitude: 41, longitude: -74,
                            date: day.addingTimeInterval(3 * 86_400)),
        ]
        let windows = [
            PhotoRouteJourneyWindow(
                id: "broad", start: day, end: day.addingTimeInterval(30 * 86_400)),
            PhotoRouteJourneyWindow(
                id: "focused", start: day.addingTimeInterval(86_400),
                end: day.addingTimeInterval(4 * 86_400)),
        ]

        XCTAssertEqual(
            PhotoRouteProjection.segments(points: points, journeyWindows: windows),
            PhotoRouteProjection.segments(points: points, journeyWindows: [windows[1]]))
    }

    func testClockCatalogResolvesDetroitLosAngelesAndSiblingCitiesInCallerOrder() {
        let requested = [
            "4990729", // Detroit
            "5368361", // Los Angeles
            "4887398", // Chicago, sibling US case
            "5128581", // New York, sibling US case
            "2950159", // Berlin, international sibling
        ]

        let cities = GazetteerService.shared.clockCities(cityIDs: requested)

        XCTAssertEqual(cities.map(\.place.rawID), requested)
        XCTAssertEqual(cities.map { normalizedISO2($0.place.countryISO2 ?? "") },
                       ["US", "US", "US", "US", "DE"])
        XCTAssertTrue(cities.allSatisfy {
            TimeZone(identifier: $0.timeZoneIdentifier) != nil
                && $0.place.latitude != nil && $0.place.longitude != nil
        })
    }

    func testUnmarkedCatalogSelectionsRemainAvailableToWidgetSnapshots() {
        let preferred = ["4990729", "5368361"]

        let snapshot = TravelClockWidgetProjection.snapshotCandidates(
            from: [], preferredIDs: preferred)
        let selected = TravelClockWidgetProjection.selection(
            from: snapshot, preferredIDs: preferred,
            at: Date(timeIntervalSince1970: 1_786_795_200), count: 2)

        XCTAssertEqual(Set(snapshot.map(\.id)), Set(preferred))
        XCTAssertEqual(Set(selected.map(\.id)), Set(preferred))
    }

    @MainActor
    func testExactJSONRegionRowsAreIdempotentAcrossGermanAndSiblingRegions() {
        let regions = [
            PlaceMark(
                status: .visited, kind: .region, gazetteerID: "DE.15",
                name: "Thüringen", countryISO2: "DE", regionCode: "DE.15",
                source: .imported),
            PlaceMark(
                status: .visited, kind: .region, gazetteerID: "DE.02",
                name: "Bayern", countryISO2: "DE", regionCode: "DE.02",
                source: .imported),
            PlaceMark(
                status: .visited, kind: .region, gazetteerID: "US.CA",
                name: "California", countryISO2: "US", regionCode: "US.CA",
                source: .imported),
        ]
        var incoming = regions.map(BackupService.MarkDTO.init)
        for index in incoming.indices { incoming[index].id = UUID() }

        let plan = BackupService.mergePlan(incoming, existing: regions)

        XCTAssertEqual(plan.summary.unchanged, regions.count)
        XCTAssertEqual(plan.summary.changed, 0)
        XCTAssertEqual(regions.map(\.name), ["Thüringen", "Bayern", "California"])
    }

    func testTripGroupedPhotoRouteProjectionPerformanceAtLargeLibraryScale() {
        guard BenchTiers.includes(.stress) else { return }
        let base = Date(timeIntervalSince1970: 1_735_689_600)
        var points: [PhotoRoutePoint] = []
        points.reserveCapacity(100_000)
        for index in 0..<100_000 {
            points.append(PhotoRoutePoint(
                id: "trip-photo-\(index)",
                latitude: 30 + Double(index % 1_000) * 0.0004,
                longitude: -120 + Double(index % 2_000) * 0.0004,
                date: base.addingTimeInterval(Double(index * 90))))
        }
        let end = points.last?.date ?? base
        let windows = stride(from: 0, to: 100, by: 1).map { index in
            let start = base.addingTimeInterval(
                end.timeIntervalSince(base) * Double(index) / 100)
            let finish = base.addingTimeInterval(
                end.timeIntervalSince(base) * Double(index + 1) / 100)
            return PhotoRouteJourneyWindow(id: "trip-\(index)", start: start, end: finish)
        }
        var count = 0
        let result = Bench.measure(
            "photoRoutes.tripProjection@stress", op: "photoRoutes.tripProjection",
            tier: .stress, iterations: 5, batch: 1
        ) {
            count = PhotoRouteProjection.segments(
                points: points, journeyWindows: windows,
                maximumLegMeters: 100_000).count
        }
        XCTAssertGreaterThan(count, 0)
        XCTAssertLessThanOrEqual(count, PhotoRouteProjection.maximumProjectedSegments)
        XCTAssertLessThan(result.p95, 900)
    }

    func testExactClockCatalogLookupPerformanceIsBounded() {
        guard BenchTiers.includes(.small) else { return }
        let ids = ["4990729", "5368361", "4887398", "5128581", "2950159"]
        var count = 0
        let result = Bench.measure(
            "worldClock.exactCatalogLookup@small", op: "worldClock.exactCatalogLookup",
            tier: .small, iterations: 15, batch: 1
        ) {
            count = GazetteerService.shared.clockCities(cityIDs: ids).count
        }
        XCTAssertEqual(count, ids.count)
        XCTAssertLessThan(result.p95, 25)
    }
}
