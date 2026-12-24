import SwiftUI

struct TVAchievementsView: View {
    @Environment(TVReadModel.self) private var library
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    var suppliedItems: [Achievement]? = nil
    var sharedCountries: Set<String>? = nil
    var sharedCountriesByLens: [String: Set<String>]? = nil
    @State private var search = ""
    @State private var filter = AchievementFilter.all
    @State private var sort = AchievementSort.closest
    @State private var category = "all"
    @State private var continent = "all"
    private var all: [Achievement] { suppliedItems ?? library.achievementItems }
    private var items: [Achievement] {
        all.filter {
            Achievements.matches($0, query: search)
            && (continent == "all" || Achievements.continents(of: $0).contains(continent))
            && (category == "all" || $0.category.rawValue == category)
            && (filter == .all || (filter == .completed ? $0.isUnlocked : (!$0.isUnlocked && $0.progress > 0)))
        }.sorted {
            switch sort {
            case .az: return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            case .recent:
                let a = $0.unlockedAt ?? .distantPast, b = $1.unlockedAt ?? .distantPast
                return a == b ? $0.id < $1.id : a > b
            case .standard: return $0.id < $1.id
            default:
                if $0.isUnlocked != $1.isUnlocked { return !$0.isUnlocked }
                return $0.fraction == $1.fraction ? $0.id < $1.id : $0.fraction > $1.fraction
            }
        }
    }
    var body: some View {
        TVPage(title: "Achievements") {
            HStack(spacing: 24) {
                Picker("Filter", selection: $filter) { ForEach(AchievementFilter.allCases) { Text(verbatim: $0.label).tag($0) } }
                Picker("Sort", selection: $sort) { ForEach(AchievementSort.allCases) { Text(verbatim: $0.label).tag($0) } }
                Picker("Category", selection: $category) {
                    Text("All").tag("all")
                    ForEach(AchievementCategory.allCases) { Text(verbatim: $0.label).tag($0.rawValue) }
                }
            }
            Picker("Continent", selection: $continent) {
                Text("All").tag("all")
                ForEach(GazetteerService.shared.continents()) { Text(verbatim: $0.localizedName).tag($0.rawID) }
            }
            Text("\(all.filter(\.isUnlocked).count) of \(all.count) unlocked").font(.title3).foregroundStyle(.secondary)
            LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                ForEach(items) { achievement in
                    NavigationLink {
                        TVAchievementDetailView(achievement: achievement, family: all.filter { $0.group == achievement.group },
                                                sharedCountries: sharedCountries, sharedCountriesByLens: sharedCountriesByLens)
                    } label: {
                        VStack(alignment: .leading, spacing: 18) {
                            HStack {
                                Image(systemName: achievement.icon).font(.system(size: 54))
                                    .foregroundStyle(achievement.isUnlocked ? Color.orange : Color.secondary)
                                Spacer()
                                if achievement.isUnlocked { Image(systemName: "checkmark.seal.fill").foregroundStyle(.green) }
                            }
                            Text(verbatim: achievement.title).font(.title2.weight(.bold)).lineLimit(3)
                            ProgressView(value: achievement.fraction).tint(appState.accent)
                            Text("\(achievement.progress) of \(achievement.target)").foregroundStyle(.secondary)
                        }.padding(32).frame(maxWidth: .infinity, minHeight: 280, alignment: .topLeading)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28))
                    }.buttonStyle(.card).accessibilityIdentifier("tv.achievement.\(achievement.id)")
                }
            }
            if items.isEmpty { TVEmptyState(title: "No results", message: "Try a different search or filter.", icon: "rosette") }
        }.searchable(text: $search, prompt: "Search achievements")
    }
}

struct TVAchievementDetailView: View {
    @Environment(MarkController.self) private var marks
    let achievement: Achievement
    var family: [Achievement] = []
    var sharedCountries: Set<String>? = nil
    var sharedCountriesByLens: [String: Set<String>]? = nil
    private var required: Set<String> { Achievements.requiredCountries(for: achievement.id) }
    private var visited: Set<String> {
        let status: TravelStatus = achievement.id.hasPrefix("lived") ? .lived : (achievement.id.hasPrefix("next") ? .next : .visited)
        if let sharedCountriesByLens { return sharedCountriesByLens[status.rawValue] ?? [] }
        return sharedCountries ?? marks.countryCodes(status: status)
    }
    var body: some View {
        TVPage(title: "Achievement", subtitle: achievement.title) {
            HStack(spacing: 48) {
                Image(systemName: achievement.icon).font(.system(size: 130))
                    .foregroundStyle(.orange).frame(width: 220, height: 220)
                    .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 40))
                VStack(alignment: .leading, spacing: 24) {
                    Text(verbatim: achievement.detail).font(.title2).fixedSize(horizontal: false, vertical: true)
                    ProgressView(value: achievement.fraction).tint(.orange)
                    Text("\(achievement.progress) of \(achievement.target)").font(.title3)
                    if let date = achievement.unlockedAt { Text(date, format: .dateTime.month().day().year()).foregroundStyle(.secondary) }
                }
            }
            WorldMapCanvas(visited: visited, colors: Dictionary(uniqueKeysWithValues: Achievements.mapCountries(for: achievement.id).map {
                ($0, visited.contains($0) ? Color.orange : Color.blue.opacity(0.45))
            }), labelMode: .names).frame(height: 400)
            if family.count > 1 {
                TVSection(title: "Medal tiers") {
                    HStack(spacing: 28) {
                        ForEach(family.sorted { $0.target < $1.target }) { tier in
                            VStack(spacing: 12) {
                                Image(systemName: tier.isUnlocked ? "medal.fill" : "medal").font(.largeTitle)
                                Text(verbatim: tier.title).font(.title3)
                                Text("\(tier.progress) of \(tier.target)")
                            }.padding(24).frame(maxWidth: .infinity)
                                .foregroundStyle(tier.isUnlocked ? Color.orange : Color.secondary)
                        }
                    }
                }
            }
            LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                ForEach(required.sorted(), id: \.self) { code in
                    NavigationLink { TVCountryView(iso2: code, showPersonalData: sharedCountries == nil) } label: {
                        TVTile(title: PlaceNameLocalization.countryName(iso2: code),
                               icon: visited.contains(code) ? "checkmark.seal.fill" : "circle",
                               color: visited.contains(code) ? .orange : .blue)
                    }.buttonStyle(.card)
                }
            }
        }
    }
}
