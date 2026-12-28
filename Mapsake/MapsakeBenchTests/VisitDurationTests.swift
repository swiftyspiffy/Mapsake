import XCTest
import SwiftData
@testable import Mapsake

@MainActor
final class VisitDurationTests: XCTestCase {
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func stay(_ first: Date, _ last: Date, kind: PlaceKind = .country) -> PlaceMark {
        PlaceMark(status: .lived, kind: kind, gazetteerID: kind == .country ? "DE" : "DE.BE",
                  name: "Test", countryISO2: "DE", startDate: first, endDate: last)
    }

    func testMostDaysSortUsesDistinctEvidenceOverridesAndNameTies() {
        let first = date(2026, 1, 1), last = date(2026, 1, 3)
        let sparse = PlaceMark(status: .visited, kind: .city, name: "Bravo",
                               presenceDays: [first, date(2026, 1, 1, 15), last], source: .photo)
        let range = PlaceMark(status: .visited, kind: .city, name: "Delta", startDate: first, endDate: last)
        let corrected = PlaceMark(status: .visited, kind: .city, name: "Alpha")
        corrected.dayCountOverride = 2

        let sorted = PlacesBrowserView.sortedByDays([sparse, range, corrected])
        XCTAssertEqual(sorted.map(\.id), [range.id, corrected.id, sparse.id])
    }

    func testInclusiveCalendarDaysAcrossClockChangesAndLeapDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        for month in [3, 11] {
            let start = calendar.date(from: DateComponents(year: 2026, month: month, day: 1))!
            let end = calendar.date(byAdding: .day, value: 14, to: start)!
            XCTAssertEqual(VisitDuration.count(from: start, through: end, calendar: calendar), 15)
            XCTAssertEqual(VisitDuration.visits([stay(start, end)], calendar: calendar).total, 15)
        }
        XCTAssertEqual(stay(date(2024, 2, 28), date(2024, 3, 1)).daysSpent, 3)
        XCTAssertEqual(stay(date(2026, 2, 1), date(2026, 2, 1)).daysSpent, 1)
        XCTAssertEqual(stay(date(2026, 2, 1, 23), date(2026, 2, 2, 1)).daysSpent, 2)
    }

    func testPhotoCorrectionResetAndBackupPreserveOriginalDays() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let evidence = (1...72).map { date(2026, 1, $0) }
        let mark = PlaceMark(status: .lived, kind: .region, gazetteerID: "DE.BE", name: "Berlin",
                             countryISO2: "DE", startDate: evidence.first, endDate: evidence.last,
                             presenceDays: evidence, photoCount: 105, source: .photo)
        context.insert(mark)
        try context.save()
        XCTAssertEqual(mark.daysSpent, 72)
        let last = date(2026, 10, 31)
        try MarkController.updateExactDetails(mark, context: context, startDate: evidence.first, endDate: last,
                                              note: nil, dayCountOverride: nil)
        XCTAssertEqual(mark.daysSpent, 304)
        XCTAssertEqual(mark.presenceDays, evidence)
        XCTAssertEqual(mark.photoCount, 105)
        XCTAssertEqual(RecordVisitProjection.windows(for: mark).first?.end, last)
        XCTAssertEqual(TripGroupingEngine.group([mark]).first?.end, last)
        let data = try JSONEncoder().encode(BackupService.MarkDTO(mark))
        let restored = try JSONDecoder().decode(BackupService.MarkDTO.self, from: data).makeMark()
        XCTAssertEqual(restored.daysSpent, 304)
        XCTAssertEqual(restored.presenceDays, evidence)
        try MarkController.updateExactDetails(mark, context: context, startDate: evidence.first,
            endDate: last, note: "Keep", dayCountOverride: 310)
        XCTAssertEqual(mark.daysSpent, 310)
        XCTAssertEqual(DataMapMetric.values([mark], .time)["DE"], 310)
        try MarkController.updateExactDetails(mark, context: context, startDate: evidence.first,
            endDate: evidence.last, note: "Keep", dayCountOverride: nil, useVisitDates: false)
        XCTAssertEqual(mark.daysSpent, 72)
        XCTAssertEqual(mark.presenceDays, evidence)
    }

    func testSparseEvidenceDoesNotClaimTimeBetweenTrips() throws {
        let first = date(2026, 1, 1), last = date(2026, 10, 31)
        let mark = PlaceMark(status: .visited, kind: .country, name: "Test", countryISO2: "DE",
            startDate: first, endDate: last, presenceDays: [first, date(2026, 1, 1, 15), last], source: .photo)
        XCTAssertEqual(mark.daysSpent, 2)
        XCTAssertEqual(RecordVisitProjection.windows(for: mark).count, 2)
        XCTAssertEqual(VisitDuration.country([mark]).total, 2)
        mark.usesVisitDates = true
        XCTAssertEqual(mark.daysSpent, 304)
        XCTAssertEqual(RecordVisitProjection.windows(for: mark).count, 1)
        XCTAssertEqual(TripGroupingEngine.group([mark]).count, 1)
        let plan = try BulkPlaceEdit.preview(rows: [BackupService.MarkDTO(mark)], selectedIDs: [mark.id],
            changes: .init(startDate: first, endDate: date(2026, 1, 15)))
        XCTAssertEqual(plan.after.first?.presenceDays, mark.presenceDays)
        XCTAssertEqual(plan.after.first?.makeMark().daysSpent, 15)
    }

    func testOverlappingAndDisjointVisitsInAtlasInventoryAndPassport() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let profile = Profile(displayName: "Synthetic stays")
        context.insert(profile)
        let records = [stay(date(2025, 12, 29), date(2026, 1, 4)),
                       stay(date(2026, 1, 2), date(2026, 1, 6)),
                       stay(date(2026, 1, 10), date(2026, 1, 11))]
        for mark in records { mark.profile = profile; context.insert(mark) }
        try context.save()
        let controller = MarkController()
        controller.configure(context: context, profile: profile)
        let state = AppState()
        BenchWorld.retain((container, controller, state))
        XCTAssertEqual(DataMapMetric.values(records, .time)["DE"], 11)
        XCTAssertEqual(CountryInventoryProjection.entries(marks: records, selected: ["DE"]).first?.days, 11)
        for (year, expected) in [(nil as Int?, 11), (2025, 3), (2026, 8)] {
            let presentation = PassportPresentationBuilder(marks: controller, appState: state, lens: .lived,
                region: .world, year: year, granularity: .country).build()
            XCTAssertEqual(presentation.locales.first?.days, expected)
        }
        let additional = stay(date(2026, 1, 11), date(2026, 1, 12), kind: .region)
        XCTAssertEqual(VisitDuration.country(records + [additional]).total, 12)
    }

    func testLongRepeatVisitAndLegacyCap() throws {
        let first = date(2026, 1, 1), last = date(2026, 10, 31)
        let old = stay(first, last)
        old.presenceDays = presenceDays(from: first, to: last)
        XCTAssertEqual(old.presenceDays.count, 120)
        XCTAssertEqual(old.daysSpent, 304)
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let profile = Profile(displayName: "Synthetic stays")
        context.insert(profile)
        old.profile = profile
        context.insert(old)
        try context.save()
        let controller = MarkController()
        controller.configure(context: context, profile: profile)
        BenchWorld.retain((container, controller))
        let id = try controller.addVisit(to: old.id, startDate: date(2027, 1, 1), endDate: date(2027, 12, 31))
        let repeated = try XCTUnwrap(controller.marks.first { $0.id == id })
        XCTAssertEqual(repeated.daysSpent, 365)
        XCTAssertEqual(VisitDuration.country([old, repeated]).total, 669)
        XCTAssertEqual(RecordVisitProjection.windows(for: repeated).first?.end, date(2027, 12, 31))
    }

    func testRescanUpdatesEvidenceWithoutMovingAConfirmedStay() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let first = date(2026, 1, 1), last = date(2026, 10, 31)
        let mark = PlaceMark(status: .visited, kind: .country, gazetteerID: "DE", name: "Test",
            countryISO2: "DE", startDate: first, endDate: last, presenceDays: [first], photoCount: 1, source: .photo)
        context.insert(mark)
        try MarkController.updateExactDetails(mark, context: context, startDate: first, endDate: last,
            note: "Confirmed", dayCountOverride: nil, useVisitDates: true)
        let photos: Set<Date> = [date(2026, 2, 2), date(2026, 9, 2)]
        let locale = ResolvedLocale(kind: .country, gazetteerID: "DE", name: "Test",
            countryISO2: "DE", regionCode: nil, continentCode: "EU", lat: nil, lon: nil,
            firstDate: photos.min(), lastDate: photos.max(), photoCount: 2, days: photos)
        _ = ImportEngine.merge([locale], into: context, existing: [mark], profile: nil, source: .photo,
                               reconcilePhotoCounts: true, preserveSyncedPhotoEvidence: false)
        try context.save()
        XCTAssertEqual(mark.daysSpent, 304)
        XCTAssertEqual(mark.startDate, first)
        XCTAssertEqual(mark.endDate, last)
        XCTAssertEqual(Set(mark.presenceDays), photos)
        XCTAssertEqual(mark.photoCount, 2)
        let calendar = Calendar.current
        let interval = DateInterval(start: date(2026, 5, 1, 0), end: date(2026, 6, 1, 0))
        XCTAssertEqual(TravelCalendarProjection.countryDays(places: [TravelCalendarPlaceInput(mark)],
            interval: interval, calendar: calendar).count, 31)
        let empty = ImportEngine.PhotoMarkDerivation(coveredKeys: [], previouslyCoveredKeys: ["country:DE"],
            filtered: [], cachedAssetCount: 0)
        ImportEngine.applyPhotoMarks(empty, into: context, existing: [mark], profile: nil)
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlaceMark>()), 1)
        XCTAssertEqual(mark.daysSpent, 304)
    }

    func testFirstPhotoImportIntoOldManualVisitKeepsOnlyRealEvidenceForReset() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let first = date(2026, 1, 1), last = date(2026, 10, 31)
        let mark = stay(first, last)
        mark.status = .visited
        mark.presenceDays = presenceDays(from: first, to: last)
        context.insert(mark)
        let photoDay = date(2026, 5, 1)
        let photo = ResolvedLocale(kind: .country, gazetteerID: "DE", name: "Test",
            countryISO2: "DE", regionCode: nil, continentCode: "EU", lat: nil, lon: nil,
            firstDate: photoDay, lastDate: photoDay, photoCount: 1, days: [photoDay])
        _ = ImportEngine.merge([photo], into: context, existing: [mark], profile: nil, source: .photo)
        try context.save()
        XCTAssertEqual(mark.daysSpent, 304)
        XCTAssertEqual(mark.presenceDays, [photoDay])
        XCTAssertEqual(mark.startDate, first)
        XCTAssertEqual(mark.endDate, last)
    }

    func testExplicitCountryCountWinsOverDuplicatedChildPhotosEvenWhenZero() {
        let first = date(2026, 1, 1), last = date(2026, 1, 5)
        let country = stay(first, last)
        let child = stay(first, last, kind: .region)
        child.source = .photo
        child.presenceDays = [first, last]
        for count in [0, 72, 304] {
            country.dayCountOverride = count
            XCTAssertEqual(VisitDuration.country([country, child]).total, count)
            XCTAssertEqual(VisitDuration.travelDays([country, child]), count)
        }
        country.startDate = nil
        country.endDate = nil
        country.dayCountOverride = 0
        let city = PlaceMark(status: .lived, kind: .city, name: "Berlin", countryISO2: "DE")
        city.dayCountOverride = 4
        XCTAssertEqual(VisitDuration.country([country, child]).total, 0)
        XCTAssertEqual(VisitDuration.country([country, child, city]).total, 4)
    }

    func testDuplicateRepairDoesNotDiscardAConflictingCorrection() {
        let first = date(2026, 1, 1), last = date(2026, 10, 31)
        let originals = [stay(first, last), stay(first, last)]
        originals[0].usesVisitDates = true
        originals[1].usesVisitDates = false
        XCTAssertEqual(DuplicatePlaceRepair.candidateRowsRemovedCount(originals), 0)
        XCTAssertEqual(DuplicatePlaceRepair.preview(originals).skippedConflicts, 1)
        originals[1].usesVisitDates = true
        originals[0].dayCountOverride = 120
        originals[1].dayCountOverride = 304
        XCTAssertEqual(DuplicatePlaceRepair.preview(originals).skippedConflicts, 1)
    }

    func testClearingManualRepeatDoesNotRestoreAnOldGeneratedCount() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let first = date(2026, 1, 1), last = date(2026, 1, 5)
        let mark = stay(first, last)
        mark.presenceDays = presenceDays(from: first, to: last)
        context.insert(mark)
        try MarkController.updateExactDetails(mark, context: context, startDate: nil, endDate: nil,
                                              note: nil, dayCountOverride: nil)
        XCTAssertEqual(mark.daysSpent, 0)
        XCTAssertTrue(RecordVisitProjection.windows(for: mark).isEmpty)
    }
}
