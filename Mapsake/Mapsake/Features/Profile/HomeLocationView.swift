//
//  HomeLocationView.swift
//  Mapsake
//
//  Set a home place. Search the gazetteer and pick a city, region, or country.
//  Picking a city stores its region and country too; picking a region stores its
//  country (the gazetteer record already carries them), so the home is fully
//  qualified without extra lookups.
//

import SwiftUI
import SwiftData
import OSLog
import CoreLocation

struct HomeLocationView: View {
    let profile: Profile
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @State private var query = ""
    @State private var results: [GazetteerPlace] = []
    @State private var additionalTargetID: UUID?
    @State private var addingAdditional = false
    @State private var pendingDelete: ProfileHome?
    @State private var additionalHomesError = false

    var body: some View {
        NavigationStack {
            List {
                if profile.homeName != nil {
                    Section("Homes") {
                        Button {
                            addingAdditional = false
                            additionalTargetID = nil
                            query = profile.homeName ?? ""
                        } label: {
                            currentHomeRow
                        }
                        .buttonStyle(.plain)
                        ForEach(profile.additionalHomes) { home in
                            Button {
                                addingAdditional = true
                                additionalTargetID = home.id
                                query = home.name
                            } label: {
                                homeRow(home)
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button(role: .destructive) { pendingDelete = home } label: {
                                    Label("Remove", systemImage: "trash")
                                }
                                .tint(.red)
                                .accessibilityIdentifier("home.remove")
                            }
                        }
                        Button {
                            addingAdditional = true
                            additionalTargetID = nil
                            query = ""
                        } label: {
                            Label("Add another home", systemImage: "plus.circle.fill")
                        }
                        Button("Clear home", role: .destructive) { clear() }
                    }
                    Section {
                        Toggle("Share my home with friends", isOn: shareHomeBinding)
                    } footer: {
                        Text("Off by default. When on, friends who also share their home will see a pin where you live on their map. Turn it off any time to hide it again.")
                    }
                }
                Section {
                    if query.trimmingCharacters(in: .whitespaces).count < 2 {
                        ContentUnavailableView("Find your home", systemImage: "house",
                                               description: Text("Search for a city, region, or country."))
                            .listRowBackground(Color.clear)
                    } else if results.isEmpty {
                        ContentUnavailableView.search(text: query)
                            .listRowBackground(Color.clear)
                    } else {
                        ForEach(results) { place in
                            Button { setHome(place) } label: { placeRow(place) }
                                .buttonStyle(.plain)
                                .contentShape(Rectangle())
                        }
                    }
                } header: {
                    Text(addingAdditional
                         ? (additionalTargetID == nil ? "Add a home" : "Change this home")
                         : "Change primary home")
                }
            }
            .searchable(text: $query, prompt: "City, region, or country")
            .task(id: query) {
                // Debounced off the keystroke so typing never blocks on a gazetteer query.
                guard query.trimmingCharacters(in: .whitespaces).count >= 2 else {
                    results = []
                    return
                }
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                results = GazetteerService.shared.search(query, limit: 40)
                    .filter { $0.kind == .country || $0.kind == .region || $0.kind == .city }
            }
            .navigationTitle("Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
            .alert("Remove this home?", isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )) {
                Button("Remove", role: .destructive) { removeAdditionalHome() }
                Button("Cancel", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("The home is removed from your profile. Its lived place and travel history stay exactly as they are.")
            }
            .alert("Homes could not be changed", isPresented: $additionalHomesError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Mapsake preserved the existing home data instead of replacing bytes it could not safely read. Export a Raw ZIP from Manage Data and include it with feedback so the original can be recovered.")
            }
        }
    }

    /// Opt-in to including the home location in the map snapshot shared with friends. Saving and
    /// posting `.profileDidChange` republishes my map so friends pick up (or lose) the pin.
    private var shareHomeBinding: Binding<Bool> {
        Binding(
            get: { profile.shareHomeWithFriends },
            set: { newValue in
                profile.shareHomeWithFriends = newValue
                context.saveLogging()
                NotificationCenter.default.post(name: .profileDidChange, object: nil)
                Log.app.info("Share home with friends → \(newValue, privacy: .public)")
            }
        )
    }

    private var currentHomeRow: some View {
        HStack(spacing: 12) {
            Text(profile.homeCountryISO2.map(countryFlag) ?? "🏠").font(.title3).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(localizedHomeName)
                if let s = profile.homeSubtitle, !s.isEmpty {
                    Text(localizedHomeSubtitle(s)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(Rectangle())
    }

    private func homeRow(_ home: ProfileHome) -> some View {
        HStack(spacing: 12) {
            Text(home.countryISO2.map(countryFlag) ?? "🏠").font(.title3).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(home.name).foregroundStyle(.primary)
                if let subtitle = home.subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }

    private func placeRow(_ p: GazetteerPlace) -> some View {
        HStack(spacing: 12) {
            if p.kind == .country {
                Text(countryFlag(p.countryISO2 ?? p.rawID)).font(.title3).frame(width: 28)
            } else {
                Image(systemName: p.kind.systemImage).frame(width: 28).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(p.localizedName)
                if !p.localizedSubtitle.isEmpty {
                    Text(p.localizedSubtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    private var homeKind: PlaceKind {
        guard let name = profile.homeName else { return .custom }
        if let iso2 = profile.homeCountryISO2,
           GazetteerService.shared.country(iso2: iso2)?.name == name {
            return .country
        }
        if let regionCode = profile.homeRegionCode,
           GazetteerService.shared.region(code: regionCode)?.name == name {
            return .region
        }
        return .city
    }

    private var localizedHomeName: String {
        PlaceNameLocalization.name(
            profile.homeName ?? "", kind: homeKind,
            countryISO2: profile.homeCountryISO2, locale: .current
        )
    }

    private func localizedHomeSubtitle(_ value: String) -> String {
        PlaceNameLocalization.subtitle(
            value, kind: homeKind, countryISO2: profile.homeCountryISO2,
            regionCode: profile.homeRegionCode, locale: .current
        )
    }

    private func setHome(_ p: GazetteerPlace) {
        if addingAdditional {
            setAdditionalHome(p)
            return
        }
        profile.homeName = p.name
        profile.homeSubtitle = p.subtitle.isEmpty ? nil : p.subtitle
        switch p.kind {
        case .country:
            profile.homeCountryISO2 = p.countryISO2 ?? p.rawID
            profile.homeRegionCode = nil
        case .region:
            profile.homeCountryISO2 = p.countryISO2
            profile.homeRegionCode = p.regionCode ?? p.rawID
        default: // city
            profile.homeCountryISO2 = p.countryISO2
            profile.homeRegionCode = p.regionCode
        }
        // Coordinate for the atlas pin: the picked place's own point, else the country centroid.
        if let lat = p.latitude, let lon = p.longitude {
            profile.homeLatitude = lat
            profile.homeLongitude = lon
        } else if let iso = profile.homeCountryISO2 {
            CountryGeometryStore.shared.loadIfNeeded()
            CountryGeometryStore.shared.loadAnchorsIfNeeded()
            let center = CountryGeometryStore.shared.countryAnchors[iso]?.center
            profile.homeLatitude = center?.latitude
            profile.homeLongitude = center?.longitude
        } else {
            profile.homeLatitude = nil
            profile.homeLongitude = nil
        }
        context.saveLogging()
        NotificationCenter.default.post(name: .profileDidChange, object: nil)
        // You live where you call home: auto-add the place (and its region + country) to "lived" if
        // it isn't already, so setting Seattle marks Seattle, Washington, and the USA as lived.
        marks.ensureMarked(p, .lived)
        Log.app.info("Home set to \(p.kind.rawValue, privacy: .public) \(p.name, privacy: .public) (\(profile.homeLatitude ?? 0, privacy: .public), \(profile.homeLongitude ?? 0, privacy: .public))")
        query = ""
        results = []
    }

    private func setAdditionalHome(_ place: GazetteerPlace) {
        guard var homes = try? profile.decodedAdditionalHomes() else {
            additionalHomesError = true
            Log.app.error("Additional home edit refused because the existing sidecar did not decode")
            return
        }
        let coordinate = resolvedCoordinate(for: place)
        let home = ProfileHome(
            id: additionalTargetID ?? UUID(), name: place.name,
            subtitle: place.subtitle.isEmpty ? nil : place.subtitle,
            countryISO2: place.kind == .country ? (place.countryISO2 ?? place.rawID) : place.countryISO2,
            regionCode: place.kind == .region ? (place.regionCode ?? place.rawID) : place.regionCode,
            latitude: coordinate?.latitude, longitude: coordinate?.longitude)
        if let index = homes.firstIndex(where: { $0.id == home.id }) {
            homes[index] = home
        } else {
            homes.append(home)
        }
        do {
            try profile.replaceAdditionalHomes(homes)
        } catch {
            additionalHomesError = true
            Log.app.error("Additional home encoding failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        context.saveLogging()
        marks.ensureMarked(place, .lived)
        additionalTargetID = nil
        addingAdditional = false
        query = ""
        results = []
        NotificationCenter.default.post(name: .profileDidChange, object: nil)
        Log.app.info("Additional home saved without rewriting existing homes or travel history")
    }

    private func resolvedCoordinate(for place: GazetteerPlace) -> CLLocationCoordinate2D? {
        if let latitude = place.latitude, let longitude = place.longitude {
            return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
        let iso = place.countryISO2 ?? (place.kind == .country ? place.rawID : nil)
        guard let iso else { return nil }
        CountryGeometryStore.shared.loadIfNeeded()
        CountryGeometryStore.shared.loadAnchorsIfNeeded()
        return CountryGeometryStore.shared.countryAnchors[iso]?.center
    }

    private func removeAdditionalHome() {
        guard let pendingDelete else { return }
        guard let existing = try? profile.decodedAdditionalHomes() else {
            additionalHomesError = true
            self.pendingDelete = nil
            Log.app.error("Additional home removal refused because the existing sidecar did not decode")
            return
        }
        do {
            try profile.replaceAdditionalHomes(existing.filter { $0.id != pendingDelete.id })
        } catch {
            additionalHomesError = true
            self.pendingDelete = nil
            Log.app.error("Additional home removal encoding failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        context.saveLogging()
        self.pendingDelete = nil
        NotificationCenter.default.post(name: .profileDidChange, object: nil)
        Log.app.info("Additional home removed; lived records remain untouched")
    }

    private func clear() {
        profile.homeName = nil
        profile.homeSubtitle = nil
        profile.homeCountryISO2 = nil
        profile.homeRegionCode = nil
        profile.homeLatitude = nil
        profile.homeLongitude = nil
        context.saveLogging()
        NotificationCenter.default.post(name: .profileDidChange, object: nil)
        Log.app.info("Home cleared")
    }
}
