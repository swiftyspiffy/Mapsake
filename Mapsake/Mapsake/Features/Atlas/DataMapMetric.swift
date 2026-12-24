//
//  DataMapMetric.swift
//  Mapsake
//
//  The data-coloring metrics that shade countries by a value instead of a lens: photos taken,
//  recency of the latest visit, and time spent. Shared by the Atlas "data modes" page (the second
//  page of the swipeable control) and the Passport data-map share card, so the coloring is computed
//  one way in one place.
//
//  Coloring rules (see `colors`):
//   - Each calendar day counts once per country, even when multiple visits or places overlap.
//     Photo totals use the cache or the coarsest available saved counts.
//   - Magnitude metrics (photos, days) use a LOG scale so one dominant country doesn't crush everyone
//     else into a single color, while still preserving relative magnitude.
//   - Recency is a calendar year (no meaningful magnitude), so its countries spread by RANK.
//   - Countries that tie on the metric get the same color.
//

import SwiftUI
import Foundation
import CoreLocation
import OSLog

enum DataMapMetric: String, CaseIterable, Identifiable {
    case photos, recency, time
    var id: String { rawValue }

    var localizedTitle: LocalizedStringKey {
        switch self {
        case .photos: "photos"
        case .recency: "recency"
        case .time: "time spent"
        }
    }
    var icon: String {
        switch self {
        case .photos: "photo.stack.fill"
        case .recency: "calendar"
        case .time: "clock.fill"
        }
    }
    /// The chip / legend accent for this metric (distinct from the lens accents).
    var accent: Color {
        switch self {
        case .photos: Color(red: 0.96, green: 0.55, blue: 0.18)
        case .recency: Color(red: 0.16, green: 0.70, blue: 0.74)
        case .time: Color(red: 0.55, green: 0.42, blue: 0.90)
        }
    }
    var lowLabel: LocalizedStringKey {
        switch self {
        case .photos: "Few"
        case .recency: "Older"
        case .time: "Less"
        }
    }
    var highLabel: LocalizedStringKey {
        switch self {
        case .photos: "Many"
        case .recency: "Recent"
        case .time: "More"
        }
    }
    /// Magnitude metrics use a log scale; recency (a year) spreads by rank.
    var usesLogScale: Bool {
        switch self {
        case .photos, .time: true
        case .recency: false
        }
    }

    // MARK: - Aggregation + coloring

    /// Per-country metric value. Photos come from the deduplicated photo cache (the source of truth,
    /// matching the map's photo pins) rather than `PlaceMark.photoCount`, which accumulates across
    /// imports and overcounts. Time uses the same visit totals as the place detail screen.
    static func values(_ marks: [PlaceMark], _ metric: DataMapMetric,
                       photoCounts: [String: Int]? = nil) -> [String: Double] {
        if metric == .photos {
            #if os(tvOS)
            return (photoCounts ?? [:]).mapValues(Double.init)
            #else
            let indexed = photoCounts ?? PhotoCountIndex.countsByCountry()
            if !indexed.isEmpty || photoCounts != nil || !PhotoMetadataStore.load().isEmpty {
                return indexed.mapValues(Double.init)
            }
            return recordedPhotoValues(marks)
            #endif
        }
        var byCountry: [String: [PlaceMark]] = [:]
        for m in marks {
            guard let iso = m.countryISO2, !iso.isEmpty else { continue }
            byCountry[normalizedISO2(iso), default: []].append(m)
        }
        var v: [String: Double] = [:]
        for (code, group) in byCountry {
            switch metric {
            case .photos:
                let total = coarsestSum(group) { Double($0.photoCount) }
                if total > 0 { v[code] = total }
            case .time:
                let total = Double(VisitDuration.country(group).total)
                if total > 0 { v[code] = total }
            case .recency:
                let years = group.compactMap { m in
                    (m.endDate ?? m.startDate).map { Double(Calendar.current.component(.year, from: $0)) }
                }
                if let latest = years.max() { v[code] = latest }
            }
        }
        return v
    }

    #if !os(tvOS)
    /// Portable aggregate evidence survives backup restore and iCloud arrival without source media.
    /// Never substitute it for a present cache: access revocation and current filters still win.
    static func recordedPhotoValues(_ marks: [PlaceMark]) -> [String: Double] {
        let excludedContinents = Set(RecordSettings.blacklistedContinents.map { $0.uppercased() })
        let continents = GazetteerService.shared.continentByISO2
        let eligible = marks.filter { $0.status != .next && $0.photoCount > 0
            && !excludedContinents.contains($0.continentCode ?? continents[$0.countryISO2 ?? ""] ?? "") }
        let groups = Dictionary(grouping: eligible) { CanonicalPlaceResolver.effectiveCountryISO2($0) ?? "" }
        var result: [String: Double] = [:]
        let excluded = Set(RecordSettings.blacklistedCountryISOs.map(normalizedISO2))
        for (iso, group) in groups where !iso.isEmpty && !excluded.contains(iso) {
            let total = coarsestSum(group) { Double($0.photoCount) }
            if total > 0 { result[iso] = total }
        }
        return result
    }

    #endif

    /// Normalize raw per-country values to a ramp position t in [0, 1] (log for magnitude, rank for
    /// recency). Ties map to the same t.
    static func normalized(_ values: [String: Double], _ metric: DataMapMetric) -> [String: Double] {
        guard !values.isEmpty else { return [:] }
        var out: [String: Double] = [:]
        if metric.usesLogScale {
            let logs = values.mapValues { log($0 + 1) }
            guard let lo = logs.values.min(), let hi = logs.values.max() else { return [:] }
            let span = max(hi - lo, 0.0001)
            for (c, lv) in logs { out[c] = (lv - lo) / span }
        } else {
            let distinct = Array(Set(values.values)).sorted()
            let rank = Dictionary(uniqueKeysWithValues: distinct.enumerated().map { ($1, $0) })
            let steps = max(distinct.count - 1, 1)
            for (c, val) in values { out[c] = distinct.count == 1 ? 1.0 : Double(rank[val] ?? 0) / Double(steps) }
        }
        return out
    }

    /// Marked-country fills (ISO2 -> color) for this metric.
    static func colors(_ marks: [PlaceMark], _ metric: DataMapMetric) -> [String: Color] {
        normalized(values(marks, metric), metric).mapValues { heatColor($0) }
    }

    /// The colors assigned to highlighted countries, sorted low -> high value, for a discrete legend.
    static func swatches(_ marks: [PlaceMark], _ metric: DataMapMetric) -> [Color] {
        let v = values(marks, metric)
        let n = normalized(v, metric)
        return v.sorted { $0.value < $1.value }.compactMap { n[$0.key].map(heatColor) }
    }

    /// Sum `value` over the coarsest granularity that has any (country, else region, else city, else
    /// airport) so multi-level photo/day counts aren't summed across levels.
    private static func coarsestSum(_ group: [PlaceMark], _ value: (PlaceMark) -> Double) -> Double {
        for kind in [PlaceKind.country, .region, .city, .airport] {
            // These explicit kinds cannot be the legacy .custom fallback. Compare the
            // stored value directly, without decoding an enum or allocating a filtered array.
            let rawKind = kind.rawValue
            var sum = 0.0
            for mark in group where mark.kindRaw == rawKind { sum += value(mark) }
            if sum > 0 { return sum }
        }
        return group.reduce(0) { $0 + value($1) }
    }

    // MARK: - Heat ramp

    private static let stops: [(Double, (Double, Double, Double))] = [
        (0.0, (0.22, 0.45, 0.95)),   // blue
        (0.35, (0.16, 0.78, 0.74)),  // teal
        (0.6, (0.56, 0.80, 0.22)),   // green
        (0.8, (0.98, 0.70, 0.16)),   // amber
        (1.0, (0.95, 0.29, 0.24)),   // red
    ]

    /// Interpolate the cool->warm heat ramp at `t` in [0, 1].
    static func heatColor(_ t: Double) -> Color {
        let x = min(max(t, 0), 1)
        for i in 1..<stops.count where x <= stops[i].0 {
            let (t0, c0) = stops[i - 1]
            let (t1, c1) = stops[i]
            let f = (x - t0) / max(t1 - t0, 0.0001)
            return Color(red: c0.0 + (c1.0 - c0.0) * f,
                         green: c0.1 + (c1.1 - c0.1) * f,
                         blue: c0.2 + (c1.2 - c0.2) * f)
        }
        let last = stops.last!.1
        return Color(red: last.0, green: last.1, blue: last.2)
    }
}

/// Distinct photos per country, derived from the photo metadata cache: deduplicated by asset id (one
/// entry per photo) and binned into countries by point-in-polygon, memoized per ~11km cell so a dense
/// city is one lookup. This is the SOURCE OF TRUTH for the "photos" metric and matches the photo
/// pins, instead of `PlaceMark.photoCount` which accumulates across imports and overcounts. Cached for
/// the session using actual source/filter/access revisions, not collection sizes.
/// The lock owns all memo access; prewarm performs the same read-only work off the main actor.
#if !os(tvOS)
nonisolated enum PhotoCountIndex {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: [String: Int]?
    nonisolated(unsafe) private static var cachedKey: Int?

    static func countsByCountry() -> [String: Int] {
        lock.lock()
        defer { lock.unlock() }
        // Check before loading the cache: warm heatmap reads must not re-decode a large index
        // discarded under memory pressure. Same-count edits and all preference changes invalidate.
        let key = PhotoMetadataStore.projectionFingerprint
        if let c = cached, cachedKey == key { return c }
        return Log.measure("datamap.photos") {
            let spots = PhotoMetadataStore.sharedViewableSpots()
            let excluded = Set(RecordSettings.blacklistedCountryISOs.map(normalizedISO2))
            let excludedContinents = Set(RecordSettings.blacklistedContinents.map { $0.uppercased() })
            let continents = GazetteerService.shared.continentByISO2
            let store = CountryGeometryStore.shared
            store.loadIfNeeded()
            store.loadAnchorsIfNeeded()   // cheap; enables the country bounds fast-path in countryISO2Containing
            var cellISO: [Int: String] = [:]   // country per ~0.1deg cell ("" = ocean / none), memoized
            var counts: [String: Int] = [:]
            for (_, m) in spots {
                let cell = Int((m.lat * 10).rounded()) * 100_000 + Int((m.lon * 10).rounded())
                let iso: String
                if let v = cellISO[cell] { iso = v }
                else {
                    let found = store.countryISO2Containing(CLLocationCoordinate2D(latitude: m.lat, longitude: m.lon))
                        .map(normalizedISO2) ?? ""
                    cellISO[cell] = found; iso = found
                }
                if !iso.isEmpty, !excluded.contains(iso),
                   !excludedContinents.contains(continents[iso] ?? "") {
                    counts[iso, default: 0] += 1
                }
            }
            cached = counts; cachedKey = key
            Log.atlas.info("PhotoCountIndex: \(spots.count, privacy: .public) photos -> \(counts.count, privacy: .public) countries")
            return counts
        }
    }

    /// Build the index without hitching the UI: the dominant cost (the multi-MB photo cache decode
    /// + filter and geometry passes) runs genuinely off-main against the locked geometry store.
    static func prewarm() async {
        _ = await Task.detached(priority: .utility) {
            countsByCountry()
        }.value
    }

    static func reset() {
        lock.lock(); defer { lock.unlock() }
        cached = nil; cachedKey = nil
    }
}

/// One small presentation per metric and source revision. SwiftUI scrolling/pager updates do
/// not re-read every SwiftData presence-day array or aggregate colors and legends separately.
// Isolate the entry point, not the destructor. The back-deployed isolated-deinit shim can
// crash on release; private memo state is accessed only through the main-actor method below.
nonisolated final class DataMapPresentationCache {
    struct Presentation {
        let values: [String: Double]
        let colors: [String: Color]
        let swatches: [Color]
    }
    private struct Key: Equatable {
        let controller: ObjectIdentifier
        let marks: UInt
        let photos: Int
        let calendar: Calendar
    }
    private var cached: [DataMapMetric: (key: Key, value: Presentation)] = [:]

    @MainActor func presentation(marks: MarkController, metric: DataMapMetric) -> Presentation {
        let next = Key(controller: ObjectIdentifier(marks), marks: marks.revision,
                       photos: metric == .photos ? PhotoMetadataStore.projectionFingerprint : 0,
                       calendar: .current)
        if let entry = cached[metric], entry.key == next { return entry.value }
        #if DEBUG || BENCH
        if BenchMode.isUIBench { BenchProbe.shared.dataMapPresentationBuilt() }
        #endif
        let value = Log.measure("datamap.presentation") {
            let values = DataMapMetric.values(marks.marks, metric)
            let normalized = DataMapMetric.normalized(values, metric)
            let colors = normalized.mapValues(DataMapMetric.heatColor)
            let swatches = values.sorted {
                $0.value == $1.value ? $0.key < $1.key : $0.value < $1.value
            }.compactMap { colors[$0.key] }
            return Presentation(values: values, colors: colors, swatches: swatches)
        }
        cached[metric] = (next, value)
        return value
    }
}

#endif
