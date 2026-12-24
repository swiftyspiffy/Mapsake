//
//  CountryCountView.swift
//  Mapsake
//
//  Settings → Country count. Choose individual dependencies and special-status entities,
//  plus how transcontinental countries are attributed. These presentation choices affect
//  country and continent totals app-wide without modifying stored travel records.
//

import SwiftUI

struct CountryCountView: View {
    @Environment(AppState.self) private var appState
    @State private var query = ""
    @State private var showTerritoryConfirmation = false
    @State private var includeTerritories = true

    private var filteredEntities: [OptionalCountryEntity] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let values = needle.isEmpty ? WorldCount.optionalEntities : WorldCount.optionalEntities.filter {
            $0.localizedName.localizedCaseInsensitiveContains(needle)
                || $0.id.localizedCaseInsensitiveContains(needle)
        }
        return values.sorted {
            $0.localizedName.localizedStandardCompare($1.localizedName) == .orderedAscending
        }
    }

    private var filteredTranscontinentals: [Transcontinental] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return WorldCount.transcontinentals }
        return WorldCount.transcontinentals.filter {
            $0.localizedName.localizedCaseInsensitiveContains(needle)
                || $0.iso2.localizedCaseInsensitiveContains(needle)
        }
    }

    var body: some View {
        @Bindable var appState = appState
        List {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Section {
                    Button("Include all territories") {
                        includeTerritories = true
                        showTerritoryConfirmation = true
                    }
                    .accessibilityIdentifier("countryCount.includeTerritories")
                    Button("Exclude all territories") {
                        includeTerritories = false
                        showTerritoryConfirmation = true
                    }
                    .accessibilityIdentifier("countryCount.excludeTerritories")
                } footer: {
                    Text("Recorded territories remain visible even when they are not included in totals.")
                }
            }
            if !filteredTranscontinentals.isEmpty {
                Section {
                    ForEach(filteredTranscontinentals) { country in
                        transRow(country)
                    }
                } header: {
                    Text("Transcontinentals")
                } footer: {
                    Text("Pick which continent each straddling country counts toward. “Both” counts it on both of its continents.")
                }
            }

            Section {
                ForEach(filteredEntities) { entity in
                    Toggle(isOn: Binding(
                        get: { appState.countryCounts(entity.id) },
                        set: { appState.setCountryCount(entity.id, included: $0) }
                    )) {
                        HStack(spacing: 10) {
                            Text(entity.id.hasPrefix("X") ? "◉" : countryFlag(entity.id))
                                .font(.title3)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: entity.localizedName)
                                Text(categoryLabel(entity.category))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .tint(appState.accent)
                    .accessibilityIdentifier("countryCount.entity.\(entity.id)")
                }
            } header: {
                HStack {
                    Text("Countries and territories")
                    Spacer()
                    Text("\(appState.worldDenominator) total")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } footer: {
                Text("Choose which countries, dependencies, autonomous territories, breakaways, and Antarctic claims contribute to country and continent totals. These choices change counts only. They never add, remove, or rewrite a place.")
            }
        }
        .navigationTitle("Country count")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Country or territory")
        .alert("Country count", isPresented: $showTerritoryConfirmation) {
            Button(includeTerritories ? String(localized: "Include all territories") : String(localized: "Exclude all territories")) {
                appState.setTerritoriesCounted(includeTerritories)
            }
            .accessibilityIdentifier("countryCount.confirmTerritories")
            Button("Cancel", role: .cancel) {}
                .accessibilityIdentifier("countryCount.cancelTerritories")
        } message: {
            Text("This replaces individual territory counting choices. Recorded places, disputed entities, Antarctic claims, and continent choices stay unchanged.")
        }
    }

    private func transRow(_ country: Transcontinental) -> some View {
        let binding = Binding(
            get: { appState.transChoice(country.iso2) },
            set: { appState.setTransChoice(country.iso2, $0) }
        )
        return Picker(selection: binding) {
            Text("Both").tag(WorldCount.both)
            ForEach(country.continents, id: \.self) { code in
                Text(GazetteerService.shared.continentNames[code] ?? code).tag(code)
            }
        } label: {
            HStack(spacing: 10) {
                Text(countryFlag(country.iso2)).font(.title3)
                Text(country.localizedName)
            }
        }
        .pickerStyle(.menu)
    }

    private func categoryLabel(_ category: OptionalCountryEntity.Category) -> LocalizedStringKey {
        switch category {
        case .specialStatus: "Country or special status"
        case .dependency: "Dependency or autonomous territory"
        case .breakaway: "Limited-recognition territory"
        case .claim: "Antarctic or remote claim"
        }
    }
}

#Preview {
    NavigationStack { CountryCountView() }
        .environment(AppState())
        .preferredColorScheme(.dark)
}
