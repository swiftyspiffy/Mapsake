import CoreLocation
import SwiftData
import XCTest
@testable import Mapsake

@MainActor
final class TravelClockWidgetRegressionTests: XCTestCase {
    private let instant = Date(timeIntervalSince1970: 1_786_795_200)

    func testManualOnlyTravelClockProjectionIsReadOnlyAndExcludesNext() {
        let visited = city(
            "New York City", id: "5128581", country: "US",
            latitude: 40.7128, longitude: -74.0060, status: .visited)
        let lived = city(
            "Berlin", id: "2950159", country: "DE",
            latitude: 52.5200, longitude: 13.4050, status: .lived)
        let future = city(
            "Tokyo", id: "1850147", country: "JP",
            latitude: 35.6762, longitude: 139.6503, status: .next)
        let duplicate = city(
            "Berlin older", id: "2950159", country: "DE",
            latitude: 52.5200, longitude: 13.4050, status: .visited)
        duplicate.updatedAt = Date(timeIntervalSince1970: 100)
        lived.updatedAt = Date(timeIntervalSince1970: 200)
        let marks = [visited, lived, future, duplicate]
        let before = marks.map(BackupService.MarkDTO.init)

        let projected = TravelClockWidgetProjection.candidates(from: marks)

        XCTAssertEqual(projected.map(\.id).sorted(), ["2950159", "5128581"])
        XCTAssertEqual(projected.first { $0.id == "2950159" }?.name, "Berlin")
        XCTAssertEqual(projected.first { $0.id == "5128581" }?.abbreviation, "NYC")
        XCTAssertFalse(projected.contains { $0.countryISO2 == "JP" })
        XCTAssertTrue(marks.allSatisfy { $0.source == .manual && $0.photoCount == 0 })
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before,
                       "building widget clocks must not edit irreplaceable manual data")
    }

    func testTravelClockSelectionIsStableDistinctAndRotates() {
        let marks = [
            city("New York City", id: "5128581", country: "US", latitude: 40.7, longitude: -74.0),
            city("Toronto", id: "6167865", country: "CA", latitude: 43.7, longitude: -79.4),
            city("Berlin", id: "2950159", country: "DE", latitude: 52.5, longitude: 13.4),
            city("Tokyo", id: "1850147", country: "JP", latitude: 35.7, longitude: 139.7),
            city("Cape Town", id: "3369157", country: "ZA", latitude: -33.9, longitude: 18.4),
            city("Sydney", id: "2147714", country: "AU", latitude: -33.9, longitude: 151.2),
            city("Sao Paulo", id: "3448439", country: "BR", latitude: -23.6, longitude: -46.6),
        ]
        let candidates = TravelClockWidgetProjection.candidates(from: marks)

        let first = TravelClockWidgetProjection.selection(from: candidates, at: instant)
        let repeatSelection = TravelClockWidgetProjection.selection(from: candidates, at: instant)
        let nextRotation = TravelClockWidgetProjection.selection(
            from: candidates, at: instant.addingTimeInterval(6 * 3_600))

        XCTAssertEqual(first, repeatSelection)
        XCTAssertEqual(first.count, 3)
        XCTAssertEqual(Set(first.map(\.id)).count, first.count)
        XCTAssertNotEqual(first.map(\.id), nextRotation.map(\.id))
        XCTAssertGreaterThanOrEqual(Set(first.map(\.countryISO2)).count, 2)
    }

    func testTravelClockProjectionCapsSnapshotAndGracefullyHandlesNoCities() {
        let catalog = GazetteerService.shared.significantClockCities(limit: 160)
        let marks = catalog.map {
            city($0.place.name, id: $0.place.rawID, country: $0.place.countryISO2 ?? "",
                 latitude: $0.place.latitude ?? 0, longitude: $0.place.longitude ?? 0)
        }

        let candidates = TravelClockWidgetProjection.candidates(from: marks)

        XCTAssertEqual(candidates.count, TravelClockWidgetProjection.maximumCandidates)
        XCTAssertEqual(Set(candidates.map(\.id)).count, candidates.count)
        XCTAssertTrue(candidates.allSatisfy {
            TimeZone(identifier: $0.timeZoneIdentifier) != nil
                && (-90...90).contains($0.latitude)
                && (-180...180).contains($0.longitude)
        })
        XCTAssertTrue(TravelClockWidgetProjection.candidates(from: []).isEmpty)
        XCTAssertTrue(TravelClockWidgetProjection.selection(from: [], at: instant).isEmpty)
    }

    func testTravelClockTerminatorIsFiniteAndTracksTheSun() {
        let points = TravelClockWidgetProjection.terminator(at: instant)
        let later = TravelClockWidgetProjection.terminator(
            at: instant.addingTimeInterval(6 * 3_600))

        XCTAssertGreaterThanOrEqual(points.count, 181)
        XCTAssertTrue(points.allSatisfy {
            (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude)
        })
        XCTAssertNotEqual(points.map(\.latitude), later.map(\.latitude))
        XCTAssertEqual(points.first?.longitude, -180)
        XCTAssertEqual(points.last?.longitude, 180)
    }

    func testUnitedKingdomRemainsAFullCountryFillWithRegionDetailPresent() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Widget regression")
        let london = city(
            "London", id: "2643743", country: "GB",
            latitude: 51.5072, longitude: -0.1276)
        london.regionCode = "GB.ENG"
        let england = PlaceMark(
            status: .visited, kind: .region, gazetteerID: "GB.ENG",
            name: "England", countryISO2: "GB", source: .manual)
        london.profile = profile
        england.profile = profile
        context.insert(profile)
        context.insert(london)
        context.insert(england)
        try context.save()
        let controller = MarkController()
        controller.configure(context: context, profile: profile)
        BenchWorld.retain(controller)
        let before = try UserDataSnapshot.capture(context)
        let defaults = UserDefaults(suiteName: "group.org.example.Mapsake")
        let saved = defaults?.data(forKey: "snapshot")
        let appState = BenchWorld.appState
        let oldWorldwide = appState.statesWorldwide
        appState.statesWorldwide = true
        defer {
            appState.statesWorldwide = oldWorldwide
            if let saved { defaults?.set(saved, forKey: "snapshot") }
            else { defaults?.removeObject(forKey: "snapshot") }
        }

        WidgetExport.update(marks: controller, appState: appState, achievements: [])
        let export = try XCTUnwrap(WidgetExport.readForIntents())

        XCTAssertTrue(export.fillISO["visited"]?.contains("GB") == true,
                      "region detail must never subtract the rolled-up United Kingdom")
        XCTAssertTrue(export.stateISO["visited"]?.contains("GB.ENG") == true)
        XCTAssertTrue(export.clockCities.contains { $0.id == "2643743" })
        assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context))
    }

    func testPreviousWidgetSnapshotWithoutClockCitiesStillDecodes() throws {
        let defaults = UserDefaults(suiteName: "group.org.example.Mapsake")
        let saved = defaults?.data(forKey: "snapshot")
        defer {
            if let saved { defaults?.set(saved, forKey: "snapshot") }
            else { defaults?.removeObject(forKey: "snapshot") }
        }
        let previousSnapshot = Data(#"""
        {
          "colors":{"visited":"F59E33FF"},
          "fillISO":{"visited":["DE"]},
          "statedISO":{"visited":[]},
          "stateISO":{"visited":[]},
          "stats":{"visited":{"World":{"count":1,"total":195,"percent":1}}}
        }
        """#.utf8)
        defaults?.set(previousSnapshot, forKey: "snapshot")

        let decoded = try XCTUnwrap(WidgetExport.readForIntents())

        XCTAssertEqual(decoded.perLensCount["visited"], 1)
        XCTAssertEqual(decoded.fillISO["visited"], ["DE"])
        XCTAssertTrue(decoded.clockCities.isEmpty)
    }

    private func city(
        _ name: String, id: String, country: String, latitude: Double, longitude: Double,
        status: TravelStatus = .visited
    ) -> PlaceMark {
        PlaceMark(
            status: status, kind: .city, gazetteerID: id, name: name,
            latitude: latitude, longitude: longitude, countryISO2: country,
            photoCount: 0, source: .manual)
    }
}
