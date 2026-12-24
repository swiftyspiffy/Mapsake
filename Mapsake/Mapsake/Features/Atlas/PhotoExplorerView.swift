//
//  PhotoExplorerView.swift
//  Mapsake
//
//  A private, on-device explorer over every indexed photo field: location, user notes/favorites,
//  camera, date, source, elevation, speed, screenshots, and edits.
//

import SwiftUI
import Observation
import OSLog

@MainActor
@Observable
final class PhotoExplorerModel {
    private(set) var records: [PhotoSearchRecord] = []
    private(set) var results: [PhotoSearchRecord] = []
    private(set) var cameras: [String] = []
    private(set) var tags: [String] = []
    private(set) var collections: [PhotoSmartCollection] = []
    private(set) var loading = false
    private(set) var effectiveQuery = ""
    private(set) var queryCorrection: PhotoQueryCorrection?
    private(set) var understandingQuery = false
    private(set) var usedOnDeviceModel = false
    var query = ""
    var filters = PhotoSearchFilters()
    var selectedCollection: PhotoSmartCollection?

    private var loadTask: Task<Void, Never>?
    private var filterTask: Task<Void, Never>?
    private var intelligenceTask: Task<Void, Never>?
    private var vocabulary = PhotoQueryVocabulary()
    private var interpretedQuery: PhotoNaturalLanguageQuery?
    private var suppressedCorrectionQuery: String?
    @ObservationIgnored private let queryNormalizer = PhotoQueryNormalizer.shared

    var totalCount: Int { records.count }

    func load() {
        loadTask?.cancel()
        filterTask?.cancel()
        loading = true
        let userData = PhotoLibraryUserStore.shared.backupSnapshot
        loadTask = Task {
            let payload = await Task.detached(priority: .userInitiated) {
                let records = PhotoSearchIndexStore.records(userData: userData)
                    .filter { PhotoAccessSnapshotStore.allows($0.id) }
                let collections = Log.measure("photoExplorer.collections") {
                    PhotoSmartCollectionEngine.build(records)
                }
                let vocabulary = Log.measure("photoExplorer.query.vocabulary") {
                    PhotoQueryVocabulary(records: records)
                }
                return (records, collections, vocabulary)
            }.value
            guard !Task.isCancelled else { return }
            let built = payload.0
            records = built
            collections = payload.1
            vocabulary = payload.2
            cameras = Set(built.map { $0.meta.device ?? PhotoMetadataStore.unknownDevice })
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            tags = Set(built.flatMap(\.tags))
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            loading = false
            applyFilters(immediately: true)
        }
    }

    func applyFilters(immediately: Bool = false) {
        filterTask?.cancel()
        let source = records
        let rawQuery = self.query
        let correction = suppressedCorrectionQuery == rawQuery
            ? PhotoQueryCorrection(originalQuery: rawQuery, correctedQuery: rawQuery, changes: [])
            : Log.measure("photoExplorer.query.normalize") {
                queryNormalizer.normalize(rawQuery, vocabulary: vocabulary)
            }
        queryCorrection = correction.changed ? correction : nil
        effectiveQuery = correction.correctedQuery
        let query = effectiveQuery
        let filters = filters
        let collection = selectedCollection
        let interpretation = interpretedQuery
        filterTask = Task {
            if !immediately { try? await Task.sleep(for: .milliseconds(140)) }
            guard !Task.isCancelled else { return }
            let filtered = await Task.detached(priority: .userInitiated) {
                Log.measure("photoExplorer.search") {
                    let collectionRecords = collection.map { selected in
                        source.filter(selected.matches)
                    } ?? source
                    return PhotoSearchEngine.filter(collectionRecords, query: query, filters: filters,
                                                    interpretedQuery: interpretation)
                }
            }.value
            guard !Task.isCancelled else { return }
            results = filtered
        }
    }

    func apply(query: String, filters: PhotoSearchFilters) {
        self.query = query
        self.filters = filters
        selectedCollection = nil
        clearInterpretation()
        applyFilters(immediately: true)
    }

    func queryDidChange() {
        intelligenceTask?.cancel()
        understandingQuery = false
        clearInterpretation()
        if suppressedCorrectionQuery != query { suppressedCorrectionQuery = nil }
        applyFilters()
    }

    func submitNaturalLanguageQuery() {
        intelligenceTask?.cancel()
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              PhotoFoundationQueryInterpreter.isAvailable else { return }
        let submittedQuery = query
        let queryForModel = effectiveQuery
        understandingQuery = true
        Log.atlas.info("Starting private on-device Photo Explorer query interpretation")
        intelligenceTask = Task {
            let interpretation = await PhotoFoundationQueryInterpreter.interpret(queryForModel)
            guard !Task.isCancelled, query == submittedQuery else { return }
            understandingQuery = false
            guard let interpretation else { return }
            interpretedQuery = interpretation
            usedOnDeviceModel = true
            applyFilters(immediately: true)
        }
    }

    func useOriginalQuery() {
        suppressedCorrectionQuery = query
        clearInterpretation()
        applyFilters(immediately: true)
        Log.atlas.info("Photo Explorer spelling correction dismissed")
    }

    func useBasicSearch() {
        intelligenceTask?.cancel()
        understandingQuery = false
        clearInterpretation()
        applyFilters(immediately: true)
        Log.atlas.info("Photo Explorer on-device model interpretation dismissed")
    }

    func select(_ collection: PhotoSmartCollection) {
        selectedCollection = collection
        applyFilters(immediately: true)
        Log.atlas.info("Opened a generated Photo Explorer collection")
    }

    private func clearInterpretation() {
        interpretedQuery = nil
        usedOnDeviceModel = false
    }
}

struct PhotoExplorerView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var model = PhotoExplorerModel()
    @State private var userData = PhotoLibraryUserStore.shared
    @State private var showFilters = false
    @State private var viewer: PhotoExplorerViewerStart?
    @State private var showCollections = false
    @State private var showMapSearch = false
    @State private var showSearches = false
    @State private var showTimeline = false
    @State private var showLocationSuggestions = false
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var comparison: PhotoComparisonStart?
    @AppStorage(PhotoAccessSnapshotStore.revisionKey) private var photoAccessRevision = 0

    private let columns = [GridItem(.adaptive(minimum: 112, maximum: 126), spacing: 10)]

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Group {
                if model.loading {
                    loadingView
                } else if model.totalCount == 0 {
                    ContentUnavailableView(
                        "No indexed photos yet",
                        systemImage: "photo.badge.plus",
                        description: Text("Import locations from Apple Photos or Immich, then your searchable photo library will appear here."))
                } else {
                    resultsView
                }
            }
            .background(Theme.background)
            .navigationTitle("Photo Explorer")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $model.query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Try “favorites from Italy in 2024”")
            .onSubmit(of: .search) {
                userData.recordSearch(query: model.query, filters: model.filters)
                model.submitNaturalLanguageQuery()
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if selecting {
                        Button("Cancel") { selecting = false; selection = [] }
                    } else {
                        Button("Done") { dismiss() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if selecting {
                        Button(String(localized: "Compare (\(selection.count))")) {
                            let chosen = model.results.filter { selection.contains($0.id) }
                            comparison = PhotoComparisonStart(records: chosen)
                        }
                        .fontWeight(.semibold).disabled(selection.count < 2)
                    } else {
                        toolsMenu
                    }
                }
                if !selecting {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showFilters = true } label: {
                            Image(systemName: model.filters.activeCount == 0
                                  ? "line.3.horizontal.decrease.circle"
                                  : "line.3.horizontal.decrease.circle.fill")
                                .overlay(alignment: .topTrailing) {
                                    if model.filters.activeCount > 0 {
                                        Text("\(model.filters.activeCount)")
                                            .font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                                            .frame(width: 14, height: 14).background(appState.accent, in: Circle())
                                            .offset(x: 5, y: -5)
                                    }
                                }
                        }
                        .accessibilityLabel("Photo filters")
                    }
                }
            }
            .sheet(isPresented: $showFilters) {
                PhotoExplorerFilterView(filters: $model.filters, cameras: model.cameras, tags: model.tags)
                    .environment(appState)
            }
            .sheet(isPresented: $showCollections) {
                PhotoSmartCollectionsView(collections: model.collections) { model.select($0) }
                    .environment(appState)
            }
            .sheet(isPresented: $showMapSearch) {
                PhotoMapSearchView(records: model.records, bounds: $model.filters.geographicBounds)
                    .environment(appState)
            }
            .sheet(isPresented: $showSearches) {
                PhotoSearchesView(currentQuery: model.query, currentFilters: model.filters) {
                    model.apply(query: $0, filters: $1)
                }
            }
            .sheet(isPresented: $showTimeline) { PhotoTimelineView(records: model.results) }
            .sheet(isPresented: $showLocationSuggestions) {
                PhotoLocationSuggestionsView(records: model.records)
            }
            .sheet(item: $comparison) { PhotoComparisonView(records: $0.records) }
            .fullScreenCover(item: $viewer) { start in
                PhotoViewer(assetIDs: start.ids, startIndex: start.index,
                            metas: PhotoMetadataStore.load(), placeName: "")
            }
        }
        .task { model.load() }
        .onChange(of: model.query) { _, _ in model.queryDidChange() }
        .onChange(of: model.filters) { _, _ in model.applyFilters(immediately: true) }
        .onChange(of: model.selectedCollection) { _, _ in model.applyFilters(immediately: true) }
        .onChange(of: userData.indexRevision) { _, _ in model.load() }
        .onChange(of: photoAccessRevision) { _, _ in
            selection.removeAll()
            model.load()
        }
        .frameContext("photoExplorer")
    }

    private var toolsMenu: some View {
        Menu {
            Button { showCollections = true } label: {
                Label("Smart Collections", systemImage: "square.grid.2x2.fill")
            }
            Button { showMapSearch = true } label: {
                Label("Search the Map", systemImage: "map.fill")
            }
            Button { showSearches = true } label: {
                Label("Saved Searches and History", systemImage: "bookmark.fill")
            }
            Button { showTimeline = true } label: {
                Label("Travel Timeline", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
            }
            Divider()
            Button { selecting = true } label: {
                Label("Compare Photos", systemImage: "rectangle.split.3x1.fill")
            }
            Button { showLocationSuggestions = true } label: {
                Label("Find Missing Locations", systemImage: "location.magnifyingglass")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Photo Explorer tools")
    }

    private var loadingView: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().fill(appState.accent.opacity(0.14)).frame(width: 92, height: 92)
                Image(systemName: "photo.stack.fill").font(.system(size: 38)).foregroundStyle(appState.accent)
                    .symbolEffect(.breathe, options: .repeating)
            }
            Text("Organizing your photo library…").font(.title3.bold())
            Text("Mapsake is matching locations and photo details privately on this device.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            ProgressView().tint(appState.accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var resultsView: some View {
        ScrollView {
            VStack(spacing: 14) {
                explorerHeader
                explorerTools
                queryIntelligenceBanner
                if let collection = model.selectedCollection { selectedCollectionBanner(collection) }
                quickFilters
                if model.results.isEmpty {
                    ContentUnavailableView.search(text: model.query)
                        .padding(.top, 40)
                } else {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(model.results) { record in
                            Button {
                                if selecting { toggleSelection(record.id) }
                                else { open(record) }
                            } label: {
                                PhotoExplorerTile(record: record, query: model.effectiveQuery,
                                                  filters: model.filters)
                                    .overlay(alignment: .topLeading) {
                                        if selecting {
                                            Image(systemName: selection.contains(record.id)
                                                  ? "checkmark.circle.fill" : "circle")
                                                .font(.title2).foregroundStyle(selection.contains(record.id)
                                                                              ? appState.accent : .white)
                                                .background(.black.opacity(0.55), in: Circle()).padding(6)
                                        }
                                    }
                                    .opacity(selecting && !selection.contains(record.id) ? 0.72 : 1)
                            }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("photoExplorer.photo.\(record.id)")
                        }
                    }
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 24)
            .frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
    }

    private var explorerHeader: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(appState.accent.opacity(0.16)).frame(width: 54, height: 54)
                Image(systemName: "magnifyingglass").font(.title2.bold()).foregroundStyle(appState.accent)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(model.results.count == model.totalCount
                     ? String(localized: "\(model.totalCount) searchable photos")
                     : String(localized: "\(model.results.count) of \(model.totalCount) photos"))
                    .font(.headline).contentTransition(.numericText())
                Text("Search stays on this device.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button { showFilters = true } label: {
                Label("Filters", systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 8)
                    .background(.thinMaterial, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(
            LinearGradient(colors: [appState.accent.opacity(0.13), .clear],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(appState.accent.opacity(0.14)))
    }

    @ViewBuilder
    private var queryIntelligenceBanner: some View {
        if model.understandingQuery || model.queryCorrection != nil || model.usedOnDeviceModel {
            VStack(alignment: .leading, spacing: 10) {
                if model.understandingQuery {
                    Label("Understanding your search…", systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                    ProgressView().tint(appState.accent)
                }
                if let correction = model.queryCorrection {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "text.badge.checkmark").foregroundStyle(appState.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Searching for").font(.caption).foregroundStyle(.secondary)
                            Text(correction.correctedQuery).font(.subheadline.weight(.semibold))
                        }
                        Spacer()
                        Button("Use original") { model.useOriginalQuery() }
                            .font(.caption.weight(.semibold))
                    }
                    .accessibilityIdentifier("photoExplorer.queryCorrection")
                }
                if model.usedOnDeviceModel {
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles").foregroundStyle(appState.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Understood with on-device intelligence")
                                .font(.subheadline.weight(.semibold))
                            Text("Your query stayed private.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Use basic search") { model.useBasicSearch() }
                            .font(.caption.weight(.semibold))
                    }
                    .accessibilityIdentifier("photoExplorer.modelInterpretation")
                }
            }
            .padding(12)
            .background(appState.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(appState.accent.opacity(0.14)))
        }
    }

    private var quickFilters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                quickChip("Favorites", icon: "star.fill", active: model.filters.favoritesOnly) {
                    model.filters.favoritesOnly.toggle()
                }
                quickChip("With notes", icon: "note.text", active: model.filters.notesOnly) {
                    model.filters.notesOnly.toggle()
                }
                quickChip("This year", icon: "calendar", active: model.filters.date == .thisYear) {
                    model.filters.date = model.filters.date == .thisYear ? .anytime : .thisYear
                }
                quickChip("High altitude", icon: "airplane", active: model.filters.elevation == .highAltitude) {
                    model.filters.elevation = model.filters.elevation == .highAltitude ? .any : .highAltitude
                }
                quickChip("In motion", icon: "figure.walk.motion", active: model.filters.motion == .moving) {
                    model.filters.motion = model.filters.motion == .moving ? .any : .moving
                }
            }
        }
    }

    private var explorerTools: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 9) {
                toolCard("Collections", icon: "square.grid.2x2.fill") { showCollections = true }
                toolCard("Map Area", icon: "map.fill") { showMapSearch = true }
                toolCard("Timeline", icon: "point.topleft.down.to.point.bottomright.curvepath") {
                    showTimeline = true
                }
                toolCard("Searches", icon: "bookmark.fill") { showSearches = true }
            }
        }
    }

    private func toolCard(_ title: LocalizedStringKey, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 13).padding(.vertical, 11)
                .foregroundStyle(Theme.controlTint)
                .background(Theme.controlTint.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private func selectedCollectionBanner(_ collection: PhotoSmartCollection) -> some View {
        HStack(spacing: 11) {
            Image(systemName: collection.kind.icon).foregroundStyle(appState.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(collection.title).font(.subheadline.bold())
                Text(collection.subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                model.selectedCollection = nil
            } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.plain).accessibilityLabel("Close collection")
        }
        .padding(12).background(appState.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
    }

    private func quickChip(_ title: LocalizedStringKey, icon: String, active: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(active ? Color.white : Color.primary)
                .padding(.horizontal, 11).padding(.vertical, 8)
                .background(active ? appState.accent : Color.secondary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func open(_ record: PhotoSearchRecord) {
        let ids = model.results.map(\.id)
        guard let index = ids.firstIndex(of: record.id) else { return }
        viewer = PhotoExplorerViewerStart(ids: ids, index: index)
    }

    private func toggleSelection(_ id: String) {
        if selection.contains(id) { selection.remove(id) }
        else if selection.count < 4 { selection.insert(id) }
    }
}

private struct PhotoExplorerViewerStart: Identifiable {
    let id = UUID()
    let ids: [String]
    let index: Int
}

private struct PhotoComparisonStart: Identifiable {
    let id = UUID()
    let records: [PhotoSearchRecord]
}

private struct PhotoExplorerTile: View {
    let record: PhotoSearchRecord
    let query: String
    let filters: PhotoSearchFilters

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            AssetThumbnail(assetID: record.id, size: 112)
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 4) {
                        if let label = record.colorLabel {
                            Circle().fill(label.color).frame(width: 13, height: 13)
                                .overlay(Circle().stroke(.white, lineWidth: 1))
                        }
                        if record.hasSearchableNote { badge("note.text", color: .blue) }
                        if record.isFavorite { badge("star.fill", color: .yellow) }
                    }
                    .padding(6)
                }
                .overlay(alignment: .bottomLeading) {
                    if let detail = detailBadge {
                        Text(detail).font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 4)
                            .background(.black.opacity(0.66), in: Capsule()).padding(6)
                    }
                }
            Text(record.primaryLocation).font(.caption.weight(.semibold)).lineLimit(1)
            if !record.secondaryLocation.isEmpty {
                Text(record.secondaryLocation).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Label(detailText, systemImage: detailIcon)
                .font(.system(size: 9, weight: .medium)).foregroundStyle(.tertiary).lineLimit(1)
        }
        .frame(width: 112, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var detailBadge: String? {
        if let altitude = record.meta.altitude, altitude >= 500 {
            return altitude >= 3_000 ? String(localized: "HIGH") : String(localized: "ELEVATED")
        }
        if let speed = record.meta.speed, speed >= 1 {
            return speed >= 15 ? String(localized: "FAST") : String(localized: "MOVING")
        }
        if record.meta.screenshot { return String(localized: "SCREENSHOT") }
        if record.meta.edited { return String(localized: "EDITED") }
        return nil
    }

    private var detailText: String {
        let q = query.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        if (filters.notesOnly || (!q.isEmpty && record.note.map { $0.localizedCaseInsensitiveContains(q) } == true)),
           let note = record.note, !note.isEmpty { return note }
        let camera = record.meta.device ?? PhotoMetadataStore.unknownDevice
        if !filters.cameras.isEmpty || (!q.isEmpty && camera.localizedCaseInsensitiveContains(q)) { return camera }
        if filters.elevation != .any, let altitude = record.meta.altitude {
            return String(localized: "\(Int(altitude)) m / \(Int(altitude * 3.28084)) ft")
        }
        if filters.motion != .any, let speed = record.meta.speed {
            return String(localized: "\(Int(speed * 3.6)) km/h / \(Int(speed * 2.23694)) mph")
        }
        if filters.source != .all { return record.isImmich ? String(localized: "Immich") : String(localized: "Apple Photos") }
        if filters.minimumRating > 0, record.rating > 0 { return String(repeating: "★", count: record.rating) }
        if !filters.tags.isEmpty { return record.tags.joined(separator: ", ") }
        if !filters.colorLabels.isEmpty { return record.colorLabel?.title ?? "" }
        if filters.screenshotsOnly { return String(localized: "Screenshot") }
        if filters.editedOnly { return String(localized: "Edited") }
        return record.meta.date?.formatted(date: .abbreviated, time: .omitted) ?? String(localized: "No date")
    }

    private var detailIcon: String {
        if filters.notesOnly || (!query.isEmpty && record.note?.localizedCaseInsensitiveContains(query) == true) {
            return "note.text"
        }
        if !filters.cameras.isEmpty || (!query.isEmpty && (record.meta.device ?? "").localizedCaseInsensitiveContains(query)) {
            return "camera.fill"
        }
        if filters.elevation != .any { return "mountain.2.fill" }
        if filters.motion != .any { return "speedometer" }
        if filters.source != .all { return "externaldrive.fill" }
        if filters.minimumRating > 0 { return "star.fill" }
        if !filters.tags.isEmpty { return "tag.fill" }
        if !filters.colorLabels.isEmpty { return "circle.fill" }
        if filters.screenshotsOnly || filters.editedOnly { return "tag.fill" }
        return "calendar"
    }

    private func badge(_ icon: String, color: Color) -> some View {
        Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(color)
            .frame(width: 24, height: 24).background(.black.opacity(0.7), in: Circle())
    }
}

private struct PhotoExplorerFilterView: View {
    @Binding var filters: PhotoSearchFilters
    let cameras: [String]
    let tags: [String]
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Show me") {
                    Toggle("Favorites only", isOn: $filters.favoritesOnly)
                    Toggle("Photos with notes", isOn: $filters.notesOnly)
                    Toggle("Screenshots only", isOn: $filters.screenshotsOnly)
                    Toggle("Edited photos only", isOn: $filters.editedOnly)
                }
                Section("Where photos come from") {
                    Picker("Source", selection: $filters.source) {
                        ForEach(PhotoSearchSource.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("When") {
                    Picker("Date", selection: $filters.date) {
                        ForEach(PhotoSearchDate.allCases) { Text($0.title).tag($0) }
                    }
                }
                Section("Camera") {
                    NavigationLink {
                        PhotoCameraFilterView(selection: $filters.cameras, cameras: cameras)
                            .environment(appState)
                    } label: {
                        LabeledContent("Camera model", value: cameraSummary)
                    }
                }
                Section("Your Organization") {
                    Picker("Minimum rating", selection: $filters.minimumRating) {
                        Text("Any rating").tag(0)
                        ForEach(1...5, id: \.self) { rating in
                            Text(String(localized: "\(rating) stars or higher")).tag(rating)
                        }
                    }
                    NavigationLink {
                        PhotoTagFilterView(selection: $filters.tags, tags: tags)
                            .environment(appState)
                    } label: {
                        LabeledContent("Private tags", value: tagSummary)
                    }
                    NavigationLink {
                        PhotoColorLabelFilterView(selection: $filters.colorLabels)
                            .environment(appState)
                    } label: {
                        LabeledContent("Color labels", value: colorLabelSummary)
                    }
                }
                if filters.geographicBounds != nil {
                    Section("Map Area") {
                        Button(role: .destructive) { filters.geographicBounds = nil } label: {
                            Label("Clear map area", systemImage: "map")
                        }
                    }
                }
                elevationSection
                motionSection
            }
            .navigationTitle("Photo filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") { withAnimation(.snappy) { filters.reset() } }
                        .disabled(filters.activeCount == 0)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }

    private var cameraSummary: String {
        if filters.cameras.isEmpty { return String(localized: "Any camera") }
        if filters.cameras.count == 1 { return filters.cameras.first ?? "" }
        return String(localized: "\(filters.cameras.count) cameras")
    }

    private var tagSummary: String {
        if filters.tags.isEmpty { return String(localized: "Any tag") }
        if filters.tags.count == 1 { return filters.tags.first ?? "" }
        return String(localized: "\(filters.tags.count) tags")
    }

    private var colorLabelSummary: String {
        if filters.colorLabels.isEmpty { return String(localized: "Any label") }
        if filters.colorLabels.count == 1 { return filters.colorLabels.first?.title ?? "" }
        return String(localized: "\(filters.colorLabels.count) labels")
    }

    private var elevationSection: some View {
        Section {
            ForEach(PhotoSearchElevation.allCases.filter { $0 != .custom }) { choice in
                choiceRow(title: choice.title, detail: choice.detail,
                          selected: filters.elevation == choice) { filters.elevation = choice }
            }
            NavigationLink {
                PhotoCustomRangeFilterView(kind: .elevation, filters: $filters)
                    .environment(appState)
            } label: {
                customRow(selected: filters.elevation == .custom,
                          detail: customElevationSummary)
            }
        } header: { Label("Elevation", systemImage: "mountain.2.fill") }
    }

    private var motionSection: some View {
        Section {
            ForEach(PhotoSearchMotion.allCases.filter { $0 != .custom }) { choice in
                choiceRow(title: choice.title, detail: choice.detail,
                          selected: filters.motion == choice) { filters.motion = choice }
            }
            NavigationLink {
                PhotoCustomRangeFilterView(kind: .speed, filters: $filters)
                    .environment(appState)
            } label: {
                customRow(selected: filters.motion == .custom,
                          detail: customSpeedSummary)
            }
        } header: { Label("Motion", systemImage: "figure.walk.motion") }
    }

    private func choiceRow(title: String, detail: String, selected: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? appState.accent : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func customRow(selected: Bool, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(selected ? appState.accent : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Custom range").foregroundStyle(.primary)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var customElevationSummary: String {
        guard filters.elevation == .custom else {
            return String(localized: "Choose your own minimum and maximum")
        }
        return PhotoCustomRangeKind.elevation.summary(
            minimum: filters.customElevationMinMeters,
            maximum: filters.customElevationMaxMeters,
            units: RecordSettings.measurementSystem)
    }

    private var customSpeedSummary: String {
        guard filters.motion == .custom else {
            return String(localized: "Choose your own minimum and maximum")
        }
        return PhotoCustomRangeKind.speed.summary(
            minimum: filters.customSpeedMinMetersPerSecond,
            maximum: filters.customSpeedMaxMetersPerSecond,
            units: RecordSettings.measurementSystem)
    }
}

private enum PhotoCustomRangeKind {
    case elevation, speed

    var title: String {
        switch self {
        case .elevation: String(localized: "Custom elevation")
        case .speed: String(localized: "Custom speed")
        }
    }

    func unit(for units: MeasurementSystem) -> String {
        switch (self, units) {
        case (.elevation, .metric): "m"
        case (.elevation, .imperial): "ft"
        case (.speed, .metric): "km/h"
        case (.speed, .imperial): "mph"
        }
    }

    func displayValue(_ baseValue: Double, units: MeasurementSystem) -> Double {
        switch (self, units) {
        case (.elevation, .metric): baseValue
        case (.elevation, .imperial): baseValue * 3.28084
        case (.speed, .metric): baseValue * 3.6
        case (.speed, .imperial): baseValue * 2.23694
        }
    }

    func baseValue(_ displayValue: Double, units: MeasurementSystem) -> Double {
        switch (self, units) {
        case (.elevation, .metric): displayValue
        case (.elevation, .imperial): displayValue / 3.28084
        case (.speed, .metric): displayValue / 3.6
        case (.speed, .imperial): displayValue / 2.23694
        }
    }

    func summary(minimum: Double?, maximum: Double?, units: MeasurementSystem) -> String {
        let unit = unit(for: units)
        let low = minimum.map { Int(displayValue($0, units: units).rounded()) }
        let high = maximum.map { Int(displayValue($0, units: units).rounded()) }
        switch (low, high) {
        case let (.some(low), .some(high)):
            return String(localized: "\(low) to \(high) \(unit)")
        case let (.some(low), .none):
            return String(localized: "\(low) \(unit) or higher")
        case let (.none, .some(high)):
            return String(localized: "Up to \(high) \(unit)")
        case (.none, .none):
            return String(localized: "Choose your own minimum and maximum")
        }
    }
}

private struct PhotoCustomRangeFilterView: View {
    let kind: PhotoCustomRangeKind
    @Binding var filters: PhotoSearchFilters
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var units: MeasurementSystem
    @State private var minimum: Double?
    @State private var maximum: Double?

    init(kind: PhotoCustomRangeKind, filters: Binding<PhotoSearchFilters>) {
        self.kind = kind
        self._filters = filters
        let current = filters.wrappedValue
        _units = State(initialValue: RecordSettings.measurementSystem)
        switch kind {
        case .elevation:
            _minimum = State(initialValue: current.customElevationMinMeters)
            _maximum = State(initialValue: current.customElevationMaxMeters)
        case .speed:
            _minimum = State(initialValue: current.customSpeedMinMetersPerSecond)
            _maximum = State(initialValue: current.customSpeedMaxMetersPerSecond)
        }
    }

    var body: some View {
        Form {
            Section {
                Picker("Units", selection: $units) {
                    Text("Metric").tag(MeasurementSystem.metric)
                    Text("Imperial").tag(MeasurementSystem.imperial)
                }
                .pickerStyle(.segmented)
            }
            Section {
                LabeledContent("Minimum") {
                    TextField("No minimum", value: displayBinding($minimum),
                              format: .number.precision(.fractionLength(0...1)))
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Maximum") {
                    TextField("No maximum", value: displayBinding($maximum),
                              format: .number.precision(.fractionLength(0...1)))
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Unit", value: kind.unit(for: units))
                if !rangeIsValid {
                    Label("Enter a valid minimum and maximum.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("Range")
            } footer: {
                Text(rangeFooter)
            }
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Apply") { apply(); dismiss() }
                    .fontWeight(.semibold)
                    .disabled(!rangeIsValid || (minimum == nil && maximum == nil))
            }
        }
        .tint(Theme.controlTint)
    }

    private var rangeIsValid: Bool {
        if kind == .speed {
            if minimum.map({ $0 < 0 }) == true || maximum.map({ $0 < 0 }) == true { return false }
        }
        guard let minimum, let maximum else { return true }
        return minimum <= maximum
    }

    private var rangeFooter: LocalizedStringKey {
        switch kind {
        case .elevation: "Only photos with recorded elevation information can match this range."
        case .speed: "Only photos with recorded speed information can match this range."
        }
    }

    private func displayBinding(_ base: Binding<Double?>) -> Binding<Double?> {
        Binding {
            base.wrappedValue.map { kind.displayValue($0, units: units) }
        } set: { value in
            base.wrappedValue = value.map { kind.baseValue($0, units: units) }
        }
    }

    private func apply() {
        switch kind {
        case .elevation:
            filters.customElevationMinMeters = minimum
            filters.customElevationMaxMeters = maximum
            filters.elevation = .custom
        case .speed:
            filters.customSpeedMinMetersPerSecond = minimum.map { max(0, $0) }
            filters.customSpeedMaxMetersPerSecond = maximum.map { max(0, $0) }
            filters.motion = .custom
        }
    }
}

private struct PhotoCameraFilterView: View {
    @Binding var selection: Set<String>
    let cameras: [String]
    @Environment(AppState.self) private var appState
    @State private var search = ""

    private var shown: [String] {
        guard !search.isEmpty else { return cameras }
        return cameras.filter { $0.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        List(shown, id: \.self) { camera in
            Button {
                if !selection.insert(camera).inserted { selection.remove(camera) }
            } label: {
                HStack {
                    Image(systemName: "camera.fill").foregroundStyle(appState.accent)
                    Text(camera).foregroundStyle(.primary)
                    Spacer()
                    if selection.contains(camera) { Image(systemName: "checkmark").foregroundStyle(appState.accent) }
                }
            }
            .buttonStyle(.plain)
        }
        .navigationTitle("Cameras")
        .searchable(text: $search, prompt: "Camera model")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !selection.isEmpty { Button("Clear") { selection = [] } }
            }
        }
    }
}

private struct PhotoTagFilterView: View {
    @Binding var selection: Set<String>
    let tags: [String]
    @Environment(AppState.self) private var appState
    @State private var search = ""

    private var shown: [String] {
        guard !search.isEmpty else { return tags }
        return tags.filter { $0.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        Group {
            if tags.isEmpty {
                ContentUnavailableView("No Tags Yet", systemImage: "tag",
                                       description: Text("Add private tags while viewing a photo."))
            } else {
                List(shown, id: \.self) { tag in
                    Button {
                        if !selection.insert(tag).inserted { selection.remove(tag) }
                    } label: {
                        HStack {
                            Image(systemName: "tag.fill").foregroundStyle(appState.accent)
                            Text(tag).foregroundStyle(.primary)
                            Spacer()
                            if selection.contains(tag) {
                                Image(systemName: "checkmark").foregroundStyle(appState.accent)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("Private Tags")
        .searchable(text: $search, prompt: "Tag")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !selection.isEmpty { Button("Clear") { selection = [] } }
            }
        }
    }
}

private struct PhotoColorLabelFilterView: View {
    @Binding var selection: Set<PhotoColorLabel>
    @Environment(AppState.self) private var appState

    var body: some View {
        List(PhotoColorLabel.allCases) { label in
            Button {
                if !selection.insert(label).inserted { selection.remove(label) }
            } label: {
                HStack(spacing: 12) {
                    Circle().fill(label.color).frame(width: 22, height: 22)
                    Text(label.title).foregroundStyle(.primary)
                    Spacer()
                    if selection.contains(label) {
                        Image(systemName: "checkmark").foregroundStyle(appState.accent)
                    }
                }
            }
            .buttonStyle(.plain)
        }
        .navigationTitle("Color Labels")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !selection.isEmpty { Button("Clear") { selection = [] } }
            }
        }
    }
}
