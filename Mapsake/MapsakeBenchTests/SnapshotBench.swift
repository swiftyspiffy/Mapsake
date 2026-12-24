//
//  SnapshotBench.swift
//  MapsakeBenchTests
//
//  Cross-process snapshot builders: the widget App-Group export, the shareable stats snapshot,
//  and the public web-map payload. Spotlight is deliberately not benched here: reindexImpl builds
//  its CSSearchableItems inside the same detached task that rewrites the live index, so the item
//  construction cannot be measured without touching the host's real Spotlight index.
//

import XCTest
import SwiftData
@testable import Mapsake

private struct WidgetGeometryManifest: Decodable {
    struct Resource: Decodable {
        let featureCount: Int
        let codes: [String]
        let bytes: Int
        let sha256: String
    }

    let schema: Int
    let states: Resource
    let countries: Resource
}

final class SnapshotBench: XCTestCase {

    private static let appGroupID = "group.org.example.Mapsake"

    /// The map widget subtracts a whole-country fill when it can draw the user's marked
    /// states/provinces. The geometry must therefore ship inside the extension itself; otherwise
    /// the count remains correct while the corresponding country is left blank.
    func test_widgetExtensionBundlesRenderableStateGeometry() throws {
        let testBundle = Bundle(for: Self.self)
        let manifestURL = try XCTUnwrap(
            testBundle.url(forResource: "widget-geometry-manifest", withExtension: "json",
                           subdirectory: "Fixtures")
                ?? testBundle.url(forResource: "widget-geometry-manifest", withExtension: "json"))
        let manifest = try JSONDecoder().decode(
            WidgetGeometryManifest.self, from: Data(contentsOf: manifestURL))

        let widgetBundleURL = try XCTUnwrap(Bundle.main.builtInPlugInsURL?.appending(
            path: "MapsakeWidgetsExtension.appex"))
        let widgetBundle = try XCTUnwrap(Bundle(url: widgetBundleURL))
        let url = try XCTUnwrap(
            widgetBundle.url(forResource: "states-widget", withExtension: "geojson"),
            "the state geometry must be copied into the built widget extension")
        let countriesURL = try XCTUnwrap(
            widgetBundle.url(forResource: "countries-widget", withExtension: "geojson"),
            "the complete country geometry must be copied into the built widget extension")

        XCTAssertEqual(manifest.schema, 1)
        XCTAssertTrue(manifest.states.codes.contains("US.CA"),
                      "the default US state scope must render")
        XCTAssertTrue(manifest.states.codes.contains("CA.07"),
                      "the default Canada province scope must render")
        XCTAssertTrue(manifest.states.codes.contains("RS.VO"),
                      "worldwide state scope must retain imported regions")
        XCTAssertGreaterThan(manifest.states.featureCount, 4_000,
                             "state geometry must not be empty")
        XCTAssertTrue(manifest.countries.codes.contains("VA"),
                      "Vatican City must be renderable")
        XCTAssertTrue(manifest.countries.codes.contains("SG"),
                      "Singapore must be renderable")
        XCTAssertGreaterThan(manifest.countries.featureCount, 240,
                             "country geometry must be complete")

        let statesSize = try XCTUnwrap(
            FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber).intValue
        let countriesSize = try XCTUnwrap(
            FileManager.default.attributesOfItem(atPath: countriesURL.path)[.size] as? NSNumber).intValue
        XCTAssertEqual(statesSize, manifest.states.bytes)
        XCTAssertEqual(countriesSize, manifest.countries.bytes)
        XCTAssertEqual(manifest.states.sha256.count, 64)
        XCTAssertEqual(manifest.countries.sha256.count, 64)
        XCTAssertLessThan(statesSize, 2_500_000,
                          "widget geometry must stay within its memory budget")
        XCTAssertLessThan(countriesSize, 1_500_000,
                          "complete widget country geometry must stay compact")
    }

    @MainActor
    func test_widgetExportIncludesManualAndImportedCountriesWithoutPhotos() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Widget manual-only")
        context.insert(profile)
        let fixtures = [
            PlaceMark(status: .visited, kind: .city, gazetteerID: "5391959",
                      name: "San Francisco", countryISO2: "US", regionCode: "US.CA",
                      photoCount: 0, source: .imported),
            PlaceMark(status: .visited, kind: .city, gazetteerID: "6167865",
                      name: "Toronto", countryISO2: "CA", regionCode: "CA.08",
                      photoCount: 0, source: .manual),
            PlaceMark(status: .visited, kind: .region, gazetteerID: "US.CA",
                      name: "California", countryISO2: "US", regionCode: "US.CA",
                      photoCount: 0, source: .imported),
            PlaceMark(status: .visited, kind: .region, gazetteerID: "CA.08",
                      name: "Ontario", countryISO2: "CA", regionCode: "CA.08",
                      photoCount: 0, source: .manual),
            PlaceMark(status: .lived, kind: .city, gazetteerID: "2950159",
                      name: "Berlin", countryISO2: "DE", regionCode: "DE.16",
                      photoCount: 0, source: .manual),
            PlaceMark(status: .next, kind: .city, gazetteerID: "1880252",
                      name: "Singapore", countryISO2: "SG",
                      photoCount: 0, source: .imported),
        ]
        fixtures.forEach { mark in mark.profile = profile; context.insert(mark) }
        try context.save()
        let marks = MarkController()
        marks.configure(context: context, profile: profile)
        BenchWorld.retain(marks)
        let before = fixtures.map(BackupService.MarkDTO.init)

        let group = UserDefaults(suiteName: Self.appGroupID)
        let savedSnapshot = group?.data(forKey: "snapshot")
        let appState = BenchWorld.appState
        let savedWorldwide = appState.statesWorldwide
        appState.statesWorldwide = true
        defer {
            appState.statesWorldwide = savedWorldwide
            if let savedSnapshot { group?.set(savedSnapshot, forKey: "snapshot") }
            else { group?.removeObject(forKey: "snapshot") }
        }
        WidgetExport.update(
            marks: marks, appState: appState, achievements: [],
            companion: CrossPlatformExperienceProjection.snapshot(from: marks.marks))
        let exported = try XCTUnwrap(WidgetExport.readForIntents())

        XCTAssertEqual(Set(exported.fillISO["visited"] ?? []), ["CA", "US"])
        XCTAssertEqual(Set(exported.fillISO["lived"] ?? []), ["DE"])
        XCTAssertEqual(Set(exported.fillISO["next"] ?? []), ["SG"])
        XCTAssertTrue(Set(exported.stateISO["visited"] ?? []).isSuperset(of: ["CA.08", "US.CA"]))
        XCTAssertTrue(Set(exported.statedISO["visited"] ?? []).isSuperset(of: ["CA", "US"]),
                      "compact widgets need the country-plus-region projection for layered fills")
        XCTAssertEqual(fixtures.map(BackupService.MarkDTO.init), before,
                       "building a widget snapshot must never alter user records")
    }

    /// The full public web-map payload: sanitized marks + per-lens passport stats + the resolved
    /// achievement catalog. Achievements.forUser stamps unlock dates into UserDefaults, so the
    /// host's unlock store is saved, cleared, and restored around the bench.
    func test_publicPayload() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let world = BenchWorld.seededMarks(tier: tier)
        let appState = BenchWorld.appState

        let savedUnlocks = AchievementUnlocks.dates()
        AchievementUnlocks.reset()
        defer {
            AchievementUnlocks.reset()
            for (id, date) in savedUnlocks { AchievementUnlocks.record(unlockedIDs: [id], now: date) }
        }

        var payload: PublicMapPayload?
        Bench.measure("public.payloadBuild@\(tier.rawValue)", op: "public.payloadBuild",
                      tier: tier, iterations: 5, warmup: 1) {
            payload = PublicMapPayload.build(from: world.marks, appState: appState,
                                             profile: world.profile, avatar: nil, lenses: [],
                                             includeFeaturedDestinations: true)
        }
        let built = try XCTUnwrap(payload, "the build should produce a payload")
        XCTAssertGreaterThan(built.marks.count, 1_000, "the medium world should share >1k marks")
        XCTAssertEqual(built.passport.lenses.count, 3, "an empty lens set should include all three lenses")
        XCTAssertFalse(built.achievements.isEmpty, "the seeded world should unlock achievements")
        for achievement in built.achievements {
            XCTAssertNotNil(achievement.category, "New shares must carry their native category")
            XCTAssertEqual(achievement.members, Achievements.requiredCountries(for: achievement.id).sorted())
        }
        XCTAssertNotNil(built.featuredDestinations,
                        "the Parks surface should opt into a sanitized destination projection")
        XCTAssertFalse(built.encoded().isEmpty, "the payload should encode")

        let parksOff = PublicMapPayload.build(from: world.marks, appState: appState,
                                              profile: world.profile, avatar: nil, lenses: [])
        XCTAssertNil(parksOff.featuredDestinations,
                     "park visits must not enter the stored public snapshot unless its surface is enabled")
    }

    /// The shareable friend-compare stats snapshot (three lens scans + a gazetteer continent
    /// lookup). Micro op, so it runs hot. No Log.measure op exists for this path
    /// (snapshot.exportPipeline is the whole RootView pipeline, not this builder).
    func test_stats() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let world = BenchWorld.seededMarks(tier: tier)

        var snapshot: StatsSnapshot?
        Bench.measure("snapshot.stats@\(tier.rawValue)", tier: tier, iterations: 50, batch: 100) {
            snapshot = StatsSnapshot.mine(marks: world.marks, profileName: "Bench User")
        }
        let snap = try XCTUnwrap(snapshot, "mine() should produce a snapshot")
        XCTAssertGreaterThan(snap.visitedCountries, 10, "the seeded world visits many countries")
        XCTAssertGreaterThan(snap.continents, 2, "the anchors span several continents")
        let decoded = StatsSnapshot.decode(from: snap.encoded())
        XCTAssertEqual(decoded?.visitedCountryISO2, snap.visitedCountryISO2, "the snapshot should round-trip")
    }

    /// The widget snapshot computation (per-lens fills, six stat combos, achievements summary,
    /// JSON encode). The compute (updateImpl) is private and fused to the App-Group write plus
    /// the timeline reload, so the write happens per iteration; the host's real snapshot is
    /// saved and restored around the bench. The catalog is precomputed and passed in, exactly
    /// like the RootView export pipeline (and it keeps forUser's unlock stamping out of scope).
    func test_widgetExport() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let world = BenchWorld.seededMarks(tier: tier)
        let appState = BenchWorld.appState

        let group = UserDefaults(suiteName: Self.appGroupID)
        let savedSnapshot = group?.data(forKey: "snapshot")
        defer {
            if let savedSnapshot { group?.set(savedSnapshot, forKey: "snapshot") }
            else { group?.removeObject(forKey: "snapshot") }
        }

        let achievements = Achievements.all(world.marks, appState)
        // RootView computes the bounded companion projection once outside the long-standing widget
        // export hot path. It has its own all-tier performance contract in Release1117Tests.
        let companion = CrossPlatformExperienceProjection.snapshot(from: world.marks.marks)
        Bench.measure("snapshot.widgetExport@\(tier.rawValue)", op: "widget.export",
                      tier: tier, iterations: 10) {
            WidgetExport.update(
                marks: world.marks, appState: appState, achievements: achievements,
                companion: companion)
        }

        let intents = try XCTUnwrap(WidgetExport.readForIntents(), "the exported snapshot should read back")
        XCTAssertGreaterThan(intents.perLensCount["visited"] ?? 0, 10, "the visited lens should count countries")
        XCTAssertFalse(intents.fillISO["visited"]?.isEmpty ?? true, "the visited fill list should not be empty")
    }
}
