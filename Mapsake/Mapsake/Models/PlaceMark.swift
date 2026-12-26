//
//  PlaceMark.swift
//  Mapsake
//
//  The central record: a user's relationship (visited / lived / next) to a place.
//  Enums are stored as raw strings for migration- and export-robustness. Every
//  mark carries a denormalized snapshot of its place so the record stays
//  self-contained and portable even if the gazetteer changes or the place is custom.
//

import Foundation
import SwiftData

@Model
final class PlaceMark {
    var id: UUID = UUID()

    // Stored as raw strings (robust across migrations / export); accessed via typed computed vars.
    var statusRaw: String = TravelStatus.visited.rawValue
    var kindRaw: String = PlaceKind.custom.rawValue
    var sourceRaw: String = EntrySource.manual.rawValue

    /// Stable gazetteer id (iso2 / geonameid / IATA / "US.CA" / continent code). `nil` ⇒ custom place.
    var gazetteerID: String?

    // Denormalized place snapshot
    var name: String = ""
    var subtitle: String?
    var latitude: Double?
    var longitude: Double?
    var countryISO2: String?
    var regionCode: String?
    var continentCode: String?

    // Optional metadata (additive, never required)
    var startDate: Date?
    var endDate: Date?
    var note: String?

    // Time spent: distinct calendar days present here (deduped across imports),
    // an optional manual override, and how many photos/assets were seen. All additive.
    var presenceDays: [Date] = []
    var dayCountOverride: Int?
    /// True for a confirmed continuous stay. Imported first/last dates can span many visits.
    /// Older records have no flag. Never infer a continuous stay from sparse photos.
    var usesVisitDates: Bool?
    var photoCount: Int = 0

    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now

    var profile: Profile?

    var hasVisitRange: Bool {
        if let usesVisitDates { return usesVisitDates && startDate != nil }
        guard sourceRaw == EntrySource.manual.rawValue, let startDate else { return false }
        let days = presenceDays
        return days.isEmpty || (photoCount == 0 &&
            VisitDuration.isLegacyStay(from: startDate, through: endDate, evidence: days))
    }

    var generatedVisitDays: [Date]? {
        guard source == .manual, photoCount == 0, let startDate else { return nil }
        let evidence = presenceDays
        guard !evidence.isEmpty, VisitDuration.isLegacyStay(
            from: startDate, through: endDate, evidence: evidence) else { return nil }
        return evidence
    }

    var daysSpent: Int {
        if let dayCountOverride { return dayCountOverride }
        if hasVisitRange, let startDate {
            guard let endDate, endDate > startDate else { return 1 }
            return VisitDuration.count(from: startDate, through: endDate)
        }
        return VisitDuration.distinctDays(presenceDays)
    }

    var status: TravelStatus {
        get { TravelStatus(rawValue: statusRaw) ?? .visited }
        set { statusRaw = newValue.rawValue }
    }
    var kind: PlaceKind {
        get { PlaceKind(rawValue: kindRaw) ?? .custom }
        set { kindRaw = newValue.rawValue }
    }
    var source: EntrySource {
        get { EntrySource(rawValue: sourceRaw) ?? .manual }
        set { sourceRaw = newValue.rawValue }
    }

    init(
        id: UUID = UUID(),
        status: TravelStatus,
        kind: PlaceKind,
        gazetteerID: String? = nil,
        name: String,
        subtitle: String? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        countryISO2: String? = nil,
        regionCode: String? = nil,
        continentCode: String? = nil,
        startDate: Date? = nil,
        endDate: Date? = nil,
        note: String? = nil,
        presenceDays: [Date] = [],
        photoCount: Int = 0,
        source: EntrySource = .manual,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.statusRaw = status.rawValue
        self.kindRaw = kind.rawValue
        self.sourceRaw = source.rawValue
        self.gazetteerID = gazetteerID
        self.name = name
        self.subtitle = subtitle
        self.latitude = latitude
        self.longitude = longitude
        self.countryISO2 = countryISO2
        self.regionCode = regionCode
        self.continentCode = continentCode
        self.startDate = startDate
        self.endDate = endDate
        self.note = note
        self.presenceDays = presenceDays
        self.photoCount = photoCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// A range is inclusive in local calendar days. IndexSet stores a continuous stay as a single
/// interval, even for years of residence. A typed count has no dates to assign to other visits.
struct VisitDuration {
    private var dates = IndexSet()
    private var undated = 0
    private var hasOverride = false
    private var hasRange = false
    var total: Int { dates.count + undated }

    nonisolated static func count(from start: Date, through end: Date, calendar: Calendar = .current) -> Int {
        let first = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: max(start, end))
        return (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1
    }

    /// Older manual visits either had no materialized evidence or a capped, contiguous prefix.
    /// A sparse set of days is not sufficient evidence of a single stay.
    nonisolated static func isLegacyStay(from start: Date, through end: Date?, evidence: [Date]) -> Bool {
        if evidence.isEmpty { return true }
        // Generated evidence always starts at local midnight. Reject sparse imports
        // before walking the range, and stop as soon as the lengths cannot match.
        guard let end, evidence.count <= 120, evidence.first == Calendar.current.startOfDay(for: start)
        else { return false }
        return evidence == presenceDays(from: start, to: end, cap: min(120, evidence.count + 1))
    }

    nonisolated static func distinctDays(_ dates: [Date], calendar: Calendar = .current) -> Int {
        guard dates.count > 1 else { return dates.count }
        return Set(dates.map(calendar.startOfDay(for:))).count
    }

    mutating func formUnion(_ other: VisitDuration) {
        dates.formUnion(other.dates)
        undated += other.undated
        hasOverride = hasOverride || other.hasOverride
        hasRange = hasRange || other.hasRange
    }

    private static func interval(for year: Int?, calendar: Calendar) -> DateInterval? {
        year.flatMap { calendar.date(from: DateComponents(year: $0, month: 1, day: 1)) }
            .flatMap { calendar.dateInterval(of: .year, for: $0) }
    }

    static func visits(_ marks: [PlaceMark], year: Int? = nil, calendar: Calendar = .current) -> Self {
        visits(marks, within: interval(for: year, calendar: calendar), calendar: calendar)
    }

    static func visits(_ marks: [PlaceMark], within window: DateInterval?, calendar: Calendar) -> Self {
        var result = Self()
        var previousDay: Date?
        // Foundation can return a UTC day ordinal for a local date. Normalize each
        // instant with its own offset so late evenings and DST boundaries stay local.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let zone = calendar.timeZone
        func dayIndex(_ date: Date) -> Int? {
            let local = date.addingTimeInterval(TimeInterval(zone.secondsFromGMT(for: date)))
            return utc.ordinality(of: .day, in: .era, for: local)
        }
        for mark in marks {
            if let override = mark.dayCountOverride {
                // A count can only be assigned to a particular year when the visit fits in it.
                if let window {
                    guard let start = mark.startDate, start >= window.start,
                          (mark.endDate ?? start) < window.end else {
                        if mark.hasVisitRange { result.hasRange = true }
                        continue
                    }
                }
                result.hasOverride = true
                result.undated += max(0, override)
            } else if mark.hasVisitRange, let start = mark.startDate {
                result.hasRange = true
                let end = max(start, mark.endDate ?? start)
                let lower = max(start, window?.start ?? start)
                let upper = min(end, window?.end.addingTimeInterval(-1) ?? end)
                guard lower <= upper, let first = dayIndex(lower) else { continue }
                if lower == upper {
                    result.dates.insert(first)
                } else if let last = dayIndex(upper), first <= last {
                    result.dates.insert(integersIn: first...last)
                }
            } else {
                for day in mark.presenceDays where day != previousDay {
                    previousDay = day
                    if let window, day < window.start || day >= window.end { continue }
                    if let value = dayIndex(day) {
                        result.dates.insert(value)
                    }
                }
            }
        }
        return result
    }

    /// Dated evidence can overlap at any level of the hierarchy. Numeric corrections cannot
    /// be intersected, so give precedence to the coarsest corrected place in that country.
    static func country(_ marks: [PlaceMark], year: Int? = nil, calendar: Calendar = .current) -> Self {
        country(marks, within: interval(for: year, calendar: calendar), calendar: calendar)
    }

    /// A travel day shared by several countries still counts just once in an overall total.
    static func travelDays(_ marks: [PlaceMark], within window: DateInterval? = nil,
                           calendar: Calendar = .current) -> Int {
        var result = Self()
        let groups = Dictionary(grouping: marks.filter { $0.status != .next }, by: \.countryISO2)
        for (code, records) in groups {
            result.formUnion(code == nil ? visits(records, within: window, calendar: calendar)
                : country(records, within: window, calendar: calendar))
        }
        return result.total
    }

    private static func country(_ marks: [PlaceMark], within window: DateInterval?, calendar: Calendar) -> Self {
        guard marks.count > 1 else { return visits(marks, within: window, calendar: calendar) }
        let levels = Dictionary(grouping: marks, by: \.kind)
        var result = Self()
        var confirmed = false
        for kind in [PlaceKind.country, .region, .city, .airport, .custom] {
            guard let records = levels[kind] else { continue }
            // Zero suppresses duplicated photo evidence but still allows independently
            // entered visits below it. A positive count already covers those places.
            let level = confirmed ? records.filter {
                $0.hasVisitRange || (result.hasOverride && $0.dayCountOverride != nil)
            } : records
            let coverage = visits(level, within: window, calendar: calendar)
            result.formUnion(coverage)
            if coverage.undated > 0 { break }
            confirmed = confirmed || coverage.hasOverride || coverage.hasRange
        }
        return result
    }
}
