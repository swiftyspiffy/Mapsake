import SwiftUI
import OSLog

/// Deliberately reuses saved place identities. Historical trip dates belong to the new trip, so
/// adding a holiday cannot replace an existing place's visit history or imported photo dates.
struct AddTripView: View {
    @Environment(MarkController.self) private var marks
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var notes = ""
    @State private var start = Date.now
    @State private var end = Date.now
    @State private var query = ""
    @State private var selected = Set<UUID>()
    @State private var recents = RecentDestinationStore.shared
    @State private var recentPlaceID: String?
    @State private var error = false
    @State private var draftRecovery = PersonalDraftController()
    @State private var catalogQuery = ""
    @State private var catalogResults: [GazetteerPlace] = []
    @State private var adding = false

    private var draftValue: Binding<TripCreationDraft> {
        Binding(get: { TripCreationDraft(title: title, notes: notes, start: start, end: end, selected: selected) },
            set: { title = $0.title; notes = $0.notes; start = $0.start; end = $0.end; selected = $0.selected })
    }


    private var candidates: [PlaceMark] {
        marks.marks.filter {
            $0.status != .next && (query.isEmpty || $0.name.localizedStandardContains(query))
                && (recentPlaceID == nil || CanonicalPlaceResolver.place(for: $0)?.id == recentPlaceID)
        }.sorted {
            if $0.name == $1.name { return $0.id.uuidString < $1.id.uuidString }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Trip") {
                    TextField("Trip name", text: $title)
                    DatePicker("Start date", selection: $start, displayedComponents: .date)
                    DatePicker("End date", selection: $end, in: start..., displayedComponents: .date)
                    TextField("Notes", text: $notes, axis: .vertical)
                }
                if !recents.places.isEmpty {
                    Section("Recent destinations") {
                        ScrollView(.horizontal) {
                            HStack {
                                ForEach(recents.places.filter { place in
                                    marks.marks.contains { $0.status != .next && CanonicalPlaceResolver.place(for: $0)?.id == place.id }
                                }) { place in
                                    Button(place.localizedName) { recentPlaceID = place.id; query = "" }
                                        .buttonStyle(.bordered)
                                        .accessibilityAddTraits(recentPlaceID == place.id ? .isSelected : [])
                                }
                            }
                        }
                        if recentPlaceID != nil { Button("Show all places") { recentPlaceID = nil } }
                        Button("Clear history", role: .destructive) { recents.clear(); recentPlaceID = nil }
                        Text("Choose the saved visit below. Selecting a destination does not select every visit.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section {
                    TextField("Find a missing place", text: $catalogQuery).autocorrectionDisabled()
                    ForEach(catalogResults) { place in
                        Button {
                            do {
                                try marks.ensureMarkedAtomically(all: [place], .visited, completionDate: nil)
                                if let mark = marks.mark(for: place, status: .visited) { selected.insert(mark.id) }
                                catalogQuery = ""
                            } catch { self.error = true }
                        } label: {
                            Label {
                                VStack(alignment: .leading) {
                                    Text(place.localizedName)
                                    Text(place.localizedSubtitle).font(.caption).foregroundStyle(.secondary)
                                    Text("Add to map and select").font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: "plus.circle") }
                        }.accessibilityIdentifier("travelHistory.add.catalog.\(place.id)")
                    }
                } header: { Text("Add a missing place") } footer: {
                    Text("Adding a place saves it to Visited immediately. Canceling the trip keeps that place on your map. Trip dates are saved only with the trip.")
                }
                Section {
                    TextField("Search your places", text: $query)
                    ForEach(candidates) { mark in
                        Button {
                            if selected.contains(mark.id) { selected.remove(mark.id) }
                            else {
                                selected.insert(mark.id)
                                if let place = CanonicalPlaceResolver.place(for: mark) { recents.remember(place) }
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(mark.name).foregroundStyle(.primary)
                                    Text(mark.kind.title).font(.caption).foregroundStyle(.secondary)
                                    if let dates = PlacesDateRange.string(mark.startDate, mark.endDate) {
                                        Text(dates).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: selected.contains(mark.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("travelHistory.add.place.\(mark.id.uuidString)")
                        .accessibilityAddTraits(selected.contains(mark.id) ? .isSelected : [])
                    }
                } header: {
                    Text("Places")
                } footer: {
                    Text("Choose places already on your map. These dates apply only to the new trip; your existing places and other trips stay unchanged. Add a missing place above without leaving this editor.")
                }

            }
            .accessibilityIdentifier("travelHistory.add.form")
            .navigationTitle("Add trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(selected.isEmpty || !draftRecovery.canSave)
                        .accessibilityIdentifier("travelHistory.add.save")
                }
            }
            .editorDraft(draftValue, key: "editor.trip.new", controller: draftRecovery, save: save) {
                [$0.title.isEmpty ? String(localized: "Trip") : $0.title,
                    $0.start.formatted(date: .abbreviated, time: .omitted), $0.notes]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
            }
            .task(id: catalogQuery) {
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                let needle = catalogQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                catalogResults = needle.isEmpty ? [] : GazetteerService.shared.search(needle, limit: 20)
            }
            .onChange(of: start) { _, value in if end < value { end = value } }
            .alert("Could not save trip", isPresented: $error) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Your existing trips are unchanged. Your draft is still here; please try again.")
            }
        }
    }
    private func save() {
        guard draftRecovery.canSave, !selected.isEmpty else { return }
        do {
            let ids = marks.marks.filter { $0.status != .next && selected.contains($0.id) }
                .map(\.id).sorted { $0.uuidString < $1.uuidString }
            guard ids.count == selected.count else { error = true; return }
            try SavedTripStore.shared.create(stopIDs: ids, title: title, notes: notes,
                startDate: start, endDate: max(start, end))
            draftRecovery.complete()
            dismiss()
        } catch { Log.app.error("Trips: creation failed"); self.error = true }
    }

}

struct TripCreationDraft: Codable, Equatable {
    var title: String
    var notes: String
    var start: Date
    var end: Date
    var selected: Set<UUID>
}
