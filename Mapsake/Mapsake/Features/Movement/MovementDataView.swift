import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import OSLog

/// The Settings data destination owns backup/import/export/deletion. Opening the dashboard or
/// changing its appearance cannot start any of these operations.
struct MovementDataView: View {
    @Environment(\.modelContext) private var context
    @State private var repository = MovementRepository.shared
    @State private var exportURL: URL?
    @State private var working = false
    @State private var importing = false
    @State private var importURL: URL?
    @State private var importPreview: MovementExport.Preview?
    @State private var reviewImport = false
    @State private var confirmDelete = false
    @State private var error: String?
    #if targetEnvironment(macCatalyst)
    @State private var macExport: MovementFileExport?
    @State private var showMacExport = false
    #endif
    var body: some View {
        Form {
            Section("Backups & exports") {
                Button("Export full Movement backup") { export(.backup) }
                Button("Export GPX routes") { export(.gpx) }
                Button("Export timeline CSV") { export(.csv) }
                if let url = exportURL { ShareLink(item: url) { Label("Save or share export", systemImage: "square.and.arrow.up") } }
                Text("Movement ZIP preserves capture evidence and corrections. GPX and CSV omit private-place settings and exact source evidence. Existing Mapsake place-only exports omit Movement history.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Restore") {
                Button("Import Movement backup") { importing = true }
                Text("Review the backup before merging. Existing deletions remain in effect, and importing never enables recording.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button("Delete Movement history", role: .destructive) { confirmDelete = true }
                    .accessibilityIdentifier("movement.data.delete")
                Text("Deleting Movement does not delete existing Atlas place records.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if working { Section { ProgressView("Preparing Movement data") } }
        }
        .disabled(working).navigationTitle("Movement data").navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("movement.data")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip]) { result in
            Task {
                Log.movement.info("Reviewing an explicitly selected Movement backup")
                do {
                    let url = try result.get(); let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let staged = TemporaryFileStore.makeURL(prefix: "movement-import", pathExtension: "zip")
                    try FileManager.default.copyItem(at: url, to: staged)
                    do { importPreview = try await MovementExport.inspect(staged); importURL = staged; reviewImport = true }
                    catch { TemporaryFileStore.remove(staged); throw error }
                } catch {
                    let failure = error as NSError
                    if failure.domain == NSCocoaErrorDomain && failure.code == CocoaError.userCancelled.rawValue {
                        Log.movement.debug("Movement backup selection was cancelled")
                        return
                    }
                    Log.movement.error("Movement backup review failed")
                    self.error = String(localized: "Movement import failed. Your saved history is unchanged.")
                }
            }
        }
        .sheet(isPresented: $reviewImport, onDismiss: { TemporaryFileStore.remove(importURL); importURL = nil }) {
            NavigationStack {
                Form {
                    Section("Review Movement backup") {
                        if let preview = importPreview {
                            LabeledContent("Capture batches", value: preview.batches.formatted())
                            LabeledContent("Corrections and settings", value: preview.changes.formatted())
                            if let start = preview.start { LabeledContent("From", value: start.formatted()) }
                            if let end = preview.end { LabeledContent("Through", value: end.formatted()) }
                        }
                        Text("Import merges private history and corrections. Recording remains disabled until you enable it on this device. Existing deletions remain in effect.")
                        Button("Import Movement backup") { restore() }.disabled(working)
                    }
                }.navigationTitle("Review Movement backup")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { reviewImport = false } } }
            }
        }
        .confirmationDialog("Remove all saved Movement history?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Movement history", role: .destructive) {
                working = true
                Task {
                    defer { working = false }
                    do { try await MovementCoordinator.shared.deleteHistory() }
                    catch { self.error = String(localized: "Movement needs attention") }
                }
            }
        } message: {
            Text("Recording will pause on this device. Saved routes, corrections, and private names will be removed on synced devices. Existing Atlas records are preserved. Export a full backup first if you need it.")
        }
        .alert("Movement needs attention", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
        #if targetEnvironment(macCatalyst)
        .fileExporter(isPresented: $showMacExport, item: macExport, defaultFilename: macExport?.fileName) { result in
            if case .failure = result {
                Log.movement.error("Saving the explicit Movement export failed")
                error = String(localized: "Movement export failed. Your saved data has not been changed.")
            }
            TemporaryFileStore.remove(macExport?.directory); macExport = nil
        } onCancellation: { TemporaryFileStore.remove(macExport?.directory); macExport = nil }
        #endif
    }
    private func export(_ format: MovementExport.Format) {
        Log.movement.info("Preparing an explicit Movement data export")
        working = true
        let container = context.container
        Task {
            defer { working = false }
            do {
                if MovementRecorder.shared.enabled { try MovementRecorder.shared.flush() }
                let url = try await MovementExport.write(container, format: format)
                #if targetEnvironment(macCatalyst)
                macExport = try MovementFileExport(url: url); showMacExport = true
                #else
                TemporaryFileStore.remove(exportURL); exportURL = url
                #endif
                Log.movement.info("Prepared explicit Movement export")
            } catch {
                Log.movement.error("Movement export preparation failed")
                self.error = String(localized: "Movement export failed. Your saved data has not been changed.")
            }
        }
    }
    private func restore() {
        guard let url = importURL else { return }; working = true
        Log.movement.info("Restoring an explicitly confirmed Movement backup")
        Task {
            defer { working = false }
            do { try await MovementExport.restore(url, repository: repository); reviewImport = false }
            catch {
                Log.movement.error("Movement backup restore failed")
                self.error = String(localized: "Movement import failed. Your saved history is unchanged.")
            }
        }
    }
}
