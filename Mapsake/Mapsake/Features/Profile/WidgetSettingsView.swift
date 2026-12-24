//
//  WidgetSettingsView.swift
//  Mapsake
//
//  In-app previews and local presentation controls for every Mapsake widget family.
//

import SwiftUI
import OSLog

private enum MapsakeWidgetKind: String, CaseIterable, Identifiable {
    case mapStats
    case nextDestination
    case travelClock
    case achievements
    case travelStats

    var id: String { rawValue }
    var title: String {
        switch self {
        case .mapStats: String(localized: "Map and Stats")
        case .nextDestination: String(localized: "Next Destination")
        case .travelClock: String(localized: "Travel World Clock")
        case .achievements: String(localized: "Achievements")
        case .travelStats: String(localized: "Travel Stats")
        }
    }
    var detail: String {
        switch self {
        case .mapStats: String(localized: "Map balance, colors, and text")
        case .nextDestination: String(localized: "Map, travel essentials, colors, and layout")
        case .travelClock: String(localized: "Places, time controls, colors, and clock layout")
        case .achievements: String(localized: "Progress, recent awards, and colors")
        case .travelStats: String(localized: "Lock Screen emphasis and colors")
        }
    }
    var icon: String {
        switch self {
        case .mapStats: "map.fill"
        case .nextDestination: "sparkles"
        case .travelClock: "clock.badge.fill"
        case .achievements: "rosette"
        case .travelStats: "chart.bar.fill"
        }
    }
}

struct WidgetSettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @State private var preferences = WidgetCustomizationStore.load()
    @State private var lastLoadedPreferences = WidgetCustomizationStore.load()
    @State private var widgetExportTask: Task<Void, Never>?

    var body: some View {
        List {
            Section {
                ForEach(MapsakeWidgetKind.allCases) { kind in
                    NavigationLink {
                        if kind == .travelClock {
                            TravelClockWidgetSettingsView(
                                style: styleBinding(kind),
                                selectedPlaceIDs: $preferences.travelClockPlaceIDs,
                                placeOrder: $preferences.travelClockPlaceOrder,
                                candidates: TravelClockWidgetProjection.snapshotCandidates(
                                    from: marks.marks,
                                    preferredIDs: preferences.travelClockPlaceIDs))
                        } else {
                            WidgetStyleSettingsView(kind: kind, style: styleBinding(kind))
                        }
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(kind.title)
                                Text(kind.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: kind.icon).foregroundStyle(appState.accent)
                        }
                    }
                    .accessibilityIdentifier("widget.settings.row.\(kind.rawValue)")
                }
            } footer: {
                Text("Widget settings change only presentation. Your places, photos, trips, and stamps are never edited.")
            }
        }
        .navigationTitle("Widgets")
        .navigationBarTitleDisplayMode(.inline)
        .frameContext("widgetSettings")
        .onReceive(NotificationCenter.default.publisher(for: .configurationSyncDidApply)) { _ in
            // A cloud update must not discard an edit in the currently open settings form.
            if preferences == lastLoadedPreferences {
                preferences = WidgetCustomizationStore.load()
                lastLoadedPreferences = preferences
            }
        }
        .onDisappear {
            preferences.normalize()
            guard preferences != WidgetCustomizationStore.load() else { return }
            WidgetCustomizationStore.save(preferences)
            lastLoadedPreferences = preferences
            ConfigurationSyncSignal.changed()
            // If iOS suspends/terminates the asynchronous refresh, the next launch must rebuild
            // the disposable export. The saved customization itself is already durable.
            UserDefaults.standard.removeObject(forKey: "export.lastSignature")
            refreshWidgetSnapshot()
            Log.app.info("Saved widget presentation settings")
        }
    }

    private func refreshWidgetSnapshot() {
        widgetExportTask?.cancel()
        widgetExportTask = Task { @MainActor in
            // Match RootView's export pipeline: large photo projections must not run inside
            // the navigation callback. Only Sendable, disposable values cross executors.
            let photoRevision = PhotoMetadataStore.projectionFingerprint
            let photoAssets = await Task.detached(priority: .utility) {
                PhotoMetadataStore.sharedViewableSpots().map {
                    TripPhotoAsset(id: $0.id, date: $0.meta.date)
                }
            }.value
            guard !Task.isCancelled,
                  photoRevision == PhotoMetadataStore.projectionFingerprint else { return }
            let marksRevision = marks.revision
            let savedTrips = SavedTripStore.shared.trips
            let projected = CrossPlatformExperienceProjection.phoneSnapshot(
                from: marks.marks, savedTrips: savedTrips)
            let companion = await Task.detached(priority: .utility) {
                projected.countingPhotos(photoAssets)
            }.value
            guard !Task.isCancelled, marksRevision == marks.revision,
                  savedTrips == SavedTripStore.shared.trips,
                  photoRevision == PhotoMetadataStore.projectionFingerprint else { return }
            WidgetExport.update(
                marks: marks, appState: appState, companion: companion)
        }
    }

    private func styleBinding(_ kind: MapsakeWidgetKind) -> Binding<WidgetStylePreference> {
        switch kind {
        case .mapStats: $preferences.mapStats
        case .nextDestination: $preferences.nextDestination
        case .travelClock: $preferences.travelClock
        case .achievements: $preferences.achievements
        case .travelStats: $preferences.travelStats
        }
    }
}

private struct WidgetStyleSettingsView: View {
    let kind: MapsakeWidgetKind
    @Binding var style: WidgetStylePreference

    var body: some View {
        Form {
            Section("Preview") {
                WidgetSettingsPreview(kind: kind, style: style, cities: [])
                    .frame(height: kind == .travelStats ? 105 : 190)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            if kind == .mapStats {
                Section {
                    Toggle("Show state and region detail", isOn: $style.showsRegionalDetail)
                        .accessibilityIdentifier("widget.settings.regionalDetail")
                } header: {
                    Text("Map detail")
                } footer: {
                    Text("Off keeps visited countries easy to recognize on small maps. Turn it on to add state and province fills and outlines.")
                }
            }
            WidgetStyleControls(style: $style, includesLandColor: kind == .mapStats)
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct TravelClockWidgetSettingsView: View {
    @Binding var style: WidgetStylePreference
    @Binding var selectedPlaceIDs: [String]
    @Binding var placeOrder: WidgetClockPlaceOrder
    let candidates: [WidgetClockCity]
    @State private var sessionCatalogCities: [WidgetClockCity] = []

    private var allCandidates: [WidgetClockCity] {
        var seen = Set<String>()
        return (candidates + sessionCatalogCities).filter { seen.insert($0.id).inserted }
    }

    private var previewCities: [WidgetClockCity] {
        TravelClockWidgetProjection.selection(
            from: allCandidates, preferredIDs: selectedPlaceIDs,
            at: Date(timeIntervalSince1970: 1_786_795_200), placeOrder: placeOrder)
    }

    private var availableSelectionCount: Int {
        let available = Set(allCandidates.map(\.id))
        return Set(selectedPlaceIDs).intersection(available).count
    }

    private var unavailableSelectionCount: Int {
        max(0, Set(selectedPlaceIDs).count - availableSelectionCount)
    }

    var body: some View {
        Form {
            Section("Preview") {
                WidgetSettingsPreview(
                    kind: .travelClock, style: style, cities: previewCities)
                    .frame(height: 190)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section {
                NavigationLink {
                    WidgetClockPlaceSelectionView(
                        candidates: candidates,
                        selectedIDs: $selectedPlaceIDs,
                        sessionCatalogCities: $sessionCatalogCities)
                } label: {
                    HStack {
                        Label("Cities and countries", systemImage: "mappin.and.ellipse")
                        Spacer()
                        Text(verbatim: selectionCountText)
                            .accessibilityIdentifier("widget.clockPlaces.count")
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("widget.clockPlaces.open")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Medium widgets show up to three places. Large widgets and Apple Watch show up to six. You can choose more, and Mapsake rotates the remaining places.")
                    if unavailableSelectionCount > 0 {
                        Text("Some saved choices are temporarily unavailable. Mapsake keeps them instead of deleting your preference.")
                    }
                }
            }
            Section {
                Picker("Clock order", selection: $placeOrder) {
                    ForEach(WidgetClockPlaceOrder.allCases) { order in
                        Text(order.title).tag(order)
                    }
                }
                .accessibilityIdentifier("widget.clock.placeOrder")
                Toggle("Show time controls", isOn: $style.showsTimeControls)
                    .accessibilityIdentifier("widget.clock.showTimeControls")
                Toggle("Show progress badge", isOn: $style.showsProgressBadge)
                    .accessibilityIdentifier("widget.clock.showProgressBadge")
            } header: {
                Text("Layout")
            } footer: {
                Text("West to east reads across the top row and then the bottom row like a map. Chosen order keeps the order from your selection list. Time controls compare every clock at the same future hour.")
            }
            WidgetStyleControls(style: $style, includesLandColor: true)
        }
        .navigationTitle("Travel World Clock")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var selectionCountText: String {
        guard !selectedPlaceIDs.isEmpty else { return String(localized: "Automatic") }
        if unavailableSelectionCount > 0 {
            return "\(availableSelectionCount)/\(Set(selectedPlaceIDs).count)"
        }
        return "\(availableSelectionCount)"
    }
}

private struct WidgetStyleControls: View {
    @Binding var style: WidgetStylePreference
    let includesLandColor: Bool

    var body: some View {
        Section("Layout") {
            Picker("Emphasis", selection: $style.layout) {
                ForEach(WidgetPresentationLayout.allCases) { layout in
                    Text(layout.title).tag(layout)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("widget.settings.layout")
        }
        Section("Colors") {
            widgetColorPicker("Background top", keyPath: \.backgroundTop)
            widgetColorPicker("Background bottom", keyPath: \.backgroundBottom)
            if includesLandColor {
                widgetColorPicker("Unvisited land", keyPath: \.unvisitedLand)
            }
            widgetColorPicker("Accent", keyPath: \.accent)
            widgetColorPicker("Text", keyPath: \.text)
        }
    }

    private func widgetColorPicker(
        _ title: LocalizedStringKey,
        keyPath: WritableKeyPath<WidgetStylePreference, String>
    ) -> some View {
        ColorPicker(title, selection: Binding(
            get: { Color(hexRGBA: style[keyPath: keyPath]) ?? .orange },
            set: { style[keyPath: keyPath] = $0.hexRGBA }
        ), supportsOpacity: false)
    }
}

private struct WidgetClockPlaceSelectionView: View {
    let candidates: [WidgetClockCity]
    @Binding var selectedIDs: [String]
    @Binding var sessionCatalogCities: [WidgetClockCity]
    @State private var query = ""
    @State private var showAllCities = false
    @State private var catalogCities: [WidgetClockCity] = []
    @State private var catalogCityTotal = 0
    @State private var loadingCatalog = false
    @FocusState private var searchIsFocused: Bool
    @Environment(\.locale) private var locale
    @Environment(\.dismissSearch) private var dismissSearch
    @Environment(\.dismiss) private var dismiss

    private static let pageSize = 250

    private var combinedCandidates: [WidgetClockCity] {
        var seen = Set<String>()
        return (candidates + sessionCatalogCities + catalogCities).filter {
            seen.insert($0.id).inserted
        }
    }

    private var filtered: [WidgetClockCity] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return combinedCandidates }
        return combinedCandidates.filter {
            $0.name.localizedCaseInsensitiveContains(needle)
                || $0.countryISO2.localizedCaseInsensitiveContains(needle)
                || (locale.localizedString(forRegionCode: $0.countryISO2)?
                    .localizedCaseInsensitiveContains(needle) == true)
        }
    }

    var body: some View {
        List {
            Section {
                Button("Done") { dismiss() }
                    .accessibilityIdentifier("widget.clockPlaces.done")
                Button("Use automatic rotation") { selectedIDs = [] }
                    .accessibilityIdentifier("widget.clockPlaces.automatic")
                Toggle("Show all offline cities", isOn: $showAllCities)
                    .accessibilityIdentifier("widget.clockPlaces.showAllCities")
            } footer: {
                Text("Selected places keep this order. Missing places are skipped safely without changing your atlas.")
            }
            placeSection("Countries", values: filtered.filter { $0.id.hasPrefix("country:") })
            placeSection("Cities", values: filtered.filter { !$0.id.hasPrefix("country:") })
            if showAllCities && query.isEmpty && catalogCities.count < catalogCityTotal {
                Section {
                    Button {
                        Task { await loadNextCatalogPage() }
                    } label: {
                        HStack {
                            Spacer()
                            if loadingCatalog { ProgressView().controlSize(.small) }
                            Text("Load more cities")
                            Spacer()
                        }
                    }
                    .disabled(loadingCatalog)
                    .accessibilityIdentifier("widget.clockPlaces.loadMore")
                } footer: {
                    Text("Search reaches every city in Mapsake's offline world clock catalog without loading them all at once.")
                }
            }
        }
        .navigationTitle("Clock Places")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "City or country")
        .searchFocused($searchIsFocused)
        .task(id: CatalogLoadKey(showAllCities: showAllCities, query: query)) {
            await loadCatalog()
        }
    }

    @ViewBuilder
    private func placeSection(_ title: LocalizedStringKey, values: [WidgetClockCity]) -> some View {
        if !values.isEmpty {
            Section(title) {
                ForEach(values, id: \.id) { city in
                    Button { toggle(city) } label: {
                        HStack(spacing: 12) {
                            Text(verbatim: countryFlag(city.countryISO2)).font(.title3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: city.name).foregroundStyle(.primary)
                                Text(verbatim: city.countryISO2)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let index = selectedIDs.firstIndex(of: city.id) {
                                Text("\(index + 1)").font(.caption.bold())
                                    .frame(width: 24, height: 24)
                                    .background(.tint, in: Circle()).foregroundStyle(.white)
                            } else {
                                Image(systemName: "circle").foregroundStyle(.tertiary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("widget.clockPlace.\(city.id)")
                }
            }
        }
    }

    private func toggle(_ city: WidgetClockCity) {
        if let index = selectedIDs.firstIndex(of: city.id) {
            selectedIDs.remove(at: index)
        } else {
            selectedIDs.append(city.id)
            if !city.id.hasPrefix("country:"),
               !candidates.contains(where: { $0.id == city.id }),
               !sessionCatalogCities.contains(where: { $0.id == city.id }) {
                sessionCatalogCities.append(city)
            }
        }
        searchIsFocused = false
        query = ""
        dismissSearch()
    }

    private func loadCatalog() async {
        guard showAllCities else {
            catalogCities = []
            catalogCityTotal = 0
            loadingCatalog = false
            return
        }
        loadingCatalog = true
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !needle.isEmpty {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
        }
        let result = await Task.detached(priority: .userInitiated) {
            let rows: [GazetteerClockCity]
            let total: Int
            if needle.isEmpty {
                rows = GazetteerService.shared.clockCities(limit: Self.pageSize)
                total = GazetteerService.shared.clockCityCount()
            } else {
                rows = GazetteerService.shared.searchClockCities(needle, limit: 250)
                total = 0
            }
            return (TravelClockWidgetProjection.catalogCandidates(rows), total)
        }.value
        guard !Task.isCancelled else { return }
        catalogCities = result.0
        catalogCityTotal = result.1
        loadingCatalog = false
    }

    private func loadNextCatalogPage() async {
        guard !loadingCatalog, query.isEmpty else { return }
        loadingCatalog = true
        let offset = catalogCities.count
        let rows = await Task.detached(priority: .userInitiated) {
            GazetteerService.shared.clockCities(limit: Self.pageSize, offset: offset)
        }.value
        guard !Task.isCancelled else { return }
        catalogCities.append(contentsOf: TravelClockWidgetProjection.catalogCandidates(rows))
        loadingCatalog = false
    }

    private struct CatalogLoadKey: Hashable {
        let showAllCities: Bool
        let query: String
    }
}

private struct WidgetSettingsPreview: View {
    let kind: MapsakeWidgetKind
    let style: WidgetStylePreference
    let cities: [WidgetClockCity]

    private var accent: Color { Color(hexRGBA: style.accent) ?? .orange }
    private var textColor: Color { Color(hexRGBA: style.text) ?? .white }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hexRGBA: style.backgroundTop) ?? .blue,
                         Color(hexRGBA: style.backgroundBottom) ?? .black],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            previewContent.padding(16)
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.12)))
        .padding(.horizontal)
        .accessibilityIdentifier("widget.settings.preview.\(kind.rawValue)")
    }

    @ViewBuilder
    private var previewContent: some View {
        switch kind {
        case .mapStats:
            HStack {
                Image(systemName: "globe.americas.fill")
                    .resizable().scaledToFit()
                    .foregroundStyle(Color(hexRGBA: style.unvisitedLand) ?? .gray)
                VStack(alignment: .trailing) {
                    Text(verbatim: "34%").font(.largeTitle.bold()).foregroundStyle(accent)
                    Text("67 Countries").foregroundStyle(textColor)
                }
            }
        case .nextDestination:
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("🇩🇪 Germany")
                        .font(.headline).foregroundStyle(textColor)
                    Spacer()
                    Image(systemName: "chevron.left")
                    Text(verbatim: "1 of 3").font(.caption.bold())
                    Image(systemName: "chevron.right")
                }
                HStack(spacing: 12) {
                    Image(systemName: "map.fill")
                        .resizable().scaledToFit().foregroundStyle(accent.opacity(0.85))
                        .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 5) {
                        previewFact("building.columns.fill", "Berlin")
                        previewFact("clock.fill", "12:34")
                        previewFact("banknote.fill", "EUR")
                        previewFact("powerplug.fill", "C, F")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .foregroundStyle(textColor)
        case .travelClock:
            VStack(spacing: 8) {
                if style.showsTimeControls {
                    HStack(spacing: 4) {
                        Text(verbatim: "11:56")
                        ForEach(12..<16, id: \.self) { hour in
                            Text(verbatim: "\(hour)")
                        }
                    }
                    .font(.system(size: 8, weight: .bold, design: .rounded))
                    .foregroundStyle(textColor)
                    .frame(maxWidth: .infinity)
                }
                Image(systemName: "globe.americas.fill")
                    .font(.system(size: style.showsProgressBadge ? 46 : 58))
                    .foregroundStyle(Color(hexRGBA: style.unvisitedLand) ?? accent.opacity(0.75))
                let displayed = cities.isEmpty ? sampleCities : cities
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: 6),
                        count: min(3, max(1, displayed.count))),
                    spacing: 6
                ) {
                    ForEach(displayed, id: \.id) { city in
                        VStack(spacing: 1) {
                            Text(verbatim: "\(countryFlag(city.countryISO2)) \(city.abbreviation)")
                                .font(.caption2.bold())
                            Text(verbatim: "12:34").font(.caption.bold()).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity).foregroundStyle(textColor)
                        .padding(6).background(.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                if style.showsProgressBadge {
                    Text("34% · 67 Countries")
                        .font(.caption2.bold()).foregroundStyle(textColor)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.black.opacity(0.45), in: Capsule())
                }
            }
        case .achievements:
            VStack(spacing: 10) {
                Image(systemName: "rosette").font(.system(size: 50)).foregroundStyle(accent)
                Text("28 of 54 unlocked").font(.headline).foregroundStyle(textColor)
            }
        case .travelStats:
            HStack {
                Image(systemName: "globe.americas.fill").foregroundStyle(accent)
                Text("Visited 67/195").font(.headline).foregroundStyle(textColor)
                Spacer()
                Text(verbatim: "34%").font(.title2.bold()).foregroundStyle(accent)
            }
        }
    }

    private func previewFact(_ icon: String, _ value: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.caption2).foregroundStyle(accent)
            Text(verbatim: value).font(.caption.bold()).lineLimit(1)
        }
    }

    private var sampleCities: [WidgetClockCity] {
        [
            WidgetClockCity(id: "preview-1", name: "Berlin", abbreviation: "BER", countryISO2: "DE", timeZoneIdentifier: "Europe/Berlin", latitude: 52.5, longitude: 13.4),
            WidgetClockCity(id: "preview-2", name: "Toronto", abbreviation: "TOR", countryISO2: "CA", timeZoneIdentifier: "America/Toronto", latitude: 43.7, longitude: -79.4),
            WidgetClockCity(id: "preview-3", name: "Tokyo", abbreviation: "TOK", countryISO2: "JP", timeZoneIdentifier: "Asia/Tokyo", latitude: 35.7, longitude: 139.7),
            WidgetClockCity(id: "preview-4", name: "Sydney", abbreviation: "SYD", countryISO2: "AU", timeZoneIdentifier: "Australia/Sydney", latitude: -33.9, longitude: 151.2),
            WidgetClockCity(id: "preview-5", name: "New York", abbreviation: "NYC", countryISO2: "US", timeZoneIdentifier: "America/New_York", latitude: 40.7, longitude: -74.0),
            WidgetClockCity(id: "preview-6", name: "Cape Town", abbreviation: "CPT", countryISO2: "ZA", timeZoneIdentifier: "Africa/Johannesburg", latitude: -33.9, longitude: 18.4),
        ]
    }
}
