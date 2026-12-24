//
//  AppPreviewUITest.swift
//  MapsakeUITests
//
//  Drives a deterministic tour. The markers separate the app launch from the recording.
//

import Foundation
import XCTest

final class AppPreviewUITest: XCTestCase {
    private func marker(_ value: String) {
        FileHandle.standardOutput.write(Data((value + "\n").utf8))
    }

    func testAppStorePreview() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "app-preview", timeout: 240)

        // Keep release notes out of the store preview so the recording opens directly on Mapsake.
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
        marker("MAPSAKE_PREVIEW_READY")
        Thread.sleep(forTimeInterval: 1.0)

        // Open on the signature atlas and give the globe a gentle turn.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.70, dy: 0.44))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: 0.44))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.1)
        Thread.sleep(forTimeInterval: 1.8)

        // Passport: the immediate payoff, then a small scroll through the card stack.
        BenchUI.tapTab(app, 1)
        Thread.sleep(forTimeInterval: 2.0)
        marker("MAPSAKE_PREVIEW_PASSPORT")
        Thread.sleep(forTimeInterval: 1.0)
        app.swipeUp(velocity: .default)
        Thread.sleep(forTimeInterval: 1.0)

        // Achievements often opens the seeded celebration, which is an honest positive moment.
        BenchUI.tapTab(app, 2)
        Thread.sleep(forTimeInterval: 2.0)
        let done = app.buttons["Done"]
        if done.exists { done.tap(); Thread.sleep(forTimeInterval: 0.3) }
        marker("MAPSAKE_PREVIEW_ACHIEVEMENTS")
        Thread.sleep(forTimeInterval: 0.5)

        // Friends shows the real deterministic activity feed, then return to the atlas for a loop.
        BenchUI.tapTab(app, 3)
        Thread.sleep(forTimeInterval: 2.0)
        BenchUI.tapTab(app, 0)
        Thread.sleep(forTimeInterval: 1.0)

        marker("MAPSAKE_PREVIEW_DONE")
        Thread.sleep(forTimeInterval: 1.0)
    }
}
