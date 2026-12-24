//
//  Release1119Tests.swift
//  MapsakeBenchTests
//
//  1.11.9 regressions: photo-trip completeness and separation, reversible hierarchy
//  presentation, duplicate repair with saved trips, compact widget clarity, and screenshot-safe
//  iCloud context. Every projection test snapshots source records to prove it is read-only.
//

import CloudKit
import SwiftData
import XCTest
@testable import Mapsake

@MainActor
final class Release1119Tests: XCTestCase {
    func test_benchmarkFixtureExercisesEveryAtlasLensAtEveryGeography() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        BenchFixtures.seed(into: context, tier: .small)
        let marks = try context.fetch(FetchDescriptor<PlaceMark>())

        for kind in [PlaceKind.country, .region, .city] {
            let statuses = Set(marks.filter { $0.kind == kind }.map(\.status))
            XCTAssertEqual(
                statuses, Set(TravelStatus.allCases),
                "the deterministic \(kind.rawValue) fixture must render differently in every Atlas lens")
        }
        XCTAssertEqual(
            marks.filter { $0.kind == .region && $0.status == .visited }.count,
            BenchFixtures.Tier.small.regionCount - 2)
        XCTAssertEqual(
            marks.filter { $0.kind == .city && $0.status == .visited }.count,
            BenchFixtures.Tier.small.cityCount - 2)
    }

    private let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    private func city(_ name: String, id: String, day: Date) -> PlaceMark {
        PlaceMark(
            status: .visited, kind: .city, gazetteerID: id, name: name,
            countryISO2: "DE", regionCode: "DE.07", startDate: day, endDate: day,
            presenceDays: [day], photoCount: 1, source: .photo)
    }

    func testSevenDaySeparatedPhotoImportsNeverBecomeOneTrip() {
        let first = city("Aachen", id: "3247449", day: date(2026, 6, 1))
        let rome = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "3169070", name: "Rome",
            countryISO2: "IT", regionCode: "IT.07", startDate: date(2026, 6, 8),
            endDate: date(2026, 6, 8), presenceDays: [date(2026, 6, 8)],
            photoCount: 45, source: .photo)
        let before = [first, rome].map(BackupService.MarkDTO.init)

        let trips = Trip.group([first, rome]).sorted { $0.start < $1.start }

        XCTAssertEqual(trips.count, 2)
        XCTAssertEqual(trips.map(\.start), [date(2026, 6, 1), date(2026, 6, 8)])
        XCTAssertEqual([first, rome].map(BackupService.MarkDTO.init), before)
    }

    func testLegacySavedHierarchyStillBlendsOutWithoutRewritingSidecar() throws {
        let day = date(2026, 6, 8)
        let germany = PlaceMark(
            status: .visited, kind: .country, gazetteerID: "DE", name: "Germany",
            countryISO2: "DE", source: .manual)
        let region = PlaceMark(
            status: .visited, kind: .region, gazetteerID: "DE.07",
            name: "North Rhine-Westphalia", countryISO2: "DE", regionCode: "DE.07",
            source: .manual)
        let aachen = city("Aachen", id: "3247449", day: day)
        let saved = SavedTrip(
            stopIDs: [germany.id, region.id, aachen.id], title: "Aachen",
            notes: "Keep this writing", startDate: day, endDate: day)
        let marks = [germany, region, aachen]
        let marksBefore = marks.map(BackupService.MarkDTO.init)
        let savedBefore = saved

        let blendedOut = try XCTUnwrap(Trip.assemble(
            marks: marks, savedTrips: [saved], includeHierarchy: false).first)
        let blendedIn = try XCTUnwrap(Trip.assemble(
            marks: marks, savedTrips: [saved], includeHierarchy: true).first)

        XCTAssertEqual(blendedOut.stops.map(\.id), [aachen.id])
        XCTAssertEqual(Set(blendedIn.stops.map(\.id)), [germany.id, region.id, aachen.id])
        XCTAssertEqual(saved, savedBefore)
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), marksBefore)
    }

    func testSavingExpandedAutomaticTripDoesNotFreezeBorrowedHierarchy() throws {
        let day = date(2026, 6, 8)
        let country = PlaceMark(
            status: .visited, kind: .country, gazetteerID: "DE", name: "Germany",
            countryISO2: "DE", source: .manual)
        let region = PlaceMark(
            status: .visited, kind: .region, gazetteerID: "DE.07",
            name: "North Rhine-Westphalia", countryISO2: "DE", regionCode: "DE.07",
            source: .manual)
        let aachen = city("Aachen", id: "3247449", day: day)
        let trip = try XCTUnwrap(Trip.group(
            [country, region, aachen], includeHierarchy: true).first)

        let update = SavedTripEditing.membershipUpdate(
            source: nil, presentedIDs: trip.stops.map(\.id),
            visibleIDs: trip.stops.map(\.id),
            presentationOnlyIDs: trip.presentationOnlyStopIDs)

        XCTAssertEqual(update.stopIDs, [aachen.id])
        XCTAssertTrue(update.excludedStopIDs.isEmpty)
        XCTAssertNil(country.startDate)
        XCTAssertNil(region.startDate)
    }

    func testRepeatPlaceDisplaysTheCurrentOccurrenceDateNotOldestDate() throws {
        let old = date(2025, 1, 4)
        let recent = date(2026, 7, 9)
        let berlin = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            countryISO2: "DE", startDate: old, endDate: recent,
            presenceDays: [old, recent], photoCount: 20, source: .photo)
        let before = BackupService.MarkDTO(berlin)
        let trips = Trip.group([berlin]).sorted { $0.start < $1.start }

        XCTAssertEqual(trips.count, 2)
        XCTAssertEqual(trips[0].displayDate(for: berlin, calendar: calendar), old)
        XCTAssertEqual(trips[1].displayDate(for: berlin, calendar: calendar), recent)
        XCTAssertEqual(BackupService.MarkDTO(berlin), before)
    }

    func testRecordExplainsRepeatPhotoVisitsWithoutSplittingStoredData() throws {
        let first = date(2025, 5, 4)
        let second = date(2026, 6, 8)
        let berlin = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            countryISO2: "DE", startDate: first, endDate: second,
            presenceDays: [first, second], photoCount: 42, source: .photo)
        let before = BackupService.MarkDTO(berlin)

        let row = try XCTUnwrap(RecordMarkPresentation.rows([berlin]).first)

        XCTAssertEqual(
            row.visitWindows,
            [RecordVisitWindow(start: calendar.startOfDay(for: first),
                               end: calendar.startOfDay(for: first)),
             RecordVisitWindow(start: calendar.startOfDay(for: second),
                               end: calendar.startOfDay(for: second))])
        XCTAssertEqual(BackupService.MarkDTO(berlin), before)
    }

    func testRecordVisitProjectionHandlesBroadReturnVisitBoundaries() {
        for (name, iso, cityID) in [
            ("Athens", "GR", "264371"),
            ("Seoul", "KR", "1835848"),
            ("Seattle", "US", "5809844"),
        ] {
            let days = [date(2026, 2, 1), date(2026, 2, 4), date(2026, 8, 1)]
            let mark = PlaceMark(
                status: .visited, kind: .city, gazetteerID: cityID, name: name,
                countryISO2: iso, startDate: days[0], endDate: days[2],
                presenceDays: days, photoCount: 3, source: .photo)
            let before = BackupService.MarkDTO(mark)

            let visits = RecordVisitProjection.windows(for: mark, calendar: calendar)

            XCTAssertEqual(visits.count, 2, "failed for \(name)")
            XCTAssertEqual(
                visits[0],
                RecordVisitWindow(start: calendar.startOfDay(for: days[0]),
                                  end: calendar.startOfDay(for: days[1])))
            XCTAssertEqual(
                visits[1],
                RecordVisitWindow(start: calendar.startOfDay(for: days[2]),
                                  end: calendar.startOfDay(for: days[2])))
            XCTAssertEqual(BackupService.MarkDTO(mark), before)
        }
    }

    func testTripPhotoLookupIncludesHierarchyFallbackWithoutChangingStops() {
        let country = PlaceMark(
            status: .visited, kind: .country, gazetteerID: "DE", name: "Germany",
            countryISO2: "DE", source: .imported)
        let region = PlaceMark(
            status: .visited, kind: .region, gazetteerID: "DE.07", name: "Berlin",
            countryISO2: "DE", regionCode: "DE.07", source: .imported)
        let city = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            countryISO2: "DE", regionCode: "DE.07", source: .photo)
        let before = [country, region, city].map(BackupService.MarkDTO.init)

        let lookup = TripPhotoProjection.lookupStops([country, region, city, country])

        XCTAssertEqual(lookup.map(\.kind), [.country, .region, .city])
        XCTAssertEqual([country, region, city].map(BackupService.MarkDTO.init), before)
    }

    func testTripPhotoOccurrenceFilteringKeepsAllMatchingPhotosAndDeduplicatesHierarchyHits() {
        let inside = date(2026, 7, 3)
        let outside = date(2025, 7, 3)
        func photo(_ id: String, _ day: Date) -> ContributingPhoto {
            ContributingPhoto(
                assetID: id,
                meta: PhotoMeta(lat: 52.52, lon: 13.405, date: day, device: nil,
                                altitude: nil, speed: nil, screenshot: false, edited: false))
        }
        let candidates = [photo("same", inside), photo("same", inside),
                          photo("second", inside), photo("old", outside)]

        let result = TripPhotoProjection.photos(
            candidates, from: date(2026, 7, 1), through: date(2026, 7, 7),
            calendar: calendar)

        XCTAssertEqual(Set(result.map(\.assetID)), Set(["same", "second"]))
    }

    func testTripDatesFilterLifetimeLibraryBeforeResolverCap() {
        let tripDay = date(2026, 7, 3)
        var cache: [String: PhotoMeta] = [:]
        for index in 0..<13_000 {
            cache["old-\(index)"] = PhotoMeta(
                lat: 52.52, lon: 13.405, date: date(2020, 1, 1), device: nil,
                altitude: nil, speed: nil, screenshot: false, edited: false)
        }
        cache["trip-photo"] = PhotoMeta(
            lat: 52.52, lon: 13.405, date: tripDay, device: nil,
            altitude: nil, speed: nil, screenshot: false, edited: false)

        let scoped = LocaleForensics.scopedCandidates(
            cache, from: date(2026, 7, 1), through: date(2026, 7, 7),
            maxResolve: 12_000, calendar: calendar)

        XCTAssertEqual(scoped.candidates.map(\.id), ["trip-photo"])
        XCTAssertFalse(scoped.capped)
    }

    func testWorldClockLightPhaseHasExplicitBoundaryLabels() {
        XCTAssertEqual(WorldClockLightPhase.phase(forSolarElevation: 30), .daylight)
        XCTAssertEqual(WorldClockLightPhase.phase(forSolarElevation: 0), .daylight)
        XCTAssertEqual(WorldClockLightPhase.phase(forSolarElevation: -0.1), .twilight)
        XCTAssertEqual(WorldClockLightPhase.phase(forSolarElevation: -6), .twilight)
        XCTAssertEqual(WorldClockLightPhase.phase(forSolarElevation: -6.1), .night)
        XCTAssertFalse(WorldClockLightPhase.daylight.title.isEmpty)
        XCTAssertFalse(WorldClockLightPhase.night.title.isEmpty)
    }

    func testVerifiedCloudInventoryResolvesOnlyOlderRetryableExportFailure() async {
        let failureDate = date(2026, 8, 20)
        let status = DataSyncStatus(accountStatusProvider: { .available })
        status.setModelStoreMode(.cloud)
        await status.refreshIfStale(force: true)
        status.recordMirroringEvent(
            type: "export", completedAt: failureDate, succeeded: false,
            errorSummary: "CloudKit partial failure", errorDomain: CKErrorDomain,
            errorCode: CKError.partialFailure.rawValue, retryable: true)

        status.recordAddedCloudInventoryVerified(
            message: "Every added place was found", at: failureDate.addingTimeInterval(60))

        XCTAssertNil(status.activeIssue)
        XCTAssertTrue(status.mirroringEvents[0].resolvedByLaterEvidence)
        XCTAssertEqual(status.verifiedAddedCloudRecordsAt,
                       failureDate.addingTimeInterval(60))
    }

    func testVerifiedCloudInventoryNeverHidesNonretryableOrNewerFailures() async {
        let verificationDate = date(2026, 8, 20)
        for (retryable, failureDate) in [
            (false, date(2026, 8, 19)),
            (true, date(2026, 8, 21)),
        ] {
            let status = DataSyncStatus(accountStatusProvider: { .available })
            status.setModelStoreMode(.cloud)
            await status.refreshIfStale(force: true)
            status.recordMirroringEvent(
                type: "export", completedAt: failureDate, succeeded: false,
                errorSummary: "Must stay visible", errorDomain: CKErrorDomain,
                errorCode: CKError.serverRejectedRequest.rawValue, retryable: retryable)
            status.recordAddedCloudInventoryVerified(
                message: "Older inventory", at: verificationDate)

            XCTAssertEqual(status.activeIssue?.failedEventTypes, ["export"])
            XCTAssertFalse(status.mirroringEvents[0].resolvedByLaterEvidence)
        }
    }

    func testTripPhotoLookupUsesTheSameMetropolitanResolverAsImport() throws {
        let imported = try XCTUnwrap(GazetteerService.shared.preferredPhotoCity(
            lat: 48.196, lon: 16.401))
        let inspected = try XCTUnwrap(LocaleForensics.resolvedCity(
            for: .city, latitude: 48.196, longitude: 16.401))

        XCTAssertEqual(imported.rawID, inspected.rawID)
        XCTAssertEqual(inspected.name, "Vienna")
    }

    func testDuplicateRepairRepointsEverySavedTripWithoutLosingMetadata() {
        let survivor = UUID()
        let duplicate = UUID()
        let untouched = UUID()
        let first = SavedTrip(
            stopIDs: [untouched, duplicate], title: "First visit", notes: "Keep first note",
            startDate: date(2025, 4, 1), endDate: date(2025, 4, 3),
            excludedStopIDs: [duplicate, untouched])
        let second = SavedTrip(
            stopIDs: [UUID(), duplicate], title: "Return visit", notes: "Keep return note",
            startDate: date(2026, 7, 8), endDate: date(2026, 7, 12))

        let repaired = SavedTripStore.replacingStopIDs(
            [duplicate: survivor], in: [first, second], now: date(2026, 8, 22))
        let expectedExclusions = first.excludedStopIDs?.map {
            $0 == duplicate ? survivor : $0
        }

        XCTAssertEqual(repaired[0].stopIDs, [untouched, survivor])
        XCTAssertEqual(repaired[0].excludedStopIDs, expectedExclusions)
        XCTAssertEqual(repaired[0].title, "First visit")
        XCTAssertEqual(repaired[0].notes, "Keep first note")
        XCTAssertEqual(repaired[1].stopIDs.last, survivor)
        XCTAssertEqual(repaired[1].title, "Return visit")
        XCTAssertEqual(repaired[1].notes, "Keep return note")
        XCTAssertEqual(first.stopIDs, [untouched, duplicate])
        XCTAssertEqual(second.stopIDs.last, duplicate)
    }

    func testMapWidgetRegionalDetailIsOptionalAndLegacySafe() throws {
        let legacy = Data("""
        {"backgroundTop":"080A10FF","backgroundBottom":"171B25FF",
        "unvisitedLand":"687386FF","accent":"F59E33FF","text":"FFFFFFFF",
        "layout":"balanced"}
        """.utf8)
        let decoded = try JSONDecoder().decode(WidgetStylePreference.self, from: legacy)
        XCTAssertFalse(decoded.showsRegionalDetail)

        var customized = decoded
        customized.showsRegionalDetail = true
        let roundTrip = try JSONDecoder().decode(
            WidgetStylePreference.self, from: JSONEncoder().encode(customized))
        XCTAssertTrue(roundTrip.showsRegionalDetail)
        XCTAssertEqual(roundTrip.backgroundTop, decoded.backgroundTop)
        XCTAssertEqual(roundTrip.accent, decoded.accent)
    }

    func testICloudContextExplainsPartialFailureWithoutRecordIdentifiers() async throws {
        let child = CloudSyncEventRecorder.ErrorRecord(
            domain: CKErrorDomain, code: CKError.networkFailure.rawValue,
            description: "Network failed", failureReason: nil, recoverySuggestion: nil,
            debugDescription: "private", userInfo: [:], partialErrors: [:], underlying: nil)
        let wrapper = CloudSyncEventRecorder.ErrorRecord(
            domain: CKErrorDomain, code: CKError.partialFailure.rawValue,
            description: "Partial failure", failureReason: nil, recoverySuggestion: nil,
            debugDescription: "private", userInfo: [:],
            partialErrors: ["SECRET-RECORD-ID": child], underlying: nil)
        let event = CloudSyncEventRecorder.RecordedEvent(
            capturedAt: date(2026, 8, 22), identifier: "PRIVATE-EVENT-ID",
            storeIdentifier: "PRIVATE-STORE-ID", type: "export",
            startDate: date(2026, 8, 22), endDate: date(2026, 8, 22),
            succeeded: false, error: wrapper)
        let status = DataSyncStatus(accountStatusProvider: { .available })
        status.setModelStoreMode(.cloud)
        await status.refreshIfStale(force: true)
        status.recordMirroringEvent(
            type: "export", completedAt: date(2026, 8, 22), succeeded: false,
            errorSummary: "CloudKit partial failure", errorDomain: CKErrorDomain,
            errorCode: CKError.partialFailure.rawValue, retryable: true)

        let report = ICloudSyncContextReport.current(
            status: status, events: [event], now: date(2026, 8, 22))
        let visible = [report.headline, report.explanation]
            + report.transfers.flatMap { [$0.errorDomain ?? "", $0.childErrorKinds.joined()] }

        XCTAssertTrue(report.explanation.localizedCaseInsensitiveContains("retry"))
        XCTAssertEqual(report.transfers.first?.itemFailureCount, 1)
        XCTAssertEqual(report.transfers.first?.childErrorKinds, ["CKErrorDomain 4"])
        XCTAssertEqual(report.transfers.first?.id, "0")
        XCTAssertFalse(visible.joined().contains("SECRET-RECORD-ID"))
        XCTAssertFalse(visible.joined().contains("PRIVATE-EVENT-ID"))
        XCTAssertFalse(visible.joined().contains("PRIVATE-STORE-ID"))
    }

    func testICloudContextDoesNotPresentARecoveredFailureAsCurrent() async {
        let failure = CloudSyncEventRecorder.ErrorRecord(
            domain: CKErrorDomain, code: CKError.partialFailure.rawValue,
            description: "Recovered failure", failureReason: nil,
            recoverySuggestion: nil, debugDescription: "private", userInfo: [:],
            partialErrors: [:], underlying: nil)
        let event = CloudSyncEventRecorder.RecordedEvent(
            capturedAt: date(2026, 8, 21), identifier: "PRIVATE-OLD-EVENT",
            storeIdentifier: "PRIVATE-STORE", type: "export",
            startDate: date(2026, 8, 21), endDate: date(2026, 8, 21),
            succeeded: false, error: failure)
        let status = DataSyncStatus(accountStatusProvider: { .available })
        status.setModelStoreMode(.cloud)
        await status.refreshIfStale(force: true)
        status.recordMirroringEvent(
            type: "export", completedAt: date(2026, 8, 21), succeeded: false,
            errorSummary: "CloudKit partial failure", errorDomain: CKErrorDomain,
            errorCode: CKError.partialFailure.rawValue, retryable: true)
        status.recordMirroringEvent(
            type: "export", completedAt: date(2026, 8, 22), succeeded: true,
            errorSummary: nil)

        let report = ICloudSyncContextReport.current(
            status: status, events: [event], now: date(2026, 8, 22))

        XCTAssertEqual(report.headline, String(localized: "No retained transfer error"))
        XCTAssertFalse(report.explanation.localizedCaseInsensitiveContains("partial failure"))
        XCTAssertEqual(report.transfers.count, 1, "history remains visible without calling it active")
    }

    func test_travelHistoryProjectionPerformanceAndDurability() {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let world = BenchWorld.seededMarks(tier: tier)
            let before = world.marks.marks.map(BackupService.MarkDTO.init)
            var trips: [Trip] = []
            Bench.measure(
                "trips.sample1119Projection@\(tier.rawValue)",
                op: "trips.sample1119Projection", tier: tier,
                iterations: tier == .stress ? 2 : 5
            ) {
                trips = Trip.assemble(
                    marks: world.marks.marks, savedTrips: [], includeHierarchy: true)
            }
            XCTAssertFalse(trips.isEmpty)
            XCTAssertEqual(world.marks.marks.map(BackupService.MarkDTO.init), before)
        }
    }

    func test_tripPhotoProjectionPerformanceAndDurability() {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let count = tier == BenchFixtures.Tier.small ? 2_000
                : tier == BenchFixtures.Tier.medium ? 20_000 : 100_000
            let tripStart = date(2026, 7, 1)
            let cache = Dictionary(uniqueKeysWithValues: (0..<count).map { index in
                ("asset-\(index)", PhotoMeta(
                    lat: 52.52, lon: 13.405,
                    date: index.isMultiple(of: 5) ? tripStart : date(2025, 7, 1),
                    device: nil, altitude: nil, speed: nil,
                    screenshot: false, edited: false))
            })
            let before = cache
            var result: [ContributingPhoto] = []
            Bench.measure(
                "trips.sample1119PhotoProjection@\(tier.rawValue)",
                op: "trips.sample1119PhotoProjection", tier: tier,
                iterations: tier == .stress ? 2 : 5
            ) {
                let scoped = LocaleForensics.scopedCandidates(
                    cache, from: tripStart, through: date(2026, 7, 7),
                    maxResolve: 12_000, calendar: calendar)
                result = TripPhotoProjection.photos(
                    scoped.candidates.map {
                        ContributingPhoto(assetID: $0.id, meta: $0.meta)
                    }, from: tripStart, through: date(2026, 7, 7),
                    calendar: calendar)
            }
            XCTAssertFalse(result.isEmpty)
            XCTAssertEqual(cache, before)
        }
    }

    func test_recordRepeatVisitWindowPerformanceAndDurability() {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let count = tier.cityCount
            let first = date(2025, 1, 1)
            let second = date(2026, 1, 1)
            let marks = (0..<count).map { index in
                PlaceMark(
                    status: .visited, kind: .city, gazetteerID: "return-\(index)",
                    name: "Return City \(index)", countryISO2: "DE",
                    startDate: first, endDate: second,
                    presenceDays: [first, second], photoCount: 2, source: .photo)
            }
            let before = marks.map(BackupService.MarkDTO.init)
            var windowCount = 0
            Bench.measure(
                "record.sample1119VisitWindows@\(tier.rawValue)",
                op: "record.sample1119VisitWindows", tier: tier,
                iterations: tier == .stress ? 2 : 5
            ) {
                windowCount = marks.reduce(0) {
                    $0 + RecordVisitProjection.windows(for: $1, calendar: calendar).count
                }
            }
            XCTAssertEqual(windowCount, count * 2)
            XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
        }
    }
}
