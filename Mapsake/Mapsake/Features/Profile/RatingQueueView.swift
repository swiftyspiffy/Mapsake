import SwiftUI
import SwiftData
import OSLog

struct RatingQueueView: View {
    @Environment(MarkController.self) private var marks
    @Environment(AppState.self) private var appState
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key.starts(with: "personal.") }) private var records: [SyncedConfigurationRecord]
    @State private var kinds: Set<PlaceKind> = [.city, .airport]
    @State private var items: [RatingQueueItem] = []
    @State private var reviewed = Set<String>()
    @State private var current: RatingQueueItem?
    @State private var advance = false
    private let availableKinds: [PlaceKind] = [.country, .region, .city, .airport, .custom]
    private var remaining: [RatingQueueItem] { items.filter { !reviewed.contains($0.id) } }

    var body: some View {
        List {
            Section {
                Menu {
                    ForEach(availableKinds) { kind in
                        Toggle(kind.pluralTitle, isOn: Binding(get: { kinds.contains(kind) }, set: {
                            if $0 { kinds.insert(kind) } else { kinds.remove(kind) }
                        }))
                    }
                } label: { Label("Place types", systemImage: "line.3.horizontal.decrease") }
                Text(kinds.sorted { $0.rawValue < $1.rawValue }.map(\.pluralTitle).joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                Text("Remaining: \(remaining.count). Reviewed this session: \(reviewed.count).").font(.subheadline)
                Button { showNext() } label: { Label("Start rating", systemImage: "star") }
                    .disabled(remaining.isEmpty).accessibilityIdentifier("ratings.queue.start")
            } footer: { Text("Rate only places you experienced. Skip keeps unfinished edits on this device for later. No rating is saved until you choose Save and Next.") }
            RecentDestinationsSection(accepts: { place in
                items.contains { $0.kind == place.kind && $0.placeID == place.rawID }
            }) { place in
                PlaceRatingView(name: place.localizedName, kind: place.kind, placeID: place.rawID)
            }
            if remaining.isEmpty {
                Section { ContentUnavailableView("No unrated places here", systemImage: "checkmark.circle", description: Text("Choose other place types or enable rating criteria to continue.")) }
            } else {
                Section("Unrated places") {
                    ForEach(remaining) { item in
                        Button { current = item } label: {
                            Label(item.name, systemImage: item.kind.systemImage).foregroundStyle(.primary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Rate your places")
        .task(id: "\(marks.revision)|\(kinds.map(\.rawValue).sorted())|\(records.map { "\($0.key)|\($0.updatedAt.timeIntervalSinceReferenceDate)|\($0.isTombstone)" }.sorted())") {
            items = RatingQueueProjection.items(marks: marks.marks, records: records, kinds: kinds)
        }
        .onChange(of: kinds) { _, _ in reviewed.removeAll() }
        .sheet(item: $current, onDismiss: {
            if advance { advance = false; showNext() }
        }) { item in
            PlaceRatingView(name: item.name, kind: item.kind, placeID: item.placeID,
                onSaved: { reviewed.insert(item.id); advance = true },
                onSkip: { reviewed.insert(item.id); advance = true })
                .environment(appState).environment(marks)
        }
    }

    private func showNext() {
        current = remaining.first
        Log.ui.info("On-demand rating queue advanced, remaining=\(remaining.count, privacy: .public)")
    }
}
