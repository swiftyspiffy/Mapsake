import SwiftUI
import OSLog

struct PlaceHistoryEntry: Identifiable {
    enum Kind { case saved, detected, planned, trip }
    let id: String
    let kind: Kind
    let start: Date?
    let end: Date?
    let markID: UUID?
    let tripID: UUID?
    let title: String
}

enum PlaceHistoryProjection {
    static func entries(place: GazetteerPlace, marks: [PlaceMark], trips: [SavedTrip]) -> [PlaceHistoryEntry] {
        Log.measure("places.history") {
            let matching = marks.filter { mark in
                guard mark.kind == place.kind else { return false }
                if let id = mark.gazetteerID { return id.caseInsensitiveCompare(place.rawID) == .orderedSame }
                return CanonicalPlaceResolver.place(for: mark)?.id == place.id
            }
            var entries: [PlaceHistoryEntry] = matching.flatMap { mark -> [PlaceHistoryEntry] in
                if mark.source == .photo && mark.status != .next && !mark.hasVisitRange && mark.dayCountOverride == nil {
                    let windows = RecordVisitProjection.windows(for: mark)
                    if windows.isEmpty {
                        return [PlaceHistoryEntry(id: "photo:\(mark.id):undated", kind: .detected,
                            start: nil, end: nil, markID: mark.id, tripID: nil,
                            title: String(localized: "Photo-detected visit"))]
                    }
                    return windows.enumerated().map { index, window in
                        PlaceHistoryEntry(id: "photo:\(mark.id):\(index)", kind: .detected,
                            start: window.start, end: window.end, markID: mark.id, tripID: nil,
                            title: String(localized: "Photo-detected visit"))
                    }
                }
                return [PlaceHistoryEntry(id: mark.id.uuidString, kind: mark.status == .next ? .planned : .saved,
                    start: mark.startDate, end: mark.endDate, markID: mark.id, tripID: nil,
                    title: mark.status == .next ? String(localized: "Future plan") : String(localized: "Saved visit"))]
            }
            let markIDs = Set(matching.map(\.id))
            for trip in trips where !trip.isHiddenFromHistory {
                guard !Set(trip.stopIDs).subtracting(trip.excludedStopIDSet).isDisjoint(with: markIDs) else { continue }
                entries.append(PlaceHistoryEntry(id: "trip:\(trip.id)", kind: .trip,
                    start: trip.startDate, end: trip.endDate, markID: nil, tripID: trip.id,
                    title: trip.title.isEmpty ? String(localized: "Trip") : trip.title))
            }
            return entries.sorted {
                if $0.start != $1.start { return ($0.start ?? .distantPast) > ($1.start ?? .distantPast) }
                return $0.id < $1.id
            }
        }
    }
}

struct PlaceHistorySection: View {
    let place: GazetteerPlace
    @Environment(MarkController.self) private var marks
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var store = SavedTripStore.shared
    @State private var entries: [PlaceHistoryEntry] = []
    @State private var editing: PlaceMark?
    @State private var photos: PlaceMark?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !entries.isEmpty {
                Text("Place history").font(.headline)
                ForEach(entries) { entry in
                    Button { open(entry) } label: {
                        HStack {
                            Image(systemName: entry.kind == .planned ? "calendar.badge.clock" : entry.kind == .trip ? "suitcase.rolling" : "clock.arrow.circlepath")
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.title).foregroundStyle(.primary)
                                if let dates = PlacesDateRange.string(entry.start, entry.end) {
                                    Text(dates).font(.caption).foregroundStyle(.secondary)
                                } else { Text("No dates recorded").font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("place.history.\(entry.id)")
                }
            }
        }
        .padding(entries.isEmpty ? 0 : 16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
        .task(id: marks.revision) { refresh() }
        .onChange(of: store.trips) { refresh() }
        .sheet(item: $editing) { mark in
            NavigationStack {
                PlaceDetailView(place: place, preferredMarkID: mark.id, preferredStatus: mark.status)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { editing = nil } } }
            }
        }
        .sheet(item: $photos) { mark in
            NavigationStack {
                PlaceDaysView(mark: mark, accent: appState.accent)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { photos = nil } } }
            }
        }
    }
    private func refresh() { entries = PlaceHistoryProjection.entries(place: place, marks: marks.marks, trips: store.trips) }
    private func open(_ entry: PlaceHistoryEntry) {
        if let id = entry.tripID { appState.pendingNavigation = .trip(id); dismiss(); return }
        guard let mark = marks.marks.first(where: { $0.id == entry.markID }) else { return }
        if entry.kind == .detected { photos = mark } else { editing = mark }
    }
}
