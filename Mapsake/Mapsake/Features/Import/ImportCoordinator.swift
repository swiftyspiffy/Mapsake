//
//  ImportCoordinator.swift
//  Mapsake
//
//  Owns the in-flight import at the app-shell (RootView) level so the import UI can be
//  MINIMIZED without losing progress: the running ImportModel + its Task live here, not inside
//  the presented cover, so dismissing the cover keeps the scan going. RootView shows the full
//  import UI when `presented`, and a small floating progress pill when it's running but minimized.
//
//  Every entry point (Record, onboarding Build-map, Immich settings, the onboarding deep link)
//  calls `start(_:)` instead of presenting its own ImportView, so there's a single in-flight
//  import and one consistent minimize / reopen affordance.
//

import SwiftUI
import OSLog

nonisolated enum ImportBubbleDrag {
    static let diameter: CGFloat = 70
    static let margin: CGFloat = 18

    static func offset(from origin: CGSize, translation: CGSize) -> CGSize {
        CGSize(width: origin.width + translation.width, height: origin.height + translation.height)
    }

    static func bottomInset(in size: CGSize) -> CGFloat {
        min(78, max(margin, size.height - diameter - margin))
    }

    /// The origin is the bottom-trailing resting position inside the current safe area.
    /// Re-clamp on every resize so closing a foldable or narrowing Split View cannot hide the button.
    static func clamped(_ offset: CGSize, in size: CGSize) -> CGSize {
        let horizontalTravel = max(0, size.width - diameter - margin * 2)
        let inset = bottomInset(in: size)
        let upwardTravel = max(0, size.height - diameter - margin - inset)
        return CGSize(
            width: min(0, max(-horizontalTravel, offset.width)),
            height: min(inset - margin, max(-upwardTravel, offset.height)))
    }
}

@Observable
@MainActor
final class ImportCoordinator {
    /// The in-flight import, or nil when none is running.
    private(set) var model: ImportModel?
    /// Whether the full-screen import UI is showing (vs minimized to the pill).
    var presented = false
    private var task: Task<Void, Never>?
    private var batchReturnItems: [BatchImportItem]?
    private var liveActivityUpdateTask: Task<Void, Never>?
    private var liveActivityUpdateCoalescer = ImportActivityUpdateCoalescer()

    /// Begin an import from a source, showing the full UI. Replaces any existing one. When the Advanced
    /// "Test imports" toggle is on, the cover opens on a confirmation step FIRST (since these marks
    /// auto-remove after 10 minutes): the scan doesn't start until `confirmTestImport()`. The
    /// confirmation rides inside the import cover (a full-screen cover that reliably draws above the
    /// Record sheet / onboarding / Immich / Google Drive that launched it), so every entry point gets it.
    func start(_ source: ImportSource, returningToBatch items: [BatchImportItem]? = nil) {
        task?.cancel()
        endLiveActivity(immediately: true)
        cleanupCurrentSource()
        let m = ImportModel(source: source)
        model = m
        batchReturnItems = items
        presented = true
        if UserDefaults.standard.bool(forKey: AppState.testImportsDefaultsKey) {
            m.awaitingTestConfirm = true
            Log.imports.info("Test imports on: confirming before \(source.title, privacy: .public) import")
            return   // wait for confirmTestImport() before scanning
        }
        Log.imports.info("ImportCoordinator: start \(source.title, privacy: .public)")
        beginLiveActivity(for: m)
        task = Task { await m.start() }
    }

    /// The user confirmed the "Test imports is on" warning shown in the cover: begin the scan now.
    func confirmTestImport() {
        guard let m = model, m.awaitingTestConfirm else { return }
        m.awaitingTestConfirm = false
        Log.imports.info("ImportCoordinator: test import confirmed \(m.source.title, privacy: .public)")
        beginLiveActivity(for: m)
        task = Task { await m.start() }
    }

    /// Keep the lookup owned by the same cancel/minimize controls as the file scan.
    func locateAirbnbStays(for current: ImportModel, using method: AirbnbListingLookup.Method) {
        guard current === model, current.phase == .airbnbChoice else { return }
        task?.cancel()
        task = Task { await current.locateAirbnbStays(using: method) }
    }

    func reviewAirbnbStays(for current: ImportModel, manual: [Int: GazetteerPlace]) {
        guard current === model, current.phase == .airbnbMissing else { return }
        task?.cancel()
        task = Task { await current.reviewAirbnbStays(manual: manual) }
    }

    /// Re-run the current Photos import after clearing the scanned watermark (offered by the
    /// "all caught up" empty state), tracked as the in-flight task so it can be minimized/cancelled.
    func rescanPhotos() {
        guard let m = model, m.source == .photos else { return }
        Log.imports.info("ImportCoordinator: full photo re-scan")
        // A re-scan is launched from the previous import's terminal `.empty` phase. Move the
        // model back to an active phase before requesting ActivityKit; otherwise the first
        // reset callback looks terminal and immediately dismisses the brand-new Live Activity.
        m.prepareForFullPhotoRescan()
        beginLiveActivity(for: m)
        task = Task { await m.rescanAllPhotos() }
    }

    /// Hide the full UI but keep the import running (shows the pill).
    func minimize() {
        guard model != nil else { return }
        presented = false
        Log.imports.info("ImportCoordinator: minimized")
    }

    /// Re-show the full UI for the running import.
    func expand() { if model != nil { presented = true } }

    /// Cancel the running import and tear everything down (the user closed it).
    func cancel() {
        task?.cancel()
        task = nil
        endLiveActivity(immediately: true)
        if model?.source == .photos || model?.source == .immich {
            ImportCheckpointRepository.shared.clear()
        }
        cleanupCurrentSource()
        model = nil
        presented = false
        batchReturnItems = nil
        Log.imports.info("ImportCoordinator: cancelled")
    }

    /// Close a batch import without discarding its prepared sources. The Batch Import screen takes
    /// ownership of those temporary files again when the cover disappears.
    func returnToBatch() {
        guard batchReturnItems != nil else {
            cancel()
            return
        }
        task?.cancel()
        task = nil
        endLiveActivity(immediately: true)
        model = nil
        presented = false
        Log.imports.info("ImportCoordinator: returning to populated batch import")
    }

    func takeBatchReturnItems() -> [BatchImportItem]? {
        defer { batchReturnItems = nil }
        return batchReturnItems
    }

    /// Batch imports present from their source editor so closing review can reveal that same
    /// navigation stack and restore its prepared files. Other imports remain app-level covers.
    var returnsToBatch: Bool { batchReturnItems != nil }

    /// Finish normally (import committed / dismissed from a terminal phase).
    func finish() {
        task = nil
        endLiveActivity(immediately: false)
        cleanupCurrentSource()
        model = nil
        presented = false
        batchReturnItems = nil
    }

    private func cleanupCurrentSource() {
        model?.source.managedTemporaryURLs.forEach { TemporaryFileStore.remove($0) }
    }

    private func beginLiveActivity(for model: ImportModel) {
        liveActivityUpdateTask?.cancel()
        liveActivityUpdateTask = nil
        liveActivityUpdateCoalescer.cancel()
        model.activitySnapshotDidChange = { [weak self] snapshot in
            self?.scheduleLiveActivityUpdate(snapshot)
        }
        ImportLiveActivityController.shared.start(
            sourceTitle: model.source.liveActivityTitle,
            snapshot: model.activitySnapshot)
    }

    /// ActivityKit updates are deliberately capped to roughly one per second. Photo scans can
    /// report thousands of items quickly; coalescing avoids needless CPU/radio wakeups while still
    /// keeping the Dynamic Island useful.
    private func scheduleLiveActivityUpdate(_ snapshot: ImportActivitySnapshot) {
        if snapshot.isTerminal {
            liveActivityUpdateTask?.cancel()
            liveActivityUpdateTask = nil
            liveActivityUpdateCoalescer.cancel()
            ImportLiveActivityController.shared.end(snapshot, immediately: false)
            return
        }
        guard liveActivityUpdateCoalescer.submit(snapshot) else { return }
        liveActivityUpdateTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            let latest = liveActivityUpdateCoalescer.takePending()
            liveActivityUpdateTask = nil
            if let latest { ImportLiveActivityController.shared.update(latest) }
        }
    }

    private func endLiveActivity(immediately: Bool) {
        liveActivityUpdateTask?.cancel()
        liveActivityUpdateTask = nil
        liveActivityUpdateCoalescer.cancel()
        let snapshot = model?.activitySnapshot
        model?.activitySnapshotDidChange = nil
        ImportLiveActivityController.shared.end(snapshot, immediately: immediately)
    }

    /// Show the floating pill: a run exists but the full UI is minimized.
    var showsPill: Bool { model != nil && !presented }
}

/// A compact circular bubble shown while an import runs minimized. Deliberately a small disc (not
/// a full-width bar) so it never covers the Atlas lens controls; tapping it reopens the import UI.
/// A color ring shows progress; inside is the percent and the mapped/total photo count. Once the
/// scan finishes it flips to a "tap to review/finish" badge.
struct ImportBubble: View {
    @Bindable var model: ImportModel
    var onTap: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let size = ImportBubbleDrag.diameter
    // A gentle attention pulse once the scan is ready to review/finish.
    @State private var pulse = false

    var body: some View {
        Button(action: onTap) {
            ZStack {
                Circle().fill(.ultraThinMaterial)
                Circle().stroke(.white.opacity(0.15), lineWidth: 5)
                // The color bar around the bubble.
                Circle().trim(from: 0, to: max(0.02, model.progress))
                    .stroke(.orange, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut(duration: 0.3), value: model.progress)
                content
            }
            .frame(width: size, height: size)
            .scaleEffect(!isWorking && pulse ? 1.06 : 1)
            .shadow(color: (isWorking ? Color.black : .orange).opacity(0.4), radius: 10, y: 4)
            .overlay(alignment: .topTrailing) {
                // A tiny up-chevron hint that it reopens.
                Image(systemName: "chevron.up.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.white, .orange)
                    .offset(x: 4, y: -2)
            }
        }
        .buttonStyle(.plain)
        .onChange(of: isWorking) { _, working in
            // When the import finishes, pulse to invite the tap. Under Reduce Motion the orange
            // ring + label already signal readiness, so the pose is set without the repeat.
            if !working {
                if reduceMotion {
                    pulse = true
                } else {
                    withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true }
                }
            } else {
                pulse = false
            }
        }
        .accessibilityLabel(isWorking
            ? String(localized: "Import \(model.progressPercent) percent. Tap to open.")
            : String(localized: "Import ready. Tap to open."))
    }

    @ViewBuilder private var content: some View {
        if isWorking {
            VStack(spacing: 0) {
                Text("\(model.progressPercent)%")
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                if let counts = compactCounts {
                    Text(counts)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
        } else {
            VStack(spacing: 1) {
                Image(systemName: model.phase == .denied || model.phase == .empty || model.phase == .error
                      ? "exclamationmark" : "checkmark")
                    .font(.system(size: 18, weight: .bold)).foregroundStyle(.orange)
                Text(model.phase == .review
                     ? String(localized: "Review") : String(localized: "Open"))
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
            }
        }
    }

    private var isWorking: Bool {
        model.phase == .importing || model.phase == .requesting || model.phase == .idle
    }

    /// "110k / 181k" mapped/total, compactly, when a scan count is available.
    private var compactCounts: String? {
        guard model.scanTotal > 0 else { return nil }
        return "\(Self.compact(min(model.scanProcessed, model.scanTotal)))/\(Self.compact(model.scanTotal))"
    }

    private static func compact(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
        if n >= 1_000 { return "\(n / 1000)k" }
        return "\(n)"
    }
}
