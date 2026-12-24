import XCTest
import SwiftData
import OSLog
import MapKit
@testable import Mapsake

@MainActor
final class Release1121Build93Tests: XCTestCase {
    func testZoomedOutPhotoRouteDiagnosticsDistinguishSourceFromVisibleGeometry() {
        let route = PhotoRouteSegment(
            id: "diagnostic-route",
            start: PhotoRouteCoordinate(latitude: 52.52, longitude: 13.405),
            end: PhotoRouteCoordinate(latitude: 53.55, longitude: 9.99),
            startDate: date(9, 10), endDate: date(9, 11), distanceMeters: 250_000)
        var parent = MapKitAtlasView(colorByCountry: [:], photoRouteSegments: [route])
        let map = MKMapView(frame: CGRect(x: 0, y: 0, width: 440, height: 600))
        map.setCamera(MKMapCamera(lookingAtCenter: .init(latitude: 52.52, longitude: 13.405),
            fromDistance: 42_000_000, pitch: 0, heading: 0), animated: false)
        let coordinator = parent.makeCoordinator()
        coordinator.map = map
        BenchProbe.shared.updatePhotoRoutes(sourceLegs: 0, visibleLegs: 0)
        coordinator.updatePhotoRoutes()
        XCTAssertEqual(BenchProbe.shared.atlasPhotoRouteSourceLegs, 1,
            "Zoom gating must not report a valid photo projection as an empty library")
        XCTAssertEqual(BenchProbe.shared.atlasPhotoRouteVisibleLegs, 0)
        parent.photoRouteSegments = []
        coordinator.parent = parent
        coordinator.updatePhotoRoutes()
        XCTAssertEqual(BenchProbe.shared.atlasPhotoRouteSourceLegs, 0)
        XCTAssertEqual(BenchProbe.shared.atlasPhotoRouteVisibleLegs, 0)
    }

    private func date(_ month: Int, _ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!
    }

    func testLegacySavedTripCannotConsumeLaterVisitAtTheSameAirportOrCity() throws {
        // Regression: September photos appear in Travel Timeline, while saved Trips end
        // August 21. A durable place UUID can survive a rebuild and describe a later occurrence.
        let fixtures: [(String, PlaceKind, String)] = [
            ("San Francisco International Airport", .airport, "US"),
            ("Dublin", .city, "US"), ("Santa Cruz", .city, "US"),
            ("Frankfurt Airport", .airport, "DE"), ("Osaka", .city, "JP")
        ]
        for (name, kind, country) in fixtures {
            let stop = PlaceMark(status: .visited, kind: kind, name: name,
                countryISO2: country, startDate: date(9, 11), endDate: date(9, 11),
                note: "Keep the user's note", presenceDays: [date(9, 11)], photoCount: 3,
                source: .photo)
            for hidden in [false, true] {
                var saved = SavedTrip(stopIDs: [stop.id], title: "My August journey",
                    notes: "Keep title, dates, notes and membership", startDate: date(8, 7),
                    endDate: date(8, 21))
                saved.hiddenFromHistory = hidden
                let before = BackupService.MarkDTO(stop)
                let bytes = try JSONEncoder().encode(saved)
                let trips = Trip.assemble(marks: [stop], savedTrips: [saved])
                XCTAssertTrue(trips.contains { $0.saved == nil && $0.start == date(9, 11) }, name)
                XCTAssertEqual(trips.count, hidden ? 1 : 2, name)
                let companion = CrossPlatformExperienceProjection.recentTrips(
                    from: [stop], savedTrips: [CrossPlatformSavedTripInput(saved)])
                XCTAssertTrue(companion.contains { $0.startDate == date(9, 11) }, name)
                XCTAssertEqual(companion.count, hidden ? 1 : 2, name)
                XCTAssertEqual(BackupService.MarkDTO(stop), before)
                XCTAssertEqual(try JSONDecoder().decode(SavedTrip.self, from: bytes), saved)
            }
        }
    }

    func testCountryHeatmapHonorsExclusionsWithoutRemovingPhotoMetadata() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Synthetic photo stores are Simulator-only")
        let originalBlacklist = RecordSettings.blacklist
        PhotoMetadataStore.reset()
        PhotoCountIndex.reset()
        defer {
            RecordSettings.blacklist = originalBlacklist
            PhotoMetadataStore.reset()
            PhotoCountIndex.reset()
        }
        RecordSettings.blacklist = [:]
        let fixtures: [(String, Double, Double)] = [
            ("IR", 35.69, 51.39), ("RU", 55.75, 37.62),
            ("DE", 52.52, 13.405), ("JP", 35.68, 139.76)
        ]
        let payload = Dictionary(uniqueKeysWithValues: fixtures.map { code, lat, lon in
            ("immich:fixture-\(code)", PhotoMeta(lat: lat, lon: lon, date: date(9, 11),
                device: nil, altitude: nil, speed: nil, screenshot: false, edited: false))
        })
        _ = PhotoMetadataStore.merge(payload)
        XCTAssertEqual(Set(PhotoCountIndex.countsByCountry().keys), Set(fixtures.map(\.0)))
        for (code, _, _) in fixtures {
            // Swap one excluded country for another without changing the number of exclusions.
            RecordSettings.blacklist = ["country:\(code)": code]
            let counts = PhotoCountIndex.countsByCountry()
            XCTAssertNil(counts[code], "Excluded country \(code) must not color the heatmap")
            XCTAssertEqual(counts.values.reduce(0, +), 3)
            XCTAssertEqual(PhotoMetadataStore.load(), payload)
        }
        RecordSettings.blacklist = [:]
        XCTAssertEqual(PhotoCountIndex.countsByCountry().values.reduce(0, +), 4)
        RecordSettings.blacklist = ["continent:AS": "Asia"]
        XCTAssertNil(PhotoCountIndex.countsByCountry()["IR"])
        XCTAssertNil(PhotoCountIndex.countsByCountry()["JP"])
        XCTAssertEqual(PhotoCountIndex.countsByCountry()["DE"], 1)
        XCTAssertEqual(PhotoMetadataStore.load(), payload)
    }

    func testLegacyTripStillClaimsItsOwnOccurrenceIncludingTheLastDay() {
        for occurrence in [date(8, 7), date(8, 14), date(8, 21), date(8, 21).addingTimeInterval(3_600)] {
            let stop = PlaceMark(status: .visited, kind: .city, name: "Dublin", countryISO2: "US",
                startDate: occurrence, endDate: occurrence, note: "Keep",
                presenceDays: [occurrence], source: .photo)
            let saved = SavedTrip(stopIDs: [stop.id], title: "My saved journey", notes: "Keep",
                startDate: date(8, 7), endDate: date(8, 21))
            let before = BackupService.MarkDTO(stop)
            let trips = Trip.assemble(marks: [stop], savedTrips: [saved])
            XCTAssertEqual(trips.count, 1)
            XCTAssertEqual(trips.first?.saved?.id, saved.id)
            let companion = CrossPlatformExperienceProjection.recentTrips(
                from: [stop], savedTrips: [CrossPlatformSavedTripInput(saved)])
            XCTAssertEqual(companion.count, 1)
            XCTAssertEqual(companion.first?.id, saved.id.uuidString)
            XCTAssertEqual(BackupService.MarkDTO(stop), before)
        }
    }

    func testCountryHeatmapRefreshesSameCountCoordinateAndFilterEdits() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Synthetic photo stores are Simulator-only")
        let original = RecordSettings.blacklist
        let altitudeEnabled = RecordSettings.altitudeEnabled
        let maxAltitude = RecordSettings.maxAltitudeMeters
        PhotoMetadataStore.reset()
        PhotoCountIndex.reset()
        defer {
            RecordSettings.blacklist = original
            RecordSettings.altitudeEnabled = altitudeEnabled
            RecordSettings.maxAltitudeMeters = maxAltitude
            PhotoMetadataStore.reset()
            PhotoCountIndex.reset()
        }
        RecordSettings.blacklist = [:]
        RecordSettings.altitudeEnabled = false
        var photo = PhotoMeta(lat: 52.52, lon: 13.405, date: date(9, 11), device: nil,
            altitude: 500, speed: nil, screenshot: false, edited: false)
        _ = PhotoMetadataStore.merge(["immich:fixture-edit": photo])
        XCTAssertEqual(PhotoCountIndex.countsByCountry(), ["DE": 1])
        photo.lat = 35.68
        photo.lon = 139.76
        _ = PhotoMetadataStore.merge(["immich:fixture-edit": photo])
        XCTAssertEqual(PhotoCountIndex.countsByCountry(), ["JP": 1])
        RecordSettings.maxAltitudeMeters = 100
        RecordSettings.altitudeEnabled = true
        XCTAssertEqual(PhotoCountIndex.countsByCountry(), [:])
        XCTAssertEqual(PhotoMetadataStore.load()["immich:fixture-edit"], photo)
    }

    func testDiagnosticRowsYieldWithoutDroppingOrReorderingRecords() async {
        var ticks = 0
        let heartbeat = Task { @MainActor in
            while !Task.isCancelled { ticks += 1; await Task.yield() }
        }
        defer { heartbeat.cancel() }
        let rows = await ICloudSyncDiagnostics.rows(Array(0..<1_000)) {
            ["id": String($0), "note": "Keep \($0)"]
        }
        XCTAssertGreaterThan(ticks, 1, "Preparation must yield to UI work between batches")
        XCTAssertEqual(rows.compactMap { $0["id"] as? String }, (0..<1_000).map(String.init))
        XCTAssertEqual(rows.last?["note"] as? String, "Keep 999")
    }

    func testLogCollectionPredicateAndBufferRetainOnlyRequestedLatestEntries() {
        XCTAssertTrue(LogStore.predicate.evaluate(with: ["subsystem": Log.subsystem]))
        XCTAssertFalse(LogStore.predicate.evaluate(with: ["subsystem": "com.apple.unrelated"]))
        for limit in [0, 1, 7, 600] {
            var buffer = LogStore.EntryBuffer(limit: limit)
            for index in 0..<2_000 {
                buffer.append(.init(date: Date(timeIntervalSince1970: Double(index)),
                    level: "error", category: "fixture", message: "Keep \(index)"))
            }
            XCTAssertEqual(buffer.entries.count, limit)
            XCTAssertEqual(buffer.entries.map(\.message),
                ((2_000 - limit)..<2_000).map { "Keep \($0)" })
        }
    }

    func testFilteredOSLogRetrievalStillIncludesRealMapsakeErrors() async throws {
        let marker = "diagnostic-fixture-\(UUID().uuidString)"
        Log.app.error("\(marker, privacy: .public)-mapsake")
        let unrelated = Logger(subsystem: "com.mapsake.bench.unrelated", category: "fixture")
        unrelated.error("\(marker, privacy: .public)-unrelated")
        var entries: [LogStore.Entry] = []
        for _ in 0..<10 {
            try await Task.sleep(for: .milliseconds(100))
            entries = await Task.detached(priority: .utility) {
                LogStore.recent(limit: 600, sinceMinutes: 2)
            }.value
            if entries.contains(where: { $0.message.contains(marker + "-mapsake") }) { break }
        }
        XCTAssertTrue(entries.contains { $0.message.contains(marker + "-mapsake") },
            "Filtering in OSLogStore must retain actual app errors, not just satisfy a mocked predicate")
        XCTAssertFalse(entries.contains { $0.message.contains(marker + "-unrelated") })
        XCTAssertLessThanOrEqual(entries.count, 600)
    }

    func testReadOnlyLocalDiagnosticsPreserveManualRecordsAndStoredDates() async throws {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Synthetic store is Simulator-only")
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let profile = Profile(displayName: "Synthetic diagnostic fixture")
        context.insert(profile)
        let days = (0..<100).map { date(1, 1).addingTimeInterval(Double($0) * 86400) }
        let marks = (0..<400).map { index in
            PlaceMark(status: .visited, kind: .city, gazetteerID: "fixture:\(index)",
                name: "Manual place \(index)", countryISO2: "DE", startDate: days.first,
                endDate: days.last, note: "Keep note \(index)", presenceDays: days,
                photoCount: 0, source: .manual)
        }
        for mark in marks { context.insert(mark) }
        try context.save()
        let controller = MarkController()
        controller.configure(context: context, profile: profile)
        BenchWorld.retain((container, controller))
        let before = marks.map(BackupService.MarkDTO.init)
        var errors: [[String: Any]] = []
        let report = await ICloudSyncDiagnostics.entitySnapshot(marks: controller,
            context: context, errors: &errors)
        let section = try XCTUnwrap(report["placeMarks"] as? [String: Any])
        let records = try XCTUnwrap(section["records"] as? [[String: Any]])
        XCTAssertEqual(records.count, marks.count)
        XCTAssertEqual(records.reduce(0) { $0 + (($1["presenceDays"] as? [String])?.count ?? 0) }, 40_000)
        XCTAssertTrue(errors.isEmpty)
        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlaceMark>()), 400)
        XCTAssertEqual(profile.displayName, "Synthetic diagnostic fixture")
    }

    func testHeatmapPresentationReusesThenRefreshesSameCountManualEdits() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let profile = Profile(displayName: "Synthetic heatmap fixture")
        let mark = PlaceMark(status: .visited, kind: .country, name: "Germany", countryISO2: "DE",
            startDate: date(8, 7), endDate: date(8, 21), note: "Keep", presenceDays: [date(8, 7)], source: .manual)
        context.insert(profile); context.insert(mark)
        try context.save()
        let controller = MarkController()
        controller.configure(context: context, profile: profile)
        BenchWorld.retain((container, controller))
        let cache = DataMapPresentationCache()
        let before = BackupService.MarkDTO(mark)
        for _ in 0..<100 {
            XCTAssertEqual(cache.presentation(marks: controller, metric: .time).values, ["DE": 1])
        }
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
        mark.presenceDays.append(date(8, 8))
        try context.save()
        controller.reload()
        XCTAssertEqual(cache.presentation(marks: controller, metric: .time).values, ["DE": 2])
        XCTAssertEqual(mark.note, "Keep")
    }
}
