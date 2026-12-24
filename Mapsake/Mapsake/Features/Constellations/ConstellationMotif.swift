//
//  ConstellationMotif.swift
//  Mapsake
//
//  The curated motif vocabulary: the ~14 user-facing "recurring things you photograph"
//  (doorways, coastlines, meals, ...) each mapped from a whitelist of raw Vision
//  scene-classification identifiers. The index stores RAW identifiers, so this mapping can
//  be tuned (add/move/drop ids) with only a scoring re-run, never a re-index. Identifiers
//  that this OS's taxonomy doesn't know are validated at runtime and logged once.
//

import Foundation
import SwiftUI
import OSLog
#if canImport(Vision)
import Vision
#endif

/// `nonisolated`: the mapping runs inside the extractor / engine detached passes.
nonisolated enum ConstellationMotif: String, Codable, CaseIterable, Sendable, Identifiable {
    case doorways
    case coastlines
    case meals
    case towers
    case gardens
    case skylines
    case boats
    case mountains
    case waterways
    case streets
    case museums
    case rails
    case castles
    case winter
    case deserts
    case tropics
    case festivals
    case sunsets
    case animals
    case forests
    case drinks

    var id: String { rawValue }

    /// Raw Vision classifier identifiers that count toward this motif. Every id below was
    /// verified against the REAL `VNClassifyImageRequest.supportedIdentifiers()` taxonomy
    /// (1303 ids, dumped 2026-07-10); the original guessed list had 35 phantom ids and two
    /// entirely unsupported motifs (markets, sacred spaces), replaced by towers and boats.
    var labelIDs: [String] {
        switch self {
        case .doorways: ["door", "arch"]
        case .coastlines: ["beach", "shore", "ocean", "harbour", "pier"]
        case .meals: ["food", "restaurant", "dessert", "coffee", "seafood"]
        case .towers: ["tower", "belltower", "clock_tower", "bridge", "lighthouse"]
        case .gardens: ["garden", "park", "flower", "plant"]
        case .skylines: ["skyscraper", "cityscape"]
        case .boats: ["boat", "sailboat", "rowboat", "canoe", "kayak", "cruise_ship"]
        case .mountains: ["mountain", "cliff", "canyon", "hill", "volcano"]
        case .waterways: ["river", "lake", "waterfall"]
        case .streets: ["street", "alley", "road", "sidewalk", "crosswalk", "dirt_road"]
        case .museums: ["museum", "statue", "art", "painting"]
        case .rails: ["train", "railroad", "train_station", "track_rail", "streetcar", "tramway"]
        case .castles: ["castle", "ruins", "monument"]
        case .winter: ["snow", "ice", "glacier", "skiing", "winter_sport"]
        case .deserts: ["desert", "sand_dune", "cave"]
        case .tropics: ["island", "palm_tree", "jungle"]
        case .festivals: ["fireworks", "carnival", "ferris_wheel", "sparkler", "lantern",
                          "amusement_park", "rollercoaster"]
        case .sunsets: ["sunset_sunrise", "night_sky"]
        case .animals: ["dog", "cat", "bird", "horse", "elephant", "deer", "swan", "squirrel",
                        "cow", "sheep", "goat", "butterfly", "zoo", "aquarium"]
        case .forests: ["forest", "foliage", "blossom", "hiking", "trail", "camping", "tent"]
        case .drinks: ["wine", "sparkling_wine", "beer", "cocktail", "martini", "vineyard", "bar"]
        }
    }

    /// Reverse map raw classifier id -> motif, built once.
    static let byLabel: [String: ConstellationMotif] = {
        var map: [String: ConstellationMotif] = [:]
        for motif in allCases {
            for id in motif.labelIDs { map[id] = motif }
        }
        return map
    }()

    /// A raw label hit counts toward a motif only above this confidence (tunable at scoring time).
    static let hitConfidence: Float = 0.35

    /// The motifs present in one asset's stored label hits.
    static func motifs(in labels: [ConstellationIndex.LabelHit]) -> Set<ConstellationMotif> {
        var out: Set<ConstellationMotif> = []
        for hit in labels where hit.c >= hitConfidence {
            if let m = byLabel[hit.id.lowercased()] { out.insert(m) }
        }
        return out
    }

    var displayName: String {
        switch self {
        case .doorways: String(localized: "Doorways and arches")
        case .coastlines: String(localized: "Coastlines")
        case .meals: String(localized: "Meals")
        case .towers: String(localized: "Towers and bridges")
        case .gardens: String(localized: "Gardens")
        case .skylines: String(localized: "Skylines")
        case .boats: String(localized: "Boats and harbors")
        case .mountains: String(localized: "Mountains")
        case .waterways: String(localized: "Waterways")
        case .streets: String(localized: "Streets and lanes")
        case .museums: String(localized: "Museums and art")
        case .rails: String(localized: "Rails and stations")
        case .castles: String(localized: "Castles and ruins")
        case .winter: String(localized: "Winter")
        case .deserts: String(localized: "Deserts and caves")
        case .tropics: String(localized: "Tropics")
        case .festivals: String(localized: "Festivals and lights")
        case .sunsets: String(localized: "Sunsets and night skies")
        case .animals: String(localized: "Animals")
        case .forests: String(localized: "Forests and trails")
        case .drinks: String(localized: "Drinks and vineyards")
        }
    }

    var systemImage: String {
        switch self {
        case .doorways: "door.left.hand.closed"
        case .coastlines: "water.waves"
        case .meals: "fork.knife"
        case .towers: "building.columns"
        case .gardens: "leaf"
        case .skylines: "building.2"
        case .boats: "sailboat"
        case .mountains: "mountain.2"
        case .waterways: "drop"
        case .streets: "road.lanes"
        case .museums: "paintpalette"
        case .rails: "tram"
        case .castles: "crown"
        case .winter: "snowflake"
        case .deserts: "sun.dust"
        case .tropics: "beach.umbrella"
        case .festivals: "fireworks"
        case .sunsets: "sun.horizon.fill"
        case .animals: "pawprint"
        case .forests: "tree"
        case .drinks: "wineglass"
        }
    }

    var tint: Color {
        switch self {
        case .doorways: .orange
        case .coastlines: .cyan
        case .meals: .red
        case .towers: .purple
        case .gardens: .green
        case .skylines: .blue
        case .boats: .teal
        case .mountains: .brown
        case .waterways: .blue
        case .streets: .gray
        case .museums: .pink
        case .rails: .indigo
        case .castles: .mint
        case .winter: .cyan
        case .deserts: .brown
        case .tropics: .mint
        case .festivals: .pink
        case .sunsets: .orange
        case .animals: .yellow
        case .forests: .green
        case .drinks: .purple
        }
    }

    #if canImport(Vision)
    /// Intersect the whitelist against this OS's actual taxonomy; returns the ids the taxonomy
    /// does NOT know (each is dead weight until remapped). Logged once at index time.
    static func unknownLabelIDs() -> [String] {
        guard let supported = try? VNClassifyImageRequest().supportedIdentifiers() else { return [] }
        let known = Set(supported.map { $0.lowercased() })
        return byLabel.keys.filter { !known.contains($0) }.sorted()
    }

    /// Log every identifier this OS's classifier knows, chunked (whitelist design tooling).
    @discardableResult
    static func logFullTaxonomy() -> Int {
        guard let ids = try? VNClassifyImageRequest().supportedIdentifiers() else { return 0 }
        let sorted = ids.sorted()
        for chunk in stride(from: 0, to: sorted.count, by: 40) {
            let slice = sorted[chunk..<min(chunk + 40, sorted.count)].joined(separator: ",")
            Log.constellations.info("TAXONOMY[\(chunk, privacy: .public)]: \(slice, privacy: .public)")
        }
        return sorted.count
    }
    #endif
}
