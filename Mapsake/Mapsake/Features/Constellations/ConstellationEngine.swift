//
//  ConstellationEngine.swift
//  Mapsake
//
//  The thread engine: turns the visual index into constellation threads. Per-place aggregates
//  (motif shares, light/season distributions, representative feature prints) feed candidate
//  generation (per-motif co-occurrence + visual nearest neighbors), a multi-signal gate (a pair
//  is admitted only when at least TWO signal families clear, one of them visual or semantic),
//  distance-weighted scoring that rewards far-apart places, and greedy merging into threads.
//  Pure and deterministic: no RNG, every sort tie-broken on keys, so the same index always
//  produces the same threads. All `nonisolated`; callers run it via Task.detached.
//
//  Thresholds are constants behind `scoringVersion`: tuning them re-scores in seconds (the
//  index never rebuilds). Calibrate against a real library with the DEBUG inspector histogram.
//

import Foundation
import CoreGraphics
import Accelerate
import OSLog

nonisolated enum ConstellationEngine {
    /// Bump when scoring semantics change (thresholds, weights, vocabulary mapping): stored
    /// results from older versions are recomputed, the index is untouched.
    /// v2: V gate calibrated on a real 2k-photo library + motif vocabulary remapped to real ids.
    /// v3: S/L/Z became LIFT-based after the real 4k-photo run accepted 50% of pairs: sharing
    /// "some streets photos and some night photos" is true of everywhere, so each signal now
    /// measures how far BOTH places sit above the library norm (distinctiveness, not presence),
    /// motifs need 2+ hit photos per side, and thread output is globally capped.
    /// v4: the v3 median-place baseline collapsed to ~zero on real data (most places hold 3
    /// photos, so the median place has zero of everything and the tiny floors did all the
    /// dividing: every lift saturated, 37% acceptance, all scores compressed at ~6.4). Baselines
    /// are now the ASSET-WEIGHTED global rates (night = 23% of the library, streets = 13%), and
    /// per-place rates are Bayesian-smoothed toward them (k = 4 pseudo-photos) so a 3-photo
    /// place cannot claim "67% mountains" off two lucky shots.
    /// v5: vocabulary expanded with seven new motifs (deserts, tropics, festivals, sunsets,
    /// animals, forests, drinks) mapped from verified taxonomy ids; raw stored labels mean this
    /// is a re-score, never a re-scan.
    static let scoringVersion = 5
    /// Pseudo-observation count for the smoothing prior (small places shrink hard toward the
    /// library norm; a 60-photo place barely moves).
    static let smoothingK = 4.0

    // The multi-signal gate. V visual (feature prints), S semantic (motif lift),
    // L light (non-daylight light lift), Z time (season lift or ritual weeks).
    static let vGate = 0.75
    static let sGate = 0.50     // s = minLift/4, so 0.5 = both places at 2x the library norm
    static let lGate = 0.50     // same scale
    static let zGate = 0.50     // z = minLift/3 for seasons (1.5x norm), or 1.0 for rituals
    /// A motif needs at least this many hit photos on EACH side (kills 1-lucky-photo shares).
    static let minMotifHits = 2
    /// The sky shows a curated constellation, not a database: global thread cap (kept exempt).
    static let maxThreads = 64
    /// Places closer than this never thread: "distant places" is the whole point (and same-city
    /// pairs would otherwise dominate every library).
    static let minThreadKm = 150.0
    static let maxPlacesPerThread = 5
    static let maxThreadsPerPlace = 4
    static let repPrintCount = 8
    static let visualNeighbors = 6
    /// A place needs at least this many indexed assets to participate (tiny places are noise).
    static let minAssetsPerPlace = 3
    /// Pairing is O(places^2) with 64 print comparisons per pair: cap the aggregate set to the
    /// most-photographed places so a huge library stays a seconds-long re-score, not minutes.
    static let maxEnginePlaces = 500

    // MARK: Input / output

    struct Input: Sendable {
        var assets: [String: ConstellationIndex.IndexedAsset]
        var places: [String: ConstellationPlace]
        var kept: Set<String> = []
        var dismissed: Set<String> = []
        /// Injectable for fixtures; production passes ConstellationIndex.printVector.
        var loadPrint: @Sendable (String) -> [Float]?
    }

    struct Output: Sendable {
        var threads: [ConstellationThread] = []
        var layout: [String: ConstellationPoint] = [:]
        var layoutHash = ""
        var placesConsidered = 0
        var pairsEvaluated = 0
        var pairsAccepted = 0

        /// One-line quality readout: score spread + family mix + chip saturation. Uniform
        /// scores or a chip appearing on ~every thread = a signal is measuring presence, not
        /// distinctiveness (the v3 lesson).
        var qualitySummary: String {
            guard !threads.isEmpty else { return "no threads" }
            let scores = threads.map(\.score)
            var families: [String: Int] = [:]
            var lightChips = 0, seasonChips = 0, ritualChips = 0
            for t in threads {
                let familyKind = t.family.token.split(separator: ":").first.map(String.init) ?? t.family.token
                families[familyKind, default: 0] += 1
                for chip in t.whyChips {
                    switch chip {
                    case .light: lightChips += 1
                    case .season: seasonChips += 1
                    case .ritualWeek: ritualChips += 1
                    default: break
                    }
                }
            }
            let familyText = families.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
            func pct(_ n: Int) -> String { "\(Int((Double(n) / Double(threads.count) * 100).rounded()))%" }
            return String(format: "scores %.1f top / %.1f median / %.1f min | %@ | chips: light %@, season %@, ritual %@",
                          scores.max() ?? 0, scores.sorted()[scores.count / 2], scores.min() ?? 0,
                          familyText, pct(lightChips), pct(seasonChips), pct(ritualChips))
        }
    }

    #if !os(tvOS)
    /// Full pipeline against the on-disk index + store; call from a detached task, then persist
    /// with `ConstellationThreadStore.applyEngineResult`.
    static func recomputeAndStore() -> Output {
        let store = ConstellationThreadStore.load()
        let input = Input(assets: ConstellationIndex.loadAssets(),
                          places: ConstellationIndex.loadPlaces(),
                          kept: store.keptIDs,
                          dismissed: store.dismissedIDs,
                          loadPrint: { ConstellationIndex.printVector(for: $0) })
        let output = Log.measure("constellation.engine") { run(input) }
        ConstellationThreadStore.applyEngineResult(threads: output.threads, layout: output.layout,
                                                   layoutHash: output.layoutHash, scoringVersion: scoringVersion)
        return output
    }

    #endif

    // MARK: The pipeline

    static func run(_ input: Input) -> Output {
        var output = Output()
        let aggregates = buildAggregates(input)
        output.placesConsidered = aggregates.count
        guard aggregates.count >= 2 else { return output }

        let baselines = computeBaselines(aggregates)
        let pairs = candidatePairs(aggregates)
        var accepted: [AcceptedPair] = []
        for pair in pairs {
            output.pairsEvaluated += 1
            if let a = evaluate(pair.0, pair.1, minPrintDistance: pair.2, baselines: baselines) {
                accepted.append(a)
            }
        }
        output.pairsAccepted = accepted.count

        var threads = mergeThreads(accepted)
        threads.removeAll { input.dismissed.contains($0.id) }
        threads = applyPerPlaceCap(threads, kept: input.kept)
        // Global cap: kept threads ride free, the rest fill by score.
        if threads.count > maxThreads {
            let keptThreads = threads.filter { input.kept.contains($0.id) }
            let rest = threads.filter { !input.kept.contains($0.id) }
            threads = (keptThreads + rest.prefix(max(0, maxThreads - keptThreads.count)))
                .sorted { ($0.score, $1.id) > ($1.score, $0.id) }
        }
        output.threads = threads

        let sortedIDs = threads.map(\.id).sorted()
        output.layoutHash = ConstellationLayout.hash(threadIDs: sortedIDs)
        output.layout = ConstellationLayout.compute(threads: threads,
                                                    places: input.places,
                                                    seedMaterial: output.layoutHash)
        Log.constellations.info("Engine: \(aggregates.count) places, \(output.pairsEvaluated) pairs evaluated, \(output.pairsAccepted) accepted, \(threads.count) threads")
        return output
    }

    // MARK: Aggregates

    struct PlaceAggregate: Sendable {
        let key: String
        let place: ConstellationPlace
        var assetCount = 0
        var motifShare: [ConstellationMotif: Double] = [:]   // raw share (candidate gen only)
        var motifSum: [ConstellationMotif: Double] = [:]     // summed best-confidence (raw counts for smoothing)
        var motifHits: [ConstellationMotif: Int] = [:]
        var lightCounts: [LightClass: Int] = [:]             // classified assets only (no .unknown)
        var lightTotal = 0
        var seasonCounts: [Int: Int] = [:]
        var datedCount = 0
        var weekYears: [Int: Set<Int>] = [:]
        var minYear: Int?
        var maxYear: Int?
        var repKeys: [String] = []
        var repPrints: [[Float]] = []
        var repMotifs: [Set<ConstellationMotif>] = []
    }

    static func buildAggregates(_ input: Input) -> [PlaceAggregate] {
        var byPlace: [String: [(key: String, asset: ConstellationIndex.IndexedAsset)]] = [:]
        for (key, asset) in input.assets {
            byPlace[asset.placeKey, default: []].append((key, asset))
        }
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = TimeZone(identifier: "UTC")!

        var out: [PlaceAggregate] = []
        for (placeKey, entries) in byPlace {
            guard entries.count >= minAssetsPerPlace, let place = input.places[placeKey] else { continue }
            var agg = PlaceAggregate(key: placeKey, place: place)
            agg.assetCount = entries.count
            for (_, asset) in entries {
                // Motif contribution: the strongest mapped label above the hit confidence.
                var best: [ConstellationMotif: Double] = [:]
                for hit in asset.labels where hit.c >= ConstellationMotif.hitConfidence {
                    if let m = ConstellationMotif.byLabel[hit.id] {
                        best[m] = max(best[m] ?? 0, Double(hit.c))
                    }
                }
                for (m, c) in best {
                    agg.motifSum[m, default: 0] += c
                    agg.motifHits[m, default: 0] += 1
                }
                if asset.light != .unknown {
                    agg.lightCounts[asset.light, default: 0] += 1
                    agg.lightTotal += 1
                }
                if let date = asset.date {
                    agg.datedCount += 1
                    let comps = cal.dateComponents([.month, .weekOfYear, .yearForWeekOfYear], from: date)
                    if let month = comps.month {
                        agg.seasonCounts[season(month: month, lat: place.lat), default: 0] += 1
                    }
                    if let week = comps.weekOfYear, let year = comps.yearForWeekOfYear {
                        agg.weekYears[week, default: []].insert(year)
                        agg.minYear = min(agg.minYear ?? year, year)
                        agg.maxYear = max(agg.maxYear ?? year, year)
                    }
                }
            }
            let n = Double(entries.count)
            agg.motifShare = agg.motifSum.mapValues { $0 / n }
            selectReps(&agg, entries: entries, loadPrint: input.loadPrint)
            out.append(agg)
        }
        var sorted = out.sorted { $0.key < $1.key }
        if sorted.count > maxEnginePlaces {
            // Keep the most-photographed places (deterministic tie-break on key). Not silent:
            // the tail of thin places is logged, and deepening indexing promotes places into
            // the cap organically.
            sorted.sort { ($0.assetCount, $1.key) > ($1.assetCount, $0.key) }
            let dropped = sorted.count - maxEnginePlaces
            sorted = Array(sorted.prefix(maxEnginePlaces)).sorted { $0.key < $1.key }
            Log.constellations.info("Engine capped to \(maxEnginePlaces) places (\(dropped) thin places deferred)")
        }
        return sorted
    }

    /// Meteorological season, hemisphere-corrected (0 spring, 1 summer, 2 autumn, 3 winter).
    static func season(month: Int, lat: Double) -> Int {
        var s: Int
        switch month {
        case 3...5: s = 0
        case 6...8: s = 1
        case 9...11: s = 2
        default: s = 3
        }
        if lat < 0 { s = (s + 2) % 4 }
        return s
    }

    /// Up to 8 representative prints per place: the medoid first, then farthest-point sampling,
    /// so the set spans the place's visual variety. Deterministic (sorted keys, index ties).
    private static func selectReps(_ agg: inout PlaceAggregate,
                                   entries: [(key: String, asset: ConstellationIndex.IndexedAsset)],
                                   loadPrint: (String) -> [Float]?) {
        let withPrints = entries.filter { $0.asset.hasPrint }.sorted { $0.key < $1.key }
        var keys: [String] = []
        var prints: [[Float]] = []
        var motifs: [Set<ConstellationMotif>] = []
        for (key, asset) in withPrints {
            guard let v = loadPrint(key) else { continue }
            keys.append(key); prints.append(v); motifs.append(ConstellationMotif.motifs(in: asset.labels))
        }
        guard !prints.isEmpty else { return }
        if prints.count <= repPrintCount {
            agg.repKeys = keys; agg.repPrints = prints; agg.repMotifs = motifs
            return
        }
        // Medoid: minimizes summed distance to the rest.
        var sums = [Double](repeating: 0, count: prints.count)
        for i in 0..<prints.count {
            for j in (i + 1)..<prints.count {
                let d = distance(prints[i], prints[j])
                sums[i] += d; sums[j] += d
            }
        }
        var chosen = [sums.enumerated().min(by: { ($0.element, $0.offset) < ($1.element, $1.offset) })!.offset]
        while chosen.count < repPrintCount {
            var bestIdx = -1
            var bestDist = -1.0
            for i in 0..<prints.count where !chosen.contains(i) {
                let nearest = chosen.map { distance(prints[i], prints[$0]) }.min() ?? 0
                if nearest > bestDist { bestDist = nearest; bestIdx = i }
            }
            guard bestIdx >= 0 else { break }
            chosen.append(bestIdx)
        }
        chosen.sort()
        agg.repKeys = chosen.map { keys[$0] }
        agg.repPrints = chosen.map { prints[$0] }
        agg.repMotifs = chosen.map { motifs[$0] }
    }

    /// Cosine distance between L2-normalized prints (1 - dot).
    static func distance(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 1 }
        return max(0, 1 - Double(vDSP.dot(a, b)))
    }

    // MARK: Candidates

    /// Unordered aggregate pairs worth evaluating, each with its min rep-print distance
    /// (computed once here, reused by scoring). Union of: per-motif co-occurrence pairs and
    /// each place's k visual nearest neighbors.
    private static func candidatePairs(_ aggs: [PlaceAggregate]) -> [(PlaceAggregate, PlaceAggregate, Double)] {
        let n = aggs.count
        // Pairwise min print distance (n <= a few hundred, reps <= 8: fine).
        var minDist = [[Double]](repeating: [Double](repeating: 1, count: n), count: n)
        for i in 0..<n {
            for j in (i + 1)..<n {
                var best = 1.0
                for pa in aggs[i].repPrints {
                    for pb in aggs[j].repPrints {
                        best = min(best, distance(pa, pb))
                    }
                }
                minDist[i][j] = best; minDist[j][i] = best
            }
        }
        var picked: Set<Int> = []   // i * 100_000 + j (i < j)
        func pick(_ i: Int, _ j: Int) {
            picked.insert(min(i, j) * 100_000 + max(i, j))
        }
        // Semantic: places sharing a meaningful motif presence.
        for motif in ConstellationMotif.allCases {
            let holders = aggs.indices.filter { (aggs[$0].motifShare[motif] ?? 0) >= 0.12 }
            for (x, i) in holders.enumerated() {
                for j in holders.dropFirst(x + 1) { pick(i, j) }
            }
        }
        // Visual: each place's nearest neighbors by print distance.
        for i in 0..<n {
            let neighbors = (0..<n).filter { $0 != i }
                .sorted { (minDist[i][$0], $0) < (minDist[i][$1], $1) }
                .prefix(visualNeighbors)
            for j in neighbors { pick(i, j) }
        }
        return picked.sorted().map { code in
            let i = code / 100_000, j = code % 100_000
            return (aggs[i], aggs[j], minDist[i][j])
        }
    }

    // MARK: Scoring

    struct AcceptedPair: Sendable {
        var a: PlaceAggregate
        var b: PlaceAggregate
        var family: ThreadFamily
        var score: Double
        var chips: [WhyChip]
        var exemplar: ThreadPhotoPair?
    }

    /// Per-signal library norms: the ASSET-WEIGHTED global rate of each motif / light class /
    /// season across the whole index (the probability a random photo from THIS library carries
    /// the signal). Lifts are measured against these, so "distinctive for this library" is the
    /// standard: a night baseline of 23% makes shared-night hard, a blue-hour baseline of 3%
    /// keeps blue evenings sensitive.
    struct Baselines: Sendable {
        var motif: [ConstellationMotif: Double] = [:]
        var light: [LightClass: Double] = [:]
        var season: [Int: Double] = [:]
    }

    static func computeBaselines(_ aggs: [PlaceAggregate]) -> Baselines {
        var b = Baselines()
        let totalAssets = max(1.0, Double(aggs.reduce(0) { $0 + $1.assetCount }))
        for m in ConstellationMotif.allCases {
            let sum = aggs.reduce(0.0) { $0 + ($1.motifSum[m] ?? 0) }
            b.motif[m] = max(0.02, sum / totalAssets)
        }
        let lightTotal = max(1.0, Double(aggs.reduce(0) { $0 + $1.lightTotal }))
        for c in [LightClass.goldenHour, .blueHour, .night] {
            let count = Double(aggs.reduce(0) { $0 + ($1.lightCounts[c] ?? 0) })
            b.light[c] = max(0.02, count / lightTotal)
        }
        let datedTotal = max(1.0, Double(aggs.reduce(0) { $0 + $1.datedCount }))
        for s in 0..<4 {
            let count = Double(aggs.reduce(0) { $0 + ($1.seasonCounts[s] ?? 0) })
            b.season[s] = max(0.05, count / datedTotal)
        }
        return b
    }

    // MARK: Smoothed per-place rates (shrink small samples toward the library norm)

    static func smoothedMotif(_ agg: PlaceAggregate, _ m: ConstellationMotif, baseline: Double) -> Double {
        ((agg.motifSum[m] ?? 0) + baseline * smoothingK) / (Double(agg.assetCount) + smoothingK)
    }

    /// nil when the place has too few classified photos to say anything about its light.
    static func smoothedLight(_ agg: PlaceAggregate, _ c: LightClass, baseline: Double) -> Double? {
        guard agg.lightTotal >= 5 else { return nil }
        return (Double(agg.lightCounts[c] ?? 0) + baseline * smoothingK) / (Double(agg.lightTotal) + smoothingK)
    }

    static func smoothedSeason(_ agg: PlaceAggregate, _ s: Int, baseline: Double) -> Double {
        (Double(agg.seasonCounts[s] ?? 0) + baseline * smoothingK) / (Double(agg.datedCount) + smoothingK)
    }

    static func evaluate(_ a: PlaceAggregate, _ b: PlaceAggregate, minPrintDistance: Double,
                         baselines: Baselines) -> AcceptedPair? {
        let km = haversineKm(a.place.lat, a.place.lon, b.place.lat, b.place.lon)
        guard km >= minThreadKm else { return nil }

        // V: visual echo from the closest rep-print pair.
        let v = (a.repPrints.isEmpty || b.repPrints.isEmpty) ? 0 : max(0, 1 - minPrintDistance)

        // S: the best shared DISTINCTIVE motif: both places at least 2 hit photos and both,
        // after smoothing, well above the library rate (s = weakest side's lift / 4).
        var bestMotif: ConstellationMotif?
        var s = 0.0
        for motif in ConstellationMotif.allCases {
            guard (a.motifHits[motif] ?? 0) >= minMotifHits, (b.motifHits[motif] ?? 0) >= minMotifHits else { continue }
            let g = baselines.motif[motif] ?? 0.02
            let lift = min(smoothedMotif(a, motif, baseline: g), smoothedMotif(b, motif, baseline: g)) / g
            let value = min(1, lift / 4)
            if value > s { s = value; bestMotif = motif }
        }

        // L: one interesting (non-daylight) light class, unusually present on BOTH sides.
        var bestLight: LightClass?
        var l = 0.0
        for light in [LightClass.goldenHour, .blueHour, .night] {
            let g = baselines.light[light] ?? 0.02
            guard let fa = smoothedLight(a, light, baseline: g),
                  let fb = smoothedLight(b, light, baseline: g) else { continue }
            let value = min(1, (min(fa, fb) / g) / 4)
            if value > l { l = value; bestLight = light }
        }

        // Z: unusually shared season (lift over the user's own travel seasonality), or ritual
        // weeks (same ISO week +-1, 3+ years, both sides).
        var bestSeason = -1
        var zSeason = 0.0
        for season in 0..<4 {
            let g = baselines.season[season] ?? 0.05
            let shared = min(smoothedSeason(a, season, baseline: g), smoothedSeason(b, season, baseline: g))
            let value = min(1, (shared / g) / 3)
            if value > zSeason { zSeason = value; bestSeason = season }
        }
        let ritualWeek = findRitualWeek(a, b)
        let z = ritualWeek != nil ? 1.0 : zSeason

        // The gate: two families must clear, one of them V or S.
        let vOK = v >= vGate, sOK = s >= sGate, lOK = l >= lGate, zOK = z >= zGate
        let cleared = [vOK, sOK, lOK, zOK].filter { $0 }.count
        guard cleared >= 2, vOK || sOK else { return nil }

        let distanceWeight = min(2.5, max(0.5, log2(1 + km / 500)))
        let score = (1.0 * v + 0.9 * s + 0.5 * l + 0.4 * z) * distanceWeight

        let family: ThreadFamily
        if sOK, let m = bestMotif { family = .motif(m) }
        else if ritualWeek != nil, zOK { family = .ritual }
        else if lOK, let light = bestLight { family = .light(light) }
        else { family = .visualEcho }

        var chips: [WhyChip] = []
        if sOK, let m = bestMotif { chips.append(.motif(m)) }
        if lOK, let light = bestLight { chips.append(.light(light)) }
        if let w = ritualWeek, zOK { chips.append(.ritualWeek(w)) }
        else if zOK, bestSeason >= 0 { chips.append(.season(bestSeason)) }
        chips.append(.distanceKm(Int(km.rounded())))
        let years = [a.minYear, a.maxYear, b.minYear, b.maxYear].compactMap { $0 }
        if let lo = years.min(), let hi = years.max(), hi > lo { chips.append(.yearSpan(lo, hi)) }

        return AcceptedPair(a: a, b: b, family: family, score: score, chips: chips,
                            exemplar: exemplarPair(a, b, family: family))
    }

    /// A week w such that visits within w-1...w+1 span 3+ distinct years with both places
    /// contributing. Returns the smallest such week for determinism.
    static func findRitualWeek(_ a: PlaceAggregate, _ b: PlaceAggregate) -> Int? {
        let weeks = Set(a.weekYears.keys).union(b.weekYears.keys).sorted()
        for w in weeks {
            var years: Set<Int> = []
            var hasA = false, hasB = false
            for near in (w - 1)...(w + 1) {
                let ww = ((near - 1 + 53) % 53) + 1
                if let ya = a.weekYears[ww], !ya.isEmpty { years.formUnion(ya); hasA = true }
                if let yb = b.weekYears[ww], !yb.isEmpty { years.formUnion(yb); hasB = true }
            }
            if hasA, hasB, years.count >= 3 { return w }
        }
        return nil
    }

    /// The closest rep pair between two places (motif-hitting reps preferred for motif threads).
    private static func exemplarPair(_ a: PlaceAggregate, _ b: PlaceAggregate,
                                     family: ThreadFamily) -> ThreadPhotoPair? {
        func indices(_ agg: PlaceAggregate) -> [Int] {
            if case .motif(let m) = family {
                let hits = agg.repMotifs.indices.filter { agg.repMotifs[$0].contains(m) }
                if !hits.isEmpty { return hits }
            }
            return Array(agg.repPrints.indices)
        }
        var best: (i: Int, j: Int, d: Double)?
        for i in indices(a) {
            for j in indices(b) {
                let d = distance(a.repPrints[i], b.repPrints[j])
                if best == nil || d < best!.d { best = (i, j, d) }
            }
        }
        guard let best else { return nil }
        return ThreadPhotoPair(assetKeyA: a.repKeys[best.i], placeKeyA: a.key,
                               assetKeyB: b.repKeys[best.j], placeKeyB: b.key,
                               distance01: best.d)
    }

    static func haversineKm(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6371.0
        let dLat = (lat2 - lat1) * .pi / 180
        let dLon = (lon2 - lon1) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2)
              + cos(lat1 * .pi / 180) * cos(lat2 * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, h.squareRoot()))
    }

    // MARK: Threads

    /// Greedy merge: highest-scoring pairs first; a pair joins an existing thread of the same
    /// family that already contains one of its places (until the place cap), else founds a new
    /// thread. Thread score = its best pair's score.
    static func mergeThreads(_ accepted: [AcceptedPair]) -> [ConstellationThread] {
        let sorted = accepted.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            return ($0.a.key + $0.b.key) < ($1.a.key + $1.b.key)
        }
        struct Building {
            var placeKeys: [String]
            var family: ThreadFamily
            var chips: [WhyChip]
            var pairs: [ThreadPhotoPair]
            var score: Double
        }
        var building: [Building] = []
        for pair in sorted {
            let keys = [pair.a.key, pair.b.key]
            if let idx = building.firstIndex(where: { b in
                b.family == pair.family
                    && keys.contains(where: b.placeKeys.contains)
                    && Set(b.placeKeys).union(keys).count <= maxPlacesPerThread
            }) {
                for k in keys where !building[idx].placeKeys.contains(k) {
                    building[idx].placeKeys.append(k)
                }
                if let ex = pair.exemplar { building[idx].pairs.append(ex) }
            } else {
                building.append(Building(placeKeys: keys, family: pair.family,
                                         chips: pair.chips, pairs: pair.exemplar.map { [$0] } ?? [],
                                         score: pair.score))
            }
        }
        return building.map { b in
            ConstellationThread(id: ConstellationThread.makeID(placeKeys: b.placeKeys, family: b.family),
                                placeKeys: b.placeKeys, family: b.family, whyChips: b.chips,
                                pairs: b.pairs, score: b.score, discoveredAt: Date())
        }
    }

    /// At most `maxThreadsPerPlace` threads may touch one place (kept threads exempt): the
    /// highest scores win, so a photogenic home base can't fill the whole sky.
    static func applyPerPlaceCap(_ threads: [ConstellationThread], kept: Set<String>) -> [ConstellationThread] {
        var counts: [String: Int] = [:]
        var out: [ConstellationThread] = []
        for t in threads.sorted(by: { ($0.score, $1.id) > ($1.score, $0.id) }) {
            let exempt = kept.contains(t.id)
            if !exempt, t.placeKeys.contains(where: { counts[$0, default: 0] >= maxThreadsPerPlace }) {
                continue
            }
            for k in t.placeKeys { counts[k, default: 0] += 1 }
            out.append(t)
        }
        return out.sorted { ($0.score, $1.id) > ($1.score, $0.id) }
    }
}
