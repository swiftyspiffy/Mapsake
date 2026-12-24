import SwiftUI
import OSLog

enum QuickAccessDestination: String, CaseIterable, Identifiable {
    case photos, history, stamps, movement, worldClock, sunMoon, currency, meetingPlanner
    var id: String { rawValue }
    var title: String {
        switch self {
        case .photos: String(localized: "Photo Explorer")
        case .history: String(localized: "Travel History")
        case .stamps: String(localized: "Stamps")
        case .movement: String(localized: "Movement")
        case .worldClock: String(localized: "World Clock")
        case .sunMoon: String(localized: "Sun & Moon")
        case .currency: String(localized: "Currency Converter")
        case .meetingPlanner: String(localized: "Meeting Planner")
        }
    }
    var symbol: String {
        switch self {
        case .photos: "photo.stack"
        case .history: "clock.arrow.circlepath"
        case .stamps: "seal"
        case .movement: "figure.walk"
        case .worldClock: "globe"
        case .sunMoon: "sun.horizon"
        case .currency: "dollarsign.arrow.circlepath"
        case .meetingPlanner: "person.2"
        }
    }
    var tool: MapsakeTool? {
        switch self {
        case .worldClock: .worldClock
        case .sunMoon: .sunMoon
        case .currency: .currencyConverter
        case .meetingPlanner: .meetingPlanner
        default: nil
        }
    }
    static func decode(_ value: String) -> [Self] {
        var seen = Set<Self>()
        return value.split(separator: ",").compactMap { Self(rawValue: String($0)) }
            .filter { seen.insert($0).inserted }
    }
}

struct QuickAccessView: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("profile.quickAccess") private var stored = "photos,history,stamps,movement"
    @State private var customizing = false
    let open: (QuickAccessDestination) -> Void
    private var pinned: [QuickAccessDestination] { QuickAccessDestination.decode(stored) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Quick access").font(.headline)
                Spacer()
                Button("Customize") { customizing = true }.font(.subheadline)
                    .accessibilityIdentifier("profile.quickAccess.customize")
            }
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(pinned) { item in
                        Button { open(item); Log.ui.info("Opened Profile quick access") } label: {
                            Label(item.title, systemImage: item.symbol).padding(.vertical, 8)
                        }.buttonStyle(.bordered).accessibilityIdentifier("profile.quickAccess.\(item.rawValue)")
                    }
                }
            }
        }
        .sheet(isPresented: $customizing) {
            NavigationStack {
                List {
                    Section("Pinned") {
                        ForEach(pinned) { item in Label(item.title, systemImage: item.symbol) }
                            .onMove { offsets, destination in
                                var items = pinned; items.move(fromOffsets: offsets, toOffset: destination); save(items)
                            }
                            .onDelete { offsets in var items = pinned; items.remove(atOffsets: offsets); save(items) }
                    }
                    Section("Add shortcut") {
                        ForEach(QuickAccessDestination.allCases.filter { !pinned.contains($0) }) { item in
                            Button { save(pinned + [item]) } label: { Label(item.title, systemImage: "plus.circle") }
                        }
                    }
                }
                .navigationTitle("Quick access")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { EditButton().foregroundStyle(.primary).id(colorScheme) }
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { customizing = false } }
                }
            }
        }
    }
    private func save(_ items: [QuickAccessDestination]) {
        stored = items.map(\.rawValue).joined(separator: ",")
        Log.ui.info("Updated device-local quick access")
    }
}
