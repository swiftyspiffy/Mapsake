//
//  StatesScopeView.swift
//  Mapsake
//
//  Chooses which countries render their individual states / provinces / regions on the atlas
//  (instead of one whole-country fill). Scoped so the map isn't overwhelming: a worldwide switch,
//  per-continent toggles, and a per-country list. Defaults to the US + Canada. Reached from
//  Settings -> Display -> States & provinces.
//

import SwiftUI

struct StatesScopeView: View {
    @Environment(AppState.self) private var appState
    @State private var showCountryPicker = false

    /// The inhabited continents (Antarctica has no admin-1 regions to show).
    private var continents: [(code: String, name: String)] {
        GazetteerService.shared.continentNames
            .filter { $0.key != "AN" }
            .map { (code: $0.key, name: $0.value) }
            .sorted { $0.name < $1.name }
    }

    private var enabledCountries: [String] {
        appState.statesCountries.sorted {
            PlaceNameLocalization.countryName(iso2: $0) < PlaceNameLocalization.countryName(iso2: $1)
        }
    }

    var body: some View {
        @Bindable var appState = appState
        List {
            Section {
                Toggle(isOn: $appState.showStateFlags) {
                    Label("Region flags", systemImage: "flag.2.crossed.fill")
                }
                .mapsakeSensoryFeedback(.selection, trigger: appState.showStateFlags)
            } footer: {
                Text("Float the region and province flags of the countries enabled below on the map when you zoom in. Flag art covers the US, Canada, Mexico, and major European countries.")
            }

            Section {
                Toggle("Show everywhere", isOn: $appState.statesWorldwide)
                    .mapsakeSensoryFeedback(.selection, trigger: appState.statesWorldwide)
            } header: {
                Text("Worldwide")
            } footer: {
                Text("Fill states, provinces, and regions for every country you've marked. Turn this off to pick specific continents or countries instead.")
            }

            if !appState.statesWorldwide {
                Section {
                    ForEach(continents, id: \.code) { c in
                        Toggle(c.name, isOn: continentBinding(c.code))
                    }
                } header: {
                    Text("By continent")
                } footer: {
                    Text("Every country on a chosen continent will show its states.")
                }

                Section {
                    if enabledCountries.isEmpty {
                        Text("No individual countries added.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        ForEach(enabledCountries, id: \.self) { iso in
                            HStack(spacing: 12) {
                                Text(countryFlag(iso))
                                Text(PlaceNameLocalization.countryName(iso2: iso))
                                Spacer()
                                if coveredByContinent(iso) {
                                    Text("via continent").font(.caption2).foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .onDelete { idx in
                            for i in idx { appState.statesCountries.remove(enabledCountries[i]) }
                        }
                    }
                    Button { showCountryPicker = true } label: {
                        Label("Add a country", systemImage: "plus")
                    }
                } header: {
                    Text("Individual countries")
                } footer: {
                    Text("Add specific countries (the US and Canada are included by default). Swipe to remove.")
                }
            }
        }
        .navigationTitle("States & provinces")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showCountryPicker) {
            CountryPickerSheet { iso in appState.statesCountries.insert(iso) }
        }
    }

    private func continentBinding(_ code: String) -> Binding<Bool> {
        Binding(get: { appState.statesContinents.contains(code) },
                set: { on in
                    if on { appState.statesContinents.insert(code) } else { appState.statesContinents.remove(code) }
                })
    }

    /// True when a listed country is already covered by an enabled continent (informational).
    private func coveredByContinent(_ iso: String) -> Bool {
        guard let cc = GazetteerService.shared.continentByISO2[iso] else { return false }
        return appState.statesContinents.contains(cc)
    }
}

/// A gazetteer-backed country search sheet for adding a country to the states scope.
private struct CountryPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [GazetteerPlace] = []
    let onPick: (String) -> Void

    var body: some View {
        NavigationStack {
            List(results) { place in
                Button {
                    if let iso = place.countryISO2 ?? (place.rawID.count == 2 ? place.rawID : nil) {
                        onPick(iso.uppercased())
                    }
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        Text(countryFlag(place.countryISO2 ?? place.rawID))
                        Text(place.localizedName)
                        Spacer()
                    }
                }
            }
            .overlay {
                if results.isEmpty {
                    ContentUnavailableView("Search for a country", systemImage: "magnifyingglass",
                                           description: Text("Find a country to show its states and provinces."))
                }
            }
            .navigationTitle("Add a country")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search countries")
            .task(id: query) {
                // Debounced: only the settled query hits SQLite (was one search per keystroke).
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                let trimmed = query.trimmingCharacters(in: .whitespaces)
                withAnimation(.easeOut(duration: 0.2)) {
                    results = trimmed.isEmpty ? [] : GazetteerService.shared.search(trimmed).filter { $0.kind == .country }
                }
            }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
    }
}

#Preview {
    NavigationStack { StatesScopeView() }
        .environment(AppState())
        .preferredColorScheme(.dark)
}
