//
//  AlmostThereView.swift
//  Mapsake
//
//  "Almost There": completion leverage. Instead of showing progress, rank the unvisited
//  countries by what marking them would unlock: the achievements they complete outright
//  (last missing member of a country group or continent) and the started achievements they
//  advance. Computed on the fly from the same data the achievements engine uses.
//

import OSLog
import SwiftUI

/// One candidate country and everything marking it would do.
struct AlmostThereMove: Identifiable {
    let iso: String
    let name: String
    var completes: [Achievement] = []
    var advances: [Achievement] = []
    var id: String { iso }
    var flag: String { countryFlag(iso) }
    /// Completions dominate; advancing started achievements breaks ties.
    var score: Int { completes.count * 100 + advances.count }
}

/// The next not-yet-reached country milestone ("5 more countries to Explorer"), for the header.
struct CountryMilestone: Equatable {
    let remaining: Int
    let title: String
}

enum AlmostThere {

    /// Rank unvisited countries by leverage. Group achievements use raw ISO membership (matching
    /// the engine); continent completion respects the user's country-count mode. Takes the
    /// achievement set as input so one Achievements.all pass can feed both this and the milestone.
    @MainActor
    static func moves(_ marks: MarkController, _ appState: AppState,
                      achievements: [Achievement], limit: Int = 25) -> [AlmostThereMove] {
        let visited = marks.countryCodes(status: .visited)
        guard !visited.isEmpty else { return [] }
        var byISO: [String: AlmostThereMove] = [:]
        let gaz = GazetteerService.shared

        func move(_ iso: String) -> AlmostThereMove {
            byISO[iso] ?? AlmostThereMove(
                iso: iso, name: PlaceNameLocalization.countryName(iso2: iso))
        }

        // Country groups: the last missing member completes; any missing member of a STARTED
        // group advances (an untouched group is aspiration, not an almost).
        for group in CountryGroups.all {
            let missing = group.members.subtracting(visited)
            guard !missing.isEmpty, missing.count < group.members.count,
                  let achievement = achievements.first(where: { $0.id == "group-\(group.id)" })
            else { continue }
            if missing.count == 1, let iso = missing.first {
                var m = move(iso); m.completes.append(achievement); byISO[iso] = m
            } else {
                for iso in missing {
                    var m = move(iso); m.advances.append(achievement); byISO[iso] = m
                }
            }
        }

        // Continents: count-mode aware, mirroring continentBreakdown's totals.
        for stat in appState.continentBreakdown(visited) where stat.visited > 0 && stat.visited < stat.total {
            guard let achievement = achievements.first(where: { $0.id == "continent-\(stat.code)" }) else { continue }
            let allInContinent = Set(gaz.continentByISO2.filter { $0.value == stat.code }.map(\.key))
            let missing = WorldCount.countedCountries(allInContinent, mode: appState.countMode).subtracting(visited)
            if missing.count == 1, let iso = missing.first {
                var m = move(iso); m.completes.append(achievement); byISO[iso] = m
            } else if stat.total - stat.visited <= 5 {
                // Only surface near-complete continents as "advances"; a whole missing continent
                // would put every one of its countries in the list as noise.
                for iso in missing {
                    var m = move(iso); m.advances.append(achievement); byISO[iso] = m
                }
            }
        }

        let ranked = byISO.values
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.name < $1.name }
            .prefix(limit)
        Log.data.info("AlmostThere: \(byISO.count) candidate countries, showing \(ranked.count)")
        return Array(ranked)
    }

    /// The next not-yet-reached country milestone ("5 more countries to Explorer"), for the header.
    static func nextCountryMilestone(_ achievements: [Achievement]) -> CountryMilestone? {
        let next = achievements
            .filter { $0.family == "countries" && !$0.isUnlocked }
            .min { $0.target < $1.target }
        guard let next else { return nil }
        return CountryMilestone(remaining: next.target - next.progress, title: next.title)
    }
}

// MARK: - Screen

struct AlmostThereView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @State private var detail: Achievement?
    @State private var expanded: Set<String> = []
    @State private var moves: [AlmostThereMove] = []
    @State private var milestone: CountryMilestone?

    private var accent: Color { appState.accent }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("The countries that would unlock the most on your map right now.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let milestone {
                    milestoneCard(milestone)
                }
                if moves.isEmpty {
                    emptyState
                } else {
                    ForEach(moves) { move in
                        moveRow(move)
                    }
                }
            }
            .padding()
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .navigationTitle("Almost There")
        .navigationBarTitleDisplayMode(.large)
        .sheet(item: $detail) { achievement in
            AchievementDetailView(achievement: achievement, accent: accent, tier: nil)
                .environment(appState)
                .environment(marks)
        }
        .onAppear {
            Log.ui.info("Almost There opened")
            let achievements = Achievements.all(marks, appState)
            moves = AlmostThere.moves(marks, appState, achievements: achievements)
            milestone = AlmostThere.nextCountryMilestone(achievements)
        }
    }

    private func milestoneCard(_ m: CountryMilestone) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "flag.checkered")
                .font(.title3)
                .foregroundStyle(accent)
                .frame(width: 42, height: 42)
                .background(accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text("\(m.remaining) more countries to \(m.title)")
                .font(.subheadline.weight(.semibold))
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.largeTitle)
                .foregroundStyle(accent)
            Text("Mark a few visited countries and the highest-impact next moves will appear here.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    private func moveRow(_ move: AlmostThereMove) -> some View {
        let isExpanded = expanded.contains(move.iso)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy) {
                    if isExpanded { expanded.remove(move.iso) } else { expanded.insert(move.iso) }
                }
            } label: {
                HStack(spacing: 12) {
                    Text(move.flag).font(.title2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(move.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        HStack(spacing: 6) {
                            if !move.completes.isEmpty {
                                chip(String(localized: "Completes \(move.completes.count)"), solid: true)
                            }
                            if !move.advances.isEmpty {
                                chip(String(localized: "Advances \(move.advances.count)"), solid: false)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .padding(12)
            }
            .buttonStyle(.plain)
            if isExpanded {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(move.completes) { achievementRow($0, completes: true) }
                    ForEach(move.advances) { achievementRow($0, completes: false) }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(move.completes.isEmpty ? Color.clear : accent.opacity(0.4), lineWidth: 1)
        )
    }

    private func chip(_ text: String, solid: Bool) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(solid ? accent.opacity(0.9) : accent.opacity(0.14), in: Capsule())
            .foregroundStyle(solid ? Color(white: 0.08) : accent)
    }

    private func achievementRow(_ achievement: Achievement, completes: Bool) -> some View {
        Button { detail = achievement } label: {
            HStack(spacing: 10) {
                Image(systemName: achievement.icon)
                    .font(.footnote)
                    .foregroundStyle(completes ? accent : .secondary)
                    .frame(width: 24)
                Text(achievement.title)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("\(achievement.progress)/\(achievement.target)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                Image(systemName: "chevron.forward")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 7)
        }
        .buttonStyle(.plain)
    }
}
