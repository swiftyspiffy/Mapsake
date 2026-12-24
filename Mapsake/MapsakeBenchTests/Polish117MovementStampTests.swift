import XCTest
import SwiftData
import MapKit
@testable import Mapsake

@MainActor final class Polish117MovementStampTests: XCTestCase {
    func testSuccessfulActionFeedbackIsClaimedOnceAcrossWindowsAndRejectsStaleEvents() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let history = TravelChangeHistoryStore(fileURL: folder.appendingPathComponent("history.json"))
        let first = TravelChangeHistory.Entry(id: UUID(), date: .now, title: "Fixture", before: [], after: [], tripsBefore: [], tripsAfter: [])
        history.record(first)
        XCTAssertTrue(history.claimFeedback(for: first.id))
        XCTAssertFalse(history.claimFeedback(for: first.id), "Another window must not duplicate the same feedback")
        let next = TravelChangeHistory.Entry(id: UUID(), date: .now, title: "Next fixture", before: [], after: [], tripsBefore: [], tripsAfter: [])
        history.record(next)
        XCTAssertFalse(history.claimFeedback(for: first.id), "A delayed observer must not claim a stale action")
        XCTAssertTrue(history.claimFeedback(for: next.id))
        history.dismissRecent(next.id)
        XCTAssertFalse(history.claimFeedback(for: next.id))
    }

    func testTomorrowUsesNextDayNineInTheSelectedTimeZoneAcrossDST() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 23)))
        let deadline = try XCTUnwrap(MovementPauseSchedule.tomorrowMorning(now: now, calendar: calendar))
        let components = calendar.dateComponents([.year,.month,.day,.hour,.minute], from: deadline)
        XCTAssertEqual(components.day, 1); XCTAssertEqual(components.month, 11); XCTAssertEqual(components.hour, 9)
        XCTAssertEqual(deadline.timeIntervalSince(now), 11 * 3600)
    }

    func testShortPauseDoesNotBridgeAndHigherAccuracyDuplicateCannotEraseTheGap() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let a = MovementSample(date: start, latitude: 48, longitude: 2, accuracy: 5)
        var b = MovementSample(date: start.addingTimeInterval(20), latitude: 48.001, longitude: 2.001, accuracy: 10)
        b.gapBefore = true
        XCTAssertTrue(MovementEngine.measure(a,b).gap)
        XCTAssertEqual(MovementEngine.measure(a,b).meters, 0)
        var duplicate = b; duplicate.accuracy = 2; duplicate.gapBefore = nil
        let phone = MovementPacket(deviceID: "phone:fixture", samples: [a,b])
        let overlap = MovementPacket(deviceID: "phone:fixture", samples: [duplicate])
        let timeline = MovementEngine.timeline([phone, overlap])
        XCTAssertEqual(timeline.count, 1); XCTAssertTrue(timeline[0].gap); XCTAssertEqual(timeline[0].meters, 0)
        var watchA = a; watchA.accuracy = 2
        var watchB = b; watchB.gapBefore = nil; watchB.accuracy = 2
        let watch = MovementPacket(deviceID: "watch:fixture", samples: [watchA,watchB])
        XCTAssertFalse(MovementEngine.timeline([phone,watch]).allSatisfy(\.gap), "Another device may cover a phone-only pause")
        let encoded = try MovementCodec.encode(phone)
        XCTAssertEqual(try MovementCodec.decode(encoded.0, digest: encoded.1).samples.last?.gapBefore, true)
    }

    func testBulkStampEditAndUndoPreservePhotosCropNotesOCRAndMap() throws {
        let container = MapsakeApp.makeInMemoryContainer()
        // Keep all fixture records in the same isolated container.
        let seed = ModelContext(container)
        let mark = PlaceMark(status: .visited, kind: .country, gazetteerID: "FR", name: "France")
        seed.insert(mark)
        let book = PassportBook(name: "Original", passportNumber: "fixture")
        seed.insert(book)
        let stamp = PassportStamp(countryISO2: "FR", gazetteerID: "FR", placeMarkID: mark.id,
            assetLocalID: "fixture:photo", pointOfEntryName: "Paris", pointOfEntryGazetteerID: "Paris",
            note: "Keep", bookID: book.id, ocrText: "Original text", cropRect: "Original crop")
        seed.insert(stamp); try seed.save()
        let before = StampMetadataRevision(stamp)
        let plan = try BulkStampEdit.plan(ids: [stamp.id], stamps: [stamp], books: [book],
            changes: .init(countryISO2: "CA", replacesBook: true, replacesDate: true, entryDate: Date(timeIntervalSince1970: 100)))
        try BulkStampEdit.commit(plan, container: container)
        let read = ModelContext(container)
        let changed = try XCTUnwrap(read.fetch(FetchDescriptor<PassportStamp>()).first)
        XCTAssertEqual(changed.countryISO2, "CA"); XCTAssertNil(changed.bookID); XCTAssertNil(changed.placeMarkID)
        XCTAssertNil(changed.gazetteerID); XCTAssertNil(changed.pointOfEntryName)
        XCTAssertEqual(changed.assetLocalID, "fixture:photo"); XCTAssertEqual(changed.cropRect, "Original crop")
        XCTAssertEqual(changed.note, "Keep"); XCTAssertEqual(changed.ocrText, "Original text")
        XCTAssertEqual(try read.fetch(FetchDescriptor<PlaceMark>()).first?.gazetteerID, "FR")
        XCTAssertEqual(try read.fetch(FetchDescriptor<PassportBook>()).first?.passportNumber, "fixture")
        let after = StampMetadataRevision(changed)
        try BulkStampEdit.undo(StampBulkUndo(before: [before], after: [after]), container: container)
        let restored = try XCTUnwrap(ModelContext(container).fetch(FetchDescriptor<PassportStamp>()).first)
        XCTAssertEqual(restored.countryISO2, "FR"); XCTAssertEqual(restored.bookID, book.id)
        XCTAssertEqual(restored.placeMarkID, mark.id); XCTAssertEqual(restored.pointOfEntryName, "Paris")
        XCTAssertThrowsError(try BulkStampEdit.undo(StampBulkUndo(before: [before], after: [after]), container: container))
    }

    func testBulkStampEditRejectsStaleReviewAndDeletedBookWithoutPartialWrites() throws {
        let container = MapsakeApp.makeInMemoryContainer()
        let context = ModelContext(container)
        let one = PassportStamp(countryISO2: "FR"), two = PassportStamp(countryISO2: "DE")
        let book = PassportBook(name: "Target")
        context.insert(one); context.insert(two); context.insert(book); try context.save()
        let plan = try BulkStampEdit.plan(ids: [one.id,two.id], stamps: [one,two], books: [book],
            changes: .init(replacesBook: true, bookID: book.id))
        two.entryDate = .now; two.updatedAt = .now; try context.save()
        XCTAssertThrowsError(try BulkStampEdit.commit(plan, container: container))
        XCTAssertTrue(try ModelContext(container).fetch(FetchDescriptor<PassportStamp>()).allSatisfy { $0.bookID == nil })
        let fresh = try BulkStampEdit.plan(ids: [one.id,two.id], stamps: [one,two], books: [book],
            changes: .init(replacesBook: true, bookID: book.id))
        context.delete(book); try context.save()
        XCTAssertThrowsError(try BulkStampEdit.commit(fresh, container: container))
        XCTAssertTrue(try ModelContext(container).fetch(FetchDescriptor<PassportStamp>()).allSatisfy { $0.bookID == nil })
    }

    func testCameraRestorationRetainsExactStateAndRejectsInvalidCoordinates() throws {
        let camera = MKMapCamera(lookingAtCenter: CLLocationCoordinate2D(latitude: 48, longitude: 2), fromDistance: 100000, pitch: 30, heading: 90)
        let original = AtlasCameraState(camera: camera)
        let restored = try JSONDecoder().decode(AtlasCameraState.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(restored, original); XCTAssertTrue(restored.isValid)
        var value = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        value["latitude"] = 200
        let invalid = try JSONDecoder().decode(AtlasCameraState.self, from: JSONSerialization.data(withJSONObject: value))
        XCTAssertFalse(invalid.isValid)
    }

    func testBulkStampReviewPerformance() throws {
        let stamps = (0..<1000).map { _ in PassportStamp(countryISO2: "FR") }
        let ids = Set(stamps.map(\.id))
        try Bench.measure("stamps.bulkPlan@small", op: "stamps.bulkPlan", tier: .small, iterations: 5) {
            XCTAssertEqual(try BulkStampEdit.plan(ids: ids, stamps: stamps, books: [],
                changes: .init(replacesDate: true, entryDate: Date(timeIntervalSince1970: 100))).changedCount, 1000)
        }
    }
}
