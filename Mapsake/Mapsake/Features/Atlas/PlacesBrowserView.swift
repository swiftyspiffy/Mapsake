//
//  PlacesBrowserView.swift
//  Mapsake
//
//  Tap a count on the Atlas summary tray (Countries / Regions / Cities / Airports) and this opens:
//  every place of that kind in the chosen lens, each row showing what we know about it (the photos
//  behind it, days spent, and how it was added). A kind switcher at the top moves between the four
//  without closing. Tapping a row pushes PlaceStoryView. Presented as a sheet from Atlas with its
//  own NavigationStack, so drilling into a place (or a country's contained places) pushes cleanly.
//
//  This file also holds the small shared pieces (PlaceRow, InfoChip, StatTile, PlacesDateRange) the
//  detail screen reuses, so the two stay visually consistent.
//

import SwiftUI
import OSLog

/// What the Atlas tray asks the browser to open: a place kind, scoped to a lens.
struct PlacesTarget: Identifiable {
    let id = UUID()
    let kind: PlaceKind
    let status: TravelStatus
}

/// A navigation step inside the browser: a concrete mark (region / city / airport), or a country
/// (which aggregates several marks and need not have a country-kind mark of its own).
enum PlacesNav: Hashable {
    case mark(PlaceMark)
    case country(iso2: String, status: TravelStatus)
}

/// How the list is ordered. Default is alphabetical (A to Z); the rest surface the photo / days / recency angles.
private enum PlaceSort: String, CaseIterable, Identifiable {
    case name, days, photos, recent
    var id: String { rawValue }
    var label: String {
        switch self {
        case .name: String(localized: "Name (A to Z)")
        case .days: String(localized: "Most days")
        case .photos: String(localized: "Most photos")
        case .recent: String(localized: "Most recent")
        }
    }
}

struct PlacesBrowserView: View {
    let initialKind: PlaceKind
    let status: TravelStatus

    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.dismiss) private var dismiss

    @State private var kind: PlaceKind
    @State private var query = ""
    @State private var sort: PlaceSort = .name
    @State private var showPlaceInfoPrompt = false
    @State private var showAdd = false
    @State private var showCountSettings = false
    @State private var countedOnly = false
    @State private var explanation: MetricExplanation?
    /// Country aggregation cached per data change (rebuilt on appear + when marks change), so
    /// typing in search only filters + sorts instead of re-walking every presence day.
    @State private var cachedCountryEntries: [CountryInventoryEntry] = []
    @State private var hasLoadedVisitPresentation = false
    @State private var savedTrips = SavedTripStore.shared
    @State private var cachedTripVisits: [UUID: [SavedTripVisitProjection.Visit]] = [:]

    init(initialKind: PlaceKind, status: TravelStatus) {
        self.initialKind = initialKind
        self.status = status
        _kind = State(initialValue: initialKind)
    }

    private var accent: Color { appState.accent(for: status) }

    // Per-lens full phrases (not a generic "Your %@ places") so each language reads grammatically.
    private var placesTitle: LocalizedStringKey {
        switch status {
        case .visited: "Your visited places"
        case .lived: "Your lived places"
        case .next: "Your next places"
        }
    }
    private var emptyMapHint: LocalizedStringKey {
        switch status {
        case .visited: "Mark some places in your visited map and they'll appear here."
        case .lived: "Mark some places in your lived map and they'll appear here."
        case .next: "Mark some places in your next map and they'll appear here."
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    #if os(iOS) && !APPCLIP
                    if status == .lived {
                        NavigationLink { LivedCalendar() } label: {
                            Label("Lived calendar", systemImage: "calendar").frame(maxWidth: .infinity)
                        }.buttonStyle(.bordered).tint(accent)
                    } else if status == .next {
                        NavigationLink { DestinationLists() } label: {
                            Label("Destination lists", systemImage: "list.bullet").frame(maxWidth: .infinity)
                        }.buttonStyle(.bordered)
                    }
                    #endif
                    KindPicker(kind: $kind, accent: accent)
                    if kind == .country { countryControls }
                    sortBar
                    content
                }
                .padding()
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background)
            .frameContext("places")
            .navigationTitle(placesTitle)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search places")
            .toolbar {
                if status == .next {
                    ToolbarItem(placement: .primaryAction) {
                        NavigationLink { TripPlansView() } label: { Label("Next trips", systemImage: "calendar.badge.plus") }
                            .accessibilityIdentifier("places.tripPlans")
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.subheadline.weight(.semibold)) }
                        .accessibilityLabel("Close")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // Add a place by hand, in the lens this list is showing.
                    Button { appState.currentStatus = status; showAdd = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add a place")
                }
            }
            .sheet(isPresented: $showAdd) {
                ManualAddSheet().environment(appState).environment(marks)
            }
            .sheet(isPresented: $showCountSettings) {
                NavigationStack {
                    CountryCountView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showCountSettings = false }
                            }
                        }
                }
                .environment(appState)
            }
            .sheet(item: $explanation) { MetricExplanationView(explanation: $0).environment(marks).environment(appState) }
            .navigationDestination(for: PlacesNav.self) { nav in
                switch nav {
                case .mark(let m): PlaceStoryView(mark: m, status: m.status)
                case .country(let iso, let s): PlaceStoryView(countryISO2: iso, status: s)
                }
            }
            .onAppear {
                Log.atlas.info("Places browser opened: \(kind.rawValue, privacy: .public) / \(status.rawValue, privacy: .public)")
                if !appState.wikiInfoAsked || !appState.oecInfoAsked || !appState.weatherInfoAsked {
                    showPlaceInfoPrompt = true
                }
                if !hasLoadedVisitPresentation { refreshVisitPresentation() }
            }
            .onChange(of: marks.revision) { _, _ in refreshVisitPresentation() }
            .onChange(of: savedTrips.trips) { _, _ in refreshVisitPresentation() }
            .sheet(isPresented: $showPlaceInfoPrompt) {
                PlaceInfoPermissionSheet(
                    accent: accent,
                    originalWikipedia: appState.wikiInfoEnabled,
                    originalOEC: appState.oecInfoEnabled,
                    originalWeather: appState.weatherInfoEnabled,
                    originalCurrency: appState.currencyRatesEnabled,
                    wikipediaEnabled: appState.wikiInfoAsked ? appState.wikiInfoEnabled : true,
                    oecEnabled: appState.oecInfoAsked ? appState.oecInfoEnabled : true,
                    weatherEnabled: appState.weatherInfoAsked ? appState.weatherInfoEnabled : false,
                    currencyEnabled: appState.currencyRatesEnabled
                ) { wikipediaEnabled, oecEnabled, weatherEnabled, currencyEnabled in
                    appState.wikiInfoEnabled = wikipediaEnabled
                    appState.wikiInfoAsked = true
                    appState.oecInfoEnabled = oecEnabled
                    appState.oecInfoAsked = true
                    appState.weatherInfoEnabled = weatherEnabled
                    appState.weatherInfoAsked = true
                    appState.currencyRatesEnabled = currencyEnabled
                    appState.currencyRatesAsked = true
                    // This sheet already presents the weather choice. Retire the dedicated
                    // country prompt for fresh 1.11.3 installs so one consent is never asked twice.
                    // Existing 1.11.2 users have not written this versioned marker and still receive
                    // the new contextual offer once when they next open country details.
                    appState.weatherAutoPromptVersion = CapitalWeatherPromptPolicy.currentVersion
                    Log.atlas.info("Online place info: Wikipedia=\(wikipediaEnabled, privacy: .public), OEC=\(oecEnabled, privacy: .public), weather=\(weatherEnabled, privacy: .public)")
                }
            }
            .onChange(of: kind) { _, k in Log.atlas.debug("Places browser kind → \(k.rawValue, privacy: .public)") }
        }
    }

    private var countryControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Countries & Territories").font(.headline)
            Text("\(cachedCountryEntries.count) recorded · \(countedCountryEntries.count) included in totals")
                .font(.subheadline).foregroundStyle(.secondary)
                .accessibilityIdentifier("places.countrySummary")
            Picker("Countries & Territories", selection: $countedOnly) {
                Text("All recorded").tag(false)
                Text("Counted only").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("places.countryFilter")
            Button { showCountSettings = true } label: {
                Label("Country count", systemImage: "slider.horizontal.3")
                    .frame(minHeight: 44)
            }
            .accessibilityIdentifier("places.countSettings")
            Button {
                let recorded = Set(cachedCountryEntries.map(\.iso2))
                explanation = MetricExplanationProjection.countries(recorded: recorded, visible: recorded,
                    denominator: appState.worldDenominator, mode: appState.countMode,
                    overrides: appState.countryCountOverrides, scope: status.title, status: status)
            } label: { Label("Explain this number", systemImage: "info.circle").frame(minHeight: 44) }
            .accessibilityIdentifier("places.explainCount")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A visible sort control sitting just under the search field: a menu of orderings (alphabetical
    /// by default, plus most days / photos / recent), so the list order is obvious and one tap away.
    private var sortBar: some View {
        HStack(spacing: 6) {
            Spacer()
            Menu {
                Picker("Sort by", selection: $sort) {
                    ForEach(PlaceSort.allCases) { Label($0.label, systemImage: "").tag($0) }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up.arrow.down")
                    Text("Sort: \(sort.label)")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(accent.opacity(0.12), in: Capsule())
            }
            .mapsakeSensoryFeedback(.selection, trigger: sort)
        }
    }

    @ViewBuilder
    private var content: some View {
        if kind == .country {
            let entries = filteredCountries()
            if entries.isEmpty {
                if cachedCountryEntries.isEmpty {
                    emptyState
                } else {
                    ContentUnavailableView.search(text: query)
                }
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(entries) { e in
                        NavigationLink(value: PlacesNav.country(iso2: e.iso2, status: status)) {
                            CountryRow(entry: e, accent: accent, counted: appState.countryCounts(e.iso2))
                        }
                        .buttonStyle(.pressable)
                    }
                }
            }
        } else {
            let items = filteredLeaves()
            if items.isEmpty {
                emptyState
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(items, id: \.id) { m in
                        NavigationLink(value: PlacesNav.mark(m)) {
                            PlaceRow(mark: m, accent: accent, tripVisits: cachedTripVisits[m.id] ?? [])
                        }
                        .buttonStyle(.pressable)
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: kind.systemImage)
                .font(.system(size: 42))
                .foregroundStyle(accent.opacity(0.7))
                .symbolEffect(.bounce, options: .nonRepeating)
            Text("No \(kind.pluralTitle.lowercased()) yet")
                .font(.headline)
            Text(emptyMapHint)
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 70)
        .padding(.horizontal, 24)
    }

    // MARK: Data

    private func refreshVisitPresentation() {
        cachedTripVisits = SavedTripVisitProjection.byMarkID(marks: marks.marks, savedTrips: savedTrips.trips)
        cachedCountryEntries = countryEntries()
        hasLoadedVisitPresentation = true
    }

    private func filteredLeaves() -> [PlaceMark] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        var items = marks.marks(status: status).filter { $0.kind == kind }
        if !q.isEmpty {
            items = items.filter { m in
                m.name.lowercased().contains(q)
                || m.localizedName.lowercased().contains(q)
                || (m.subtitle?.lowercased().contains(q) ?? false)
                || (m.countryISO2.map {
                    PlaceNameLocalization.countryName(iso2: $0).lowercased().contains(q)
                } ?? false)
            }
        }
        switch sort {
        case .days:
            return Self.sortedByDays(items)
        case .photos:
            return items.sorted { a, b in
                a.photoCount != b.photoCount ? a.photoCount > b.photoCount
                    : a.localizedName.localizedCaseInsensitiveCompare(b.localizedName) == .orderedAscending
            }
        case .recent:
            return items.sorted { ($0.endDate ?? $0.startDate ?? $0.updatedAt) > ($1.endDate ?? $1.startDate ?? $1.updatedAt) }
        case .name:
            return items.sorted { $0.localizedName.localizedCaseInsensitiveCompare($1.localizedName) == .orderedAscending }
        }
    }

    static func sortedByDays(_ items: [PlaceMark]) -> [PlaceMark] {
        // Imported visits may need a calendar conversion for every evidence date.
        let rows = items.map { (mark: $0, days: $0.daysSpent) }
        return rows.sorted { a, b in
            if a.days != b.days { return a.days > b.days }
            return a.mark.localizedName.localizedCaseInsensitiveCompare(b.mark.localizedName) == .orderedAscending
        }.map { $0.mark }
    }

    private func filteredCountries() -> [CountryInventoryEntry] {
        // Filter + sort the CACHED aggregation: rebuilding it (startOfDay over every presence day
        // of every mark) on each keystroke/render made search typing stutter.
        let entries = countedOnly ? countedCountryEntries : cachedCountryEntries
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let filtered = q.isEmpty ? entries : entries.filter { $0.name.lowercased().contains(q) || $0.iso2.lowercased().contains(q) }
        return filtered.sorted(by: countrySort)
    }

    private var countedCountryEntries: [CountryInventoryEntry] {
        CountryInventoryProjection.countedEntries(
            cachedCountryEntries, mode: appState.countMode, overrides: appState.countryCountOverrides)
    }

    private func countrySort(_ a: CountryInventoryEntry, _ b: CountryInventoryEntry) -> Bool {
        switch sort {
        case .photos: a.photoCount != b.photoCount ? a.photoCount > b.photoCount : a.name < b.name
        case .days: a.days != b.days ? a.days > b.days : a.name < b.name
        case .recent: (a.lastDate ?? .distantPast) > (b.lastDate ?? .distantPast)
        case .name: a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    private func countryEntries() -> [CountryInventoryEntry] {
        CountryInventoryProjection.entries(
            marks: marks.marks(status: status), selected: marks.countryCodes(status: status),
            tripVisits: cachedTripVisits)
    }
}

// MARK: - Kind switcher

private struct KindPicker: View {
    @Binding var kind: PlaceKind
    let accent: Color
    @Namespace private var pill
    private let kinds: [PlaceKind] = [.country, .region, .city, .airport]

    var body: some View {
        HStack(spacing: 5) {
            ForEach(kinds) { k in
                let on = k == kind
                Button { withAnimation(.snappy) { kind = k } } label: {
                    VStack(spacing: 3) {
                        Image(systemName: k.systemImage).font(.subheadline)
                        Text(k.pluralTitle).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .foregroundStyle(on ? accent : Color.secondary)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent.opacity(0.16))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(accent.opacity(0.5), lineWidth: 1))
                                .matchedGeometryEffect(id: "kindpill", in: pill)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .mapsakeSensoryFeedback(.selection, trigger: kind)
    }
}

// MARK: - Rows (shared with PlaceStoryView's country sub-lists)

struct PlaceRow: View {
    let mark: PlaceMark
    let accent: Color
    var tripVisits: [SavedTripVisitProjection.Visit] = []

    var body: some View {
        HStack(spacing: 12) {
            leadingTile
            VStack(alignment: .leading, spacing: 5) {
                Text(mark.localizedName).font(.headline).foregroundStyle(.primary).lineLimit(1)
                if let s = mark.localizedSubtitle, !s.isEmpty {
                    Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if let date = PlacesDateRange.string(mark.startDate, mark.endDate) {
                    Label(date, systemImage: "calendar")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                SavedTripVisitLabels(visits: tripVisits)
                HStack(spacing: 6) {
                    if mark.photoCount > 0 { InfoChip(icon: "photo.fill", text: "\(mark.photoCount)") }
                    if mark.daysSpent > 0 { InfoChip(icon: "calendar", text: "\(mark.daysSpent)d") }
                    InfoChip(icon: mark.source.browserIcon, text: mark.source.browserLabel)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(accent.opacity(0.18), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var leadingTile: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent.opacity(0.16)).frame(width: 46, height: 46)
            if mark.kind == .country, let iso = mark.countryISO2 {
                Text(countryFlag(iso)).font(.title2)
            } else {
                Image(systemName: mark.kind.systemImage).font(.headline).foregroundStyle(accent)
            }
        }
    }
}

private struct CountryRow: View {
    let entry: CountryInventoryEntry
    let accent: Color
    let counted: Bool

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent.opacity(0.16)).frame(width: 46, height: 46)
                Text(countryFlag(entry.iso2)).font(.title2)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.name).font(.headline).foregroundStyle(.primary).lineLimit(1)
                Text(counted ? String(localized: "Included in totals") : String(localized: "Not included in totals"))
                    .font(.caption).foregroundStyle(.secondary)
                SavedTripVisitLabels(visits: entry.tripVisits)
                HStack(spacing: 6) {
                    if entry.placeCount > 0 { InfoChip(icon: "mappin", text: String(localized: "\(entry.placeCount) places")) }
                    if entry.photoCount > 0 { InfoChip(icon: "photo.fill", text: "\(entry.photoCount)") }
                    if entry.days > 0 { InfoChip(icon: "calendar", text: "\(entry.days)d") }
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(accent.opacity(0.18), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityIdentifier("places.country.\(entry.iso2)")
    }
}

struct SavedTripVisitLabels: View {
    let visits: [SavedTripVisitProjection.Visit]
    var maximumDisplayed: Int? = 3

    var body: some View {
        if !visits.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text("Saved trip dates").font(.caption2.weight(.semibold))
                ForEach(visits.prefix(maximumDisplayed ?? visits.count)) { visit in
                    if let date = PlacesDateRange.string(visit.start, visit.end) {
                        Label(date, systemImage: "suitcase.rolling")
                            .font(.caption).lineLimit(2)
                            .accessibilityLabel("\(visit.title): \(date)")
                    }
                }
                if let maximumDisplayed, visits.count > maximumDisplayed {
                    Text("+\(visits.count - maximumDisplayed) more trips").font(.caption2)
                }
            }
            .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Small shared pieces

/// A compact metadata pill (icon + text), used across the rows and detail.
struct InfoChip: View {
    let icon: String
    let text: String
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 9, weight: .semibold))
            Text(text).font(.caption2.weight(.medium)).lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(.secondary.opacity(0.12), in: Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// A big-number stat tile used on the place detail. `tappable` shows a small corner chevron to hint
/// it opens a deeper view (the place story's Photos / Days / Places drill-downs).
struct StatTile: View {
    let value: String
    let label: LocalizedStringKey
    let icon: String
    let accent: Color
    var tappable: Bool = false
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.subheadline).foregroundStyle(accent)
            Text(value).font(.title3.weight(.bold)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(accent.opacity(0.15), lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            if tappable {
                Image(systemName: "chevron.forward").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary).padding(7)
            }
        }
    }
}

/// A localized exact date or date interval. Exact days matter here because a person can have many
/// separate visits to the same city in one month and needs to recognize the matching history row.
enum PlacesDateRange {
    static func string(_ start: Date?, _ end: Date?) -> String? {
        guard let start else { return nil }
        let resolvedEnd = max(start, end ?? start)
        if Calendar.current.isDate(start, inSameDayAs: resolvedEnd) {
            return start.formatted(.dateTime.month(.abbreviated).day().year())
        }
        let formatter = DateIntervalFormatter()
        formatter.locale = .current
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: start, to: resolvedEnd)
    }
}

extension EntrySource {
    var browserLabel: String {
        switch self {
        case .manual: String(localized: "Manual")
        case .photo: String(localized: "Photos")
        case .imported: String(localized: "Imported")
        case .tracked: String(localized: "Movement")
        case .calendar: String(localized: "Calendar")
        }
    }
    var browserIcon: String {
        switch self {
        case .manual: "hand.point.up.left.fill"
        case .photo: "photo.fill.on.rectangle.fill"
        case .imported: "square.and.arrow.down.fill"
        case .tracked: "figure.walk"
        case .calendar: "calendar"
        }
    }
}
