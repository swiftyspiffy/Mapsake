import Foundation
import SwiftData
import OSLog

/// Itineraries use the existing private configuration store. PlaceMark owns actual visits.
struct TripPlan: Codable, Identifiable, Equatable, Sendable {
    var version = 1
    var id = UUID()
    var title = ""
    var notes = ""
    /// Calendar components survive travel between time zones without moving an itinerary a day.
    var firstDay: TripPlanDate?
    var days: [TripPlanDay] = [TripPlanDay()]
    var archived = false
    var createdAt = Date.now
    /// Keep linked destinations on the Next map whenever the plan is saved. Absent in plans saved
    /// before this option existed, which keep the manual "Add destinations to Next" action only.
    var showsInNext: Bool?
    /// Only the exact Next rows this plan dated can follow a reschedule. Keep the original
    /// instants for comparison even if the device changes time zones between saves.
    var nextDates: NextDates?

    struct NextDates: Codable, Equatable, Sendable {
        let start: Date
        let end: Date
        let markIDs: [UUID]
    }

    var stops: [TripPlanStop] { days.flatMap(\.stops) }
    /// The calendar day the itinerary ends, when the plan has travel dates.
    var lastDay: TripPlanDate? { firstDay?.adding(days: days.count - 1) }
    /// A dated plan has ended once the device's current calendar day is after its last day.
    func hasEnded(today: TripPlanDate = TripPlanDate(.now)) -> Bool {
        guard let lastDay else { return false }
        return today > lastDay
    }
    var places: [GazetteerPlace] {
        var seen = Set<String>()
        return stops.compactMap(\.place).filter { seen.insert($0.id).inserted }
    }
    var countryCodes: [String] {
        Set(places.compactMap { $0.kind == .country ? $0.rawID : $0.countryISO2 }).sorted()
    }
    var totals: [TripPlanCost] {
        Log.measure("trips.planCosts") {
            var amounts: [String: Decimal] = [:]
            for cost in stops.compactMap(\.cost) where cost.isValid {
                amounts[cost.currency, default: 0] += cost.amount
            }
            return amounts.keys.sorted().map { TripPlanCost(amount: amounts[$0]!, currency: $0) }
        }
    }
    var isValid: Bool {
        version == 1 && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && title.count <= 200 && notes.count <= 16_000
            && (firstDay?.isValid ?? true) && (1...366).contains(days.count)
            && (firstDay == nil || firstDay?.adding(days: days.count - 1) != nil)
            && Set(days.map(\.id)).count == days.count && stops.count <= 1_000
            && Set(stops.map(\.id)).count == stops.count
            && days.allSatisfy { $0.isValid }
    }
    func date(for dayID: UUID) -> TripPlanDate? {
        guard let firstDay, let index = days.firstIndex(where: { $0.id == dayID }) else { return nil }
        return firstDay.adding(days: index)
    }
    /// Moving a stop retains its UUID, writing, coordinates, costs and completion evidence.
    mutating func moveStop(_ stopID: UUID, to dayID: UUID) {
        guard let target = days.firstIndex(where: { $0.id == dayID }),
              let source = days.firstIndex(where: { $0.stops.contains { $0.id == stopID } }),
              source != target,
              let index = days[source].stops.firstIndex(where: { $0.id == stopID }) else { return }
        let stop = days[source].stops.remove(at: index)
        days[target].stops.append(stop)
    }
    /// Removing a day moves its contents into a neighboring day; no stop or route is discarded.
    mutating func removeDay(_ dayID: UUID) {
        guard days.count > 1, let index = days.firstIndex(where: { $0.id == dayID }) else { return }
        let removed = days.remove(at: index), target = min(index, days.count - 1)
        days[target].stops += removed.stops
        for id in removed.routeIDs where !days[target].routeIDs.contains(id) { days[target].routeIDs.append(id) }
        if !removed.notes.isEmpty {
            days[target].notes = [days[target].notes, removed.notes].filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
    }
}

struct TripPlanDate: Codable, Equatable, Hashable, Comparable, Sendable {
    var year: Int
    var month: Int
    var day: Int
    init(_ date: Date, calendar: Calendar = .current) {
        var gregorian = Calendar(identifier: .gregorian); gregorian.timeZone = calendar.timeZone
        year = gregorian.component(.year, from: date)
        month = gregorian.component(.month, from: date)
        day = gregorian.component(.day, from: date)
    }
    init(year: Int, month: Int, day: Int) { self.year = year; self.month = month; self.day = day }
    func date(calendar: Calendar = .current) -> Date? {
        var gregorian = Calendar(identifier: .gregorian); gregorian.timeZone = calendar.timeZone
        return gregorian.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
    }
    var isValid: Bool {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard (1900...2200).contains(year), let date = date(calendar: calendar) else { return false }
        return Self(date, calendar: calendar) == self
    }
    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
    func adding(days: Int) -> Self? {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard isValid, let start = date(calendar: calendar),
              let result = calendar.date(byAdding: .day, value: days, to: start) else { return nil }
        let value = Self(result, calendar: calendar)
        return value.isValid ? value : nil
    }
}

struct TripPlanDay: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var title = ""
    var notes = ""
    var stops: [TripPlanStop] = []
    var routeIDs: [String] = []
    var isValid: Bool {
        title.count <= 200 && notes.count <= 8_000 && stops.allSatisfy(\.isValid)
            && routeIDs.count <= 50 && Set(routeIDs).count == routeIDs.count
            && routeIDs.allSatisfy { $0.count == 64 && $0.allSatisfy(\.isHexDigit) }
    }
}

struct TripPlanStop: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var title = ""
    var kind: TripPlanStopKind = .sightseeing
    var place: GazetteerPlace?
    /// Whole-destination stops can follow actual place evidence. Separately named sights and
    /// coordinate overrides remain explicit checklist items; changing UI language is harmless.
    var followsPlaceVisit: Bool?
    var latitude: Double?
    var longitude: Double?
    var notes = ""
    var link = ""
    /// Optional destination-local minutes after midnight, not an absolute device-local instant.
    var minuteOfDay: Int?
    var cost: TripPlanCost?
    var completedAt: Date?
    var timeText: String? {
        guard let minuteOfDay, (0..<1440).contains(minuteOfDay) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent; formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateStyle = .none; formatter.timeStyle = .short
        return formatter.string(from: Date(timeIntervalSince1970: Double(minuteOfDay) * 60))
    }
    var coordinate: (latitude: Double, longitude: Double)? {
        guard let lat = latitude ?? place?.latitude, let lon = longitude ?? place?.longitude,
              lat.isFinite, lon.isFinite, (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
        return (lat, lon)
    }
    var safeURL: URL? {
        guard let url = URL(string: link), url.isHTTPS else { return nil }
        return url
    }

    // Keep older plans readable without turning a saved HTTP string into a tappable link.
    private var hasLegacyLink: Bool {
        guard let url = URL(string: link), url.scheme?.lowercased() == "http" else { return false }
        return url.host?.isEmpty == false && url.user == nil && url.password == nil
    }
    var isValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.count <= 200
            && notes.count <= 8_000 && link.count <= 2_048 && (link.isEmpty || safeURL != nil || hasLegacyLink)
            && (minuteOfDay.map { (0..<1440).contains($0) } ?? true)
            && (cost?.isValid ?? true)
            && ((latitude == nil && longitude == nil) || (latitude != nil && longitude != nil && coordinate != nil))
            && (place.map { $0.rawID.count <= 200 && $0.name.count <= 512 && $0.subtitle.count <= 1024 } ?? true)
    }
}

enum TripPlanStopKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case sightseeing, food, accommodation, transport, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sightseeing: String(localized: "Sightseeing")
        case .food: String(localized: "Food")
        case .accommodation: String(localized: "Accommodation")
        case .transport: String(localized: "Transport")
        case .other: String(localized: "Other")
        }
    }
    var icon: String {
        switch self {
        case .sightseeing: "binoculars"
        case .food: "fork.knife"
        case .accommodation: "bed.double"
        case .transport: "tram"
        case .other: "mappin"
        }
    }
}

struct TripPlanCost: Codable, Equatable, Sendable {
    static let supportedCurrencies = Set(Locale.commonISOCurrencyCodes)
    var amount: Decimal
    var currency: String
    var isValid: Bool {
        !amount.isNaN && amount >= 0 && amount <= 1_000_000_000_000
            && Self.supportedCurrencies.contains(currency)
    }
    var formatted: String { amount.formatted(.currency(code: currency)) }
    static func parse(_ text: String, currency: String, locale: Locale = .current) -> Self? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 32 else { return nil }
        let separator = locale.decimalSeparator ?? "."
        guard separator == "." || !text.contains(".") else { return nil }
        // Reject grouping and partially parsed values rather than silently changing an amount.
        let normalized = text.replacingOccurrences(of: separator, with: ".")
        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, normalized.contains(where: \.isNumber),
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let amount = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let value = Self(amount: amount, currency: currency.uppercased())
        return value.isValid ? value : nil
    }
}

enum TripPlanStore {
    static let prefix = "personal.tripPlan."
    static let maximumBytes = 750_000
    static func key(_ id: UUID) -> String { prefix + id.uuidString }
    static func companionSummaries(_ plans: [TripPlan]) -> [TripPlanCompanionSummary] {
        var result: [TripPlanCompanionSummary] = []
        for plan in plans.prefix(32) where !plan.archived && result.count < 8 {
            let next = result + [plan.companionSummary]
            if let bytes = try? JSONEncoder().encode(next), bytes.count <= 32_000 { result = next }
        }
        return result
    }
    static func plans(_ records: [SyncedConfigurationRecord]) -> [TripPlan] {
        Log.measure("trips.planProjection") {
            TravelPersonalization.winners(records).values.compactMap(plan).sorted {
                if $0.archived != $1.archived { return !$0.archived }
                let first = $0.firstDay?.date() ?? .distantFuture, second = $1.firstDay?.date() ?? .distantFuture
                return first == second ? $0.id.uuidString < $1.id.uuidString : first < second
            }
        }
    }
    static func plan(_ record: SyncedConfigurationRecord) -> TripPlan? {
        guard record.key.hasPrefix(prefix), (record.payload?.count ?? 0) <= maximumBytes,
              let plan = TravelPersonalization.decode(TripPlan.self, record: record),
              record.key == key(plan.id), plan.isValid else { return nil }
        return plan
    }
    static func save(_ plan: TripPlan, container: ModelContainer, expected: PersonalizationRevision,
                     historyTitle: String = String(localized: "Save trip plan")) throws {
        try TravelPersonalization.write(encoded(plan), key: key(plan.id), container: container, expected: expected,
            historyTitle: historyTitle)
        Log.app.info("Saved itinerary with \(plan.days.count, privacy: .public) days and \(plan.stops.count, privacy: .public) stops")
    }
    static func encoded(_ plan: TripPlan) throws -> Data {
        guard plan.isValid else { throw Failure.invalid }
        let data = try JSONEncoder().encode(plan)
        guard data.count <= maximumBytes else { throw Failure.invalid }
        return data
    }
    static func delete(_ id: UUID, container: ModelContainer, expected: PersonalizationRevision) throws {
        try TravelPersonalization.write(nil, key: key(id), container: container, expected: expected,
            historyTitle: String(localized: "Delete trip plan"))
        Log.app.info("Deleted itinerary, keeping places and imported routes")
    }
    enum Failure: LocalizedError {
        case invalid
        var errorDescription: String? {
            String(localized: "Review the trip name, dates, stops, links and costs. A plan supports up to 366 days and 1,000 stops.")
        }
    }
}

struct TripPlanVisitUpdate: Sendable {
    let plan: TripPlan
    let expected: PersonalizationRevision
    /// Existing Next rows whose dates still belong to this itinerary, checked before saving.
    var reschedulableIDs: Set<UUID> = []
}

/// Dated evidence can complete an itinerary stop after photo/import/Movement updates. A prior
/// holiday or a newer edit to an old visit is never evidence that a return trip happened.
enum TripPlanVisitProjection {
    static func completionDate(for stop: TripPlanStop, plan: TripPlan, marks: [PlaceMark], now: Date = .now) -> Date? {
        project(stops: [stop], plan: plan, marks: marks, now: now)[stop.id]
    }
    static func completions(for plan: TripPlan, marks: [PlaceMark], now: Date = .now) -> [UUID: Date] {
        Log.measure("trips.planVisits") { project(stops: plan.stops, plan: plan, marks: marks, now: now) }
    }
    private static func project(stops: [TripPlanStop], plan: TripPlan, marks: [PlaceMark], now: Date) -> [UUID: Date] {
        var result: [UUID: Date] = [:], eligible: [String: [UUID]] = [:]
        for stop in stops {
            if let date = stop.completedAt, date <= now { result[stop.id] = date; continue }
            // A city photo is not proof of visiting a separately named hotel or a custom waypoint.
            guard let place = stop.place, stop.latitude == nil, stop.longitude == nil,
                  stop.followsPlaceVisit == true || (stop.followsPlaceVisit == nil
                    && (stop.title == place.name || stop.title == place.localizedName)) else { continue }
            eligible[place.kind.rawValue + ":" + place.rawID.uppercased(), default: []].append(stop.id)
        }
        guard !eligible.isEmpty else { return result }
        let calendar = Calendar.current
        // Photo evidence is day-bucketed. A plan made this morning must still recognize
        // today's photos without treating yesterday's holiday as a newly completed trip.
        let first = plan.firstDay?.date()
        let lower = calendar.startOfDay(for: first ?? plan.createdAt)
        let upper = first.flatMap {
            calendar.date(byAdding: .day, value: plan.days.count, to: calendar.startOfDay(for: $0))
        } ?? .distantFuture
        guard lower <= now else { return result }
        for mark in marks where mark.status == .visited && !mark.isDeleted {
            guard let raw = mark.gazetteerID,
                  let ids = eligible[mark.kindRaw + ":" + raw.uppercased()] else { continue }
            // Discrete photo days avoid treating a wide first/last-photo envelope as evidence.
            let dates = mark.presenceDays.isEmpty ? [mark.startDate, mark.endDate].compactMap { $0 } : mark.presenceDays
            for date in dates where date >= lower && date < upper && date <= now {
                for id in ids { result[id] = min(result[id] ?? date, date) }
            }
        }
        return result
    }
}

nonisolated struct TripPlanCompanionDay: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let title: String
    let year: Int?
    let month: Int?
    let day: Int?
    let stops: [String]
}
nonisolated struct TripPlanCompanionSummary: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let title: String
    let days: [TripPlanCompanionDay]
}

extension TripPlan {
    var companionSummary: TripPlanCompanionSummary {
        TripPlanCompanionSummary(id: id.uuidString, title: String(title.prefix(80)),
            days: days.prefix(14).enumerated().map { index, day in
                let calendarDate = date(for: day.id)
                return TripPlanCompanionDay(id: day.id.uuidString,
                    title: day.title.isEmpty ? String(localized: "Day \(index + 1)") : String(day.title.prefix(80)),
                    year: calendarDate?.year, month: calendarDate?.month, day: calendarDate?.day,
                    stops: day.stops.prefix(6).map { String($0.title.prefix(60)) })
            })
    }
}
