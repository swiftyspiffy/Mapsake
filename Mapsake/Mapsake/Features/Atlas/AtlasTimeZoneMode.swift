//
//  AtlasTimeZoneMode.swift
//  Mapsake
//
//  Read-only Atlas time-zone presentation. User marks are projected into clocks, while the optional
//  all-places scope reads the bundled gazetteer without creating or changing a PlaceMark.
//

import CoreLocation
import OSLog
import SwiftUI
import UIKit

struct AtlasTimeZoneSliceLabel: Identifiable, Sendable {
    let offsetMinutes: Int
    let coordinate: CLLocationCoordinate2D
    let timeText: String
    let offsetText: String

    var id: Int { offsetMinutes }
}

/// A renderer-sized time-zone batch. Zones with the same current clock color can share one
/// MKMultiPolygon without changing the visual result, reducing MapKit's live renderer count from
/// hundreds to at most the 24 local-hour colors in the palette.
struct AtlasTimeZoneOverlayGroup {
    let colorKey: UInt64
    let color: UIColor
    let zones: [TimeZoneGeometry]

    var id: String { String(colorKey, radix: 16) }
    var memberSignature: Int {
        var hasher = Hasher()
        for zone in zones { hasher.combine(zone.id) }
        return hasher.finalize()
    }
}

/// Time-zone labels display minutes, while zone shading changes no more frequently than hourly.
/// Align refreshes to minute boundaries instead of waking and recomputing the entire Atlas every
/// 30 seconds. A small post-boundary allowance avoids formatting the previous minute.
enum AtlasTimeZoneRefreshPolicy {
    static let boundaryAllowance: TimeInterval = 0.05

    static func delayUntilNextMinute(
        after date: Date, calendar: Calendar = .current
    ) -> TimeInterval {
        let minuteStart = calendar.dateInterval(of: .minute, for: date)?.start ?? date
        let next = calendar.date(byAdding: .minute, value: 1, to: minuteStart)
            ?? date.addingTimeInterval(60)
        return max(1, next.timeIntervalSince(date) + boundaryAllowance)
    }
}

enum AtlasTimeZoneEngine {
    // MapKit continuously reclusters these during idle motion, pan, and zoom. Keep the world-map
    // density bounded while search, paging, and country drill-down retain all 234,000+ cities.
    // Sixty-four cities plus the live UTC-offset slices already fill a phone-sized world map.
    // The browser/search retain the complete catalog; bounding only the live MapKit annotation
    // tree prevents the repeated accessibility/layout hitches measured with worldwide mode on.
    nonisolated static let maximumMapCityPins = 64
    nonisolated static let maximumSearchResults = 100
    nonisolated static let countryPageSize = 250

    static func visitedCountryCodes(from marks: [PlaceMark]) -> Set<String> {
        Set(marks.compactMap { mark in
            guard mark.status != .next, let code = mark.countryISO2.map(normalizedISO2),
                  code.count == 2 else { return nil }
            return code
        })
    }

    static func filter(_ entries: [WorldClockEntry], query: String,
                       locale: Locale) -> [WorldClockEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return entries }
        return entries.filter {
            $0.name.localizedCaseInsensitiveContains(needle)
                || (locale.localizedString(forRegionCode: $0.countryISO2) ?? "")
                    .localizedCaseInsensitiveContains(needle)
        }
    }

    /// Search the bundled catalog while also honoring localized country names. The SQLite source
    /// stores English country names, so a German search such as "Deutschland" is supplemented with
    /// the most populous cities from the matching country. Results stay bounded and read-only.
    nonisolated static func searchCatalog(
        _ query: String, localeIdentifier: String, limit: Int = maximumSearchResults
    ) -> [GazetteerClockCity] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, limit > 0 else { return [] }
        let gazetteer = GazetteerService.shared
        var rows = gazetteer.searchClockCities(needle, limit: limit)
        guard needle.count >= 3 else { return rows }

        let locale = Locale(identifier: localeIdentifier)
        let matches = gazetteer.countries().compactMap { country
            -> (country: GazetteerPlace, rank: Int)? in
            let code = normalizedISO2(country.rawID)
            let name = locale.localizedString(forRegionCode: code) ?? country.name
            let rank: Int
            if name.compare(needle, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
                rank = 0
            } else if name.range(
                of: needle, options: [.caseInsensitive, .diacriticInsensitive, .anchored]
            ) != nil {
                rank = 1
            } else if name.range(
                of: needle, options: [.caseInsensitive, .diacriticInsensitive]
            ) != nil {
                rank = 2
            } else {
                return nil
            }
            return (country, rank)
        }
        .sorted {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            return $0.country.name.localizedCaseInsensitiveCompare($1.country.name) == .orderedAscending
        }
        .prefix(4)

        for match in matches {
            rows.append(contentsOf: gazetteer.clockCities(
                inCountry: match.country.rawID, limit: limit))
        }
        var seen = Set<String>()
        return rows.filter { seen.insert($0.place.rawID).inserted }
            .sorted {
                if $0.population != $1.population { return $0.population > $1.population }
                let names = $0.place.name.localizedCaseInsensitiveCompare($1.place.name)
                return names == .orderedSame
                    ? $0.place.rawID < $1.place.rawID : names == .orderedAscending
            }
            .prefix(limit)
            .map { $0 }
    }

    static func mapPins(from entries: [WorldClockEntry], selectedCityID: String?)
        -> [AtlasClockCityPin] {
        entries.lazy.compactMap { entry -> AtlasClockCityPin? in
            guard let latitude = entry.latitude, let longitude = entry.longitude,
                  (-90...90).contains(latitude), (-180...180).contains(longitude) else {
                return nil
            }
            return AtlasClockCityPin(
                id: entry.id,
                coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                name: entry.name,
                selected: entry.id == selectedCityID)
        }
        .prefix(maximumMapCityPins)
        .map { $0 }
    }

    /// Keep a city chosen on the map in the lazy clock list's first materialized window. This is a
    /// presentation-only reorder: catalog contents and the user's saved places are never changed.
    static func prioritizing(_ selectedCityID: String?, in entries: [WorldClockEntry])
        -> [WorldClockEntry] {
        guard let selectedCityID,
              let index = entries.firstIndex(where: { $0.id == selectedCityID }),
              index != entries.startIndex else { return entries }
        var prioritized = entries
        prioritized.insert(prioritized.remove(at: index), at: prioritized.startIndex)
        return prioritized
    }

    static func colors(zones: [TimeZoneGeometry], at date: Date,
                       useStandardTime: Bool = false, selectedOffsetMinutes: Int? = nil) -> [String: UIColor] {
        let presentation = WorldTimeZoneMapEngine.presentation(entries: [], zones: zones, at: date)
        return Dictionary(uniqueKeysWithValues: zones.compactMap { zone in
            guard let phase = presentation.zonePhases[zone.id],
                  let hour = presentation.zoneLocalHours[zone.id],
                  let timeZone = TimeZone(identifier: zone.id) else { return nil }
            let offset = colorOffsetMinutes(at: date, in: timeZone, useStandardTime: useStandardTime)
            let color = WorldTimeZonePalette.uiColor(forLocalHour: hour, offsetMinutes: offset, phase: phase)
            guard let selectedOffsetMinutes else { return (zone.id, color) }
            return (zone.id, color.withAlphaComponent(matchesOffset(zone.id,
                offsetMinutes: selectedOffsetMinutes, at: date,
                useStandardTime: useStandardTime) ? 0.9 : 0.12))
        })
    }

    static func matchesOffset(_ identifier: String, offsetMinutes: Int, at date: Date,
                              useStandardTime: Bool = false) -> Bool {
        guard let zone = TimeZone(identifier: identifier) else { return false }
        return colorOffsetMinutes(at: date, in: zone, useStandardTime: useStandardTime) == offsetMinutes
    }

    static func orderedClocks(_ entries: [WorldClockEntry], favorites: [String],
                              favoritesFirst: Bool, selectedCityID: String?, locale: Locale) -> [WorldClockEntry] {
        Log.measure("atlas.favoriteClocks") {
            let sorted = WorldClockFavorites.ordered(entries, favoriteIDs: favoritesFirst ? favorites : [],
                                                    query: "", locale: locale)
            return prioritizing(selectedCityID, in: sorted)
        }
    }

    static func colorOffsetMinutes(at date: Date, in timeZone: TimeZone,
                                   useStandardTime: Bool) -> Int {
        let current = timeZone.secondsFromGMT(for: date)
        let daylight = useStandardTime ? Int(timeZone.daylightSavingTimeOffset(for: date)) : 0
        return (current - daylight) / 60
    }

    /// Batch geometries that have an identical rendered color. The stable zone ordering makes a
    /// changed local hour detectable so MapKit rebuilds the affected batch instead of displaying
    /// stale geometry after a clock boundary.
    static func overlayGroups(zones: [TimeZoneGeometry], colors: [String: UIColor])
        -> [AtlasTimeZoneOverlayGroup] {
        var grouped: [UInt64: (color: UIColor, zones: [TimeZoneGeometry])] = [:]
        for zone in zones {
            guard let color = colors[zone.id] else { continue }
            let key = colorKey(color)
            if grouped[key] == nil { grouped[key] = (color, []) }
            grouped[key]?.zones.append(zone)
        }
        return grouped.map { key, value in
            AtlasTimeZoneOverlayGroup(
                colorKey: key,
                color: value.color,
                zones: value.zones.sorted { $0.id < $1.id })
        }
        .sorted { $0.colorKey < $1.colorKey }
    }

    private static func colorKey(_ color: UIColor) -> UInt64 {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func channel(_ value: CGFloat) -> UInt64 {
            UInt64((max(0, min(1, value)) * 65_535).rounded())
        }
        return channel(red) << 48 | channel(green) << 32 | channel(blue) << 16 | channel(alpha)
    }

    /// One readable clock label per distinct current UTC offset represented by the bundled
    /// geometry. The largest polygon for each offset supplies a stable on-map anchor, avoiding
    /// hundreds of duplicate IANA-zone labels while retaining half- and quarter-hour slices.
    static func sliceLabels(zones: [TimeZoneGeometry], at date: Date, locale: Locale)
        -> [AtlasTimeZoneSliceLabel] {
        struct Candidate {
            let timeZone: TimeZone
            let coordinate: CLLocationCoordinate2D
            let area: Double
        }
        var candidates: [Int: Candidate] = [:]
        for zone in zones {
            guard let timeZone = TimeZone(identifier: zone.id) else { continue }
            let offset = WorldTimeZoneMapEngine.offsetMinutes(at: date, in: timeZone)
            for ring in zone.rings {
                guard let anchor = polygonAnchor(ring) else { continue }
                if anchor.area > (candidates[offset]?.area ?? -.infinity) {
                    candidates[offset] = Candidate(
                        timeZone: timeZone,
                        coordinate: anchor.coordinate,
                        area: anchor.area)
                }
            }
        }
        return candidates.map { offset, candidate in
            AtlasTimeZoneSliceLabel(
                offsetMinutes: offset,
                coordinate: candidate.coordinate,
                timeText: WorldClockEngine.timeText(
                    at: date, in: candidate.timeZone, locale: locale),
                offsetText: offsetText(minutes: offset))
        }
        .sorted { $0.offsetMinutes < $1.offsetMinutes }
    }

    static func offsetText(minutes: Int) -> String {
        guard minutes != 0 else { return "UTC" }
        let absolute = abs(minutes)
        let hours = absolute / 60
        let remainder = absolute % 60
        let sign = minutes < 0 ? "-" : "+"
        return remainder == 0
            ? "UTC\(sign)\(hours)"
            : "UTC\(sign)\(hours):\(String(format: "%02d", remainder))"
    }

    private static func polygonAnchor(_ ring: [CLLocationCoordinate2D])
        -> (coordinate: CLLocationCoordinate2D, area: Double)? {
        guard ring.count > 2 else { return nil }
        var twiceSignedArea = 0.0
        var longitudeMoment = 0.0
        var latitudeMoment = 0.0
        var previous = ring[ring.count - 1]
        for current in ring {
            let cross = previous.longitude * current.latitude
                - current.longitude * previous.latitude
            twiceSignedArea += cross
            longitudeMoment += (previous.longitude + current.longitude) * cross
            latitudeMoment += (previous.latitude + current.latitude) * cross
            previous = current
        }
        let area = abs(twiceSignedArea) / 2
        let coordinate: CLLocationCoordinate2D
        if abs(twiceSignedArea) > 0.000_001 {
            coordinate = CLLocationCoordinate2D(
                latitude: latitudeMoment / (3 * twiceSignedArea),
                longitude: longitudeMoment / (3 * twiceSignedArea))
        } else {
            coordinate = CLLocationCoordinate2D(
                latitude: ring.map(\.latitude).reduce(0, +) / Double(ring.count),
                longitude: ring.map(\.longitude).reduce(0, +) / Double(ring.count))
        }
        guard coordinate.latitude.isFinite, coordinate.longitude.isFinite,
              (-90...90).contains(coordinate.latitude),
              (-180...180).contains(coordinate.longitude) else { return nil }
        return (coordinate, area)
    }
}

struct AtlasTimeZoneHeader: View {
    @Binding var query: String
    @Binding var selectedCityID: String?
    @Binding var showAllPlaces: Bool
    @Binding var standardColors: Bool
    var selectedOffset: Int? = nil
    var dismissSearchToken: Int = 0
    @AppStorage("worldClock.atlasFavoritesFirst") private var favoritesFirst = true
    @State private var favoriteIDs = UserDefaults.standard.stringArray(forKey: WorldClockFavorites.defaultsKey) ?? []
    @FocusState private var searchFocused: Bool
    let entries: [WorldClockEntry]
    let date: Date
    let loading: Bool
    let locale: Locale
    let accent: Color
    let onBrowse: () -> Void

    private var displayedEntries: [WorldClockEntry] {
        AtlasTimeZoneEngine.orderedClocks(entries, favorites: favoriteIDs, favoritesFirst: favoritesFirst,
                                          selectedCityID: selectedCityID, locale: locale)
    }

    var body: some View {
        // A selected clock previously repeated the same localized sort five times per render.
        // Share this render's immutable result without retaining stale catalog/favorite state.
        let ordered = displayedEntries
        let selectedEntry = ordered.first?.id == selectedCityID ? ordered.first : nil
        let remainingEntries = selectedEntry == nil ? ordered[...] : ordered.dropFirst()
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("City or country", text: $query)
                        .focused($searchFocused)
                        .submitLabel(.done)
                        .onSubmit { searchFocused = false }
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("atlas.timeZone.search")
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(.ultraThinMaterial, in: Capsule())

                Menu {
                    Toggle("Use standard-time colors", isOn: $standardColors)
                    Toggle("Favorite cities first", isOn: $favoritesFirst)
                } label: {
                    Image(systemName: "paintpalette")
                        .frame(width: 40, height: 40)
                        .background(.ultraThinMaterial, in: Circle())
                }
                // Root uses a switch style for forms. Native menus need their own automatic
                // checkmark presentation; inheriting that style creates disabled phantom rows.
                .toggleStyle(.automatic)
                .accessibilityLabel("Time zone options")
                .accessibilityIdentifier("atlas.timeZone.options")

                Button { searchFocused = false; showAllPlaces.toggle() } label: {
                    Image(systemName: showAllPlaces ? "globe.americas.fill" : "person.crop.circle")
                        .frame(width: 40, height: 40)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(
                    showAllPlaces ? Text("Showing all cities") : Text("Showing your cities"))
                .accessibilityIdentifier("atlas.timeZone.scope")

                Button { searchFocused = false; onBrowse() } label: {
                    Image(systemName: "list.bullet.rectangle.portrait.fill")
                        .frame(width: 40, height: 40)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Browse time-zone countries and cities")
                .accessibilityIdentifier("atlas.timeZone.browse")
            }

            if loading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading city clocks").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 4)
            } else if entries.isEmpty {
                HStack {
                    Text(query.isEmpty
                         ? String(localized: "Add a visited or lived city, or show all cities.")
                         : String(localized: "No matching city clocks"))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 4)
            } else {
                HStack(spacing: 8) {
                    // Keep the map-selected clock eagerly anchored while the rest of the bounded
                    // catalog remains lazy. This makes every map tap deterministic without paying
                    // the render/accessibility cost of materializing all 100 clock cards.
                    if let selectedEntry {
                        clockButton(selectedEntry)
                            .id(selectedEntry.id)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 8) {
                            ForEach(remainingEntries) { entry in
                                clockButton(entry)
                                    .id(entry.id)
                            }
                        }
                        .padding(.horizontal, 2)
                    }
                }
                .frame(height: 70)
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: 720)
        .onChange(of: dismissSearchToken) { _, _ in searchFocused = false }
        .onChange(of: selectedOffset) { _, _ in searchFocused = false }
        .onChange(of: standardColors) { _, _ in searchFocused = false }
        .onChange(of: favoritesFirst) { _, _ in ConfigurationSyncSignal.changed() }
        .onReceive(NotificationCenter.default.publisher(for: .configurationSyncDidApply)) { _ in
            favoriteIDs = UserDefaults.standard.stringArray(forKey: WorldClockFavorites.defaultsKey) ?? []
        }
        .onReceive(NotificationCenter.default.publisher(for: .configurationSyncLocalDataDidChange)) { _ in
            favoriteIDs = UserDefaults.standard.stringArray(forKey: WorldClockFavorites.defaultsKey) ?? []
        }
    }

    private func clockButton(_ entry: WorldClockEntry) -> some View {
        let selected = selectedCityID == entry.id
        return Button { searchFocused = false; selectedCityID = entry.id } label: {
            AtlasTimeZoneCompactCard(
                entry: entry, date: date, selected: selected,
                locale: locale, accent: accent)
        }
        .buttonStyle(.plain)
        .accessibilityValue(selected ? "Selected" : "Not selected")
        .accessibilityIdentifier("atlas.timeZone.card.\(entry.id)")
    }
}

private struct AtlasTimeZoneCompactCard: View {
    let entry: WorldClockEntry
    let date: Date
    let selected: Bool
    let locale: Locale
    let accent: Color

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: countryFlag(entry.countryISO2)).font(.title3)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: entry.name).font(.caption.weight(.semibold)).lineLimit(1)
                Text(verbatim: WorldClockEngine.timeText(at: date, in: entry.timeZone, locale: locale))
                    .font(.subheadline.monospacedDigit().weight(.bold))
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 158, height: 60, alignment: .leading)
        .background(selected ? accent.opacity(0.22) : Color.secondary.opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(selected ? accent : .clear, lineWidth: 1.5)
        }
    }
}

struct AtlasTimeZoneBrowser: View {
    private enum Tab: String, CaseIterable, Identifiable {
        case countries
        case cities
        var id: Self { self }
        var title: LocalizedStringKey { self == .countries ? "Countries" : "Cities" }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Binding var showAllPlaces: Bool
    let userEntries: [WorldClockEntry]
    let userCountryCodes: Set<String>
    @State private var tab = Tab.countries
    @State private var query = ""
    @State private var allCountries: [GazetteerPlace] = []
    @State private var allCityEntries: [WorldClockEntry] = []
    @State private var allCityTotal = 0
    @State private var date = Date()
    @State private var loading = false

    private var countries: [GazetteerPlace] {
        let values: [GazetteerPlace]
        if showAllPlaces {
            values = allCountries
        } else {
            values = userCountryCodes.compactMap { GazetteerService.shared.country(iso2: $0) }
        }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return values.filter { country in
            needle.isEmpty || countryName(country).localizedCaseInsensitiveContains(needle)
        }.sorted { countryName($0).localizedCaseInsensitiveCompare(countryName($1)) == .orderedAscending }
    }

    private var cityEntries: [WorldClockEntry] {
        if showAllPlaces { return allCityEntries }
        return AtlasTimeZoneEngine.filter(userEntries, query: query, locale: locale)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Places", selection: $tab) {
                    ForEach(Tab.allCases) { tab in Text(tab.title).tag(tab) }
                }
                .pickerStyle(.segmented)
                .padding()
                .accessibilityIdentifier("atlas.timeZone.browser.tabs")

                Toggle(isOn: $showAllPlaces) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show all countries and cities")
                        Text("Search all 234,000+ offline cities; the map shows up to 100 at once.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 8)
                .accessibilityIdentifier("atlas.timeZone.browser.showAll")

                if loading && (tab != .cities || cityEntries.isEmpty) {
                    ProgressView("Loading city clocks").frame(maxHeight: .infinity)
                } else if tab == .countries {
                    List(countries) { country in
                        NavigationLink(value: country) {
                            HStack(spacing: 12) {
                                Text(verbatim: countryFlag(country.rawID)).font(.title2)
                                Text(verbatim: countryName(country)).font(.headline)
                            }
                        }
                        .accessibilityIdentifier("atlas.timeZone.country.\(country.rawID)")
                    }
                    .accessibilityIdentifier("atlas.timeZone.countries")
                } else if cityEntries.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    List {
                        ForEach(cityEntries) { entry in
                            AtlasTimeZoneListRow(entry: entry, date: date, locale: locale)
                        }
                        if showAllPlaces && query.isEmpty
                            && allCityEntries.count < allCityTotal {
                            Button {
                                Task { await loadNextCityPage() }
                            } label: {
                                HStack {
                                    Spacer()
                                    if loading { ProgressView().controlSize(.small) }
                                    Text("Load more cities")
                                    Spacer()
                                }
                            }
                            .disabled(loading)
                            .accessibilityIdentifier("atlas.timeZone.cities.loadMore")
                        }
                    }
                    .accessibilityIdentifier("atlas.timeZone.cities")
                }
            }
            .navigationTitle("Time Zones")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $query,
                prompt: Text(tab == .countries
                             ? String(localized: "Country")
                             : String(localized: "City or country")))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .navigationDestination(for: GazetteerPlace.self) { country in
                AtlasTimeZoneCountryView(
                    country: country, showAllPlaces: showAllPlaces,
                    userEntries: userEntries)
            }
            .task { await loadCountries() }
            .task(id: CityLoadKey(tab: tab, showAll: showAllPlaces, query: query)) {
                await loadCitiesIfNeeded()
            }
            .task {
                while !Task.isCancelled {
                    let delay = AtlasTimeZoneRefreshPolicy.delayUntilNextMinute(after: date)
                    try? await Task.sleep(for: .seconds(delay))
                    guard !Task.isCancelled else { return }
                    date = .now
                }
            }
        }
    }

    private func countryName(_ country: GazetteerPlace) -> String {
        locale.localizedString(forRegionCode: normalizedISO2(country.rawID)) ?? country.name
    }

    private func loadCountries() async {
        let loaded = await Task.detached(priority: .utility) {
            GazetteerService.shared.countries()
        }.value
        allCountries = loaded
    }

    private func loadCitiesIfNeeded() async {
        guard tab == .cities, showAllPlaces else {
            loading = false
            allCityEntries = []
            allCityTotal = 0
            return
        }
        loading = true
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let localeIdentifier = locale.identifier
        if !needle.isEmpty {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
        }
        let result = await Task.detached(priority: .userInitiated) { () -> ([GazetteerClockCity], Int) in
            if needle.isEmpty {
                return (
                    GazetteerService.shared.clockCities(
                        limit: AtlasTimeZoneEngine.countryPageSize),
                    GazetteerService.shared.clockCityCount()
                )
            } else {
                return (
                    AtlasTimeZoneEngine.searchCatalog(
                        needle, localeIdentifier: localeIdentifier),
                    0
                )
            }
        }.value
        guard !Task.isCancelled else { return }
        allCityEntries = WorldClockEngine.entries(from: result.0)
        allCityTotal = result.1
        loading = false
    }

    private func loadNextCityPage() async {
        guard !loading, query.isEmpty, allCityEntries.count < allCityTotal else { return }
        loading = true
        let offset = allCityEntries.count
        let pageSize = AtlasTimeZoneEngine.countryPageSize
        let rows = await Task.detached(priority: .userInitiated) {
            GazetteerService.shared.clockCities(limit: pageSize, offset: offset)
        }.value
        allCityEntries.append(contentsOf: WorldClockEngine.entries(from: rows))
        loading = false
    }

    private struct CityLoadKey: Hashable {
        let tab: Tab
        let showAll: Bool
        let query: String
    }
}

private struct AtlasTimeZoneCountryView: View {
    let country: GazetteerPlace
    let showAllPlaces: Bool
    let userEntries: [WorldClockEntry]
    @Environment(\.locale) private var locale
    @State private var query = ""
    @State private var allEntries: [WorldClockEntry] = []
    @State private var total = 0
    @State private var date = Date()
    @State private var loading = false

    private var countryCode: String { normalizedISO2(country.rawID) }
    private var displayed: [WorldClockEntry] {
        if showAllPlaces { return allEntries }
        return AtlasTimeZoneEngine.filter(
            userEntries.filter { $0.countryISO2 == countryCode }, query: query, locale: locale)
    }

    var body: some View {
        Group {
            if loading && displayed.isEmpty {
                ProgressView("Loading city clocks")
            } else if displayed.isEmpty {
                ContentUnavailableView(
                    "No city clocks here",
                    systemImage: "clock",
                    description: Text(showAllPlaces
                                      ? String(localized: "Try another city search.")
                                      : String(localized: "Add a visited or lived city in this country to see its time.")))
            } else {
                List {
                    ForEach(displayed) { entry in
                        AtlasTimeZoneListRow(entry: entry, date: date, locale: locale)
                    }
                    if showAllPlaces && query.isEmpty && allEntries.count < total {
                        Button {
                            Task { await loadNextPage() }
                        } label: {
                            HStack {
                                Spacer()
                                if loading { ProgressView().controlSize(.small) }
                                Text("Load more cities")
                                Spacer()
                            }
                        }
                        .disabled(loading)
                        .accessibilityIdentifier("atlas.timeZone.country.loadMore")
                    }
                }
            }
        }
        .navigationTitle(Text(verbatim: "\(countryFlag(countryCode)) \(countryName)"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "City")
        .task(id: query) { await reload() }
        .task {
            while !Task.isCancelled {
                let delay = AtlasTimeZoneRefreshPolicy.delayUntilNextMinute(after: date)
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                date = .now
            }
        }
    }

    private var countryName: String {
        locale.localizedString(forRegionCode: countryCode) ?? country.name
    }

    private func reload() async {
        guard showAllPlaces else { return }
        loading = true
        Log.atlas.info("Loading Atlas time-zone country cities")
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let countryCode = countryCode
        let pageSize = AtlasTimeZoneEngine.countryPageSize
        if !needle.isEmpty {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
        }
        let result = await Task.detached(priority: .userInitiated) { () -> ([GazetteerClockCity], Int) in
            if needle.isEmpty {
                return (
                    GazetteerService.shared.clockCities(
                        inCountry: countryCode,
                        limit: pageSize),
                    GazetteerService.shared.clockCityCount(inCountry: countryCode)
                )
            }
            return (
                GazetteerService.shared.searchClockCities(
                    needle, inCountry: countryCode, limit: 250), 0
            )
        }.value
        guard !Task.isCancelled else { return }
        allEntries = WorldClockEngine.entries(from: result.0)
        total = result.1
        loading = false
        Log.atlas.info("Loaded \(self.allEntries.count, privacy: .public) Atlas time-zone country cities")
    }

    private func loadNextPage() async {
        guard !loading else { return }
        loading = true
        let offset = allEntries.count
        let countryCode = countryCode
        let pageSize = AtlasTimeZoneEngine.countryPageSize
        let rows = await Task.detached(priority: .userInitiated) {
            GazetteerService.shared.clockCities(
                inCountry: countryCode,
                limit: pageSize,
                offset: offset)
        }.value
        allEntries.append(contentsOf: WorldClockEngine.entries(from: rows))
        loading = false
        Log.atlas.info("Loaded \(self.allEntries.count, privacy: .public) total Atlas time-zone country cities")
    }
}

private struct AtlasTimeZoneListRow: View {
    let entry: WorldClockEntry
    let date: Date
    let locale: Locale

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: countryFlag(entry.countryISO2)).font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry.name).font(.headline)
                Text(verbatim: locale.localizedString(forRegionCode: entry.countryISO2)
                     ?? entry.countryISO2)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(verbatim: WorldClockEngine.timeText(at: date, in: entry.timeZone, locale: locale))
                    .font(.title3.monospacedDigit().weight(.semibold))
                Text(verbatim: WorldClockEngine.dateText(at: date, in: entry.timeZone, locale: locale))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("atlas.timeZone.city.\(entry.id)")
    }
}
