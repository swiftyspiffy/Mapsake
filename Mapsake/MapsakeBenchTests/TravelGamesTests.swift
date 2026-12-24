//
//  TravelGamesTests.swift
//  MapsakeBenchTests
//
//  Deterministic behavior, read-only data guarantees, and large-library performance for the
//  opt-in games. The engine consumes projections only and must never mutate SwiftData user rows.
//

import CoreLocation
import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import Mapsake

@MainActor
final class TravelGamesTests: XCTestCase {
    private let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    func test_primaryGameActionsMeetEnhancedContrastInLightAndDarkAppearances() throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let fill = UIColor(Theme.controlTint).resolvedColor(with: traits)
            let label = UIColor(Theme.controlForeground).resolvedColor(with: traits)
            XCTAssertGreaterThanOrEqual(
                contrastRatio(fill, label), 7,
                "Game actions must not regress to white labels on a white dark-mode fill"
            )
        }
    }

    private func contrastRatio(_ first: UIColor, _ second: UIColor) -> CGFloat {
        func luminance(_ color: UIColor) -> CGFloat {
            var red: CGFloat = 0
            var green: CGFloat = 0
            var blue: CGFloat = 0
            var alpha: CGFloat = 0
            XCTAssertTrue(color.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
            func linear(_ component: CGFloat) -> CGFloat {
                component <= 0.04045
                    ? component / 12.92
                    : pow((component + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }
        let lighter = max(luminance(first), luminance(second))
        let darker = min(luminance(first), luminance(second))
        return (lighter + 0.05) / (darker + 0.05)
    }

    private func record(
        _ id: String, city: String?, country: String?, day: Int,
        screenshot: Bool = false, lat: Double = 48.8566, lon: Double = 2.3522
    ) -> PhotoSearchRecord {
        let date = baseDate.addingTimeInterval(Double(day) * 86_400)
        let primary = city ?? country ?? "Unknown place"
        return PhotoSearchRecord(
            id: id,
            meta: PhotoMeta(
                lat: lat, lon: lon, date: date, device: "iPhone 15 Pro",
                altitude: Double(20 + day), speed: nil, screenshot: screenshot, edited: false
            ),
            city: city, region: nil, country: country, airport: nil,
            primaryLocation: primary, secondaryLocation: country ?? "",
            locationKeys: [], baseSearchableText: primary.lowercased(), note: nil,
            favoriteLocationNames: [], isFavorite: false, hasSearchableNote: false,
            tags: [], rating: 0, colorLabel: nil, userSearchableText: ""
        )
    }

    private func fixtureRecords() -> [PhotoSearchRecord] {
        [
            record("paris-1", city: "Paris", country: "France", day: 1),
            record("paris-2", city: "Paris", country: "France", day: 2),
            record("vienna-1", city: "Vienna", country: "Austria", day: 3,
                   lat: 48.2082, lon: 16.3738),
            record("vienna-2", city: "Vienna", country: "Austria", day: 4,
                   lat: 48.2082, lon: 16.3738),
            record("paris-3", city: "Paris", country: "France", day: 5),
            record("vienna-3", city: "Vienna", country: "Austria", day: 6,
                   lat: 48.2082, lon: 16.3738),
            record("screen", city: "Paris", country: "France", day: 7, screenshot: true),
            record("drive:remote", city: "Paris", country: "France", day: 8),
            record("unknown", city: nil, country: nil, day: 9),
        ]
    }

    private func fixtureTrip() -> TravelGameTripSnapshot {
        TravelGameTripSnapshot(
            id: "saved-europe", title: "Paris and Vienna",
            start: baseDate, end: baseDate.addingTimeInterval(10 * 86_400),
            destinationNames: ["Paris", "Vienna"], countryNames: ["France", "Austria"],
            isSaved: true
        )
    }

    func test_gamesAreDeterministicAndEveryQuestionContainsItsAnswer() throws {
        let records = fixtureRecords()
        let first = TravelGameEngine.build(
            records: records, trips: [fixtureTrip()],
            home: CLLocationCoordinate2D(latitude: 37.7749, longitude: -122.4194), seed: 42
        )
        let second = TravelGameEngine.build(
            records: records, trips: [fixtureTrip()],
            home: CLLocationCoordinate2D(latitude: 37.7749, longitude: -122.4194), seed: 42
        )

        XCTAssertEqual(first, second)
        XCTAssertEqual(first.whereRounds.count, 6)
        for round in first.whereRounds {
            XCTAssertTrue(round.options.contains(round.answer))
            XCTAssertEqual(Set(round.options).count, round.options.count)
            XCTAssertGreaterThanOrEqual(round.options.count, 2)
            XCTAssertEqual(round.tripTitle, "Paris and Vienna")
            XCTAssertNotNil(round.distanceFromHomeKilometers)
        }
        XCTAssertFalse(first.whereRounds.contains { ["screen", "drive:remote", "unknown"].contains($0.assetID) })
    }

    func test_backToBackSessionsRandomizeAndAvoidImmediateRepeats() {
        let pool = (0..<40).map(String.init)
        let first = TravelGameSessionSampler.sample(
            pool, count: 20, seed: 11, excludingIDs: [], id: { $0 }
        )
        let second = TravelGameSessionSampler.sample(
            pool, count: 20, seed: 29, excludingIDs: Set(first), id: { $0 }
        )

        XCTAssertEqual(first.count, 20)
        XCTAssertEqual(second.count, 20)
        XCTAssertTrue(Set(first).isDisjoint(with: Set(second)))
        XCTAssertNotEqual(first, second)
    }

    func test_sessionSamplerUsesEveryAlternativeBeforeRepeating() {
        let pool = (0..<7).map(String.init)
        let prior = Set(["0", "1", "2", "3", "4"])
        let session = TravelGameSessionSampler.sample(
            pool, count: 5, seed: 17, excludingIDs: prior, id: { $0 }
        )

        XCTAssertEqual(session.count, 5)
        XCTAssertEqual(Set(session.prefix(2)), Set(["5", "6"]))
        XCTAssertEqual(Set(session).count, session.count)
    }

    func test_savedTripTimelineUsesDatedPhotosAndScoresExactPositions() throws {
        let catalog = TravelGameEngine.build(
            records: fixtureRecords(), trips: [fixtureTrip()], home: nil, seed: 7
        )
        let puzzle = try XCTUnwrap(catalog.timelinePuzzles.first { $0.id == "saved-europe" })

        XCTAssertEqual(puzzle.cards.count, 5)
        XCTAssertEqual(puzzle.cards.map(\.date), puzzle.cards.map(\.date).sorted())
        XCTAssertNotEqual(puzzle.cards.map(\.id), puzzle.shuffledCards.map(\.id))
        XCTAssertEqual(puzzle.score(puzzle.cards), puzzle.cards.count)
        XCTAssertLessThan(puzzle.score(puzzle.shuffledCards), puzzle.cards.count)
        XCTAssertTrue(puzzle.route.contains("Paris"))
        XCTAssertTrue(puzzle.route.contains("Vienna"))
    }

    func test_inferredTripGroupsReuseExactlyTheRecordsTheirCollectionsDescribe() {
        let records = (0..<5).map {
            record("paris-trip-\($0)", city: "Paris", country: "France", day: $0)
        } + (0..<4).map {
            record("vienna-trip-\($0)", city: "Vienna", country: "Austria", day: 30 + $0,
                   lat: 48.2082, lon: 16.3738)
        }

        let groups = PhotoSmartCollectionEngine.inferredTripGroups(records)
        let regularCollections = PhotoSmartCollectionEngine.build(records).filter { $0.kind == .trip }

        XCTAssertEqual(Set(groups.map(\.collection.id)), Set(regularCollections.map(\.id)))
        for group in groups {
            XCTAssertEqual(group.records.count, group.collection.count)
            XCTAssertTrue(group.records.allSatisfy(group.collection.matches))
        }
    }

    func test_gameGenerationDoesNotMutateAnyUserDataTable() throws {
        let world = BenchWorld.seededMarks(tier: .small)
        let context = world.container.mainContext
        let before = try UserDataSnapshot.capture(context)

        _ = TravelGameEngine.build(
            records: fixtureRecords(), trips: [fixtureTrip()], home: nil, seed: 99
        )

        let after = try UserDataSnapshot.capture(context)
        assertUserDataMutation(from: before, to: after)
    }

    func test_pinScoringIsBoundedMonotonicAndMatchesFormula() {
        XCTAssertEqual(PinThePhotoScoring.points(distanceKilometers: 0), 1_000)
        XCTAssertEqual(PinThePhotoScoring.points(distanceKilometers: 2_000), 368)
        XCTAssertGreaterThan(PinThePhotoScoring.points(distanceKilometers: 100),
                             PinThePhotoScoring.points(distanceKilometers: 1_000))
        XCTAssertEqual(PinThePhotoScoring.points(distanceKilometers: 100_000), 0)
    }

    func test_manualPlacesBuildTriviaAndOutlineWithoutPhotoRounds() {
        let places = [
            TravelGamePlaceSnapshot(id: "country:FR", name: "France", kind: .country,
                                    countryISO2: "FR", countryName: "France", latitude: nil, longitude: nil),
            TravelGamePlaceSnapshot(id: "country:AT", name: "Austria", kind: .country,
                                    countryISO2: "AT", countryName: "Austria", latitude: nil, longitude: nil),
            TravelGamePlaceSnapshot(id: "city:Paris", name: "Paris", kind: .city,
                                    countryISO2: "FR", countryName: "France", latitude: 48.8, longitude: 2.3),
            TravelGamePlaceSnapshot(id: "city:Vienna", name: "Vienna", kind: .city,
                                    countryISO2: "AT", countryName: "Austria", latitude: 48.2, longitude: 16.3),
        ]
        let catalog = TravelGameEngine.build(records: [], trips: [], home: nil, seed: 4, places: places)
        XCTAssertTrue(catalog.whereRounds.isEmpty)
        XCTAssertTrue(catalog.pinRounds.isEmpty)
        XCTAssertTrue(catalog.timelinePuzzles.isEmpty)
        XCTAssertEqual(catalog.wikipediaCandidates.count, 4)
        XCTAssertEqual(catalog.outlineRounds.count, 2)
    }

    func test_stargazingAchievementUsesAnAvailableSymbol() throws {
        let group = try XCTUnwrap(CountryGroups.all.first { $0.id == "observatories" })
        XCTAssertNotNil(UIImage(systemName: group.icon))
    }

    func test_wikipediaTriviaRedactsAnswerAndUsesSameKindOptions() throws {
        let paris = WikipediaTriviaCandidate(id: "paris", title: "Paris", kind: .city, countryISO2: "FR")
        let vienna = WikipediaTriviaCandidate(id: "vienna", title: "Vienna", kind: .city, countryISO2: "AT")
        let summary = WikiSummary(
            title: "Paris", description: nil,
            extract: "Paris was founded beside a river and became an important economic center. It is known for art.",
            thumbnailURL: nil, pageURL: URL(string: "https://en.wikipedia.org/wiki/Paris")
        )
        let round = try XCTUnwrap(WikipediaTriviaEngine.round(
            candidate: paris, summary: summary, pool: [paris, vienna], seed: 8
        ))
        XCTAssertFalse(round.question.localizedCaseInsensitiveContains("Paris"))
        XCTAssertTrue(round.options.contains(paris))
        XCTAssertTrue(round.options.allSatisfy { $0.kind == .city })
        XCTAssertEqual(round.articleURL, summary.pageURL)
    }

    func test_wikipediaCountryQueriesUseEveryNewLanguageBeforeEnglishFallback() {
        for language in ["it", "ko", "uk", "zh-Hans"] {
            let localized = WikipediaService.localizedQueryTitle(
                "Germany", countryISO2: "DE", languageCode: language)
            XCTAssertFalse(localized.isEmpty, language)
            XCTAssertNotEqual(localized, "Germany", language)
        }
        XCTAssertEqual(
            WikipediaService.localizedQueryTitle(
                "Germany", countryISO2: nil, languageCode: "uk"),
            "Germany",
            "a city or region title must not be replaced with its country")
    }

    func test_wikipediaTriviaPrefersLocalizedHistoricalEconomicAndGeographicClues() throws {
        let kyiv = WikipediaTriviaCandidate(
            id: "kyiv", title: "Київ", kind: .city, countryISO2: "UA")
        let lviv = WikipediaTriviaCandidate(
            id: "lviv", title: "Львів", kind: .city, countryISO2: "UA")
        let summary = WikiSummary(
            title: "Київ", description: nil,
            extract: "Це відоме місце. Економіка Києва розвивалася навколо річки протягом століть.",
            thumbnailURL: nil, pageURL: nil)
        let round = try XCTUnwrap(WikipediaTriviaEngine.round(
            candidate: kyiv, summary: summary, pool: [kyiv, lviv], seed: 29))
        XCTAssertTrue(round.question.localizedCaseInsensitiveContains("Економіка"))
        XCTAssertFalse(round.question.localizedCaseInsensitiveContains("Київ"))
    }

    func test_wikipediaTriviaHandlesEveryNewLanguageAndBoundarylessScripts() throws {
        let cases: [(title: String, other: String, extract: String, topics: [String])] = [
            ("Roma", "Milano",
             "È un luogo molto conosciuto. L'economia di Roma si è sviluppata lungo il fiume nel corso di molti secoli.",
             ["economia"]),
            ("서울", "부산",
             "이곳은 오랜 역사를 지닌 유명한 장소입니다. 서울의 경제는 강을 중심으로 여러 세기에 걸쳐 발전했습니다.",
             ["역사", "경제"]),
            ("北京", "上海",
             "这是一个拥有悠久历史的著名地方。北京的经济在河流沿岸发展了许多个世纪，并影响了周边地区。",
             ["历史", "经济"]),
            ("東京", "大阪",
             "ここは長い歴史を持つ有名な場所です。東京の経済は川の周辺で何世紀にもわたって発展しました。",
             ["歴史", "経済"]),
        ]
        for (index, item) in cases.enumerated() {
            let answer = WikipediaTriviaCandidate(
                id: "answer-\(index)", title: item.title, kind: .city, countryISO2: nil)
            let other = WikipediaTriviaCandidate(
                id: "other-\(index)", title: item.other, kind: .city, countryISO2: nil)
            let summary = WikiSummary(
                title: item.title, description: nil, extract: item.extract,
                thumbnailURL: nil, pageURL: nil)
            let round = try XCTUnwrap(WikipediaTriviaEngine.round(
                candidate: answer, summary: summary, pool: [answer, other], seed: UInt64(index + 1)),
                "Trivia round failed for \(item.title)")
            XCTAssertTrue(
                item.topics.contains { round.question.localizedCaseInsensitiveContains($0) },
                "\(item.title): \(round.question)"
            )
            XCTAssertFalse(round.question.localizedCaseInsensitiveContains(item.title), item.title)
        }
    }

    func test_triviaRedactionDoesNotCorruptWordsAndNormalizesSentencePresentation() throws {
        let answer = WikipediaTriviaCandidate(
            id: "us", title: "United States", kind: .country, countryISO2: "US"
        )
        let alternatives = ["Canada", "Mexico", "France", "Brazil", "Japan"].map {
            WikipediaTriviaCandidate(id: $0, title: $0, kind: .country, countryISO2: nil)
        }
        let summary = WikiSummary(
            title: "United States", description: nil,
            extract: "the industrial economy developed across many regions during the twentieth century",
            thumbnailURL: nil, pageURL: nil
        )
        let round = try XCTUnwrap(WikipediaTriviaEngine.round(
            candidate: answer, summary: summary, pool: [answer] + alternatives,
            seed: 22, difficulty: .hard
        ))

        XCTAssertTrue(round.question.hasPrefix("The industrial"))
        XCTAssertTrue(round.question.hasSuffix("."))
        XCTAssertTrue(round.question.contains("industrial"), "US must not redact letters inside industry")
        XCTAssertEqual(round.options.count, 6)
    }

    func test_eachDifficultyChangesQuestionsAndAdjustedScore() throws {
        XCTAssertEqual(TravelGameDifficulty.easy.adjustedScore(points: 8, total: 10), 40)
        XCTAssertEqual(TravelGameDifficulty.medium.adjustedScore(points: 8, total: 10), 80)
        XCTAssertEqual(TravelGameDifficulty.hard.adjustedScore(points: 8, total: 10), 120)

        let catalog = TravelGameEngine.build(
            records: fixtureRecords(), trips: [fixtureTrip()], home: nil, seed: 42
        )
        let whereOptions = (0..<6).map {
            TravelGameDestination(id: "destination-\($0)", title: "Destination \($0)", subtitle: nil)
        }
        let whereRound = WhereWasThisRound(
            id: "photo", assetID: "photo", answer: whereOptions[0], options: whereOptions,
            date: nil, tripTitle: nil, camera: nil, altitudeMeters: nil,
            distanceFromHomeKilometers: nil
        )
        XCTAssertEqual(whereRound.choices(difficulty: .easy, seed: 1).count, 2)
        XCTAssertEqual(whereRound.choices(difficulty: .medium, seed: 1).count, 4)
        XCTAssertEqual(whereRound.choices(difficulty: .hard, seed: 1).count, 6)

        let timeline = try XCTUnwrap(catalog.timelinePuzzles.first)
        XCTAssertEqual(timeline.cards(for: .easy, seed: 1).answer.count, 3)
        XCTAssertEqual(timeline.cards(for: .medium, seed: 1).answer.count, 4)
        XCTAssertEqual(timeline.cards(for: .hard, seed: 1).answer.count, 5)
        XCTAssertGreaterThan(
            PinThePhotoScoring.points(distanceKilometers: 750, difficulty: .easy),
            PinThePhotoScoring.points(distanceKilometers: 750, difficulty: .hard)
        )
    }

    func test_countryCityCandidatesAreBoundedAndFalsePositivesReduceScore() {
        let visited = (0..<8).map {
            TravelGameDestination(id: "visited-\($0)", title: "Visited \($0)", subtitle: "France")
        }
        let unvisited = (0..<20).map {
            TravelGameDestination(id: "other-\($0)", title: "Other \($0)", subtitle: "France")
        }
        let round = CountryOutlineRound(
            id: "FR", answerISO2: "FR", answerName: "France",
            options: [
                .init(id: "FR", title: "France", subtitle: nil),
                .init(id: "AT", title: "Austria", subtitle: nil),
            ],
            visitedCities: visited, unvisitedCities: unvisited
        )

        for difficulty in TravelGameDifficulty.allCases {
            let options = round.cityOptions(difficulty: difficulty, seed: 55)
            XCTAssertLessThanOrEqual(options.count, 12)
            XCTAssertFalse(options.filter(\.visited).isEmpty)
            XCTAssertFalse(options.filter { !$0.visited }.isEmpty)
            let distractorFraction = Double(options.filter { !$0.visited }.count) / Double(options.count)
            XCTAssertGreaterThanOrEqual(distractorFraction, 0.25)
            XCTAssertLessThanOrEqual(distractorFraction, 0.5)
        }
        let options = round.cityOptions(difficulty: .medium, seed: 55)
        let correct = try! XCTUnwrap(options.first(where: \.visited))
        let mistake = try! XCTUnwrap(options.first(where: { !$0.visited }))
        XCTAssertEqual(CountryCityScoring.points(options: options, selectedIDs: [correct.id]), 1)
        XCTAssertEqual(CountryCityScoring.points(
            options: options, selectedIDs: [correct.id, mistake.id]
        ), 0)
        XCTAssertEqual(CountryCityScoring.possible(options: options), options.filter(\.visited).count)
    }

    func test_countryCityRoundRequiresAnUnvisitedChoice() {
        let round = CountryOutlineRound(
            id: "VA", answerISO2: "VA", answerName: "Vatican City", options: [],
            visitedCities: [.init(id: "vatican", title: "Vatican City", subtitle: nil)],
            unvisitedCities: []
        )
        XCTAssertTrue(round.cityOptions(difficulty: .easy, seed: 1).isEmpty)
    }

    func test_legacyScoreKeysRemainReadableAndDifficultyIsRememberedPerGame() throws {
        let suite = "TravelGamesLegacyTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(7, forKey: "travelGames.whereWasThis.bestPoints")
        defaults.set(10, forKey: "travelGames.whereWasThis.bestTotal")
        defaults.set(4, forKey: "travelGames.whereWasThis.playCount")

        let legacy = TravelGameScoreStore.score(for: .whereWasThis, defaults: defaults)
        XCTAssertEqual(legacy.bestPoints, 7)
        XCTAssertEqual(legacy.bestTotal, 10)
        XCTAssertEqual(legacy.difficulty, .medium)
        _ = TravelGameScoreStore.record(
            kind: .whereWasThis, points: 6, total: 10, difficulty: .hard, defaults: defaults
        )
        XCTAssertEqual(defaults.integer(forKey: "travelGames.whereWasThis.bestPoints"), 7)
        XCTAssertEqual(defaults.integer(forKey: "travelGames.whereWasThis.bestTotal"), 10)

        TravelGameDifficultyStore.setDifficulty(.hard, for: .whereWasThis, defaults: defaults)
        TravelGameDifficultyStore.setDifficulty(.easy, for: .pinThePhoto, defaults: defaults)
        XCTAssertEqual(TravelGameDifficultyStore.difficulty(for: .whereWasThis, defaults: defaults), .hard)
        XCTAssertEqual(TravelGameDifficultyStore.difficulty(for: .pinThePhoto, defaults: defaults), .easy)
    }

    func test_scoreComparisonAndRememberedSessionLengthNormalizeDifferentDurations() throws {
        let suite = "TravelGamesComparisonTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(TravelGameScoreStore.recordResult(
            kind: .countryOutline, points: 4, total: 5, defaults: defaults).comparison, .newBest)
        XCTAssertEqual(TravelGameScoreStore.recordResult(
            kind: .countryOutline, points: 8, total: 10, defaults: defaults).comparison, .matchedBest)
        XCTAssertEqual(TravelGameScoreStore.recordResult(
            kind: .countryOutline, points: 3, total: 5, defaults: defaults).comparison, .none)
        TravelGameSessionStore.setLength(17, for: .countryOutline, defaults: defaults)
        XCTAssertEqual(TravelGameSessionStore.length(for: .countryOutline, available: 12, defaults: defaults), 12)
        XCTAssertEqual(TravelGameSessionStore.length(for: .countryOutline, available: 20, defaults: defaults), 17)
    }

    func test_scoreStoreClampsCorruptValuesKeepsBestAndResets() throws {
        let suite = "TravelGamesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(999, forKey: "travelGames.whereWasThis.bestPoints")
        defaults.set(4, forKey: "travelGames.whereWasThis.bestTotal")
        defaults.set(-9, forKey: "travelGames.whereWasThis.playCount")

        XCTAssertEqual(
            TravelGameScoreStore.score(for: .whereWasThis, defaults: defaults),
            .init(bestPoints: 4, bestTotal: 4, playCount: 0)
        )
        _ = TravelGameScoreStore.record(
            kind: .whereWasThis, points: -3, total: 10, defaults: defaults
        )
        let best = TravelGameScoreStore.record(
            kind: .whereWasThis, points: 8, total: 10, defaults: defaults
        )
        XCTAssertEqual(best.bestPercent, 100)
        XCTAssertEqual(best.playCount, 2)

        TravelGameScoreStore.reset(defaults: defaults)
        XCTAssertEqual(
            TravelGameScoreStore.score(for: .whereWasThis, defaults: defaults),
            .init(bestPoints: 0, bestTotal: 0, playCount: 0)
        )
    }

    func test_benchmarkLargeLibraryGameGeneration() throws {
        let tier = BenchFixtures.Tier.stress
        try XCTSkipUnless(BenchTiers.includes(tier), "stress tier disabled for this run")
        let metadata = BenchFixtures.photoMetadataPayload(tier: tier)
        let records = PhotoSearchEngine.build(metadata: metadata, userData: .init())
        XCTAssertEqual(records.count, 82_000)
        var catalog = TravelGameCatalog(whereRounds: [], timelinePuzzles: [])

        Bench.measure(
            "travelGames.build@stress", op: "travelGames.build", tier: tier,
            iterations: 3, warmup: 1
        ) {
            catalog = TravelGameEngine.build(records: records, trips: [], home: nil, seed: 1)
        }

        XCTAssertFalse(catalog.whereRounds.isEmpty)
        XCTAssertEqual(catalog.pinRounds.count, 40)
        XCTAssertLessThanOrEqual(catalog.whereRounds.count, 40)
        XCTAssertLessThanOrEqual(catalog.timelinePuzzles.count, 40)
    }
}
