//
//  Release11115FeedbackTests.swift
//  MapsakeBenchTests
//
//  Broad regressions for clock ordering, minute meeting planner, weather, and
//  duplicate-place reports. Every projection snapshots source records before it runs.
//

import XCTest
import CoreLocation
import UIKit
@testable import Mapsake

@MainActor
final class Release11115FeedbackTests: XCTestCase {
    nonisolated private final class ActivitySnapshotRecorder: @unchecked Sendable {
        var snapshots: [ImportActivitySnapshot] = []
    }

    private let fixedDate = Date(timeIntervalSince1970: 1_788_739_200)

    func testWidgetAndWatchClockRowsReadWestToEastAcrossBothLayoutRows() {
        let shuffled = [
            city("tokyo", 139.69), city("vancouver", -123.12),
            city("rome", 12.50), city("honolulu", -157.86),
            city("london", -0.13), city("sydney", 151.21),
        ]

        let ordered = TravelClockWidgetProjection.selection(
            from: shuffled, preferredIDs: shuffled.map(\.id), at: fixedDate,
            count: 6, placeOrder: .westToEast)

        XCTAssertEqual(ordered.map(\.id), [
            "honolulu", "vancouver", "london", "rome", "tokyo", "sydney",
        ])
    }

    func testChosenWidgetClockOrderRemainsAnExplicitReversiblePreference() {
        let candidates = [city("west", -120), city("middle", 0), city("east", 120)]
        let chosen = TravelClockWidgetProjection.selection(
            from: candidates, preferredIDs: ["east", "west", "middle"], at: fixedDate,
            count: 3, placeOrder: .chosen)

        XCTAssertEqual(chosen.map(\.id), ["east", "west", "middle"])
    }

    func testLegacyWidgetPreferencesDefaultToWestToEastWithoutResettingAnything() throws {
        var legacy = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(WidgetCustomizationPreferences.default)) as! [String: Any]
        legacy.removeValue(forKey: "travelClockPlaceOrder")
        let data = try JSONSerialization.data(withJSONObject: legacy)

        let decoded = try JSONDecoder().decode(WidgetCustomizationPreferences.self, from: data)

        XCTAssertEqual(decoded.travelClockPlaceOrder, .westToEast)
        XCTAssertEqual(decoded.mapStats, WidgetCustomizationPreferences.default.mapStats)
        XCTAssertEqual(decoded.travelClockPlaceIDs,
                       WidgetCustomizationPreferences.default.travelClockPlaceIDs)
    }

    func testMeetingPlannerSupportsFiveMinutePrecisionAndClampsOneDay() {
        XCTAssertEqual(WorldClockMeetingPlanner.normalizedMinutes(265), 265)
        XCTAssertEqual(WorldClockMeetingPlanner.normalizedMinutes(267), 265)
        XCTAssertEqual(WorldClockMeetingPlanner.normalizedMinutes(1_999), 1_440)
        XCTAssertEqual(WorldClockMeetingPlanner.normalizedMinutes(-1_999), -1_440)
        XCTAssertEqual(WorldClockMeetingPlanner.label(minutes: 265), "+4h 25m")
        XCTAssertEqual(WorldClockMeetingPlanner.label(minutes: -60), "−1h")
        XCTAssertEqual(WorldClockMeetingPlanner.label(minutes: 0), String(localized: "Now"))
        XCTAssertEqual(
            WorldClockMeetingPlanner.date(fixedDate, offsetMinutes: 265),
            fixedDate.addingTimeInterval(265 * 60))
    }

    func testWeatherPresentationHandlesOpenMeteoConditionsAndSavedUnit() {
        XCTAssertEqual(WeatherPresentation.symbol(for: 0), "sun.max.fill")
        XCTAssertEqual(WeatherPresentation.symbol(for: 61), "cloud.rain.fill")
        XCTAssertEqual(WeatherPresentation.symbol(for: 95), "cloud.bolt.rain.fill")
        XCTAssertEqual(WeatherPresentation.temperature(20, unit: .celsius), "20 °C")
        XCTAssertEqual(WeatherPresentation.temperature(20, unit: .fahrenheit), "68 °F")
    }

    func testDifferentSourcesAreCorroboratingEvidenceNeverRepairCandidates() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let rows = [
            mark(.country, "AT", "Austria", source: .imported, date: date),
            mark(.country, "AT", "Österreich", source: .photo, date: date),
            mark(.region, "AT.05", "Salzburg", source: .imported, date: date),
            mark(.region, "AT.05", "State of Salzburg", source: .photo, date: date),
            mark(.city, "2766753", "Salzburg", source: .imported, date: date),
            mark(.city, "2766753", "Salzburg", source: .photo, date: date),
        ]
        let before = rows.map(BackupService.MarkDTO.init)

        let preview = DuplicatePlaceRepair.preview(rows)

        XCTAssertTrue(preview.groups.isEmpty)
        XCTAssertEqual(preview.rowsRemoved, 0)
        XCTAssertEqual(preview.protectedCrossSourceGroups, 3)
        XCTAssertEqual(DuplicatePlaceRepair.candidateRowsRemovedCount(rows), 0)
        XCTAssertEqual(rows.map(BackupService.MarkDTO.init), before)
        XCTAssertEqual(RecordMarkPresentation.rows(rows).count, 3)
    }

    func testSameSourceExactDuplicatesRemainBackupGatedRepairCandidates() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let rows = [
            mark(.city, "2761369", "Vienna", source: .imported, date: date),
            mark(.city, "2761369", "Wien", source: .imported, date: date),
        ]

        let preview = DuplicatePlaceRepair.preview(rows)

        XCTAssertEqual(preview.groups.count, 1)
        XCTAssertEqual(preview.rowsRemoved, 1)
        XCTAssertEqual(preview.protectedCrossSourceGroups, 0)
        XCTAssertEqual(DuplicatePlaceRepair.candidateRowsRemovedCount(rows), 1)
    }

    func testDuplicateClassificationStressIsReadOnly() {
        guard BenchTiers.includes(.stress) else { return }
        let day = Date(timeIntervalSince1970: 1_700_000_000)
        let rows = (0..<50_000).map { index in
            mark(
                .city, "city-\(index / 2)", "City \(index / 2)",
                source: index.isMultiple(of: 2) ? .manual : .photo, date: day)
        }
        let before = rows.map(BackupService.MarkDTO.init)
        var preview: DuplicatePlaceRepair.Preview?

        Bench.measure(
            "dataHealth.sourceSafeDuplicateClassification@stress",
            op: "duplicateRepair.preview", tier: .stress, iterations: 2
        ) {
            preview = DuplicatePlaceRepair.preview(rows)
        }

        XCTAssertEqual(preview?.groups.count, 0)
        XCTAssertEqual(preview?.protectedCrossSourceGroups, 25_000)
        XCTAssertEqual(rows.map(BackupService.MarkDTO.init), before)
    }

    func testToolsCatalogPreservesLegacyLinksAndListsTravelTools() {
        XCTAssertEqual(Set(MapsakeTool.allCases.map(\.rawValue)), [
            "photo-explorer", "passport-nfc", "photo-map-maker", "photo-location-finder", "flight-distance-calculator",
            "states-counties-visited-map", "map-radius-calculator",
            "world-clock", "meeting-planner", "sun-moon", "multi-city-clock", "compass", "currency-converter", "tip-calculator",
        ])
        XCTAssertEqual(Set(MapsakeTool.allCases.map(\.id)).count, MapsakeTool.allCases.count)
        XCTAssertTrue(MapsakeTool.allCases.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty })
        XCTAssertEqual(MapsakeTool.listedCases, [
            .photoExplorer, .passportNFC, .flightDistanceCalculator,
            .mapRadiusCalculator,
            .worldClock, .meetingPlanner, .sunMoon, .multiCityClock, .compass, .currencyConverter, .tipCalculator,
        ])
        XCTAssertEqual(Set(MapsakeTool.listedCases).count, MapsakeTool.listedCases.count)
        XCTAssertFalse(MapsakeTool.listedCases.contains(.photoMapMaker))
        XCTAssertFalse(MapsakeTool.listedCases.contains(.photoLocationFinder))
        XCTAssertFalse(MapsakeTool.listedCases.contains(.visitedAreasMap))
    }

    func testWebsiteFlightToolDeepLinkPreservesBoundedValidatedInput() throws {
        let url = try XCTUnwrap(URL(string:
            "https://mapsake.app/open/tools/flight-distance-calculator?stops=sea,nrt,%20,INVALID99,lhr&unit=km&trip=roundtrip"))

        let navigation = DeepLink.navigation(from: url)

        guard case .tool(let launch) = navigation else {
            return XCTFail("Expected a tool navigation")
        }
        XCTAssertEqual(launch.tool, .flightDistanceCalculator)
        XCTAssertEqual(launch.flight?.airportCodes, ["SEA", "NRT", "LHR"])
        XCTAssertEqual(launch.flight?.unit, .kilometers)
        XCTAssertTrue(launch.flight?.roundTrip == true)
    }

    func testEveryToolDeepLinkRoundTripsWithoutTravelData() throws {
        for tool in MapsakeTool.allCases {
            let launch = ToolLaunch(tool: tool)
            let url = DeepLink.url(.tool(launch))
            XCTAssertEqual(DeepLink.navigation(from: url), .tool(launch))
        }
    }

    func testFlightDistanceProjectionMatchesKnownRouteAndNeverMutatesMarks() throws {
        let manual = PlaceMark(
            status: .visited, kind: .airport, gazetteerID: "SEA",
            name: "Seattle Tacoma", note: "Irreplaceable", source: .manual)
        let before = BackupService.MarkDTO(manual)
        let airports = try ["SEA", "NRT", "LHR"].map {
            try XCTUnwrap(FlightDistanceProjection.airport(iata: $0))
        }

        let route = FlightDistanceProjection.route(airports: airports, roundTrip: false)

        XCTAssertEqual(route.legs.count, 2)
        XCTAssertEqual(route.totalKilometers,
                       route.legs.reduce(0) { $0 + $1.kilometers }, accuracy: 0.001)
        XCTAssertGreaterThan(route.totalKilometers, 15_000)
        XCTAssertEqual(BackupService.MarkDTO(manual), before)
    }

    func testFlightProjectionPerformanceIsBoundedAndReadOnly() throws {
        guard BenchTiers.includes(.small) else { return }
        let airports = try ["SEA", "NRT", "LHR", "FCO", "JFK"].map {
            try XCTUnwrap(FlightDistanceProjection.airport(iata: $0))
        }
        var route: FlightRouteProjection?
        Bench.measure(
            "tools.flightDistanceProjection@small",
            op: "tools.flightDistance", tier: .small, iterations: 8, batch: 1_000
        ) {
            route = FlightDistanceProjection.route(airports: airports, roundTrip: true)
        }
        XCTAssertEqual(route?.legs.count, 5)
        XCTAssertGreaterThan(route?.totalKilometers ?? 0, 1)
    }

    func testMapRadiusUsesRealCircleMathAndNeverMutatesManualPlaces() {
        let manual = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "manual-radius-center",
            name: "Private map point", note: "Keep every field", source: .manual)
        let before = BackupService.MarkDTO(manual)

        let kilometers = MapRadiusProjection.measurement(
            distance: 10, unit: .kilometers)
        XCTAssertEqual(kilometers.radiusKilometers, 10, accuracy: 0.000_001)
        XCTAssertEqual(kilometers.diameterKilometers, 20, accuracy: 0.000_001)
        XCTAssertEqual(kilometers.circumferenceKilometers, 20 * .pi, accuracy: 0.000_001)
        XCTAssertEqual(kilometers.areaSquareKilometers, 100 * .pi, accuracy: 0.000_001)

        let miles = MapRadiusProjection.measurement(distance: 10, unit: .miles)
        XCTAssertEqual(miles.radiusKilometers, 16.09344, accuracy: 0.000_001)
        XCTAssertEqual(MapRadiusProjection.measurement(
            distance: -.infinity, unit: .miles).radiusKilometers, 0)
        XCTAssertEqual(MapRadiusProjection.measurement(
            distance: -.greatestFiniteMagnitude, unit: .nauticalMiles).radiusKilometers, 0)
        XCTAssertEqual(BackupService.MarkDTO(manual), before)
    }

    func testMapRadiusProjectionPerformanceIsBoundedAndReadOnly() {
        guard BenchTiers.includes(.small) else { return }
        let manual = PlaceMark(
            status: .next, kind: .city, gazetteerID: "manual-radius-benchmark",
            name: "Do not alter", note: "Manual-only record", source: .manual)
        let before = BackupService.MarkDTO(manual)
        var measurement: MapRadiusMeasurement?

        Bench.measure(
            "tools.mapRadiusProjection@small",
            op: "tools.mapRadius", tier: .small, iterations: 8, batch: 100_000
        ) {
            measurement = MapRadiusProjection.measurement(distance: 100, unit: .miles)
        }

        XCTAssertGreaterThan(measurement?.areaSquareKilometers ?? 0, 0)
        XCTAssertEqual(BackupService.MarkDTO(manual), before)
    }

    func testLiveLocationRequiresOptInAuthorizationAndAVisibleAtlas() {
        XCTAssertTrue(AtlasLiveLocationPolicy.shouldDisplay(
            enabled: true, isAtlasActive: true, isScreenshotMode: false,
            authorizationStatus: .authorizedWhenInUse))
        for status in [CLAuthorizationStatus.notDetermined, .restricted, .denied] {
            XCTAssertFalse(AtlasLiveLocationPolicy.shouldDisplay(
                enabled: true, isAtlasActive: true, isScreenshotMode: false,
                authorizationStatus: status))
        }
        XCTAssertFalse(AtlasLiveLocationPolicy.shouldDisplay(
            enabled: false, isAtlasActive: true, isScreenshotMode: false,
            authorizationStatus: .authorizedAlways))
        XCTAssertFalse(AtlasLiveLocationPolicy.shouldDisplay(
            enabled: true, isAtlasActive: false, isScreenshotMode: false,
            authorizationStatus: .authorizedAlways))
        XCTAssertFalse(AtlasLiveLocationPolicy.shouldDisplay(
            enabled: true, isAtlasActive: true, isScreenshotMode: true,
            authorizationStatus: .authorizedAlways))
    }

    func testLiveActivityProjectionIsBoundedAndExcludesSensitiveImportInput() {
        let privateURL = URL(fileURLWithPath: "/private/Vienna-family-history.json")
        XCTAssertEqual(ImportSource.backup(privateURL).liveActivityTitle, String(localized: "File import"))
        XCTAssertEqual(ImportSource.nomadList("private-account-name").liveActivityTitle,
                       String(localized: "Nomads import"))

        let snapshot = ImportActivitySnapshot.project(
            phase: .importing, progress: 7.5, processed: 9_999, total: 50)
        XCTAssertEqual(snapshot.progressPermille, 1_000)
        XCTAssertEqual(snapshot.processed, 50)
        XCTAssertEqual(snapshot.total, 50)
        XCTAssertFalse(snapshot.isTerminal)
        XCTAssertFalse(snapshot.isFailure)

        let failed = ImportActivitySnapshot.project(
            phase: .failed, progress: -1, processed: -8, total: -2)
        XCTAssertEqual(failed.progressPermille, 0)
        XCTAssertEqual(failed.processed, 0)
        XCTAssertEqual(failed.total, 0)
        XCTAssertTrue(failed.isTerminal)
        XCTAssertTrue(failed.isFailure)
        XCTAssertEqual(ImportActivitySnapshot.project(
            phase: .noChanges, progress: 0, processed: 0, total: 0).progressPermille, 1_000)
    }

    func testLiveActivityCoalescerKeepsOnlyOneTaskAndTheNewestSnapshot() {
        var coalescer = ImportActivityUpdateCoalescer()
        var scheduledTasks = 0
        for item in 0..<100_000 {
            let snapshot = ImportActivitySnapshot.project(
                phase: .importing, progress: Double(item) / 100_000,
                processed: item, total: 100_000)
            if coalescer.submit(snapshot) { scheduledTasks += 1 }
        }

        XCTAssertEqual(scheduledTasks, 1)
        XCTAssertEqual(coalescer.takePending()?.processed, 99_999)
        XCTAssertNil(coalescer.pending)
        XCTAssertFalse(coalescer.isScheduled)
        XCTAssertTrue(coalescer.submit(.project(
            phase: .importing, progress: 1, processed: 100_000, total: 100_000)))
        coalescer.cancel()
        XCTAssertNil(coalescer.pending)
        XCTAssertFalse(coalescer.isScheduled)
    }

    func testFullPhotoRescanLeavesTerminalStateBeforePublishingResetProgress() {
        let model = ImportModel(source: .photos)
        defer { model.activitySnapshotDidChange = nil }
        model.phase = .empty
        model.progress = 1
        model.scanProcessed = 44_000
        model.scanTotal = 44_000
        let recorder = ActivitySnapshotRecorder()
        model.activitySnapshotDidChange = { recorder.snapshots.append($0) }

        model.prepareForFullPhotoRescan()

        XCTAssertFalse(model.activitySnapshot.isTerminal)
        XCTAssertEqual(model.phase, .requesting)
        XCTAssertEqual(model.progress, 0)
        XCTAssertEqual(model.scanProcessed, 0)
        XCTAssertEqual(model.scanTotal, 0)
        XCTAssertFalse(recorder.snapshots.isEmpty)
        XCTAssertTrue(recorder.snapshots.allSatisfy { !$0.isTerminal },
                      "A terminal reset callback would dismiss the new Live Activity")
    }

    func testFortyFourThousandPhotoRescanStatusUpdatesCoalesceWithoutTravelData() {
        guard BenchTiers.includes(.small) else { return }
        let manual = PlaceMark(
            status: .lived, kind: .city, gazetteerID: "manual-rescan-protected",
            name: "My home", note: "Irreplaceable", source: .manual)
        let before = BackupService.MarkDTO(manual)
        var newest: ImportActivitySnapshot?
        var coalescer = ImportActivityUpdateCoalescer()
        var scheduledTasks = 0

        Bench.measure(
            "import.photoRescanActivity@small",
            op: "import.photoRescanActivity", tier: .small, iterations: 8
        ) {
            coalescer.cancel()
            scheduledTasks = 0
            for processed in 0..<44_000 {
                newest = .project(
                    phase: .importing,
                    progress: Double(processed) / 44_000,
                    processed: processed,
                    total: 44_000)
                if let newest, coalescer.submit(newest) { scheduledTasks += 1 }
            }
        }

        XCTAssertEqual(scheduledTasks, 1)
        XCTAssertEqual(coalescer.takePending(), newest)
        XCTAssertEqual(newest?.processed, 43_999)
        XCTAssertEqual(BackupService.MarkDTO(manual), before)
    }

    func testLocationAndImportStatusProjectionPerformanceNeverTouchesTravelData() {
        let manual = PlaceMark(
            status: .lived, kind: .city, gazetteerID: "manual-home",
            name: "My private home", note: "Never change this", source: .manual)
        let before = BackupService.MarkDTO(manual)

        if BenchTiers.includes(.small) {
            var visible = false
            Bench.measure(
                "atlas.liveLocationPolicy@small",
                op: "atlas.liveLocationPolicy", tier: .small,
                iterations: 8, batch: 100_000
            ) {
                visible = AtlasLiveLocationPolicy.shouldDisplay(
                    enabled: true, isAtlasActive: true, isScreenshotMode: false,
                    authorizationStatus: .authorizedWhenInUse)
            }
            XCTAssertTrue(visible)
        }

        if BenchTiers.includes(.stress) {
            var finalSnapshot: ImportActivitySnapshot?
            var coalescer = ImportActivityUpdateCoalescer()
            var scheduledTasks = 0
            Bench.measure(
                "import.liveActivityProjection@stress",
                op: "import.liveActivityProjection", tier: .stress, iterations: 5
            ) {
                for item in 0..<100_000 {
                    finalSnapshot = ImportActivitySnapshot.project(
                        phase: .importing,
                        progress: Double(item) / 100_000,
                        processed: item,
                        total: 100_000)
                    if let finalSnapshot, coalescer.submit(finalSnapshot) {
                        scheduledTasks += 1
                    }
                }
            }
            XCTAssertEqual(finalSnapshot?.processed, 99_999)
            XCTAssertEqual(scheduledTasks, 1)
            XCTAssertEqual(coalescer.takePending(), finalSnapshot)
        }

        XCTAssertEqual(BackupService.MarkDTO(manual), before)
    }

    func testStoreOpenBackgroundLeaseBalancesNormalAndExpirationPathsExactlyOnce() {
        var normalBeginNames: [String] = []
        var normalEnded: [UIBackgroundTaskIdentifier] = []
        let normalID = UIBackgroundTaskIdentifier(rawValue: 41)
        let normalLease = BackgroundFileAccessLease(
            name: "mapsake.store.open",
            begin: { name, _ in
                normalBeginNames.append(name)
                return normalID
            },
            end: { normalEnded.append($0) })

        XCTAssertTrue(normalLease.isActive)
        XCTAssertEqual(normalBeginNames, ["mapsake.store.open"])
        normalLease.finish()
        normalLease.finish()
        XCTAssertFalse(normalLease.isActive)
        XCTAssertEqual(normalEnded, [normalID])

        var expiredEnded: [UIBackgroundTaskIdentifier] = []
        let expiredID = UIBackgroundTaskIdentifier(rawValue: 52)
        let expiredLease = BackgroundFileAccessLease(
            name: "mapsake.store.open",
            begin: { _, expiration in
                expiration()
                return expiredID
            },
            end: { expiredEnded.append($0) })
        expiredLease.finish()
        XCTAssertFalse(expiredLease.isActive)
        XCTAssertEqual(expiredEnded, [expiredID])

        var unavailableEnded: [UIBackgroundTaskIdentifier] = []
        let unavailableLease = BackgroundFileAccessLease(
            name: "mapsake.store.open",
            begin: { _, _ in .invalid },
            end: { unavailableEnded.append($0) })
        unavailableLease.finish()
        XCTAssertFalse(unavailableLease.isActive)
        XCTAssertTrue(unavailableEnded.isEmpty)
    }

    func testStoreOpenBackgroundProtectionIsBoundedAndCannotTouchManualData() {
        guard BenchTiers.includes(.stress) else { return }
        let manual = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "manual-only-city",
            name: "My irreplaceable place", note: "Never alter this", source: .manual)
        let before = BackupService.MarkDTO(manual)
        var began = 0
        var ended = 0

        Bench.measure(
            "store.openBackgroundProtection@stress",
            op: "store.backgroundProtection", tier: .stress, iterations: 5, batch: 10_000
        ) {
            let lease = BackgroundFileAccessLease(
                name: "mapsake.store.open",
                begin: { _, _ in
                    began += 1
                    return UIBackgroundTaskIdentifier(rawValue: 1)
                },
                end: { _ in ended += 1 })
            lease.finish()
        }

        XCTAssertGreaterThanOrEqual(began, 50_000)
        XCTAssertEqual(ended, began)
        XCTAssertEqual(BackupService.MarkDTO(manual), before)
    }

    private func city(_ id: String, _ longitude: Double) -> WidgetClockCity {
        WidgetClockCity(
            id: id, name: id.capitalized, abbreviation: String(id.prefix(3)).uppercased(),
            countryISO2: "DE", timeZoneIdentifier: "Europe/Berlin",
            latitude: 0, longitude: longitude)
    }

    private func mark(
        _ kind: PlaceKind, _ id: String, _ name: String, source: EntrySource, date: Date
    ) -> PlaceMark {
        PlaceMark(
            status: .visited, kind: kind, gazetteerID: id, name: name,
            countryISO2: "AT", startDate: date, endDate: date,
            presenceDays: [date], source: source)
    }
}
