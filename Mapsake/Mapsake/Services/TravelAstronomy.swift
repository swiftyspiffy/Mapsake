import Foundation

/// Offline planning estimates, independent of the photo classification and travel data paths.
/// Solar/lunar coordinates adapted from SunCalc 1.9.0 (BSD-2-Clause), Vladimir Agafonkin.
/// Full license: Resources/SunCalc-LICENSE.txt. Events use the destination's actual civil day,
/// including 23/25-hour days. Terrain, observer height and variable refraction are not modeled.
nonisolated enum TravelAstronomy {
    struct Position: Sendable { let altitude: Double; let azimuth: Double }
    struct Moon: Sendable { let fraction: Double; let phase: Double; let distance: Double }
    struct Day: Sendable {
        let interval: DateInterval
        let sunrise: Date?
        let sunset: Date?
        let moonrise: Date?
        let moonset: Date?
        let daylight: TimeInterval
        let golden: [DateInterval]
        let blue: [DateInterval]
        let sunAlwaysUp: Bool
        let moonAlwaysUp: Bool
        let samples: [Sample]
    }
    struct Sample: Sendable { let date: Date; let elevation: Double }
    private static let rad = Double.pi / 180
    private static let obliquity = 23.4397 * rad
    private struct Coordinates { let ra: Double; let dec: Double; let distance: Double }

    static func valid(latitude: Double, longitude: Double) -> Bool {
        latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude)
            && (-180...180).contains(longitude)
    }
    private static func days(_ date: Date) -> Double { date.timeIntervalSince1970 / 86400 - 10957.5 }
    private static func coordinates(longitude l: Double, latitude b: Double, distance: Double) -> Coordinates {
        Coordinates(ra: atan2(sin(l) * cos(obliquity) - tan(b) * sin(obliquity), cos(l)),
                    dec: asin(sin(b) * cos(obliquity) + cos(b) * sin(obliquity) * sin(l)),
                    distance: distance)
    }
    private static func sun(_ d: Double) -> Coordinates {
        let anomaly = rad * (357.5291 + 0.98560028 * d)
        let center = rad * (1.9148 * sin(anomaly) + 0.02 * sin(2 * anomaly) + 0.0003 * sin(3 * anomaly))
        return coordinates(longitude: anomaly + center + rad * 102.9372 + .pi,
                           latitude: 0, distance: 149598000)
    }
    private static func moon(_ d: Double) -> Coordinates {
        let longitude = rad * (218.316 + 13.176396 * d)
        let anomaly = rad * (134.963 + 13.064993 * d)
        let distance = rad * (93.272 + 13.229350 * d)
        return coordinates(longitude: longitude + rad * 6.289 * sin(anomaly),
                           latitude: rad * 5.128 * sin(distance), distance: 385001 - 20905 * cos(anomaly))
    }
    private static func position(_ c: Coordinates, date: Date, latitude: Double, longitude: Double,
                                 refracted: Bool) -> Position {
        let phi = latitude * rad
        let angle = rad * (280.16 + 360.9856235 * days(date) + longitude) - c.ra
        var altitude = asin(max(-1, min(1, sin(phi) * sin(c.dec) + cos(phi) * cos(c.dec) * cos(angle))))
        if refracted {
            let h = max(0, altitude)
            altitude += 0.0002967 / tan(h + 0.00312536 / (h + 0.08901179))
        }
        let azimuth = atan2(sin(angle), cos(angle) * sin(phi) - tan(c.dec) * cos(phi)) / rad + 180
        return Position(altitude: altitude / rad, azimuth: azimuth.truncatingRemainder(dividingBy: 360))
    }
    static func sunPosition(at date: Date, latitude: Double, longitude: Double) -> Position {
        position(sun(days(date)), date: date, latitude: latitude, longitude: longitude, refracted: false)
    }
    static func moonPosition(at date: Date, latitude: Double, longitude: Double) -> Position {
        position(moon(days(date)), date: date, latitude: latitude, longitude: longitude, refracted: true)
    }
    static func illumination(at date: Date) -> Moon {
        let s = sun(days(date)), m = moon(days(date))
        let separation = acos(max(-1, min(1, sin(s.dec) * sin(m.dec) + cos(s.dec) * cos(m.dec) * cos(s.ra - m.ra))))
        let incidence = atan2(s.distance * sin(separation), m.distance - s.distance * cos(separation))
        let angle = atan2(cos(s.dec) * sin(s.ra - m.ra),
                          sin(s.dec) * cos(m.dec) - cos(s.dec) * sin(m.dec) * cos(s.ra - m.ra))
        return Moon(fraction: (1 + cos(incidence)) / 2,
                    phase: 0.5 + 0.5 * incidence * (angle < 0 ? -1 : 1) / .pi, distance: m.distance)
    }

    /// Bracket the next quarter-phase instead of assuming every lunar month has equal length.
    static func nextPhase(_ target: Double, after date: Date) -> Date? {
        guard (0..<1).contains(target), date.timeIntervalSince1970.isFinite else { return nil }
        var previous = date
        var previousPhase = illumination(at: previous).phase
        for step in 1...144 {
            let candidate = date.addingTimeInterval(Double(step) * 21600)
            let phase = illumination(at: candidate).phase
            let crossed = target == 0 ? phase < previousPhase : previousPhase < target && phase >= target
            if crossed {
                var low = previous, high = candidate
                for _ in 0..<15 {
                    let middle = low.addingTimeInterval(high.timeIntervalSince(low) / 2)
                    let p = illumination(at: middle).phase
                    if target == 0 ? p > 0.5 : p < target { low = middle } else { high = middle }
                }
                return high
            }
            previous = candidate; previousPhase = phase
        }
        return nil
    }

    /// Elapsed time since the calculated new moon, rather than angular phase times a fixed month.
    static func moonAgeDays(at date: Date) -> Double? {
        guard date.timeIntervalSince1970.isFinite else { return nil }
        return Log.measure("tools.moonAge") {
            var cursor = date.addingTimeInterval(-35 * 86_400)
            var previous: Date?
            for _ in 0..<2 {
                guard let next = nextPhase(0, after: cursor), next <= date else { break }
                previous = next; cursor = next.addingTimeInterval(1)
            }
            return previous.map { date.timeIntervalSince($0) / 86_400 }
        }
    }

    static func day(at date: Date, latitude: Double, longitude: Double, timeZone: TimeZone) -> Day? {
        guard valid(latitude: latitude, longitude: longitude), date.timeIntervalSince1970.isFinite else { return nil }
        return Log.measure("tools.astronomyDay") {
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
            guard let interval = calendar.dateInterval(of: .day, for: date) else { return nil }
            let sunAltitude: (Date) -> Double = { sunPosition(at: $0, latitude: latitude, longitude: longitude).altitude }
            let moonAltitude: (Date) -> Double = { moonPosition(at: $0, latitude: latitude, longitude: longitude).altitude }
            let sunEvents = crossings(in: interval, threshold: -0.833, value: sunAltitude)
            let moonEvents = crossings(in: interval, threshold: 0.133, value: moonAltitude)
            let light = windows(in: interval, lower: -0.833, upper: 91, value: sunAltitude)
            let count = Int(ceil(interval.duration / 600))
            let samples = (0...count).map { i -> Sample in
                let instant = interval.start.addingTimeInterval(min(interval.duration, Double(i) * 600))
                return Sample(date: instant, elevation: sunAltitude(instant))
            }
            return Day(interval: interval, sunrise: sunEvents.first { $0.rising }?.date,
                       sunset: sunEvents.first { !$0.rising }?.date,
                       moonrise: moonEvents.first { $0.rising }?.date, moonset: moonEvents.first { !$0.rising }?.date,
                       daylight: light.reduce(0) { $0 + $1.duration },
                       golden: windows(in: interval, lower: -4, upper: 6, value: sunAltitude),
                       blue: windows(in: interval, lower: -6, upper: -4, value: sunAltitude),
                       sunAlwaysUp: sunEvents.isEmpty && sunAltitude(interval.start) >= -0.833,
                       moonAlwaysUp: moonEvents.isEmpty && moonAltitude(interval.start) >= 0.133,
                       samples: samples)
        }
    }
    private struct Crossing { let date: Date; let rising: Bool }
    private static func crossings(in interval: DateInterval, threshold: Double,
                                  value: (Date) -> Double) -> [Crossing] {
        var output: [Crossing] = []
        var start = interval.start
        var a = value(start) - threshold
        while start < interval.end {
            let end = min(interval.end, start.addingTimeInterval(300))
            let b = value(end) - threshold
            if (a < 0) != (b < 0) {
                var low = start, high = end
                for _ in 0..<12 {
                    let middle = low.addingTimeInterval(high.timeIntervalSince(low) / 2)
                    if (value(middle) - threshold < 0) == (a < 0) { low = middle } else { high = middle }
                }
                if high < interval.end { output.append(Crossing(date: high, rising: a < b)) }
            }
            start = end; a = b
        }
        return output
    }
    private static func windows(in interval: DateInterval, lower: Double, upper: Double,
                                value: (Date) -> Double) -> [DateInterval] {
        let boundaries = ([interval.start, interval.end] + crossings(in: interval, threshold: lower, value: value).map(\.date)
                          + crossings(in: interval, threshold: upper, value: value).map(\.date)).sorted()
        return zip(boundaries, boundaries.dropFirst()).compactMap { a, b in
            let altitude = value(a.addingTimeInterval(b.timeIntervalSince(a) / 2))
            return altitude >= lower && altitude < upper ? DateInterval(start: a, end: b) : nil
        }
    }
}
