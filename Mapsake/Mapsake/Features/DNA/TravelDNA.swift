//
//  TravelDNA.swift
//  Mapsake
//
//  Travel DNA: a travel personality computed entirely on-device from existing data (marks, the
//  bundled gazetteer, cached photo metadata). Six trait axes scored 0..1 against fixed anchors,
//  a named archetype via nearest-prototype matching, a "flavor" secondary, and evidence facts.
//  Photo GPS altitude is read on-device only and never synced or shared. No schema changes,
//  no CloudKit changes, no network. Surfaces: a Profile tile, a dedicated screen, a Passport card.
//

import OSLog
import SwiftUI
import UIKit

// MARK: - Traits

/// The six trait axes, in fixed top-to-bottom display order. Score 0 = left pole, 1 = right pole.
/// Terrain is conditional: absent unless enough photos carry GPS altitude.
nonisolated enum DNATrait: Int, CaseIterable, Identifiable, Sendable {
    case habitat, pace, reach, climate, path, terrain
    var id: Int { rawValue }

    var name: String {
        switch self {
        case .habitat: String(localized: "Habitat")
        case .pace: String(localized: "Pace")
        case .reach: String(localized: "Reach")
        case .climate: String(localized: "Climate")
        case .path: String(localized: "Path")
        case .terrain: String(localized: "Terrain")
        }
    }

    /// The score-0 pole label.
    var lowPole: String {
        switch self {
        case .habitat: String(localized: "Wild")
        case .pace: String(localized: "Fast")
        case .reach: String(localized: "Near")
        case .climate: String(localized: "Sun")
        case .path: String(localized: "Easy")
        case .terrain: String(localized: "Lowland")
        }
    }

    /// The score-1 pole label.
    var highPole: String {
        switch self {
        case .habitat: String(localized: "Urban")
        case .pace: String(localized: "Slow")
        case .reach: String(localized: "Far")
        case .climate: String(localized: "Snow")
        case .path: String(localized: "Rare")
        case .terrain: String(localized: "Highland")
        }
    }

    /// Lean label for a score: "Urban 62" (canvas) or "Urban · 62" (trait bars).
    func lean(_ score: Double, dotted: Bool = false) -> String {
        let sep = dotted ? " · " : " "
        return score >= 0.5
            ? "\(highPole)\(sep)\(Int((score * 100).rounded()))"
            : "\(lowPole)\(sep)\(Int(((1 - score) * 100).rounded()))"
    }
}

// MARK: - Archetypes

/// A travel personality prototype. Matching is nearest-prototype over the present axes
/// (RMS distance, normalized by axis count so 5-axis users compare fairly).
nonisolated struct DNAArchetype: Identifiable, Sendable {
    let key: String        // stable identifier, never localized
    let vector: [Double]   // habitat, pace, reach, climate, path, terrain
    var id: String { key }

    var name: String {
        switch key {
        case "citySprinter": String(localized: "City Sprinter")
        case "metropolitanSoul": String(localized: "Metropolitan Soul")
        case "offGridPioneer": String(localized: "Off-Grid Pioneer")
        case "trailblazer": String(localized: "Trailblazer")
        case "globeTrotter": String(localized: "Globe-Trotter")
        case "slowNomad": String(localized: "Slow Nomad")
        case "frontierSeeker": String(localized: "Frontier Seeker")
        case "sunChaser": String(localized: "Sun Chaser")
        case "weekendWanderer": String(localized: "Weekend Wanderer")
        case "localSoul": String(localized: "Local Soul")
        case "summitSeeker": String(localized: "Summit Seeker")
        default: String(localized: "Free Spirit")
        }
    }

    static let all: [DNAArchetype] = [
        DNAArchetype(key: "citySprinter",     vector: [0.90, 0.10, 0.50, 0.45, 0.30, 0.20]),
        DNAArchetype(key: "metropolitanSoul", vector: [0.90, 0.70, 0.45, 0.45, 0.25, 0.20]),
        DNAArchetype(key: "offGridPioneer",   vector: [0.10, 0.60, 0.60, 0.50, 0.90, 0.60]),
        DNAArchetype(key: "trailblazer",      vector: [0.25, 0.30, 0.70, 0.50, 0.80, 0.55]),
        DNAArchetype(key: "globeTrotter",     vector: [0.60, 0.20, 0.95, 0.45, 0.55, 0.40]),
        DNAArchetype(key: "slowNomad",        vector: [0.50, 0.90, 0.60, 0.40, 0.45, 0.35]),
        DNAArchetype(key: "frontierSeeker",   vector: [0.30, 0.45, 0.85, 0.60, 0.85, 0.50]),
        DNAArchetype(key: "sunChaser",        vector: [0.50, 0.70, 0.40, 0.10, 0.35, 0.25]),
        DNAArchetype(key: "weekendWanderer",  vector: [0.60, 0.25, 0.20, 0.45, 0.30, 0.30]),
        DNAArchetype(key: "localSoul",        vector: [0.55, 0.85, 0.10, 0.45, 0.25, 0.30]),
        DNAArchetype(key: "summitSeeker",     vector: [0.20, 0.55, 0.50, 0.70, 0.70, 0.95]),
        DNAArchetype(key: "freeSpirit",       vector: [0.50, 0.50, 0.55, 0.45, 0.55, 0.45]),
    ]

    static func named(_ key: String) -> DNAArchetype? { all.first { $0.key == key } }
}

// MARK: - Result

/// One evidence fact ("What shaped this"), tied to the trait that drove it.
nonisolated struct DNAFact: Identifiable, Sendable {
    let id: Int
    let trait: DNATrait
    let text: String
}

/// The computed Travel DNA. Value type so it crosses actors freely; cached by fingerprint.
nonisolated struct TravelDNAResult: Sendable {
    let present: [DNATrait]     // 5 or 6 axes, fixed order (terrain conditional)
    let scores: [Double]        // aligned with `present`
    let primaryKey: String?
    let flavorKey: String?
    let visitedCountries: Int
    let facts: [DNAFact]
    let fingerprint: String

    /// Fewer than 3 visited countries: no archetype anywhere, all surfaces show the forming state.
    var forming: Bool { visitedCountries < 3 }
    var primary: DNAArchetype? { primaryKey.flatMap(DNAArchetype.named) }
    var flavor: DNAArchetype? { flavorKey.flatMap(DNAArchetype.named) }
    func score(_ trait: DNATrait) -> Double? {
        present.firstIndex(of: trait).map { scores[$0] }
    }
}

// MARK: - Pure math

nonisolated enum TravelDNA {

    // Anchor normalizers (raw metric -> 0..1), clamped.
    static func clamp01(_ v: Double) -> Double { max(0, min(1, v)) }
    static func normHabitat(medianCityPop: Double) -> Double {
        clamp01((log10(medianCityPop) - log10(5e3)) / (log10(5e6) - log10(5e3)))
    }
    static func normPace(medianDays: Double) -> Double { clamp01((medianDays - 2) / (21 - 2)) }
    static func normReach(medianKm: Double) -> Double { clamp01((medianKm - 500) / (12000 - 500)) }
    static func normClimate(meanAbsLat: Double) -> Double { clamp01((meanAbsLat - 10) / (60 - 10)) }
    static func normTerrain(medianAltitudeM: Double) -> Double { clamp01((medianAltitudeM - 50) / (2500 - 50)) }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let mid = s.count / 2
        return s.count.isMultiple(of: 2) ? (s[mid - 1] + s[mid]) / 2 : s[mid]
    }

    /// Nearest-prototype match over the present axes. RMS distance normalized by axis count.
    /// When the two nearest are within 0.03, the more specific archetype (higher-variance vector
    /// over the present axes) wins the primary slot.
    static func match(present: [DNATrait], scores: [Double]) -> (primary: DNAArchetype, flavor: DNAArchetype)? {
        guard present.count >= 2, present.count == scores.count else { return nil }
        func distance(_ proto: DNAArchetype) -> Double {
            var sum = 0.0
            for (i, trait) in present.enumerated() {
                let d = scores[i] - proto.vector[trait.rawValue]
                sum += d * d
            }
            return (sum / Double(present.count)).squareRoot()
        }
        func variance(_ proto: DNAArchetype) -> Double {
            let vals = present.map { proto.vector[$0.rawValue] }
            let mean = vals.reduce(0, +) / Double(vals.count)
            return vals.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(vals.count)
        }
        var ranked = DNAArchetype.all.map { ($0, distance($0)) }.sorted { $0.1 < $1.1 }
        if ranked.count >= 2, ranked[1].1 - ranked[0].1 < 0.03,
           variance(ranked[1].0) > variance(ranked[0].0) {
            ranked.swapAt(0, 1)
        }
        return (ranked[0].0, ranked[1].0)
    }

    // MARK: Colors

    /// N trait colors derived from the lens palette [visited, lived, next]: the three colors as
    /// gradient stops at t = 0 / 0.5 / 1, sampled at N evenly spaced points with the hue
    /// interpolated along the shortest path (linear s and l). Re-derives live on recolor.
    static func traitColors(visited: Color, lived: Color, next: Color, count: Int) -> [Color] {
        let stops = [visited, lived, next].map(hsl(of:))
        var out: [Color] = []
        for i in 0..<max(1, count) {
            let t = count <= 1 ? 0 : Double(i) / Double(count - 1)
            let seg = t < 0.5 ? 0 : 1
            let lt = (t - Double(seg) * 0.5) * 2
            let a = stops[seg], b = stops[seg + 1]
            out.append(color(hue: lerpHue(a.h, b.h, lt), sat: a.s + (b.s - a.s) * lt, light: a.l + (b.l - a.l) * lt))
        }
        return out
    }

    /// The vivid Passport card / share background: the accent mixed toward near-black at three
    /// stops (a 165 degree gradient in the design).
    static func vividStops(accent: Color) -> [Color] {
        [mix(accent, Color(red: 0x12 / 255, green: 0x10 / 255, blue: 0x1E / 255), 0.86),
         mix(accent, Color(red: 0x22 / 255, green: 0x14 / 255, blue: 0x26 / 255), 0.55),
         mix(accent, .black, 0.12)]
    }

    /// Linear RGB mix of `a` toward `b` by `t` (matches the design reference exactly, unlike the
    /// perceptual `Color.mix`).
    static func mix(_ a: Color, _ b: Color, _ t: Double) -> Color {
        let ca = rgba(of: a), cb = rgba(of: b)
        return Color(.sRGB,
                     red: ca.r + (cb.r - ca.r) * t,
                     green: ca.g + (cb.g - ca.g) * t,
                     blue: ca.b + (cb.b - ca.b) * t,
                     opacity: 1)
    }

    static func rgba(of color: Color) -> (r: Double, g: Double, b: Double, a: Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b), Double(a))
    }

    private static func hsl(of c: Color) -> (h: Double, s: Double, l: Double) {
        let v = rgba(of: c)
        let mx = max(v.r, v.g, v.b), mn = min(v.r, v.g, v.b)
        var h = 0.0, s = 0.0
        let l = (mx + mn) / 2
        if mx != mn {
            let d = mx - mn
            s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
            if mx == v.r { h = (v.g - v.b) / d + (v.g < v.b ? 6 : 0) }
            else if mx == v.g { h = (v.b - v.r) / d + 2 }
            else { h = (v.r - v.g) / d + 4 }
            h *= 60
        }
        return (h, s, l)
    }

    private static func color(hue: Double, sat: Double, light: Double) -> Color {
        let h = ((hue.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)
        let c = (1 - abs(2 * light - 1)) * sat
        let x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1))
        let m = light - c / 2
        let (r, g, b): (Double, Double, Double) =
            h < 60 ? (c, x, 0) : h < 120 ? (x, c, 0) : h < 180 ? (0, c, x)
            : h < 240 ? (0, x, c) : h < 300 ? (x, 0, c) : (c, 0, x)
        return Color(.sRGB, red: r + m, green: g + m, blue: b + m, opacity: 1)
    }

    private static func lerpHue(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (((b - a + 540).truncatingRemainder(dividingBy: 360)) - 180) * t
    }

    // MARK: Compute

    /// Great-circle distance in km (haversine).
    static func distanceKm(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6371.0
        let dLat = (lat2 - lat1) * .pi / 180
        let dLon = (lon2 - lon1) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180) * cos(lat2 * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * atan2(a.squareRoot(), (1 - a).squareRoot())
    }

    /// Photo altitudes from the on-device metadata cache, honoring the Record photo filters
    /// (exclusions, screenshots/edited, devices, altitude/speed caps) so in-flight shots that are
    /// filtered off the map don't skew Terrain. Never leaves the device. Also returns the total
    /// cached-photo count for the cache fingerprint.
    static func photoAltitudes() -> (altitudes: [Double], totalPhotos: Int) {
        #if os(tvOS)
        return ([], 0)
        #else
        let excluded = PhotoMetadataStore.excludedAssetIDs
        let noShots = RecordSettings.excludeScreenshots
        let noEdits = RecordSettings.excludeEdited
        let disabled = RecordSettings.disabledDevices
        let altCap: Double? = RecordSettings.altitudeEnabled ? RecordSettings.maxAltitudeMeters : nil
        let speedCap: Double? = RecordSettings.speedEnabled ? RecordSettings.maxSpeedMetersPerSec : nil
        var out: [Double] = []
        let metas = PhotoMetadataStore.load()
        for (id, m) in metas {
            guard let alt = m.altitude else { continue }
            if excluded.contains(id) { continue }
            if noShots && m.screenshot { continue }
            if noEdits && m.edited { continue }
            if let d = m.device, disabled.contains(d) { continue }
            if let cap = altCap, alt > cap { continue }
            if let cap = speedCap, let s = m.speed, s > cap { continue }
            out.append(alt)
        }
        return (out, metas.count)
        #endif
    }

    /// The full computation. Runs off the main actor; all inputs are value types snapshotted on main.
    static func compute(_ input: DNAInput, photoEvidence: (altitudes: [Double], totalPhotos: Int)? = nil) -> TravelDNAResult {
        // Habitat: median population of marked cities.
        var populations: [Double] = []
        for id in input.cityGazetteerIDs {
            if let pop = GazetteerService.shared.cityPopulation(id: id), pop > 0 {
                populations.append(Double(pop))
            }
        }
        let habitat = median(populations).map(normHabitat(medianCityPop:)) ?? 0.5

        // Pace: median days spent per country (countries with any day data).
        let pace = median(input.daysPerCountry).map { normPace(medianDays: $0) } ?? 0.5

        // Reach: median great-circle distance of marks from home (or its fallbacks).
        let home = input.resolvedHome
        var distances: [Double] = []
        var farthest: (name: String, km: Double)?
        if let home {
            for m in input.coordinates {
                let km = distanceKm(home.lat, home.lon, m.lat, m.lon)
                distances.append(km)
                if km > (farthest?.km ?? -1) { farthest = (m.name, km) }
            }
        }
        let reach = median(distances).map(normReach(medianKm:)) ?? 0.5

        // Climate: mean absolute latitude of marks.
        let absLats = input.coordinates.map { abs($0.lat) }
        let meanAbsLat = absLats.isEmpty ? nil : absLats.reduce(0, +) / Double(absLats.count)
        let climate = meanAbsLat.map(normClimate(meanAbsLat:)) ?? 0.5

        // Path: the existing Rarity pipeline's overall score, mapped 0..1.
        let path = input.rarity01.map(clamp01) ?? 0.5

        // Terrain: median photo GPS altitude; the axis is absent under 20 altitude-carrying photos.
        let (altitudes, totalPhotos) = photoEvidence ?? photoAltitudes()
        let terrain: Double? = altitudes.count >= 20 ? median(altitudes).map(normTerrain(medianAltitudeM:)) : nil

        var present: [DNATrait] = [.habitat, .pace, .reach, .climate, .path]
        var scores: [Double] = [habitat, pace, reach, climate, path]
        if let terrain {
            present.append(.terrain)
            scores.append(terrain)
        }

        let matched = match(present: present, scores: scores)
        let facts = buildFacts(present: present, scores: scores, input: input,
                               populations: populations, distances: distances, farthest: farthest,
                               absLats: absLats, altitudes: altitudes)
        let fingerprint = "\(input.fingerprintBase)|p\(totalPhotos)"
        Log.dna.info("Computed Travel DNA: \(matched?.primary.key ?? "forming", privacy: .public), axes \(present.count), visited \(input.visitedCountries)")
        return TravelDNAResult(
            present: present, scores: scores,
            primaryKey: matched?.primary.key, flavorKey: matched?.flavor.key,
            visitedCountries: input.visitedCountries,
            facts: facts, fingerprint: fingerprint)
    }

    /// Three concrete facts for the axes that most drove the match (largest |score - 0.5|).
    private static func buildFacts(present: [DNATrait], scores: [Double], input: DNAInput,
                                   populations: [Double], distances: [Double],
                                   farthest: (name: String, km: Double)?,
                                   absLats: [Double], altitudes: [Double]) -> [DNAFact] {
        let ranked = zip(present, scores).sorted { abs($0.1 - 0.5) > abs($1.1 - 0.5) }
        var facts: [DNAFact] = []
        for (trait, score) in ranked {
            guard facts.count < 3 else { break }
            guard let text = fact(for: trait, score: score, input: input, populations: populations,
                                  distances: distances, farthest: farthest, absLats: absLats,
                                  altitudes: altitudes) else { continue }
            facts.append(DNAFact(id: trait.rawValue, trait: trait, text: text))
        }
        return facts
    }

    private static func fact(for trait: DNATrait, score: Double, input: DNAInput,
                             populations: [Double], distances: [Double],
                             farthest: (name: String, km: Double)?,
                             absLats: [Double], altitudes: [Double]) -> String? {
        func grouped(_ v: Double) -> String { Int(v.rounded()).formatted() }
        switch trait {
        case .habitat:
            guard !populations.isEmpty else { return nil }
            if score >= 0.5 {
                let big = populations.filter { $0 >= 500_000 }.count
                let n = Int((Double(big) / Double(populations.count) * 10).rounded())
                guard n > 0 else { return nil }
                let share = "\(n * 10)%"
                return String(localized: "\(share) of your marked cities have more than 500,000 residents.")
            }
            let small = populations.filter { $0 < 50_000 }.count
            let n = Int((Double(small) / Double(populations.count) * 10).rounded())
            guard n > 0 else { return nil }
            let share = "\(n * 10)%"
            return String(localized: "\(share) of your marks are towns with fewer than 50,000 residents.")
        case .pace:
            guard let days = median(input.daysPerCountry) else { return nil }
            return String(localized: "Median stay is \(Int(days.rounded())) days per country.")
        case .reach:
            guard !distances.isEmpty, let farthest else { return nil }
            let mean = distances.reduce(0, +) / Double(distances.count)
            return String(localized: "Your marks average \(grouped(mean)) km from home. The farthest, \(farthest.name), sits \(grouped(farthest.km)) km away.")
        case .climate:
            guard !absLats.isEmpty else { return nil }
            // The percentage travels as one pre-formatted argument ("62%") so no bare % ends up
            // in the extracted format string.
            func pct(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }
            if score >= 0.5 {
                let share = Double(absLats.filter { $0 > 45 }.count) / Double(absLats.count)
                return String(localized: "\(pct(share)) of your marks sit above 45 degrees latitude.")
            }
            let tropics = Double(absLats.filter { $0 <= 23.44 }.count) / Double(absLats.count)
            if tropics >= 0.5 {
                return String(localized: "\(pct(tropics)) of your marks sit between the tropics.")
            }
            let below = Double(absLats.filter { $0 < 35 }.count) / Double(absLats.count)
            return String(localized: "\(pct(below)) of your marks sit below 35 degrees latitude.")
        case .path:
            guard let top = input.rarityHighlight else { return nil }
            return String(localized: "\(top.count) of your places rank \(top.tierName) on the rarity scale.")
        case .terrain:
            guard altitudes.count >= 20, let med = median(altitudes), let peak = altitudes.max() else { return nil }
            return String(localized: "Your photos average \(grouped(med)) m above sea level. The highest was taken at \(grouped(peak)) m.")
        }
    }
}

// MARK: - Compute input (snapshotted on the main actor)

/// Everything the off-main computation needs, gathered as plain values from SwiftData / AppState
/// on the main actor so the math never touches an actor-isolated object.
nonisolated struct DNAInput: Sendable {
    struct Coordinate: Sendable {
        let lat: Double
        let lon: Double
        let name: String
    }

    var cityGazetteerIDs: [String] = []
    var daysPerCountry: [Double] = []
    var coordinates: [Coordinate] = []      // marks with coordinates (visited + lived)
    var home: (lat: Double, lon: Double)?
    var livedCoordinates: [Coordinate] = []
    var rarity01: Double?
    var rarityHighlight: (count: Int, tierName: String)?
    var visitedCountries = 0
    var fingerprintBase = ""

    /// Home pin, else the centroid of lived marks, else the densest visited cluster.
    var resolvedHome: (lat: Double, lon: Double)? {
        if let home { return home }
        if !livedCoordinates.isEmpty {
            let lat = livedCoordinates.map(\.lat).reduce(0, +) / Double(livedCoordinates.count)
            let lon = livedCoordinates.map(\.lon).reduce(0, +) / Double(livedCoordinates.count)
            return (lat, lon)
        }
        return densestCluster
    }

    /// Centroid of the busiest 5-degree grid cell of visited marks: a stable "where trips start"
    /// stand-in when neither a home pin nor lived marks exist.
    private var densestCluster: (lat: Double, lon: Double)? {
        guard !coordinates.isEmpty else { return nil }
        var cells: [String: [Coordinate]] = [:]
        for c in coordinates {
            let key = "\(Int((c.lat / 5).rounded(.down)))|\(Int((c.lon / 5).rounded(.down)))"
            cells[key, default: []].append(c)
        }
        guard let densest = cells.values.max(by: { $0.count < $1.count }) else { return nil }
        let lat = densest.map(\.lat).reduce(0, +) / Double(densest.count)
        let lon = densest.map(\.lon).reduce(0, +) / Double(densest.count)
        return (lat, lon)
    }
}

// MARK: - Observable cache

/// Owns the lazily recomputed, fingerprint-cached Travel DNA. One instance lives in the
/// environment (created by RootView); the Profile tile, dedicated screen, and Passport card all
/// read it. Recompute triggers: surface appearance and mark-count changes (imports), keyed by
/// (mark count, photo count, home pin) so unchanged data never recomputes.
@Observable @MainActor
final class TravelDNAModel {
    private(set) var result: TravelDNAResult?
    private(set) var computing = false
    @ObservationIgnored private var quickFingerprint = ""

    /// Cheap gate called from `.task` / `.onAppear` on each surface.
    func refreshIfNeeded(_ marks: MarkController) {
        let quick = Self.quickFingerprint(marks)
        guard result == nil || quick != quickFingerprint else { return }
        guard !computing else { return }
        quickFingerprint = quick
        Task { await refresh(marks) }
    }

    func refresh(_ marks: MarkController, photoEvidence: (altitudes: [Double], totalPhotos: Int)? = nil) async {
        computing = true
        defer { computing = false }
        let input = Self.snapshot(marks)
        Log.dna.debug("Refreshing Travel DNA: \(input.coordinates.count) located marks, \(input.cityGazetteerIDs.count) cities")
        let computed = await Task.detached(priority: .utility) { TravelDNA.compute(input, photoEvidence: photoEvidence) }.value
        result = computed
    }

    private static func quickFingerprint(_ marks: MarkController) -> String {
        let p = marks.profile
        return "m\(marks.markCount)|h\(p?.homeLatitude ?? 0),\(p?.homeLongitude ?? 0)"
    }

    /// Gather plain-value inputs on the main actor. Travel evidence = visited + lived marks
    /// (a wish-list of "next" places is aspiration, not personality).
    private static func snapshot(_ marks: MarkController) -> DNAInput {
        var input = DNAInput()
        let counted: Set<String> = [TravelStatus.visited.rawValue, TravelStatus.lived.rawValue]
        var byCountry: [String: [PlaceMark]] = [:]
        for m in marks.marks where counted.contains(m.statusRaw) {
            if m.kind == .city, let id = m.gazetteerID { input.cityGazetteerIDs.append(id) }
            if let lat = m.latitude, let lon = m.longitude, m.kind != .continent {
                let c = DNAInput.Coordinate(lat: lat, lon: lon, name: m.name)
                input.coordinates.append(c)
                if m.status == .lived { input.livedCoordinates.append(c) }
            }
            if let iso = m.countryISO2, !iso.isEmpty {
                byCountry[normalizedISO2(iso), default: []].append(m)
            }
        }
        // Use the same overlapping visit and manual correction rules as the Atlas.
        for (_, group) in byCountry {
            let days = VisitDuration.country(group).total
            if days > 0 { input.daysPerCountry.append(Double(days)) }
        }
        if let p = marks.profile, let lat = p.homeLatitude, let lon = p.homeLongitude {
            input.home = (lat, lon)
        }
        let visited = marks.countryCodes(status: .visited)
        let lived = marks.countryCodes(status: .lived)
        input.visitedCountries = visited.count
        if let rarity = RaritySummary.build(countryISOs: visited.union(lived)) {
            input.rarity01 = Double(rarity.overallScore) / 100
            // The highest tier that has any countries, for the "N of your places rank Epic" fact.
            for tier in RarityTier.allCases.reversed() {
                if let n = rarity.tierCounts[tier], n > 0 {
                    input.rarityHighlight = (n, String(localized: String.LocalizationValue(tierLabelKey(tier))))
                    break
                }
            }
        }
        input.fingerprintBase = quickFingerprint(marks)
        return input
    }

    /// RarityTier.label is a LocalizedStringKey (view-facing); the evidence fact needs the same
    /// word as a String, resolved through the same catalog entries.
    private static func tierLabelKey(_ tier: RarityTier) -> String {
        switch tier {
        case .common: "Common"
        case .uncommon: "Uncommon"
        case .rare: "Rare"
        case .epic: "Epic"
        case .legendary: "Legendary"
        }
    }
}

// MARK: - DEBUG fixture self-check

#if DEBUG
extension TravelDNA {
    /// Deterministic check against the design handoff's fixtures.json. Logs pass/fail; call from
    /// a DEBUG-only path. Keeps the Swift port honest against the reference implementation.
    static func runFixtureChecks() {
        func check(_ name: String, _ traits: [DNATrait: Double], _ wantPrimary: String, _ wantFlavor: String) {
            let present = DNATrait.allCases.filter { traits[$0] != nil }
            let scores = present.map { traits[$0]! }
            guard let m = match(present: present, scores: scores) else {
                Log.dna.error("DNA fixture \(name, privacy: .public): no match produced")
                return
            }
            let ok = m.primary.key == wantPrimary && m.flavor.key == wantFlavor
            Log.dna.log(level: ok ? .info : .error,
                        "DNA fixture \(name, privacy: .public): \(m.primary.key, privacy: .public) / \(m.flavor.key, privacy: .public) \(ok ? "PASS" : "FAIL (want \(wantPrimary)/\(wantFlavor))", privacy: .public)")
        }
        check("global", [.habitat: 0.62, .pace: 0.22, .reach: 0.93, .climate: 0.38, .path: 0.55, .terrain: 0.41],
              "globeTrotter", "freeSpirit")
        check("mountains", [.habitat: 0.18, .pace: 0.58, .reach: 0.52, .climate: 0.72, .path: 0.74, .terrain: 0.95],
              "summitSeeker", "offGridPioneer")
        check("sun", [.habitat: 0.48, .pace: 0.82, .reach: 0.34, .climate: 0.08, .path: 0.32],
              "sunChaser", "slowNomad")

        let lens = (v: Color(hexRGBA: "F59E33FF")!, l: Color(hexRGBA: "42CC8CFF")!, n: Color(hexRGBA: "5C9EFCFF")!)
        let expect6 = ["F59E33", "AAE638", "3ED553", "45D8B3", "4ED2EC", "5C9EFC"]
        let got6 = traitColors(visited: lens.v, lived: lens.l, next: lens.n, count: 6).map { String($0.hexRGBA.prefix(6)) }
        func close(_ a: String, _ b: String) -> Bool {
            guard let x = UInt32(a, radix: 16), let y = UInt32(b, radix: 16) else { return false }
            for shift in stride(from: 0, through: 16, by: 8) {
                let ca = Int((x >> shift) & 0xFF), cb = Int((y >> shift) & 0xFF)
                if abs(ca - cb) > 2 { return false }
            }
            return true
        }
        let colorsOK = zip(got6, expect6).allSatisfy { close($0, $1) }
        Log.dna.log(level: colorsOK ? .info : .error,
                    "DNA fixture colors: \(got6.joined(separator: " "), privacy: .public) \(colorsOK ? "PASS" : "FAIL", privacy: .public)")
    }
}
#endif
