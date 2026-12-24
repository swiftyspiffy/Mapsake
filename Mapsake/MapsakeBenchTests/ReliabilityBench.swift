//
//  ReliabilityBench.swift
//  MapsakeBenchTests
//
//  Hot-path guards for 1.10.1 media visibility, trip covers, and exact microstate attribution.
//

import CloudKit
import XCTest
@testable import Mapsake

final class ReliabilityBench: XCTestCase {
    func testCameraMetadataNormalizationPerformance() throws {
        try XCTSkipUnless(BenchTiers.includes(.small), "small tier disabled for this run")
        var model: String?
        Bench.measure("photos.cameraMetadataNormalize@small", tier: .small,
                      iterations: 100, batch: 1_000) {
            model = PhotoDeviceMetadataResolver.normalizedModel(
                tiffModel: nil,
                lensModel: "Apple iPhone 17 Pro back triple camera 6.8mm f/1.78"
            )
        }
        XCTAssertEqual(model, "iPhone 17 Pro")
    }

    func testPhotoVisibilityPolicyPerformance() throws {
        try XCTSkipUnless(BenchTiers.includes(.small), "small tier disabled for this run")
        let ids = (0..<10_000).map { "photo-\($0)" }
        let snapshot = PhotoAccessSnapshot(
            level: .limited,
            accessibleAssetIDs: Set(ids.prefix(5_000)),
            updatedAt: .now
        )
        var visible: [String] = []
        Bench.measure("photos.visibilityPolicy@small", tier: .small, iterations: 20) {
            visible = PhotoAccessPolicy.viewableAssetIDs(
                ids, liveLevel: .limited, snapshot: snapshot
            )
        }
        XCTAssertEqual(visible.count, 5_000)
    }

    func testTripCoverLayoutPerformance() throws {
        try XCTSkipUnless(BenchTiers.includes(.small), "small tier disabled for this run")
        var result = TripCoverRenderLayout(renderedSize: .zero, offset: .zero)
        Bench.measure("trips.coverLayout@small", tier: .small, iterations: 100, batch: 1_000) {
            result = TripCoverLayout.render(
                imageSize: CGSize(width: 4032, height: 3024),
                canvasSize: CGSize(width: 360, height: 640),
                position: TripCoverPosition(
                    focalX: 0.27,
                    focalY: 0.68,
                    zoom: 2.1,
                    quarterTurns: 1,
                    straightenDegrees: -13.5
                )
            )
        }
        XCTAssertGreaterThan(result.renderedSize.height, 640)
    }

    func testVaticanAttributionPerformance() throws {
        try XCTSkipUnless(BenchTiers.includes(.small), "small tier disabled for this run")
        var attribution: CountryAttribution?
        Bench.measure("gazetteer.vaticanAttribution@small", tier: .small,
                      iterations: 20, batch: 100) {
            attribution = CountryAttributionResolver.resolve(lat: 41.90268, lon: 12.45414)
        }
        XCTAssertEqual(attribution?.iso2, "VA")
    }

    func testSyncWarningStatePerformance() throws {
        try XCTSkipUnless(BenchTiers.includes(.small), "small tier disabled for this run")
        let issue = DataSyncIssue(kind: .mirroringFailure, failedEventTypes: ["export", "import"])
        var shouldPresent = false
        Bench.measure("sync.warningState@small", tier: .small,
                      iterations: 100, batch: 10_000) {
            let candidate = SyncWarningState.issueToPresent(
                issue, automaticRetryGraceElapsed: true
            )
            shouldPresent = SyncWarningState.shouldPresent(
                issue: candidate,
                dismissedFingerprint: "mirroringFailure:export"
            )
        }
        XCTAssertTrue(shouldPresent)
    }

    func testTransientMirroringRecoveryClassificationPerformance() async throws {
        try XCTSkipUnless(BenchTiers.includes(.small), "small tier disabled for this run")
        let status = DataSyncStatus(accountStatusProvider: { .available })
        status.setModelStoreMode(.cloud)
        await status.refreshIfStale(force: true)
        var timestamp: TimeInterval = 1_000
        Bench.measure(
            "sync.transientRecoveryClassification@small",
            op: "sync.transientRecoveryClassification",
            tier: .small,
            iterations: 100,
            batch: 100
        ) {
            status.recordMirroringEvent(
                type: "import", completedAt: Date(timeIntervalSince1970: timestamp),
                succeeded: false, errorSummary: "Transient interruption",
                errorDomain: NSCocoaErrorDomain, errorCode: 134_419
            )
            timestamp += 1
            status.recordMirroringEvent(
                type: "export", completedAt: Date(timeIntervalSince1970: timestamp),
                succeeded: true, errorSummary: nil
            )
            timestamp += 1
        }
        XCTAssertFalse(status.needsAttention)
        XCTAssertTrue(status.failedMirroringEventTypes.isEmpty)
    }
}
