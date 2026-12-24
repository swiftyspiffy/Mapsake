//
//  PassportView.swift
//  Mapsake
//
//  A scroll of share-ready passport cards for the active lens (map, big-numbers,
//  stamps, continents). Tapping a card's share button opens a dedicated
//  share screen (light/dark + IG Stories / Messages / Photos / More).
//

import SwiftUI
import SwiftData
import os

struct PassportView: View {
    /// TabView may construct Passport while Atlas is selected. Keep the expensive Maplight and
    /// Body Clock insights lazy until Passport is the active tab so they cannot compete with launch.
    var isActive = true

    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(TravelDNAModel.self) private var dna
    @Environment(ConstellationModel.self) private var constellations
    @Environment(\.colorScheme) private var colorScheme
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key.starts(with: "personal.") }) private var personalRecords: [SyncedConfigurationRecord]
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key == "personal.passportLayout" }) private var layoutRecords: [SyncedConfigurationRecord]
    @SceneStorage("passport.section") private var sectionAnchor: String?
    @State private var showLayoutEditor = false
    @State private var personalSnapshot = PersonalPassportSnapshot()
    @Query private var maplightChunks: [MaplightChunk]
    @AppStorage("passport.insightSource") private var insightSourceRaw = PassportInsightSource.both.rawValue
    @State private var shareKind: ShareCardKind?
    @State private var dataMapCache = DataMapPresentationCache()
    @State private var photoMapRevision = 0
    @State private var presentationCache = PassportPresentationCache()
    @State private var shareOverride: PassportShareOverride?
    @State private var editingKind: PassportCardKind?
    @State private var shareReelActive = false   // the rotating-globe card's reel share
    @State private var constellationSnapshot: UIImage?
    @State private var constellationSnapshotKey: ConstellationPreviewKey?
    @State private var constellationPreviewMemo = RevisionTaskMemo<ConstellationPreviewKey, UIImage?>()
    @State private var constellationCardVisible = false
    @State private var mapCardVisible = false
    @State private var lens: PassportLens = .visited
    @State private var region: PassportRegion = .world
    @State private var granularity: LocaleGranularity = .country
    @State private var year: Int? = nil      // nil = All time
    @State private var showStampGallery = false
    @State private var showTrips = false
    @State private var bodyClock: BodyClockStats?   // async jet-lag ledger; nil until the .task fills it
    @State private var insightMaplightSnapshot = MaplightCoverageSnapshot.empty
    @State private var insightRequestGeneration: UInt = 0
    @State private var metricExplanation: MetricExplanation?

    private var insightSource: PassportInsightSource {
        PassportInsightSource(rawValue: insightSourceRaw) ?? .both
    }
    private var layout: PassportLayout {
        TravelPersonalization.decode(PassportLayout.self,
            record: TravelPersonalization.winners(layoutRecords)[PassportLayout.key]) ?? PassportLayout()
    }

    /// In-app cards follow the app appearance; the share screen has its own toggle.
    private var cardTheme: ShareTheme { colorScheme == .dark ? .dark : .light }

    private var constellationPreviewKey: ConstellationPreviewKey {
        ConstellationPreviewKey(threads: constellations.threads, layout: constellations.layout,
            images: constellations.nodeImages, photos: PhotoMetadataStore.projectionFingerprint)
    }

    private var presentation: PassportPresentation {
        presentationCache.value(marks: marks, appState: appState, lens: lens,
            region: region, year: year, granularity: granularity)
    }

    private var data: PassportData { presentation.data }
    private var breakdown: [WorldCount.ContinentStat] { presentation.breakdown }
    private var availableYears: [Int] { presentation.years }

    var body: some View {
        NavigationStack {
            ScrollView {
                // Async card updates and scrolling reuse unchanged display data. Achievements
                // retain their separate key, which also includes Maplight/explorer revisions.
                let p = presentation
                let ach = Achievements.all(marks, appState)
                // The section list is bounded. Measure it once per layout pass so the
                // nested lazy pagers cannot keep changing the outer scroll estimate
                // during a fast fling. Expensive off-page styles remain lazy.
                VStack(spacing: 18) {
                    PassportLensPicker(selection: $lens).tourAnchor(.passport)
                    HStack(spacing: 12) {
                        regionMenu
                        yearMenu
                    }
                    HStack(alignment: .firstTextBaseline) {
                        Text("Map cards: \(lens.localizedLabel), \(region.title), \(year.map { String($0) } ?? String(localized: "All time"))")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        if lens != .visited || region != .world || year != nil {
                            Button("Clear filters") { lens = .visited; region = .world; year = nil }
                                .font(.caption).accessibilityIdentifier("passport.filters.clear")
                        }
                    }
                    let sections = availableSections(p)
                    ForEach(sections) { section in
                        passportSection(section, presentation: p, achievements: ach).id(section.rawValue)
                    }
                    if sections.isEmpty {
                        ContentUnavailableView("No cards to show", systemImage: "rectangle.stack",
                            description: Text("Your enabled sections will appear when they have something to show."))
                        Button("Edit layout") { showLayoutEditor = true }
                    }

                    #if os(tvOS)
                    NavigationLink {
                        TimelineView()
                    } label: {
                        Label("View timeline", systemImage: "calendar.day.timeline.left")
                            .font(.headline).frame(maxWidth: .infinity).padding()
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.pressableSoft)
                    #endif

                    Text("Switch the lens, region, and year above to customize your passport.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .scrollTargetLayout()
                .padding()
                .frame(maxWidth: 640)            // comfortable card width in landscape / on iPad
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                presentationCache.invalidate()
            }
            .task(id: "\(isActive)|\(marks.revision)") {
                guard isActive else { return }
                await PhotoCountIndex.prewarm()
                guard !Task.isCancelled else { return }
                dataMapCache = DataMapPresentationCache()
                photoMapRevision += 1
                dna.refreshIfNeeded(marks)
                constellations.refreshIfNeeded()
            }
            .sheet(item: $metricExplanation) { MetricExplanationView(explanation: $0).environment(marks).environment(appState) }
            .task(id: "\(isActive)|\(marks.revision)|\(personalRecords.filter { $0.key != PassportLayout.key }.map { "\($0.key)|\($0.updatedAt.timeIntervalSinceReferenceDate)|\($0.isTombstone)" }.sorted())") {
                guard isActive else { return }
                while !Task.isCancelled, isActive {
                    personalSnapshot = PersonalPassportSnapshot.build(records: personalRecords, marks: marks.marks)
                    guard let deadline = personalSnapshot.goals.map(\.endDate).min() else { return }
                    do { try await Task.sleep(for: .seconds(max(0.01, min(86_400, deadline.timeIntervalSinceNow + 0.01)))) } catch { return }
                }
            }
            .task(id: activeInsightSignature) {
                guard isActive, layout.visible.contains(.maplight) || layout.visible.contains(.bodyClock) else { return }
                await refreshPassportInsights()
            }
            .task(id: "\(isActive && constellationCardVisible)|\(constellations.threads.map(\.id))") {
                guard isActive, constellationCardVisible else { return }
                constellations.loadNodeImagesIfNeeded()
            }
            .task(id: ConstellationPreviewRequest(key: constellationPreviewKey,
                visible: isActive && constellationCardVisible, loading: constellations.isLoadingNodeImages)) {
                guard PassportPreviewPolicy.shouldRender(
                    isActive: isActive, isVisible: constellationCardVisible,
                    isLoading: constellations.isLoadingNodeImages,
                    hasThreads: !constellations.threads.isEmpty) else { return }
                let key = constellationPreviewKey
                if let cached = constellationPreviewMemo.cachedValue(for: key) {
                    constellationSnapshotKey = key
                    constellationSnapshot = cached
                    return
                }
                // Debounce the medallion-loading burst (task(id:) cancels the previous run),
                // then render the card snapshot OFF the main thread.
                try? await Task.sleep(for: .milliseconds(800))
                guard !Task.isCancelled else { return }
                let threads = constellations.threads
                let layout = constellations.layout
                let images = constellations.nodeImages
                let snap = await constellationPreviewMemo.value(for: key) {
                    #if DEBUG || BENCH
                    BenchProbe.shared.passportPreviewRendered()
                    #endif
                    return Task.detached(priority: .utility) {
                        ConstellationSnapshot.render(threads: threads, layout: layout,
                                                     nodeImages: images,
                                                     size: CGSize(width: 1020, height: 570))
                    }
                }
                guard !Task.isCancelled, isActive, constellationCardVisible,
                      key == constellationPreviewKey, let result = snap else { return }
                guard let snap = result else {
                    constellationPreviewMemo.invalidate()
                    return
                }
                constellationSnapshotKey = key
                withAnimation(.easeIn(duration: 0.2)) { constellationSnapshot = snap }
            }
            .onChange(of: constellationPreviewKey) { _, _ in
                constellationPreviewMemo.invalidate()
                constellationSnapshot = nil
                constellationSnapshotKey = nil
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                // Keep only one ~2.3 MB raster on ordinary tab changes, never a SceneKit graph.
                constellationPreviewMemo.invalidate()
                constellationSnapshot = nil
                constellationSnapshotKey = nil
            }
            .scrollPosition(id: $sectionAnchor, anchor: .top)
            .onChange(of: availableSections(presentation).map(\.rawValue)) { _, ids in
                if let sectionAnchor, !ids.contains(sectionAnchor) { self.sectionAnchor = ids.first }
            }
            .frameContext("passport")
            .navigationTitle("Passport")
            #if !os(tvOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    NavigationLink {
                        WorldClockView()
                            .environment(appState)
                            .environment(marks)
                    } label: {
                        AdaptiveToolbarLabel("World Clock", symbol: "clock")
                    }
                    .accessibilityLabel("World Clock")
                    .help("World Clock")

                    #if !APPCLIP
                    Button { showStampGallery = true } label: {
                        AdaptiveToolbarLabel("Stamps", symbol: "seal.fill")
                    }
                    .accessibilityLabel("Passport stamps")
                    .accessibilityIdentifier("passport.stamps")
                    .help("Passport stamps")
                    #endif
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showLayoutEditor = true } label: { AdaptiveToolbarLabel("Layout", symbol: "rectangle.3.group") }
                        .accessibilityLabel("Edit layout").help("Edit layout").accessibilityIdentifier("passport.layout.edit")
                    Button {
                        Log.app.info("Passport: opening Trips")
                        showTrips = true
                    } label: {
                        AdaptiveToolbarLabel("Trips", symbol: "calendar.day.timeline.left")
                    }
                    .accessibilityLabel("Trips")
                    .help("Trips")
                }
            }
            .navigationDestination(isPresented: $showTrips) {
                TimelineView()
            }
            #endif
            .fullScreenCover(item: $shareKind) { kind in
                PassportShareView(kind: kind, data: data, breakdown: breakdown,
                                  topLocales: presentation.locales, granularity: granularity,
                                  achievements: Achievements.all(marks, appState))
                    .environment(appState)
            }
            .fullScreenCover(item: $shareOverride) { ov in
                PassportShareView(kind: .map, data: data, breakdown: breakdown,
                                  topLocales: presentation.locales, granularity: granularity,
                                  achievements: Achievements.all(marks, appState), cardOverride: ov.build,
                                  preferenceFamily: ov.preferenceFamily)
                    .environment(appState)
            }
            .fullScreenCover(isPresented: $shareReelActive) {
                PassportShareView(kind: .map, data: data, breakdown: breakdown,
                                  topLocales: presentation.locales, granularity: granularity,
                                  achievements: Achievements.all(marks, appState),
                                  cardOverride: { theme in AnyView(RotatingGlobeCard(data: data, theme: theme)) },
                                  autoReel: true)
                    .environment(appState)
            }

            .sheet(item: $editingKind) { kind in
                CardColorEditorView(kind: kind, baseTheme: cardTheme, baseAccent: data.accent)
                    .environment(appState)
            }
            #if !os(tvOS) && !APPCLIP
            .sheet(isPresented: $showStampGallery) {
                StampGalleryView().environment(appState).environment(marks)
            }
            .sheet(isPresented: $showLayoutEditor) { PassportLayoutEditor() }
            .onChange(of: layout.visible) { _, sections in
                if !sections.contains(.constellations) { constellationCardVisible = false }
            }
            #endif
        }
    }

    private func landmarkHighlightsCard(
        _ destinations: [FeaturedDestination], data: PassportData
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Landmark highlights", systemImage: "sparkles")
                    .font(.headline)
                Spacer()
                Text(destinations.count, format: .number)
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(destinations) { destination in
                        NavigationLink {
                            FeaturedDestinationDetailView(destination: destination)
                        } label: {
                            VStack(spacing: 8) {
                                FeaturedDestinationIcon(destination: destination, size: 31)
                                    .foregroundStyle(data.accent)
                                    .frame(width: 54, height: 54)
                                    .background(data.accent.opacity(0.13), in: Circle())
                                Text(verbatim: destination.name)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                                Text(verbatim: countryFlag(destination.countryISO2))
                            }
                            .frame(width: 104, height: 132)
                            .padding(.vertical, 8)
                            .background(.thinMaterial,
                                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .background(.ultraThinMaterial,
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityIdentifier("passport.landmarkHighlights")
    }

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
            .foregroundStyle(.primary)
            .padding(.horizontal, 16).padding(.vertical, 9)
            .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
        .mapsakeSensoryFeedback(.selection, trigger: region)
        .accessibilityIdentifier("passport.region")
    }

    /// Granularity control for the Time Spent card, kept OUTSIDE the card so it isn't baked
    /// into the shared image (the card used to carry a slider icon in its corner).
    private var granularityMenu: some View {
        Menu {
            ForEach(LocaleGranularity.allCases) { g in
                Button { withAnimation(.snappy) { granularity = g } } label: {
                    if g == granularity { Label(g.title, systemImage: "checkmark") } else { Text(g.title) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3").font(.caption)
                Text("Time spent by \(granularity.title)").font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
        .mapsakeSensoryFeedback(.selection, trigger: granularity)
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
            .foregroundStyle(.primary)
            .padding(.horizontal, 16).padding(.vertical, 9)
            .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("passport.year")
        .mapsakeSensoryFeedback(.selection, trigger: year)
    }

    @ViewBuilder
    private func personalPagers(_ data: PassportData, goalsOnly: Bool) -> some View {
        if goalsOnly && !personalSnapshot.goals.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                PassportCardPager(styles: personalSnapshot.goals.enumerated().map { index, goal in
                    PassportCardStyle(id: goal.id.uuidString, kind: .statsBig, build: { theme in
                        AnyView(PersonalGoalCard(goal: goal, owner: data.profileName, accent: data.accent, theme: theme))
                    }, hidesEditor: true)
                }, cardTheme: cardTheme, onShare: { build, _ in shareOverride = PassportShareOverride(build: build, preferenceFamily: "goals") }, onEdit: { _ in }, restorationKey: "goals")
            }.accessibilityIdentifier("passport.goals")
        }
        if !goalsOnly && !personalSnapshot.ratings.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Your ratings").font(.headline)
                PassportCardPager(styles: personalSnapshot.ratings.enumerated().map { index, rating in
                    PassportCardStyle(id: rating.id, kind: .statsBig, build: { theme in
                        AnyView(PersonalRatingCard(rating: rating, owner: data.profileName, accent: data.accent, theme: theme))
                    }, hidesEditor: true)
                }, cardTheme: cardTheme, onShare: { build, _ in shareOverride = PassportShareOverride(build: build, preferenceFamily: "ratings") }, onEdit: { _ in }, restorationKey: "ratings")
                Menu {
                    ForEach(personalSnapshot.ratings) { rating in
                        Button(rating.title) {
                            metricExplanation = MetricExplanationProjection.rating(rating, records: personalRecords, marks: marks.marks)
                        }
                    }
                } label: { Label("Explain ratings", systemImage: "info.circle").font(.subheadline) }
            }.accessibilityIdentifier("passport.ratings")
        }
    }

    private func availableSections(_ presentation: PassportPresentation) -> [PassportSectionID] {
        layout.visible.filter { section in
            switch section {
            case .goals: !personalSnapshot.goals.isEmpty
            case .ratings: !personalSnapshot.ratings.isEmpty
            case .landmarks: !presentation.landmarks.isEmpty
            case .constellations: !constellations.threads.isEmpty
            default: true
            }
        }
    }

    /// Erase each small section independently to keep the configurable stack cheap to type-check.
    /// Stable section IDs keep its child state attached while sections move.
    private func passportSection(_ section: PassportSectionID, presentation p: PassportPresentation,
                                 achievements: [Achievement]) -> AnyView {
        let d = p.data
        switch section {
        case .map:
            // The vertical stack retains offscreen sections. Pause the live globe
            // whenever its entire pager scrolls out of the viewport.
            return AnyView(mapPager(d)
                .onScrollVisibilityChange(threshold: 0.01) { mapCardVisible = $0 }
                .onDisappear { mapCardVisible = false })
        case .goals: return AnyView(personalPagers(d, goalsOnly: true))
        case .ratings: return AnyView(personalPagers(d, goalsOnly: false))
        case .maplight: return AnyView(maplightPager(d))
        case .dna: return AnyView(dnaPager(d))
        case .constellations:
            return AnyView(constellationPager(d)
                .onScrollVisibilityChange(threshold: 0.1) { constellationCardVisible = $0 }
                .onDisappear { constellationCardVisible = false })
        case .bodyClock: return AnyView(bodyClockPager(d))
        case .dataMap: return AnyView(dataMapPager(d))
        case .stats:
            return AnyView(VStack(spacing: 12) {
                statsPager(d)
                Button {
                    let scope = PassportPresentationBuilder(marks: marks, appState: appState, lens: lens,
                        region: region, year: year, granularity: granularity).countryExplanationScope()
                    metricExplanation = MetricExplanationProjection.countries(recorded: scope.recorded, visible: scope.visible,
                        denominator: d.total, mode: appState.countMode, overrides: appState.countryCountOverrides,
                        scope: [lens.localizedLabel, region.title, year.map { String($0) } ?? String(localized: "All time")].joined(separator: " · "), status: lens.travelStatus)
                } label: { Label("Explain country total", systemImage: "info.circle").font(.subheadline) }
            })
        case .rarity: return AnyView(rarityPager(d))
        case .stamps: return AnyView(stampsPager(d))
        case .landmarks: return AnyView(landmarkHighlightsCard(p.landmarks, data: d))
        case .continents: return AnyView(continentsPager(d, p.breakdown, p.subregions))
        case .timeSpent:
            return AnyView(VStack(spacing: 8) {
                HStack { Spacer(); granularityMenu }
                timeSpentPager(d, p.locales)
            })
        case .achievements: return AnyView(achievementsPager(d, achievements))
        case .rewind:
            return AnyView(NavigationLink {
                RewindView(year: year).environment(appState).environment(marks)
            } label: {
                Label("Rewind your map", systemImage: "memories")
                    .font(.headline).frame(maxWidth: .infinity).padding()
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            }.buttonStyle(.pressableSoft))
        }
    }

    private func shareVariant(_ build: @escaping (ShareTheme) -> AnyView, family: String) {
        shareOverride = PassportShareOverride(build: build, preferenceFamily: family)
    }

    // Each dataset as a horizontal pager of styles (canonical first). Each pager snapshots its
    // data into value-type closures so the chosen style renders correctly in the share cover.
    // Each style resolves the user's per-card color override (the paintbrush editor) against the
    // current light/dark base, so a recolored card looks the same in the tab and when shared.
    private func cardStyle(_ k: PassportCardKind, _ id: Int, accent: Color,
                           _ make: @escaping (CardStyle) -> AnyView) -> PassportCardStyle {
        PassportCardStyle(id: id, kind: k) { base in
            make(CardColors.resolve(kind: k, base: base, accent: accent, override: appState.cardOverride(k)))
        }
    }

    // Colorful (vivid) cards are id 0 so they're the default each section opens on; the plainer
    // canonical cards stay as later swipe styles.
    private func mapPager(_ d: PassportData) -> some View {
        return PassportCardPager(styles: [
            cardStyle(.mapBig, 0, accent: d.accent) { cs in AnyView(MapBigNumbersCard(data: d.with(accent: cs.accent), theme: cs.theme)) },
            cardStyle(.mapClassic, 1, accent: d.accent) { cs in AnyView(MapShareCard(data: d.with(accent: cs.accent), theme: cs.theme)) },
            // The live rotating-globe card: no color override, and its share renders the reel video.
            PassportCardStyle(id: 2, kind: .mapBig,
                              build: { theme in AnyView(RotatingGlobeCard(
                                data: d, theme: theme, showThemeButton: true, isActive: isActive && mapCardVisible)) },
                              isReel: true),
        ], cardTheme: cardTheme, onShare: shareVariant, onEdit: { editingKind = $0 },
           onShareReel: { shareReelActive = true })
    }

    @ViewBuilder
    private func maplightPager(_ d: PassportData) -> some View {
        let snapshot = insightMaplightSnapshot
        if snapshot.originCount > 0 {
            PassportCardPager(styles: [
                PassportCardStyle(id: 0, kind: .maplightHero, build: { theme in
                    AnyView(MaplightHeroCard(data: d, snapshot: snapshot,
                                             source: insightSource, theme: theme))
                }, hidesEditor: true),
                PassportCardStyle(id: 1, kind: .maplightStats, build: { theme in
                    AnyView(MaplightStatsCard(data: d, snapshot: snapshot, theme: theme))
                }, hidesEditor: true),
            ], cardTheme: cardTheme, onShare: shareVariant)
        }
    }

    /// Recompute only the two source-sensitive Passport sections. Photo Maplight remains the
    /// permanent synced history; added-place origins are combined dynamically so deleting or editing
    /// a place is reflected immediately and never mutates the permanent photo record.
    private func refreshPassportInsights() async {
        insightRequestGeneration &+= 1
        let requestGeneration = insightRequestGeneration
        let source = insightSource
        let added = addedInsightPlaces()
        var photoOrigins: [MaplightOrigin] = []
        if source.includesPhotos, let profileID = marks.profile?.id {
            photoOrigins = MaplightRepository.origins(
                chunks: maplightChunks, profileID: profileID,
                generationID: appState.maplightGenerationID)
        }
        let origins = MaplightInsightOrigins.selected(
            photoOrigins: photoOrigins, marks: marks.marks, source: source)
        let immutableOrigins = origins
        let generation = appState.maplightGenerationID
        let radius = appState.maplightRadius
        let homeLongitude = marks.profile?.homeLongitude
        async let maplight = Task.detached(priority: .utility) {
            MaplightCoverageEngine.calculate(
                origins: immutableOrigins, generationID: generation, radius: radius)
        }.value
        async let clock = BodyClock.stats(
            homeLongitude: homeLongitude,
            source: source, addedPlaces: added)
        let (snapshot, stats) = await (maplight, clock)
        guard !Task.isCancelled, insightSource == source,
              insightRequestGeneration == requestGeneration else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            insightMaplightSnapshot = snapshot
            bodyClock = stats
        }
        Log.data.info("Passport insights refreshed: source=\(source.rawValue, privacy: .public), origins=\(snapshot.originCount, privacy: .public)")
    }

    private var insightSignature: Int {
        var hash = Hasher()
        hash.combine(insightSourceRaw)
        hash.combine(appState.maplightGenerationID)
        hash.combine(appState.maplightRadius.rawValue)
        for chunk in maplightChunks {
            hash.combine(chunk.id); hash.combine(chunk.updatedAt)
        }
        for mark in marks.marks where mark.source != .photo && mark.status != .next {
            hash.combine(mark.id); hash.combine(mark.updatedAt)
            hash.combine(mark.startDate); hash.combine(mark.endDate)
            hash.combine(mark.presenceDays.count)
        }
        return hash.finalize()
    }

    private var activeInsightSignature: Int {
        isActive && (layout.visible.contains(.maplight) || layout.visible.contains(.bodyClock)) ? insightSignature : .min
    }

    /// Keep only leaf-like physical places. Imported resolution also creates country and region
    /// ancestors; including those would falsely add country centroids beside every real city.
    private func addedInsightPlaces() -> [BodyClockPlace] {
        marks.marks.compactMap { mark in
            guard mark.source != .photo, mark.status != .next,
                  mark.kind == .city || mark.kind == .airport || mark.kind == .custom,
                  let latitude = mark.latitude, let longitude = mark.longitude else { return nil }
            let dates = insightDates(for: mark)
            return BodyClockPlace(name: mark.name, latitude: latitude,
                                  longitude: longitude, dates: dates)
        }
    }

    private func insightDates(for mark: PlaceMark) -> [Date] {
        if !mark.hasVisitRange, !mark.presenceDays.isEmpty { return mark.presenceDays }
        guard let start = mark.startDate else { return [] }
        let calendar = Calendar.current
        let first = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: max(start, mark.endDate ?? start))
        let dayCount = min(36_600, max(0, calendar.dateComponents([.day], from: first, to: last).day ?? 0))
        return (0...dayCount).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }
    /// The Travel DNA card (vivid + classic): the static helix, "I'm a {archetype}", and the trait
    /// color strip. Share the selected variant through the exact Passport preview.
    /// No paint editor: every DNA color already derives live from the lens
    /// palette (helix, strip, gradient), so a per-card override would only break that coherence.
    private func dnaPager(_ d: PassportData) -> some View {
        let result = dna.result
        let accent = appState.accent(for: .visited)
        return PassportCardPager(styles: [
            PassportCardStyle(id: 0, kind: .dnaVivid, build: { theme in
                AnyView(TravelDNACard(data: d.with(accent: accent), result: result, theme: theme, vivid: true))
            }, hidesEditor: true),
            PassportCardStyle(id: 1, kind: .dnaClassic, build: { theme in
                AnyView(TravelDNACard(data: d.with(accent: accent), result: result, theme: theme, vivid: false))
            }, hidesEditor: true),
        ], cardTheme: cardTheme, onShare: shareVariant)
    }

    /// The Constellations pair: the SceneKit sky snapshot and the strongest-connections list.
    /// Hidden until threads exist; the paint editor is hidden (the sky's colors are its own)
    /// and sharing preserves the selected sky or facts variant.
    @ViewBuilder private func constellationPager(_ d: PassportData) -> some View {
        if !constellations.threads.isEmpty {
            PassportCardPager(styles: [
                PassportCardStyle(id: 0, kind: .constellationSky, build: { theme in
                    AnyView(ConstellationSkyPassportCard(
                        data: d, snapshot: constellationSnapshotKey == constellationPreviewKey ? constellationSnapshot : nil,
                        connectionCount: constellations.threads.count,
                        placeCount: Set(constellations.threads.flatMap(\.placeKeys)).count,
                        theme: theme))
                }, hidesEditor: true),
                PassportCardStyle(id: 1, kind: .constellationFacts, build: { theme in
                    AnyView(ConstellationFactsCard(
                        data: d, threads: constellations.threads,
                        places: constellations.places, theme: theme))
                }, hidesEditor: true),
            ], cardTheme: cardTheme, onShare: shareVariant)
        }
    }

    /// The Body Clock set: the jet-lag ledger as three shareable cards (vivid headline, the
    /// 24 hour-bands strip, and the classic facts list), all recolorable like any passport card.
    /// While the async photo scan runs (`bodyClock == nil`) it shows redacted placeholder cards
    /// instead of the empty-state coaching copy, then cross-fades to the real stats.
    private func bodyClockPager(_ d: PassportData) -> some View {
        Group {
            if let stats = bodyClock {
                bodyClockCards(d, stats)
            } else {
                bodyClockCards(d, .placeholder)
                    .redacted(reason: .placeholder)
            }
        }
        .transition(.opacity)
    }

    private func bodyClockCards(_ d: PassportData, _ stats: BodyClockStats) -> some View {
        PassportCardPager(styles: [
            cardStyle(.bodyBig, 0, accent: d.accent) { cs in AnyView(BodyClockHeadlineCard(data: d.with(accent: cs.accent), stats: stats, theme: cs.theme)) },
            cardStyle(.bodyBands, 1, accent: d.accent) { cs in AnyView(BodyClockBandsCard(data: d.with(accent: cs.accent), stats: stats, theme: cs.theme)) },
            cardStyle(.bodyClassic, 2, accent: d.accent) { cs in AnyView(BodyClockFactsCard(data: d.with(accent: cs.accent), stats: stats, theme: cs.theme)) },
        ], cardTheme: cardTheme, onShare: shareVariant, onEdit: { editingKind = $0 })
    }

    /// A new shareable row: the world shaded by a data metric (photos / recency / time spent), one
    /// pager style per metric. Colors come from the shared `DataMapMetric` (same as the Atlas page).
    /// These heatmaps color by metric, not a lens accent, so the per-card color editor is hidden.
    private func dataMapPager(_ d: PassportData) -> some View {
        let _ = photoMapRevision
        func style(_ id: Int, _ metric: DataMapMetric) -> PassportCardStyle {
            // Compute colors/swatches HERE, not inside the build closure: builds re-run on every
            // pager swipe/render, and .recency/.time each re-aggregate the whole mark set.
            let presentation = dataMapCache.presentation(marks: marks, metric: metric)
            let colors = presentation.colors
            let swatches = presentation.swatches
            return PassportCardStyle(id: id, kind: .mapBig, build: { theme in
                AnyView(DataMapCard(data: d, metric: metric,
                                    colors: colors, swatches: swatches, theme: theme))
            }, hidesEditor: true, shareFamily: "dataMap")
        }
        // The heatmaps reuse .mapBig styling, but must not overwrite the globe pager's selection.
        return PassportCardPager(styles: [style(0, .photos), style(1, .recency), style(2, .time)],
                                 cardTheme: cardTheme, onShare: shareVariant,
                                 restorationKey: PassportSectionID.dataMap.rawValue)
    }

    private func statsPager(_ d: PassportData) -> some View {
        return PassportCardPager(styles: [
            cardStyle(.statsBig, 0, accent: d.accent) { cs in AnyView(StatsHeadlineCard(data: d.with(accent: cs.accent), theme: cs.theme)) },
            cardStyle(.statsClassic, 1, accent: d.accent) { cs in AnyView(PassportCard(data: d.with(accent: cs.accent), theme: cs.theme)) },
        ], cardTheme: cardTheme, onShare: shareVariant, onEdit: { editingKind = $0 })
    }

    private func rarityPager(_ d: PassportData) -> some View {
        return PassportCardPager(styles: [
            cardStyle(.rarityIndex, 0, accent: d.accent) { cs in AnyView(RarityCard(data: d.with(accent: cs.accent), theme: cs.theme, vivid: true)) },
            cardStyle(.rarityClassic, 1, accent: d.accent) { cs in AnyView(RarityCard(data: d.with(accent: cs.accent), theme: cs.theme, vivid: false)) },
        ], cardTheme: cardTheme, onShare: shareVariant, onEdit: { editingKind = $0 })
    }
    private func stampsPager(_ d: PassportData) -> some View {
        return PassportCardPager(styles: [
            cardStyle(.stampsGrid, 0, accent: d.accent) { cs in AnyView(StampsGridCard(data: d.with(accent: cs.accent), theme: cs.theme)) },
            cardStyle(.stampsClassic, 1, accent: d.accent) { cs in AnyView(StampsCard(data: d.with(accent: cs.accent), theme: cs.theme)) },
        ], cardTheme: cardTheme, onShare: shareVariant, onEdit: { editingKind = $0 })
    }
    private func continentsPager(_ d: PassportData, _ bd: [WorldCount.ContinentStat],
                                 _ subs: [PassportSubregion]) -> some View {
        let cName = region.title, cc = region.continentCode ?? ""
        // Scoped to one continent: the lead card breaks it into sub-regions instead of the world grid.
        let leadCard: (CardStyle) -> AnyView = subs.isEmpty
            ? { cs in AnyView(ContinentGridCard(data: d.with(accent: cs.accent), stats: bd, theme: cs.theme)) }
            : { cs in AnyView(SubregionGridCard(data: d.with(accent: cs.accent), continentCode: cc,
                                                continentName: cName, subregions: subs, theme: cs.theme)) }
        return PassportCardPager(styles: [
            cardStyle(.continentGrid, 0, accent: d.accent, leadCard),
            cardStyle(.continentClassic, 1, accent: d.accent) { cs in AnyView(ContinentsCard(data: d.with(accent: cs.accent), stats: bd, theme: cs.theme)) },
        ], cardTheme: cardTheme, onShare: shareVariant, onEdit: { editingKind = $0 })
    }
    private func timeSpentPager(_ d: PassportData, _ locs: [TopLocale]) -> some View {
        return PassportCardPager(styles: [
            cardStyle(.timeRanked, 0, accent: d.accent) { cs in AnyView(TimeSpentRankedCard(data: d.with(accent: cs.accent), locales: locs, theme: cs.theme)) },
            cardStyle(.timeClassic, 1, accent: d.accent) { cs in AnyView(TimeSpentCard(data: d.with(accent: cs.accent), locales: locs, theme: cs.theme)) },
        ], cardTheme: cardTheme, onShare: shareVariant, onEdit: { editingKind = $0 })
    }
    private func achievementsPager(_ d: PassportData, _ ach: [Achievement]) -> some View {
        return PassportCardPager(styles: [
            cardStyle(.achProgress, 0, accent: d.accent) { cs in AnyView(AchievementsProgressCard(data: d.with(accent: cs.accent), achievements: ach, theme: cs.theme)) },
            cardStyle(.achClassic, 1, accent: d.accent) { cs in AnyView(AchievementsCard(data: d.with(accent: cs.accent), achievements: ach, theme: cs.theme)) },
        ], cardTheme: cardTheme, onShare: shareVariant, onEdit: { editingKind = $0 })
    }
}

/// Four-segment lens switcher (visited / lived / next / combined) for the Passport.
struct PassportLensPicker: View {
    @Binding var selection: PassportLens
    /// Which lenses to show (a friend's passport limits this to the lenses they shared + Combined).
    var options: [PassportLens] = PassportLens.allCases
    @Environment(AppState.self) private var appState
    @Namespace private var pill

    private func accent(_ lens: PassportLens) -> Color {
        lens.travelStatus.map { appState.accent(for: $0) } ?? .primary
    }

    var body: some View {
        HStack(spacing: 5) {
            ForEach(options) { lens in
                let isSelected = lens == selection
                let accent = accent(lens)
                Button {
                    withAnimation(.snappy) { selection = lens }
                } label: {
                    Text(lens.localizedTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundStyle(isSelected ? accent : Color.secondary)
                        .background {
                            // The selected pill glides between segments rather than popping.
                            if isSelected {
                                Capsule().fill(accent.opacity(0.18))
                                    .overlay(Capsule().strokeBorder(accent.opacity(0.6), lineWidth: 1))
                                    .matchedGeometryEffect(id: "passportpill", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .accessibilityIdentifier("passport.lens.\(lens.rawValue)")
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .background(.ultraThinMaterial, in: Capsule())
        .mapsakeSensoryFeedback(.selection, trigger: selection)
    }
}

#Preview {
    PassportView()
        .environment(AppState())
        .environment(MarkController())
        .preferredColorScheme(.dark)
}
