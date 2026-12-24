//
//  PhotoExplorerFeatureViews.swift
//  Mapsake
//
//  Focused Photo Explorer surfaces: generated collections, map-area search, saved searches and
//  history, comparison, travel timeline, and user-confirmed missing-location suggestions.
//

import SwiftUI
import MapKit
import Observation
import OSLog

extension PhotoColorLabel {
    var color: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .blue: .blue
        case .purple: .purple
        }
    }
}

struct PhotoSmartCollectionsView: View {
    let collections: [PhotoSmartCollection]
    let onSelect: (PhotoSmartCollection) -> Void
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var shown: [PhotoSmartCollection] {
        guard !search.isEmpty else { return collections }
        return collections.filter {
            $0.title.localizedCaseInsensitiveContains(search)
                || $0.subtitle.localizedCaseInsensitiveContains(search)
                || $0.kind.title.localizedCaseInsensitiveContains(search)
        }
    }

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if shown.isEmpty {
                    ContentUnavailableView.search(text: search).padding(.top, 80)
                } else {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(shown) { collection in
                            Button {
                                onSelect(collection)
                                dismiss()
                            } label: {
                                collectionCard(collection)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding()
                }
            }
            .background(Theme.background)
            .navigationTitle("Smart Collections")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Trip, place, camera, or year")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .frameContext("photoExplorer.collections")
    }

    private func collectionCard(_ collection: PhotoSmartCollection) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: collection.kind.icon)
                    .font(.title2.bold()).foregroundStyle(appState.accent)
                    .frame(width: 42, height: 42).background(appState.accent.opacity(0.14), in: Circle())
                Spacer()
                Text("\(collection.count)")
                    .font(.caption.bold()).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(.secondary.opacity(0.1), in: Capsule())
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(collection.title).font(.headline).lineLimit(2)
                Text(collection.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
        .padding(14)
        .background(
            LinearGradient(colors: [appState.accent.opacity(0.12), Color.secondary.opacity(0.05)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(appState.accent.opacity(0.12)))
    }
}

private extension PhotoSmartCollectionKind {
    var title: String {
        switch self {
        case .trip: String(localized: "Trips")
        case .country: String(localized: "Countries")
        case .city: String(localized: "Cities")
        case .camera: String(localized: "Cameras")
        case .year: String(localized: "Years")
        }
    }
}

struct PhotoMapSearchView: View {
    let records: [PhotoSearchRecord]
    @Binding var bounds: PhotoGeoBounds?
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var position: MapCameraPosition
    @State private var visibleRegion: MKCoordinateRegion

    init(records: [PhotoSearchRecord], bounds: Binding<PhotoGeoBounds?>) {
        self.records = records
        self._bounds = bounds
        let region = Self.initialRegion(records: records, bounds: bounds.wrappedValue)
        _position = State(initialValue: .region(region))
        _visibleRegion = State(initialValue: region)
    }

    private var visibleBounds: PhotoGeoBounds { Self.bounds(for: visibleRegion) }
    private var matchingCount: Int {
        records.reduce(into: 0) { count, record in
            if visibleBounds.contains(latitude: record.meta.lat, longitude: record.meta.lon) { count += 1 }
        }
    }
    private var markers: [PhotoSearchRecord] {
        let visible = records.filter {
            visibleBounds.contains(latitude: $0.meta.lat, longitude: $0.meta.lon)
        }
        guard visible.count > 120 else { return visible }
        let step = max(visible.count / 120, 1)
        return stride(from: 0, to: visible.count, by: step).map { visible[$0] }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                Map(position: $position) {
                    ForEach(markers) { record in
                        Annotation(record.primaryLocation,
                                   coordinate: CLLocationCoordinate2D(latitude: record.meta.lat,
                                                                      longitude: record.meta.lon)) {
                            Circle().fill(appState.accent)
                                .frame(width: 8, height: 8)
                                .overlay(Circle().stroke(.white, lineWidth: 1.5))
                                .shadow(radius: 2)
                        }
                    }
                }
                .mapStyle(.standard(elevation: .realistic))
                .onMapCameraChange(frequency: .onEnd) { context in visibleRegion = context.region }

                VStack(spacing: 10) {
                    Text("Move and zoom the map, then search the area on screen.")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button {
                        bounds = visibleBounds
                        Log.atlas.info("Applied a private map-area photo search")
                        dismiss()
                    } label: {
                        Text(String(localized: "Show \(matchingCount) Photos"))
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.controlTint)
                    .foregroundStyle(Theme.controlForeground)
                    .disabled(matchingCount == 0)
                }
                .padding(14).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                .padding()
            }
            .navigationTitle("Search the Map")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if bounds != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Clear Area") { bounds = nil; dismiss() }
                    }
                }
            }
        }
        .frameContext("photoExplorer.map")
    }

    private static func initialRegion(records: [PhotoSearchRecord], bounds: PhotoGeoBounds?) -> MKCoordinateRegion {
        if let bounds {
            let latitude = (bounds.north + bounds.south) / 2
            let longitude = bounds.west <= bounds.east
                ? (bounds.west + bounds.east) / 2
                : normalizedLongitude((bounds.west + bounds.east + 360) / 2)
            return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                                      span: MKCoordinateSpan(latitudeDelta: max(bounds.north - bounds.south, 0.02),
                                                             longitudeDelta: max(longitudeWidth(bounds), 0.02)))
        }
        guard let first = records.first else {
            return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 20, longitude: 0),
                                      span: MKCoordinateSpan(latitudeDelta: 120, longitudeDelta: 350))
        }
        let sample = records
        let minLat = sample.map(\.meta.lat).min() ?? first.meta.lat
        let maxLat = sample.map(\.meta.lat).max() ?? first.meta.lat
        let minLon = sample.map(\.meta.lon).min() ?? first.meta.lon
        let maxLon = sample.map(\.meta.lon).max() ?? first.meta.lon
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
            span: MKCoordinateSpan(latitudeDelta: min(max(maxLat - minLat, 2) * 1.25, 150),
                                   longitudeDelta: min(max(maxLon - minLon, 2) * 1.25, 350)))
    }

    private static func bounds(for region: MKCoordinateRegion) -> PhotoGeoBounds {
        let halfLat = region.span.latitudeDelta / 2
        let halfLon = region.span.longitudeDelta / 2
        return PhotoGeoBounds(north: min(region.center.latitude + halfLat, 90),
                              south: max(region.center.latitude - halfLat, -90),
                              east: normalizedLongitude(region.center.longitude + halfLon),
                              west: normalizedLongitude(region.center.longitude - halfLon))
    }

    private static func normalizedLongitude(_ value: Double) -> Double {
        var value = value
        while value > 180 { value -= 360 }
        while value < -180 { value += 360 }
        return value
    }

    private static func longitudeWidth(_ bounds: PhotoGeoBounds) -> Double {
        bounds.west <= bounds.east ? bounds.east - bounds.west : 360 - bounds.west + bounds.east
    }
}

struct PhotoSearchesView: View {
    let currentQuery: String
    let currentFilters: PhotoSearchFilters
    let onApply: (String, PhotoSearchFilters) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var userData = PhotoLibraryUserStore.shared
    @State private var showingNamePrompt = false
    @State private var searchName = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { showingNamePrompt = true } label: {
                        Label("Save Current Search", systemImage: "bookmark.fill")
                    }
                    .disabled(currentQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              && currentFilters.activeCount == 0)
                } footer: {
                    Text("Saved searches keep the words and filters together. They never include photo copies.")
                }

                Section("Saved Searches") {
                    if userData.value.savedSearches.isEmpty {
                        Text("No saved searches yet").foregroundStyle(.secondary)
                    }
                    ForEach(userData.value.savedSearches) { item in
                        searchRow(title: item.name, query: item.query, filters: item.filters,
                                  date: item.createdAt)
                            .swipeActions {
                                Button(role: .destructive) {
                                    userData.deleteSavedSearch(id: item.id)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                .tint(.red)
                            }
                    }
                }

                Section {
                    if userData.value.searchHistory.isEmpty {
                        Text("Your recent searches will appear here.").foregroundStyle(.secondary)
                    }
                    ForEach(userData.value.searchHistory) { item in
                        searchRow(title: item.query.isEmpty ? String(localized: "Filtered photos") : item.query,
                                  query: item.query, filters: item.filters, date: item.searchedAt)
                    }
                } header: {
                    HStack {
                        Text("Recent Searches")
                        Spacer()
                        if !userData.value.searchHistory.isEmpty {
                            Button("Clear") { userData.clearSearchHistory() }.font(.caption)
                        }
                    }
                }
            }
            .navigationTitle("Your Searches")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("Name This Search", isPresented: $showingNamePrompt) {
                TextField("Search name", text: $searchName)
                Button("Save") {
                    userData.saveSearch(name: searchName, query: currentQuery, filters: currentFilters)
                    searchName = ""
                }
                Button("Cancel", role: .cancel) { searchName = "" }
            } message: {
                Text("Choose a short name you will recognize later.")
            }
        }
        .frameContext("photoExplorer.searches")
    }

    private func searchRow(title: String, query: String, filters: PhotoSearchFilters, date: Date) -> some View {
        Button {
            onApply(query, filters)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass.circle.fill").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).foregroundStyle(.primary).lineLimit(1)
                    if !query.isEmpty && query.caseInsensitiveCompare(title) != .orderedSame {
                        Text(query).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    HStack(spacing: 6) {
                        if filters.activeCount > 0 {
                            Text(String(localized: "\(filters.activeCount) filters"))
                        }
                        Text(date, style: .relative)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(.plain)
    }
}

struct PhotoComparisonView: View {
    let records: [PhotoSearchRecord]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(records) { record in comparisonCard(record) }
                }
                .padding()
            }
            .background(Theme.background)
            .navigationTitle("Compare Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .frameContext("photoExplorer.compare")
    }

    private func comparisonCard(_ record: PhotoSearchRecord) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            AssetThumbnail(assetID: record.id, size: 228)
            VStack(alignment: .leading, spacing: 0) {
                Text(record.primaryLocation).font(.headline).padding(.bottom, 4)
                if !record.secondaryLocation.isEmpty {
                    Text(record.secondaryLocation).font(.caption).foregroundStyle(.secondary).padding(.bottom, 10)
                }
                comparisonRow("Taken", value: record.meta.date?.formatted(date: .abbreviated, time: .shortened)
                              ?? String(localized: "No date"))
                comparisonRow("Camera", value: record.meta.device ?? String(localized: "Unknown device"))
                comparisonRow("Elevation", value: record.meta.altitude.map {
                    String(localized: "\(Int($0)) m / \(Int($0 * 3.28084)) ft")
                } ?? String(localized: "Not recorded"))
                comparisonRow("Speed", value: record.meta.speed.map {
                    String(localized: "\(Int($0 * 3.6)) km/h / \(Int($0 * 2.23694)) mph")
                } ?? String(localized: "Not recorded"))
                comparisonRow("Rating", value: record.rating == 0
                              ? String(localized: "Unrated") : String(repeating: "★", count: record.rating))
                comparisonRow("Tags", value: record.tags.isEmpty
                              ? String(localized: "No tags") : record.tags.joined(separator: ", "))
                comparisonRow("Source", value: record.isImmich ? String(localized: "Immich") : String(localized: "Photos"))
            }
            .padding(14)
        }
        .frame(width: 228)
        .background(.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func comparisonRow(_ label: LocalizedStringKey, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.weight(.medium)).lineLimit(3)
        }
        .padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Divider() }
    }
}

struct PhotoTimelineView: View {
    let records: [PhotoSearchRecord]
    private let days: [PhotoTimelineDay]
    private let countryCount: Int
    @Environment(\.dismiss) private var dismiss
    @State private var viewer: TimelineViewerStart?

    init(records: [PhotoSearchRecord]) {
        self.records = records
        self.days = Log.measure("photoExplorer.timeline") { PhotoTimelineDay.make(records) }
        self.countryCount = Set(records.compactMap(\.country)).count
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 22) {
                        summary("Photos", value: records.count)
                        summary("Days", value: days.count)
                        summary("Countries", value: countryCount)
                    }
                    .frame(maxWidth: .infinity).padding()
                    ForEach(days) { day in dayRow(day) }
                }
                .frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
            .background(Theme.background)
            .navigationTitle("Travel Timeline")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fullScreenCover(item: $viewer) { start in
                PhotoViewer(assetIDs: start.ids, startIndex: start.index,
                            metas: PhotoMetadataStore.load(), placeName: start.place)
            }
        }
        .frameContext("photoExplorer.timeline")
    }

    private func dayRow(_ day: PhotoTimelineDay) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Circle().fill(.tint).frame(width: 12, height: 12)
                Rectangle().fill(Color.secondary.opacity(0.2)).frame(width: 2, height: 112)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(day.date.formatted(.dateTime.weekday(.wide).month().day().year()))
                            .font(.subheadline.bold())
                        Text(day.place).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(String(localized: "\(day.assetIDs.count) photos"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 7) {
                        ForEach(Array(day.assetIDs.prefix(20).enumerated()), id: \.element) { index, assetID in
                            Button {
                                viewer = TimelineViewerStart(ids: day.assetIDs, index: index, place: day.place)
                            } label: { AssetThumbnail(assetID: assetID, size: 76) }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.bottom, 12)
        }
        .padding(.horizontal)
    }

    private func summary(_ title: LocalizedStringKey, value: Int) -> some View {
        VStack(spacing: 3) {
            Text("\(value)").font(.title2.bold())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct PhotoTimelineDay: Identifiable {
    var id: Date { date }
    let date: Date
    let place: String
    let assetIDs: [String]

    static func make(_ records: [PhotoSearchRecord]) -> [PhotoTimelineDay] {
        let calendar = Calendar.current
        var grouped: [Date: (place: String, photos: [(date: Date, id: String)])] = [:]
        for record in records {
            guard let date = record.meta.date else { continue }
            let day = calendar.startOfDay(for: date)
            var group = grouped[day] ?? (record.primaryLocation, [])
            group.photos.append((date, record.id))
            grouped[day] = group
        }
        return grouped.map { date, group in
            let ids = group.photos.sorted { $0.date < $1.date }.map(\.id)
            return PhotoTimelineDay(date: date, place: group.place, assetIDs: ids)
        }.sorted { $0.date > $1.date }
    }
}

private struct TimelineViewerStart: Identifiable {
    let id = UUID()
    let ids: [String]
    let index: Int
    let place: String
}

@MainActor
@Observable
private final class PhotoLocationSuggestionsModel {
    var suggestions: [PhotoLocationSuggestion] = []
    var loading = false
    var applyingID: String?
    var error: String?

    func load(records: [PhotoSearchRecord]) {
        loading = true
        Task {
            suggestions = await PhotoLocationSuggestionEngine.suggestions(from: records)
            loading = false
        }
    }

    func apply(_ suggestion: PhotoLocationSuggestion) {
        applyingID = suggestion.id
        Task {
            do {
                try await PhotoLocationSuggestionEngine.apply(suggestion)
                suggestions.removeAll { $0.id == suggestion.id }
            } catch {
                self.error = error.localizedDescription
            }
            applyingID = nil
        }
    }
}

struct PhotoLocationSuggestionsView: View {
    let records: [PhotoSearchRecord]
    @Environment(\.dismiss) private var dismiss
    @State private var model = PhotoLocationSuggestionsModel()
    @State private var pending: PhotoLocationSuggestion?

    var body: some View {
        NavigationStack {
            Group {
                if model.loading {
                    VStack(spacing: 14) {
                        ProgressView()
                        Text("Looking for safe matches…").font(.headline)
                        Text("Mapsake compares capture times privately on this device.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else if model.suggestions.isEmpty {
                    ContentUnavailableView(
                        "No Safe Suggestions",
                        systemImage: "location.magnifyingglass",
                        description: Text("Mapsake only suggests a place when nearby photos provide a strong match."))
                } else {
                    List(model.suggestions) { suggestion in
                        HStack(spacing: 12) {
                            AssetThumbnail(assetID: suggestion.assetID, size: 72)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(suggestion.placeName).font(.headline).lineLimit(2)
                                Text(suggestion.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                                Label(suggestion.confidence.title,
                                      systemImage: suggestion.confidence == .high
                                      ? "checkmark.seal.fill" : "location.fill")
                                    .font(.caption2.weight(.semibold)).foregroundStyle(.tint)
                            }
                            Spacer()
                            Button("Review") { pending = suggestion }
                                .buttonStyle(.bordered).disabled(model.applyingID != nil)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Missing Locations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Add This Location?", isPresented: Binding(
                get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible) {
                Button("Add Location to Photo") {
                    if let pending { model.apply(pending) }
                    pending = nil
                }
                Button("Cancel", role: .cancel) { pending = nil }
            } message: {
                if let pending {
                    Text("Mapsake will add \(pending.placeName) to this photo in Apple Photos. No other photo or travel data will change.")
                }
            }
            .alert("Couldn’t Add Location", isPresented: Binding(
                get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
                Button("OK") { model.error = nil }
            } message: { Text(model.error ?? "") }
        }
        .task { model.load(records: records) }
        .frameContext("photoExplorer.locations")
    }
}

struct PhotoOrganizationEditor: View {
    let assetID: String
    @Environment(\.dismiss) private var dismiss
    @State private var userData = PhotoLibraryUserStore.shared
    @State private var tags: [String] = []
    @State private var newTag = ""
    @State private var rating = 0
    @State private var colorLabel: PhotoColorLabel?

    var body: some View {
        NavigationStack {
            Form {
                Section("Rating") {
                    HStack {
                        ForEach(1...5, id: \.self) { star in
                            Button {
                                rating = rating == star ? 0 : star
                            } label: {
                                Image(systemName: rating >= star ? "star.fill" : "star")
                                    .font(.title2).foregroundStyle(rating >= star ? .yellow : .secondary)
                            }
                            .buttonStyle(.plain).accessibilityLabel(String(localized: "\(star) stars"))
                        }
                        Spacer()
                        if rating > 0 { Button("Clear") { rating = 0 }.font(.caption) }
                    }
                }
                Section("Color Label") {
                    HStack(spacing: 16) {
                        Button { colorLabel = nil } label: {
                            Image(systemName: colorLabel == nil ? "xmark.circle.fill" : "xmark.circle")
                                .font(.title2).foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain).accessibilityLabel("No color label")
                        ForEach(PhotoColorLabel.allCases) { label in
                            Button { colorLabel = colorLabel == label ? nil : label } label: {
                                Circle().fill(label.color).frame(width: 25, height: 25)
                                    .overlay(Circle().stroke(.primary, lineWidth: colorLabel == label ? 3 : 0))
                            }
                            .buttonStyle(.plain).accessibilityLabel(label.title)
                        }
                    }
                }
                Section {
                    HStack {
                        TextField("Add a tag", text: $newTag)
                            .textInputAutocapitalization(.words)
                            .onSubmit { addTag() }
                        Button("Add") { addTag() }.disabled(cleanNewTag.isEmpty)
                    }
                    ForEach(tags, id: \.self) { tag in
                        HStack {
                            Label(tag, systemImage: "tag.fill")
                            Spacer()
                            Button(role: .destructive) { tags.removeAll { $0 == tag } } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .buttonStyle(.plain).accessibilityLabel(String(localized: "Remove \(tag)"))
                        }
                    }
                } header: { Text("Private Tags") } footer: {
                    Text("Tags, ratings, and labels are private Mapsake data. They do not alter the photo.")
                }
            }
            .navigationTitle("Organize Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        userData.setOrganization(tags: tags, rating: rating, colorLabel: colorLabel, for: assetID)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .frameContext("photoExplorer.organize")
        .onAppear {
            let annotation = userData.annotation(for: assetID)
            tags = annotation?.tags ?? []
            rating = annotation?.rating ?? 0
            colorLabel = annotation?.colorLabel
        }
    }

    private var cleanNewTag: String { newTag.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func addTag() {
        let clean = cleanNewTag
        guard !clean.isEmpty, !tags.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) else {
            newTag = ""
            return
        }
        tags.append(clean)
        tags.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        newTag = ""
    }
}
