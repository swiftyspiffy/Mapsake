//
//  FriendCompareView.swift
//  Mapsake
//
//  A head-to-head comparison of your map and a friend's: a three-color overlap world map (in
//  common / only you / only them), animated head-to-head stats, a continents race, and shared
//  achievements. Built from the shared TravelDataSource (you = MarkController, them = FriendData),
//  with a shareable summary card. Opened full-screen from the friend's profile. iOS only.
//

import SwiftUI
import OSLog

struct FriendCompareView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    let friend: Friend
    let data: FriendData

    @State private var appear = false
    @State private var showShare = false

    private let lens: TravelStatus = .visited

    // Distinct, legible colors for the three buckets (work in light + dark).
    private var youColor: Color { Color(red: 0.26, green: 0.59, blue: 1.0) }
    private var themColor: Color { Color(hue: friend.colorHue, saturation: 0.72, brightness: 0.92) }
    private var commonColor: Color { Color(red: 0.98, green: 0.74, blue: 0.27) }

    // MARK: Derived sets — computed ONCE in .task (the data cannot change while this cover is
    // open); the card builders used to recompute every set per access, ~30 passes per render.
    private struct CompareSets {
        let you: Set<String>, them: Set<String>
        let common: Set<String>, youOnly: Set<String>, themOnly: Set<String>, union: Set<String>
        let youAch: Set<String>, themAch: Set<String>
        let youFeatured: Set<String>, themFeatured: Set<String>
    }
    @State private var sets: CompareSets?

    private var youCountries: Set<String> { sets?.you ?? marks.countryCodes(status: lens) }
    private var themCountries: Set<String> { sets?.them ?? data.countryCodes(status: lens) }
    private var common: Set<String> { sets?.common ?? youCountries.intersection(themCountries) }
    private var youOnly: Set<String> { sets?.youOnly ?? youCountries.subtracting(themCountries) }
    private var themOnly: Set<String> { sets?.themOnly ?? themCountries.subtracting(youCountries) }
    private var unionSet: Set<String> { sets?.union ?? youCountries.union(themCountries) }
    private var overlapPct: Int { unionSet.isEmpty ? 0 : Int((Double(common.count) / Double(unionSet.count) * 100).rounded()) }

    private var youName: String { marks.profile?.displayName ?? String(localized: "You") }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    header
                    mapCard
                    headToHead
                    overlapCard
                    placesCard
                    featuredDestinationsCard
                    continentsCard
                    achievementsCard
                }
                .padding()
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background)
            .navigationTitle("Compare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showShare = true } label: { Image(systemName: "square.and.arrow.up") }
                }
            }
            .fullScreenCover(isPresented: $showShare) { sharePassport }
            .task {
                CountryGeometryStore.shared.loadIfNeeded()
                let you = marks.countryCodes(status: lens)
                let them = data.countryCodes(status: lens)
                sets = CompareSets(
                    you: you, them: them,
                    common: you.intersection(them),
                    youOnly: you.subtracting(them), themOnly: them.subtracting(you),
                    union: you.union(them),
                    youAch: Set(Achievements.forUser(marks, appState).filter(\.isUnlocked).map(\.id)),
                    themAch: Set(Achievements.all(friend: data, appState).filter(\.isUnlocked).map(\.id)),
                    youFeatured: Set(FeaturedDestinationVisitEngine.statuses(in: marks.marks)
                        .filter { $0.value.contains(.visited) }.map(\.key)),
                    themFeatured: Set(data.featuredDestinationStatuses
                        .filter { $0.value.contains(.visited) }.map(\.key)))
                withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) { appear = true }
                Log.app.info("Compare opened")
            }
        }
    }

    /// The dedicated Share UI (light/dark toggle, native targets), rendering the comparison
    /// card (map + stats) via PassportShareView's cardOverride hook.
    private var sharePassport: some View {
        PassportShareView(
            kind: .map,
            data: .visitedWorld(marks, appState),
            breakdown: [],
            cardOverride: { theme in AnyView(compareShareCard(theme)) },
            headerTitle: "\(youName) vs \(friend.displayName)")
    }

    @ViewBuilder
    private func compareShareCard(_ theme: ShareTheme) -> some View {
        CompareShareCard(
            youName: youName, themName: friend.displayName,
            youColor: youColor, themColor: themColor, commonColor: commonColor,
            unionSet: unionSet, mapColors: mapColors,
            common: common.count, youOnly: youOnly.count, themOnly: themOnly.count, overlapPct: overlapPct,
            youCountries: appState.countedCount(youCountries), themCountries: appState.countedCount(themCountries),
            youContinents: appState.continentSet(youCountries).count, themContinents: appState.continentSet(themCountries).count,
            youCities: marks.count(kind: .city, status: lens), themCities: data.count(kind: .city, status: lens),
            youWorldPct: appState.worldPercent(youCountries), themWorldPct: appState.worldPercent(themCountries),
            brandColors: [appState.accent(for: .visited), appState.accent(for: .lived), appState.accent(for: .next)],
            theme: theme)
    }

    // MARK: Header
    private var header: some View {
        HStack(spacing: 16) {
            personChip(name: youName, hue: appState.accent(for: .visited).hueApprox, data: marks.profile?.avatarData, color: youColor)
            Text("vs").font(.title3.weight(.heavy)).foregroundStyle(.secondary)
                .scaleEffect(appear ? 1 : 0.5).opacity(appear ? 1 : 0)
            personChip(name: friend.displayName, hue: friend.colorHue, data: data.avatar, color: themColor)
        }
        .frame(maxWidth: .infinity)
    }

    private func personChip(name: String, hue: Double, data: Data?, color: Color) -> some View {
        VStack(spacing: 8) {
            FriendAvatar(name: name, hue: hue, data: data, size: 60)
                .overlay(Circle().strokeBorder(color, lineWidth: 3))
            Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Map
    private var mapCard: some View {
        VStack(spacing: 10) {
            WorldMapCanvas(visited: unionSet, land: Theme.mapLand, visitedColor: commonColor, colors: mapColors)
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            HStack(spacing: 14) {
                legend(commonColor, "Both")
                legend(youColor, "Only you")
                legend(themColor, "Only \(friend.displayName)")
            }
            .font(.caption2)
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .opacity(appear ? 1 : 0).offset(y: appear ? 0 : 16)
    }

    private var mapColors: [String: Color] {
        var c: [String: Color] = [:]
        for iso in youOnly { c[iso] = youColor }
        for iso in themOnly { c[iso] = themColor }
        for iso in common { c[iso] = commonColor }
        return c
    }

    private func legend(_ color: Color, _ label: LocalizedStringKey) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(label).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    // MARK: Head to head
    private var headToHead: some View {
        VStack(spacing: 0) {
            h2hRow("Countries", appState.countedCount(youCountries), appState.countedCount(themCountries))
            divider
            h2hRow("Continents", appState.continentSet(youCountries).count, appState.continentSet(themCountries).count)
            divider
            h2hRow("Cities", marks.count(kind: .city, status: lens), data.count(kind: .city, status: lens))
            divider
            h2hRow("Parks & Heritage", sets?.youFeatured.count ?? 0, sets?.themFeatured.count ?? 0)
            divider
            h2hRow("World %", appState.worldPercent(youCountries), appState.worldPercent(themCountries), suffix: "%")
        }
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .opacity(appear ? 1 : 0).offset(y: appear ? 0 : 16)
    }

    private func h2hRow(_ label: LocalizedStringKey, _ you: Int, _ them: Int, suffix: String = "") -> some View {
        HStack {
            Text("\(you)\(suffix)").font(.title3.weight(.bold))
                .foregroundStyle(you >= them ? youColor : .primary)
                .frame(maxWidth: .infinity)
                .contentTransition(.numericText())
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 90)
            Text("\(them)\(suffix)").font(.title3.weight(.bold))
                .foregroundStyle(them >= you ? themColor : .primary)
                .frame(maxWidth: .infinity)
                .contentTransition(.numericText())
        }
        .padding(.vertical, 8).padding(.horizontal, 12)
    }

    private var divider: some View { Divider().overlay(Color.primary.opacity(0.06)) }

    // MARK: Overlap
    private var overlapCard: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                bigNum(common.count, "in common", commonColor)
                bigNum(youOnly.count, "only you", youColor)
                bigNum(themOnly.count, "only them", themColor)
            }
            ProgressView(value: Double(overlapPct), total: 100)
                .tint(commonColor)
            Text("Your maps overlap \(overlapPct)%")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .opacity(appear ? 1 : 0).offset(y: appear ? 0 : 16)
    }

    private func bigNum(_ value: Int, _ label: LocalizedStringKey, _ color: Color) -> some View {
        VStack(spacing: 3) {
            Text("\(value)").font(.system(size: 30, weight: .heavy, design: .rounded)).foregroundStyle(color)
                .contentTransition(.numericText())
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Places (countries / regions / cities / airports, who's been where)
    private var placesCard: some View {
        NavigationLink {
            ComparePlacesView(youName: youName, themName: friend.displayName,
                              youByKind: placesByKind(forUser: true), themByKind: placesByKind(forUser: false),
                              youColor: youColor, themColor: themColor, commonColor: commonColor)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "list.bullet.below.rectangle")
                    .font(.title3).foregroundStyle(commonColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Explore places").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text("Countries, regions, cities, and airports each of you has been to")
                        .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .opacity(appear ? 1 : 0).offset(y: appear ? 0 : 16)
    }

    private var featuredDestinationsCard: some View {
        let you = sets?.youFeatured ?? []
        let them = sets?.themFeatured ?? []
        return NavigationLink {
            CompareFeaturedDestinationsView(friendName: friend.displayName, you: you, them: them)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "leaf.fill").font(.title3).foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Compare Parks & Heritage").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text("See the parks, monuments, and heritage places you share")
                        .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .opacity(appear ? 1 : 0).offset(y: appear ? 0 : 16)
    }

    /// Build the four place lists (one per kind) for either the user or the friend, keyed so
    /// the two sides match: countries by ISO2, regions by gazetteer region id, cities/airports
    /// by gazetteer id (or name). Dates aside, this mirrors how the count helpers dedupe.
    private func placesByKind(forUser: Bool) -> [PlaceKind: [ComparePlaceRef]] {
        var out: [PlaceKind: [ComparePlaceRef]] = [:]
        for kind in [PlaceKind.country, .region, .city, .airport] {
            out[kind] = forUser ? youPlaces(kind) : themPlaces(kind)
        }
        return out
    }

    private func youPlaces(_ kind: PlaceKind) -> [ComparePlaceRef] {
        if kind == .country {
            return marks.countryCodes(status: lens).map {
                ComparePlaceRef(id: $0, name: PlaceNameLocalization.countryName(iso2: $0), country: $0)
            }
        }
        var seen: [String: ComparePlaceRef] = [:]
        for m in marks.marks where m.kindRaw == kind.rawValue && m.statusRaw == lens.rawValue {
            let id = m.gazetteerID ?? m.name
            seen[id] = ComparePlaceRef(id: id, name: m.localizedName, country: m.countryISO2)
        }
        return Array(seen.values)
    }

    private func themPlaces(_ kind: PlaceKind) -> [ComparePlaceRef] {
        if kind == .country {
            return data.countryCodes(status: lens).map {
                ComparePlaceRef(id: $0, name: PlaceNameLocalization.countryName(iso2: $0), country: $0)
            }
        }
        var seen: [String: ComparePlaceRef] = [:]
        for m in data.profile.marks where m.kind == kind.rawValue && m.status == lens.rawValue {
            let id = m.gazetteerID ?? m.name
            seen[id] = ComparePlaceRef(
                id: id,
                name: PlaceNameLocalization.name(
                    m.name, kind: kind, countryISO2: m.countryISO2, locale: .current
                ),
                country: m.countryISO2
            )
        }
        return Array(seen.values)
    }

    // MARK: Continents
    private var continentsCard: some View {
        let you = appState.continentBreakdown(youCountries)
        let them = appState.continentBreakdown(themCountries)
        let themByCode = Dictionary(uniqueKeysWithValues: them.map { ($0.code, $0.visited) })
        let rows = you.filter { $0.visited > 0 || (themByCode[$0.code] ?? 0) > 0 }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Continents").font(.headline)
            ForEach(rows, id: \.code) { stat in
                let t = themByCode[stat.code] ?? 0
                VStack(spacing: 4) {
                    HStack {
                        Text(stat.name).font(.caption.weight(.medium))
                        Spacer()
                        Text("\(stat.visited) vs \(t)").font(.caption2).foregroundStyle(.secondary)
                    }
                    GeometryReader { geo in
                        let total = max(stat.total, 1)
                        HStack(spacing: 2) {
                            Capsule().fill(youColor)
                                .frame(width: appear ? geo.size.width * 0.5 * CGFloat(stat.visited) / CGFloat(total) : 0)
                            Spacer(minLength: 0)
                            Capsule().fill(themColor)
                                .frame(width: appear ? geo.size.width * 0.5 * CGFloat(t) / CGFloat(total) : 0)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .frame(height: 6)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .opacity(appear ? 1 : 0).offset(y: appear ? 0 : 16)
    }

    // MARK: Achievements
    private var achievementsCard: some View {
        // Rebuilt from the .task snapshot; computing both ~160-achievement catalogs per render
        // made the entrance animation stutter.
        let youAch = sets?.youAch ?? Set(Achievements.forUser(marks, appState).filter(\.isUnlocked).map(\.id))
        let themAch = sets?.themAch ?? Set(Achievements.all(friend: data, appState).filter(\.isUnlocked).map(\.id))
        let shared = youAch.intersection(themAch).count
        return VStack(alignment: .leading, spacing: 12) {
            Text("Achievements").font(.headline)
            HStack(spacing: 10) {
                bigNum(shared, "shared", commonColor)
                bigNum(youAch.subtracting(themAch).count, "only you", youColor)
                bigNum(themAch.subtracting(youAch).count, "only them", themColor)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .opacity(appear ? 1 : 0).offset(y: appear ? 0 : 16)
    }

}

/// The shareable comparison card: the 3-color overlap map + the head-to-head stats, themed for the
/// dedicated Share UI (light/dark). Rendered to an image by PassportShareView via its cardOverride.
private struct CompareShareCard: View {
    let youName: String, themName: String
    let youColor: Color, themColor: Color, commonColor: Color
    let unionSet: Set<String>
    let mapColors: [String: Color]
    let common: Int, youOnly: Int, themOnly: Int, overlapPct: Int
    let youCountries: Int, themCountries: Int
    let youContinents: Int, themContinents: Int
    let youCities: Int, themCities: Int
    let youWorldPct: Int, themWorldPct: Int
    let brandColors: [Color]
    let theme: ShareTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("\(youName) vs \(themName)")
                .font(.system(.title2, design: .rounded).weight(.heavy)).foregroundStyle(theme.text)
            WorldMapCanvas(visited: unionSet, land: theme.mapLand, visitedColor: commonColor, colors: mapColors)
                .aspectRatio(2, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            HStack(spacing: 14) {
                legend(commonColor, "Both")
                legend(youColor, "Only \(youName)")
                legend(themColor, "Only \(themName)")
            }
            .font(.caption2)
            HStack(spacing: 10) {
                num(common, "in common", commonColor)
                num(youOnly, "only \(youName)", youColor)
                num(themOnly, "only \(themName)", themColor)
            }
            VStack(spacing: 8) {
                line("Countries", youCountries, themCountries)
                line("Continents", youContinents, themContinents)
                line("Cities", youCities, themCities)
                line("World %", youWorldPct, themWorldPct, suffix: "%")
            }
            Text("Your maps overlap \(overlapPct)%")
                .font(.headline).foregroundStyle(commonColor)
                .frame(maxWidth: .infinity, alignment: .center)
            passportBrandFooter(brandColors, theme)
        }
        .passportCard(commonColor, theme: theme)
    }

    private func legend(_ color: Color, _ label: LocalizedStringKey) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(label).foregroundStyle(theme.subtext).lineLimit(1)
        }
    }

    private func num(_ v: Int, _ label: LocalizedStringKey, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(v)").font(.system(size: 30, weight: .heavy, design: .rounded)).foregroundStyle(color)
            Text(label).font(.caption2).foregroundStyle(theme.subtext).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    private func line(_ label: LocalizedStringKey, _ you: Int, _ them: Int, suffix: String = "") -> some View {
        HStack {
            Text("\(you)\(suffix)").font(.headline.weight(.bold))
                .foregroundStyle(you >= them ? youColor : theme.text).frame(maxWidth: .infinity)
            Text(label).font(.caption).foregroundStyle(theme.subtext).frame(width: 84)
            Text("\(them)\(suffix)").font(.headline.weight(.bold))
                .foregroundStyle(them >= you ? themColor : theme.text).frame(maxWidth: .infinity)
        }
        .padding(.vertical, 8).padding(.horizontal, 12)
        .background(theme.isLight ? Color.black.opacity(0.05) : Color.white.opacity(0.07),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private extension Color {
    /// A rough hue for FriendAvatar when we only have a Color (the user's own avatar tint).
    var hueApprox: Double {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Double(h)
    }
}

/// One place in the you-vs-friend comparison, keyed so the two sides match (countries by ISO2,
/// regions by gazetteer region id, cities/airports by gazetteer id or name).
struct ComparePlaceRef: Identifiable, Hashable {
    let id: String
    let name: String
    let country: String?   // ISO2, used for the flag
}

/// A pushed list: per place kind (countries / regions / cities / airports), which places are in
/// common, only yours, or only the friend's. Built from the comparison's keyed place sets.
private struct ComparePlacesView: View {
    let youName: String
    let themName: String
    let youByKind: [PlaceKind: [ComparePlaceRef]]
    let themByKind: [PlaceKind: [ComparePlaceRef]]
    let youColor: Color
    let themColor: Color
    let commonColor: Color

    @State private var kind: PlaceKind = .country
    private let kinds: [PlaceKind] = [.country, .region, .city, .airport]

    private func dict(_ arr: [ComparePlaceRef]) -> [String: ComparePlaceRef] {
        Dictionary(arr.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }
    private var you: [String: ComparePlaceRef] { dict(youByKind[kind] ?? []) }
    private var them: [String: ComparePlaceRef] { dict(themByKind[kind] ?? []) }
    private var both: [ComparePlaceRef] { you.values.filter { them[$0.id] != nil }.sorted { $0.name < $1.name } }
    private var youOnly: [ComparePlaceRef] { you.values.filter { them[$0.id] == nil }.sorted { $0.name < $1.name } }
    private var themOnly: [ComparePlaceRef] { them.values.filter { you[$0.id] == nil }.sorted { $0.name < $1.name } }

    var body: some View {
        List {
            Picker("Kind", selection: $kind) {
                ForEach(kinds, id: \.self) { Text($0.pluralTitle).tag($0) }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))

            section("Both", both, commonColor)
            section("Only \(youName)", youOnly, youColor)
            section("Only \(themName)", themOnly, themColor)
        }
        .navigationTitle("Places")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: kind) { _, k in Log.app.debug("Compare places kind: \(k.rawValue, privacy: .public)") }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ items: [ComparePlaceRef], _ color: Color) -> some View {
        Section {
            if items.isEmpty {
                Text("None").foregroundStyle(.secondary).font(.subheadline)
            } else {
                ForEach(items) { p in
                    HStack(spacing: 10) {
                        if let iso = p.country { Text(countryFlag(iso)).font(.title3) }
                        Text(p.name).font(.subheadline)
                        Spacer()
                    }
                }
            }
        } header: {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text("\(Text(title)) (\(items.count))")
            }
        }
    }
}
