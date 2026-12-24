//
//  FeatureEngineBench.swift
//  MapsakeBenchTests
//
//  Deterministic coverage for feature engines that sit behind Profile, Atlas data maps,
//  Passport drill-downs, the timeline, ambient mode, and app navigation.
//

import CoreLocation
import SwiftData
import UIKit
import XCTest
@testable import Mapsake

final class FeatureEngineBench: XCTestCase {

    private let sizes: [(BenchFixtures.Tier, Int)] = [(.small, 20), (.medium, 10), (.stress, 4)]

    func test_dataMap() {
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let marks = BenchWorld.seededMarks(tier: tier).marks.marks
            for metric in [DataMapMetric.time, .recency] {
                var values: [String: Double] = [:]
                var normalized: [String: Double] = [:]
                var colorCount = 0
                var swatchCount = 0
                Bench.measure("datamap.\(metric.rawValue)@\(tier.rawValue)", tier: tier,
                              iterations: iterations) {
                    values = DataMapMetric.values(marks, metric)
                    normalized = DataMapMetric.normalized(values, metric)
                    colorCount = DataMapMetric.colors(marks, metric).count
                    swatchCount = DataMapMetric.swatches(marks, metric).count
                }
                XCTAssertFalse(values.isEmpty)
                XCTAssertEqual(normalized.count, values.count)
                XCTAssertEqual(colorCount, values.count)
                XCTAssertEqual(swatchCount, values.count)
            }
        }
    }

    func test_raritySummary() {
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let countries = Set(BenchFixtures.countryCodes(tier: tier))
            var summary: RaritySummary?
            Bench.measure("rarity.summary@\(tier.rawValue)", tier: tier,
                          iterations: iterations, batch: 10) {
                summary = RaritySummary.build(countryISOs: countries)
            }
            XCTAssertNotNil(summary)
            XCTAssertGreaterThan(summary?.allItems.count ?? 0, 0)
        }
    }

    func test_almostThere() {
        let appState = BenchWorld.appState
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let world = BenchWorld.seededMarks(tier: tier)
            let achievements = Achievements.all(world.marks, appState)
            var moves: [AlmostThereMove] = []
            var milestone: CountryMilestone?
            Bench.measure("achievements.almostThere@\(tier.rawValue)", tier: tier,
                          iterations: iterations) {
                moves = AlmostThere.moves(world.marks, appState,
                                          achievements: achievements)
                milestone = AlmostThere.nextCountryMilestone(achievements)
            }
            XCTAssertLessThanOrEqual(moves.count, 25)
            XCTAssertTrue(!moves.isEmpty || milestone != nil)
        }
    }

    func test_passportSubregions() {
        let continents = ["AF", "AS", "EU", "NA", "SA", "OC"]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let world = BenchWorld.seededMarks(tier: tier)
            let visited = world.marks.countryCodes(status: .visited)
            let regions = Set(world.marks.marks.compactMap { mark in
                mark.kind == .region ? mark.gazetteerID : nil
            })
            var rowCount = 0
            Bench.measure("passport.subregions@\(tier.rawValue)", tier: tier,
                          iterations: iterations, batch: 10) {
                rowCount = continents.reduce(0) { count, continent in
                    count + PassportSubregions.breakdown(
                        continent: continent,
                        visitedCountries: visited,
                        visitedRegions: regions).count
                }
            }
            XCTAssertGreaterThan(rowCount, 20)
        }
    }

    func test_timelineGroup() {
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let marks = BenchWorld.seededMarks(tier: tier).marks.marks
            var trips: [Trip] = []
            Bench.measure("timeline.group@\(tier.rawValue)", tier: tier,
                          iterations: iterations) {
                trips = Trip.group(marks)
            }
            XCTAssertFalse(trips.isEmpty)
            let groupedIDs = Set(trips.flatMap(\.stops).map(\.id))
            let datedLeafIDs = Set(marks.filter {
                $0.startDate != nil
                    && ($0.kind == .city || $0.kind == .airport || $0.kind == .custom)
            }.map(\.id))
            XCTAssertTrue(datedLeafIDs.isSubset(of: groupedIDs),
                          "grouping must retain every dated leaf while suppressing hierarchy ancestors")
        }
    }

    func test_timelineAllPlaceLevels() {
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let marks = BenchWorld.seededMarks(tier: tier).marks.marks
            let datesBefore = Dictionary(uniqueKeysWithValues: marks.map {
                ($0.id, ($0.startDate, $0.endDate))
            })
            var trips: [Trip] = []
            Bench.measure("timeline.allPlaceLevels@\(tier.rawValue)",
                          op: "timeline.allPlaceLevels", tier: tier,
                          iterations: iterations) {
                trips = Trip.group(marks, includeHierarchy: true)
            }
            XCTAssertFalse(trips.isEmpty)
            for mark in marks {
                XCTAssertEqual(mark.startDate, datesBefore[mark.id]?.0)
                XCTAssertEqual(mark.endDate, datesBefore[mark.id]?.1)
            }
        }
    }

    func test_timelineSavedPhotoEnrichment() {
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let marks = BenchWorld.seededMarks(tier: tier).marks.marks
            guard let dated = marks.first(where: { $0.startDate != nil }) else {
                XCTFail("fixture should contain a dated place")
                continue
            }
            let saved = SavedTrip(stopIDs: [dated.id], title: "Kept by user",
                                  notes: "Never rewrite this",
                                  startDate: dated.startDate, endDate: dated.endDate)
            let before = marks.map(BackupService.MarkDTO.init)
            let savedIDs = saved.stopIDs
            var trips: [Trip] = []
            Bench.measure("timeline.savedPhotoEnrichment@\(tier.rawValue)",
                          op: "timeline.savedPhotoEnrichment", tier: tier,
                          iterations: iterations) {
                trips = Trip.assemble(marks: marks, savedTrips: [saved], includeHierarchy: true)
            }
            XCTAssertFalse(trips.isEmpty)
            XCTAssertEqual(saved.stopIDs, savedIDs)
            XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before,
                           "Travel History projection must never rewrite user data")
        }
    }

    @MainActor
    func test_timelineImportedTripSplitProjection() {
        let counts: [BenchFixtures.Tier: Int] = [.small: 120, .medium: 800, .stress: 8_000]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let markCount = counts[tier] ?? 120
            let marks = (0..<markCount).map { index in
                let trip = index / 4
                let position = index % 4
                let day = BenchFixtures.baseDate.addingTimeInterval(
                    Double((trip * 20 + position) * 86_400))
                return PlaceMark(
                    status: .visited, kind: .city, gazetteerID: "split-\(index)",
                    name: "City \(index)", countryISO2: "DE",
                    startDate: day, endDate: day, source: .imported)
            }
            let saved = stride(from: 0, to: marks.count, by: 4).flatMap { start -> [SavedTrip] in
                let midpoint = min(start + 2, marks.count)
                let end = min(start + 4, marks.count)
                guard midpoint > start, end > midpoint else { return [] }
                return [
                    SavedTrip(
                        stopIDs: Array(marks[start..<midpoint]).map(\.id),
                        startDate: marks[start].startDate, endDate: marks[midpoint - 1].endDate),
                    SavedTrip(
                        stopIDs: Array(marks[midpoint..<end]).map(\.id),
                        startDate: marks[midpoint].startDate, endDate: marks[end - 1].endDate),
                ]
            }
            let placeDataBefore = marks.map(BackupService.MarkDTO.init)
            var trips: [Trip] = []

            Bench.measure(
                "timeline.importedTripSplitProjection@\(tier.rawValue)",
                op: "timeline.importedTripSplitProjection", tier: tier,
                iterations: iterations
            ) {
                trips = Trip.assemble(marks: marks, savedTrips: saved)
            }

            XCTAssertEqual(trips.count, saved.count)
            XCTAssertTrue(trips.allSatisfy { $0.stops.count == 2 })
            XCTAssertEqual(marks.map(BackupService.MarkDTO.init), placeDataBefore,
                           "split projection must not mutate imported place data")
        }
    }

    @MainActor
    func test_timelineRepeatVisitProjection() {
        let counts: [BenchFixtures.Tier: Int] = [.small: 120, .medium: 800, .stress: 8_000]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let oldVisit = BenchFixtures.baseDate
            let newVisit = oldVisit.addingTimeInterval(180 * 86_400)
            let marks = (0..<(counts[tier] ?? 120)).map { index in
                PlaceMark(
                    status: .visited, kind: .city, gazetteerID: "repeat-\(index)",
                    name: "Repeat city \(index)", countryISO2: "DE",
                    startDate: oldVisit, endDate: newVisit,
                    presenceDays: [newVisit], photoCount: 1, source: .imported)
            }
            let saved = SavedTrip(
                stopIDs: marks.map(\.id), title: "Later visit", notes: "Keep exactly",
                startDate: newVisit, endDate: newVisit)
            let placeDataBefore = marks.map(BackupService.MarkDTO.init)
            let sidecarBefore = saved
            var trips: [Trip] = []

            Bench.measure(
                "timeline.repeatVisitProjection@\(tier.rawValue)",
                op: "timeline.repeatVisitProjection", tier: tier, iterations: iterations
            ) {
                trips = Trip.assemble(marks: marks, savedTrips: [saved])
            }

            XCTAssertEqual(trips.count, 2)
            XCTAssertEqual(trips.sorted { $0.start < $1.start }.map(\.start),
                           [oldVisit, newVisit])
            XCTAssertNil(trips.min { $0.start < $1.start }?.saved)
            XCTAssertEqual(trips.max { $0.start < $1.start }?.saved?.id, saved.id)
            for trip in trips {
                XCTAssertEqual(Set(trip.stops.map(\.id)), Set(marks.map(\.id)),
                               "each repeat occurrence retains every original stop")
            }
            XCTAssertEqual(marks.map(BackupService.MarkDTO.init), placeDataBefore,
                           "repeat-visit projection must never mutate travel data")
            XCTAssertEqual(saved, sidecarBefore)
        }
    }

    func test_countryTravelFactsProjection() {
        guard BenchTiers.includes(.small) else { return }
        let gazetteer = GazetteerService.shared
        let countries = gazetteer.countries()
        var factCount = 0
        var capitalCount = 0
        var populationCount = 0
        var plugCount = 0
        Bench.measure(
            "atlas.countryTravelFacts@small",
            tier: .small, iterations: 12
        ) {
            factCount = 0
            capitalCount = 0
            populationCount = 0
            plugCount = 0
            for country in countries {
                guard let facts = gazetteer.countryTravelFacts(iso2: country.rawID) else {
                    continue
                }
                factCount += 1
                capitalCount += facts.capital == nil ? 0 : 1
                populationCount += facts.population == nil ? 0 : 1
                plugCount += facts.plugTypes.count
            }
        }
        XCTAssertEqual(factCount, countries.count)
        XCTAssertGreaterThanOrEqual(capitalCount, 240)
        XCTAssertGreaterThanOrEqual(populationCount, 245)
        XCTAssertGreaterThan(plugCount, 0)
    }

    func test_countrySolarProjection() throws {
        guard BenchTiers.includes(.small) else { return }
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        var events: SolarDayEvents?
        Bench.measure(
            "atlas.countrySolar@small", tier: .small, iterations: 20
        ) {
            events = SolarDayEngine.events(
                on: BenchFixtures.baseDate,
                latitude: 52.52, longitude: 13.405, timeZone: timeZone)
        }
        XCTAssertNotNil(events?.sunrise)
        XCTAssertNotNil(events?.sunset)
    }

    func test_worldClockBuild() {
        let citySpecs = [
            ("New York City", "5128581", "US"), ("Toronto", "6167865", "CA"),
            ("Berlin", "2950159", "DE"), ("Tokyo", "1850147", "JP"),
            ("Cape Town", "3369157", "ZA"), ("Sydney", "2147714", "AU"),
            ("São Paulo", "3448439", "BR"),
        ]
        let base = citySpecs.map { name, id, country in
            PlaceMark(status: .visited, kind: .city, gazetteerID: id, name: name,
                      countryISO2: country, source: .manual)
        }
        let counts: [BenchFixtures.Tier: Int] = [.small: 1_000, .medium: 10_000, .stress: 50_000]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let marks = (0..<(counts[tier] ?? base.count)).map { base[$0 % base.count] }
            let before = base.map(BackupService.MarkDTO.init)
            var clocks: [WorldClockEntry] = []
            Bench.measure("worldClock.build@\(tier.rawValue)", op: "worldClock.build",
                          tier: tier, iterations: iterations) {
                clocks = WorldClockEngine.entries(from: marks)
            }
            XCTAssertEqual(clocks.count, base.count)
            XCTAssertEqual(base.map(BackupService.MarkDTO.init), before,
                           "World Clock must remain a read-only projection")
        }
    }

    func test_worldClockRepeatedReferencesPreserveDistinctVisitsAndLaterEdits() throws {
        let older = PlaceMark(status: .visited, kind: .city, gazetteerID: "2950159",
                              name: "Earlier Berlin visit", countryISO2: "DE", note: "Keep older")
        let newer = PlaceMark(status: .lived, kind: .city, gazetteerID: "2950159",
                              name: "Later Berlin stay", countryISO2: "DE", note: "Keep newer")
        let planned = PlaceMark(status: .next, kind: .city, gazetteerID: "2950159",
                                name: "Future Berlin", countryISO2: "DE", note: "Keep plan")
        older.updatedAt = Date(timeIntervalSince1970: 100)
        newer.updatedAt = Date(timeIntervalSince1970: 200)
        planned.updatedAt = Date(timeIntervalSince1970: 400)
        let input = [older, newer, older, planned, newer, planned, older]
        let before = input.map(BackupService.MarkDTO.init)
        let clocks = WorldClockEngine.entries(from: input)
        XCTAssertEqual(clocks.count, 1)
        XCTAssertEqual(clocks.first?.markID, newer.id)
        XCTAssertEqual(clocks.first?.name, newer.name)
        XCTAssertEqual(input.map(BackupService.MarkDTO.init), before)

        older.updatedAt = Date(timeIntervalSince1970: 300)
        let afterEdit = input.map(BackupService.MarkDTO.init)
        XCTAssertEqual(WorldClockEngine.entries(from: input).first?.markID, older.id,
                       "Identity deduplication is local to a projection, never a stale visit cache")
        XCTAssertEqual(input.map(BackupService.MarkDTO.init), afterEdit)
        newer.status = .next
        XCTAssertEqual(WorldClockEngine.entries(from: [newer, older, newer]).first?.markID, older.id)
        XCTAssertEqual(older.note, "Keep older")
        XCTAssertEqual(newer.note, "Keep newer")
        XCTAssertEqual(planned.note, "Keep plan")
    }

    func test_worldClockFavoriteList() {
        let counts: [BenchFixtures.Tier: Int] = [.small: 1_000, .medium: 10_000, .stress: 50_000]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let count = counts[tier] ?? 1_000
            let entries = (0..<count).map { index in
                WorldClockEntry(
                    markID: nil, gazetteerID: "clock-\(index)", name: "City \(index)",
                    countryISO2: index.isMultiple(of: 2) ? "DE" : "US",
                    timeZone: TimeZone(secondsFromGMT: (index % 24 - 12) * 3_600)!,
                    latitude: Double(index % 180) - 90,
                    longitude: Double(index % 360) - 180)
            }
            let favorites = stride(from: count - 1, through: 0, by: -max(1, count / 20))
                .map { "clock-\($0)" }
            var result: [WorldClockEntry] = []
            Bench.measure(
                "worldClock.favoriteList@\(tier.rawValue)", op: "worldClock.favoriteList",
                tier: tier, iterations: iterations
            ) {
                result = WorldClockFavorites.ordered(
                    entries, favoriteIDs: favorites, query: "city",
                    locale: Locale(identifier: "de_DE"), favoriteOrder: .westToEast,
                    at: BenchFixtures.baseDate)
            }
            XCTAssertEqual(result.count, entries.count)
            XCTAssertTrue(favorites.contains(result.first?.id ?? ""))
        }
    }

    @MainActor
    func test_travelClockWidgetProjection() throws {
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let container = BenchFixtures.makeInMemoryContainer()
            BenchWorld.retain(container)
            let context = container.mainContext
            let profile = BenchFixtures.seed(
                into: context, tier: tier, dataProfile: .manualOnly)
            let controller = MarkController()
            controller.configure(context: context, profile: profile)
            BenchWorld.retain(controller)
            let marks = controller.marks
            let before = try UserDataSnapshot.capture(context)
            var candidates: [WidgetClockCity] = []
            var selected: [WidgetClockCity] = []
            Bench.measure(
                "widget.travelClockProjection@\(tier.rawValue)",
                op: "widget.travelClockProjection", tier: tier, iterations: iterations
            ) {
                candidates = TravelClockWidgetProjection.candidates(from: marks)
                selected = TravelClockWidgetProjection.selection(
                    from: candidates, at: BenchFixtures.baseDate)
            }
            XCTAssertFalse(candidates.isEmpty)
            XCTAssertLessThanOrEqual(candidates.count,
                                     TravelClockWidgetProjection.maximumCandidates)
            XCTAssertEqual(selected.count, min(3, candidates.count))
            XCTAssertEqual(Set(selected.map(\.id)).count, selected.count)
            assertUserDataMutation(
                from: before, to: try UserDataSnapshot.capture(context))
        }
    }

    func test_travelClockWidgetSolarCurve() {
        guard BenchTiers.includes(.small) else { return }
        let dates = (0..<366).map {
            BenchFixtures.baseDate.addingTimeInterval(Double($0) * 86_400)
        }
        var pointCount = 0
        Bench.measure(
            "widget.travelClockSolar@small", op: "widget.travelClockSolar",
            tier: .small, iterations: 20, batch: dates.count
        ) {
            for date in dates {
                pointCount = TravelClockWidgetProjection.terminator(at: date).count
            }
        }
        XCTAssertGreaterThanOrEqual(pointCount, 181)
    }

    @MainActor
    func test_widgetCustomizationProjection() throws {
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let world = BenchWorld.seededMarks(tier: tier)
            let before = world.marks.marks.map(BackupService.MarkDTO.init)
            var candidates: [WidgetClockCity] = []
            var selected: [WidgetClockCity] = []
            var preferences = WidgetCustomizationPreferences.default
            Bench.measure(
                "widget.customizationProjection@\(tier.rawValue)",
                op: "widget.customizationProjection", tier: tier, iterations: iterations
            ) {
                candidates = TravelClockWidgetProjection.configurableCandidates(
                    from: world.marks.marks)
                preferences.travelClockPlaceIDs = candidates.map(\.id)
                preferences.normalize()
                selected = TravelClockWidgetProjection.selection(
                    from: candidates, preferredIDs: preferences.travelClockPlaceIDs,
                    at: BenchFixtures.baseDate)
            }
            XCTAssertLessThanOrEqual(selected.count, 3)
            XCTAssertEqual(Set(preferences.travelClockPlaceIDs).count,
                           preferences.travelClockPlaceIDs.count)
            XCTAssertEqual(world.marks.marks.map(BackupService.MarkDTO.init), before)
        }
    }

    @MainActor
    func test_widgetSelectedClockSnapshotProjection() throws {
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let world = BenchWorld.seededMarks(tier: tier)
            let before = world.marks.marks.map(BackupService.MarkDTO.init)
            let configurable = TravelClockWidgetProjection.configurableCandidates(
                from: world.marks.marks)
            let stride = max(1, configurable.count / 12)
            let preferredIDs = configurable.enumerated().compactMap { index, city in
                index.isMultiple(of: stride) ? city.id : nil
            }.prefix(12).map { $0 }
            var snapshot: [WidgetClockCity] = []
            var selected: [WidgetClockCity] = []

            Bench.measure(
                "widget.selectedClockSnapshot@\(tier.rawValue)",
                op: "widget.selectedClockSnapshot", tier: tier, iterations: iterations
            ) {
                snapshot = TravelClockWidgetProjection.snapshotCandidates(
                    from: world.marks.marks, preferredIDs: preferredIDs)
                selected = TravelClockWidgetProjection.selection(
                    from: snapshot, preferredIDs: preferredIDs,
                    at: BenchFixtures.baseDate, count: 6)
            }

            XCTAssertTrue(Set(preferredIDs).isSubset(of: Set(snapshot.map(\.id))))
            XCTAssertEqual(selected.count, min(6, preferredIDs.count))
            XCTAssertEqual(Set(selected.map(\.id)).count, selected.count)
            XCTAssertTrue(Set(selected.map(\.id)).isSubset(of: Set(preferredIDs)))
            XCTAssertEqual(world.marks.marks.map(BackupService.MarkDTO.init), before)
        }
    }

    @MainActor
    func test_nextDestinationWidgetProjection() throws {
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let world = BenchWorld.seededMarks(tier: tier)
            let before = try UserDataSnapshot.capture(world.container.mainContext)
            var destinations: [WidgetNextDestination] = []
            Bench.measure(
                "widget.nextDestinationProjection@\(tier.rawValue)",
                op: "widget.nextDestinationProjection", tier: tier, iterations: iterations
            ) {
                destinations = NextDestinationWidgetProjection.destinations(
                    from: world.marks.marks, referenceDate: BenchFixtures.baseDate,
                    locale: Locale(identifier: "en_US"))
            }
            XCTAssertLessThanOrEqual(
                destinations.count, NextDestinationWidgetProjection.maximumDestinations)
            XCTAssertEqual(Set(destinations.map(\.countryISO2)).count, destinations.count)
            assertUserDataMutation(
                from: before, to: try UserDataSnapshot.capture(world.container.mainContext))
        }
    }

    func test_featuredDestinationProjection() {
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            var places: [GazetteerPlace] = []
            Bench.measure(
                "atlas.featuredDestinations@\(tier.rawValue)",
                op: "atlas.featuredDestinations", tier: tier, iterations: iterations,
                batch: 100
            ) {
                places = FeaturedDestinationCatalog.destinations.map(\.place)
            }
            XCTAssertGreaterThanOrEqual(places.count, 170)
            XCTAssertEqual(Set(places.map(\.id)).count, places.count)
            XCTAssertEqual(
                Set(FeaturedDestinationCatalog.destinations.compactMap(\.continentCode)),
                Set(["AF", "AS", "EU", "NA", "OC", "SA"]))
        }
    }

    func test_tripDuplicateSidecarCoalescing() {
        let counts: [BenchFixtures.Tier: Int] = [.small: 500, .medium: 5_000, .stress: 25_000]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let count = counts[tier] ?? 500
            let values = (0..<count).flatMap { index -> [SavedTrip] in
                let id = UUID(), oldStop = UUID(), newStop = UUID()
                return [
                    SavedTrip(id: id, stopIDs: [oldStop], title: "Trip \(index)",
                              updatedAt: Date(timeIntervalSince1970: 10)),
                    SavedTrip(id: id, stopIDs: [newStop], notes: "Kept",
                              updatedAt: Date(timeIntervalSince1970: 20)),
                ]
            }
            var result: [SavedTrip] = []
            Bench.measure(
                "timeline.tripSidecarCoalesce@\(tier.rawValue)",
                op: "timeline.tripSidecarCoalesce", tier: tier, iterations: iterations
            ) {
                result = SavedTripStore.coalescingDuplicateIDs(values)
            }
            XCTAssertEqual(result.count, count)
            XCTAssertTrue(result.allSatisfy { !$0.title.isEmpty && !$0.notes.isEmpty })
        }
    }

    func test_worldClockTimeZoneMap() {
        TimeZoneGeometryStore.shared.loadIfNeeded()
        let zones = TimeZoneGeometryStore.shared.zones
        let counts: [BenchFixtures.Tier: Int] = [.small: 1_000, .medium: 10_000, .stress: 50_000]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let world = BenchWorld.seededMarks(tier: tier)
            let before = world.marks.marks.map(BackupService.MarkDTO.init)
            let seeds = WorldClockEngine.entries(from: world.marks.marks)
            XCTAssertFalse(seeds.isEmpty)
            let entries = (0..<(counts[tier] ?? seeds.count)).map { index in
                let seed = seeds[index % seeds.count]
                return WorldClockEntry(
                    markID: seed.markID,
                    gazetteerID: "\(seed.gazetteerID)-\(index)",
                    name: "\(seed.name) \(index)", countryISO2: seed.countryISO2,
                    timeZone: seed.timeZone, latitude: seed.latitude, longitude: seed.longitude
                )
            }
            var presentation: WorldTimeZoneMapPresentation?
            Bench.measure("worldClock.timeZoneMap@\(tier.rawValue)",
                          op: "worldClock.timeZoneMap", tier: tier, iterations: iterations) {
                presentation = WorldTimeZoneMapEngine.presentation(
                    entries: entries, zones: zones, at: Date(timeIntervalSince1970: 1_786_795_200)
                )
            }
            XCTAssertEqual(presentation?.zonePhases.count, zones.count)
            XCTAssertEqual(presentation?.zoneLocalHours.count, zones.count)
            XCTAssertEqual(presentation?.cityPins.count,
                           min(entries.count, WorldTimeZoneMapEngine.maximumCityPins))
            XCTAssertEqual(world.marks.marks.map(BackupService.MarkDTO.init), before,
                           "the time-zone layer must never mutate the user's atlas")
        }
    }

    func test_worldClockGeometryProjection() {
        guard BenchTiers.includes(.small) else { return }
        TimeZoneGeometryStore.shared.loadIfNeeded()
        let zones = TimeZoneGeometryStore.shared.zones
        var projectedPoints = 0
        var checksum = 0.0
        Bench.measure("worldClock.geometryProjection@small",
                      op: "worldClock.geometryProjection", tier: .small, iterations: 20) {
            projectedPoints = 0
            checksum = 0
            for zone in zones {
                for ring in zone.rings {
                    for coordinate in ring {
                        checksum += (coordinate.longitude + 180) * 2
                            + (90 - coordinate.latitude) * 2
                        projectedPoints += 1
                    }
                }
            }
        }
        XCTAssertGreaterThanOrEqual(projectedPoints, 50_000)
        XCTAssertTrue(checksum.isFinite)
    }

    func test_atlasTimeZoneUserProjection() {
        let locale = Locale(identifier: "en_US")
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let world = BenchWorld.seededMarks(tier: tier)
            let before = world.marks.marks.map(BackupService.MarkDTO.init)
            var entries: [WorldClockEntry] = []
            var countries: Set<String> = []
            var pins: [AtlasClockCityPin] = []
            Bench.measure(
                "atlas.timeZone.userProjection@\(tier.rawValue)",
                op: "atlas.timeZone.userProjection", tier: tier, iterations: iterations
            ) {
                entries = WorldClockEngine.entries(from: world.marks.marks)
                countries = AtlasTimeZoneEngine.visitedCountryCodes(from: world.marks.marks)
                entries = AtlasTimeZoneEngine.filter(entries, query: "", locale: locale)
                pins = AtlasTimeZoneEngine.mapPins(from: entries, selectedCityID: entries.first?.id)
            }
            XCTAssertFalse(entries.isEmpty)
            XCTAssertFalse(countries.isEmpty)
            XCTAssertLessThanOrEqual(pins.count, AtlasTimeZoneEngine.maximumMapCityPins)
            XCTAssertEqual(world.marks.marks.map(BackupService.MarkDTO.init), before,
                           "Atlas Time Zones must remain a read-only user-data projection")
        }
    }

    func test_atlasTimeZoneAllCities() {
        let limits: [BenchFixtures.Tier: Int] = [.small: 100, .medium: 1_000, .stress: 2_000]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let limit = limits[tier] ?? 100
            var rows: [GazetteerClockCity] = []
            var total = 0
            Bench.measure(
                "atlas.timeZone.allCities@\(tier.rawValue)",
                op: "atlas.timeZone.allCities", tier: tier, iterations: iterations
            ) {
                rows = GazetteerService.shared.significantClockCities(limit: limit)
                total = GazetteerService.shared.clockCityCount()
            }
            XCTAssertEqual(rows.count, limit)
            XCTAssertGreaterThanOrEqual(total, 200_000)
            XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
            XCTAssertTrue(rows.allSatisfy { TimeZone(identifier: $0.timeZoneIdentifier) != nil })
        }
    }

    func test_atlasTimeZoneMapProjection() {
        TimeZoneGeometryStore.shared.loadIfNeeded()
        let zones = TimeZoneGeometryStore.shared.zones
        let timeZone = TimeZone(identifier: "Europe/Berlin")!
        let counts: [BenchFixtures.Tier: Int] = [.small: 1_000, .medium: 10_000, .stress: 50_000]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let entries = (0..<(counts[tier] ?? 1_000)).map { index in
                WorldClockEntry(
                    markID: nil, gazetteerID: "bench-city-\(index)", name: "City \(index)",
                    countryISO2: "DE", timeZone: timeZone,
                    latitude: Double(index % 160) - 80,
                    longitude: Double(index % 340) - 170)
            }
            var pins: [AtlasClockCityPin] = []
            var colors: [String: UIColor] = [:]
            var sliceLabels: [AtlasTimeZoneSliceLabel] = []
            Bench.measure(
                "atlas.timeZone.mapProjection@\(tier.rawValue)",
                op: "atlas.timeZone.mapProjection", tier: tier, iterations: iterations
            ) {
                pins = AtlasTimeZoneEngine.mapPins(
                    from: entries, selectedCityID: "bench-city-7")
                colors = AtlasTimeZoneEngine.colors(
                    zones: zones, at: Date(timeIntervalSince1970: 1_786_795_200))
                sliceLabels = AtlasTimeZoneEngine.sliceLabels(
                    zones: zones,
                    at: Date(timeIntervalSince1970: 1_786_795_200),
                    locale: Locale(identifier: "en_US"))
            }
            XCTAssertEqual(pins.count, AtlasTimeZoneEngine.maximumMapCityPins)
            XCTAssertEqual(pins.filter(\.selected).map(\.id), ["bench-city-7"])
            XCTAssertEqual(colors.count, zones.count)
            XCTAssertGreaterThanOrEqual(sliceLabels.count, 25)
        }
    }

    func test_timelineSearch() {
        let locale = Locale(identifier: "en_US")
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let trips = Trip.group(BenchWorld.seededMarks(tier: tier).marks.marks)
            guard let term = trips.first?.stops.first?.name else {
                XCTFail("fixture should contain a dated trip")
                continue
            }
            var matches: [Trip] = []
            Bench.measure("trips.search@\(tier.rawValue)", op: "trips.search", tier: tier,
                          iterations: iterations, batch: 20) {
                matches = trips.filter { $0.matchesSearch(term, locale: locale) }
            }
            XCTAssertFalse(matches.isEmpty)
        }
    }

    func test_passportTripsDiagnostics() {
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let world = BenchWorld.seededMarks(tier: tier)
            var json = ""
            Bench.measure("diagnostics.passportTrips@\(tier.rawValue)",
                          op: "diagnostics.passportTrips", tier: tier,
                          iterations: max(2, iterations / 2)) {
                json = PassportTripsDiagnostics.snapshotJSON(marks: world.marks)
            }
            XCTAssertTrue(json.contains("\"automaticTrips\""))
            XCTAssertTrue(json.contains("\"marks\""))
        }
    }

    func test_ambientMoments() {
        let appState = BenchWorld.appState
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let world = BenchWorld.seededMarks(tier: tier)
            var moments: [AmbientMoment] = []
            Bench.measure("ambient.moments@\(tier.rawValue)", tier: tier,
                          iterations: iterations) {
                moments = AmbientMoments.build(world.marks, appState, shuffled: false)
            }
            XCTAssertGreaterThan(moments.count, 3)
            XCTAssertLessThanOrEqual(moments.filter { $0.flag != nil }.count, 24)
        }
    }

    func test_deepLinks() {
        let routes: [AppNavigation] = [
            .tab(.atlas, lens: .visited),
            .tab(.passport, lens: .lived),
            .place(kind: "country", id: "US", status: .visited),
            .place(kind: "city", id: "5128581", status: .next),
            .achievement(id: "c50"),
            .memories,
            .constellations,
            .photoExplorer,
            .importSource("skratch"),
        ]
        var decoded: [AppNavigation] = []
        Bench.measure("navigation.deepLinks@fixture", iterations: 50, batch: 50) {
            decoded = routes.compactMap { DeepLink.navigation(from: DeepLink.url($0)) }
        }
        XCTAssertEqual(decoded, routes)
        XCTAssertEqual(DeepLink.navigation(from: URL(string: "https://mapsake.app/open/photo-explorer")!),
                       .photoExplorer)
        XCTAssertEqual(DeepLink.navigation(from: URL(string: "https://mapsake.app/open/import/polarsteps")!),
                       .importSource("polarsteps"))
        XCTAssertEqual(DeepLink.navigation(from: URL(string: "https://mapsake.app/open/import/photos")!),
                       .importSource("photos"))
        XCTAssertEqual(DeepLink.navigation(from: URL(string: "https://mapsake.app/open/passport")!),
                       .tab(.passport, lens: nil))
        XCTAssertEqual(DeepLink.navigation(from: URL(string: "vln://tab/profile")!),
                       .tab(.profile, lens: nil))
        XCTAssertEqual(DeepLink.navigation(from: URL(string: "vln://tab/friends")!),
                       .tab(.friends, lens: nil))
        XCTAssertNil(DeepLink.navigation(from: URL(string: "https://mapsake.com")!))
        XCTAssertNil(DeepLink.navigation(from: URL(string: "vln://unknown")!))
    }
}
