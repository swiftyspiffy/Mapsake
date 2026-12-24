//
//  BrowseViews.swift
//  Mapsake
//
//  Hierarchical browse destinations used by the Add flow's NavigationStack.
//  Each screen lets you mark the place itself, search/filter its children, and
//  drill into them. Child lists arrive alphabetized from the gazetteer.
//

import SwiftUI

/// Case/diacritic-insensitive contains-filter over a place list (empty query ⇒ all).
private func filtered(_ places: [GazetteerPlace], _ query: String) -> [GazetteerPlace] {
    let f = query.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !f.isEmpty else { return places }
    return places.filter {
        $0.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(f)
        || $0.localizedName.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(f)
    }
}

/// Routes a pushed gazetteer place to the right detail screen by kind.
struct BrowseDestination: View {
    let place: GazetteerPlace

    var body: some View {
        switch place.kind {
        case .continent: ContinentDetailView(continent: place)
        case .country:   CountryDetailView(country: place)
        case .region:    RegionDetailView(region: place)
        default:         leaf
        }
    }

    private var leaf: some View {
        List { Section("Mark") { MarkablePlaceRow(place: place) } }
            .navigationTitle(place.localizedName)
            .recordFlowDoneToolbar()
    }
}

struct ContinentDetailView: View {
    let continent: GazetteerPlace
    @State private var countries: [GazetteerPlace] = []
    @State private var query = ""

    var body: some View {
        List {
            Section("This continent") {
                NavigationLink(value: PlaceNav.detail(continent)) { MarkablePlaceRow(place: continent) }
            }
            Section("Countries") {
                ForEach(filtered(countries, query)) { PlaceListRow(place: $0) }
            }
        }
        .navigationTitle(continent.localizedName)
        .recordFlowDoneToolbar()
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search countries")
        .task {
            countries = GazetteerService.shared.countries(inContinent: continent.continentCode ?? continent.rawID)
        }
    }
}

struct CountryDetailView: View {
    let country: GazetteerPlace
    @State private var regions: [GazetteerPlace] = []
    @State private var airports: [GazetteerPlace] = []
    @State private var query = ""

    private var iso2: String { country.countryISO2 ?? country.rawID }

    var body: some View {
        List {
            Section("This country") {
                NavigationLink(value: PlaceNav.detail(country)) { MarkablePlaceRow(place: country) }
            }
            let regionMatches = filtered(regions, query)
            if !regionMatches.isEmpty {
                Section("Regions") {
                    ForEach(regionMatches) { PlaceListRow(place: $0) }
                }
            }
            let airportMatches = filtered(airports, query)
            if !airportMatches.isEmpty {
                Section("Airports") {
                    ForEach(airportMatches) { PlaceListRow(place: $0) }
                }
            }
        }
        .navigationTitle(country.localizedName)
        .recordFlowDoneToolbar()
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search regions & airports")
        .task {
            regions = GazetteerService.shared.regions(inCountry: iso2)
            airports = GazetteerService.shared.airports(inCountry: iso2)
        }
    }
}

struct RegionDetailView: View {
    let region: GazetteerPlace
    @State private var cities: [GazetteerPlace] = []
    @State private var query = ""

    var body: some View {
        List {
            Section("This region") {
                NavigationLink(value: PlaceNav.detail(region)) { MarkablePlaceRow(place: region) }
            }
            Section("Cities") {
                ForEach(filtered(cities, query)) { PlaceListRow(place: $0) }
            }
        }
        .navigationTitle(region.localizedName)
        .recordFlowDoneToolbar()
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search cities")
        .task {
            cities = GazetteerService.shared.cities(inRegion: region.regionCode ?? region.rawID)
        }
    }
}
