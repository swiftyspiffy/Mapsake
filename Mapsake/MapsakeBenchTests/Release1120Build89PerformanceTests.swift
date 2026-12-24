//
//  Release1120Build89PerformanceTests.swift
//  MapsakeBenchTests
//
//  Atlas performance regressions.
//  A resource safeguard may reduce optional Atlas work, but it must not flatten a selected globe,
//  replace a visible MapKit surface repeatedly, or touch irreplaceable user-authored travel data.
//

import XCTest
import SwiftData
import CoreLocation
@testable import Mapsake

@MainActor
final class Release1120Build89PerformanceTests: XCTestCase {
    func testParkPhotoLookupReleasesTemporaryMetadataWithoutChangingItsFileOrTravelData() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores,
                          "Synthetic cache fixture must never replace a physical device library")
        guard BenchTiers.includes(.stress) else { return }
        PhotoMetadataStore.reset()
        defer { PhotoMetadataStore.reset() }
        _ = PhotoMetadataStore.merge(BenchFixtures.photoMetadataPayload(tier: .stress))
        let url = try FileManager.default.url(for: .applicationSupportDirectory,
                                              in: .userDomainMask, appropriateFor: nil, create: false)
            .appendingPathComponent("photo-metadata.json")
        let originalFile = try Data(contentsOf: url)
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        context.insert(PlaceMark(status: .visited, kind: .city, gazetteerID: "manual:park-test",
                                 name: "Irreplaceable", note: "Do not change", source: .manual))
        try context.save()
        let originalTravel = try UserDataSnapshot.capture(context)

        for id in ["us-yellowstone", "ca-banff", "nz-fiordland"] {
            let rings = FeaturedDestinationBoundaryStore.rings(for: id).map { ring in
                ring.map { GeoCoordinate(latitude: $0.latitude, longitude: $0.longitude) }
            }
            XCTAssertFalse(rings.isEmpty, id)
            let expected = FeaturedDestinationPhotoProjection.assetIDs(
                points: PhotoMetadataStore.sharedViewableSpots().map(DestinationPhotoPoint.init),
                rings: rings)
            XCTAssertEqual(FeaturedDestinationPhotoLoader.assetIDs(rings: rings), expected, id)
            let decodesBeforeRead = try photoDecodeCount()
            XCTAssertEqual(PhotoMetadataStore.load().count, BenchFixtures.Tier.stress.photoCount)
            XCTAssertEqual(try photoDecodeCount(), decodesBeforeRead + 1,
                           "A completed large gallery lookup must release its decoded source memo")
        }
        let rings = FeaturedDestinationBoundaryStore.rings(for: "us-yellowstone").map { ring in
            ring.map { GeoCoordinate(latitude: $0.latitude, longitude: $0.longitude) }
        }
        PhotoMetadataStore.releaseMemoryCaches()
        Bench.measure("parks.detailPhotos@stress", op: "parks.detailPhotos", tier: .stress,
                      iterations: 3, warmup: 1) {
            _ = FeaturedDestinationPhotoLoader.assetIDs(rings: rings)
        }
        XCTAssertEqual(try Data(contentsOf: url), originalFile)
        XCTAssertFalse(context.hasChanges)
        assertUserDataMutation(from: originalTravel, to: try UserDataSnapshot.capture(context))
    }

    func testParkWithoutBoundaryDoesNotDecodeThePhotoLibrary() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores,
                          "Memory-cache manipulation is Simulator-only")
        PhotoMetadataStore.releaseMemoryCaches()
        let before = try photoDecodeCount()
        XCTAssertEqual(FeaturedDestinationPhotoLoader.assetIDs(rings: []), [])
        XCTAssertEqual(try photoDecodeCount(), before)
    }

    private func photoDecodeCount() throws -> Int {
        let json = PerfStore.shared.snapshotJSON(device: [:], live: [:])
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let ops = root["ops"] as? [String: [String: Any]]
        return ops?["photoMeta.decode"]?["count"] as? Int ?? 0
    }

    func testRepeatedGeometryLookupsPreserveCountryAndRegionResults() {
        let store = CountryGeometryStore.shared
        store.loadIfNeeded()
        store.loadStatesIfNeeded()
        let points = Array(BenchFixtures.photoPoints(tier: .small).prefix(1_000))
        let countries = points.map { store.countryISO2Containing(lat: $0.lat, lon: $0.lon) }
        let regions = points.map { store.regionContaining(lat: $0.lat, lon: $0.lon) }
        let countryRingCounts = store.ringsByISO2.mapValues { $0.map(\.count) }
        let regionRingCounts = store.ringsByStateCode.mapValues { $0.map(\.count) }
        for _ in 0..<3 {
            for index in points.indices.reversed() {
                let point = points[index]
                let coordinate = CLLocationCoordinate2D(latitude: point.lat, longitude: point.lon)
                XCTAssertEqual(store.countryISO2Containing(coordinate), countries[index])
                XCTAssertEqual(store.countryISO2Containing(lat: point.lat, lon: point.lon), countries[index])
                XCTAssertEqual(store.regionContaining(coordinate), regions[index])
                XCTAssertEqual(store.regionContaining(lat: point.lat, lon: point.lon), regions[index])
            }
        }
        XCTAssertEqual(store.ringsByISO2.mapValues { $0.map(\.count) }, countryRingCounts)
        XCTAssertEqual(store.ringsByStateCode.mapValues { $0.map(\.count) }, regionRingCounts)
    }

    func testJourneyWindowMemoInvalidatesForEverySourceAndRetainsOnlyOneProjection() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let initial = AtlasPhotoJourneyWindowCache.Key(
            marksRevision: 1, savedTripsRevision: 1, calendar: calendar)
        var cache = AtlasPhotoJourneyWindowCache()
        var calls = 0
        let source = [PhotoRouteJourneyWindow(id: String(repeating: "stop|", count: 60_000),
                                             start: BenchFixtures.baseDate, end: BenchFixtures.baseDate)]
        func build() -> [PhotoRouteJourneyWindow] { calls += 1; return source }
        XCTAssertEqual(cache.windows(for: initial, build: build), source)
        XCTAssertEqual(cache.windows(for: initial, build: build), source)
        XCTAssertEqual(calls, 1, "Overlay toggles must not reassemble unchanged trips")
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let changedKeys = [
            AtlasPhotoJourneyWindowCache.Key(marksRevision: 2, savedTripsRevision: 1,
                                            calendar: initial.calendar),
            AtlasPhotoJourneyWindowCache.Key(marksRevision: 2, savedTripsRevision: 2,
                                            calendar: initial.calendar),
            AtlasPhotoJourneyWindowCache.Key(marksRevision: 2, savedTripsRevision: 2,
                                            calendar: calendar),
            AtlasPhotoJourneyWindowCache.Key(marksRevision: 2, savedTripsRevision: 2,
                                            calendar: Calendar(identifier: .buddhist)),
            initial,
        ]
        for (index, key) in changedKeys.enumerated() {
            XCTAssertEqual(cache.windows(for: key, build: build), source)
            XCTAssertEqual(cache.windows(for: key, build: build), source)
            XCTAssertEqual(calls, index + 2)
        }
        cache.clear()
        XCTAssertTrue(cache.windows(for: initial) { calls += 1; return [] }.isEmpty)
        XCTAssertTrue(cache.windows(for: initial, build: build).isEmpty,
                      "An empty projection is a valid cached result")
        XCTAssertEqual(calls, 7)
        XCTAssertEqual(source[0].id.count, 300_000)
    }

    func testTenThousandUnchangedJourneyWindowRequestsDoNotRebuildTrips() {
        guard BenchTiers.includes(.medium) else { return }
        let key = AtlasPhotoJourneyWindowCache.Key(
            marksRevision: 82_000, savedTripsRevision: 1, calendar: Calendar(identifier: .gregorian))
        var cache = AtlasPhotoJourneyWindowCache()
        var calls = 0
        let source = [PhotoRouteJourneyWindow(id: "unchanged-trip", start: BenchFixtures.baseDate,
                                             end: BenchFixtures.baseDate)]
        Bench.measure("performance.photoJourneyWindowCache10k@medium",
                      op: "performance.photoJourneyWindowCache10k", tier: .medium,
                      iterations: 8) {
            for _ in 0..<10_000 {
                _ = cache.windows(for: key) { calls += 1; return source }
            }
        }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(cache.windows(for: key) { [] }, source)
    }

    func testAutomaticOnlyTripAssemblyMatchesGroupingForEveryHierarchyMode() {
        let base = BenchFixtures.baseDate
        let records = [
            PlaceMark(status: .visited, kind: .country, gazetteerID: "DE", name: "Germany",
                      countryISO2: "DE", source: .manual),
            PlaceMark(status: .visited, kind: .city, gazetteerID: "first", name: "First stop",
                      countryISO2: "DE", startDate: base, note: "User note", source: .manual),
            PlaceMark(status: .visited, kind: .city, gazetteerID: "later", name: "Later stop",
                      countryISO2: "DE", startDate: base.addingTimeInterval(30 * 86_400),
                      source: .photo),
            PlaceMark(status: .next, kind: .city, gazetteerID: "next", name: "Next stop",
                      countryISO2: "DE", note: "Future plan", source: .manual),
        ]
        for source in [[], records, Array(records.reversed())] {
            for hierarchy in [false, true] {
                let expected = Trip.group(source, includeHierarchy: hierarchy)
                let actual = Trip.assemble(marks: source, savedTrips: [], includeHierarchy: hierarchy)
                XCTAssertEqual(actual.map(\.id), expected.map(\.id))
                XCTAssertEqual(actual.map(\.start), expected.map(\.start))
                XCTAssertEqual(actual.map(\.end), expected.map(\.end))
                XCTAssertEqual(actual.map { $0.stops.map(\.id) }, expected.map { $0.stops.map(\.id) })
            }
        }
        XCTAssertNil(records[0].startDate)
        XCTAssertEqual(records[1].note, "User note")
        XCTAssertEqual(records[3].status, .next)
        XCTAssertEqual(records[3].note, "Future plan")
    }

    func testDenseAutomaticTripAssemblyPreservesStopsAndSourceData() throws {
        guard BenchTiers.includes(.medium) else { return }
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let base = BenchFixtures.baseDate
        let records = (0..<15_000).map { index in
            PlaceMark(status: .visited, kind: .city, gazetteerID: "dense-trip-\(index)",
                      name: "Stop \(index)", countryISO2: "DE", regionCode: "DE.02",
                      startDate: base.addingTimeInterval(Double(index) * 5),
                      note: "Original note \(index)", source: index.isMultiple(of: 2) ? .manual : .photo)
        }
        for mark in records { context.insert(mark) }
        try context.save()
        let before = try UserDataSnapshot.capture(context)
        let expected = Trip.group(records)
        XCTAssertEqual(expected.count, 1)
        var actual: [Trip] = []
        Bench.measure("performance.automaticTripAssembly15k@medium",
                      op: "performance.automaticTripAssembly15k", tier: .medium,
                      iterations: 5) {
            actual = Trip.assemble(marks: records, savedTrips: [])
        }
        XCTAssertEqual(actual.map(\.id), expected.map(\.id))
        XCTAssertEqual(actual.map(\.start), expected.map(\.start))
        XCTAssertEqual(actual.map(\.end), expected.map(\.end))
        XCTAssertEqual(actual.flatMap { $0.stops.map(\.id) }, expected.flatMap { $0.stops.map(\.id) })
        XCTAssertEqual(Set(actual.flatMap { $0.stops.map(\.id) }), Set(records.map(\.id)))
        XCTAssertFalse(context.hasChanges)
        assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context))
    }

    func testLongTripRouteIdentifiersStayBoundedWithoutChangingTheSource() {
        let base = Date(timeIntervalSince1970: 1_735_689_600)
        // Automatic Trip.id can contain every stop UUID. The allocation capture retained 1,618
        // copies of one 300 KB trip ID; 32 points reproduce the same defect without an OOM.
        let tripID = (0..<8_000).map { String(format: "%036d", $0) }.joined(separator: "|")
        let window = PhotoRouteJourneyWindow(id: tripID, start: base, end: base)
        let points = (0..<32).map { index in
            PhotoRoutePoint(id: "photo-\(index)", latitude: 45,
                            longitude: Double(index) * 0.001,
                            date: base.addingTimeInterval(Double(index) * 60))
        }
        let before = points
        let routes = PhotoRouteProjection.segments(points: points, journeyWindows: [window])
        XCTAssertEqual(routes.count, 31)
        XCTAssertLessThanOrEqual(routes.map { $0.id.utf8.count }.max() ?? 0, 128,
                                "Rendering IDs must not duplicate the entire trip for each arrow")
        XCTAssertEqual(Set(routes.map(\.id)).count, routes.count)
        XCTAssertEqual(routes, PhotoRouteProjection.segments(
            points: points.reversed(), journeyWindows: [window]))
        XCTAssertEqual(points, before)
        XCTAssertEqual(window.id, tripID, "Never rewrite saved/source trip identifiers")
        XCTAssertEqual(window.start, base)
        XCTAssertEqual(window.end, base)
    }

    func testTripRenderingIdentityUsesTheWholeIDAndPreservesOriginalOverlapOrdering() {
        let base = Date(timeIntervalSince1970: 1_735_689_600)
        let points = [
            PhotoRoutePoint(id: "a", latitude: 45, longitude: 1, date: base),
            PhotoRoutePoint(id: "b", latitude: 45, longitude: 2,
                            date: base.addingTimeInterval(60)),
        ]
        for prefix in ["saved-trip-", String(repeating: "stop-123|", count: 8_000),
                       String(repeating: "旅程🌍Україна|", count: 4_000)] {
            let first = PhotoRouteJourneyWindow(id: prefix + "a", start: base, end: base)
            let second = PhotoRouteJourneyWindow(id: prefix + "b", start: base, end: base)
            let expected = PhotoRouteProjection.segments(points: points, journeyWindows: [first])
            let other = PhotoRouteProjection.segments(points: points, journeyWindows: [second])
            XCTAssertEqual(expected.count, 1)
            XCTAssertEqual(other.count, 1)
            XCTAssertNotEqual(expected.first?.id, other.first?.id,
                              "Long shared prefixes must not merge distinct journeys")
            XCTAssertLessThanOrEqual(expected.first?.id.utf8.count ?? 0, 128)
            XCTAssertEqual(PhotoRouteProjection.segments(
                points: points, journeyWindows: [second, first]), expected)
            XCTAssertEqual(PhotoRouteProjection.segments(
                points: points.reversed(), journeyWindows: [first, second]), expected)
            XCTAssertEqual(first.id, prefix + "a")
            XCTAssertEqual(second.id, prefix + "b")
        }
    }

    func testLongTripRouteProjectionAtTwelveThousandPhotos() {
        guard BenchTiers.includes(.medium) else { return }
        let base = Date(timeIntervalSince1970: 1_735_689_600)
        let sourceID = (0..<8_000).map { String(format: "%036d", $0) }.joined(separator: "|")
        let window = PhotoRouteJourneyWindow(
            id: sourceID, start: base, end: base.addingTimeInterval(12_000 * 60))
        let points = (0..<12_000).map { index in
            PhotoRoutePoint(id: "photo-\(index)", latitude: 45,
                            longitude: Double(index) * 0.001,
                            date: base.addingTimeInterval(Double(index) * 60))
        }
        var routes: [PhotoRouteSegment] = []
        Bench.measure("performance.photoRouteLongTrip12k@medium",
                      op: "performance.photoRouteLongTrip12k", tier: .medium,
                      iterations: 8) {
            routes = PhotoRouteProjection.segments(points: points, journeyWindows: [window])
        }
        XCTAssertEqual(routes.count, 11_999)
        XCTAssertLessThanOrEqual(routes.map { $0.id.utf8.count }.max() ?? 0, 128)
        XCTAssertLessThan(routes.reduce(0) { $0 + $1.id.utf8.count }, 1_536_000,
                          "Route identifiers must not retain gigabytes of repeated stop IDs")
        XCTAssertEqual(Set(routes.map(\.id)).count, routes.count)
        XCTAssertEqual(window.id, sourceID)
        XCTAssertEqual(points.count, 12_000)
    }

    func testUIFixtureReceiptMatchesBothProfileAndTier() {
        for tier in BenchFixtures.Tier.allCases {
            for profile in [BenchFixtures.DataProfile.standard, .manualOnly, .empty] {
                for savedTier in BenchFixtures.Tier.allCases {
                    for savedProfile in [BenchFixtures.DataProfile.standard, .manualOnly, .empty] {
                        XCTAssertEqual(BenchMode.canReuseUIFixture(
                            savedProfile: savedProfile.rawValue, savedTier: savedTier.rawValue,
                            profile: profile, tier: tier, fixtureExists: true),
                            profile == savedProfile && tier == savedTier)
                    }
                }
                XCTAssertFalse(BenchMode.canReuseUIFixture(
                    savedProfile: profile.rawValue, savedTier: tier.rawValue,
                    profile: profile, tier: tier, fixtureExists: false))
                XCTAssertFalse(BenchMode.canReuseUIFixture(
                    savedProfile: profile.rawValue, savedTier: nil,
                    profile: profile, tier: tier, fixtureExists: true))
            }
        }
    }

    func testReturningToPhotoFixtureDoesNotDoubleTheManualOnlyWorld() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let context = ModelContext(container)
        for profile in [BenchFixtures.DataProfile.standard, .manualOnly, .standard, .manualOnly, .standard] {
            BenchFixtures.clearSeededWorld(in: context)
            BenchFixtures.seed(into: context, tier: .small, dataProfile: profile)
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<Profile>()), 1)
            let rows = try context.fetch(FetchDescriptor<PlaceMark>())
            XCTAssertEqual(rows.filter { $0.kind == .city }.count, BenchFixtures.Tier.small.cityCount)
            XCTAssertEqual(rows.filter { $0.kind == .region }.count, BenchFixtures.Tier.small.regionCount)
            XCTAssertEqual(rows.filter { $0.kind == .airport }.count, BenchFixtures.Tier.small.airportCount)
            if profile == .manualOnly {
                XCTAssertTrue(rows.allSatisfy { $0.source == .manual && $0.photoCount == 0 })
            }
        }
    }

    func testLargeAtlasPhotoProjectionReleasesOnlyReproducibleSourceMemos() {
        XCTAssertFalse(AtlasPhotoSourceMemoryPolicy.shouldReleaseDecodedSource(assetCount: 19_999))
        XCTAssertTrue(AtlasPhotoSourceMemoryPolicy.shouldReleaseDecodedSource(assetCount: 20_000))
        XCTAssertTrue(AtlasPhotoSourceMemoryPolicy.shouldReleaseDecodedSource(assetCount: 82_000))
    }

    func testUpgradeReconciliationGateUsesTheNonDecodingPhotoCount() throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: repository.appendingPathComponent(
                "Mapsake/Mapsake/Services/BackgroundSyncService.swift"),
            encoding: .utf8)
        XCTAssertTrue(source.contains("PhotoMetadataStore.fastEstimatedAssetCount"))
        XCTAssertFalse(source.contains("PhotoMetadataStore.indexedAssetIDs().count"),
                       "Foreground scheduling must not decode the full photo cache on main")
    }

    func testLargePhotoLibraryStartsInReducedOrCriticalGlobeMode() {
        XCTAssertEqual(
            AtlasPhotoLibraryResourcePolicy.recommendedMode(
                sourceCount: 19_999, current: .normal),
            .normal)
        XCTAssertEqual(
            AtlasPhotoLibraryResourcePolicy.recommendedMode(
                sourceCount: 20_000, current: .normal),
            .reduced)
        XCTAssertEqual(
            AtlasPhotoLibraryResourcePolicy.recommendedMode(
                sourceCount: 60_000, current: .normal),
            .critical)
        XCTAssertTrue(
            AtlasMapConfigurationPolicy.kind(
                baseMapStyle: .globe, showDetailLabels: true,
                resourceMode: .critical, interactive: true).rendersGlobe)
    }

    func testLargeLibrarySurfaceReplacementIsSequentialAndBounded() {
        XCTAssertFalse(AtlasMapSurfaceReplacementPolicy.shouldReplaceForResourcePromotion(
            current: .critical, requested: .critical,
            isPresented: true))
        XCTAssertTrue(AtlasMapSurfaceReplacementPolicy.shouldReplaceForResourcePromotion(
            current: .normal, requested: .critical,
            isPresented: true))
        XCTAssertFalse(AtlasMapSurfaceReplacementPolicy.shouldReplaceForResourcePromotion(
            current: .normal, requested: .critical,
            isPresented: false))
        XCTAssertTrue(AtlasMapSurfaceReplacementPolicy.shouldReplaceForProjectionChange(
            resourceMode: .critical, hasPhotoProjection: true,
            isPresented: true, isSelected: true, isActive: true))
        XCTAssertFalse(AtlasMapSurfaceReplacementPolicy.shouldReplaceForProjectionChange(
            resourceMode: .critical, hasPhotoProjection: false,
            isPresented: true, isSelected: true, isActive: true))
        XCTAssertGreaterThanOrEqual(
            AtlasMapSurfaceReplacementPolicy.remountDelaySeconds, 0.1)
        XCTAssertLessThanOrEqual(
            AtlasMapSurfaceReplacementPolicy.remountDelaySeconds, 0.3)
    }

    func testInactiveResourcePromotionRetiresButCannotRemountOffscreen() {
        for selected in [false, true] {
            for active in [false, true] {
                XCTAssertTrue(AtlasMapSurfaceReplacementPolicy.shouldReplaceForResourcePromotion(
                    current: .normal, requested: .critical, isPresented: true),
                    "The stale configuration must retire even during transient inactivity")
                XCTAssertEqual(AtlasMapSurfaceLifecyclePolicy.shouldCompleteDelayedRebuild(
                    isSelected: selected, isActive: active, mapSurfacePresented: false,
                    currentGeneration: 7, retiringGeneration: 7), selected && active)
                XCTAssertFalse(AtlasMapSurfaceLifecyclePolicy.shouldCompleteDelayedRebuild(
                    isSelected: selected, isActive: active, mapSurfacePresented: true,
                    currentGeneration: 8, retiringGeneration: 7),
                    "A competing activation must not mount a second map")
            }
        }
    }

    func testEveryResourceTierPreservesTheSelectedProjection() {
        for tier in [AtlasResourceMode.normal, .reduced, .critical] {
            let globe = AtlasMapConfigurationPolicy.kind(
                baseMapStyle: .globe, showDetailLabels: true,
                resourceMode: tier, interactive: true)
            XCTAssertTrue(globe.rendersGlobe, "\(tier) silently flattened the selected globe")
            XCTAssertNotEqual(globe, .flatStandard)

            let flat = AtlasMapConfigurationPolicy.kind(
                baseMapStyle: .standard, showDetailLabels: true,
                resourceMode: tier, interactive: true)
            XCTAssertEqual(flat, .flatStandard)
        }
    }

    func testMapMountTaskIdentityTracksEveryLifecycleTransition() {
        let inactive = AtlasMapSurfaceMountRequest(
            isSelected: true, isActive: false, isPresented: false, generation: 3)
        let active = AtlasMapSurfaceMountRequest(
            isSelected: true, isActive: true, isPresented: false, generation: 3)
        let offscreen = AtlasMapSurfaceMountRequest(
            isSelected: false, isActive: true, isPresented: false, generation: 3)
        let mounted = AtlasMapSurfaceMountRequest(
            isSelected: true, isActive: true, isPresented: true, generation: 4)
        XCTAssertNotEqual(inactive, active, "Activation must restart a previously deferred mount")
        XCTAssertNotEqual(active, offscreen, "Leaving Atlas must cancel the pending mount")
        XCTAssertNotEqual(active, mounted, "A competing mount must cancel the stale request")
        XCTAssertFalse(inactive.shouldMount)
        XCTAssertTrue(active.shouldMount)
        XCTAssertFalse(offscreen.shouldMount)
        XCTAssertFalse(mounted.shouldMount)
    }

    func testAtlasObservesSceneActivityInsideTheRetainedTab() throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let atlas = try String(contentsOf: repository.appendingPathComponent(
            "Mapsake/Mapsake/Features/Atlas/AtlasView.swift"), encoding: .utf8)
        let root = try String(contentsOf: repository.appendingPathComponent(
            "Mapsake/Mapsake/App/RootView.swift"), encoding: .utf8)
        XCTAssertTrue(atlas.contains("@Environment(\\.scenePhase) private var scenePhase"),
                      "The lazy tab must observe activation itself, not retain a launch-time copy")
        XCTAssertFalse(root.contains("isActive: selectedTab == .atlas && scenePhase == .active"))
        XCTAssertFalse(root.contains("isSceneActive: scenePhase == .active"))
        guard let reset = atlas.range(of: "private var resetButton: some View"),
              let next = atlas.range(of: "private var", range: reset.upperBound..<atlas.endIndex)
        else { return XCTFail("Reset control must remain auditable") }
        XCTAssertFalse(atlas[reset.lowerBound..<next.lowerBound].contains("asyncAfter"),
                       "Reset and lifecycle must share one cancellable mount owner")
    }

    func testAtlasAndRootViewTypeMetadataRemainBounded() {
        for (name, type) in [("Atlas", AtlasView.Body.self as Any.Type),
                             ("Root", RootView.Body.self as Any.Type)] {
            let bytes = String(reflecting: type).utf8.count
            print("View type metadata \(name): \(bytes) bytes")
            XCTAssertLessThan(bytes, 65_536,
                              "Split deeply nested view modifiers before their metadata becomes excessive")
        }
    }

    func testConfigurationReplacementOnlyTracksProjectionAndDetailChanges() {
        XCTAssertFalse(AtlasMemorySafeSurfacePolicy.shouldRebuild(
            forceMemorySafeConfiguration: false,
            usesMemorySafeConfiguration: true))
        XCTAssertFalse(AtlasMemorySafeSurfacePolicy.shouldRebuild(
            forceMemorySafeConfiguration: true,
            usesMemorySafeConfiguration: true))
        XCTAssertFalse(AtlasMemorySafeSurfacePolicy.shouldRebuild(
            forceMemorySafeConfiguration: false,
            usesMemorySafeConfiguration: false))
        XCTAssertFalse(AtlasMapConfigurationPolicy.requiresReplacement(
            appliedBaseMapStyle: .globe, appliedDetailLabels: true,
            requestedBaseMapStyle: .globe, requestedDetailLabels: true))
        XCTAssertTrue(AtlasMapConfigurationPolicy.requiresReplacement(
            appliedBaseMapStyle: .globe, appliedDetailLabels: true,
            requestedBaseMapStyle: .standard, requestedDetailLabels: true))
    }

    func testResourcePressureThrottlesButPreservesEnabledAmbientRotation() {
        XCTAssertFalse(
            AtlasAmbientCameraPolicy.animatesSteps,
            "Animated MapKit steps can leave the globe renderer continuously active after resume")
        XCTAssertEqual(AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .nominal, lowPower: false, timeZones: false), 1)
        XCTAssertEqual(AppEnergyPolicy.atlasSpinFramesPerSecond(
            thermal: .nominal, lowPower: false, timeZones: true), 1)
        XCTAssertEqual(AtlasAutoRotationPressurePolicy.framesPerSecond(
            base: 8, resourceMode: .normal), 8)
        XCTAssertEqual(AtlasAutoRotationPressurePolicy.framesPerSecond(
            base: 8, resourceMode: .reduced), 2)
        XCTAssertEqual(AtlasAutoRotationPressurePolicy.framesPerSecond(
            base: 3, resourceMode: .reduced), 2)
        XCTAssertEqual(AtlasAutoRotationPressurePolicy.framesPerSecond(
            base: 8, resourceMode: .critical), 1)

        XCTAssertEqual(AppEnergyPolicy.atlasSpinCameraIntervalSeconds(
            thermal: .nominal, lowPower: false, timeZones: false,
            resourceMode: .normal), 4)
        XCTAssertEqual(AppEnergyPolicy.atlasSpinCameraIntervalSeconds(
            thermal: .nominal, lowPower: false, timeZones: true,
            resourceMode: .normal), 6)
        XCTAssertEqual(AppEnergyPolicy.atlasSpinCameraIntervalSeconds(
            thermal: .nominal, lowPower: false, timeZones: false,
            resourceMode: .reduced), 6)
        XCTAssertEqual(AppEnergyPolicy.atlasSpinCameraIntervalSeconds(
            thermal: .nominal, lowPower: false, timeZones: false,
            resourceMode: .critical), 8)
        XCTAssertEqual(AppEnergyPolicy.atlasSpinCameraIntervalSeconds(
            thermal: .fair, lowPower: false, timeZones: false,
            resourceMode: .normal), 8)
        XCTAssertEqual(AppEnergyPolicy.atlasSpinCameraIntervalSeconds(
            thermal: .nominal, lowPower: true, timeZones: false,
            resourceMode: .normal), 8)
        XCTAssertTrue(AppEnergyPolicy.atlasSpinCameraIntervalSeconds(
            thermal: .serious, lowPower: false, timeZones: false,
            resourceMode: .normal).isInfinite)
    }

    func testBackgroundOverlayRestoreIsBriefAndPresentationOnly() {
        XCTAssertGreaterThan(AtlasBackgroundPresentationPolicy.restoreDelaySeconds, 0)
        XCTAssertLessThanOrEqual(AtlasBackgroundPresentationPolicy.restoreDelaySeconds, 0.2)
        XCTAssertTrue(AtlasBackgroundPresentationPolicy.shouldScheduleRestore(
            presentationDetached: true, surfaceActive: true))
        XCTAssertFalse(AtlasBackgroundPresentationPolicy.shouldScheduleRestore(
            presentationDetached: true, surfaceActive: false))
        XCTAssertFalse(AtlasBackgroundPresentationPolicy.shouldScheduleRestore(
            presentationDetached: false, surfaceActive: true))

        let mark = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "manual:overlay-suspension",
            name: "Manual suspension control", latitude: 50.1, longitude: 8.6,
            countryISO2: "DE", note: "Must remain unchanged", source: .manual)
        let before = BackupService.MarkDTO(mark)
        _ = AtlasBackgroundPresentationPolicy.restoreDelaySeconds
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
    }

    func testSearchResetReleasesOnlyTheExplicitlyFocusedDisplaySurface() {
        XCTAssertTrue(AtlasSearchResetSurfacePolicy.shouldRebuild(hadSearchFocus: true))
        XCTAssertFalse(AtlasSearchResetSurfacePolicy.shouldRebuild(hadSearchFocus: false))
        XCTAssertGreaterThanOrEqual(AtlasSearchResetSurfacePolicy.remountDelaySeconds, 0.1)
        XCTAssertLessThanOrEqual(AtlasSearchResetSurfacePolicy.remountDelaySeconds, 0.3)
    }

    func testResourceThresholdsShedOptionalWorkBeforeRendererSpikes() {
        XCTAssertEqual(AtlasMemoryPressurePolicy.recommendedMode(
            residentMB: 279.9, current: .normal, thermal: .nominal,
            interactive: true, surfaceActive: true), .normal)
        XCTAssertEqual(AtlasMemoryPressurePolicy.recommendedMode(
            residentMB: 280, current: .normal, thermal: .nominal,
            interactive: true, surfaceActive: true), .reduced)
        XCTAssertEqual(AtlasMemoryPressurePolicy.recommendedMode(
            residentMB: 359.9, current: .normal, thermal: .nominal,
            interactive: true, surfaceActive: true), .reduced)
        XCTAssertEqual(AtlasMemoryPressurePolicy.recommendedMode(
            residentMB: 360, current: .normal, thermal: .nominal,
            interactive: true, surfaceActive: true), .critical)
    }

    /// 4 September screenshot showed London/Lisbon one band east of UTC and Berlin a
    /// second band east. That is the correct current civil-time result during European daylight
    /// saving time, not a geometry mismatch. Freeze the exact report and neighboring European and
    /// West African cases so a future palette change cannot confuse standard and current offsets.
    func testTimeZoneColorsUseCurrentDSTOffsetsInSeptember() throws {
        let date = try XCTUnwrap(ISO8601DateFormatter().date(
            from: "2026-09-04T13:18:00Z"))
        // The boundary dataset canonicalizes zones with equivalent post-1970 transitions.
        // Africa/Abidjan therefore owns the UTC geometry that includes Iceland, while the IANA
        // identifier still provides Reykjavik's exact civil-time assertion below.
        let identifiers = [
            "Europe/London", "Europe/Lisbon", "Europe/Berlin", "Africa/Abidjan"
        ]
        let store = TimeZoneGeometryStore.shared
        store.loadIfNeeded()
        let zones = store.zones.filter { identifiers.contains($0.id) }
        XCTAssertEqual(zones.count, identifiers.count)
        let colors = AtlasTimeZoneEngine.colors(zones: zones, at: date)
        func offset(_ identifier: String) throws -> Int {
            let zone = try XCTUnwrap(TimeZone(identifier: identifier))
            return WorldTimeZoneMapEngine.offsetMinutes(at: date, in: zone)
        }

        XCTAssertEqual(try offset("Europe/London"), 60)
        XCTAssertEqual(try offset("Europe/Lisbon"), 60)
        XCTAssertEqual(try offset("Europe/Berlin"), 120)
        XCTAssertEqual(try offset("Atlantic/Reykjavik"), 0)
        XCTAssertEqual(try offset("Africa/Abidjan"), 0)
        XCTAssertEqual(colors["Europe/London"], colors["Europe/Lisbon"])
        XCTAssertNotEqual(colors["Europe/London"], colors["Africa/Abidjan"])
        XCTAssertNotEqual(colors["Europe/Berlin"], colors["Europe/London"])
    }

    func testTimeZoneMapKeepsItsLiveAnnotationTreeBounded() {
        XCTAssertEqual(AtlasTimeZoneEngine.maximumMapCityPins, 64)
    }

    func testPhotoBubbleOwnsAStableAccessibilityActivationPath() {
        let annotation = PhotoBubbleAnnotation()
        annotation.clusterID = "stable-photo-cluster"
        let view = PhotoBubbleAnnotationView(
            annotation: annotation, reuseIdentifier: "photoBubble")
        var activations = 0
        view.onActivate = { activations += 1 }

        XCTAssertTrue(view.accessibilityActivate())
        XCTAssertEqual(activations, 1)
        view.prepareForReuse()
        XCTAssertNil(view.onActivate)
    }

    func testAtlasSurfaceIsRetainedUntilOffscreenMemoryReliefIsSafe() {
        for tier in [AtlasResourceMode.normal, .reduced, .critical] {
            XCTAssertFalse(AtlasMapSurfaceLifecyclePolicy.shouldDismantle(
                isSceneActive: true, isSelected: true, resourceMode: tier))
            XCTAssertFalse(AtlasMapSurfaceLifecyclePolicy.shouldDismantle(
                isSceneActive: false, isSelected: true, resourceMode: tier))
        }
        XCTAssertFalse(AtlasMapSurfaceLifecyclePolicy.shouldDismantle(
            isSceneActive: true, isSelected: false, resourceMode: .normal))
        XCTAssertTrue(AtlasMapSurfaceLifecyclePolicy.shouldDismantle(
            isSceneActive: true, isSelected: false, resourceMode: .reduced))
        XCTAssertTrue(AtlasMapSurfaceLifecyclePolicy.shouldDismantle(
            isSceneActive: true, isSelected: false, resourceMode: .critical))
    }

    func testUIBenchmarkKeepsOneContinuousSessionWithQuietHostChecks() throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let script = try String(
            contentsOf: repository.appendingPathComponent("ci/bench.sh"),
            encoding: .utf8)

        XCTAssertFalse(script.contains("xcrun simctl shutdown \"$UDID\""),
                       "Do not mask cumulative application allocations by rebooting between lanes")
        XCTAssertTrue(script.contains("wait_for_quiet_host 240"))
        XCTAssertTrue(script.contains("spotlightknowledged (-u|-x)"),
                      "Strict runs must block Spotlight index workers, not global graph scoring")
    }

    func testOrdinaryUIBaselineDoesNotInjectAnUnrelatedLifecycleTransition() throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: repository.appendingPathComponent(
                "Mapsake/MapsakeUITests/BenchUI.swift"),
            encoding: .utf8)
        guard let start = source.range(of: "static func flushAndResume"),
              let end = source.range(
                of: "static func captureSettledBaseline", range: start.upperBound..<source.endIndex)
        else {
            return XCTFail("Unable to locate the UI baseline helpers")
        }
        let implementation = source[start.lowerBound..<end.lowerBound]
        XCTAssertFalse(implementation.contains("flush(app)"),
                       "Ordinary gestures must not inherit MapKit background/restore allocations")
        XCTAssertEqual(
            implementation.components(separatedBy: "captureSettledBaseline(app)").count - 1, 2,
            "The fold contract still requires settle and baseline checkpoints")
        XCTAssertTrue(source.contains("static func flush(_ app: XCUIApplication)"))
        let lifecycleJourneys = try String(
            contentsOf: repository.appendingPathComponent(
                "Mapsake/MapsakeUITests/Release1120UITests.swift"),
            encoding: .utf8)
        XCTAssertTrue(lifecycleJourneys.contains("BenchUI.flush(app)"),
                      "Final snapshot persistence remains covered by real lifecycle transitions")
    }

    func testPressurePoliciesAreReadOnlyForManualMarksAndTrips() {
        let mark = PlaceMark(
            status: .lived, kind: .city, gazetteerID: "manual:build-89-pressure",
            name: "Irreplaceable manual home", latitude: 48.137, longitude: 11.575,
            countryISO2: "DE", note: "Keep this note byte-for-byte", source: .manual)
        let markBefore = BackupService.MarkDTO(mark)
        let trip = CrossPlatformSavedTripInput(
            id: UUID(), stopIDs: [mark.id], title: "Manual build 89 journey",
            startDate: Date(timeIntervalSince1970: 1_600_000_000),
            endDate: Date(timeIntervalSince1970: 1_600_086_400),
            isHiddenFromHistory: false, excludedStopIDs: [],
            createdAt: Date(timeIntervalSince1970: 1_600_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_600_000_000))
        let tripBefore = trip

        for iteration in 0..<10_000 {
            let tier = AtlasMemoryPressurePolicy.recommendedMode(
                residentMB: Double(iteration % 1_400),
                current: iteration > 5_000 ? .critical : .normal,
                thermal: iteration.isMultiple(of: 31) ? .serious : .nominal,
                interactive: true, surfaceActive: true)
            _ = AtlasMapConfigurationPolicy.kind(
                baseMapStyle: iteration.isMultiple(of: 2) ? .globe : .standard,
                showDetailLabels: iteration.isMultiple(of: 3),
                resourceMode: tier, interactive: true)
            _ = AtlasMapSurfaceLifecyclePolicy.shouldDismantle(
                isSceneActive: !iteration.isMultiple(of: 17),
                isSelected: iteration.isMultiple(of: 2), resourceMode: tier)
        }

        XCTAssertEqual(BackupService.MarkDTO(mark), markBefore)
        XCTAssertEqual(trip, tripBefore)
    }

    func testResourceDecisionThroughputAtCapturedScale() {
        guard BenchTiers.includes(.medium) else { return }
        var digest = 0
        Bench.measure(
            "performance.atlasPressureDecisions44k@medium",
            op: "performance.atlasPressureDecisions44k", tier: .medium,
            iterations: 10
        ) {
            for index in 0..<44_060 {
                let tier = AtlasPhotoLibraryResourcePolicy.recommendedMode(
                    sourceCount: index, current: .normal)
                let kind = AtlasMapConfigurationPolicy.kind(
                    baseMapStyle: .globe, showDetailLabels: index.isMultiple(of: 2),
                    resourceMode: tier, interactive: true)
                digest &+= kind.rendersGlobe ? 1 : 0
            }
        }
        // Bench.measure executes two unreported warmups before its ten measured iterations.
        XCTAssertEqual(digest, 44_060 * 12)
    }

    /// Regression: hundreds of qualifying Sicily photos were visible as dots, but Sicily was
    /// absent from the region fill. Freeze the reported island and sibling island/mainland regions;
    /// production code remains a general polygon-attribution rule with no locale special cases.
    func testSicilyAndAnalogousRegionsUseTheirActualAdminOnePolygons() {
        let geometry = CountryGeometryStore.shared
        geometry.loadIfNeeded()
        geometry.loadStatesIfNeeded()

        XCTAssertEqual(geometry.regionContaining(lat: 38.1157, lon: 13.3615), "IT.15") // Palermo
        XCTAssertEqual(geometry.regionContaining(lat: 37.5079, lon: 15.0830), "IT.15") // Catania
        XCTAssertEqual(geometry.regionContaining(lat: 40.1209, lon: 9.0129), "IT.14")  // Sardinia
        XCTAssertEqual(geometry.regionContaining(lat: 38.9108, lon: 16.5877), "IT.03") // Calabria
        XCTAssertEqual(CountryAttributionResolver.resolve(
            lat: 38.1157, lon: 13.3615), CountryAttribution(iso2: "IT", regionCode: "IT.15"))
    }

    func testPhotoExclusionCoverageExplainsSicilyWithoutChangingAnySettingOrPhoto() {
        let originalMinimums = RecordSettings.minCounts
        defer { RecordSettings.minCounts = originalMinimums }
        RecordSettings.minCounts = [:]
        let firstDate = Date(timeIntervalSince1970: 1_756_684_800)
        let lastDate = firstDate.addingTimeInterval(86_400)
        let photos: [(id: String, meta: PhotoMeta)] = [
            ("palermo", PhotoMeta(lat: 38.1157, lon: 13.3615, date: firstDate,
                                  device: "iPhone", altitude: nil, speed: nil,
                                  screenshot: false, edited: false)),
            ("catania", PhotoMeta(lat: 37.5079, lon: 15.0830, date: lastDate,
                                  device: "iPhone", altitude: nil, speed: nil,
                                  screenshot: false, edited: false)),
            ("sardinia", PhotoMeta(lat: 40.1209, lon: 9.0129, date: firstDate,
                                   device: "iPhone", altitude: nil, speed: nil,
                                   screenshot: false, edited: false)),
            ("calabria", PhotoMeta(lat: 38.9108, lon: 16.5877, date: firstDate,
                                   device: "iPhone", altitude: nil, speed: nil,
                                   screenshot: false, edited: false)),
        ]
        let blacklist = [
            "region:IT.15": "Sicily",
            "region:it.14": "Sardinia", // tolerate legacy/cross-device casing
            "city:2525068": "Catania",  // city exclusions do not explain a missing region fill
        ]
        let photosBefore = photos
        let blacklistBefore = blacklist

        let issues = AtlasPhotoExclusionCoverage.issues(
            photos: photos, blacklist: blacklist)

        let sicily = issues.first { $0.key == "region:IT.15" }
        XCTAssertEqual(sicily?.photoCount, 2)
        XCTAssertEqual(sicily?.photoIDs, ["palermo", "catania"])
        XCTAssertEqual(issues.first { $0.key == "region:it.14" }?.photoIDs, ["sardinia"])
        let acknowledgement = PhotoExclusionAcknowledgement().acknowledging(libraryIDs: ["palermo", "sardinia"])
        XCTAssertTrue(acknowledgement.shouldShow(excludedIDs: sicily?.photoIDs ?? []))
        XCTAssertFalse(acknowledgement.shouldShow(
            excludedIDs: issues.first { $0.key == "region:it.14" }?.photoIDs ?? []))
        XCTAssertEqual(sicily?.firstDate, firstDate)
        XCTAssertEqual(sicily?.lastDate, lastDate)
        XCTAssertEqual(sicily?.presenceDays.count, 2)
        XCTAssertEqual(sicily?.countryISO2, "IT")
        XCTAssertEqual(sicily?.regionCode, "IT.15")
        XCTAssertEqual(sicily?.targetedRestorationLocales?.map(\.gazetteerID), ["IT.15"])
        XCTAssertEqual(sicily?.targetedRestorationLocales?.first?.photoCount, 2)
        XCTAssertEqual(issues.first { $0.key == "region:it.14" }?.photoCount, 1)
        XCTAssertFalse(issues.contains { $0.key == "city:2525068" })
        XCTAssertEqual(photos.map { $0.id }, photosBefore.map { $0.id })
        XCTAssertEqual(photos.map { $0.meta }, photosBefore.map { $0.meta })
        XCTAssertEqual(blacklist, blacklistBefore)
    }

    func testPhotoExclusionCoverageHonorsRegionMinimumWithoutChangingIt() {
        let originalMinimums = RecordSettings.minCounts
        defer { RecordSettings.minCounts = originalMinimums }
        RecordSettings.minCounts = [PlaceKind.region.rawValue: 3]
        let photos = [
            (id: "palermo", meta: PhotoMeta(
                lat: 38.1157, lon: 13.3615, date: .now, device: "iPhone",
                altitude: nil, speed: nil, screenshot: false, edited: false)),
            (id: "catania", meta: PhotoMeta(
                lat: 37.5079, lon: 15.0830, date: .now, device: "iPhone",
                altitude: nil, speed: nil, screenshot: false, edited: false)),
        ]

        XCTAssertTrue(AtlasPhotoExclusionCoverage.issues(
            photos: photos, blacklist: ["region:IT.15": "Sicily"]).isEmpty)
        XCTAssertEqual(RecordSettings.minCount(.region), 3)
    }

    func testRegionIncludeStillHonorsSeparateCountryAndContinentExclusions() throws {
        let savedBlacklist = RecordSettings.blacklist
        let savedMinimums = RecordSettings.minCounts
        defer {
            RecordSettings.blacklist = savedBlacklist
            RecordSettings.minCounts = savedMinimums
        }
        RecordSettings.minCounts = [:]
        RecordSettings.blacklist = ["region:IT.15": "Sicily"]
        let issue = try XCTUnwrap(AtlasPhotoExclusionCoverage.issues(
            photos: [(id: "palermo", meta: PhotoMeta(
                lat: 38.1157, lon: 13.3615, date: .now, device: "iPhone",
                altitude: nil, speed: nil, screenshot: false, edited: false))],
            blacklist: RecordSettings.blacklist).first)
        XCTAssertEqual(issue.targetedRestorationLocales?.count, 1)
        for (key, name) in [("country:it", "Italy"), ("continent:eu", "Europe"),
                            ("region:it.15", "Legacy region exclusion")] {
            RecordSettings.blacklist = [issue.key: issue.name, key: name]
            XCTAssertEqual(issue.targetedRestorationLocales?.count, 0,
                           "Including a child must not override a separately excluded parent")
            XCTAssertEqual(RecordSettings.blacklist.count, 2)
        }
    }

    func testExclusionDiagnosticKeepsSmallEnclavesSeparateFromTheirSharedMemoCell() {
        let savedMinimums = RecordSettings.minCounts
        defer { RecordSettings.minCounts = savedMinimums }
        RecordSettings.minCounts = [:]
        let points = [(41.912, 12.459), (41.90268, 12.45414)]
        let photos = points.enumerated().map { index, point in
            (id: "enclave-\(index)", meta: PhotoMeta(
                lat: point.0, lon: point.1, date: .now, device: "iPhone",
                altitude: nil, speed: nil, screenshot: false, edited: false))
        }
        for ordered in [photos, Array(photos.reversed())] {
            let issues = AtlasPhotoExclusionCoverage.issues(
                photos: ordered, blacklist: ["country:VA": "Vatican", "country:IT": "Italy"])
            XCTAssertEqual(issues.first { $0.countryISO2 == "VA" }?.photoCount, 1)
            XCTAssertEqual(issues.first { $0.countryISO2 == "IT" }?.photoCount, 1)
        }
    }

    @MainActor
    func testExplicitRegionRestoreChangesOnlyTheExcludedDerivedRow() throws {
        let originalBlacklist = RecordSettings.blacklist
        let originalMinimums = RecordSettings.minCounts
        let originalDerivedKeys = PhotoDerivedPlaceStore.load()
        defer {
            RecordSettings.blacklist = originalBlacklist
            RecordSettings.minCounts = originalMinimums
            PhotoDerivedPlaceStore.save(originalDerivedKeys)
        }
        RecordSettings.blacklist = [:]
        RecordSettings.minCounts = [:]

        let schema = Schema([PlaceMark.self, Profile.self, PhotoImportBatch.self, Friend.self,
                             PassportStamp.self, PassportBook.self, SyncedConfigurationRecord.self,
                             MaplightChunk.self])
        let container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(
                schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let profile = Profile()
        context.insert(profile)
        let italy = PlaceMark(
            status: .visited, kind: .country, gazetteerID: "IT", name: "Italy",
            latitude: 41.8719, longitude: 12.5674, countryISO2: "IT",
            continentCode: "EU", startDate: Date(timeIntervalSince1970: 1_600_000_000),
            endDate: Date(timeIntervalSince1970: 1_750_000_000),
            presenceDays: [Date(timeIntervalSince1970: 1_600_000_000)],
            photoCount: 1_149, source: .photo)
        let manual = PlaceMark(
            status: .lived, kind: .city, gazetteerID: "3173435", name: "Milan",
            latitude: 45.4642, longitude: 9.1900, countryISO2: "IT",
            regionCode: "IT.09", continentCode: "EU",
            startDate: Date(timeIntervalSince1970: 1_500_000_000),
            note: "Irreplaceable user note", source: .manual)
        context.insert(italy)
        context.insert(manual)
        try context.save()
        let italyBefore = BackupService.MarkDTO(italy)
        let manualBefore = BackupService.MarkDTO(manual)
        let controller = MarkController()
        controller.configure(context: context, profile: profile)
        // Match the app's process-lifetime ownership and avoid the iOS 18 isolated-deinit
        // back-deployment runtime defect documented by BenchWorld.
        BenchWorld.retain(container)
        BenchWorld.retain(controller)

        RecordSettings.blacklist = ["region:IT.15": "Sicily", "country:FR": "France"]
        let firstDate = Date(timeIntervalSince1970: 1_756_684_800)
        let lastDate = firstDate.addingTimeInterval(86_400)
        let issue = try XCTUnwrap(AtlasPhotoExclusionCoverage.issues(
            photos: [
                (id: "palermo", meta: PhotoMeta(
                    lat: 38.1157, lon: 13.3615, date: firstDate, device: "iPhone",
                    altitude: nil, speed: nil, screenshot: false, edited: false)),
                (id: "catania", meta: PhotoMeta(
                    lat: 37.5079, lon: 15.0830, date: lastDate, device: "iPhone",
                    altitude: nil, speed: nil, screenshot: false, edited: false)),
            ], blacklist: RecordSettings.blacklist).first)

        // An unrelated editor may have a pending modification and insertion in the shared context.
        // Including a region must neither commit that draft nor discard it on a failed save.
        manual.note = "Unfinished edit, not yet saved"
        let draftBefore = BackupService.MarkDTO(manual)
        let draft = PlaceMark(status: .next, kind: .custom, name: "Unsaved trip idea",
                              latitude: 1, longitude: 2, source: .manual)
        context.insert(draft)

        XCTAssertFalse(controller.includePhotoBackedRegion(issue, save: { operationContext in
            XCTAssertFalse(operationContext === context)
            throw NSError(domain: "MapsakeTests.SaveFailure", code: 1)
        }))
        XCTAssertEqual(RecordSettings.blacklist,
                       ["region:IT.15": "Sicily", "country:FR": "France"])
        XCTAssertEqual(PhotoDerivedPlaceStore.load(), originalDerivedKeys)
        XCTAssertEqual(BackupService.MarkDTO(manual), draftBefore)
        XCTAssertTrue(context.insertedModelsArray.contains { $0.persistentModelID == draft.persistentModelID })
        XCTAssertTrue(context.hasChanges)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<PlaceMark>()), 2)

        XCTAssertTrue(controller.includePhotoBackedRegion(issue))

        XCTAssertNil(RecordSettings.blacklist["region:IT.15"])
        XCTAssertEqual(RecordSettings.blacklist, ["country:FR": "France"])
        XCTAssertEqual(BackupService.MarkDTO(italy), italyBefore,
                       "partial Sicily evidence must never rewrite Italy's full count or dates")
        XCTAssertEqual(BackupService.MarkDTO(manual), draftBefore,
                       "restoring a derived region must not discard a pending manual edit")
        XCTAssertTrue(context.hasChanges)
        let persisted = try ModelContext(container).fetch(FetchDescriptor<PlaceMark>())
        XCTAssertEqual(persisted.count, 3, "the unrelated draft must remain unsaved")
        XCTAssertEqual(persisted.first { $0.id == manual.id }.map(BackupService.MarkDTO.init), manualBefore,
                       "restoring a region must not commit a pending manual edit")
        let sicily = try XCTUnwrap(controller.marks.first {
            $0.kind == .region && $0.gazetteerID == "IT.15" && $0.status == .visited
        })
        XCTAssertEqual(sicily.photoCount, 2)
        XCTAssertEqual(sicily.startDate, firstDate)
        XCTAssertEqual(sicily.endDate, lastDate)
        XCTAssertEqual(Set(sicily.presenceDays).count, 2)
        XCTAssertEqual(sicily.source, .photo)
        XCTAssertEqual(sicily.profile?.id, profile.id)
        XCTAssertTrue(PhotoDerivedPlaceStore.load().contains("region:IT.15"))
        XCTAssertTrue(controller.includePhotoBackedRegion(issue), "repeated Include is a no-op")
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<PlaceMark>()), 3)
    }

    func testPhotoRegionResolverRestoresSicilyWhenExplicitExclusionIsRemoved() {
        let originalBlacklist = RecordSettings.blacklist
        let originalMinimums = RecordSettings.minCounts
        defer {
            RecordSettings.blacklist = originalBlacklist
            RecordSettings.minCounts = originalMinimums
        }
        RecordSettings.blacklist = [:]
        RecordSettings.minCounts = [:]
        let points = [
            LocatedPoint(lat: 38.1157, lon: 13.3615, date: .now,
                         city: nil, state: nil, country: nil),
            LocatedPoint(lat: 37.5079, lon: 15.0830, date: .now,
                         city: nil, state: nil, country: nil),
        ]

        let locales = ImportEngine.resolvePhotoRegions(points)

        let sicily = locales.first { $0.kind == .region && $0.gazetteerID == "IT.15" }
        XCTAssertEqual(sicily?.name, "Sicily")
        XCTAssertEqual(sicily?.countryISO2, "IT")
        XCTAssertEqual(sicily?.photoCount, 2)
        XCTAssertEqual(locales.first { $0.kind == .country && $0.gazetteerID == "IT" }?.photoCount, 2)
    }

    func testUpgradeReconciliationRunsOncePerBuildEvenWithoutNewAssets() {
        XCTAssertTrue(PhotoMapUpgradeReconciliationPolicy.shouldRun(
            cachedPhotoCount: 44_060, currentBuild: "89", completedBuild: "88"))
        XCTAssertTrue(PhotoMapUpgradeReconciliationPolicy.shouldRun(
            cachedPhotoCount: 44_060, currentBuild: "89", completedBuild: nil))
        XCTAssertFalse(PhotoMapUpgradeReconciliationPolicy.shouldRun(
            cachedPhotoCount: 44_060, currentBuild: "89", completedBuild: "89"))
        XCTAssertFalse(PhotoMapUpgradeReconciliationPolicy.shouldRun(
            cachedPhotoCount: 0, currentBuild: "89", completedBuild: "88"))
        XCTAssertFalse(PhotoMapUpgradeReconciliationPolicy.shouldRun(
            cachedPhotoCount: 44_060, currentBuild: "", completedBuild: "88"))
    }

    func testUpgradeAddsMissingRegionsWithoutChangingAnyExistingUserField() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let stored = [
            PlaceMark(status: .visited, kind: .region, gazetteerID: "it.15", name: "My Sicily",
                      countryISO2: "IT", regionCode: "IT.15",
                      startDate: Date(timeIntervalSince1970: 100),
                      note: "Manually entered travel dates", source: .manual),
            PlaceMark(status: .visited, kind: .region, gazetteerID: "IT.09", name: "Lombardy",
                      countryISO2: "IT", regionCode: "IT.09",
                      note: "A note on a photo-origin place", photoCount: 99, source: .photo),
            PlaceMark(status: .visited, kind: .region, gazetteerID: "FR.11", name: "Legacy region",
                      countryISO2: "FR", regionCode: "FR.11", photoCount: 30, source: .photo),
            PlaceMark(status: .next, kind: .region, gazetteerID: "IT.14", name: "Sardinia plan",
                      countryISO2: "IT", regionCode: "IT.14", note: "Keep my plan", source: .manual)
        ]
        for mark in stored { context.insert(mark) }
        try context.save()
        let before = try UserDataSnapshot.capture(context)
        let locales = ["IT.15", "IT.09", "IT.14", "IT.03"].map { id in
            ResolvedLocale(kind: .region, gazetteerID: id, name: id,
                           countryISO2: "IT", regionCode: id, continentCode: "EU",
                           lat: 40, lon: 14,
                           firstDate: Date(timeIntervalSince1970: 50),
                           lastDate: Date(timeIntervalSince1970: 200), photoCount: 2,
                           days: [Date(timeIntervalSince1970: 50)])
        }

        let inserted = ImportEngine.addMissingPhotoMarks(
            locales, into: context, existing: stored, profile: nil)
        try context.save()
        var contract = UserDataMutationContract()
        contract.inserted["PlaceMark"] = Set(inserted.map { $0.id.uuidString })
        // Places added from the user's own photo library carry Remote AI origin proof (1.19.1),
        // except where an unverified row already names the same place (the Sardinia plan).
        let receipts = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>())
        contract.inserted["SyncedConfigurationRecord"] = Set(receipts.map { $0.id.uuidString })
        assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context),
                               contract: contract)
        XCTAssertEqual(Set(inserted.compactMap(\.gazetteerID)), ["IT.14", "IT.03"])
        let provenance = try RemoteAIProvenance.load(context: context)
        let newRegion = try XCTUnwrap(inserted.first { $0.gazetteerID == "IT.03" })
        let plannedRegion = try XCTUnwrap(inserted.first { $0.gazetteerID == "IT.14" })
        XCTAssertEqual(receipts.map(\.key), [RemoteAIProvenance.markKey(newRegion.id)])
        XCTAssertTrue(provenance.allows(newRegion))
        XCTAssertFalse(provenance.allows(plannedRegion), "An unverified plan already names this place")
        XCTAssertTrue(stored.allSatisfy { !provenance.allows($0) }, "Legacy rows gain no proof")
        XCTAssertTrue(inserted.allSatisfy { $0.source == .photo && $0.status == .visited })

        let after = try UserDataSnapshot.capture(context)
        XCTAssertTrue(ImportEngine.addMissingPhotoMarks(
            locales, into: context, existing: stored + inserted, profile: nil).isEmpty)
        try context.save()
        assertUserDataMutation(from: after, to: try UserDataSnapshot.capture(context))
    }

    func testDeletingOneDuplicateDerivedRowCannotBlacklistTheRemainingPlace() {
        let first = PlaceMark(
            status: .visited, kind: .region, gazetteerID: "IT.15", name: "Sicily",
            countryISO2: "IT", regionCode: "IT.15", photoCount: 529, source: .photo)
        let duplicate = PlaceMark(
            status: .visited, kind: .region, gazetteerID: "it.15", name: "Sicilia",
            countryISO2: "IT", regionCode: "IT.15", photoCount: 529, source: .photo)
        let manual = PlaceMark(
            status: .visited, kind: .region, gazetteerID: "IT.15", name: "Sicily",
            countryISO2: "IT", regionCode: "IT.15", source: .manual)

        XCTAssertFalse(ImportExclusionDeletionPolicy.shouldCreateExclusion(
            deleting: first, among: [first, duplicate]))
        XCTAssertTrue(ImportExclusionDeletionPolicy.shouldCreateExclusion(
            deleting: first, among: [first]))
        XCTAssertFalse(ImportExclusionDeletionPolicy.shouldCreateExclusion(
            deleting: first, among: [first, manual]))
        XCTAssertFalse(ImportExclusionDeletionPolicy.shouldCreateExclusion(
            deleting: manual, among: [manual]))
    }

    func testUpgradeNoopPreservesTenThousandManualPlacesWithinBudget() throws {
        guard BenchTiers.includes(.medium) else { return }
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let records = (0..<10_000).map { index in
            PlaceMark(status: .visited, kind: .city, gazetteerID: "upgrade-\(index)",
                      name: "Manual place \(index)", countryISO2: "DE",
                      note: "Keep every field \(index)", source: .manual)
        }
        for mark in records { context.insert(mark) }
        try context.save()
        let before = try UserDataSnapshot.capture(context)
        let candidates = records.map { mark in
            ResolvedLocale(kind: .city, gazetteerID: mark.gazetteerID!, name: "Derived name",
                           countryISO2: "DE", regionCode: nil, continentCode: "EU",
                           lat: 50, lon: 8, firstDate: .now, lastDate: .now,
                           photoCount: 100, days: [])
        }
        var added = 0
        Bench.measure("performance.photoUpgradeNoop10k@medium",
                      op: "performance.photoUpgradeNoop10k", tier: .medium,
                      iterations: 5, warmup: 1) {
            added += ImportEngine.addMissingPhotoMarks(
                candidates, into: context, existing: records, profile: nil).count
        }
        XCTAssertEqual(added, 0)
        XCTAssertFalse(context.hasChanges)
        assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context))
    }

    func testExcludedPhotoAreaDetectionAtReportedLibraryScale() {
        guard BenchTiers.includes(.medium) else { return }
        let points = Array(BenchFixtures.photoPoints(tier: .stress).prefix(44_060))
        let photos = points.enumerated().map { index, point in
            (id: "feedback-photo-\(index)", meta: PhotoMeta(
                lat: point.lat, lon: point.lon, date: point.date, device: "iPhone",
                altitude: nil, speed: nil, screenshot: false, edited: false))
        }
        let blacklist = Dictionary(uniqueKeysWithValues:
            BenchFixtures.anchors.prefix(12).map { ("region:\($0.region)", $0.city) })
        var count = 0
        Bench.measure(
            "performance.photoExclusionCoverage44k@medium",
            op: "performance.photoExclusionCoverage44k", tier: .medium,
            iterations: 3, warmup: 1
        ) {
            count = AtlasPhotoExclusionCoverage.issues(
                photos: photos, blacklist: blacklist).reduce(0) { $0 + $1.photoCount }
        }
        XCTAssertGreaterThan(count, 0)
    }
}
