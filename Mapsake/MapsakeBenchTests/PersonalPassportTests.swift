import XCTest
import SwiftData
import SwiftUI
@testable import Mapsake

@MainActor
final class PersonalPassportTests: XCTestCase {
    func testLegacyRatingDecodesAndOriginalScoresSurviveEveryCustomization() throws {
        var rating = try JSONDecoder().decode(PlaceRating.self, from: Data(#"{"scores":{"food":4,"safety":5},"note":"Private"}"#.utf8))
        var food = RatingCriterion(id: "food")
        XCTAssertEqual(rating.score(for: food), 4)
        food.maxStars = 10
        XCTAssertNil(rating.score(for: food))
        rating.setScore(7, for: food)
        food.name = "Local cuisine"
        XCTAssertNil(rating.score(for: food))
        rating.setScore(9, for: food)
        food.name = nil
        XCTAssertEqual(rating.score(for: food), 7)
        food.maxStars = 5
        XCTAssertEqual(rating.score(for: food), 4)
        food.isEnabled = false
        XCTAssertEqual(rating.score(for: food), 4)
        food.isEnabled = true
        food.name = "Food & drink"
        XCTAssertEqual(rating.score(for: food), 4)
        let restored = try JSONDecoder().decode(PlaceRating.self, from: JSONEncoder().encode(rating))
        XCTAssertEqual(restored, rating)
        XCTAssertEqual(restored.note, "Private")
        XCTAssertEqual(restored.scores["safety"], 5)
        food.name = "Local cuisine"; food.maxStars = 10
        XCTAssertEqual(restored.score(for: food), 9)
    }

    func testEquivalentUnicodeCriterionNamesRecoverTheSameScore() {
        let composed = RatingCriterion(id: "coffee", name: "Café", maxStars: 10)
        let decomposed = RatingCriterion(id: "coffee", name: "Cafe\u{301}", maxStars: 10)
        XCTAssertEqual(composed.scoreKey, decomposed.scoreKey)
        var rating = PlaceRating()
        rating.setScore(8, for: composed)
        XCTAssertEqual(rating.score(for: decomposed), 8)
        XCTAssertNotEqual(composed.scoreKey, RatingCriterion(id: "coffee", name: "Café", maxStars: 5).scoreKey)
    }

    func testMovesAndHiddenSectionsNeverChangeScoreIdentity() {
        var preferences = RatingPreferences()
        let food = preferences.places[0].criteria.remove(at: 1)
        preferences.places.append(RatingSection(name: "Dining", criteria: [food]))
        XCTAssertEqual(preferences.activeCriteria(for: .city).last?.id, "food")
        preferences.places[1].isEnabled = false
        XCTAssertFalse(preferences.activeCriteria(for: .city).contains { $0.id == "food" })
        preferences.places[1].isEnabled = true
        XCTAssertEqual(preferences.activeCriteria(for: .city).last?.scoreKey, "food")
        XCTAssertEqual(preferences.activeCriteria(for: .airport).count, 10)
        preferences.places[1].criteria.append(food)
        XCTAssertEqual(preferences.activeCriteria(for: .country).filter { $0.id == "food" }.count, 1)
    }

    func testEditingCriterionKeepsItsPositionAndInvalidDestinationCannotRemoveIt() {
        var preferences = RatingPreferences(), edited = preferences.places[0].criteria[0]
        edited.maxStars = 6
        let before = preferences
        XCTAssertFalse(preferences.updateCriterion(edited, sourceID: "places", destinationID: "", forAirports: false))
        XCTAssertEqual(preferences, before)
        XCTAssertTrue(preferences.updateCriterion(edited, sourceID: "places", destinationID: "places", forAirports: false))
        XCTAssertEqual(preferences.places[0].criteria.first, edited)
        XCTAssertEqual(preferences.places[0].criteria.count, 8)
        preferences.places.append(RatingSection(id: "custom-section", name: "Travel"))
        XCTAssertTrue(preferences.updateCriterion(edited, sourceID: "places", destinationID: "custom-section", forAirports: false))
        XCTAssertFalse(preferences.places[0].criteria.contains { $0.id == edited.id })
        XCTAssertEqual(preferences.places[1].criteria, [edited])
        XCTAssertEqual(preferences.airports, before.airports)
    }

    func testMixedStarScalesNormalizeAndExcludeMissingInvalidAndArchivedScores() {
        let five = RatingCriterion(id: "food")
        let ten = RatingCriterion(id: "safety", maxStars: 10)
        var rating = PlaceRating(scores: ["food": 4, "safety": 5, "archived": 5])
        rating.setScore(6, for: ten)
        XCTAssertEqual(rating.normalizedScore(criteria: [five, ten])!, 0.7, accuracy: 0.00001)
        rating.setScore(99, for: ten)
        XCTAssertEqual(rating.normalizedScore(criteria: [five, ten]), 0.8)
        rating.setScore(nil, for: five)
        XCTAssertNil(rating.normalizedScore(criteria: [five, ten]))
        XCTAssertEqual(rating.scores["archived"], 5)
        XCTAssertEqual(rating.scores["safety"], 5)
    }

    func testPassportAggregateWeightsPlacesEquallyAndSharingExcludesNotes() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let first = TravelPersonalization.ratingKey(kind: .city, id: "1")
        let second = TravelPersonalization.ratingKey(kind: .airport, id: "CDG")
        try TravelPersonalization.save(PlaceRating(scores: ["food": 5], note: "SECRET"), key: first, container: container)
        try TravelPersonalization.save(PlaceRating(scores: ["food": 1, "safety": 1, "people": 1], placeName: "Airport"), key: second, container: container)
        let records = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>())
        let mark = PlaceMark(status: .visited, kind: .city, gazetteerID: "1", name: "Paris")
        let before = BackupService.MarkDTO(mark)
        let snapshot = PersonalPassportSnapshot.build(records: records, marks: [mark])
        XCTAssertEqual(snapshot.ratings.first?.id, "aggregate")
        XCTAssertEqual(snapshot.ratings.first!.score, 0.6, accuracy: 0.00001)
        XCTAssertEqual(snapshot.ratings.first?.placeCount, 2)
        XCTAssertEqual(snapshot.ratings.first?.places.first?.name, "Paris")
        XCTAssertFalse(String(describing: snapshot).contains("SECRET"))
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
        try TravelPersonalization.write(nil, key: first, container: container)
        let fresh = try ModelContext(container).fetch(FetchDescriptor<SyncedConfigurationRecord>())
        XCTAssertEqual(PersonalPassportSnapshot.build(records: fresh, marks: []).ratings.first?.placeCount, 1)
    }

    func testLegacyRatingsResolveNamesWithoutRequiringMarkedPlaces() throws {
        let records = [
            SyncedConfigurationRecord(key: TravelPersonalization.ratingKey(kind: .country, id: "FR"), payload: try JSONEncoder().encode(PlaceRating(scores: ["food": 5]))),
            SyncedConfigurationRecord(key: TravelPersonalization.ratingKey(kind: .city, id: "2988507"), payload: try JSONEncoder().encode(PlaceRating(scores: ["food": 4])))
        ]
        let names = PersonalPassportSnapshot.build(records: records, marks: []).ratings.first!.places.map(\.name)
        XCTAssertTrue(names.contains(PlaceNameLocalization.countryName(iso2: "FR")))
        XCTAssertTrue(names.contains(GazetteerService.shared.clockCities(cityIDs: ["2988507"]).first!.place.localizedName))
    }

    func testFullBackupPreservesSettingsArchivedCriteriaAndVersionedScores() throws {
        let original = MapsakeApp.makeInMemoryContainer()
        var preferences = RatingPreferences()
        preferences.places[0].criteria[0].isEnabled = false
        preferences.places.append(RatingSection(name: "Cuisine", criteria: [RatingCriterion(id: "custom", name: "Coffee", maxStars: 10)]))
        var rating = PlaceRating(scores: ["atmosphere": 3], note: "Keep private")
        rating.setScore(8, for: preferences.places[1].criteria[0])
        let key = TravelPersonalization.ratingKey(kind: .city, id: "2988507")
        try TravelPersonalization.save(preferences, key: RatingPreferences.key, container: original)
        try TravelPersonalization.save(rating, key: key, container: original)
        let records = try ModelContext(original).fetch(FetchDescriptor<SyncedConfigurationRecord>())
        let backup = try XCTUnwrap(BackupService.decodeJSON(BackupService.exportJSON(marks: [], profileName: "Fixture", profile: nil, settings: nil,
            personalRecords: records.map(BackupService.PersonalRecordDTO.init))))
        let restored = MapsakeApp.makeInMemoryContainer(), context = ModelContext(restored)
        try BackupService.apply(backup, appState: BenchWorld.appState, profile: nil, context: context)
        let winners = TravelPersonalization.winners(try context.fetch(FetchDescriptor<SyncedConfigurationRecord>()))
        XCTAssertEqual(TravelPersonalization.decode(RatingPreferences.self, record: winners[RatingPreferences.key]), preferences)
        XCTAssertEqual(TravelPersonalization.decode(PlaceRating.self, record: winners[key]), rating)
        XCTAssertTrue(try context.fetch(FetchDescriptor<PlaceMark>()).isEmpty)
    }

    func testEmptyAndMalformedPersonalRecordsDoNotCreateCards() {
        let bad = SyncedConfigurationRecord(key: "personal.rating.city.1", payload: Data("invalid".utf8))
        XCTAssertEqual(PersonalPassportSnapshot.build(records: [bad], marks: []), PersonalPassportSnapshot())
        let irrelevant = SyncedConfigurationRecord(key: "personal.ratingSettings", payload: try? JSONEncoder().encode(RatingPreferences()))
        XCTAssertTrue(PersonalPassportSnapshot.build(records: [irrelevant], marks: []).goals.isEmpty)
    }

    func testPersonalCardsRenderOpaqueShareImagesInBothThemes() throws {
        let goal = PersonalGoalSnapshot(id: UUID(), title: "A year of discovery", kind: "country", target: 12, progress: 7, endDate: .now)
        let rating = PersonalRatingSnapshot(id: "aggregate", title: "Overall experience", icon: "sparkles", score: 0.86, placeCount: 3,
            places: [PersonalRatingPlace(id: "FR", name: "France", score: 0.9), PersonalRatingPlace(id: "JP", name: "Japan", score: 0.85)])
        for theme in [ShareTheme.light, .dark] {
            let views = [AnyView(PersonalGoalCard(goal: goal, owner: "Traveler", accent: .orange, theme: theme)),
                         AnyView(PersonalRatingCard(rating: rating, owner: "Traveler", accent: .teal, theme: theme))]
            for view in views {
                let renderer = ImageRenderer(content: view.frame(width: 390))
                renderer.scale = 3; renderer.isOpaque = true
                let image = try XCTUnwrap(renderer.uiImage)
                XCTAssertEqual(image.size.width, 390)
                XCTAssertGreaterThanOrEqual(image.size.height, 410)
                XCTAssertLessThanOrEqual(image.size.height, 640)
                XCTAssertGreaterThan(try XCTUnwrap(image.pngData()).count, 10_000)
                let attachment = XCTAttachment(image: image)
                attachment.name = "Personal share card \(theme.isLight ? "light" : "dark")"
                attachment.lifetime = .keepAlways; add(attachment)
            }
        }
    }

    func testPersonalPassportPerformanceAcrossTiers() throws {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let count = tier == .small ? 100 : tier == .medium ? 1_000 : 10_000
            let records = try (0..<count).map { index in
                SyncedConfigurationRecord(key: TravelPersonalization.ratingKey(kind: .city, id: String(index)),
                    payload: try JSONEncoder().encode(PlaceRating(scores: ["food": 5, "safety": 4], placeName: "Fixture \(index)")))
            }
            try Bench.measure("personalization.passport@\(tier.rawValue)", op: "personalization.passport", tier: tier, iterations: 5) {
                let result = PersonalPassportSnapshot.build(records: records, marks: [])
                XCTAssertEqual(result.ratings.first?.placeCount, count)
                XCTAssertEqual(result.ratings.first!.score, 0.9, accuracy: 0.00001)
            }
        }
    }
}
