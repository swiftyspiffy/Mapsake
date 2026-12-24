//
//  RecordSettingsView.swift
//  Mapsake
//
//  "Photo filters": the user decides which imported photos count toward the map. Devices,
//  altitude/speed caps (to drop in-flight shots), per-level minimum photo counts, an exclude
//  list, and screenshot/edited toggles. Edits remain local until a read-only derivation is
//  reviewed and explicitly applied. The existing photo-map rebuild then updates the map
//  from cached metadata without re-reading the photo library.
//

import SwiftUI
import OSLog

struct RecordSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(MarkController.self) private var marks

    // Local mirrors of RecordSettings so controls bind and changes are detectable.
    @State private var units = RecordSettings.measurementSystem
    @State private var altOn = RecordSettings.altitudeEnabled
    @State private var maxAlt = RecordSettings.maxAltitudeMeters          // meters (base)
    @State private var spdOn = RecordSettings.speedEnabled
    @State private var maxSpd = RecordSettings.maxSpeedMetersPerSec       // m/s (base)
    @State private var minCounts = RecordSettings.minCounts
    @State private var disabledDevices = RecordSettings.disabledDevices
    @State private var blacklist = RecordSettings.blacklist
    @State private var excludeScreenshots = RecordSettings.excludeScreenshots
    @State private var excludeEdited = RecordSettings.excludeEdited

    @State private var devices: [PhotoMetadataStore.DeviceStat] = []
    @State private var unknownAppleCount = 0
    @State private var showExcludePicker = false
    @State private var baseline = PhotoFilterConfiguration()
    @State private var review: PhotoFilterReview?
    @State private var reviewing = false
    @State private var previewTask: Task<Void, Never>?
    @State private var reviewError = false

    private var proposed: PhotoFilterConfiguration {
        var value = baseline
        value.units = units.rawValue; value.altitudeEnabled = altOn; value.maxAltitude = maxAlt
        value.speedEnabled = spdOn; value.maxSpeed = maxSpd
        value.minCounts = minCounts; value.disabledDevices = disabledDevices; value.blacklist = blacklist
        value.excludeScreenshots = excludeScreenshots; value.excludeEdited = excludeEdited
        return value
    }

    var body: some View {
        NavigationStack {
            List {
                devicesSection
                altitudeSpeedSection
                minimumSection
                excludeSection
                photoTypesSection
            }
            .navigationTitle("Photo filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Preview changes") { previewTask = Task { await preview() } }
                        .disabled(proposed == baseline || reviewing || marks.rebuildingPhotos)
                        .accessibilityIdentifier("photoFilters.preview")
                }
            }
            .overlay { if reviewing { ProgressView("Reviewing changes…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) } }
            .sheet(item: $review) { value in
                PhotoFilterReviewView(review: value) {
                    guard value.fingerprint == PhotoMetadataStore.projectionFingerprint,
                          value.marksRevision == marks.revision, baseline == PhotoFilterConfiguration() else {
                        review = nil; reviewError = true; return
                    }
                    proposed.apply()
                    PhotoIndexCoordinator.filtersDidChange(reason: "Photo filters")
                    Log.imports.info("Applied reviewed photo filters")
                    review = nil; dismiss()
                }
            }
            .alert("Preview needs updating", isPresented: $reviewError) {
                Button("Reload saved filters") { reloadFilters() }
                Button("Continue editing", role: .cancel) {}
            } message: {
                Text("Your library or saved places changed. Preview the changes again before applying.")
            }
            .onAppear { reloadDevices() }
            .onDisappear { previewTask?.cancel() }
            .sheet(isPresented: $showExcludePicker) {
                ExcludePlacePicker { kind, id, name in
                    blacklist[RecordSettings.blacklistKey(kind, id)] = name
                    changed()
                }
            }
        }
    }

    // MARK: Devices (item 3)

    private var devicesSection: some View {
        Section {
            if devices.isEmpty {
                Text("No photos imported yet. Import from Photos and the cameras behind them will appear here.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if devices.count <= 6 {
                // A short list just lays out as normal rows.
                ForEach(devices) { dev in deviceToggle(dev) }
            } else {
                // A long list (some users have many devices) scrolls inside a capped area so it
                // can't push the rest of the page out of reach.
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(devices) { dev in
                            deviceToggle(dev)
                            if dev.id != devices.last?.id { Divider() }
                        }
                    }
                }
                .frame(height: 320)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            }
            PhotoCameraBackfillButton(unknownCount: unknownAppleCount) {
                reloadDevices()
                changed()
            }
        } header: {
            Text(devices.count > 6
                 ? String(localized: "Devices (\(devices.count))")
                 : String(localized: "Devices"))
        } footer: {
            Text("Turn a camera off to drop its photos from your map. Example: a friend AirDropped you shots from their phone and you don't want those places counted as yours.")
        }
    }

    private func deviceToggle(_ dev: PhotoMetadataStore.DeviceStat) -> some View {
        Toggle(isOn: deviceBinding(dev.name)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(dev.name)
                let count = dev.count == 1
                    ? String(localized: "1 photo") : String(localized: "\(dev.count) photos")
                Text("\(count)\(dateRange(dev.first, dev.last))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
    }

    private func deviceBinding(_ name: String) -> Binding<Bool> {
        Binding(get: { !disabledDevices.contains(name) },
                set: { on in
                    if on { disabledDevices.remove(name) } else { disabledDevices.insert(name) }
                    changed()
                })
    }

    private func reloadDevices() {
        let cache = PhotoMetadataStore.load()
        devices = PhotoMetadataStore.devices(cache)
        unknownAppleCount = PhotoCameraMetadataBackfill.eligibleAssetIDs(cache: cache).count
    }

    // MARK: Altitude & speed (item 4)

    private var altitudeSpeedSection: some View {
        Section {
            Picker("Units", selection: $units) {
                ForEach(MeasurementSystem.allCases) { Text($0.label).tag($0) }
            }


            Toggle("Limit by altitude", isOn: $altOn)
                .accessibilityIdentifier("photoFilters.altitude")
                .onChange(of: altOn) { _, v in changed() }
            if altOn {
                VStack(alignment: .leading, spacing: 4) {
                    HStack { Text("Above"); Spacer(); Text(altitudeLabel).foregroundStyle(.secondary) }
                    Slider(value: $maxAlt, in: 0...12000, step: 100,
                           onEditingChanged: { if !$0 { changed() } })
                }
            }

            Toggle("Limit by speed", isOn: $spdOn)
                .onChange(of: spdOn) { _, v in changed() }
            if spdOn {
                VStack(alignment: .leading, spacing: 4) {
                    HStack { Text("Faster than"); Spacer(); Text(speedLabel).foregroundStyle(.secondary) }
                    Slider(value: $maxSpd, in: 0...280, step: 5,
                           onEditingChanged: { if !$0 { changed() } })
                }
            }
        } header: {
            Text("Altitude & speed")
        } footer: {
            Text("Drop photos taken too high or moving too fast, which usually means you were on a plane. Example: a window-seat shot over a country you flew across but never set foot in. Only photos that actually recorded altitude or speed are affected. Immich does not provide altitude or speed, so these filters do not affect Immich photos.")
        }
    }

    private var altitudeLabel: String {
        units == .metric ? "\(Int(maxAlt)) m" : "\(Int((maxAlt * 3.28084 / 100).rounded()) * 100) ft"
    }
    private var speedLabel: String {
        units == .metric ? "\(Int(maxSpd * 3.6)) km/h" : "\(Int(maxSpd * 2.23694)) mph"
    }

    // MARK: Minimum photos per place (item 5)

    private var minimumSection: some View {
        Section {
            ForEach(RecordSettings.countableKinds) { kind in
                Stepper(value: minCountBinding(kind), in: 0...50) {
                    HStack {
                        Label(kind.pluralTitle, systemImage: kind.systemImage)
                        Spacer()
                        let n = minCounts[kind.rawValue] ?? 0
                        Text(n == 0
                             ? String(localized: "Any")
                             : String(localized: "\(n)+ photos")).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Minimum photos to count a place")
        } footer: {
            Text("Only count a place once you have at least this many photos there. Example: set Countries to 5 so a single layover snapshot doesn't add a country, while leaving Cities at Any maps everywhere you really explored.")
        }
    }

    private func minCountBinding(_ kind: PlaceKind) -> Binding<Int> {
        Binding(get: { minCounts[kind.rawValue] ?? 0 },
                set: { v in
                    let clamped = max(0, v)
                    minCounts[kind.rawValue] = clamped
                    changed()
                })
    }

    // MARK: Exclude list (item 6)

    private var excludeSection: some View {
        Section {
            ForEach(blacklist.sorted { $0.value.localizedCaseInsensitiveCompare($1.value) == .orderedAscending }, id: \.key) { key, name in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                        Text(kindLabel(key)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Include") { removeExclude(key) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("photoFilters.include.\(key)")
                }
            }
            .onDelete(perform: removeExcludes)
            Button { showExcludePicker = true } label: {
                Label("Add a place to exclude", systemImage: "plus")
            }
        } header: {
            Text("Never include")
        } footer: {
            Text("Places listed here are skipped by every import. Example: you live near a border and your photos keep adding a neighboring country you've never actually visited.")
        }
    }

    private func kindLabel(_ key: String) -> String {
        guard let raw = key.split(separator: ":").first, let kind = PlaceKind(rawValue: String(raw)) else { return "" }
        return kind.title
    }

    private func removeExcludes(at offsets: IndexSet) {
        let sorted = blacklist.sorted { $0.value.localizedCaseInsensitiveCompare($1.value) == .orderedAscending }
        for i in offsets { blacklist[sorted[i].key] = nil }
        changed()
    }

    private func removeExclude(_ key: String) {
        blacklist[key] = nil
        changed()
    }

    // MARK: Screenshots / edited (item 7)

    private var photoTypesSection: some View {
        Section {
            Toggle("Exclude screenshots", isOn: $excludeScreenshots)
                .onChange(of: excludeScreenshots) { _, v in changed() }
            Toggle("Exclude edited photos", isOn: $excludeEdited)
                .onChange(of: excludeEdited) { _, v in changed() }
        } header: {
            Text("Photo types")
        } footer: {
            Text("Screenshots and edited images can carry a location that isn't a place you visited. Example: you crop and save a photo a friend sent, and it keeps their GPS tag.")
        }
    }

    // MARK: Helpers

    private func dateRange(_ first: Date?, _ last: Date?) -> String {
        guard let first else { return "" }
        let cal = Calendar.current
        let f = cal.component(.year, from: first)
        guard let last else { return " · \(f)" }
        let l = cal.component(.year, from: last)
        return f == l ? " · \(f)" : " · \(f) to \(l)"
    }

    private func changed() { review = nil }

    private func reloadFilters() {
        let current = PhotoFilterConfiguration()
        baseline = current; units = MeasurementSystem(rawValue: current.units) ?? .systemDefault
        altOn = current.altitudeEnabled; maxAlt = current.maxAltitude
        spdOn = current.speedEnabled; maxSpd = current.maxSpeed
        minCounts = current.minCounts; disabledDevices = current.disabledDevices; blacklist = current.blacklist
        excludeScreenshots = current.excludeScreenshots; excludeEdited = current.excludeEdited
        review = nil
    }

    private func preview() async {
        reviewing = true
        defer { reviewing = false }
        let settings = proposed
        let fingerprint = PhotoMetadataStore.projectionFingerprint
        let revision = marks.revision
        let worker = Task.detached(priority: .userInitiated) {
            Log.measure("photoFilters.preview") { ImportEngine.derivePhotoMarks(settings: settings, persistCache: false) }
        }
        let derivation = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
        guard !Task.isCancelled else { return }
        guard let derivation, settings == proposed, revision == marks.revision,
              fingerprint == PhotoMetadataStore.projectionFingerprint else { reviewError = true; return }
        review = PhotoFilterReview.build(derivation: derivation, settings: settings, marks: marks.marks,
            preservesSharedEvidence: DataSyncStatus.shared.modelStoreMode == .cloud,
            fingerprint: fingerprint, marksRevision: revision)
        Log.imports.info("Prepared read-only photo filter preview")
    }

}

/// A gazetteer search sheet for picking a place to add to the exclude list.
private struct ExcludePlacePicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [GazetteerPlace] = []
    let onPick: (PlaceKind, String, String) -> Void

    var body: some View {
        NavigationStack {
            List(results) { place in
                Button {
                    onPick(place.kind, place.rawID, place.name)
                    dismiss()
                } label: {
                    HStack {
                        Label(place.name, systemImage: place.kind.systemImage)
                        Spacer()
                        Text(place.localizedSubtitle.isEmpty ? place.kind.title : place.localizedSubtitle)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .overlay {
                if results.isEmpty {
                    ContentUnavailableView("Search to exclude", systemImage: "magnifyingglass",
                                           description: Text("Find a continent, country, region, city, or airport to skip on every import."))
                }
            }
            .navigationTitle("Exclude a place")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search places")
            .task(id: query) {
                // Debounced: only the settled query hits SQLite (was one search per keystroke).
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                results = query.trimmingCharacters(in: .whitespaces).isEmpty ? [] : GazetteerService.shared.search(query)
            }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Cancel") { dismiss() } } }
        }
    }
}
