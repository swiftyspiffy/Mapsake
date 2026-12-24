import SwiftUI

struct MovementVisitReviewItem: Identifiable {
    var leg: MovementLeg
    var places: [String]
    var id: String { leg.id }
}

struct MovementVisitsReview: View {
    var items: [MovementVisitReviewItem]
    @Binding var selected: Set<String>
    var save: () throws -> Void
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Review older stops before adding them to Atlas. The listed places follow your existing Atlas sharing settings. Existing notes, dates, and trips are preserved.")
                }
                if items.isEmpty {
                    ContentUnavailableView("No eligible stops in this period", systemImage: "figure.walk")
                }
                ForEach(items) { item in
                    Toggle(isOn: Binding(get: { selected.contains(item.id) }, set: { include in
                        if include { selected.insert(item.id) } else { selected.remove(item.id) }
                    })) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.places.joined(separator: " · ")).font(.headline)
                            Text(item.leg.start.formatted() + " · " + item.leg.end.formatted()).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }.navigationTitle("Review Atlas visits")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add reviewed stops") {
                            do { try save() } catch { failed = true }
                        }.disabled(selected.isEmpty)
                    }
                }
                .alert("Reviewed visits could not be saved.", isPresented: $failed) { Button("OK") {} }
        }
    }
}
