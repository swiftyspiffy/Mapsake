import Foundation
import SwiftData
import OSLog

@MainActor final class MovementCoordinator {
    static let shared = MovementCoordinator()
    private var container: ModelContainer?
    private var task: Task<Void, Never>?
    private var deleting = false
    private var lastMaintenance = Date.distantPast
    func configure(_ container: ModelContainer) {
        guard self.container == nil else { return }; self.container = container
        MovementRepository.shared.configure(container)
        let recorder = MovementRecorder.shared
        recorder.onBatch = { url in
            _ = try MovementRepository.shared.ingest(Data(contentsOf: url))
            Log.feature("movement.phoneBatch", "ingested", count: 1)
            self.scheduleMaintenance(); return true
        }
        #if !targetEnvironment(macCatalyst)
        WatchSync.shared.movementFileReceived = { url in
            let id = try MovementRepository.shared.ingest(Data(contentsOf: url))
            Log.feature("movement.watchBatch", "ingested", count: 1)
            self.scheduleMaintenance(); return id
        }
        #endif
        featureAvailabilityChanged()
    }
    func featureAvailabilityChanged() {
        let recorder = MovementRecorder.shared
        #if !targetEnvironment(macCatalyst)
        WatchSync.shared.sendMovementAvailability()
        #endif
        guard MovementFeature.isEnabled() else {
            task?.cancel(); task = nil
            recorder.setEnabled(false)
            return
        }
        guard let container else { return }
        let previousQuality = recorder.quality
        let ctx = ModelContext(container)
        var request = FetchDescriptor<MovementChange>(predicate: #Predicate { $0.key == "preferences" }, sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        request.fetchLimit = 1
        if let record = try? ctx.fetch(request).first, let prefs = try? JSONDecoder().decode(MovementPreferences.self, from: record.payload) { recorder.quality = prefs.quality }
        recorder.configure()
        if recorder.enabled && previousQuality != recorder.quality { recorder.restart() }
        #if !targetEnvironment(macCatalyst)
        WatchSync.shared.replayMovementInbox()
        WatchSync.shared.replayMovementConsent()
        #endif
        if recorder.enabled { scheduleMaintenance() }
    }
    func cloudImport() { MovementRepository.shared.revision += 1; scheduleMaintenance() }
    func deleteHistory() async throws {
        guard !deleting else { throw CocoaError(.fileWriteUnknown) }
        Log.feature("movement.deleteHistory", "started")
        deleting = true; defer { deleting = false }
        if let maintenance = task {
            maintenance.cancel(); task = nil
            await maintenance.value
        }
        let repository = MovementRepository.shared
        do {
            try repository.prepareFullDeletion()
            let recorder = MovementRecorder.shared
            recorder.setEnabled(false)
            try recorder.discardHistory()
            #if !targetEnvironment(macCatalyst)
            try WatchSync.shared.discardMovementInbox()
            #endif
            try await repository.purgeDeleted()
            #if !targetEnvironment(macCatalyst)
            var preferences = MovementPreferences(); preferences.automaticVisits = false
            WatchSync.shared.sendMovementPreferences(preferences)
            #endif
            repository.error = nil; lastMaintenance = .now
            Log.movement.info("Deleted Movement history and paused local capture")
            Log.feature("movement.deleteHistory", "succeeded")
        } catch {
            repository.error = String(localized: "Movement needs attention")
            Log.movement.error("Full Movement deletion needs a retry")
            Log.feature("movement.deleteHistory", "failed", error: error)
            throw error
        }
    }
    func foreground() {
        guard container != nil, MovementFeature.isEnabled() else { return }
        MovementRecorder.shared.foreground()
        #if !targetEnvironment(macCatalyst)
        WatchSync.shared.replayMovementInbox()
        WatchSync.shared.replayMovementConsent()
        #endif
        if Date.now.timeIntervalSince(lastMaintenance) >= 300 { scheduleMaintenance() }
    }
    private func scheduleMaintenance() {
        guard let container, !deleting, MovementFeature.isEnabled() else { return }
        task?.cancel()
        task = Task {
            // Maintenance must stay off cold launch and coalesce incoming capture/CloudKit batches.
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            let now = Date.now
            Log.feature("movement.maintenance", "started")
            do {
                let value = try await Task.detached(priority: .utility) {
                    let snapshot = try MovementRepository.read(container, from: now.addingTimeInterval(-172_800), to: now)
                    let legs = Log.measure("movement.timeline") { MovementEngine.timeline(snapshot.packets, edits: snapshot.edits) }
                    return (snapshot.preferences, legs)
                }.value
                guard !Task.isCancelled, MovementFeature.isEnabled() else { return }
                if MovementRecorder.shared.quality != value.0.quality {
                    MovementRecorder.shared.quality = value.0.quality; MovementRecorder.shared.restart()
                }
                #if !targetEnvironment(macCatalyst)
                WatchSync.shared.sendMovementPreferences(value.0)
                #endif
                if value.0.automaticVisits {
                    if let since = value.0.automaticVisitsSince { try MovementRepository.shared.addQualifiedVisits(value.1, enabledSince: since) }
                }
                try await MovementRepository.shared.purgeDeleted()
                try await MovementRepository.shared.compact(retentionDays: value.0.retentionDays)
                MovementRepository.shared.error = nil; lastMaintenance = now
                Log.feature("movement.maintenance", "succeeded", count: value.1.count)
            } catch {
                MovementRepository.shared.error = String(localized: "Movement needs attention")
                Log.feature("movement.maintenance", "failed", error: error)
            }
        }
    }
}

@Observable @MainActor final class MovementCompanionStatus {
    static let shared = MovementCompanionStatus()
    var pending = 0
    var enabled = false
    var last: Date?
}
