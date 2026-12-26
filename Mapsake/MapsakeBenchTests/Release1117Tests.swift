//
//  Release1117Tests.swift
//  MapsakeBenchTests
//
//  Cross-platform parity, backward compatibility, user-data durability, and performance contracts
//  for the iPad, Mac, Apple TV, Apple Watch, iMessage, widget, Share, and App Intent surfaces.
//

import XCTest
@testable import Mapsake

@MainActor
final class Release1117Tests: XCTestCase {
    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func testCompanionProjectionIsReadOnlyAndKeepsManualOccurrencesSeparate() {
        let first = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            latitude: 52.52, longitude: 13.405, countryISO2: "DE",
            startDate: date(2024, 5, 3), endDate: date(2024, 5, 6),
            note: "Manual writing must survive", photoCount: 7, source: .manual)
        let second = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            latitude: 52.52, longitude: 13.405, countryISO2: "DE",
            startDate: date(2026, 7, 9), endDate: date(2026, 7, 10),
            note: "Separate return visit", photoCount: 0, source: .manual)
        let park = PlaceMark(
            status: .visited, kind: .custom, gazetteerID: "destination:de-museum-island",
            name: "Museum Island, Berlin", latitude: 52.52, longitude: 13.40,
            countryISO2: "DE", startDate: date(2026, 7, 9),
            note: "Never rewrite this", source: .manual)
        let marks = [first, second, park]
        let before = marks.map(BackupService.MarkDTO.init)

        let projection = CrossPlatformExperienceProjection.snapshot(from: marks)

        XCTAssertEqual(projection.recentTrips.count, 2)
        XCTAssertEqual(projection.featuredPlaces.map(\.name), ["Museum Island, Berlin"])
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
        XCTAssertEqual(first.note, "Manual writing must survive")
        XCTAssertEqual(second.note, "Separate return visit")
    }

    func testFeaturedProjectionIsBoundedAndDeterministicWithoutDeletingDuplicates() {
        let base = date(2026, 1, 1)
        var marks: [PlaceMark] = []
        for index in 0..<100 {
            let mark = PlaceMark(
                status: index.isMultiple(of: 2) ? .visited : .next,
                kind: .custom, gazetteerID: "destination:fixture-\(index)",
                name: "Park \(index)", latitude: Double(index % 80), longitude: Double(index),
                countryISO2: "US", startDate: base.addingTimeInterval(Double(index) * 86_400),
                source: .manual, updatedAt: base.addingTimeInterval(Double(index)))
            marks.append(mark)
        }
        let duplicate = PlaceMark(
            status: .next, kind: .custom, gazetteerID: "destination:fixture-99",
            name: "Park 99 updated", countryISO2: "US",
            startDate: base.addingTimeInterval(99 * 86_400),
            source: .manual, updatedAt: base.addingTimeInterval(500))
        marks.append(duplicate)

        let first = CrossPlatformExperienceProjection.featuredPlaces(from: marks)
        let second = CrossPlatformExperienceProjection.featuredPlaces(from: marks.reversed())

        XCTAssertEqual(first.count, CrossPlatformExperienceProjection.maximumFeaturedPlaces)
        XCTAssertEqual(first, second)
        XCTAssertTrue(first.contains { $0.name == "Park 99 updated" })
        XCTAssertEqual(marks.count, 101)
    }

    func testManualOnlyCompanionSnapshotGracefullyHandlesNoPhotos() {
        let manualVisit = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            latitude: 52.52, longitude: 13.405, countryISO2: "DE",
            startDate: date(2026, 6, 12), note: "Manual visit only", photoCount: 0,
            source: .manual)
        let manualNext = PlaceMark(
            status: .next, kind: .city, gazetteerID: "2643743", name: "London",
            latitude: 51.507, longitude: -0.128, countryISO2: "GB",
            startDate: date(2027, 4, 2), note: "Manual only", photoCount: 0,
            source: .manual)
        let before = [manualVisit, manualNext].map(BackupService.MarkDTO.init)

        let companion = CrossPlatformExperienceProjection.snapshot(from: [manualVisit, manualNext])
        let next = NextDestinationWidgetProjection.destinations(
            from: [manualVisit, manualNext], referenceDate: date(2026, 8, 21),
            locale: Locale(identifier: "en"))

        XCTAssertEqual(companion.recentTrips.count, 1)
        XCTAssertEqual(companion.recentTrips.first?.title, "Berlin")
        XCTAssertFalse(companion.recentTrips.flatMap(\.stopNames).contains("London"))
        XCTAssertTrue(companion.featuredPlaces.isEmpty)
        XCTAssertEqual(next.first?.countryISO2, "GB")
        XCTAssertEqual([manualVisit, manualNext].map(BackupService.MarkDTO.init), before)
    }

    func testNewAtlasDeepLinksRoundTripForCommandsAndAppIntents() {
        let values: [AppNavigation] = [.maplight, .timeZones, .parks, .record]
        for value in values {
            XCTAssertEqual(DeepLink.navigation(from: DeepLink.url(value)), value)
        }
        XCTAssertEqual(DeepLink.navigation(from: URL(string: "vln://atlas/time-zones")!), .timeZones)
        XCTAssertEqual(DeepLink.navigation(from: URL(string: "vln://atlas/parks")!), .parks)
        XCTAssertEqual(DeepLink.navigation(from: URL(string: "vln://record")!), .record)
    }

    func testHostedCandidateUsesCurrentReleaseVersion() {
        XCTAssertEqual(
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            "1.24.0")
        XCTAssertEqual(
            Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
            Bundle(for: Self.self).object(forInfoDictionaryKey: "CFBundleVersion") as? String)
    }

    func testEnergyPolicyReducesAndThenStopsOptionalMotion() {
        XCTAssertEqual(AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .nominal, lowPower: false, timeZones: false), 1)
        XCTAssertEqual(AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .nominal, lowPower: false, timeZones: true), 1)
        XCTAssertEqual(AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .nominal, lowPower: true, timeZones: false), 1)
        XCTAssertEqual(AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .nominal, lowPower: true, timeZones: true), 1)
        XCTAssertEqual(AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .fair, lowPower: false, timeZones: false), 1)
        XCTAssertEqual(AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .fair, lowPower: false, timeZones: true), 1)
        XCTAssertEqual(AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .serious, lowPower: false, timeZones: false), 0)
        XCTAssertEqual(AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .critical, lowPower: false, timeZones: false), 0)
        XCTAssertLessThan(
            AppEnergyPolicy.diagnosticFramesPerSecond(thermal: .nominal, lowPower: false),
            60)
        XCTAssertLessThan(
            AppEnergyPolicy.sceneFramesPerSecond(thermal: .critical, lowPower: false),
            AppEnergyPolicy.sceneFramesPerSecond(thermal: .nominal, lowPower: false))
    }

    func testThermalFeedbackAlwaysIncludesPerformanceButNotLogsOrTravelData() {
        XCTAssertTrue(FeedbackView.shouldIncludePerformance(
            category: .thermal, includeLogs: false))
        XCTAssertFalse(FeedbackView.shouldIncludePerformance(
            category: .bug, includeLogs: false))
        XCTAssertTrue(FeedbackView.shouldIncludePerformance(
            category: .bug, includeLogs: true))
        XCTAssertEqual(FeedbackView.Category.thermal.rawValue, "Phone Getting Hot")
    }

    func testPerformanceSnapshotSchemaHasNoTravelRecordPayload() throws {
        let json = PerformanceMonitor.shared.snapshotJSON()
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let allowed = Set([
            "schema", "generatedAt", "processStart", "device", "live", "launch", "data",
            "events", "samples", "frames", "ops", "recentOps", "recentSlowOps", "metricKit",
        ])
        XCTAssertTrue(Set(object.keys).isSubset(of: allowed))
        let counts = try XCTUnwrap(object["data"] as? [String: Any])
        XCTAssertTrue(counts.values.allSatisfy { $0 is NSNumber })
        for forbidden in ["marks", "locations", "photos", "passports", "friends", "trips"] {
            XCTAssertNil(object[forbidden])
        }
    }

    func testFavoriteWorldClockOrderingIsReadOnlyAndKeepsLegacyPreferences() {
        let berlin = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            latitude: 52.52, longitude: 13.405, countryISO2: "DE", note: "Keep me",
            source: .manual)
        let tokyo = PlaceMark(
            status: .lived, kind: .city, gazetteerID: "1850147", name: "Tokyo",
            latitude: 35.68, longitude: 139.69, countryISO2: "JP", note: "Keep me too",
            source: .manual)
        let sydney = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2147714", name: "Sydney",
            latitude: -33.87, longitude: 151.21, countryISO2: "AU", source: .manual)
        let marks = [berlin, tokyo, sydney]
        let before = marks.map(BackupService.MarkDTO.init)
        let entries = WorldClockEngine.entries(from: marks)

        let ordered = WorldClockFavorites.ordered(
            entries, favoriteIDs: ["1850147", "stale", "2950159", "1850147"],
            query: "", locale: Locale(identifier: "de_DE"), favoriteOrder: .pinned)

        XCTAssertEqual(ordered.prefix(2).map(\.id), ["1850147", "2950159"])
        XCTAssertEqual(WorldClockFavorites.normalized(
            ["1850147", "", "1850147", "2950159"]), ["1850147", "2950159"])
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
        XCTAssertEqual(berlin.note, "Keep me")
        XCTAssertEqual(tokyo.note, "Keep me too")
    }

    func testParksInventoryCountsEachMarkedCatalogPlaceOncePerLens() {
        let visited = PlaceMark(
            status: .visited, kind: .custom, gazetteerID: "destination:de-museum-island",
            name: "Museum Island", countryISO2: "DE", source: .manual)
        let visitedDuplicate = PlaceMark(
            status: .visited, kind: .custom, gazetteerID: "destination:de-museum-island",
            name: "Museum Island duplicate", countryISO2: "DE", source: .manual)
        let next = PlaceMark(
            status: .next, kind: .custom, gazetteerID: "destination:us-yellowstone",
            name: "Yellowstone", countryISO2: "US", source: .manual)
        let ordinary = PlaceMark(
            status: .visited, kind: .custom, gazetteerID: "custom-place",
            name: "A custom place", source: .manual)
        let values = [visited, visitedDuplicate, next, ordinary]
        let before = values.map(BackupService.MarkDTO.init)

        XCTAssertEqual(FeaturedDestinationInventory.count(in: values, status: .visited), 1)
        XCTAssertEqual(FeaturedDestinationInventory.count(in: values, status: .next), 1)
        XCTAssertEqual(FeaturedDestinationInventory.count(in: values, status: .lived), 0)
        XCTAssertEqual(values.map(BackupService.MarkDTO.init), before)
    }

    func test_crossPlatformProjectionPerformance() {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let world = BenchWorld.seededMarks(tier: tier)
            var projected = CrossPlatformExperienceSnapshot(recentTrips: [], featuredPlaces: [])
            let iterations = tier == .stress ? 3 : 10
            Bench.measure(
                "platform.snapshotProjection@\(tier.rawValue)",
                op: "platform.snapshotProjection", tier: tier, iterations: iterations
            ) {
                projected = CrossPlatformExperienceProjection.snapshot(from: world.marks.marks)
            }
            XCTAssertLessThanOrEqual(projected.recentTrips.count, world.marks.marks.count)
            XCTAssertLessThanOrEqual(
                projected.featuredPlaces.count,
                CrossPlatformExperienceProjection.maximumFeaturedPlaces)
        }
    }
}
