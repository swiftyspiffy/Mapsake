//
//  AchievementDetailView.swift
//  Mapsake
//
//  The card shown when an achievement is tapped: a hero icon (with its medal tier), the full
//  description, unlock date or live progress, a region-scoped map (reached countries filled,
//  missing ones glowing), and the per-country breakdown with photo date ranges.
//

import SwiftUI

struct AchievementDetailView: View {
    let achievement: Achievement
    let accent: Color
    let tier: MedalTier?
    /// Where reached countries + date ranges come from. nil = the user's own marks; a friend's
    /// `FriendData` drives this when viewing their achievements.
    var source: (any TravelDataSource)? = nil
    @Environment(MarkController.self) private var marks
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var heroIn = false

    private var gaz: GazetteerService { .shared }
    private var src: any TravelDataSource { source ?? marks }

    /// The lens this achievement is about, so the map highlights the relevant places (a "lived"
    /// achievement shows where you've lived, not everywhere you've visited).
    private var lens: TravelStatus {
        switch achievement.id {
        case "lived", "lived3": return .lived
        case "next", "next10": return .next
        default: return .visited
        }
    }
    private var userVisited: Set<String> { src.countryCodes(status: lens) }

    /// The countries this achievement is about (empty for count-based milestones).
    private var required: Set<String> {
        Achievements.requiredCountries(for: achievement.id)
    }
    private var mapCountries: Set<String> {
        Achievements.mapCountries(for: achievement.id)
    }
    private var reached: Set<String> { required.intersection(userVisited) }
    private var mapReached: Set<String> {
        mapCountries.isEmpty ? userVisited : mapCountries.intersection(userVisited)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                hero
                Text(achievement.detail)
                    .font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
                progressOrDate
                AchievementMapView(
                    required: required, visited: mapReached,
                    focus: mapCountries.isEmpty ? nil : mapCountries,
                    accent: accent, theme: appState.globeTheme)
                    .frame(height: 220)
                if let edu = AchievementEducationStore.content(for: achievement.id) {
                    educationSection(edu)
                }
                if !required.isEmpty { countriesSection }
            }
            .padding()
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .presentationDragIndicator(.visible)
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.headline).foregroundStyle(.secondary)
                    .frame(width: 34, height: 34).background(.ultraThinMaterial, in: Circle())
            }
            .buttonStyle(.pressable)
            .padding()
        }
        .onAppear { heroIn = true }
    }

    private var hero: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().fill(accent.opacity(0.15)).frame(width: 96, height: 96)
                    // A soft accent glow for earned achievements.
                    .shadow(color: achievement.isUnlocked ? accent.opacity(0.4) : .clear, radius: 16)
                AchievementIcon(achievement: achievement, point: 42, color: accent)
                    .symbolEffect(.bounce, options: .nonRepeating, value: heroIn)
            }
            .scaleEffect(heroIn ? 1 : 0.7)
            .animation(.spring(response: 0.5, dampingFraction: 0.6), value: heroIn)
            if let tier {
                Label(tier.label, systemImage: tier.icon)
                    .font(.caption.weight(.bold)).foregroundStyle(tier.color)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(tier.color.opacity(0.15), in: Capsule())
            }
            Text(achievement.title).font(.title2.bold()).multilineTextAlignment(.center)
        }
        .padding(.top, 24)
    }

    @ViewBuilder private var progressOrDate: some View {
        if achievement.isUnlocked {
            Label("Unlocked \(achievement.unlockedAt.map { $0.formatted(.dateTime.month().day().year()) } ?? "")",
                  systemImage: "checkmark.seal.fill")
                .font(.subheadline.weight(.semibold)).foregroundStyle(accent)
        } else {
            VStack(spacing: 6) {
                ProgressView(value: achievement.fraction).tint(accent)
                Text("\(achievement.progress) of \(achievement.target)")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 320)
        }
    }

    /// Optional educational blurb + Wikipedia links, for achievements that have content
    /// (the curated country groups). A small "Learn more" card; count milestones show nothing.
    private func educationSection(_ edu: AchievementEducation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Learn more", systemImage: "book.fill")
                .font(.headline).foregroundStyle(accent)
            Text(edu.summary)
                .font(.subheadline).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            if !edu.links.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(edu.links) { link in
                        Link(destination: link.url) {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.up.right.square")
                                    .font(.caption)
                                Text(link.title)
                                    .font(.subheadline.weight(.medium))
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(accent)
                        }
                    }
                }
                Text("Opens Wikipedia in your browser.")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var countriesSection: some View {
        // Capture the derived sets + resolved names ONCE: `required`/`reached` are full mark
        // scans, and the per-row accesses re-ran them several times per country row.
        let req = required
        let hit = reached
        let named = req.map { ($0, PlaceNameLocalization.countryName(iso2: $0)) }
            .sorted { $0.1 < $1.1 }
        return VStack(alignment: .leading, spacing: 0) {
            Text("\(hit.count) of \(req.count) reached")
                .font(.headline).padding(.bottom, 8)
            ForEach(named, id: \.0) { iso, name in
                HStack(spacing: 12) {
                    Text(countryFlag(iso))
                    Text(name)
                        .foregroundStyle(hit.contains(iso) ? .primary : .secondary)
                    Spacer()
                    if hit.contains(iso) {
                        Text(dateRange(iso)).font(.caption).foregroundStyle(accent)
                    } else {
                        Text("Not yet").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 7)
                Divider().overlay(Color.primary.opacity(0.07))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Visit date range for a reached country, from the data source (user's marks or a friend's).
    private func dateRange(_ iso: String) -> String {
        guard let r = src.countryDateRange(iso2: iso, status: lens) else {
            return String(localized: "Visited")
        }
        let style = Date.FormatStyle.dateTime.month(.abbreviated).year()
        let cal = Calendar.current
        if cal.component(.year, from: r.end) != cal.component(.year, from: r.start) {
            return String(localized: "\(r.start.formatted(style)) to \(r.end.formatted(style))")
        }
        return r.start.formatted(style)
    }
}
