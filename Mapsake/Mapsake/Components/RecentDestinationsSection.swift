import SwiftUI

struct RecentDestinationsSection<Destination: View>: View {
    @State private var store = RecentDestinationStore.shared
    var accepts: (GazetteerPlace) -> Bool = { _ in true }
    var onSelect: ((GazetteerPlace) -> Void)? = nil
    @ViewBuilder let destination: (GazetteerPlace) -> Destination
    private var places: [GazetteerPlace] { store.places.filter(accepts) }
    var body: some View {
        if !places.isEmpty || store.unreadable {
            Section {
                ForEach(places) { place in
                    if let onSelect {
                        Button { onSelect(place) } label: { rowLabel(place) }
                    } else {
                        NavigationLink { destination(place) } label: { rowLabel(place) }
                    }
                }
                if store.unreadable { Text("Recent destinations could not be read. Clear history to start again.").font(.caption) }
                Button("Clear history", role: .destructive) { store.clear() }
            } header: { Text("Recent destinations") }
              footer: { Text("Places you selected on this device. Clearing this list keeps your map and trips.") }
        }
    }
    private func rowLabel(_ place: GazetteerPlace) -> some View {
        Label {
            VStack(alignment: .leading) {
                Text(place.localizedName)
                Text(place.kind.title).font(.caption).foregroundStyle(.secondary)
            }
        } icon: { Image(systemName: place.kind.systemImage) }
    }
}

extension RecentDestinationsSection where Destination == EmptyView {
    init(onSelect: @escaping (GazetteerPlace) -> Void,
         accepts: @escaping (GazetteerPlace) -> Bool = { _ in true }) {
        self.init(accepts: accepts, onSelect: onSelect, destination: { _ in EmptyView() })
    }
}
