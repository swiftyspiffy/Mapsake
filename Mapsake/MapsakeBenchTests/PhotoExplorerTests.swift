//
//  PhotoExplorerTests.swift
//  MapsakeBenchTests
//
//  Correctness coverage for searchable metadata and the user-authored organization sidecar.
//

import XCTest
@testable import Mapsake

@MainActor
final class UserPhotoExplorerTests: XCTestCase {
    private var original = PhotoLibraryBackup()
    private var preparedPersistentStore = false

    override func setUp() async throws {
        try XCTSkipUnless(Bench.allowsPersistentStores,
                          "Photo Explorer benchmarks require disposable metadata stores")
        original = PhotoLibraryUserStore.shared.backupSnapshot
        preparedPersistentStore = true
        PhotoLibraryUserStore.shared.reset()
    }

    override func tearDown() async throws {
        guard preparedPersistentStore else { return }
        PhotoLibraryUserStore.shared.reset()
        PhotoLibraryUserStore.shared.merge(original)
        preparedPersistentStore = false
    }

    func testPendingIndexWriteCannotRestoreResetCache() {
        PhotoSearchIndexStore.reset()
        _ = PhotoSearchIndexStore.records(userData: .init())
        PhotoSearchIndexStore.waitForPendingWritesForTesting()
        XCTAssertGreaterThan(PhotoSearchIndexStore.diskSizeBytes, 0)
        _ = PhotoSearchIndexStore.records(userData: .init(locationNotes: ["test": "changed"]))
        PhotoSearchIndexStore.reset()
        PhotoSearchIndexStore.waitForPendingWritesForTesting()
        XCTAssertEqual(PhotoSearchIndexStore.diskSizeBytes, 0)
    }

    func testLocationFavoritesAndNotesRoundTripWithoutPhotoBytes() throws {
        let store = PhotoLibraryUserStore.shared
        let city = PhotoLocationContext(key: "city:5128581", name: "New York City", kind: "city")
        let country = PhotoLocationContext(key: "country:US", name: "United States", kind: "country")

        store.setNote("The view from the ferry", for: "asset-1")
        store.setOrganization(tags: ["Skyline", "Ferry"], rating: 5, colorLabel: .blue, for: "asset-1")
        store.toggleFavorite("asset-1", at: city)
        store.setLocationNote("Come back in autumn", for: country)
        var savedFilters = PhotoSearchFilters()
        savedFilters.minimumRating = 4
        store.saveSearch(name: "Best skyline photos", query: "New York", filters: savedFilters)
        store.recordSearch(query: "favorite photos from New York", filters: .init())

        XCTAssertEqual(store.note(for: "asset-1"), "The view from the ferry")
        XCTAssertTrue(store.isFavorite("asset-1", at: city))
        XCTAssertFalse(store.isFavorite("asset-1", at: country))
        XCTAssertTrue(store.isFavorite("asset-1"))
        XCTAssertEqual(store.locationNote(for: country), "Come back in autumn")
        XCTAssertEqual(store.annotation(for: "asset-1")?.tags, ["Ferry", "Skyline"])
        XCTAssertEqual(store.annotation(for: "asset-1")?.rating, 5)
        XCTAssertEqual(store.annotation(for: "asset-1")?.colorLabel, .blue)
        XCTAssertEqual(store.backupSnapshot.savedSearches.count, 1)
        XCTAssertEqual(store.backupSnapshot.searchHistory.count, 1)

        let data = try JSONEncoder().encode(store.backupSnapshot)
        let restored = try JSONDecoder().decode(PhotoLibraryBackup.self, from: data)
        XCTAssertEqual(restored, store.backupSnapshot)
        XCTAssertLessThan(data.count, 5_000, "photo organization must not contain image data")
    }

    func testSearchCoversLocationNotesCameraElevationSpeedSourceAndFlags() {
        let now = Date.now
        let metadata: [String: PhotoMeta] = [
            "jfk-photo": PhotoMeta(lat: 40.6413, lon: -73.7781, date: now,
                                   device: "iPhone 17 Pro", altitude: 8, speed: 0,
                                   screenshot: false, edited: true),
            "immich:alps-photo": PhotoMeta(lat: 46.8182, lon: 8.2275, date: now,
                                           device: "Sony A7 IV", altitude: 2_100, speed: 4,
                                           screenshot: true, edited: false),
        ]
        let user = PhotoLibraryBackup(photos: [
            "jfk-photo": PhotoUserAnnotation(note: "Sunset at the terminal", generalFavorite: true,
                                              tags: ["Window seat"], rating: 5, colorLabel: .orange)
        ])
        let records = PhotoSearchEngine.build(metadata: metadata, userData: user)
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(PhotoSearchEngine.filter(records, query: "JFK", filters: .init()).map(\.id), ["jfk-photo"])
        XCTAssertEqual(PhotoSearchEngine.filter(records, query: "sunset", filters: .init()).map(\.id), ["jfk-photo"])
        XCTAssertEqual(PhotoSearchEngine.filter(records,
                                                 query: "show me favorite photos at least 4 stars from JFK",
                                                 filters: .init()).map(\.id), ["jfk-photo"])
        XCTAssertEqual(PhotoSearchEngine.filter(records, query: "photos above 2000 meters",
                                                 filters: .init()).map(\.id), ["immich:alps-photo"])

        var filters = PhotoSearchFilters()
        filters.cameras = ["Sony A7 IV"]
        filters.elevation = .mountains
        filters.motion = .moving
        filters.source = .immich
        filters.screenshotsOnly = true
        XCTAssertEqual(PhotoSearchEngine.filter(records, query: "", filters: filters).map(\.id), ["immich:alps-photo"])

        filters.reset()
        filters.favoritesOnly = true
        filters.notesOnly = true
        filters.editedOnly = true
        XCTAssertEqual(PhotoSearchEngine.filter(records, query: "", filters: filters).map(\.id), ["jfk-photo"])

        filters.reset()
        filters.elevation = .custom
        filters.customElevationMinMeters = 2_000
        filters.customElevationMaxMeters = 2_200
        filters.motion = .custom
        filters.customSpeedMinMetersPerSecond = 3
        filters.customSpeedMaxMetersPerSecond = 5
        XCTAssertEqual(PhotoSearchEngine.filter(records, query: "", filters: filters).map(\.id),
                       ["immich:alps-photo"])

        filters.reset()
        filters.tags = ["Window seat"]
        filters.minimumRating = 4
        filters.colorLabels = [.orange]
        filters.geographicBounds = PhotoGeoBounds(north: 41, south: 40, east: -73, west: -74)
        XCTAssertEqual(PhotoSearchEngine.filter(records, query: "", filters: filters).map(\.id), ["jfk-photo"])
    }

    func testGeneratedCollectionsAreSearchableAndTripsStayRegenerable() {
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.date(from: DateComponents(year: 2026, month: 5, day: 1))!
        var metadata: [String: PhotoMeta] = [:]
        for index in 0..<5 {
            metadata["trip-\(index)"] = PhotoMeta(
                lat: 41.9028, lon: 12.4964,
                date: calendar.date(byAdding: .day, value: index, to: start),
                device: "iPhone 17 Pro", altitude: 20, speed: nil,
                screenshot: false, edited: false)
        }
        let records = PhotoSearchEngine.build(metadata: metadata, userData: .init())
        let collections = PhotoSmartCollectionEngine.build(records)
        let trip = collections.first { $0.kind == .trip }
        XCTAssertNotNil(trip)
        XCTAssertEqual(records.filter { trip?.matches($0) == true }.count, 5)
        XCTAssertTrue(collections.contains { $0.kind == .camera && $0.value == "iPhone 17 Pro" })
        XCTAssertTrue(collections.contains { $0.kind == .year && $0.value == "2026" })
    }

    func testSearchHistoryDeduplicatesAndStaysBounded() {
        let store = PhotoLibraryUserStore.shared
        for index in 0..<30 { store.recordSearch(query: "Search \(index)", filters: .init()) }
        store.recordSearch(query: "Search 29", filters: .init())
        XCTAssertEqual(store.backupSnapshot.searchHistory.count, 25)
        XCTAssertEqual(store.backupSnapshot.searchHistory.first?.query, "Search 29")
        store.merge(PhotoLibraryBackup(searchHistory: [
            PhotoSearchHistoryEntry(query: "search 29", filters: .init(), searchedAt: .now)
        ]))
        XCTAssertEqual(store.backupSnapshot.searchHistory.count, 25)
        XCTAssertEqual(store.backupSnapshot.searchHistory.first?.query, "search 29")
    }

    func testNaturalLanguageSearchUnderstandsSupportedLanguages() {
        let german = PhotoNaturalLanguageQuery.parse("Favoriten uber 3000 Meter letztes Jahr")
        XCTAssertTrue(german.favoritesOnly)
        XCTAssertEqual(german.minimumAltitudeMeters, 3_000)
        XCTAssertEqual(german.relativeDate, .previousYear)

        let spanish = PhotoNaturalLanguageQuery.parse("fotos al menos 4 estrellas mas de 100 km/h")
        XCTAssertEqual(spanish.minimumRating, 4)
        XCTAssertEqual(spanish.minimumSpeedMetersPerSecond ?? 0, 100 / 3.6, accuracy: 0.001)

        let french = PhotoNaturalLanguageQuery.parse("photos avec notes cette annee")
        XCTAssertTrue(french.notesOnly)
        XCTAssertEqual(french.relativeDate, .thisYear)

        let portuguese = PhotoNaturalLanguageQuery.parse("favoritas abaixo de 100 pes")
        XCTAssertTrue(portuguese.favoritesOnly)
        XCTAssertEqual(portuguese.maximumAltitudeMeters ?? 0, 100 / 3.28084, accuracy: 0.001)

        let italian = PhotoNaturalLanguageQuery.parse("foto preferite con note l'anno scorso")
        XCTAssertTrue(italian.favoritesOnly)
        XCTAssertTrue(italian.notesOnly)
        XCTAssertEqual(italian.relativeDate, .previousYear)

        let russian = PhotoNaturalLanguageQuery.parse("избранные фото с заметками в этом году")
        XCTAssertTrue(russian.favoritesOnly)
        XCTAssertTrue(russian.notesOnly)
        XCTAssertEqual(russian.relativeDate, .thisYear)

        let ukrainian = PhotoNaturalLanguageQuery.parse("обрані фото з нотатками минулого року")
        XCTAssertTrue(ukrainian.favoritesOnly)
        XCTAssertTrue(ukrainian.notesOnly)
        XCTAssertEqual(ukrainian.relativeDate, .previousYear)

        let japanese = PhotoNaturalLanguageQuery.parse("今年のお気に入りの写真を見せて")
        XCTAssertTrue(japanese.favoritesOnly)
        XCTAssertEqual(japanese.relativeDate, .thisYear)

        let korean = PhotoNaturalLanguageQuery.parse("올해 즐겨찾기 사진 보여줘")
        XCTAssertTrue(korean.favoritesOnly)
        XCTAssertEqual(korean.relativeDate, .thisYear)

        let chinese = PhotoNaturalLanguageQuery.parse("显示今年已收藏的已编辑截图 5星")
        XCTAssertTrue(chinese.favoritesOnly)
        XCTAssertTrue(chinese.editedOnly)
        XCTAssertTrue(chinese.screenshotsOnly)
        XCTAssertEqual(chinese.minimumRating, 5)
        XCTAssertEqual(chinese.relativeDate, .thisYear)
    }

    func testFinnishAndBulgarianPhotoQueriesConsumeNativeIntentsWithoutLeavingFalsePlaceTokens() {
        let finnish = PhotoNaturalLanguageQuery.parse("Näytä suosikit muistiinpanoilla viime vuodelta")
        XCTAssertTrue(finnish.favoritesOnly)
        XCTAssertTrue(finnish.notesOnly)
        XCTAssertEqual(finnish.relativeDate, .previousYear)
        XCTAssertEqual(finnish.textTokens, [])

        let bulgarian = PhotoNaturalLanguageQuery.parse("Покажи любимите снимки с бележки тази година")
        XCTAssertTrue(bulgarian.favoritesOnly)
        XCTAssertTrue(bulgarian.notesOnly)
        XCTAssertEqual(bulgarian.relativeDate, .thisYear)
        XCTAssertEqual(bulgarian.textTokens, [])

        for text in ["Muokatut kuvakaappaukset vähintään 4 tähteä",
                     "Редактирани екранни снимки поне 4 звезди"] {
            let query = PhotoNaturalLanguageQuery.parse(text)
            XCTAssertTrue(query.editedOnly)
            XCTAssertTrue(query.screenshotsOnly)
            XCTAssertEqual(query.minimumRating, 4)
            XCTAssertEqual(query.textTokens, [])
        }
    }

    func testNaturalLanguageSearchCorrectsTyposWithoutChangingKnownMetadata() {
        let vocabulary = PhotoQueryVocabulary(values: ["Italy", "Fujifilm", "New York"])
        let normalizer = PhotoQueryNormalizer.shared
        let correction = normalizer.normalize(
            "favrite Fujifilm photos from Itlay last yaer",
            vocabulary: vocabulary,
            useSystemSuggestions: false,
            useSemanticSuggestions: false)

        XCTAssertEqual(correction.correctedQuery, "favorite Fujifilm photos from Italy last year")
        XCTAssertEqual(correction.changes.map(\.original), ["favrite", "Itlay", "yaer"])
        XCTAssertFalse(correction.changes.contains { $0.original == "Fujifilm" })
    }

    func testNaturalLanguageSearchMapsSafeRelatedWords() {
        let normalizer = PhotoQueryNormalizer.shared
        let correction = normalizer.normalize(
            "starred photos with memos",
            vocabulary: .init(),
            useSystemSuggestions: false,
            useSemanticSuggestions: false)

        XCTAssertEqual(correction.correctedQuery, "favorite photos with notes")
        XCTAssertTrue(correction.changes.allSatisfy { $0.kind == .meaning })
        let parsed = PhotoNaturalLanguageQuery.parse(correction.correctedQuery)
        XCTAssertTrue(parsed.favoritesOnly)
        XCTAssertTrue(parsed.notesOnly)
    }

    func testNaturalLanguageSearchUnderstandsAdditionalIndexedMetadata() {
        let parsed = PhotoNaturalLanguageQuery.parse(
            "edited screenshots from Immich in Reykjavik in 2024")

        XCTAssertTrue(parsed.editedOnly)
        XCTAssertTrue(parsed.screenshotsOnly)
        XCTAssertEqual(parsed.source, .immich)
        XCTAssertEqual(parsed.absoluteYear, 2024)
        XCTAssertEqual(parsed.textTokens, ["reykjavik"])
    }

    func testStructuredOnDeviceIntentProducesValidatedDeterministicFilters() {
        let intent = PhotoModelSearchIntent(
            searchTerms: ["Paris", "Canon"], favoritesOnly: true, notesOnly: false,
            screenshotsOnly: true, editedOnly: false, minimumRating: 8,
            minimumAltitudeMeters: 1_000, maximumAltitudeMeters: 99_000,
            minimumSpeedMetersPerSecond: 20, maximumSpeedMetersPerSecond: -1,
            year: 2024, source: .photos)
        let parsed = intent.naturalQuery(now: Date(timeIntervalSince1970: 1_767_225_600))

        XCTAssertEqual(parsed.textTokens, ["paris", "canon"])
        XCTAssertTrue(parsed.favoritesOnly)
        XCTAssertTrue(parsed.screenshotsOnly)
        XCTAssertEqual(parsed.minimumRating, 5)
        XCTAssertEqual(parsed.minimumAltitudeMeters, 1_000)
        XCTAssertNil(parsed.maximumAltitudeMeters)
        XCTAssertEqual(parsed.minimumSpeedMetersPerSecond, 20)
        XCTAssertNil(parsed.maximumSpeedMetersPerSecond)
        XCTAssertEqual(parsed.absoluteYear, 2024)
        XCTAssertEqual(parsed.source, .photos)
    }

    func testPersistedIndexRoundTripAndUserRefresh() throws {
        let metadata = [
            "asset-1": PhotoMeta(lat: 40.6413, lon: -73.7781, date: .now,
                                 device: "iPhone 17 Pro", altitude: 12, speed: 0,
                                 screenshot: false, edited: false)
        ]
        let firstUser = PhotoLibraryBackup(photos: [
            "asset-1": PhotoUserAnnotation(note: "First note", generalFavorite: false)
        ])
        let records = PhotoSearchEngine.build(metadata: metadata, userData: firstUser)
        let data = try PhotoSearchIndexStore.encodedCacheForTesting(records: records, userData: firstUser)
        let restored = try PhotoSearchIndexStore.decodedCacheForTesting(data)

        XCTAssertEqual(restored.records.map(\.id), records.map(\.id))
        XCTAssertEqual(restored.records.first?.baseSearchableText, records.first?.baseSearchableText)
        XCTAssertEqual(restored.userData, firstUser)
        XCTAssertLessThan(data.count, 20_000, "derived index must contain metadata, not image bytes")

        let updatedUser = PhotoLibraryBackup(photos: [
            "asset-1": PhotoUserAnnotation(note: "Runway reunion", generalFavorite: true)
        ])
        let refreshed = PhotoSearchEngine.refreshUserData(in: restored.records, userData: updatedUser)
        XCTAssertEqual(refreshed.first?.baseSearchableText, records.first?.baseSearchableText)
        XCTAssertEqual(PhotoSearchEngine.filter(refreshed, query: "reunion", filters: .init()).map(\.id),
                       ["asset-1"])
        XCTAssertTrue(refreshed.first?.isFavorite == true)
    }

    private func organizationFixture(records: [PhotoSearchRecord], annotationCount: Int)
        -> PhotoLibraryBackup {
        let photos = Dictionary(uniqueKeysWithValues: records.prefix(annotationCount).enumerated().map {
            index, record in
            (record.id, PhotoUserAnnotation(
                note: index.isMultiple(of: 3) ? "Private trip note \(index)" : nil,
                generalFavorite: index.isMultiple(of: 4),
                tags: ["Trip \(index % 12)", "Camera \(index % 4)"],
                rating: index % 6,
                colorLabel: PhotoColorLabel.allCases[index % PhotoColorLabel.allCases.count],
                updatedAt: BenchFixtures.baseDate.addingTimeInterval(Double(index))))
        })
        var filters = PhotoSearchFilters()
        filters.minimumRating = 4
        filters.elevation = .highAltitude
        let saved = (0..<10).map {
            PhotoSavedSearch(name: "Saved search \($0)", query: "favorite trip \($0)", filters: filters,
                             createdAt: BenchFixtures.baseDate.addingTimeInterval(Double($0)))
        }
        let history = (0..<25).map {
            PhotoSearchHistoryEntry(query: "recent search \($0)", filters: filters,
                                    searchedAt: BenchFixtures.baseDate.addingTimeInterval(Double($0)))
        }
        return PhotoLibraryBackup(photos: photos, savedSearches: saved, searchHistory: history)
    }

    func test_benchmark_mediumPhotoLibraryIndexAndSearch() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let localizedQueries = [
            "favorite photos last year", "Favoriten letztes Jahr", "favoritas el ano pasado",
            "favoris l’annee derniere", "foto preferite l'anno scorso", "favoritas ano passado",
            "昨年のお気に入りの写真", "작년 즐겨찾기 사진", "избранные фото в прошлом году",
            "обрані фото минулого року", "显示去年已收藏的照片",
        ]
        var localizedFacets = 0
        Bench.measure(
            "localization.queryParse@medium", op: "localization.query.parse", tier: tier,
            iterations: 100, warmup: 5, batch: 10
        ) {
            localizedFacets = localizedQueries.reduce(into: 0) { count, query in
                let parsed = PhotoNaturalLanguageQuery.parse(query)
                count += parsed.favoritesOnly ? 1 : 0
                count += parsed.relativeDate == .previousYear ? 1 : 0
            }
        }
        XCTAssertEqual(localizedFacets, localizedQueries.count * 2)

        let metadata = BenchFixtures.photoMetadataPayload(tier: tier)
        let user = PhotoLibraryBackup(photos: [
            "bench-000003": PhotoUserAnnotation(note: "Favorite mountain train", generalFavorite: true)
        ])
        var records: [PhotoSearchRecord] = []
        Bench.measure("photoExplorer.index@\(tier.rawValue)", op: "photoExplorer.index", tier: tier,
                      iterations: 3, warmup: 0) {
            records = PhotoSearchEngine.build(metadata: metadata, userData: user)
        }
        XCTAssertEqual(records.count, metadata.count)

        var vocabulary = PhotoQueryVocabulary()
        Bench.measure("photoExplorer.queryVocabulary@\(tier.rawValue)",
                      op: "photoExplorer.query.vocabulary", tier: tier, iterations: 5, warmup: 1) {
            vocabulary = PhotoQueryVocabulary(records: records)
        }
        // Skipping repeated names must give the same words as adding every photo's names.
        let names = records.flatMap { record in
            [record.city, record.region, record.country, record.airport, record.meta.device].compactMap { $0 }
                + record.tags + record.favoriteLocationNames
        }
        let everyName = PhotoQueryVocabulary(values: names)
        let words = Set(names.flatMap { $0.components(separatedBy: CharacterSet.alphanumerics.inverted) }
            .map(PhotoQueryVocabulary.folded))
        XCTAssertGreaterThan(words.count, 10)
        for word in words {
            XCTAssertEqual(vocabulary.preferredWord(for: word), everyName.preferredWord(for: word))
        }
        XCTAssertEqual(Set(vocabulary.candidates(nearLength: 50, distance: 50)),
                       Set(everyName.candidates(nearLength: 50, distance: 50)))
        let normalizer = PhotoQueryNormalizer.shared
        var correctedQuery = ""
        Bench.measure("photoExplorer.queryNormalize@\(tier.rawValue)",
                      op: "photoExplorer.query.normalize", tier: tier, iterations: 20, warmup: 2) {
            correctedQuery = normalizer.normalize(
                "favrite Canonn photos abve 3000 meters last yaer", vocabulary: vocabulary,
                useSystemSuggestions: false, useSemanticSuggestions: false).correctedQuery
        }
        XCTAssertEqual(correctedQuery, "favorite Canon photos above 3000 meters last year")

        var collections: [PhotoSmartCollection] = []
        Bench.measure("photoExplorer.collections@\(tier.rawValue)", op: "photoExplorer.collections", tier: tier,
                      iterations: 10, warmup: 1) {
            collections = PhotoSmartCollectionEngine.build(records)
        }
        XCTAssertFalse(collections.isEmpty)

        let selectedCollection = try XCTUnwrap(collections.first { $0.kind == .country })
        var collectionResults: [PhotoSearchRecord] = []
        Bench.measure("photoExplorer.search.smartCollection@\(tier.rawValue)",
                      op: "photoExplorer.search", tier: tier, iterations: 15, warmup: 2) {
            let selected = records.filter(selectedCollection.matches)
            collectionResults = PhotoSearchEngine.filter(selected, query: "", filters: .init())
        }
        XCTAssertEqual(collectionResults.count, selectedCollection.count)

        var timeline: [PhotoTimelineDay] = []
        Bench.measure("photoExplorer.timeline@\(tier.rawValue)", op: "photoExplorer.timeline", tier: tier,
                      iterations: 10, warmup: 1) {
            timeline = PhotoTimelineDay.make(records)
        }
        XCTAssertFalse(timeline.isEmpty)

        var filters = PhotoSearchFilters()
        filters.elevation = .highAltitude
        var results: [PhotoSearchRecord] = []
        Bench.measure("photoExplorer.search@\(tier.rawValue)", op: "photoExplorer.search", tier: tier,
                      iterations: 15, warmup: 2) {
            results = PhotoSearchEngine.filter(records, query: "Canon", filters: filters)
        }
        XCTAssertFalse(results.isEmpty)
        XCTAssertTrue(results.allSatisfy { $0.meta.altitude.map { $0 >= 3_000 } == true })

        var naturalResults: [PhotoSearchRecord] = []
        Bench.measure("photoExplorer.search.naturalLanguage@\(tier.rawValue)",
                      op: "photoExplorer.search", tier: tier, iterations: 15, warmup: 2) {
            naturalResults = PhotoSearchEngine.filter(
                records, query: "Canon photos above 3000 meters", filters: .init())
        }
        XCTAssertFalse(naturalResults.isEmpty)
        XCTAssertTrue(naturalResults.allSatisfy {
            $0.meta.device == "Canon EOS R6" && $0.meta.altitude.map { $0 >= 3_000 } == true
        })

        var mapFilters = PhotoSearchFilters()
        mapFilters.geographicBounds = PhotoGeoBounds(north: 39, south: 36, east: -121, west: -124)
        var mapResults: [PhotoSearchRecord] = []
        Bench.measure("photoExplorer.search.mapArea@\(tier.rawValue)",
                      op: "photoExplorer.search", tier: tier, iterations: 15, warmup: 2) {
            mapResults = PhotoSearchEngine.filter(records, query: "", filters: mapFilters)
        }
        XCTAssertFalse(mapResults.isEmpty)
        XCTAssertTrue(mapResults.allSatisfy {
            mapFilters.geographicBounds?.contains(latitude: $0.meta.lat, longitude: $0.meta.lon) == true
        })

        let organization = organizationFixture(records: records, annotationCount: 1_000)
        var refreshed: [PhotoSearchRecord] = []
        Bench.measure("photoExplorer.userDataRefresh@\(tier.rawValue)",
                      op: "photoExplorer.userDataRefresh", tier: tier, iterations: 10, warmup: 1) {
            refreshed = PhotoSearchEngine.refreshUserData(in: records, userData: organization)
        }
        XCTAssertEqual(refreshed.count, records.count)

        let organizationEncoder = JSONEncoder()
        var organizationData = Data()
        try Bench.measure("photoExplorer.organizationEncode@\(tier.rawValue)", tier: tier,
                          iterations: 10, warmup: 1) {
            organizationData = try organizationEncoder.encode(organization)
        }
        XCTAssertFalse(organizationData.isEmpty)
        XCTAssertLessThan(organizationData.count, 2_000_000,
                          "organization sidecar must remain metadata-only")

        let candidates = records.prefix(500).enumerated().compactMap { index, record in
            record.meta.date.map { (id: "unlocated-\(index)", date: $0.addingTimeInterval(30)) }
        }
        var locationSuggestions: [PhotoLocationSuggestion] = []
        Bench.measure("photoExplorer.locationSuggestions@\(tier.rawValue)",
                      op: "photoExplorer.locationSuggestions", tier: tier,
                      iterations: 5, warmup: 1) {
            locationSuggestions = PhotoLocationSuggestionEngine.suggestionsForTesting(
                candidateDates: candidates, from: records, limit: candidates.count)
        }
        XCTAssertFalse(locationSuggestions.isEmpty)

        let cacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapsake-photo-explorer-medium.cache")
        defer { try? FileManager.default.removeItem(at: cacheURL) }
        var savedCacheBytes = 0
        try Bench.measure("photoExplorer.cacheSave@\(tier.rawValue)",
                          op: "photoExplorer.cache.save", tier: tier, iterations: 3, warmup: 1) {
            let encoded = try PhotoSearchIndexStore.encodedCacheForTesting(records: records, userData: user)
            try encoded.write(to: cacheURL, options: .atomic)
            savedCacheBytes = encoded.count
        }
        XCTAssertGreaterThan(savedCacheBytes, 0)

        let data = try PhotoSearchIndexStore.encodedCacheForTesting(records: records, userData: user)
        var restored: [PhotoSearchRecord] = []
        Bench.measure("photoExplorer.cacheDecode@\(tier.rawValue)", op: "photoExplorer.cache.decode", tier: tier,
                      iterations: 5, warmup: 1) {
            restored = (try? PhotoSearchIndexStore.decodedCacheForTesting(data).records) ?? []
        }
        XCTAssertEqual(restored.count, records.count)
    }

    func test_benchmark_stressPhotoLibraryCacheRestore() throws {
        let tier = BenchFixtures.Tier.stress
        try XCTSkipUnless(BenchTiers.includes(tier), "stress tier disabled for this run")
        let metadata = BenchFixtures.photoMetadataPayload(tier: tier)
        var records: [PhotoSearchRecord] = []
        Bench.measure("photoExplorer.index@\(tier.rawValue)", op: "photoExplorer.index", tier: tier,
                      iterations: 1, warmup: 0) {
            records = PhotoSearchEngine.build(metadata: metadata, userData: .init())
        }
        XCTAssertEqual(records.count, 82_000)

        var vocabulary = PhotoQueryVocabulary()
        Bench.measure("photoExplorer.queryVocabulary@\(tier.rawValue)",
                      op: "photoExplorer.query.vocabulary", tier: tier, iterations: 2, warmup: 1) {
            vocabulary = PhotoQueryVocabulary(records: records)
        }
        let normalizer = PhotoQueryNormalizer.shared
        var correctedQuery = ""
        Bench.measure("photoExplorer.queryNormalize@\(tier.rawValue)",
                      op: "photoExplorer.query.normalize", tier: tier, iterations: 5, warmup: 1) {
            correctedQuery = normalizer.normalize(
                "favrite Canonn photos abve 3000 meters last yaer", vocabulary: vocabulary,
                useSystemSuggestions: false, useSemanticSuggestions: false).correctedQuery
        }
        XCTAssertEqual(correctedQuery, "favorite Canon photos above 3000 meters last year")

        var collections: [PhotoSmartCollection] = []
        Bench.measure("photoExplorer.collections@\(tier.rawValue)", op: "photoExplorer.collections", tier: tier,
                      iterations: 3, warmup: 1) {
            collections = PhotoSmartCollectionEngine.build(records)
        }
        XCTAssertFalse(collections.isEmpty)
        var timeline: [PhotoTimelineDay] = []
        Bench.measure("photoExplorer.timeline@\(tier.rawValue)", op: "photoExplorer.timeline", tier: tier,
                      iterations: 3, warmup: 1) {
            timeline = PhotoTimelineDay.make(records)
        }
        XCTAssertFalse(timeline.isEmpty)

        var naturalResults: [PhotoSearchRecord] = []
        Bench.measure("photoExplorer.search.naturalLanguage@\(tier.rawValue)",
                      op: "photoExplorer.search", tier: tier, iterations: 3, warmup: 1) {
            naturalResults = PhotoSearchEngine.filter(
                records, query: "Canon photos above 3000 meters", filters: .init())
        }
        XCTAssertFalse(naturalResults.isEmpty)

        var mapFilters = PhotoSearchFilters()
        mapFilters.geographicBounds = PhotoGeoBounds(north: 39, south: 36, east: -121, west: -124)
        var mapResults: [PhotoSearchRecord] = []
        Bench.measure("photoExplorer.search.mapArea@\(tier.rawValue)",
                      op: "photoExplorer.search", tier: tier, iterations: 3, warmup: 1) {
            mapResults = PhotoSearchEngine.filter(records, query: "", filters: mapFilters)
        }
        XCTAssertFalse(mapResults.isEmpty)

        let cacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapsake-photo-explorer-stress.cache")
        defer { try? FileManager.default.removeItem(at: cacheURL) }
        var savedCacheBytes = 0
        try Bench.measure("photoExplorer.cacheSave@\(tier.rawValue)",
                          op: "photoExplorer.cache.save", tier: tier, iterations: 1, warmup: 0) {
            let encoded = try PhotoSearchIndexStore.encodedCacheForTesting(
                records: records, userData: .init())
            try encoded.write(to: cacheURL, options: .atomic)
            savedCacheBytes = encoded.count
        }
        XCTAssertGreaterThan(savedCacheBytes, 0)

        let data = try PhotoSearchIndexStore.encodedCacheForTesting(records: records, userData: .init())
        print("PHOTO_EXPLORER_STRESS_CACHE_BYTES=\(data.count)")

        var restored: [PhotoSearchRecord] = []
        Bench.measure("photoExplorer.cacheDecode@\(tier.rawValue)", op: "photoExplorer.cache.decode", tier: tier,
                      iterations: 3, warmup: 1) {
            restored = (try? PhotoSearchIndexStore.decodedCacheForTesting(data).records) ?? []
        }
        XCTAssertEqual(restored.count, 82_000)

        let updatedUser = PhotoLibraryBackup(photos: [
            "bench-000003": PhotoUserAnnotation(note: "Favorite mountain train", generalFavorite: true)
        ])
        var refreshed: [PhotoSearchRecord] = []
        Bench.measure("photoExplorer.userDataRefresh@\(tier.rawValue)",
                      op: "photoExplorer.userDataRefresh", tier: tier,
                      iterations: 3, warmup: 1) {
            refreshed = PhotoSearchEngine.refreshUserData(in: restored, userData: updatedUser)
        }
        XCTAssertEqual(refreshed.count, 82_000)
        XCTAssertTrue(refreshed.first?.isFavorite == true)
    }
}
