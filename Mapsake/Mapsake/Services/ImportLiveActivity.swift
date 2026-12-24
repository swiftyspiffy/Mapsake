//
//  ImportLiveActivity.swift
//  Mapsake
//
//  Privacy-bounded Dynamic Island and Lock Screen progress for an in-flight import. The payload
//  contains only a generic source label, aggregate counts, and progress—never places, coordinates,
//  filenames, photo identifiers, notes, or any persisted travel record.
//

import Foundation
import OSLog
#if !targetEnvironment(macCatalyst)
import ActivityKit
#endif

#if !targetEnvironment(macCatalyst)
struct ImportActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var progressPermille: Int
        var processed: Int
        var total: Int
        var statusText: String
        var isComplete: Bool
        var isFailure: Bool
    }

    var sourceTitle: String
}
#endif

nonisolated enum ImportActivityPhase: Equatable, Sendable {
    case preparing
    case importing
    case ready
    case noChanges
    case permissionNeeded
    case failed
}

nonisolated struct ImportActivitySnapshot: Equatable, Sendable {
    var phase: ImportActivityPhase
    var progressPermille: Int
    var processed: Int
    var total: Int

    var isTerminal: Bool {
        switch phase {
        case .preparing, .importing: false
        case .ready, .noChanges, .permissionNeeded, .failed: true
        }
    }

    var isFailure: Bool { phase == .permissionNeeded || phase == .failed }

    static func project(
        phase: ImportActivityPhase,
        progress: Double,
        processed: Int,
        total: Int
    ) -> ImportActivitySnapshot {
        let safeTotal = max(0, total)
        let safeProcessed = min(max(0, processed), safeTotal == 0 ? max(0, processed) : safeTotal)
        let successComplete = phase == .ready || phase == .noChanges
        return ImportActivitySnapshot(
            phase: phase,
            progressPermille: successComplete
                ? 1_000
                : min(1_000, max(0, Int((progress * 1_000).rounded()))),
            processed: safeProcessed,
            total: safeTotal)
    }
}

/// Holds only the newest progress snapshot while one delayed ActivityKit update is scheduled.
/// Importers can publish thousands of callbacks without creating thousands of tasks.
nonisolated struct ImportActivityUpdateCoalescer: Sendable {
    private(set) var pending: ImportActivitySnapshot?
    private(set) var isScheduled = false

    /// Returns true only when the caller needs to schedule a delivery task.
    mutating func submit(_ snapshot: ImportActivitySnapshot) -> Bool {
        pending = snapshot
        guard !isScheduled else { return false }
        isScheduled = true
        return true
    }

    mutating func takePending() -> ImportActivitySnapshot? {
        defer {
            pending = nil
            isScheduled = false
        }
        return pending
    }

    mutating func cancel() {
        pending = nil
        isScheduled = false
    }
}

#if !targetEnvironment(macCatalyst)
@MainActor
final class ImportLiveActivityController {
    static let shared = ImportLiveActivityController()
    static let defaultsKey = "imports.liveActivityEnabled"

    private var activity: Activity<ImportActivityAttributes>?

    private init() {}

    static var isEnabled: Bool {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: defaultsKey) as? Bool ?? true
    }

    func start(sourceTitle: String, snapshot: ImportActivitySnapshot) {
        guard Self.isEnabled, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        for staleActivity in Activity<ImportActivityAttributes>.activities where staleActivity.id != activity?.id {
            Task { await staleActivity.end(nil, dismissalPolicy: .immediate) }
        }
        if let previous = activity {
            activity = nil
            Task { await previous.end(nil, dismissalPolicy: .immediate) }
        }
        do {
            activity = try Activity.request(
                attributes: ImportActivityAttributes(sourceTitle: sourceTitle),
                content: content(for: snapshot),
                pushType: nil)
            Log.imports.info("Import Live Activity started")
        } catch {
            Log.imports.error("Import Live Activity could not start: \(error.localizedDescription, privacy: .public)")
        }
    }

    func update(_ snapshot: ImportActivitySnapshot) {
        guard let activity else { return }
        let content = content(for: snapshot)
        Task { await activity.update(content) }
    }

    func end(_ snapshot: ImportActivitySnapshot?, immediately: Bool = false) {
        guard let activity else { return }
        self.activity = nil
        let content = snapshot.map(content(for:))
        let dismissal: ActivityUIDismissalPolicy = immediately
            ? .immediate
            : .after(Date().addingTimeInterval(10 * 60))
        Task {
            await activity.end(content, dismissalPolicy: dismissal)
            Log.imports.info("Import Live Activity ended")
        }
    }

    private func content(for snapshot: ImportActivitySnapshot) -> ActivityContent<ImportActivityAttributes.ContentState> {
        let status: String
        switch snapshot.phase {
        case .preparing: status = String(localized: "Preparing import")
        case .importing: status = String(localized: "Importing on this device")
        case .ready: status = String(localized: "Ready to review")
        case .noChanges: status = String(localized: "No new places found")
        case .permissionNeeded: status = String(localized: "Permission needed")
        case .failed: status = String(localized: "Import stopped")
        }
        return ActivityContent(
            state: ImportActivityAttributes.ContentState(
                progressPermille: snapshot.progressPermille,
                processed: snapshot.processed,
                total: snapshot.total,
                statusText: status,
                isComplete: snapshot.isTerminal && !snapshot.isFailure,
                isFailure: snapshot.isFailure),
            staleDate: snapshot.isTerminal ? nil : Date().addingTimeInterval(5 * 60))
    }
}
#else
@MainActor
final class ImportLiveActivityController {
    static let shared = ImportLiveActivityController()
    static let defaultsKey = "imports.liveActivityEnabled"
    private init() {}
    static var isEnabled: Bool { false }
    func start(sourceTitle: String, snapshot: ImportActivitySnapshot) {}
    func update(_ snapshot: ImportActivitySnapshot) {}
    func end(_ snapshot: ImportActivitySnapshot?, immediately: Bool = false) {}
}
#endif
