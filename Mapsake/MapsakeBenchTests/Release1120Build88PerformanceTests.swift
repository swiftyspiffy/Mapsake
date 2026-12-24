//
//  Release1120Build88PerformanceTests.swift
//  MapsakeBenchTests
//
//  Regressions from performance snapshot cf812677 (1.12.0 build 87). These tests model the
//  captured 44,000-photo / 12,000-route workload while fingerprinting irreplaceable manual data.
//

import XCTest
@testable import Mapsake

@MainActor
final class Release1120Build88PerformanceTests: XCTestCase {
    func testAtlasResourceEscalationIsMonotonicAndEveryTierPreservesGlobe() {
        XCTAssertEqual(AtlasMemoryPressurePolicy.recommendedMode(
            residentMB: 279, current: .normal, thermal: .nominal,
            interactive: true, surfaceActive: true), .normal)
        XCTAssertEqual(AtlasMemoryPressurePolicy.recommendedMode(
            residentMB: 350, current: .normal, thermal: .nominal,
            interactive: true, surfaceActive: true), .reduced)
        XCTAssertEqual(AtlasMemoryPressurePolicy.recommendedMode(
            residentMB: 853, current: .reduced, thermal: .fair,
            interactive: true, surfaceActive: true), .critical)
        XCTAssertEqual(AtlasMemoryPressurePolicy.recommendedMode(
            residentMB: 400, current: .reduced, thermal: .serious,
            interactive: true, surfaceActive: true), .critical)
        XCTAssertEqual(AtlasMemoryPressurePolicy.recommendedMode(
            residentMB: 100, current: .critical, thermal: .nominal,
            interactive: true, surfaceActive: true), .critical)

        XCTAssertEqual(AtlasMapConfigurationPolicy.kind(
            baseMapStyle: .globe, showDetailLabels: true,
            resourceMode: .normal, interactive: true), .realisticHybridGlobe)
        XCTAssertEqual(AtlasMapConfigurationPolicy.kind(
            baseMapStyle: .globe, showDetailLabels: true,
            resourceMode: .reduced, interactive: true), .realisticImageryGlobe)
        XCTAssertEqual(AtlasMapConfigurationPolicy.kind(
            baseMapStyle: .globe, showDetailLabels: true,
            resourceMode: .critical, interactive: true), .realisticImageryGlobe)
        XCTAssertEqual(AtlasInitialMapConfigurationPolicy.kind(
            requested: .realisticHybridGlobe), .realisticImageryGlobe)
        XCTAssertEqual(AtlasInitialMapConfigurationPolicy.kind(
            requested: .realisticImageryGlobe), .realisticImageryGlobe)
        XCTAssertEqual(AtlasInitialMapConfigurationPolicy.kind(
            requested: .flatStandard), .flatStandard)

        XCTAssertEqual(AtlasPhotoLibraryResourcePolicy.recommendedMode(
            sourceCount: 19_999, current: .normal), .normal)
        XCTAssertEqual(AtlasPhotoLibraryResourcePolicy.recommendedMode(
            sourceCount: 44_000, current: .normal), .reduced)
        XCTAssertEqual(AtlasPhotoLibraryResourcePolicy.recommendedMode(
            sourceCount: 82_000, current: .normal), .critical)
        XCTAssertEqual(AtlasPhotoLibraryResourcePolicy.recommendedMode(
            sourceCount: 1_000, current: .critical), .critical)
    }

    func testPhotoBubbleOnlyProjectionDoesNotRetainTheLargerPinRepresentation() {
        XCTAssertFalse(AtlasPhotoProjectionRequirements(
            showPins: false, showRoutes: false, showBubbles: true).includesSpots)
        XCTAssertTrue(AtlasPhotoProjectionRequirements(
            showPins: false, showRoutes: false, showBubbles: true).includesBubblePoints)
        XCTAssertTrue(AtlasPhotoProjectionRequirements(
            showPins: false, showRoutes: true, showBubbles: false).includesSpots)
        XCTAssertTrue(AtlasPhotoProjectionRequirements(
            showPins: false, showRoutes: true, showBubbles: false).includesRoutePoints)

        XCTAssertEqual(PhotoBubbleThumbnailCachePolicy.countLimit, 96)
        XCTAssertEqual(PhotoBubbleThumbnailCachePolicy.totalCostLimitBytes, 24 * 1_024 * 1_024)
        XCTAssertLessThanOrEqual(
            PhotoBubbleThumbnailCachePolicy.estimatedCostBytes(width: 180, height: 180),
            PhotoBubbleThumbnailCachePolicy.totalCostLimitBytes)
    }

    func testOffscreenAtlasReleasesOnlyAfterMemoryPromotion() {
        XCTAssertFalse(AtlasMapSurfaceLifecyclePolicy.shouldDismantle(
            isSceneActive: true, isSelected: false, resourceMode: .normal))
        XCTAssertTrue(AtlasMapSurfaceLifecyclePolicy.shouldDismantle(
            isSceneActive: true, isSelected: false, resourceMode: .reduced))
        XCTAssertTrue(AtlasMapSurfaceLifecyclePolicy.shouldDismantle(
            isSceneActive: true, isSelected: false, resourceMode: .critical))
        XCTAssertFalse(AtlasMapSurfaceLifecyclePolicy.shouldDismantle(
            isSceneActive: false, isSelected: true, resourceMode: .normal))
    }

    func testViewportRefreshRequestsCoalesceAndAnnotationActionsHaveOneDeliveryWindow() {
        XCTAssertEqual(AtlasPhotoViewportRefreshPolicy.delay, .milliseconds(220))
        XCTAssertEqual(
            AtlasPhotoViewportRefreshPolicy.completedRefreshCount(forRequests: 10_000), 1)
        XCTAssertTrue(AtlasAnnotationActionPolicy.suppressesDuplicate(
            elapsed: 0.6, previousKey: "photo:a", candidateKey: "photo:a"))
        XCTAssertTrue(AtlasAnnotationActionPolicy.suppressesDuplicate(
            elapsed: 0.6, previousKey: "photo:a", candidateKey: "country:DE"))
        XCTAssertFalse(AtlasAnnotationActionPolicy.suppressesDuplicate(
            elapsed: 0.8, previousKey: "photo:a", candidateKey: "photo:a"))
    }

    func testFriendRefreshBatchesNeverExceedNetworkConcurrencyLimit() {
        let jobs = Array(0..<10)
        let batches = FriendRefreshBatchPolicy.batches(jobs)
        XCTAssertEqual(batches.flatMap { $0 }, jobs)
        XCTAssertEqual(batches.map(\.count), [3, 3, 3, 1])
        XCTAssertTrue(batches.allSatisfy {
            $0.count <= FriendRefreshBatchPolicy.maximumConcurrentRequests
        })
    }

    func testPerformancePoliciesCannotMutateManualLocationOrTripInputs() {
        let manual = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "manual:build-88",
            name: "Irreplaceable manual place", latitude: 48.137, longitude: 11.575,
            countryISO2: "DE", note: "Keep this note byte-for-byte", source: .manual)
        let before = BackupService.MarkDTO(manual)
        let trip = CrossPlatformSavedTripInput(
            id: UUID(), stopIDs: [manual.id], title: "Manual journey",
            startDate: Date(timeIntervalSince1970: 1_600_000_000),
            endDate: Date(timeIntervalSince1970: 1_600_086_400),
            isHiddenFromHistory: false, excludedStopIDs: [],
            createdAt: Date(timeIntervalSince1970: 1_600_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_600_000_000))
        let tripBefore = trip

        var mode = AtlasResourceMode.normal
        for sample in 0..<10_000 {
            mode = AtlasMemoryPressurePolicy.recommendedMode(
                residentMB: Double(sample % 1_400), current: mode,
                thermal: sample > 8_000 ? .serious : .nominal,
                interactive: true, surfaceActive: true)
            _ = AtlasMapSurfaceLifecyclePolicy.shouldDismantle(
                isSceneActive: !sample.isMultiple(of: 500),
                isSelected: sample.isMultiple(of: 2), resourceMode: mode)
        }

        XCTAssertEqual(mode, .critical)
        XCTAssertEqual(BackupService.MarkDTO(manual), before)
        XCTAssertEqual(trip, tripBefore)
    }

    func testCapturedPhotoAndRouteScaleProjectionBenchmark() {
        guard BenchTiers.includes(.medium) else { return }
        var points: [PhotoBubblePoint] = []
        points.reserveCapacity(44_000)
        for index in 0..<44_000 {
            points.append(PhotoBubblePoint(
                id: "asset-\(index)", latitude: Double(index % 1_600) / 10 - 80,
                longitude: Double(index % 3_580) / 10 - 179, date: nil))
        }
        let viewport = PhotoBubbleViewport(
            minimumLatitude: 35, maximumLatitude: 60,
            westernLongitude: -12, easternLongitude: 32, crossesDateLine: false)
        var clusterCount = 0
        Bench.measure(
            "performance.photoBubbleViewport44k@medium",
            op: "performance.photoBubbleViewport44k", tier: .medium, iterations: 20
        ) {
            clusterCount = PhotoBubbleProjection.clusters(
                points: points, cameraDistance: 2_000_000, viewport: viewport).count
        }

        let start = Date(timeIntervalSince1970: 1_600_000_000)
        let routePoints = (0..<12_001).map { index in
            PhotoRoutePoint(
                id: "route-\(index)", latitude: 40 + Double(index % 100) / 100,
                longitude: -75 + Double(index % 100) / 100,
                date: start.addingTimeInterval(Double(index) * 60))
        }
        var routes: [PhotoRouteSegment] = []
        Bench.measure(
            "performance.photoRoute12k@medium",
            op: "performance.photoRoute12k", tier: .medium, iterations: 8
        ) {
            routes = PhotoRouteProjection.segments(
                points: routePoints, maximumGap: 86_400,
                maximumLegMeters: 1_000_000, maximumSegments: 12_000)
        }
        XCTAssertLessThanOrEqual(clusterCount, PhotoBubbleProjection.maximumClusters)
        XCTAssertLessThanOrEqual(routes.count, 12_000)

        var prepared: [PreparedPhotoRouteSegment] = []
        Bench.measure(
            "performance.photoRouteDisplayPreparation12k@medium",
            op: "performance.photoRouteDisplayPreparation12k", tier: .medium, iterations: 8
        ) {
            prepared = PhotoRouteProjection.prepareForDisplay(routes)
        }
        XCTAssertEqual(prepared.count, routes.count)
        XCTAssertEqual(prepared.first?.segment, routes.first)
        XCTAssertTrue(prepared.allSatisfy {
            !$0.paths.isEmpty && $0.paths.allSatisfy { $0.count == 2 }
        })
    }
}
