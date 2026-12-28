//
//  Release1120FollowupTests.swift
//  MapsakeBenchTests
//
//  Build 85 regressions reported from the first 1.12.0 TestFlight build. Every projection in
//  this file is read-only and the irreplaceable manual-record fixture is fingerprinted around
//  the stress benchmarks.
//

import XCTest
import CoreGraphics
@testable import Mapsake

@MainActor
final class Release1120FollowupTests: XCTestCase {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    func testProfileFeatureTilesAreAStableTwoByTwoGrid() {
        XCTAssertEqual(ProfileFeatureGridLayout.columnCount, 2)
        XCTAssertEqual(
            ProfileFeatureGridLayout.rows,
            [[.memories, .travelDNA], [.stamps, .travelGames]])
    }

    func testProfileSummaryUsesEarliestRecordedEvidenceWithoutMutatingMarks() {
        let manual = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "manual:irreplaceable",
            name: "Manual record", startDate: date(2021, 4, 9), note: "Keep exactly",
            source: .manual, createdAt: date(2021, 4, 10))
        let photo = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "photo:later",
            name: "Photo record", presenceDays: [date(2019, 7, 2), date(2019, 7, 3)],
            photoCount: 2, source: .photo, createdAt: date(2024, 1, 1))
        let undated = PlaceMark(
            status: .next, kind: .country, gazetteerID: "DE", name: "Germany",
            source: .manual, createdAt: date(2022, 2, 2))
        let before = [manual, photo, undated].map(BackupService.MarkDTO.init)

        let result = ProfileSummaryProjection.earliestRecordedDate(
            [manual, photo, undated].map(ProfileRecordedPlaceInput.init))

        XCTAssertEqual(result, date(2019, 7, 2))
        XCTAssertEqual([manual, photo, undated].map(BackupService.MarkDTO.init), before)
    }

    func testProfileHomesShowFirstTwoAndAggregateTheRest() {
        let homes = (0..<5).map {
            ProfileHome(name: "Home \($0)", subtitle: nil, countryISO2: "DE",
                        regionCode: nil, latitude: nil, longitude: nil)
        }
        let result = ProfileHomePresentation.project(homes)
        XCTAssertEqual(result.visible.map(\.name), ["Home 0", "Home 1"])
        XCTAssertEqual(result.additionalCount, 3)
        XCTAssertEqual(ProfileHomePresentation.project([]).additionalCount, 0)
    }

    func testProfileCountryListUsesTheSameOptionalEntityOverridesAsHeadlineCount() {
        let selected: Set<String> = ["GL", "SJ", "XT", "XK", "TW", "EH", "DE"]
        let overrides = Dictionary(uniqueKeysWithValues: selected.map { ($0, true) })
        let result = ProfileCountryListProjection.countryCodes(
            selected: selected, mode: .un, overrides: overrides)
        XCTAssertEqual(result, WorldCount.countedCountries(
            selected, mode: .un, overrides: overrides))
        XCTAssertTrue(["GL", "SJ", "XT"].allSatisfy(result.contains))
        XCTAssertTrue(["XK", "TW", "EH"].allSatisfy(result.contains))
        XCTAssertEqual(ProfileCountryListProjection.displayName(for: "XT"), "Transnistria")
        XCTAssertNotEqual(ProfileCountryListProjection.displayName(for: "GL"), "GL")
        XCTAssertNotEqual(ProfileCountryListProjection.displayName(for: "SJ"), "SJ")
    }

    func testLegacyLocalizedCountryIdentifiersCollapseIntoCanonicalCountriesWithoutMutation() {
        let cases: [(raw: String, name: String, expected: String)] = [
            ("CROATIA", "Croatia", "HR"),
            ("NORTH MACEDONIA", "North Macedonia", "MK"),
            ("SERBIA", "Serbia", "RS"),
            ("SLOWENIEN", "Slowenien", "SI"),
            ("ÖSTERREICH", "Österreich", "AT"),
            ("Allemagne", "Allemagne", "DE"),
            ("Ucraina", "Ucraina", "UA"),
        ]
        let legacy = cases.map {
            PlaceMark(
                status: .visited, kind: .country, gazetteerID: nil,
                name: $0.name, countryISO2: $0.raw, note: "Keep exactly", source: .manual)
        }
        let before = legacy.map(BackupService.MarkDTO.init)

        XCTAssertEqual(
            legacy.compactMap(CanonicalPlaceResolver.effectiveCountryISO2),
            cases.map(\.expected))
        let canonical = ProfileCountryListProjection.countryCodes(
            selected: Set(legacy.compactMap(CanonicalPlaceResolver.effectiveCountryISO2)),
            mode: .all, overrides: [:])
        XCTAssertEqual(canonical, Set(cases.map(\.expected)))
        XCTAssertEqual(legacy.map(BackupService.MarkDTO.init), before)
    }

    func testPDFCountrySummaryUsesTheExactProfileInventoryProjection() {
        let profileProjection = ProfileCountryListProjection.countryCodes(
            selected: ["CROATIA", "HR", "GREENLAND", "GL"],
            mode: .un, overrides: ["GL": false])
        let snapshot = PDFTravelReportSnapshot(
            profileName: "Traveler", generatedAt: date(2026, 9, 3),
            marks: [
                PDFTravelReportMark(
                    status: "visited", kind: "country", name: "Croatia",
                    countryISO2: "CROATIA", startDate: nil, endDate: nil, note: nil,
                    latitude: nil, longitude: nil, source: "manual", photoCount: 0),
                PDFTravelReportMark(
                    status: "visited", kind: "country", name: "Croatia",
                    countryISO2: "HR", startDate: nil, endDate: nil, note: nil,
                    latitude: nil, longitude: nil, source: "photo", photoCount: 12),
                PDFTravelReportMark(
                    status: "visited", kind: "country", name: "Greenland",
                    countryISO2: "GL", startDate: nil, endDate: nil, note: nil,
                    latitude: nil, longitude: nil, source: "manual", photoCount: 1),
            ],
            indexedPhotoCount: 12,
            countedCountryCodes: profileProjection)
        XCTAssertEqual(profileProjection, ["HR"])
        XCTAssertEqual(snapshot.countedCountryCodes, ["HR"])
        XCTAssertEqual(PDFTravelReportRenderer.summaryCountryCount(snapshot), 1)
        XCTAssertEqual(PDFTravelReportRenderer.highlightCountryCodes(snapshot), ["HR"])
    }

    func testSuspensionScaleGapsStaySeparateFromForegroundStalls() {
        XCTAssertTrue(PerformanceSceneTransitionPolicy.isSamplingGap(240))
        XCTAssertTrue(PerformanceSceneTransitionPolicy.isSamplingGap(30))
        XCTAssertFalse(PerformanceSceneTransitionPolicy.isSamplingGap(2.678))
    }

    func testLowFrequencyFrameObserverDoesNotReportItsIntentionalCadenceAsHitches() {
        XCTAssertEqual(
            PerformanceFrameTiming.overrunMilliseconds(
                elapsedSeconds: 0.125, expectedFramesPerSecond: 8),
            0, accuracy: 0.01)
        XCTAssertEqual(
            PerformanceFrameTiming.overrunMilliseconds(
                elapsedSeconds: 0.180, expectedFramesPerSecond: 8),
            55, accuracy: 0.01)
        XCTAssertEqual(
            PerformanceFrameTiming.overrunMilliseconds(
                elapsedSeconds: 1.0 / 60.0, expectedFramesPerSecond: 60),
            0, accuracy: 0.01)
    }

    func testCanonicalISOHotPathAcceptsOrdinaryAndOptionalTwoLetterCodes() {
        for code in ["US", "CA", "DE", "HR", "XK", "XT", "SJ", "GL"] {
            XCTAssertEqual(
                CanonicalPlaceResolver.canonicalCountryISO2(
                    rawIdentifier: code.lowercased(), fallbackName: nil),
                code)
        }
    }

    func testPerformanceSnapshotPackageIsMachineReadablePrivacyBoundedAndRepeatable() throws {
        let first = PerformanceSnapshotEnvelope.fixture(
            captureID: "capture-one", context: "atlas", performanceJSON: "{\"schema\":3}")
        let second = PerformanceSnapshotEnvelope.fixture(
            captureID: "capture-two", context: "profile", performanceJSON: "{\"schema\":3}")
        let firstFiles = PerformanceSnapshotPackageBuilder.files(for: first)
        let secondFiles = PerformanceSnapshotPackageBuilder.files(for: second)
        XCTAssertEqual(Set(firstFiles.map(\.path)), [
            "manifest.json", "performance.json", "threads.json", "memory.json",
            "analysis.json", "recent-logs.txt",
        ])
        XCTAssertEqual(Set(secondFiles.map(\.path)), Set(firstFiles.map(\.path)))
        XCTAssertTrue(firstFiles.allSatisfy { $0.data.count < 5_000_000 })
        XCTAssertNotEqual(first.captureID, second.captureID)
        XCTAssertNotEqual(first.context, second.context)
        let manifest = try XCTUnwrap(firstFiles.first { $0.path == "manifest.json" })
        let root = try XCTUnwrap(
            JSONSerialization.jsonObject(with: manifest.data) as? [String: Any])
        XCTAssertEqual(root["schema"] as? Int, 1)
        XCTAssertEqual(root["captureID"] as? String, "capture-one")
        XCTAssertEqual(root["containsPhotoBytes"] as? Bool, false)
        XCTAssertEqual(root["containsTravelRecords"] as? Bool, false)
        XCTAssertEqual(PerformanceSnapshotQueuePolicy.maximumPendingCaptures, 8)
        XCTAssertEqual(PerformanceSnapshotWire.category, "Performance Snapshot")
        let archive = try XCTUnwrap(PerformanceSnapshotPackageBuilder.zipData(for: first))
        XCTAssertGreaterThan(archive.count, 100)
        XCTAssertEqual(Array(archive.prefix(2)), [0x50, 0x4B])
    }

    func testPerformanceSnapshotFollowupPoliciesMatchCapturedResourceEscalation() {
        XCTAssertFalse(AtlasMapSurfaceLifecyclePolicy.shouldDismantle(isSceneActive: true),
                       "the selected Atlas retains its one MapKit surface")
        XCTAssertFalse(AtlasMapSurfaceLifecyclePolicy.shouldDismantle(isSceneActive: false),
                       "backgrounding pauses rather than overlaps MapKit renderers")
        XCTAssertFalse(AtlasMapSurfaceLifecyclePolicy.shouldClearMemorySafeMode(
            isProcessTerminating: false),
            "memory-safe rendering must remain sticky for the process")

        XCTAssertEqual(AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .nominal, lowPower: false, timeZones: false), 1)
        XCTAssertEqual(AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .fair, lowPower: false, timeZones: false), 1)
        XCTAssertEqual(AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .nominal, lowPower: false, timeZones: true), 1)
        XCTAssertEqual(AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .fair, lowPower: false, timeZones: true), 1)

        let now = date(2026, 9, 4)
        XCTAssertTrue(FriendRefreshCadencePolicy.shouldRefresh(
            reason: "launch", lastAutomaticAttempt: nil, now: now))
        XCTAssertFalse(FriendRefreshCadencePolicy.shouldRefresh(
            reason: "foreground", lastAutomaticAttempt: now.addingTimeInterval(-60), now: now))
        XCTAssertTrue(FriendRefreshCadencePolicy.shouldRefresh(
            reason: "foreground", lastAutomaticAttempt: now.addingTimeInterval(-16 * 60), now: now))
        XCTAssertTrue(FriendRefreshCadencePolicy.shouldRefresh(
            reason: "pull", lastAutomaticAttempt: now, now: now))

        XCTAssertTrue(ExportPipelinePolicy.shouldRun(
            signature: "revision-2", lastCompletedSignature: "revision-1", isActive: true))
        XCTAssertFalse(ExportPipelinePolicy.shouldRun(
            signature: "revision-2", lastCompletedSignature: "revision-2", isActive: true))
        XCTAssertFalse(ExportPipelinePolicy.shouldRun(
            signature: "revision-2", lastCompletedSignature: "revision-1", isActive: false))
        XCTAssertEqual(CloudImportRefreshPolicy.coalescingDelay, .milliseconds(500))

        XCTAssertTrue(PerformanceSnapshotLogPolicy.shouldReuse(
            collectedAt: now.addingTimeInterval(-10), now: now))
        XCTAssertFalse(PerformanceSnapshotLogPolicy.shouldReuse(
            collectedAt: now.addingTimeInterval(-31), now: now))
        XCTAssertEqual(PerformanceSnapshotLogPolicy.maximumEntries, 400)
        XCTAssertEqual(PerformanceSnapshotLogPolicy.lookbackMinutes, 10)
    }

    func testAchievementCatalogMemoBuildsOncePerDerivedRevision() {
        var memo = RevisionValueMemo<String, [Int]>()
        var builds = 0
        for _ in 0..<151 {
            _ = memo.value(for: "same-revision") {
                builds += 1
                return [1, 2, 3]
            }
        }
        XCTAssertEqual(builds, 1, "the captured 151 equivalent requests need one calculation")
        XCTAssertEqual(memo.value(for: "new-revision") {
            builds += 1
            return [4]
        }, [4])
        XCTAssertEqual(builds, 2)
    }

    func testPerformanceSchedulingPoliciesNeverMutateManualRecords() {
        let manual = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "manual:performance-snapshot",
            name: "Irreplaceable manual location", latitude: 52.52, longitude: 13.405,
            countryISO2: "DE", startDate: date(2018, 5, 2),
            note: "Never rewrite this note", source: .manual)
        let before = BackupService.MarkDTO(manual)
        let now = date(2026, 9, 4)

        for index in 0..<10_000 {
            _ = AtlasMapSurfaceLifecyclePolicy.shouldDismantle(
                isSceneActive: !index.isMultiple(of: 20))
            _ = FriendRefreshCadencePolicy.shouldRefresh(
                reason: index.isMultiple(of: 100) ? "pull" : "foreground",
                lastAutomaticAttempt: now.addingTimeInterval(-Double(index)), now: now)
            _ = ExportPipelinePolicy.shouldRun(
                signature: "revision-\(index / 100)",
                lastCompletedSignature: "revision-\((index - 1) / 100)", isActive: true)
        }

        XCTAssertEqual(BackupService.MarkDTO(manual), before)
    }

    func testFlagPopulationIsViewportBoundedAndCanHideEveryUnmarkedPlace() {
        var candidates: [AtlasFlagPopulationPolicy.Candidate] = []
        for index in 0..<252 {
            candidates.append(AtlasFlagPopulationPolicy.Candidate(
                code: String(format: "X%03d", index),
                latitude: -80 + Double(index % 16) * 10,
                longitude: -175 + Double(index % 36) * 10,
                area: Double(253 - index)))
        }
        let marked: Set<String> = ["X018", "X019", "X200"]
        let viewport = AtlasFlagViewport(
            minimumLatitude: -10, maximumLatitude: 10,
            westernLongitude: -15, easternLongitude: 15, crossesDateLine: false)
        let visible = AtlasFlagPopulationPolicy.countryCodes(
            candidates: candidates, marked: marked, density: .full,
            awaitingInitialContentRender: false, showUnmarked: true, viewport: viewport)
        XCTAssertLessThan(visible.count, candidates.count)
        let allCodes = Set(candidates.map { $0.code })
        XCTAssertTrue(visible.isSubset(of: allCodes))

        let privateOnly = AtlasFlagPopulationPolicy.countryCodes(
            candidates: candidates, marked: marked, density: .full,
            awaitingInitialContentRender: false, showUnmarked: false, viewport: viewport)
        XCTAssertEqual(privateOnly, marked)

        let dateLine = AtlasFlagViewport(
            minimumLatitude: -20, maximumLatitude: 20,
            westernLongitude: 170, easternLongitude: -170, crossesDateLine: true)
        let edgeCandidates = [
            AtlasFlagPopulationPolicy.Candidate(
                code: "east", latitude: 0, longitude: 179, area: 1),
            AtlasFlagPopulationPolicy.Candidate(
                code: "west", latitude: 0, longitude: -179, area: 1),
            AtlasFlagPopulationPolicy.Candidate(
                code: "middle", latitude: 0, longitude: 0, area: 1),
        ]
        XCTAssertEqual(
            AtlasFlagPopulationPolicy.countryCodes(
                candidates: edgeCandidates, marked: [], density: .full,
                awaitingInitialContentRender: false, showUnmarked: true, viewport: dateLine),
            ["east", "west"])
    }

    func testPhotoBubbleSelectionIdentityIsStableAndDuplicatePresentationIsRejected() {
        let first = PhotoBubbleSelectionPolicy.identity(assetIDs: ["c", "a", "b", "a"])
        let reordered = PhotoBubbleSelectionPolicy.identity(assetIDs: ["b", "c", "a"])
        XCTAssertEqual(first, reordered)
        XCTAssertTrue(PhotoBubbleSelectionPolicy.shouldPresent(currentID: nil, candidateID: first))
        XCTAssertFalse(PhotoBubbleSelectionPolicy.shouldPresent(currentID: first, candidateID: reordered))
        XCTAssertFalse(PhotoBubbleSelectionPolicy.shouldPresent(currentID: "another", candidateID: first))
    }

    func testParkPhotoProjectionSupportsOrdinaryHolesAndDateLinePolygons() {
        let outer = [
            GeoCoordinate(latitude: 0, longitude: 0), GeoCoordinate(latitude: 0, longitude: 10),
            GeoCoordinate(latitude: 10, longitude: 10), GeoCoordinate(latitude: 10, longitude: 0),
        ]
        let hole = [
            GeoCoordinate(latitude: 4, longitude: 4), GeoCoordinate(latitude: 4, longitude: 6),
            GeoCoordinate(latitude: 6, longitude: 6), GeoCoordinate(latitude: 6, longitude: 4),
        ]
        let photos = [
            DestinationPhotoPoint(id: "inside", latitude: 2, longitude: 2, date: date(2025, 1, 1)),
            DestinationPhotoPoint(id: "hole", latitude: 5, longitude: 5, date: date(2025, 1, 2)),
            DestinationPhotoPoint(id: "outside", latitude: 20, longitude: 20, date: nil),
        ]
        XCTAssertEqual(
            FeaturedDestinationPhotoProjection.assetIDs(points: photos, rings: [outer, hole]),
            ["inside"])

        let dateLine = [
            GeoCoordinate(latitude: -5, longitude: 175), GeoCoordinate(latitude: -5, longitude: -175),
            GeoCoordinate(latitude: 5, longitude: -175), GeoCoordinate(latitude: 5, longitude: 175),
        ]
        XCTAssertEqual(
            FeaturedDestinationPhotoProjection.assetIDs(
                points: [DestinationPhotoPoint(id: "island", latitude: 0, longitude: 179, date: nil)],
                rings: [dateLine]),
            ["island"])
    }

    func testStressPDFIsShareableAndAlwaysOnePage() {
        let marks = (0..<10_000).map { index in
            PDFTravelReportMark(
                status: index.isMultiple(of: 3) ? "lived" : "visited",
                kind: index.isMultiple(of: 4) ? "country" : "city",
                name: "A very long place name \(index)", countryISO2: index.isMultiple(of: 2) ? "DE" : "CA",
                startDate: date(2010 + index % 16, 1 + index % 12, 1 + index % 27), endDate: nil,
                note: String(repeating: "Private note ", count: 30), latitude: 1, longitude: 2,
                source: "manual", photoCount: index % 800,
                presenceDays: [date(2024, 1 + index % 12, 1 + index % 27)])
        }
        let snapshot = PDFTravelReportSnapshot(
            profileName: "Traveler", generatedAt: date(2026, 8, 27), marks: marks,
            indexedPhotoCount: 44_000)
        let data = PDFTravelReportRenderer.render(
            snapshot: snapshot,
            options: PDFTravelReportOptions(
                summary: true, countryVisits: true, regionsCitiesAirports: true,
                travelTimeline: true, parksHeritage: true, photoStatistics: true,
                notes: true, coordinates: true, dataSources: true),
            colors: .init(visitedHex: "#2F80ED", livedHex: "#9B51E0", nextHex: "#27AE60"))
        let provider = CGDataProvider(data: data as CFData)
        let document = provider.flatMap(CGPDFDocument.init)
        XCTAssertNotNil(document)
        XCTAssertGreaterThan(data.count, 5_000)
        XCTAssertEqual(PDFTravelReportRenderer.maximumPageCount, 1)
        XCTAssertEqual(document?.numberOfPages, 1)
    }

    func testFollowupProjectionBenchmarksPreserveManualData() {
        guard BenchTiers.includes(.medium) else { return }
        let manual = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "manual:benchmark",
            name: "Irreplaceable", note: "Never rewrite", source: .manual)
        let before = BackupService.MarkDTO(manual)
        var candidates: [AtlasFlagPopulationPolicy.Candidate] = []
        candidates.reserveCapacity(5_000)
        for index in 0..<5_000 {
            candidates.append(AtlasFlagPopulationPolicy.Candidate(
                code: "F\(index)", latitude: Double(index % 170) - 85,
                longitude: Double(index % 358) - 179, area: Double(index + 1)))
        }
        var photos: [DestinationPhotoPoint] = []
        photos.reserveCapacity(44_000)
        for index in 0..<44_000 {
            photos.append(DestinationPhotoPoint(
                id: "photo-\(index)", latitude: Double(index % 100) / 10,
                longitude: Double(index % 100) / 10, date: nil))
        }
        let ring = [[
            GeoCoordinate(latitude: 0, longitude: 0), GeoCoordinate(latitude: 0, longitude: 5),
            GeoCoordinate(latitude: 5, longitude: 5), GeoCoordinate(latitude: 5, longitude: 0),
        ]]
        Bench.measure(
            "atlas.flagPopulation@medium", op: "atlas.flagPopulation",
            tier: .medium, iterations: 30
        ) {
            _ = AtlasFlagPopulationPolicy.countryCodes(
                candidates: candidates, marked: ["F1"], density: .full,
                awaitingInitialContentRender: false, showUnmarked: true,
                viewport: AtlasFlagViewport(
                    minimumLatitude: -5, maximumLatitude: 5,
                    westernLongitude: -5, easternLongitude: 5, crossesDateLine: false))
        }
        Bench.measure(
            "parks.photoProjection@medium", op: "parks.photoProjection",
            tier: .medium, iterations: 20
        ) {
            _ = FeaturedDestinationPhotoProjection.assetIDs(points: photos, rings: ring)
        }
        let snapshot = PerformanceSnapshotEnvelope.fixture(
            captureID: "benchmark", context: "atlas",
            performanceJSON: String(repeating: "p", count: 220_000),
            logs: String(repeating: "l", count: 120_000))
        Bench.measure(
            "diagnostics.performanceSnapshotPackage@medium",
            op: "diagnostics.performanceSnapshotPackage", tier: .medium,
            iterations: 10
        ) {
            _ = PerformanceSnapshotPackageBuilder.zipData(for: snapshot)
        }
        var lifecycleDecision = false
        Bench.measure(
            "performance.atlasTabLifecycle@medium",
            op: "performance.atlasTabLifecycle", tier: .medium,
            iterations: 100
        ) {
            for index in 0..<10_000 {
                lifecycleDecision = AtlasMapSurfaceLifecyclePolicy.shouldDismantle(
                    isSceneActive: !index.isMultiple(of: 20))
            }
        }
        var memo = RevisionValueMemo<String, [Int]>()
        var memoResult: [Int] = []
        Bench.measure(
            "performance.achievementRevisionMemo@medium",
            op: "performance.achievementRevisionMemo", tier: .medium,
            iterations: 100
        ) {
            for _ in 0..<151 {
                memoResult = memo.value(for: "stable") { Array(0..<300) }
            }
        }
        XCTAssertFalse(lifecycleDecision)
        XCTAssertEqual(memoResult.count, 300)
        XCTAssertEqual(BackupService.MarkDTO(manual), before)
    }
}
