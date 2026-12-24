import XCTest

/// Runs on one disposable simulator: old shipping build first, new build installed over it.
final class ReleaseUpgradeTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        #if !RELEASE_LAUNCH_TEST || !targetEnvironment(simulator)
        throw XCTSkip("Disposable shipping-Release simulator upgrade only")
        #endif
    }
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        NativeNavigation.exploreIfNeeded(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 30))
        if app.buttons["whatsNew.continue"].waitForExistence(timeout: 3) { app.buttons["whatsNew.continue"].tap() }
        return app
    }
    func testSeedLegacyPersonalization() {
        let app = launch(); defer { app.terminate() }
        NativeNavigation.tab("Profile", in: app).tap()
        app.buttons["profile.edit"].tap()
        let field = app.textFields.firstMatch
        NativeNavigation.usable(field); field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: (field.value as? String ?? "").count))
        field.typeText("Upgrade preservation fixture")
        app.buttons["Save"].tap()
        let goals = app.buttons["profile.goals"]
        for _ in 0..<8 where !goals.isHittable { app.swipeUp() }
        NativeNavigation.usable(goals); goals.tap()
        app.buttons["goals.create"].tap()
        let title = app.textFields["Give your goal a name"]
        NativeNavigation.usable(title); title.tap(); title.typeText("A year across versions")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["A year across versions"].waitForExistence(timeout: 10))
    }
    func testExistingPersonalizationSurvivesUpgrade() {
        let app = launch(); defer { app.terminate() }
        NativeNavigation.tab("Profile", in: app).tap()
        XCTAssertTrue(app.staticTexts["Upgrade preservation fixture"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Explore Mapsake first"].exists)
        let goals = app.buttons["profile.goals"]
        for _ in 0..<8 where !goals.isHittable { app.swipeUp() }
        NativeNavigation.usable(goals); goals.tap()
        XCTAssertTrue(app.staticTexts["A year across versions"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Make room for what’s next"].exists)
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = "131 to 132 preserves existing goal"; image.lifetime = .keepAlways; add(image)
    }
}
