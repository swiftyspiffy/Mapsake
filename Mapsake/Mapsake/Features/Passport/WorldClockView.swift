//
//  WorldClockView.swift
//  Mapsake
//
//  Shared, read-only clock projection used by Atlas Time Zones. IANA time zones come from the
//  bundled GeoNames gazetteer, so clocks are global and DST-correct without geocoding, location
//  permission, or any mutation of PlaceMark records.
//

import Foundation
import CoreLocation
import SwiftUI

struct WorldClockEntry: Identifiable, Sendable {
    /// Present for the user's own saved cities; nil for read-only gazetteer catalog clocks.
    let markID: UUID?
    let gazetteerID: String
    let name: String
    let countryISO2: String
    let timeZone: TimeZone
    let latitude: Double?
    let longitude: Double?

    var id: String { gazetteerID }
}

enum WorldClockEngine {
    static func entries(from marks: [PlaceMark]) -> [WorldClockEntry] {
        var newestByCity: [String: PlaceMark] = [:]
        newestByCity.reserveCapacity(min(marks.count, 1_024))
        var seenObjects = Set<ObjectIdentifier>()
        seenObjects.reserveCapacity(min(marks.count, 1_024))
        let cityKind = PlaceKind.city.rawValue
        let nextStatus = TravelStatus.next.rawValue
        for mark in marks {
            // A repeated reference cannot contain a different visit. Skip it before reading
            // SwiftData fields; keep distinct model instances eligible for newest-visit selection.
            guard seenObjects.insert(ObjectIdentifier(mark)).inserted,
                  mark.kindRaw == cityKind, mark.statusRaw != nextStatus else { continue }
            guard let id = mark.gazetteerID, !id.isEmpty else { continue }
            if let current = newestByCity[id] {
                if mark.updatedAt > current.updatedAt
                    || (mark.updatedAt == current.updatedAt && mark.id != current.id
                        && mark.id.uuidString < current.id.uuidString) {
                    newestByCity[id] = mark
                }
            } else {
                newestByCity[id] = mark
            }
        }
        let timeZones = GazetteerService.shared.timeZoneIdentifiers(
            cityIDs: Array(newestByCity.keys)
        )
        return newestByCity.compactMap { id, mark in
            guard let identifier = timeZones[id], let timeZone = TimeZone(identifier: identifier),
                  let country = mark.countryISO2.map(normalizedISO2), country.count == 2 else {
                return nil
            }
            return WorldClockEntry(markID: mark.id, gazetteerID: id, name: mark.name,
                                   countryISO2: country, timeZone: timeZone,
                                   latitude: mark.latitude, longitude: mark.longitude)
        }.sorted {
            let names = $0.name.localizedCaseInsensitiveCompare($1.name)
            return names == .orderedSame ? $0.gazetteerID < $1.gazetteerID : names == .orderedAscending
        }
    }

    static func timeText(at date: Date, in timeZone: TimeZone, locale: Locale) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute().locale(locale)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    /// Convert bounded or searched offline catalog rows into the same presentation model as the
    /// user's clocks. These rows are never persisted and have no PlaceMark UUID by design.
    static func entries(from cities: [GazetteerClockCity]) -> [WorldClockEntry] {
        cities.compactMap { city in
            guard
                let timeZone = TimeZone(identifier: city.timeZoneIdentifier),
                let country = city.place.countryISO2.map(normalizedISO2), country.count == 2
            else { return nil }
            return WorldClockEntry(
                markID: nil, gazetteerID: city.place.rawID, name: city.place.name,
                countryISO2: country, timeZone: timeZone,
                latitude: city.place.latitude, longitude: city.place.longitude)
        }
    }

    static func dateText(at date: Date, in timeZone: TimeZone, locale: Locale) -> String {
        var target = Calendar(identifier: .gregorian)
        target.timeZone = timeZone
        var local = Calendar(identifier: .gregorian)
        local.timeZone = .current
        let targetParts = target.dateComponents([.era, .year, .month, .day], from: date)
        let localParts = local.dateComponents([.era, .year, .month, .day], from: date)
        if targetParts == localParts { return String(localized: "Today") }

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let targetDay = utc.date(from: targetParts) ?? date
        let localDay = utc.date(from: localParts) ?? date
        let difference = utc.dateComponents([.day], from: localDay, to: targetDay).day
        if difference == 1 { return String(localized: "Tomorrow") }
        if difference == -1 { return String(localized: "Yesterday") }
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
            .locale(locale)
        style.timeZone = timeZone
        return date.formatted(style)
    }
}

nonisolated enum WorldClockLightPhase: Equatable, Sendable {
    case daylight, twilight, night

    static func phase(forSolarElevation elevation: Double) -> Self {
        if elevation >= 0 { return .daylight }
        if elevation >= -6 { return .twilight }
        return .night
    }

    var title: String {
        switch self {
        case .daylight: String(localized: "Daylight")
        case .twilight: String(localized: "Twilight")
        case .night: String(localized: "Night")
        }
    }

    var symbol: String {
        switch self {
        case .daylight: "sun.max.fill"
        case .twilight: "sun.horizon.fill"
        case .night: "moon.stars.fill"
        }
    }
}

nonisolated enum WorldClockMeetingPlanner {
    static let maximumMinutes = 24 * 60
    static let stepMinutes = 5

    static func normalizedMinutes(_ value: Double) -> Int {
        let clamped = min(Double(maximumMinutes), max(Double(-maximumMinutes), value))
        return Int((clamped / Double(stepMinutes)).rounded()) * stepMinutes
    }

    static func date(_ date: Date, offsetMinutes: Int) -> Date {
        date.addingTimeInterval(Double(offsetMinutes) * 60)
    }

    static func label(minutes: Int) -> String {
        guard minutes != 0 else { return String(localized: "Now") }
        let sign = minutes > 0 ? "+" : "−"
        let absolute = abs(minutes)
        let hours = absolute / 60
        let remaining = absolute % 60
        if remaining == 0 { return "\(sign)\(hours)h" }
        if hours == 0 { return "\(sign)\(remaining)m" }
        return "\(sign)\(hours)h \(remaining)m"
    }
}

/// Stable, read-only ordering for the Passport clock wall. Favorites are presentation-only IDs in
/// UserDefaults; this projection never edits the PlaceMark that supplied a clock.
nonisolated enum WorldClockFavorites {
    static let defaultsKey = "worldClock.pinnedCityIDs"
    static let orderDefaultsKey = "worldClock.favoriteOrder"

    static func normalized(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func ordered(
        _ entries: [WorldClockEntry], favoriteIDs: [String], query: String, locale: Locale,
        favoritesOnly: Bool = false, favoriteOrder: WorldClockFavoriteOrder = .pinned,
        at date: Date = .now
    ) -> [WorldClockEntry] {
        let favorites = normalized(favoriteIDs)
        let ranks = Dictionary(uniqueKeysWithValues: favorites.enumerated().map { ($1, $0) })
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.filter { entry in
            if favoritesOnly && ranks[entry.id] == nil { return false }
            guard !needle.isEmpty else { return true }
            return entry.name.localizedCaseInsensitiveContains(needle)
                || (locale.localizedString(forRegionCode: entry.countryISO2) ?? entry.countryISO2)
                    .localizedCaseInsensitiveContains(needle)
        }.sorted { lhs, rhs in
            let lhsRank = ranks[lhs.id]
            let rhsRank = ranks[rhs.id]
            if lhsRank != nil || rhsRank != nil {
                if lhsRank == nil { return false }
                if rhsRank == nil { return true }
                if favoriteOrder == .pinned, lhsRank != rhsRank { return lhsRank! < rhsRank! }
                if favoriteOrder == .westToEast {
                    let lhsOffset = lhs.timeZone.secondsFromGMT(for: date)
                    let rhsOffset = rhs.timeZone.secondsFromGMT(for: date)
                    if lhsOffset != rhsOffset { return lhsOffset < rhsOffset }
                    if lhs.longitude != rhs.longitude {
                        return (lhs.longitude ?? 0) < (rhs.longitude ?? 0)
                    }
                }
            }
            let names = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            return names == .orderedSame ? lhs.id < rhs.id : names == .orderedAscending
        }
    }
}

nonisolated enum WorldClockFavoriteOrder: String, CaseIterable, Identifiable, Sendable {
    case westToEast
    case pinned

    var id: String { rawValue }
    var title: String {
        switch self {
        case .westToEast: String(localized: "West to east")
        case .pinned: String(localized: "Pinned order")
        }
    }
}

struct WorldClockView: View {
    @Environment(MarkController.self) private var marks
    @Environment(AppState.self) private var appState
    @Environment(\.locale) private var locale
    @State private var searchText = ""
    @State private var favoriteIDs = WorldClockFavorites.normalized(
        UserDefaults.standard.stringArray(forKey: WorldClockFavorites.defaultsKey) ?? [])
    @State private var favoritesOnly = false
    @State private var favoriteOrder = WorldClockFavoriteOrder(
        rawValue: UserDefaults.standard.string(forKey: WorldClockFavorites.orderDefaultsKey) ?? ""
    ) ?? .westToEast
    @State private var planningOffsetMinutes = 0.0
    @AppStorage("worldClock.weatherEnabled") private var worldClockWeatherEnabled = false
    @AppStorage("tools.timeControls.translucent") private var translucentTimeControls = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var entries: [WorldClockEntry] {
        WorldClockFavorites.ordered(
            WorldClockEngine.entries(from: marks.marks), favoriteIDs: favoriteIDs,
            query: searchText, locale: locale, favoritesOnly: favoritesOnly,
            favoriteOrder: favoriteOrder,
            at: WorldClockMeetingPlanner.date(
                .now, offsetMinutes: normalizedPlanningMinutes))
    }

    private var home: CLLocation? {
        guard let latitude = marks.profile?.homeLatitude,
              let longitude = marks.profile?.homeLongitude else { return nil }
        return CLLocation(latitude: latitude, longitude: longitude)
    }

    var body: some View {
        Group {
            if entries.isEmpty && searchText.isEmpty && !favoritesOnly {
                ContentUnavailableView {
                    Label("No city clocks yet", systemImage: "globe")
                } description: {
                    Text("Add a city you have visited or lived in to see its local time here.")
                } actions: {
                    NavigationLink("Multi-city Clock") { MultiCityClockToolView() }
                }
            } else if entries.isEmpty && !searchText.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else if entries.isEmpty {
                ContentUnavailableView(
                    "No favorite clocks yet", systemImage: "star",
                    description: Text("Star a city to keep it at the top of your World Clock."))
            } else {
                SwiftUI.TimelineView(.periodic(from: .now, by: 60)) { timeline in
                    let displayDate = timeline.date.addingTimeInterval(
                        Double(normalizedPlanningMinutes) * 60)
                    List {
                        Section {
                            NavigationLink { TravelMeetingPlannerView(cities: plannerCities) } label: {
                                Label("Meeting Planner", systemImage: "person.2.fill")
                            }
                            NavigationLink { MultiCityClockToolView() } label: { Label("Multi-city Clock", systemImage: "clock.fill") }
                        }
                        Section {
                            ForEach(entries) { entry in
                                WorldClockRow(
                                    entry: entry, date: displayDate,
                                    favorite: favoriteIDs.contains(entry.id), locale: locale,
                                    accent: appState.accent, home: home,
                                    showsWeather: appState.weatherInfoEnabled
                                        && worldClockWeatherEnabled
                                        && favoriteIDs.contains(entry.id),
                                    temperatureUnit: appState.weatherTemperatureUnit
                                ) { toggleFavorite(entry.id) }
                            }
                        } footer: {
                            if home == nil {
                                Text("Daylight labels reflect each city’s local sky. Set Home in Profile to also show distance.")
                            } else {
                                Text("Daylight labels reflect each city’s local sky. Distances are measured from Home in Profile.")
                            }
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            WorldClockMeetingPlannerPanel(offsetMinutes: $planningOffsetMinutes)
                .frame(maxWidth: 1000).frame(maxWidth: .infinity)
                .background(translucentTimeControls && !reduceTransparency ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(.regularMaterial))
        }
        .navigationTitle("World Clock")
        #if !os(tvOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .searchable(text: $searchText, prompt: "City or country")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Favorite order", selection: $favoriteOrder) {
                        ForEach(WorldClockFavoriteOrder.allCases) { order in
                            Text(order.title).tag(order)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.left.and.right")
                }
                .accessibilityLabel("Favorite order")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    favoritesOnly.toggle()
                } label: {
                    Image(systemName: favoritesOnly ? "star.fill" : "star")
                }
                .disabled(favoriteIDs.isEmpty)
                .accessibilityLabel(favoritesOnly ? "Show all clocks" : "Show favorite clocks")
            }
        }
        .frameContext("worldClock")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("worldClock.list")
        .onChange(of: favoriteOrder) { _, order in
            UserDefaults.standard.set(order.rawValue, forKey: WorldClockFavorites.orderDefaultsKey)
            ConfigurationSyncSignal.changed()
        }
        .onReceive(NotificationCenter.default.publisher(for: .configurationSyncDidApply)) { _ in
            favoriteIDs = WorldClockFavorites.normalized(
                UserDefaults.standard.stringArray(forKey: WorldClockFavorites.defaultsKey) ?? [])
            favoriteOrder = WorldClockFavoriteOrder(rawValue:
                UserDefaults.standard.string(forKey: WorldClockFavorites.orderDefaultsKey) ?? "") ?? .westToEast
        }
    }

    private func toggleFavorite(_ id: String) {
        if let index = favoriteIDs.firstIndex(of: id) {
            favoriteIDs.remove(at: index)
        } else {
            favoriteIDs.append(id)
        }
        favoriteIDs = WorldClockFavorites.normalized(favoriteIDs)
        UserDefaults.standard.set(favoriteIDs, forKey: WorldClockFavorites.defaultsKey)
        ConfigurationSyncSignal.changed()
    }

    private var normalizedPlanningMinutes: Int {
        WorldClockMeetingPlanner.normalizedMinutes(planningOffsetMinutes)
    }
    private var plannerCities: [TravelToolCity] {
        let favorites = entries.filter { favoriteIDs.contains($0.id) }
        return (favorites.isEmpty ? Array(entries.prefix(12)) : Array(favorites.prefix(12))).compactMap { entry in
            guard let lat = entry.latitude, let lon = entry.longitude else { return nil }
            return TravelToolCity(id: entry.id, name: entry.name, country: entry.countryISO2,
                                  latitude: lat, longitude: lon, timeZone: entry.timeZone)
        }
    }
}

private struct WorldClockMeetingPlannerPanel: View {
    @Binding var offsetMinutes: Double

    private var normalized: Int {
        WorldClockMeetingPlanner.normalizedMinutes(offsetMinutes)
    }

    var body: some View {
        VStack(spacing: 5) {
            HStack {
                Label("Meeting planner", systemImage: "clock.arrow.2.circlepath")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(verbatim: WorldClockMeetingPlanner.label(minutes: normalized))
                    .font(.caption.monospacedDigit().weight(.semibold))
                Button("Now") { offsetMinutes = 0 }
                    .font(.caption)
                    .disabled(normalized == 0)
                    .accessibilityIdentifier("worldClock.timeNow")
            }
            Slider(
                value: $offsetMinutes,
                in: Double(-WorldClockMeetingPlanner.maximumMinutes)...Double(WorldClockMeetingPlanner.maximumMinutes),
                step: Double(WorldClockMeetingPlanner.stepMinutes))
                .accessibilityIdentifier("worldClock.timeSlider")
                .accessibilityLabel("Preview time")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

private struct WorldClockRow: View {
    let entry: WorldClockEntry
    let date: Date
    let favorite: Bool
    let locale: Locale
    let accent: Color
    let home: CLLocation?
    let showsWeather: Bool
    let temperatureUnit: WeatherTemperatureUnit
    let onToggleFavorite: () -> Void
    @State private var weather: CapitalWeatherSnapshot?
    @State private var weatherLoading = false

    private var elevation: Double? {
        guard let latitude = entry.latitude, let longitude = entry.longitude else { return nil }
        return SunPosition.elevation(lat: latitude, lon: longitude, at: date)
    }

    private var backgroundColors: [Color] {
        guard let lightPhase else { return [.clear, .clear] }
        switch lightPhase {
        case .daylight: return [.yellow.opacity(0.20), .cyan.opacity(0.10)]
        case .twilight: return [.orange.opacity(0.20), .purple.opacity(0.14)]
        case .night: return [.indigo.opacity(0.22), .blue.opacity(0.14)]
        }
    }

    private var lightPhase: WorldClockLightPhase? {
        elevation.map(WorldClockLightPhase.phase(forSolarElevation:))
    }

    private var offsetText: String {
        let seconds = entry.timeZone.secondsFromGMT(for: date)
        let sign = seconds < 0 ? "−" : "+"
        let absolute = abs(seconds)
        return String(format: "UTC%@%02d:%02d", sign, absolute / 3_600, (absolute % 3_600) / 60)
    }

    private var coordinateText: String? {
        guard let latitude = entry.latitude, let longitude = entry.longitude else { return nil }
        return String(format: "%.2f°, %.2f°", latitude, longitude)
    }

    private var distanceText: String? {
        guard let home, let latitude = entry.latitude, let longitude = entry.longitude else { return nil }
        let kilometers = home.distance(from: CLLocation(latitude: latitude, longitude: longitude)) / 1_000
        let value = kilometers.formatted(.number.precision(.fractionLength(kilometers < 100 ? 1 : 0)))
        return String(localized: "\(value) km from home")
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: countryFlag(entry.countryISO2)).font(.title2)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: entry.name).font(.headline)
                Text(verbatim: locale.localizedString(forRegionCode: entry.countryISO2)
                     ?? entry.countryISO2)
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Text(verbatim: offsetText)
                    if let coordinateText { Text(verbatim: "• \(coordinateText)") }
                }
                .font(.caption2).foregroundStyle(.secondary)
                if let distanceText {
                    Label(distanceText, systemImage: "house")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if let lightPhase {
                    Label(lightPhase.title, systemImage: lightPhase.symbol)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                NavigationLink {
                    TravelToolPage(title: "Time zone") {
                        Text(verbatim: entry.name).font(.title2.bold())
                        TravelTimeZoneDetails(zone: entry.timeZone, date: date)
                        if let latitude = entry.latitude, let longitude = entry.longitude {
                            NavigationLink {
                                SunMoonToolView(city: TravelToolCity(id: entry.id, name: entry.name,
                                    country: entry.countryISO2, latitude: latitude, longitude: longitude, timeZone: entry.timeZone))
                            } label: { Label("Sun & Moon", systemImage: "sun.horizon") }
                        }
                    }
                } label: { Text("Time zone and daylight").font(.caption) }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(verbatim: WorldClockEngine.timeText(
                    at: date, in: entry.timeZone, locale: locale))
                    .font(.title3.monospacedDigit().weight(.semibold))
                Text(verbatim: WorldClockEngine.dateText(
                    at: date, in: entry.timeZone, locale: locale))
                    .font(.caption).foregroundStyle(.secondary)
                if weatherLoading {
                    ProgressView().controlSize(.mini)
                } else if let weather {
                    Label(
                        WeatherPresentation.temperature(
                            weather.temperatureCelsius, unit: temperatureUnit),
                        systemImage: WeatherPresentation.symbol(for: weather.weatherCode))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            Button(action: onToggleFavorite) {
                Image(systemName: favorite ? "star.fill" : "star")
                    .foregroundStyle(favorite ? accent : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(favorite ? "Unpin city" : "Pin city")
        }
        .padding(.vertical, 5)
        .listRowBackground(LinearGradient(
            colors: backgroundColors, startPoint: .leading, endPoint: .trailing))
        .accessibilityIdentifier("worldClock.city.\(entry.gazetteerID)")
        .task(id: "\(showsWeather)-\(entry.id)") {
            guard showsWeather, let latitude = entry.latitude,
                  let longitude = entry.longitude else {
                weather = nil
                weatherLoading = false
                return
            }
            weatherLoading = true
            weather = try? await WorldClockWeatherCache.shared.current(
                latitude: latitude, longitude: longitude)
            weatherLoading = false
        }
    }
}
