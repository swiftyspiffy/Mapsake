import XCTest

final class Diagnostic1123UITests: XCTestCase {
    func testConstellationCanBeDismissedAndReopenedWithoutLosingInteractiveScene() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Synthetic constellation index must never replace physical-device data")
        #endif
        continueAfterFailure = false
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "constellations.lifecycle@\(BenchUI.fixtureTier)",
            additionalArguments: ["-constellationFixture", "YES"])
        let seed = app.buttons["bench.seedConstellationPreview"]
        XCTAssertTrue(seed.waitForExistence(timeout: 10) && seed.isHittable)
        seed.tap()
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        let memories = app.buttons["profile.memories"]
        for _ in 0..<6 where !memories.isHittable { app.swipeUp() }
        XCTAssertTrue(memories.isHittable)
        memories.tap()
        for iteration in 0..<3 {
            let open = app.buttons["memories.constellations"]
            XCTAssertTrue(open.waitForExistence(timeout: 10))
            open.tap()
            let scene = app.otherElements["bench.constellationScene"]
            XCTAssertTrue(scene.waitForExistence(timeout: 20))
            let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'playing'"), object: scene)
            XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 10), .completed)
            XCTAssertTrue(app.buttons["Share"].exists, "The seeded scene must contain real threads, not only an intro")
            let positions = app.buttons["Show map positions"]
            XCTAssertTrue(positions.exists)
            positions.tap()
            XCTAssertTrue(app.buttons["Show constellation"].exists)
            app.buttons["Show constellation"].tap()
            if iteration == 0 {
                let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                shot.name = "Interactive constellation after lifecycle changes"
                shot.lifetime = .keepAlways
                add(shot)
            }
            app.buttons["Close"].firstMatch.tap()
            XCTAssertTrue(scene.waitForNonExistence(timeout: 10))
        }
        XCTAssertEqual(app.state, .runningForeground)
        BenchUI.flush(app)
        app.terminate()
    }
}
