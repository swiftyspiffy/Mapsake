//
//  ImageDatabaseView.swift
//  Mapsake
//
//  A deep, read-only look at the on-device photo index that powers photo import + the Record
//  photo filters: how many photos are indexed, what each capture device contributed, how many
//  carry altitude / speed / date, screenshots / edited counts, the date + altitude + speed
//  ranges, the schema version, when it was last indexed, and the expected per-photo schema.
//  Reached from Settings -> Advanced -> Image Database. Users are pointed here to report photo
//  issues, and a "Force re-index" action clears the caches so the next import rescans everything
//  (which back-fills fields added in app updates).
//

import SwiftUI
import OSLog

struct ImageDatabaseView: View {
    @Environment(MarkController.self) private var marks
    @State private var diag = PhotoMetadataStore.Diagnostics()
    @State private var loading = true
    @State private var showReindexConfirm = false
    @State private var reindexDone = false
    @State private var unknownAppleCount = 0

    private var units: MeasurementSystem { RecordSettings.measurementSystem }

    var body: some View {
        List {
            if loading {
                Section { HStack { ProgressView(); Text("Reading index").foregroundStyle(.secondary) } }
            } else {
                summarySection
                if diag.total > 0 {
                    contentSection
                    devicesSection
                    rangesSection
                }
                schemaSection
                reindexSection
            }
        }
        .navigationTitle("Image Database")
        .navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .alert("Force re-index?", isPresented: $showReindexConfirm) {
            Button("Re-index", role: .destructive) { Task { await forceReindex() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Clears the cached photo index so the next Photos import reads every photo again. Use this if devices, altitude, or other photo data look wrong or missing. Your marked places are not affected.")
        }
        .alert("Re-index ready", isPresented: $reindexDone) {
            Button("OK") {}
        } message: {
            Text("The photo index was cleared. Open Record and run \u{201C}Add locations from Photos\u{201D} to rebuild it.")
        }
    }

    // MARK: Sections

    private var summarySection: some View {
        Section {
            statRow("Indexed photos", diag.total.formatted())
            statRow("Passing current filters", diag.passingCurrentFilters.formatted())
            statRow("Committed to map", diag.scannedAssetCount.formatted())
            statRow("Photo Explorer cache", ByteCountFormatter.string(
                fromByteCount: Int64(PhotoSearchIndexStore.diskSizeBytes), countStyle: .file))
            statRow("Last indexed", diag.lastIndexedAt.map {
                $0.formatted(.dateTime.year().month().day().hour().minute())
            } ?? String(localized: "Never"))
        } header: {
            Text("Overview")
        } footer: {
            Text("\u{201C}Indexed photos\u{201D} are located photos whose metadata is cached. \u{201C}Committed to map\u{201D} is how many photo assets have been processed into your map.")
        }
    }

    private var contentSection: some View {
        Section {
            statRow("With a date", "\(diag.withDate.formatted()) of \(diag.total.formatted())")
            statRow("With altitude", "\(diag.withAltitude.formatted()) of \(diag.total.formatted())")
            statRow("With speed", "\(diag.withSpeed.formatted()) of \(diag.total.formatted())")
            statRow("Screenshots", diag.screenshots.formatted())
            statRow("Edited", diag.edited.formatted())
            statRow("Unknown device", diag.unknownDevice.formatted())
            PhotoCameraBackfillButton(unknownCount: unknownAppleCount) {
                Task {
                    await reload()
                    PhotoIndexCoordinator.filtersDidChange(reason: "Camera metadata backfill")
                }
            }
        } header: {
            Text("What the photos carry")
        }
    }

    private var devicesSection: some View {
        Section {
            if diag.devices.isEmpty {
                Text("No devices recorded.").foregroundStyle(.secondary)
            } else {
                ForEach(diag.devices) { dev in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(dev.name)
                            Spacer()
                            Text(dev.count.formatted()).foregroundStyle(.secondary)
                        }
                        if let range = deviceRange(dev) {
                            Text(range).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } header: {
            Text("By device (\(diag.devices.count))")
        } footer: {
            Text("Capture device comes from each photo's EXIF, read on this device only. iCloud-optimized originals can resolve as an unknown device.")
        }
    }

    private var rangesSection: some View {
        Section("Ranges") {
            statRow("Date range", dateRange)
            statRow("Altitude", altitudeRange)
            statRow("Speed", speedRange)
        }
    }

    private var schemaSection: some View {
        Section {
            statRow("Stored schema", "v\(diag.storedSchema)")
            statRow("Current schema", "v\(diag.currentSchema)")
            if diag.storedSchema < diag.currentSchema {
                Label("A newer photo schema is available. Re-index to capture the new fields.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Fields stored per photo").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(Array(schemaFields.enumerated()), id: \.offset) { _, field in
                    HStack {
                        Text(field.name).font(.caption.monospaced())
                        Spacer()
                        Text(field.type).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 2)
        } header: {
            Text("Schema")
        } footer: {
            Text("The schema version bumps when an app update adds a new per-photo field. A re-index back-fills it for photos imported before the update.")
        }
    }

    private var reindexSection: some View {
        Section {
            Button(role: .destructive) { showReindexConfirm = true } label: {
                Label("Force re-index", systemImage: "arrow.clockwise")
            }
        } footer: {
            Text("Clears the cached photo index. The next Photos import reads every photo again. Marked places are kept.")
        }
    }

    // MARK: Bits

    private func statRow(_ label: LocalizedStringKey, _ value: String) -> some View {
        HStack { Text(label); Spacer(); Text(value).foregroundStyle(.secondary) }
    }

    private let schemaFields: [(name: LocalizedStringKey, type: String)] = [
        ("lat / lon", "Double"),
        ("date", "Date?"),
        ("device", "String?"),
        ("altitude", "Double? (m)"),
        ("speed", "Double? (m/s)"),
        ("screenshot", "Bool"),
        ("edited", "Bool"),
    ]

    private var dateRange: String {
        let f = Date.FormatStyle.dateTime.year().month().day()
        guard let e = diag.earliest, let l = diag.latest else { return "—" }
        return String(localized: "\(e.formatted(f)) to \(l.formatted(f))")
    }
    private var altitudeRange: String {
        guard let lo = diag.altMin, let hi = diag.altMax else { return "—" }
        if units == .metric { return String(localized: "\(Int(lo)) to \(Int(hi)) m") }
        return String(localized: "\(Int(lo * 3.28084)) to \(Int(hi * 3.28084)) ft")
    }
    private var speedRange: String {
        guard let lo = diag.speedMin, let hi = diag.speedMax else { return "—" }
        if units == .metric { return String(localized: "\(Int(lo * 3.6)) to \(Int(hi * 3.6)) km/h") }
        return String(localized: "\(Int(lo * 2.23694)) to \(Int(hi * 2.23694)) mph")
    }
    private func deviceRange(_ dev: PhotoMetadataStore.DeviceStat) -> String? {
        guard let first = dev.first else { return nil }
        let f = Date.FormatStyle.dateTime.year().month()
        guard let last = dev.last else { return first.formatted(f) }
        let a = first.formatted(f), b = last.formatted(f)
        return a == b ? a : String(localized: "\(a) to \(b)")
    }

    // MARK: Actions

    @MainActor
    private func reload() async {
        loading = true
        // Off-main: the full-cache diagnostics pass (50k+ entries) used to run synchronously,
        // freezing the push transition before its own spinner could even paint.
        let snapshot = await Task.detached(priority: .userInitiated) {
            let cache = PhotoMetadataStore.load()
            return (PhotoMetadataStore.diagnostics(), PhotoCameraMetadataBackfill.eligibleAssetIDs(cache: cache).count)
        }.value
        diag = snapshot.0
        unknownAppleCount = snapshot.1
        loading = false
        Log.imports.info("Image Database opened: \(diag.total) indexed photos, schema v\(diag.storedSchema)")
    }

    @MainActor
    private func forceReindex() async {
        Log.imports.info("Force re-index requested from Image Database")
        PhotoMetadataStore.reset()
        PhotoSearchIndexStore.reset()
        ScannedAssetsStore.reset()
        await reload()
        reindexDone = true
    }
}

#Preview {
    NavigationStack { ImageDatabaseView() }
        .environment(MarkController())
        .preferredColorScheme(.dark)
}
