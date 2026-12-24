import SwiftUI

struct MetricExplanationView: View {
    let explanation: MetricExplanation
    @Environment(MarkController.self) private var marks
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var rows: [MetricExplanationRow] {
        explanation.rows.filter { query.isEmpty || $0.name.localizedStandardContains(query) || $0.reason.localizedStandardContains(query) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(explanation.headline).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text(explanation.scope).font(.subheadline).foregroundStyle(.secondary)
                    Text(explanation.detail).font(.callout)
                }
                Section("Included") { ForEach(rows.filter(\.included)) { row in item(row) } }
                Section("Excluded") { ForEach(rows.filter { !$0.included }) { row in item(row) } }
            }
            .searchable(text: $query, prompt: "Search places")
            .navigationTitle(explanation.title)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
        .recentChangesPresentation()
    }

    @ViewBuilder private func item(_ row: MetricExplanationRow) -> some View {
        if let iso = row.countryISO2 {
            let status = row.status ?? ([TravelStatus.lived, .visited, .next].first { marks.countryCodes(status: $0).contains(iso) } ?? .visited)
            NavigationLink { PlaceStoryView(countryISO2: iso, status: status) } label: { label(row) }
        } else if let id = row.markID, let mark = marks.marks.first(where: { $0.id == id }) {
            NavigationLink { PlaceDetailView(place: GazetteerPlace(from: mark), preferredMarkID: id, preferredStatus: mark.status) } label: { label(row) }
        } else { label(row) }
    }

    private func label(_ row: MetricExplanationRow) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(row.name).font(.headline)
                Text(row.reason).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let value = row.value { Text(value).monospacedDigit() }
        }.padding(.vertical, 4)
    }
}
