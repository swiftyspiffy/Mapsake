//
//  BodyClock.swift
//  Mapsake
//
//  The jet-lag ledger of your life, computed from dated photo metadata and/or dated places.
//  Longitude maps to a nominal hour band (round(lon / 15)); day-to-day band changes are the
//  approximate time-zone crossings the user's travel history supports.
//

import Foundation
import OSLog

nonisolated enum BodyClock {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var cache: (key: UInt64, stats: BodyClockStats)?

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

    static func stats(homeLongitude: Double?, source: PassportInsightSource,
                      addedPlaces: [BodyClockPlace]) async -> BodyClockStats {
        await Task.detached(priority: .utility) {
            compute(homeLongitude: homeLongitude, source: source, addedPlaces: addedPlaces)
        }.value
    }

    #if DEBUG || BENCH
    static func uncachedStatsForBenchmark(
        homeLongitude: Double?, source: PassportInsightSource,
        addedPlaces: [BodyClockPlace],
        photoSpots: [(id: String, meta: PhotoMeta)]? = nil
    ) -> BodyClockStats {
        lock.lock()
        cache = nil
        lock.unlock()
        return compute(homeLongitude: homeLongitude, source: source, addedPlaces: addedPlaces,
                       photoSpotsOverride: photoSpots)
    }
    #endif

    private typealias Sample = BodyClockProjection.Sample

    private static func compute(homeLongitude: Double?, source: PassportInsightSource,
                                addedPlaces: [BodyClockPlace],
                                photoSpotsOverride: [(id: String, meta: PhotoMeta)]? = nil) -> BodyClockStats {
        let metas = source.includesPhotos ? PhotoMetadataStore.load() : [:]
        let key = cacheKey(homeLongitude: homeLongitude, source: source, metas: metas,
                           addedPlaces: addedPlaces)
        lock.lock()
        if let cache, cache.key == key {
            let hit = cache.stats
            lock.unlock()
            return hit
        }
        lock.unlock()

        var samples: [Sample] = []
        if source.includesPhotos {
            samples.reserveCapacity(metas.count + addedPlaces.count)
            for (_, meta) in photoSpotsOverride ?? PhotoMetadataStore.viewableSpots(metas) {
                guard let date = meta.date else { continue }
                samples.append(Sample(date: date, lat: meta.lat, lon: meta.lon,
                                      name: nil, hasExactTime: true))
            }
        }
        if source.includesAddedPlaces {
            for place in addedPlaces {
                for date in place.dates {
                    samples.append(Sample(date: date, lat: place.latitude, lon: place.longitude,
                                          name: place.name, hasExactTime: false))
                }
            }
        }

        let stats = BodyClockProjection.evaluate(homeLongitude: homeLongitude, samples: samples)

        lock.lock()
        cache = (key, stats)
        lock.unlock()
        Log.data.info("BodyClock: \(stats.daysTracked) days, \(stats.zonesCrossed) zones crossed, \(stats.bandsVisited.count) bands, source=\(source.rawValue, privacy: .public)")
        return stats
    }

    private static func cacheKey(homeLongitude: Double?, source: PassportInsightSource,
                                 metas: [String: PhotoMeta],
                                 addedPlaces: [BodyClockPlace]) -> UInt64 {
        var hash: UInt64 = 1469598103934665603
        func mix(_ value: UInt64) { hash ^= value; hash &*= 1099511628211 }
        mix(homeLongitude?.bitPattern ?? 0)
        for byte in source.rawValue.utf8 { mix(UInt64(byte)) }
        if source.includesPhotos {
            mix(UInt64(metas.count))
            mix(UInt64(PhotoMetadataStore.excludedAssetIDs.count))
            mix(UInt64(bitPattern: Int64(PhotoAccessSnapshotStore.fingerprint)))
        }
        if source.includesAddedPlaces {
            for place in addedPlaces.sorted(by: {
                ($0.name, $0.latitude, $0.longitude) < ($1.name, $1.latitude, $1.longitude)
            }) {
                for byte in place.name.utf8 { mix(UInt64(byte)) }
                mix(place.latitude.bitPattern); mix(place.longitude.bitPattern)
                for date in place.dates.sorted() { mix(date.timeIntervalSince1970.bitPattern) }
            }
        }
        return hash
    }
}
