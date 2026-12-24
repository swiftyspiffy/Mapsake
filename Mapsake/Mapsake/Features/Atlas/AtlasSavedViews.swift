import SwiftUI
import OSLog

struct AtlasSavedView: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var lens: String
    var page: Int
    var metric: String
    var baseMap: String
    var granularity: String
    var timeZones: Bool
    var parks: Bool
    var allParks: Bool
    var allClockCities: Bool
    var clockQuery: String
    var photoPins: Bool
    var photoBubbles: Bool
    var photoRoutes: Bool
    var movementRoutes: Bool
    var labels: String
    var regionFlags: Bool
    var fill: String
    var politicalBoundaries: Bool
    var camera: Data?
    var radius: AtlasRadiusRequest? = nil
    var showsRadiusPlaces: Bool? = nil
    var clockOffset: Int? = nil
}

struct AtlasSavedViews: View {
    @Environment(\.colorScheme) private var colorScheme
    let current: AtlasSavedView
    let select: (AtlasSavedView) -> Void
    @AppStorage("atlas.savedViews") private var data = Data()
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var naming = false
    @State private var failed = false
    private var views: [AtlasSavedView]? {
        data.isEmpty ? [] : try? JSONDecoder().decode([AtlasSavedView].self, from: data)
    }
    var body: some View {
        NavigationStack {
            List {
                if let views {
                    Section {
                        Button("Save current view", systemImage: "bookmark") { naming = true }
                            .disabled(views.count >= 20)
                            .accessibilityIdentifier("atlas.savedViews.save")
                    } footer: { Text("Save the map, travel lens, layers, filters and camera together. Views stay on this device.") }
                    Section("Saved views") {
                        ForEach(views) { view in
                            Button(view.name) { select(view); dismiss(); Log.atlas.info("Restored a saved Atlas view") }
                                .accessibilityIdentifier("atlas.savedViews.\(view.id)")
                        }.onDelete { offsets in var updated = views; updated.remove(atOffsets: offsets); write(updated) }
                    }
                } else {
                    Text("Saved views could not be read. Your existing views have been kept.")
                }
            }
            .navigationTitle("Saved views")
                .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton().foregroundStyle(.primary).id(colorScheme) }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .alert("Save current view", isPresented: $naming) {
                TextField("View name", text: $name)
                Button("Save") {
                    guard var views, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    var view = current; view.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
                    views.append(view); write(views); name = ""
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Could not save", isPresented: $failed) { Button("OK") {} }
        }
    }
    private func write(_ views: [AtlasSavedView]) {
        do { data = try JSONEncoder().encode(views); Log.atlas.info("Updated saved Atlas views") }
        catch { failed = true; Log.atlas.error("Saved Atlas view encoding failed") }
    }
}

struct AtlasClusterChoice: Identifiable {
    let id = UUID()
    let markIDs: [UUID]
    let zoom: () -> Void
}

/// Live camera capture intentionally does not invalidate SwiftUI during globe motion.
final class AtlasCameraSnapshot {
    nonisolated deinit {}
    var camera: AtlasCameraState?
}
