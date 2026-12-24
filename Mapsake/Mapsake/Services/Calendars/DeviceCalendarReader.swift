#if !os(tvOS) && !APPCLIP
import EventKit
import Foundation
import OSLog

/// This type deliberately exposes no EventKit save/remove API.
@MainActor
final class DeviceCalendarReader {
    static let shared = DeviceCalendarReader()
    private let store = EKEventStore()
    var authorized: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    func requestAccess() async throws {
        guard try await store.requestFullAccessToEvents() else { throw CalendarNextError.permission }
        Log.feature("calendarNext.devicePermission", "granted")
    }
    func calendars() throws -> [CalendarNextCalendar] {
        guard authorized else { throw CalendarNextError.permission }
        return store.calendars(for: .event).filter { $0.type != .birthday }.map {
            CalendarNextCalendar(id: $0.calendarIdentifier, title: $0.title,
                                 account: $0.source.title, source: .device)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    func events(calendarIDs: Set<String>, interval: DateInterval) throws -> [CalendarNextEvent] {
        guard !calendarIDs.isEmpty else { return [] }
        guard authorized else { throw CalendarNextError.permission }
        let selected = store.calendars(for: .event).filter { calendarIDs.contains($0.calendarIdentifier) && $0.type != .birthday }
        // A removed or unavailable calendar is an error, never evidence that its plans were cancelled.
        guard selected.count == calendarIDs.count else { throw CalendarNextError.response }
        var output: [CalendarNextEvent] = []
        // Bound each EventKit fetch and allow cancellation between month windows.
        var start = interval.start
        while start < interval.end {
            try Task.checkCancellation()
            let end = min(interval.end, Calendar.current.date(byAdding: .month, value: 1, to: start)!)
            let predicate = store.predicateForEvents(withStart: start, end: end, calendars: selected)
            for event in store.events(matching: predicate) {
                guard event.birthdayContactIdentifier == nil else { continue }
                let declined = event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } == true
                let tentative = event.status == .tentative || event.attendees?.contains {
                    $0.isCurrentUser && [.pending, .tentative, .unknown].contains($0.participantStatus)
                } == true
                let location = event.structuredLocation
                let coordinate = location?.geoLocation?.coordinate
                let external = event.calendarItemExternalIdentifier
                    ?? "device:\(event.calendar.calendarIdentifier):\(event.calendarItemIdentifier)"
                // occurrenceDate is stable for a moved recurring instance. Non-recurring events
                // use their external UID alone so rescheduling updates the original plan.
                let recurring = event.hasRecurrenceRules || event.isDetached
                let occurrence = recurring ? event.occurrenceDate.map { String(Int($0.timeIntervalSince1970)) } ?? "" : ""
                output.append(CalendarNextEvent(source: .device, calendarID: event.calendar.calendarIdentifier,
                    externalID: external, occurrence: occurrence, title: String((event.title ?? "").prefix(512)),
                    location: String((location?.title ?? event.location ?? "").prefix(512)),
                    start: event.startDate, end: event.endDate, latitude: coordinate?.latitude, longitude: coordinate?.longitude,
                    allDay: event.isAllDay, cancelled: event.status == .canceled, declined: declined,
                    recurring: recurring,
                    virtual: (event.location ?? "").lowercased().hasPrefix("https://"), tentative: tentative))
                guard output.count <= 10_000 else { throw CalendarNextError.limit }
            }
            start = end
        }
        Log.feature("calendarNext.deviceRead", "succeeded", count: output.count)
        return output
    }
}
#endif
