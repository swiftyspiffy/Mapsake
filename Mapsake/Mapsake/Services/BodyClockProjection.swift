import Foundation

nonisolated struct BodyClockStats: Sendable {
    var zonesCrossed = 0
    var eastwardHours = 0
    var westwardHours = 0
    var bandsVisited: Set<Int> = []
    var biggestHop: (from: String, to: String, zones: Int, year: Int)?
    var longestDayHours = 24
    var longestDayYear: Int?
    var shortestDayHours = 24
    var shortestDayYear: Int?
    var farthestFromHome: Int?
    var daysTracked = 0

    var jetLagHours: Int { zonesCrossed }
    var isEmpty: Bool { daysTracked == 0 }
    var eastShare: Double {
        let total = eastwardHours + westwardHours
        return total == 0 ? 0.5 : Double(eastwardHours) / Double(total)
    }

    static let placeholder = BodyClockStats(
        zonesCrossed: 42, eastwardHours: 24, westwardHours: 18,
        bandsVisited: [-8, -7, -5, 0, 1, 2, 9],
        biggestHop: (from: "San Francisco", to: "Tokyo", zones: 7, year: 2024),
        longestDayHours: 31, longestDayYear: 2024,
        shortestDayHours: 17, shortestDayYear: 2023,
        farthestFromHome: 9, daysTracked: 120)
}

/// Sendable snapshot of a dated user-added place. SwiftData models stay on the main actor; Passport
/// extracts these small values before Body Clock moves the calculation to a utility task.
nonisolated struct BodyClockPlace: Sendable {
    var name: String
    var latitude: Double
    var longitude: Double
    var dates: [Date]
}

/// Shared, pure read-only calculation for the main app and TV.
nonisolated enum BodyClockProjection {
    static func band(_ lon: Double) -> Int {
        var b = Int((lon / 15).rounded())
        if b >= 12 { b -= 24 }
        if b < -12 { b += 24 }
        return b
    }

    static func delta(from a: Int, to b: Int) -> Int {
        var d = b - a
        if d > 12 { d -= 24 }
        if d < -12 { d += 24 }
        return d
    }

    struct Sample: Sendable {
        var date: Date
        var lat: Double
        var lon: Double
        var name: String?
        /// Only photo timestamps support a within-day longest/shortest-day calculation.
        var hasExactTime: Bool
    }

    static func evaluate(homeLongitude: Double?, samples: [Sample]) -> BodyClockStats {
        var days: [Date: [Sample]] = [:]
        let calendar = Calendar.current
        for sample in samples {
            days[calendar.startOfDay(for: sample.date), default: []].append(sample)
        }

        var stats = BodyClockStats()
        stats.daysTracked = days.count
        guard !days.isEmpty else { return stats }

        let homeBand = homeLongitude.map(band)
        let ordered = days.sorted { $0.key < $1.key }
        var previous: (band: Int, lat: Double, lon: Double, name: String?)?
        var biggest = 0
        for (dayStart, values) in ordered {
            let orderedSamples = values.sorted { $0.date < $1.date }
            let lons = orderedSamples.map(\.lon).sorted()
            guard let first = orderedSamples.first, let last = orderedSamples.last,
                  !lons.isEmpty else { continue }
            let b = band(lons[lons.count / 2])
            stats.bandsVisited.insert(b)
            if let homeBand {
                stats.farthestFromHome = max(
                    stats.farthestFromHome ?? 0, abs(delta(from: homeBand, to: b)))
            }

            if let previous {
                let d = delta(from: previous.band, to: b)
                stats.zonesCrossed += abs(d)
                if d > 0 { stats.eastwardHours += d } else { stats.westwardHours += -d }
                if abs(d) > biggest {
                    biggest = abs(d)
                    let gazetteer = GazetteerService.shared
                    let from = previous.name
                        ?? gazetteer.nearestCity(lat: previous.lat, lon: previous.lon)?.name ?? ""
                    let to = first.name
                        ?? gazetteer.nearestCity(lat: first.lat, lon: first.lon)?.name ?? ""
                    stats.biggestHop = (
                        from, to, abs(d), calendar.component(.year, from: dayStart))
                }
            }

            let timed = orderedSamples.filter(\.hasExactTime)
            if let timedFirst = timed.first, let timedLast = timed.last {
                let inDay = delta(from: band(timedFirst.lon), to: band(timedLast.lon))
                if 24 - inDay > stats.longestDayHours {
                    stats.longestDayHours = 24 - inDay
                    stats.longestDayYear = calendar.component(.year, from: dayStart)
                }
                if 24 - inDay < stats.shortestDayHours {
                    stats.shortestDayHours = 24 - inDay
                    stats.shortestDayYear = calendar.component(.year, from: dayStart)
                }
            }

            previous = (b, last.lat, last.lon, last.name)
        }

        return stats
    }
}
