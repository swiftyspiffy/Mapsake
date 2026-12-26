#if os(iOS) && !APPCLIP
import SwiftUI
import SwiftData

/// Lists reference the same saved destinations. No copies of visits, notes, or dates.
struct DestinationList: Codable, Identifiable {
    var id = UUID()
    var name = ""
    var members = Set<String>()
    var key: String { "personal.destinationList." + id.uuidString }

    static func identity(_ mark: PlaceMark) -> String {
        CanonicalPlaceResolver.locationIdentity(mark)
    }

    static func available(_ marks: [PlaceMark]) -> [PlaceMark] {
        var seen = Set<String>()
        return marks.filter { $0.status == .next && $0.kind != .continent && seen.insert(identity($0)).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func entries(_ marks: [PlaceMark]) -> [PlaceMark] {
        var remaining = members
        // An explicit return plan takes precedence over a past visit.
        let pending = Self.available(marks).filter { remaining.remove(Self.identity($0)) != nil }
        let completed = marks.filter { $0.status != .next && remaining.remove(Self.identity($0)) != nil }
        return pending + completed.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    struct Group: Identifiable {
        let id: String
        let places: [PlaceMark]
        var name: String { GazetteerService.shared.countryName(forISO2: id) ?? String(localized: "Other") }
    }

    /// Count a country-only wish, but don't count its parent rows again for a city or sight.
    static func groups(_ marks: [PlaceMark]) -> [Group] {
        let countries = Dictionary(grouping: available(marks)) { CanonicalPlaceResolver.effectiveCountryISO2($0) ?? "" }
        return countries.map { iso, rows in
            let leaves = rows.filter { $0.kind != .country && $0.kind != .region }
            let regions = Set(leaves.compactMap(\.regionCode))
            let standalone = rows.filter { $0.kind == .region && !regions.contains($0.gazetteerID ?? $0.regionCode ?? "") }
            let places = leaves + standalone
            return Group(id: iso, places: places.isEmpty ? rows : places)
        }.sorted { $0.places.count == $1.places.count
            ? $0.name.localizedStandardCompare($1.name) == .orderedAscending
            : $0.places.count > $1.places.count }
    }

    static func draft(_ title: String, from entries: [PlaceMark]) -> TripPlan {
        var plan = TripPlan()
        plan.title = title
        plan.showsInNext = true
        plan.days[0].stops = available(entries).map { mark in
            TripPlanStop(title: mark.name, place: CanonicalPlaceResolver.place(for: mark),
                         latitude: mark.latitude, longitude: mark.longitude)
        }
        return plan
    }

    func save(marks: MarkController, additions: [GazetteerPlace], revision: PersonalizationRevision) throws {
        var list = self
        for place in additions {
            let mark = PlaceMark(status: .next, kind: place.kind, gazetteerID: place.rawID, name: place.name)
            list.members.insert(Self.identity(mark))
        }
        let payload = try JSONEncoder().encode(list)
        guard payload.count <= TripPlanStore.maximumBytes else { throw TripPlanStore.Failure.invalid }
        try marks.ensureMarkedAtomically(all: additions, .next, listUpdate: (key, payload, revision))
    }

    func delete(container: ModelContainer, revision: PersonalizationRevision) throws {
        try TravelPersonalization.write(nil, key: key, container: container, expected: revision,
                                        historyTitle: String(localized: "Delete list"))
    }
}

struct DestinationLists: View {
    @Environment(MarkController.self) private var marks
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key.starts(with: "personal.destinationList.") })
    private var records: [SyncedConfigurationRecord]
    @State private var creating = false
    @State private var draft: TripPlan?
    @State private var search = ""

    var body: some View {
        let winners = TravelPersonalization.winners(records)
        let lists = winners.values.compactMap { record -> DestinationList? in
            guard let list = TravelPersonalization.decode(DestinationList.self, record: record),
                  list.key == record.key else { return nil }
            return list
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let groups = DestinationList.groups(marks.marks(status: .next))
        List {
            Section("Destination lists") {
                Button { creating = true } label: { Label("New list", systemImage: "plus.circle.fill") }
                ForEach(lists) { list in
                    let entries = list.entries(marks.marks)
                    if search.isEmpty || list.name.localizedStandardContains(search) ||
                        entries.contains(where: { $0.name.localizedStandardContains(search) }) {
                        NavigationLink {
                            DestinationListDetail(list: list, revision: PersonalizationRevision(winners[list.key]))
                        } label: {
                            HStack {
                                Label(list.name, systemImage: "list.bullet").font(.headline)
                                Spacer()
                                let count = entries.filter { $0.status != .next }.count
                                Text(verbatim: "\(count) / \(entries.count)").monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            Section {
                ForEach(groups) { group in
                    if search.isEmpty || group.name.localizedStandardContains(search) ||
                        group.places.contains(where: { $0.name.localizedStandardContains(search) }) {
                        DisclosureGroup {
                            ForEach(group.places) { mark in
                                Label(mark.name, systemImage: mark.kind.systemImage)
                            }
                            Button { draft = DestinationList.draft(group.name, from: group.places) } label: {
                                Label("Plan a trip", systemImage: "calendar.badge.plus")
                            }
                        } label: {
                            HStack {
                                Text(verbatim: countryFlag(group.id))
                                Text(group.name)
                                Spacer()
                                Text(group.places.count, format: .number).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("Most saved")
            } footer: {
                Text("Each place in Next counts once. Its country and region don’t add extra stops.")
            }
        }
        .frame(maxWidth: 760).frame(maxWidth: .infinity)
        .navigationTitle("Destination lists")
        .searchable(text: $search, prompt: "Search places")
        .sheet(isPresented: $creating) {
            DestinationListEditor(list: DestinationList(), revision: PersonalizationRevision(nil))
        }
        .sheet(item: $draft) { TripPlanEditor(plan: $0, revision: PersonalizationRevision(nil)) }
    }
}

private struct DestinationListDetail: View {
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let list: DestinationList
    let revision: PersonalizationRevision
    @State private var editing = false
    @State private var deleting = false
    @State private var draft: TripPlan?
    @State private var error: String?

    var body: some View {
        let entries = list.entries(marks.marks)
        let pending = entries.filter { $0.status == .next }
        List {
            Section {
                ProgressView(value: Double(entries.count - pending.count), total: Double(max(1, entries.count))) {
                    LabeledContent("Completed", value: "\(entries.count - pending.count) / \(entries.count)")
                }
                Button { draft = DestinationList.draft(list.name, from: pending) } label: {
                    Label("Plan a trip", systemImage: "calendar.badge.plus")
                }.disabled(pending.isEmpty)
            }
            ForEach([TravelStatus.next, .visited, .lived]) { status in
                let items = entries.filter { $0.status == status }
                if !items.isEmpty {
                    Section {
                        ForEach(items) { mark in
                            HStack {
                                Label(mark.name, systemImage: mark.kind.systemImage)
                                Spacer()
                                if let iso = mark.countryISO2 { Text(countryFlag(iso)) }
                            }
                        }
                    } header: { Text(status.localizedTitle) }
                }
            }
            Button("Delete list", role: .destructive) { deleting = true }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle(list.name)
        .toolbar { Button("Edit") { editing = true } }
        .sheet(isPresented: $editing) {
            DestinationListEditor(list: list, revision: revision)
        }
        .sheet(item: $draft) { TripPlanEditor(plan: $0, revision: PersonalizationRevision(nil)) }
        .confirmationDialog("Delete list", isPresented: $deleting) {
            Button("Delete", role: .destructive) {
                do {
                    try list.delete(container: context.container, revision: revision)
                    dismiss()
                } catch { self.error = error.localizedDescription }
            }
        } message: { Text("Your saved places will stay in Next.") }
    }
}

private struct DestinationListEditor: View {
    @Environment(MarkController.self) private var marks
    @Environment(\.dismiss) private var dismiss
    @State var list: DestinationList
    let revision: PersonalizationRevision
    @State private var search = ""
    @State private var results = [GazetteerPlace]()
    @State private var additions = [GazetteerPlace]()
    @State private var completed: [PlaceMark] = []
    @State private var error: String?

    var body: some View {
        let available = DestinationList.available(marks.marks)
        let all = available + completed
        let known = Set(all.map { GazetteerPlace(from: $0).id })
        let name = list.name.trimmingCharacters(in: .whitespacesAndNewlines)
        NavigationStack {
            List {
                Section {
                    TextField("Name", text: $list.name)
                    LabeledContent("Selected", value: (list.members.count + additions.count).formatted())
                    if let error { Text(error).foregroundStyle(.red) }
                }
                if !additions.isEmpty {
                    Section("Add destinations to Next") {
                        ForEach(additions) { place in
                            Button { additions.removeAll { $0.id == place.id } } label: {
                                Label(place.localizedName, systemImage: "checkmark.circle.fill")
                            }
                        }
                    }
                }
                Section("Saved places") {
                    ForEach(all.filter { search.isEmpty || $0.name.localizedStandardContains(search) }) { mark in
                        let id = DestinationList.identity(mark)
                        Button {
                            if !list.members.insert(id).inserted { list.members.remove(id) }
                        } label: {
                            HStack {
                                Image(systemName: list.members.contains(id) ? "checkmark.circle.fill" : "circle")
                                Text(mark.name).foregroundStyle(.primary)
                                Spacer()
                                Text(mark.kind.title).font(.caption).foregroundStyle(.secondary)
                                if let iso = mark.countryISO2 { Text(countryFlag(iso)) }
                            }
                        }.accessibilityAddTraits(list.members.contains(id) ? .isSelected : [])
                    }
                }
                if !results.isEmpty {
                    Section("Add destinations to Next") {
                        ForEach(results.filter { place in
                            !known.contains(place.id) && !additions.contains(where: { $0.id == place.id })
                        }) { place in
                            Button {
                                additions.append(place)
                            } label: {
                                Label(place.localizedName + " · " + place.localizedSubtitle, systemImage: "plus.circle")
                            }
                        }
                    }
                }
            }
            .navigationTitle(revision.id == nil ? "New list" : "Edit list")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search places")
            .onAppear { completed = list.entries(marks.marks).filter { $0.status != .next } }
            .task(id: search) {
                results = []
                guard search.count >= 2 else { return }
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                let query = search
                let hits = await Task.detached { GazetteerService.shared.search(query, limit: 20) }.value
                if !Task.isCancelled { results = hits.filter { $0.kind != .continent } }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            list.name = name
                            try list.save(marks: marks, additions: additions, revision: revision)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }.disabled(name.isEmpty || name.count > 200)
                }
            }
        }
    }
}
#endif
