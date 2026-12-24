import XCTest
import SwiftData
@testable import Mapsake

@MainActor
final class SyncStorage1124Tests: XCTestCase {
    func testUnchangedCloudPhotoLibraryDoesNotInvalidateSearchIndex() {
        guard Bench.allowsPersistentStores else { return }
        let store = PhotoLibraryUserStore.shared
        let prior = store.backupSnapshot
        let revision = store.revision
        let indexRevision = store.indexRevision
        for _ in 0..<20 {
            store.applySynced(annotations: prior.photos, deletedAnnotationPortableIDs: [:],
                locationNotes: prior.locationNotes, deletedLocationNoteKeys: [],
                savedSearches: prior.savedSearches, deletedSavedSearchIDs: [],
                searchHistory: prior.searchHistory, deletedSearchHistoryIDs: [])
        }
        XCTAssertEqual(store.revision, revision, "No-op cloud imports must not rewrite photo organization")
        XCTAssertEqual(store.indexRevision, indexRevision, "No-op imports must not rebuild the photo search index")
        XCTAssertEqual(store.backupSnapshot.photos, prior.photos)
        XCTAssertEqual(store.backupSnapshot.locationNotes, prior.locationNotes)
    }

    func testSearchPayloadComparisonDoesNotIgnoreNewFieldsRealEditsOrOrderedArrays() throws {
        func data(_ fields: [String: Any]) throws -> Data {
            try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
        }
        let baseline: [String: Any] = ["query": "holiday", "filters": ["cameras": ["A", "B"]],
                                      "futureField": ["one", "two"]]
        let original = try data(baseline)
        var reordered = baseline
        reordered["filters"] = ["cameras": ["B", "A"]]
        for key in ["photo-saved-search:test", "photo-search-history:test"] {
            XCTAssertTrue(ConfigurationSyncCoordinator.payloadsEquivalent(key: key, original, try data(reordered)))
            for (field, value) in [("query", "changed" as Any), ("futureField", ["two", "one"] as Any),
                                   ("newField", true as Any), ("filters", ["cameras": ["C", "B"]] as Any)] {
                var changed = reordered
                changed[field] = value
                XCTAssertFalse(ConfigurationSyncCoordinator.payloadsEquivalent(key: key, original, try data(changed)))
            }
            XCTAssertFalse(ConfigurationSyncCoordinator.payloadsEquivalent(key: key, original, nil))
            XCTAssertFalse(ConfigurationSyncCoordinator.payloadsEquivalent(key: key, original, Data("invalid".utf8)))
        }
        for key in ["trip:test", "photo-annotation:test", "settings:display"] {
            XCTAssertFalse(ConfigurationSyncCoordinator.payloadsEquivalent(key: key, original, try data(reordered)))
        }
    }

    func testRepeatedDisplaySignaturesDoNotInventSettingsChanges() {
        let state = BenchWorld.appState
        let original = state.cardOverrides
        defer { state.cardOverrides = original }
        state.cardOverrides = [
            "mapBig": CardColorOverride(fadeTop: "112233FF", text: "FFFFFFFF"),
            "dnaVivid": CardColorOverride(fadeBottom: "223344FF", accent: "CCDDEEFF"),
        ]
        let first = state.syncedSettingsSignature
        for _ in 0..<100 { XCTAssertEqual(state.syncedSettingsSignature, first) }
        state.cardOverrides["mapBig"]?.fadeTop = "556677FF"
        XCTAssertNotEqual(state.syncedSettingsSignature, first, "Real edits must still trigger sync")
    }

    func testSearchSetsHaveCanonicalEncodingAndPreserveAllFilterValues() throws {
        var filters = PhotoSearchFilters()
        filters.cameras = ["Camera Z", "Camera B", "Camera A", "Camera F", "Camera C", "Camera X"]
        filters.tags = ["family", "旅", "Berlin", "beach", "Україна", "mountains"]
        filters.colorLabels = [.red, .blue, .green, .purple, .orange, .yellow]
        filters.customElevationMinMeters = -45
        filters.customElevationMaxMeters = 3_000
        filters.customSpeedMinMetersPerSecond = 1.5
        filters.customSpeedMaxMetersPerSecond = 25
        filters.favoritesOnly = true
        filters.notesOnly = true
        filters.minimumRating = 4
        filters.geographicBounds = PhotoGeoBounds(north: 60, south: -30, east: -170, west: 170)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(filters)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["cameras"] as? [String], filters.cameras.sorted())
        XCTAssertEqual(object["tags"] as? [String], filters.tags.sorted())
        XCTAssertEqual(object["colorLabels"] as? [String], filters.colorLabels.map(\.rawValue).sorted())
        XCTAssertEqual(try JSONDecoder().decode(PhotoSearchFilters.self, from: data), filters)
        for _ in 0..<30 {
            var shuffled = filters
            shuffled.cameras = Set(filters.cameras.shuffled())
            shuffled.tags = Set(filters.tags.shuffled())
            shuffled.colorLabels = Set(filters.colorLabels.shuffled())
            XCTAssertEqual(try encoder.encode(shuffled), data)
        }
    }

    func testLegacySearchOrderDoesNotAppendCloudRecordsOrChangeManualData() throws {
        guard Bench.allowsPersistentStores else { throw XCTSkip("Disposable simulator state only") }
        let defaults = UserDefaults.standard
        let domain = try XCTUnwrap(Bundle.main.bundleIdentifier)
        let priorDefaults = defaults.persistentDomain(forName: domain) ?? [:]
        let priorMode = DataSyncStatus.shared.modelStoreMode
        let state = BenchWorld.appState
        let priorDisplay = SyncedDisplaySettings(state)
        let priorLibrary = PhotoLibraryUserStore.shared.backupSnapshot
        let savedID = UUID()
        let historyID = UUID()
        defer {
            PhotoLibraryUserStore.shared.applySynced(annotations: [:], deletedAnnotationPortableIDs: [:],
                locationNotes: [:], deletedLocationNoteKeys: [], savedSearches: priorLibrary.savedSearches,
                deletedSavedSearchIDs: [savedID], searchHistory: priorLibrary.searchHistory,
                deletedSearchHistoryIDs: [historyID])
            priorDisplay.apply(to: state)
            defaults.setPersistentDomain(priorDefaults, forName: domain)
            DataSyncStatus.shared.setModelStoreMode(priorMode)
        }
        DataSyncStatus.shared.setModelStoreMode(.cloud)
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let mark = PlaceMark(status: .lived, kind: .city, gazetteerID: "sync-preservation-fixture",
            name: "User's home", countryISO2: "DE", startDate: Date(timeIntervalSince1970: 100),
            endDate: Date(timeIntervalSince1970: 200), note: "Handwritten notes", source: .manual)
        context.insert(mark)
        let before = BackupService.MarkDTO(mark)
        var filters = PhotoSearchFilters()
        filters.cameras = ["Camera B", "Camera A"]
        filters.tags = ["family", "holiday"]
        filters.colorLabels = [.red, .blue]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let saved = PhotoSavedSearch(id: savedID, name: "My saved search", query: "My trip",
            filters: filters, createdAt: Date(timeIntervalSince1970: 100))
        let history = PhotoSearchHistoryEntry(id: historyID, query: "My trip",
            filters: filters, searchedAt: Date(timeIntervalSince1970: 100))
        // Old clients may emit any order. Keep both historical candidates, including IDs/dates.
        var originals: [SyncedConfigurationRecord] = []
        for (key, payload) in [("photo-saved-search:" + savedID.uuidString, try encoder.encode(saved)),
                               ("photo-search-history:" + historyID.uuidString, try encoder.encode(history))] {
            for reverse in [false, true] {
                var object = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
                var sets = try XCTUnwrap(object["filters"] as? [String: Any])
                for field in ["cameras", "tags", "colorLabels"] {
                    let array = try XCTUnwrap(sets[field] as? [String]).sorted()
                    sets[field] = reverse ? Array(array.reversed()) : array
                }
                object["filters"] = sets
                let record = SyncedConfigurationRecord(key: key,
                    payload: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
                    updatedAt: Date(timeIntervalSince1970: reverse ? 200 : 100))
                context.insert(record)
                originals.append(record)
            }
        }
        try context.save()
        let originalPayloads = originals.map(\.payload)
        let coordinator = ConfigurationSyncCoordinator()
        BenchWorld.retain(coordinator)
        coordinator.configure(context: context, appState: state)
        for _ in 0..<10 { coordinator.flush(); coordinator.cloudImportDidComplete() }
        let searches = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>()).filter {
            $0.key.hasSuffix(savedID.uuidString) || $0.key.hasSuffix(historyID.uuidString)
        }
        XCTAssertEqual(searches.count, 4, "Equivalent old/new encodings must not create extra versions")
        XCTAssertEqual(originals.map(\.payload), originalPayloads, "Never rewrite or prune history")
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
        XCTAssertEqual(PhotoLibraryUserStore.shared.backupSnapshot.photos, priorLibrary.photos)
        XCTAssertEqual(PhotoLibraryUserStore.shared.backupSnapshot.locationNotes, priorLibrary.locationNotes)
    }

    func testTemporaryArchivesAreIdentifiedButProtectedAndUntouched() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("storage-1124-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("my-personal-backup.zip")
        let bytes = Data(repeating: 23, count: 1_024)
        try bytes.write(to: url)
        let report = StorageDiagnostics.capture(roots: [.init(id: "temporary", url: root)])
        XCTAssertTrue(report.complete)
        XCTAssertEqual(report.groups.first?.category, "archives-protected")
        XCTAssertEqual(report.logicalBytes, 1_024)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertFalse(String(decoding: try report.encoded(), as: UTF8.self).contains(url.lastPathComponent))
    }

    func testCloudStorageInventoryIncludesSharedDatabaseAndNeverClaimsServerQuota() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cloud-storage-1124-\(UUID())")
        let shared = root.appendingPathComponent("group")
        let support = root.appendingPathComponent("support")
        let blob = shared.appendingPathComponent(".default_SUPPORT/_EXTERNAL_DATA/private-id")
        try FileManager.default.createDirectory(at: blob.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = shared.appendingPathComponent("default.store")
        let wal = shared.appendingPathComponent("default.store-wal")
        for (url, size) in [(database, 1_024), (wal, 2_048), (blob, 4_096)] {
            try Data(repeating: 17, count: size).write(to: url)
        }
        let result = await ICloudSyncDiagnostics.storageSnapshot(roots: [
            .init(id: "app-support", url: support), .init(id: "shared", url: shared),
        ])
        let inventory = try XCTUnwrap(result["localInventory"] as? [String: Any])
        XCTAssertEqual(inventory["logicalBytes"] as? Int, 7_168)
        XCTAssertEqual(inventory["complete"] as? Bool, true)
        XCTAssertEqual(result["cloudQuotaMeasured"] as? Bool, false)
        let text = String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self)
        XCTAssertFalse(text.contains(root.path))
        XCTAssertFalse(text.contains("private-id"))
        XCTAssertEqual(try Data(contentsOf: database), Data(repeating: 17, count: 1_024))
        XCTAssertEqual(try Data(contentsOf: wal), Data(repeating: 17, count: 2_048))
        XCTAssertEqual(try Data(contentsOf: blob), Data(repeating: 17, count: 4_096))
    }

    func testOverlappingTripCountsAt100kPreserveSourceAndStayBounded() {
        guard BenchTiers.includes(.stress) else { return }
        let start = Date(timeIntervalSince1970: 1_750_000_000)
        let photos = (0..<100_000).map {
            TripPhotoAsset(id: "synthetic-photo-\($0)", date: start.addingTimeInterval(Double($0)))
        }
        let windows = (0..<1_000).map {
            TripPhotoCountWindow(id: "trip-\($0)", startDate: start, endDate: start.addingTimeInterval(172_800))
        }
        let original = photos
        var result: [String: Int] = [:]
        let measurement = Bench.measure("platform.overlappingPhotoCounts100k@stress",
            op: "platform.overlappingPhotoCounts100k", tier: .stress, iterations: 5, warmup: 1) {
            result = TripPhotoCountProjection.counts(windows: windows, photoAssets: photos)
        }
        XCTAssertEqual(result.count, 1_000)
        XCTAssertTrue(result.values.allSatisfy { $0 == 100_000 })
        XCTAssertEqual(photos, original)
        XCTAssertLessThan(measurement.p95, 300, "100k synthetic metadata budget; not a PhotoKit/device energy test")
    }

    func testLegacySearchComparisonStaysBounded() {
        guard BenchTiers.includes(.small) else { return }
        let old = Data(#"{"query":"trip","filters":{"cameras":["B","A"],"tags":["holiday","family"],"colorLabels":["red","blue"]}}"#.utf8)
        let current = Data(#"{"query":"trip","filters":{"cameras":["A","B"],"tags":["family","holiday"],"colorLabels":["blue","red"]}}"#.utf8)
        var identical = 0
        let measurement = Bench.measure("configuration.legacySearchComparison@small",
            op: "configuration.legacySearchComparison", tier: .small, iterations: 5, warmup: 1) {
            identical = 0
            for _ in 0..<1_000 {
                if ConfigurationSyncCoordinator.payloadsEquivalent(key: "photo-search-history:test", old, current) {
                    identical += 1
                }
            }
        }
        XCTAssertEqual(identical, 1_000)
        XCTAssertLessThan(measurement.p95, 100)
    }
}
