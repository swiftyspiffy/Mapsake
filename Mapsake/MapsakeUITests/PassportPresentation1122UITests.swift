import XCTest

final class PassportPresentation1122UITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testScrollingReusesSummaryAndFiltersInvalidateIt() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "passport.summaryReuse@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 1)
        let counter = app.staticTexts["bench.passportPresentationCount"]
        XCTAssertTrue(counter.waitForExistence(timeout: 10))
        let first = try XCTUnwrap(Int(counter.label))
        XCTAssertGreaterThan(first, 0)
        for _ in 0..<3 {
            app.swipeUp()
            app.swipeDown()
        }
        XCTAssertEqual(Int(counter.label), first, "Scrolling must not recompute all Passport totals")
        for lens in ["lived", "next", "combined", "visited"] {
            let button = app.buttons["passport.lens.\(lens)"]
            for _ in 0..<8 {
                // XCTest can call a scrolled control hittable even while it sits behind the
                // translucent navigation bar. Bring the whole lens row below that bar first.
                if button.isHittable && button.frame.minY >= app.navigationBars["Passport"].frame.maxY { break }
                app.swipeDown()
            }
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(button.frame.minY, app.navigationBars["Passport"].frame.maxY)
            let before = try XCTUnwrap(Int(counter.label))
            button.tap()
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(
                format: "identifier == %@ AND label != %@", "bench.passportPresentationCount", String(before)))
                .firstMatch.waitForExistence(timeout: 5))
            XCTAssertGreaterThan(try XCTUnwrap(Int(counter.label)), before,
                                 "Changing the lens must refresh the displayed totals")
            let after = counter.label
            app.swipeUp()
            app.swipeDown()
            XCTAssertEqual(counter.label, after)
        }
        let region = app.buttons["passport.region"]
        XCTAssertTrue(region.isHittable)
        let before = try XCTUnwrap(Int(counter.label))
        region.tap()
        app.buttons["Europe"].firstMatch.tap()
        XCTAssertGreaterThan(try XCTUnwrap(Int(counter.label)), before)
        XCTAssertTrue(region.label.contains("Europe"))
        let year = app.buttons["passport.year"]
        XCTAssertTrue(year.isHittable)
        year.tap()
        XCTAssertTrue(app.buttons["All time"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["All time"].firstMatch.tap()
        XCTAssertEqual(app.state, .runningForeground)
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "Passport summary after changing lens and region"
        image.lifetime = .keepAlways
        add(image)
        BenchUI.flush(app)
        app.terminate()
    }

    func testFastScrollThroughPopulatedPassport() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The populated Passport fixture requires a disposable simulator")
        #endif
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "app-preview", additionalArguments: [
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-atlas.showLensSelector", "NO", "-wiki.asked", "1", "-oec.asked", "1", "-weather.asked", "1"
        ])
        defer { app.terminate() }
        BenchUI.tapTab(app, 1)
        let region = app.buttons["passport.region"]
        XCTAssertTrue(region.waitForExistence(timeout: 15))
        // Switch to the globe before flinging past the 102-flag stamps and continent cards.
        let pager = app.otherElements["passport.pager.map"]
        XCTAssertTrue(pager.waitForExistence(timeout: 10))
        let from = pager.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        let to = pager.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))
        for _ in 0..<2 {
            from.press(forDuration: 0.06, thenDragTo: to, withVelocity: XCUIGestureVelocity(rawValue: 540),
                       thenHoldForDuration: 0.05)
        }
        let globeShare = app.buttons["passport.share.map.2"]
        let globeDot = pager.buttons.matching(NSPredicate(
            format: "label == %@ AND value == %@", "Show card", "3 of 3")).firstMatch
        XCTAssertTrue(globeShare.isHittable)
        XCTAssertTrue(globeDot.isSelected)
        let rewind = app.buttons["Rewind your map"].firstMatch
        for _ in 0..<12 {
            if rewind.exists && rewind.isHittable { break }
            app.swipeUp(velocity: .fast)
        }
        XCTAssertTrue(rewind.isHittable)
        for _ in 0..<12 {
            if region.exists && region.isHittable && region.frame.minY >= app.navigationBars["Passport"].frame.maxY { break }
            app.swipeDown(velocity: .fast)
        }
        XCTAssertTrue(region.isHittable)
        XCTAssertTrue(globeShare.isHittable)
        let returned = XCTAttachment(screenshot: app.screenshot())
        returned.name = "Passport globe after scrolling back from Rewind"
        returned.lifetime = .keepAlways
        add(returned)
        XCTAssertTrue(globeDot.isSelected, "Scrolling the pager offscreen must preserve the globe selection")
        region.tap()
        XCTAssertTrue(app.buttons["Europe"].firstMatch.waitForExistence(timeout: 5))
    }
}
