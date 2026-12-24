//
//  DataSyncStatusTests.swift
//  MapsakeBenchTests
//

import CloudKit
import XCTest
@testable import Mapsake

@MainActor
final class DataSyncStatusTests: XCTestCase {
    func testConcreteStoreAndAccountFailuresProduceIssues() async {
        let noAccount = DataSyncStatus(accountStatusProvider: { .noAccount })
        noAccount.setModelStoreMode(.cloud)
        await noAccount.refreshIfStale(force: true)
        XCTAssertEqual(noAccount.activeIssue?.kind, .noAccount)

        let restricted = DataSyncStatus(accountStatusProvider: { .restricted })
        restricted.setModelStoreMode(.cloud)
        await restricted.refreshIfStale(force: true)
        XCTAssertEqual(restricted.activeIssue?.kind, .restricted)

        let temporary = DataSyncStatus(accountStatusProvider: { .temporarilyUnavailable })
        temporary.setModelStoreMode(.cloud)
        await temporary.refreshIfStale(force: true)
        XCTAssertEqual(temporary.activeIssue?.kind, .temporarilyUnavailable)

        let local = DataSyncStatus(accountStatusProvider: { .available })
        local.setModelStoreMode(.local)
        await local.refreshIfStale(force: true)
        XCTAssertEqual(local.activeIssue?.kind, .localStore)

        let memory = DataSyncStatus(accountStatusProvider: { .available })
        memory.setModelStoreMode(.memory)
        await memory.refreshIfStale(force: true)
        XCTAssertEqual(memory.activeIssue?.kind, .memoryStore)
    }

    func testHealthyCloudStoreHasNoIssueWithoutClaimingObservedTransfer() async {
        let status = DataSyncStatus(accountStatusProvider: { .available })
        status.setModelStoreMode(.cloud)

        await status.refreshIfStale(force: true)

        XCTAssertNil(status.activeIssue)
        XCTAssertFalse(status.hasObservedSuccessfulTransfer)
        XCTAssertEqual(status.title, String(localized: "iCloud sync enabled"))
    }

    func testMirroringFailureNeedsAttentionUntilNewerSuccessForSameType() async {
        let status = DataSyncStatus(accountStatusProvider: { .available })
        status.setModelStoreMode(.cloud)
        await status.refreshIfStale(force: true)
        let failedAt = Date(timeIntervalSince1970: 100)

        status.recordMirroringEvent(
            type: "export", completedAt: failedAt,
            succeeded: false, errorSummary: "CKError 9: Not authenticated"
        )
        XCTAssertEqual(status.activeIssue?.kind, .mirroringFailure)
        XCTAssertEqual(status.activeIssue?.failedEventTypes, ["export"])

        status.recordMirroringEvent(
            type: "export", completedAt: failedAt.addingTimeInterval(-1),
            succeeded: true, errorSummary: nil
        )
        XCTAssertEqual(status.activeIssue?.kind, .mirroringFailure)

        status.recordMirroringEvent(
            type: "export", completedAt: failedAt.addingTimeInterval(1),
            succeeded: true, errorSummary: nil
        )
        XCTAssertNil(status.activeIssue)
        XCTAssertTrue(status.hasObservedSuccessfulTransfer)
    }

    func testBuild43TransientImportFailureIsSupersededByNewerSuccessfulTransfer() async {
        let status = DataSyncStatus(accountStatusProvider: { .available })
        status.setModelStoreMode(.cloud)
        await status.refreshIfStale(force: true)
        let failedAt = Date(timeIntervalSince1970: 100)

        status.recordMirroringEvent(
            type: "import", completedAt: failedAt,
            succeeded: false,
            errorSummary: "NSCocoaErrorDomain 134419: The operation couldn’t be completed.",
            errorDomain: NSCocoaErrorDomain,
            errorCode: 134_419
        )
        XCTAssertEqual(status.activeIssue?.failedEventTypes, ["import"])

        status.recordMirroringEvent(
            type: "export", completedAt: failedAt.addingTimeInterval(16),
            succeeded: true, errorSummary: nil
        )

        XCTAssertTrue(status.failedMirroringEventTypes.isEmpty)
        XCTAssertNil(status.activeIssue)
        XCTAssertTrue(status.hasObservedSuccessfulTransfer)
    }

    func testCrossDirectionSuccessNeverHidesPermanentOrNewerMirroringFailure() async {
        let status = DataSyncStatus(accountStatusProvider: { .available })
        status.setModelStoreMode(.cloud)
        await status.refreshIfStale(force: true)

        status.recordMirroringEvent(
            type: "import", completedAt: Date(timeIntervalSince1970: 100),
            succeeded: false, errorSummary: "Schema failure",
            errorDomain: NSCocoaErrorDomain, errorCode: 134_406
        )
        status.recordMirroringEvent(
            type: "export", completedAt: Date(timeIntervalSince1970: 110),
            succeeded: true, errorSummary: nil
        )
        XCTAssertEqual(status.activeIssue?.failedEventTypes, ["import"])

        status.recordMirroringEvent(
            type: "import", completedAt: Date(timeIntervalSince1970: 120),
            succeeded: false, errorSummary: "Transient interruption",
            errorDomain: NSCocoaErrorDomain, errorCode: 134_419
        )
        XCTAssertEqual(status.activeIssue?.failedEventTypes, ["import"])
    }

    func testAccountFailureTakesPrecedenceOverMirroringFailure() async {
        let status = DataSyncStatus(accountStatusProvider: { .noAccount })
        status.setModelStoreMode(.cloud)
        status.recordMirroringEvent(
            type: "import", completedAt: .now,
            succeeded: false, errorSummary: "network unavailable"
        )

        await status.refreshIfStale(force: true)

        XCTAssertEqual(status.activeIssue?.kind, .noAccount)
    }

    func testRefreshThrottlesRoutineChecksAndForceBypassesThrottle() async {
        var calls = 0
        var now = Date(timeIntervalSince1970: 1_000)
        let status = DataSyncStatus(
            accountStatusProvider: {
                calls += 1
                return .available
            },
            now: { now }
        )
        status.setModelStoreMode(.cloud)

        await status.refreshIfStale()
        await status.refreshIfStale()
        XCTAssertEqual(calls, 1)

        now.addTimeInterval(61)
        await status.refreshIfStale()
        XCTAssertEqual(calls, 2)

        await status.refreshIfStale(force: true)
        XCTAssertEqual(calls, 3)
    }

    func testRefreshErrorProducesUnknownAccountIssue() async {
        struct TestError: LocalizedError {
            var errorDescription: String? { "status failed" }
        }
        let status = DataSyncStatus(accountStatusProvider: { throw TestError() })
        status.setModelStoreMode(.cloud)

        await status.refreshIfStale(force: true)

        XCTAssertEqual(status.accountState, .unknown)
        XCTAssertEqual(status.activeIssue?.kind, .unknownAccount)
        XCTAssertNotNil(status.accountCheckError)
    }

    func testIssueFingerprintIsStableAndChangesWithFailedEventTypes() async {
        let status = DataSyncStatus(accountStatusProvider: { .available })
        status.setModelStoreMode(.cloud)
        await status.refreshIfStale(force: true)
        status.recordMirroringEvent(
            type: "export", completedAt: Date(timeIntervalSince1970: 10),
            succeeded: false, errorSummary: "first wording"
        )
        let first = try! XCTUnwrap(status.activeIssue)

        status.recordMirroringEvent(
            type: "export", completedAt: Date(timeIntervalSince1970: 20),
            succeeded: false, errorSummary: "different wording"
        )
        let sameKind = try! XCTUnwrap(status.activeIssue)
        XCTAssertEqual(first.fingerprint, sameKind.fingerprint)

        status.recordMirroringEvent(
            type: "import", completedAt: Date(timeIntervalSince1970: 30),
            succeeded: false, errorSummary: "import failed"
        )
        XCTAssertNotEqual(first.fingerprint, status.activeIssue?.fingerprint)
    }

    func testWarningDismissalOnlyHidesMatchingIssueAndClearsAfterRecovery() {
        let first = DataSyncIssue(kind: .noAccount)
        let second = DataSyncIssue(kind: .restricted)

        XCTAssertTrue(SyncWarningState.shouldPresent(issue: first, dismissedFingerprint: ""))
        XCTAssertFalse(SyncWarningState.shouldPresent(
            issue: first, dismissedFingerprint: first.fingerprint
        ))
        XCTAssertTrue(SyncWarningState.shouldPresent(
            issue: second, dismissedFingerprint: first.fingerprint
        ))
        XCTAssertEqual(
            SyncWarningState.reconciledFingerprint(
                issue: nil, dismissedFingerprint: first.fingerprint
            ),
            ""
        )
        XCTAssertEqual(
            SyncWarningState.reconciledFingerprint(
                issue: nil,
                dismissedFingerprint: first.fingerprint,
                isSettled: false
            ),
            first.fingerprint
        )
    }

    func testTransientMirroringFailureWaitsForAutomaticRetryBeforeWarning() {
        let mirroring = DataSyncIssue(kind: .mirroringFailure, failedEventTypes: ["export"])
        let account = DataSyncIssue(kind: .noAccount)

        XCTAssertNil(SyncWarningState.issueToPresent(
            mirroring, automaticRetryGraceElapsed: false
        ))
        XCTAssertEqual(
            SyncWarningState.issueToPresent(mirroring, automaticRetryGraceElapsed: true),
            mirroring
        )
        XCTAssertEqual(
            SyncWarningState.issueToPresent(account, automaticRetryGraceElapsed: false),
            account
        )
        XCTAssertNil(SyncWarningState.issueToPresent(
            nil, automaticRetryGraceElapsed: true
        ))
    }

    func testRepeatedMirroringFailureRestartsAutomaticRetryGraceRevision() async {
        let status = DataSyncStatus(accountStatusProvider: { .available })
        status.setModelStoreMode(.cloud)
        await status.refreshIfStale(force: true)
        status.recordMirroringEvent(
            type: "export", completedAt: Date(timeIntervalSince1970: 10),
            succeeded: false, errorSummary: "first transient failure"
        )
        let firstRevision = status.warningStateRevision

        status.recordMirroringEvent(
            type: "export", completedAt: Date(timeIntervalSince1970: 20),
            succeeded: false, errorSummary: "second transient failure"
        )

        XCTAssertNotEqual(firstRevision, status.warningStateRevision)
        XCTAssertEqual(status.activeIssue?.failedEventTypes, ["export"])
    }

    func testDiagnosticsExposeIssueWithoutClaimingSuccessfulTransfer() async {
        let status = DataSyncStatus(accountStatusProvider: { .noAccount })
        status.setModelStoreMode(.cloud)
        await status.refreshIfStale(force: true)

        let snapshot = status.diagnosticSnapshot()

        XCTAssertEqual(snapshot["activeIssue"] as? String, "noAccount")
        XCTAssertEqual(snapshot["uiStatusProvesSuccessfulTransfer"] as? Bool, false)
    }

    func testPendingManualPlacesKeepSyncInAttentionStateUntilVerified() async {
        let status = DataSyncStatus(accountStatusProvider: { .available })
        status.setModelStoreMode(.cloud)
        await status.refreshIfStale(force: true)
        status.recordMirroringEvent(
            type: "export", completedAt: .now, succeeded: true, errorSummary: nil
        )

        status.recordManualCloudVerification(pending: 3, message: "Still pending")

        XCTAssertEqual(status.activeIssue?.kind, .mirroringFailure)
        XCTAssertEqual(status.activeIssue?.failedEventTypes, ["manual-records"])
        XCTAssertFalse(status.hasObservedSuccessfulTransfer)
        XCTAssertEqual(status.diagnosticSnapshot()["pendingManualCloudRecordCount"] as? Int, 3)

        status.recordManualCloudVerification(pending: 0, message: "Verified")

        XCTAssertNil(status.activeIssue)
        XCTAssertTrue(status.hasObservedSuccessfulTransfer)
    }

    func testCloudKitCodeTwoIsReportedAsPartialFailureWithItemDetails() {
        let itemError = CloudSyncEventRecorder.ErrorRecord(
            domain: CKErrorDomain,
            code: CKError.networkFailure.rawValue,
            description: "Network failure",
            failureReason: nil,
            recoverySuggestion: nil,
            debugDescription: "",
            userInfo: [:],
            partialErrors: [:],
            underlying: nil
        )
        let partialFailure = CloudSyncEventRecorder.ErrorRecord(
            domain: CKErrorDomain,
            code: CKError.partialFailure.rawValue,
            description: "Partial failure",
            failureReason: nil,
            recoverySuggestion: nil,
            debugDescription: "",
            userInfo: [:],
            partialErrors: ["manual-place": itemError],
            underlying: nil
        )

        let summary = CloudSyncEventRecorder.summary(partialFailure)

        XCTAssertTrue(summary.hasPrefix("CloudKit partial failure:"))
        XCTAssertTrue(summary.contains("1 item error(s)"))
        XCTAssertTrue(summary.contains("manual-place"))
        XCTAssertFalse(summary.localizedCaseInsensitiveContains("network unavailable"))
    }

    func testCloudKitCodeTwoUsesEveryItemErrorForRecoveryPolicy() async {
        func error(_ domain: String, _ code: Int, _ description: String) -> CloudSyncEventRecorder.ErrorRecord {
            CloudSyncEventRecorder.ErrorRecord(
                domain: domain, code: code, description: description,
                failureReason: nil, recoverySuggestion: nil, debugDescription: "",
                userInfo: [:], partialErrors: [:], underlying: nil
            )
        }
        func partial(_ items: [String: CloudSyncEventRecorder.ErrorRecord]) -> CloudSyncEventRecorder.ErrorRecord {
            CloudSyncEventRecorder.ErrorRecord(
                domain: CKErrorDomain, code: CKError.partialFailure.rawValue,
                description: "Partial failure", failureReason: nil,
                recoverySuggestion: nil, debugDescription: "", userInfo: [:],
                partialErrors: items, underlying: nil
            )
        }

        let networkOnly = partial([
            "place-a": error(CKErrorDomain, CKError.networkFailure.rawValue, "Network")
        ])
        XCTAssertTrue(CloudSyncEventRecorder.isRetryable(networkOnly))
        XCTAssertFalse(CloudSyncEventRecorder.isSupersededByLaterTransfer(networkOnly))

        let mixed = partial([
            "place-a": error(CKErrorDomain, CKError.networkFailure.rawValue, "Network"),
            "place-b": error(CKErrorDomain, CKError.notAuthenticated.rawValue, "Account")
        ])
        XCTAssertFalse(CloudSyncEventRecorder.isRetryable(mixed),
                       "one permanent item must prevent a misleading automatic retry")
        XCTAssertFalse(CloudSyncEventRecorder.isSupersededByLaterTransfer(mixed))

        let interrupted = partial([
            "place-a": error(NSCocoaErrorDomain, 134_419, "Interrupted"),
            "place-b": error(NSCocoaErrorDomain, 134_419, "Interrupted")
        ])
        XCTAssertTrue(CloudSyncEventRecorder.isRetryable(interrupted))
        XCTAssertTrue(CloudSyncEventRecorder.isSupersededByLaterTransfer(interrupted))

        let status = DataSyncStatus(accountStatusProvider: { .available })
        status.setModelStoreMode(.cloud)
        await status.refreshIfStale(force: true)
        let failedAt = Date(timeIntervalSince1970: 100)
        status.recordMirroringEvent(
            type: "import", completedAt: failedAt, succeeded: false,
            errorSummary: CloudSyncEventRecorder.summary(interrupted),
            errorDomain: interrupted.domain, errorCode: interrupted.code,
            retryable: CloudSyncEventRecorder.isRetryable(interrupted),
            supersededByLaterTransfer:
                CloudSyncEventRecorder.isSupersededByLaterTransfer(interrupted)
        )
        XCTAssertEqual(
            status.diagnosticSnapshot()["retryableMirroringEventTypes"] as? [String],
            ["import"]
        )

        status.recordMirroringEvent(
            type: "export", completedAt: failedAt.addingTimeInterval(10),
            succeeded: true, errorSummary: nil
        )
        XCTAssertNil(status.activeIssue,
                     "a later transfer proves an all-134419 partial interruption recovered")

        status.recordMirroringEvent(
            type: "import", completedAt: failedAt.addingTimeInterval(20), succeeded: false,
            errorSummary: CloudSyncEventRecorder.summary(mixed),
            errorDomain: mixed.domain, errorCode: mixed.code,
            retryable: CloudSyncEventRecorder.isRetryable(mixed),
            supersededByLaterTransfer: CloudSyncEventRecorder.isSupersededByLaterTransfer(mixed)
        )
        status.recordMirroringEvent(
            type: "export", completedAt: failedAt.addingTimeInterval(30),
            succeeded: true, errorSummary: nil
        )
        XCTAssertEqual(status.activeIssue?.failedEventTypes, ["import"],
                       "an unrelated success must not hide a permanent per-item failure")
        XCTAssertEqual(
            status.diagnosticSnapshot()["retryableMirroringEventTypes"] as? [String],
            []
        )
    }

    func testReconciliationFindsOnlyLocalAddedRowsMissingFromCloud() {
        let synced = Set((0..<632).map { _ in UUID() })
        let missing = Set((0..<11).map { _ in UUID() })
        let cloudOnly = Set((0..<4).map { _ in UUID() })

        let pending = ICloudSyncRecovery.pendingAddedIDs(
            local: synced.union(missing), cloud: synced.union(cloudOnly)
        )

        XCTAssertEqual(pending, missing)
        XCTAssertTrue(pending.isDisjoint(with: cloudOnly),
                      "cloud-only rows must never be interpreted as records to delete")
        XCTAssertEqual(
            ICloudSyncRecovery.pendingManualIDs(
                local: synced.union(missing), cloud: synced.union(cloudOnly)
            ),
            pending,
            "the compatibility seam must use the same non-destructive reconciliation"
        )
    }

    func testAutomaticRetryPolicyAcceptsOnlyKnownTransientExportFailures() {
        XCTAssertTrue(ICloudRetryPolicy.isRetryable(
            domain: CKErrorDomain, code: CKError.partialFailure.rawValue
        ))
        XCTAssertTrue(ICloudRetryPolicy.isRetryable(
            domain: CKErrorDomain, code: CKError.networkFailure.rawValue
        ))
        XCTAssertTrue(ICloudRetryPolicy.isRetryable(
            domain: NSCocoaErrorDomain, code: 134_419
        ))
        XCTAssertFalse(ICloudRetryPolicy.isRetryable(
            domain: CKErrorDomain, code: CKError.notAuthenticated.rawValue
        ))
        XCTAssertFalse(ICloudRetryPolicy.isRetryable(
            domain: CKErrorDomain, code: CKError.badDatabase.rawValue
        ))
        XCTAssertFalse(ICloudRetryPolicy.isRetryable(domain: nil, code: nil))
    }

    func testRetryableClassificationUsesStructuredDomainAndCodeNotMessageText() async {
        let status = DataSyncStatus(accountStatusProvider: { .available })
        status.setModelStoreMode(.cloud)
        await status.refreshIfStale(force: true)
        status.recordMirroringEvent(
            type: "export", completedAt: .now, succeeded: false,
            errorSummary: "A translated or changed message",
            errorDomain: CKErrorDomain, errorCode: CKError.partialFailure.rawValue
        )

        XCTAssertEqual(status.mirroringEvents.count, 1)
        XCTAssertTrue(status.mirroringEvents[0].isRetryableExportFailure)

        status.recordMirroringEvent(
            type: "import", completedAt: .now.addingTimeInterval(1), succeeded: false,
            errorSummary: "Another translated message",
            errorDomain: NSCocoaErrorDomain, errorCode: 134_419
        )
        let importFailure = try! XCTUnwrap(
            status.mirroringEvents.first { $0.type == "import" }
        )
        XCTAssertTrue(importFailure.isRetryableFailure)
        XCTAssertFalse(importFailure.isRetryableExportFailure)
    }

    func testFailedManualReadbackCannotBeHiddenBySuccessfulProbeExport() async {
        let status = DataSyncStatus(accountStatusProvider: { .available })
        status.setModelStoreMode(.cloud)
        await status.refreshIfStale(force: true)
        status.recordMirroringEvent(
            type: "export", completedAt: .now, succeeded: true, errorSummary: nil
        )

        status.recordManualCloudVerification(
            pending: nil, message: "Readback unavailable", failed: true
        )

        XCTAssertEqual(status.activeIssue?.kind, .mirroringFailure)
        XCTAssertEqual(status.activeIssue?.failedEventTypes, ["manual-verification"])
        XCTAssertFalse(status.hasObservedSuccessfulTransfer)
        XCTAssertEqual(status.diagnosticSnapshot()["manualCloudVerificationFailed"] as? Bool, true)

        status.recordManualCloudVerification(pending: 0, message: "Verified")
        XCTAssertNil(status.activeIssue)
        XCTAssertTrue(status.hasObservedSuccessfulTransfer)
    }

    func testAutomaticRecoveryProgressIsVisibleInDiagnosticsAndWarningRevision() async {
        let status = DataSyncStatus(accountStatusProvider: { .available })
        status.setModelStoreMode(.cloud)
        await status.refreshIfStale(force: true)
        let initialRevision = status.warningStateRevision

        status.recordAutomaticRecovery(inProgress: true, attempt: 2)

        XCTAssertNotEqual(status.warningStateRevision, initialRevision)
        XCTAssertEqual(status.diagnosticSnapshot()["automaticRecoveryInProgress"] as? Bool, true)
        XCTAssertEqual(status.diagnosticSnapshot()["automaticRecoveryAttempt"] as? Int, 2)

        status.recordAutomaticRecovery(inProgress: false, attempt: 2)
        XCTAssertFalse(status.automaticRecoveryInProgress)
        XCTAssertEqual(status.automaticRecoveryAttempt, 0)
    }
}
