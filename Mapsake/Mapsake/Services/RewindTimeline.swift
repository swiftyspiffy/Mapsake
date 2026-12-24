import Foundation
import OSLog

nonisolated struct RewindEvent: Identifiable, Sendable {
    let iso: String
    let name: String
    let date: Date
    let continent: String?
    var id: String { "\(iso)-\(date.timeIntervalSinceReferenceDate)" }
    var year: Int { Calendar.current.component(.year, from: date) }
}

nonisolated struct RewindTimeline: Sendable {
    let events: [RewindEvent]
    var days = 0
    var year: Int? = nil
    var photoCount = 0
    var photoDistance: Double = 0
    var isEmpty: Bool { events.isEmpty }

    /// Returning to a country can add a stop, never another country to the counter.
    func revealed(at index: Double) -> (countries: Int, continents: Int) {
        let n = min(events.count, max(0, Int(index.rounded(.down)) + 1))
        let shown = events.prefix(n)
        return (Set(shown.map(\.iso)).count, Set(shown.compactMap(\.continent)).count)
    }

    @MainActor
    static func years(_ records: [PlaceMark], calendar: Calendar = .current) -> [Int] {
        var years = Set<Int>()
        for m in records where (m.status == .visited || m.status == .lived) && m.countryISO2?.isEmpty == false {
            let days = m.hasVisitRange ? [] : m.presenceDays
            for day in days { years.insert(calendar.component(.year, from: day)) }
            guard let start = m.startDate else { continue }
            let first = calendar.component(.year, from: start)
            years.insert(first)
            if let end = m.endDate {
                let last = calendar.component(.year, from: end)
                years.insert(last)
                // Photo aggregates can span years with no visits between the evidence days.
                if (days.isEmpty || m.source == .manual), last > first, last - first <= 200 {
                    years.formUnion(first...last)
                }
            }
        }
        return years.sorted(by: >)
    }

    @MainActor
    static func build(_ marks: MarkController, year: Int? = nil) -> RewindTimeline {
        build(records: marks.marks, year: year)
    }

    @MainActor
    static func build(records: [PlaceMark], year: Int?, calendar: Calendar = .current) -> RewindTimeline {
        let start = year.flatMap { calendar.date(from: DateComponents(year: $0, month: 1, day: 1)) }
        let end = start.flatMap { calendar.date(byAdding: .year, value: 1, to: $0) }
        var byCountry: [String: Set<Date>] = [:]
        for m in records where m.status == .visited || m.status == .lived {
            guard let raw = m.countryISO2, !raw.isEmpty else { continue }
            let iso = normalizedISO2(raw)
            let days = m.hasVisitRange ? [] : m.presenceDays
            guard let start, let end else {
                let date = m.startDate ?? days.min() ?? m.createdAt
                if let first = byCountry[iso]?.first, first <= date { continue }
                byCountry[iso] = [date]
                continue
            }
            for date in days where start <= date && date < end {
                byCountry[iso, default: []].insert(calendar.startOfDay(for: date))
            }
            // Do not infer travel in gaps between years of imported photos.
            guard let first = m.startDate else { continue }
            let last = max(first, m.endDate ?? first)
            guard first < end, last >= start else { continue }
            if !days.isEmpty && m.source != .manual {
                for date in [first, last] where start <= date && date < end {
                    byCountry[iso, default: []].insert(calendar.startOfDay(for: date))
                }
                continue
            }
            var date = max(start, calendar.startOfDay(for: first))
            while date <= last && date < end {
                byCountry[iso, default: []].insert(date)
                guard let next = calendar.date(byAdding: .day, value: 1, to: date), next > date else { break }
                date = next
            }
        }
        let gaz = GazetteerService.shared
        var recorded = Set<Date>()
        var events: [RewindEvent] = []
        for (iso, dates) in byCountry {
            let name = PlaceNameLocalization.countryName(iso2: iso)
            recorded.formUnion(dates)
            var previous: Date?
            for date in dates.sorted() {
                defer { previous = date }
                if let previous, calendar.dateComponents([.day], from: previous, to: date).day == 1 { continue }
                events.append(RewindEvent(iso: iso, name: name, date: date, continent: gaz.continentByISO2[iso]))
            }
        }
        events.sort { $0.date != $1.date ? $0.date < $1.date : $0.iso < $1.iso }
        Log.data.info("Rewind: \(events.count) stops in \(byCountry.count) countries")
        return RewindTimeline(events: events, days: year == nil ? 0 : recorded.count, year: year)
    }
}
