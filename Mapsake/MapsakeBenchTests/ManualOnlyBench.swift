//
//  ManualOnlyBench.swift
//  MapsakeBenchTests
//
//  Release-gate profile for travelers who add places without photos. Every matrix is bracketed
//  by full SwiftData snapshots; any read-side mutation fails the lane.
//

import SwiftData
import XCTest
@testable import Mapsake

@MainActor
final class ManualOnlyBench: XCTestCase {
    func test_manualOnlyMaplightSourceSelectionIsFastAndReadOnly() throws {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let container = BenchFixtures.makeInMemoryContainer()
            BenchWorld.retain(container)
            let context = container.mainContext
            let profile = BenchFixtures.seed(into: context, tier: tier, dataProfile: .manualOnly)
            let marks = MarkController()
            marks.configure(context: context, profile: profile)
            BenchWorld.retain(marks)
            let before = try UserDataSnapshot.capture(context)
            var origins: [MaplightOrigin] = []
            Bench.measure(
                "manualOnly.maplightOrigins@\(tier.rawValue)",
                op: "manualOnly.maplightOrigins", tier: tier,
                iterations: tier == .stress ? 2 : 5, warmup: 1
            ) {
                origins = MaplightInsightOrigins.selected(
                    photoOrigins: [], marks: marks.marks, source: .both)
            }

            XCTAssertFalse(origins.isEmpty)
            XCTAssertTrue(origins.allSatisfy { $0.sources == [.addedPlaces] })
            XCTAssertTrue(marks.marks.allSatisfy { $0.source == .manual && $0.photoCount == 0 })
            let after = try UserDataSnapshot.capture(context)
            assertUserDataMutation(from: before, to: after)
        }
    }

    func test_manualOnlyTravelGamesAreCompleteFastAndReadOnly() throws {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let container = BenchFixtures.makeInMemoryContainer()
            BenchWorld.retain(container)
            let context = container.mainContext
            let profile = BenchFixtures.seed(into: context, tier: tier, dataProfile: .manualOnly)
            let marks = MarkController()
            marks.configure(context: context, profile: profile)
            BenchWorld.retain(marks)
            let places = marks.marks.map { mark in
                let iso = CanonicalPlaceResolver.effectiveCountryISO2(mark)
                return TravelGamePlaceSnapshot(
                    id: CanonicalPlaceResolver.placeIdentity(mark, includeDates: false),
                    name: mark.name, kind: mark.kind, countryISO2: iso,
                    countryName: iso.flatMap { GazetteerService.shared.countryName(forISO2: $0) },
                    latitude: mark.latitude, longitude: mark.longitude
                )
            }
            let before = try UserDataSnapshot.capture(context)
            var catalog = TravelGameCatalog(whereRounds: [], timelinePuzzles: [])
            var optionChecksum = 0
            Bench.measure(
                "manualOnly.travelGames@\(tier.rawValue)", op: "manualOnly.travelGames",
                tier: tier, iterations: tier == .stress ? 2 : 4, warmup: 1
            ) {
                catalog = TravelGameEngine.build(
                    records: [], trips: [], home: nil, seed: 1_106, places: places
                )
                optionChecksum = catalog.outlineRounds.reduce(0) { total, round in
                    total + TravelGameDifficulty.allCases.reduce(0) { subtotal, difficulty in
                        subtotal
                            + round.countryOptions(difficulty: difficulty, seed: 1_106).count
                            + round.cityOptions(difficulty: difficulty, seed: 1_106).count
                    }
                }
            }

            XCTAssertTrue(catalog.whereRounds.isEmpty)
            XCTAssertTrue(catalog.pinRounds.isEmpty)
            XCTAssertTrue(catalog.timelinePuzzles.isEmpty)
            XCTAssertFalse(catalog.wikipediaCandidates.isEmpty)
            XCTAssertFalse(catalog.outlineRounds.isEmpty)
            XCTAssertGreaterThan(optionChecksum, 0)
            let after = try UserDataSnapshot.capture(context)
            assertUserDataMutation(from: before, to: after)
        }
    }

    func test_manualOnlyFeatureMatrixIsFastAndReadOnly() throws {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let container = BenchFixtures.makeInMemoryContainer()
            BenchWorld.retain(container)
            let context = container.mainContext
            let profile = BenchFixtures.seed(into: context, tier: tier, dataProfile: .manualOnly)
            let marks = MarkController()
            marks.configure(context: context, profile: profile)
            BenchWorld.retain(marks)

            XCTAssertFalse(marks.marks.isEmpty)
            XCTAssertTrue(marks.marks.allSatisfy { $0.source == .manual && $0.photoCount == 0 })
            XCTAssertTrue(marks.marks.contains { !($0.note ?? "").isEmpty })
            let before = try UserDataSnapshot.capture(context)
            var checksum = 0
            let iterations = tier == .stress ? 2 : (tier == .medium ? 3 : 5)
            Bench.measure(
                "manualOnly.featureMatrix@\(tier.rawValue)", op: "manualOnly.featureMatrix",
                tier: tier, iterations: iterations, warmup: 1
            ) {
                marks.reload()
                let countries = marks.countryCodes(status: .visited)
                let regions = marks.regionCodes(status: .visited)
                let stats = StatsSnapshot.mine(marks: marks, profileName: profile.displayName)
                let achievements = Achievements.all(marks, BenchWorld.appState)
                let trips = Trip.group(marks.marks, includeHierarchy: true)
                let savedTrip = SavedTrip(
                    stopIDs: Array(marks.marks.prefix(3).map(\.id)),
                    title: "Manual benchmark trip", notes: "A durable user note",
                    startDate: BenchFixtures.baseDate.addingTimeInterval(-86_400),
                    endDate: BenchFixtures.baseDate
                )
                let assembledTrips = Trip.assemble(
                    marks: marks.marks, savedTrips: [savedTrip], includeHierarchy: true
                )
                let timeValues = DataMapMetric.values(marks.marks, .time)
                let recencyValues = DataMapMetric.values(marks.marks, .recency)
                let photoValues = DataMapMetric.values(marks.marks, .photos)
                let projection = MarkController.deduplicate(marks.marks, context: context)
                let photoRecords = PhotoSearchEngine.build(metadata: [:], userData: .init())
                let smartCollections = PhotoSmartCollectionEngine.build(photoRecords)
                let emptySpots: [(id: String, meta: PhotoMeta)] = []
                let constellationPlan = ConstellationPlanner.plan(
                    spots: emptySpots, alreadyIndexed: []
                )
                let places = projection.map {
                    let iso = CanonicalPlaceResolver.effectiveCountryISO2($0)
                    return TravelGamePlaceSnapshot(
                        id: CanonicalPlaceResolver.placeIdentity($0, includeDates: false),
                        name: $0.name, kind: $0.kind, countryISO2: iso,
                        countryName: iso.flatMap { GazetteerService.shared.countryName(forISO2: $0) },
                        latitude: $0.latitude, longitude: $0.longitude
                    )
                }
                let games = TravelGameEngine.build(
                    records: [], trips: [], home: nil, seed: 17, places: places
                )
                let backup = BackupService.exportJSON(
                    marks: marks.marks, profileName: profile.displayName,
                    profile: nil, settings: nil, trips: []
                )
                checksum = countries.count + regions.count + stats.visitedCountries
                    + achievements.count + trips.count + assembledTrips.count
                    + timeValues.count + recencyValues.count + photoValues.count
                    + projection.count + photoRecords.count + smartCollections.count
                    + constellationPlan.firstPass.count + constellationPlan.longTail.count
                    + games.wikipediaCandidates.count + games.outlineRounds.count
                    + (BackupService.decodeJSON(backup)?.marks.count ?? 0)
            }
            XCTAssertGreaterThan(checksum, marks.marks.count)
            XCTAssertTrue(PhotoSearchEngine.build(metadata: [:], userData: .init()).isEmpty)
            XCTAssertTrue(PhotoSmartCollectionEngine.build([]).isEmpty)
            XCTAssertTrue(TravelGameEngine.build(
                records: [], trips: [], home: nil, seed: 17,
                places: marks.marks.map {
                    let iso = CanonicalPlaceResolver.effectiveCountryISO2($0)
                    return TravelGamePlaceSnapshot(
                        id: CanonicalPlaceResolver.placeIdentity($0, includeDates: false),
                        name: $0.name, kind: $0.kind, countryISO2: iso,
                        countryName: iso.flatMap { GazetteerService.shared.countryName(forISO2: $0) },
                        latitude: $0.latitude, longitude: $0.longitude)
                }).whereRounds.isEmpty)
            let after = try UserDataSnapshot.capture(context)
            assertUserDataMutation(from: before, to: after)
        }
    }

    func test_manualOnlyMemoriesGracefullyReadNoPhotos() async throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        _ = BenchFixtures.seed(into: context, tier: .small, dataProfile: .manualOnly)
        let marks = try context.fetch(FetchDescriptor<PlaceMark>())
        let before = try UserDataSnapshot.capture(context)
        let components = Calendar.current.dateComponents([.month, .day], from: BenchFixtures.baseDate)
        _ = await Memories.onThisDay(
            month: components.month ?? 6, day: components.day ?? 15, marks: marks,
            excludeLived: false
        )
        let after = try UserDataSnapshot.capture(context)
        assertUserDataMutation(from: before, to: after)
    }
}
