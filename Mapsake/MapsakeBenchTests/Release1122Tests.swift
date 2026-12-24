import XCTest
@testable import Mapsake

@MainActor
final class Release1122Tests: XCTestCase {
    func testWatchMatchesPhoneForLegacyTripCopiesWithRenamedTitleAndSameDayTimes() {
        let date = Date(timeIntervalSince1970: 1_735_732_800)
        let city = PlaceMark(status: .visited, kind: .city, name: "Legacy visit", countryISO2: "DE",
                             startDate: date, endDate: date, source: .manual)
        let original = SavedTrip(stopIDs: [city.id], title: "", notes: "", startDate: date, endDate: date)
        let titled = SavedTrip(stopIDs: [city.id], title: "My holiday", notes: "Personal writing",
            startDate: date.addingTimeInterval(1_800), endDate: date.addingTimeInterval(1_800))
        let saved = [original, titled]
        let phone = Trip.assemble(marks: [city], savedTrips: saved)
        let watch = CrossPlatformExperienceProjection.recentTrips(
            from: [city], savedTrips: saved.map(CrossPlatformSavedTripInput.init))
        XCTAssertEqual(phone.count, 1)
        XCTAssertEqual(watch.count, phone.count)
        XCTAssertEqual(watch.first?.id, phone.first?.saved?.id.uuidString)
        XCTAssertEqual(saved.count, 2)
        XCTAssertEqual(saved[1].notes, "Personal writing")
    }

    func testClockFavoritesArePortablePreferencesNotTravelData() throws {
        let keys = SettingsSafetyCatalog.allPreferenceKeys
        XCTAssertTrue(keys.contains(WorldClockFavorites.defaultsKey))
        XCTAssertTrue(keys.contains(WorldClockFavorites.orderDefaultsKey))
        XCTAssertTrue(keys.contains(WidgetCustomizationStore.defaultsKey))
        for key in ["marks", "trips", "photoLibrary", "security.pin", "sync.photos"] {
            XCTAssertFalse(keys.contains(key))
        }
    }

    func testManagedRawExportsAreAccountedForWithoutOfferingPendingImportsForDeletion() {
        let identifier = UUID().uuidString
        XCTAssertTrue(StorageConsumptionEngine.isTemporaryExport(
            relativePath: "/tmp/mapsake-generated/mapsake-raw-data-\(identifier).zip"))
        XCTAssertTrue(StorageConsumptionEngine.isTemporaryExport(
            relativePath: "/tmp/mapsake-raw-data-\(identifier).zip"))
        for path in [
            "/Documents/mapsake-raw-data-\(identifier).zip",
            "/tmp/mapsake-generated/user-backup-\(identifier).json",
            "/tmp/mapsake-generated/pending-import-\(identifier).zip",
            "/tmp/mapsake-generated/../user-backup.json",
            "/ShareInbox/mapsake-raw-data-\(identifier).zip",
        ] {
            XCTAssertFalse(StorageConsumptionEngine.isTemporaryExport(relativePath: path), path)
        }
    }

    func testLimitedPhotosReminderIsSuppressedWithoutBypassingPermission() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey:
            "PHPhotoLibraryPreventAutomaticLimitedAccessAlert") as? Bool, true)
        XCTAssertNotNil(Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription"))
    }

    func testWatchAndPhoneAgreeForSavedSplitRepeatAndHiddenTripPresentations() throws {
        let day = Date(timeIntervalSince1970: 1_735_732_800)
        for country in ["DE", "GB", "JP"] {
            let marks = (0..<4).map { index in
                PlaceMark(status: .visited, kind: .city, gazetteerID: "fixture:\(country):\(index)",
                    name: "\(country) stop \(index)", countryISO2: country,
                    startDate: day.addingTimeInterval(Double(index) * 86_400),
                    endDate: day.addingTimeInterval(Double(index) * 86_400),
                    note: "Preserve handwriting \(index)", source: .manual)
            }
            let before = marks.map(BackupService.MarkDTO.init)
            let cases: [[SavedTrip]] = [
                [],
                [SavedTrip(stopIDs: marks.map(\.id), title: "Saved", notes: "Keep notes",
                    startDate: day, endDate: day.addingTimeInterval(3 * 86_400))],
                [SavedTrip(stopIDs: [marks[0].id], title: "Older visit", notes: "Keep dates",
                    startDate: day.addingTimeInterval(-365 * 86_400),
                    endDate: day.addingTimeInterval(-365 * 86_400), independentDates: true)],
                [SavedTrip(stopIDs: [marks[0].id, marks[1].id], title: "First part", notes: "One",
                    startDate: day, endDate: day.addingTimeInterval(86_400), independentDates: true),
                 SavedTrip(stopIDs: [marks[2].id, marks[3].id], title: "Second part", notes: "Two",
                    startDate: day.addingTimeInterval(2 * 86_400),
                    endDate: day.addingTimeInterval(3 * 86_400), independentDates: true)],
                [SavedTrip(stopIDs: marks.map(\.id), title: "Hidden", notes: "Keep hidden",
                    startDate: day, endDate: day.addingTimeInterval(3 * 86_400),
                    hiddenFromHistory: true)],
            ]
            for saved in cases {
                let savedBefore = saved
                let phone = Trip.assemble(marks: marks, savedTrips: saved)
                let watch = CrossPlatformExperienceProjection.recentTrips(
                    from: marks, savedTrips: saved.map(CrossPlatformSavedTripInput.init))
                let phoneWindows = phone.map { "\($0.start.timeIntervalSince1970):\($0.end.timeIntervalSince1970)" }.sorted()
                let watchWindows = watch.map { "\($0.startDate.timeIntervalSince1970):\($0.endDate.timeIntervalSince1970)" }.sorted()
                XCTAssertEqual(watchWindows, phoneWindows, "\(country), \(saved.map(\.title))")
                XCTAssertEqual(saved, savedBefore)
                XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
            }
        }
    }

    func testConfigurationWinnerResolutionPreservesHistoricalRecordsAndBenchmarksScale() {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let count = tier == .small ? 200 : tier == .medium ? 2_000 : 10_000
            let rows = (0..<count).map { index in
                SyncedConfigurationRecord(key: "fixture:\(index % 100)",
                    payload: Data(repeating: UInt8(index % 251), count: 256),
                    updatedAt: Date(timeIntervalSince1970: Double(index)),
                    isInitialSeed: index < 100)
            }
            let ids = rows.map(\.id)
            var winners: [String: SyncedConfigurationRecord] = [:]
            Bench.measure("configuration.resolveWinners@\(tier.rawValue)",
                          op: "configuration.resolveWinners", tier: tier, iterations: 5, warmup: 1) {
                winners = ConfigurationSyncCoordinator.resolvedWinners(rows)
            }
            XCTAssertEqual(winners.count, 100)
            XCTAssertEqual(rows.map(\.id), ids)
            for index in 0..<100 {
                XCTAssertEqual(winners["fixture:\(index)"]?.updatedAt,
                    Date(timeIntervalSince1970: Double(count - 100 + index)))
            }
        }
    }
}
