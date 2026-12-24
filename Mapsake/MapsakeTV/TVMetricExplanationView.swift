import SwiftUI

/// Read-only counterpart of the phone's contribution ledger, using the same projections.
struct TVMetricExplanationView: View {
    let explanation: MetricExplanation
    @Environment(MarkController.self) private var marks
    var body: some View {
        TVPage(title: "How this is counted", subtitle: explanation.title) {
            Text(explanation.headline).font(.largeTitle.bold()).accessibilityIdentifier("tv.metrics.headline")
            Text(explanation.scope).font(.headline).foregroundStyle(.secondary)
            Text(explanation.detail).font(.callout)
            TVSection(title: "Included") { rows(explanation.rows.filter(\.included)) }
            TVSection(title: "Excluded") { rows(explanation.rows.filter { !$0.included }) }
        }
    }
    private func rows(_ rows: [MetricExplanationRow]) -> some View {
        LazyVStack(spacing: 18) {
            ForEach(rows) { row in
                if let iso = row.countryISO2 {
                    NavigationLink { TVCountryView(iso2: iso) } label: { label(row) }.buttonStyle(.card)
                } else if let id = row.markID, let mark = marks.marks.first(where: { $0.id == id }) {
                    NavigationLink { TVPlaceDetailView(mark: mark) } label: { label(row) }.buttonStyle(.card)
                } else { label(row).focusable() }
            }
        }
    }
    private func label(_ row: MetricExplanationRow) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 8) {
                Text(row.name).font(.title3.bold())
                Text(row.reason).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if let value = row.value { Text(value).monospacedDigit() }
        }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
            .accessibilityElement(children: .combine)
    }
}
