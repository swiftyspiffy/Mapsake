import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers
import UIKit

struct MovementSettings: View {
    var snapshot: MovementSnapshot
    var readOnly: Bool
    var onEnable: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var preferences: MovementPreferences
    @State private var recorder = MovementRecorder.shared
    @State private var repository = MovementRepository.shared
    @State private var pendingRetention: Int?
    @State private var confirmRetention = false
    @State private var error: String?
    init(snapshot: MovementSnapshot, readOnly: Bool, onEnable: @escaping () -> Void) {
        self.snapshot = snapshot; self.readOnly = readOnly; self.onEnable = onEnable
        _preferences = State(initialValue: snapshot.preferences)
    }
    var body: some View {
        NavigationStack {
            Form {
                if recorder.canCapture && !readOnly {
                    Section("Recording") {
                        LabeledContent("Status", value: recorder.status)
                        Button(recorder.enabled ? String(localized: "Turn off recording") : String(localized: "Enable recording")) {
                            if recorder.enabled { recorder.setEnabled(false) } else { onEnable() }
                        }.accessibilityIdentifier("movement.settings.recording")
                        MovementPauseControls()
                        Picker("Capture quality", selection: $preferences.quality) {
                            ForEach(MovementQuality.allCases) { Text($0.title).tag($0) }
                        }.accessibilityIdentifier("movement.captureQuality")
                            .onChange(of: preferences.quality) { _, value in save(); recorder.quality = value; recorder.restart() }
                        Text("Balanced lets iOS pause when stationary. Battery Saver records coarse routes. Detailed records more points. Low Power Mode and high temperatures reduce capture detail.").font(.caption)
                        HStack {
                            Label("Background recovery", systemImage: "location.circle")
                            Spacer()
                            if recorder.permission == .authorizedAlways {
                                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                            } else {
                                Text(recorder.permission == .restricted ? String(localized: "Restricted") : recorder.permission == .notDetermined ? String(localized: "Not requested") : recorder.permission == .authorizedWhenInUse ? String(localized: "Limited") : String(localized: "Not allowed"))
                                    .foregroundStyle(.secondary)
                            }
                        }.accessibilityIdentifier("movement.backgroundRecovery.status")
                        if recorder.permission == .notDetermined {
                            Text("Enable recording to choose location permissions.").font(.caption).foregroundStyle(.secondary)
                        } else if recorder.permission != .authorizedAlways {
                            Button("Open location settings") {
                                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                            }.accessibilityIdentifier("movement.backgroundRecovery.settings")
                            Text("Choose Always in location settings to support recovery after system interruptions. Force quitting or revoking permission can stop recording.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Toggle("Add meaningful stops to Atlas", isOn: $preferences.automaticVisits)
                            .onChange(of: preferences.automaticVisits) { _, value in
                                preferences.automaticVisitsSince = value ? .now : nil
                                save()
                            }
                    }
                }
                if !recorder.canCapture && !readOnly {
                    Section("Recording") {
                        Picker("Capture quality", selection: $preferences.quality) {
                            ForEach(MovementQuality.allCases) { Text($0.title).tag($0) }
                        }.onChange(of: preferences.quality) { _, _ in save() }
                        Toggle("Add meaningful stops to Atlas", isOn: $preferences.automaticVisits).onChange(of: preferences.automaticVisits) { _, value in preferences.automaticVisitsSince = value ? .now : nil; save() }
                    }
                }
                Section("Storage") {
                    LabeledContent("Loaded history", value: ByteCountFormatter.string(fromByteCount: Int64(snapshot.bytes), countStyle: .file))
                    if !readOnly {
                        Picker("Keep full detail", selection: Binding(get: { preferences.retentionDays }, set: { days in
                            if days > 0 && (preferences.retentionDays == 0 || days < preferences.retentionDays) {
                                pendingRetention = days; confirmRetention = true
                            } else { preferences.retentionDays = days; save() }
                        })) {
                            Text("30 days").tag(30); Text("90 days").tag(90); Text("180 days").tag(180)
                            Text("One year").tag(365); Text("Forever").tag(0)
                        }
                        Text("Older history keeps timed routes, stops, corrections, and statistics. Compaction removes some exact samples. Increasing retention cannot restore removed samples.").font(.caption)
                    }
                    if recorder.canCapture { LabeledContent("Watch or local batches awaiting sync", value: (recorder.pendingBatches + MovementCompanionStatus.shared.pending).formatted()) }
                }
                if !readOnly {
                    Section("Dashboard") {
                        NavigationLink("Customize dashboard") { MovementDashboardCustomization(embedded: true) }
                            .accessibilityIdentifier("movement.settings.customize")
                        Text("Choose your colors, progress metric, daily target, and dashboard cards.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("Privacy") {
                    Text("Recording is enabled separately on each device. Your private iCloud setting controls history sync. Watch recordings remain on Watch until the phone confirms they were saved.")
                    Text("Routes and private names stay out of public maps, Friends, widgets, and AI access. Automatic Atlas place records follow your existing sharing settings.")
                    if !readOnly {
                        NavigationLink("Movement data") { MovementDataView() }
                        Text("Backups, imports, exports, and deletion are in Settings, Your data, Movement data.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.navigationTitle("Movement settings")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .confirmationDialog("Compact older movement history?", isPresented: $confirmRetention, titleVisibility: .visible) {
                    Button("Compact older history", role: .destructive) {
                        if let days = pendingRetention { preferences.retentionDays = days; save() }
                    }
                    Button("Cancel", role: .cancel) { pendingRetention = nil }
                } message: { Text("Some exact samples older than the selected window will be removed. Routes and statistics remain. Export a full backup first if you need all original samples.") }
                .alert("Movement needs attention", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                    Button("OK") { error = nil }
                } message: { Text(error ?? "") }
        }
    }
    private func save() {
        do {
            try repository.save(preferences, key: "preferences")
            Task { do { try await repository.compact(retentionDays: preferences.retentionDays) } catch { self.error = String(localized: "History compaction failed. Original data has been preserved.") } }
        } catch { self.error = String(localized: "Movement settings could not be saved.") }
    }
}

#if targetEnvironment(macCatalyst)
struct MovementFileExport: Transferable {
    let url: URL
    let directory: URL
    var fileName: String { url.lastPathComponent }
    init(url source: URL) throws {
        directory = TemporaryFileStore.makeURL(prefix: "movement-export", pathExtension: "")
        url = directory.appendingPathComponent("MapsakeMovement." + source.pathExtension)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: source, to: url)
    }
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .data) { SentTransferredFile($0.url) }
            .suggestedFileName { $0.fileName }
    }
}
#endif

struct MovementLegEditor: View {
    let leg: MovementLeg
    let name: String
    var mergeRange: DateInterval? = nil
    var timeZone: TimeZone = .current
    @Environment(\.dismiss) private var dismiss
    @State private var mode = MovementMode.unknown
    @State private var privateName = ""
    @State private var excluded = false
    @State private var splitAt = Date.now
    @State private var split = false
    @State private var merge = false
    @State private var confirmDelete = false
    @State private var error = false
    var body: some View {
        NavigationStack {
            Form {
                Section("Details") {
                    LabeledContent("From", value: dateText(leg.start))
                    LabeledContent("Through", value: dateText(leg.end))
                    LabeledContent("Time zone", value: timeZone.identifier)
                    LabeledContent("Source", value: leg.deviceID.hasPrefix("watch") ? String(localized: "Apple Watch") : String(localized: "iPhone"))
                    LabeledContent("Quality", value: leg.compacted ? String(localized: "Compacted") : String(localized: "Original observations"))
                    if let accuracy = leg.points.map(\.accuracy).max() {
                        LabeledContent("Largest accuracy radius", value: Measurement(value: accuracy, unit: UnitLength.meters).formatted())
                    }
                    if let speed = leg.points.compactMap(\.speed).max() {
                        LabeledContent("Maximum observed speed", value: Measurement(value: speed, unit: UnitSpeed.metersPerSecond).formatted())
                    }
                    if leg.gap { Text("No distance or travel mode is inferred through this gap.") }
                }
                if !leg.gap {
                    Section("Correct history") {
                        Picker("Transport", selection: $mode) { ForEach(MovementMode.allCases) { Text($0.title).tag($0) } }
                        if leg.isStop { TextField("Private place name", text: $privateName) }
                        Toggle("Exclude from insights", isOn: $excluded)
                        Toggle("Split this period", isOn: $split)
                        if split { DatePicker("Split at", selection: $splitAt, in: leg.start...leg.end) }
                        if let mergeRange {
                            Toggle("Merge adjacent periods", isOn: $merge)
                            if merge { LabeledContent("Merged period", value: dateText(mergeRange.start) + " · " + dateText(mergeRange.end)) }
                        }
                        Text("Corrections apply to Movement. Existing Atlas dates, notes, and trip membership are preserved.").font(.caption)
                    }
                }
                Section {
                    Button("Delete this period", role: .destructive) { confirmDelete = true }
                    Text("Deleting Movement does not delete existing Atlas place records.").font(.caption)
                }
            }.environment(\.timeZone, timeZone).navigationTitle(name)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") { save(deleted: false) } }
                }
                .onAppear {
                    mode = leg.mode; excluded = leg.excluded
                    privateName = leg.name ?? ""; splitAt = leg.start.addingTimeInterval(leg.end.timeIntervalSince(leg.start) / 2)
                }
                .confirmationDialog("Delete this movement period?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete this period", role: .destructive) { save(deleted: true) }
                } message: { Text("This period will be removed from Movement on your synced devices. Existing Atlas place records are preserved.") }
                .alert("Correction could not be saved", isPresented: $error) { Button("OK") {} }
        }
    }
    private func dateText(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: timeZone))
    }
    private func save(deleted: Bool) {
        do {
            let edit = MovementEdit(start: merge ? mergeRange?.start ?? leg.start : leg.start, end: merge ? mergeRange?.end ?? leg.end : leg.end, mode: mode, name: privateName.isEmpty ? nil : String(privateName.prefix(200)),
                                    excluded: excluded, deleted: deleted, splitAt: split ? splitAt : nil, merge: merge)
            var changes = [("\(deleted ? "delete" : "edit"):\(leg.id)", try JSONEncoder().encode(edit))]
            if !deleted, leg.isStop, !privateName.isEmpty, let point = leg.points.first {
                var place = try MovementRepository.shared.privatePlace(near: point) ?? MovementPrivatePlace(name: privateName, latitude: point.latitude, longitude: point.longitude)
                place.name = String(privateName.prefix(200))
                changes.append(("place:\(place.id.uuidString)", try JSONEncoder().encode(place)))
            }
            try MovementRepository.shared.saveChanges(changes)
            if deleted { Task { try? await MovementRepository.shared.purgeDeleted() } }
            dismiss()
        } catch { self.error = true }
    }
}
