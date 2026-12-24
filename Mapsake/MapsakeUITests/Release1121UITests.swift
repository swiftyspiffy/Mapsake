import XCTest

final class Release1121UITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testRepeatedPassportAndAchievementVisitsReuseTheirActualWork() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Synthetic constellation world is Simulator-only")
        #endif
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "passport.revisits@\(BenchUI.fixtureTier)",
                       additionalArguments: ["-achievement.seen.initialized", "YES", "-achievement.seen", "()"])
        // Configure the synthetic sky after startup reconciliation, before the measured window.
        // In the full suite, the prior photo-exclusion test deliberately leaves synced filters.
        let seed = app.buttons["bench.seedConstellationPreview"]
        XCTAssertTrue(seed.waitForExistence(timeout: 10) && seed.isHittable)
        seed.tap()
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 1)
        let rendered = app.staticTexts["bench.passportPreviewRenderCount"]
        let cardTitle = app.staticTexts["CONSTELLATIONS"].firstMatch
        // Passport now restores its section across launches. Start this cache journey
        // at the top rather than searching only below a previous journey's anchor.
        for _ in 0..<7 { app.swipeDown(velocity: .fast) }
        for _ in 0..<7 where !cardTitle.exists || !cardTitle.isHittable { app.swipeUp() }
        XCTAssertTrue(cardTitle.isHittable)
        XCTAssertTrue(rendered.waitForExistence(timeout: 10))
        let previewReady = expectation(for: NSPredicate(format: "label != %@", "0"), evaluatedWith: rendered)
        wait(for: [previewReady], timeout: 20)
        XCTAssertTrue(app.images["passport.constellationRaster"].waitForExistence(timeout: 20))
        let initialRenders = rendered.label
        capture(app, "Constellation preview before repeated navigation")
        BenchUI.tapTab(app, 2)
        // The synthetic sky can unlock Long hauler. Exercise its real celebration instead
        // of trying to tap a tab behind the cover or silently suppressing achievements.
        let celebration = app.staticTexts["Nice work. Here's what you just earned."].firstMatch
        XCTAssertTrue(celebration.waitForExistence(timeout: 10))
        capture(app, "Expected achievement celebration before navigation")
        let done = app.buttons["Done"].firstMatch
        NativeNavigation.usable(done)
        done.tap()
        XCTAssertTrue(celebration.waitForNonExistence(timeout: 10))
        let refreshes = app.staticTexts["bench.achievementRefreshCount"]
        XCTAssertTrue(refreshes.waitForExistence(timeout: 10))
        XCTAssertNotEqual(refreshes.label, "0")
        let initialRefreshes = refreshes.label
        // Exercise the real async workers and raster, not just a mocked cache lookup.
        for _ in 0..<3 {
            BenchUI.tapTab(app, 0)
            BenchUI.tapTab(app, 1)
            app.swipeDown()
            app.swipeUp()
            BenchUI.tapTab(app, 2)
            XCTAssertFalse(celebration.exists, "An acknowledged celebration must not block revisits")
            XCTAssertEqual(refreshes.label, initialRefreshes)
        }
        XCTAssertEqual(rendered.label, initialRenders)
        XCTAssertEqual(app.state, .runningForeground)
        capture(app, "Achievements after repeated navigation")
        BenchUI.flush(app)
        app.terminate()
    }

    func testPassportHasNoPDFShortcutAndSettingsExportRemainsUsable() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "passport.pdfSettings@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 1)
        let export = app.buttons["passport.pdf"]
        XCTAssertFalse(export.waitForExistence(timeout: 2))
        let navigationBar = app.navigationBars["Passport"]
        XCTAssertTrue(navigationBar.exists)
        if app.buttons["ToggleSideBar"].exists {
            // Regular-width iPad substitutes its selected native top tab for an inline title.
            XCTAssertTrue(app.buttons["book.pages.fill"].firstMatch.isSelected)
        } else {
            let title = navigationBar.staticTexts["Passport"]
            XCTAssertTrue(title.exists)
            XCTAssertEqual(title.frame.midX, app.windows.firstMatch.frame.midX, accuracy: 2,
                           "The PDF shortcut must not displace the centered Passport title")
        }
        capture(app, "Passport without a redundant PDF button")
        BenchUI.tapTab(app, 4)
        NativeNavigation.profileSettings(in: app).tap()
        app.buttons["settings.category.data"].tap()
        app.buttons["settings.destination.manageData"].tap()
        let pdf = app.buttons["manageData.export.pdf"]
        for _ in 0..<8 where !pdf.exists || !pdf.isHittable { app.swipeUp() }
        XCTAssertTrue(pdf.waitForExistence(timeout: 10) && pdf.isHittable)
        pdf.tap()
        XCTAssertTrue(app.navigationBars["PDF travel story"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Create PDF"].isEnabled)
        capture(app, "Settings PDF options")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Manage data"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.state, .runningForeground)
        BenchUI.flush(app)
        app.terminate()
    }

    func testPhotoExclusionAcknowledgementPersistsUntilANewExcludedPhotoArrives() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Never acknowledge or import synthetic photos on a physical device")
        #endif
        let app = XCUIApplication()
        func launch(_ suffix: String) {
            BenchUI.launch(app, scenario: "atlas.photoExclusionAcknowledgement\(suffix)@\(BenchUI.fixtureTier)",
                           additionalArguments: ["-map.photoPins", "YES"])
            BenchUI.flushAndResume(app)
            BenchUI.assertAtlasHasRenderedContent(app)
        }
        launch("")
        let review = app.buttons["atlas.photoExclusions.review"]
        XCTAssertTrue(review.waitForExistence(timeout: 30))
        review.tap()
        let acknowledge = app.buttons["atlas.photoExclusions.acknowledge"]
        XCTAssertTrue(acknowledge.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(acknowledge.frame.height, 44)
        capture(app, "Acknowledge without changing exclusions")
        acknowledge.tap()
        XCTAssertTrue(app.navigationBars["Photos not on map"].waitForNonExistence(timeout: 15))
        XCTAssertFalse(review.exists)
        BenchUI.flush(app)
        app.terminate()
        for suffix in [".relaunch", ".newOutside"] {
            launch(suffix)
            XCTAssertFalse(review.waitForExistence(timeout: 5))
            BenchUI.flush(app)
            app.terminate()
        }
        launch(".newExcluded")
        XCTAssertTrue(review.waitForExistence(timeout: 30))
        review.tap()
        XCTAssertTrue(app.buttons["atlas.photoExclusions.include.region:IT.15"].waitForExistence(timeout: 10),
                      "Acknowledging must not remove the original Never Include preference")
        capture(app, "A newly imported historical photo revives the notice")
        app.buttons["Done"].tap()
        BenchUI.flush(app)
        app.terminate()
    }

    func testManualOnlyTripCanBeCreatedDirectlyAndSurvivesReopening() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Never add synthetic trips to the owner's physical-device library")
        #endif
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "trips.directCreation@\(BenchUI.fixtureTier)",
                       additionalArguments: ["-benchDataProfile", "manualOnly"])
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 1)
        XCTAssertTrue(app.buttons["Trips"].waitForExistence(timeout: 15))
        app.buttons["Trips"].tap()
        let add = app.buttons["travelHistory.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        let save = app.buttons["travelHistory.add.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertFalse(save.isEnabled)
        capture(app, "Add trip, empty draft")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        let place = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "travelHistory.add.place.")).firstMatch
        XCTAssertTrue(place.waitForExistence(timeout: 10))
        place.tap()
        XCTAssertTrue(place.isSelected, "The entire place row, including its empty center, must be tappable")
        let name = app.textFields["Trip name"]
        name.tap()
        name.typeText("Test historical journey")
        XCTAssertTrue(save.isEnabled)
        capture(app, "Add trip, ready to save")
        save.tap()
        XCTAssertTrue(app.staticTexts["Test historical journey"].firstMatch.waitForExistence(timeout: 10))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Trips"].tap()
        XCTAssertTrue(app.staticTexts["Test historical journey"].firstMatch.waitForExistence(timeout: 10))
        BenchUI.flush(app)
        app.terminate()
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
