import SwiftUI

/// Disposable display data. No persisted models or photo bytes are retained.
struct PassportPresentation {
    let data: PassportData
    let breakdown: [WorldCount.ContinentStat]
    let subregions: [PassportSubregion]
    let locales: [TopLocale]
    let landmarks: [FeaturedDestination]
    let years: [Int]
}

/// Existing aggregation kept separate so equivalence and cold/warm costs can be tested.
@MainActor
struct PassportPresentationBuilder {
    let marks: MarkController
    let appState: AppState
    let lens: PassportLens
    let region: PassportRegion
    let year: Int?
    let granularity: LocaleGranularity
    var calendar: Calendar = .current

    func build() -> PassportPresentation {
        PassportPresentation(data: data, breakdown: breakdown, subregions: subregions,
            locales: topLocales(granularity), landmarks: landmarkHighlights, years: availableYears)
    }

    /// On-demand ledger scope follows the same continent attribution used by the counting engine.
    /// It does not add another traversal to ordinary Passport rendering.
    func countryExplanationScope() -> (recorded: Set<String>, visible: Set<String>) {
        let recorded = countedISO(in: marks.marks)
        let selected = countedISO(in: scopedMarks)
        guard let continent = region.continentCode else { return (recorded, selected) }
        let visible = selected.filter {
            WorldCount.continents(of: $0, base: GazetteerService.shared.continentByISO2,
                choices: appState.transcontinentalChoices).contains(continent)
        }
        return (recorded, visible)
    }

    /// Countries shown for the current lens (union, with no double-count, for combined), within
    /// the given year scope.
    private func lensISO(in scoped: [PlaceMark]) -> Set<String> {
        if lens == .combined {
            return codes(.visited, in: scoped).union(codes(.lived, in: scoped)).union(codes(.next, in: scoped))
        }
        return lens.travelStatus.map { codes($0, in: scoped) } ?? []
    }

    /// Countries the lens counts. Combined shows Next on its map and flags, but Next is a wishlist,
    /// so totals, the share of the world and breakdowns count only places reached (1.19.4).
    private func countedISO(in scoped: [PlaceMark]) -> Set<String> {
        guard lens == .combined else { return lensISO(in: scoped) }
        return codes(.visited, in: scoped).union(codes(.lived, in: scoped))
    }

    /// Statuses whose regions, cities and airports the lens counts.
    private var countedStatuses: Set<String> {
        lens.travelStatus.map { [$0.rawValue] } ?? [TravelStatus.visited.rawValue, TravelStatus.lived.rawValue]
    }

    /// Sub-region breakdown of the selected continent in the current lens (empty for the whole world
    /// or a continent without a curated breakdown). Region codes use the lens too, for US/CA/MX states.
    private var subregions: [PassportSubregion] {
        guard let cc = region.continentCode, PassportSubregions.hasBreakdown(cc) else { return [] }
        let lensRegions: Set<String> = lens.travelStatus.map { marks.regionCodes(status: $0) }
            ?? marks.regionCodes(status: .visited)
                .union(marks.regionCodes(status: .lived))
        return PassportSubregions.breakdown(continent: cc, visitedCountries: countedISO(in: scopedMarks),
            visitedRegions: lensRegions)
    }

    private func inRegion(_ iso: String) -> Bool {
        guard let cc = region.continentCode else { return true }
        return GazetteerService.shared.continentByISO2[iso] == cc
    }

    // MARK: Year scope

    /// Marks limited to the selected year (all marks when "All time"). A mark counts in a
    /// year if any of its presence days, or its date range, falls in that year.
    private var scopedMarks: [PlaceMark] {
        guard let y = year else { return marks.marks }
        let cal = calendar
        return marks.marks.filter { m in
            if !m.hasVisitRange, m.presenceDays.contains(where: { cal.component(.year, from: $0) == y }) { return true }
            if let s = m.startDate {
                let e = m.endDate ?? s
                return y >= cal.component(.year, from: s) && y <= cal.component(.year, from: e)
            }
            return false
        }
    }

    /// Distinct years present across all marks' dates, newest first (fills the year menu).
    private var availableYears: [Int] {
        let cal = calendar
        var set = Set<Int>()
        for m in marks.marks {
            let first = m.startDate.map { cal.component(.year, from: $0) }
            let last = m.endDate.map { cal.component(.year, from: $0) }
            if let first { set.insert(first) }
            if let last { set.insert(last) }
            // Only multi-year gaps need reconstruction of a legacy continuous stay.
            // Explicit dates always supersede the original photo years.
            if let first, let last, last > first + 1, last - first <= 1_000, m.hasVisitRange {
                set.formUnion(first...last)
            }
            if first != nil && m.usesVisitDates == true { continue }
            for day in m.presenceDays { set.insert(cal.component(.year, from: day)) }
        }
        return set.sorted(by: >)
    }

    /// Country codes reached in a lens, within the current year scope. Pass `scoped` when the
    /// caller already computed `scopedMarks` (the year filter walks every mark; `data` used to
    /// re-run it ~10 times per evaluation through these helpers).
    private func codes(_ status: TravelStatus, in scoped: [PlaceMark]? = nil) -> Set<String> {
        var set = Set<String>()
        for m in scoped ?? scopedMarks where m.statusRaw == status.rawValue {
            if let iso = m.countryISO2, !iso.isEmpty { set.insert(iso) }
        }
        return set
    }

    /// Distinct places of a kind across statuses (year-scoped), optionally a continent.
    private func count(kind: PlaceKind, statuses: Set<String>, continent cc: String?,
                       in scoped: [PlaceMark]? = nil) -> Int {
        var seen = Set<String>()
        for m in scoped ?? scopedMarks where m.kindRaw == kind.rawValue && statuses.contains(m.statusRaw) {
            if let cc, GazetteerService.shared.continentByISO2[m.countryISO2 ?? ""] != cc { continue }
            seen.insert(m.gazetteerID ?? m.name)
        }
        return seen.count
    }

    private var data: PassportData {
        let scoped = scopedMarks   // year filter computed ONCE; threaded into every helper below
        let all = lensISO(in: scoped)
        let iso = all.filter(inRegion).sorted()
        let counted = countedISO(in: scoped)
        let set = counted.filter(inRegion)

        let countries: Int, total: Int, percent: Int
        if let cc = region.continentCode {
            let stat = appState.continentBreakdown(counted).first { $0.code == cc }
            countries = stat?.visited ?? 0
            total = stat?.total ?? 0
            percent = total > 0 ? Int((Double(countries) / Double(total) * 100).rounded()) : 0
        } else {
            countries = appState.countedCount(set)
            total = appState.worldDenominator
            percent = appState.worldPercent(set)
        }

        let statuses = countedStatuses
        var colors: [String: Color]? = nil
        if lens == .combined {
            var m: [String: Color] = [:]
            for c in codes(.next, in: scoped) where inRegion(c) { m[c] = appState.accent(for: .next) }
            for c in codes(.visited, in: scoped) where inRegion(c) { m[c] = appState.accent(for: .visited) }
            for c in codes(.lived, in: scoped) where inRegion(c) { m[c] = appState.accent(for: .lived) }
            colors = m
        }

        return PassportData(
            lensTitle: lens.localizedLabel,
            regionTitle: region.denomTitle,
            accent: lens.accent(appState),
            profileName: marks.profile?.displayName ?? String(localized: "Me"),
            countries: countries, percent: percent, total: total,
            continents: region.continentCode == nil ? appState.continentCount(set) : (countries > 0 ? 1 : 0),
            continentsTotal: region.continentCode == nil ? 7 : 1,
            regions: count(kind: .region, statuses: statuses, continent: region.continentCode, in: scoped),
            cities: count(kind: .city, statuses: statuses, continent: region.continentCode, in: scoped),
            airports: count(kind: .airport, statuses: statuses, continent: region.continentCode, in: scoped),
            flags: iso.map(countryFlag), iso: iso, colors: colors,
            verb: lens.verb,
            brandColors: [appState.accent(for: .visited), appState.accent(for: .lived), appState.accent(for: .next)],
            cropBounds: region.mapBounds,
            passportHeaderTitle: lens.passportHeaderTitle,
            visitedCount: appState.countedCount(Set(codes(.visited, in: scoped).filter(inRegion))),
            livedCount: appState.countedCount(Set(codes(.lived, in: scoped).filter(inRegion))),
            nextCount: appState.countedCount(Set(codes(.next, in: scoped).filter(inRegion))),
            rarity: RaritySummary.build(countryISOs: set),
            region: region
        )
    }

    /// Top locales by days spent, at the chosen granularity, for the current lens/region/year.
    private func topLocales(_ g: LocaleGranularity, limit: Int = 8) -> [TopLocale] {
        let statuses = countedStatuses
        let selected = scopedMarks.filter {
            statuses.contains($0.statusRaw) && inRegion($0.countryISO2 ?? "")
        }
        var rows: [TopLocale] = []
        if g == .country || g == .continent {
            var continents: [String: VisitDuration] = [:]
            let countries = Dictionary(grouping: selected) { mark in
                mark.countryISO2 ?? (mark.kind == .country ? mark.gazetteerID : nil) ?? ""
            }
            for (iso, records) in countries where !iso.isEmpty {
                let coverage = VisitDuration.country(records, year: year, calendar: calendar)
                guard coverage.total > 0 else { continue }
                if g == .country {
                    let name = records.first { $0.kind == .country }?.name
                        ?? PlaceNameLocalization.countryName(iso2: iso)
                    rows.append(TopLocale(id: iso, name: name, days: coverage.total, iso: iso))
                } else if let cc = GazetteerService.shared.continentByISO2[iso] {
                    continents[cc, default: VisitDuration()].formUnion(coverage)
                }
            }
            for (cc, coverage) in continents {
                rows.append(TopLocale(id: cc, name: GazetteerService.shared.continentNames[cc] ?? cc,
                                      days: coverage.total, iso: nil))
            }
        } else if let kind = g.kind {
            let places = Dictionary(grouping: selected.filter { $0.kind == kind }) { $0.gazetteerID ?? $0.name }
            for (id, group) in places {
                let total = VisitDuration.visits(group, year: year, calendar: calendar).total
                guard total > 0, let mark = group.first else { continue }
                rows.append(TopLocale(id: id, name: mark.name, days: total, iso: mark.countryISO2))
            }
        }
        return Array(rows.sorted { $0.days == $1.days ? $0.id < $1.id : $0.days > $1.days }.prefix(limit))
    }

    private var breakdown: [WorldCount.ContinentStat] {
        let all = appState.continentBreakdown(countedISO(in: scopedMarks))
        if let cc = region.continentCode { return all.filter { $0.code == cc } }
        return all
    }

    private var landmarkHighlights: [FeaturedDestination] {
        let statuses: Set<TravelStatus> = lens.travelStatus.map { [$0] }
            ?? [.visited, .lived, .next]
        return FeaturedDestinationHighlights.destinations(
            from: scopedMarks, statuses: statuses,
            continentCode: region.continentCode, limit: 12)
    }

}

/// One replaceable, read-only display projection per Passport view. Read every observable key
/// on hits too, so SwiftUI still tracks changes. Never retain a controller, source model or image.
/// Method isolation avoids the isolated-deinit back-deployment issue on our iOS 18 target.
nonisolated final class PassportPresentationCache {
    private struct Key: Equatable {
        let revision: UInt
        let countPreferences: String
        let profileName: String?
        let colors: [Color]
        let lens: PassportLens
        let region: PassportRegion
        let year: Int?
        let granularity: LocaleGranularity
        let calendar: Calendar
        let localization: String
        let bundleLocalizations: [String]
    }
    @MainActor private weak var controller: MarkController?
    @MainActor private var cached: (key: Key, value: PassportPresentation)?
    @MainActor private(set) var buildCount = 0

    @MainActor func value(marks: MarkController, appState: AppState, lens: PassportLens,
               region: PassportRegion, year: Int?, granularity: LocaleGranularity,
               calendar: Calendar = .current, localization: String = Locale.current.identifier) -> PassportPresentation {
        let key = Key(revision: marks.revision, countPreferences: appState.countSignature,
            profileName: marks.profile?.displayName,
            colors: [appState.visitedColor, appState.livedColor, appState.nextColor],
            lens: lens, region: region, year: year, granularity: granularity,
            calendar: calendar, localization: localization,
            bundleLocalizations: Bundle.main.preferredLocalizations)
        if controller === marks, let cached, cached.key == key { return cached.value }
        buildCount += 1
        #if (DEBUG || BENCH) && !os(tvOS)
        if BenchMode.isUIBench { BenchProbe.shared.passportPresentationBuilt() }
        #endif
        let value = Log.measure("passport.presentation") {
            PassportPresentationBuilder(marks: marks, appState: appState, lens: lens,
                region: region, year: year, granularity: granularity, calendar: calendar).build()
        }
        controller = marks
        cached = (key, value)
        return value
    }

    @MainActor func invalidate() {
        cached = nil
        controller = nil
    }
}
