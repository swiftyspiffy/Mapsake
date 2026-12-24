//
//  ICloudSyncStatusView.swift
//  Mapsake
//
//  Visible, actionable iCloud state. Mapsake can explain an account or store-level block, but it
//  cannot override the Apple Account settings that control CloudKit availability.
//

#if !os(tvOS) && !APPCLIP
import CloudKit
import OSLog
import SwiftUI
import SwiftData
import UIKit

@MainActor
struct ICloudSyncContextReport: Equatable {
    struct Transfer: Equatable, Identifiable {
        let id: String
        let type: String
        let startedAt: Date
        let completedAt: Date?
        let succeeded: Bool
        let errorDomain: String?
        let errorCode: Int?
        let itemFailureCount: Int
        let childErrorKinds: [String]
        let retryable: Bool
    }

    let generatedAt: Date
    let storeMode: DataSyncStatus.ModelStoreMode
    let accountState: DataSyncStatus.AccountState
    let pendingAddedRecords: Int?
    let automaticRecoveryInProgress: Bool
    let automaticRecoveryAttempt: Int
    let headline: String
    let explanation: String
    let transfers: [Transfer]

    static func current(status: DataSyncStatus) -> ICloudSyncContextReport {
        current(
            status: status, events: CloudSyncEventRecorder.shared.events(), now: .now)
    }

    static func current(
        status: DataSyncStatus,
        events: [CloudSyncEventRecorder.RecordedEvent],
        now: Date
    ) -> ICloudSyncContextReport {
        let transfers = events.sorted { $0.startDate > $1.startDate }.prefix(12)
            .enumerated().map { index, event in
            let children = event.error?.partialErrors.values ?? Dictionary<String, CloudSyncEventRecorder.ErrorRecord>().values
            return Transfer(
                // The source event identifier can contain a private CloudKit value. A bounded
                // presentation index is sufficient for SwiftUI identity and keeps it out of the
                // screenshot report model entirely.
                id: String(index),
                type: event.type,
                startedAt: event.startDate,
                completedAt: event.endDate,
                succeeded: event.succeeded,
                errorDomain: event.error?.domain,
                errorCode: event.error?.code,
                itemFailureCount: event.error?.partialErrors.count ?? 0,
                childErrorKinds: Array(Set(children.map { "\($0.domain) \($0.code)" })).sorted(),
                retryable: event.error.map(CloudSyncEventRecorder.isRetryable) ?? false)
        }
        let unresolvedTypes = Set(status.failedMirroringEventTypes)
        let latestFailure = events
            .filter {
                $0.endDate != nil && !$0.succeeded && unresolvedTypes.contains($0.type)
            }
            .max { ($0.endDate ?? $0.startDate) < ($1.endDate ?? $1.startDate) }
        let reason = explanation(for: latestFailure?.error, issue: status.activeIssue)
        return ICloudSyncContextReport(
            generatedAt: now,
            storeMode: status.modelStoreMode,
            accountState: status.accountState,
            pendingAddedRecords: status.pendingAddedCloudRecordCount,
            automaticRecoveryInProgress: status.automaticRecoveryInProgress,
            automaticRecoveryAttempt: status.automaticRecoveryAttempt,
            headline: reason.headline,
            explanation: reason.detail,
            transfers: transfers)
    }

    private static func explanation(
        for error: CloudSyncEventRecorder.ErrorRecord?, issue: DataSyncIssue?
    ) -> (headline: String, detail: String) {
        guard let error else {
            if issue?.kind == .localStore || issue?.kind == .memoryStore {
                return (
                    String(localized: "Mapsake could not open its iCloud store"),
                    String(localized: "The app is currently using an on-device fallback. Local data is not being deleted, but this launch cannot exchange changes with iCloud."))
            }
            return (
                String(localized: "No retained transfer error"),
                String(localized: "Mapsake has not retained a completed CloudKit failure on this device. A warning may instead reflect Apple Account availability, a pending verification, or a transfer still in progress."))
        }
        if error.domain == CKErrorDomain && error.code == CKError.partialFailure.rawValue {
            if error.partialErrors.isEmpty {
                return (
                    String(localized: "CloudKit reported a partial failure"),
                    String(localized: "Error 2 is a wrapper meaning at least one item in the transfer failed. Apple did not provide an item-level reason in the retained event, so Mapsake keeps the warning visible and leaves the local records unchanged."))
            }
            if CloudSyncEventRecorder.isRetryable(error) {
                return (
                    String(localized: "Some iCloud items need another attempt"),
                    String(localized: "CloudKit error 2 wraps individual item failures. Every retained child error is temporary, so Mapsake and CloudKit can retry while the on-device records remain unchanged."))
            }
            return (
                String(localized: "Some iCloud items could not be uploaded"),
                String(localized: "CloudKit error 2 wraps individual item failures. At least one retained child error is not classified as temporary, so Mapsake keeps the warning visible for review without changing the on-device records."))
        }
        if CloudSyncEventRecorder.isRetryable(error) {
            return (
                String(localized: "iCloud reported a temporary transfer problem"),
                String(localized: "The retained Apple error is classified as retryable. Mapsake keeps local records intact while CloudKit or the safe retry flow attempts the transfer again."))
        }
        return (
            String(localized: "iCloud reported a transfer problem"),
            String(localized: "The retained Apple error is not classified as temporary. Mapsake keeps local records intact and shows this context so it can be included with feedback."))
    }
}

struct SyncWarningBanner: View {
    let issue: DataSyncIssue
    let openDetails: () -> Void
    let dismiss: () -> Void

    // Signing out is a supported local-only choice, not a failure to save the map.
    // Keep actual storage and transfer failures prominent.
    private var isLocalNotice: Bool { issue.kind == .noAccount }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: openDetails) {
                HStack(spacing: 12) {
                    Image(systemName: issue.symbol)
                        .font(isLocalNotice ? .subheadline : .title3)
                        .foregroundStyle(isLocalNotice ? Color.secondary : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isLocalNotice ? String(localized: "Stored on this device") : issue.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        if !isLocalNotice {
                            Text("Tap to see why syncing is unavailable.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("syncWarning.openDetails")
            .accessibilityHint("Tap to see why syncing is unavailable.")

            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .frame(width: 30, height: 30)
                    .background(.thinMaterial, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss iCloud warning")
            .accessibilityIdentifier("syncWarning.dismiss")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, isLocalNotice ? 0 : 12)
        .frame(maxWidth: 640)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isLocalNotice ? Color.clear : .orange.opacity(0.55), lineWidth: 1)
        }
        .shadow(color: .black.opacity(isLocalNotice ? 0 : 0.16), radius: 10, y: 4)
        .padding(.horizontal, 12)
        .padding(.vertical, isLocalNotice ? 4 : 8)
        .onAppear {
            Log.sync.debug("Presenting sync status: \(issue.kind.rawValue, privacy: .public), compact: \(isLocalNotice)")
        }
    }
}

struct ICloudSyncStatusView: View {
    var showsDoneButton = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.modelContext) private var context
    @State private var syncStatus = DataSyncStatus.shared
    @State private var checkingAgain = false
    @State private var recoveryMessage: String?

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: syncStatus.symbol)
                        .font(.title2)
                        .foregroundStyle(syncStatus.needsAttention ? .orange : .green)
                        .frame(width: 34)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(syncStatus.title).font(.headline)
                        if let issue = syncStatus.activeIssue {
                            Text(issue.message).foregroundStyle(.secondary)
                        } else if syncStatus.hasObservedSuccessfulTransfer {
                            Text("Mapsake is using its iCloud store and has observed a completed transfer.")
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Mapsake is using its iCloud store. No completed transfer has been recorded on this device yet.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityIdentifier("syncStatus.summary")
            }

            Section("Current state") {
                detailRow("Storage", value: storeModeText)
                detailRow("Apple Account", value: accountStateText)
                if syncStatus.mirroringEvents.isEmpty {
                    detailRow("CloudKit activity", value: String(localized: "None recorded yet"))
                } else {
                    ForEach(syncStatus.mirroringEvents, id: \.type) { event in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(eventTypeText(event.type))
                                Text(event.completedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Label {
                                Text(event.succeeded ? String(localized: "Completed")
                                     : event.resolvedByLaterEvidence
                                        ? String(localized: "Verified") : String(localized: "Failed"))
                            } icon: {
                                Image(systemName: event.succeeded || event.resolvedByLaterEvidence
                                      ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(event.succeeded || event.resolvedByLaterEvidence
                                             ? .green : .orange)
                        }
                    }
                }
                if let error = syncStatus.lastMirroringError ?? syncStatus.accountCheckError {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Latest error").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(error).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
                NavigationLink {
                    ICloudSyncContextView(report: .current(status: syncStatus))
                } label: {
                    Label("Show additional sync context", systemImage: "doc.text.magnifyingglass")
                }
                .accessibilityIdentifier("syncStatus.additionalContext")
                if let pending = syncStatus.pendingAddedCloudRecordCount {
                    detailRow("Added places waiting", value: pending.formatted())
                }
                if let verifiedAt = syncStatus.verifiedAddedCloudRecordsAt {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Added place verification")
                            Text(verifiedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Label("Complete", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(.green)
                    }
                }
                if let message = syncStatus.lastRecoveryMessage {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            }

            if let issue = syncStatus.activeIssue {
                Section("What to do") {
                    Text(guidance(for: issue))
                    Text("Mapsake cannot turn on iCloud, sign in to an Apple Account, or remove a system restriction for you.")
                        .foregroundStyle(.secondary)
                    if issue.requiresRestart {
                        Text("After iCloud is available, close and reopen Mapsake so it can reconnect to the iCloud store.")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                Button {
                    Task {
                        checkingAgain = true
                        let outcome = await ICloudSyncRecovery.retry(context: context, status: syncStatus)
                        recoveryMessage = outcome.message
                        checkingAgain = false
                    }
                } label: {
                    if checkingAgain {
                        HStack { ProgressView(); Text("Checking iCloud and retrying safely…") }
                    } else {
                        Label("Check again", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(checkingAgain)
                .accessibilityIdentifier("syncStatus.checkAgain")

                Button {
                    openURL(URL(string: UIApplication.openSettingsURLString)!)
                } label: {
                    Label("Open Settings", systemImage: "gearshape")
                }
                .accessibilityIdentifier("syncStatus.openSettings")

                NavigationLink {
                    FeedbackView(preselectICloudDiagnostics: true)
                } label: {
                    Label("Send iCloud diagnostics", systemImage: "paperplane")
                }
                .accessibilityIdentifier("syncStatus.feedback")
            } footer: {
                Text("In Settings, open your Apple Account, choose iCloud, choose See All, then confirm Mapsake is enabled.")
            }
        }
        .navigationTitle("iCloud Sync")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDoneButton {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task { await syncStatus.refreshIfStale() }
        .alert("iCloud Sync", isPresented: Binding(
            get: { recoveryMessage != nil }, set: { if !$0 { recoveryMessage = nil } }
        )) {
            Button("OK") { recoveryMessage = nil }
        } message: {
            Text(recoveryMessage ?? "")
        }
    }

    private func detailRow(_ title: LocalizedStringKey, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }

    private var storeModeText: String {
        switch syncStatus.modelStoreMode {
        case .initializing: String(localized: "Starting")
        case .cloud: String(localized: "iCloud")
        case .local: String(localized: "On this device only")
        case .memory: String(localized: "Temporary memory")
        }
    }

    private var accountStateText: String {
        switch syncStatus.accountState {
        case .checking: String(localized: "Checking")
        case .available: String(localized: "Available")
        case .noAccount: String(localized: "Not signed in")
        case .restricted: String(localized: "Restricted")
        case .temporarilyUnavailable: String(localized: "Temporarily unavailable")
        case .unknown: String(localized: "Could not determine")
        }
    }

    private func eventTypeText(_ type: String) -> String {
        switch type {
        case "setup": String(localized: "CloudKit setup")
        case "import": String(localized: "Import from iCloud")
        case "export": String(localized: "Upload to iCloud")
        default: String(localized: "iCloud activity")
        }
    }

    private func guidance(for issue: DataSyncIssue) -> String {
        switch issue.kind {
        case .noAccount, .restricted:
            String(localized: "Open Settings and check that this device is signed in to the intended Apple Account with iCloud Drive and Mapsake enabled.")
        case .temporarilyUnavailable, .unknownAccount:
            String(localized: "Check your internet connection and Apple Account status, then use Check again.")
        case .mirroringFailure:
            String(localized: "Keep Mapsake open with a network connection, then use Check again. If the failure continues, send iCloud diagnostics below.")
        case .localStore, .memoryStore:
            String(localized: "Confirm iCloud is available in Settings, then close and reopen Mapsake.")
        }
    }
}

private struct ICloudSyncContextView: View {
    let report: ICloudSyncContextReport

    var body: some View {
        List {
            Section("Why this is showing") {
                Text(report.headline).font(.headline)
                Text(report.explanation).foregroundStyle(.secondary)
            }
            Section("State at time viewed") {
                row("Viewed", report.generatedAt.formatted(date: .abbreviated, time: .standard))
                row("Storage", storeText)
                row("Apple Account", accountText)
                if let count = report.pendingAddedRecords {
                    row("Added records waiting", count.formatted())
                }
                if report.automaticRecoveryInProgress {
                    row("Safe retry", String(localized: "Attempt \(report.automaticRecoveryAttempt) in progress"))
                }
            }
            Section {
                if report.transfers.isEmpty {
                    Text("No CloudKit transfer events have been retained on this device yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(report.transfers) { transfer in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(eventText(transfer.type)).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(resultText(transfer)).font(.caption.weight(.semibold))
                                    .foregroundStyle(transfer.succeeded ? .green : .orange)
                            }
                            Text(transfer.startedAt.formatted(date: .abbreviated, time: .standard))
                                .font(.caption).foregroundStyle(.secondary)
                            if let domain = transfer.errorDomain, let code = transfer.errorCode {
                                Text(verbatim: "\(domain) \(code)").font(.caption.monospaced())
                                    .textSelection(.enabled)
                            }
                            if transfer.itemFailureCount > 0 {
                                Text("\(transfer.itemFailureCount) item failures: \(transfer.childErrorKinds.joined(separator: ", "))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("Recent iCloud transfers")
            } footer: {
                Text("This screen is safe to screenshot. It omits account and record identifiers, place names, coordinates, dates of travel, notes, photos, and credentials.")
            }
        }
        .navigationTitle("iCloud Sync Context")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("syncContext.screen")
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        HStack { Text(title); Spacer(); Text(value).foregroundStyle(.secondary) }
    }

    private var storeText: String {
        switch report.storeMode {
        case .initializing: String(localized: "Starting")
        case .cloud: String(localized: "iCloud")
        case .local: String(localized: "On this device only")
        case .memory: String(localized: "Temporary memory")
        }
    }

    private var accountText: String {
        switch report.accountState {
        case .checking: String(localized: "Checking")
        case .available: String(localized: "Available")
        case .noAccount: String(localized: "Not signed in")
        case .restricted: String(localized: "Restricted")
        case .temporarilyUnavailable: String(localized: "Temporarily unavailable")
        case .unknown: String(localized: "Could not determine")
        }
    }

    private func eventText(_ type: String) -> String {
        switch type {
        case "setup": String(localized: "CloudKit setup")
        case "import": String(localized: "Import from iCloud")
        case "export": String(localized: "Upload to iCloud")
        default: String(localized: "iCloud activity")
        }
    }

    private func resultText(_ transfer: ICloudSyncContextReport.Transfer) -> String {
        guard transfer.completedAt != nil else { return String(localized: "In progress") }
        if transfer.succeeded { return String(localized: "Completed") }
        return transfer.retryable ? String(localized: "Retryable") : String(localized: "Needs review")
    }
}
#endif
