import Foundation

nonisolated enum TravelToolDateNavigation {
    /// Calendar days preserve the city's wall-clock time across 23/25-hour DST days.
    static func shiftDay(_ date: Date, by days: Int, timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
        return calendar.date(byAdding: .day, value: days, to: date) ?? date
    }
}
