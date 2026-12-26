//
//  QualityOfLifeViews.swift
//  Mapsake
//
//  Calm, review-first interfaces for provenance, bulk edits, local undo, settings safety, data
//  health, global search, and accessibility controls.
//

import SwiftUI
import SwiftData
import OSLog
import UniformTypeIdentifiers

struct ProvenanceReviewView: View {
    @Environment(MarkController.self) private var marks
    @Query private var importBatches: [PhotoImportBatch]
    @State private var summaries: [PlaceProvenanceSummary] = []

    var body: some View {
        List {
            Section {
                NavigationLink {
                    DuplicatePlaceRepairView()
                } label: {
                    Label("Review likely duplicates", systemImage: "square.on.square")
                }
            } footer: {
                Text("Mapsake previews compatible candidates and never combines them automatically.")
            }

            Section {
                ForEach(summaries) { summary in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Label(summary.name, systemImage: summary.kind.systemImage)
                                .font(.headline)
                            Spacer()
                            if summary.recordCount > 1 {
                                Text("\(summary.recordCount) records")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) { sourceBadges(summary) }
                            VStack(alignment: .leading, spacing: 6) { sourceBadges(summary) }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Saved place sources")
            } footer: {
                Text("This is a read-only inventory. Multiple records and repeat visits remain separate.")
            }
        }
        .navigationTitle("Sources & duplicates")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: marks.revision) {
            summaries = PlaceProvenanceProjection.summaries(
                marks.marks, importBatches: importBatches)
        }
    }

    @ViewBuilder
    private func sourceBadges(_ summary: PlaceProvenanceSummary) -> some View {
        ForEach(summary.sourceNames.sorted(), id: \.self) { sourceName in
            Label(sourceName, systemImage: summary.sources.count > 1
                  ? "square.stack.3d.up.fill"
                  : (summary.sources.first?.provenanceIcon ?? "questionmark.circle"))
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(.thinMaterial, in: Capsule())
        }
    }
}

extension EntrySource {
    var provenanceTitle: String {
        switch self {
        case .manual: String(localized: "Manual")
        case .photo: String(localized: "Photos")
        case .imported: String(localized: "Imported file")
        case .tracked: String(localized: "Movement")
        case .calendar: String(localized: "Calendar")
        }
    }

    var provenanceIcon: String {
        switch self {
        case .manual: "hand.tap"
        case .photo: "photo"
        case .imported: "square.and.arrow.down"
        case .tracked: "figure.walk"
        case .calendar: "calendar"
        }
    }
}

struct BulkPlaceEditView: View {
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context
    @State private var selectedIDs = Set<UUID>()
    @State private var searchText = ""
    @State private var chosenStatus: TravelStatus?
    @State private var editsDates = false
    @State private var clearsDates = false
    @State private var startDate = Date.now
    @State private var endDate = Date.now
    @State private var tripMembership = BulkPlaceEdit.TripMembershipChange.unchanged
    @State private var plan: BulkPlaceEdit.Plan?
    @State private var errorText: String?
    @State private var completedText: String?

    /// An edit opened from a selection must stay within that selection, even after a search.
    private let scope: Set<UUID>?

    init(selectedIDs: Set<UUID>? = nil) {
        scope = selectedIDs
        _selectedIDs = State(initialValue: selectedIDs ?? [])
    }

    private var shownMarks: [PlaceMark] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return marks.marks.filter { mark in
            guard scope?.contains(mark.id) ?? true else { return false }
            return query.isEmpty || mark.name.localizedCaseInsensitiveContains(query)
                || (mark.subtitle?.localizedCaseInsensitiveContains(query) == true)
        }
    }

    var body: some View {
        List {
            Section {
                Picker("Change status", selection: $chosenStatus) {
                    Text("Keep current status").tag(TravelStatus?.none)
                    ForEach(TravelStatus.allCases) { status in
                        Text(status.localizedTitle).tag(Optional(status))
                    }
                }
                Toggle("Change dates", isOn: $editsDates)
                if editsDates {
                    Toggle("Clear dates", isOn: $clearsDates)
                    if !clearsDates {
                        DatePicker("Start", selection: $startDate, displayedComponents: .date)
                            .onChange(of: startDate) { _, date in endDate = max(endDate, date) }
                        DatePicker("End", selection: $endDate, in: startDate..., displayedComponents: .date)
                        VisitDurationPreview(start: startDate, end: endDate)
                    }
                }
                if !SavedTripStore.shared.trips.isEmpty {
                    Picker("Trip membership", selection: $tripMembership) {
                        Text("Do not change trips")
                            .tag(BulkPlaceEdit.TripMembershipChange.unchanged)
                        Section("Add to trip") {
                            ForEach(SavedTripStore.shared.trips) { trip in
                                Text("Add to \(trip.title.isEmpty ? String(localized: "Untitled trip") : trip.title)")
                                    .tag(BulkPlaceEdit.TripMembershipChange.addToTrip(trip.id))
                            }
                        }
                        Section("Remove from trip") {
                            ForEach(SavedTripStore.shared.trips) { trip in
                                Text("Remove from \(trip.title.isEmpty ? String(localized: "Untitled trip") : trip.title)")
                                    .tag(BulkPlaceEdit.TripMembershipChange.removeFromTrip(trip.id))
                            }
                        }
                    }
                }
            } header: { Text("Changes") }
              footer: { Text("Names, notes, sources, photos, coordinates, and identifiers are always preserved.") }

            Section {
                Button("Review bulk edit") { review() }
                    .disabled(selectedIDs.isEmpty
                              || (chosenStatus == nil && !editsDates
                                  && tripMembership == .unchanged))
            } footer: {
                Text("Nothing changes until the review is confirmed. If any selected record changes first, the entire edit is cancelled.")
            }

            Section {
                Button(!shownMarks.isEmpty && shownMarks.allSatisfy { selectedIDs.contains($0.id) }
                       ? "Clear visible selection" : "Select all visible") {
                    let visible = Set(shownMarks.map(\.id))
                    if !visible.isEmpty, visible.isSubset(of: selectedIDs) {
                        selectedIDs.subtract(visible)
                    } else {
                        selectedIDs.formUnion(visible)
                    }
                }
                ForEach(shownMarks) { mark in
                    Button { toggle(mark.id) } label: {
                        HStack {
                            Image(systemName: selectedIDs.contains(mark.id)
                                  ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedIDs.contains(mark.id) ? .green : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mark.name).foregroundStyle(.primary)
                                Text("\(mark.kind.title) · \(mark.status.title)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            } header: { Text("Selected: \(selectedIDs.count)") }

            if let completedText {
                Section { Label(completedText, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            }
        }
        .searchable(text: $searchText, prompt: "Search saved places")
        .navigationTitle("Bulk edit places")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $plan) { reviewed in
            BulkPlaceEditReviewView(plan: reviewed, onApply: { apply(reviewed) })
        }
        .alert("Bulk edit could not be completed", isPresented: Binding(
            get: { errorText != nil }, set: { if !$0 { errorText = nil } }
        )) { Button("OK", role: .cancel) {} } message: { Text(errorText ?? "") }
    }

    private func toggle(_ id: UUID) {
        if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
    }

    private func review() {
        do {
            plan = try BulkPlaceEdit.preview(
                rows: marks.marks.map(BackupService.MarkDTO.init), selectedIDs: selectedIDs,
                changes: BulkPlaceEdit.Changes(
                    status: chosenStatus,
                    startDate: editsDates && !clearsDates ? startDate : nil,
                    endDate: editsDates && !clearsDates ? endDate : nil,
                    replacesDates: editsDates,
                    tripMembership: tripMembership),
                trips: SavedTripStore.shared.trips)
        } catch { errorText = error.localizedDescription }
    }

    private func apply(_ reviewed: BulkPlaceEdit.Plan) {
        do {
            try BulkPlaceEdit.apply(reviewed, marks: marks.marks, context: context)
            plan = nil
            marks.reload()
            completedText = String(localized: "Updated \(reviewed.after.count) places. You can undo this from Change History.")
            selectedIDs.removeAll()
        } catch {
            plan = nil
            marks.reload()
            errorText = error.localizedDescription
        }
    }
}

private struct BulkPlaceEditReviewView: View {
    let plan: BulkPlaceEdit.Plan
    let onApply: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Review") {
                    LabeledContent("Exact records", value: "\(plan.after.count)")
                    if let status = plan.changes.status {
                        LabeledContent("New status", value: status.title)
                    }
                    if plan.changes.replacesDates {
                        LabeledContent("Dates", value: plan.changes.startDate == nil
                                       ? String(localized: "Clear")
                                       : String(localized: "Replace"))
                    }
                    if case .addToTrip(let id) = plan.changes.tripMembership,
                       let trip = plan.tripsAfter.first(where: { $0.id == id }) {
                        LabeledContent(
                            "Trip", value: trip.title.isEmpty
                            ? String(localized: "Untitled trip") : trip.title)
                    }
                    if case .removeFromTrip(let id) = plan.changes.tripMembership,
                       let trip = plan.tripsAfter.first(where: { $0.id == id }) {
                        LabeledContent(
                            "Removed from trip", value: trip.title.isEmpty
                            ? String(localized: "Untitled trip") : trip.title)
                    }
                }
                Section("Protected") {
                    Label("Names, notes, sources, photo counts, coordinates, and IDs stay unchanged.",
                          systemImage: "lock.shield.fill")
                }
            }
            .navigationTitle("Confirm bulk edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply") { onApply() } }
            }
        }
    }
}

struct ChangeHistoryView: View {
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context
    @State private var history = TravelChangeHistoryStore.shared
    @State private var pendingUndo: TravelChangeHistory.Entry?
    @State private var errorText: String?

    var body: some View {
        Group {
            if history.entries.isEmpty {
                MapsakeStateView(
                    state: .noData, title: String(localized: "No changes to undo"),
                    message: String(localized: "Reviewed edits made from this version onward appear here on this device."),
                    actionTitle: nil, action: nil)
            } else {
                List {
                    ForEach(history.entries) { entry in
                        Button { pendingUndo = entry } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.title).foregroundStyle(.primary)
                                    Text(entry.date, style: .relative)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "arrow.uturn.backward.circle")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Change History")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Undo this change?", isPresented: Binding(
            get: { pendingUndo != nil }, set: { if !$0 { pendingUndo = nil } }
        )) {
            Button("Undo change") { undo() }
            Button("Cancel", role: .cancel) { pendingUndo = nil }
        } message: {
            Text("Mapsake will reverse only this exact operation. If its records changed afterward, nothing will be altered.")
        }
        .alert("Change could not be undone", isPresented: Binding(
            get: { errorText != nil }, set: { if !$0 { errorText = nil } }
        )) { Button("OK", role: .cancel) {} } message: { Text(errorText ?? "") }
    }

    private func undo() {
        guard let entry = pendingUndo else { return }
        do {
            try history.undo(
                entry, marks: marks.marks, profile: marks.profile, context: context)
            pendingUndo = nil
            marks.reload()
        } catch {
            pendingUndo = nil
            marks.reload()
            errorText = error.localizedDescription
        }
    }
}

struct DataHealthView: View {
    @Environment(MarkController.self) private var marks
    @State private var snapshot: DataHealthSnapshot?
    @State private var shareItem: ShareableFile?

    var body: some View {
        List {
            if let snapshot {
                Section("Status") {
                    healthRow("Integrity check", snapshot.duplicateCandidateCount == 0
                              ? String(localized: "Passed")
                              : String(localized: "Review suggested"),
                              snapshot.duplicateCandidateCount == 0 ? "checkmark.shield.fill" : "exclamationmark.shield")
                    healthRow("iCloud", snapshot.iCloudSummary, "icloud")
                    healthRow("Latest JSON backup", snapshot.backupDate?.formatted(date: .abbreviated, time: .shortened)
                              ?? String(localized: "Not recorded yet"), "externaldrive")
                }
                Section("Review") {
                    NavigationLink {
                        DuplicatePlaceRepairView()
                    } label: {
                        LabeledContent("Duplicate candidates", value: "\(snapshot.duplicateCandidateCount)")
                    }
                    LabeledContent(
                        "Protected source matches", value: "\(snapshot.protectedSourceMatchCount)")
                    LabeledContent("Unfinished imports", value: "\(snapshot.pendingImportCount)")
                    LabeledContent("Inaccessible photos", value: "\(snapshot.inaccessiblePhotoCount)")
                }
                Section("Local storage") {
                    LabeledContent("Mapsake files", value: ByteCountFormatter.string(
                        fromByteCount: snapshot.storageBytes, countStyle: .file))
                    LabeledContent("Saved places", value: "\(snapshot.placeCount)")
                    LabeledContent("Saved trips", value: "\(snapshot.tripCount)")
                }
                Section {
                    Button { share(snapshot.shareableReport) } label: {
                        Label("Share private diagnostics", systemImage: "square.and.arrow.up")
                    }
                } footer: {
                    Text("Protected source matches are the same place supported by different sources, such as an import and photos. Mapsake keeps those records separate so provenance is never discarded. The shared report contains counts and status only.")
                }
            } else {
                ProgressView("Checking without changing data")
            }
        }
        .navigationTitle("Data Health")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .refreshable { await refresh() }
        .sheet(item: $shareItem) { ActivityView(items: [$0.url]) }
    }

    @ViewBuilder
    private func healthRow(_ title: LocalizedStringKey, _ value: String, _ icon: String) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
    }

    private func refresh() async {
        let diagnostics = await Task.detached(priority: .utility) {
            let policy = PhotoAccessSnapshotStore.policySnapshot()
            let inaccessible = PhotoMetadataStore.load().keys.reduce(into: 0) { count, id in
                if !policy.allows(id) { count += 1 }
            }
            return (inaccessible, Self.localStorageBytes())
        }.value
        let pending = ImportCheckpointRepository.shared.pending == nil ? 0 : 1
        snapshot = DataHealthProjection.build(
            marks: marks.marks, trips: SavedTripStore.shared.trips,
            inaccessiblePhotoCount: diagnostics.0, pendingImportCount: pending,
            storageBytes: diagnostics.1,
            backupDate: UserDefaults.standard.object(forKey: "dataHealth.lastBackupAt") as? Date,
            iCloudSummary: DataSyncStatus.shared.title)
        UserDefaults.standard.set(Date.now, forKey: "dataHealth.lastIntegrityCheckAt")
        Log.data.info("Data Health completed a read-only integrity projection")
    }

    private func share(_ report: String) {
        let data = Data(report.utf8)
        shareItem = ShareableFile(url: BackupService.writeTemp(
            data, fileName: "mapsake-data-health.txt"))
    }

    nonisolated private static func localStorageBytes() -> Int64 {
        guard let base = try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: false),
              let enumerator = FileManager.default.enumerator(
                at: base, includingPropertiesForKeys: [.fileSizeKey],
                options: [.skipsHiddenFiles]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}

struct SettingsToolsView: View {
    @Environment(AppState.self) private var appState
    @State private var searchText = ""
    @State private var pendingReset: SettingsFeatureDescriptor?
    @State private var shareItem: ShareableFile?
    @State private var importFeature: SettingsFeatureDescriptor?
    @State private var choosingImport = false
    @State private var importReview: SettingsPreferenceImport.Review?
    @State private var importError: String?

    private var shown: [SettingsFeatureDescriptor] {
        guard !searchText.isEmpty else { return SettingsSafetyCatalog.features }
        return SettingsSafetyCatalog.features.filter {
            $0.title.localizedCaseInsensitiveContains(searchText)
                || $0.keywords.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        List(shown) { feature in
            Section {
                NavigationLink {
                    SettingsFeatureDestinationView(featureID: feature.id)
                } label: {
                    Label(feature.title, systemImage: feature.icon)
                }
                LabeledContent("Changed from defaults", value: "\(changedCount(feature))")
                Button { export(feature) } label: {
                    Label("Export these settings", systemImage: "square.and.arrow.up")
                }
                Button {
                    importFeature = feature
                    choosingImport = true
                } label: {
                    Label("Import these settings", systemImage: "square.and.arrow.down")
                }
                .accessibilityIdentifier("settings.import.\(feature.id)")
                Button(role: .destructive) { pendingReset = feature } label: {
                    Label("Reset only this feature", systemImage: "arrow.counterclockwise")
                }
            } header: { Text(feature.title) }
              footer: { Text("Reset and export include preferences only. Travel data is never read, changed, or removed.") }
        }
        .searchable(text: $searchText, prompt: "Search Settings")
        .navigationTitle("Settings Tools")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $shareItem) { ActivityView(items: [$0.url]) }
        .fileImporter(isPresented: $choosingImport, allowedContentTypes: [.json]) { result in
            guard let feature = importFeature else { return }
            do {
                importReview = try SettingsPreferenceImport.read(result.get(), featureID: feature.id)
            } catch {
                if (error as? CocoaError)?.code != .userCancelled { importError = error.localizedDescription }
            }
        }
        .alert("Import settings", isPresented: Binding(
            get: { importReview != nil }, set: { if !$0 { importReview = nil } }
        )) {
            Button("Import settings") { applyImport() }
            Button("Cancel", role: .cancel) { importReview = nil }
        } message: {
            Text("\(importReview?.values.count ?? 0) settings will be restored. Only settings included in this file will change. Missing settings and all travel data stay untouched.")
        }
        .alert("Settings import", isPresented: Binding(
            get: { importError != nil }, set: { if !$0 { importError = nil } }
        )) {
            Button("OK") { importError = nil }
        } message: { Text(importError ?? "") }
        .alert("Reset these settings?", isPresented: Binding(
            get: { pendingReset != nil }, set: { if !$0 { pendingReset = nil } }
        )) {
            Button("Reset settings", role: .destructive) { reset() }
            Button("Cancel", role: .cancel) { pendingReset = nil }
        } message: {
            Text("Only this feature's preferences return to defaults. Your places, trips, photos, notes, passport data, and friends are untouched.")
        }
    }

    private func changedCount(_ feature: SettingsFeatureDescriptor) -> Int {
        feature.preferenceKeys.reduce(into: 0) { count, key in
            if SettingsSafetyCatalog.differsFromDefault(key) { count += 1 }
        }
    }

    private func applyImport() {
        guard let review = importReview else { return }
        review.apply()
        appState.applyRestoredPreferences(review.values)
        Log.data.info("Restored \(review.values.count, privacy: .public) reviewed settings for \(review.featureID, privacy: .public)")
        UserDefaults.standard.removeObject(forKey: "export.lastSignature")
        ConfigurationSyncSignal.changed()
        NotificationCenter.default.post(name: .configurationSyncDidApply, object: nil)
        importReview = nil
    }

    private func export(_ feature: SettingsFeatureDescriptor) {
        var values: [String: Any] = [:]
        for key in feature.preferenceKeys {
            if let value = UserDefaults.standard.object(forKey: key) { values[key] = value }
        }
        let safe = (try? SettingsSafetyCatalog.exportPayload(featureID: feature.id, values: values)) ?? [:]
        guard JSONSerialization.isValidJSONObject(safe),
              let data = try? JSONSerialization.data(withJSONObject: [
                "feature": feature.id, "settings": safe,
            ], options: [.prettyPrinted, .sortedKeys]) else { return }
        shareItem = ShareableFile(url: BackupService.writeTemp(
            data, fileName: "mapsake-\(feature.id)-settings.json"))
    }

    private func reset() {
        guard let feature = pendingReset else { return }
        for key in feature.preferenceKeys where SettingsSafetyCatalog.isSafePreferenceKey(key) {
            UserDefaults.standard.removeObject(forKey: key)
        }
        switch feature.id {
        case "appearance":
            appState.themeMode = .system
            appState.resetColors()
        case "mapGlobe":
            appState.globeAutoRotate = false
            appState.showAtlasLensSelector = false
            appState.mapDetailLabels = true
            appState.mapLabelMode = .flags
            appState.mapFlagPresentation = .emoji
            appState.hideUnmarkedFlags = false
            appState.hideStatusOnBoundaryFlags = false
            appState.timeZoneStandardColors = false
            appState.atlasFillStyle = .fill
            appState.showStateFlags = false
            appState.countryFlagMaximumDistance =
                AtlasFlagVisibilityPolicy.countryDefaultMaximumDistance
            appState.regionFlagMaximumDistance =
                AtlasFlagVisibilityPolicy.regionDefaultMaximumDistance
            appState.showPhotoPins = true
            appState.photoPinZoom = 3_500_000
            appState.statesWorldwide = false
            appState.statesContinents = []
            appState.statesCountries = ["US", "CA"]
            appState.countMode = .un
            appState.countryCountOverrides = WorldCount.defaultOverrides
            appState.transcontinentalChoices = [:]
        case "photoRoutes":
            let defaults = PhotoRouteStyle.default
            appState.showPhotoRoutes = false
            appState.photoRouteGroupingMode = .timeGaps
            appState.photoRouteLineStyle = defaults.lineStyle
            appState.photoRouteArrowStyle = defaults.arrowStyle
            appState.photoRouteLabelStyle = defaults.labelStyle
            appState.photoRouteMaximumGap = defaults.maximumGap
            appState.photoRouteMaximumDistanceMeters =
                PhotoRouteDistancePolicy.defaultMaximumMeters()
            appState.photoRouteColor = Color(hexRGBA: defaults.colorHex) ?? .blue
            appState.photoRouteDirectionShading = defaults.directionShading
            appState.photoRouteLineWidth = defaults.lineWidth
        case "features":
            appState.wikiInfoEnabled = false
            appState.oecInfoEnabled = false
            appState.weatherInfoEnabled = false
            appState.weatherTemperatureUnit = Locale.current.measurementSystem == .us
                ? .fahrenheit : .celsius
        case "widgets":
            WidgetCustomizationStore.save(.default)
        default: break
        }
        pendingReset = nil
        ConfigurationSyncSignal.changed()
        UserDefaults.standard.removeObject(forKey: "export.lastSignature")
        NotificationCenter.default.post(name: .configurationSyncDidApply, object: nil)
        Log.app.info("Reset one whitelisted settings feature without reading travel data")
    }
}

struct SettingsFeatureDestinationView: View {
    let featureID: String
    @AppStorage(MovementFeature.defaultsKey) private var movementEnabled = MovementFeature.defaultEnabled

    @ViewBuilder
    var body: some View {
        switch featureID {
        case "appearance": AppearanceSettingsView()
        case "mapGlobe": MapGlobeSettingsView()
        case "photoRoutes": PhotoRouteSettingsView()
        case "features": FeatureSettingsView()
        case "widgets": WidgetSettingsView()
        case "accessibility": AccessibilityMotionSettingsView()
        case "security": SecuritySettingsView()
        case "dataHealth": DataHealthView()
        case "manageData": ManageDataView()
        case "movementData" where movementEnabled: MovementDataView()
        case "movementDashboard" where movementEnabled: MovementDashboardCustomization(embedded: true)
        case "storageConsumption": StorageConsumptionView()
        case "remoteAI": RemoteMCPSettingsView()
        case "provenance": ProvenanceReviewView()
        case "bulkEdit": BulkPlaceEditView()
        case "changeHistory": ChangeHistoryView()
        case "feedback": FeedbackView()
        default: ContentUnavailableView(
            "Setting not available", systemImage: "gearshape",
            description: Text("Try searching Settings again."))
        }
    }
}

struct SettingsSearchResultsView: View {
    let query: String
    @AppStorage(MovementFeature.defaultsKey) private var movementEnabled = MovementFeature.defaultEnabled

    private var matches: [SettingsFeatureDescriptor] {
        (SettingsSafetyCatalog.features + SettingsSafetyCatalog.navigationFeatures).filter {
            (movementEnabled || !["movementData", "movementDashboard"].contains($0.id)) && (
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.keywords.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        Section("Search results") {
            if matches.isEmpty {
                Label("No matching settings", systemImage: "magnifyingglass")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(matches) { feature in
                    NavigationLink {
                        SettingsFeatureDestinationView(featureID: feature.id)
                    } label: {
                        Label(feature.title, systemImage: feature.icon)
                    }
                }
            }
        }
    }
}

struct AccessibilityMotionSettingsView: View {
    @AppStorage("settings.accessibility.mapAnimation") private var mapAnimation = true
    @AppStorage("settings.accessibility.confetti") private var confetti = true
    @AppStorage("settings.accessibility.haptics") private var haptics = true
    @AppStorage("settings.accessibility.routeMotion") private var routeMotion = true
    @AppStorage("settings.accessibility.highContrast") private var highContrast = false
    @AppStorage("settings.accessibility.largerControls") private var largerControls = false
    @AppStorage("settings.accessibility.textDensity") private var compactText = false
    @AppStorage("settings.accessibility.toolbarLabels") private var toolbarLabels = true

    var body: some View {
        List {
            Section {
                Toggle("Map animation", isOn: $mapAnimation)
                Toggle("Celebrations and confetti", isOn: $confetti)
                Toggle("Haptics", isOn: $haptics)
                Toggle("Photo Route motion", isOn: $routeMotion)
            } header: {
                Text("Motion & effects")
            } footer: {
                Text("Mapsake always respects the system Reduce Motion setting. These controls can reduce effects further.")
            }
            Section {
                Toggle("Higher contrast", isOn: $highContrast)
                Toggle("Larger controls", isOn: $largerControls)
                Toggle("Compact text density", isOn: $compactText)
                Toggle("Toolbar labels on larger screens", isOn: $toolbarLabels)
            } header: {
                Text("Readability")
            } footer: {
                Text("Dynamic Type and VoiceOver continue to follow system Accessibility settings.")
            }
        }
        .navigationTitle("Accessibility & Motion")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct GlobalSearchView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.dismiss) private var dismiss
    @Query private var friends: [Friend]
    @State private var tripStore = SavedTripStore.shared
    @State private var searchText = ""
    @State private var documents: [GlobalSearchDocument] = []
    @State private var gazetteerDocuments: [GlobalSearchDocument] = []

    var body: some View {
        let results = GlobalSearchIndex.search(
            searchText, in: documents + gazetteerDocuments)
        NavigationStack {
            Group {
                if results.isEmpty {
                    MapsakeStateView(
                        state: .noMatches, title: String(localized: "No matching results"),
                        message: String(localized: "Try a place, trip, setting, or action."),
                        actionTitle: nil, action: nil)
                } else {
                    List(results) { document in
                        resultRow(document)
                    }
                }
            }
            .navigationTitle("Search Mapsake")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Places, trips, settings, and actions")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
            .task(id: marks.revision) { rebuildIndex() }
            .task(id: searchText) { await searchGazetteer() }
            .onChange(of: friends.map { "\($0.id.uuidString):\($0.displayName)" }) {
                _, _ in rebuildIndex()
            }
            .onChange(of: tripStore.trips) { _, _ in rebuildIndex() }
        }
    }

    @ViewBuilder
    private func resultRow(_ document: GlobalSearchDocument) -> some View {
        switch document.destination {
        case .gazetteer(let place):
            NavigationLink {
                PlaceDetailView(place: place)
            } label: { searchLabel(document) }
        case .featuredDestination(let id):
            if let destination = FeaturedDestinationCatalog.destinations.first(where: { $0.id == id }) {
                NavigationLink {
                    FeaturedDestinationDetailView(destination: destination)
                } label: { searchLabel(document) }
            }
        case .travelGames:
            NavigationLink {
                TravelGamesView().environment(appState).environment(marks)
            } label: { searchLabel(document) }
        case .friend(let id):
            if let friend = friends.first(where: { $0.id == id }) {
                NavigationLink {
                    FriendDetailView(friend: friend)
                        .environment(appState).environment(marks)
                } label: { searchLabel(document) }
            }
        case .settings(let featureID):
            NavigationLink {
                SettingsFeatureDestinationView(featureID: featureID)
            } label: { searchLabel(document) }
        default:
            Button { open(document.destination) } label: { searchLabel(document) }
                .buttonStyle(.plain)
        }
    }

    private func searchLabel(_ document: GlobalSearchDocument) -> some View {
        HStack {
            Image(systemName: document.category.icon).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(document.title).foregroundStyle(.primary)
                Text(document.subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func open(_ destination: GlobalSearchDocument.Destination) {
        switch destination {
        case .place(let markID, _, _, _):
            appState.pendingNavigation = .placeRecord(markID)
        case .trip(let id): appState.pendingNavigation = .trip(id)
        case .featuredDestination, .travelGames, .friend, .gazetteer, .settings: break
        case .navigation(let navigation): appState.pendingNavigation = navigation
        }
        dismiss()
    }

    private func rebuildIndex() {
        documents = GlobalSearchIndex.build(
            marks: marks.marks, trips: tripStore.trips,
            friends: friends.map { GlobalSearchFriend(id: $0.id, displayName: $0.displayName) })
    }

    private func searchGazetteer() async {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else {
            gazetteerDocuments = []
            return
        }
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        let places = await Task.detached(priority: .userInitiated) {
            GazetteerService.shared.search(query, limit: 32)
        }.value
        guard !Task.isCancelled,
              searchText.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
        gazetteerDocuments = GlobalSearchIndex.gazetteerDocuments(places)
    }
}

private extension GlobalSearchCategory {
    var icon: String {
        switch self {
        case .place: "mappin.and.ellipse"
        case .trip: "suitcase.rolling"
        case .photo: "photo.stack"
        case .park: "leaf.fill"
        case .game: "gamecontroller.fill"
        case .friend: "person.2.fill"
        case .setting: "gearshape"
        case .action: "bolt.fill"
        }
    }
}

struct MapsakeStateView: View {
    let state: ContentAvailability
    let title: String
    let message: String
    let actionTitle: String?
    let action: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: state.icon)
        } description: {
            Text(message)
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private extension ContentAvailability {
    var icon: String {
        switch self {
        case .content: "checkmark.circle"
        case .noData: "tray"
        case .noMatches: "magnifyingglass"
        case .permissionRequired: "hand.raised"
        case .loading: "hourglass"
        case .error: "exclamationmark.triangle"
        }
    }
}
