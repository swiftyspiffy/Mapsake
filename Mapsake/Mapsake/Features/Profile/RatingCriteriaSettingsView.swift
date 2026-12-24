import SwiftUI
import SwiftData
import OSLog

struct RatingCriteriaSettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key.starts(with: "personal.") }) private var records: [SyncedConfigurationRecord]
    @State private var draft = RatingPreferences()
    @State private var airports = false
    @State private var loaded = false
    @State private var canSave = false
    @State private var error: String?
    @State private var editing: RatingCriterionEdit?
    @State private var sectionName = ""
    @State private var renameSectionID: String?
    @State private var addingSection = false
    @State private var draftRecovery = PersonalDraftController()
    @State private var impact = RatingSettingsImpact()

    private var sections: [RatingSection] {
        get { airports ? draft.airports : draft.places }
        nonmutating set { if airports { draft.airports = newValue } else { draft.places = newValue } }
    }

    var body: some View {
        List {
            Section {
                Picker("Place type", selection: $airports) {
                    Text("Places").tag(false)
                    Text("Airports").tag(true)
                }.pickerStyle(.segmented)
            } footer: {
                Text("Arrange sections and criteria to match your travels. Earlier scores are kept when you change a name or star scale, and return when you restore the original settings.")
            }
            Section {
                LabeledContent("Current average", value: impact.beforeScore.map { ($0 * 100).formatted(.number.precision(.fractionLength(0))) + "%" } ?? String(localized: "Unrated"))
                LabeledContent("After saving", value: impact.afterScore.map { ($0 * 100).formatted(.number.precision(.fractionLength(0))) + "%" } ?? String(localized: "Unrated"))
                Text("Rated places: \(impact.beforeCount) now, \(impact.afterCount) after saving.").font(.caption)
                Text("Place ratings affected: \(impact.affectedCount).").font(.caption)
                Text("Scores kept for recovery: \(impact.unavailableScoreCount). Earlier scores restored: \(impact.recoveredScoreCount).").font(.caption)
                if impact.unreadableCount > 0 { Text("Some saved ratings could not be read and are excluded from this preview.").font(.caption).foregroundStyle(.orange) }
            } header: { Text("Effect on saved ratings") }
              footer: { Text("Earlier scores are kept. Changing names or star scales never converts or deletes them.") }
            .accessibilityIdentifier("rating.criteria.impact")
            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                if section.isEnabled {
                    Section {
                        ForEach(section.criteria.filter(\.isEnabled)) { criterion in
                            Button {
                                editing = RatingCriterionEdit(criterion: criterion, sectionID: section.id)
                            } label: {
                                HStack {
                                    Label(criterion.title, systemImage: criterion.icon).foregroundStyle(.primary)
                                    Spacer()
                                    Text("\(criterion.scale) stars").foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                }
                            }.accessibilityIdentifier("rating.criterion.\(criterion.id)")
                        }
                        .onMove { offsets, destination in
                            updateSection(section.id) { section in
                                var active = section.criteria.filter(\.isEnabled)
                                active.move(fromOffsets: offsets, toOffset: destination)
                                section.criteria = active + section.criteria.filter { !$0.isEnabled }
                            }
                        }
                        Menu {
                            Button("New criterion") {
                                editing = RatingCriterionEdit(criterion: RatingCriterion(id: UUID().uuidString, name: ""), sectionID: section.id)
                            }.disabled(sections.flatMap(\.criteria).count >= 64)
                            ForEach(section.criteria.filter { !$0.isEnabled }) { criterion in
                                Button(criterion.title) { updateCriterion(criterion.id, sectionID: section.id) { $0.isEnabled = true } }
                            }
                        } label: { Label("Add or restore criterion", systemImage: "plus.circle") }
                        .disabled(sections.flatMap(\.criteria).count >= 64 && section.criteria.allSatisfy(\.isEnabled))
                    } header: {
                        HStack {
                            Text(section.title)
                            Spacer()
                            Menu {
                                Button("Rename section") { addingSection = false; sectionName = section.name ?? ""; renameSectionID = section.id }
                                Button("Move up", systemImage: "arrow.up") { moveSection(index, by: -1) }.disabled(index == sections.firstIndex(where: \.isEnabled))
                                Button("Move down", systemImage: "arrow.down") { moveSection(index, by: 1) }.disabled(index == sections.lastIndex(where: \.isEnabled))
                                Button("Remove section", role: .destructive) { updateSection(section.id) { $0.isEnabled = false } }
                            } label: { Image(systemName: "ellipsis.circle").padding(.horizontal, 4) }
                            .accessibilityLabel("Section actions")
                        }
                    }
                }
            }
            Section {
                Button { addingSection = true; sectionName = ""; renameSectionID = UUID().uuidString } label: { Label("Add section", systemImage: "plus") }
                    .disabled(sections.count >= 16)
                ForEach(sections.filter { !$0.isEnabled }) { section in
                    Button { updateSection(section.id) { $0.isEnabled = true } } label: {
                        Label(section.title, systemImage: "arrow.uturn.backward")
                    }
                }
                Button("Restore original criteria") { restoreOriginal() }
            } footer: { Text("Removing a section or criterion hides it. Saved ratings are never deleted by these controls.") }
        }
        .navigationTitle("Rating criteria")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { EditButton() }
            ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(!canSave || !draftRecovery.canSave).accessibilityIdentifier("rating.criteria.save") }
        }
        .onAppear { load() }
        .task(id: RatingImpactRequest(preferences: draft, records: records.map { "\($0.key)|\($0.updatedAt.timeIntervalSinceReferenceDate)|\($0.isTombstone)" }.sorted(), ready: canSave)) {
            guard canSave else { return }
            impact = RatingSettingsImpact.build(records: records, proposed: draft)
        }
        .sheet(item: $editing) { edit in
            RatingCriterionEditor(criterion: edit.criterion, sections: sections.filter(\.isEnabled), sectionID: edit.sectionID,
                draftKey: "personal.criterionDraft.\(airports).\(sections.flatMap(\.criteria).contains(where: { $0.id == edit.id }) ? edit.id : "new." + edit.sectionID)") { edited, destination in
                guard draft.updateCriterion(edited, sourceID: edit.sectionID, destinationID: destination, forAirports: airports) else {
                    Log.data.error("Rating criterion edit refused: a section is unavailable")
                    return false
                }
                draftRecovery.capture(draft)
                guard draftRecovery.error == nil else { return false }
                editing = nil
                return true
            }
        }
        .alert("Section name", isPresented: Binding(get: { renameSectionID != nil }, set: { if !$0 { renameSectionID = nil } })) {
            TextField("Section name", text: $sectionName)
            Button("Save") {
                if let id = renameSectionID {
                    if addingSection { sections.append(RatingSection(id: id, name: String(sectionName.prefix(80)))) }
                    else { updateSection(id) { $0.name = String(sectionName.prefix(80)) } }
                }
                renameSectionID = nil
            }
            Button("Cancel", role: .cancel) { renameSectionID = nil }
        }
        .alert("Couldn't save changes", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
        .personalDraft($draft, key: RatingPreferences.key, records: records, ready: canSave, controller: draftRecovery) { settings in
            (settings.places + settings.airports).filter(\.isEnabled).map { section in
                section.title + "\n" + section.criteria.filter(\.isEnabled).map {
                    String(localized: "\($0.title), \($0.scale) stars")
                }.joined(separator: "\n")
            }.joined(separator: "\n\n")
        }
    }

    private func updateSection(_ id: String, _ update: (inout RatingSection) -> Void) {
        var value = sections
        guard let index = value.firstIndex(where: { $0.id == id }) else { return }
        update(&value[index]); sections = value
    }
    private func updateCriterion(_ id: String, sectionID: String, _ update: (inout RatingCriterion) -> Void) {
        updateSection(sectionID) { section in
            guard let index = section.criteria.firstIndex(where: { $0.id == id }) else { return }
            update(&section.criteria[index])
        }
    }
    private func moveSection(_ index: Int, by offset: Int) {
        var value = sections
        let visible = value.indices.filter { value[$0].isEnabled }
        guard let position = visible.firstIndex(of: index), visible.indices.contains(position + offset) else { return }
        value.swapAt(index, visible[position + offset]); sections = value
    }
    private func restoreOriginal() {
        let original = RatingPreferences().sections(for: airports ? .airport : .city)[0]
        let ids = Set(original.criteria.map(\.id))
        var saved = sections
        for index in saved.indices { saved[index].criteria.removeAll { ids.contains($0.id) } }
        if let index = saved.firstIndex(where: { $0.id == original.id }) {
            saved[index].isEnabled = true; saved[index].name = nil
            saved[index].criteria = original.criteria + saved[index].criteria
        } else { saved.insert(original, at: 0) }
        sections = saved
    }
    private func load() {
        guard !loaded else { return }; loaded = true
        let record = TravelPersonalization.winners(records)[RatingPreferences.key]
        if let record, !record.isTombstone {
            guard let saved = TravelPersonalization.decode(RatingPreferences.self, record: record) else {
                error = String(localized: "Rating settings could not be read. Your data has not been changed.")
                Log.data.error("Private rating settings could not be decoded")
                return
            }
            draft = saved
        }
        canSave = true
    }
    private func save() {
        do {
            try TravelPersonalization.save(draft, key: RatingPreferences.key, container: context.container, expected: draftRecovery.revision)
            draftRecovery.complete()
            Log.ui.info("Rating criteria settings saved")
            dismiss()
        } catch { self.error = error.localizedDescription; Log.data.error("Rating criteria save failed: \(error.localizedDescription)") }
    }
}

private struct RatingImpactRequest: Equatable {
    var preferences: RatingPreferences
    var records: [String]
    var ready: Bool
}

/// Keep the criterion and its source together in the sheet item. Separate @State properties can
/// present the sheet before its section value has reached the new view, leaving Picker unselected.
private struct RatingCriterionEdit: Codable, Equatable, Identifiable {
    var criterion: RatingCriterion
    var sectionID: String
    var id: String { criterion.id }
}

private struct RatingCriterionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var criterion: RatingCriterion
    let sections: [RatingSection]
    @State var sectionID: String
    let draftKey: String
    let save: (RatingCriterion, String) -> Bool
    @State private var draftRecovery = PersonalDraftController()
    @State private var error: String?
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key.starts(with: "personal.") }) private var records: [SyncedConfigurationRecord]
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Criterion name", text: Binding(get: { criterion.name ?? criterion.title }, set: { value in
                        let title = PlaceRatingCriterion(rawValue: criterion.id).map { String(localized: String.LocalizationValue($0.englishTitle)) }
                        criterion.name = value == title ? nil : String(value.prefix(80))
                    }))
                    Stepper("\(criterion.scale) stars", value: $criterion.maxStars, in: 1...10).accessibilityIdentifier("rating.criterion.stars")
                    Picker("Section", selection: $sectionID) { ForEach(sections) { Text($0.title).tag($0.id) } }
                } footer: { Text("Each name and star scale keeps its own scores. Changing back recovers the earlier values.") }
                Section {
                    if PlaceRatingCriterion(rawValue: criterion.id) != nil {
                        Button("Restore original criterion") { criterion.name = nil; criterion.maxStars = 5; criterion.isEnabled = true }
                    }
                    Button("Remove criterion", role: .destructive) { criterion.isEnabled = false; apply() }.disabled(!draftRecovery.canSave)
                }
            }
            .navigationTitle("Edit criterion")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { apply() }.disabled(criterion.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draftRecovery.canSave) }
            }
            .personalDraft(Binding(get: { RatingCriterionEdit(criterion: criterion, sectionID: sectionID) },
                set: { criterion = $0.criterion; sectionID = $0.sectionID }),
                key: draftKey, records: records, ready: true, controller: draftRecovery, sourceKey: RatingPreferences.key) { value in
                String(localized: "\(value.criterion.title), \(value.criterion.scale) stars") + "\n" +
                    (sections.first { $0.id == value.sectionID }?.title ?? "")
            }
            .alert("Couldn't save changes", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
        }
    }
    private func apply() {
        guard save(criterion, sectionID) else { error = PersonalizationError.changedSinceEditing.localizedDescription; return }
        draftRecovery.complete()
    }
}
