import XCTest
import SwiftData
@testable import Mapsake

@MainActor
final class TripPlanningTests: XCTestCase {
    private static var retained: [SavedTripStore] = []
    private func plan() -> TripPlan { var value = TripPlan(); value.title = "Portugal by bike"; return value }
    private func stop(_ name: String = "Sight") -> TripPlanStop { var value = TripPlanStop(); value.title = name; return value }
    private func records(_ container: ModelContainer) throws -> [SyncedConfigurationRecord] {
        try ModelContext(container).fetch(FetchDescriptor<SyncedConfigurationRecord>())
    }
    private func store() -> (SavedTripStore, URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("itinerary-\(UUID()).json")
        let value = SavedTripStore(fileURL: url); Self.retained.append(value); return (value, url)
    }
    func testPlanRoundTripRetainsEveryAuthoredFieldAndRouteReference() throws {
        var plan = plan(), day = TripPlanDay(), stop = stop("Belém")
        stop.notes = "Meet near the entrance"; stop.link = "https://example.org/tickets"
        stop.latitude = 38.6916; stop.longitude = -9.2160; stop.minuteOfDay = 645
        stop.cost = TripPlanCost(amount: Decimal(string: "12.50")!, currency: "EUR")
        day.title = "Lisbon"; day.stops = [stop]; day.notes = "Bring water"
        day.routeIDs = [String(repeating: "a", count: 64)]; plan.days = [day]
        plan.firstDay = TripPlanDate(year: 2026, month: 10, day: 1)
        XCTAssertTrue(plan.isValid)
        XCTAssertEqual(try JSONDecoder().decode(TripPlan.self, from: JSONEncoder().encode(plan)), plan)
    }
    func testCalendarDatesDoNotShiftAcrossTimeZonesOrDST() throws {
        for zone in ["Europe/Lisbon", "America/Los_Angeles", "Pacific/Kiritimati", "Pacific/Honolulu"] {
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            let day = TripPlanDate(year: 2026, month: 10, day: 25)
            XCTAssertEqual(TripPlanDate(try XCTUnwrap(day.date(calendar: calendar)), calendar: calendar), day)
            XCTAssertEqual(day.adding(days: 1), TripPlanDate(year: 2026, month: 10, day: 26))
        }
    }
    func testInvalidAndLeapDatesAreValidatedWithoutNormalization() {
        XCTAssertFalse(TripPlanDate(year: 2026, month: 2, day: 29).isValid)
        XCTAssertTrue(TripPlanDate(year: 2028, month: 2, day: 29).isValid)
        XCTAssertEqual(TripPlanDate(year: 2026, month: 12, day: 31).adding(days: 1), TripPlanDate(year: 2027, month: 1, day: 1))
        XCTAssertFalse(TripPlanDate(year: 10000, month: 1, day: 1).isValid)
    }
    func testMovingAndRemovingDaysPreserveStopsNotesAndRoutes() {
        var plan = plan(), first = TripPlanDay(), second = TripPlanDay()
        let a = stop("Museum"), b = stop("Hotel")
        first.stops = [a]; first.notes = "First note"; first.routeIDs = [String(repeating: "a", count: 64)]
        second.stops = [b]; second.notes = "Second note"; plan.days = [first, second]
        plan.moveStop(a.id, to: second.id)
        XCTAssertTrue(plan.days[0].stops.isEmpty); XCTAssertEqual(plan.days[1].stops, [b, a])
        plan.removeDay(first.id)
        XCTAssertEqual(plan.days.count, 1); XCTAssertEqual(plan.stops, [b, a])
        XCTAssertEqual(plan.days[0].routeIDs, first.routeIDs)
        XCTAssertTrue(plan.days[0].notes.contains("First note")); XCTAssertTrue(plan.days[0].notes.contains("Second note"))
        plan.removeDay(second.id); XCTAssertEqual(plan.days.count, 1)
    }
    func testUnknownMovesDoNotRemoveAnyContent() {
        var plan = plan(); plan.days[0].stops = [stop()]; let before = plan
        plan.moveStop(UUID(), to: plan.days[0].id); plan.moveStop(plan.stops[0].id, to: UUID()); plan.removeDay(UUID())
        XCTAssertEqual(plan, before)
    }
    func testDecimalCostsDoNotMixCurrenciesOrAccumulateBinaryRounding() {
        var plan = plan(), a = stop(), b = stop(), c = stop()
        a.cost = TripPlanCost(amount: Decimal(string: "0.1")!, currency: "EUR")
        b.cost = TripPlanCost(amount: Decimal(string: "0.2")!, currency: "EUR")
        c.cost = TripPlanCost(amount: 20, currency: "USD"); plan.days[0].stops = [a, b, c]
        XCTAssertEqual(plan.totals, [.init(amount: Decimal(string: "0.3")!, currency: "EUR"), .init(amount: 20, currency: "USD")])
    }
    func testLocalizedAmountsRejectPartialParsingAndGrouping() {
        XCTAssertEqual(TripPlanCost.parse("12,50", currency: "EUR", locale: Locale(identifier: "de_DE"))?.amount, Decimal(string: "12.5"))
        XCTAssertEqual(TripPlanCost.parse("12.50", currency: "USD", locale: Locale(identifier: "en_US"))?.amount, Decimal(string: "12.5"))
        for text in ["12abc", "-1", "NaN", "1,200", "1.2.3", ".", "", "1e6"] {
            XCTAssertNil(TripPlanCost.parse(text, currency: "USD", locale: Locale(identifier: "en_US")), text)
        }
        XCTAssertNil(TripPlanCost.parse("2", currency: "INVALID"))
        XCTAssertNil(TripPlanCost.parse("1.200", currency: "EUR", locale: Locale(identifier: "de_DE")))
    }
    func testLegacyHTTPLinkDoesNotHideThePlanOrOpenASite() {
        var plan = plan(), stop = stop()
        stop.link = "http://booking.test/trip"
        plan.days[0].stops = [stop]
        XCTAssertTrue(plan.isValid)
        XCTAssertNil(stop.safeURL)
        stop.link = "https://booking.test/trip"
        XCTAssertEqual(stop.safeURL?.host, "booking.test")
    }
    func testInvalidLinksAndCoordinatesCannotBeSaved() {
        var stop = stop()
        for link in ["javascript:alert(1)", "file:///tmp/private", "https://user:password@example.org", "not a URL"] {
            stop.link = link; XCTAssertFalse(stop.isValid)
        }
        stop.link = "https://example.org"; XCTAssertTrue(stop.isValid)
        stop.latitude = 91; stop.longitude = 0; XCTAssertFalse(stop.isValid)
        stop.latitude = .nan; XCTAssertFalse(stop.isValid)
        stop.latitude = 38; stop.longitude = nil; XCTAssertFalse(stop.isValid)
    }
    func testDuplicateStopAndDayIdentitiesAreRejected() {
        var plan = plan(); plan.days[0].stops = [stop()]; plan.days.append(plan.days[0])
        XCTAssertFalse(plan.isValid)
        plan.days[1].id = UUID(); XCTAssertFalse(plan.isValid)
        plan.days[1].stops[0].id = UUID(); XCTAssertTrue(plan.isValid)
        plan.version = 2; XCTAssertFalse(plan.isValid)
    }
    func testPlanSaveAndDeleteUsePrivateRecordsWithoutChangingPlacesOrRoutes() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let mark = PlaceMark(status: .visited, kind: .country, gazetteerID: "PT", name: "Portugal", note: "Keep")
        context.insert(mark); try context.save()
        let before = BackupService.MarkDTO(mark), plan = plan()
        try TripPlanStore.save(plan, container: container, expected: PersonalizationRevision(nil))
        let loaded = try records(container)
        XCTAssertEqual(TripPlanStore.plans(loaded), [plan]); XCTAssertEqual(BackupService.MarkDTO(mark), before)
        let revision = PersonalizationRevision(TravelPersonalization.winners(loaded)[TripPlanStore.key(plan.id)])
        try TripPlanStore.delete(plan.id, container: container, expected: revision)
        XCTAssertTrue(TripPlanStore.plans(try records(container)).isEmpty)
        XCTAssertEqual(try context.fetch(FetchDescriptor<PlaceMark>()).count, 1)
        XCTAssertEqual(mark.note, "Keep")
    }
    func testStaleEditorCannotOverwriteOrReviveADeletedPlan() throws {
        let container = MapsakeApp.makeInMemoryContainer(); var plan = plan()
        try TripPlanStore.save(plan, container: container, expected: PersonalizationRevision(nil))
        let revision = PersonalizationRevision(TravelPersonalization.winners(try records(container))[TripPlanStore.key(plan.id)])
        try TripPlanStore.delete(plan.id, container: container, expected: revision)
        plan.title = "Stale edit"
        XCTAssertThrowsError(try TripPlanStore.save(plan, container: container, expected: revision))
        XCTAssertTrue(TripPlanStore.plans(try records(container)).isEmpty)
    }
    func testRecordingRepeatVisitCommitsPlanAndNextCompletionWithoutChangingOldDates() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let place = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT")), date = Date.now
        let original = PlaceMark(status: .visited, kind: .country, gazetteerID: "PT", name: "Portugal",
            startDate: date.addingTimeInterval(-365 * 86400), endDate: date.addingTimeInterval(-364 * 86400))
        let next = PlaceMark(status: .next, kind: .country, gazetteerID: "PT", name: "Portugal",
            createdAt: date.addingTimeInterval(-86400))
        context.insert(original); context.insert(next); try context.save()
        let nextID = next.id
        let before = BackupService.MarkDTO(original)
        var plan = plan(), stop = stop(); stop.place = place; plan.days[0].stops = [stop]
        try TripPlanStore.save(plan, container: container, expected: PersonalizationRevision(nil))
        let revision = PersonalizationRevision(TravelPersonalization.winners(try records(container))[TripPlanStore.key(plan.id)])
        plan.days[0].stops[0].completedAt = date
        let controller = MarkController(); controller.configure(context: context, profile: nil)
        try controller.ensureMarkedAtomically(all: [place], .visited, dateRange: .init(start: date, end: date),
            completionDate: date, tripPlanUpdate: TripPlanVisitUpdate(plan: plan, expected: revision))
        XCTAssertEqual(BackupService.MarkDTO(original), before)
        XCTAssertFalse(controller.marks.contains { $0.id == nextID })
        XCTAssertEqual(TripPlanStore.plans(try records(container)).first?.stops.first?.completedAt, date)
        // A long itinerary must retain one current payload rather than another full
        // database record every time a stop is completed or its completion is corrected.
        let savedRows = try records(container).filter { $0.key == TripPlanStore.key(plan.id) }
        XCTAssertEqual(savedRows.count, 1); XCTAssertEqual(savedRows.first?.id, revision.id)
        let latest = PersonalizationRevision(TravelPersonalization.winners(savedRows)[TripPlanStore.key(plan.id)])
        let correctedDate = Date.now
        plan.days[0].stops[0].completedAt = correctedDate
        try controller.ensureMarkedAtomically(all: [place], .visited,
            tripPlanUpdate: TripPlanVisitUpdate(plan: plan, expected: latest))
        XCTAssertEqual(try records(container).filter { $0.key == TripPlanStore.key(plan.id) }.count, 1)
        XCTAssertEqual(TripPlanStore.plans(try records(container)).first?.stops.first?.completedAt, correctedDate)
        XCTAssertEqual(BackupService.MarkDTO(original), before)
    }
    func testStalePlanRefusesVisitBeforeAnyMarkOrNextChange() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let place = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        let next = PlaceMark(status: .next, kind: .country, gazetteerID: "PT", name: "Portugal")
        context.insert(next); try context.save()
        var plan = plan(), stop = stop(); stop.place = place; plan.days[0].stops = [stop]
        try TripPlanStore.save(plan, container: container, expected: PersonalizationRevision(nil))
        let revision = PersonalizationRevision(TravelPersonalization.winners(try records(container))[TripPlanStore.key(plan.id)])
        try TripPlanStore.delete(plan.id, container: container, expected: revision)
        plan.days[0].stops[0].completedAt = .now
        let controller = MarkController(); controller.configure(context: context, profile: nil)
        let before = controller.marks.map(BackupService.MarkDTO.init)
        XCTAssertThrowsError(try controller.ensureMarkedAtomically(all: [place], .visited,
            tripPlanUpdate: TripPlanVisitUpdate(plan: plan, expected: revision)))
        XCTAssertEqual(controller.marks.map(BackupService.MarkDTO.init), before)
        XCTAssertTrue(TripPlanStore.plans(try records(container)).isEmpty)
    }
    func testMalformedAndFutureRecordsRemainUnchangedAndHiddenFromEditors() throws {
        var future = plan(); future.version = 2
        let bytes = try JSONEncoder().encode(future)
        let record = SyncedConfigurationRecord(key: TripPlanStore.key(future.id), payload: bytes)
        XCTAssertTrue(TripPlanStore.plans([record]).isEmpty); XCTAssertEqual(record.payload, bytes)
        record.payload = Data("not JSON".utf8)
        XCTAssertTrue(TripPlanStore.plans([record]).isEmpty)
    }
    func testPrivateBackupContainsPlanButOrdinaryExportDoesNot() throws {
        let plan = plan(), container = MapsakeApp.makeInMemoryContainer()
        try TripPlanStore.save(plan, container: container, expected: PersonalizationRevision(nil))
        let personal = try records(container).map(BackupService.PersonalRecordDTO.init)
        let file = try XCTUnwrap(BackupService.decodeJSON(BackupService.exportJSON(marks: [], profileName: "QA", profile: nil, settings: nil, personalRecords: personal)))
        XCTAssertEqual(file.personalRecords?.first?.key, TripPlanStore.key(plan.id))
        XCTAssertNil(BackupService.decodeJSON(BackupService.exportJSON(marks: [], profileName: "QA", profile: nil, settings: nil))?.personalRecords)
    }
    func testCompletedHistoryHandoffIsIdempotentAndRetainsLaterUserEdits() throws {
        let (store, url) = store(); defer { try? FileManager.default.removeItem(at: url) }
        let id = UUID(), first = UUID(), second = UUID(), start = Date(timeIntervalSince1970: 1_700_000_000)
        let original = try store.recordItineraryVisits(id: id, stopIDs: [first], title: "Original", notes: "Note", startDate: start, endDate: start)
        let updated = try store.recordItineraryVisits(id: id, stopIDs: [first, second], title: "Do not overwrite", notes: "Do not overwrite", startDate: start, endDate: start.addingTimeInterval(86400))
        XCTAssertEqual(updated.id, id); XCTAssertEqual(updated.stopIDs, [first, second]); XCTAssertEqual(updated.title, "Original")
        XCTAssertEqual(updated.notes, original.notes); XCTAssertEqual(store.trips.count, 1)
        let repeated = try store.recordItineraryVisits(id: id, stopIDs: [first, second], title: "Ignored", notes: "", startDate: start, endDate: updated.endDate!)
        XCTAssertEqual(repeated, updated)
        let reopened = SavedTripStore(fileURL: url); Self.retained.append(reopened)
        // The established trip serializer stores ISO-8601 dates at whole-second precision.
        // Compare its complete durable representation, including every user-authored field.
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(try encoder.encode(reopened.trips), try encoder.encode([updated]))
    }
    func testHistoryWriteFailureDoesNotPublishAPartialHandoff() throws {
        let (store, url) = store(); defer { try? FileManager.default.removeItem(at: url) }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        XCTAssertThrowsError(try store.recordItineraryVisits(id: UUID(), stopIDs: [UUID()], title: "Keep draft",
            notes: "", startDate: .now, endDate: .now))
        XCTAssertTrue(store.trips.isEmpty)
    }
    func testPrivateBackupRestoreRetainsPlanAndPreservesNewerLocalWriting() throws {
        let original = plan(), source = MapsakeApp.makeInMemoryContainer()
        try TripPlanStore.save(original, container: source, expected: PersonalizationRevision(nil))
        let file = try XCTUnwrap(BackupService.decodeJSON(BackupService.exportJSON(marks: [], profileName: "QA", profile: nil,
            settings: nil, personalRecords: try records(source).map(BackupService.PersonalRecordDTO.init))))
        let restored = MapsakeApp.makeInMemoryContainer(), context = ModelContext(restored)
        try BackupService.apply(file, appState: BenchWorld.appState, profile: nil, context: context)
        XCTAssertEqual(TripPlanStore.plans(try records(restored)), [original])
        let revision = PersonalizationRevision(TravelPersonalization.winners(try records(restored))[TripPlanStore.key(original.id)])
        var changed = original; changed.notes = "Newer writing"
        try TripPlanStore.save(changed, container: restored, expected: revision)
        try BackupService.apply(file, appState: BenchWorld.appState, profile: nil, context: context)
        XCTAssertEqual(TripPlanStore.plans(try records(restored)), [changed])
    }
    func testPhotoEvidenceCompletesOnlyTheCurrentPlannedVisit() throws {
        var plan = plan(), stop = stop()
        let place = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        stop.place = place; stop.title = place.name; plan.days[0].stops = [stop]; plan.firstDay = TripPlanDate(year: 2026, month: 10, day: 4)
        let date = try XCTUnwrap(plan.firstDay?.date()), now = date.addingTimeInterval(86400)
        let old = PlaceMark(status: .visited, kind: .country, gazetteerID: "PT", name: "Portugal", startDate: date.addingTimeInterval(-365 * 86400), updatedAt: now)
        XCTAssertNil(TripPlanVisitProjection.completionDate(for: stop, plan: plan, marks: [old], now: now))
        old.presenceDays = [date]
        XCTAssertEqual(TripPlanVisitProjection.completionDate(for: stop, plan: plan, marks: [old], now: now), date)
        old.status = .next; XCTAssertNil(TripPlanVisitProjection.completionDate(for: stop, plan: plan, marks: [old], now: now))
    }
    func testUndatedPlanRecognizesTodaysBucketedPhotosButNotEarlierDays() throws {
        let today = Calendar.current.startOfDay(for: .now)
        let place = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        var plan = plan(), stop = stop("Portugal")
        stop.place = place; stop.followsPlaceVisit = true
        plan.createdAt = today.addingTimeInterval(8 * 3600); plan.days[0].stops = [stop]
        let mark = PlaceMark(status: .visited, kind: .country, gazetteerID: "PT", name: "Portugal")
        mark.presenceDays = [today.addingTimeInterval(-86400)]
        let now = today.addingTimeInterval(18 * 3600)
        XCTAssertNil(TripPlanVisitProjection.completionDate(for: stop, plan: plan, marks: [mark], now: now))
        mark.presenceDays.append(today)
        XCTAssertEqual(TripPlanVisitProjection.completionDate(for: stop, plan: plan, marks: [mark], now: now), today)
    }
    func testCountryEvidenceDoesNotCompleteAnUnvisitedCustomWaypoint() throws {
        var plan = plan(), stop = stop("Riverside meeting")
        stop.place = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT")); stop.latitude = 38.7; stop.longitude = -9.1
        plan.createdAt = .now.addingTimeInterval(-86400); plan.days[0].stops = [stop]
        let mark = PlaceMark(status: .visited, kind: .country, gazetteerID: "PT", name: "Portugal", startDate: .now)
        XCTAssertNil(TripPlanVisitProjection.completionDate(for: stop, plan: plan, marks: [mark]))
    }
    func testWholePlaceCompletionSurvivesAChangedDisplayLanguage() throws {
        var plan = plan(), stop = stop("Saved translated destination name")
        stop.place = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT")); stop.followsPlaceVisit = true
        plan.createdAt = .now.addingTimeInterval(-86400); plan.days[0].stops = [stop]
        let mark = PlaceMark(status: .visited, kind: .country, gazetteerID: "PT", name: "Portugal", startDate: .now)
        XCTAssertNotNil(TripPlanVisitProjection.completionDate(for: stop, plan: plan, marks: [mark]))
    }
    func testFutureVisitsAndUnlocatedStopsDoNotAutoComplete() {
        var plan = plan(), stop = stop(); plan.firstDay = TripPlanDate(year: 2100, month: 1, day: 1)
        stop.completedAt = Date.now.addingTimeInterval(86400)
        XCTAssertNil(TripPlanVisitProjection.completionDate(for: stop, plan: plan, marks: []))
    }
    func testPlanProjectionAndCostPerformance() throws {
        let plans = (0..<100).map { i -> TripPlan in
            var value = plan(); value.title = "Trip \(i)"; value.days[0].stops = (0..<10).map { j in
                var item = stop("Stop \(j)"); item.cost = .init(amount: Decimal(j), currency: "EUR"); return item
            }; return value
        }
        let rows = try plans.map { SyncedConfigurationRecord(key: TripPlanStore.key($0.id), payload: try JSONEncoder().encode($0)) }
        try Bench.measure("trips.planProjection@small", op: "trips.planProjection", tier: .small, iterations: 5) {
            XCTAssertEqual(TripPlanStore.plans(rows).count, 100)
        }
        var large = plan(); large.days[0].stops = (0..<1000).map { _ in var value = stop(); value.cost = .init(amount: 1, currency: "EUR"); return value }
        try Bench.measure("trips.planCosts@small", op: "trips.planCosts", tier: .small, iterations: 5) {
            XCTAssertEqual(large.totals.first?.amount, 1000)
        }
    }
    func testCompanionProjectionBoundsBytesAndExcludesPrivateWritingAndLinks() throws {
        let plans = (0..<12).map { _ -> TripPlan in
            var value = plan(); value.title = String(repeating: "旅", count: 200); value.notes = "Private notes"
            value.days = (0..<14).map { _ in
                var day = TripPlanDay(); day.title = String(repeating: "旅", count: 200)
                day.stops = (0..<12).map { _ in
                    var item = stop(String(repeating: "旅", count: 200)); item.notes = "Private notes"; item.link = "https://private.example/booking"; return item
                }; return day
            }; return value
        }
        let result = TripPlanStore.companionSummaries(plans), data = try JSONEncoder().encode(result)
        XCTAssertFalse(result.isEmpty); XCTAssertLessThanOrEqual(result.count, 8); XCTAssertLessThanOrEqual(data.count, 32_000)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("Private notes"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("private.example"))
    }
    func testCompanionDatesRetainCalendarComponentsInsteadOfDeviceTimeZoneInstants() throws {
        var value = plan(); value.firstDay = TripPlanDate(year: 2026, month: 10, day: 4)
        let day = try XCTUnwrap(value.companionSummary.days.first)
        XCTAssertEqual(day.year, 2026); XCTAssertEqual(day.month, 10); XCTAssertEqual(day.day, 4)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(day)) as? [String: Any])
        XCTAssertNil(fields["date"])
    }
    func testVisitProjectionPerformanceUsesOnePassAcrossTheLibrary() throws {
        let date = Date.now
        var plan = plan(); plan.createdAt = date.addingTimeInterval(-1)
        let marks = (0..<1000).map { PlaceMark(status: .visited, kind: .city, gazetteerID: String($0), name: "City \($0)", startDate: date) }
        plan.days[0].stops = (0..<100).map { i in
            var value = stop("City \(i)")
            value.place = GazetteerPlace(rawID: String(i), kind: .city, name: value.title, subtitle: "", countryISO2: nil,
                regionCode: nil, continentCode: nil, latitude: nil, longitude: nil)
            return value
        }
        try Bench.measure("trips.planVisits@small", op: "trips.planVisits", tier: .small, iterations: 5) {
            XCTAssertEqual(TripPlanVisitProjection.completions(for: plan, marks: marks).count, 100)
        }
    }

    // MARK: Plan lifecycle: destinations in Next while ahead, completed visits in Trips after the last day

    private func datedPlan(_ place: GazetteerPlace, startingDaysAgo: Int, days: Int = 2) throws -> TripPlan {
        var value = plan(), item = stop(place.name)
        item.place = place; item.followsPlaceVisit = true
        value.days = (0..<days).map { _ in TripPlanDay() }
        value.days[0].stops = [item]
        value.firstDay = TripPlanDate(try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -startingDaysAgo, to: .now)))
        return value
    }
    func testPlanEndsOnlyAfterItsLastCalendarDay() {
        var value = plan()
        XCTAssertFalse(value.hasEnded(today: TripPlanDate(year: 2030, month: 1, day: 1)), "Undated plans never end")
        value.firstDay = TripPlanDate(year: 2026, month: 12, day: 30); value.days = [TripPlanDay(), TripPlanDay(), TripPlanDay()]
        XCTAssertEqual(value.lastDay, TripPlanDate(year: 2027, month: 1, day: 1))
        XCTAssertFalse(value.hasEnded(today: TripPlanDate(year: 2027, month: 1, day: 1)))
        XCTAssertTrue(value.hasEnded(today: TripPlanDate(year: 2027, month: 1, day: 2)))
        XCTAssertLessThan(TripPlanDate(year: 2026, month: 12, day: 31), TripPlanDate(year: 2027, month: 1, day: 1))
    }
    func testLegacyPlansDecodeWithoutTheNextPreference() throws {
        var value = plan(); value.showsInNext = true
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
        XCTAssertEqual(fields["showsInNext"] as? Bool, true)
        fields["showsInNext"] = nil
        let legacy = try JSONDecoder().decode(TripPlan.self, from: JSONSerialization.data(withJSONObject: fields))
        XCTAssertNil(legacy.showsInNext); XCTAssertTrue(legacy.isValid)
        XCTAssertNil(try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as? [String: Any])["showsInNext"])
    }
    func testNextSkipsPlacesAlreadyReachedOnThisTrip() throws {
        let portugal = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        let spain = try XCTUnwrap(GazetteerService.shared.country(iso2: "ES"))
        var value = try datedPlan(portugal, startingDaysAgo: 1)
        var second = stop(spain.name); second.place = spain; value.days[1].stops = [second]
        let start = try XCTUnwrap(value.firstDay?.date())
        let earlierSpain = PlaceMark(status: .visited, kind: .country, gazetteerID: "ES", name: "Spain",
            startDate: start.addingTimeInterval(-400 * 86400))
        let thisTrip = PlaceMark(status: .visited, kind: .country, gazetteerID: "PT", name: "Portugal")
        thisTrip.presenceDays = [start]
        // An earlier holiday is not this trip: Spain is still ahead, Portugal was reached yesterday.
        XCTAssertEqual(TripPlanLifecycle.pendingNextPlaces(for: value, marks: [earlierSpain, thisTrip]).map(\.rawID), ["ES"])
        value.days[1].stops[0].completedAt = .now
        XCTAssertTrue(TripPlanLifecycle.pendingNextPlaces(for: value, marks: [earlierSpain, thisTrip]).isEmpty)
        let future = try datedPlan(portugal, startingDaysAgo: -30)
        XCTAssertEqual(TripPlanLifecycle.pendingNextPlaces(for: future, marks: [thisTrip]).map(\.rawID), ["PT"])
    }
    private func revision(_ plan: TripPlan, _ container: ModelContainer) throws -> PersonalizationRevision {
        PersonalizationRevision(TravelPersonalization.winners(try records(container))[TripPlanStore.key(plan.id)])
    }
    @discardableResult
    private func savePlan(_ plan: TripPlan, _ marks: MarkController, _ container: ModelContainer) throws -> TripPlanLifecycle.SaveOutcome? {
        try TripPlanLifecycle.save(plan, expected: revision(plan, container), marks: marks, container: container)
    }
    func testSavingAPlanAddsItsDestinationsToNextWithoutChangingVisits() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let portugal = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        let old = PlaceMark(status: .visited, kind: .country, gazetteerID: "PT", name: "Portugal",
            startDate: Date.now.addingTimeInterval(-800 * 86400), endDate: Date.now.addingTimeInterval(-799 * 86400))
        context.insert(old); try context.save()
        let before = BackupService.MarkDTO(old)
        let controller = MarkController(); controller.configure(context: context, profile: nil)
        var value = try datedPlan(portugal, startingDaysAgo: -20, days: 3); value.showsInNext = true
        XCTAssertEqual(try savePlan(value, controller, container), .added(1))
        let next = try XCTUnwrap(controller.marks.first { $0.status == .next && $0.gazetteerID == "PT" })
        XCTAssertEqual(next.startDate, value.firstDay?.date()); XCTAssertEqual(next.endDate, value.lastDay?.date())
        XCTAssertEqual(BackupService.MarkDTO(old), before)
        let count = controller.marks.count
        try savePlan(value, controller, container)
        XCTAssertEqual(controller.marks.count, count, "Saving again must not duplicate Next places")
        value.archived = true
        XCTAssertEqual(try savePlan(value, controller, container), nil)
    }
    func testSavingReportsWhatReachedNext() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let controller = MarkController(); controller.configure(context: context, profile: nil)
        let portugal = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        var value = try datedPlan(portugal, startingDaysAgo: -20, days: 3); value.showsInNext = true
        XCTAssertEqual(try savePlan(value, controller, container), .added(1))
        XCTAssertTrue(controller.marks.contains { $0.status == .next && $0.gazetteerID == "PT" })
        XCTAssertEqual(try savePlan(value, controller, container), .unchanged,
                       "A destination already in Next is not reported as added again")
        var typed = plan(); typed.showsInNext = true; typed.days[0].stops = [stop("Harbour walk")]
        XCTAssertEqual(try savePlan(typed, controller, container), .nothingLinked)
        XCTAssertNil(try savePlan(plan(), controller, container), "A plan without stops has nothing to report")
        value.archived = true
        XCTAssertNil(try savePlan(value, controller, container))
    }
    func testPostponingPlanMovesItsNextDatesAndTravelHistoryYearAcrossReloads() throws {
        let container = MapsakeApp.makeInMemoryContainer()
        let controller = MarkController(); controller.configure(context: ModelContext(container), profile: nil)
        let place = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        var value = try datedPlan(place, startingDaysAgo: -20, days: 3); value.showsInNext = true
        try savePlan(value, controller, container)
        let original = try XCTUnwrap(controller.mark(for: place, status: .next))
        let stale = try revision(value, container)
        let id = original.id, initialYear = TripPlanDate(try XCTUnwrap(original.startDate)).year
        value = try XCTUnwrap(TripPlanStore.plans(records(container)).first)
        value.firstDay = TripPlanDate(year: initialYear + 1, month: 6, day: 1)
        try savePlan(value, controller, container)
        XCTAssertThrowsError(try TripPlanLifecycle.save(value, expected: stale, marks: controller, container: container))
        let reopened = MarkController(); reopened.configure(context: ModelContext(container), profile: nil)
        let moved = try XCTUnwrap(reopened.mark(for: place, status: .next))
        XCTAssertEqual(moved.id, id)
        XCTAssertEqual(moved.startDate, value.firstDay?.date())
        XCTAssertEqual(moved.endDate, value.lastDay?.date())
        let trips = Trip.assemble(marks: reopened.marks, savedTrips: [])
        XCTAssertEqual(trips.map(\.year), [Calendar.current.component(.year, from: try XCTUnwrap(value.firstDay?.date()))])
        value.days.append(TripPlanDay())
        try savePlan(value, reopened, container)
        XCTAssertEqual(moved.endDate, value.lastDay?.date())
        XCTAssertEqual(reopened.marks.filter { $0.id == id }.count, 1)
    }
    func testRescheduleProtectsEditedClearedAndPreexistingMatchingDates() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let pt = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        let es = try XCTUnwrap(GazetteerService.shared.country(iso2: "ES"))
        let fr = try XCTUnwrap(GazetteerService.shared.country(iso2: "FR"))
        var value = try datedPlan(pt, startingDaysAgo: -20); value.showsInNext = true
        for place in [es, fr] {
            var item = stop(place.name); item.place = place; value.days[0].stops.append(item)
        }
        let manual = PlaceMark(status: .next, kind: .country, gazetteerID: "FR", name: "France",
            startDate: value.firstDay?.date(), endDate: value.lastDay?.date())
        manual.usesVisitDates = true
        context.insert(manual); try context.save()
        let controller = MarkController(); controller.configure(context: context, profile: nil)
        try savePlan(value, controller, container)
        let edited = try XCTUnwrap(controller.mark(for: pt, status: .next))
        let cleared = try XCTUnwrap(controller.mark(for: es, status: .next))
        try controller.updateDetails(markID: edited.id, startDate: value.lastDay?.date(),
            endDate: value.lastDay?.date(), note: "Keep", dayCountOverride: nil)
        try controller.updateDetails(markID: cleared.id, startDate: nil, endDate: nil, note: nil, dayCountOverride: nil)
        let before = [manual, edited, cleared].map(BackupService.MarkDTO.init)
        value.firstDay = value.firstDay?.adding(days: 365)
        try savePlan(value, controller, container)
        XCTAssertEqual([manual, edited, cleared].map(BackupService.MarkDTO.init), before)
    }
    func testOnlyOwningPlanCanRescheduleAndUndoRestoresBothDates() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let controller = MarkController(); controller.configure(context: context, profile: nil)
        let place = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        var value = try datedPlan(place, startingDaysAgo: -14); value.showsInNext = true
        let originalStart = value.firstDay
        try savePlan(value, controller, container)
        let mark = try XCTUnwrap(controller.mark(for: place, status: .next))
        var other = value; other.id = UUID()
        try savePlan(other, controller, container)
        other.firstDay = other.firstDay?.adding(days: 30)
        try savePlan(other, controller, container)
        XCTAssertEqual(mark.startDate, originalStart?.date())
        value.firstDay = value.firstDay?.adding(days: 365)
        try savePlan(value, controller, container)
        XCTAssertEqual(mark.startDate, value.firstDay?.date())
        let history = TravelChangeHistoryStore.shared
        let entry = try XCTUnwrap(history.recentEntry)
        try history.undo(entry, marks: controller.marks, context: context)
        let fresh = ModelContext(container)
        XCTAssertEqual(try fresh.fetch(FetchDescriptor<PlaceMark>()).first { $0.id == mark.id }?.startDate, originalStart?.date())
        XCTAssertEqual(try TripPlanStore.plans(records(container)).first { $0.id == value.id }?.firstDay, originalStart)
    }
    func testRescheduleLeavesCompletedAndOptedOutDestinationsAlone() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let controller = MarkController(); controller.configure(context: context, profile: nil)
        let place = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        var value = try datedPlan(place, startingDaysAgo: -14); value.showsInNext = true
        try savePlan(value, controller, container)
        let mark = try XCTUnwrap(controller.mark(for: place, status: .next)), before = BackupService.MarkDTO(mark)
        value.firstDay = value.firstDay?.adding(days: 365); value.showsInNext = false
        try savePlan(value, controller, container)
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
        value.showsInNext = true; value.days[0].stops[0].completedAt = .now
        try savePlan(value, controller, container)
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
    }
    func testLegacyPlanMovesOnlyOriginalUneditedNextDates() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let place = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        var value = try datedPlan(place, startingDaysAgo: -20); value.showsInNext = true
        let other = try XCTUnwrap(GazetteerService.shared.country(iso2: "ES"))
        var item = stop(other.name); item.place = other; value.days[0].stops.append(item)
        let manual = PlaceMark(status: .next, kind: .country, gazetteerID: "ES", name: "Spain",
            startDate: value.firstDay?.date(), endDate: value.lastDay?.date(), createdAt: .distantPast)
        manual.usesVisitDates = true
        context.insert(manual); try context.save()
        let before = BackupService.MarkDTO(manual)
        try TripPlanStore.save(value, container: container, expected: PersonalizationRevision(nil))
        let controller = MarkController(); controller.configure(context: context, profile: nil)
        // Reproduce the pre-1.23.2 two-step save without an ownership field.
        try controller.ensureMarkedAtomically(all: value.places, .next,
            dateRange: TripPlanLifecycle.nextDateRange(for: value), completionDate: nil)
        let mark = try XCTUnwrap(controller.mark(for: place, status: .next))
        value.firstDay = value.firstDay?.adding(days: 365)
        // The old editor moved the plan but left the original dates on Next.
        try TripPlanStore.save(value, container: container, expected: revision(value, container))
        XCTAssertNotEqual(mark.startDate, value.firstDay?.date())
        try savePlan(value, controller, container)
        XCTAssertEqual(mark.startDate, value.firstDay?.date())
        XCTAssertEqual(mark.endDate, value.lastDay?.date())
        XCTAssertEqual(BackupService.MarkDTO(manual), before)
    }
    func testMovingPlanDoesNotRecreateACompletedDestination() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let place = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        var value = try datedPlan(place, startingDaysAgo: 1, days: 4); value.showsInNext = true
        let visit = PlaceMark(status: .visited, kind: .country, gazetteerID: "PT", name: "Portugal",
                              startDate: value.firstDay?.date(), endDate: value.firstDay?.date())
        context.insert(visit); try context.save()
        let before = BackupService.MarkDTO(visit)
        let controller = MarkController(); controller.configure(context: context, profile: nil)
        try savePlan(value, controller, container)
        value.firstDay = value.firstDay?.adding(days: 365)
        try savePlan(value, controller, container)
        XCTAssertNil(controller.mark(for: place, status: .next))
        XCTAssertEqual(BackupService.MarkDTO(visit), before)
    }
    func testUndoRescheduleDoesNotOverwriteALaterManualEdit() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let controller = MarkController(); controller.configure(context: context, profile: nil)
        let place = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        var value = try datedPlan(place, startingDaysAgo: -14); value.showsInNext = true
        try savePlan(value, controller, container)
        value.firstDay = value.firstDay?.adding(days: 365)
        try savePlan(value, controller, container)
        let entry = try XCTUnwrap(TravelChangeHistoryStore.shared.recentEntry)
        let mark = try XCTUnwrap(controller.mark(for: place, status: .next))
        try controller.updateDetails(markID: mark.id, startDate: nil, endDate: nil, note: "Keep", dayCountOverride: nil)
        XCTAssertThrowsError(try TravelChangeHistoryStore.shared.undo(entry, marks: controller.marks, context: context))
        XCTAssertNil(mark.startDate)
        XCTAssertEqual(try TripPlanStore.plans(records(container)).first?.firstDay, value.firstDay)
    }
    func testNewerCalendarRowDoesNotDisplaceThePlannersOwnDestination() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let controller = MarkController(); controller.configure(context: context, profile: nil)
        let place = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        var value = try datedPlan(place, startingDaysAgo: -14); value.showsInNext = true
        try savePlan(value, controller, container)
        let original = try XCTUnwrap(controller.mark(for: place, status: .next))
        let calendar = PlaceMark(status: .next, kind: .country, gazetteerID: "PT", name: "Portugal",
            startDate: value.firstDay?.date(), endDate: value.lastDay?.date(), source: .calendar)
        context.insert(calendar); try context.save()
        let before = BackupService.MarkDTO(calendar)
        value.firstDay = value.firstDay?.adding(days: 365)
        try savePlan(value, controller, container)
        XCTAssertEqual(original.startDate, value.firstDay?.date())
        XCTAssertEqual(BackupService.MarkDTO(calendar), before)
    }
    func testInterveningEditInAnotherContext() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let controller = MarkController(); controller.configure(context: context, profile: nil)
        let place = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        var value = try datedPlan(place, startingDaysAgo: -14); value.showsInNext = true
        try savePlan(value, controller, container)
        let stale = try revision(value, container)
        var external = try XCTUnwrap(TripPlanStore.plans(records(container)).first)
        external.notes = "Intervening note"
        try TripPlanStore.save(external, container: container, expected: stale)
        value.firstDay = value.firstDay?.adding(days: 365)
        XCTAssertThrowsError(try TripPlanLifecycle.save(value, expected: stale, marks: controller, container: container))
        XCTAssertEqual(try TripPlanStore.plans(records(container)).first?.notes, "Intervening note")
    }
    func testManualEditInAnotherContext() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let controller = MarkController(); controller.configure(context: context, profile: nil)
        let place = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        var value = try datedPlan(place, startingDaysAgo: -14); value.showsInNext = true
        try savePlan(value, controller, container)
        let anotherContext = ModelContext(container)
        let manual = try XCTUnwrap(anotherContext.fetch(FetchDescriptor<PlaceMark>()).first { $0.gazetteerID == "PT" })
        let customDate = try XCTUnwrap(value.firstDay?.adding(days: 60)?.date())
        try MarkController.updateExactDetails(manual, context: anotherContext, startDate: customDate, endDate: customDate, note: "Custom", dayCountOverride: nil)
        value.firstDay = value.firstDay?.adding(days: 365)
        try savePlan(value, controller, container)
        let newContext = ModelContext(container)
        XCTAssertEqual(try newContext.fetch(FetchDescriptor<PlaceMark>()).first { $0.id == manual.id }?.startDate, customDate)
    }
    func testEndedPlanSavesCompletedVisitsToTripsOnceAndArchives() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let (trips, url) = store(); defer { try? FileManager.default.removeItem(at: url) }
        let portugal = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        let value = try datedPlan(portugal, startingDaysAgo: 10)
        let visitDay = try XCTUnwrap(value.firstDay?.date())
        let visit = PlaceMark(status: .visited, kind: .country, gazetteerID: "PT", name: "Portugal", startDate: visitDay, endDate: visitDay)
        visit.presenceDays = [visitDay]
        context.insert(visit); try context.save()
        let controller = MarkController(); controller.configure(context: context, profile: nil)
        try TripPlanStore.save(value, container: container, expected: PersonalizationRevision(nil))
        XCTAssertEqual(TripPlanLifecycle.finishEndedPlans(try records(container), marks: controller, trips: trips, container: container), 1)
        let saved = try XCTUnwrap(trips.trips.first { $0.id == value.id })
        XCTAssertEqual(saved.title, value.title); XCTAssertEqual(saved.stopIDs, [visit.id])
        XCTAssertEqual(TripPlanStore.plans(try records(container)).first?.archived, true)
        XCTAssertEqual(TripPlanLifecycle.finishEndedPlans(try records(container), marks: controller, trips: trips, container: container), 0)
        XCTAssertEqual(trips.trips.count, 1)
    }
    func testEndedPlanWithoutAVisitAndCurrentPlansStayActive() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let (trips, url) = store(); defer { try? FileManager.default.removeItem(at: url) }
        let portugal = try XCTUnwrap(GazetteerService.shared.country(iso2: "PT"))
        let ended = try datedPlan(portugal, startingDaysAgo: 10), ongoing = try datedPlan(portugal, startingDaysAgo: 1)
        var undated = plan(); undated.days[0].stops = ended.days[0].stops
        for value in [ended, ongoing, undated] {
            try TripPlanStore.save(value, container: container, expected: PersonalizationRevision(nil))
        }
        // A visit during the ongoing trip completes its stop, but its last day is today.
        let visit = PlaceMark(status: .visited, kind: .country, gazetteerID: "PT", name: "Portugal")
        visit.presenceDays = [try XCTUnwrap(ongoing.firstDay?.date())]
        context.insert(visit); try context.save()
        let controller = MarkController(); controller.configure(context: context, profile: nil)
        XCTAssertEqual(TripPlanLifecycle.finishEndedPlans(try records(container), marks: controller, trips: trips, container: container), 0)
        XCTAssertTrue(trips.trips.isEmpty)
        XCTAssertFalse(TripPlanStore.plans(try records(container)).contains(where: \.archived))
    }
    func testEndedPlanHandoffPerformance() throws {
        let container = MapsakeApp.makeInMemoryContainer(), context = ModelContext(container)
        let (trips, url) = store(); defer { try? FileManager.default.removeItem(at: url) }
        let date = Date.now
        for i in 0..<1000 {
            context.insert(PlaceMark(status: .visited, kind: .city, gazetteerID: String(i), name: "City \(i)", startDate: date))
        }
        try context.save()
        let controller = MarkController(); controller.configure(context: context, profile: nil)
        // Ninety upcoming plans and ten ended plans without a completed stop: the steady state the
        // observer re-checks on every reload, which must stay fast and never write.
        let rows = try (0..<100).map { i -> SyncedConfigurationRecord in
            var value = plan(); value.title = "Trip \(i)"
            value.firstDay = TripPlanDate(try XCTUnwrap(Calendar.current.date(byAdding: .day, value: i < 10 ? -30 : 30, to: date)))
            value.days[0].stops = (0..<10).map { j in
                var item = stop("City \(i * 10 + j)")
                item.place = GazetteerPlace(rawID: String(i * 10 + j), kind: .city, name: item.title, subtitle: "", countryISO2: nil,
                    regionCode: nil, continentCode: nil, latitude: nil, longitude: nil)
                return item
            }
            return SyncedConfigurationRecord(key: TripPlanStore.key(value.id), payload: try JSONEncoder().encode(value))
        }
        try Bench.measure("trips.planLifecycle@small", op: "trips.planLifecycle", tier: .small, iterations: 5) {
            XCTAssertEqual(TripPlanLifecycle.finishEndedPlans(rows, marks: controller, trips: trips, container: container), 0)
        }
        XCTAssertTrue(trips.trips.isEmpty)
    }

    // MARK: 1.19.4: a map waypoint suggests the destination its photos would be filed under

    private func photoCity(_ latitude: Double, _ longitude: Double) -> ResolvedLocale? {
        let point = InferredPlace(name: "", subtitle: "", kind: .city, countryISO2: nil, lat: latitude, lon: longitude,
            geoKey: ImportModel.geoKey(latitude, longitude), photoCount: 0, firstDate: nil, lastDate: nil)
        return ImportEngine.resolve([point], respectExclusions: false).first { $0.kind == .city }
    }
    func testWaypointLinksToTheSameCityAsPhotosAcrossBordersAndDistricts() throws {
        // The user placed stops on the map; each should offer the city a photo taken there joins.
        let cases: [(name: String, latitude: Double, longitude: Double, country: String)] = [
            ("Lisbon hotel", 38.7108, -9.1366, "PT"),
            ("Vienna district", 48.1986, 16.3947, "AT"),
            ("Kehl, across the Rhine", 48.5721, 7.8154, "DE"),
            ("Strasbourg", 48.5818, 7.7509, "FR"),
            ("Saint Peter's Square", 41.9022, 12.4539, "VA"),
            // Nearest town is Beach, North Dakota (21 km); the point is in Montana.
            ("Montana side of a state line", 46.7500, -104.1200, "US"),
        ]
        for sample in cases {
            let place = try XCTUnwrap(TripPlanStopLinking.suggestedPlace(latitude: sample.latitude,
                longitude: sample.longitude), sample.name)
            let expected = try XCTUnwrap(photoCity(sample.latitude, sample.longitude), sample.name)
            XCTAssertEqual(place.kind, .city, sample.name)
            XCTAssertEqual(place.rawID, expected.gazetteerID, sample.name)
            XCTAssertEqual(place.countryISO2?.uppercased(), sample.country, sample.name)
            XCTAssertEqual(place.regionCode, expected.regionCode, sample.name)
            XCTAssertFalse(place.localizedSubtitle.isEmpty, sample.name)
        }
        XCTAssertEqual(TripPlanStopLinking.suggestedPlace(latitude: 48.1986, longitude: 16.3947)?.name, "Vienna",
            "A district waypoint joins its metropolis, as photos do")
        XCTAssertEqual(TripPlanStopLinking.suggestedPlace(latitude: 46.75, longitude: -104.12)?.regionCode, "US.MT",
            "A waypoint never links a town across a state line")
        let remote = try XCTUnwrap(TripPlanStopLinking.suggestedPlace(latitude: 48.99, longitude: -104.06))
        XCTAssertEqual(remote.kind, .region, "A waypoint far from every town links its state, not a distant town")
        XCTAssertEqual(remote.regionCode, "US.MT")
    }
    func testRemoteWaypointsSuggestTheirAreaAndOpenWaterSuggestsNothing() throws {
        let icecap = try XCTUnwrap(TripPlanStopLinking.suggestedPlace(latitude: 72.5, longitude: -40))
        XCTAssertNotEqual(icecap.kind, .city, "No town is near the Greenland ice sheet")
        XCTAssertEqual(icecap.countryISO2?.uppercased(), "GL")
        XCTAssertNil(TripPlanStopLinking.suggestedPlace(latitude: 0, longitude: -30), "Mid-Atlantic")
        XCTAssertNil(TripPlanStopLinking.suggestedPlace(latitude: .nan, longitude: 10))
        XCTAssertNil(TripPlanStopLinking.suggestedPlace(latitude: 95, longitude: 10))
    }
    func testLinkedWaypointStopReachesNext() throws {
        let place = try XCTUnwrap(TripPlanStopLinking.suggestedPlace(latitude: 38.7108, longitude: -9.1366))
        var value = plan(), item = stop("Hotel on the river")
        item.latitude = 38.7108; item.longitude = -9.1366
        value.days = [TripPlanDay(stops: [item])]
        XCTAssertTrue(value.places.isEmpty, "A waypoint alone is not linked")
        value.days[0].stops[0].place = place
        XCTAssertEqual(value.places.map(\.id), [place.id])
        XCTAssertTrue(value.isValid)
    }
    func testWaypointSuggestionScenario() throws {
        let points: [(Double, Double)] = (0..<20).map { index in
            [(38.7108, -9.1366), (48.1986, 16.3947), (48.5721, 7.8154), (41.9022, 12.4539), (35.6812, 139.7671)][index % 5]
        }.enumerated().map { index, point in (point.0 + Double(index) * 0.001, point.1 + Double(index) * 0.001) }
        try Bench.measure("trips.waypointPlace@small", op: "trips.waypointPlace", tier: .small, iterations: 5) {
            XCTAssertEqual(points.compactMap { TripPlanStopLinking.suggestedPlace(latitude: $0.0, longitude: $0.1) }.count, 20)
        }
    }
}
