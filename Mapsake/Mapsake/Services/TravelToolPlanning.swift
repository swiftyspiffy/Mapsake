import Foundation

struct TravelToolCity: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let country: String
    let latitude: Double
    let longitude: Double
    let timeZone: TimeZone

    init?(row: GazetteerClockCity) {
        guard let latitude = row.place.latitude, let longitude = row.place.longitude,
              TravelAstronomy.valid(latitude: latitude, longitude: longitude),
              let zone = TimeZone(identifier: row.timeZoneIdentifier) else { return nil }
        id = row.place.rawID; name = row.place.localizedName; country = row.place.countryISO2 ?? ""
        self.latitude = latitude; self.longitude = longitude; timeZone = zone
    }
    init(id: String, name: String, country: String, latitude: Double, longitude: Double, timeZone: TimeZone) {
        self.id = id; self.name = name; self.country = country
        self.latitude = latitude; self.longitude = longitude; self.timeZone = timeZone
    }
    static func initial() -> [Self] {
        let favorites = UserDefaults.standard.stringArray(forKey: "tools.clock.cityIDs")
            ?? UserDefaults.standard.stringArray(forKey: "worldClock.pinnedCityIDs") ?? []
        let rows = GazetteerService.shared.clockCities(cityIDs: Array(favorites.prefix(12)))
        return rows.compactMap { Self(row: $0) }
    }
}

/// Uses local wall-clock minutes per destination, so DST changes and fractional UTC offsets
/// never turn into hand-maintained offsets. Overnight availability is intentional and supported.
nonisolated enum TravelMeetingPlanner {
    struct Availability: Equatable, Sendable {
        var startHour = 9
        var endHour = 18
        func contains(hour: Int) -> Bool {
            guard (0...23).contains(startHour), (0...24).contains(endHour) else { return false }
            if startHour == endHour { return false }
            return startHour < endHour ? hour >= startHour && hour < endHour : hour >= startHour || hour < endHour
        }
    }
    struct Slot: Sendable {
        let date: Date
        let available: Bool
    }
    static func available(at date: Date, in zone: TimeZone, hours: Availability) -> Bool {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        return hours.contains(hour: calendar.component(.hour, from: date))
    }
    static func slots(in interval: DateInterval, zones: [TimeZone], hours: [Availability]) -> [Slot] {
        Log.measure("tools.meetingSlots") {
            guard !zones.isEmpty, zones.count == hours.count, zones.count <= 12,
                  interval.duration > 0, interval.duration <= 26 * 3600 else { return [] }
            return stride(from: 0.0, to: interval.duration, by: 900).map { offset in
                let date = interval.start.addingTimeInterval(offset)
                // Check the whole quarter-hour, including its last second.
                let end = min(interval.end, date.addingTimeInterval(900)).addingTimeInterval(-1)
                let good = zip(zones, hours).allSatisfy {
                    available(at: date, in: $0.0, hours: $0.1) && available(at: end, in: $0.0, hours: $0.1)
                }
                return Slot(date: date, available: good)
            }
        }
    }
    static func windows(_ slots: [Slot], end: Date) -> [DateInterval] {
        var result: [DateInterval] = [], start: Date?
        for slot in slots {
            if slot.available { if start == nil { start = slot.date } }
            else if let beginning = start { result.append(DateInterval(start: beginning, end: slot.date)); start = nil }
        }
        if let start { result.append(DateInterval(start: start, end: end)) }
        return result
    }
}

nonisolated enum TravelToolBearing {
    static func degrees(fromLatitude: Double, fromLongitude: Double, toLatitude: Double, toLongitude: Double) -> Double? {
        guard TravelAstronomy.valid(latitude: fromLatitude, longitude: fromLongitude),
              TravelAstronomy.valid(latitude: toLatitude, longitude: toLongitude) else { return nil }
        let r = Double.pi / 180
        let a = fromLatitude * r, b = toLatitude * r, delta = (toLongitude - fromLongitude) * r
        let y = sin(delta) * cos(b)
        let x = cos(a) * sin(b) - sin(a) * cos(b) * cos(delta)
        guard hypot(x, y) > 1e-10 else { return nil }
        return (atan2(y, x) / r + 360).truncatingRemainder(dividingBy: 360)
    }
}
