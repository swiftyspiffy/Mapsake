import Foundation

nonisolated struct MovementTimeFilter: Sendable {
    var start: Date
    var end: Date
    var weekday = 0
    var hour = -1
    var monthDay = 0
    /// 0 = each observation's recorded local offset; 1 = current zone; 2 = UTC.
    var zone = 0
    func calendar(offset: Int) -> Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = zone == 1 ? .current : TimeZone(secondsFromGMT: zone == 2 ? 0 : offset) ?? .gmt
        return result
    }
    func includes(_ date: Date, offset: Int) -> Bool {
        let c = calendar(offset: offset)
        return (weekday == 0 || c.component(.weekday, from: date) == weekday) &&
            (hour < 0 || c.component(.hour, from: date) == hour) &&
            (monthDay == 0 || c.component(.day, from: date) == monthDay)
    }
}
nonisolated enum MovementAnalytics {
    /// Allocate every measured edge to the civil hours/days it spans. A night at home belongs to
    /// all of its recorded hours, rather than just its arrival hour. No missing time is allocated.
    static func filter(_ legs: [MovementLeg], by filter: MovementTimeFilter) -> [MovementLeg] {
        var result: [MovementLeg] = []
        for leg in legs {
            var current: MovementLeg?
            for m in leg.measures {
                let lower = max(m.start, filter.start), upper = min(m.end, filter.end)
                var cursor = lower
                let calendar = filter.calendar(offset: m.offset)
                while cursor < upper {
                    let boundary = min(upper, calendar.dateInterval(of: .hour, for: cursor)?.end ?? cursor.addingTimeInterval(3600))
                    guard boundary > cursor else { break }
                    if filter.includes(cursor, offset: m.offset) {
                        let part = MovementEngine.clipped(m, from: cursor, to: boundary)
                        if current?.end != cursor {
                            if let current { result.append(current) }
                            var next = leg; next.start = cursor; next.end = cursor
                            next.meters = 0; next.seconds = 0; next.ascent = 0; next.steps = nil; next.measures = []; next.points = []
                            current = next
                        }
                        current?.end = boundary; current?.meters += part.meters
                        current?.seconds += part.seconds; current?.ascent += part.ascent
                        if let steps = part.steps { let priorSteps = current?.steps ?? 0; current?.steps = priorSteps + steps }
                        current?.measures.append(part)
                    } else if let value = current { result.append(value); current = nil }
                    cursor = boundary
                }
            }
            if let current { result.append(current) }
        }
        // Each selected period owns only its observed points; removed hours cannot become lines.
        var indexed = Dictionary(grouping: legs, by: \.deviceID)
        for device in indexed.keys { indexed[device]?.sort { $0.start < $1.start } }
        for i in result.indices {
            let leg = result[i]
            if let original = indexed[leg.deviceID]?.first(where: { $0.start <= leg.start && $0.end >= leg.end }) {
                result[i].points = original.points.filter { $0.date >= leg.start && $0.date <= leg.end }
                if leg.mode == .stationary && result[i].points.isEmpty { result[i].points = Array(original.points.prefix(1)) }
            }
        }
        return result
    }
    static func buckets(_ legs: [MovementLeg], component: Calendar.Component, zone: Int) -> [Int: Double] {
        var result: [Int: Double] = [:]
        for leg in legs where !leg.gap && !leg.excluded && leg.mode != .stationary {
            for m in leg.measures where !m.gap {
                let filter = MovementTimeFilter(start: m.start, end: m.end, zone: zone)
                let calendar = filter.calendar(offset: m.offset)
                var cursor = m.start
                while cursor < m.end {
                    let boundary = min(m.end, calendar.dateInterval(of: .hour, for: cursor)?.end ?? cursor.addingTimeInterval(3600))
                    guard boundary > cursor else { break }
                    let part = MovementEngine.clipped(m, from: cursor, to: boundary)
                    result[calendar.component(component, from: cursor), default: 0] += part.seconds
                    cursor = boundary
                }
            }
        }
        return result
    }
}
