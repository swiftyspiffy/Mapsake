import SwiftUI
import XCTest
@testable import Mapsake

/// 1.19.1: closed iPhone Duo Atlas controls move into the trailing system rail. Geometry comes
/// from the closed display: a 466 x 678 window, 84-point trailing and 34-point bottom insets,
/// status items ending near 202 on a device showing the location arrow, battery percentage and
/// page dots (near 151 in the Simulator), and the tab rail's glass starting near 392.
final class AtlasTrailingRailTests: XCTestCase {
    func testOnlyAPortraitTrailingRailMovesTheControls() {
        let closed = EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84)
        XCTAssertTrue(AtlasTrailingRail.isAvailable(size: CGSize(width: 382, height: 644), insets: closed))
        // A banner that moves the safe area keeps the rail available.
        XCTAssertTrue(AtlasTrailingRail.isAvailable(size: CGSize(width: 382, height: 484),
            insets: EdgeInsets(top: 160, leading: 0, bottom: 34, trailing: 84)))
        // iPhone portrait, landscape (matching side insets), iPad and the open Duo keep the row.
        XCTAssertFalse(AtlasTrailingRail.isAvailable(size: CGSize(width: 402, height: 818),
            insets: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0)))
        XCTAssertFalse(AtlasTrailingRail.isAvailable(size: CGSize(width: 756, height: 381),
            insets: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62)))
        XCTAssertFalse(AtlasTrailingRail.isAvailable(size: CGSize(width: 820, height: 1160),
            insets: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)))
        // A display too short for the column falls back to the header row.
        XCTAssertFalse(AtlasTrailingRail.isAvailable(size: CGSize(width: 300, height: 340),
            insets: EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 84)))
    }

    func testColumnSitsOnTheSystemRailBetweenStatusAndTabs() {
        let window = CGSize(width: 466, height: 678)
        let center = AtlasTrailingRail.center(inWindow: window)
        XCTAssertEqual(center.x, 418, accuracy: 0.5)
        let top = center.y - AtlasTrailingRail.columnHeight / 2
        let bottom = center.y + AtlasTrailingRail.columnHeight / 2
        // Leave space for the page dots above the controls.
        XCTAssertGreaterThanOrEqual(top, 202 + 16, "The column must clear the fullest status items")
        XCTAssertLessThanOrEqual(bottom, 392 - 16, "The column must clear the tab rail")
        XCTAssertEqual(top - 202, 392 - bottom, accuracy: 1, "The column must sit midway in the gap")
        // Converting into a view placed lower in the window keeps the same window position.
        let local = AtlasTrailingRail.localCenter(origin: CGPoint(x: 0, y: 52), window: window)
        XCTAssertEqual(local.y + 52, center.y, accuracy: 0.001)
        XCTAssertEqual(local.x, center.x, accuracy: 0.001)
    }
}
