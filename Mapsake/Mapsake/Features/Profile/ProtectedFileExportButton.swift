#if os(iOS) && !APPCLIP
import SwiftUI
import UniformTypeIdentifiers

/// Build the export only after any required PIN check, then use the system save panel.
struct ProtectedFileExportButton: View {
    let title: LocalizedStringKey
    let format: String
    let name: String
    let type: UTType
    let data: () -> Data
    @State private var needsPIN = false
    @State private var authorized = false
    @State private var showExporter = false
    @State private var error: String?
    @State private var document: ExportFile?

    var body: some View {
        Button {
            if AppLockController.shared.shouldProtectExports { needsPIN = true }
            else { export() }
        } label: { Label(title, systemImage: "square.and.arrow.up") }
        .sheet(isPresented: $needsPIN, onDismiss: {
            guard authorized else { return }
            authorized = false
            export()
        }) {
            ExportPINAuthorizationView(format: format, appLock: AppLockController.shared) {
                authorized = true
                needsPIN = false
            }
        }
        .fileExporter(isPresented: $showExporter, document: document, contentType: type,
                      defaultFilename: name) { result in
            if case .failure(let failure) = result { error = failure.localizedDescription }
            document = nil
        }
        .alert("Export", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func export() {
        document = ExportFile(data: data())
        showExporter = true
    }

    private struct ExportFile: FileDocument {
        static var readableContentTypes: [UTType] { [.data] }
        let data: Data
        init(data: Data) { self.data = data }
        init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }
        func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
            FileWrapper(regularFileWithContents: data)
        }
    }
}
#endif
