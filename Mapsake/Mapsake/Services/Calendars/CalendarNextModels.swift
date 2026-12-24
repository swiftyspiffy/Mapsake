#if !os(tvOS) && !APPCLIP
import Foundation
import CryptoKit

enum CalendarNextError: LocalizedError, Equatable {
    case permission, connection, response, limit, changed, storage, cancelled, googleReviewPending
    var errorDescription: String? {
        switch self {
        case .permission: String(localized: "Calendar access is unavailable. Check permission in Settings.")
        case .googleReviewPending: String(localized: "New Google Calendar connections are paused pending Google's review. Existing connections and saved places are kept.")
        case .connection: String(localized: "Reconnect Google Calendar and try again.")
        case .response: String(localized: "Calendars could not be refreshed. Your saved places are unchanged.")
        case .limit: String(localized: "Too many calendar events. Select fewer calendars or a shorter period.")
        case .changed: String(localized: "Your calendars or settings changed. Preview again before adding places.")
        case .storage: String(localized: "Calendar changes could not be saved. Please try again.")
        case .cancelled: String(localized: "Sign-in was cancelled.")
        }
    }
}

enum CalendarNextSource: String, Codable, Sendable { case device, google }

nonisolated struct CalendarNextCalendar: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let account: String
    let source: CalendarNextSource
    var timeZone: String? = nil
}

/// Only the fields used for place detection. Never fetch descriptions, conference URLs or
/// other attendees' identities. Titles and locations are transient, not persisted or logged.
nonisolated struct CalendarNextEvent: Equatable, Sendable {
    let source: CalendarNextSource
    let calendarID: String
    let externalID: String
    let occurrence: String
    let title: String
    let location: String
    let start: Date
    let end: Date
    var latitude: Double? = nil
    var longitude: Double? = nil
    var allDay = false
    var cancelled = false
    var declined = false
    var recurring = false
    var virtual = false
    var tentative = false

    /// iCalendar UID + original recurring occurrence also identifies a Google event exposed
    /// through EventKit. The fallback is source-scoped; it never conflates unrelated events.
    var identity: String {
        CalendarNextIdentity.digest([externalID, occurrence])
    }
    var lastPresenceDate: Date { allDay ? max(start, end.addingTimeInterval(-1)) : end }
}

nonisolated enum CalendarNextIdentity {
    static func digest(_ parts: [String]) -> String {
        // Length-prefix components to avoid delimiter collisions in user/provider identifiers.
        let value = parts.map { "\($0.utf8.count):\($0)" }.joined()
        return SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func uuid(_ value: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(value.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x50
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

nonisolated struct CalendarNextOptions: Codable, Equatable, Sendable {
    var deviceCalendarIDs: Set<String> = []
    var googleCalendarIDs: Set<String> = []
    var months = 12
    var ignoreHome = true
    var includeRecurring = false
    var includeDepartures = false
    var automatic = false

    static let defaultsKey = "calendar.next.options.v1"
    static var current: Self {
        get {
            guard let data = UserDefaults.standard.data(forKey: defaultsKey),
                  let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
            return value
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: defaultsKey) }
        }
    }
    var hasCalendars: Bool { !deviceCalendarIDs.isEmpty || !googleCalendarIDs.isEmpty }
    func interval(now: Date) -> DateInterval {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .month, value: min(12, max(1, months)), to: start)!
        return DateInterval(start: start, end: end)
    }
}

nonisolated struct CalendarNextSuggestion: Identifiable, Equatable, Sendable {
    let event: CalendarNextEvent
    let slot: String
    let places: [GazetteerPlace]
    let certain: Bool
    var id: String { CalendarNextIdentity.digest([event.identity, slot]) }
    var startDate: Date { slot == "arrival" && !event.allDay ? event.end : event.start }
    var endDate: Date { event.lastPresenceDate }
}
#endif
