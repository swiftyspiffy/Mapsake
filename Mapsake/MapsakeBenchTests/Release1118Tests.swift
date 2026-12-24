//
//  Release1118Tests.swift
//  MapsakeBenchTests
//
//  Regressions for 1.11.6 reports: return-trip grouping, duplicate Record rows,
//  metropolitan photo attribution, editable imported labels, and complete widget facts.
//

import CloudKit
import SwiftData
import XCTest
@testable import Mapsake

@MainActor
final class Release1118Tests: XCTestCase {
    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func city(
        name: String = "Vienna", id: String = "2761369", day: Date,
        note: String? = nil, source: EntrySource = .photo
    ) -> PlaceMark {
        PlaceMark(
            status: .visited, kind: .city, gazetteerID: id, name: name,
            latitude: 48.2082, longitude: 16.3738, countryISO2: "AT",
            regionCode: "AT.09", startDate: day, endDate: day, note: note,
            presenceDays: [day], photoCount: source == .photo ? 4 : 0, source: source)
    }

    func testPhotoReturnAfterThreeCompleteDaysBecomesAnotherTripWithoutMutation() {
        let first = date(2026, 5, 1)
        let returned = date(2026, 5, 5)
        let aggregate = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2761369", name: "Vienna",
            countryISO2: "AT", startDate: first, endDate: returned,
            presenceDays: [first, returned], photoCount: 12, source: .photo)
        let before = BackupService.MarkDTO(aggregate)

        let trips = Trip.group([aggregate]).sorted { $0.start < $1.start }

        XCTAssertEqual(TripGroupingEngine.defaultGapDays, 3)
        XCTAssertEqual(trips.map(\.start), [first, returned])
        XCTAssertEqual(BackupService.MarkDTO(aggregate), before)
    }

    func testRecordProjectionPreservesManualVisitEvidenceAndStorage() {
        let firstDay = date(2026, 5, 1)
        let laterDay = date(2026, 8, 9)
        let photo = city(day: firstDay, note: "Same note", source: .photo)
        let restored = city(day: firstDay, note: "Same note", source: .manual)
        let returnVisit = city(day: laterDay, note: "A return", source: .manual)
        let values = [photo, restored, returnVisit]
        let before = values.map(BackupService.MarkDTO.init)

        let rows = RecordMarkPresentation.rows(values)

        // A manual row is user-authored evidence and must never be hidden behind an imported or
        // photo-derived row, even when their remaining fields happen to match exactly.
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows.map(\.storedRecordCount).sorted(), [1, 1, 1])
        XCTAssertTrue(rows.contains { $0.mark.id == restored.id })
        XCTAssertTrue(rows.contains { $0.mark.id == returnVisit.id })
        XCTAssertEqual(values.map(BackupService.MarkDTO.init), before)
        XCTAssertEqual(values.count, 3)
    }

    func testRecordProjectionNeverHidesConflictingUserText() {
        let day = date(2026, 5, 1)
        let first = city(day: day, note: "Museum", source: .manual)
        let second = city(day: day, note: "Concert", source: .manual)

        let rows = RecordMarkPresentation.rows([first, second])

        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(Set(rows.compactMap { $0.mark.note }), ["Museum", "Concert"])
    }

    func testRecordProjectionKeepsNewestFirstUUIDTiesAndDuplicateChoiceWithoutMutation() {
        let day = date(2026, 5, 1)
        let first = city(name: "First", id: "first", day: day, source: .photo)
        let restored = city(name: "First restored", id: "first", day: day, source: .imported)
        let second = city(name: "Second", id: "second", day: day, source: .photo)
        let newest = city(name: "Newest", id: "newest", day: day, source: .photo)
        let values = [restored, second, newest, first]
        first.id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        second.id = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        newest.id = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
        restored.id = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
        for mark in values { mark.updatedAt = day }
        newest.updatedAt = day.addingTimeInterval(1)
        first.photoCount = 4
        restored.photoCount = 1
        let before = values.map(BackupService.MarkDTO.init)
        let identities = values.map(\.id)
        let updates = values.map(\.updatedAt)

        let rows = RecordMarkPresentation.rows(values)

        XCTAssertEqual(rows.map { $0.mark.id }, [newest.id, first.id, second.id])
        XCTAssertEqual(rows.map(\.storedRecordCount), [1, 2, 1])
        XCTAssertEqual(values.map(BackupService.MarkDTO.init), before)
        XCTAssertEqual(values.map(\.id), identities)
        XCTAssertEqual(values.map(\.updatedAt), updates)
    }

    func testViennaDistrictCoordinatePromotesToViennaMetropolitanCity() throws {
        let place = try XCTUnwrap(GazetteerService.shared.preferredPhotoCity(
            lat: 48.196, lon: 16.401))
        XCTAssertEqual(place.countryISO2, "AT")
        XCTAssertEqual(place.name, "Vienna")
    }

    func testRomeCenterRemainsAttributedToRome() throws {
        let place = try XCTUnwrap(GazetteerService.shared.preferredPhotoCity(
            lat: 41.8902, lon: 12.4922))
        XCTAssertEqual(place.countryISO2, "IT")
        XCTAssertEqual(place.name, "Rome")
    }

    func testRealNeighboringCityIsNotPromotedToNearbyMetropolis() throws {
        let versailles = try XCTUnwrap(
            GazetteerService.shared.cityNamed("Versailles", inCountry: "FR"))
        let place = try XCTUnwrap(GazetteerService.shared.preferredPhotoCity(
            lat: try XCTUnwrap(versailles.latitude),
            lon: try XCTUnwrap(versailles.longitude)))
        XCTAssertEqual(place.rawID, versailles.rawID)
        XCTAssertEqual(place.name, "Versailles")
    }

    func testRenamingOneImportedPlacePreservesIdentityNeighborAndBackup() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Rename test")
        let first = city(name: "Landstraße", id: "2773032", day: date(2026, 5, 1))
        let neighbor = city(name: "Vienna", id: "2761369", day: date(2026, 5, 2))
        first.profile = profile
        neighbor.profile = profile
        context.insert(profile)
        context.insert(first)
        context.insert(neighbor)
        try context.save()
        let neighborBefore = BackupService.MarkDTO(neighbor)

        let controller = MarkController()
        controller.configure(context: context, profile: profile)
        BenchWorld.retain(controller)
        try controller.updateDetails(
            markID: first.id, startDate: first.startDate, endDate: first.endDate,
            note: first.note, dayCountOverride: first.dayCountOverride,
            displayName: "Vienna – May visit")

        XCTAssertEqual(first.name, "Vienna – May visit")
        XCTAssertEqual(first.gazetteerID, "2773032")
        XCTAssertEqual(BackupService.MarkDTO(neighbor), neighborBefore)
        let all = try context.fetch(FetchDescriptor<PlaceMark>())
        let backup = BackupService.exportJSON(
            marks: all, profileName: "Rename test", profile: nil, settings: nil)
        let decoded = try XCTUnwrap(BackupService.decodeJSON(backup))
        let expected = all.map(BackupService.MarkDTO.init).sorted {
            $0.id.uuidString < $1.id.uuidString
        }
        let actual = decoded.marks.sorted { $0.id.uuidString < $1.id.uuidString }
        XCTAssertEqual(actual.count, expected.count)
        XCTAssertTrue(zip(actual, expected).allSatisfy { pair in
            pair.0.isStorageEquivalent(to: pair.1)
        })
        XCTAssertTrue(BackupService.verifiesJSONBackup(backup, marks: all))
    }

    func testNextDestinationProjectionIncludesAreaPopulationAndLegacyDecode() throws {
        let next = PlaceMark(
            status: .next, kind: .country, gazetteerID: "DE", name: "Germany",
            countryISO2: "DE", source: .manual)
        let destination = try XCTUnwrap(NextDestinationWidgetProjection.destinations(
            from: [next], locale: Locale(identifier: "en_US")).first)
        XCTAssertGreaterThan(try XCTUnwrap(destination.population), 80_000_000)
        XCTAssertEqual(try XCTUnwrap(destination.areaSquareKilometers), 357_021, accuracy: 1)

        let legacy = Data("""
        {"id":"DE","countryISO2":"DE","countryName":"Germany"}
        """.utf8)
        let decoded = try JSONDecoder().decode(WidgetNextDestination.self, from: legacy)
        XCTAssertNil(decoded.population)
        XCTAssertNil(decoded.areaSquareKilometers)
    }

    func testBackupDateCodecPreservesPortablePrecisionAndPreviousReleaseDecode() throws {
        let precise = Date(timeIntervalSince1970: 1_787_431_726.123_456)
        let mark = city(day: precise)
        let data = BackupService.exportJSON(
            marks: [mark], profileName: "Precision", profile: nil, settings: nil)
        XCTAssertTrue(BackupService.verifiesJSONBackup(data, marks: [mark]))
        let previousReleaseDecoder = JSONDecoder()
        previousReleaseDecoder.dateDecodingStrategy = .iso8601
        XCTAssertNoThrow(try previousReleaseDecoder.decode(
            BackupService.BackupFile.self, from: data))

        let decoded = try XCTUnwrap(BackupService.decodeJSON(data))
        let restoredStart = try XCTUnwrap(decoded.marks.first?.startDate)
        XCTAssertEqual(floor(restoredStart.timeIntervalSince1970),
                       floor(precise.timeIntervalSince1970))
    }

    func testBackupRestoreTransientICloudImportFailureRecoversWithoutTouchingPlaces() async {
        let photo = city(day: date(2026, 5, 1), source: .photo)
        let manual = city(
            name: "Vienna return", id: "2761369", day: date(2026, 8, 9),
            note: "Restored from JSON", source: .manual)
        let marks = [photo, manual]
        let before = marks.map(BackupService.MarkDTO.init)
        let status = DataSyncStatus(accountStatusProvider: { .available })
        status.setModelStoreMode(.cloud)
        await status.refreshIfStale(force: true)
        status.recordMirroringEvent(
            type: "import", completedAt: date(2026, 8, 10), succeeded: false,
            errorSummary: "Core Data retained the transfer for retry",
            errorDomain: NSCocoaErrorDomain, errorCode: 134_419)

        let pending = status.activeIssue
        XCTAssertEqual(pending?.kind, .mirroringFailure)
        XCTAssertNil(SyncWarningState.issueToPresent(
            pending, automaticRetryGraceElapsed: false))

        status.recordMirroringEvent(
            type: "export", completedAt: date(2026, 8, 11), succeeded: true,
            errorSummary: nil)

        XCTAssertNil(status.activeIssue)
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
    }

    func test_recordProjectionPerformanceAndDataIntegrity() {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let count = tier.cityCount
            let base = date(2026, 1, 1)
            var marks: [PlaceMark] = []
            marks.reserveCapacity(count)
            for index in 0..<count {
                marks.append(PlaceMark(
                    status: .visited, kind: .city,
                    gazetteerID: "\(index % max(1, count / 2))",
                    name: "City \(index % max(1, count / 2))", countryISO2: "DE",
                    startDate: base.addingTimeInterval(Double(index % 365) * 86_400),
                    endDate: base.addingTimeInterval(Double(index % 365) * 86_400),
                    presenceDays: [base.addingTimeInterval(Double(index % 365) * 86_400)],
                    photoCount: index % 20, source: index.isMultiple(of: 2) ? .photo : .manual))
            }
            let before = marks.map(BackupService.MarkDTO.init)
            var rows: [RecordMarkPresentationRow] = []
            Bench.measure(
                "record.exactVisitProjection@\(tier.rawValue)",
                op: "record.exactVisitProjection", tier: tier,
                iterations: tier == .stress ? 2 : 5
            ) {
                rows = RecordMarkPresentation.rows(marks)
            }
            XCTAssertFalse(rows.isEmpty)
            XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
        }
    }
}
