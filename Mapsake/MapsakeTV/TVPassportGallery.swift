import SwiftUI
import SwiftData

/// The companion's actual card renderers, with a TV-sized preview and native menu controls.
struct TVPassportGallery: View {
    @Environment(MarkController.self) private var marks
    @Environment(AppState.self) private var appState
    @Environment(TVReadModel.self) private var library
    @Environment(TVPhotoLibrary.self) private var media
    @Environment(TVConstellationModel.self) private var constellations
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key == "personal.passportLayout" }) private var layoutRecords: [SyncedConfigurationRecord]
    private var layout: PassportLayout { TravelPersonalization.decode(PassportLayout.self, record: TravelPersonalization.winners(layoutRecords)[PassportLayout.key]) ?? PassportLayout() }
    @State private var skySnapshot: UIImage?
    @Environment(\.colorScheme) private var scheme
    var supplied: PassportPresentation? = nil
    var suppliedAchievements: [Achievement]? = nil
    @State private var lens = PassportLens.visited
    @State private var region = PassportRegion.world
    @State private var year = 0
    @State private var granularity = LocaleGranularity.country
    @State private var kind = PassportCardKind.mapBig
    @State private var dna = TravelDNAModel()
    @State private var clock = BodyClockStats()
    @State private var cache = PassportPresentationCache()
    private var kinds: [PassportCardKind] {
        let candidates = PassportCardKind.allCases.filter {
            if supplied != nil { return [.mapBig, .mapClassic, .statsBig, .statsClassic, .stampsGrid, .stampsClassic,
                .continentGrid, .continentClassic, .timeRanked, .timeClassic, .achProgress, .achClassic, .rarityIndex, .rarityClassic].contains($0) }
            return !constellations.threads.isEmpty || ($0 != .constellationSky && $0 != .constellationFacts)
        }
        guard supplied == nil else { return candidates }
        return layout.visible.flatMap { section in candidates.filter { $0.section == section } }
    }
    var body: some View {
        let presentation = supplied ?? cache.value(marks: marks, appState: appState, lens: lens,
            region: region, year: year == 0 ? nil : year, granularity: granularity)
        GeometryReader { geometry in
            HStack(alignment: .center, spacing: 56) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        Text("Your Passport").font(.system(size: 48, weight: .bold, design: .rounded))
                        Text(verbatim: presentation.data.profileName).font(.title3).foregroundStyle(.secondary)
                        if supplied == nil {
                            Picker("Lens", selection: $lens) { ForEach(PassportLens.allCases) { Text($0.localizedTitle).tag($0) } }
                            Picker("Continent", selection: $region) { ForEach(PassportRegion.allCases) { Text(verbatim: $0.title).tag($0) } }
                            Picker("Year", selection: $year) {
                                Text("All years").tag(0)
                                ForEach(TVReadModel.years(marks.marks), id: \.self) { Text(verbatim: String($0)).tag($0) }
                            }
                            Picker("Time Spent", selection: $granularity) {
                                ForEach(LocaleGranularity.allCases) { Text(verbatim: $0.title).tag($0) }
                            }
                        }
                        Picker("Card", selection: $kind) {
                            ForEach(kinds) { card in
                                Text(verbatim: card.title + " · " + String(kinds.filter { $0.title == card.title }.firstIndex(of: card).map { $0 + 1 } ?? 1)).tag(card)
                            }
                        }
                        HStack(spacing: 26) {
                            Button("Previous") { advance(-1) }
                            Button("Next") { advance(1) }.accessibilityIdentifier("tv.passport.nextCard")
                        }
                        if supplied == nil {
                            NavigationLink { TVConstellationsView() } label: { Label("Constellations", systemImage: "sparkles") }
                        }
                    }.padding(12)
                }
                .frame(width: 470).focusSection()
                if kinds.isEmpty {
                    Text("All Passport cards are hidden. Edit your Passport layout on iPhone, iPad or Mac.")
                } else { TVCardPreview { card(presentation) }
                    .accessibilityIdentifier("tv.passport.preview")
                    .accessibilityValue(kind.rawValue)
                }
            }
            .padding(TVDesign.margin)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background(TVBackdrop())
        .onChange(of: kinds, initial: true) { _, values in
            if !values.contains(kind), let first = values.first { kind = first }
        }
        .task(id: "\(kind.rawValue)|\(scheme)|\(constellations.threads.map(\.id))") {
            guard kind == .constellationSky else { return }
            let renderer = ImageRenderer(content: TVConstellationChart(threads: constellations.threads,
                places: constellations.places, layout: constellations.layout)
                .frame(width: 600, height: 350).environment(\.colorScheme, scheme))
            renderer.scale = 2
            skySnapshot = renderer.uiImage
        }
        .onChange(of: constellations.threads.isEmpty) { if constellations.threads.isEmpty && !kinds.contains(kind) { kind = .mapBig; skySnapshot = nil } }
        .task(id: "\(marks.revision)|\(media.revision)") {
            guard supplied == nil else { return }
            await dna.refresh(marks, photoEvidence: (media.records.compactMap(\.meta.altitude), media.records.count))
            var samples = marks.marks.filter { $0.status != .next }.flatMap { mark -> [BodyClockProjection.Sample] in
                guard let lat = mark.latitude, let lon = mark.longitude else { return [] }
                let dates = mark.presenceDays.isEmpty ? [mark.startDate].compactMap { $0 } : mark.presenceDays
                return dates.map { .init(date: $0, lat: lat, lon: lon, name: mark.name, hasExactTime: false) }
            }
            samples += media.records.compactMap { record in
                record.meta.date.map { .init(date: $0, lat: record.meta.lat, lon: record.meta.lon,
                    name: record.primaryLocation, hasExactTime: true) }
            }
            let home = marks.profile?.homeLongitude
            clock = await Task.detached(priority: .utility) { BodyClockProjection.evaluate(homeLongitude: home, samples: samples) }.value
        }
    }
    @ViewBuilder private func card(_ presentation: PassportPresentation) -> some View {
        let style = CardColors.resolve(kind: kind, base: scheme == .dark ? .dark : .light,
            accent: presentation.data.accent, override: supplied == nil ? appState.cardOverride(kind) : nil)
        let data = presentation.data.with(accent: style.accent)
        let theme = style.theme
        let achievements = suppliedAchievements ?? library.achievementItems
        switch kind {
        case .mapBig: MapBigNumbersCard(data: data, theme: theme)
        case .mapClassic: MapShareCard(data: data, theme: theme)
        case .statsBig: StatsHeadlineCard(data: data, theme: theme)
        case .statsClassic: PassportCard(data: data, theme: theme)
        case .stampsGrid: StampsGridCard(data: data, theme: theme)
        case .stampsClassic: StampsCard(data: data, theme: theme)
        case .continentGrid: ContinentGridCard(data: data, stats: presentation.breakdown, theme: theme)
        case .continentClassic: ContinentsCard(data: data, stats: presentation.breakdown, theme: theme)
        case .timeRanked: TimeSpentRankedCard(data: data, locales: presentation.locales, theme: theme)
        case .timeClassic: TimeSpentCard(data: data, locales: presentation.locales, theme: theme)
        case .achProgress: AchievementsProgressCard(data: data, achievements: achievements, theme: theme)
        case .achClassic: AchievementsCard(data: data, achievements: achievements, theme: theme)
        case .rarityIndex, .rarityClassic: RarityCard(data: data, theme: theme, vivid: kind == .rarityIndex, interactive: false)
        case .dnaVivid, .dnaClassic: TravelDNACard(data: data, result: dna.result, theme: theme, vivid: kind == .dnaVivid)
        case .bodyBig: BodyClockHeadlineCard(data: data, stats: clock, theme: theme)
        case .bodyBands: BodyClockBandsCard(data: data, stats: clock, theme: theme)
        case .bodyClassic: BodyClockFactsCard(data: data, stats: clock, theme: theme)
        case .maplightHero: MaplightHeroCard(data: data, snapshot: library.maplight, source: .both, theme: theme)
        case .maplightStats: MaplightStatsCard(data: data, snapshot: library.maplight, theme: theme)
        case .constellationSky:
            ConstellationSkyPassportCard(data: data, snapshot: skySnapshot,
                connectionCount: constellations.threads.count,
                placeCount: Set(constellations.threads.flatMap(\.placeKeys)).count, theme: theme)
        case .constellationFacts:
            ConstellationFactsCard(data: data, threads: constellations.threads, places: constellations.places, theme: theme)
        }
    }
    private func advance(_ delta: Int) {
        guard let index = kinds.firstIndex(of: kind) else { return }
        kind = kinds[(index + delta + kinds.count) % kinds.count]
    }
}

private struct TVCardPreview<Content: View>: View {
    @State private var height: CGFloat = 1000
    @ViewBuilder var content: () -> Content
    var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / 600, geometry.size.height / max(1, height))
            content().frame(width: 600).fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                .scaleEffect(scale, anchor: .center)
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .center)
        }
        .clipped()
        .focusable().accessibilityElement(children: .combine)
    }
}
