//
//  Achievements.swift
//  Mapsake
//
//  Tasteful travel milestones derived from the user's marks — celebratory but not
//  arcade-like. Each reflects a real travel accomplishment with progress toward it.
//

import SwiftUI

/// Single-entry revision memo for derived UI catalogs. It deliberately owns no source model and
/// cannot write user data; a changed revision replaces the disposable value.
struct RevisionValueMemo<Key: Equatable, Value> {
    private var cached: (key: Key, value: Value)?

    mutating func value(for key: Key, build: () -> Value) -> Value {
        if let cached, cached.key == key { return cached.value }
        let value = build()
        cached = (key, value)
        return value
    }
}

@MainActor
private enum AchievementCopyCache {
    /// Achievement definitions are immutable, but the catalog lookup itself is not free. Cache each
    /// resolved title/detail after first use so refreshing progress does not rescan a 40k-unit table.
    private static var values: [String: String] = [:]

    static func localized(_ key: String) -> String {
        if let value = values[key] { return value }
        let value = NSLocalizedString(key, comment: "achievement copy")
        values[key] = value
        return value
    }
}

struct Achievement: Identifiable {
    let id: String
    let title: String
    let detail: String
    let icon: String
    let target: Int
    var progress: Int
    /// Achievements in the same family are tiers of one accomplishment (e.g. country counts);
    /// earned ones stack together in the UI. Defaults to the id (solo) when not set.
    var family: String = ""
    /// Thematic category, for the type filter (milestones / regions / politics / arts / science).
    var category: AchievementCategory = .milestones
    /// When this was first earned (for "Unlocked · <date>"); nil if unknown.
    var unlockedAt: Date? = nil

    /// Localize the English title/detail at construction (looked up in Localizable.xcstrings), so every
    /// render site, the search, and the sort all get the user's language for free. Brand-like names not
    /// in the catalog (Bollywood, NATO, ...) fall back to their English key. Matches the memberwise init.
    init(id: String, title: String, detail: String, icon: String, target: Int, progress: Int,
         family: String = "", category: AchievementCategory = .milestones, unlockedAt: Date? = nil) {
        self.id = id
        self.title = AchievementCopyCache.localized(title)
        self.detail = AchievementCopyCache.localized(detail)
        self.icon = icon
        self.target = target
        self.progress = progress
        self.family = family
        self.category = category
        self.unlockedAt = unlockedAt
    }

    /// Dynamic copy that has already passed through a format-aware String Catalog lookup.
    init(id: String, localizedTitle: String, localizedDetail: String, icon: String,
         target: Int, progress: Int, family: String = "",
         category: AchievementCategory = .milestones, unlockedAt: Date? = nil) {
        self.id = id
        self.title = localizedTitle
        self.detail = localizedDetail
        self.icon = icon
        self.target = target
        self.progress = progress
        self.family = family
        self.category = category
        self.unlockedAt = unlockedAt
    }

    var isUnlocked: Bool { progress >= target }
    var fraction: Double { target == 0 ? 1 : min(1, Double(progress) / Double(target)) }
    /// The grouping key for stacking.
    var group: String { family.isEmpty ? id : family }
}

enum Achievements {
    private struct UserCatalogKey: Equatable {
        let controller: ObjectIdentifier
        let marksRevision: UInt
        let countSignature: String
        let maplightCalculatedAt: Date
        let explorerCalculatedAt: Date?
        let localization: String
    }

    @MainActor private static var userCatalogMemo =
        RevisionValueMemo<UserCatalogKey, [Achievement]>()
    #if !os(tvOS) && !APPCLIP
    @MainActor private static let explorerRefreshMemo =
        RevisionTaskMemo<ExplorerSourceKey, AchievementExplorerSnapshot>()

    private struct ExplorerSourceKey: Equatable {
        let controller: ObjectIdentifier
        let marksRevision: UInt
        let photos: Int
        let reset: UInt
    }

    @MainActor private static func explorerSourceKey(_ marks: MarkController) -> ExplorerSourceKey {
        ExplorerSourceKey(controller: ObjectIdentifier(marks), marksRevision: marks.revision,
                          photos: PhotoMetadataStore.projectionFingerprint,
                          reset: AchievementExplorerSnapshotStore.resetRevision)
    }
    #endif
    /// The six dynamic continent templates are immutable for the life of the process. Cache their
    /// formatted localizations once instead of repeating 12 String Catalog lookups every time an
    /// Achievements or Ambient Atlas projection refreshes.
    @MainActor private static let localizedContinentCopy: [String: (title: String, detail: String)] = {
        GazetteerService.shared.continentNames.mapValues { name in
            (String(localized: "All of \(name)"),
             String(localized: "Visit every country in \(name)"))
        }
    }()

    /// Convenience: the user's own achievements (includes trip grouping from dated marks).
    @MainActor
    static func all(_ marks: MarkController, _ appState: AppState) -> [Achievement] {
        let maplight = MaplightSnapshotStore.load()
        let explorer = AchievementExplorerSnapshotStore.load()
        let key = UserCatalogKey(
            controller: ObjectIdentifier(marks), marksRevision: marks.revision,
            countSignature: appState.countSignature,
            maplightCalculatedAt: maplight.calculatedAt,
            explorerCalculatedAt: explorer?.calculatedAt,
            localization: Bundle.main.preferredLocalizations.first ?? "en")
        return userCatalogMemo.value(for: key) {
            all(source: marks, appState: appState, trips: Trip.group(marks.marks),
                maplight: maplight, explorer: explorer)
        }
    }

    /// Convenience: a friend's achievements from their shared snapshot. Trip-based milestones
    /// can't be derived (the snapshot carries no per-trip dates), so they read as not-yet-earned.
    @MainActor
    static func all(friend: FriendData, _ appState: AppState) -> [Achievement] {
        let maplight = friend.maplight.map {
            MaplightCoverageSnapshot(
                generationID: MaplightDefaults.initialGeneration,
                radius: MaplightRadius(rawValue: $0.radiusKilometers) ?? .ten,
                cutoffDay: nil, landSquareKilometers: $0.landSquareKilometers,
                earthLandPercent: $0.earthLandPercent, countries: [],
                continents: [:], originCount: $0.origins, sourceBreakdown: [],
                timeline: [], generalizedCells: [], calculatedAt: .now)
        }
        let list = all(source: friend, appState: appState, trips: [], maplight: maplight)
        return withUnlockDates(list, friend.achievementUnlocks)
    }

    /// The full achievement set computed from any travel data source (the user or a friend).
    @MainActor
    static func all(source: TravelDataSource, appState: AppState, trips: [Trip],
                    maplight: MaplightCoverageSnapshot? = nil,
                    explorer: AchievementExplorerSnapshot? = nil) -> [Achievement] {
        Log.measure("achievements.compute") {
            allImpl(source: source, appState: appState, trips: trips,
                    maplight: maplight, explorer: explorer)
        }
    }

    @MainActor
    private static func allImpl(source: TravelDataSource, appState: AppState, trips: [Trip],
                                maplight: MaplightCoverageSnapshot?,
                                explorer: AchievementExplorerSnapshot?) -> [Achievement] {
        let visitedCodes = source.countryCodes(status: .visited)
        let countries = appState.countedCount(visitedCodes)
        let continents = appState.continentCount(visitedCodes)
        let regions = source.count(kind: .region, status: .visited)
        let cities = source.count(kind: .city, status: .visited)
        let airports = source.count(kind: .airport, status: .visited)
        // Leaf places (not raw mark totals): marking a region cascades to its country + continent,
        // so total(status:) over-counts "places you've lived / want to go next." See leafPlaceCount.
        let lived = source.leafPlaceCount(status: .lived)
        let next = source.leafPlaceCount(status: .next)
        let total = source.markCount
        let multiStopTrips = trips.filter { $0.stops.count >= 3 }.count
        let maxStops = trips.map(\.stops.count).max() ?? 0
        // Photos: each photo lands on one country, so summing country marks counts it once.
        let totalPhotos = source.totalPhotos
        // Longest tracked stay at any single locale (deduped presence days).
        let maxDaysAtLocale = source.maxDaysAtLocale

        var items: [Achievement] = [
            // Country progression (First mark is the entry tier)
            Achievement(id: "first", title: "First mark", detail: "Mark your first place",
                        icon: "flag.fill", target: 1, progress: total, family: "countries"),
            Achievement(id: "c5", title: "Wanderer", detail: "Visit 5 countries",
                        icon: "airplane", target: 5, progress: countries, family: "countries"),
            Achievement(id: "c10", title: "Globetrotter", detail: "Visit 10 countries",
                        icon: "globe", target: 10, progress: countries, family: "countries"),
            Achievement(id: "c25", title: "Voyager", detail: "Visit 25 countries",
                        icon: "globe.americas.fill", target: 25, progress: countries, family: "countries"),
            Achievement(id: "c50", title: "World traveler", detail: "Visit 50 countries",
                        icon: "crown.fill", target: 50, progress: countries, family: "countries"),
            Achievement(id: "c75", title: "Seasoned explorer", detail: "Visit 75 countries",
                        icon: "binoculars.fill", target: 75, progress: countries, family: "countries"),
            Achievement(id: "c98", title: "Half the world", detail: "Visit half the world's countries",
                        icon: "circle.lefthalf.filled", target: 98, progress: countries, family: "countries"),
            Achievement(id: "c100", title: "Centurion", detail: "Visit 100 countries",
                        icon: "rosette", target: 100, progress: countries, family: "countries"),
            Achievement(id: "c150", title: "Almost everywhere", detail: "Visit 150 countries",
                        icon: "crown", target: 150, progress: countries, family: "countries"),
            // Continents reached
            Achievement(id: "cont3", title: "Three continents", detail: "Set foot on 3 continents",
                        icon: "globe.asia.australia.fill", target: 3, progress: continents, family: "continents"),
            Achievement(id: "continents", title: "Continental", detail: "Reach all 7 continents",
                        icon: "globe.europe.africa.fill", target: 7, progress: continents, family: "continents"),
            // Regions
            Achievement(id: "reg10", title: "Regional", detail: "Visit 10 regions or states",
                        icon: "map.fill", target: 10, progress: regions, family: "regions"),
            Achievement(id: "reg25", title: "Cartographer", detail: "Visit 25 regions or states",
                        icon: "map", target: 25, progress: regions, family: "regions"),
            Achievement(id: "reg50", title: "Surveyor", detail: "Visit 50 regions or states",
                        icon: "map.circle.fill", target: 50, progress: regions, family: "regions"),
            // Cities
            Achievement(id: "cities10", title: "City hopper", detail: "Visit 10 cities",
                        icon: "building.2.fill", target: 10, progress: cities, family: "cities"),
            Achievement(id: "cities25", title: "Urbanite", detail: "Visit 25 cities",
                        icon: "building.2", target: 25, progress: cities, family: "cities"),
            Achievement(id: "cities50", title: "Metropolitan", detail: "Visit 50 cities",
                        icon: "building.columns.fill", target: 50, progress: cities, family: "cities"),
            Achievement(id: "cities100", title: "Cosmopolitan", detail: "Visit 100 cities",
                        icon: "building.fill", target: 100, progress: cities, family: "cities"),
            // Airports
            Achievement(id: "air5", title: "Frequent flyer", detail: "Pass through 5 airports",
                        icon: "airplane.departure", target: 5, progress: airports, family: "airports"),
            Achievement(id: "air15", title: "Mileage runner", detail: "Pass through 15 airports",
                        icon: "airplane.circle.fill", target: 15, progress: airports, family: "airports"),
            Achievement(id: "air30", title: "Jet-setter", detail: "Pass through 30 airports",
                        icon: "airplane.circle", target: 30, progress: airports, family: "airports"),
            // Trips
            Achievement(id: "trip3", title: "Multi-stop", detail: "Take a trip with 3+ stops",
                        icon: "point.topleft.down.to.point.bottomright.curvepath", target: 1, progress: multiStopTrips, family: "trips"),
            Achievement(id: "trip5", title: "Grand tour", detail: "Take a trip with 5+ stops",
                        icon: "signpost.right.and.left.fill", target: 5, progress: maxStops, family: "trips"),
            Achievement(id: "trips5", title: "Seasoned traveler", detail: "Log 5 separate trips",
                        icon: "suitcase.fill", target: 5, progress: trips.count, family: "trips"),
            // Lenses
            Achievement(id: "lived", title: "Home away", detail: "Mark a place you've lived",
                        icon: "house.fill", target: 1, progress: lived, family: "lived"),
            Achievement(id: "lived3", title: "Citizen of the world", detail: "Live in 3 places",
                        icon: "house.lodge.fill", target: 3, progress: lived, family: "lived"),
            Achievement(id: "next", title: "Dream big", detail: "Add a place to your next list",
                        icon: "sparkles", target: 1, progress: next, family: "next"),
            Achievement(id: "next10", title: "Bucket list", detail: "Line up 10 places to go next",
                        icon: "star.fill", target: 10, progress: next, family: "next"),
            // Photos captured at your places
            Achievement(id: "photos100", title: "Snapshots", detail: "Capture 100 photos at your places",
                        icon: "photo.fill", target: 100, progress: totalPhotos, family: "photos"),
            Achievement(id: "photos1k", title: "Shutterbug", detail: "Capture 1,000 photos at your places",
                        icon: "photo.stack.fill", target: 1000, progress: totalPhotos, family: "photos"),
            Achievement(id: "photos10k", title: "Photographer", detail: "Capture 10,000 photos at your places",
                        icon: "camera.fill", target: 10000, progress: totalPhotos, family: "photos"),
            Achievement(id: "photos50k", title: "Memory keeper", detail: "Capture 50,000 photos at your places",
                        icon: "camera.aperture", target: 50000, progress: totalPhotos, family: "photos"),
            // Days in one place
            Achievement(id: "days7", title: "A week away", detail: "Spend 7 days in one place",
                        icon: "calendar", target: 7, progress: maxDaysAtLocale, family: "days"),
            Achievement(id: "days30", title: "A month abroad", detail: "Spend 30 days in one place",
                        icon: "calendar.badge.clock", target: 30, progress: maxDaysAtLocale, family: "days"),
            Achievement(id: "days100", title: "Long hauler", detail: "Spend 100 days in one place",
                        icon: "calendar.circle.fill", target: 100, progress: maxDaysAtLocale, family: "days"),
            Achievement(id: "days365", title: "A year on the road", detail: "Spend 365 days in one place",
                        icon: "calendar.badge.checkmark", target: 365, progress: maxDaysAtLocale, family: "days"),
            // Collection size
            Achievement(id: "total50", title: "Collector", detail: "Record 50 places in all",
                        icon: "square.stack.3d.up.fill", target: 50, progress: total, family: "collection"),
            Achievement(id: "total250", title: "Archivist", detail: "Record 250 places in all",
                        icon: "books.vertical.fill", target: 250, progress: total, family: "collection"),
        ]

        // Coordinate and photo evidence is deliberately precomputed off the main actor.
        // Rendering achievements must only read the compact snapshot.
        let explorerMetrics = explorer?.metrics ?? [:]
        items.append(contentsOf: explorerAchievements(explorerMetrics))

        if let maplight {
            let area = Int(maplight.landSquareKilometers.rounded(.down))
            items.append(contentsOf: [
                Achievement(id: "maplight-first", title: "First Light",
                            detail: "Reveal 100 km² of land with Maplight",
                            icon: "sparkle", target: 100, progress: area, family: "maplight"),
                Achievement(id: "maplight-spark", title: "Spark",
                            detail: "Reveal 1,000 km² of land with Maplight",
                            icon: "sparkles", target: 1_000, progress: area, family: "maplight"),
                Achievement(id: "maplight-beacon", title: "Beacon",
                            detail: "Reveal 10,000 km² of land with Maplight",
                            icon: "light.beacon.max.fill", target: 10_000, progress: area, family: "maplight"),
                Achievement(id: "maplight-world", title: "World Aglow",
                            detail: "Reveal 100,000 km² of land with Maplight",
                            icon: "globe.americas.fill", target: 100_000, progress: area, family: "maplight")
            ])
        }

        // Visit-every-country-in-a-continent achievements (one per inhabited continent).
        let contIcon = ["AF": "globe.europe.africa.fill", "AS": "globe.asia.australia.fill",
                        "EU": "globe.europe.africa.fill", "NA": "globe.americas.fill",
                        "SA": "globe.americas.fill", "OC": "globe.asia.australia.fill"]
        for stat in appState.continentBreakdown(visitedCodes) where stat.total > 0 {
            let copy = localizedContinentCopy[stat.code]
                ?? (String(localized: "All of \(stat.code)"),
                    String(localized: "Visit every country in \(stat.code)"))
            items.append(Achievement(id: "continent-\(stat.code)",
                                     localizedTitle: copy.title,
                                     localizedDetail: copy.detail,
                                     icon: contIcon[stat.code] ?? "globe",
                                     target: stat.total, progress: stat.visited, family: "continent-\(stat.code)", category: .regions))
        }

        // Political / historical / regional country groups ("visit all NATO", etc.).
        for g in CountryGroups.all {
            let have = visitedCodes.intersection(g.members).count
            items.append(Achievement(id: "group-\(g.id)", title: g.title, detail: g.detail, icon: g.icon,
                                     target: g.count, progress: have, family: "group-\(g.id)", category: g.category))
        }

        return items
    }

    /// The user's achievements with unlock dates filled in (and newly-earned ones stamped).
    @MainActor
    static func forUser(_ marks: MarkController, _ appState: AppState) -> [Achievement] {
        let list = all(marks, appState)
        let snapshot = MaplightSnapshotStore.load()
        let targets = [
            "maplight-first": 100.0, "maplight-spark": 1_000.0,
            "maplight-beacon": 10_000.0, "maplight-world": 100_000.0
        ]
        var historical: [String: Date] = [:]
        for (id, target) in targets {
            if let year = snapshot.timeline.first(where: { $0.squareKilometers >= target })?.year {
                var components = DateComponents()
                components.calendar = Calendar(identifier: .gregorian)
                components.timeZone = TimeZone(secondsFromGMT: 0)
                components.year = year
                components.month = 12
                components.day = 31
                historical[id] = components.date
            }
        }

        let discovery = AchievementExplorerSnapshotStore.load()
        let explorerMetrics = discovery?.metrics ?? [:]
        for achievement in list where achievement.isUnlocked
            && AchievementExplorerEngine.ids.contains(achievement.id) {
            if let date = explorerMetrics[achievement.id]?.reachedAt {
                historical[achievement.id] = date
            }
        }

        // First launch with this expanded catalog: seed everything the existing library already
        // satisfies before recording unlocks, so an upgrade does not produce forty celebrations.
        // Wait for the off-main photo pass, otherwise photo-only achievements would arrive later
        // and look newly earned.
        if discovery != nil && !AchievementExplorerSnapshotStore.hasBaselinedExistingLibrary {
            let fallback = marks.marks.map(\.createdAt).min() ?? .now
            for achievement in list where achievement.isUnlocked
                && AchievementExplorerEngine.ids.contains(achievement.id) {
                historical[achievement.id] = explorerMetrics[achievement.id]?.reachedAt ?? fallback
            }
            AchievementExplorerSnapshotStore.markExistingLibraryBaselined()
        }
        AchievementUnlocks.seed(historical)
        let mayRecordExplorer = discovery != nil
            || AchievementExplorerSnapshotStore.hasBaselinedExistingLibrary
        let unlockedIDs = list.filter(\.isUnlocked).map(\.id).filter {
            !AchievementExplorerEngine.ids.contains($0) || mayRecordExplorer
        }
        let dates = AchievementUnlocks.record(unlockedIDs: unlockedIDs)
        return list.map {
            var achievement = $0
            achievement.unlockedAt = dates[$0.id]
            if AchievementExplorerEngine.ids.contains($0.id), dates[$0.id] != nil {
                achievement.progress = max(achievement.progress, achievement.target)
            }
            return achievement
        }
    }

    /// Assign unlock dates from a provided map (used for a friend's snapshot).
    static func withUnlockDates(_ list: [Achievement], _ dates: [String: Date]) -> [Achievement] {
        list.map {
            var achievement = $0
            achievement.unlockedAt = dates[$0.id]
            if AchievementExplorerEngine.ids.contains($0.id), dates[$0.id] != nil {
                achievement.progress = max(achievement.progress, achievement.target)
            }
            return achievement
        }
    }

    /// Rebuild the compact photo-derived evidence snapshot away from the main actor. Repeated
    /// callers share one in-flight task, which covers launch, imports, filter edits, and opening
    /// the Achievements tab at the same time.
    @MainActor
    static func refreshExplorerDiscovery(_ marks: MarkController) async {
        #if !os(tvOS) && !APPCLIP
        while !Task.isCancelled {
            let key = explorerSourceKey(marks)
            let snapshot = await explorerRefreshMemo.value(for: key) {
                #if DEBUG || BENCH
                BenchProbe.shared.achievementRefreshStarted()
                #endif
                let input = explorerInput(marks)
                return Task.detached(priority: .utility) {
                    AchievementExplorerEngine.evaluate(
                        AchievementExplorerEngine.addingLocalPhotos(to: input))
                }
            }
            guard let snapshot, !Task.isCancelled else { return }
            // Imports, same-count edits and privacy changes can arrive while the worker runs.
            // Never publish their predecessor; retry against the current immutable source epoch.
            guard key == explorerSourceKey(marks) else { continue }
            AchievementExplorerSnapshotStore.save(snapshot)
            return
        }
        #endif
    }

    @MainActor
    static func requiredCountries(for achievementID: String) -> Set<String> {
        if achievementID.hasPrefix("group-"),
           let group = CountryGroups.all.first(where: { "group-\($0.id)" == achievementID }) {
            return group.members
        }
        if achievementID.hasPrefix("continent-") {
            let continent = String(achievementID.dropFirst("continent-".count))
            return Set(GazetteerService.shared.continentByISO2
                .filter { $0.value == continent }.map(\.key))
        }
        return AchievementExplorerEngine.requiredCountries[achievementID] ?? []
    }

    @MainActor
    static func mapCountries(for achievementID: String) -> Set<String> {
        let required = requiredCountries(for: achievementID)
        return required.isEmpty
            ? AchievementExplorerEngine.mapCountries[achievementID] ?? []
            : required
    }

    @MainActor
    private static func explorerInput(_ source: TravelDataSource) -> AchievementExplorerInput {
        source.achievementExplorerInput(status: .visited)
    }

    private static func explorerAchievements(
        _ metrics: [String: AchievementExplorerMetric]
    ) -> [Achievement] {
        func progress(_ id: String) -> Int { metrics[id]?.progress ?? 0 }
        return [
            Achievement(id: "explorer-line-crosser", title: "Line Crosser",
                        detail: "Record places north and south of the Equator",
                        icon: "line.diagonal", target: 2, progress: progress("explorer-line-crosser")),
            Achievement(id: "explorer-prime-time", title: "Prime Time",
                        detail: "Record places east and west of the Prime Meridian",
                        icon: "clock.fill", target: 2, progress: progress("explorer-prime-time")),
            Achievement(id: "explorer-four-hemispheres", title: "Four Hemispheres",
                        detail: "Reach the northeast, northwest, southeast, and southwest hemispheres",
                        icon: "circle.grid.cross.fill", target: 4, progress: progress("explorer-four-hemispheres")),
            Achievement(id: "explorer-polar", title: "Polar Explorer",
                        detail: "Record a place beyond either polar circle",
                        icon: "snowflake", target: 1, progress: progress("explorer-polar"), category: .nature),
            Achievement(id: "explorer-long-way", title: "Long Way Around",
                        detail: "Record two places at least 10,000 km apart",
                        icon: "arrow.left.and.right", target: 10_000, progress: progress("explorer-long-way")),
            Achievement(id: "explorer-antipodes", title: "Almost Antipodes",
                        detail: "Record two places at least 18,000 km apart",
                        icon: "globe", target: 18_000, progress: progress("explorer-antipodes")),
            Achievement(id: "explorer-around-world", title: "Around the World",
                        detail: "Cover 40,030 km across your chronological travel history",
                        icon: "globe.americas.fill", target: 40_030, progress: progress("explorer-around-world")),
            Achievement(id: "explorer-around-clock", title: "Around the Clock",
                        detail: "Reach 12 of the world's 24 longitudinal time bands",
                        icon: "clock.arrow.2.circlepath", target: 12, progress: progress("explorer-around-clock")),
            Achievement(id: "explorer-equator-collector", title: "Equator Collector",
                        detail: "Record places near the Equator in three countries",
                        icon: "globe.europe.africa.fill", target: 3, progress: progress("explorer-equator-collector"),
                        category: .nature),
            Achievement(id: "explorer-tropic-to-tropic", title: "Tropic to Tropic",
                        detail: "Record places near both the Tropic of Cancer and Tropic of Capricorn",
                        icon: "sun.max.fill", target: 2, progress: progress("explorer-tropic-to-tropic"),
                        category: .nature),

            Achievement(id: "explorer-return-ticket", title: "Return Ticket",
                        detail: "Return to the same country at least five years later",
                        icon: "arrow.uturn.backward.circle.fill", target: 5, progress: progress("explorer-return-ticket")),
            Achievement(id: "explorer-decade", title: "Decade of Discovery",
                        detail: "Build a dated travel history spanning ten years",
                        icon: "calendar.badge.clock", target: 10, progress: progress("explorer-decade")),
            Achievement(id: "explorer-four-seasons", title: "Four Seasons",
                        detail: "Photograph the same locality in all four seasons",
                        icon: "leaf.circle.fill", target: 4, progress: progress("explorer-four-seasons"),
                        category: .nature),
            Achievement(id: "explorer-then-now", title: "Then & Now",
                        detail: "Photograph the same locality at least ten years apart",
                        icon: "photo.on.rectangle.angled", target: 10, progress: progress("explorer-then-now")),
            Achievement(id: "explorer-sea-summit", title: "Sea to Summit",
                        detail: "Capture photos below 50 m and above 3,000 m elevation",
                        icon: "mountain.2.fill", target: 2, progress: progress("explorer-sea-summit"),
                        category: .nature),
            Achievement(id: "explorer-golden", title: "Chasing Gold",
                        detail: "Capture golden-hour photos in five countries",
                        icon: "sun.horizon.fill", target: 5, progress: progress("explorer-golden"),
                        category: .nature),
            Achievement(id: "explorer-blue-hour", title: "Blue Hour Atlas",
                        detail: "Capture blue-hour photos in five countries",
                        icon: "moon.haze.fill", target: 5, progress: progress("explorer-blue-hour"),
                        category: .nature),
            Achievement(id: "explorer-night-owl", title: "Night Owl",
                        detail: "Capture night photos in ten different cities",
                        icon: "moon.stars.fill", target: 10, progress: progress("explorer-night-owl")),
            Achievement(id: "explorer-megacity", title: "Megacity Circuit",
                        detail: "Record five urban areas with at least ten million inhabitants",
                        icon: "building.2.fill", target: 5, progress: progress("explorer-megacity"),
                        category: .regions),
            Achievement(id: "explorer-leap-day", title: "Leap Day Explorer",
                        detail: "Record a travel photo or place on February 29",
                        icon: "calendar.badge.plus", target: 1, progress: progress("explorer-leap-day")),

            Achievement(id: "explorer-guianas", title: "The Three Guianas",
                        detail: "Visit Guyana, Suriname, and French Guiana",
                        icon: "tree.fill", target: 3, progress: progress("explorer-guianas"), category: .regions),
            Achievement(id: "explorer-equator-patagonia", title: "Equator to Patagonia",
                        detail: "Record a South American place near the Equator and another south of 45°S",
                        icon: "arrow.up.and.down", target: 2, progress: progress("explorer-equator-patagonia"),
                        category: .regions),
            Achievement(id: "explorer-south-two-oceans", title: "Two-Ocean Continent",
                        detail: "Record South American places near both the Pacific and Atlantic coasts",
                        icon: "water.waves", target: 2, progress: progress("explorer-south-two-oceans"),
                        category: .regions),
            Achievement(id: "explorer-amazon-andes", title: "Amazon to Andes",
                        detail: "Record the Amazon biome and the high Andes above 2,500 m",
                        icon: "mountain.2.circle.fill", target: 2, progress: progress("explorer-amazon-andes"),
                        category: .nature),

            Achievement(id: "explorer-gulf-trifecta", title: "Gulf Trifecta",
                        detail: "Record Gulf-coast places in the United States, Mexico, and Cuba",
                        icon: "drop.triangle.fill", target: 3, progress: progress("explorer-gulf-trifecta"),
                        category: .regions),
            Achievement(id: "explorer-greater-antilles", title: "Greater Antilles",
                        detail: "Reach Cuba, Jamaica, Hispaniola, and Puerto Rico",
                        icon: "island.2.fill", target: 4, progress: progress("explorer-greater-antilles"),
                        category: .regions),
            Achievement(id: "explorer-caribbean-constellation", title: "Caribbean Constellation",
                        detail: "Visit five distinct Caribbean island countries or territories",
                        icon: "sparkles", target: 5, progress: progress("explorer-caribbean-constellation"),
                        category: .regions),
            Achievement(id: "explorer-two-gulfs", title: "Two Gulfs",
                        detail: "Record coastal places at both the American Gulf and Persian Gulf",
                        icon: "water.waves.and.arrow.trianglehead.up", target: 2, progress: progress("explorer-two-gulfs"),
                        category: .regions),

            Achievement(id: "explorer-african-compass", title: "African Compass",
                        detail: "Reach Northern, Western, Middle, Eastern, and Southern Africa",
                        icon: "location.north.circle.fill", target: 5, progress: progress("explorer-african-compass"),
                        category: .regions),
            Achievement(id: "explorer-africa-two-oceans", title: "Ocean to Ocean",
                        detail: "Record African places near both the Atlantic and Indian coasts",
                        icon: "arrow.left.and.right.circle.fill", target: 2, progress: progress("explorer-africa-two-oceans"),
                        category: .regions),
            Achievement(id: "explorer-sahara-savanna", title: "Sahara to Savanna",
                        detail: "Record places in both the Sahara and an African savanna",
                        icon: "sun.dust.fill", target: 2, progress: progress("explorer-sahara-savanna"),
                        category: .nature),
            Achievement(id: "explorer-island-africa", title: "Island Africa",
                        detail: "Visit three of Africa's six sovereign island nations",
                        icon: "island.2", target: 3, progress: progress("explorer-island-africa"),
                        category: .regions),

            Achievement(id: "explorer-arabian-seven", title: "Arabian Seven",
                        detail: "Visit all seven core countries of the Arabian Peninsula",
                        icon: "7.circle.fill", target: 7, progress: progress("explorer-arabian-seven"),
                        category: .regions),
            Achievement(id: "explorer-red-sea-shores", title: "Red Sea, Two Shores",
                        detail: "Record places on both the African and Asian shores of the Red Sea",
                        icon: "water.waves", target: 2, progress: progress("explorer-red-sea-shores"),
                        category: .regions),
            Achievement(id: "explorer-nile-euphrates", title: "Nile to Euphrates",
                        detail: "Record places near both the Nile and Euphrates rivers",
                        icon: "water.waves", target: 2,
                        progress: progress("explorer-nile-euphrates"), category: .regions),
            Achievement(id: "explorer-three-seas", title: "Three Seas",
                        detail: "Reach the eastern Mediterranean, Red Sea, and Persian Gulf",
                        icon: "water.waves.and.arrow.trianglehead.up", target: 3, progress: progress("explorer-three-seas"),
                        category: .regions),

            Achievement(id: "explorer-tasman", title: "Tasman Pair",
                        detail: "Visit Australia and New Zealand",
                        icon: "bird.fill", target: 2, progress: progress("explorer-tasman"), category: .regions),
            Achievement(id: "explorer-melanesia", title: "Melanesian Mosaic",
                        detail: "Visit three sovereign countries in Melanesia",
                        icon: "square.grid.3x3.fill", target: 3, progress: progress("explorer-melanesia"),
                        category: .regions),
            Achievement(id: "explorer-micronesia", title: "Micronesian Stars",
                        detail: "Visit three sovereign countries in Micronesia",
                        icon: "star.circle.fill", target: 3, progress: progress("explorer-micronesia"),
                        category: .regions),
            Achievement(id: "explorer-polynesian-triangle", title: "Polynesian Triangle",
                        detail: "Reach Hawaiʻi, Aotearoa/New Zealand, and Rapa Nui",
                        icon: "triangle.fill", target: 3, progress: progress("explorer-polynesian-triangle"),
                        category: .regions),
        ]
    }
}

enum AchievementCategory: String, CaseIterable, Identifiable {
    case milestones, regions, politics, arts, science, nature, economics
    var id: String { rawValue }
    var label: String {
        switch self {
        case .milestones: String(localized: "Milestones")
        case .regions: String(localized: "Regions")
        case .politics: String(localized: "Politics")
        case .arts: String(localized: "Arts & Music")
        case .science: String(localized: "Science & Tech")
        case .nature: String(localized: "Nature & Geology")
        case .economics: String(localized: "Economics")
        }
    }
}

enum AchievementSort: String, CaseIterable, Identifiable {
    case standard, closest, recent, az
    var id: String { rawValue }
    var label: String {
        switch self {
        case .standard: String(localized: "Default")
        case .closest: String(localized: "Closest to unlock")
        case .recent: String(localized: "Recently unlocked")
        case .az: String(localized: "A to Z")
        }
    }
}

enum AchievementFilter: String, CaseIterable, Identifiable {
    case all, completed, inProgress
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: String(localized: "All")
        case .completed: String(localized: "Completed")
        case .inProgress: String(localized: "In progress")
        }
    }
}

/// Gamification tier for the highest achievements in a family (bronze → platinum).
enum MedalTier: Int, CaseIterable, Comparable {
    case bronze, silver, gold, platinum
    static func < (l: MedalTier, r: MedalTier) -> Bool { l.rawValue < r.rawValue }
    var label: String {
        switch self {
        case .bronze: String(localized: "Bronze")
        case .silver: String(localized: "Silver")
        case .gold: String(localized: "Gold")
        case .platinum: String(localized: "Platinum")
        }
    }
    var color: Color {
        switch self {
        case .bronze: Color(red: 0.80, green: 0.50, blue: 0.27)
        case .silver: Color(red: 0.74, green: 0.76, blue: 0.80)
        case .gold: Color(red: 0.98, green: 0.78, blue: 0.25)
        case .platinum: Color(red: 0.64, green: 0.87, blue: 0.93)
        }
    }
    var icon: String { "trophy.fill" }
}

/// A small tinted medal indicating an achievement's tier within its family.
struct MedalBadge: View {
    let tier: MedalTier
    var size: CGFloat = 14
    var body: some View {
        Image(systemName: tier.icon)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(tier.color)
            .shadow(color: tier.color.opacity(0.6), radius: 2)
            .accessibilityLabel("\(tier.label) tier")
    }
}

extension Achievements {
    /// Smart text match: title + detail, plus (for country-group / continent achievements)
    /// the member country names + continent name, so "Japan" surfaces every group/continent
    /// that includes Japan.
    @MainActor
    static func matches(_ a: Achievement, query: String) -> Bool {
        let needle = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return true }
        var hay = (a.title + " " + a.detail).lowercased()
        let gaz = GazetteerService.shared
        if a.id.hasPrefix("group-"), let g = CountryGroups.all.first(where: { "group-\($0.id)" == a.id }) {
            hay += " " + g.members.compactMap { gaz.countryName(forISO2: $0)?.lowercased() }.joined(separator: " ")
        } else if a.id.hasPrefix("continent-") {
            let cc = String(a.id.dropFirst("continent-".count))
            hay += " " + (gaz.continentNames[cc] ?? "").lowercased()
            for (iso, c) in gaz.continentByISO2 where c == cc {
                hay += " " + (gaz.countryName(forISO2: iso)?.lowercased() ?? "")
            }
        } else if let required = AchievementExplorerEngine.requiredCountries[a.id] {
            hay += " " + required.compactMap {
                gaz.countryName(forISO2: $0)?.lowercased()
            }.joined(separator: " ")
        }
        return hay.contains(needle)
    }

    /// Continent codes an achievement spans, for the continent filter. A continent achievement is
    /// its own continent; a country group spans its members' continents; milestones span none
    /// (worldwide, hidden when a single continent is chosen).
    @MainActor
    static func continents(of a: Achievement) -> Set<String> {
        let gaz = GazetteerService.shared
        if a.id.hasPrefix("continent-") { return [String(a.id.dropFirst("continent-".count))] }
        if a.id.hasPrefix("group-"), let g = CountryGroups.all.first(where: { "group-\($0.id)" == a.id }) {
            return Set(g.members.compactMap { gaz.continentByISO2[$0] })
        }
        if let continents = AchievementExplorerEngine.continentsByID[a.id] { return continents }
        return []
    }

    /// Medal tier for an achievement among its family's tiers: the up-to-4 highest targets map to
    /// bronze → platinum (highest = platinum). Solo families (no ladder) have none.
    static func medalTier(of a: Achievement, among family: [Achievement]) -> MedalTier? {
        let sorted = family.sorted { $0.target < $1.target }
        guard sorted.count >= 2 else { return nil }
        let top = Array(sorted.suffix(4))
        guard let idx = top.firstIndex(where: { $0.id == a.id }) else { return nil }
        return Array(MedalTier.allCases.suffix(top.count))[idx]   // e.g. 3 tiers → [silver, gold, platinum]
    }

    /// Medal tiers for every achievement, computed per family (id → tier). For badges/cards.
    static func medalTiers(_ items: [Achievement]) -> [String: MedalTier] {
        var out: [String: MedalTier] = [:]
        for (_, family) in Dictionary(grouping: items, by: \.group) {
            for a in family { if let t = medalTier(of: a, among: family) { out[a.id] = t } }
        }
        return out
    }
}

struct AchievementsView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @State private var query = ""
    @State private var sort: AchievementSort = .closest   // default: closest to completion
    @State private var filter: AchievementFilter = .all
    @State private var category: AchievementCategory? = nil
    @State private var continent: String? = nil           // nil = worldwide
    @State private var items: [Achievement] = []

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                #if !os(tvOS)
                almostThereCard
                #endif
                HStack {
                    Menu {
                        Picker("Show", selection: $filter) {
                            ForEach(AchievementFilter.allCases) { Text($0.label).tag($0) }
                        }
                    } label: { dropdown(filter.label, "line.3.horizontal.decrease") }
                    Spacer()
                    Menu {
                        Picker("Continent", selection: $continent) {
                            Text("Worldwide").tag(String?.none)
                            ForEach(continentOptions, id: \.code) { Text($0.name).tag(String?.some($0.code)) }
                        }
                    } label: { dropdown(continentName, "globe") }
                }
                AchievementsContent(items: items,
                                    accent: appState.accent(for: .visited),
                                    query: query, sort: sort, filter: filter,
                                    category: category, continent: continent, canOpenDetail: true, canShare: true)
                    #if !os(tvOS)
                    .tourAnchor(.achievements)
                    #endif
            }
            .padding()
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .navigationTitle("Achievements")
        .onAppear { recompute() }
        .onChange(of: marks.revision) { recompute() }
        .onChange(of: appState.countSignature) { recompute() }
        .onReceive(NotificationCenter.default.publisher(for: .achievementDiscoveryDidChange)) { _ in
            recompute()
        }
        .task(id: marks.revision) {
            await Achievements.refreshExplorerDiscovery(marks)
        }
        // Search / sort / inline title are the iPhone-iPad-Mac surface; the tvOS viewer
        // renders achievements through AchievementsContent directly (no search chrome).
        #if !os(tvOS)
        .frameContext("achievements")
        .mapsakeSensoryFeedback(.selection, trigger: filter)
        .mapsakeSensoryFeedback(.selection, trigger: continent)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Search by name, country, or continent")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort", selection: $sort) {
                        ForEach(AchievementSort.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Type", selection: $category) {
                        Text("All types").tag(AchievementCategory?.none)
                        ForEach(AchievementCategory.allCases) { Text($0.label).tag(AchievementCategory?.some($0)) }
                    }
                } label: {
                    Image(systemName: category == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
            }
        }
        #endif
    }

    #if !os(tvOS)
    /// Entry to the "Almost There" leverage screen (user tab only; not part of the shared
    /// AchievementsContent so it never leaks into friend or tvOS surfaces).
    private var almostThereCard: some View {
        NavigationLink {
            AlmostThereView()
                .environment(appState)
                .environment(marks)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.title3)
                    .foregroundStyle(appState.accent)
                    .frame(width: 42, height: 42)
                    .background(appState.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Almost There")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("The next countries that unlock the most")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.pressable)
    }
    #endif

    /// The full 200+ achievement set is expensive (trip grouping + group intersections), so it is
    /// computed only when the underlying data can change, never per search keystroke or filter tap.
    private func recompute() {
        items = Achievements.forUser(marks, appState)
    }

    private var continentOptions: [(code: String, name: String)] {
        GazetteerService.shared.continentNames
            .map { (code: $0.key, name: $0.value) }
            .sorted { $0.name < $1.name }
    }
    private var continentName: String {
        continent.flatMap { GazetteerService.shared.continentNames[$0] } ?? String(localized: "Worldwide")
    }
    private func dropdown(_ text: String, _ icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            Text(text)
            Image(systemName: "chevron.down").font(.caption2)
        }
        .font(.subheadline.weight(.medium))
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
    }
}

/// Earned achievements grouped into expandable per-family stacks, with locked ones below as
/// goals. Reused for the user and for a friend's shared achievements.
struct AchievementsContent: View {
    let items: [Achievement]
    let accent: Color
    let query: String
    let sort: AchievementSort
    let filter: AchievementFilter
    let category: AchievementCategory?
    let continent: String?
    let canOpenDetail: Bool            // the user's own tab and a friend's view open the detail card
    let canShare: Bool                 // only the user's OWN achievements share (not a friend's)
    /// Data behind the detail card (reached countries + date ranges). nil = the user's own marks; a
    /// friend's FriendData when viewing theirs.
    let detailSource: (any TravelDataSource)?
    @State private var expanded: Set<String> = []
    @State private var selected: Achievement?
    #if !os(tvOS)
    @State private var shareTarget: AchievementShare?
    @Environment(MarkController.self) private var marks
    #endif

    /// Computed ONCE per view construction (items are immutable for the view's lifetime); as a
    /// computed property this re-ran the full medal-tier grouping for every badge and stack row.
    private let tierMap: [String: MedalTier]

    init(items: [Achievement], accent: Color, query: String = "",
         sort: AchievementSort = .standard, filter: AchievementFilter = .all,
         category: AchievementCategory? = nil, continent: String? = nil,
         canOpenDetail: Bool = false, canShare: Bool = false, detailSource: (any TravelDataSource)? = nil) {
        self.items = items
        self.tierMap = Achievements.medalTiers(items)
        self.accent = accent
        self.query = query
        self.sort = sort
        self.filter = filter
        self.category = category
        self.continent = continent
        self.canOpenDetail = canOpenDetail
        self.canShare = canShare
        self.detailSource = detailSource
    }

    /// Items passing the current search query + type + continent filters.
    private var visible: [Achievement] {
        items.filter { a in
            (category == nil || a.category == category) &&
            (continent == nil || Achievements.continents(of: a).contains(continent!)) &&
            (query.isEmpty || Achievements.matches(a, query: query))
        }
    }
    private var earned: [Achievement] { filter == .inProgress ? [] : visible.filter(\.isUnlocked) }
    private var locked: [Achievement] { filter == .completed ? [] : visible.filter { !$0.isUnlocked } }

    /// Earned achievements grouped by family, each sorted by tier; ordered per the sort.
    /// Every comparator has a deterministic tiebreaker (the group key) so ties don't reshuffle
    /// on re-render — e.g. many achievements unlocked the same day, or expanding/collapsing a
    /// stack. Swift's `sorted` isn't stable, so without the tiebreaker the list jumps around.
    private var stacks: [(group: String, tiers: [Achievement])] {
        let grouped = Dictionary(grouping: earned, by: \.group)
            .map { (group: $0.key, tiers: $0.value.sorted { ($0.target, $0.id) < ($1.target, $1.id) }) }
        switch sort {
        case .az:
            return grouped.sorted {
                let a = $0.tiers.last?.title ?? "", b = $1.tiers.last?.title ?? ""
                if a.localizedCaseInsensitiveCompare(b) != .orderedSame {
                    return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
                }
                return $0.group < $1.group
            }
        default:   // standard / recent / closest → newest-earned first
            return grouped.sorted {
                let l = $0.tiers.last?.unlockedAt ?? .distantPast, r = $1.tiers.last?.unlockedAt ?? .distantPast
                if l != r { return l > r }
                return $0.group < $1.group
            }
        }
    }

    private var lockedSorted: [Achievement] {
        switch sort {
        case .az: locked.sorted {
            if $0.title.localizedCaseInsensitiveCompare($1.title) != .orderedSame {
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
            return $0.id < $1.id
        }
        default:  locked.sorted {   // closest to unlock, then a stable id tiebreaker
            $0.fraction != $1.fraction ? $0.fraction > $1.fraction : $0.id < $1.id
        }
        }
    }

    private let cols = [GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        VStack(spacing: 16) {
            Text("\(items.filter(\.isUnlocked).count) of \(items.count) unlocked")
                .font(.subheadline).foregroundStyle(.secondary)
                .contentTransition(.numericText())

            if !stacks.isEmpty {
                VStack(spacing: 12) {
                    ForEach(stacks, id: \.group) { stack in
                        AchievementStack(tiers: stack.tiers, accent: accent,
                                         isExpanded: expanded.contains(stack.group),
                                         toggle: {
                                             withAnimation(.snappy) {
                                                 if expanded.contains(stack.group) { expanded.remove(stack.group) }
                                                 else { expanded.insert(stack.group) }
                                             }
                                         },
                                         medalFor: { tierMap[$0.id] },
                                         onSelect: { if canOpenDetail { selected = $0 } },
                                         onShare: { shareFamily(stack.tiers) })
                    }
                }
            }

            if !locked.isEmpty {
                if filter != .completed {
                    Text("Goals")
                        .font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                }
                LazyVGrid(columns: cols, spacing: 14) {
                    ForEach(lockedSorted) { a in
                        AchievementBadge(achievement: a, unlockedColor: accent,
                                         medal: tierMap[a.id], onTap: { if canOpenDetail { selected = a } },
                                         onShare: { shareFamily([a]) })
                    }
                }
            }

            if stacks.isEmpty && locked.isEmpty {
                ContentUnavailableView.search
                    .padding(.top, 40)
            }
        }
        .mapsakeSensoryFeedback(.selection, trigger: filter)
        #if !os(tvOS)
        .sheet(item: $selected) { a in
            AchievementDetailView(achievement: a, accent: accent, tier: tierMap[a.id], source: detailSource)
        }
        .fullScreenCover(item: $shareTarget) { s in
            PassportShareView(
                kind: .achievements, data: .placeholder(accent: accent), breakdown: [],
                cardOverride: { theme in
                    AnyView(AchievementShareCard(achievement: s.top, tiers: s.tiers, tierMap: tierMap,
                                                 required: s.required, focus: s.focus,
                                                 reached: s.reached, accent: accent, theme: theme))
                },
                headerTitle: s.top.title)
        }
        #endif
    }

    /// Long-press handler: build the share payload for a family (or single achievement) and present.
    /// Only the user's OWN achievements share; a friend's are view-only.
    private func shareFamily(_ tiers: [Achievement]) {
        #if !os(tvOS)
        guard canShare, let top = tiers.last ?? tiers.first else { return }
        shareTarget = shareInfo(top: top, tiers: tiers)
        #endif
    }

    #if !os(tvOS)
    /// Resolve the achievement's lens + spanned countries + which the user has reached (mirrors
    /// AchievementDetailView), so the share card's map renders correctly. Uses the friend's data
    /// when viewing theirs, else the user's marks.
    private func shareInfo(top: Achievement, tiers: [Achievement]) -> AchievementShare {
        let src: any TravelDataSource = detailSource ?? marks
        let lens: TravelStatus = {
            switch top.id {
            case "lived", "lived3": return .lived
            case "next", "next10": return .next
            default: return .visited
            }
        }()
        let userVisited = src.countryCodes(status: lens)
        let required = Achievements.requiredCountries(for: top.id)
        let focus = Achievements.mapCountries(for: top.id)
        let reached = focus.isEmpty ? userVisited : focus.intersection(userVisited)
        return AchievementShare(
            top: top, tiers: tiers, required: required, focus: focus, reached: reached)
    }
    #endif
}

/// The payload for a long-press achievement share (one achievement or a stacked family).
struct AchievementShare: Identifiable {
    let id = UUID()
    let top: Achievement
    let tiers: [Achievement]
    let required: Set<String>
    let focus: Set<String>
    let reached: Set<String>
}

/// A stack of earned achievements in one family. Collapsed shows the top tier + a "+N" chip;
/// tapping expands the earned tiers (with unlock dates); tapping again restacks.
struct AchievementStack: View {
    let tiers: [Achievement]      // earned, ascending by target
    let accent: Color
    let isExpanded: Bool
    let toggle: () -> Void
    var medalFor: (Achievement) -> MedalTier? = { _ in nil }
    var onSelect: (Achievement) -> Void = { _ in }
    /// Long-press to share the whole family (the stack) as a card.
    var onShare: () -> Void = {}

    private var top: Achievement { tiers.last ?? tiers[0] }
    private var stackable: Bool { tiers.count > 1 }

    var body: some View {
        VStack(spacing: 0) {
            Button { if stackable { toggle() } else { onSelect(top) } } label: {
                HStack(spacing: 14) {
                    AchievementIcon(achievement: top, point: 22, color: accent)
                        .frame(width: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(top.title).font(.headline).foregroundStyle(.primary)
                        Text(top.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    if let medal = medalFor(top) { MedalBadge(tier: medal) }
                    if stackable {
                        Text("+\(tiers.count - 1)")
                            .font(.caption.weight(.bold)).padding(.horizontal, 8).padding(.vertical, 4)
                            .background(accent.opacity(0.18), in: Capsule()).foregroundStyle(accent)
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if let d = top.unlockedAt {
                        Text(d.formatted(.dateTime.month(.abbreviated).day().year()))
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                .padding().contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .mapsakeSensoryFeedback(.selection, trigger: isExpanded)

            if isExpanded {
                ForEach(tiers.reversed()) { tier in
                    Divider().overlay(Color.primary.opacity(0.06)).padding(.leading, 16)
                    HStack(spacing: 12) {
                        AchievementIcon(achievement: tier, point: 17, color: accent).frame(width: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(tier.title).font(.subheadline.weight(.semibold))
                            Text(tier.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if let medal = medalFor(tier) { MedalBadge(tier: medal, size: 12) }
                        if let d = tier.unlockedAt {
                            Text(d.formatted(.dateTime.month(.abbreviated).day().year()))
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.horizontal).padding(.vertical, 9)
                    .contentShape(Rectangle())
                    .onTapGesture { onSelect(tier) }
                }
            }
        }
        .background {
            // A subtle "deck" edge behind the card hints that it's a stack.
            if stackable && !isExpanded {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.ultraThinMaterial)
                        .scaleEffect(0.96).offset(y: 8).opacity(0.6)
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.ultraThinMaterial)
                        .scaleEffect(0.98).offset(y: 4).opacity(0.8)
                }
            }
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(accent.opacity(0.35), lineWidth: 1))
        #if !os(tvOS)
        // High priority so a hold beats the row's expand button (a quick tap still expands).
        .highPriorityGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in onShare() })
        #endif
    }
}

struct AchievementBadge: View {
    let achievement: Achievement
    let unlockedColor: Color
    var medal: MedalTier? = nil
    var onTap: (() -> Void)? = nil
    /// Long-press to share this achievement as a card.
    var onShare: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 8) {
            AchievementIcon(achievement: achievement, point: 28,
                            color: achievement.isUnlocked ? unlockedColor : Color.secondary)
                .frame(height: 34)
                // A soft accent halo behind earned icons (scheme-agnostic; just a glow).
                .shadow(color: achievement.isUnlocked ? (medal?.color ?? unlockedColor).opacity(0.45) : .clear,
                        radius: 10)
            Text(achievement.title)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2, reservesSpace: true)
            Text(achievement.detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2, reservesSpace: true)

            if achievement.isUnlocked {
                Label(achievement.unlockedAt.map { $0.formatted(.dateTime.month(.abbreviated).day().year()) }
                      ?? String(localized: "Achievement unlocked"),
                      systemImage: "checkmark.seal.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(unlockedColor)
                    .lineLimit(1)
            } else {
                ProgressView(value: achievement.fraction).tint(.secondary)
                Text("\(achievement.progress) / \(achievement.target)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .contentTransition(.numericText())
            }
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(achievement.isUnlocked ? (medal?.color ?? unlockedColor).opacity(0.4) : .clear, lineWidth: 1)
        )
        .overlay(alignment: .topTrailing) {
            if let medal { MedalBadge(tier: medal).padding(8) }
        }
        .opacity(achievement.isUnlocked ? 1 : 0.72)
        .contentShape(Rectangle())
        .onTapGesture { onTap?() }
        #if !os(tvOS)
        // High priority so a hold beats the tap (a quick tap falls through to onTapGesture; the
        // old plain .onLongPressGesture alongside .onTapGesture stopped firing).
        .highPriorityGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in onShare?() })
        #endif
    }
}

#Preview {
    NavigationStack { AchievementsView() }
        .environment(AppState())
        .environment(MarkController())
        .preferredColorScheme(.dark)
}

// MARK: - Achievement icon

/// The icon shown for an achievement. Most use their SF Symbol; a few well-known achievements get
/// bespoke artwork. The European Union shows its full twelve-star ring instead of a single star.
/// `hierarchical` keeps the soft multi-layer symbol look (off for flat contexts like the celebration list).
struct AchievementIcon: View {
    let achievement: Achievement
    var point: CGFloat
    var color: Color
    var hierarchical: Bool = true

    var body: some View {
        Group {
            if achievement.id == "group-eu" {
                EUStarsRing(color: color)
                    .frame(width: point * 1.2, height: point * 1.2)
            } else {
                Image(systemName: achievement.icon)
                    .font(.system(size: point))
                    .symbolRenderingMode(hierarchical ? .hierarchical : .monochrome)
                    .foregroundStyle(color)
            }
        }
    }
}

/// The European Union's circle of twelve stars (tinted by the achievement color so it dims when
/// locked), drawn as upright five-pointed stars evenly spaced around a ring, like the EU flag.
struct EUStarsRing: View {
    var color: Color

    var body: some View {
        Canvas { ctx, size in
            let dim = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let ringRadius = dim * 0.37
            let starRadius = dim * 0.11
            for i in 0..<12 {
                let angle = Double(i) / 12.0 * 2.0 * .pi - .pi / 2.0
                let p = CGPoint(x: center.x + ringRadius * CGFloat(cos(angle)),
                                y: center.y + ringRadius * CGFloat(sin(angle)))
                ctx.fill(Self.star(center: p, outer: starRadius), with: .color(color))
            }
        }
    }

    /// An upright five-pointed star centered at `center`.
    static func star(center: CGPoint, outer: CGFloat) -> Path {
        var path = Path()
        let inner = outer * 0.4
        for step in 0..<10 {
            let r = step.isMultiple(of: 2) ? outer : inner
            let angle = Double(step) / 10.0 * 2.0 * .pi - .pi / 2.0
            let pt = CGPoint(x: center.x + r * CGFloat(cos(angle)),
                             y: center.y + r * CGFloat(sin(angle)))
            if step == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()
        return path
    }
}
