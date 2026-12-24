#if !os(tvOS) && !APPCLIP
import Foundation
import OSLog

/// All Calendar API requests are GETs with explicitly bounded field projections and pagination.
@MainActor
struct GoogleCalendarReader {
    private struct CalendarPage: Decodable {
        struct Item: Decodable {
            let id: String; let summary: String?; let timeZone: String?; let accessRole: String?
        }
        let items: [Item]?
        let nextPageToken: String?
    }
    struct EventPage: Decodable {
        struct Stamp: Decodable {
            var date: String? = nil
            var dateTime: String? = nil
            var timeZone: String? = nil
            func value(fallbackZone: String?) -> Date? {
                if let dateTime {
                    let formatter = ISO8601DateFormatter()
                    if let value = formatter.date(from: dateTime) { return value }
                    formatter.formatOptions.insert(.withFractionalSeconds)
                    return formatter.date(from: dateTime)
                }
                guard let date else { return nil }
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.calendar = Calendar(identifier: .gregorian)
                guard let zone = TimeZone(identifier: timeZone ?? fallbackZone ?? "UTC") else { return nil }
                formatter.timeZone = zone
                formatter.dateFormat = "yyyy-MM-dd"; formatter.isLenient = false
                guard let value = formatter.date(from: date), formatter.string(from: value) == date else { return nil }
                return value
            }
        }
        struct Item: Decodable {
            struct Attendee: Decodable {
                let isCurrentUser: Bool?; let responseStatus: String?
                enum CodingKeys: String, CodingKey { case isCurrentUser = "self", responseStatus }
            }
            let id: String
            let iCalUID: String?
            let summary: String?
            let location: String?
            let status: String?
            let eventType: String?
            let start: Stamp?
            let end: Stamp?
            let originalStartTime: Stamp?
            let recurringEventId: String?
            let attendees: [Attendee]?
        }
        let items: [Item]?
        let nextPageToken: String?
        let timeZone: String?
    }

    func calendars() async throws -> [CalendarNextCalendar] {
        var output: [CalendarNextCalendar] = [], page: String?
        var seen = Set<String>()
        repeat {
            try Task.checkCancellation()
            var query = [URLQueryItem(name: "maxResults", value: "250"),
                .init(name: "fields", value: "items(id,summary,timeZone,accessRole),nextPageToken")]
            if let page { query.append(.init(name: "pageToken", value: page)) }
            let value: CalendarPage = try await get(path: ["users", "me", "calendarList"], query: query)
            for item in value.items ?? [] where ["reader", "writer", "owner", "writerWithoutPrivateAccess"].contains(item.accessRole ?? "") {
                guard !item.id.contains("#holiday@"), !item.id.contains("#contacts@") else { continue }
                output.append(CalendarNextCalendar(id: item.id, title: item.summary ?? item.id,
                    account: "Google", source: .google, timeZone: item.timeZone))
            }
            guard output.count <= 1000 else { throw CalendarNextError.limit }
            page = value.nextPageToken
            if let page, !seen.insert(page).inserted { throw CalendarNextError.response }
            guard seen.count <= 20 else { throw CalendarNextError.limit }
        } while page != nil
        return output.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func events(calendars: [CalendarNextCalendar], interval: DateInterval) async throws -> [CalendarNextEvent] {
        guard calendars.count <= 50 else { throw CalendarNextError.limit }
        var output: [CalendarNextEvent] = []
        let formatter = ISO8601DateFormatter()
        for calendar in calendars {
            var page: String?, seen = Set<String>()
            repeat {
                try Task.checkCancellation()
                var query: [URLQueryItem] = [
                    .init(name: "timeMin", value: formatter.string(from: interval.start)),
                    .init(name: "timeMax", value: formatter.string(from: interval.end)),
                    .init(name: "singleEvents", value: "true"), .init(name: "showDeleted", value: "false"),
                    .init(name: "maxResults", value: "250"), .init(name: "maxAttendees", value: "1"),
                    .init(name: "eventTypes", value: "default"), .init(name: "eventTypes", value: "fromGmail"),
                    .init(name: "fields", value: "nextPageToken,timeZone,items(id,iCalUID,summary,location,status,eventType,start,end,originalStartTime,recurringEventId,attendees(self,responseStatus))")
                ]
                if let page { query.append(.init(name: "pageToken", value: page)) }
                let value: EventPage = try await get(path: ["calendars", calendar.id, "events"], query: query)
                for item in value.items ?? [] {
                    let zone = value.timeZone ?? calendar.timeZone
                    guard let start = item.start?.value(fallbackZone: zone),
                          let end = item.end?.value(fallbackZone: zone) else {
                        // Do not silently approve a partial result as a complete calendar preview.
                        if item.status != "cancelled" { throw CalendarNextError.response }
                        continue
                    }
                    let occurrence = item.originalStartTime?.value(fallbackZone: zone)
                        .map { String(Int($0.timeIntervalSince1970)) } ?? ""
                    output.append(.init(source: .google, calendarID: calendar.id,
                        externalID: item.iCalUID ?? "google:\(calendar.id):\(item.id)", occurrence: occurrence,
                        title: String((item.summary ?? "").prefix(512)), location: String((item.location ?? "").prefix(512)),
                        start: start, end: end, allDay: item.start?.date != nil, cancelled: item.status == "cancelled",
                        declined: item.attendees?.contains { $0.isCurrentUser == true && $0.responseStatus == "declined" } == true,
                        recurring: item.recurringEventId != nil,
                        virtual: (item.location ?? "").lowercased().hasPrefix("https://"),
                        tentative: item.status == "tentative" || item.attendees?.contains {
                            $0.isCurrentUser == true && ["tentative", "needsAction"].contains($0.responseStatus ?? "")
                        } == true))
                    guard output.count <= 10_000 else { throw CalendarNextError.limit }
                }
                page = value.nextPageToken
                if let page, !seen.insert(page).inserted { throw CalendarNextError.response }
                guard seen.count <= 100 else { throw CalendarNextError.limit }
            } while page != nil
        }
        Log.feature("calendarNext.googleRead", "succeeded", count: output.count)
        return output
    }

    private func get<T: Decodable>(path: [String], query: [URLQueryItem]) async throws -> T {
        let token = try await GoogleCalendarAuth.shared.validAccessToken()
        // Escape each path component, especially calendar IDs containing /, #, ? or @.
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let encoded = path.map { $0.addingPercentEncoding(withAllowedCharacters: safe) ?? "" }.joined(separator: "/")
        var url = URLComponents(string: "https://www.googleapis.com/calendar/v3/" + encoded)!
        url.queryItems = query
        guard let endpoint = url.url else { throw CalendarNextError.response }
        var request = URLRequest(url: endpoint); request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await CalendarHTTP.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CalendarNextError.response }
        if http.statusCode == 401 {
            GoogleCalendarAuth.shared.invalidate(expectedToken: token)
            throw CalendarNextError.connection
        }
        guard http.statusCode == 200, data.count <= 8_000_000 else {
            Log.feature("calendarNext.googleRead", "failed", status: http.statusCode)
            throw CalendarNextError.response
        }
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw CalendarNextError.response }
    }
}
#endif
