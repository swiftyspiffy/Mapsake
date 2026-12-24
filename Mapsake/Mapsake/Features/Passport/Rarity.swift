//
//  Rarity.swift
//  Mapsake
//
//  "Off the beaten path": how unusual each place is to visit, from bundled tourism data
//  (World Bank international arrivals, baked into the gazetteer at build time; fewer tourists =
//  rarer). Drives the Passport rarity card + per-place rarity badges. Country-level scores cover
//  everywhere; a handful of famous cities carry their own (low) score and otherwise inherit the
//  country. All derived on-device from the visited set, so it works for friends + share snapshots.
//

import SwiftUI

/// Game-style rarity tier from a 0 (common) .. 100 (rarest) score.
enum RarityTier: Int, CaseIterable, Comparable, Sendable {
    case common, uncommon, rare, epic, legendary

    static func < (l: RarityTier, r: RarityTier) -> Bool { l.rawValue < r.rawValue }

    init(score: Int) {
        switch score {
        case ..<20: self = .common
        case ..<40: self = .uncommon
        case ..<60: self = .rare
        case ..<80: self = .epic
        default:    self = .legendary
        }
    }

    var label: LocalizedStringKey {
        switch self {
        case .common: "Common"
        case .uncommon: "Uncommon"
        case .rare: "Rare"
        case .epic: "Epic"
        case .legendary: "Legendary"
        }
    }

    /// Points a visit to a place of this tier is worth, biased hard toward the rare end so a few
    /// off-the-beaten-path countries outscore many touristy ones. Surfaced to the user for transparency.
    var points: Int {
        switch self {
        case .common: 1
        case .uncommon: 3
        case .rare: 5
        case .epic: 10
        case .legendary: 15
        }
    }

    /// Tier color, echoing the achievement medal palette so badges feel of a piece.
    var color: Color {
        switch self {
        case .common:    Color(white: 0.55)
        case .uncommon:  Color(red: 0.26, green: 0.80, blue: 0.55)   // green
        case .rare:      Color(red: 0.36, green: 0.62, blue: 0.99)   // blue
        case .epic:      Color(red: 0.66, green: 0.45, blue: 0.96)   // purple
        case .legendary: Color(red: 0.98, green: 0.78, blue: 0.25)   // gold
        }
    }
}

/// Resolve a stored mark's rarity score: cities use their own score when known, otherwise (and for
/// regions / airports / countries) the country's rarity. Continents/custom places have none.
enum Rarity {
    static func score(for mark: PlaceMark) -> Int? {
        let gaz = GazetteerService.shared
        switch mark.kind {
        case .city:
            if let id = mark.gazetteerID, let c = gaz.cityRarity(id: id) { return c }
            return mark.countryISO2.flatMap { gaz.rarity(forCountry: $0) }
        case .country:
            return (mark.countryISO2 ?? mark.gazetteerID).flatMap { gaz.rarity(forCountry: $0) }
        case .region, .airport:
            return mark.countryISO2.flatMap { gaz.rarity(forCountry: $0) }
        case .continent, .custom:
            return nil
        }
    }

    static func tier(for mark: PlaceMark) -> RarityTier? { score(for: mark).map(RarityTier.init) }
}

/// The Passport rarity card's data: an overall score/tier, a per-tier count of visited countries,
/// and the rarest countries you've reached. Built from the visited country ISO set.
struct RaritySummary {
    struct Item: Identifiable {
        let iso: String
        let name: String
        let score: Int
        var id: String { iso }
        var tier: RarityTier { RarityTier(score: score) }
        var flag: String { countryFlag(iso) }
    }

    let overallScore: Int
    /// Total rarity POINTS across the counted countries (each tier weighted by `RarityTier.points`).
    /// This is the headline score: a few legendary countries outweigh many common ones.
    let totalPoints: Int
    let tierCounts: [RarityTier: Int]
    let rarest: [Item]
    /// Every counted country with a rarity score, rarest first, for the "all countries" breakdown.
    let allItems: [Item]
    var overallTier: RarityTier { RarityTier(score: overallScore) }

    /// Points contributed by one tier (count × per-visit points), for the transparent breakdown bars.
    func points(for tier: RarityTier) -> Int { (tierCounts[tier] ?? 0) * tier.points }

    /// Build from a set of visited country ISO2 codes (e.g. `marks.countryCodes(status:)`).
    /// Returns nil when none of them have a rarity score. `rarestLimit` caps the highlight list.
    static func build(countryISOs: Set<String>, rarestLimit: Int = 6) -> RaritySummary? {
        let gaz = GazetteerService.shared
        var items: [Item] = []
        for iso in countryISOs {
            let key = normalizedISO2(iso)
            guard let score = gaz.rarity(forCountry: key) else { continue }
            items.append(Item(iso: key, name: PlaceNameLocalization.countryName(iso2: key), score: score))
        }
        guard !items.isEmpty else { return nil }
        let overall = Int((Double(items.reduce(0) { $0 + $1.score }) / Double(items.count)).rounded())
        var counts: [RarityTier: Int] = [:]
        for item in items { counts[item.tier, default: 0] += 1 }
        let total = items.reduce(0) { $0 + $1.tier.points }
        let sorted = items.sorted { $0.score > $1.score }
        return RaritySummary(overallScore: overall, totalPoints: total, tierCounts: counts,
                             rarest: Array(sorted.prefix(rarestLimit)), allItems: sorted)
    }
}

/// A small tier-colored badge, styled like `MedalBadge` so rarity reads as a sibling of achievements.
struct RarityBadge: View {
    let tier: RarityTier
    var size: CGFloat = 14
    var body: some View {
        Image(systemName: "sparkles")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(tier.color)
            .shadow(color: tier.color.opacity(0.5), radius: 2)
            .accessibilityLabel(Text(tier.label))
    }
}

/// Badge + tier name, for a place-story stat row.
struct RarityChip: View {
    let tier: RarityTier
    var body: some View {
        HStack(spacing: 6) {
            RarityBadge(tier: tier, size: 12)
            Text(tier.label).font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(tier.color.opacity(0.16), in: Capsule())
        .foregroundStyle(tier.color)
    }
}
