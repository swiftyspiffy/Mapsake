import XCTest
import UIKit
@testable import Mapsake

final class AdaptiveDisplayTests: XCTestCase {
    @MainActor
    func testPanAfterTemporaryCameraPauseStillExposesReset() {
        for contentPause in [true, false] {
            var notifications = 0
            var parent = MapKitAtlasView()
            parent.onManipulated = { notifications += 1 }
            let coordinator = parent.makeCoordinator()
            coordinator.autoRotateOn = true
            coordinator.didApplyInitialContent = true
            if contentPause {
                coordinator.pauseAutoRotationForContentMutation()
            } else {
                coordinator.setSpinPaused(false)
            }
            let pan = AdaptiveTestPan()
            pan.phase = .began
            coordinator.handleManipulation(pan)
            XCTAssertEqual(notifications, 1, "An internal camera pause must not hide a user's first drag")
            pan.phase = .ended
            coordinator.handleManipulation(pan)
            coordinator.setSurfaceActive(false)
        }
    }

    func testPhotoTargetFollowsThePresentationRatherThanADeviceScreen() {
        let closed = PhotoViewportTarget(size: CGSize(width: 390, height: 600), scale: 3)
        let open = PhotoViewportTarget(size: CGSize(width: 890, height: 626), scale: 3)
        let split = PhotoViewportTarget(size: CGSize(width: 320, height: 626), scale: 3)
        XCTAssertGreaterThan(open.width, closed.width)
        XCTAssertGreaterThan(open.height, closed.height)
        XCTAssertLessThan(split.width, open.width)
        XCTAssertFalse(closed.contains(open))
        XCTAssertTrue(open.contains(split))
    }

    func testPhotoTargetsBoundMemoryAtLargeWindowSizes() {
        for size in [CGSize(width: 6000, height: 4000), CGSize(width: 20_000, height: 1),
                     CGSize(width: 4000, height: 6000), CGSize(width: 8000, height: 8000)] {
            let target = PhotoViewportTarget(size: size, scale: 3)
            XCTAssertLessThanOrEqual(max(target.width, target.height), 3072)
            XCTAssertLessThanOrEqual(target.width * target.height, 6_400_000)
            XCTAssertGreaterThan(min(target.width, target.height), 0)
        }
    }

    func testUnlaidOutPhotoViewsDoNotStartAnImageRequest() {
        for size in [CGSize.zero, CGSize(width: -1, height: 400),
                     CGSize(width: CGFloat.infinity, height: 400),
                     CGSize(width: 400, height: CGFloat.nan)] {
            XCTAssertTrue(PhotoViewportTarget(size: size, scale: 3).isEmpty)
        }
        for scale in [CGFloat.zero, -1, .infinity, .nan] {
            XCTAssertTrue(PhotoViewportTarget(size: CGSize(width: 400, height: 600), scale: scale).isEmpty)
        }
    }

    func testImportBubbleRemainsReachableAfterClosingOrNarrowingTheWindow() {
        var offset = CGSize(width: -900, height: -800)
        for size in [CGSize(width: 1000, height: 900), CGSize(width: 390, height: 600),
                     CGSize(width: 320, height: 300), CGSize(width: 600, height: 170)] {
            offset = ImportBubbleDrag.clamped(offset, in: size)
            let left = size.width - ImportBubbleDrag.margin - ImportBubbleDrag.diameter + offset.width
            let top = size.height - ImportBubbleDrag.bottomInset(in: size)
                - ImportBubbleDrag.diameter + offset.height
            XCTAssertGreaterThanOrEqual(left, ImportBubbleDrag.margin)
            XCTAssertGreaterThanOrEqual(top, ImportBubbleDrag.margin)
            XCTAssertLessThanOrEqual(left + ImportBubbleDrag.diameter, size.width - ImportBubbleDrag.margin)
            XCTAssertLessThanOrEqual(top + ImportBubbleDrag.diameter, size.height - ImportBubbleDrag.margin)
        }
    }

    func testImportBubbleCannotBeDraggedPastTheOppositeEdges() {
        let size = CGSize(width: 320, height: 180)
        let offset = ImportBubbleDrag.clamped(CGSize(width: 500, height: 500), in: size)
        XCTAssertEqual(offset.width, 0)
        XCTAssertEqual(offset.height, ImportBubbleDrag.bottomInset(in: size) - ImportBubbleDrag.margin)
    }
}

@MainActor
private final class AdaptiveTestPan: UIPanGestureRecognizer {
    var phase: UIGestureRecognizer.State = .possible
    override var state: UIGestureRecognizer.State {
        get { phase }
        set { phase = newValue }
    }
}
