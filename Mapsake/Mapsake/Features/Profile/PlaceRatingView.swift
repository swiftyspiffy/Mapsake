import SwiftUI
import SwiftData
import OSLog

struct PlaceRatingView: View {
    let name: String
    let kind: PlaceKind
    let placeID: String
    var onSaved: (() -> Void)? = nil
    var onSkip: (() -> Void)? = nil
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(MarkController.self) private var marks
    @Environment(AppState.self) private var appState
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key.starts(with: "personal.") }) private var records: [SyncedConfigurationRecord]
    @State private var draft = PlaceRating()
    @State private var loaded = false
    @State private var preferences = RatingPreferences()
    @State private var canSave = false
    @State private var error: String?
    @State private var draftRecovery = PersonalDraftController()
    private var selectedPlaceMark: PlaceMark? {
        marks.marks.first { $0.kind == kind && CanonicalPlaceResolver.place(for: $0)?.rawID == placeID }
    }
    private var key: String { TravelPersonalization.ratingKey(kind: kind, id: placeID) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: kind.systemImage).font(.largeTitle).foregroundStyle(appState.accent)
                        Text(name).font(.title2.bold()).multilineTextAlignment(.center).accessibilityIdentifier("rating.placeName")
                        if let average = draft.normalizedScore(criteria: preferences.activeCriteria(for: kind)) {
                            Text((average * 100).formatted(.number.precision(.fractionLength(0))) + "%")
                                .font(.system(size: 44, weight: .bold, design: .rounded))
                        } else {
                            Text("How did it feel?").foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity).padding(.vertical, 12)
                }
                ForEach(preferences.sections(for: kind).filter(\.isEnabled)) { section in
                    Section {
                        ForEach(section.criteria.filter(\.isEnabled)) { criterion in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Label(criterion.title, systemImage: criterion.icon).font(.subheadline.weight(.medium))
                                    Spacer()
                                    if draft.score(for: criterion) != nil {
                                        Button("Clear") { draft.setScore(nil, for: criterion) }
                                            .font(.caption).buttonStyle(.borderless)
                                    }
                                }
                                // Wrap high star counts on small phones and at accessibility text sizes.
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 32), spacing: 4), count: min(dynamicTypeSize.isAccessibilitySize ? 3 : 5, criterion.scale)), spacing: 4) {
                                    ForEach(1...criterion.scale, id: \.self) { value in
                                        Button { draft.setScore(value, for: criterion) } label: {
                                            Image(systemName: value <= (draft.score(for: criterion) ?? 0) ? "star.fill" : "star")
                                                .font(.title2).foregroundStyle(appState.accent)
                                                .frame(maxWidth: .infinity, minHeight: 44)
                                        }
                                        .buttonStyle(.borderless)
                                        .accessibilityLabel(Text(criterion.title) + Text(", \(value) of \(criterion.scale)"))
                                        .accessibilityAddTraits(value == draft.score(for: criterion) ? .isSelected : [])
                                    }
                                }
                            }.padding(.vertical, 6)
                        }
                    } header: { Text(section.title) }
                }
                Section {
                    NavigationLink("Rating criteria") { RatingCriteriaSettingsView() }.accessibilityIdentifier("rating.criteria")
                } footer: {
                    Text("Rate only what you experienced. Unrated categories are left out of the average. Ratings stay private and sync through your iCloud.")
                }
                Section("Personal note") {
                    TextField("What would you remember?", text: $draft.note, axis: .vertical).lineLimit(3...8)
                }
            }
            .navigationTitle("Rate this place")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(onSaved == nil ? String(localized: "Save") : String(localized: "Save and Next")) { save() }
                        .disabled(!canSave || !draftRecovery.canSave).accessibilityIdentifier("rating.save")
                }
                if let onSkip {
                    ToolbarItem(placement: .bottomBar) {
                        Button("Skip") {
                            draftRecovery.capture(draft)
                            guard draftRecovery.error == nil else { return }
                            onSkip(); dismiss()
                        }.disabled(!draftRecovery.canSave).accessibilityIdentifier("rating.skip")
                    }
                }
            }
            .onAppear {
                guard !loaded else { return }
                if let mark = selectedPlaceMark {
                    RecentDestinationStore.shared.remember(GazetteerPlace(from: mark))
                }
                let winners = TravelPersonalization.winners(records)
                if let record = winners[key], !record.isTombstone {
                    guard let saved = TravelPersonalization.decode(PlaceRating.self, record: record) else {
                        error = String(localized: "Saved ratings could not be read. Your data has not been changed.")
                        Log.data.error("Saved private rating could not be decoded")
                        loaded = true
                        return
                    }
                    draft = saved
                }
                if let record = winners[RatingPreferences.key], !record.isTombstone {
                    guard let saved = TravelPersonalization.decode(RatingPreferences.self, record: record) else {
                        error = String(localized: "Rating settings could not be read. Your data has not been changed.")
                        Log.data.error("Private rating settings could not be decoded")
                        loaded = true
                        return
                    }
                    preferences = saved
                }
                canSave = true
                loaded = true
            }
            .onChange(of: records.map { "\($0.key)|\($0.updatedAt.timeIntervalSinceReferenceDate)|\($0.isTombstone)" }.sorted()) { _, _ in
                let record = TravelPersonalization.winners(records)[RatingPreferences.key]
                if let saved = TravelPersonalization.decode(RatingPreferences.self, record: record) { preferences = saved }
            }
            .alert("Couldn't save changes", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
            .personalDraft($draft, key: key, records: records, ready: canSave, controller: draftRecovery) { rating in
                let scores = preferences.activeCriteria(for: kind).compactMap { criterion -> String? in
                    guard let value = rating.score(for: criterion) else { return nil }
                    return String(localized: "\(criterion.title): \(value) of \(criterion.scale)")
                }
                return (scores + [rating.note]).joined(separator: "\n")
            }
        }
        .recentChangesPresentation()
    }

    private func save() {
        do {
            draft.note = String(draft.note.prefix(4_096))
            draft.placeName = name
            try TravelPersonalization.save(draft, key: key, container: context.container, expected: draftRecovery.revision)
            draftRecovery.complete()
            onSaved?()
            dismiss()
        } catch { self.error = error.localizedDescription; Log.data.error("Place rating save failed: \(error.localizedDescription)") }
    }
}
