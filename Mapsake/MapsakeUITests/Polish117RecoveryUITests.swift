import XCTest

/// Sample data in a disposable simulator only. Native Release journeys are separate gates.
final class Polish117RecoveryUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        #if !targetEnvironment(simulator)
        throw XCTSkip("Recovery fixtures must never mutate a physical user device")
        #endif
    }

    private func goals(in app: XCUIApplication) {
        NativeNavigation.tab("Profile", in: app).tap()
        let button = app.buttons["profile.goals"]
        for _ in 0..<8 where !button.isHittable { app.swipeUp() }
        NativeNavigation.usable(button); button.tap()
        NativeNavigation.usable(app.buttons["goals.create"])
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "1.17 " + name; attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testNewGoalDraftRecoversAfterCancelAndProcessRelaunchThenUndoes() {
        let app = XCUIApplication()
        let title = "A recovered chapter " + String(UUID().uuidString.prefix(6))
        BenchUI.launch(app, scenario: "app-preview")
        defer { app.terminate() }
        goals(in: app)
        app.buttons["goals.create"].tap()
        if app.buttons["draft.discard"].waitForExistence(timeout: 2) { app.buttons["draft.discard"].tap() }
        let name = app.textFields["Give your goal a name"]
        NativeNavigation.usable(name)
        name.tap(); name.typeText(title)
        app.buttons["Cancel"].tap()
        app.terminate(); app.launch()
        XCTAssertTrue(app.staticTexts["bench.atlasReady"].waitForExistence(timeout: 180))
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 30))
        goals(in: app)
        app.buttons["goals.create"].tap()
        let resume = app.buttons["draft.resume"]
        NativeNavigation.usable(resume)
        capture("Compare saved goal and recovered draft", app)
        resume.tap()
        XCTAssertEqual(name.value as? String, title)
        capture("Review recovered goal", app)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10))
        let undo = app.buttons["changes.undo"]
        NativeNavigation.usable(undo)
        XCTAssertGreaterThanOrEqual(undo.frame.width, 44)
        XCTAssertGreaterThanOrEqual(undo.frame.height, 44)
        capture("Saved goal with local save status and Undo", app)
        undo.tap()
        XCTAssertTrue(app.staticTexts[title].waitForNonExistence(timeout: 10))
        capture("Goal save undone without changing travel history", app)
    }
}
