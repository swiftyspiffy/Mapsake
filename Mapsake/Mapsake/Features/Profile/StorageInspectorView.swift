import SwiftUI
import OSLog

/// On-demand metadata only. No launch-time scan, network request, or automatic cleanup.
struct StorageInspectorView: View {
    @State private var report: StorageDiagnostics.Report?
    @State private var plan: StorageScratchCleanup.Plan?
    @State private var outcome: StorageScratchCleanup.Outcome?
    @State private var busy = false
    @State private var confirmCleanup = false
    @State private var refreshID = 0
    @State private var completedRefreshID = -1

    var body: some View {
        List {
            Section {
                Text("Inspect app files without opening their contents. Nothing is uploaded or deleted by a scan.")
                    .foregroundStyle(.secondary)
                if busy { ProgressView("Measuring storage") }
                if let report {
                    sizeRow("Total measured", report.logicalBytes)
                        .accessibilityIdentifier("storageInspector.total")
                    if let available = report.capacity?.availableBytes {
                        sizeRow("Available storage", available)
                    }
                    if !report.complete {
                        Label("Partial storage report", systemImage: "exclamationmark.triangle")
                        Text("Some files could not be measured. Totals may be incomplete; protected files are never changed.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }

            if let report {
                Section("Breakdown") {
                    ForEach(report.groups, id: \.storageInspectorID) { group in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(categoryTitle(group.category))
                                Spacer()
                                Text(bytes(group.logicalBytes)).monospacedDigit()
                            }
                            HStack {
                                Text(rootTitle(group.root))
                                Spacer()
                                Text("\(group.files) files")
                            }
                            .font(.caption).foregroundStyle(.secondary)
                            if let older = group.ageBuckets["over-30-days"], older > 0 {
                                sizeRow("Older than 30 days", older)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }

            Section {
                sizeRow("Old temporary copies", plan?.reclaimableBytes ?? 0)
                    .accessibilityIdentifier("storageInspector.reclaimable")
                Text("Only recognized Mapsake sharing and raw-export copies older than seven days are eligible. Unknown archives, pending imports, feedback, databases, photos, and manually added places stay protected.")
                    .font(.footnote).foregroundStyle(.secondary)
                if plan?.complete == false {
                    Text("Partial storage report").font(.caption).foregroundStyle(.secondary)
                }
                Button("Remove old temporary copies", role: .destructive) { confirmCleanup = true }
                    .disabled(busy || plan?.files.isEmpty != false)
                    .accessibilityIdentifier("storageInspector.cleanup")
                if let outcome {
                    sizeRow("Space reclaimed", outcome.removedBytes)
                    Text("\(outcome.removedFiles) files removed; \(outcome.skippedFiles) files kept after rechecking.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

            Section {
                NavigationLink { FeedbackView(origin: .storageInspector) } label: {
                    Label("Send feedback", systemImage: "envelope")
                }
                .accessibilityIdentifier("storageInspector.feedback")
            } footer: {
                Text("Includes detailed storage metadata and original filenames, with confirmation before sending.")
            }
        }
        .navigationTitle("Storage inspector")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Refresh", systemImage: "arrow.clockwise") { refreshID += 1 }
                    .disabled(busy).accessibilityIdentifier("storageInspector.refresh")
            }
        }
        .task(id: refreshID) {
            if report == nil || completedRefreshID != refreshID { await scan() }
        }
        .alert("Remove old temporary copies?", isPresented: $confirmCleanup) {
            Button("Remove", role: .destructive) { Task { await cleanup() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only the eligible copies shown here will be removed. Files changed since the scan will be kept. This does not remove your saved travel data or copies exported to Files.")
        }
    }

    private func scan() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let worker = Task.detached(priority: .utility) {
            (StorageDiagnostics.captureDevice(), StorageScratchCleanup.scan())
        }
        let result = await withTaskCancellationHandler {
            await worker.value
        } onCancel: { worker.cancel() }
        guard !Task.isCancelled else { return }
        report = result.0
        plan = result.1
        completedRefreshID = refreshID
        Log.data.info("Storage inspector measured \(result.0.fileCount, privacy: .public) files, eligible scratch bytes \(result.1.reclaimableBytes, privacy: .public)")
    }

    private func cleanup() async {
        guard !busy, let plan else { return }
        busy = true
        let worker = Task.detached(priority: .utility) { StorageScratchCleanup.remove(plan) }
        outcome = await worker.value
        busy = false
        await scan()
    }

    private func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    private func sizeRow(_ title: LocalizedStringKey, _ value: Int64) -> some View {
        LabeledContent(title) { Text(bytes(value)).monospacedDigit() }
    }

    private func rootTitle(_ root: String) -> LocalizedStringKey {
        switch root {
        case "app": "Mapsake app"
        case "shared": "Shared app data"
        default: "On this device"
        }
    }

    private func categoryTitle(_ category: String) -> LocalizedStringKey {
        switch category {
        case "installed-app": "Mapsake app"
        case "database", "database-wal", "database-journal", "database-external-blobs": "Travel database"
        case "photo-metadata": "Photo metadata"
        case "derived-photo-search-index", "derived-geocell-cache": "Photo indexes"
        case "legacy-sharing-scratch", "upload-scratch": "Sharing temporary files"
        case "owned-raw-export": "Temporary exports"
        case "archives-protected": "Protected archives"
        case "other-temporary-protected": "Protected temporary files"
        case "pending-imports": "Pending imports"
        case "pending-feedback": "Pending feedback"
        case "diagnostic-history": "Diagnostics"
        case "cloudkit-cache", "other-cache", "system-map-cache": "Other caches"
        case "preferences": "Settings"
        default: "Other app data"
        }
    }
}

private extension StorageDiagnostics.Group {
    var storageInspectorID: String { root + ":" + category }
}
