import Foundation
import SwiftData
import XCTest
@testable import Mapsake

@MainActor
final class CalendarNextTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_900_000_000)
    private func event(_ id: String = "event-one", location: String = "Toronto, Canada", offset: Double = 86_400) -> CalendarNextEvent {
        CalendarNextEvent(source: .device, calendarID: "private-calendar", externalID: id, occurrence: "",
            title: "Private appointment", location: location, start: now.addingTimeInterval(offset),
            end: now.addingTimeInterval(offset + 3600))
    }
    private func resolve(_ events: [CalendarNextEvent], options: CalendarNextOptions = .init()) -> [CalendarNextSuggestion] {
        CalendarNextEngine.suggestions(events: events, options: options, now: now)
    }
    private func world(_ existing: [PlaceMark] = []) throws -> (ModelContainer, UUID) {
        let container = BenchFixtures.makeInMemoryContainer()
        let profile = Profile(displayName: "Calendar fixture")
        container.mainContext.insert(profile)
        for mark in existing { container.mainContext.insert(mark); mark.profile = profile }
        try container.mainContext.save()
        BenchWorld.retain(container)
        return (container, profile.id)
    }
    private func marks(_ container: ModelContainer) throws -> [BackupService.MarkDTO] {
        try ModelContext(container).fetch(FetchDescriptor<PlaceMark>()).map(BackupService.MarkDTO.init)
            .sorted { $0.id.uuidString < $1.id.uuidString }
    }
    private func suggestion(_ event: CalendarNextEvent? = nil) throws -> CalendarNextSuggestion {
        try XCTUnwrap(resolve([event ?? self.event()]).first)
    }
    func testConnectionsAndAutomaticWritesDefaultOff() {
        let options = CalendarNextOptions()
        XCTAssertFalse(options.hasCalendars); XCTAssertFalse(options.automatic)
        XCTAssertTrue(options.ignoreHome); XCTAssertFalse(options.includeRecurring); XCTAssertFalse(options.includeDepartures)
    }
    func testGoogleAndUnverifiedDeviceCalendarWritesAreWithheldFromRemoteAI() throws {
        for source in [CalendarNextSource.google, .device] {
            let original = event()
            let value = CalendarNextEvent(source: source, calendarID: original.calendarID,
                externalID: original.externalID, occurrence: original.occurrence, title: original.title,
                location: original.location, start: original.start, end: original.end)
            let suggestion = try suggestion(value)
            let place = try XCTUnwrap(suggestion.places.first)
            let (container, profileID) = try world()
            _ = try CalendarNextStore.apply([(suggestion, place)], container: container, profileID: profileID)
            let context = ModelContext(container)
            let index = try RemoteAIProvenance.load(context: context)
            let rows = try context.fetch(FetchDescriptor<PlaceMark>())
            XCTAssertFalse(rows.isEmpty)
            for row in rows {
                XCTAssertFalse(index.allows(row))
                XCTAssertEqual(index.origin(of: BackupService.MarkDTO(row)), source == .google ? .google : .unknown)
            }
        }
    }
    func testPreviewWithoutSelectedCalendarsDoesNotRequestAccessOrWrite() async throws {
        let (container, profile) = try world()
        let before = try marks(container)
        let preview = try await CalendarNextCoordinator.shared.preview(options: .init(), container: container, profileID: profile)
        XCTAssertTrue(preview.suggestions.isEmpty)
        XCTAssertEqual(try marks(container), before)
        XCTAssertTrue(try ModelContext(container).fetch(FetchDescriptor<SyncedConfigurationRecord>()).isEmpty)
    }
    func testCancelledDeclinedVirtualRecurringAndPastAreExcluded() {
        var cancelled = event("cancelled"); cancelled.cancelled = true
        var declined = event("declined"); declined.declined = true
        var virtual = event("virtual"); virtual.virtual = true
        var recurring = event("recurring"); recurring.recurring = true
        XCTAssertTrue(resolve([cancelled, declined, virtual, recurring, event("past", offset: -86_400)]).isEmpty)
        var options = CalendarNextOptions(); options.includeRecurring = true
        XCTAssertEqual(resolve([recurring], options: options).count, 1)
    }
    func testExplicitAirportRouteAddsArrivalAndOptionallyDeparture() throws {
        var flight = event(location: ""); flight = CalendarNextEvent(source: flight.source, calendarID: flight.calendarID,
            externalID: flight.externalID, occurrence: "", title: "Flight SFO → LHR", location: "", start: flight.start, end: flight.end)
        XCTAssertEqual(resolve([flight]).flatMap(\.places).map(\.rawID), ["LHR"])
        XCTAssertEqual(resolve([flight]).first?.startDate, flight.end)
        var options = CalendarNextOptions(); options.includeDepartures = true
        XCTAssertEqual(Set(resolve([flight], options: options).flatMap(\.places).map(\.rawID)), ["SFO", "LHR"])
        let ordinary = CalendarNextEvent(source: .device, calendarID: "cal", externalID: "ordinary", occurrence: "",
            title: "CAN we meet in Paris?", location: "", start: flight.start, end: flight.end)
        let hints = resolve([ordinary])
        XCTAssertTrue(hints.flatMap(\.places).contains { $0.kind == .city && $0.name == "Paris" })
        XCTAssertFalse(hints.flatMap(\.places).contains { $0.kind == .airport && $0.rawID == "CAN" })
        XCTAssertTrue(hints.allSatisfy { !$0.certain })
    }
    func testReportedCalendarRoutesAndArrowVariantsResolveArrival() throws {
        for (title, destination) in [("✈ LAS→BOI · AS 1483", "BOI"), ("✈ SEA➝ORD · AA 2379", "ORD"),
                                      ("SEA➡️ORD", "ORD"), ("Flight sea -> ord", "ORD"), ("NRT⟶SYD", "SYD"),
                                      ("LHR➜CDG", "CDG"), ("SFO–LHR", "LHR")] {
            let value = CalendarNextEvent(source: .google, calendarID: "cal", externalID: title,
                occurrence: "", title: title, location: "", start: now.addingTimeInterval(3600),
                end: now.addingTimeInterval(7200))
            let result = try XCTUnwrap(resolve([value]).first, title)
            XCTAssertEqual(result.places.map(\.rawID), [destination], title)
            XCTAssertTrue(result.certain, title)
            XCTAssertEqual(result.slot, "arrival")
        }
    }
    func testMixedCaseRoutesRequireReviewWithoutFlightContext() throws {
        for (title, destination) in [("Move appointment Mon → Fri", "FRI"), ("Mon -> Fri", "FRI"),
                                     ("Thu ➝ Sun", "SUN"), ("can → may", "MAY"),
                                     ("sea -> ord", "ORD"), ("Sea➡️Ord", "ORD")] {
            let value = CalendarNextEvent(source: .google, calendarID: "cal", externalID: title,
                occurrence: "", title: title, location: "", start: now.addingTimeInterval(3600),
                end: now.addingTimeInterval(7200))
            let result = try XCTUnwrap(resolve([value]).first, title)
            XCTAssertEqual(result.places.map(\.rawID), [destination], title)
            XCTAssertFalse(result.certain, title)
            var options = CalendarNextOptions(); options.includeDepartures = true
            XCTAssertTrue(resolve([value], options: options).allSatisfy { !$0.certain }, title)
        }
        for title in ["Flight sea -> ord", "✈ sea → ord", "Flying sea ➝ ord"] {
            let value = CalendarNextEvent(source: .google, calendarID: "cal", externalID: title,
                occurrence: "", title: title, location: "", start: now.addingTimeInterval(3600),
                end: now.addingTimeInterval(7200))
            XCTAssertTrue(try XCTUnwrap(resolve([value]).first, title).certain, title)
        }
    }
    func testFlightTitlesSuggestNamedDestinationsWithoutAutomaticSelection() throws {
        for title in ["Flight to Chicago (AA 2379)", "Flight to Newark (AA 1437)", "Trip to Cape Town", "Visit New York"] {
            let value = CalendarNextEvent(source: .google, calendarID: "cal", externalID: title,
                occurrence: "", title: title, location: "", start: now.addingTimeInterval(3600),
                end: now.addingTimeInterval(7200))
            let result = try XCTUnwrap(resolve([value]).first, title)
            XCTAssertFalse(result.certain, title)
            XCTAssertTrue(result.places.contains { $0.kind == .city }, title)
            XCTAssertTrue(result.places.contains { title.contains($0.name) || title.contains($0.name.replacingOccurrences(of: " City", with: "")) }, title)
        }
    }
    func testTitleCodesNeedTravelContextAndInvalidRoutesNeverBecomeCertain() {
        for title in ["CAN we meet?", "Discuss ORD and CAN budgets", "XSFO→LHR", "SFO→ZZZ", "AA 2379", "✈ AS 1483", "may-can"] {
            let value = CalendarNextEvent(source: .google, calendarID: "cal", externalID: title,
                occurrence: "", title: title, location: "", start: now.addingTimeInterval(3600),
                end: now.addingTimeInterval(7200))
            let result = resolve([value])
            XCTAssertFalse(result.contains { $0.certain }, title)
            XCTAssertFalse(result.flatMap(\.places).contains { $0.kind == .airport }, title)
        }
        let value = CalendarNextEvent(source: .google, calendarID: "cal", externalID: "airport",
            occurrence: "", title: "Flight to EWR", location: "", start: now.addingTimeInterval(3600),
            end: now.addingTimeInterval(7200))
        XCTAssertTrue(resolve([value]).flatMap(\.places).contains { $0.rawID == "EWR" && $0.kind == .airport })
        let city = CalendarNextEvent(source: .google, calendarID: "cal", externalID: "fly-city",
            occurrence: "", title: "Fly to Chicago", location: "", start: value.start, end: value.end)
        XCTAssertFalse(resolve([city]).flatMap(\.places).contains { $0.kind == .airport && $0.rawID == "FLY" })
    }
    func testModelPlaceTermsAreGroundedBoundedAndCanonical() {
        let value = CalendarNextEvent(source: .google, calendarID: "cal", externalID: "grounding",
            occurrence: "", title: "Flight to Chicago (AA 2379)", location: "Private address",
            start: now.addingTimeInterval(3600), end: now.addingTimeInterval(7200))
        let places = CalendarEventPlaceSuggestions.groundedPlaces(terms: ["Chicago", "Tokyo", "US", "", "Chicago"], event: value)
        XCTAssertFalse(places.isEmpty)
        XCTAssertTrue(places.allSatisfy { $0.name == "Chicago" })
        XCTAssertEqual(Set(places.map(\.id)).count, places.count)
        XCTAssertTrue(CalendarEventPlaceSuggestions.groundedPlaces(terms: ["Tokyo", String(repeating: "A", count: 1000)], event: value).isEmpty)
        XCTAssertTrue(CalendarEventPlaceSuggestions.places(for: event(location: "")).isEmpty)
    }
    func testWorldwideCountryContextResolvesCitiesWithoutNetwork() throws {
        for location in ["Tokyo, Japan", "Berlin, Germany", "Sydney, Australia", "Cape Town, South Africa", "Toronto, Canada", "Lima, Peru"] {
            let result = try XCTUnwrap(resolve([event(location, location: location)]).first, location)
            XCTAssertTrue(result.places.contains { $0.kind == .city }, location)
            XCTAssertEqual(Set(result.places.compactMap(\.countryISO2)).count, 1, location)
            if result.certain { XCTAssertEqual(result.places.count, 1, location) }
        }
    }
    func testUnknownAddressAndAmbiguousCityStayInReview() throws {
        let unknown = try XCTUnwrap(resolve([event(location: "Unresolvable venue 9472")]).first)
        XCTAssertFalse(unknown.certain); XCTAssertTrue(unknown.places.isEmpty)
        let ambiguous = try XCTUnwrap(resolve([event(location: "Cambridge")]).first)
        XCTAssertFalse(ambiguous.certain); XCTAssertGreaterThan(ambiguous.places.count, 1)
        let broadFallback = try XCTUnwrap(resolve([event(location: "Unresolvable venue 9472, Canada")]).first)
        XCTAssertFalse(broadFallback.certain, "Recognizing only the country of an unknown address must not automatically create a travel plan")
    }
    func testInvalidCoordinatesAndOnlineLocationCannotCreateAirport() {
        var value = event(location: "https://meet.example.test/room")
        value.latitude = .nan; value.longitude = 200
        XCTAssertTrue(resolve([value]).isEmpty)
    }
    func testTentativeInvitationRequiresReviewEvenForAnExactDestination() throws {
        var value = event(); value.tentative = true
        let result = try XCTUnwrap(resolve([value]).first)
        XCTAssertFalse(result.certain)
        XCTAssertFalse(result.places.isEmpty)
    }
    func testHomeFilterDoesNotTreatLocalAppointmentsAsTravel() throws {
        let value = try suggestion()
        let place = try XCTUnwrap(value.places.first)
        let home = [(try XCTUnwrap(place.latitude), try XCTUnwrap(place.longitude))]
        XCTAssertTrue(CalendarNextEngine.suggestions(events: [value.event], options: .init(), home: home, now: now).isEmpty)
        var options = CalendarNextOptions(); options.ignoreHome = false
        XCTAssertFalse(CalendarNextEngine.suggestions(events: [value.event], options: options, home: home, now: now).isEmpty)
    }
    func testSameEventAcrossConnectionsIsDeduplicatedButOccurrencesRemainSeparate() {
        let one = event()
        let google = CalendarNextEvent(source: .google, calendarID: "another-calendar", externalID: one.externalID,
            occurrence: one.occurrence, title: one.title, location: one.location, start: one.start, end: one.end)
        XCTAssertEqual(resolve([one, google]).count, 1)
        let another = CalendarNextEvent(source: .google, calendarID: "another-calendar", externalID: one.externalID,
            occurrence: "later-occurrence", title: one.title, location: one.location, start: one.start, end: one.end)
        XCTAssertEqual(resolve([one, another]).count, 2)
    }
    func testPreviewNeverWritesAndRepeatedApplicationIsIdempotent() throws {
        let (container, profile) = try world()
        let before = try marks(container)
        let value = try suggestion(); let place = try XCTUnwrap(value.places.first)
        XCTAssertEqual(try marks(container), before)
        XCTAssertGreaterThan(try CalendarNextStore.apply([(value, place)], container: container, profileID: profile), 0)
        let after = try marks(container)
        XCTAssertEqual(try CalendarNextStore.apply([(value, place)], container: container, profileID: profile), 0)
        XCTAssertEqual(try marks(container), after)
        XCTAssertTrue(after.allSatisfy { $0.status == TravelStatus.next.rawValue && $0.note == nil && $0.presenceDays == nil })
    }
    func testExistingManualNextAndPastHistoryAreExactlyPreserved() throws {
        let value = try suggestion(); let place = try XCTUnwrap(value.places.first)
        let planned = PlaceMark(status: .next, kind: .city, gazetteerID: place.rawID, name: place.name, note: "My own wishlist")
        let visited = PlaceMark(status: .visited, kind: .city, gazetteerID: place.rawID, name: place.name, note: "Old visit")
        let lived = PlaceMark(status: .lived, kind: .city, gazetteerID: place.rawID, name: place.name, note: "My former home")
        let (container, profile) = try world([planned, visited, lived])
        let before = try marks(container)
        _ = try CalendarNextStore.apply([(value, place)], container: container, profileID: profile)
        let after = try marks(container)
        for original in before { XCTAssertEqual(after.first { $0.id == original.id }, original) }
        XCTAssertEqual(after.filter { $0.kind == PlaceKind.city.rawValue && $0.status == TravelStatus.next.rawValue }.count, 1)
    }
    func testTwoFutureVisitsHaveIndependentRecords() throws {
        let (container, profile) = try world()
        let first = try suggestion(), second = try suggestion(event("second", offset: 86_400 * 10))
        _ = try CalendarNextStore.apply([(first, first.places[0]), (second, second.places[0])], container: container, profileID: profile)
        XCTAssertEqual(try marks(container).filter { $0.kind == PlaceKind.city.rawValue }.count, 2)
    }
    func testRescheduleUpdatesOwnedDatesButNotIdentity() throws {
        let (container, profile) = try world()
        let first = try suggestion()
        _ = try CalendarNextStore.apply([(first, first.places[0])], container: container, profileID: profile)
        let before = try marks(container)
        let moved = try suggestion(event(offset: 86_400 * 4))
        XCTAssertEqual(first.id, moved.id)
        _ = try CalendarNextStore.apply([(moved, moved.places[0])], container: container, profileID: profile)
        let after = try marks(container)
        XCTAssertEqual(Set(after.map(\.id)), Set(before.map(\.id)))
        XCTAssertTrue(after.allSatisfy { $0.startDate == moved.event.start })
    }
    func testUserEditedCalendarRecordDetachesFromAutomaticUpdates() throws {
        let (container, profile) = try world()
        let first = try suggestion()
        _ = try CalendarNextStore.apply([(first, first.places[0])], container: container, profileID: profile)
        let context = ModelContext(container)
        let rows = try context.fetch(FetchDescriptor<PlaceMark>())
        let city = try XCTUnwrap(rows.first { $0.kind == .city }); city.note = "Keep my edit"; try context.save()
        let before = try marks(container), moved = try suggestion(event(offset: 86_400 * 4))
        _ = try CalendarNextStore.apply([(moved, moved.places[0])], container: container, profileID: profile)
        XCTAssertEqual(try marks(container), before)
        XCTAssertEqual(try CalendarNextStore.receipts(context: context, profileID: profile)[first.id]?.outcome, .detached)
    }
    func testDeletedOrCompletedPlanIsNotRecreated() throws {
        let (container, profile) = try world()
        let first = try suggestion()
        _ = try CalendarNextStore.apply([(first, first.places[0])], container: container, profileID: profile)
        let context = ModelContext(container)
        let city = try XCTUnwrap(context.fetch(FetchDescriptor<PlaceMark>()).first { $0.kind == .city })
        context.delete(city); try context.save()
        let before = try marks(container)
        _ = try CalendarNextStore.apply([(first, first.places[0])], container: container, profileID: profile)
        XCTAssertEqual(try marks(container), before)
    }
    func testDismissalIsDurableAndContainsNoPrivateEventText() throws {
        let (container, profile) = try world()
        let first = try suggestion()
        _ = try CalendarNextStore.apply([], dismissing: [first.id], container: container, profileID: profile)
        _ = try CalendarNextStore.apply([(first, first.places[0])], container: container, profileID: profile)
        XCTAssertTrue(try marks(container).isEmpty)
        let records = try ModelContext(container).fetch(FetchDescriptor<SyncedConfigurationRecord>())
        let data = try XCTUnwrap(records.first?.payload)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains(first.event.title)); XCTAssertFalse(text.contains(first.event.location))
        XCTAssertFalse(text.contains(first.event.calendarID)); XCTAssertFalse(text.contains(first.event.externalID))
    }
    func testExclusionsPreventCalendarImportsAndNeverClearTheBlacklist() throws {
        let old = RecordSettings.blacklist
        defer { RecordSettings.blacklist = old }
        let (container, profile) = try world()
        let first = try suggestion(), place = try XCTUnwrap(first.places.first)
        RecordSettings.addToBlacklist(place.kind, id: place.rawID, name: place.name)
        let blacklist = RecordSettings.blacklist
        _ = try CalendarNextStore.apply([(first, place)], container: container, profileID: profile)
        XCTAssertTrue(try marks(container).isEmpty)
        XCTAssertEqual(RecordSettings.blacklist, blacklist)
    }
    func testMissingProfileFailsClosedWithoutChangingExistingData() throws {
        let original = PlaceMark(status: .visited, kind: .country, gazetteerID: "CA", name: "Canada", note: "Original")
        let (container, _) = try world([original])
        let before = try marks(container), first = try suggestion()
        XCTAssertThrowsError(try CalendarNextStore.apply([(first, first.places[0])], container: container, profileID: UUID()))
        XCTAssertEqual(try marks(container), before)
    }
    func testOnlyCalendarSourceIsRecordedAndTimedEndsArePreserved() throws {
        let (container, profile) = try world()
        let first = try suggestion()
        XCTAssertEqual(first.event.lastPresenceDate, first.event.end)
        _ = try CalendarNextStore.apply([(first, first.places[0])], container: container, profileID: profile)
        XCTAssertTrue(try marks(container).allSatisfy { $0.source == EntrySource.calendar.rawValue })
    }
    func testGoogleAllDayEndIsExclusiveAndUsesCalendarTimeZone() throws {
        let start = GoogleCalendarReader.EventPage.Stamp(date: "2030-03-10")
        let end = GoogleCalendarReader.EventPage.Stamp(date: "2030-03-12")
        let a = try XCTUnwrap(start.value(fallbackZone: "America/New_York"))
        let b = try XCTUnwrap(end.value(fallbackZone: "America/New_York"))
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "America/New_York")!
        XCTAssertEqual(calendar.component(.day, from: b.addingTimeInterval(-1)), 11)
        XCTAssertEqual(calendar.component(.hour, from: a), 0)
        XCTAssertNil(GoogleCalendarReader.EventPage.Stamp(date: "bad-date").value(fallbackZone: "UTC"))
        XCTAssertNil(GoogleCalendarReader.EventPage.Stamp(date: "2030-02-30").value(fallbackZone: "UTC"))
        XCTAssertNil(start.value(fallbackZone: "invalid-zone"))
    }
    func testGoogleOAuthRejectsWrongStateHostDuplicateCodeAndWriteScopes() throws {
        let callback = GoogleDriveConfig.redirectURI + "?state=expected&code=code"
        XCTAssertEqual(try GoogleCalendarConfig.code(from: XCTUnwrap(URL(string: callback)), state: "expected"), "code")
        XCTAssertThrowsError(try GoogleCalendarConfig.code(from: XCTUnwrap(URL(string: callback)), state: "other"))
        XCTAssertThrowsError(try GoogleCalendarConfig.code(from: XCTUnwrap(URL(string: callback + "&code=second")), state: "expected"))
        XCTAssertThrowsError(try GoogleCalendarConfig.code(from: XCTUnwrap(URL(string: GoogleDriveConfig.redirectScheme + "://wrong-host/oauth2redirect?state=expected&code=code")), state: "expected"))
        XCTAssertFalse(GoogleCalendarConfig.accepts([]))
        XCTAssertTrue(GoogleCalendarConfig.accepts(GoogleCalendarConfig.scopes))
        XCTAssertFalse(GoogleCalendarConfig.accepts(GoogleCalendarConfig.scopes.union(["https://www.googleapis.com/auth/calendar.events"])))
    }
    func testChangedPreviewFailsWithoutAnyTravelOrReceiptWrites() async throws {
        let (container, profile) = try world()
        let candidate = try suggestion()
        let old = CalendarNextCoordinator.Preview(options: .init(), suggestions: [candidate], profileID: profile)
        do {
            _ = try await CalendarNextCoordinator.shared.approve(old, choices: [candidate.id: candidate.places[0]], container: container)
            XCTFail("A stale preview must not commit")
        } catch { XCTAssertEqual(error as? CalendarNextError, .changed) }
        XCTAssertTrue(try marks(container).isEmpty)
        XCTAssertTrue(try ModelContext(container).fetch(FetchDescriptor<SyncedConfigurationRecord>()).isEmpty)
    }
    func testCalendarResolvePerformance() throws {
        let events = (0..<1000).map { event("event-\($0)", location: "Tokyo, Japan") }
        try Bench.measure("calendarNext.resolve@small", op: "calendarNext.resolve", tier: .small, iterations: 5) {
            XCTAssertEqual(resolve(events).count, events.count)
        }
    }
    func testCalendarTitleSuggestionsPerformance() throws {
        let events = (0..<100).map { index in
            CalendarNextEvent(source: .google, calendarID: "cal", externalID: "title-\(index)", occurrence: "",
                title: "Flight to Chicago (AA \(2000 + index))", location: "",
                start: now.addingTimeInterval(3600), end: now.addingTimeInterval(7200))
        }
        try Bench.measure("calendarNext.titleSuggestions@small", op: "calendarNext.resolve", tier: .small, iterations: 5) {
            let values = resolve(events)
            XCTAssertEqual(values.count, events.count)
            XCTAssertTrue(values.allSatisfy { !$0.certain && !$0.places.isEmpty })
        }
    }
    func testCalendarApplyPerformance() throws {
        let worlds = try (0..<6).map { _ in try world() }
        let suggestions = try (0..<100).map { try suggestion(event("new-\($0)", offset: Double($0 + 1) * 86_400)) }
        var iteration = 0
        try Bench.measure("calendarNext.apply@small", op: "calendarNext.apply", tier: .small, iterations: 5, warmup: 1) {
            let (container, profile) = worlds[iteration]; iteration += 1
            XCTAssertGreaterThan(try CalendarNextStore.apply(suggestions.map { ($0, $0.places[0]) },
                container: container, profileID: profile), 0)
        }
    }
}
