import XCTest

final class Release1122UITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testSettingsImportIsImmediatelyBelowExportAndCancellationPreservesSettings() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "settings.restore@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        let settings = NativeNavigation.profileSettings(in: app)
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        app.buttons["settings.category.customize"].tap()
        let tools = app.buttons["settings.tools"]
        for _ in 0..<6 where !tools.isHittable { app.swipeUp() }
        XCTAssertTrue(tools.isHittable)
        tools.tap()
        let restore = app.buttons["settings.import.appearance"]
        XCTAssertTrue(restore.waitForExistence(timeout: 10))
        let export = app.buttons["Export these settings"].firstMatch
        XCTAssertTrue(export.isHittable)
        XCTAssertGreaterThan(restore.frame.midY, export.frame.midY)
        XCTAssertLessThan(restore.frame.minY - export.frame.maxY, 30)
        restore.tap()
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        cancel.tap()
        XCTAssertTrue(app.navigationBars["Settings Tools"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.alerts["Import settings"].exists)
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "Settings import beside export"
        image.lifetime = .keepAlways
        add(image)
        BenchUI.flush(app)
        app.terminate()
    }

    func testTimeZoneOptionsKeyboardAndOffsetHighlight() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "atlas.timeZoneOptions@\(BenchUI.fixtureTier)",
                       additionalArguments: ["-globe.autoRotate", "NO",
                                             "-atlas.timeZone.showAllPlaces", "NO",
                                             "-diagnostics.shakePerformanceSnapshot", "YES"])
        // This offset-visibility journey assumes the fixture's world framing, while
        // production now restores a previous journey's manipulated camera.
        let reset = app.buttons["atlas.reset"]
        if reset.exists {
            BenchUI.tapAndWaitForAtlasRender(reset, in: app, timeout: 20)
            XCTAssertTrue(reset.waitForNonExistence(timeout: 5))
        }
        BenchUI.flushAndResume(app)
        app.buttons["atlas.filters"].tap()
        let zones = NativeNavigation.atlasFilter("atlas.timeZone.toggle", in: app)
        XCTAssertTrue(zones.waitForExistence(timeout: 5))
        BenchUI.tapAndWaitForAtlasRender(zones, in: app, timeout: 30)
        let options = app.buttons["atlas.timeZone.options"]
        XCTAssertTrue(options.waitForExistence(timeout: 10))
        options.tap()
        XCTAssertTrue(app.buttons["Use standard-time colors"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Use standard-time colors"].firstMatch.isEnabled)
        app.buttons["Use standard-time colors"].firstMatch.tap()
        let search = app.textFields["atlas.timeZone.search"]
        for query in ["Berlin", "Kathmandu"] {
            search.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            search.typeText(query)
            XCTAssertTrue(app.keyboards.firstMatch.exists, "Async search and shake diagnostics must not steal keyboard focus")
            search.typeText("\n")
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
            app.buttons["Clear search"].tap()
            // Exercise both local filtering and the asynchronous offline-catalog search.
            app.buttons["atlas.timeZone.scope"].tap()
        }
        // UTC+1 is visible in this Europe-centered fixture and exercises northern DST coverage,
        // rather than selecting an arbitrary ocean slice whose coverage has no seasonal change.
        let slice = app.buttons["atlas.timeZone.slice.60"]
        XCTAssertTrue(slice.waitForExistence(timeout: 10))
        XCTAssertTrue(slice.isHittable)
        BenchUI.tapAndWaitForAtlasRender(slice, in: app, timeout: 20)
        let clear = app.buttons["atlas.timeZone.clearHighlight"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(clear.frame.height, 44, "Map controls need a full touch target on iPhone and iPad")
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "Selected UTC-offset coverage"
        image.lifetime = .keepAlways
        add(image)
        // Keep the selected offset while changing the season. The rendered polygons must update,
        // not just the base colors or the menu checkmark.
        options.tap()
        BenchUI.tapAndWaitForAtlasRender(app.buttons["Use standard-time colors"].firstMatch,
                                        in: app, timeout: 20)
        XCTAssertTrue(clear.exists, "Changing season must retain the chosen UTC offset")
        let seasonal = XCTAttachment(screenshot: app.screenshot())
        seasonal.name = "Selected UTC-offset coverage after season switch"
        seasonal.lifetime = .keepAlways
        add(seasonal)
        BenchUI.tapAndWaitForAtlasRender(clear, in: app, timeout: 20)
        XCTAssertTrue(clear.waitForNonExistence(timeout: 5))
        BenchUI.flush(app)
        app.terminate()
    }

    func testNavigationDuringFirstInteractionWindow() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "navigation.firstInteraction@\(BenchUI.fixtureTier)",
            additionalArguments: ["-whatsNew.seenID", "1.12:1.12.2", "-globe.autoRotate", "NO"],
            releaseNotesTimeout: 0)
        // No background/resume or idle warm-up. Start measuring as soon as the map is ready;
        // existing launch metrics cover its first-render work before these two capture points.
        BenchUI.captureSettledBaseline(app)
        BenchUI.captureSettledBaseline(app)
        let window = app.windows.firstMatch
        for _ in 0..<3 {
            let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.45))
            start.press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.45)))
            BenchUI.tapTab(app, 1)
            window.swipeUp()
            window.swipeDown()
            BenchUI.tapTab(app, 4)
            window.swipeUp()
            window.swipeDown()
            BenchUI.tapTab(app, 0)
            XCTAssertEqual(app.state, .runningForeground)
        }
        BenchUI.assertAtlasHasRenderedContent(app)
        BenchUI.flush(app)
        app.terminate()
    }
}
