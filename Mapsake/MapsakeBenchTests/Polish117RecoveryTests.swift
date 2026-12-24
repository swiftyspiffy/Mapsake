import XCTest
import SwiftData
@testable import Mapsake

@MainActor
final class Polish117RecoveryTests: XCTestCase {
    private var directory: URL!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    func testRatingDraftSurvivesAControllerAndStoreRestartWithoutCommitting() throws {
        let container = MapsakeApp.makeInMemoryContainer()
        let key = TravelPersonalization.ratingKey(kind: .city, id: "test")
        let original = PlaceRating(scores: ["food": 2], note: "Saved")
        let edited = PlaceRating(scores: ["food": 5], note: "Unfinished")
        let first = PersonalDraftController(store: PersonalDraftStore(directory: directory))
        first.prepare(original, key: key, record: nil)
        first.capture(edited)
        let reopened = PersonalDraftController(store: PersonalDraftStore(directory: directory))
        reopened.prepare(original, key: key, record: nil)
        XCTAssertTrue(reopened.recoveryPresented)
        XCTAssertFalse(reopened.canSave)
        XCTAssertEqual(reopened.recovered(PlaceRating.self), edited)
        XCTAssertTrue(try ModelContext(container).fetch(FetchDescriptor<SyncedConfigurationRecord>()).isEmpty)
        reopened.resume()
        XCTAssertTrue(reopened.canSave)
        reopened.capture(edited)
        reopened.complete()
        reopened.capture(edited)
        XCTAssertNil(try PersonalDraftStore(directory: directory).load(key))
    }

    func testUnresolvedRecoveryNeverOverwritesTheExistingDraftOnDismissal() throws {
        let store = PersonalDraftStore(directory: directory)
        let original = RatingPreferences()
        var edited = original
        edited.places[0].criteria[0].maxStars = 10
        let first = PersonalDraftController(store: store)
        first.prepare(original, key: RatingPreferences.key, record: nil)
        first.capture(edited)
        let before = try XCTUnwrap(store.load(RatingPreferences.key))
        let reopened = PersonalDraftController(store: store)
        reopened.prepare(original, key: RatingPreferences.key, record: nil)
        reopened.capture(original)
        XCTAssertEqual(try store.load(RatingPreferences.key), before)
        reopened.discard()
        XCTAssertNil(try store.load(RatingPreferences.key))
    }

    func testEquivalentGoalValuesClearTheDraftAfterSetReconstruction() throws {
        let store = PersonalDraftStore(directory: directory)
        let original = TravelGoal(title: "Original", kind: "country", target: 5,
            startDate: Date(timeIntervalSince1970: 100), endDate: Date(timeIntervalSince1970: 200),
            baseline: Set((0..<100).map { "C\($0)" }))
        let controller = PersonalDraftController(store: store)
        controller.prepare(original, key: "personal.goal.fixture", record: nil)
        for offset in 0..<10 {
            var changed = original; changed.title = "Edited"
            controller.capture(changed)
            XCTAssertNotNil(try store.load("personal.goal.fixture"))
            var reverted = original
            let ordered = original.baseline.sorted()
            reverted.baseline = Set(Array(ordered.dropFirst(offset)) + Array(ordered.prefix(offset)))
            XCTAssertEqual(reverted, original)
            controller.capture(reverted)
            XCTAssertNil(try store.load("personal.goal.fixture"))
        }
    }

    func testUnknownDraftVersionIsRetainedUntilExplicitDiscard() throws {
        let store = PersonalDraftStore(directory: directory)
        try store.save(PersonalDraftEnvelope(version: 99, key: "personal.goal.new", savedAt: .now,
            base: PersonalizationRevision(nil), payload: Data("future".utf8)))
        let controller = PersonalDraftController(store: store)
        controller.prepare(PlaceRating(), key: "personal.goal.new", record: nil)
        XCTAssertNotNil(controller.error)
        XCTAssertFalse(controller.canSave)
        controller.capture(PlaceRating(note: "Must not overwrite"))
        XCTAssertThrowsError(try store.load("personal.goal.new"))
        controller.discard()
        XCTAssertNil(try store.load("personal.goal.new"))
    }

    func testStaleSavePreservesBothTheSavedRatingAndRecoverableDraft() throws {
        let container = MapsakeApp.makeInMemoryContainer()
        let key = TravelPersonalization.ratingKey(kind: .country, id: "FR")
        let controller = PersonalDraftController(store: PersonalDraftStore(directory: directory))
        controller.prepare(PlaceRating(), key: key, record: nil)
        let edited = PlaceRating(scores: ["food": 5], note: "Draft")
        controller.capture(edited)
        let remote = PlaceRating(scores: ["food": 1], note: "Newer saved value")
        try TravelPersonalization.write(JSONEncoder().encode(remote), key: key, container: container, recordHistory: false)
        XCTAssertThrowsError(try TravelPersonalization.save(edited, key: key, container: container, expected: controller.revision))
        let records = try ModelContext(container).fetch(FetchDescriptor<SyncedConfigurationRecord>())
        XCTAssertEqual(TravelPersonalization.decode(PlaceRating.self, record: TravelPersonalization.winners(records)[key]), remote)
        XCTAssertEqual(try PersonalDraftStore(directory: directory).load(key)?.payload,
            try { let e = JSONEncoder(); e.outputFormatting = .sortedKeys; return try e.encode(edited) }())
    }

    func testPrivateUndoRestoresPayloadAndRejectsLaterChanges() throws {
        let container = MapsakeApp.makeInMemoryContainer()
        let key = TravelPersonalization.ratingKey(kind: .country, id: "FR")
        let original = try JSONEncoder().encode(PlaceRating(scores: ["food": 2], note: "Keep"))
        let changed = try JSONEncoder().encode(PlaceRating(scores: ["food": 4]))
        try TravelPersonalization.write(changed, key: key, container: container, recordHistory: false)
        let records = try ModelContext(container).fetch(FetchDescriptor<SyncedConfigurationRecord>())
        let expected = PersonalizationRevision(TravelPersonalization.winners(records)[key])
        let entry = TravelChangeHistory.Entry(id: UUID(), date: .now, title: "Fixture", before: [], after: [],
            tripsBefore: [], tripsAfter: [], personalization: PersonalizationUndo(key: key, before: original, after: expected))
        let history = TravelChangeHistoryStore(fileURL: directory.appendingPathComponent("history.json"))
        history.record(entry)
        try history.undo(entry, marks: [], context: ModelContext(container))
        let restored = try ModelContext(container).fetch(FetchDescriptor<SyncedConfigurationRecord>())
        XCTAssertEqual(TravelPersonalization.winners(restored)[key]?.payload, original)
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertThrowsError(try history.undo(entry, marks: [], context: ModelContext(container)))
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<PlaceMark>()), 0)
    }

    func testLegacyHistoryStillDecodesWithoutPrivatePayload() throws {
        let entry = TravelChangeHistory.Entry(id: UUID(), date: .now, title: "Legacy", before: [], after: [], tripsBefore: [], tripsAfter: [])
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)) as? [String: Any])
        object.removeValue(forKey: "personalization")
        let decoded = try JSONDecoder().decode(TravelChangeHistory.Entry.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.personalization)
        XCTAssertEqual(decoded.id, entry.id)
    }

    func testDraftCapturePerformance() throws {
        let controller = PersonalDraftController(store: PersonalDraftStore(directory: directory))
        controller.prepare(PlaceRating(), key: "personal.rating.city.fixture", record: nil)
        try Bench.measure("editing.draftCapture@small", op: "editing.draftCapture", tier: .small, iterations: 5) {
            controller.capture(PlaceRating(scores: ["food": 5], note: String(repeating: "a", count: 4096)))
            XCTAssertNil(controller.error)
        }
    }
}
