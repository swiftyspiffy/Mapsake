//
//  PerformanceView.swift
//  Mapsake
//
//  A live performance readout (Settings → Advanced → Performance). Shows the same structured
//  performance dataset that rides along with feedback (when logs are included): live memory / CPU /
//  thermal / FPS, recorded frame hitches, operation timings, the device snapshot, and data-scale
//  counts. Handy for watching FPS + memory while reproducing slowness, and for copying/sharing the
//  raw JSON to the developer.
//
//  Works in light + dark; caps wide content for iPad / Mac. iOS / iPadOS / Mac Catalyst only.
//

import SwiftUI
import UIKit
import Combine

struct PerformanceView: View {
    /// The shared monitor. Read via a computed property (not @State) so we don't reference the
    /// main-actor singleton from a property initializer; Observation still tracks reads in `body`.
    private var monitor: PerformanceMonitor { PerformanceMonitor.shared }
    /// Re-read the non-observable PerfStore aggregates (ops, hitches) on a gentle cadence.
    @State private var ticker = 0
    @State private var opRows: [PerfStore.OpRow] = []
    @State private var hitches: [PerfStore.HitchRow] = []
    @State private var memoryWarnings = 0
    @State private var shareItem: ShareableFile?
    @State private var copied = false

    private let refresh = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        List {
            liveSection
            framesSection
            opsSection
            deviceSection
            dataSection
            feedbackSection
            exportSection
        }
        .navigationTitle("Performance")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { share() } label: { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("Share performance data")
            }
        }
        .sheet(item: $shareItem) { ActivityView(items: [$0.url]) }
        .onReceive(refresh) { _ in reload() }
        // Track frame rate while this screen is open, so the FPS reading is live and watchable.
        .onAppear { PerformanceMonitor.shared.beginFrameContext("diagnostics"); reload() }
        .onDisappear { PerformanceMonitor.shared.endFrameContext("diagnostics") }
    }

    private func reload() {
        opRows = PerfStore.shared.opRows()
        hitches = PerfStore.shared.recentHitches(limit: 12)
        memoryWarnings = PerfStore.shared.eventCount("memoryWarning")
        ticker &+= 1
    }

    // MARK: Live

    private var liveSection: some View {
        Section {
            metricRow("Frames per second", value: fpsText, systemImage: "gauge.with.dots.needle.67percent",
                      tint: fpsTint)
            metricRow("Memory", value: "\(Int(monitor.residentMB)) MB used · \(Int(monitor.availableMB)) MB free",
                      systemImage: "memorychip", tint: .blue)
            metricRow("CPU", value: "\(Int(monitor.cpuPercent))%", systemImage: "cpu", tint: cpuTint)
            metricRow("Thermal state", value: thermalText, systemImage: "thermometer.medium", tint: thermalTint)
            metricRow("Low Power Mode", value: monitor.lowPower ? String(localized: "On") : String(localized: "Off"),
                      systemImage: "battery.25", tint: monitor.lowPower ? .orange : .secondary)
            if monitor.battery >= 0 {
                metricRow("Battery", value: "\(Int(monitor.battery * 100))%", systemImage: "battery.100", tint: .green)
            }
            metricRow("Free disk", value: "\(Int(monitor.diskFreeMB / 1024)) GB", systemImage: "internaldrive", tint: .teal)
        } header: {
            Text("Live")
        } footer: {
            Text("Live metrics from this session. These are included when you send feedback with logs turned on.")
        }
    }

    // MARK: Frames / hitches

    private var framesSection: some View {
        Section {
            metricRow("Total hitches", value: "\(monitor.totalHitches)", systemImage: "waveform.path.ecg",
                      tint: monitor.totalHitches > 0 ? .orange : .secondary)
            metricRow("Memory warnings", value: "\(memoryWarnings)", systemImage: "exclamationmark.triangle",
                      tint: memoryWarnings > 0 ? .red : .secondary)
            if hitches.isEmpty {
                Text("No hitches recorded yet.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(hitches) { h in
                    HStack {
                        Text(h.context).font(.subheadline.weight(.medium))
                        Spacer()
                        Text("\(Int(h.ms)) ms").font(.subheadline.monospacedDigit())
                            .foregroundStyle(h.ms > 100 ? .red : .orange)
                    }
                }
            }
        } header: {
            Text("Frame hitches")
        } footer: {
            Text("Long frames (dropped or stuttered) recorded while the map or an import was on screen. Lower is smoother.")
        }
    }

    // MARK: Operations

    private var opsSection: some View {
        Section {
            if opRows.isEmpty {
                Text("No operations timed yet.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(opRows.prefix(20)) { op in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(op.id).font(.subheadline.weight(.medium)).lineLimit(1)
                            Spacer()
                            Text("\(Int(op.max)) ms").font(.subheadline.monospacedDigit())
                                .foregroundStyle(op.max > 100 ? .red : (op.max > 33 ? .orange : .secondary))
                        }
                        Text("×\(op.count) · median \(Int(op.median)) ms · p95 \(Int(op.p95)) ms")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Operations")
        } footer: {
            Text("Timed operations (worst-first). A high max or p95 points at a slow code path.")
        }
    }

    // MARK: Device

    private var deviceSection: some View {
        Section("Device") {
            infoRow("Model", PerformanceMonitor.hardwareModel())
            infoRow("Display", "\(monitor.displayMaxFPS) Hz max")
            infoRow("Memory", "\(Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded())) GB")
            infoRow("Processors", "\(ProcessInfo.processInfo.processorCount)")
            infoRow("System", ProcessInfo.processInfo.operatingSystemVersionString)
            infoRow("App", FeedbackService.appVersion)
        }
    }

    // MARK: Data

    private var dataSection: some View {
        Section("Data") {
            ForEach(dataRows, id: \.key) { row in infoRow(row.label, "\(row.value)") }
        }
    }

    /// Friendly, localized labels for the raw data-count keys, in a stable order.
    private var dataRows: [(key: String, label: LocalizedStringKey, value: Int)] {
        _ = ticker   // depend on the ticker so it refreshes
        let c = PerfStore.shared.dataCountsSnapshot()
        let order: [(String, LocalizedStringKey)] = [
            ("placeMarks", "Marked places"), ("countries", "Countries"), ("regions", "Regions"),
            ("cities", "Cities"), ("airports", "Airports"), ("photoCacheAssets", "Indexed photos"),
            ("photoCacheKB", "Photo index size (KB)"), ("friends", "Friends"),
            ("feedEvents", "Feed events"), ("atlasOverlays", "Map overlays"),
            ("atlasOverlayVertices", "Overlay points"),
        ]
        return order.compactMap { key, label in c[key].map { (key, label, $0) } }
    }

    // MARK: Export

    private var feedbackSection: some View {
        Section {
            NavigationLink {
                FeedbackView(preselectedCategory: .thermal)
            } label: {
                Label("Report phone getting hot", systemImage: "thermometer.high")
            }
        } footer: {
            Text("Opens a thermal feedback report with a recent privacy-bounded performance snapshot attached.")
        }
    }

    // MARK: Export

    private var exportSection: some View {
        Section {
            Button {
                UIPasteboard.general.string = monitor.snapshotJSON()
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copied = false }
            } label: {
                let title: LocalizedStringKey = copied ? "Copied" : "Copy performance data"
                Label(title, systemImage: copied ? "checkmark.circle.fill" : "doc.on.doc")
            }
        } footer: {
            Text("Copies the full performance dataset (JSON) so you can paste it into a message to the developer.")
        }
    }

    // MARK: Rows

    private func metricRow(_ title: LocalizedStringKey, value: String, systemImage: String, tint: Color) -> some View {
        HStack {
            Label { Text(title) } icon: { Image(systemName: systemImage).foregroundStyle(tint) }
            Spacer()
            Text(value).font(.subheadline.monospacedDigit().weight(.medium)).foregroundStyle(.secondary)
        }
    }

    private func infoRow(_ title: LocalizedStringKey, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }

    // MARK: Derived display

    private var fpsText: String { monitor.fps > 0 ? "\(Int(monitor.fps)) / \(monitor.displayMaxFPS)" : "—" }
    private var fpsTint: Color {
        guard monitor.fps > 0 else { return .secondary }
        let ratio = monitor.fps / Double(monitor.displayMaxFPS)
        return ratio > 0.9 ? .green : (ratio > 0.6 ? .orange : .red)
    }
    private var cpuTint: Color { monitor.cpuPercent > 80 ? .red : (monitor.cpuPercent > 40 ? .orange : .secondary) }
    private var thermalText: String {
        switch monitor.thermal {
        case "nominal": return String(localized: "Nominal")
        case "fair": return String(localized: "Fair")
        case "serious": return String(localized: "Serious")
        case "critical": return String(localized: "Critical")
        default: return monitor.thermal
        }
    }
    private var thermalTint: Color {
        switch monitor.thermal {
        case "serious": return .orange
        case "critical": return .red
        default: return .secondary
        }
    }

    private func share() {
        let url = BackupService.writeTemp(Data(monitor.snapshotJSON().utf8), fileName: "mapsake-performance.json")
        shareItem = ShareableFile(url: url)
    }
}

#Preview {
    NavigationStack { PerformanceView() }
        .preferredColorScheme(.dark)
}
