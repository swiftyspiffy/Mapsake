//
//  AddView.swift
//  Mapsake
//
//  Search-forward place entry, pushed from Record's "Add places". The lens picker
//  stays pinned so it's always clear which status a one-tap mark applies. Empty
//  query → browse by continent; typing → unified gazetteer search. Hierarchical
//  rows drill down. (Navigation destinations are provided by the hosting stack.)
//

import SwiftUI

struct AddPlacesView: View {
    @Environment(AppState.self) private var appState
    @State private var query = ""
    @State private var results: [GazetteerPlace] = []
    @State private var continents: [GazetteerPlace] = []

    var body: some View {
        @Bindable var appState = appState
        VStack(spacing: 0) {
            StatusLensPicker(selection: $appState.currentStatus)
                .padding(.horizontal)
                .padding(.bottom, 8)

            if !GazetteerService.shared.isAvailable {
                ContentUnavailableView(
                    "Gazetteer unavailable",
                    systemImage: "exclamationmark.triangle",
                    description: Text("The bundled place database could not be opened.")
                )
            } else if query.isEmpty {
                List {
                    Section {
                        NavigationLink {
                            DrawPlacesView()
                        } label: {
                            Label("Draw areas or routes", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                        }
                        .accessibilityIdentifier("add.drawArea")
                        NavigationLink {
                            FeaturedDestinationsView()
                        } label: {
                            Label("Parks & Heritage", systemImage: "leaf.fill")
                        }
                        .accessibilityIdentifier("add.featuredDestinations")
                    } footer: {
                        Text("Draw an area or route, or browse a curated offline collection of national parks and World Heritage landmarks.")
                    }
                    RecentDestinationsSection { place in PlaceDetailView(place: place) }
                    Section("Browse") {
                        ForEach(continents) { PlaceListRow(place: $0) }
                    }
                }
            } else if results.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                List(results) { PlaceListRow(place: $0) }
                    .listStyle(.plain)
            }
        }
        .navigationTitle("Add places")
        .navigationBarTitleDisplayMode(.inline)
        .recordFlowDoneToolbar()
        .searchable(text: $query, prompt: "Search places, regions, airports…")
        .task { if continents.isEmpty { continents = GazetteerService.shared.continents() } }
        // Debounced: SwiftUI cancels the prior task per keystroke, so only the settled query runs
        // (the FTS search used to fire synchronously on every character).
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            results = GazetteerService.shared.search(query)
        }
    }
}

/// Self-contained manual place add: `AddPlacesView` plus its drill-down destinations and a Done
/// button, so it can be presented as a sheet from anywhere (e.g. the Places browser's + button),
/// not only pushed inside Record's stack.
struct ManualAddSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            AddPlacesView()
                .navigationDestination(for: PlaceNav.self) { nav in
                    switch nav {
                    case .browse(let place): BrowseDestination(place: place)
                    case .detail(let place): PlaceDetailView(place: place)
                    case .savedMark(let place, let id, let status):
                        PlaceDetailView(place: place, preferredMarkID: id,
                                        preferredStatus: status)
                    }
                }
        }
        .recentChangesPresentation()
        .environment(\.recordFlowDismiss, { dismiss() })
    }
}

#Preview {
    NavigationStack { AddPlacesView() }
        .environment(AppState())
        .environment(MarkController())
        .preferredColorScheme(.dark)
}
