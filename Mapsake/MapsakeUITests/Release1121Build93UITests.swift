import XCTest

final class Release1121Build93UITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testPassportHeatmapsDoNotReaggregateWhileScrolling() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "passport.heatmapCaching@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 1)
        let title = app.staticTexts["Photos by country"].firstMatch
        // Stop querying the full accessibility tree once the card is visible. A `where` loop
        // kept taking redundant XCTest snapshots, adding test-driver work to the app's window.
        for _ in 0..<12 {
            if title.exists && title.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(title.isHittable)
        let counter = app.staticTexts["bench.dataMapPresentationCount"]
        XCTAssertTrue(counter.exists)
        XCTAssertNotEqual(counter.label, "0")
        let before = counter.label
        capture(app, "Photos by country after initial presentation")
        for _ in 0..<3 {
            app.swipeDown()
            app.swipeUp()
        }
        XCTAssertEqual(counter.label, before, "Scrolling must not read/aggregate all records again")
        XCTAssertEqual(app.state, .runningForeground)
        capture(app, "Passport heatmap after repeated scrolling")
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
