//
//  ThenAndNow.swift
//  Mapsake
//
//  "Then & Now": on-device photo forensics that finds pairs of photos taken near the same spot
//  years apart (the earliest and latest photo in each ~280m cell whose dates span 2+ years).
//  Reads only the cached photo metadata, honoring the Record photo filters and exclusions;
//  nothing leaves the device. Results are memoized per metadata-cache generation.
//

import OSLog
import Foundation

/// One rediscovered spot: the earliest and latest photo taken there, years apart.
nonisolated struct PhotoPair: Identifiable, Sendable {
    let thenID: String
    let nowID: String
    let thenDate: Date
    let nowDate: Date
    let lat: Double
    let lon: Double
    /// "Reykjavik, Iceland" style label from the offline gazetteer.
    var placeName: String = ""
    var id: String { thenID + "|" + nowID }
    var span: TimeInterval { nowDate.timeIntervalSince(thenDate) }
    var yearsApart: Int { max(1, Int((span / 31_557_600).rounded())) }   // 365.25d years
    var thenYear: Int { Calendar.current.component(.year, from: thenDate) }
    var nowYear: Int { Calendar.current.component(.year, from: nowDate) }
}

nonisolated enum ThenAndNow {
    /// A pair needs at least this many years between its photos.
    static let minimumYears: Double = 2
    /// ~280m grid cells: photos in the same cell count as "the same spot".
    private static let cellDegrees = 0.0025
    /// Kept pairs must be at least this far apart so one plaza doesn't fill the whole list.
    private static let dedupeDegrees = 0.01

    #if !os(tvOS)
    private static let lock = NSLock()
    private nonisolated(unsafe) static var cache: (generation: Int, pairs: [PhotoPair])?

    /// All qualifying pairs, best (longest span) first. Off-main; memoized until the photo
    /// metadata cache changes size (a new import / exclusion invalidates it).
    static func pairs(limit: Int = 30) async -> [PhotoPair] {
        await Task.detached(priority: .utility) { compute(limit: limit) }.value
    }

    #if DEBUG || BENCH
    static func pairsForBenchmark(
        spots: [(id: String, meta: PhotoMeta)], limit: Int = 30
    ) -> [PhotoPair] {
        compute(limit: limit, spotsOverride: spots)
    }
    #endif

    private static func compute(
        limit: Int,
        spotsOverride: [(id: String, meta: PhotoMeta)]? = nil
    ) -> [PhotoPair] {
        let metas = PhotoMetadataStore.load()
        var generationHasher = Hasher()
        generationHasher.combine(metas.count)
        generationHasher.combine(PhotoMetadataStore.excludedAssetIDs.count)
        generationHasher.combine(PhotoAccessSnapshotStore.fingerprint)
        let generation = generationHasher.finalize()
        if spotsOverride == nil {
            lock.lock()
            if let cache, cache.generation == generation {
                let hit = Array(cache.pairs.prefix(limit))
                lock.unlock()
                return hit
            }
            lock.unlock()
        }

        let spots = spotsOverride ?? PhotoMetadataStore.viewableSpots(metas)
        let kept = build(spots: spots, limit: max(limit, 30))
        if spotsOverride == nil {
            lock.lock(); cache = (generation, kept); lock.unlock()
        }
        return Array(kept.prefix(limit))
    }
    #endif

    static func build(spots: [(id: String, meta: PhotoMeta)], limit: Int = 30) -> [PhotoPair] {
        // Bucket photos into ~280m cells, tracking only each cell's earliest and latest photo.
        struct Cell { var first: (String, Date, Double, Double); var last: (String, Date, Double, Double) }
        var cells: [Int64: Cell] = [:]
        for (id, m) in spots {
            guard let date = m.date else { continue }
            let cx = Int64((m.lon / cellDegrees).rounded(.down))
            let cy = Int64((m.lat / cellDegrees).rounded(.down))
            let key = cx &* 200_000 &+ cy
            let entry = (id, date, m.lat, m.lon)
            if var cell = cells[key] {
                if date < cell.first.1 { cell.first = entry }
                if date > cell.last.1 { cell.last = entry }
                cells[key] = cell
            } else {
                cells[key] = Cell(first: entry, last: entry)
            }
        }

        // Cells whose photos span enough years become candidate pairs.
        let minSpan = minimumYears * 31_557_600
        var candidates: [PhotoPair] = []
        for cell in cells.values {
            let span = cell.last.1.timeIntervalSince(cell.first.1)
            guard span >= minSpan, cell.first.0 != cell.last.0 else { continue }
            candidates.append(PhotoPair(thenID: cell.first.0, nowID: cell.last.0,
                                        thenDate: cell.first.1, nowDate: cell.last.1,
                                        lat: cell.first.2, lon: cell.first.3))
        }
        candidates.sort { $0.span > $1.span }

        // Greedy spatial dedupe (longest span wins), then label via the offline gazetteer.
        var kept: [PhotoPair] = []
        for candidate in candidates {
            guard kept.count < max(limit, 30) else { break }
            let tooClose = kept.contains {
                abs($0.lat - candidate.lat) < dedupeDegrees && abs($0.lon - candidate.lon) < dedupeDegrees
            }
            guard !tooClose else { continue }
            var pair = candidate
            let gaz = GazetteerService.shared
            if let city = gaz.nearestCity(lat: pair.lat, lon: pair.lon) {
                let country = city.countryISO2.map { PlaceNameLocalization.countryName(iso2: $0) }
                pair.placeName = [city.name, country].compactMap { $0 }.joined(separator: ", ")
            }
            kept.append(pair)
        }

        Log.data.info("ThenAndNow: \(spots.count) photos -> \(candidates.count) candidate spots -> \(kept.count) pairs")
        return Array(kept.prefix(limit))
    }
}
