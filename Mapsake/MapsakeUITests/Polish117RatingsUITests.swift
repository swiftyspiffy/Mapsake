import XCTest

final class Polish117RatingsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        #if !targetEnvironment(simulator)
        throw XCTSkip("Rating fixtures must never mutate a physical user device")
        #endif
    }

    func testQueueSavesOnlyExplicitRatingsAndAdvancesAfterSkip() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "app-preview")
        defer { app.terminate() }
        NativeNavigation.tab("Profile", in: app).tap()
        let queue = app.buttons["profile.ratings"]
        for _ in 0..<8 where !queue.isHittable { app.swipeUp() }
        NativeNavigation.usable(queue); queue.tap()
        let start = app.buttons["ratings.queue.start"]
        NativeNavigation.usable(start); XCTAssertTrue(start.isEnabled); start.tap()
        if app.buttons["draft.discard"].waitForExistence(timeout: 2) { app.buttons["draft.discard"].tap() }
        let name = app.staticTexts["rating.placeName"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        let originalName = name.label
        let star = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "3 of 5")).firstMatch
        NativeNavigation.usable(star); star.tap()
        XCTAssertTrue(app.staticTexts["60%"].waitForExistence(timeout: 10))
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "1.17 On-demand rating queue"; image.lifetime = .keepAlways; add(image)
        app.buttons["rating.save"].tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label != %@", originalName), object: name)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 15), .completed)
        let nextName = name.label
        NativeNavigation.usable(app.buttons["rating.skip"]); app.buttons["rating.skip"].tap()
        let skipped = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label != %@", nextName), object: name)
        XCTAssertEqual(XCTWaiter.wait(for: [skipped], timeout: 15), .completed)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Rate your places"].waitForExistence(timeout: 10))
    }
}
