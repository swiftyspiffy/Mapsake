import Foundation
import SwiftData
import XCTest
@testable import Mapsake

@MainActor final class TravelTools121Tests: XCTestCase {
    func testTipSplitsPreserveTheExactCurrencyTotal() throws {
        for (currency, digits) in [("USD", 2), ("JPY", 0), ("KWD", 3)] {
            XCTAssertEqual(TravelTipCalculator.fractionDigits(currency: currency), digits)
            let result = try XCTUnwrap(TravelTipCalculator.calculate(bill: 100, percent: 18, people: 3, currency: currency))
            XCTAssertEqual(result.tip, 18); XCTAssertEqual(result.total, 118)
            XCTAssertEqual(result.lowerShare * Decimal(3 - result.extraPeople) + result.upperShare * Decimal(result.extraPeople), result.total)
        }
        XCTAssertEqual(TravelTipCalculator.fractionDigits(currency: "CLF"), 4)
        XCTAssertNil(TravelTipCalculator.calculate(bill: 100, percent: 10, people: 1, currency: "CLF"), "Uncommon accounting units are outside the user currency picker")
        let noExtra = try XCTUnwrap(TravelTipCalculator.calculate(bill: 100, percent: 0, people: 4, currency: "EUR"))
        XCTAssertEqual(noExtra.total, 100); XCTAssertEqual(noExtra.lowerShare, 25)
        XCTAssertEqual(noExtra.extraPeople, 0)
        XCTAssertEqual(TravelTipCalculator.calculate(bill: Decimal(string: "0.05")!, percent: 10, people: 1, currency: "USD")?.tip, Decimal(string: "0.01"))
    }

    func testTipInputRejectsPartialNumbersAndUnsupportedPrecision() {
        XCTAssertEqual(TravelTipCalculator.amount("123,45", locale: Locale(identifier: "de_DE")), Decimal(string: "123.45"))
        XCTAssertEqual(TravelTipCalculator.amount("123.45", locale: Locale(identifier: "en_US")), Decimal(string: "123.45"))
        for text in ["10abc", "-1", "nan", "1e3", "12.34.56", "1,2", ""] {
            XCTAssertNil(TravelTipCalculator.amount(text, locale: Locale(identifier: "en_US")))
        }
        for (bill, percent, people, currency) in [(Decimal(-1), Decimal(10), 1, "USD"), (1, 101, 1, "USD"), (1, 10, 0, "USD"), (1, 10, 101, "USD"), (1, 10, 1, "BAD"), (Decimal(string: "0.001")!, 10, 1, "USD"), (Decimal(string: "1.5")!, 10, 1, "JPY")] {
            XCTAssertNil(TravelTipCalculator.calculate(bill: bill, percent: percent, people: people, currency: currency))
        }
    }

    func testCountryGuidanceIsExplicitSourcedAndDoesNotGuessForOtherCountries() {
        XCTAssertEqual(TravelTipGuide.guide(for: "JP")?.percent, 0)
        XCTAssertEqual(TravelTipGuide.guide(for: "US")?.percent, 18)
        XCTAssertEqual(TravelTipGuide.guide(for: "FR")?.percent, 0)
        XCTAssertEqual(TravelTipGuide.guide(for: "DE")?.currency, "EUR")
        XCTAssertEqual(TravelTipGuide.guide(for: "NZ")?.percent, 0)
        XCTAssertNil(TravelTipGuide.guide(for: "ZZ"))
        XCTAssertEqual(Set(TravelTipGuide.all.map(\.country)).count, TravelTipGuide.all.count)
        XCTAssertTrue(TravelTipGuide.all.allSatisfy { $0.source.scheme == "https" && !$0.detail.isEmpty })
    }

    func testMoonAgeTracksTheLastCalculatedNewMoonAcrossThePhaseBoundary() throws {
        let start = Date(timeIntervalSince1970: 1_711_929_600)
        let newMoon = try XCTUnwrap(TravelAstronomy.nextPhase(0, after: start))
        XCTAssertEqual(try XCTUnwrap(TravelAstronomy.moonAgeDays(at: newMoon.addingTimeInterval(86_400))), 1, accuracy: 0.001)
        let before = try XCTUnwrap(TravelAstronomy.moonAgeDays(at: newMoon.addingTimeInterval(-3_600)))
        XCTAssertTrue((28...31).contains(before))
        XCTAssertNil(TravelAstronomy.moonAgeDays(at: Date(timeIntervalSince1970: .nan)))
    }

    func testDayScrubberPreservesDestinationTimeAcrossDSTAndYearBoundaries() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        for (month, day, duration) in [(3, 7, 23), (10, 31, 25)] {
            let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12)))
            let next = TravelToolDateNavigation.shiftDay(start, by: 1, timeZone: zone)
            XCTAssertEqual(next.timeIntervalSince(start), Double(duration * 3_600))
            XCTAssertEqual(calendar.component(.hour, from: next), 12)
            XCTAssertEqual(TravelToolDateNavigation.shiftDay(next, by: -1, timeZone: zone), start)
        }
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 12, day: 31, hour: 23)))
        XCTAssertEqual(calendar.component(.year, from: TravelToolDateNavigation.shiftDay(start, by: 1, timeZone: zone)), 2026)
    }

    func testMergeKeepsUnlinkedMembershipAndSurvivesColdRead() throws {
        let firstID = UUID(), secondID = UUID(), visible = UUID()
        let timestamp = Date(timeIntervalSince1970: 1_750_000_000)
        let first = SavedTrip(stopIDs: [firstID], title: "First", notes: "Keep first", excludedStopIDs: [firstID], createdAt: timestamp, updatedAt: timestamp)
        let second = SavedTrip(stopIDs: [secondID], title: "Second", notes: "Keep second", createdAt: timestamp, updatedAt: timestamp)
        let merged = SavedTripEditing.merge(primary: first, secondary: second, stopIDs: [visible], start: nil, end: nil, now: timestamp.addingTimeInterval(1))
        XCTAssertEqual(Set(merged.stopIDs), [firstID, secondID, visible])
        XCTAssertEqual(merged.excludedStopIDSet, [firstID])
        XCTAssertTrue(merged.notes.contains("Keep first")); XCTAssertTrue(merged.notes.contains("Keep second"))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let store = SavedTripStore(fileURL: file); BenchWorld.retain(store)
        try store.merge([first, second]); store.replace([first.id, second.id], with: [merged])
        let reopened = SavedTripStore(fileURL: file); BenchWorld.retain(reopened)
        XCTAssertEqual(reopened.trips, [merged])
        reopened.mergeSynced([SavedTripSyncCandidate(trip: second, coverIsPresent: nil)], deletedAt: [second.id: second.updatedAt.addingTimeInterval(1)])
        XCTAssertEqual(reopened.trips, [merged], "An old cloud candidate cannot resurrect a merged-away record")
    }

    func testHidingAnUnlinkedTripKeepsAllUnderlyingHistoryAndPlaces() {
        let date = Date(timeIntervalSince1970: 1_750_000_000)
        let mark = PlaceMark(status: .visited, kind: .city, gazetteerID: "fixture:known121", name: "Existing destination", countryISO2: "DE", startDate: date, endDate: date)
        let before = BackupService.MarkDTO(mark)
        var orphan = SavedTrip(stopIDs: [UUID()], title: "Unlinked writing", startDate: date, endDate: date)
        let history = Trip.assemble(marks: [mark], savedTrips: [orphan]).map(\.id)
        XCTAssertEqual(Trip.unresolvedSavedTrips(marks: [mark], savedTrips: [orphan]).count, 1)
        orphan.hiddenFromHistory = true
        XCTAssertEqual(Trip.assemble(marks: [mark], savedTrips: [orphan]).map(\.id), history)
        XCTAssertTrue(Trip.unresolvedSavedTrips(marks: [mark], savedTrips: [orphan]).isEmpty)
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
    }

    func testDeletionRecordsSurviveSwiftDataSaveAndColdRead() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = ModelConfiguration(url: directory.appendingPathComponent("fixture.store"), cloudKitDatabase: .none)
        let container = try ModelContainer(for: SyncedConfigurationRecord.self, configurations: configuration)
        BenchWorld.retain(container)
        let key = "trip:" + UUID().uuidString
        let old = SyncedConfigurationRecord(key: key, payload: Data("old".utf8), updatedAt: Date(timeIntervalSince1970: 100))
        let deletion = SyncedConfigurationRecord(key: key, payload: nil, updatedAt: Date(timeIntervalSince1970: 200), isDeleted: true)
        container.mainContext.insert(old); container.mainContext.insert(deletion)
        try container.mainContext.save()
        XCTAssertTrue(deletion.isTombstone)
        let reopened = try ModelContainer(for: SyncedConfigurationRecord.self, configurations: configuration)
        BenchWorld.retain(reopened)
        let fetched = try reopened.mainContext.fetch(FetchDescriptor<SyncedConfigurationRecord>())
        let winner = try XCTUnwrap(ConfigurationSyncCoordinator.preferredRecord(fetched))
        XCTAssertEqual(winner.id, deletion.id); XCTAssertNil(winner.payload); XCTAssertTrue(winner.isTombstone)
        XCTAssertFalse(try XCTUnwrap(fetched.first { $0.id == old.id }).isTombstone)
        let clearedLegacyFlag = SyncedConfigurationRecord(key: key, payload: nil)
        XCTAssertTrue(clearedLegacyFlag.isTombstone, "Legacy nil-payload deletion survives a cleared reserved flag")
    }

    func testImmediateTripCaptureWritesDeletionBeforeCloudImport() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Disposable simulator only")
        let defaults = UserDefaults.standard
        let domain = try XCTUnwrap(Bundle.main.bundleIdentifier)
        let originalDefaults = defaults.persistentDomain(forName: domain) ?? [:]
        let originalMode = DataSyncStatus.shared.modelStoreMode
        let originalTrips = SavedTripStore.shared.trips
        let originalDisplay = SyncedDisplaySettings(BenchWorld.appState)
        defer {
            DataSyncStatus.shared.setModelStoreMode(originalMode)
            try? SavedTripStore.shared.replaceAllForChangeHistory(originalTrips)
            originalDisplay.apply(to: BenchWorld.appState)
            defaults.setPersistentDomain(originalDefaults, forName: domain)
        }
        let first = SavedTrip(stopIDs: [UUID()], title: "Keep first")
        let second = SavedTrip(stopIDs: [UUID()], title: "Keep second")
        try SavedTripStore.shared.replaceAllForChangeHistory([first, second])
        DataSyncStatus.shared.setModelStoreMode(.cloud)
        defaults.removeObject(forKey: "sync.configuration.seeded.v1")
        let container = BenchFixtures.makeInMemoryContainer(); BenchWorld.retain(container)
        let coordinator = ConfigurationSyncCoordinator(); BenchWorld.retain(coordinator)
        coordinator.configure(context: container.mainContext, appState: BenchWorld.appState)
        let merged = SavedTripEditing.merge(primary: first, secondary: second, stopIDs: [], start: nil, end: nil)
        SavedTripStore.shared.replace([first.id, second.id], with: [merged])
        coordinator.scheduleCapture(immediately: true)
        let records = try container.mainContext.fetch(FetchDescriptor<SyncedConfigurationRecord>())
        XCTAssertTrue(records.contains { $0.key == "trip:" + second.id.uuidString && $0.isTombstone }, records.filter { $0.key.hasPrefix("trip:") }.map { "\($0.key) deleted=\($0.isTombstone)" }.joined(separator: ", ") + " expected=" + second.id.uuidString)
        coordinator.cloudImportDidComplete()
        XCTAssertEqual(SavedTripStore.shared.trips.map(\.id), [merged.id])
        XCTAssertEqual(Set(SavedTripStore.shared.trips[0].stopIDs), Set(first.stopIDs + second.stopIDs))
    }

    func testToolCalculationsStayBounded() {
        Bench.measure("tools.tip@small", op: "tools.tip", tier: .small, iterations: 8) {
            XCTAssertNotNil(TravelTipCalculator.calculate(bill: 123, percent: 18, people: 7, currency: "USD"))
        }
        Bench.measure("tools.moonAge@small", op: "tools.moonAge", tier: .small, iterations: 8) {
            XCTAssertNotNil(TravelAstronomy.moonAgeDays(at: Date(timeIntervalSince1970: 1_750_000_000)))
        }
    }
}
