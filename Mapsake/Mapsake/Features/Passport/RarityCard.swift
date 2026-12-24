//
//  RarityCard.swift
//  Mapsake
//
//  The Passport "Rarity" card: how off the beaten path your map is. A big overall score + tier, a
//  per-tier breakdown of the countries you've reached, and your rarest destinations. Shareable like
//  every other passport card (vivid + classic variants via the per-card color editor).
//

import SwiftUI

struct RarityCard: View {
    let data: PassportData
    var theme: ShareTheme = .dark
    var vivid: Bool = true
    /// In the live Passport this shows a tappable "see all countries" row; the share image passes
    /// false so the rendered card carries no dead chevron.
    var interactive: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("RARITY").font(.caption.weight(.bold)).tracking(2).foregroundStyle(theme.subtext)
            if let r = data.rarity {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(r.totalPoints)")
                        .font(.system(size: 60, weight: .heavy, design: .rounded))
                        .foregroundStyle(theme.text)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("rarity points").font(.subheadline).foregroundStyle(theme.subtext)
                        RarityChip(tier: r.overallTier)
                    }
                }
                Text("Rarer places score more: Common 1, Uncommon 3, Rare 5, Epic 10, Legendary 15.")
                    .font(.caption).foregroundStyle(theme.subtext)
                tierBreakdown(r)
                if !r.rarest.isEmpty { rarestList(r) }
                if interactive, r.allItems.count > r.rarest.count { seeAllRow(r) }
            } else {
                Text("Mark places you've visited to see how off the beaten path your map is.")
                    .font(.subheadline).foregroundStyle(theme.subtext)
            }
            passportBrandFooter(data.brandColors, theme)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(RarityCardChrome(accent: data.accent, theme: theme, vivid: vivid))
    }

    /// Per-tier breakdown. Bars are sized by each tier's POINTS contribution (count × points), not raw
    /// count, so the legendary/epic weighting is visible at a glance; the trailing "N×P" shows the math.
    private func tierBreakdown(_ r: RaritySummary) -> some View {
        let maxPts = max(1, RarityTier.allCases.map { r.points(for: $0) }.max() ?? 1)
        return VStack(spacing: 7) {
            ForEach(RarityTier.allCases.reversed(), id: \.self) { tier in
                let n = r.tierCounts[tier] ?? 0
                HStack(spacing: 10) {
                    Text(tier.label).font(.caption.weight(.semibold)).foregroundStyle(theme.subtext)
                        .frame(width: 78, alignment: .leading)
                    GeometryReader { g in
                        Capsule().fill(theme.text.opacity(0.08))
                            .overlay(alignment: .leading) {
                                Capsule().fill(tier.color)
                                    .frame(width: max(n > 0 ? 4 : 0, g.size.width * CGFloat(r.points(for: tier)) / CGFloat(maxPts)))
                            }
                    }
                    .frame(height: 8)
                    Text(n > 0 ? "\(n)×\(tier.points)" : "0")
                        .font(.caption.weight(.bold)).foregroundStyle(theme.text)
                        .frame(width: 52, alignment: .trailing)
                }
            }
        }
    }

    private func seeAllRow(_ r: RaritySummary) -> some View {
        NavigationLink {
            RarityCountriesView(items: r.allItems, totalPoints: r.totalPoints)
        } label: {
            HStack {
                Text("See all \(r.allItems.count) countries")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(data.accent)
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(data.accent)
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    private func rarestList(_ r: RaritySummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Rarest places you've been").font(.caption.weight(.semibold)).foregroundStyle(theme.subtext)
            ForEach(r.rarest) { item in
                HStack(spacing: 8) {
                    Text(item.flag)
                    Text(item.name).shareSensitive(.places).font(.subheadline).foregroundStyle(theme.text).lineLimit(1)
                    Spacer(minLength: 8)
                    RarityBadge(tier: item.tier, size: 13)
                }
            }
        }
    }
}

/// The full, transparent breakdown of every tracked country by rarity: flag, name, tier, and the
/// points it contributes, rarest first. Opened from the rarity card's "See all" row.
struct RarityCountriesView: View {
    let items: [RaritySummary.Item]
    let totalPoints: Int

    var body: some View {
        List {
            Section {
                ForEach(items) { item in
                    HStack(spacing: 12) {
                        Text(item.flag).font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).shareSensitive(.places).font(.subheadline.weight(.medium)).lineLimit(1)
                            Text(item.tier.label).font(.caption).foregroundStyle(item.tier.color)
                        }
                        Spacer(minLength: 8)
                        Text("+\(item.tier.points)").font(.subheadline.weight(.bold)).monospacedDigit()
                        RarityBadge(tier: item.tier, size: 13)
                    }
                }
            } header: {
                Text("\(totalPoints) rarity points")
            } footer: {
                Text("Rarity comes from how many international tourists a country receives each year (fewer visitors = rarer), from World Bank data. Each visit scores by tier: Common 1, Uncommon 3, Rare 5, Epic 10, Legendary 15.")
            }
        }
        .navigationTitle("Rarity")
        #if !os(tvOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// Apply the vivid or classic passport-card chrome based on the style flag.
private struct RarityCardChrome: ViewModifier {
    let accent: Color
    let theme: ShareTheme
    let vivid: Bool
    func body(content: Content) -> some View {
        if vivid { content.passportCardVivid(accent, theme: theme) }
        else { content.passportCard(accent, theme: theme) }
    }
}
