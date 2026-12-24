//
//  DataSyncStatus.swift
//  Mapsake
//
//  Runtime truth for the SwiftData store and the user's iCloud account. The app can deliberately
//  fall back to a local store, so account availability alone is not enough to claim data is syncing.
//

import CloudKit
import Foundation
import Observation
import OSLog

/// Only failures Apple documents as transient, plus Core Data's retryable CloudKit mirroring code,
/// qualify for automatic recovery. This policy lives with the event summary so every platform
/// that reports sync health can classify an event without depending on the iOS recovery UI.
nonisolated enum ICloudRetryPolicy {
    static func isRetryable(domain: String?, code: Int?) -> Bool {
        guard let domain, let code else { return false }
        if domain == CKErrorDomain {
            let retryable: Set<Int> = [
                CKError.partialFailure.rawValue,
                CKError.networkUnavailable.rawValue,
                CKError.networkFailure.rawValue,
                CKError.serviceUnavailable.rawValue,
                CKError.requestRateLimited.rawValue,
                CKError.zoneBusy.rawValue,
            ]
            return retryable.contains(code)
        }
        return domain == NSCocoaErrorDomain && code == 134_419
    }

    /// Core Data emits 134419 when a mirroring operation is interrupted and retained for a later
    /// retry. A newer successful import or export proves the mirroring delegate resumed. Other
    /// errors remain direction-specific because a successful export cannot prove an import-side
    /// schema, account, or record failure recovered.
    static func isSupersededByLaterTransfer(domain: String?, code: Int?) -> Bool {
        domain == NSCocoaErrorDomain && code == 134_419
    }
}

struct DataSyncIssue: Equatable, Identifiable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case localStore, memoryStore, noAccount, restricted
        case temporarilyUnavailable, unknownAccount, mirroringFailure
    }

    let kind: Kind
    var failedEventTypes: [String] = []

    var id: String { fingerprint }
    var fingerprint: String {
        ([kind.rawValue] + failedEventTypes.sorted()).joined(separator: ":")
    }

    var symbol: String {
        switch kind {
        case .memoryStore: "externaldrive.badge.exclamationmark"
        case .mirroringFailure: "exclamationmark.icloud.fill"
        default: "icloud.slash.fill"
        }
    }

    var title: String {
        switch kind {
        case .localStore: String(localized: "iCloud sync is off for this launch")
        case .memoryStore: String(localized: "Changes may not be saved")
        case .noAccount: String(localized: "Sign in to iCloud to sync")
        case .restricted: String(localized: "iCloud access is restricted")
        case .temporarilyUnavailable: String(localized: "iCloud is temporarily unavailable")
        case .unknownAccount: String(localized: "Mapsake could not check iCloud")
        case .mirroringFailure: String(localized: "iCloud sync needs attention")
        }
    }

    var message: String {
        switch kind {
        case .localStore:
            String(localized: "Mapsake opened its on-device store because the iCloud store was unavailable. Changes from other devices will not appear until iCloud is available and Mapsake is restarted.")
        case .memoryStore:
            String(localized: "Mapsake could not open its iCloud or on-device store. Changes in this session may be lost after the app closes.")
        case .noAccount:
            String(localized: "This device is not signed in to an iCloud account. Mapsake cannot sync until iCloud is enabled at the system level.")
        case .restricted:
            String(localized: "The current device or Apple Account does not allow iCloud access. Mapsake cannot override this restriction.")
        case .temporarilyUnavailable:
            String(localized: "Apple reports that this iCloud account is temporarily unavailable. Your on-device data remains available while Mapsake waits.")
        case .unknownAccount:
            String(localized: "Mapsake could not determine this device's iCloud status. Check your connection and Apple Account, then try again.")
        case .mirroringFailure:
            String(localized: "A recent iCloud transfer failed. Your on-device data remains available, and Mapsake will keep trying when iCloud is reachable.")
        }
    }

    var requiresRestart: Bool { kind == .localStore || kind == .memoryStore }
}

enum SyncWarningState {
    /// SwiftData/CloudKit retries transient mirroring failures on its own. Waiting briefly before
    /// presenting the banner avoids alarming the user when that retry succeeds moments later.
    static let automaticMirroringRetryGrace: Duration = .seconds(15)

    static func issueToPresent(
        _ issue: DataSyncIssue?, automaticRetryGraceElapsed: Bool
    ) -> DataSyncIssue? {
        guard issue?.kind == .mirroringFailure else { return issue }
        return automaticRetryGraceElapsed ? issue : nil
    }

    static func shouldPresent(issue: DataSyncIssue?, dismissedFingerprint: String) -> Bool {
        guard let issue else { return false }
        return issue.fingerprint != dismissedFingerprint
    }

    static func reconciledFingerprint(
        issue: DataSyncIssue?, dismissedFingerprint: String, isSettled: Bool = true
    ) -> String {
        issue == nil && isSettled ? "" : dismissedFingerprint
    }
}

@MainActor
@Observable
final class DataSyncStatus {
    enum ModelStoreMode: String, Equatable {
        case initializing, cloud, local, memory

        var permitsDurableWork: Bool { self == .cloud || self == .local }
    }

    enum AccountState: String, Equatable {
        case checking, available, noAccount, restricted, temporarilyUnavailable, unknown
    }

    private struct MirroringState {
        let completedAt: Date
        let succeeded: Bool
        let errorSummary: String?
        let errorDomain: String?
        let errorCode: Int?
        let retryable: Bool
        let supersededByLaterTransfer: Bool
    }

    struct MirroringEventSummary: Equatable, Sendable {
        let type: String
        let completedAt: Date
        let succeeded: Bool
        let errorSummary: String?
        let errorDomain: String?
        let errorCode: Int?
        let retryable: Bool
        let resolvedByLaterEvidence: Bool

        var isRetryableExportFailure: Bool {
            type == "export" && !succeeded && retryable && !resolvedByLaterEvidence
        }

        var isRetryableFailure: Bool {
            !succeeded && retryable && !resolvedByLaterEvidence
        }
    }

    typealias AccountStatusProvider = () async throws -> CKAccountStatus

    static let shared = DataSyncStatus()

    private(set) var modelStoreMode: ModelStoreMode = .initializing
    private(set) var accountState: AccountState = .checking
    private(set) var storeModeChangedAt: Date = .now
    private(set) var accountCheckedAt: Date?
    private(set) var accountCheckError: String?
    private(set) var failedMirroringEventTypes: [String] = []
    private(set) var lastMirroringEventAt: Date?
    private(set) var lastMirroringError: String?
    /// Nil means not checked; a positive count keeps the warning active even if a later probe record
    /// exported successfully, because that success alone does not prove the user's manual places did.
    private(set) var pendingManualCloudRecordCount: Int?
    /// Durable user-added rows include direct manual entries and file/service imports.
    var pendingAddedCloudRecordCount: Int? { pendingManualCloudRecordCount }
    private(set) var manualCloudVerificationFailed = false
    /// A successful read-back of every manual/imported UUID is stronger evidence than a prior
    /// retryable export error. Keep the timestamp so a newer failure still remains actionable.
    private(set) var verifiedAddedCloudRecordsAt: Date?
    private(set) var lastRecoveryMessage: String?
    private(set) var automaticRecoveryInProgress = false
    private(set) var automaticRecoveryAttempt = 0
    private var mirroringStateByType: [String: MirroringState] = [:]
    private let accountStatusProvider: AccountStatusProvider
    private let now: () -> Date
    private var refreshInFlight = false

    init(
        accountStatusProvider: @escaping AccountStatusProvider = {
            try await CKContainer(identifier: "iCloud.org.example.Mapsake").accountStatus()
        },
        now: @escaping () -> Date = Date.init
    ) {
        self.accountStatusProvider = accountStatusProvider
        self.now = now
    }

    func setModelStoreMode(_ mode: ModelStoreMode) {
        #if DEBUG || BENCH
        if applyFixtureIfRequested() { return }
        #endif
        modelStoreMode = mode
        storeModeChangedAt = now()
    }

    func refresh() async {
        await refreshIfStale(force: true)
    }

    func refreshIfStale(force: Bool = false, minimumInterval: TimeInterval = 60) async {
        #if DEBUG || BENCH
        if applyFixtureIfRequested() { return }
        #endif
        if !force, let accountCheckedAt,
           now().timeIntervalSince(accountCheckedAt) < minimumInterval { return }
        guard !refreshInFlight else { return }
        refreshInFlight = true
        defer { refreshInFlight = false }
        accountState = .checking
        do {
            switch try await accountStatusProvider() {
            case .available: accountState = .available
            case .noAccount: accountState = .noAccount
            case .restricted: accountState = .restricted
            case .temporarilyUnavailable: accountState = .temporarilyUnavailable
            case .couldNotDetermine: accountState = .unknown
            @unknown default: accountState = .unknown
            }
            accountCheckError = nil
        } catch {
            accountState = .unknown
            accountCheckError = Self.errorSummary(error)
            Log.sync.error("Could not determine iCloud account status: \(error.localizedDescription, privacy: .public)")
        }
        accountCheckedAt = now()
    }

    /// Update the user-visible status from a completed Core Data/CloudKit mirroring event. Each
    /// event type remains independent except for Core Data's transient 134419 interruption: a
    /// newer completed transfer proves the mirroring delegate resumed after that interruption.
    func recordMirroringEvent(type: String, completedAt: Date, succeeded: Bool,
                              errorSummary: String?, errorDomain: String? = nil,
                              errorCode: Int? = nil, retryable: Bool? = nil,
                              supersededByLaterTransfer: Bool? = nil) {
        #if DEBUG || BENCH
        if let fixture = UserDefaults.standard.string(forKey: "syncIssueFixture"),
           fixture != "mirroring" { return }
        #endif
        if let existing = mirroringStateByType[type], existing.completedAt > completedAt { return }
        mirroringStateByType[type] = MirroringState(
            completedAt: completedAt,
            succeeded: succeeded,
            errorSummary: errorSummary,
            errorDomain: errorDomain,
            errorCode: errorCode,
            retryable: retryable ?? ICloudRetryPolicy.isRetryable(
                domain: errorDomain, code: errorCode
            ),
            supersededByLaterTransfer: supersededByLaterTransfer
                ?? ICloudRetryPolicy.isSupersededByLaterTransfer(
                    domain: errorDomain, code: errorCode
                )
        )

        let previousFailureTypes = Set(failedMirroringEventTypes)
        refreshMirroringSummary()
        let recoveredTypes = previousFailureTypes.subtracting(Set(failedMirroringEventTypes))
        if !recoveredTypes.isEmpty {
            Log.sync.info("A newer CloudKit transfer superseded transient mirroring interruption(s): \(recoveredTypes.sorted().joined(separator: ","), privacy: .public)")
        }
    }

    func mirroringEvent(type: String, completedAfter date: Date) -> MirroringEventSummary? {
        guard let state = mirroringStateByType[type], state.completedAt > date else { return nil }
        return MirroringEventSummary(type: type, completedAt: state.completedAt,
                                     succeeded: state.succeeded, errorSummary: state.errorSummary,
                                     errorDomain: state.errorDomain, errorCode: state.errorCode,
                                     retryable: state.retryable,
                                     resolvedByLaterEvidence: false)
    }

    func recordManualCloudVerification(pending: Int?, message: String, failed: Bool = false) {
        pendingManualCloudRecordCount = pending
        manualCloudVerificationFailed = failed
        lastRecoveryMessage = message
        if failed || (pending ?? 0) > 0 { verifiedAddedCloudRecordsAt = nil }
    }

    /// Record only after a CloudKit inventory finds every durable user-added UUID. This does not
    /// alter a PlaceMark or delete retained diagnostics; it merely prevents an older temporary
    /// export error from continuing to present as current after stronger evidence proves recovery.
    func recordAddedCloudInventoryVerified(message: String, at completedAt: Date? = nil) {
        let verifiedAt = completedAt ?? now()
        pendingManualCloudRecordCount = 0
        manualCloudVerificationFailed = false
        lastRecoveryMessage = message
        verifiedAddedCloudRecordsAt = verifiedAt
        refreshMirroringSummary()
    }

    func recordAutomaticRecovery(inProgress: Bool, attempt: Int) {
        automaticRecoveryInProgress = inProgress
        automaticRecoveryAttempt = inProgress ? attempt : 0
    }

    /// Machine-readable runtime state for the explicit iCloud Sync feedback report.
    func diagnosticSnapshot() -> [String: Any] {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return [
            "modelStoreMode": modelStoreMode.rawValue,
            "storeModeChangedAt": iso.string(from: storeModeChangedAt),
            "accountState": accountState.rawValue,
            "accountCheckedAt": accountCheckedAt.map { iso.string(from: $0) } ?? NSNull(),
            "accountCheckError": accountCheckError ?? NSNull(),
            "mirroringHealth": failedMirroringEventTypes.isEmpty
                ? (lastMirroringEventAt == nil ? "unknown" : "healthy") : "failed",
            "failedMirroringEventTypes": failedMirroringEventTypes,
            "retryableMirroringEventTypes": mirroringStateByType.compactMap {
                !$0.value.succeeded && $0.value.retryable ? $0.key : nil
            }.sorted(),
            "supersededTransientMirroringEventTypes": supersededTransientMirroringEventTypes(),
            "lastMirroringEventAt": lastMirroringEventAt.map { iso.string(from: $0) } ?? NSNull(),
            "lastMirroringError": lastMirroringError ?? NSNull(),
            "pendingManualCloudRecordCount": pendingManualCloudRecordCount ?? NSNull(),
            "manualCloudVerificationFailed": manualCloudVerificationFailed,
            "verifiedAddedCloudRecordsAt": verifiedAddedCloudRecordsAt.map {
                iso.string(from: $0)
            } ?? NSNull(),
            "lastRecoveryMessage": lastRecoveryMessage ?? NSNull(),
            "automaticRecoveryInProgress": automaticRecoveryInProgress,
            "automaticRecoveryAttempt": automaticRecoveryAttempt,
            "activeIssue": activeIssue?.kind.rawValue ?? NSNull(),
            "activeIssueFingerprint": activeIssue?.fingerprint ?? NSNull(),
            "uiTitle": title,
            "uiSymbol": symbol,
            "uiStatusProvesSuccessfulTransfer": hasObservedSuccessfulTransfer,
        ]
    }

    private static func errorSummary(_ error: Error) -> String {
        let e = error as NSError
        return "\(e.domain) \(e.code): \(e.localizedDescription)"
    }

    private func unresolvedMirroringFailures() -> [String: MirroringState] {
        let newestSuccessfulTransfer = mirroringStateByType
            .filter { ($0.key == "import" || $0.key == "export") && $0.value.succeeded }
            .map { $0.value.completedAt }
            .max()
        return mirroringStateByType.filter { type, state in
            guard !state.succeeded else { return false }
            if type == "export", state.retryable,
               let verifiedAddedCloudRecordsAt,
               verifiedAddedCloudRecordsAt >= state.completedAt {
                return false
            }
            guard state.supersededByLaterTransfer, let newestSuccessfulTransfer else {
                return true
            }
            return newestSuccessfulTransfer <= state.completedAt
        }
    }

    private func refreshMirroringSummary() {
        let failures = unresolvedMirroringFailures()
        failedMirroringEventTypes = failures.keys.sorted()
        lastMirroringEventAt = mirroringStateByType.values.map(\.completedAt).max()
        lastMirroringError = failures.values.max {
            $0.completedAt < $1.completedAt
        }?.errorSummary
    }

    private func supersededTransientMirroringEventTypes() -> [String] {
        let unresolved = Set(unresolvedMirroringFailures().keys)
        return mirroringStateByType.compactMap { type, state in
            !state.succeeded && !unresolved.contains(type) ? type : nil
        }.sorted()
    }

    var title: String {
        if let activeIssue { return activeIssue.title }
        return switch (modelStoreMode, accountState) {
        case (.cloud, .available): String(localized: "iCloud sync enabled")
        case (.initializing, _), (_, .checking): String(localized: "Checking iCloud")
        case (.cloud, .noAccount), (.cloud, .restricted), (.cloud, .temporarilyUnavailable),
             (.cloud, .unknown), (.local, .available): String(localized: "iCloud sync unavailable")
        case (.local, _), (.memory, _): String(localized: "Stored on this device")
        }
    }

    var symbol: String {
        if let activeIssue { return activeIssue.symbol }
        return modelStoreMode == .cloud && accountState == .available ? "checkmark.icloud.fill" : "icloud.slash"
    }

    var hasObservedSuccessfulTransfer: Bool {
        lastMirroringEventAt != nil && failedMirroringEventTypes.isEmpty
            && (pendingManualCloudRecordCount ?? 0) == 0
            && !manualCloudVerificationFailed
    }

    var mirroringEvents: [MirroringEventSummary] {
        let unresolved = Set(unresolvedMirroringFailures().keys)
        return mirroringStateByType.map { type, state in
            MirroringEventSummary(
                type: type,
                completedAt: state.completedAt,
                succeeded: state.succeeded,
                errorSummary: state.errorSummary,
                errorDomain: state.errorDomain,
                errorCode: state.errorCode,
                retryable: state.retryable,
                resolvedByLaterEvidence: !state.succeeded && !unresolved.contains(type)
            )
        }
        .sorted { $0.type < $1.type }
    }

    var activeIssue: DataSyncIssue? {
        switch modelStoreMode {
        case .initializing:
            return nil
        case .local:
            return DataSyncIssue(kind: .localStore)
        case .memory:
            return DataSyncIssue(kind: .memoryStore)
        case .cloud:
            switch accountState {
            case .checking:
                return nil
            case .noAccount:
                return DataSyncIssue(kind: .noAccount)
            case .restricted:
                return DataSyncIssue(kind: .restricted)
            case .temporarilyUnavailable:
                return DataSyncIssue(kind: .temporarilyUnavailable)
            case .unknown:
                return DataSyncIssue(kind: .unknownAccount)
            case .available:
                let manualPending = (pendingManualCloudRecordCount ?? 0) > 0
                    || manualCloudVerificationFailed
                guard !failedMirroringEventTypes.isEmpty || manualPending else { return nil }
                return DataSyncIssue(
                    kind: .mirroringFailure,
                    failedEventTypes: failedMirroringEventTypes
                        + (manualPending ? [manualCloudVerificationFailed
                            ? "manual-verification" : "manual-records"] : [])
                )
            }
        }
    }

    var needsAttention: Bool { activeIssue != nil }

    /// Includes transient account checks so a warning dismissal survives `.checking`, then clears
    /// after the check reaches a settled healthy state. The event date restarts the automatic
    /// retry grace when CloudKit reports another failure of the same type and fingerprint.
    var warningStateRevision: String {
        let eventRevision = lastMirroringEventAt?.timeIntervalSinceReferenceDate ?? 0
        return "\(modelStoreMode.rawValue):\(accountState.rawValue):\(activeIssue?.fingerprint ?? "none"):\(eventRevision):\(automaticRecoveryInProgress):\(automaticRecoveryAttempt)"
    }

    #if DEBUG || BENCH
    @discardableResult
    private func applyFixtureIfRequested() -> Bool {
        guard let fixture = UserDefaults.standard.string(forKey: "syncIssueFixture") else {
            return false
        }
        accountCheckedAt = now()
        accountCheckError = nil
        switch fixture {
        case "healthy":
            modelStoreMode = .cloud
            accountState = .available
        case "noAccount":
            modelStoreMode = .cloud
            accountState = .noAccount
        case "restricted":
            modelStoreMode = .cloud
            accountState = .restricted
        case "temporary":
            modelStoreMode = .cloud
            accountState = .temporarilyUnavailable
        case "local":
            modelStoreMode = .local
            accountState = .available
        case "memory":
            modelStoreMode = .memory
            accountState = .available
        case "mirroring":
            modelStoreMode = .cloud
            accountState = .available
            recordMirroringEvent(
                type: "export", completedAt: now(), succeeded: false,
                errorSummary: "Test fixture mirroring failure"
            )
        default:
            return false
        }
        return true
    }
    #endif
}
