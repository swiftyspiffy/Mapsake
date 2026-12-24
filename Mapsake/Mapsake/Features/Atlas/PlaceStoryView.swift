//
//  PlaceStoryView.swift
//  Mapsake
//
//  A place's story: a glowing globe focused on its country, the headline stats (photos, days,
//  dates), and, for a city / region / airport, the actual photos that put it on your map (with the
//  devices and metadata behind them, via LocaleForensics). For a country it lists the places inside
//  it, each drilling into its own story. Pushed inside the PlacesBrowserView sheet's NavigationStack.
//  (Named PlaceStoryView to avoid the existing Add/PlaceDetailView.)
//

import SwiftUI
import Photos
import OSLog
import CoreLocation

enum CountryStoryTab: String, CaseIterable, Identifiable, Sendable {
    case logged
    case stamps
    case travel
    case info

    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .logged: "Logged"
        case .stamps: "Stamps"
        case .travel: "Travel"
        case .info: "Info"
        }
    }
    var icon: String {
        switch self {
        case .logged: "checkmark.circle.fill"
        case .stamps: "seal.fill"
        case .travel: "suitcase.rolling.fill"
        case .info: "info.circle.fill"
        }
    }
}

enum CountryStoryTabPolicy {
    static func available(
        isMarked: Bool, wikipediaEnabled: Bool, oecEnabled: Bool, stampsSupported: Bool
    ) -> [CountryStoryTab] {
        var tabs: [CountryStoryTab] = []
        if isMarked { tabs.append(.logged) }
        if stampsSupported { tabs.append(.stamps) }
        tabs.append(.travel)
        if wikipediaEnabled || oecEnabled { tabs.append(.info) }
        return tabs
    }
}

/// Country context uses canonical coordinates and admin-1 geometry, never a city’s parent region
/// as its highlight. Missing region geometry falls back to that region’s own coordinate/anchor.
struct PlaceStoryMapFocus {
    let regionCode: String?
    let coordinate: CLLocationCoordinate2D?

    init(place: GazetteerPlace) {
        let store = CountryGeometryStore.shared
        if place.kind == .region {
            store.loadStatesIfNeeded()
            let code = place.rawID.uppercased()
            regionCode = store.ringsByStateCode[code]?.isEmpty == false ? code : nil
        } else { regionCode = nil }
        if [.city, .airport, .region].contains(place.kind),
           let lat = place.latitude, let lon = place.longitude,
           (-90...90).contains(lat), (-180...180).contains(lon) {
            coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        } else if place.kind == .region {
            store.loadStateAnchorsIfNeeded()
            coordinate = store.stateAnchors[place.rawID.uppercased()]?.center
        } else { coordinate = nil }
    }

    /// Unwrap island groups around the country's main landmass. A dateline-crossing country
    /// must keep its own islands together instead of expanding its context map to the whole world.
    static func bounds(countryISO2: String) -> MapBounds? {
        Log.measure("places.contextMap") { boundsForCountry(countryISO2) }
    }

    private static func boundsForCountry(_ countryISO2: String) -> MapBounds? {
        let store = CountryGeometryStore.shared
        store.loadIfNeeded(); store.loadAnchorsIfNeeded()
        guard let b = store.countryBounds[countryISO2] else { return nil }
        var minLon = b.minLon, maxLon = b.maxLon
        if maxLon - minLon > 180, let anchor = store.countryAnchors[countryISO2]?.center.longitude {
            minLon = .infinity; maxLon = -.infinity
            for ring in store.rings(for: countryISO2) {
                for point in ring {
                    var lon = point.longitude
                    while lon - anchor > 180 { lon -= 360 }
                    while lon - anchor < -180 { lon += 360 }
                    minLon = min(minLon, lon); maxLon = max(maxLon, lon)
                }
            }
        }
        let latPadding = max(2, (b.maxLat - b.minLat) * 0.22)
        let lonPadding = max(3, (maxLon - minLon) * 0.22)
        let wholeWorld = maxLon - minLon + 2 * lonPadding >= 360
        return MapBounds(minLat: max(-90, b.minLat - latPadding), maxLat: min(90, b.maxLat + latPadding),
            minLon: wholeWorld ? -180 : minLon - lonPadding,
            maxLon: wholeWorld ? 180 : maxLon + lonPadding)
    }

}

struct PlaceStoryView: View {
    private enum Mode { case place; case country(String) }
    private let mode: Mode
    private let place: GazetteerPlace
    @State private var preferredMarkID: UUID?
    @State private var status: TravelStatus

    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.dismiss) private var dismiss

    @State private var userData = PhotoLibraryUserStore.shared
    @State private var forensics: LocaleForensicsResult?
    @State private var loadingPhotos = false
    @State private var confirmRemove = false
    @State private var markingFailed = false
    @State private var storySheet: StorySheet?
    @State private var showingDays = false
    @State private var editingLocationNote = false
    @State private var showRating = false
    @State private var showWeatherPermissionPrompt = false
    @State private var selectedCountryTab: CountryStoryTab = .logged
    @State private var savedTrips = SavedTripStore.shared
    @State private var savedVisitContext: [UUID: [SavedTripVisitProjection.Visit]] = [:]
    @State private var countryTripVisits: [SavedTripVisitProjection.Visit] = []

    /// Photos and Places open sheets. Days stays in the story’s navigation stack.
    private enum StorySheet: String, Identifiable { case photos, places; var id: String { rawValue } }

    /// The mark to resolve photos against for the tappable stats: the mark itself, or (for a country
    /// story) the country's mark, synthesizing a lightweight one if no country-level mark exists so
    /// `LocaleForensics` still resolves every photo in the country.
    private var actualMark: PlaceMark? {
        if let preferredMarkID {
            return marks.mark(for: place, status: status, preferredID: preferredMarkID)
        }
        return marks.mark(for: place, status: status)
    }
    private var isMarked: Bool {
        if case .country(let iso) = mode { return marks.countryCodes(status: status).contains(iso) }
        return actualMark != nil
    }
    private var photosMark: PlaceMark {
        actualMark ?? PlaceMark(status: status, kind: place.kind, gazetteerID: place.rawID,
            name: place.name, subtitle: place.subtitle, latitude: place.latitude, longitude: place.longitude,
            countryISO2: place.countryISO2, regionCode: place.regionCode, continentCode: place.continentCode)
    }

    private var locationContext: PhotoLocationContext { PhotoLocationContext(mark: photosMark) }
    private var legacyNote: String? {
        actualMark?.note
    }
    private var displayedLocationNote: String? {
        userData.locationNote(for: locationContext) ?? legacyNote
    }

    init(mark: PlaceMark, status: TravelStatus) {
        self.mode = .place
        self.place = CanonicalPlaceResolver.place(for: mark) ?? GazetteerPlace(from: mark)
        self._preferredMarkID = State(initialValue: mark.id)
        self._status = State(initialValue: status)
    }
    init(place: GazetteerPlace, status: TravelStatus, preferredMarkID: UUID? = nil) {
        self.mode = place.kind == .country ? .country(normalizedISO2(place.countryISO2 ?? place.rawID)) : .place
        self.place = place
        self._preferredMarkID = State(initialValue: preferredMarkID)
        self._status = State(initialValue: status)
    }
    init(countryISO2: String, status: TravelStatus) {
        let iso = normalizedISO2(countryISO2)
        self.init(place: GazetteerService.shared.country(iso2: iso) ?? GazetteerPlace(
            rawID: iso, kind: .country, name: PlaceNameLocalization.countryName(iso2: iso),
            subtitle: "", countryISO2: iso, regionCode: nil, continentCode: nil,
            latitude: nil, longitude: nil), status: status)
    }

    private var accent: Color { appState.accent(for: status) }

    private var title: String {
        actualMark?.localizedName ?? place.localizedName
    }
    private var countryISO2: String? {
        place.countryISO2.map(normalizedISO2(_:))
    }
    private var isCountryDetail: Bool {
        place.kind == .country
    }
    private var economicCountryISO2: String? {
        isCountryDetail ? countryISO2 : nil
    }
    private var subtitle: String? {
        place.localizedSubtitle.isEmpty ? nil : place.localizedSubtitle
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                #if !os(tvOS) && !APPCLIP
                if [.country, .region, .city, .airport].contains(place.kind) { markingControls }
                #endif
                hero
                if isCountryDetail {
                    countryTabs
                    countryTabContent
                } else {
                    if isMarked {
                        statRow
                        metaLine
                        if let mark = actualMark {
                            SavedTripVisitLabels(visits: savedVisitContext[mark.id] ?? [], maximumDisplayed: nil)
                        }
                    }
                    #if !os(tvOS) && !APPCLIP
                    PlaceHistorySection(place: place)
                    ContextualTravelTools(place: place, date: actualMark?.startDate ?? .now)
                    #endif
                    if let countryISO2 {
                        CountryTravelFactsPanel(countryISO2: countryISO2, accent: accent)
                    }
                    if appState.weatherInfoEnabled, let countryISO2 {
                        CapitalWeatherPanel(countryISO2: countryISO2, accent: accent)
                    }
                    if appState.wikiInfoEnabled {
                        WikiInfoPanel(title: title, countryISO2: economicCountryISO2, accent: accent)
                    }
                    if isMarked, let note = displayedLocationNote { noteCard(note) }
                    if let mark = actualMark { leafBody(mark) }
                }
            }
            .padding()
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            #if DEBUG || BENCH
            let benchmarkAllowsPrompt = !BenchMode.isUIBench
                || BenchMode.uiScenario.hasPrefix("country.weatherPrompt")
            #else
            let benchmarkAllowsPrompt = true
            #endif
            showWeatherPermissionPrompt = benchmarkAllowsPrompt
                && CapitalWeatherPromptPolicy.shouldPrompt(
                    isCountryDetail: isCountryDetail,
                    weatherEnabled: appState.weatherInfoEnabled,
                    shownVersion: appState.weatherAutoPromptVersion)
            normalizeCountryTab()
            refreshSavedVisitContext()
        }
        .onChange(of: savedTrips.trips) { _, _ in refreshSavedVisitContext() }
        .onChange(of: marks.revision) { _, _ in refreshSavedVisitContext() }
        .onChange(of: status) { _, _ in
            forensics = nil
            loadingPhotos = false
            refreshSavedVisitContext()
        }
        .onChange(of: countryTabSignature) { _, _ in normalizeCountryTab() }
        .alert("See current capital weather?", isPresented: $showWeatherPermissionPrompt) {
            Button("Not now", role: .cancel) {
                recordWeatherChoice(enabled: false)
            }
            .accessibilityIdentifier("weather.prompt.notNow")
            Button("Show weather") {
                recordWeatherChoice(enabled: true)
            }
            .accessibilityIdentifier("weather.prompt.allow")
        } message: {
            Text("When you open a country, Mapsake can request current weather for its capital. Only the bundled capital coordinate is sent to Open-Meteo, never your location. You can turn this off any time in Settings.")
        }
        .navigationDestination(isPresented: $showingDays) {
            PlaceDaysView(mark: photosMark, accent: accent, country: storyCountry)
        }
        .sheet(item: $storySheet) { which in
            switch which {
            case .photos:
                PlacePhotosSheet(mark: photosMark).environment(marks).environment(appState)
            case .places:
                if case .country(let iso) = mode {
                    PlaceContainedSheet(iso: iso, status: status, accent: accent).recentChangesPresentation().environment(marks).environment(appState)
                }
            }
        }
        #if !os(tvOS) && !APPCLIP
        .sheet(isPresented: $showRating) {
            PlaceRatingView(name: title, kind: photosMark.kind, placeID: photosMark.gazetteerID ?? photosMark.id.uuidString)
                .environment(appState).environment(marks)
        }
        .toolbar {
            if [.airport, .city, .region, .country].contains(photosMark.kind) {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showRating = true } label: { Image(systemName: "star.bubble") }
                        .accessibilityLabel("Rate this place")
                        .accessibilityIdentifier("place.rating")
                }
            }
            if isMarked {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        appState.pendingNavigation = .tab(.atlas, lens: status)
                        dismiss()
                    } label: {
                        Label("Show on Atlas", systemImage: "globe.americas")
                    }
                    if photoCount > 0 {
                        Button { storySheet = .photos } label: {
                            Label("View photos", systemImage: "photo.stack")
                        }
                    }
                    if let trip = SavedTripStore.shared.trips.first(where: {
                        $0.stopIDs.contains(photosMark.id)
                    }) {
                        Button {
                            appState.pendingNavigation = .trip(trip.id)
                            dismiss()
                        } label: {
                            Label("Open trip", systemImage: "suitcase.rolling")
                        }
                    }
                    Button { editingLocationNote = true } label: {
                        Label(displayedLocationNote == nil ? "Add location note" : "Edit location note",
                              systemImage: "note.text")
                    }
                    Divider()
                    Button(role: .destructive) { confirmRemove = true } label: {
                        Label("Remove from my map", systemImage: "minus.circle")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").accessibilityLabel("More")
                }
            }
            }
        }
        .confirmationDialog("Remove from my map?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { removePlace() }
            Button("Cancel", role: .cancel) {}
        } message: {
            if status == .next {
                Text("This removes \(title) from Next. Your visited places and future photo imports stay unchanged.")
            } else {
                Text("This removes \(title) and skips it on future imports. You can add it back anytime by marking it again.")
            }
        }
        .sheet(isPresented: $editingLocationNote) {
            LocationNoteEditor(location: locationContext, fallbackNote: legacyNote)
        }
        #endif
    }

    #if !os(tvOS) && !APPCLIP
    private var markingControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Mark as").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(TravelStatus.allCases) { value in
                    let selected = marks.isMarked(place, value)
                    let color = appState.accent(for: value)
                    Button { mark(value) } label: {
                        VStack(spacing: 4) {
                            Image(systemName: selected ? "checkmark.circle.fill" : value.systemImage)
                            Text(value.localizedTitle).font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(selected ? color : .secondary)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(selected ? color.opacity(0.12) : Theme.surface,
                                    in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("place.mark.\(value.rawValue)")
                    .mapsakeSensoryFeedback(.selection, trigger: selected)
                }
            }
        }
            .alert("Could not save", isPresented: $markingFailed) { Button("OK") {} }
    }

    private func mark(_ value: TravelStatus) {
        do {
            // Selecting an existing lens shows its saved visit, rather than inventing new visit
            // evidence that could complete an undated return plan. Missing parents still fill in.
            let alreadyMarked = marks.isMarked(place, value)
            try marks.ensureMarkedAtomically(all: [place], value,
                completionDate: alreadyMarked ? nil : .now)
            guard marks.isMarked(place, value) else { return }
            let selectedID = status == value ? preferredMarkID : nil
            preferredMarkID = (marks.mark(for: place, status: value, preferredID: selectedID)
                ?? marks.mark(for: place, status: value))?.id
            status = value
            Log.atlas.info("Place story selected \(place.kind.rawValue, privacy: .public) \(place.rawID, privacy: .public) as \(value.rawValue, privacy: .public)")
        } catch {
            markingFailed = true
            Log.marks.error("Place story marking failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    #endif

    private var stampsSupported: Bool {
        #if !os(tvOS) && !APPCLIP
        true
        #else
        false
        #endif
    }

    private var countryTabSignature: String {
        "\(status.rawValue)|\(isMarked)|\(appState.wikiInfoEnabled)|\(appState.oecInfoEnabled)|\(stampsSupported)"
    }

    private var availableCountryTabs: [CountryStoryTab] {
        CountryStoryTabPolicy.available(
            isMarked: isMarked,
            wikipediaEnabled: appState.wikiInfoEnabled,
            oecEnabled: appState.oecInfoEnabled,
            stampsSupported: stampsSupported)
    }

    private func normalizeCountryTab() {
        guard isCountryDetail else { return }
        let tabs = availableCountryTabs
        if !tabs.contains(selectedCountryTab) {
            selectedCountryTab = tabs.first ?? .travel
        }
    }

    private var countryTabs: some View {
        Picker("Country details", selection: $selectedCountryTab) {
            ForEach(availableCountryTabs) { tab in
                Label(tab.title, systemImage: tab.icon).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("country.tabs")
    }

    @ViewBuilder
    private var countryTabContent: some View {
        switch selectedCountryTab {
        case .logged:
            if isMarked {
                statRow
                metaLine
                SavedTripVisitLabels(visits: countryTripVisits, maximumDisplayed: nil)
                #if !os(tvOS) && !APPCLIP
                PlaceHistorySection(place: place)
                #endif
                if let note = displayedLocationNote { noteCard(note) }
                if let iso = countryISO2 { countryBody(iso) }
            }
        case .stamps:
            #if !os(tvOS) && !APPCLIP
            if let iso = countryISO2 { CountryStampsSection(countryISO2: iso) }
            #endif
        case .travel:
            #if !os(tvOS) && !APPCLIP
            ContextualTravelTools(place: place, date: actualMark?.startDate ?? .now)
            #endif
            if appState.weatherInfoEnabled, let iso = countryISO2 {
                CapitalWeatherPanel(countryISO2: iso, accent: accent)
            }
            if let iso = countryISO2 {
                CountryTravelFactsPanel(countryISO2: iso, accent: accent)
            }
        case .info:
            if appState.wikiInfoEnabled {
                WikiInfoPanel(title: title, countryISO2: economicCountryISO2, accent: accent)
            }
            if appState.oecInfoEnabled, let iso = economicCountryISO2, !iso.isEmpty {
                OECInfoPanel(countryISO2: iso, accent: accent)
            }
        }
    }

    private func recordWeatherChoice(enabled: Bool) {
        appState.weatherInfoEnabled = enabled
        appState.weatherInfoAsked = true
        appState.weatherAutoPromptVersion = CapitalWeatherPromptPolicy.currentVersion
        Log.atlas.info("Capital weather prompt choice: enabled=\(enabled, privacy: .public)")
    }

    #if !os(tvOS) && !APPCLIP
    /// Remove the place this story is about, durably: deleting also excludes it so a photo rebuild,
    /// background sync, or CloudKit restore can't bring it back. Then pop back to the list.
    private func removePlace() {
        switch mode {
        case .place:
            if let mark = actualMark { marks.delete(mark) }
        case .country(let iso):
            marks.removeCountry(iso2: iso, name: title, status: status)
        }
        dismiss()
    }
    #endif

    // MARK: Hero

    /// A bundled, read-only country crop keeps place details visually rich without constructing a
    /// second live MapKit/Metal renderer above the Atlas. The build-87 capture showed that overlap
    /// adding hundreds of MB and a 1.6-second main-thread stall when a country opened.
    private var heroColors: [String: Color] {
        countryISO2.map { [$0: accent] } ?? [:]
    }
    private var heroBounds: MapBounds? {
        guard let iso = countryISO2 else { return nil }
        return PlaceStoryMapFocus.bounds(countryISO2: iso)
    }

    /// Off-the-beaten-path tier for this place (city/country level), if known.
    private var rarityTier: RarityTier? {
        switch mode {
        case .place: return actualMark.flatMap { Rarity.tier(for: $0) }
        case .country(let iso): return GazetteerService.shared.rarity(forCountry: iso).map(RarityTier.init)
        }
    }

    private var hero: some View {
        let focus = PlaceStoryMapFocus(place: place)
        return ZStack(alignment: .bottomLeading) {
            WorldMapCanvas(
                visited: Set(countryISO2.map { [$0] } ?? []),
                land: Color(white: 0.22), visitedColor: accent,
                background: Color(red: 0.035, green: 0.075, blue: 0.13),
                colors: focus.regionCode == nil ? heroColors : heroColors.mapValues { $0.opacity(0.28) },
                stateColors: focus.regionCode.map { [$0: accent] },
                friendPins: focus.coordinate.map {
                    [MapPin(id: place.id, coordinate: $0, name: title, tint: .red)]
                } ?? [], cropBounds: heroBounds)
                .frame(height: 260)
                .accessibilityLabel(Text(place.localizedName))
                .accessibilityIdentifier("place.contextMap")
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .allowsHitTesting(false)
            HStack(spacing: 12) {
                if let iso = countryISO2 { Text(countryFlag(iso)).font(.system(size: 36)) }
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.title2.weight(.bold)).foregroundStyle(.white).lineLimit(2)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.subheadline).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                    }
                    HStack(spacing: 8) {
                        if isMarked { LensChip(status: status, color: accent) }
                        if let tier = rarityTier { RarityChip(tier: tier) }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .allowsHitTesting(false)
        }
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.1)))
        .onAppear {
            Log.atlas.debug("Place context map: \(place.kind.rawValue, privacy: .public), region=\(focus.regionCode != nil), pin=\(focus.coordinate != nil)")
        }
    }

    // MARK: Stats

    private var statRow: some View {
        // Bind once: each computed property is a full mark scan in country mode, and the doubled
        // accesses below ran them twice per render.
        let photos = photoCount
        let dayCount = days
        return HStack(spacing: 10) {
            Button { storySheet = .photos } label: {
                StatTile(value: "\(photos)", label: photos == 1 ? "Photo" : "Photos", icon: "photo.fill", accent: accent, tappable: photos > 0)
            }
            .buttonStyle(.plain)
            .disabled(photos == 0)
            Button { showingDays = true } label: {
                StatTile(value: "\(dayCount)", label: dayCount == 1 ? "Day" : "Days", icon: "calendar", accent: accent, tappable: isMarked)
            }
            .buttonStyle(.plain)
            .disabled(!isMarked)
            .accessibilityLabel(Text("\(dayCount) days"))
            .accessibilityIdentifier("place.days")
            if case .country(let iso) = mode {
                let places = containedPlaces(iso).count
                Button { storySheet = .places } label: {
                    StatTile(value: "\(places)", label: places == 1 ? "Place" : "Places", icon: "mappin", accent: accent, tappable: places > 0)
                }
                .buttonStyle(.plain)
                .disabled(places == 0)
            }
        }
    }

    @ViewBuilder
    private var metaLine: some View {
        HStack(spacing: 6) {
            if let range = dateRangeText { InfoChip(icon: "clock", text: range) }
            if case .place = mode, let m = actualMark { InfoChip(icon: m.source.browserIcon, text: String(localized: "Added via \(m.source.browserLabel)")) }
            Spacer(minLength: 0)
        }
    }

    // MARK: Leaf (city / region / airport)

    @ViewBuilder
    private func leafBody(_ m: PlaceMark) -> some View {
        photosSection(m)
    }

    private func noteCard(_ note: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Your note", systemImage: "text.quote").font(.subheadline.weight(.semibold)).foregroundStyle(accent)
            Text(note).font(.body).foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    @ViewBuilder
    private func photosSection(_ m: PlaceMark) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Photos from here", systemImage: "photo.stack").font(.headline)
                Spacer()
                if let f = forensics, !f.photos.isEmpty { Text("\(f.photos.count)").font(.headline).foregroundStyle(accent) }
            }

            if loadingPhotos {
                HStack { Spacer(); ProgressView(); Spacer() }.padding(.vertical, 24)
            } else if let f = forensics, !f.photos.isEmpty {
                let shown = Array(f.photos.prefix(60))
                PhotoGrid(assetIDs: shown.map(\.assetID),
                          metas: Dictionary(uniqueKeysWithValues: shown.map { ($0.assetID, $0.meta) }),
                          placeName: m.name, locationContext: PhotoLocationContext(mark: m),
                          thumbSize: 84, spacing: 8)
                if f.photos.count > 60 {
                    Text("Showing the 60 most recent of \(f.photos.count).").font(.caption).foregroundStyle(.secondary)
                }
                if !f.deviceBreakdown.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(f.deviceBreakdown, id: \.device) { d in
                                InfoChip(icon: "camera.fill", text: "\(d.device) · \(d.count)")
                            }
                        }
                    }
                }
                let flags = forensicFlags(f)
                if !flags.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(flags, id: \.self) { Text($0).font(.caption2).foregroundStyle(.tertiary) }
                        Spacer(minLength: 0)
                    }
                }
            } else {
                emptyPhotos(m)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .animation(.easeInOut(duration: 0.25), value: loadingPhotos)
        .task(id: m.id) { await loadForensics(m) }
    }

    private func forensicFlags(_ f: LocaleForensicsResult) -> [String] {
        var out: [String] = []
        if f.screenshots > 0 { out.append(String(localized: "\(f.screenshots) screenshots")) }
        if f.edited > 0 { out.append(String(localized: "\(f.edited) edited")) }
        if f.withAltitude > 0 { out.append(String(localized: "\(f.withAltitude) with altitude")) }
        return out
    }

    private func emptyPhotos(_ m: PlaceMark) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "photo.badge.plus").font(.title).foregroundStyle(.secondary)
            Text(m.source == .manual
                 ? String(localized: "Marked by hand")
                 : String(localized: "No photos linked"))
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            Text(m.source == .manual
                 ? String(localized: "You added this place yourself. Import your photos to see what you captured here.")
                 : String(localized: "We don't have any photos linked to this place."))
                .font(.caption).foregroundStyle(.tertiary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 18)
    }

    private func loadForensics(_ m: PlaceMark) async {
        forensics = nil
        loadingPhotos = false
        // A photo-sourced place ALWAYS scans: its stored photoCount can be stale (a phantom 0), and the
        // forensic scan is the source of truth for which photos are here, so a place a photo created can
        // never claim "no photos linked" while its photos still exist. Skip only places no photo could
        // contribute to (manual / file-imported marks with no count).
        guard m.photoCount > 0 || m.source == .photo else {
            forensics = LocaleForensicsResult(mark: m, photos: [], candidatesScanned: 0, capped: false)
            return
        }
        let identity = m.id
        loadingPhotos = true
        await Task.yield()   // let the spinner paint before the (main-actor) scan
        guard !Task.isCancelled, actualMark?.id == identity else { return }
        let result = await LocaleForensics.contributors(to: m)
        guard !Task.isCancelled, actualMark?.id == identity else { return }
        forensics = result
        loadingPhotos = false
        Log.imports.info("Place story forensics: \(m.name, privacy: .public) → \(result.photos.count) photos")
    }

    // MARK: Country

    @ViewBuilder
    private func countryBody(_ iso: String) -> some View {
        let inside = containedPlaces(iso)
        if inside.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "flag.fill").font(.title).foregroundStyle(.secondary)
                Text("No cities, regions, or airports marked here yet")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 24)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        } else {
            ForEach([PlaceKind.region, .city, .airport], id: \.self) { k in
                let group = inside.filter { $0.kind == k }.sorted { $0.photoCount > $1.photoCount }
                if !group.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(k.pluralTitle).font(.headline).foregroundStyle(.secondary)
                        ForEach(group, id: \.id) { m in
                            NavigationLink(value: PlacesNav.mark(m)) {
                                PlaceRow(mark: m, accent: accent, tripVisits: savedVisitContext[m.id] ?? [])
                            }
                                .buttonStyle(.pressable)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func containedPlaces(_ iso: String) -> [PlaceMark] {
        marks.marks(status: status).filter {
            ($0.countryISO2.map(normalizedISO2(_:)) ?? "") == iso
            && ($0.kind == .region || $0.kind == .city || $0.kind == .airport)
        }
    }

    private func refreshSavedVisitContext() {
        savedVisitContext = SavedTripVisitProjection.byMarkID(marks: marks.marks, savedTrips: savedTrips.trips)
        var byTrip: [UUID: SavedTripVisitProjection.Visit] = [:]
        if let countryISO2 {
            for mark in marks.marks where mark.status == status
                && CanonicalPlaceResolver.effectiveCountryISO2(mark) == countryISO2 {
                for visit in savedVisitContext[mark.id] ?? [] { byTrip[visit.tripID] = visit }
            }
        }
        countryTripVisits = byTrip.values.sorted { $0.start > $1.start }
    }

    // MARK: Aggregates

    private var storyCountry: String? {
        if case .country(let iso) = mode { return iso }
        return isCountryDetail ? countryISO2 : nil
    }

    private func countryMarks(_ iso: String) -> [PlaceMark] {
        marks.marks(status: status).filter { CanonicalPlaceResolver.effectiveCountryISO2($0) == iso }
    }

    private var photoCount: Int {
        switch mode {
        // Prefer the live forensic count once loaded so the headline matches the photos actually
        // shown below (a stale denormalized count would read "3" over an empty grid).
        case .place: forensics?.photos.count ?? actualMark?.photoCount ?? 0
        case .country(let iso): countryMarks(iso).reduce(0) { $0 + $1.photoCount }
        }
    }

    private var days: Int {
        if let iso = storyCountry { return VisitDuration.country(countryMarks(iso)).total }
        guard let actualMark else { return 0 }
        return VisitDuration.visits(marks.visits(to: actualMark)).total
    }

    private var dateRangeText: String? {
        switch mode {
        case .place: return actualMark.flatMap { PlacesDateRange.string($0.startDate, $0.endDate) }
        case .country(let iso):
            let ms = countryMarks(iso)
            return PlacesDateRange.string(ms.compactMap { $0.startDate }.min(),
                                          ms.compactMap { $0.endDate ?? $0.startDate }.max())
        }
    }
}
