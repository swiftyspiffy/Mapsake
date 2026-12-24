import XCTest

final class ComfortImprovementsUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testProfileQuickAccessAndTripDraftRecovery() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "comfort.quickAccess@small", fixtureTierOverride: "small", initialTab: "profile", waitForAtlas: false)
        let customize = app.buttons["profile.quickAccess.customize"]
        XCTAssertTrue(customize.waitForExistence(timeout: 30))
        customize.tap()
        XCTAssertTrue(app.navigationBars["Quick access"].waitForExistence(timeout: 5))
        capture("quick-access-customization")
        app.buttons["Done"].firstMatch.tap()
        let history = app.buttons["profile.quickAccess.history"]
        XCTAssertTrue(history.waitForExistence(timeout: 5)); history.tap()
        let add = app.buttons["travelHistory.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 10)); add.tap()
        let title = app.textFields["Trip name"]
        XCTAssertTrue(title.waitForExistence(timeout: 5)); title.tap(); title.typeText("Unfinished holiday")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Keep Draft"].waitForExistence(timeout: 5)); app.buttons["Keep Draft"].tap()
        XCTAssertTrue(add.waitForExistence(timeout: 5)); add.tap()
        XCTAssertTrue(app.buttons["draft.resume"].waitForExistence(timeout: 5))
        capture("trip-draft-recovery")
        app.buttons["draft.resume"].tap()
        XCTAssertEqual(title.value as? String, "Unfinished holiday")
        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["Discard"].tap()
        XCTAssertTrue(app.buttons["travelHistory.add.save"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(add.waitForExistence(timeout: 5)); XCTAssertTrue(add.isHittable)
        add.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertNotEqual(title.value as? String, "Unfinished holiday")
        capture("trip-editor-with-inline-add")
    }

    func testAtlasSavedViewAndPhotoFilterPreviewCancel() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "comfort.savedViews@small", additionalArguments: ["-atlas.showLensSelector", "NO"], fixtureTierOverride: "small")
        app.buttons["atlas.savedViews"].tap()
        app.buttons["atlas.savedViews.save"].tap()
        let viewName = "Test view " + String(UUID().uuidString.prefix(6))
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5)); name.typeText(viewName)
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.buttons[viewName].waitForExistence(timeout: 5))
        capture("saved-atlas-views")
        app.buttons[viewName].tap()
        XCTAssertTrue(app.buttons["atlas.recordButton"].waitForExistence(timeout: 5)); app.buttons["atlas.recordButton"].tap()
        app.buttons["record.photoFilters"].tap()
        let altitude = app.switches["photoFilters.altitude"]
        XCTAssertTrue(altitude.waitForExistence(timeout: 5)); let original = altitude.value as? String
        altitude.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in (altitude.value as? String) != original }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
        XCTAssertTrue(app.buttons["photoFilters.preview"].isEnabled)
        app.buttons["photoFilters.preview"].tap()
        XCTAssertTrue(app.buttons["photoFilters.apply"].waitForExistence(timeout: 60))
        capture("photo-filter-review")
        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["record.photoFilters"].tap()
        XCTAssertTrue(altitude.waitForExistence(timeout: 5)); XCTAssertEqual(altitude.value as? String, original)
    }
}
