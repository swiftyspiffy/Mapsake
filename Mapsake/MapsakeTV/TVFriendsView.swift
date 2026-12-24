import SwiftUI
import SwiftData

struct TVFriendsView: View {
    @Query private var allFriends: [Friend]
    @State private var search = ""
    private var friends: [Friend] {
        allFriends.filter { $0.isIncoming && $0.sharedProfile != nil && (search.isEmpty || $0.displayName.localizedStandardContains(search)) }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }
    private var snapshotSignature: Int {
        var hash = Hasher()
        for friend in allFriends.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            hash.combine(friend.id); hash.combine(friend.isIncoming); hash.combine(friend.cachedStatsJSON)
        }
        return hash.finalize()
    }
    var body: some View {
        NavigationStack {
            TVPage(title: "Friends") {
                if friends.isEmpty {
                    TVEmptyState(title: "No friends yet", message: "Add friends on your iPhone or iPad. The maps they share appear here automatically.", icon: "person.2")
                }
                LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                    ForEach(friends) { friend in
                        NavigationLink { TVFriendDetailView(friend: friend) } label: {
                            TVTile(title: friend.displayName,
                                   subtitle: friend.sharedProfile?.lenses.compactMap { TravelStatus(rawValue: $0)?.title }.joined(separator: " · ") ?? "",
                                   icon: "person.crop.circle.fill", color: Color(hue: friend.colorHue, saturation: 0.65, brightness: 0.85))
                        }.buttonStyle(.card)
                    }
                }
            }.searchable(text: $search, prompt: "Search friends")
        }.id(snapshotSignature) // Discard captured detail snapshots after a share is changed or revoked.
    }
}

struct TVFriendDetailView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    let friend: Friend
    @State private var lens = "all"
    @State private var year = 0
    @State private var region = PassportRegion.world
    @State private var comparison = "friend"
    private var data: FriendData? {
        guard friend.isIncoming, var profile = friend.sharedProfile else { return nil }
        let allowed = Set(profile.lenses)
        profile.marks = profile.marks.filter { allowed.contains($0.status) && (lens == "all" || $0.status == lens) }
        return FriendData(profile: profile).scoped(toYear: year == 0 ? nil : year)
    }
    private func ownCountries() -> Set<String> {
        let allowed = Set(friend.sharedProfile?.lenses ?? [])
        return Set(marks.marks.filter {
            allowed.contains($0.statusRaw) && (lens == "all" || $0.statusRaw == lens)
                && (year == 0 || TVReadModel.overlaps($0, year: year))
        }.compactMap { CanonicalPlaceResolver.effectiveCountryISO2($0) })
    }
    var body: some View {
        TVPage(title: "Friend", subtitle: friend.displayName) {
            if let data {
                let countries = Set(data.profile.marks.compactMap(\.countryISO2))
                let mine = ownCountries()
                HStack(spacing: 30) {
                    Picker("Lens", selection: $lens) {
                        Text("All shared lenses").tag("all")
                        ForEach(data.sharedLenses) { Text($0.localizedTitle).tag($0.rawValue) }
                    }
                    Picker("Year", selection: $year) {
                        Text("All years").tag(0)
                        ForEach((friend.sharedProfile.map { FriendData(profile: $0).availableYears } ?? []), id: \.self) { Text(verbatim: String($0)).tag($0) }
                    }
                    Picker("Compare", selection: $comparison) {
                        Text("Friend's map").tag("friend")
                        Text("Both of you").tag("both")
                        Text("Only you").tag("you")
                        Text("Only your friend").tag("onlyFriend")
                    }
                }
                let shown = comparison == "both" ? countries.intersection(mine) : comparison == "you" ? mine.subtracting(countries)
                    : comparison == "onlyFriend" ? countries.subtracting(mine) : countries
                WorldMapCanvas(visited: shown, visitedColor: appState.accent(for: .visited), labelMode: .names,
                               homeCoordinate: data.homeCoordinate).frame(height: 440)
                HStack(spacing: 30) {
                    Picker("Continent", selection: $region) {
                        ForEach(PassportRegion.allCases) { Text(verbatim: $0.title).tag($0) }
                    }
                    NavigationLink {
                        TVPassportGallery(supplied: passport(data),
                            suppliedAchievements: Achievements.withUnlockDates(Achievements.all(friend: data, appState), data.achievementUnlocks))
                    } label: { Label("Passport", systemImage: "rectangle.stack") }
                }
                Text("\(appState.countedCount(shown)) countries").font(.largeTitle)
                FriendSnapshotFreshnessView(id: friend.id, publishedAt: data.profile.exportedAt)
                LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                    NavigationLink { TVSharedPlacesView(profile: data.profile) } label: {
                        TVTile(title: String(localized: "Places"), icon: "mappin.and.ellipse",
                               value: data.profile.marks.count.formatted())
                    }.buttonStyle(.card)
                    NavigationLink {
                        TVAchievementsView(suppliedItems: Achievements.withUnlockDates(Achievements.all(friend: data, appState), data.achievementUnlocks),
                                           sharedCountries: countries,
                                           sharedCountriesByLens: Dictionary(uniqueKeysWithValues: TravelStatus.allCases.map { ($0.rawValue, data.countryCodes(status: $0)) }))
                    } label: { TVTile(title: String(localized: "Achievements"), icon: "rosette", color: .purple) }.buttonStyle(.card)
                    ForEach([PlaceKind.city, .region, .airport], id: \.self) { kind in
                        NavigationLink { TVSharedPlacesView(profile: data.profile, kind: kind.rawValue) } label: {
                            TVTile(title: kind.pluralTitle, icon: "map", value: data.count(kind: kind, statuses: Set(data.sharedLenses.map(\.rawValue)), continent: nil).formatted())
                        }.buttonStyle(.card)
                    }
                }
                if let totals = data.maplight {
                    Text("Maplight: \(totals.landSquareKilometers.formatted(.number.precision(.fractionLength(0)))) km²")
                        .font(.title2)
                }
                TVSection(title: "Shared countries") {
                    LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                        ForEach(shown.sorted(), id: \.self) { code in
                            if comparison == "you" {
                                NavigationLink { TVPlaceBrowser(country: code) } label: { TVTile(title: PlaceNameLocalization.countryName(iso2: code)) }.buttonStyle(.card)
                            } else {
                                NavigationLink { TVSharedPlacesView(profile: data.profile, country: code) } label: {
                                    TVTile(title: PlaceNameLocalization.countryName(iso2: code))
                                }.buttonStyle(.card)
                            }
                        }
                    }
                }
                TVSection(title: "Recent shared visits") {
                    ForEach(Array(data.profile.marks.filter { $0.startDate != nil }.sorted { $0.startDate! > $1.startDate! }.prefix(10).enumerated()), id: \.offset) { _, mark in
                        HStack {
                            Text(verbatim: mark.name)
                            Spacer()
                            Text(verbatim: tvDateRange(mark.startDate, mark.endDate))
                        }.font(.title3).padding(20).focusable().accessibilityElement(children: .combine)
                    }
                }
            } else {
                TVEmptyState(title: "Map unavailable", message: "This friend's shared map couldn't be loaded.", icon: "person.crop.circle.badge.exclamationmark")
            }
        }
    }
    private func passport(_ data: FriendData) -> PassportPresentation {
        let builder = FriendPassportPresentationBuilder(appState: appState,
            lens: PassportLens(rawValue: lens) ?? .combined, region: region, year: nil)
        return PassportPresentation(data: builder.passportData(data, lens: PassportLens(rawValue: lens) ?? .combined),
            breakdown: builder.breakdown(data), subregions: [], locales: builder.topLocales(.country, data),
            landmarks: [], years: data.availableYears)
    }

}

private struct TVSharedPlacesView: View {
    let profile: SharedProfile
    var country: String? = nil
    var kind: String? = nil
    @State private var search = ""
    @State private var limit = 90
    private var items: [SharedMark] {
        let allowed = Set(profile.lenses)
        return profile.marks.filter {
            allowed.contains($0.status) && (country == nil || $0.countryISO2 == country)
            && (kind == nil || $0.kind == kind) && (search.isEmpty || $0.name.localizedStandardContains(search))
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    var body: some View {
        TVPage(title: "Shared places", subtitle: profile.displayName) {
            LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                ForEach(Array(items.prefix(limit).enumerated()), id: \.offset) { _, mark in
                    NavigationLink { TVSharedPlaceDetail(mark: mark) } label: {
                        TVTile(title: mark.name, subtitle: tvDateRange(mark.startDate, mark.endDate),
                               icon: TravelStatus(rawValue: mark.status)?.systemImage ?? "mappin")
                    }.buttonStyle(.card)
                }
            }
            if items.count > limit { Button("Show more") { limit += 90 } }
            if items.isEmpty { TVEmptyState(title: "No shared places", message: "There are no shared places matching these filters.", icon: "map") }
        }.searchable(text: $search, prompt: "Search places")
    }
}

private struct TVSharedPlaceDetail: View {
    let mark: SharedMark
    var body: some View {
        TVPage(title: "Shared place", subtitle: mark.name) {
            TVGeographicMap(places: [GazetteerPlace(rawID: mark.gazetteerID ?? mark.name,
                kind: PlaceKind(rawValue: mark.kind) ?? .custom, name: mark.name, subtitle: "",
                countryISO2: mark.countryISO2, regionCode: mark.regionCode, continentCode: nil,
                latitude: mark.latitude, longitude: mark.longitude)]).frame(height: 440)
            Text(verbatim: tvDateRange(mark.startDate, mark.endDate)).font(.title2)
            HStack(spacing: 40) {
                Text("\(mark.daysSpent) days")
                Text("\(mark.photoCount) photos")
                if let status = TravelStatus(rawValue: mark.status) { Text(status.localizedTitle) }
            }.font(.title2)
        }
    }
}
