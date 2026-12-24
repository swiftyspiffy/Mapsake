import SwiftUI
import SwiftData

struct TVPassportView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key.starts(with: "personal.") }) private var personalRecords: [SyncedConfigurationRecord]
    private var layout: PassportLayout {
        TravelPersonalization.decode(PassportLayout.self,
            record: TravelPersonalization.winners(personalRecords)[PassportLayout.key]) ?? PassportLayout()
    }
    @State private var personalSnapshot = PersonalPassportSnapshot()
    @Query private var stamps: [PassportStamp]
    @Query private var books: [PassportBook]
    @State private var lens = "visited"
    @State private var year = 0
    @State private var continent = "all"
    private var statuses: [TravelStatus] { lens == "combined" ? TravelStatus.allCases : [TravelStatus(rawValue: lens) ?? .visited] }
    private var accent: Color { appState.accent(for: TravelStatus(rawValue: lens) ?? .visited) }
    private var percent: Int {
        guard continent != "all" else { return appState.worldPercent(countries) }
        guard let row = appState.continentBreakdown(countries).first(where: { $0.code == continent }), row.total > 0 else { return 0 }
        return Int((Double(row.visited) / Double(row.total) * 100).rounded())
    }
    private var colors: [String: Color] {
        var result: [String: Color] = [:]
        for status in [TravelStatus.next, .visited, .lived] where statuses.contains(status) {
            for mark in filtered where mark.status == status {
                if let code = CanonicalPlaceResolver.effectiveCountryISO2(mark) { result[normalizedISO2(code)] = appState.accent(for: status) }
            }
        }
        return result
    }
    private var filtered: [PlaceMark] {
        marks.marks.filter {
            statuses.contains($0.status) && (continent == "all" || CanonicalPlaceResolver.effectiveCountryISO2($0).map { appState.continentSet([normalizedISO2($0)]).contains(continent) } == true)
            && (year == 0 || TVReadModel.overlaps($0, year: year))
        }
    }
    private var countExplanation: MetricExplanation {
        let recorded = Set(marks.marks.filter { statuses.contains($0.status) }
            .compactMap { CanonicalPlaceResolver.effectiveCountryISO2($0) }.map(normalizedISO2))
        let region = GazetteerService.shared.continent(code: continent)?.localizedName ?? String(localized: "All")
        let scope = String(localized: "Map cards: \(statuses.map(\.title).joined(separator: ", ")), \(region), \(year == 0 ? String(localized: "All years") : String(year))")
        let denominator = continent == "all" ? appState.worldDenominator
            : (appState.continentBreakdown(countries).first { $0.code == continent }?.total ?? 0)
        return MetricExplanationProjection.countries(recorded: recorded, visible: countries,
            denominator: denominator, mode: appState.countMode, overrides: appState.countryCountOverrides, scope: scope)
    }
    private var countries: Set<String> {
        Set(filtered.compactMap { CanonicalPlaceResolver.effectiveCountryISO2($0) }.map(normalizedISO2))
    }
    var body: some View {
        TVPage(title: "Passport") {
            HStack(spacing: 24) {
                Picker("Lens", selection: $lens) {
                    ForEach(TravelStatus.allCases) { Text($0.localizedTitle).tag($0.rawValue) }
                    Text("Combined").tag("combined")
                }
                Picker("Year", selection: $year) {
                    Text("All years").tag(0)
                    ForEach(TVReadModel.years(marks.marks), id: \.self) { Text(verbatim: String($0)).tag($0) }
                }
                Picker("Continent", selection: $continent) {
                    Text("All").tag("all")
                    ForEach(GazetteerService.shared.continents()) { Text(verbatim: $0.localizedName).tag($0.rawID) }
                }
            }
            NavigationLink { TVPassportGallery() } label: { Label("Your Passport", systemImage: "rectangle.stack") }.accessibilityIdentifier("tv.passport.gallery")
            ForEach(layout.visible) { section in
                sectionContent(section)
            }
            if !personalSnapshot.historicalGoals.isEmpty {
                NavigationLink {
                    TVPage(title: "Goal history") {
                        ForEach(personalSnapshot.historicalGoals) { goal in
                            Text(goal.state.title).font(.headline)
                            NavigationLink { TVMetricExplanationView(explanation: goalExplanation(goal)) } label: {
                            PersonalGoalCard(goal: goal, owner: "", accent: accent, theme: .dark)
                        }.buttonStyle(.card)
                        }
                    }
                } label: { Label("Goal history", systemImage: "clock.arrow.circlepath") }
            }
        }
        .task(id: "\(marks.revision)|\(personalRecords.map { "\($0.key)|\($0.updatedAt.timeIntervalSinceReferenceDate)|\($0.isTombstone)" }.sorted())") {
            while !Task.isCancelled {
                personalSnapshot = PersonalPassportSnapshot.build(records: personalRecords, marks: marks.marks)
                let deadline = personalSnapshot.goals.map(\.endDate).min()
                let delay = min(86400, max(0.01, (deadline?.timeIntervalSinceNow ?? 86400) + 0.01))
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
        }
    }
    @ViewBuilder private func sectionContent(_ section: PassportSectionID) -> some View {
        switch section {
        case .map:
            WorldMapCanvas(visited: countries, visitedColor: accent, colors: colors, labelMode: .names)
                .frame(height: 360).accessibilityLabel("Map")
            TVSection(title: "Countries") {
                LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                    ForEach(countries.sorted(), id: \.self) { code in
                        NavigationLink { TVCountryView(iso2: code) } label: {
                            TVTile(title: "\(countryFlag(code)) \(PlaceNameLocalization.countryName(iso2: code))", color: accent)
                        }.buttonStyle(.card)
                    }
                }
            }
        case .goals:
            if !personalSnapshot.goals.isEmpty {
                LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                    ForEach(personalSnapshot.goals) { goal in
                        NavigationLink { TVMetricExplanationView(explanation: goalExplanation(goal)) } label: {
                            PersonalGoalCard(goal: goal, owner: "", accent: accent, theme: .dark)
                        }.buttonStyle(.card)
                    }
                }
            }
        case .ratings:
            if !personalSnapshot.ratings.isEmpty {
                Text("Your ratings").font(.title2.bold())
                LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                    ForEach(personalSnapshot.ratings) { rating in
                        NavigationLink { TVMetricExplanationView(explanation: MetricExplanationProjection.rating(
                            rating, records: personalRecords, marks: marks.marks)) } label: {
                            PersonalRatingCard(rating: rating, owner: "", accent: accent, theme: .dark)
                        }.buttonStyle(.card)
                    }
                }
            }
        case .stats:
            NavigationLink { TVMetricExplanationView(explanation: countExplanation) } label: {
                Label("Explain country count", systemImage: "info.circle")
            }
            LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                stat("Countries", "\(appState.countedCount(countries))", "globe.americas.fill", kind: .country)
                if continent == "all" { stat("of the world", "\(percent)%", "chart.pie.fill") }
                else { stat("Coverage", "\(percent)%", "chart.pie.fill") }
                stat("Continents", "\(appState.continentCount(countries))", "map.fill")
                stat("Regions & states", "\(Set(filtered.filter { $0.kind == .region }.map { CanonicalPlaceResolver.placeIdentity($0, includeDates: false) }).count)", "map", kind: .region)
                stat("Cities", "\(Set(filtered.filter { $0.kind == .city }.map { CanonicalPlaceResolver.placeIdentity($0, includeDates: false) }).count)", "building.2.fill", kind: .city)
                stat("Airports", "\(Set(filtered.filter { $0.kind == .airport }.map { CanonicalPlaceResolver.placeIdentity($0, includeDates: false) }).count)", "airplane", kind: .airport)
                NavigationLink { TVBooksView() } label: {
                    TVTile(title: String(localized: "Passport books"), icon: "books.vertical.fill", value: books.count.formatted(), color: .indigo)
                }.buttonStyle(.card)
                NavigationLink { TVInsightsView() } label: {
                    TVTile(title: String(localized: "Statistics"), icon: "chart.bar.fill", color: .teal)
                }.buttonStyle(.card)
            }
        case .continents:
            TVSection(title: "Continents") {
                LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                    ForEach(appState.continentBreakdown(countries).filter { continent == "all" || $0.code == continent }) { row in
                        NavigationLink { TVPlaceBrowser(suppliedMarks: filtered.filter { CanonicalPlaceResolver.effectiveCountryISO2($0).map { appState.continentSet([normalizedISO2($0)]).contains(row.code) } == true }) } label: {
                            VStack(alignment: .leading, spacing: 22) {
                                Text(verbatim: row.name).font(.title2.weight(.bold))
                                Text("\(row.visited) of \(row.total)").font(.title3)
                                ProgressView(value: Double(row.visited), total: Double(max(1, row.total))).tint(accent)
                            }.padding(30).frame(maxWidth: .infinity, minHeight: 220, alignment: .leading)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26))
                        }.buttonStyle(.card)
                    }
                }
            }
        case .stamps:
            NavigationLink { TVStampsView() } label: { Label("Passport stamps", systemImage: "seal.fill") }
        default: EmptyView()
        }
    }
    private func goalExplanation(_ snapshot: PersonalGoalSnapshot) -> MetricExplanation {
        if let goal = TravelPersonalization.decode(TravelGoal.self,
            record: TravelPersonalization.winners(personalRecords)[TravelPersonalization.goalKey(snapshot.id)]) {
            return MetricExplanationProjection.goal(goal, marks: marks.marks)
        }
        return MetricExplanation(title: snapshot.title, scope: "", headline: "",
            detail: String(localized: "The saved goal is unavailable. Reopen this page after syncing."), rows: [])
    }
    private func stat(_ label: String.LocalizationValue, _ value: String, _ icon: String, kind: PlaceKind? = nil) -> some View {
        NavigationLink { TVPlaceBrowser(kind: kind, suppliedMarks: filtered) } label: {
            TVTile(title: String(localized: label), icon: icon, value: value, color: accent)
        }.buttonStyle(.card)
    }
}
