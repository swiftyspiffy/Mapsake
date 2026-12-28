import XCTest
import Photos
@testable import Mapsake

@MainActor
final class CompanionSync1123Tests: XCTestCase {
    private let summer = Date(timeIntervalSince1970: 1_751_328_000)

    func testSelectedOffsetUsesTheSameSeasonAsThePalette() throws {
        let identifiers = ["Europe/Berlin", "Europe/Rome", "Europe/London", "Europe/Dublin",
                           "America/New_York", "America/St_Johns", "Australia/Adelaide",
                           "Australia/Lord_Howe", "Pacific/Chatham", "Asia/Kathmandu", "Asia/Tokyo"]
        let zones = identifiers.map { TimeZoneGeometry(id: $0, rings: [], bounds: []) }
        for date in [summer, Date(timeIntervalSince1970: 1_735_776_000)] {
            for standard in [false, true] {
                for identifier in identifiers {
                    let selectedZone = try XCTUnwrap(TimeZone(identifier: identifier))
                    let offset = AtlasTimeZoneEngine.colorOffsetMinutes(at: date, in: selectedZone,
                                                                       useStandardTime: standard)
                    let colors = AtlasTimeZoneEngine.colors(zones: zones, at: date,
                        useStandardTime: standard, selectedOffsetMinutes: offset)
                    for other in identifiers {
                        let zone = try XCTUnwrap(TimeZone(identifier: other))
                        let expected: CGFloat = AtlasTimeZoneEngine.colorOffsetMinutes(at: date, in: zone,
                            useStandardTime: standard) == offset ? 0.9 : 0.12
                        XCTAssertEqual(try XCTUnwrap(colors[other]).cgColor.alpha, expected, accuracy: 0.001,
                                       "\(identifier) -> \(other), standard=\(standard), \(date)")
                    }
                }
            }
        }
    }

    func testCompanionUsesPhonePresentationForOverlappingLegacyPhotoVisit() {
        for country in ["DE", "IT", "JP", "NZ"] {
            let manual = PlaceMark(status: .visited, kind: .city, name: "Old \(country) visit",
                                   countryISO2: country, note: "Preserve handwriting", source: .imported)
            let photo = PlaceMark(status: .visited, kind: .city, name: "Photo stop", countryISO2: country,
                                  startDate: summer, endDate: summer, source: .photo)
            let saved = SavedTrip(stopIDs: [manual.id], title: "My holiday", notes: "Never rewrite",
                startDate: summer.addingTimeInterval(-86_400), endDate: summer.addingTimeInterval(86_400))
            assertPhoneParity(marks: [manual, photo], saved: [saved], expected: 1)
        }
    }

    func testFourCompanionRowsDoNotAppearWhenPhoneShowsOneDuringPartialSync() {
        let mark = PlaceMark(status: .visited, kind: .city, name: "Retained visit", countryISO2: "DE",
                             startDate: summer, endDate: summer, note: "Keep", source: .manual)
        let saved = [SavedTrip(stopIDs: [mark.id], title: "My trip", notes: "Keep trip",
                              startDate: summer, endDate: summer)] + (0..<3).map { index in
            SavedTrip(stopIDs: [UUID()], title: "Pending trip \(index)", notes: "Still syncing",
                      startDate: summer, endDate: summer, independentDates: true)
        }
        assertPhoneParity(marks: [mark], saved: saved, expected: 1)
        // Missing members are not deleted. When their records arrive, both surfaces regain them.
        let restored = saved.dropFirst().map { trip in
            PlaceMark(id: trip.stopIDs[0], status: .visited, kind: .city, name: trip.title,
                      countryISO2: "DE", source: .manual)
        }
        assertPhoneParity(marks: [mark] + restored, saved: saved, expected: 4)
    }

    func testCompanionKeepsExplicitSameDayJourneysAndHonorsExcludedStops() {
        let mark = PlaceMark(status: .visited, kind: .city, name: "Repeat visit", countryISO2: "JP",
                             startDate: summer, endDate: summer, source: .manual)
        let independent = ["Morning", "Evening"].map {
            SavedTrip(stopIDs: [mark.id], title: $0, notes: "Keep \($0)", startDate: summer,
                      endDate: summer, independentDates: true)
        }
        assertPhoneParity(marks: [mark], saved: independent, expected: 2)
        let excluded = SavedTrip(stopIDs: [mark.id], title: "Excluded", notes: "Keep",
                                 startDate: summer, endDate: summer, excludedStopIDs: [mark.id])
        assertPhoneParity(marks: [mark], saved: [excluded], expected: 0)
    }

    func testPhotoAccessRecoveryDoesNotRequireReimportOrChangeAlbumScope() throws {
        let suite = "CompanionSync1123Tests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let scope = PhotoLibraryScopeConfiguration(mode: .selectedAlbums,
            albums: [PhotoAlbumReference(id: "retained-album", title: "Holiday")])
        _ = PhotoLibraryScopeStore.apply(scope, behavior: .futureImportsOnly, defaults: defaults)
        let before = defaults.dictionaryRepresentation()
        let ids = ["apple-1", "apple-2", "immich:remote", "drive:remote"]
        let limited = PhotoAccessSnapshot(level: .limited, accessibleAssetIDs: ["apple-1"], updatedAt: summer)
        for (level, snapshot, expected) in [
            (PhotoAccessLevel.full, PhotoAccessSnapshot.empty, ids),
            (.limited, limited, ["apple-1", "immich:remote", "drive:remote"]),
            (.none, limited, ["immich:remote", "drive:remote"]),
            (.full, limited, ids),
        ] {
            XCTAssertEqual(PhotoAccessPolicy.viewableAssetIDs(ids, liveLevel: level, snapshot: snapshot), expected)
            XCTAssertEqual(PhotoLibraryScopeStore.configuration(defaults: defaults), scope)
        }
        XCTAssertTrue(NSDictionary(dictionary: defaults.dictionaryRepresentation()).isEqual(to: before))
    }

    func testCanonicalCompanionPreservesAutomaticAndHiddenRepeatVisitsOnTheWire() throws {
        for country in ["DE", "CA", "JP", "NZ"] {
            let visits = (0..<3).map { index in
                let date = summer.addingTimeInterval(Double(index) * 30 * 86_400)
                return PlaceMark(status: .visited, kind: .city, name: "Stop \(index)", countryISO2: country,
                                 startDate: date, endDate: date, note: "Keep \(index)", source: .manual)
            }
            assertPhoneParity(marks: visits, saved: [], expected: 3)
            let hidden = SavedTrip(stopIDs: [visits[1].id], title: "Private trip", notes: "Do not export",
                startDate: visits[1].startDate, endDate: visits[1].endDate, hiddenFromHistory: true)
            assertPhoneParity(marks: visits, saved: [hidden], expected: 2)
            let snapshot = CrossPlatformExperienceProjection.phoneSnapshot(from: visits, savedTrips: [hidden])
            let encoded = try JSONEncoder().encode(snapshot)
            XCTAssertEqual(try JSONDecoder().decode(CrossPlatformExperienceSnapshot.self, from: encoded), snapshot)
            XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("Do not export"))
            let enriched = snapshot.countingPhotos([
                TripPhotoAsset(id: "same", date: summer), TripPhotoAsset(id: "same", date: summer)])
            XCTAssertEqual(enriched.recentTrips.reduce(0) { $0 + $1.photoCount }, 1)
            XCTAssertEqual(enriched.recentTrips.map(\.id), snapshot.recentTrips.map(\.id))
        }
    }

    func testPhoneExportCallSitesCannotFallBackToIndependentTripAssembly() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Mapsake/App/RootView.swift")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "Simulator source contract")
        let source = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(source.contains("CrossPlatformExperienceProjection.phoneSnapshot("))
        XCTAssertFalse(source.contains("CrossPlatformExperienceProjection.snapshot("))
        XCTAssertTrue(source.contains("projected.countingPhotos(photoAssets)"))
        let settings = try String(contentsOf: root.appendingPathComponent(
            "Mapsake/Features/Profile/WidgetSettingsView.swift"), encoding: .utf8)
        XCTAssertFalse(settings.contains("WidgetExport.update("))
        XCTAssertFalse(settings.contains("CrossPlatformExperienceProjection."))
        let photos = try String(contentsOf: root.appendingPathComponent(
            "Mapsake/Features/Import/PhotoLibraryScopeView.swift"), encoding: .utf8)
        let refresh = try XCTUnwrap(photos.components(separatedBy: "private func refreshAccess() async {").last)
            .components(separatedBy: "private func prepare")[0]
        XCTAssertTrue(photos.contains(".task(id: scenePhase)"))
        XCTAssertTrue(refresh.contains("PhotoAccessSnapshotStore.refresh()"))
        for forbidden in ["PhotoLibraryScopeStore.apply", "ScannedAssetsStore.reset", "importer.start",
                          "PhotoMetadataStore.reset", "removeItem("] {
            XCTAssertFalse(refresh.contains(forbidden), "Refreshing access is not a rebuild")
        }
    }

    func testPhoneCompanionAndPhotoVisibilityBenchmarks() {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let count = tier == .small ? 100 : tier == .medium ? 1_000 : 10_000
            let marks = (0..<count).map { index in
                let date = summer.addingTimeInterval(Double(index) * 10 * 86_400)
                return PlaceMark(status: .visited, kind: .city, name: "Visit \(index)", countryISO2: "DE",
                                 startDate: date, endDate: date, source: .manual)
            }
            let saved = marks.map {
                SavedTrip(stopIDs: [$0.id], title: $0.name, notes: "Preserve", startDate: $0.startDate,
                          endDate: $0.endDate, independentDates: true)
            }
            let expectedIDs = Set(saved.map { $0.id.uuidString })
            Bench.measure("platform.phoneTrips@\(tier.rawValue)", op: "platform.snapshotProjection",
                          tier: tier, iterations: 10) {
                let snapshot = CrossPlatformExperienceProjection.phoneSnapshot(from: marks, savedTrips: saved)
                XCTAssertEqual(Set(snapshot.recentTrips.map(\.id)), expectedIDs)
            }
            let photos = (0..<(tier == .small ? 1_000 : tier == .medium ? 44_000 : 200_000)).map { "apple-\($0)" }
            let limited = PhotoAccessSnapshot(level: .limited,
                accessibleAssetIDs: Set(photos.prefix(photos.count / 2)), updatedAt: summer)
            Bench.measure("photos.accessRecovery@\(tier.rawValue)", tier: tier, iterations: 10) {
                XCTAssertEqual(PhotoAccessPolicy.viewableAssetIDs(photos, liveLevel: .limited, snapshot: limited).count,
                               photos.count / 2)
                XCTAssertEqual(PhotoAccessPolicy.viewableAssetIDs(photos, liveLevel: .full, snapshot: limited), photos)
            }
        }
    }

    func testStandardAndDaylightHighlightBenchmark() {
        let zones = TimeZone.knownTimeZoneIdentifiers.map { TimeZoneGeometry(id: $0, rings: [], bounds: []) }
        Bench.measure("atlas.timeZoneSeasonHighlight@small", tier: .small, iterations: 10) {
            for standard in [false, true] {
                let colors = AtlasTimeZoneEngine.colors(zones: zones, at: summer,
                    useStandardTime: standard, selectedOffsetMinutes: standard ? 60 : 120)
                XCTAssertEqual(colors.count, zones.count)
                XCTAssertEqual(colors["Europe/Berlin"]?.cgColor.alpha ?? 0, 0.9, accuracy: 0.001)
            }
        }
    }

    private func assertPhoneParity(marks: [PlaceMark], saved: [SavedTrip], expected: Int,
                                   file: StaticString = #filePath, line: UInt = #line) {
        let before = marks.map(BackupService.MarkDTO.init)
        let tripsBefore = saved
        let phone = Trip.assemble(marks: marks, savedTrips: saved)
        let companion = CrossPlatformExperienceProjection.phoneSnapshot(from: marks, savedTrips: saved).recentTrips
        XCTAssertEqual(phone.count, expected, file: file, line: line)
        XCTAssertEqual(companion.count, phone.count, file: file, line: line)
        for trip in phone {
            let item = companion.first { $0.id == trip.id }
            XCTAssertEqual(item?.title, trip.title, file: file, line: line)
            XCTAssertEqual(item?.startDate, trip.start, file: file, line: line)
            XCTAssertEqual(item?.endDate, trip.end, file: file, line: line)
        }
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before, file: file, line: line)
        XCTAssertEqual(saved, tripsBefore, file: file, line: line)
    }
}
