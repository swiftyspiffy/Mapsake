import XCTest
import SwiftData
@testable import Mapsake

@MainActor final class Polish117MetricsTests: XCTestCase {
    private func put<T: Encodable>(_ value: T, key: String, in container: ModelContainer) throws {
        try TravelPersonalization.write(JSONEncoder().encode(value), key: key, container: container, recordHistory: false)
    }

    func testCountryExplanationUsesScopeAndCountingPreferences() {
        let result = MetricExplanationProjection.countries(recorded: ["FR", "CA", "XK"], visible: ["FR", "XK"],
            denominator: 196, mode: .un, overrides: ["XK": true], scope: "Fixture")
        XCTAssertEqual(Set(result.rows.filter(\.included).map(\.id)), ["FR", "XK"])
        XCTAssertEqual(result.rows.filter { !$0.included }.map(\.id), ["CA"])
        XCTAssertTrue(result.rows.allSatisfy { !$0.reason.isEmpty })
        let excluded = MetricExplanationProjection.countries(recorded: ["FR", "XK"], visible: ["FR", "XK"],
            denominator: 195, mode: .un, overrides: ["XK": false], scope: "Fixture")
        XCTAssertEqual(excluded.rows.filter(\.included).map(\.id), ["FR"])
    }

    func testGoalLedgerReconcilesWithExistingProgressWithoutCountingRepeatOrNextVisits() {
        let now = Date.now
        let marks = [
            PlaceMark(status: .visited, kind: .country, gazetteerID: "FR", name: "France", startDate: now),
            PlaceMark(status: .lived, kind: .country, gazetteerID: "FR", name: "France", startDate: now),
            PlaceMark(status: .visited, kind: .country, gazetteerID: "DE", name: "Germany", startDate: now),
            PlaceMark(status: .next, kind: .country, gazetteerID: "CA", name: "Canada", startDate: now),
            PlaceMark(status: .visited, kind: .country, gazetteerID: "JP", name: "Japan", startDate: now.addingTimeInterval(7200))
        ]
        let before = marks.map(BackupService.MarkDTO.init)
        let goal = TravelGoal(title: "Fixture", kind: "country", target: 3,
            startDate: now.addingTimeInterval(-60), endDate: now.addingTimeInterval(3600), baseline: ["DE"])
        let result = MetricExplanationProjection.goal(goal, marks: marks, now: now)
        XCTAssertEqual(result.rows.filter(\.included).count, goal.progress(marks))
        XCTAssertEqual(result.rows.filter(\.included).map(\.id), ["FR"])
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
    }

    func testRatingImpactMatchesAggregatesAndPreservesRecoverableScoresAndNotes() throws {
        let container = MapsakeApp.makeInMemoryContainer()
        try put(PlaceRating(scores: ["food": 5], note: "SECRET", placeName: "First"),
            key: TravelPersonalization.ratingKey(kind: .city, id: "1"), in: container)
        try put(PlaceRating(scores: ["food": 1, "safety": 5], placeName: "Second"),
            key: TravelPersonalization.ratingKey(kind: .city, id: "2"), in: container)
        let context = ModelContext(container)
        let records = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>())
        let payloads = records.map { $0.payload }
        var changed = RatingPreferences()
        for index in changed.places[0].criteria.indices where changed.places[0].criteria[index].id == "food" {
            changed.places[0].criteria[index].isEnabled = false
        }
        let impact = RatingSettingsImpact.build(records: records, proposed: changed)
        XCTAssertEqual(try XCTUnwrap(impact.beforeScore), 0.8, accuracy: 0.000001)
        XCTAssertEqual(impact.afterScore, 1)
        XCTAssertEqual(impact.beforeCount, 2); XCTAssertEqual(impact.afterCount, 1)
        XCTAssertEqual(impact.unavailableScoreCount, 2)
        XCTAssertEqual(impact.affectedCount, 2)
        XCTAssertEqual(records.map { $0.payload }, payloads)
        let snapshot = try XCTUnwrap(PersonalPassportSnapshot.build(records: records, marks: []).ratings.first)
        let explanation = MetricExplanationProjection.rating(snapshot, records: records, marks: [])
        XCTAssertEqual(explanation.rows.filter(\.included).count, snapshot.placeCount)
        XCTAssertFalse(String(describing: explanation).contains("SECRET"))
        try put(changed, key: RatingPreferences.key, in: container)
        let restored = RatingSettingsImpact.build(records: try ModelContext(container).fetch(FetchDescriptor<SyncedConfigurationRecord>()), proposed: RatingPreferences())
        XCTAssertEqual(restored.recoveredScoreCount, 2)
        XCTAssertEqual(try XCTUnwrap(restored.afterScore), 0.8, accuracy: 0.000001)
    }

    func testRatingQueueDeduplicatesVisitsAndProtectsUnreadableAndExistingRatings() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        try put(PlaceRating(scores: ["food": 4]), key: TravelPersonalization.ratingKey(kind: .city, id: "rated"), in: container)
        try TravelPersonalization.write(Data("unreadable".utf8), key: TravelPersonalization.ratingKey(kind: .city, id: "broken"), container: container, recordHistory: false)
        let marks = [
            PlaceMark(status: .visited, kind: .city, gazetteerID: "new", name: "New"),
            PlaceMark(status: .lived, kind: .city, gazetteerID: "new", name: "New again"),
            PlaceMark(status: .next, kind: .city, gazetteerID: "planned", name: "Next"),
            PlaceMark(status: .visited, kind: .city, gazetteerID: "rated", name: "Rated"),
            PlaceMark(status: .visited, kind: .city, gazetteerID: "broken", name: "Broken"),
            PlaceMark(status: .visited, kind: .airport, gazetteerID: "CDG", name: "Airport")
        ]
        let records = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>())
        let queue = RatingQueueProjection.items(marks: marks, records: records, kinds: [.city, .airport])
        XCTAssertEqual(Set(queue.map(\.placeID)), ["new", "CDG"])
        XCTAssertTrue(RatingQueueProjection.items(marks: marks, records: records, kinds: []).isEmpty)
        XCTAssertEqual(records.count, 2)
    }

    func testImportOutcomeDistinguishesUnchangedUpdatesNewPlacesAndCompletedPlans() {
        let original = PlaceMark(status: .visited, kind: .city, gazetteerID: "old", name: "Keep", note: "Original")
        let unchanged = PlaceMark(status: .visited, kind: .city, gazetteerID: "same", name: "Same")
        let plan = PlaceMark(status: .next, kind: .city, gazetteerID: "new", name: "Plan")
        let before = [original, unchanged, plan].map(BackupService.MarkDTO.init)
        original.note = "Updated"
        let added = PlaceMark(status: .visited, kind: .city, gazetteerID: "new", name: "New")
        let after = [original, unchanged, added].map(BackupService.MarkDTO.init)
        let outcome = ImportOutcome.reviewed(source: "Fixture", before: before, after: after, skipped: 3, attention: 1)
        XCTAssertEqual(outcome.added, 1); XCTAssertEqual(outcome.updated, 1); XCTAssertEqual(outcome.unchanged, 1)
        XCTAssertEqual(outcome.completedPlans, 1)
        XCTAssertEqual(outcome.addedIDs, [added.id]); XCTAssertEqual(outcome.updatedIDs, [original.id])
        XCTAssertEqual(outcome.skippedSourceItems, 3); XCTAssertEqual(outcome.needsAttention, 1)
    }

    func testProjectionPerformanceWithThousandPlacesAndRatings() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let now = Date.now
        let marks = (0..<1000).map { PlaceMark(status: .visited, kind: .city, gazetteerID: String($0), name: "Fixture", startDate: now) }
        for index in 0..<1000 {
            context.insert(SyncedConfigurationRecord(key: TravelPersonalization.ratingKey(kind: .city, id: String(index)),
                payload: try JSONEncoder().encode(PlaceRating(scores: ["food": 4], placeName: "Fixture"))))
        }
        try context.save()
        let records = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>())
        let goal = TravelGoal(title: "Fixture", kind: "city", target: 500, startDate: now.addingTimeInterval(-1), endDate: now.addingTimeInterval(3600), baseline: [])
        let snapshot = try XCTUnwrap(PersonalPassportSnapshot.build(records: records, marks: marks).ratings.first)
        try Bench.measure("metrics.countries@small", op: "metrics.countries", tier: .small, iterations: 5) {
            let value = MetricExplanationProjection.countries(recorded: ["FR", "CA", "XK"], visible: ["FR", "XK"],
                denominator: 196, mode: .un, overrides: ["XK": true], scope: "Fixture")
            XCTAssertEqual(value.rows.filter(\.included).count, 2)
        }
        try Bench.measure("metrics.goal@small", op: "metrics.goal", tier: .small, iterations: 5) {
            XCTAssertEqual(MetricExplanationProjection.goal(goal, marks: marks).rows.count, 1000)
        }
        try Bench.measure("metrics.ratings@small", op: "metrics.ratings", tier: .small, iterations: 5) {
            XCTAssertEqual(MetricExplanationProjection.rating(snapshot, records: records, marks: marks).rows.count, 1000)
        }
        try Bench.measure("ratings.queue@small", op: "ratings.queue", tier: .small, iterations: 5) {
            XCTAssertTrue(RatingQueueProjection.items(marks: marks, records: records, kinds: [.city]).isEmpty)
        }
        try Bench.measure("ratings.settingsImpact@small", op: "ratings.settingsImpact", tier: .small, iterations: 5) {
            XCTAssertEqual(RatingSettingsImpact.build(records: records, proposed: RatingPreferences()).beforeCount, 1000)
        }
        let dtos = marks.map(BackupService.MarkDTO.init)
        try Bench.measure("import.outcome@small", op: "import.outcome", tier: .small, iterations: 5) {
            XCTAssertEqual(ImportOutcome.reviewed(source: "Fixture", before: dtos, after: dtos, skipped: nil, attention: nil).unchanged, 1000)
        }
    }
}
