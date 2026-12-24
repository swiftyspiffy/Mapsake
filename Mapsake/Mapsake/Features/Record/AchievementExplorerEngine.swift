//
//  AchievementExplorerEngine.swift
//  Mapsake
//
//  Coordinate, date, and photo-derived evidence for the expanded exploration achievements.
//  The engine is value-only and nonisolated so a large photo library is evaluated off the main
//  actor. Only the compact metric snapshot is persisted; raw photo coordinates never enter it.
//

import Foundation
import OSLog

nonisolated struct AchievementEvidencePoint: Sendable {
    var latitude: Double
    var longitude: Double
    var countryISO2: String?
    var regionCode: String?
    var cityID: String?
    var date: Date?
    var altitudeMeters: Double?
    var isPhoto: Bool
}

nonisolated struct AchievementEvidenceDateRange: Sendable {
    var first: Date?
    var last: Date?

    mutating func include(_ date: Date?) {
        guard let date else { return }
        first = first.map { min($0, date) } ?? date
        last = last.map { max($0, date) } ?? date
    }

    mutating func include(_ other: AchievementEvidenceDateRange) {
        include(other.first)
        include(other.last)
    }
}

nonisolated struct AchievementExplorerInput: Sendable {
    var countries: Set<String>
    var countryDates: [String: AchievementEvidenceDateRange]
    var points: [AchievementEvidencePoint]
}

nonisolated struct AchievementExplorerMetric: Codable, Sendable, Equatable {
    var progress: Int
    var reachedAt: Date?
}

nonisolated struct AchievementExplorerSnapshot: Codable, Sendable {
    static let currentVersion = 1

    var version: Int
    var metrics: [String: AchievementExplorerMetric]
    var calculatedAt: Date
}

extension Notification.Name {
    nonisolated static let achievementDiscoveryDidChange =
        Notification.Name("mapsake.achievementDiscoveryDidChange")
}

/// A tiny derived cache. It contains only integer progress and optional unlock dates.
nonisolated enum AchievementExplorerSnapshotStore {
    private static let key = "achievement.explorer.snapshot.v1"
    private static let baselineKey = "achievement.explorer40.baselined"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var memo: AchievementExplorerSnapshot?
    nonisolated(unsafe) private static var loaded = false
    nonisolated(unsafe) private static var resetGeneration: UInt = 0

    static var resetRevision: UInt { lock.withLock { resetGeneration } }

    static func load() -> AchievementExplorerSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        if loaded { return memo }
        loaded = true
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode(AchievementExplorerSnapshot.self, from: data),
              decoded.version == AchievementExplorerSnapshot.currentVersion else {
            memo = nil
            return nil
        }
        memo = decoded
        return decoded
    }

    static func save(_ snapshot: AchievementExplorerSnapshot) {
        _ = load()
        lock.lock()
        // calculatedAt is bookkeeping, not new progress. Preserve the original bytes/date and
        // avoid invalidating achievement catalogs, widgets, Watch and Spotlight on a no-op pass.
        guard memo?.version != snapshot.version || memo?.metrics != snapshot.metrics,
              let data = try? JSONEncoder().encode(snapshot) else {
            lock.unlock()
            return
        }
        UserDefaults.standard.set(data, forKey: key)
        memo = snapshot
        loaded = true
        lock.unlock()
        NotificationCenter.default.post(name: .achievementDiscoveryDidChange, object: nil)
        Log.app.info("Achievement discovery snapshot updated: \(snapshot.metrics.count, privacy: .public) metrics")
    }

    static var hasBaselinedExistingLibrary: Bool {
        UserDefaults.standard.bool(forKey: baselineKey)
    }

    static func markExistingLibraryBaselined() {
        UserDefaults.standard.set(true, forKey: baselineKey)
    }

    static func reset() {
        lock.lock()
        resetGeneration &+= 1
        memo = nil
        loaded = true
        lock.unlock()
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.removeObject(forKey: baselineKey)
    }
}

nonisolated enum AchievementExplorerEngine {
    static let ids: Set<String> = [
        "explorer-line-crosser", "explorer-prime-time", "explorer-four-hemispheres",
        "explorer-polar", "explorer-long-way", "explorer-antipodes",
        "explorer-around-world", "explorer-around-clock", "explorer-equator-collector",
        "explorer-tropic-to-tropic", "explorer-return-ticket", "explorer-decade",
        "explorer-four-seasons", "explorer-then-now", "explorer-sea-summit",
        "explorer-golden", "explorer-blue-hour", "explorer-night-owl",
        "explorer-megacity", "explorer-leap-day", "explorer-guianas",
        "explorer-equator-patagonia", "explorer-south-two-oceans",
        "explorer-amazon-andes", "explorer-gulf-trifecta",
        "explorer-greater-antilles", "explorer-caribbean-constellation",
        "explorer-two-gulfs", "explorer-african-compass",
        "explorer-africa-two-oceans", "explorer-sahara-savanna",
        "explorer-island-africa", "explorer-arabian-seven",
        "explorer-red-sea-shores", "explorer-nile-euphrates",
        "explorer-three-seas", "explorer-tasman", "explorer-melanesia",
        "explorer-micronesia", "explorer-polynesian-triangle",
    ]

    static let requiredCountries: [String: Set<String>] = [
        "explorer-guianas": ["GY", "SR", "GF"],
        "explorer-caribbean-constellation": caribbeanCountries,
        "explorer-island-africa": ["CV", "ST", "KM", "MG", "MU", "SC"],
        "explorer-arabian-seven": ["BH", "KW", "OM", "QA", "SA", "AE", "YE"],
        "explorer-tasman": ["AU", "NZ"],
        "explorer-melanesia": ["FJ", "PG", "SB", "VU"],
        "explorer-micronesia": ["FM", "KI", "MH", "NR", "PW"],
    ]

    /// Country framing for regional achievements whose actual progress depends on a coordinate,
    /// coast, biome, river, or subnational place. These scopes crop the detail/share map without
    /// pretending that every country in the frame is a required checklist item.
    static let mapCountries: [String: Set<String>] = [
        "explorer-polar": ["US", "CA", "GL", "IS", "NO", "SE", "FI", "RU", "AQ"],
        "explorer-equator-collector": [
            "BR", "BN", "BI", "CF", "CM", "CO", "CD", "CG", "EC", "ET", "FM", "GA",
            "GF", "GQ", "GY", "ID", "KE", "KI", "MV", "MY", "NG", "NR", "PE", "PG",
            "RW", "SG", "SO", "SR", "SS", "ST", "TZ", "UG", "VE",
        ],
        "explorer-tropic-to-tropic": [
            "AE", "AR", "AU", "BS", "BD", "BW", "BR", "CL", "CN", "CU", "DZ", "EG",
            "EH", "IN", "LY", "MG", "ML", "MR", "MX", "MZ", "MM", "NA", "NE", "OM",
            "PY", "SA", "ZA", "TW", "US",
        ],
        "explorer-megacity": [
            "AO", "AR", "BD", "BR", "CD", "CN", "CO", "EG", "FR", "ID", "IN", "JP",
            "KR", "MX", "NG", "PE", "PH", "PK", "RU", "TH", "TR",
        ],
        "explorer-equator-patagonia": ["EC", "CO", "BR", "AR", "CL"],
        "explorer-south-two-oceans": [
            "CO", "EC", "PE", "CL", "VE", "GY", "SR", "GF", "BR", "UY", "AR",
        ],
        "explorer-amazon-andes": [
            "AR", "BO", "BR", "CL", "CO", "EC", "GF", "GY", "PE", "SR", "VE",
        ],
        "explorer-gulf-trifecta": ["US", "MX", "CU"],
        "explorer-greater-antilles": ["CU", "JM", "HT", "DO", "PR"],
        "explorer-two-gulfs": ["US", "MX", "CU", "IR", "IQ", "KW", "SA", "BH", "QA", "AE", "OM"],
        "explorer-african-compass": northAfrica
            .union(westAfrica).union(middleAfrica).union(eastAfrica).union(southernAfrica),
        "explorer-africa-two-oceans": [
            "MA", "EH", "MR", "SN", "GM", "GW", "GN", "SL", "LR", "CI", "GH", "TG",
            "BJ", "NG", "CM", "GQ", "GA", "CG", "CD", "AO", "NA", "ZA", "CV", "ST",
            "SO", "KE", "TZ", "MZ", "MG", "KM", "MU", "SC", "DJ", "ER",
        ],
        "explorer-sahara-savanna": northAfrica
            .union(westAfrica).union(middleAfrica).union(eastAfrica).union(southernAfrica),
        "explorer-red-sea-shores": ["EG", "SD", "ER", "DJ", "SA", "YE"],
        "explorer-nile-euphrates": ["EG", "SD", "SS", "UG", "TR", "SY", "IQ"],
        "explorer-three-seas": [
            "TR", "CY", "SY", "LB", "IL", "PS", "EG", "SD", "ER", "DJ",
            "SA", "YE", "IR", "IQ", "KW", "BH", "QA", "AE", "OM",
        ],
        "explorer-polynesian-triangle": ["US", "NZ", "CL"],
    ]

    static let continentsByID: [String: Set<String>] = [
        "explorer-guianas": ["SA"],
        "explorer-equator-patagonia": ["SA"],
        "explorer-south-two-oceans": ["SA"],
        "explorer-amazon-andes": ["SA"],
        "explorer-gulf-trifecta": ["NA"],
        "explorer-greater-antilles": ["NA"],
        "explorer-caribbean-constellation": ["NA"],
        "explorer-two-gulfs": ["NA", "AS"],
        "explorer-african-compass": ["AF"],
        "explorer-africa-two-oceans": ["AF"],
        "explorer-sahara-savanna": ["AF"],
        "explorer-island-africa": ["AF"],
        "explorer-arabian-seven": ["AS"],
        "explorer-red-sea-shores": ["AF", "AS"],
        "explorer-nile-euphrates": ["AF", "AS"],
        "explorer-three-seas": ["AF", "AS"],
        "explorer-tasman": ["OC"],
        "explorer-melanesia": ["OC"],
        "explorer-micronesia": ["OC"],
        "explorer-polynesian-triangle": ["NA", "SA", "OC"],
    ]

    static func evaluate(_ rawInput: AchievementExplorerInput) -> AchievementExplorerSnapshot {
        Log.measure("achievements.explorer.compute") {
            evaluateImpl(rawInput)
        }
    }

    static func mergedMetrics(_ lhs: [String: AchievementExplorerMetric],
                              _ rhs: [String: AchievementExplorerMetric]) -> [String: AchievementExplorerMetric] {
        var result = lhs
        for (id, value) in rhs {
            guard let old = result[id] else {
                result[id] = value
                continue
            }
            let dates = [old.reachedAt, value.reachedAt].compactMap { $0 }
            result[id] = AchievementExplorerMetric(
                progress: max(old.progress, value.progress),
                reachedAt: dates.min())
        }
        return result
    }

    private static func evaluateImpl(_ rawInput: AchievementExplorerInput) -> AchievementExplorerSnapshot {
        let countries = Set(rawInput.countries.map(normalizedCountry))
        let points = rawInput.points.filter {
            (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude)
        }
        var countryDates: [String: AchievementEvidenceDateRange] = [:]
        for (iso, range) in rawInput.countryDates {
            countryDates[normalizedCountry(iso), default: .init()].include(range)
        }
        for point in points {
            guard let iso = point.countryISO2.map(normalizedCountry), !iso.isEmpty else { continue }
            countryDates[iso, default: .init()].include(point.date)
        }

        var metrics: [String: AchievementExplorerMetric] = [:]
        func put(_ id: String, _ progress: Int, _ date: Date? = nil) {
            metrics[id] = AchievementExplorerMetric(progress: max(0, progress), reachedAt: date)
        }

        // MARK: Global coordinate discoveries

        var north: Date?, south: Date?, east: Date?, west: Date?
        var quadrants: [String: Date?] = [:]
        var polar: Date?
        var clockBands: [Int: Date?] = [:]
        var equatorCountries: [String: Date?] = [:]
        var cancer: Date?, capricorn: Date?
        for point in points {
            if point.latitude >= 0 { north = earlier(north, point.date) }
            if point.latitude < 0 { south = earlier(south, point.date) }
            if point.longitude >= 0 { east = earlier(east, point.date) }
            if point.longitude < 0 { west = earlier(west, point.date) }
            let quadrant = "\(point.latitude >= 0 ? "n" : "s")\(point.longitude >= 0 ? "e" : "w")"
            quadrants[quadrant] = .some(earlier(quadrants[quadrant] ?? nil, point.date))
            if abs(point.latitude) >= 66.56 { polar = earlier(polar, point.date) }
            let band = min(23, max(0, Int(floor((point.longitude + 180) / 15))))
            clockBands[band] = .some(earlier(clockBands[band] ?? nil, point.date))
            if abs(point.latitude) <= 5,
               let iso = point.countryISO2.map(normalizedCountry), !iso.isEmpty {
                equatorCountries[iso] = .some(earlier(equatorCountries[iso] ?? nil, point.date))
            }
            if abs(point.latitude - 23.4366) <= 2.25 { cancer = earlier(cancer, point.date) }
            if abs(point.latitude + 23.4366) <= 2.25 { capricorn = earlier(capricorn, point.date) }
        }
        let northSeen = points.contains { $0.latitude >= 0 }
        let southSeen = points.contains { $0.latitude < 0 }
        put("explorer-line-crosser", [northSeen, southSeen].filter { $0 }.count,
            northSeen && southSeen ? latest([north, south]) : nil)
        let eastSeen = points.contains { $0.longitude >= 0 }
        let westSeen = points.contains { $0.longitude < 0 }
        put("explorer-prime-time", [eastSeen, westSeen].filter { $0 }.count,
            eastSeen && westSeen ? latest([east, west]) : nil)
        put("explorer-four-hemispheres", quadrants.count,
            quadrants.count >= 4 ? latest(Array(quadrants.values)) : nil)
        put("explorer-polar", polar != nil || points.contains { abs($0.latitude) >= 66.56 } ? 1 : 0, polar)
        put("explorer-around-clock", clockBands.count,
            dateForThreshold(clockBands.values, target: 12))
        put("explorer-equator-collector", equatorCountries.count,
            dateForThreshold(equatorCountries.values, target: 3))
        let cancerSeen = points.contains { abs($0.latitude - 23.4366) <= 2.25 }
        let capricornSeen = points.contains { abs($0.latitude + 23.4366) <= 2.25 }
        put("explorer-tropic-to-tropic", [cancerSeen, capricornSeen].filter { $0 }.count,
            cancerSeen && capricornSeen ? latest([cancer, capricorn]) : nil)

        let distanceResult = maximumDistance(points)
        put("explorer-long-way", Int(distanceResult.kilometers.rounded(.down)),
            distanceResult.kilometers >= 10_000 ? distanceResult.reachedAt : nil)
        put("explorer-antipodes", Int(distanceResult.kilometers.rounded(.down)),
            distanceResult.kilometers >= 18_000 ? distanceResult.reachedAt : nil)

        let route = chronologicalDistance(points)
        put("explorer-around-world", Int(route.kilometers.rounded(.down)), route.reachedAt)

        // MARK: Time and photo discoveries

        var longestCountryYears = 0
        var returnDate: Date?
        var allDates: [Date] = points.compactMap(\.date)
        for range in countryDates.values {
            if let first = range.first { allDates.append(first) }
            if let last = range.last { allDates.append(last) }
            guard let first = range.first, let last = range.last else { continue }
            let years = completedYears(from: first, to: last)
            if years > longestCountryYears {
                longestCountryYears = years
                returnDate = years >= 5 ? last : nil
            } else if years == longestCountryYears, years >= 5 {
                returnDate = earlier(returnDate, last)
            }
        }
        put("explorer-return-ticket", longestCountryYears, returnDate)
        if let first = allDates.min(), let last = allDates.max() {
            let years = completedYears(from: first, to: last)
            put("explorer-decade", years, years >= 10 ? last : nil)
        } else {
            put("explorer-decade", 0)
        }

        let photoPoints = points.filter(\.isPhoto)
        let seasonResult = maximumSeasons(photoPoints)
        put("explorer-four-seasons", seasonResult.count, seasonResult.reachedAt)
        let thenNow = maximumYearSpan(photoPoints)
        put("explorer-then-now", thenNow.years, thenNow.reachedAt)

        let lowPhotos = photoPoints.filter { ($0.altitudeMeters ?? .infinity) < 50 }
        let highPhotos = photoPoints.filter { ($0.altitudeMeters ?? -.infinity) > 3_000 }
        put("explorer-sea-summit", [!lowPhotos.isEmpty, !highPhotos.isEmpty].filter { $0 }.count,
            !lowPhotos.isEmpty && !highPhotos.isEmpty
                ? latest([lowPhotos.compactMap(\.date).min(), highPhotos.compactMap(\.date).min()])
                : nil)

        var goldenCountries: [String: Date?] = [:]
        var blueCountries: [String: Date?] = [:]
        var nightCities: [String: Date?] = [:]
        for point in photoPoints {
            let light = lightBand(point)
            if let iso = point.countryISO2.map(normalizedCountry), !iso.isEmpty {
                if light == .golden {
                    goldenCountries[iso] = .some(earlier(goldenCountries[iso] ?? nil, point.date))
                } else if light == .blue {
                    blueCountries[iso] = .some(earlier(blueCountries[iso] ?? nil, point.date))
                }
            }
            if light == .night, let city = point.cityID, !city.isEmpty {
                nightCities[city] = .some(earlier(nightCities[city] ?? nil, point.date))
            }
        }
        put("explorer-golden", goldenCountries.count,
            dateForThreshold(goldenCountries.values, target: 5))
        put("explorer-blue-hour", blueCountries.count,
            dateForThreshold(blueCountries.values, target: 5))
        put("explorer-night-owl", nightCities.count,
            dateForThreshold(nightCities.values, target: 10))

        var reachedMegacities: [Int: Date?] = [:]
        for (index, city) in megacities.enumerated() {
            let hits = points.filter {
                distanceKm($0.latitude, $0.longitude, city.latitude, city.longitude) <= city.radiusKm
            }
            if !hits.isEmpty {
                reachedMegacities[index] = .some(hits.compactMap(\.date).min())
            }
        }
        put("explorer-megacity", reachedMegacities.count,
            dateForThreshold(reachedMegacities.values, target: 5))

        let leapDates = points.compactMap(\.date).filter(isLeapDay)
        put("explorer-leap-day", leapDates.isEmpty ? 0 : 1, leapDates.min())

        // MARK: South America

        putCountrySet("explorer-guianas", required: ["GY", "SR", "GF"], target: 3,
                      countries: countries, dates: countryDates, put: put)

        let southAmerican = Set(["AR", "BO", "BR", "CL", "CO", "EC", "FK", "GF", "GY",
                                 "PE", "PY", "SR", "UY", "VE"])
        let southPoints = points.filter {
            guard let iso = $0.countryISO2.map(normalizedCountry) else { return false }
            return southAmerican.contains(iso)
        }
        let equatorSouthAmerica = southPoints.filter { abs($0.latitude) <= 2 }
        let patagonia = southPoints.filter { $0.latitude <= -45 }
        put("explorer-equator-patagonia",
            [!equatorSouthAmerica.isEmpty, !patagonia.isEmpty].filter { $0 }.count,
            !equatorSouthAmerica.isEmpty && !patagonia.isEmpty
                ? latest([equatorSouthAmerica.compactMap(\.date).min(), patagonia.compactMap(\.date).min()])
                : nil)

        putBinaryGeography("explorer-south-two-oceans", points: southPoints,
                           first: isSouthAmericanPacific, second: isSouthAmericanAtlantic, put: put)
        putBinaryGeography("explorer-amazon-andes", points: southPoints,
                           first: isAmazon, second: isHighAndes, put: put)

        // MARK: Gulf and Caribbean

        var gulfCountries: [String: Date?] = [:]
        for point in points where isAmericanGulf(point) {
            if let iso = point.countryISO2.map(normalizedCountry), ["US", "MX", "CU"].contains(iso) {
                gulfCountries[iso] = .some(earlier(gulfCountries[iso] ?? nil, point.date))
            }
        }
        put("explorer-gulf-trifecta", gulfCountries.count,
            dateForThreshold(gulfCountries.values, target: 3))

        let antilles = componentDates(
            components: [
                "cuba": ["CU"], "jamaica": ["JM"], "hispaniola": ["HT", "DO"], "puertoRico": ["PR"],
            ],
            countries: countries, dates: countryDates)
        put("explorer-greater-antilles", antilles.count,
            dateForThreshold(antilles.values, target: 4))
        putCountrySet("explorer-caribbean-constellation", required: caribbeanCountries, target: 5,
                      countries: countries, dates: countryDates, put: put)
        putBinaryGeography("explorer-two-gulfs", points: points,
                           first: isAmericanGulf, second: isPersianGulf, put: put)

        // MARK: Africa

        let africanRegions: [String: Set<String>] = [
            "north": northAfrica, "west": westAfrica, "middle": middleAfrica,
            "east": eastAfrica, "south": southernAfrica,
        ]
        let africaComponents = componentDates(components: africanRegions, countries: countries, dates: countryDates)
        put("explorer-african-compass", africaComponents.count,
            dateForThreshold(africaComponents.values, target: 5))
        putBinaryGeography("explorer-africa-two-oceans", points: points,
                           first: isAfricanAtlantic, second: isAfricanIndian, put: put)
        putBinaryGeography("explorer-sahara-savanna", points: points,
                           first: isSahara, second: isAfricanSavanna, put: put)
        putCountrySet("explorer-island-africa", required: ["CV", "ST", "KM", "MG", "MU", "SC"],
                      target: 3, countries: countries, dates: countryDates, put: put)

        // MARK: Middle East

        putCountrySet("explorer-arabian-seven", required: ["BH", "KW", "OM", "QA", "SA", "AE", "YE"],
                      target: 7, countries: countries, dates: countryDates, put: put)
        putBinaryGeography("explorer-red-sea-shores", points: points,
                           first: isRedSeaAfricanShore, second: isRedSeaAsianShore, put: put)
        putBinaryGeography("explorer-nile-euphrates", points: points,
                           first: isNearNile, second: isNearEuphrates, put: put)
        let threeSeas = [
            earliestMatching(points, isEasternMediterranean),
            earliestMatching(points, isRedSea),
            earliestMatching(points, isPersianGulf),
        ]
        let seaProgress = [
            points.contains(where: isEasternMediterranean),
            points.contains(where: isRedSea),
            points.contains(where: isPersianGulf),
        ].filter { $0 }.count
        put("explorer-three-seas", seaProgress, seaProgress >= 3 ? latest(threeSeas) : nil)

        // MARK: Oceania

        putCountrySet("explorer-tasman", required: ["AU", "NZ"], target: 2,
                      countries: countries, dates: countryDates, put: put)
        putCountrySet("explorer-melanesia", required: ["FJ", "PG", "SB", "VU"], target: 3,
                      countries: countries, dates: countryDates, put: put)
        putCountrySet("explorer-micronesia", required: ["FM", "KI", "MH", "NR", "PW"], target: 3,
                      countries: countries, dates: countryDates, put: put)

        var polynesian: [String: Date?] = [:]
        if countries.contains("NZ") {
            polynesian["aotearoa"] = .some(countryDates["NZ"]?.first)
        }
        let hawaii = points.filter(isHawaii)
        if !hawaii.isEmpty { polynesian["hawaii"] = .some(hawaii.compactMap(\.date).min()) }
        let rapaNui = points.filter(isRapaNui)
        if !rapaNui.isEmpty { polynesian["rapaNui"] = .some(rapaNui.compactMap(\.date).min()) }
        put("explorer-polynesian-triangle", polynesian.count,
            dateForThreshold(polynesian.values, target: 3))

        for id in ids where metrics[id] == nil { put(id, 0) }
        return AchievementExplorerSnapshot(
            version: AchievementExplorerSnapshot.currentVersion,
            metrics: metrics,
            calculatedAt: .now)
    }

    // MARK: Country and component helpers

    private static func putCountrySet(
        _ id: String,
        required: Set<String>,
        target: Int,
        countries: Set<String>,
        dates: [String: AchievementEvidenceDateRange],
        put: (String, Int, Date?) -> Void
    ) {
        let reached = required.intersection(countries)
        let reachedDates = reached.map { dates[$0]?.first }
        put(id, reached.count, reached.count >= target ? dateForThreshold(reachedDates, target: target) : nil)
    }

    private static func componentDates(
        components: [String: Set<String>],
        countries: Set<String>,
        dates: [String: AchievementEvidenceDateRange]
    ) -> [String: Date?] {
        var result: [String: Date?] = [:]
        for (name, members) in components {
            let reached = members.intersection(countries)
            guard !reached.isEmpty else { continue }
            result[name] = .some(reached.compactMap { dates[$0]?.first }.min())
        }
        return result
    }

    private static func putBinaryGeography(
        _ id: String,
        points: [AchievementEvidencePoint],
        first: (AchievementEvidencePoint) -> Bool,
        second: (AchievementEvidencePoint) -> Bool,
        put: (String, Int, Date?) -> Void
    ) {
        let firstSeen = points.contains(where: first)
        let secondSeen = points.contains(where: second)
        put(id, [firstSeen, secondSeen].filter { $0 }.count,
            firstSeen && secondSeen
                ? latest([earliestMatching(points, first), earliestMatching(points, second)])
                : nil)
    }

    private static func earliestMatching(_ points: [AchievementEvidencePoint],
                                         _ predicate: (AchievementEvidencePoint) -> Bool) -> Date? {
        points.lazy.filter(predicate).compactMap(\.date).min()
    }

    // MARK: Time and distance helpers

    private static func earlier(_ lhs: Date?, _ rhs: Date?) -> Date? {
        switch (lhs, rhs) {
        case let (l?, r?): min(l, r)
        case let (l?, nil): l
        case let (nil, r?): r
        case (nil, nil): nil
        }
    }

    private static func latest(_ dates: [Date?]) -> Date? {
        let values = dates.compactMap { $0 }
        guard values.count == dates.count else { return nil }
        return values.max()
    }

    private static func dateForThreshold<S: Sequence>(_ dates: S, target: Int) -> Date?
    where S.Element == Date? {
        let values = dates.compactMap { $0 }.sorted()
        guard target > 0, values.count >= target else { return nil }
        return values[target - 1]
    }

    private static func completedYears(from first: Date, to last: Date) -> Int {
        guard last >= first else { return 0 }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return max(0, calendar.dateComponents([.year], from: first, to: last).year ?? 0)
    }

    private static func isLeapDay(_ date: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.component(.month, from: date) == 2 && calendar.component(.day, from: date) == 29
    }

    private static func maximumDistance(_ points: [AchievementEvidencePoint])
        -> (kilometers: Double, reachedAt: Date?) {
        let unique = uniqueCoordinates(points, cellDegrees: 0.5)
        guard unique.count > 1 else { return (0, nil) }
        var candidateIndices = Set<Int>()
        if let minLat = unique.indices.min(by: { unique[$0].latitude < unique[$1].latitude }) {
            candidateIndices.insert(minLat)
        }
        if let maxLat = unique.indices.max(by: { unique[$0].latitude < unique[$1].latitude }) {
            candidateIndices.insert(maxLat)
        }
        if let minLon = unique.indices.min(by: { unique[$0].longitude < unique[$1].longitude }) {
            candidateIndices.insert(minLon)
        }
        if let maxLon = unique.indices.max(by: { unique[$0].longitude < unique[$1].longitude }) {
            candidateIndices.insert(maxLon)
        }
        candidateIndices.insert(0)

        var cursor = 0
        for _ in 0..<4 {
            var farthest = cursor
            var farthestDistance = -1.0
            for index in unique.indices {
                let d = distanceKm(unique[cursor], unique[index])
                if d > farthestDistance {
                    farthestDistance = d
                    farthest = index
                }
            }
            candidateIndices.insert(farthest)
            cursor = farthest
        }

        var best = 0.0
        var date: Date?
        for candidate in candidateIndices {
            for index in unique.indices {
                let distance = distanceKm(unique[candidate], unique[index])
                guard distance > best else { continue }
                best = distance
                date = latest([unique[candidate].date, unique[index].date])
            }
        }
        return (best, date)
    }

    private static func chronologicalDistance(_ points: [AchievementEvidencePoint])
        -> (kilometers: Double, reachedAt: Date?) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let dated = points.compactMap { point -> (AchievementEvidencePoint, Date)? in
            guard let date = point.date else { return nil }
            return (point, date)
        }.sorted {
            if $0.1 != $1.1 { return $0.1 < $1.1 }
            if $0.0.latitude != $1.0.latitude { return $0.0.latitude < $1.0.latitude }
            return $0.0.longitude < $1.0.longitude
        }

        var route: [(AchievementEvidencePoint, Date)] = []
        var seen = Set<String>()
        for value in dated {
            let day = calendar.startOfDay(for: value.1).timeIntervalSince1970
            let x = Int(floor(value.0.longitude / 0.25))
            let y = Int(floor(value.0.latitude / 0.25))
            let key = "\(Int(day)):\(x):\(y)"
            if seen.insert(key).inserted { route.append(value) }
        }
        guard route.count > 1 else { return (0, nil) }
        var total = 0.0
        var reachedAt: Date?
        for index in 1..<route.count {
            let leg = distanceKm(route[index - 1].0, route[index].0)
            guard leg >= 25 else { continue }
            total += leg
            if reachedAt == nil, total >= 40_030 { reachedAt = route[index].1 }
        }
        return (total, reachedAt)
    }

    private static func maximumSeasons(_ points: [AchievementEvidencePoint])
        -> (count: Int, reachedAt: Date?) {
        var cells: [String: [Int: Date?]] = [:]
        for point in points {
            guard let date = point.date else { continue }
            let key = coordinateCell(point, degrees: 0.05)
            let season = seasonIndex(date: date, southern: point.latitude < 0)
            cells[key, default: [:]][season] = earlier(cells[key]?[season] ?? nil, date)
        }
        var best = 0
        var reachedAt: Date?
        for seasons in cells.values {
            if seasons.count > best {
                best = seasons.count
                reachedAt = seasons.count >= 4 ? latest(Array(seasons.values)) : nil
            } else if seasons.count == best, seasons.count >= 4 {
                reachedAt = earlier(reachedAt, latest(Array(seasons.values)))
            }
        }
        return (best, reachedAt)
    }

    private static func maximumYearSpan(_ points: [AchievementEvidencePoint])
        -> (years: Int, reachedAt: Date?) {
        var ranges: [String: AchievementEvidenceDateRange] = [:]
        for point in points {
            guard let date = point.date else { continue }
            ranges[coordinateCell(point, degrees: 0.05), default: .init()].include(date)
        }
        var best = 0
        var reachedAt: Date?
        for range in ranges.values {
            guard let first = range.first, let last = range.last else { continue }
            let years = completedYears(from: first, to: last)
            if years > best {
                best = years
                reachedAt = years >= 10 ? last : nil
            } else if years == best, years >= 10 {
                reachedAt = earlier(reachedAt, last)
            }
        }
        return (best, reachedAt)
    }

    private static func seasonIndex(date: Date, southern: Bool) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let northern = ((calendar.component(.month, from: date) % 12) / 3)
        return southern ? (northern + 2) % 4 : northern
    }

    private static func uniqueCoordinates(_ points: [AchievementEvidencePoint],
                                          cellDegrees: Double) -> [AchievementEvidencePoint] {
        var result: [String: AchievementEvidencePoint] = [:]
        for point in points {
            let key = coordinateCell(point, degrees: cellDegrees)
            if let old = result[key] {
                if let date = point.date, old.date == nil || date < old.date! { result[key] = point }
            } else {
                result[key] = point
            }
        }
        return Array(result.values)
    }

    private static func coordinateCell(_ point: AchievementEvidencePoint, degrees: Double) -> String {
        "\(Int(floor(point.latitude / degrees))):\(Int(floor(point.longitude / degrees)))"
    }

    private static func distanceKm(_ lhs: AchievementEvidencePoint,
                                   _ rhs: AchievementEvidencePoint) -> Double {
        distanceKm(lhs.latitude, lhs.longitude, rhs.latitude, rhs.longitude)
    }

    private static func distanceKm(_ lat1: Double, _ lon1: Double,
                                   _ lat2: Double, _ lon2: Double) -> Double {
        let p1 = lat1 * .pi / 180
        let p2 = lat2 * .pi / 180
        let dLat = (lat2 - lat1) * .pi / 180
        var deltaLon = lon2 - lon1
        while deltaLon > 180 { deltaLon -= 360 }
        while deltaLon < -180 { deltaLon += 360 }
        let dLon = deltaLon * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(p1) * cos(p2) * sin(dLon / 2) * sin(dLon / 2)
        return 6_371.0088 * 2 * atan2(sqrt(a), sqrt(max(0, 1 - a)))
    }

    private enum LightBand { case day, golden, blue, night, unknown }

    private static func lightBand(_ point: AchievementEvidencePoint) -> LightBand {
        guard let date = point.date else { return .unknown }
        let elevation = SunPosition.elevation(
            lat: point.latitude, lon: point.longitude, at: date)
        switch elevation {
        case 6...: return .day
        case -4..<6: return .golden
        case -8 ..< -4: return .blue
        default: return .night
        }
    }

    // MARK: Geographic masks

    private static func normalizedCountry(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private static func country(_ point: AchievementEvidencePoint, isIn set: Set<String>) -> Bool {
        guard let iso = point.countryISO2.map(normalizedCountry) else { return false }
        return set.contains(iso)
    }

    private static func isSouthAmericanPacific(_ point: AchievementEvidencePoint) -> Bool {
        guard let iso = point.countryISO2.map(normalizedCountry) else { return false }
        switch iso {
        case "CO": return point.longitude <= -76
        case "EC": return point.longitude <= -78
        case "PE": return point.longitude <= -76
        case "CL": return point.longitude <= -70
        default: return false
        }
    }

    private static func isSouthAmericanAtlantic(_ point: AchievementEvidencePoint) -> Bool {
        guard let iso = point.countryISO2.map(normalizedCountry) else { return false }
        switch iso {
        case "VE", "GY", "SR", "GF", "UY": return true
        case "BR": return point.longitude >= -52
        case "AR": return point.longitude >= -65
        default: return false
        }
    }

    private static func isAmazon(_ point: AchievementEvidencePoint) -> Bool {
        let countries: Set<String> = ["BR", "BO", "PE", "EC", "CO", "VE", "GY", "SR", "GF"]
        return country(point, isIn: countries)
            && (-18...8).contains(point.latitude)
            && (-81 ... -43).contains(point.longitude)
    }

    private static func isHighAndes(_ point: AchievementEvidencePoint) -> Bool {
        let countries: Set<String> = ["VE", "CO", "EC", "PE", "BO", "CL", "AR"]
        return country(point, isIn: countries)
            && (-56...12).contains(point.latitude)
            && (-82 ... -64).contains(point.longitude)
            && (point.altitudeMeters ?? -.infinity) >= 2_500
    }

    private static func isAmericanGulf(_ point: AchievementEvidencePoint) -> Bool {
        guard let iso = point.countryISO2.map(normalizedCountry) else { return false }
        switch iso {
        case "US":
            return (25...31.5).contains(point.latitude) && (-98.5 ... -81).contains(point.longitude)
        case "MX":
            return (18...26.5).contains(point.latitude) && (-98 ... -86).contains(point.longitude)
        case "CU":
            return (19.5...23.5).contains(point.latitude) && (-85 ... -74).contains(point.longitude)
        default:
            return false
        }
    }

    private static func isPersianGulf(_ point: AchievementEvidencePoint) -> Bool {
        let countries: Set<String> = ["IR", "IQ", "KW", "SA", "BH", "QA", "AE", "OM"]
        return country(point, isIn: countries)
            && (23...31.5).contains(point.latitude)
            && (47...57).contains(point.longitude)
    }

    private static func isAfricanAtlantic(_ point: AchievementEvidencePoint) -> Bool {
        let countries: Set<String> = [
            "MA", "EH", "MR", "SN", "GM", "GW", "GN", "SL", "LR", "CI", "GH", "TG",
            "BJ", "NG", "CM", "GQ", "GA", "CG", "CD", "AO", "NA", "ZA", "CV", "ST",
        ]
        guard country(point, isIn: countries) else { return false }
        if normalizedCountry(point.countryISO2 ?? "") == "ZA" { return point.longitude < 21 }
        return true
    }

    private static func isAfricanIndian(_ point: AchievementEvidencePoint) -> Bool {
        let countries: Set<String> = [
            "SO", "KE", "TZ", "MZ", "ZA", "MG", "KM", "MU", "SC", "DJ", "ER",
        ]
        guard country(point, isIn: countries) else { return false }
        if normalizedCountry(point.countryISO2 ?? "") == "ZA" { return point.longitude > 25 }
        return true
    }

    private static func isSahara(_ point: AchievementEvidencePoint) -> Bool {
        let countries: Set<String> = ["MA", "EH", "DZ", "TN", "LY", "EG", "MR", "ML", "NE", "TD", "SD"]
        return country(point, isIn: countries)
            && (15...34).contains(point.latitude)
            && (-18...40).contains(point.longitude)
    }

    private static func isAfricanSavanna(_ point: AchievementEvidencePoint) -> Bool {
        let countries = westAfrica.union(middleAfrica).union(eastAfrica).union(southernAfrica)
        guard country(point, isIn: countries) else { return false }
        let northernBelt = (4...16).contains(point.latitude) && (-18...45).contains(point.longitude)
        let southernBelt = (-26 ... -8).contains(point.latitude) && (14...42).contains(point.longitude)
        return northernBelt || southernBelt
    }

    private static func isRedSeaAfricanShore(_ point: AchievementEvidencePoint) -> Bool {
        country(point, isIn: ["EG", "SD", "ER", "DJ"])
            && (11...30).contains(point.latitude)
            && (31...44).contains(point.longitude)
    }

    private static func isRedSeaAsianShore(_ point: AchievementEvidencePoint) -> Bool {
        country(point, isIn: ["SA", "YE"])
            && (12...30).contains(point.latitude)
            && (36...44.5).contains(point.longitude)
    }

    private static func isRedSea(_ point: AchievementEvidencePoint) -> Bool {
        isRedSeaAfricanShore(point) || isRedSeaAsianShore(point)
    }

    private static func isEasternMediterranean(_ point: AchievementEvidencePoint) -> Bool {
        country(point, isIn: ["TR", "CY", "SY", "LB", "IL", "PS", "EG"])
            && (28...38).contains(point.latitude)
            && (25...37).contains(point.longitude)
    }

    private static func isNearNile(_ point: AchievementEvidencePoint) -> Bool {
        nearAny(point, coordinates: nileWaypoints, kilometers: 170)
    }

    private static func isNearEuphrates(_ point: AchievementEvidencePoint) -> Bool {
        nearAny(point, coordinates: euphratesWaypoints, kilometers: 170)
    }

    private static func nearAny(_ point: AchievementEvidencePoint,
                                coordinates: [(Double, Double)], kilometers: Double) -> Bool {
        coordinates.contains {
            distanceKm(point.latitude, point.longitude, $0.0, $0.1) <= kilometers
        }
    }

    private static func isHawaii(_ point: AchievementEvidencePoint) -> Bool {
        if point.regionCode?.uppercased().hasPrefix("US.HI") == true { return true }
        return country(point, isIn: ["US"])
            && (18...23).contains(point.latitude)
            && (-161 ... -154).contains(point.longitude)
    }

    private static func isRapaNui(_ point: AchievementEvidencePoint) -> Bool {
        country(point, isIn: ["CL"])
            && (-28 ... -26).contains(point.latitude)
            && (-110 ... -108).contains(point.longitude)
    }

    // MARK: Static geography

    private static let caribbeanCountries: Set<String> = [
        "AG", "AI", "AW", "BB", "BL", "BQ", "BS", "CU", "CW", "DM", "DO", "GD",
        "GP", "HT", "JM", "KN", "KY", "LC", "MF", "MQ", "MS", "PR", "SX", "TC",
        "TT", "VC", "VG", "VI",
    ]

    private static let northAfrica: Set<String> = ["DZ", "EG", "LY", "MA", "SD", "TN", "EH"]
    private static let westAfrica: Set<String> = [
        "BJ", "BF", "CV", "CI", "GM", "GH", "GN", "GW", "LR", "ML", "MR", "NE",
        "NG", "SN", "SL", "TG",
    ]
    private static let middleAfrica: Set<String> = ["AO", "CM", "CF", "TD", "CG", "CD", "GQ", "GA", "ST"]
    private static let eastAfrica: Set<String> = [
        "BI", "KM", "DJ", "ER", "ET", "KE", "MG", "MW", "MU", "MZ", "RW", "SC",
        "SO", "SS", "TZ", "UG", "ZM", "ZW",
    ]
    private static let southernAfrica: Set<String> = ["BW", "SZ", "LS", "NA", "ZA"]

    private static let nileWaypoints: [(Double, Double)] = [
        (31.2, 30.0), (30.0, 31.2), (26.2, 32.7), (24.1, 32.9), (19.6, 30.4),
        (15.6, 32.5), (12.0, 31.0), (9.5, 31.6), (2.0, 32.0), (0.3, 33.0),
    ]
    private static let euphratesWaypoints: [(Double, Double)] = [
        (38.5, 38.0), (37.0, 38.0), (35.1, 40.4), (34.5, 41.0),
        (33.3, 44.3), (32.0, 45.5), (31.0, 47.4),
    ]

    private struct Megacity {
        let latitude: Double
        let longitude: Double
        let radiusKm: Double
    }

    /// UN-style urban agglomerations at or above roughly ten million residents. Generous radii
    /// cover the full urban area instead of requiring a photo at one city-center coordinate.
    private static let megacities: [Megacity] = [
        .init(latitude: 35.68, longitude: 139.69, radiusKm: 85),   // Tokyo
        .init(latitude: 28.61, longitude: 77.21, radiusKm: 85),    // Delhi
        .init(latitude: 31.23, longitude: 121.47, radiusKm: 80),   // Shanghai
        .init(latitude: 23.81, longitude: 90.41, radiusKm: 75),    // Dhaka
        .init(latitude: 30.04, longitude: 31.24, radiusKm: 75),    // Cairo
        .init(latitude: -23.55, longitude: -46.63, radiusKm: 80),  // Sao Paulo
        .init(latitude: 19.43, longitude: -99.13, radiusKm: 80),   // Mexico City
        .init(latitude: 39.90, longitude: 116.41, radiusKm: 85),   // Beijing
        .init(latitude: 19.08, longitude: 72.88, radiusKm: 75),    // Mumbai
        .init(latitude: 34.69, longitude: 135.50, radiusKm: 75),   // Osaka
        .init(latitude: 24.86, longitude: 67.01, radiusKm: 75),    // Karachi
        .init(latitude: 29.56, longitude: 106.55, radiusKm: 90),   // Chongqing
        .init(latitude: 41.01, longitude: 28.98, radiusKm: 75),    // Istanbul
        .init(latitude: -34.60, longitude: -58.38, radiusKm: 75),  // Buenos Aires
        .init(latitude: 22.57, longitude: 88.36, radiusKm: 75),    // Kolkata
        .init(latitude: -4.33, longitude: 15.31, radiusKm: 70),    // Kinshasa
        .init(latitude: 6.52, longitude: 3.38, radiusKm: 80),      // Lagos
        .init(latitude: 14.60, longitude: 120.98, radiusKm: 75),   // Manila
        .init(latitude: 23.13, longitude: 113.26, radiusKm: 85),   // Guangzhou
        .init(latitude: -6.21, longitude: 106.85, radiusKm: 80),   // Jakarta
        .init(latitude: 31.55, longitude: 74.34, radiusKm: 70),    // Lahore
        .init(latitude: 12.97, longitude: 77.59, radiusKm: 75),    // Bengaluru
        .init(latitude: 22.54, longitude: 114.06, radiusKm: 65),   // Shenzhen
        .init(latitude: 55.76, longitude: 37.62, radiusKm: 75),    // Moscow
        .init(latitude: 13.08, longitude: 80.27, radiusKm: 70),    // Chennai
        .init(latitude: 4.71, longitude: -74.07, radiusKm: 70),    // Bogota
        .init(latitude: 48.86, longitude: 2.35, radiusKm: 75),     // Paris
        .init(latitude: -12.05, longitude: -77.04, radiusKm: 70),  // Lima
        .init(latitude: 13.76, longitude: 100.50, radiusKm: 75),   // Bangkok
        .init(latitude: 17.39, longitude: 78.49, radiusKm: 70),    // Hyderabad
        .init(latitude: 37.57, longitude: 126.98, radiusKm: 75),   // Seoul
        .init(latitude: -22.91, longitude: -43.17, radiusKm: 75),  // Rio de Janeiro
        .init(latitude: -8.84, longitude: 13.23, radiusKm: 65),    // Luanda
    ]

}

#if !APPCLIP
extension AchievementExplorerEngine {
    #if !os(tvOS)
    static func addingLocalPhotos(to input: AchievementExplorerInput) -> AchievementExplorerInput {
        addingPhotos(PhotoMetadataStore.sharedViewableSpots(), to: input)
    }
    #endif
    /// Resolve the filtered local photo cache into value evidence off-main. Coordinate resolution
    /// is memoized by a roughly 5 km cell so a dense library does not repeat polygon/city queries
    /// for every asset.
    static func addingPhotos(_ spots: [(id: String, meta: PhotoMeta)], to input: AchievementExplorerInput) -> AchievementExplorerInput {
        var result = input
        result.points.reserveCapacity(result.points.count + spots.count)
        let geometry = CountryGeometryStore.shared
        let gazetteer = GazetteerService.shared

        struct Resolution {
            var countryISO2: String?
            var cityID: String?
        }
        var resolvedCells: [Int64: Resolution] = [:]
        resolvedCells.reserveCapacity(min(spots.count, 50_000))

        for (_, meta) in spots {
            if Task.isCancelled { return result }
            let latCell = Int64(floor((meta.lat + 90) * 20))
            let lonCell = Int64(floor((meta.lon + 180) * 20))
            let key = latCell * 10_000 + lonCell
            let resolution: Resolution
            if let cached = resolvedCells[key] {
                resolution = cached
            } else {
                let country = geometry.countryISO2Containing(lat: meta.lat, lon: meta.lon)?.uppercased()
                let city = gazetteer.nearestCity(lat: meta.lat, lon: meta.lon)?.rawID
                resolution = Resolution(countryISO2: country, cityID: city)
                resolvedCells[key] = resolution
            }
            let region = (18...23).contains(meta.lat) && (-161 ... -154).contains(meta.lon)
                ? "US.HI" : nil
            result.points.append(AchievementEvidencePoint(
                latitude: meta.lat, longitude: meta.lon,
                countryISO2: resolution.countryISO2, regionCode: region,
                cityID: resolution.cityID, date: meta.date,
                altitudeMeters: meta.altitude, isPhoto: true))
            if let iso = resolution.countryISO2, let date = meta.date {
                result.countryDates[iso, default: .init()].include(date)
            }
        }
        Log.app.info("Achievement evidence resolved off-main: \(spots.count, privacy: .public) photos, \(resolvedCells.count, privacy: .public) cells")
        return result
    }
}
#endif
