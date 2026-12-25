import XCTest
import UIKit
@testable import Mapsake

@MainActor
final class Release1121PerformanceTests: XCTestCase {
    func testThousandLegacyJourneysMatchWithoutQuadraticCalendarWorkOrDataChanges() {
        guard BenchTiers.includes(.stress) else { return }
        let start = Date(timeIntervalSince1970: -946_684_800)
        func identity(_ index: Int) -> UUID {
            UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index))!
        }
        let marks = (0..<1_000).map { index in
            let date = start.addingTimeInterval(Double(index) * 30 * 86_400)
            let mark = PlaceMark(status: .visited, kind: .city, gazetteerID: "fixture:legacy-\(index)",
                name: "Place \(index)", countryISO2: "DE", startDate: date, endDate: date,
                note: "Keep note \(index)", source: .manual)
            mark.id = identity(index)
            return mark
        }
        let saved = marks.enumerated().map { index, mark in
            CrossPlatformSavedTripInput(id: identity(index + 1_000),
                stopIDs: [identity(index + 2_000)], title: "Journey \(index)",
                startDate: mark.startDate, endDate: mark.endDate, isHiddenFromHistory: false,
                excludedStopIDs: [], createdAt: start, updatedAt: start)
        }
        let before = marks.map(BackupService.MarkDTO.init)
        var output = CrossPlatformExperienceSnapshot(recentTrips: [], featuredPlaces: [])
        Bench.measure("platform.savedTripsProjection@stress", op: "platform.snapshotProjection",
                      tier: .stress, iterations: 4, warmup: 1) {
            output = CrossPlatformExperienceProjection.snapshot(from: marks, savedTrips: saved)
        }
        XCTAssertEqual(output.recentTrips.count, 1_000)
        XCTAssertTrue(output.recentTrips.allSatisfy { $0.stopNames.count == 1 && $0.countryISO2 == ["DE"] })
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
        XCTAssertTrue(zip(saved, marks).allSatisfy { $0.stopIDs != [$1.id] })
    }

    func testRepeatedConstellationPreviewsReturnRasterImagesAndReleaseRenderGraphs() throws {
        guard BenchTiers.includes(.medium) else { return }
        let keys = (0..<60).map { "place-\($0)" }
        let threads = (0..<20).map { index in
            ConstellationThread(id: "fixture-\(index)",
                placeKeys: Array(keys[(index * 3)..<(index * 3 + 3)]), family: .visualEcho,
                whyChips: [], pairs: [], score: 1, discoveredAt: Date(timeIntervalSince1970: 1))
        }
        let layout = Dictionary(uniqueKeysWithValues: keys.enumerated().map { index, key in
            (key, ConstellationPoint(x: sin(Double(index)), y: cos(Double(index)), z: Double(index % 5) / 5))
        })
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let thumbnail = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format).image {
            UIColor.systemTeal.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
        }
        let images = Dictionary(uniqueKeysWithValues: keys.map { ($0, thumbnail) })
        var image: UIImage?
        // Component-only benchmark: no real photo, SwiftData, or live scene is attached. The
        // production caller performs this synchronous GPU operation on a utility executor.
        let result = Bench.measure("constellation.snapshot@medium", op: "constellation.snapshot",
                                   tier: .medium, iterations: 4, warmup: 1) {
            image = ConstellationSnapshot.render(threads: threads, layout: layout, nodeImages: images,
                                                  size: CGSize(width: 1020, height: 570))
        }
        XCTAssertNotNil(image)
        XCTAssertEqual(image?.size, CGSize(width: 1020, height: 570))
        XCTAssertLessThan(result.memDeltaMB, 100,
                          "Repeated warm previews must not retain hundreds of MB of render graphs")
    }

    func testCompanionPhotoEnrichmentMatchesExistingProjectionWithoutChangingInputs() {
        guard BenchTiers.includes(.medium) else { return }
        let start = Date(timeIntervalSince1970: 1_750_000_000)
        let marks = [PlaceMark(status: .visited, kind: .city, gazetteerID: "fixture:photos",
                               name: "Manual place", countryISO2: "DE", startDate: start,
                               endDate: start.addingTimeInterval(30 * 86_400),
                               note: "Irreplaceable note", source: .manual)]
        let before = marks.map(BackupService.MarkDTO.init)
        let photos = (0..<44_060).map {
            TripPhotoAsset(id: "asset-\($0)", date: start.addingTimeInterval(Double($0) * 60))
        }
        let base = CrossPlatformExperienceProjection.snapshot(from: marks)
        let expected = CrossPlatformExperienceProjection.snapshot(from: marks, photoAssets: photos)
        var output = base
        Bench.measure("platform.photoCounts44k@medium", op: "platform.photoCounts", tier: .medium,
                      iterations: 8, warmup: 1) {
            output = base.countingPhotos(photos)
        }
        XCTAssertEqual(output, expected)
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
        XCTAssertEqual(base.recentTrips.first?.photoCount, 0)
    }

    func testMapPreferencesPersistAndLegacySyncLeavesThemUntouched() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Preference fixtures are Simulator-only")
        let defaults = UserDefaults.standard
        let keys = ["map.hideStatusOnBoundaryFlags", "map.timeZoneStandardColors"]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        keys.forEach { defaults.removeObject(forKey: $0) }
        let state = AppState()
        BenchWorld.retain(state)
        XCTAssertFalse(state.hideStatusOnBoundaryFlags)
        XCTAssertFalse(state.timeZoneStandardColors)
        state.hideStatusOnBoundaryFlags = true
        state.timeZoneStandardColors = true
        let reloaded = AppState()
        BenchWorld.retain(reloaded)
        XCTAssertTrue(reloaded.hideStatusOnBoundaryFlags)
        XCTAssertTrue(reloaded.timeZoneStandardColors)
        let payload = SyncedDisplaySettings(state)
        let roundTrip = try JSONDecoder().decode(SyncedDisplaySettings.self, from: JSONEncoder().encode(payload))
        XCTAssertEqual(roundTrip.hideStatusOnBoundaryFlags, true)
        XCTAssertEqual(roundTrip.timeZoneStandardColors, true)
        var legacy = roundTrip
        legacy.hideStatusOnBoundaryFlags = nil
        legacy.timeZoneStandardColors = nil
        legacy.apply(to: state)
        XCTAssertTrue(state.hideStatusOnBoundaryFlags)
        XCTAssertTrue(state.timeZoneStandardColors)
        let catalogue = SettingsSafetyCatalog.features.first { $0.id == "mapGlobe" }
        XCTAssertTrue(keys.allSatisfy { catalogue?.preferenceKeys.contains($0) == true })
        let backup = try JSONDecoder().decode(BackupService.SettingsDTO.self, from: Data(
            #"{"hideStatusOnBoundaryFlags":true,"timeZoneStandardColors":true}"#.utf8))
        let restored = try JSONDecoder().decode(BackupService.SettingsDTO.self,
            from: JSONEncoder().encode(backup))
        XCTAssertEqual(restored.hideStatusOnBoundaryFlags, true)
        XCTAssertEqual(restored.timeZoneStandardColors, true)
        let oldBackup = try JSONDecoder().decode(BackupService.SettingsDTO.self, from: Data("{}".utf8))
        XCTAssertNil(oldBackup.hideStatusOnBoundaryFlags)
        XCTAssertNil(oldBackup.timeZoneStandardColors)
    }

    func testBoundaryShadingChangeInvalidatesRenderingWithoutChangingMapData() {
        for baseStyle in [AtlasBaseMapStyle.standard, .globe] {
            var map = MapKitAtlasView(colorByCountry: ["DE": .red], colorByState: ["DE.SN": .blue],
                                      flagPresentation: .boundary, baseMapStyle: baseStyle)
            let previous = map.overlaySignature
            map.hideStatusOnBoundaryFlags = true
            XCTAssertNotEqual(map.overlaySignature, previous)
            XCTAssertEqual(map.colorByCountry["DE"], .red)
            XCTAssertEqual(map.colorByState["DE.SN"], .blue)
        }
    }

    func testStandardTimeColorsNeverChangeCivilClocksIncludingFractionalDST() throws {
        let summer = Date(timeIntervalSince1970: 1_778_932_800)
        let winter = Date(timeIntervalSince1970: 1_768_478_400)
        for (identifier, expectedStandard) in [
            ("Europe/London", 0), ("Europe/Lisbon", 0), ("Europe/Berlin", 60),
            ("Atlantic/Reykjavik", 0), ("Africa/Abidjan", 0),
            ("Asia/Kathmandu", 345), ("Australia/Lord_Howe", 630),
            ("America/St_Johns", -210), ("Pacific/Chatham", 765),
        ] {
            let zone = try XCTUnwrap(TimeZone(identifier: identifier))
            for date in [summer, winter] {
                let civil = zone.secondsFromGMT(for: date) / 60
                XCTAssertEqual(AtlasTimeZoneEngine.colorOffsetMinutes(
                    at: date, in: zone, useStandardTime: true), expectedStandard, identifier)
                XCTAssertEqual(AtlasTimeZoneEngine.colorOffsetMinutes(
                    at: date, in: zone, useStandardTime: false), civil, identifier)
                XCTAssertEqual(WorldTimeZoneMapEngine.offsetMinutes(at: date, in: zone), civil)
            }
        }
        let zones = ["Europe/London", "Europe/Lisbon", "Europe/Berlin", "Africa/Abidjan"].map {
            TimeZoneGeometry(id: $0, rings: [], bounds: [])
        }
        let normal = AtlasTimeZoneEngine.colors(zones: zones, at: summer)
        XCTAssertEqual(normal, AtlasTimeZoneEngine.colors(zones: zones, at: summer, useStandardTime: false))
        let standard = AtlasTimeZoneEngine.colors(zones: zones, at: summer, useStandardTime: true)
        XCTAssertEqual(standard["Europe/London"], standard["Africa/Abidjan"])
        XCTAssertEqual(standard["Europe/Lisbon"], standard["Africa/Abidjan"])
        XCTAssertNotEqual(normal["Europe/London"], standard["Europe/London"])
        XCTAssertNotEqual(standard["Europe/Berlin"], standard["Europe/London"])
    }

    func testWhatsNewGroupsTheCurrentMinorReleaseAndRetainsPriorPatches() {
        XCTAssertEqual(WhatsNew.latest?.patchVersion, "1.24.0")
        XCTAssertEqual(WhatsNew.latest?.patches.compactMap(\.version), ["1.24.0"])
        XCTAssertEqual(WhatsNew.latest?.headline, String(localized: "Change of plans"))
        XCTAssertEqual(WhatsNew.latest?.items.map(\.title), [String(localized: "Reschedule a trip")])
        let release123 = WhatsNew.releases.filter { $0.patchVersion?.hasPrefix("1.23.") == true }
        XCTAssertEqual(release123.compactMap(\.patchVersion), ["1.23.1", "1.23.0"])
        XCTAssertEqual(release123.map { $0.items.map(\.title) },
                       [[String(localized: "Edit visit"), String(localized: "Developer")],
                        [String(localized: "View the app’s source code")]])
        XCTAssertEqual(WhatsNew.releases.first { $0.patchVersion == "1.22.0" }?.items.map(\.title),
                       [String(localized: "TripIt itineraries"), String(localized: "Three export formats"), String(localized: "Missing locations")])
        XCTAssertEqual(WhatsNew.releases.first { $0.patchVersion == "1.21.0" }?.items.map(\.title),
                       [String(localized: "Rewind"), String(localized: "Your first map")])
        let release119 = WhatsNew.releases.filter { $0.patchVersion?.hasPrefix("1.19.") == true }
        XCTAssertEqual(release119.compactMap(\.patchVersion), ["1.19.4", "1.19.1", "1.19.0"])
        let previous = WhatsNew.releases.filter { $0.patchVersion?.hasPrefix("1.16.") == true }
        XCTAssertEqual(previous.compactMap(\.patchVersion), ["1.16.1", "1.16.0"])
        let versions = Set(WhatsNew.releases.compactMap(\.patchVersion))
        for version in ["1.14.0", "1.13.1", "1.13.0", "1.12.8", "1.12.7", "1.12.6",
                        "1.12.5", "1.12.4", "1.12.3", "1.12.2", "1.12.1", "1.12.0"] {
            XCTAssertTrue(versions.contains(version), "Historical patch must remain available: \(version)")
        }
    }
    func testPassportGPUPreviewRequiresAnActiveVisibleFinishedCard() {
        for active in [true, false] {
            for visible in [true, false] {
                for loading in [true, false] {
                    for hasThreads in [true, false] {
                        XCTAssertEqual(PassportPreviewPolicy.shouldRender(
                            isActive: active, isVisible: visible, isLoading: loading, hasThreads: hasThreads),
                            active && visible && !loading && hasThreads)
                    }
                }
            }
        }
    }
}
