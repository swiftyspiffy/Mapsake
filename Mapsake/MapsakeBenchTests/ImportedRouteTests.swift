import XCTest
import SwiftData
import MapKit
@testable import Mapsake

@MainActor final class ImportedRouteTests: XCTestCase {
    private static var containers: [ModelContainer] = []
    private func container() -> ModelContainer {
        let value = MapsakeApp.makeInMemoryContainer(); Self.containers.append(value); return value
    }
    private func fixture(_ name: String) throws -> Data {
        let bundle = Bundle(for: Self.self)
        let url = bundle.url(forResource: name, withExtension: "gpx", subdirectory: "Fixtures/GPX")
            ?? bundle.url(forResource: name, withExtension: "gpx")
        return try Data(contentsOf: XCTUnwrap(url))
    }
    private func records(_ container: ModelContainer) throws -> [ImportedRouteRecord] {
        ImportedRouteStore.snapshot(try ModelContext(container).fetch(FetchDescriptor<SyncedConfigurationRecord>()))
    }
    func testSyntheticTrackPreservesEveryPointAndWaypointWithoutConnectingIt() throws {
        let data = try fixture("sample-track"), doc = try GPXParser.parse(data)
        XCTAssertEqual(GPXParser.digest(data), "0b847f578c212ebd6ecff00f03bcb105cc2a1f1cfb034c95d147e4430ed3044c")
        XCTAssertEqual(doc.points.count, 222); XCTAssertEqual(doc.paths.count, 1)
        XCTAssertEqual(doc.paths[0].indices.count, 221)
        XCTAssertEqual(doc.name, "Höhenweg - Test Loop")
        XCTAssertEqual(doc.points.filter { $0.elevation != nil }.count, 221)
        XCTAssertNotNil(doc.dateRange)
        let rows = try GPXPlaceParser.rows(data)
        XCTAssertEqual(rows.count, doc.points.count)
        XCTAssertEqual(rows[0]["latitude"], String(doc.points[0].latitude))
        XCTAssertEqual(try JSONDecoder().decode(GPXDocument.self, from: JSONEncoder().encode(doc)), doc)
    }
    func testSegmentedTracksKeepTheirGapsAndUndatedRouteDoesNotInventTimes() throws {
        let doc = try GPXParser.parse(fixture("sample-segments"))
        XCTAssertEqual(doc.points.count, 303); XCTAssertEqual(doc.paths.count, 8)
        XCTAssertEqual(doc.paths.reduce(0) { $0 + $1.indices.count }, 296)
        let geometry = ImportedRouteGeometry.paths(doc, id: "fixture")
        XCTAssertEqual(geometry.count, 7)
        XCTAssertTrue(doc.paths[0].indices.isEmpty, "Keep the original empty segment without drawing a bridge")
        let undated = try GPXParser.parse(fixture("undated-route"))
        XCTAssertEqual(undated.paths.count, 1); XCTAssertEqual(undated.points.count, 55)
        XCTAssertNil(undated.dateRange); XCTAssertTrue(undated.points.allSatisfy { $0.time == nil })
    }
    func testRoutePersistenceDuplicateImportRenameVisibilityAndDelete() throws {
        let data = try fixture("sample-track"), doc = try GPXParser.parse(data), db = container()
        var route = try ImportedRouteStore.save(document: doc, source: data, filename: "tour.gpx", container: db)
        XCTAssertEqual(ImportedRouteStore.load(try records(db)).first?.document, doc)
        let before = try records(db).count
        let duplicate = try ImportedRouteStore.save(document: doc, source: data, filename: "renamed.gpx", container: db)
        XCTAssertEqual(duplicate.id, route.id); XCTAssertEqual(try records(db).count, before)
        route.name = "My hike"; route.visible = false
        try ImportedRouteStore.update(route, container: db)
        let renamed = try XCTUnwrap(ImportedRouteStore.load(records(db)).first)
        XCTAssertEqual(renamed.route.name, "My hike"); XCTAssertFalse(renamed.route.visible)
        XCTAssertEqual(renamed.document, doc)
        let stale = try records(db)
        try ImportedRouteStore.update(route, container: db, deleting: true)
        XCTAssertTrue(ImportedRouteStore.load(try records(db) + stale).isEmpty)
        XCTAssertThrowsError(try ImportedRouteStore.update(route, container: db))
        XCTAssertTrue(try ModelContext(db).fetch(FetchDescriptor<PlaceMark>()).isEmpty)
    }
    func testRenameCannotExceedTheEncodedRecordLimit() throws {
        let data = try fixture("sample-track"), doc = try GPXParser.parse(data), db = container()
        let route = try ImportedRouteStore.save(document: doc, source: data, filename: "tour.gpx", container: db)
        let before = try records(db).count
        var oversized = route
        // One user-perceived character can contain enough combining scalars to exceed
        // the byte limit, even though it satisfies the visible name-length limit.
        oversized.name = "A" + String(repeating: "\u{0301}", count: ImportedRouteStore.maximumPayloadBytes)
        XCTAssertEqual(oversized.name.count, 1)
        XCTAssertTrue(ImportedRouteStore.validManifest(oversized))
        XCTAssertGreaterThan(try JSONEncoder().encode(oversized).count, ImportedRouteStore.maximumPayloadBytes)
        XCTAssertThrowsError(try ImportedRouteStore.update(oversized, container: db))
        XCTAssertEqual(try records(db).count, before)
        let loaded = try XCTUnwrap(ImportedRouteStore.load(records(db)).first)
        XCTAssertEqual(loaded.route, route)
        XCTAssertEqual(loaded.document, doc)
    }
    func testIncompleteAndCorruptSyncNeverPublishPartialPaths() throws {
        let data = try fixture("sample-segments"), doc = try GPXParser.parse(data), db = container()
        try ImportedRouteStore.save(document: doc, source: data, filename: "tour.gpx", container: db)
        let all = try records(db)
        let partial = all.filter { $0.key.hasSuffix(".metadata") }
        XCTAssertEqual(ImportedRouteStore.load(partial).count, 1)
        XCTAssertNil(ImportedRouteStore.load(partial).first?.document)
        var corrupted = all
        let index = try XCTUnwrap(corrupted.firstIndex { $0.key.contains(".chunk.") })
        corrupted[index].payload = try JSONEncoder().encode(ImportedRouteChunk(data: Data("corrupt".utf8)))
        XCTAssertNil(ImportedRouteStore.load(corrupted).first?.document)
        XCTAssertTrue(all.allSatisfy { ($0.payload?.count ?? 0) <= 64_000 })
        XCTAssertEqual(ImportedRouteStore.load(all).first?.document, doc)
    }
    func testDifferentFilesWithIdenticalGeometryHaveIndependentMapIdentities() throws {
        let data = try fixture("sample-track"), db = container()
        var other = data
        other.append(contentsOf: "\n".utf8)
        let document = try GPXParser.parse(data)
        XCTAssertEqual(try GPXParser.parse(other), document)
        let first = try ImportedRouteStore.save(document: document, source: data, filename: "original.gpx", container: db)
        let second = try ImportedRouteStore.save(document: document, source: other, filename: "other.gpx", container: db)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(first.documentDigest, second.documentDigest)
        let routes = ImportedRouteStore.load(try records(db))
        XCTAssertEqual(routes.count, 2)
        XCTAssertTrue(routes.allSatisfy { $0.document == document })
        let paths = routes.flatMap(\.paths)
        XCTAssertEqual(paths.count, 2)
        XCTAssertEqual(Set(paths.map(\.id)).count, paths.count,
                       "Atlas overlay keys must remain unique across independently imported files")
    }
    func testFullBackupRoundTripAndDeletedRouteCannotReturnFromBackup() throws {
        let data = try fixture("undated-route"), doc = try GPXParser.parse(data), db = container(), destination = container()
        let route = try ImportedRouteStore.save(document: doc, source: data, filename: "tour.gpx", container: db)
        let rows = try ModelContext(db).fetch(FetchDescriptor<SyncedConfigurationRecord>())
        let html = BackupService.exportHTML(marks: [], profileName: "Fixture", profile: nil, settings: nil,
            personalRecords: rows.map(BackupService.PersonalRecordDTO.init))
        XCTAssertEqual(BackupService.parseHTML(html)?.personalRecords?.count, rows.count)
        let backup = try XCTUnwrap(BackupService.decodeJSON(BackupService.exportJSON(marks: [], profileName: "Fixture", profile: nil, settings: nil,
            personalRecords: rows.map(BackupService.PersonalRecordDTO.init))))
        try BackupService.apply(backup, appState: BenchWorld.appState, profile: nil, context: ModelContext(destination))
        XCTAssertEqual(ImportedRouteStore.load(try records(destination)).first?.document, doc)
        try ImportedRouteStore.update(route, container: destination, deleting: true)
        try BackupService.apply(backup, appState: BenchWorld.appState, profile: nil, context: ModelContext(destination))
        XCTAssertTrue(ImportedRouteStore.load(try records(destination)).isEmpty)
        try ImportedRouteStore.deleteAll(context: ModelContext(db))
        XCTAssertTrue(ImportedRouteStore.load(try records(db)).isEmpty)
        XCTAssertTrue(ImportedRouteStore.winners(try records(db)).values.allSatisfy(\.deleted))
    }
    func testRouteOnlyJSONAndHTMLUseTheReviewedBackupImportWithoutAddingPlaces() async throws {
        guard Bench.allowsPersistentStores else { throw XCTSkip("Disposable import outcome store required") }
        let data = try fixture("undated-route"), document = try GPXParser.parse(data), source = container()
        try ImportedRouteStore.save(document: document, source: data, filename: "route.gpx", container: source)
        let personal = try ModelContext(source).fetch(FetchDescriptor<SyncedConfigurationRecord>()).map(BackupService.PersonalRecordDTO.init)
        let exports = [
            ("json", BackupService.exportJSON(marks: [], profileName: "Fixture", profile: nil, settings: nil, personalRecords: personal)),
            ("html", BackupService.exportHTML(marks: [], profileName: "Fixture", profile: nil, settings: nil, personalRecords: personal)),
        ]
        for (ext, bytes) in exports {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
            try bytes.write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            for batch in [false, true] {
                let target = container(), context = ModelContext(target), marks = MarkController()
                marks.configure(context: context, profile: nil)
                let source: ImportSource = batch
                    ? .templatedBatch([TemplatedImportSource(url: url, template: .standard(ext == "json" ? .json : .html))])
                    : .backup(url)
                let model = ImportModel(source: source)
                await model.start()
                XCTAssertEqual(model.phase, .review)
                XCTAssertTrue(model.routesOnlyBackupReview)
                XCTAssertTrue(try records(target).isEmpty, "Review must not save routes")
                model.commit(into: marks, context: context, appState: BenchWorld.appState)
                XCTAssertNotEqual(model.phase, .error)
                XCTAssertEqual(ImportedRouteStore.load(try records(target)).first?.document, document)
                XCTAssertTrue(try context.fetch(FetchDescriptor<PlaceMark>()).isEmpty)
            }
        }
    }
    func testInvalidInputAndCoordinateDoNotProducePartialImports() {
        for xml in ["<gpx><trk>", "<gpx><wpt lat='0' lon='0'/><wpt lat='91' lon='0'/></gpx>",
                    "<!DOCTYPE gpx [<!ENTITY a 'abc'>]><gpx><wpt lat='0' lon='0'><name>&a;</name></wpt></gpx>",
                    "<gpx><wpt lat='NaN' lon='0'/></gpx>"] {
            XCTAssertThrowsError(try GPXParser.parse(Data(xml.utf8)))
        }
        XCTAssertThrowsError(try GPXParser.parse(Data(repeating: 32, count: GPXParser.maximumFileBytes + 1)))
    }
    func testFailedSaveLeavesNoPartialRoute() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("route.sqlite")
        let writer = try ModelContainer(for: SyncedConfigurationRecord.self,
            configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        Self.containers.append(writer)
        let seed = ModelContext(writer)
        seed.insert(SyncedConfigurationRecord(key: "fixture.marker", payload: Data()))
        try seed.save()
        let db = try ModelContainer(for: SyncedConfigurationRecord.self,
            configurations: ModelConfiguration(url: url, allowsSave: false, cloudKitDatabase: .none))
        Self.containers.append(db)
        let data = try fixture("undated-route"), doc = try GPXParser.parse(data)
        XCTAssertThrowsError(try ImportedRouteStore.save(document: doc, source: data, filename: "route.gpx", container: db))
        XCTAssertTrue(try records(db).filter { $0.key.hasPrefix(ImportedRouteStore.prefix) }.isEmpty)
        XCTAssertEqual(try records(writer).count, 1)
    }
    func testExplicitReimportAfterDeletionRestoresCompleteGeometry() throws {
        let data = try fixture("undated-route"), doc = try GPXParser.parse(data), db = container()
        let route = try ImportedRouteStore.save(document: doc, source: data, filename: "route.gpx", container: db)
        try ImportedRouteStore.update(route, container: db, deleting: true)
        XCTAssertTrue(ImportedRouteStore.load(try records(db)).isEmpty)
        try ImportedRouteStore.save(document: doc, source: data, filename: "route.gpx", container: db)
        XCTAssertEqual(ImportedRouteStore.load(try records(db)).first?.document, doc)
    }
    func testPointLimitAndUTF16EntityRejection() throws {
        let point = "<wpt lat='1' lon='2'/>"
        let xml = "<gpx>" + String(repeating: point, count: GPXParser.maximumPoints) + "</gpx>"
        XCTAssertEqual(try GPXParser.parse(Data(xml.utf8)).points.count, GPXParser.maximumPoints)
        XCTAssertThrowsError(try GPXParser.parse(Data(("<gpx>" + String(repeating: point, count: GPXParser.maximumPoints + 1) + "</gpx>").utf8)))
        let entities = "<?xml version='1.0' encoding='UTF-16'?><!DOCTYPE gpx [<!ENTITY a 'abc'>]><gpx><wpt lat='0' lon='0'><name>&a;</name></wpt></gpx>"
        XCTAssertThrowsError(try GPXParser.parse(XCTUnwrap(entities.data(using: .utf16))))
    }
    func testCancelledSaveCommitsNoPartialRecords() async throws {
        let data = try fixture("undated-route"), doc = try GPXParser.parse(data), db = container()
        let work = Task { try ImportedRouteStore.save(document: doc, source: data, filename: "route.gpx", container: db) }
        work.cancel()
        do { _ = try await work.value; XCTFail("Cancelled import saved a route") }
        catch is CancellationError {} catch { XCTFail("Unexpected failure: \(error)") }
        XCTAssertTrue(try records(db).isEmpty)
    }
    func testHorizonPreferenceAndExactBoundaryAreSafePortableSettings() throws {
        XCTAssertEqual(BelowHorizonStyle.dim.opacity(altitude: -1), 0.3)
        XCTAssertEqual(BelowHorizonStyle.hidden.opacity(altitude: -0.001), 0)
        XCTAssertEqual(BelowHorizonStyle.dim.opacity(altitude: 0), 1)
        XCTAssertEqual(BelowHorizonStyle.hidden.opacity(altitude: 1), 1)
        XCTAssertTrue(ConfigurationSyncCoordinator.portablePreferenceKeys.contains(BelowHorizonStyle.defaultsKey))
        XCTAssertEqual(try SettingsPreferenceImport.validatedValue("hidden", for: BelowHorizonStyle.defaultsKey) as? String, "hidden")
        XCTAssertThrowsError(try SettingsPreferenceImport.validatedValue("invalid", for: BelowHorizonStyle.defaultsKey))
    }
    func testSelectedTimeAndPolarHorizonBehavior() throws {
        let formatter = ISO8601DateFormatter()
        let noon = try XCTUnwrap(formatter.date(from: "2026-06-21T12:00:00Z"))
        let midnight = try XCTUnwrap(formatter.date(from: "2026-06-21T00:00:00Z"))
        let day = TravelAstronomy.sunPosition(at: noon, latitude: 51.5074, longitude: -0.1278)
        let night = TravelAstronomy.sunPosition(at: midnight, latitude: 51.5074, longitude: -0.1278)
        XCTAssertGreaterThan(day.altitude, 0); XCTAssertLessThan(night.altitude, 0)
        XCTAssertEqual(BelowHorizonStyle.hidden.opacity(altitude: day.altitude), 1)
        XCTAssertEqual(BelowHorizonStyle.hidden.opacity(altitude: night.altitude), 0)
        let summer = TravelAstronomy.sunPosition(at: midnight, latitude: 69.6492, longitude: 18.9553)
        let winter = TravelAstronomy.sunPosition(at: try XCTUnwrap(formatter.date(from: "2026-12-21T12:00:00Z")), latitude: 69.6492, longitude: 18.9553)
        XCTAssertGreaterThan(summer.altitude, 0); XCTAssertLessThan(winter.altitude, 0)
        let moonPositions = (0..<24).map { TravelAstronomy.moonPosition(at: midnight.addingTimeInterval(Double($0) * 3600), latitude: 51.5074, longitude: -0.1278) }
        XCTAssertTrue(moonPositions.contains { $0.altitude >= 0 }); XCTAssertTrue(moonPositions.contains { $0.altitude < 0 })
    }
    func testDateLineSplitAndSimplificationRetainCornersAndEndpoints() {
        let points = [PhotoRouteCoordinate(latitude: 0, longitude: 179), .init(latitude: 2, longitude: -179)]
        let parts = ImportedRouteGeometry.splitAtDateLine(points)
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts[0].last?.longitude, 180); XCTAssertEqual(parts[1].first?.longitude, -180)
        XCTAssertEqual(parts[0].last?.latitude, 1)
        let boundary = ImportedRouteGeometry.splitAtDateLine([
            .init(latitude: 0, longitude: 180), .init(latitude: 2, longitude: -180),
            .init(latitude: 3, longitude: -179)])
        XCTAssertTrue(boundary.flatMap { $0 }.allSatisfy { $0.latitude.isFinite && $0.longitude.isFinite })
        XCTAssertEqual(boundary.first?.first?.latitude, 0)
        XCTAssertEqual(boundary.last?.last?.latitude, 3)
        let east = MKMapPoint(CLLocationCoordinate2D(latitude: 1, longitude: 179))
        let width = MKMapRect.world.width
        let wrapped = MKMapRect(x: east.x - width - 100, y: east.y - 100, width: 200, height: 200)
        XCTAssertTrue(ImportedRouteGeometry.intersects([points[0], .init(latitude: 2, longitude: 180)], viewport: wrapped))
        XCTAssertFalse(ImportedRouteGeometry.intersects([.init(latitude: 0, longitude: 0)], viewport: wrapped))
        let corner = [PhotoRouteCoordinate(latitude: 0, longitude: 0), .init(latitude: 0, longitude: 1), .init(latitude: 1, longitude: 1)]
        XCTAssertEqual(ImportedRouteGeometry.simplify(corner, toleranceMeters: 10), corner)
        XCTAssertEqual(ImportedRouteGeometry.displayLevel(metersPerPixel: 200_000, cameraDistance: 4_000, viewportHeight: 800), 2,
                       "The globe's horizon rectangle must not erase close-range bends")
        XCTAssertEqual(ImportedRouteGeometry.displayLevel(metersPerPixel: 0.5, cameraDistance: 100, viewportHeight: 800), 4)
    }
    func testSampleRouteProjectionPerformance() throws {
        let document = try GPXParser.parse(fixture("sample-segments"))
        try Bench.measure("routes.gpxProjection@small", op: "routes.gpxProjection", tier: .small, iterations: 5) {
            XCTAssertEqual(ImportedRouteGeometry.paths(document, id: "fixture").count, 7)
        }
    }
    func testSampleRouteParsingPerformance() throws {
        let data = try fixture("sample-track")
        try Bench.measure("import.gpxDocument@small", op: "import.gpxDocument", tier: .small, iterations: 5) {
            XCTAssertEqual(try GPXParser.parse(data).points.count, 222)
        }
    }
}
