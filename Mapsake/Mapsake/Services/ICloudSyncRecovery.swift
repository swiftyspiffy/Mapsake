//
//  ICloudSyncRecovery.swift
//  Mapsake
//
//  Explicit, bounded retry for a failed SwiftData/CloudKit transfer. A tiny ignored configuration
//  record wakes the exporter. Only after a read-only CloudKit inventory proves particular manual
//  or imported rows are missing can Check Again requeue those exact rows for export.
//

import CloudKit
import Foundation
import OSLog
import SwiftData

@MainActor
enum ICloudSyncRecovery {
    enum Outcome: Equatable {
        case verified
        case stillPending(Int)
        case exportFailed(String)
        case timedOut
        case unavailable(String)

        var message: String {
            switch self {
            case .verified:
                String(localized: "iCloud completed a new export and every added place on this device was found in iCloud.")
            case .stillPending(let count):
                String(localized: "iCloud completed the retry, but \(count) added places are still waiting to appear in iCloud. Your on-device copies remain unchanged.")
            case .exportFailed(let error):
                String(localized: "The retry reached iCloud but the export failed again: \(error)")
            case .timedOut:
                String(localized: "The retry is still waiting for an iCloud export. Keep Mapsake open and try again later; your on-device data has not been changed.")
            case .unavailable(let reason):
                reason
            }
        }
    }

    private static let containerIdentifier = "iCloud.org.example.Mapsake"
    private static let installKey = "diagnostics.installIdentifier"
    private static let probePrefix = "diagnostic:sync-probe:"

    static func retry(
        context: ModelContext, status: DataSyncStatus,
        pollIterations: Int = 90
    ) async -> Outcome {
        await status.refreshIfStale(force: true)
        guard status.modelStoreMode == .cloud, status.accountState == .available else {
            let outcome = Outcome.unavailable(String(localized: "iCloud is not available for this Mapsake store. Check the Apple Account and storage details above first."))
            status.recordManualCloudVerification(pending: nil, message: outcome.message)
            return outcome
        }

        let startedAt = Date.now
        // Isolate the diagnostic write from the UI context so retrying iCloud cannot accidentally
        // commit or roll back an unrelated edit the user currently has open.
        let recoveryContext = ModelContext(context.container)
        do {
            try queueProbe(context: recoveryContext, at: startedAt)
        } catch {
            let outcome = Outcome.unavailable(String(localized: "Mapsake could not queue a safe retry. Nothing was changed: \(error.localizedDescription)"))
            status.recordManualCloudVerification(pending: nil, message: outcome.message)
            return outcome
        }

        for _ in 0..<max(1, pollIterations) {
            if let event = status.mirroringEvent(type: "export", completedAfter: startedAt) {
                if !event.succeeded {
                    let outcome = Outcome.exportFailed(event.errorSummary ?? String(localized: "Unknown CloudKit error"))
                    status.recordManualCloudVerification(pending: nil, message: outcome.message)
                    return outcome
                }
                do {
                    let localAddedIDs = try Set(recoveryContext.fetch(FetchDescriptor<PlaceMark>())
                        .filter { $0.source == .manual || $0.source == .imported }.map(\.id))
                    let cloudAddedIDs = try await fetchCloudAddedIDs()
                    let pendingIDs = pendingAddedIDs(local: localAddedIDs, cloud: cloudAddedIDs)
                    guard !pendingIDs.isEmpty else {
                        let outcome = Outcome.verified
                        status.recordAddedCloudInventoryVerified(message: outcome.message)
                        return outcome
                    }

                    // The initial probe proved the store and account are usable, and the zone
                    // inventory identified the exact missing UUIDs. Requeue only those rows in this
                    // isolated context, then wait for one more bounded export before verifying them.
                    let all = try recoveryContext.fetch(FetchDescriptor<PlaceMark>())
                    let requeued = ICloudSyncRepair.reannounceMissingAddedPlaces(
                        in: all, missingIDs: pendingIDs)
                    guard requeued > 0 else {
                        let outcome = Outcome.stillPending(pendingIDs.count)
                        status.recordManualCloudVerification(
                            pending: pendingIDs.count, message: outcome.message)
                        return outcome
                    }
                    try recoveryContext.save()
                    Log.sync.info("Requeued \(requeued, privacy: .public) verified-missing place(s) for iCloud export")
                    return await verifyRequeuedPlaces(
                        localAddedIDs: localAddedIDs,
                        context: recoveryContext,
                        status: status,
                        startedAt: Date.now,
                        pollIterations: pollIterations)
                } catch {
                    let outcome = Outcome.unavailable(String(localized: "The export completed, but Mapsake could not verify individual added places: \(error.localizedDescription)"))
                    status.recordManualCloudVerification(
                        pending: nil, message: outcome.message, failed: true
                    )
                    return outcome
                }
            }
            try? await Task.sleep(for: .milliseconds(500))
        }

        let outcome = Outcome.timedOut
        status.recordManualCloudVerification(pending: nil, message: outcome.message)
        return outcome
    }

    private static func verifyRequeuedPlaces(
        localAddedIDs: Set<UUID>, context: ModelContext, status: DataSyncStatus,
        startedAt: Date, pollIterations: Int
    ) async -> Outcome {
        // A second probe prevents the exact-row updates from being the only transaction used to
        // identify the new export event. It never references a user place.
        do {
            try queueProbe(context: context, at: startedAt)
        } catch {
            let outcome = Outcome.unavailable(String(localized: "Mapsake requeued the missing places, but could not queue the verification pass: \(error.localizedDescription)"))
            status.recordManualCloudVerification(
                pending: nil, message: outcome.message, failed: true)
            return outcome
        }

        for _ in 0..<max(1, pollIterations) {
            if let event = status.mirroringEvent(type: "export", completedAfter: startedAt) {
                guard event.succeeded else {
                    let outcome = Outcome.exportFailed(
                        event.errorSummary ?? String(localized: "Unknown CloudKit error"))
                    status.recordManualCloudVerification(pending: nil, message: outcome.message)
                    return outcome
                }
                do {
                    let cloudAddedIDs = try await fetchCloudAddedIDs()
                    let pending = pendingAddedIDs(
                        local: localAddedIDs, cloud: cloudAddedIDs).count
                    let outcome: Outcome = pending == 0 ? .verified : .stillPending(pending)
                    if pending == 0 {
                        status.recordAddedCloudInventoryVerified(message: outcome.message)
                    } else {
                        status.recordManualCloudVerification(
                            pending: pending, message: outcome.message)
                    }
                    return outcome
                } catch {
                    let outcome = Outcome.unavailable(String(localized: "The repair export completed, but Mapsake could not verify the requeued places: \(error.localizedDescription)"))
                    status.recordManualCloudVerification(
                        pending: nil, message: outcome.message, failed: true)
                    return outcome
                }
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        let outcome = Outcome.timedOut
        status.recordManualCloudVerification(pending: nil, message: outcome.message)
        return outcome
    }

    static func queueProbe(context: ModelContext, at date: Date) throws {
        let defaults = UserDefaults.standard
        let installID: String
        if let existing = defaults.string(forKey: installKey) {
            installID = existing
        } else {
            installID = UUID().uuidString
            defaults.set(installID, forKey: installKey)
        }
        let key = probePrefix + installID
        let records = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>())
        let payload = Data(ISO8601DateFormatter().string(from: date).utf8)
        var inserted: SyncedConfigurationRecord?
        var previous: (record: SyncedConfigurationRecord, payload: Data?, updatedAt: Date,
                       isDeleted: Bool)?
        if let record = records.filter({ $0.key == key }).max(by: { $0.updatedAt < $1.updatedAt }) {
            previous = (record, record.payload, record.updatedAt, record.isDeleted)
            record.payload = payload
            record.updatedAt = date
            record.isDeleted = false
        } else {
            let record = SyncedConfigurationRecord(key: key, payload: payload, updatedAt: date)
            context.insert(record)
            inserted = record
        }
        do {
            try context.save()
        } catch {
            if let previous {
                previous.record.payload = previous.payload
                previous.record.updatedAt = previous.updatedAt
                previous.record.isDeleted = previous.isDeleted
            }
            if let inserted { context.delete(inserted) }
            throw error
        }
    }

    /// Reconciliation seam used by Check Again and the release data-safety suite. Cloud-only rows
    /// are never treated as deletions: recovery asks only which durable local UUIDs have not arrived.
    nonisolated static func pendingAddedIDs(
        local: Set<UUID>, cloud: Set<UUID>
    ) -> Set<UUID> {
        local.subtracting(cloud)
    }

    /// Kept for compatibility with existing diagnostics and release tests.
    nonisolated static func pendingManualIDs(
        local: Set<UUID>, cloud: Set<UUID>
    ) -> Set<UUID> {
        pendingAddedIDs(local: local, cloud: cloud)
    }

    private static func fetchCloudAddedIDs() async throws -> Set<UUID> {
        let database = CKContainer(identifier: containerIdentifier).privateCloudDatabase
        let zones = try await database.allRecordZones()
        guard let zone = zones.first(where: { $0.zoneID.zoneName == "com.apple.coredata.cloudkit.zone" }) else {
            throw RecoveryError.missingSwiftDataZone
        }
        // SwiftData's CloudKit fields are not queryable in every deployed schema. Reading zone
        // changes is the supported inventory path and does not consume SwiftData's own token.
        var token: CKServerChangeToken?
        var idsByRecordName: [String: UUID] = [:]
        var rows = 0
        var moreComing = false
        repeat {
            let page = try await database.recordZoneChanges(
                inZoneWith: zone.zoneID, since: token,
                desiredKeys: ["CD_id", "CD_sourceRaw"], resultsLimit: 1_000
            )
            for (recordID, outcome) in page.modificationResultsByID {
                let modification = try outcome.get()
                let record = modification.record
                guard record.recordType == "CD_PlaceMark",
                      let source = record["CD_sourceRaw"] as? String,
                      source == EntrySource.manual.rawValue || source == EntrySource.imported.rawValue,
                      let raw = record["CD_id"] as? String,
                      let id = UUID(uuidString: raw) else {
                    idsByRecordName.removeValue(forKey: recordID.recordName)
                    continue
                }
                idsByRecordName[recordID.recordName] = id
            }
            for deletion in page.deletions where deletion.recordType == "CD_PlaceMark" {
                idsByRecordName.removeValue(forKey: deletion.recordID.recordName)
            }
            rows += page.modificationResultsByID.count + page.deletions.count
            token = page.changeToken
            moreComing = page.moreComing
            if rows >= 20_000, moreComing { throw RecoveryError.verificationLimitExceeded }
        } while moreComing
        return Set(idsByRecordName.values)
    }

    private enum RecoveryError: LocalizedError {
        case missingSwiftDataZone
        case verificationLimitExceeded

        var errorDescription: String? {
            switch self {
            case .missingSwiftDataZone:
                String(localized: "The Mapsake iCloud zone is not available yet.")
            case .verificationLimitExceeded:
                String(localized: "The iCloud verification exceeded its 20,000-record safety limit.")
            }
        }
    }
}

/// One bounded automatic recovery episode per retryable failed transfer. It uses the same
/// configuration-only probe and read-back verification as the explicit Check Again button,
/// never a user travel record.
@MainActor
final class ICloudAutomaticRecovery {
    static let shared = ICloudAutomaticRecovery()

    private var task: Task<Void, Never>?
    private var handledThrough = Date.distantPast

    private init() {}

    /// Returns true when recovery was started or is already running. False means this failure was
    /// already exhausted and the normal warning grace should continue.
    @discardableResult
    func scheduleIfNeeded(context: ModelContext, status: DataSyncStatus) -> Bool {
        if status.automaticRecoveryInProgress { return true }
        guard let failure = status.mirroringEvents
            .filter(\.isRetryableFailure)
            .max(by: { $0.completedAt < $1.completedAt }),
              failure.completedAt > handledThrough,
              status.failedMirroringEventTypes.contains(failure.type) else {
            return false
        }

        status.recordAutomaticRecovery(inProgress: true, attempt: 1)
        task = Task { [weak self] in
            guard let self else { return }
            var finalOutcome: ICloudSyncRecovery.Outcome = .timedOut
            for attempt in 1...2 {
                guard !Task.isCancelled else { break }
                if attempt > 1 { try? await Task.sleep(for: .seconds(3)) }
                status.recordAutomaticRecovery(inProgress: true, attempt: attempt)
                Log.sync.info("Starting automatic iCloud recovery attempt \(attempt, privacy: .public) of 2")
                finalOutcome = await ICloudSyncRecovery.retry(
                    context: context, status: status, pollIterations: 30
                )
                let shouldRetry = switch finalOutcome {
                case .exportFailed, .timedOut: true
                case .verified, .stillPending, .unavailable: false
                }
                if !shouldRetry { break }
            }

            let latestTransfer = status.mirroringEvents
                .filter { $0.type == "import" || $0.type == "export" }
                .map(\.completedAt).max() ?? failure.completedAt
            handledThrough = max(handledThrough, max(failure.completedAt, latestTransfer))
            status.recordAutomaticRecovery(inProgress: false, attempt: 0)
            task = nil
            Log.sync.info("Automatic iCloud recovery finished: \(String(describing: finalOutcome), privacy: .public)")
        }
        return true
    }
}
