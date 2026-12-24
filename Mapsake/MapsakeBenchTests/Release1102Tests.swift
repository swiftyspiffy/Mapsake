//
//  Release1102Tests.swift
//  MapsakeBenchTests
//
//  Regression coverage for configurable On This Day reminders, live import-bubble dragging,
//  and resumable media-import checkpoints.
//

import XCTest
@testable import Mapsake

final class Release1102Tests: XCTestCase {
    func testMemoryScheduleUsesSelectedWeekdaysAndTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let mondayAtNoon = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 8, day: 3, hour: 12
        )))

        let dates = MemoryNotificationPlanner.nextDates(
            after: mondayAtNoon,
            weekdays: [2, 4], // Monday and Wednesday in Calendar weekday numbering.
            hour: 9,
            minute: 30,
            limit: 4,
            calendar: calendar
        )

        XCTAssertEqual(dates.map { calendar.component(.weekday, from: $0) }, [4, 2, 4, 2])
        XCTAssertTrue(dates.allSatisfy { calendar.component(.hour, from: $0) == 9 })
        XCTAssertTrue(dates.allSatisfy { calendar.component(.minute, from: $0) == 30 })
    }

    func testMemoryScheduleDefaultsCoverEveryWeekdayAtNine() {
        XCTAssertEqual(SyncSettings.defaultMemoryNotifyWeekdays, Set(1...7))
        XCTAssertEqual(SyncSettings.defaultMemoryNotifyHour, 9)
        XCTAssertEqual(SyncSettings.defaultMemoryNotifyMinute, 0)
    }

    func testOnThisDayLivedFilterPreservesVisitedAndPhotoOnlyDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ day: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 6, day: day)))
        }
        let livedOnly = try date(1)
        let visitedOnly = try date(2)
        let mixed = try date(3)
        let photoOnly = try date(4)
        let photoDays: Set<Date> = [livedOnly, mixed, photoOnly]
        let statuses: [Date: Set<TravelStatus>] = [
            livedOnly: [.lived],
            visitedOnly: [.visited],
            mixed: [.lived, .visited]
        ]

        XCTAssertEqual(
            Memories.includedDayKeys(photoDays: photoDays, placeStatuses: statuses,
                                     excludeLived: true),
            [visitedOnly, mixed, photoOnly]
        )
        XCTAssertEqual(
            Memories.includedDayKeys(photoDays: photoDays, placeStatuses: statuses,
                                     excludeLived: false),
            [livedOnly, visitedOnly, mixed, photoOnly],
            "the default must remain byte-for-byte compatible with the old inclusion behavior"
        )
    }

    func testMemoryScheduleCanUseTodayAndRejectsAnEmptySelection() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let mondayMorning = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 8, day: 3, hour: 8
        )))

        let today = MemoryNotificationPlanner.nextDates(
            after: mondayMorning, weekdays: [2], hour: 9, minute: 0,
            limit: 1, calendar: calendar
        )

        XCTAssertEqual(today.first, calendar.date(from: DateComponents(
            year: 2026, month: 8, day: 3, hour: 9
        )))
        XCTAssertEqual(MemoryNotificationPlanner.nextDates(
            after: mondayMorning, weekdays: [], hour: 9, minute: 0,
            limit: 5, calendar: calendar
        ), [])
    }

    func testImportBubbleOffsetTracksLiveTranslation() {
        XCTAssertEqual(
            ImportBubbleDrag.offset(
                from: CGSize(width: 12, height: -8),
                translation: CGSize(width: 31, height: 19)
            ),
            CGSize(width: 43, height: 11)
        )
    }

    func testRemovingStopsCleansEveryTripSidecarAndDropsEmptyTrips() throws {
        let kept = UUID(), removed = UUID(), cascaded = UUID()
        let retainedTrip = SavedTrip(
            stopIDs: [kept, removed], title: "Retained",
            updatedAt: Date(timeIntervalSince1970: 10)
        )
        let removedTrip = SavedTrip(
            stopIDs: [cascaded], title: "Removed",
            updatedAt: Date(timeIntervalSince1970: 20)
        )

        let result = SavedTripStore.removingStops(
            [removed, cascaded], from: [retainedTrip, removedTrip],
            now: Date(timeIntervalSince1970: 30)
        )

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.id, retainedTrip.id)
        XCTAssertEqual(result.first?.stopIDs, [kept])
        XCTAssertEqual(result.first?.updatedAt, Date(timeIntervalSince1970: 30))
    }

    func testPhotoCheckpointPersistsBatchesAndResumesMatchingSource() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = ImportCheckpointRepository(directory: directory)
        let meta = PhotoMeta(
            lat: 1, lon: 2, date: Date(timeIntervalSince1970: 123), device: "Camera",
            altitude: nil, speed: nil, screenshot: false, edited: false
        )

        repository.begin(kind: .photos, sourceIdentity: "entire-library")
        repository.appendPhotoMetas(["asset-a": meta], processed: 1, total: 3)
        repository.appendPhotoMetas(["asset-b": meta], processed: 2, total: 3)

        XCTAssertEqual(repository.pending?.kind, .photos)
        XCTAssertEqual(repository.pending?.processed, 2)
        XCTAssertEqual(repository.photoMetas().keys.sorted(), ["asset-a", "asset-b"])

        let relaunchedRepository = ImportCheckpointRepository(directory: directory)
        XCTAssertEqual(relaunchedRepository.pending?.processed, 2)
        XCTAssertEqual(relaunchedRepository.photoMetas().keys.sorted(), ["asset-a", "asset-b"])

        repository.begin(kind: .photos, sourceIdentity: "different-albums")
        XCTAssertEqual(repository.photoMetas(), [:])
        XCTAssertEqual(repository.pending?.sourceIdentity, "different-albums")
    }

    func testPhotoCheckpointTracksProcessedAssetsWithoutMetadata() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = ImportCheckpointRepository(directory: directory)

        repository.begin(kind: .photos, sourceIdentity: "icloud-library")
        repository.appendPhotoMetas(
            [:], processedAssetIDs: ["icloud-unavailable"], processed: 1, total: 2
        )

        let recovered = repository.photoCheckpoint()
        XCTAssertEqual(recovered.metas, [:])
        XCTAssertEqual(recovered.processedAssetIDs, ["icloud-unavailable"])
        XCTAssertEqual(repository.pending?.processed, 1)
    }

    func testImmichCheckpointResumesAtNextPageWithAccumulatedAssets() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = ImportCheckpointRepository(directory: directory)
        let asset = ImmichLocatedAsset(
            id: "asset-1", lat: 1, lon: 2, city: "Paris", state: nil, country: "France",
            date: Date(timeIntervalSince1970: 456), device: "Camera"
        )

        repository.begin(kind: .immich, sourceIdentity: "https://photos.example")
        repository.appendImmichAssets(
            [asset], nextPage: 2, processed: 1_000, total: 4_000, downloadComplete: false
        )

        XCTAssertEqual(repository.pending?.nextPage, 2)
        XCTAssertEqual(repository.immichAssets(), [asset])
        XCTAssertFalse(repository.pending?.downloadComplete ?? true)

        let newer = ImmichLocatedAsset(
            id: "asset-1", lat: 3, lon: 4, city: "Lyon", state: nil, country: "France",
            date: Date(timeIntervalSince1970: 789), device: "New Camera"
        )
        repository.appendImmichAssets(
            [newer], nextPage: 3, processed: 2_000, total: 4_000, downloadComplete: true
        )
        XCTAssertEqual(repository.immichAssets(), [newer])
        XCTAssertTrue(repository.pending?.downloadComplete ?? false)

        repository.clear()
        XCTAssertNil(repository.pending)
        XCTAssertEqual(repository.immichAssets(), [])
    }

    func testImmichCheckpointIdentityIncludesCredentialWithoutPersistingIt() throws {
        let first = try XCTUnwrap(ImmichClient(urlString: "https://photos.example", apiKey: "secret-one"))
        let second = try XCTUnwrap(ImmichClient(urlString: "https://photos.example", apiKey: "secret-two"))

        XCTAssertNotEqual(first.checkpointIdentity, second.checkpointIdentity)
        XCTAssertFalse(first.checkpointIdentity.contains("secret-one"))
        XCTAssertTrue(first.checkpointIdentity.hasPrefix("https://photos.example"))
    }

    func test_importCheckpointRebuildsFortyThousandPhotos() throws {
        let tier = BenchFixtures.Tier.stress
        try XCTSkipUnless(BenchTiers.includes(tier), "stress tier disabled for this run")
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = ImportCheckpointRepository(directory: directory)
        repository.begin(kind: .photos, sourceIdentity: "forty-thousand-photos")
        let count = 40_000
        for start in stride(from: 0, to: count, by: 250) {
            let end = min(start + 250, count)
            let batch = Dictionary(uniqueKeysWithValues: (start..<end).map { index in
                ("asset-\(index)", PhotoMeta(
                    lat: Double(index % 90), lon: Double(index % 180),
                    date: Date(timeIntervalSince1970: TimeInterval(index)), device: "iPhone",
                    altitude: nil, speed: nil, screenshot: false, edited: false
                ))
            })
            repository.appendPhotoMetas(batch, processed: end, total: count)
        }

        var rebuilt: [String: PhotoMeta] = [:]
        Bench.measure(
            "importCheckpoint.photoMetas@stress", op: "importCheckpoint.photoMetas",
            tier: tier, iterations: 3, warmup: 1
        ) {
            rebuilt = repository.photoMetas()
        }

        XCTAssertEqual(rebuilt.count, count)
        XCTAssertEqual(repository.pending?.processed, count)
    }
}
