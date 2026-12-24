//
//  Release11116Tests.swift
//  MapsakeBenchTests
//
//  trip/Watch, calculator Atlas, and landmark regressions. The fixtures include
//  irreplaceable manual records and overlapping hierarchy rows so a presentation fix cannot
//  silently become a data rewrite or return the old inflated photo totals.
//

import XCTest
import UIKit
@testable import Mapsake

@MainActor
final class Release11116Tests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)

    func testWatchUsesSavedSplitTripsTitlesAndDistinctPhotoCounts() throws {
        let firstDay = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 6, day: 2, hour: 12)))
        let secondDay = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: firstDay))
        let berlin = mark("berlin", "Berlin", "DE", firstDay, photos: 9)
        let potsdam = mark("potsdam", "Potsdam", "DE", secondDay, photos: 7)
        // The hierarchy rows contain the same source photos. Summing these values was the Watch
        // overcount seen in this case.
        let germany = PlaceMark(
            status: .visited, kind: .country, gazetteerID: "DE", name: "Germany",
            countryISO2: "DE", startDate: firstDay, endDate: secondDay,
            photoCount: 16, source: .photo)
        let firstTrip = SavedTrip(
            stopIDs: [berlin.id], title: "Berlin weekend",
            startDate: firstDay, endDate: firstDay)
        let secondTrip = SavedTrip(
            stopIDs: [potsdam.id], title: "Potsdam gardens",
            startDate: secondDay, endDate: secondDay)
        let marks = [berlin, potsdam, germany]
        let trips = [firstTrip, secondTrip]
        let markBefore = marks.map(BackupService.MarkDTO.init)
        let tripBefore = trips
        let photos = [
            photo("first-a", firstDay), photo("first-b", firstDay),
            photo("second-a", secondDay), photo("second-b", secondDay),
            photo("second-c", secondDay),
        ]

        let summaries = CrossPlatformExperienceProjection.recentTrips(
            from: marks, savedTrips: trips.map(CrossPlatformSavedTripInput.init),
            photoAssets: photos)

        XCTAssertEqual(summaries.count, 2, "the saved split must not recombine on Watch")
        XCTAssertEqual(Set(summaries.map { $0.title }), ["Berlin weekend", "Potsdam gardens"])
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: summaries.map { ($0.title, $0.photoCount) }),
            ["Berlin weekend": 2, "Potsdam gardens": 3])
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), markBefore)
        XCTAssertEqual(trips, tripBefore)
    }

    func testHiddenSavedTripCannotReturnAsAnAutomaticWatchTrip() throws {
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 4, day: 8)))
        let manual = mark("private-trip", "Private stop", "CA", day, photos: 0, source: .manual)
        let hidden = SavedTrip(
            stopIDs: [manual.id], title: "Hidden", startDate: day, endDate: day,
            hiddenFromHistory: true)
        let before = BackupService.MarkDTO(manual)

        let summaries = CrossPlatformExperienceProjection.recentTrips(
            from: [manual], savedTrips: [CrossPlatformSavedTripInput(hidden)], photoAssets: [])

        XCTAssertTrue(summaries.isEmpty)
        XCTAssertEqual(BackupService.MarkDTO(manual), before)
    }

    func testAutomaticWatchPhotoFallbackUsesOneGeographyLevelNotHierarchySum() throws {
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 8, day: 20)))
        let city = mark("rome", "Rome", "IT", day, photos: 45)
        let region = PlaceMark(
            status: .visited, kind: .region, gazetteerID: "IT.07", name: "Lazio",
            countryISO2: "IT", regionCode: "IT.07", startDate: day, endDate: day,
            photoCount: 45, source: .photo)
        let country = PlaceMark(
            status: .visited, kind: .country, gazetteerID: "IT", name: "Italy",
            countryISO2: "IT", startDate: day, endDate: day,
            photoCount: 45, source: .photo)

        let summary = try XCTUnwrap(
            CrossPlatformExperienceProjection.recentTrips(from: [country, region, city]).first)

        XCTAssertEqual(summary.photoCount, 45)
    }

    func testTripPhotoCountProjectionDeduplicatesAndUsesInclusiveTripDays() throws {
        let first = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 7, day: 10, hour: 9)))
        let last = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: first))
        let after = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: last))
        let windows = [
            TripPhotoCountWindow(id: "summer", startDate: first, endDate: last),
            // A duplicate CloudKit sidecar id must neither trap nor count every photo twice.
            TripPhotoCountWindow(id: "summer", startDate: first, endDate: last),
        ]
        let photos = [
            photo("a", first), photo("a", first.addingTimeInterval(30)),
            photo("b", last.addingTimeInterval(8 * 3_600)), photo("outside", after),
            TripPhotoAsset(id: "undated", date: nil),
        ]

        let counts = TripPhotoCountProjection.counts(
            windows: windows, photoAssets: photos, calendar: calendar)

        XCTAssertEqual(counts["summer"], 2)
    }

    func testTripPhotoCountsScaleWithoutTouchingManualRecords() throws {
        guard BenchTiers.includes(.medium) else { return }
        let origin = try XCTUnwrap(calendar.date(from: DateComponents(year: 2020, month: 1, day: 1)))
        let windows = (0..<1_000).map { index -> TripPhotoCountWindow in
            let start = calendar.date(byAdding: .day, value: index * 3, to: origin)!
            let end = calendar.date(byAdding: .day, value: 4, to: start)!
            return TripPhotoCountWindow(id: "trip-\(index)", startDate: start, endDate: end)
        }
        let photos = (0..<82_000).map { index in
            photo("asset-\(index)", calendar.date(
                byAdding: .hour, value: index, to: origin)!)
        }
        let manual = mark("manual", "Manual place", "UA", origin, photos: 0, source: .manual)
        let before = BackupService.MarkDTO(manual)
        var counts: [String: Int] = [:]

        Bench.measure(
            "watch.tripPhotoCounts@medium", op: "trip.photoCounts", tier: .medium,
            iterations: 3
        ) {
            counts = TripPhotoCountProjection.counts(
                windows: windows, photoAssets: photos, calendar: calendar)
        }

        XCTAssertEqual(counts.count, windows.count)
        XCTAssertGreaterThan(counts.values.reduce(0, +), 0)
        XCTAssertEqual(BackupService.MarkDTO(manual), before)
    }

    func testLandmarkCatalogAddsOpenIconHighlightsWithoutChangingStablePlaceIDs() throws {
        let landmarks = FeaturedDestinationCatalog.destinations.filter {
            $0.kind == .worldHeritage && $0.landmarkIconName != nil
        }
        XCTAssertGreaterThanOrEqual(landmarks.count, 11)
        XCTAssertTrue(landmarks.contains { $0.name == "Eiffel Tower" })
        XCTAssertTrue(landmarks.contains { $0.name == "Statue of Liberty" })
        XCTAssertTrue(landmarks.contains { $0.name == "Sydney Opera House" })
        XCTAssertTrue(landmarks.allSatisfy {
            $0.place.rawID == "destination:\($0.id)"
        })
        XCTAssertTrue(landmarks.allSatisfy {
            FeaturedLandmarkIcon.allowedNames.contains($0.landmarkIconName ?? "")
        })
        XCTAssertTrue(landmarks.allSatisfy {
            guard let asset = $0.iconAssetName else { return false }
            return UIImage(named: asset) != nil
        }, "every catalog icon must be packaged in the application asset catalog")
    }

    func testPassportHighlightProjectionUnderstandsNamespacedDestinationIDs() throws {
        let landmark = try XCTUnwrap(FeaturedDestinationCatalog.destinations.first {
            $0.landmarkIconName != nil
        })
        let manual = PlaceMark(
            status: .visited, kind: .custom,
            gazetteerID: "destination:\(landmark.id)", name: landmark.name,
            latitude: landmark.latitude, longitude: landmark.longitude,
            countryISO2: landmark.countryISO2, note: "Keep this visit", source: .manual)
        let before = BackupService.MarkDTO(manual)

        let highlights = FeaturedDestinationHighlights.destinations(
            from: [manual], statuses: [.visited])

        XCTAssertEqual(highlights.map(\.id), [landmark.id])
        XCTAssertEqual(BackupService.MarkDTO(manual), before)
    }

    func testMapRadiusAtlasProjectionRejectsInvalidCentersAndKeepsFlatPresentation() {
        XCTAssertNil(MapRadiusAtlasProjection.make(
            latitude: 91, longitude: 0, measurement: .init(
                radiusKilometers: 10, diameterKilometers: 20,
                circumferenceKilometers: 20 * .pi, areaSquareKilometers: 100 * .pi)))
        let valid = MapRadiusAtlasProjection.make(
            latitude: 52.52, longitude: 13.405,
            measurement: MapRadiusProjection.measurement(distance: 100, unit: .kilometers))
        XCTAssertEqual(valid?.radiusMeters ?? -1, 100_000, accuracy: 0.001)
        XCTAssertTrue(valid?.usesFlatMap == true)
    }

    private func mark(
        _ id: String, _ name: String, _ country: String, _ day: Date, photos: Int,
        source: EntrySource = .photo
    ) -> PlaceMark {
        PlaceMark(
            status: .visited, kind: .city, gazetteerID: id, name: name,
            latitude: 50, longitude: 10, countryISO2: country,
            startDate: day, endDate: day,
            note: source == .manual ? "Irreplaceable manual data" : nil,
            photoCount: photos, source: source)
    }

    private func photo(_ id: String, _ date: Date) -> TripPhotoAsset {
        TripPhotoAsset(id: id, date: date)
    }
}
