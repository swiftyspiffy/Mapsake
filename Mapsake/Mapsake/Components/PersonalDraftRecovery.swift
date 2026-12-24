import SwiftUI

private struct PersonalDraftRecovery<Value: Codable & Equatable>: ViewModifier {
    @Binding var value: Value
    let key: String
    let sourceKey: String?
    let records: [SyncedConfigurationRecord]
    let ready: Bool
    @Bindable var controller: PersonalDraftController
    let summary: (Value) -> String
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .onChange(of: ready, initial: true) { _, ready in
                if ready { controller.prepare(value, key: key, record: TravelPersonalization.winners(records)[sourceKey ?? key]) }
            }
            .task(id: value) {
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                controller.capture(value)
            }
            .onChange(of: phase) { _, phase in if phase != .active { controller.capture(value) } }
            .onDisappear { controller.capture(value) }
            .sheet(isPresented: $controller.recoveryPresented) {
                NavigationStack {
                    Form {
                        Section("Saved version") { Text(summary(value)).textSelection(.enabled) }
                        if let recovered = controller.recovered(Value.self) {
                            Section("Draft version") { Text(summary(recovered)).textSelection(.enabled) }
                            if controller.pending?.base != controller.revision {
                                Section { Text("The saved version changed after this draft began. Compare both versions, then review your draft before saving.") }
                            }
                            Button("Review draft") {
                                value = recovered
                                controller.resume()
                                controller.capture(recovered)
                            }.accessibilityIdentifier("draft.resume")
                        }
                        if let error = controller.error { Section { Text(error).foregroundStyle(.orange) } }
                        Button("Discard draft", role: .destructive) { controller.discard() }
                            .accessibilityIdentifier("draft.discard")
                    }
                    .navigationTitle("Recover your edits")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { controller.recoveryPresented = false; dismiss() }
                        }
                    }
                    .interactiveDismissDisabled()
                }
            }
            .overlay(alignment: .bottom) {
                if let error = controller.error, !controller.recoveryPresented {
                    VStack {
                        Text(error).font(.callout)
                        Button("Try again") { controller.error = nil; controller.capture(value) }
                    }
                    .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)).padding()
                }
            }
    }
}

extension View {
    func personalDraft<Value: Codable & Equatable>(
        _ value: Binding<Value>, key: String, records: [SyncedConfigurationRecord],
        ready: Bool, controller: PersonalDraftController, sourceKey: String? = nil,
        summary: @escaping (Value) -> String
    ) -> some View {
        modifier(PersonalDraftRecovery(value: value, key: key, sourceKey: sourceKey, records: records,
            ready: ready, controller: controller, summary: summary))
    }
}
