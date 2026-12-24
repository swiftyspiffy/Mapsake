import SwiftUI
import UIKit
import SwiftData

struct RecentChangeUndoBanner: View {
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context
    @State private var history = TravelChangeHistoryStore.shared
    @State private var sync = DataSyncStatus.shared
    @State private var visibleID: UUID?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var undone = 0
    @State private var error: String?
    @State private var showHistory = false
    @State private var showSync = false

    var body: some View {
        // A persistent layout host is needed so the task runs before any banner exists.
        VStack(spacing: 0) {
            if let entry = history.recentEntry, entry.id == visibleID {
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    VStack(alignment: .leading, spacing: 3) {
                        Button { showHistory = true } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.title).font(.callout.bold())
                                Text(sync.modelStoreMode == .memory
                                     ? String(localized: "Saved for this session")
                                     : String(localized: "Saved on this device")).font(.caption)
                            }.frame(minHeight: 44, alignment: .leading)
                        }.buttonStyle(.plain).accessibilityHint("Open Change History")
                        Button { showSync = true } label: {
                            Label(sync.title, systemImage: sync.symbol).font(.caption)
                                .frame(minHeight: 44, alignment: .leading)
                        }.buttonStyle(.plain).foregroundStyle(.secondary)
                    }.foregroundStyle(.primary)
                    if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 4) }
                    Button {
                        do {
                            try history.undo(entry, marks: marks.marks, profile: marks.profile, context: context)
                            marks.reload()
                            visibleID = nil
                            undone += 1
                        } catch { self.error = error.localizedDescription }
                    } label: {
                        Text("Undo").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }.accessibilityIdentifier("changes.undo")
                    Button { history.dismissRecent(entry.id) } label: { Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel("Dismiss")
                }
                .padding().frame(maxWidth: 560)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                .padding(.horizontal)
                .accessibilityElement(children: .contain)
            }
        }
        .task(id: history.recentEntry?.id) {
            let entry = history.recentEntry
            let remaining = max(0, 12 - max(0, Date.now.timeIntervalSince(entry?.date ?? .distantPast)))
            let persistent = UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
            visibleID = remaining > 0 || persistent ? entry?.id : nil
            guard visibleID != nil, !persistent else { return }
            do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            if !UIAccessibility.isVoiceOverRunning && !UIAccessibility.isSwitchControlRunning { visibleID = nil }
        }
        .mapsakeSensoryFeedback(.success, trigger: undone)
        .sheet(isPresented: $showHistory) { NavigationStack { ChangeHistoryView().environment(marks) } }
        .sheet(isPresented: $showSync) { NavigationStack { ICloudSyncStatusView() } }
        .alert("Change could not be undone", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }
}


extension View {
    /// A presented navigation flow needs its own host above its sheet.
    func recentChangesPresentation() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { RecentChangeUndoBanner() }
    }
}
