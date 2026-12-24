//
//  TravelStats.swift
//  Mapsake
//
//  Fun, shareable statistics derived from the cached photo metadata (altitude, speed, device)
//  plus the user's marks (photo counts, days, continents). Shown in a "Statistics" section on the
//  Profile, and rendered to a shareable card. Pure computation, no UI. iOS/Catalyst only (it reads
//  the PhotoMetadataStore, which is built from PhotoKit).
//

import Foundation
import OSLog

/// One headline statistic: an icon, a big value, a short label, and a caption.
struct TravelStatItem: Identifiable {
    let id = UUID()
    let icon: String
    let value: String
    let label: String
    let caption: String
}

enum TravelStats {
    /// Photos at or above this GPS altitude read as "from the sky" (window-seat shots). Cruising is
    /// ~10 km; 3 km still clears all but the highest peaks, so it leans toward flights.
    nonisolated static let skyAltitudeMeters = 3000.0
    /// Photos at or above this GPS speed read as "in transit" (~47 km/h: a car, train, or plane).
    nonisolated static let transitSpeedMetersPerSec = 13.0

    /// Aggregates from the full photo-metadata cache pass (the only heavy part of the stats).
    nonisolated struct CacheStats: Sendable {
        var sky = 0
        var transit = 0
        var deviceCount = 0
        var photoCount = 0
    }

    /// The full-cache scan (50k+ entries). `nonisolated`: PhotoMetadataStore is thread-safe and
    /// this loop is too heavy for the main actor, so callers run it via Task.detached.
    #if !os(tvOS)
    nonisolated static func computeCacheStats() -> CacheStats {
        computeCacheStats(PhotoMetadataStore.load().values)
    }
    #endif

    nonisolated static func computeCacheStats<C: Collection>(_ metadata: C) -> CacheStats where C.Element == PhotoMeta {
        Log.measure("stats.cache") {
            var stats = CacheStats(photoCount: metadata.count)
            var devices = Set<String>()
            for m in metadata {
                if let a = m.altitude, a >= skyAltitudeMeters { stats.sky += 1 }
                if let s = m.speed, s >= transitSpeedMetersPerSec { stats.transit += 1 }
                if let d = m.device, !d.isEmpty { devices.insert(d) }
            }
            stats.deviceCount = devices.count
            return stats
        }
    }

    @MainActor
    static func compute(_ marks: MarkController, cache: CacheStats) -> [TravelStatItem] {
        Log.measure("stats.compute") { computeImpl(marks, cache) }
    }

    @MainActor
    private static func computeImpl(_ marks: MarkController, _ cache: CacheStats) -> [TravelStatItem] {
        // Most-photographed place: a city if any, else any mark.
        let mostPhotos = marks.marks.filter { $0.kind == .city }.max { $0.photoCount < $1.photoCount }
            ?? marks.marks.max { $0.photoCount < $1.photoCount }
        // Longest single stay (by distinct days present).
        var longest: PlaceMark?
        var longestDays = 0
        for mark in marks.marks {
            let days = mark.daysSpent
            if days > longestDays {
                longest = mark
                longestDays = days
            }
        }
        // Top continent by photos (countries carry the full per-country photo total).
        var byContinent: [String: Int] = [:]
        for m in marks.marks where m.kind == .country {
            if let iso = m.countryISO2, let cc = GazetteerService.shared.continentByISO2[normalizedISO2(iso)] {
                byContinent[cc, default: 0] += m.photoCount
            }
        }
        let topContinent = byContinent.max { $0.value < $1.value }
        let continentNames = GazetteerService.shared.continentNames

        var items: [TravelStatItem] = [
            TravelStatItem(icon: "airplane", value: cache.sky.formatted(),
                           label: String(localized: "From the sky"),
                           caption: String(localized: "photos above \(Int(skyAltitudeMeters).formatted()) m")),
            TravelStatItem(icon: "figure.walk.motion", value: cache.transit.formatted(),
                           label: String(localized: "On the move"),
                           caption: String(localized: "photos in transit")),
            TravelStatItem(icon: "camera.fill", value: cache.deviceCount.formatted(),
                           label: cache.deviceCount == 1
                                ? String(localized: "Camera used") : String(localized: "Cameras used"),
                           caption: String(localized: "distinct devices")),
        ]
        if let mp = mostPhotos, mp.photoCount > 0 {
            items.append(TravelStatItem(
                icon: "photo.stack.fill", value: mp.localizedName,
                label: String(localized: "Most photographed"),
                caption: String(localized: "\(mp.photoCount.formatted()) photos")))
        }
        if let lg = longest {
            items.append(TravelStatItem(
                icon: "calendar", value: String(localized: "\(longestDays) days"),
                label: String(localized: "Longest stay"), caption: lg.localizedName))
        }
        if let tc = topContinent, tc.value > 0 {
            items.append(TravelStatItem(icon: "globe.europe.africa.fill", value: continentNames[tc.key] ?? tc.key,
                                        label: String(localized: "Top continent"),
                                        caption: String(localized: "\(tc.value.formatted()) photos")))
        }
        Log.app.info("Travel stats computed: \(items.count) item(s) from \(cache.photoCount) cached photos")
        return items
    }
}
