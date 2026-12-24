//
//  ConstellationPlanner.swift
//  Mapsake
//
//  Chooses WHICH photos get visually indexed, and in what order. We never index the whole
//  library up front: a deterministic representatives-first plan picks ~2 good photos per
//  place-day (capped per place), interleaved round-robin across places so breadth comes first
//  and the first constellation can form within minutes; everything else is the long tail that
//  background batches work through later. Pure metadata in, pure plan out: no image bytes,
//  no PhotoKit, safe to run off-main (gazetteer lookups are nonisolated + locked).
//

import Foundation
import OSLog

nonisolated enum ConstellationPlanner {
    /// ~25km place cells: everything photographed within one cell is "one place" node.
    static let cellDegrees = 0.25
    /// At most this many representatives per (place, day).
    static let repsPerPlaceDay = 2
    /// At most this many representatives per place overall (recent days win), so one home
    /// city with 30k photos can't eat the whole budget.
    static let perPlaceCap = 60
    /// The first charting session indexes about this many photos (~2-4 minutes of work).
    static let firstPassBudget = 3_500
    /// Two same-day picks must be at least this far apart in time (burst dedupe).
    static let minSpacing: TimeInterval = 5 * 60
    /// Reps handed to each place per ordering round: matches the engine's minimum assets per
    /// place, so a place becomes engine-visible after ONE round instead of three.
    static let depthChunk = 3

    struct PlannedAsset: Sendable {
        let key: String            // PhotoMetadataStore namespace (bare local id / immich:<id>)
        let placeKey: String
        let meta: PhotoMeta
    }

    struct Plan: Sendable {
        var firstPass: [PlannedAsset] = []
        var longTail: [PlannedAsset] = []
        var places: [String: ConstellationPlace] = [:]
        var totalCandidates = 0
    }

    /// Build the plan. `spots` is `PhotoMetadataStore.filteredSpots` (Record filters +
    /// exclusions already applied); `alreadyIndexed` is the index watermark. Representatives
    /// are chosen from the FULL spot set (so the choice is stable run over run) and only then
    /// filtered against the watermark.
    static func plan(spots: [(id: String, meta: PhotoMeta)],
                     alreadyIndexed: Set<String>,
                     budget: Int = firstPassBudget) -> Plan {
        Log.measure("constellation.plan") {
            planImpl(spots: spots, alreadyIndexed: alreadyIndexed, budget: budget)
        }
    }

    private static func planImpl(spots: [(id: String, meta: PhotoMeta)],
                                 alreadyIndexed: Set<String>,
                                 budget: Int) -> Plan {
        var plan = Plan()
        guard !spots.isEmpty else { return plan }

        // 1. Bucket every photo into a place cell; resolve each CELL once via the gazetteer.
        var cellPlace: [Int64: ConstellationPlace] = [:]
        var byPlace: [String: [(id: String, meta: PhotoMeta)]] = [:]
        for spot in spots {
            let cx = Int64((spot.meta.lon / cellDegrees).rounded(.down))
            let cy = Int64((spot.meta.lat / cellDegrees).rounded(.down))
            let cell = cx &* 200_000 &+ cy
            let place: ConstellationPlace
            if let cached = cellPlace[cell] {
                place = cached
            } else {
                place = resolvePlace(cell: cell, cx: cx, cy: cy)
                cellPlace[cell] = place
            }
            byPlace[place.key, default: []].append(spot)
            if plan.places[place.key] == nil { plan.places[place.key] = place }
        }

        // 2. Per place: group by UTC day, pick up to 2 representatives per day, cap per place.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        struct PlaceReps { let placeKey: String; let newestDay: Int; var reps: [PlannedAsset] }
        var placeReps: [PlaceReps] = []
        for (placeKey, entries) in byPlace {
            var byDay: [Int: [(id: String, meta: PhotoMeta)]] = [:]
            for e in entries {
                let day: Int
                if let d = e.meta.date {
                    let c = utc.dateComponents([.year, .dayOfYear], from: d)
                    day = (c.year ?? 0) * 1000 + (c.dayOfYear ?? 0)
                } else {
                    day = 0   // undated photos share one bucket; still usable for visual echoes
                }
                byDay[day, default: []].append(e)
            }
            var reps: [PlannedAsset] = []
            for day in byDay.keys.sorted(by: >) {   // recent days first (per-place cap favors them)
                guard reps.count < perPlaceCap else { break }
                for pick in pickReps(byDay[day] ?? []) {
                    guard reps.count < perPlaceCap else { break }
                    reps.append(PlannedAsset(key: pick.id, placeKey: placeKey, meta: pick.meta))
                }
            }
            guard !reps.isEmpty else { continue }
            placeReps.append(PlaceReps(placeKey: placeKey, newestDay: byDay.keys.max() ?? 0, reps: reps))
        }

        // 3. Chunked round-robin across places (most recently visited first): each round hands
        //    every place up to `depthChunk` reps, so places reach the engine's minimum asset
        //    count (3) as EARLY as possible. A pure one-per-round robin starved the engine on a
        //    real 1200-place library (every place stuck at 1-2 indexed = zero aggregates).
        //    Places that can never reach 3 reps go to the very end (they cannot thread anyway).
        //    Watermark filtering happens AFTER selection, so choices never shift between runs.
        placeReps.sort { ($0.newestDay, $0.placeKey) > ($1.newestDay, $1.placeKey) }
        let viable = placeReps.filter { $0.reps.count >= depthChunk }
        let starved = placeReps.filter { $0.reps.count < depthChunk }
        var ordered: [PlannedAsset] = []
        var round = 0
        var remaining = true
        while remaining {
            remaining = false
            for p in viable {
                let start = round * depthChunk
                guard start < p.reps.count else { continue }
                ordered.append(contentsOf: p.reps[start..<min(start + depthChunk, p.reps.count)])
                remaining = true
            }
            round += 1
        }
        ordered.append(contentsOf: starved.flatMap(\.reps))
        plan.totalCandidates = ordered.count
        let pending = ordered.filter { !alreadyIndexed.contains($0.key) }
        plan.firstPass = Array(pending.prefix(budget))
        plan.longTail = Array(pending.dropFirst(budget))
        Log.constellations.info("Plan: \(spots.count) photos -> \(plan.places.count) places, \(plan.totalCandidates) candidates, \(plan.firstPass.count) first pass + \(plan.longTail.count) long tail (\(alreadyIndexed.count) already indexed)")
        return plan
    }

    /// Up to 2 representatives for one place-day. Preference: not moving (speed absent or
    /// walking pace), known device; the second pick maximizes time spread (>= 5 min away).
    /// Deterministic: every sort breaks ties on the asset key.
    private static func pickReps(_ entries: [(id: String, meta: PhotoMeta)]) -> [(id: String, meta: PhotoMeta)] {
        guard !entries.isEmpty else { return [] }
        func goodness(_ m: PhotoMeta) -> Int {
            var g = 0
            if (m.speed ?? 0) < 1.5 { g += 2 }        // still (or no GPS speed): not shot from a train
            if m.device != nil { g += 1 }              // local original (EXIF readable)
            return g
        }
        let sorted = entries.sorted {
            let g0 = goodness($0.meta), g1 = goodness($1.meta)
            if g0 != g1 { return g0 > g1 }
            return $0.id < $1.id
        }
        var picks = [sorted[0]]
        if repsPerPlaceDay > 1, let firstDate = sorted[0].meta.date {
            // Farthest-in-time decent candidate, at least minSpacing away from the first.
            let second = sorted.dropFirst()
                .filter { e in
                    guard let d = e.meta.date else { return false }
                    return abs(d.timeIntervalSince(firstDate)) >= minSpacing
                }
                .max(by: { a, b in
                    let da = abs((a.meta.date ?? firstDate).timeIntervalSince(firstDate))
                    let db = abs((b.meta.date ?? firstDate).timeIntervalSince(firstDate))
                    if da != db { return da < db }
                    return a.id > b.id
                })
            if let second { picks.append(second) }
        }
        return picks
    }

    /// Resolve one ~25km cell to its place identity via the offline gazetteer (nearest city to
    /// the cell centroid), falling back to a raw cell node named by region/country when nothing
    /// is near enough to name it.
    private static func resolvePlace(cell: Int64, cx: Int64, cy: Int64) -> ConstellationPlace {
        let lat = (Double(cy) + 0.5) * cellDegrees
        let lon = (Double(cx) + 0.5) * cellDegrees
        let gaz = GazetteerService.shared
        if let city = gaz.nearestCity(lat: lat, lon: lon) {
            return ConstellationPlace(key: "city:\(city.rawID)", name: city.name,
                                      countryISO2: city.countryISO2,
                                      lat: city.latitude ?? lat, lon: city.longitude ?? lon)
        }
        let iso = CountryGeometryStore.shared.countryISO2Containing(lat: lat, lon: lon)
        let name = iso.map { PlaceNameLocalization.countryName(iso2: $0) }
            ?? String(localized: "Somewhere remote")
        return ConstellationPlace(key: "cell:\(cell)", name: name, countryISO2: iso, lat: lat, lon: lon)
    }
}
