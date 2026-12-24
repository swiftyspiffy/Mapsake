//
//  FriendPassportView.swift
//  Mapsake
//
//  A friend's passport + achievements, rendered from their shared snapshot with the same controls
//  the user has on their own passport: a segmented lens picker (the lenses they shared, plus Combined
//  when there are 2+), a region (world / continent) menu, and a year / timeframe menu. Tapping a
//  friend's achievement opens the same detail card, driven by the friend's data.
//

import SwiftUI

struct FriendPassportView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    let friend: Friend

    @State private var lens: PassportLens = .visited
    @State private var region: PassportRegion = .world
    @State private var year: Int? = nil
    @State private var granularity: LocaleGranularity = .country
    /// The heavy ~160-achievement catalog, built once per snapshot instead of on every render.
    @State private var achievements: [Achievement] = []

    private var data: FriendData? { friend.sharedProfile.map(FriendData.init) }
    private var cardTheme: ShareTheme { colorScheme == .dark ? .dark : .light }

    /// The lenses this friend shared, plus a Combined option when there's more than one.
    private var availableLenses: [PassportLens] {
        guard let data else { return [.visited] }
        let shared = data.sharedLenses.compactMap { PassportLens(rawValue: $0.rawValue) }
        return shared.count > 1 ? shared + [.combined] : shared
    }
    private var availableYears: [Int] { data?.availableYears ?? [] }

    var body: some View {
        ScrollView {
            if let data {
                let pd = builder.passportData(data, lens: lens)
                VStack(spacing: 18) {
                    PassportLensPicker(selection: $lens, options: availableLenses)
                    HStack(spacing: 12) {
                        regionMenu
                        yearMenu
                    }
                    MapBigNumbersCard(data: pd, theme: cardTheme)
                    StatsHeadlineCard(data: pd, theme: cardTheme)
                    StampsGridCard(data: pd, theme: cardTheme)
                    ContinentGridCard(data: pd, stats: builder.breakdown(data), theme: cardTheme)
                    TimeSpentRankedCard(data: pd, locales: builder.topLocales(granularity, data), theme: cardTheme)
                    AchievementsProgressCard(data: pd, achievements: achievements, theme: cardTheme)
                }
                .padding()
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            } else {
                ContentUnavailableView("Passport unavailable", systemImage: "book.closed",
                                       description: Text("This friend's shared map couldn't be loaded."))
                    .padding(.top, 60)
            }
        }
        .background(Theme.background)
        .navigationTitle("\(friend.displayName)'s Passport")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if let first = availableLenses.first, !availableLenses.contains(lens) { lens = first } }
        .task(id: friend.cachedStatsJSON) {
            if let data { achievements = Achievements.all(friend: data, appState) }
        }
    }

    // MARK: Controls

    private var regionMenu: some View {
        Menu {
            ForEach(PassportRegion.allCases) { r in
                Button { withAnimation(.snappy) { region = r } } label: {
                    if region == r { Label(r.title, systemImage: "checkmark") } else { Text(r.title) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "globe.americas.fill").font(.caption)
                Text(region.title).font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .foregroundStyle(.primary).padding(.horizontal, 16).padding(.vertical, 9)
            .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
        .mapsakeSensoryFeedback(.selection, trigger: region)
    }

    private var yearMenu: some View {
        Menu {
            Button { withAnimation(.snappy) { year = nil } } label: {
                if year == nil { Label("All time", systemImage: "checkmark") } else { Text("All time") }
            }
            ForEach(availableYears, id: \.self) { y in
                Button { withAnimation(.snappy) { year = y } } label: {
                    if year == y { Label(String(y), systemImage: "checkmark") } else { Text(String(y)) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "calendar").font(.caption)
                Text(year.map { String($0) } ?? String(localized: "All time"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .foregroundStyle(.primary).padding(.horizontal, 16).padding(.vertical, 9)
            .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
        .mapsakeSensoryFeedback(.selection, trigger: year)
    }

    private var builder: FriendPassportPresentationBuilder {
        FriendPassportPresentationBuilder(appState: appState, lens: lens, region: region, year: year)
    }

}

struct FriendAchievementsView: View {
    @Environment(AppState.self) private var appState
    let friend: Friend

    var body: some View {
        let data = friend.sharedProfile.map(FriendData.init)
        let items: [Achievement] = data.map {
            Achievements.withUnlockDates(Achievements.all(friend: $0, appState), $0.achievementUnlocks)
        } ?? []

        ScrollView {
            AchievementsContent(items: items, accent: appState.accent(for: .visited),
                                canOpenDetail: true, detailSource: data)
                .padding()
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .navigationTitle("\(friend.displayName)'s Achievements")
        .navigationBarTitleDisplayMode(.inline)
    }
}
