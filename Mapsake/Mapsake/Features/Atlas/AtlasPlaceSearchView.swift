//
//  AtlasPlaceSearchView.swift
//  Mapsake
//
//  Add-mode search for the Atlas. Bundled gazetteer results stay available offline; Apple Maps
//  augments them with addresses, streets, hotels, and other points of interest when online.
//

import SwiftUI
import MapKit
import OSLog

private struct AtlasPlaceSearchResult: Identifiable {
    enum Source { case offline, appleMaps }
    let place: GazetteerPlace
    let source: Source
    var id: String { "\(source == .offline ? "offline" : "maps"):\(place.id)" }
}

struct AtlasPlaceSearchView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [AtlasPlaceSearchResult] = []
    @State private var searching = false

    private var offlineResults: [AtlasPlaceSearchResult] {
        results.filter { $0.source == .offline }
    }
    private var mapResults: [AtlasPlaceSearchResult] {
        results.filter { $0.source == .appleMaps }
    }

    var body: some View {
        List {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                RecentDestinationsSection { place in PlaceDetailView(place: place) }
                ContentUnavailableView(
                    "Search the map",
                    systemImage: "magnifyingglass",
                    description: Text("Find a city, street, address, or hotel."))
                    .listRowBackground(Color.clear)
            } else if results.isEmpty, !searching {
                ContentUnavailableView.search(text: query)
                    .listRowBackground(Color.clear)
            } else {
                if !offlineResults.isEmpty {
                    Section("Offline places") { resultRows(offlineResults) }
                }
                if !mapResults.isEmpty {
                    Section("Apple Maps") { resultRows(mapResults) }
                }
            }
        }
        .overlay {
            if searching, results.isEmpty { ProgressView() }
        }
        .navigationTitle("Search for a place")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "City, street, or hotel")
        .task(id: query) { await search() }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Close") { dismiss() }
            }
        }
    }

    @ViewBuilder
    private func resultRows(_ values: [AtlasPlaceSearchResult]) -> some View {
        ForEach(values) { result in
            NavigationLink {
                PlaceDetailView(place: result.place)
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(result.place.localizedName).font(.headline)
                        if !result.place.localizedSubtitle.isEmpty {
                            Text(result.place.localizedSubtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                } icon: {
                    Image(systemName: result.place.kind.systemImage)
                        .foregroundStyle(.tint)
                }
            }
        }
    }

    @MainActor
    private func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 else {
            results = []
            searching = false
            return
        }
        searching = true
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }

        let offline = await Task.detached(priority: .userInitiated) {
            GazetteerService.shared.search(text, limit: 24)
                .filter { $0.kind != .continent }
        }.value
        guard !Task.isCancelled,
              query.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }

        var combined = offline.map { AtlasPlaceSearchResult(place: $0, source: .offline) }
        // Bundled results are complete without a network connection. Publish them immediately so
        // a user can select a city while Apple Maps augments the list in the background; previously
        // the offline list was unnecessarily held until the network request completed.
        results = combined
#if DEBUG || BENCH
        // Interaction benchmarks intentionally suppress network/background work so their frame
        // metrics measure this UI and the bundled database rather than Apple Maps availability.
        if BenchMode.suppressBackgroundWork {
            searching = false
            return
        }
#endif
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        request.resultTypes = [.address, .pointOfInterest]
        do {
            let response = try await MKLocalSearch(request: request).start()
            let online = response.mapItems.prefix(24).compactMap(Self.place(from:))
            let offlineKeys = Set(offline.map(Self.dedupeKey))
            combined.append(contentsOf: online
                .filter { !offlineKeys.contains(Self.dedupeKey($0)) }
                .map { AtlasPlaceSearchResult(place: $0, source: .appleMaps) })
            Log.atlas.info("Atlas search '\(text, privacy: .private)' found \(offline.count, privacy: .public) offline and \(online.count, privacy: .public) Apple Maps results")
        } catch {
            Log.atlas.debug("Atlas Apple Maps search unavailable: \(error.localizedDescription, privacy: .public)")
        }
        guard !Task.isCancelled,
              query.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }
        results = combined
        searching = false
    }

    @MainActor
    private static func place(from item: MKMapItem) -> GazetteerPlace? {
        guard let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else { return nil }
        let placemark = item.placemark
        let coordinate = placemark.coordinate
        guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
        let gazetteer = GazetteerService.shared
        let iso = placemark.isoCountryCode.map(normalizedISO2(_:))

        if let iso, let locality = placemark.locality,
           name.compare(locality, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame,
           let city = gazetteer.cityNamed(locality, inCountry: iso) {
            return contextualized(city, placemark: placemark)
        }

        let nearest = gazetteer.nearestCity(lat: coordinate.latitude, lon: coordinate.longitude)
        let regionCode = nearest?.countryISO2.map(normalizedISO2(_:)) == iso
            ? nearest?.regionCode : nil
        let countryName = iso.map { PlaceNameLocalization.countryName(iso2: $0) } ?? placemark.country
        var seen = Set<String>()
        let subtitle = [placemark.locality, placemark.administrativeArea, countryName]
            .compactMap { $0 }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .joined(separator: ", ")
        let coordinateID = String(format: "%.5f,%.5f", coordinate.latitude, coordinate.longitude)
        return GazetteerPlace(
            rawID: "mapkit:\(coordinateID):\(name.lowercased())",
            kind: .custom,
            name: name,
            subtitle: subtitle,
            countryISO2: iso,
            regionCode: regionCode,
            continentCode: iso.flatMap { gazetteer.continentByISO2[$0] },
            latitude: coordinate.latitude,
            longitude: coordinate.longitude)
    }

    private static func contextualized(_ city: GazetteerPlace,
                                       placemark: MKPlacemark) -> GazetteerPlace {
        let gazetteer = GazetteerService.shared
        let country = city.countryISO2.map { PlaceNameLocalization.countryName(iso2: $0) }
            ?? placemark.country
        let region = city.regionCode.flatMap { gazetteer.region(code: $0)?.name }
        return GazetteerPlace(
            rawID: city.rawID, kind: city.kind, name: city.name,
            subtitle: [region, country].compactMap { $0 }.joined(separator: ", "),
            countryISO2: city.countryISO2, regionCode: city.regionCode,
            continentCode: city.countryISO2.flatMap { gazetteer.continentByISO2[$0] },
            latitude: city.latitude, longitude: city.longitude)
    }

    private static func dedupeKey(_ place: GazetteerPlace) -> String {
        let name = place.name.folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        return "\(name)|\(place.countryISO2 ?? "")"
    }
}
