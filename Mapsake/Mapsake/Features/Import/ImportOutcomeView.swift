import SwiftUI

struct ImportOutcomeView: View {
    let outcome: ImportOutcome
    @Environment(MarkController.self) private var marks
    private func count(_ value: Int?) -> String { value?.formatted() ?? String(localized: "Not reported for this source") }

    var body: some View {
        List {
            Section {
                Text(outcome.source).font(.headline)
                Text(outcome.date, format: .dateTime).font(.caption).foregroundStyle(.secondary)
                LabeledContent("Places added", value: outcome.added.formatted())
                LabeledContent("Places updated", value: outcome.updated.formatted())
                LabeledContent("Places unchanged", value: count(outcome.unchanged))
                if outcome.completedPlans > 0 { LabeledContent("Completed plans", value: outcome.completedPlans.formatted()) }
            }
            Section {
                LabeledContent("Source items skipped", value: count(outcome.skippedSourceItems))
                LabeledContent("Locations needing attention", value: count(outcome.needsAttention))
            } footer: { Text("Source items and saved places are counted separately. One photo, flight, or row can describe several places. Unreported counts are never estimated.") }
            links(outcome.addedIDs, total: outcome.added, title: "Added places")
            links(outcome.updatedIDs, total: outcome.updated, title: "Updated places")
            if (outcome.needsAttention ?? 0) > 0 {
                Section { NavigationLink { DataHealthView().environment(marks) } label: { Label("Review Data Health", systemImage: "stethoscope") } }
            }
        }
        .navigationTitle("Import results")
        .accessibilityIdentifier("import.outcome")
    }

    @ViewBuilder private func links(_ ids: [UUID], total: Int, title: LocalizedStringKey) -> some View {
        if total > 0 {
            let byID = Dictionary(grouping: marks.marks, by: \.id)
            let unavailable = ids.filter { byID[$0]?.count != 1 }.count
            Section {
                ForEach(ids, id: \.self) { id in
                    if let values = byID[id], values.count == 1, let mark = values.first {
                        NavigationLink { PlaceDetailView(place: GazetteerPlace(from: mark), preferredMarkID: id, preferredStatus: mark.status) } label: {
                            Label(mark.localizedName, systemImage: mark.kind.systemImage)
                        }
                    }
                }
                if total > ids.count { Text("Links shown: \(ids.count). The totals include all changes.").font(.caption) }
                if unavailable > 0 { Text("Changed places unavailable on this device: \(unavailable).").font(.caption).foregroundStyle(.secondary) }
            } header: { Text(title) }
        }
    }
}

struct ImportOutcomeHistoryView: View {
    @State private var store = ImportOutcomeStore.shared
    var body: some View {
        List {
            if store.outcomes.isEmpty { ContentUnavailableView("No import results yet", systemImage: "tray") }
            ForEach(store.outcomes) { result in
                NavigationLink { ImportOutcomeView(outcome: result) } label: {
                    VStack(alignment: .leading) {
                        Text(result.source).font(.headline)
                        Text(result.date, format: .dateTime).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }.navigationTitle("Recent import results")
    }
}
