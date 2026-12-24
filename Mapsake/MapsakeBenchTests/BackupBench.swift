//
//  BackupBench.swift
//  MapsakeBenchTests
//
//  BackupService benchmarks: the four Manage-data exports (JSON / CSV / HTML / XLSX) over a
//  seeded world, and the backup.apply profile + settings restore into a fresh in-memory store.
//  Every export returns in-memory Data, so nothing lands on disk except the XLSX round-trip
//  sanity file (removed in a defer).
//

import SwiftData
import XCTest
@testable import Mapsake

final class BackupBench: XCTestCase {

    /// The profile DTO every lossless export carries (home fields give the restore real work).
    private func benchProfile() -> BackupService.ProfileDTO {
        BackupService.ProfileDTO(
            displayName: "Bench User", homeName: "Bench Home", homeSubtitle: "Vilnius, Lithuania",
            homeCountryISO2: "LT", homeRegionCode: "LT.VL",
            homeLatitude: 54.687, homeLongitude: 25.280, shareHomeWithFriends: false)
    }

    /// A settings DTO mirroring the live AppState, so applying it rewrites identical values and
    /// never changes the host app's persisted preferences (AppState setters write UserDefaults).
    private func mirrorSettings(_ appState: AppState) -> BackupService.SettingsDTO {
        BackupService.SettingsDTO(
            visitedColor: appState.visitedColor.hexRGBA,
            livedColor: appState.livedColor.hexRGBA,
            nextColor: appState.nextColor.hexRGBA,
            countMode: appState.countMode.rawValue,
            themeMode: appState.themeMode.rawValue,
            mapLabelMode: appState.mapLabelMode.rawValue,
            mapFlagPresentation: appState.mapFlagPresentation.rawValue,
            hideUnmarkedFlags: appState.hideUnmarkedFlags,
            atlasGranularity: appState.atlasGranularity.rawValue,
            language: appState.language.rawValue,
            globeAutoRotate: appState.globeAutoRotate,
            statesWorldwide: appState.statesWorldwide,
            statesContinents: Array(appState.statesContinents).sorted(),
            statesCountries: Array(appState.statesCountries).sorted(),
            transcontinentalChoices: appState.transcontinentalChoices)
    }

    private func benchTrips(_ marks: [PlaceMark]) -> [SavedTrip] {
        let stopIDs = Array(marks.prefix(3)).map(\.id)
        return [SavedTrip(stopIDs: stopIDs, title: "Bench trip", notes: "Round trip",
                          startDate: Date(timeIntervalSince1970: 1_700_000_000),
                          endDate: Date(timeIntervalSince1970: 1_700_086_400),
                          coverImageData: Data([1, 2, 3, 4]),
                          createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                          updatedAt: Date(timeIntervalSince1970: 1_700_000_000))]
    }

    /// The profile + settings restore (the Log.measure("backup.apply") path). Restores into a
    /// FRESH in-memory store so the shared seeded world stays untouched; apply is idempotent
    /// (it just re-sets the same fields and saves), so re-applying per iteration is fine.
    /// The mark restore itself (insertMarks) runs once as the round-trip sanity check.
    func test_apply() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let world = BenchWorld.seededMarks(tier: tier)
        let appState = BenchWorld.appState

        let data = BackupService.exportJSON(marks: world.marks.marks, profileName: "Bench User",
                                            profile: benchProfile(), settings: mirrorSettings(appState))
        let file = try XCTUnwrap(BackupService.decodeJSON(data), "the JSON export should decode back")
        XCTAssertEqual(file.marks.count, world.marks.marks.count, "the export should carry every mark")

        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let profile = Profile(displayName: "Restore Target")
        context.insert(profile)
        let added = BackupService.insertMarks(file.marks, context: context, profile: profile, existing: [])
        XCTAssertEqual(added, file.marks.count, "a fresh store should accept every mark")

        Bench.measure("backup.apply@\(tier.rawValue)", op: "backup.apply", tier: tier,
                      iterations: 15) {
            do { try BackupService.apply(file, appState: appState, profile: profile, context: context) }
            catch { XCTFail("Backup apply failed: \(error)") }
        }
        XCTAssertEqual(profile.homeName, "Bench Home", "apply should restore the home")
        XCTAssertEqual(profile.displayName, "Restore Target",
                       "restore must not overwrite an existing profile name")
        BenchWorld.retain(container)
    }

    /// The flat CSV export.
    func test_export_csv() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let placeMarks = BenchWorld.seededMarks(tier: tier).marks.marks

        var data = Data()
        Bench.measure("backup.export.csv@\(tier.rawValue)", op: "backup.export.csv", tier: tier,
                      iterations: 5, warmup: 1) {
            data = BackupService.exportCSV(marks: placeMarks)
        }
        XCTAssertFalse(data.isEmpty)
        XCTAssertEqual(BackupService.parseCSV(data).count, placeMarks.count,
                       "every exported row should parse back")
    }

    /// The self-contained HTML export (styled table + embedded lossless JSON).
    func test_export_html() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let world = BenchWorld.seededMarks(tier: tier)
        let appState = BenchWorld.appState
        let profileDTO = benchProfile()
        let settings = mirrorSettings(appState)
        let trips = benchTrips(world.marks.marks)

        var data = Data()
        Bench.measure("backup.export.html@\(tier.rawValue)", op: "backup.export.html", tier: tier,
                      iterations: 5, warmup: 1) {
            data = BackupService.exportHTML(marks: world.marks.marks, profileName: "Bench User",
                                            profile: profileDTO, settings: settings, trips: trips)
        }
        let file = try XCTUnwrap(BackupService.parseHTML(data), "the HTML export should embed lossless JSON")
        XCTAssertEqual(file.marks.count, world.marks.marks.count, "the embedded JSON should carry every mark")
        XCTAssertEqual(file.trips, trips, "the embedded JSON should carry trip details")
    }

    /// The lossless JSON export (the canonical backup format).
    func test_export_json() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let world = BenchWorld.seededMarks(tier: tier)
        let appState = BenchWorld.appState
        let profileDTO = benchProfile()
        let settings = mirrorSettings(appState)
        let trips = benchTrips(world.marks.marks)

        var data = Data()
        Bench.measure("backup.export.json@\(tier.rawValue)", op: "backup.export.json", tier: tier,
                      iterations: 5, warmup: 1) {
            data = BackupService.exportJSON(marks: world.marks.marks, profileName: "Bench User",
                                            profile: profileDTO, settings: settings, trips: trips)
        }
        let file = try XCTUnwrap(BackupService.decodeJSON(data), "the JSON export should decode back")
        XCTAssertEqual(file.marks.count, world.marks.marks.count, "the export should carry every mark")
        XCTAssertEqual(file.schemaVersion, BackupService.schemaVersion)
        XCTAssertNotNil(file.settings, "the export should carry the settings DTO")
        XCTAssertEqual(file.trips, trips, "the export should carry user-authored trip details")
    }

    #if canImport(ZIPFoundation)
    /// The .xlsx export (one inline-string sheet zipped with ZIPFoundation).
    func test_export_xlsx() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let placeMarks = BenchWorld.seededMarks(tier: tier).marks.marks

        var data = Data()
        Bench.measure("backup.export.xlsx@\(tier.rawValue)", op: "backup.export.xlsx", tier: tier,
                      iterations: 5, warmup: 1) {
            data = BackupService.exportXLSX(marks: placeMarks)
        }
        XCTAssertEqual(data.prefix(2), Data([0x50, 0x4B]), "an xlsx should be a zip (PK magic)")

        // Round-trip through the real parser (it needs a file URL).
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bench-backup.xlsx")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(BackupService.parseXLSX(url).count, placeMarks.count,
                       "every exported row should parse back")
    }
    #endif
}
