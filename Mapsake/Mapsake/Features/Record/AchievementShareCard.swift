//
//  AchievementShareCard.swift
//  Mapsake
//
//  A shareable card for one achievement (or a stacked family): the icon + medal, completed /
//  in-progress status, the region-scoped map (reached filled, missing glowing), and the earned
//  medal ladder for a stack. Rendered through PassportShareView (long-press an achievement) so it
//  reuses IG / iMessage / Photos / Copy / share + the light/dark toggle.
//

import SwiftUI

struct AchievementShareCard: View {
    let achievement: Achievement          // the top/representative achievement
    let tiers: [Achievement]              // the family's tiers (>=1); [achievement] for a single one
    let tierMap: [String: MedalTier]
    let required: Set<String>             // countries the achievement spans (empty for count milestones)
    let focus: Set<String>                // map framing, including coordinate-based regional achievements
    let reached: Set<String>              // which of them the user has reached
    let accent: Color
    var theme: ShareTheme = .dark

    private var brandColors: [Color] {
        [TravelStatus.visited.defaultAccent, TravelStatus.lived.defaultAccent, TravelStatus.next.defaultAccent]
    }
    private var earnedTiers: [Achievement] { tiers.filter(\.isUnlocked).sorted { $0.target < $1.target } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(accent.opacity(0.18)).frame(width: 64, height: 64)
                        .shadow(color: achievement.isUnlocked ? accent.opacity(0.4) : .clear, radius: 12)
                    AchievementIcon(achievement: achievement, point: 32, color: accent)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(achievement.title).font(.title3.weight(.bold)).foregroundStyle(theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    statusLabel
                }
                Spacer(minLength: 0)
                if let tier = tierMap[achievement.id] { MedalBadge(tier: tier) }
            }

            if !focus.isEmpty {
                AchievementMapView(
                    required: required, visited: reached, focus: focus, accent: accent)
                    .frame(height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            if earnedTiers.count > 1 {
                HStack(spacing: 12) {
                    ForEach(earnedTiers) { t in
                        if let m = tierMap[t.id] {
                            VStack(spacing: 3) {
                                MedalBadge(tier: m)
                                Text("\(t.target)").font(.caption2.weight(.semibold)).foregroundStyle(theme.subtext)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }

            Text(achievement.detail).font(.subheadline).foregroundStyle(theme.subtext)
                .fixedSize(horizontal: false, vertical: true)
            passportBrandFooter(brandColors, theme)
        }
        .passportCard(accent, theme: theme)
    }

    @ViewBuilder private var statusLabel: some View {
        if achievement.isUnlocked {
            let date = achievement.unlockedAt.map { ", " + $0.formatted(.dateTime.month(.abbreviated).year()) } ?? ""
            Label("Unlocked" + date, systemImage: "checkmark.seal.fill")
                .font(.caption.weight(.semibold)).foregroundStyle(accent)
        } else {
            Text("\(achievement.progress) of \(achievement.target)")
                .font(.caption.weight(.semibold)).foregroundStyle(theme.subtext)
        }
    }
}

extension PassportData {
    /// A minimal PassportData for non-passport shares (e.g. an achievement). Empty `iso` hides the
    /// reel button; `cardOverride` supplies the real visual, so the other fields are unused.
    static func placeholder(accent: Color, name: String = "Me") -> PassportData {
        PassportData(lensTitle: String(localized: "Achievement"), regionTitle: "the world", accent: accent, profileName: name,
                     countries: 0, percent: 0, total: 0, continents: 0, continentsTotal: 7,
                     regions: 0, cities: 0, airports: 0, flags: [], iso: [], colors: nil, verb: "")
    }
}
