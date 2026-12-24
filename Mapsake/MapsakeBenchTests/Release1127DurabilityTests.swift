import XCTest
import UIKit
import SwiftData
@testable import Mapsake

@MainActor
final class Release1127DurabilityTests: XCTestCase {
    private func fixture() throws -> URL {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Isolated simulator fixtures only")
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapsake-durability-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func record(_ name: String = "Manual journey") -> SavedTrip {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        return SavedTrip(stopIDs: [UUID()], title: name, notes: "Irreplaceable writing",
                         startDate: date, endDate: date, independentDates: true,
                         createdAt: date, updatedAt: date)
    }

    func testUnavailableDurableDirectoryNeverFallsBackToTemporaryTripStorage() throws {
        for failResolution in [true, false] {
            let directory = try fixture()
            let durable = directory.appendingPathComponent("durable", isDirectory: true)
            let temporary = directory.appendingPathComponent("volatile", isDirectory: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let bytes = try encoder.encode([record("Preserve this original")])
            let files = [durable, temporary].map { $0.appendingPathComponent("Mapsake/saved-trips.json") }
            for file in files {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                         withIntermediateDirectories: true)
                try bytes.write(to: file)
            }
            let manager = UnavailableTripDirectoryFileManager(durable: durable, temporary: temporary,
                                                               failResolution: failResolution)
            let store = SavedTripStore(fileManager: manager)
            BenchWorld.retain(store)
            XCTAssertFalse(store.isReadable, "Directory failures must not publish an empty/new trip store")
            XCTAssertNotNil(store.persistenceError)
            XCTAssertTrue(store.trips.isEmpty)
            XCTAssertThrowsError(try store.merge([record("Must not be saved to temporary storage")]))
            store.reset()
            XCTAssertEqual(store.persistenceError.map { ($0 as NSError).code },
                           failResolution ? CocoaError.fileReadNoPermission.rawValue
                                          : CocoaError.fileWriteNoPermission.rawValue,
                           "Preserve the original failure reason for diagnostics")
            for file in files {
                XCTAssertEqual(try Data(contentsOf: file), bytes, "Never replace durable or fallback bytes")
            }
        }
    }

    func testUnreadableTripFileSurvivesBackupMergeSyncResetAndEdit() throws {
        let directory = try fixture()
        let bytes = Data("{unreadable original must survive}".utf8)
        for operation in 0..<5 {
            let file = directory.appendingPathComponent("trips-\(operation).json")
            try bytes.write(to: file)
            let store = SavedTripStore(fileURL: file)
            BenchWorld.retain(store)
            let trip = record()
            switch operation {
            case 0: XCTAssertThrowsError(try store.merge([trip]))
            case 1: store.mergeSynced([.init(trip: trip, coverIsPresent: nil)], deletedAt: [:])
            case 2: store.reset()
            case 3: store.replace([], with: [trip])
            default:
                XCTAssertThrowsError(try store.save(id: nil, stopIDs: trip.stopIDs, title: trip.title,
                    notes: trip.notes, startDate: trip.startDate, endDate: trip.endDate, coverImageData: nil))
            }
            XCTAssertEqual(try Data(contentsOf: file), bytes, "operation \(operation)")
            XCTAssertTrue(store.trips.isEmpty)
        }
    }

    func testImportCannotPublishSuccessWhenTripFileCannotBeWritten() throws {
        let directory = try fixture()
        // A directory at the file URL deterministically rejects atomic replacement, without
        // changing permissions or touching a real user store.
        let file = directory.appendingPathComponent("blocked.json", isDirectory: true)
        let store = SavedTripStore(fileURL: file)
        BenchWorld.retain(store)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        XCTAssertThrowsError(try store.merge([record()]))
        XCTAssertTrue(store.trips.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testPartialBackupFailureRefreshesPlacesBeforeRetryWithoutDuplicates() async throws {
        let temporary = try fixture()
        let store = SavedTripStore.shared
        XCTAssertTrue(store.isReadable)
        let beforeTrips = store.trips
        let base = try FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
        let file = base.appendingPathComponent("Mapsake/saved-trips.json")
        let preserved = temporary.appendingPathComponent("preserved-trip-fixture.json")
        let hadFile = FileManager.default.fileExists(atPath: file.path)
        if hadFile { try FileManager.default.moveItem(at: file, to: preserved) }
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: file)
            if hadFile { try? FileManager.default.moveItem(at: preserved, to: file) }
        }
        let mark = PlaceMark(status: .visited, kind: .city, name: "Retry fixture",
                             countryISO2: "DE", note: "Keep my manual writing", source: .manual)
        var trip = record()
        trip.stopIDs = [mark.id]
        let backup = temporary.appendingPathComponent("backup.json")
        try BackupService.exportJSON(marks: [mark], profileName: "Fixture",
                                     profile: nil, settings: nil, trips: [trip]).write(to: backup)
        let container = BenchFixtures.makeInMemoryContainer()
        let controller = MarkController()
        controller.configure(context: container.mainContext, profile: nil)
        let model = ImportModel(source: .backup(backup))
        BenchWorld.retain(container)
        BenchWorld.retain(controller)
        BenchWorld.retain(model)
        await model.start()
        XCTAssertEqual(model.phase, .review)
        for _ in 0..<2 {
            model.commit(into: controller, context: container.mainContext, appState: BenchWorld.appState)
            XCTAssertEqual(model.phase, .error, "A failed sidecar write must not report success")
            XCTAssertEqual(controller.marks.count, 1, "Refresh committed places before retry")
            XCTAssertEqual(controller.marks.first?.note, "Keep my manual writing")
            XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<PlaceMark>()), 1)
            XCTAssertEqual(store.trips, beforeTrips)
        }
    }

    func testFailedEditKeepsPreviouslyDurableTripAndDoesNotAddUndoHistory() throws {
        let directory = try fixture()
        let file = directory.appendingPathComponent("trips.json")
        let store = SavedTripStore(fileURL: file)
        BenchWorld.retain(store)
        try store.merge([record()])
        let before = store.trips
        let bytes = try Data(contentsOf: file)
        let preserved = directory.appendingPathComponent("preserved-original.json")
        try FileManager.default.moveItem(at: file, to: preserved)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let history = TravelChangeHistoryStore.shared.entries
        let trip = try XCTUnwrap(before.first)
        XCTAssertThrowsError(try store.save(id: trip.id, stopIDs: trip.stopIDs, title: "Edit",
            notes: "New writing", startDate: trip.startDate, endDate: trip.endDate, coverImageData: nil,
            hiddenFromHistory: true))
        XCTAssertEqual(store.trips, before)
        XCTAssertEqual(try Data(contentsOf: preserved), bytes)
        XCTAssertEqual(TravelChangeHistoryStore.shared.entries, history)
    }

    func testSaveAndHideAreOneDurableEdit() throws {
        let file = try fixture().appendingPathComponent("trips.json")
        let store = SavedTripStore(fileURL: file)
        BenchWorld.retain(store)
        let trip = record()
        let saved = try store.save(id: nil, stopIDs: trip.stopIDs, title: trip.title,
            notes: trip.notes, startDate: trip.startDate, endDate: trip.endDate,
            coverImageData: nil, hiddenFromHistory: true)
        let reopened = SavedTripStore(fileURL: file)
        BenchWorld.retain(reopened)
        XCTAssertEqual(reopened.trips.count, 1)
        XCTAssertEqual(reopened.trips.first?.id, saved.id)
        XCTAssertEqual(reopened.trips.first?.notes, trip.notes)
        XCTAssertTrue(reopened.trips.first?.isHiddenFromHistory == true)
    }

    func testImportedJourneysSurviveColdStoreReopenWithoutCloudKit() throws {
        let file = try fixture().appendingPathComponent("trips.json")
        let trips = (0..<1_000).map { record("Manual journey \($0)") }
        let store = SavedTripStore(fileURL: file)
        BenchWorld.retain(store)
        try store.merge(trips)
        let originalBytes = try Data(contentsOf: file)
        for _ in 0..<3 {
            let reopened = SavedTripStore(fileURL: file)
            BenchWorld.retain(reopened)
            XCTAssertEqual(Set(reopened.trips.map(\.id)), Set(trips.map(\.id)))
            XCTAssertTrue(reopened.trips.allSatisfy { $0.notes == "Irreplaceable writing" })
            XCTAssertEqual(try Data(contentsOf: file), originalBytes)
        }
    }

    func testTripsRemainVisibleWhileSyncedPlacesHaveNotArrived() {
        let saved = record()
        let before = saved
        let result = Trip.unresolvedSavedTrips(marks: [], savedTrips: [saved])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.saved, before)
        XCTAssertEqual(result.first?.title, saved.title)
        XCTAssertEqual(result.first?.stops.count, 0)
        XCTAssertTrue(Trip.assemble(marks: [], savedTrips: [saved]).isEmpty,
                      "Pending writing is not an extra completed journey")
        let mark = PlaceMark(id: saved.stopIDs[0], status: .visited, kind: .city, name: "Restored place")
        XCTAssertTrue(Trip.unresolvedSavedTrips(marks: [mark], savedTrips: [saved]).isEmpty)
        XCTAssertEqual(Trip.assemble(marks: [mark], savedTrips: [saved]).first?.saved, before)
        var hidden = saved
        hidden.hiddenFromHistory = true
        XCTAssertTrue(Trip.unresolvedSavedTrips(marks: [], savedTrips: [hidden]).isEmpty)
    }

    func testBackupWithUnresolvedMembershipPreservesAllWritingOnDisk() throws {
        let file = try fixture().appendingPathComponent("trips.json")
        var saved = record()
        saved.stopIDs = []
        let store = SavedTripStore(fileURL: file)
        BenchWorld.retain(store)
        try store.merge([saved])
        let reopened = SavedTripStore(fileURL: file)
        BenchWorld.retain(reopened)
        XCTAssertEqual(reopened.trips.first?.id, saved.id)
        XCTAssertEqual(reopened.trips.first?.notes, saved.notes)
        XCTAssertEqual(reopened.trips.first?.stopIDs, [])
        XCTAssertEqual(reopened.trips.first?.createdAt, saved.createdAt)
        XCTAssertEqual(SavedTripStore.removingStops([UUID()], from: reopened.trips), reopened.trips,
                       "Deleting an unrelated place must not erase unresolved trip writing")
    }

    func testOnlyPersistentStoreModesPermitEditingAndSync() {
        XCTAssertTrue(DataSyncStatus.ModelStoreMode.cloud.permitsDurableWork)
        XCTAssertTrue(DataSyncStatus.ModelStoreMode.local.permitsDurableWork)
        XCTAssertFalse(DataSyncStatus.ModelStoreMode.memory.permitsDurableWork)
        XCTAssertFalse(DataSyncStatus.ModelStoreMode.initializing.permitsDurableWork)
    }

    func testExplicitBackupRestoreSurvivesOlderCloudDeletionAndIsIdempotent() throws {
        let file = try fixture().appendingPathComponent("trips.json")
        let saved = record()
        let deletion = saved.updatedAt.addingTimeInterval(100)
        let restore = deletion.addingTimeInterval(100)
        let store = SavedTripStore(fileURL: file)
        BenchWorld.retain(store)
        try store.merge([saved], restoredAt: restore)
        let durable = store.trips
        XCTAssertEqual(durable.first?.updatedAt, restore)
        store.mergeSynced([], deletedAt: [saved.id: deletion])
        XCTAssertEqual(store.trips, durable)
        try store.merge([saved], restoredAt: restore.addingTimeInterval(100))
        XCTAssertEqual(store.trips, durable, "Retry does not re-date an unchanged trip")
        store.mergeSynced([], deletedAt: [saved.id: restore.addingTimeInterval(200)])
        XCTAssertTrue(store.trips.isEmpty, "A later intentional deletion still wins")
    }

    func testBackupTripMembershipFollowsContentEquivalentRestoredPlaces() {
        let existing = PlaceMark(status: .visited, kind: .city, name: "Berlin")
        existing.note = "Original manual writing"
        var exported = BackupService.MarkDTO(existing)
        exported.id = UUID()
        var trip = record()
        trip.stopIDs = [exported.id]
        trip.excludedStopIDs = [exported.id]
        let result = BackupService.resolvedTripMembership([trip], source: [exported], existing: [existing])
        XCTAssertEqual(result.first?.stopIDs, [existing.id])
        XCTAssertEqual(result.first?.excludedStopIDs, [existing.id])
        XCTAssertEqual(result.first?.notes, trip.notes)
        XCTAssertEqual(existing.note, "Original manual writing")
        XCTAssertEqual(trip.stopIDs, [exported.id], "Never rewrite the backup")
    }

    func testAmbiguousOrUnavailableBackupMembershipIsNotGuessedOrDiscarded() {
        let first = PlaceMark(status: .visited, kind: .city, name: "Vienna")
        let second = PlaceMark(status: .visited, kind: .city, name: "Vienna")
        var exported = BackupService.MarkDTO(first)
        exported.id = UUID()
        var trip = record()
        let unavailable = UUID()
        trip.stopIDs = [exported.id, unavailable]
        XCTAssertEqual(BackupService.resolvedTripMembership([trip], source: [exported],
            existing: [first, second]), [trip])
    }

    func testTripCoverThumbnailBoundsBothAxesAndRejectsMalformedInput() throws {
        XCTAssertNil(SavedTripCoverSync.thumbnail(from: Data()))
        XCTAssertNil(SavedTripCoverSync.thumbnail(from: Data("not an image".utf8)))
        for size in [CGSize(width: 120, height: 2_000), CGSize(width: 2_000, height: 120)] {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let bytes = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 1) {
                UIColor.blue.setFill()
                $0.fill(CGRect(origin: .zero, size: size))
            }
            let original = bytes
            let thumbnail = try XCTUnwrap(SavedTripCoverSync.thumbnail(from: bytes))
            let image = try XCTUnwrap(UIImage(data: thumbnail))
            XCTAssertLessThanOrEqual(max(image.size.width, image.size.height), 900)
            XCTAssertLessThanOrEqual(thumbnail.count, SavedTripCoverSync.maximumBytes)
            XCTAssertEqual(bytes, original)
            XCTAssertEqual(image.size.width / image.size.height, size.width / size.height, accuracy: 0.3)
        }
    }

    func testTripPersistenceAndCoverBudgets() throws {
        try XCTSkipUnless(BenchTiers.includes(.small), "small tier disabled")
        let file = try fixture().appendingPathComponent("trips.json")
        let store = SavedTripStore(fileURL: file)
        BenchWorld.retain(store)
        let trips = (0..<1_000).map { record("Journey \($0)") }
        try store.merge(trips, restoredAt: Date(timeIntervalSince1970: 1_800_000_000))
        let persisted = store.trips
        Bench.measure("trips.persist@small", op: "trips.persist", tier: .small, iterations: 8, warmup: 1) {
            do { try store.replaceAllForChangeHistory(persisted) }
            catch { XCTFail("Atomic trip persistence failed: \(error)") }
        }
        let reopened = SavedTripStore(fileURL: file)
        BenchWorld.retain(reopened)
        XCTAssertEqual(reopened.trips, persisted)

        let marks = persisted.prefix(500).map {
            PlaceMark(id: $0.stopIDs[0], status: .visited, kind: .city, name: "Restored stop")
        }
        Bench.measure("trips.unresolved@small", op: "trips.unresolved", tier: .small,
                      iterations: 8, warmup: 1) {
            XCTAssertEqual(Trip.unresolvedSavedTrips(marks: marks, savedTrips: persisted).count, 500)
        }
        XCTAssertEqual(store.trips, persisted)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 4_032, height: 3_024)
        let source = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.9) {
            UIColor.blue.setFill()
            $0.fill(CGRect(origin: .zero, size: size))
        }
        var output: Data?
        Bench.measure("trips.coverThumbnail@small", op: "trips.coverThumbnail", tier: .small,
                      iterations: 8, warmup: 1) {
            output = SavedTripCoverSync.thumbnail(from: source)
        }
        XCTAssertLessThanOrEqual(try XCTUnwrap(output).count, SavedTripCoverSync.maximumBytes)
        XCTAssertEqual(store.trips, persisted, "Preparing a cover must not edit saved journeys")
    }

    func testHundredThousandPhotoCountryTotalsSurviveCacheReloadWithoutChangingMetadata() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores && BenchTiers.includes(.stress),
                          "Synthetic 100k-photo fixture is Simulator-only, stress tier")
        let blacklist = RecordSettings.blacklist
        let disabledDevices = RecordSettings.disabledDevices
        RecordSettings.blacklist = [:]
        RecordSettings.disabledDevices = []
        PhotoMetadataStore.reset()
        PhotoCountIndex.reset()
        defer {
            PhotoMetadataStore.reset()
            PhotoCountIndex.reset()
            RecordSettings.blacklist = blacklist
            RecordSettings.disabledDevices = disabledDevices
        }
        let places: [(String, Double, Double)] = [
            ("DE", 52.52, 13.405), ("JP", 35.68, 139.76),
            ("US", 47.606, -122.332), ("AU", -33.868, 151.209)
        ]
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let payload = Dictionary(uniqueKeysWithValues: (0..<100_000).map { index in
            let place = places[index % places.count]
            return ("immich:durability-\(index)", PhotoMeta(lat: place.1, lon: place.2,
                date: date, device: nil, altitude: nil, speed: nil, screenshot: false, edited: false))
        })
        _ = PhotoMetadataStore.merge(payload)
        PhotoMetadataStore.releaseMemoryCaches()
        XCTAssertEqual(PhotoMetadataStore.sharedViewableSpots().count, 100_000)
        var counts: [String: Int] = [:]
        Bench.measure("datamap.coverage100k@stress", op: "datamap.photos", tier: .stress,
                      iterations: 5, warmup: 1) {
            PhotoCountIndex.reset()
            counts = PhotoCountIndex.countsByCountry()
        }
        XCTAssertEqual(counts, Dictionary(uniqueKeysWithValues: places.map { ($0.0, 25_000) }))
        XCTAssertEqual(DataMapMetric.values([], .photos), counts.mapValues(Double.init))
        XCTAssertEqual(PhotoMetadataStore.load(), payload)
    }
}

private final class UnavailableTripDirectoryFileManager: FileManager, @unchecked Sendable {
    private let durable: URL
    private let temporary: URL
    private let failResolution: Bool

    init(durable: URL, temporary: URL, failResolution: Bool) {
        self.durable = durable
        self.temporary = temporary
        self.failResolution = failResolution
        super.init()
    }

    override var temporaryDirectory: URL { temporary }

    override func url(for directory: SearchPathDirectory, in domain: SearchPathDomainMask,
                      appropriateFor url: URL?, create shouldCreate: Bool) throws -> URL {
        guard directory == .applicationSupportDirectory else {
            return try super.url(for: directory, in: domain, appropriateFor: url, create: shouldCreate)
        }
        if failResolution { throw CocoaError(.fileReadNoPermission) }
        return durable
    }

    override func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool,
                                  attributes: [FileAttributeKey: Any]? = nil) throws {
        if !failResolution, url == durable.appendingPathComponent("Mapsake", isDirectory: true) {
            throw CocoaError(.fileWriteNoPermission)
        }
        try super.createDirectory(at: url, withIntermediateDirectories: createIntermediates,
                                  attributes: attributes)
    }
}
