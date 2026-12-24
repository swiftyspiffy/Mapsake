//
//  iPadAppStoreScreenshotUITest.swift
//  MapsakeUITests
//
//  Drives stable, current-production iPad surfaces while the App Store capture script saves
//  native 13-inch screenshots. The shell watches marker lines so setup and transitions stay out.
//

import Foundation
import XCTest

final class iPadAppStoreScreenshotUITest: XCTestCase {
    private func marker(_ value: String) {
        FileHandle.standardOutput.write(Data((value + "\n").utf8))
        Thread.sleep(forTimeInterval: 1.5)
    }

    func testAppStoreScreenshots() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "app-preview", timeout: 240)

        let whatsNewContinue = app.buttons["Continue"]
        if whatsNewContinue.waitForExistence(timeout: 2) {
            whatsNewContinue.tap()
            XCTAssertTrue(whatsNewContinue.waitForNonExistence(timeout: 5))
        }

        let reset = app.buttons["Reset"]
        if reset.waitForExistence(timeout: 2) {
            reset.tap()
            Thread.sleep(forTimeInterval: 1.5)
        }
        marker("MAPSAKE_IPAD_ATLAS")

        BenchUI.tapTab(app, 1)
        marker("MAPSAKE_IPAD_PASSPORT")

        BenchUI.tapTab(app, 2)
        let celebrationDone = app.buttons["Done"]
        if celebrationDone.waitForExistence(timeout: 2) {
            celebrationDone.tap()
            Thread.sleep(forTimeInterval: 0.5)
        }
        marker("MAPSAKE_IPAD_ACHIEVEMENTS")

        BenchUI.tapTab(app, 3)
        marker("MAPSAKE_IPAD_FRIENDS")

        BenchUI.tapTab(app, 4)
        marker("MAPSAKE_IPAD_PROFILE")

        BenchUI.tapTab(app, 0)
        let record = app.buttons["Record places"]
        XCTAssertTrue(record.waitForExistence(timeout: 15))
        record.tap()
        XCTAssertTrue(app.navigationBars["Record"].waitForExistence(timeout: 15))
        marker("MAPSAKE_IPAD_RECORD")
    }
}
