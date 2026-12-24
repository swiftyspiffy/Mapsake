import SwiftUI

/// Uses the existing private draft files. A draft is never an implicit model save.
private struct EditorDraftRecovery<Value: Codable & Equatable>: ViewModifier {
    @Binding var value: Value
    let key: String
    let source: Data?
    @Bindable var controller: PersonalDraftController
    var save: (() -> Void)?
    var inlineRecovery: Bool
    let summary: (Value) -> String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var leaving = false
    @State private var original: Value?

    private var changed: Bool { !controller.completed && original.map { value != $0 } == true }

    func body(content: Content) -> some View {
        Group {
            if inlineRecovery && controller.recoveryPresented {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Recover your edits").font(.headline)
                    Text("Saved version").font(.subheadline.bold())
                    Text(summary(value))
                    if let recovered = controller.recovered(Value.self) {
                        Text("Draft version").font(.subheadline.bold())
                        Text(summary(recovered))
                    }
                    recoveryActions
                }
                .buttonStyle(.borderless)
                .padding(.vertical, 6)
            } else {
                content
            }
        }
            .onAppear {
                var revision = PersonalizationRevision(nil)
                revision.payload = source
                controller.prepare(value, key: key, record: nil, sourceRevision: revision)
                if original == nil { original = controller.initial.flatMap { try? JSONDecoder().decode(Value.self, from: $0) } }
            }
            .onChange(of: controller.initial) { _, data in
                original = data.flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
            }
            .task(id: value) {
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                controller.capture(value)
            }
            .onChange(of: source) { _, source in
                guard !controller.completed, controller.revision?.payload != source else { return }
                controller.capture(value)
                controller.error = String(localized: "The saved version changed. Keep this draft and reopen the editor to review both versions.")
            }
            .onChange(of: phase) { _, phase in if phase != .active { controller.capture(value) } }
            .onDisappear { controller.capture(value) }
            .interactiveDismissDisabled(changed)
            .toolbar {
                if save != nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            if changed { leaving = true } else { dismiss() }
                        }
                    }
                }
            }
            .confirmationDialog("Keep your unfinished edits?", isPresented: $leaving, titleVisibility: .visible) {
                if let save { Button("Save", action: save) }
                Button("Keep Draft") { controller.error = nil; controller.capture(value); if controller.error == nil { dismiss() } }
                Button("Discard", role: .destructive) { controller.discard(); if controller.error == nil { controller.complete(); dismiss() } }
                Button("Continue editing", role: .cancel) {}
            }
            .sheet(isPresented: inlineRecovery ? .constant(false) : $controller.recoveryPresented) {
                NavigationStack {
                    Form {
                        Section("Saved version") { Text(summary(value)) }
                        if let recovered = controller.recovered(Value.self) {
                            Section("Draft version") { Text(summary(recovered)) }
                        }
                        recoveryActions
                    }
                    .navigationTitle("Recover your edits")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { controller.recoveryPresented = false; dismiss() }
                    } }
                    .interactiveDismissDisabled()
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let error = controller.error, !controller.recoveryPresented {
                    VStack {
                        Text(error).font(.callout)
                        Button("Try again") { controller.error = nil; controller.capture(value) }
                    }.padding().background(.regularMaterial)
                }
            }
    }

    @ViewBuilder private var recoveryActions: some View {
        if let recovered = controller.recovered(Value.self) {
            if controller.pending?.base != controller.revision {
                Text("The saved version changed after this draft began. Compare both versions, then review your draft before saving.")
            }
            Button("Review draft") { value = recovered; controller.resume(); controller.capture(value) }
                .accessibilityIdentifier("draft.resume")
        }
        if let error = controller.error { Text(error).foregroundStyle(.orange) }
        Button("Discard draft", role: .destructive) { controller.discard() }
            .accessibilityIdentifier("draft.discard")
    }
}

extension View {
    func editorDraft<Value: Codable & Equatable>(_ value: Binding<Value>, key: String, source: Data? = nil,
        controller: PersonalDraftController, save: (() -> Void)? = nil, inlineRecovery: Bool = false,
        summary: @escaping (Value) -> String) -> some View {
        modifier(EditorDraftRecovery(value: value, key: key, source: source, controller: controller, save: save,
                                     inlineRecovery: inlineRecovery, summary: summary))
    }
}

enum EditorDraftSource {
    static func data<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(value)
    }
}
