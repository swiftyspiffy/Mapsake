import XCTest
@testable import Mapsake

@MainActor final class AtlasClusterZoomTests: XCTestCase {
    func testRepeatedClusterFitsReduceDistanceInsteadOfKeepingOrWideningIt() throws {
        for fitted in [95.0, 100, 101, 200] {
            let distance = try XCTUnwrap(AtlasClusterZoomPolicy.repeatedFitDistance(
                currentWidth: 100, fittedWidth: fitted, currentDistance: 20_000))
            XCTAssertLessThan(distance, 20_000, "A repeated or wider fit must make progress")
            XCTAssertGreaterThanOrEqual(distance, 100)
        }
    }

    func testInitialFitAndBadCameraGeometryDoNotRequestProgressiveZoom() {
        XCTAssertNil(AtlasClusterZoomPolicy.repeatedFitDistance(
            currentWidth: 100, fittedWidth: 50, currentDistance: 20_000))
        for invalid in [0.0, -1, .infinity, -.infinity, .nan] {
            XCTAssertNil(AtlasClusterZoomPolicy.repeatedFitDistance(
                currentWidth: invalid, fittedWidth: 100, currentDistance: 20_000))
            XCTAssertNil(AtlasClusterZoomPolicy.repeatedFitDistance(
                currentWidth: 100, fittedWidth: invalid, currentDistance: 20_000))
            XCTAssertNil(AtlasClusterZoomPolicy.repeatedFitDistance(
                currentWidth: 100, fittedWidth: 100, currentDistance: invalid))
        }
    }

    func testRepeatedZoomRemainsBoundedForNearCoincidentMarkers() throws {
        var distance = 20_000.0
        for _ in 0..<20 {
            let next = try XCTUnwrap(AtlasClusterZoomPolicy.repeatedFitDistance(
                currentWidth: 100, fittedWidth: 100, currentDistance: distance))
            XCTAssertGreaterThanOrEqual(next, 100)
            XCTAssertLessThanOrEqual(next, distance)
            distance = next
        }
        XCTAssertEqual(distance, 100)
        for near in [1.0, 50, 100] {
            XCTAssertEqual(AtlasClusterZoomPolicy.repeatedFitDistance(
                currentWidth: 100, fittedWidth: 100, currentDistance: near), near)
        }
    }
}
