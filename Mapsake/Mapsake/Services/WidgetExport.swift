//
//  WidgetExport.swift
//  Mapsake
//
//  Writes a snapshot of the user's travel data (per-lens country + state fills honoring the
//  states scope, per-region stats honoring count settings, custom colors, and an achievements
//  summary) into the shared App Group so the home-screen widgets can render it, then reloads the
//  widget timelines. Keep the JSON shape in sync with the widget's WidgetShared.swift.
//

import Foundation
import WidgetKit
import OSLog

/// `nonisolated` (UserDefaults + JSON only) so App Intents can read the snapshot from the
/// background; the snapshot writers below are explicitly @MainActor.
nonisolated enum WidgetExport {
    private static let groupID = "group.org.example.Mapsake"
    private static let continents = ["AF", "AS", "EU", "NA", "OC", "SA"]

    private struct WStat: Codable { var count: Int; var total: Int; var percent: Int }
    private struct AchRecent: Codable { var icon: String; var title: String }
    private struct AchSummary: Codable { var unlocked: Int; var total: Int; var recent: [AchRecent] }
    private struct WMaplight: Codable {
        var radiusKilometers: Int
        var landSquareKilometers: Double
        var landPercent: Double
        var countries: Int
        var origins: Int
        var cells: [String]
    }
    private struct Snapshot: Codable {
        var colors: [String: String]
        var fillISO: [String: [String]]
        var statedISO: [String: [String]]
        var stateISO: [String: [String]]
        var stats: [String: [String: WStat]]
        var achievements: AchSummary?
        var maplight: WMaplight?
        /// Optional keeps snapshots written by older app builds decodable during an update.
        var clockCities: [WidgetClockCity]?
        /// Optional keeps the snapshot additive across app and widget extension updates.
        var nextDestinations: [WidgetNextDestination]?
        /// Optional keeps widgets installed during an app update compatible with older snapshots.
        var widgetCustomization: WidgetCustomizationPreferences?
        /// Bounded, read-only companion summaries. Older extensions ignore these additive fields.
        var recentTrips: [CrossPlatformTripSummary]?
        var featuredPlaces: [CrossPlatformFeaturedPlaceSummary]?
    }

    private static func countryOf(_ regionCode: String) -> String { String(regionCode.split(separator: ".").first ?? "") }

    /// `achievements` lets the caller pass an already-computed catalog (the RootView export
    /// pipeline computes it once and shares it with Spotlight + the badge); nil computes here.
    @MainActor
    @discardableResult
    static func update(
        marks: MarkController, appState: AppState, achievements: [Achievement]? = nil,
        companion: CrossPlatformExperienceSnapshot? = nil
    ) -> Bool {
        Log.measure("widget.export") {
            updateImpl(
                marks: marks, appState: appState, achievements: achievements,
                companion: companion)
        }
    }

    @MainActor
    private static func updateImpl(
        marks: MarkController, appState: AppState, achievements: [Achievement]?,
        companion: CrossPlatformExperienceSnapshot?
    ) -> Bool {
        let statuses: [TravelStatus] = [.visited, .lived, .next]
        var colors: [String: String] = [:]
        var fillISO: [String: [String]] = [:]
        var statedISO: [String: [String]] = [:]
        var stateISO: [String: [String]] = [:]
        for s in statuses {
            colors[s.rawValue] = appState.accent(for: s).hexRGBA
            fillISO[s.rawValue] = marks.countryCodes(status: s).sorted()
            // Region codes for this lens whose country is in the states scope.
            let regions = marks.regionCodes(status: s).filter { appState.statesEnabled(forCountry: countryOf($0)) }
            stateISO[s.rawValue] = regions.sorted()
            // Countries carrying state/province detail. Kept in the snapshot for backward
            // compatibility; current widgets preserve the full country fill beneath outlines.
            statedISO[s.rawValue] = Set(regions.map(countryOf)).sorted()
        }

        func stats(for set: Set<String>) -> [String: WStat] {
            var out: [String: WStat] = [:]
            out["World"] = WStat(count: appState.countedCount(set),
                                 total: appState.worldDenominator,
                                 percent: appState.worldPercent(set))
            let breakdown = Dictionary(appState.continentBreakdown(set).map { ($0.code, $0) },
                                       uniquingKeysWith: { a, _ in a })
            for code in continents {
                if let st = breakdown[code] {
                    let pct = st.total > 0 ? Int((Double(st.visited) / Double(st.total) * 100).rounded()) : 0
                    out[code] = WStat(count: st.visited, total: st.total, percent: pct)
                } else {
                    out[code] = WStat(count: 0, total: 0, percent: 0)
                }
            }
            return out
        }

        let visited = marks.countryCodes(status: .visited)
        let lived = marks.countryCodes(status: .lived)
        let next = marks.countryCodes(status: .next)

        let maplight = MaplightSnapshotStore.load()
        let widgetCustomization = WidgetCustomizationStore.load()
        let clockCities = TravelClockWidgetProjection.snapshotCandidates(
            from: marks.marks, preferredIDs: widgetCustomization.travelClockPlaceIDs)
        let nextDestinations = NextDestinationWidgetProjection.destinations(from: marks.marks)
        let snapshot = Snapshot(
            colors: colors,
            fillISO: fillISO,
            statedISO: statedISO,
            stateISO: stateISO,
            stats: [
                "visited": stats(for: visited),
                "lived": stats(for: lived),
                "next": stats(for: next),
                "combined": stats(for: visited.union(lived).union(next)),
                "visitedLived": stats(for: visited.union(lived)),
                "livedNext": stats(for: lived.union(next)),
            ],
            achievements: achievementsSummary(achievements ?? Achievements.forUser(marks, appState)),
            maplight: WMaplight(
                radiusKilometers: maplight.radius.rawValue,
                landSquareKilometers: maplight.landSquareKilometers,
                landPercent: maplight.earthLandPercent,
                countries: maplight.countriesLit, origins: maplight.originCount,
                cells: maplight.generalizedCells),
            clockCities: clockCities,
            nextDestinations: nextDestinations,
            widgetCustomization: widgetCustomization,
            recentTrips: companion?.recentTrips,
            featuredPlaces: companion?.featuredPlaces
        )

        guard let data = try? JSONEncoder().encode(snapshot),
              let defaults = UserDefaults(suiteName: groupID) else {
            Log.app.error("Widget export failed (App Group unavailable?)")
            return false
        }
        defaults.set(data, forKey: "snapshot")
        WidgetCenter.shared.reloadAllTimelines()
        Log.app.info("Widget snapshot updated (\(visited.union(lived).union(next).count) countries, \(nextDestinations.count) Next destinations)")
        return true
    }

    /// Unlocked/total + the most-recently-earned achievements, for the Achievements widget. Picks
    /// the top tier per family (so a stack reads as one "recent" entry, not four).
    @MainActor
    private static func achievementsSummary(_ all: [Achievement]) -> AchSummary {
        let unlocked = all.filter(\.isUnlocked)
        // Newest first; keep the highest-target tier per family to avoid duplicate-looking rows.
        var bestPerFamily: [String: Achievement] = [:]
        for a in unlocked {
            if let cur = bestPerFamily[a.group], cur.target >= a.target { continue }
            bestPerFamily[a.group] = a
        }
        let recent = bestPerFamily.values
            .sorted { ($0.unlockedAt ?? .distantPast) > ($1.unlockedAt ?? .distantPast) }
            .prefix(12)
            .map { AchRecent(icon: $0.icon, title: $0.title) }
        return AchSummary(unlocked: unlocked.count, total: all.count, recent: Array(recent))
    }

    // MARK: Read (for App Intents / Siri)

    /// A flat read of the App-Group snapshot for read-only App Intents (no SwiftData needed, so it
    /// answers from the background). Keys for `perLens*` / `regionCount` are "visited"/"lived"/"next".
    struct IntentTravelData {
        var perLensCount: [String: Int]
        var perLensPercent: [String: Int]
        var perLensContinents: [String: Int]
        var worldTotal: Int
        var regionCount: [String: [String: Int]]   // lens -> continent code -> count
        var fillISO: [String: [String]]
        var statedISO: [String: [String]]
        var stateISO: [String: [String]]
        var colors: [String: String]
        var clockCities: [WidgetClockCity]
        var nextDestinations: [WidgetNextDestination]
        var recentTrips: [CrossPlatformTripSummary]
        var featuredPlaces: [CrossPlatformFeaturedPlaceSummary]
    }

    static func readForIntents() -> IntentTravelData? {
        guard let data = UserDefaults(suiteName: groupID)?.data(forKey: "snapshot"),
              let s = try? JSONDecoder().decode(Snapshot.self, from: data) else { return nil }
        var count: [String: Int] = [:], pct: [String: Int] = [:], cont: [String: Int] = [:]
        var region: [String: [String: Int]] = [:]
        for (lens, regions) in s.stats {
            count[lens] = regions["World"]?.count ?? 0
            pct[lens] = regions["World"]?.percent ?? 0
            cont[lens] = continents.filter { (regions[$0]?.count ?? 0) > 0 }.count
            region[lens] = Dictionary(uniqueKeysWithValues: continents.map { ($0, regions[$0]?.count ?? 0) })
        }
        return IntentTravelData(perLensCount: count, perLensPercent: pct, perLensContinents: cont,
                                worldTotal: s.stats["visited"]?["World"]?.total ?? 195,
                                regionCount: region, fillISO: s.fillISO,
                                statedISO: s.statedISO, stateISO: s.stateISO,
                                colors: s.colors, clockCities: s.clockCities ?? [],
                                nextDestinations: s.nextDestinations ?? [],
                                recentTrips: s.recentTrips ?? [],
                                featuredPlaces: s.featuredPlaces ?? [])
    }
}
