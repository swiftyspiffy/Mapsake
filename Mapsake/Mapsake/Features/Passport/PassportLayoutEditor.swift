import SwiftUI
import SwiftData
import OSLog

struct PassportLayoutEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key == "personal.passportLayout" }) private var records: [SyncedConfigurationRecord]
    @State private var draft = PassportLayout()
    @State private var recovery = PersonalDraftController()
    @State private var loaded = false
    @State private var ready = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(draft.arranged) { section in
                        HStack(spacing: 12) {
                            Toggle(section.title, isOn: Binding(get: { !draft.hidden.contains(section.rawValue) }, set: {
                                if $0 { draft.hidden.remove(section.rawValue) } else { draft.hidden.insert(section.rawValue) }
                            }))
                            Menu {
                                Button(draft.pinned.contains(section.rawValue) ? String(localized: "Unpin section") : String(localized: "Pin section"), systemImage: "pin") {
                                    if draft.pinned.contains(section.rawValue) { draft.pinned.remove(section.rawValue) }
                                    else { draft.pinned.insert(section.rawValue) }
                                }
                                Button("Move up", systemImage: "arrow.up") { move(section, offset: -1) }.disabled(!canMove(section, offset: -1))
                                Button("Move down", systemImage: "arrow.down") { move(section, offset: 1) }.disabled(!canMove(section, offset: 1))
                            } label: {
                                Image(systemName: draft.pinned.contains(section.rawValue) ? "pin.fill" : "ellipsis.circle")
                                    .frame(minWidth: 44, minHeight: 44)
                            }.accessibilityLabel(Text("Section actions") + Text(": ") + Text(section.title))
                        }.accessibilityIdentifier("passport.layout.\(section.rawValue)")
                    }
                    .onMove { offsets, destination in
                        var sections = draft.arranged
                        sections.move(fromOffsets: offsets, toOffset: destination)
                        draft.reorder(sections)
                    }
                } footer: {
                    Text("Pinned sections stay at the top. Empty sections keep their place until they have something to show. This layout follows you across devices through iCloud.")
                }
                Section { Button("Restore defaults") { draft.restoreDefaults() } }
            }
            .navigationTitle("Edit Passport layout")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { EditButton() }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            try TravelPersonalization.save(draft, key: PassportLayout.key, container: context.container, expected: recovery.revision)
                            recovery.complete(); dismiss()
                        } catch {
                            self.error = error.localizedDescription
                            Log.data.error("Passport layout save failed: \(error.localizedDescription, privacy: .public)")
                        }
                    }.disabled(!ready || !recovery.canSave).accessibilityIdentifier("passport.layout.save")
                }
            }
            .onAppear {
                guard !loaded else { return }; loaded = true
                if let record = TravelPersonalization.winners(records)[PassportLayout.key], !record.isTombstone {
                    guard let saved = TravelPersonalization.decode(PassportLayout.self, record: record), saved.version == 1 else {
                        error = String(localized: "This Passport layout could not be read by this version. Your saved layout has not been changed.")
                        return
                    }
                    draft = saved
                }
                ready = true
            }
            .personalDraft($draft, key: PassportLayout.key, records: records, ready: ready, controller: recovery) { value in
                value.arranged.map { section in
                    [section.title,
                     value.hidden.contains(section.rawValue) ? String(localized: "Hidden") : String(localized: "Visible"),
                     value.pinned.contains(section.rawValue) ? String(localized: "Pinned") : ""].filter { !$0.isEmpty }.joined(separator: " · ")
                }.joined(separator: "\n")
            }
            .alert("Couldn't save changes", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
        }
    }

    private func canMove(_ section: PassportSectionID, offset: Int) -> Bool {
        let sections = draft.arranged
        guard let index = sections.firstIndex(of: section), sections.indices.contains(index + offset) else { return false }
        return draft.pinned.contains(section.rawValue) == draft.pinned.contains(sections[index + offset].rawValue)
    }
    private func move(_ section: PassportSectionID, offset: Int) {
        var sections = draft.arranged
        guard canMove(section, offset: offset), let index = sections.firstIndex(of: section) else { return }
        sections.swapAt(index, index + offset); draft.reorder(sections)
    }
}
