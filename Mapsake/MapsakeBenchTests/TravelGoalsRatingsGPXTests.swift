import XCTest
import SwiftData
@testable import Mapsake

@MainActor
final class TravelGoalsRatingsGPXTests: XCTestCase {
    // Same optimized isolated-deinit workaround as ImportTemplateTests; production uses its singleton.
    private static var retainedStores: [ImportTemplateStore] = []
    private func gpx(_ body: String) -> Data { Data("<gpx version=\"1.1\" xmlns=\"http://www.topografix.com/GPX/1/1\">\(body)</gpx>".utf8) }
    func testGPXWaypointsRoutesAndTracksRetainCoordinatesAndDates() throws {
        let data = gpx("<wpt lat=\"48.8566\" lon=\"2.3522\"><name>Paris</name><time>2026-01-02T10:00:00Z</time></wpt><rte><rtept lat=\"35.6762\" lon=\"139.6503\"/></rte><trk><trkseg><trkpt lat=\"-33.8688\" lon=\"151.2093\"/></trkseg></trk>")
        let rows = try GPXPlaceParser.rows(data)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0]["name"], "Paris")
        XCTAssertEqual(rows[0]["startDate"], "2026-01-02T10:00:00Z")
        XCTAssertEqual(rows[2]["latitude"], "-33.8688")
    }
    func testGPXRejectsMalformedXMLAndEntitiesWithoutPartialImport() {
        for data in [Data("<gpx><wpt lat=\"1\" lon=\"2\"/>".utf8), Data("<!DOCTYPE gpx [<!ENTITY x SYSTEM 'file:///etc/passwd'>]><gpx><wpt lat=\"1\" lon=\"2\"><name>&x;</name></wpt></gpx>".utf8), gpx("<wpt lat=\"nan\" lon=\"0\"/>"), gpx("<wpt lat=\"91\" lon=\"0\"/>")] {
            XCTAssertThrowsError(try GPXPlaceParser.rows(data))
        }
    }
    func testGPXOfflineDryRunHonorsVisitedAndNextWithoutWriting() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try gpx("<wpt lat=\"48.8566\" lon=\"2.3522\"><name>Paris</name></wpt>").write(to: url)
        for status in [TravelStatus.visited, .next] {
            var template = ImportTemplate.standard(.gpx); template.defaultStatus = status.rawValue
            let result = try ImportTemplateEngine.dryRun(url: url, template: template)
            XCTAssertTrue(result.canImport)
            XCTAssertTrue(result.marks.allSatisfy { $0.status == status.rawValue })
            XCTAssertTrue(result.marks.contains { $0.kind == "city" && $0.countryISO2 == "FR" && $0.gazetteerID != nil })
        }
    }
    func testExistingTemplateLibrariesReceiveGPXWithoutLosingCustomMappings() throws {
        let name = "mapsake-gpx-\(UUID())", defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let first = ImportTemplateStore(defaults: defaults)
        let old = first.templates.filter { $0.fileType != .gpx }
        defaults.set(try JSONEncoder().encode(old), forKey: "import.templates.v1")
        let updated = ImportTemplateStore(defaults: defaults)
        XCTAssertEqual(updated.templates(for: .gpx).count, 1)
        XCTAssertEqual(updated.templates.filter { $0.fileType != .gpx }, old)
        Self.retainedStores.append(contentsOf: [first, updated])
    }
    func testUnnamedGPXTracksResolveCitiesAndHierarchyAcrossContinents() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try gpx("<trk><trkseg><trkpt lat=\"48.8566\" lon=\"2.3522\"/><trkpt lat=\"35.6762\" lon=\"139.6503\"/><trkpt lat=\"-33.8688\" lon=\"151.2093\"/><trkpt lat=\"40.7128\" lon=\"-74.0060\"/></trkseg></trk>").write(to: url)
        var template = ImportTemplate.standard(.gpx); template.defaultStatus = "next"
        let result = try ImportTemplateEngine.dryRun(url: url, template: template)
        XCTAssertTrue(result.canImport)
        XCTAssertTrue(result.marks.allSatisfy { $0.status == "next" && $0.startDate == nil && $0.endDate == nil })
        let cities = result.marks.filter { $0.kind == "city" }
        XCTAssertEqual(cities.count, 4)
        XCTAssertTrue(cities.allSatisfy { $0.gazetteerID != nil && $0.name != String(localized: "GPX location") })
        XCTAssertEqual(Set(result.marks.filter { $0.kind == "country" }.compactMap(\.countryISO2)), ["FR", "JP", "AU", "US"])
        XCTAssertFalse(result.marks.filter { $0.kind == "region" }.isEmpty)
    }
    func testLensControlPreferenceParticipatesInSafeSettingsImport() throws {
        XCTAssertTrue(SettingsSafetyCatalog.isSafePreferenceKey("atlas.showLensSelector"))
        XCTAssertEqual(try SettingsPreferenceImport.validatedValue(true, for: "atlas.showLensSelector") as? Bool, true)
        XCTAssertThrowsError(try SettingsPreferenceImport.validatedValue("yes", for: "atlas.showLensSelector"))
    }
    func testGoalProgressCountsNewRealPlacesWithinWindowOnly() {
        let now = Date.now, start = now.addingTimeInterval(-3600)
        let goal = TravelGoal(title: "Explore", kind: "country", target: 3, startDate: start,
            endDate: now.addingTimeInterval(3600), baseline: ["US"])
        func mark(_ id: String, _ status: TravelStatus = .visited, date: Date? = nil) -> PlaceMark {
            PlaceMark(status: status, kind: .country, gazetteerID: id, name: id, startDate: date ?? now)
        }
        let marks = [mark("US"), mark("FR"), mark("FR"), mark("JP", .next), mark("CA", .lived), mark("AU", date: start.addingTimeInterval(-1))]
        let before = marks.map(BackupService.MarkDTO.init)
        XCTAssertEqual(goal.progress(marks), 2)
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
    }
    func testRatingsIgnoreUnratedCategoriesAndUseAirportCriteria() {
        XCTAssertNil(PlaceRating().average)
        XCTAssertEqual(PlaceRating(scores: ["food": 5, "safety": 3, "people": 0]).average, 4)
        XCTAssertEqual(PlaceRatingCriterion.ordered(for: .airport).first, .efficiency)
        XCTAssertEqual(PlaceRatingCriterion.ordered(for: .city).count, 8)
    }
    func testPersonalRecordsSaveAndDeleteWithoutChangingPlaces() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let mark = PlaceMark(status: .visited, kind: .country, gazetteerID: "FR", name: "France", note: "Keep this")
        context.insert(mark); try context.save()
        let key = TravelPersonalization.ratingKey(kind: .country, id: "FR")
        try TravelPersonalization.save(PlaceRating(scores: ["food": 4]), key: key, container: container)
        let check = ModelContext(container)
        let records = try check.fetch(FetchDescriptor<SyncedConfigurationRecord>())
        XCTAssertEqual(TravelPersonalization.decode(PlaceRating.self, record: TravelPersonalization.winners(records)[key])?.average, 4)
        try TravelPersonalization.write(nil, key: key, container: container)
        let final = ModelContext(container)
        XCTAssertTrue(try XCTUnwrap(TravelPersonalization.winners(final.fetch(FetchDescriptor<SyncedConfigurationRecord>()))[key]).isTombstone)
        XCTAssertEqual(try final.fetch(FetchDescriptor<PlaceMark>()).first?.note, "Keep this")
    }
    func testReportedPassportPhotoTotalsWorkWithoutLocalPhotoCacheAndDoNotDoubleCountLevels() {
        let marks = [PlaceMark(status: .visited, kind: .country, gazetteerID: "FR", name: "France", countryISO2: "FR", photoCount: 40, source: .imported),
                     PlaceMark(status: .visited, kind: .city, gazetteerID: "2988507", name: "Paris", countryISO2: "FR", photoCount: 40, source: .imported),
                     PlaceMark(status: .lived, kind: .region, gazetteerID: "CA.02", name: "British Columbia", countryISO2: "CA", photoCount: 20, source: .photo),
                     PlaceMark(status: .next, kind: .country, gazetteerID: "JP", name: "Japan", countryISO2: "JP", photoCount: 100)]
        let before = marks.map(BackupService.MarkDTO.init)
        XCTAssertEqual(DataMapMetric.recordedPhotoValues(marks), ["FR": 40, "CA": 20])
        XCTAssertEqual(DataMapMetric.values(marks, .photos, photoCounts: [:]), [:])
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
    }
    func testBrowserMapLinksRequireExactHostAndBoundedIDs() {
        XCTAssertEqual(BrowserMapImportView.mapID(from: URL(string: "https://mapsake.app/open/map/Abc123def456")!), "Abc123def456")
        XCTAssertEqual(BrowserMapImportView.mapID(from: URL(string: "mapsake://map/Abc123def456")!), "Abc123def456")
        XCTAssertEqual(BrowserMapImportView.mapID(from: URL(string: "vln://map/Abc123def456")!), "Abc123def456")
        for string in ["https://evil.example/open/map/Abc123def456", "https://mapsake.app/s/Abc123def456", "mapsake://map/short", "mapsake://map/Abc123def456/extra", "vln://map/short", "vln://map/Abc123def456/extra"] {
            XCTAssertNil(BrowserMapImportView.mapID(from: URL(string: string)!))
        }
    }
    func testGoalProgressPerformance() throws {
        let now = Date.now
        let marks = (0..<1000).map { PlaceMark(status: .visited, kind: .city,
            gazetteerID: String($0), name: "Fixture", startDate: now) }
        let goal = TravelGoal(title: "Explore", kind: "city", target: 500,
            startDate: now.addingTimeInterval(-1), endDate: now.addingTimeInterval(3600),
            baseline: Set((0..<500).map(String.init)))
        try Bench.measure("goals.progress@small", op: "goals.progress", tier: .small, iterations: 5) {
            XCTAssertEqual(goal.progress(marks), 500)
        }
    }
    func testPersonalBackupRoundTripIsFillOnlyAndDefaultExportsExcludeIt() throws {
        let container = MapsakeApp.makeInMemoryContainer()
        let key = TravelPersonalization.ratingKey(kind: .city, id: "2988507")
        try TravelPersonalization.save(PlaceRating(scores: ["food": 5], note: "Private"), key: key, container: container)
        let records = try ModelContext(container).fetch(FetchDescriptor<SyncedConfigurationRecord>())
        let data = BackupService.exportJSON(marks: [], profileName: "Fixture", profile: nil, settings: nil,
            personalRecords: records.map(BackupService.PersonalRecordDTO.init))
        let backup = try XCTUnwrap(BackupService.decodeJSON(data))
        XCTAssertEqual(backup.personalRecords?.first?.key, key)
        let normal = try XCTUnwrap(BackupService.decodeJSON(BackupService.exportJSON(marks: [], profileName: "Fixture", profile: nil, settings: nil)))
        XCTAssertNil(normal.personalRecords)
        try TravelPersonalization.write(nil, key: key, container: container)
        let context = ModelContext(container)
        try BackupService.apply(backup, appState: BenchWorld.appState, profile: nil, context: context)
        try BackupService.apply(backup, appState: BenchWorld.appState, profile: nil, context: context)
        let after = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>())
        XCTAssertEqual(after.count, 1)
        XCTAssertTrue(try XCTUnwrap(TravelPersonalization.winners(after)[key]).isTombstone)
    }
    func testGPXParsingPerformance() throws {
        let data = gpx("<trk><trkseg>" + String(repeating: "<trkpt lat=\"48.8566\" lon=\"2.3522\"><time>2026-01-02T10:00:00Z</time></trkpt>", count: 5_000) + "</trkseg></trk>")
        try Bench.measure("import.gpx@small", op: "import.gpx", tier: .small, iterations: 5) {
            XCTAssertEqual(try GPXPlaceParser.rows(data).count, 5_000)
        }
    }
}
