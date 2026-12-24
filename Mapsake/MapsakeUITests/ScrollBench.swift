//
//  ScrollBench.swift
//  MapsakeUITests
//
//  Tab cycling plus grid/pager scrolling: exercises every tab's first render (tabs.cycle, and
//  the fold step also derives memory.tabCycle's peak resident from the same snapshot), the
//  achievements grid fling, and the passport card pager swipes. Tabs are addressed by index
//  (Atlas, Passport, Achievements, Friends, Profile) so no localized labels are involved.
//

import XCTest

final class ScrollBench: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func tapTab(_ app: XCUIApplication, _ index: Int) {
        let tabBar = app.tabBars.firstMatch
        guard tabBar.waitForExistence(timeout: 10) else {
            XCTFail("tab bar not found"); return
        }
        let button = tabBar.buttons.element(boundBy: index)
        if button.exists { button.tap() }
    }

    private func assertInlineTitle(
        _ title: String, tab index: Int, alignedWith buttonLabel: String,
        in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) {
        tapTab(app, index)
        let navigationBar = app.navigationBars[title]
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 5), file: file, line: line)
        let titleText = navigationBar.staticTexts[title]
        let toolbarButton = navigationBar.buttons[buttonLabel]
        XCTAssertTrue(titleText.waitForExistence(timeout: 2), file: file, line: line)
        XCTAssertTrue(toolbarButton.waitForExistence(timeout: 2), file: file, line: line)
        XCTAssertEqual(
            titleText.frame.midX, app.windows.firstMatch.frame.midX, accuracy: 2,
            "\(title) is not centered", file: file, line: line)
        XCTAssertEqual(
            titleText.frame.midY, toolbarButton.frame.midY, accuracy: 2,
            "\(title) is not aligned with its toolbar buttons", file: file, line: line)
    }

    func test_tabs_cycle() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "tabs.cycle@\(BenchUI.fixtureTier)")
        assertInlineTitle("Passport", tab: 1, alignedWith: "Trips", in: app)
        assertInlineTitle("Friends", tab: 3, alignedWith: "Manage friends", in: app)
        assertInlineTitle("Profile", tab: 4, alignedWith: "Tools", in: app)
        BenchUI.flushAndResume(app)   // pre-gesture snapshot: launch hitches subtract out
        for _ in 0..<2 {
            for index in [1, 2, 3, 4, 0] {
                tapTab(app, index)
                Thread.sleep(forTimeInterval: 0.6)   // let the tab settle so hitches attribute per surface
            }
        }
        BenchUI.flush(app)
        app.terminate()
    }

    func test_achievements_scroll() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "achievements.scroll@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)   // pre-gesture snapshot: launch hitches subtract out
        tapTab(app, 2)
        Thread.sleep(forTimeInterval: 1.0)
        let window = app.windows.firstMatch
        for _ in 0..<4 { window.swipeUp(velocity: .fast) }
        for _ in 0..<2 { window.swipeDown(velocity: .fast) }
        BenchUI.flush(app)
        app.terminate()
    }

    func test_passport_pager() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "passport.pager@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)   // pre-gesture snapshot: launch hitches subtract out
        tapTab(app, 1)
        Thread.sleep(forTimeInterval: 1.0)
        let window = app.windows.firstMatch
        for _ in 0..<3 {
            window.swipeLeft()
            window.swipeRight()
            window.swipeUp()
            window.swipeDown()
        }
        BenchUI.flush(app)
        // Passport's large set of async card metrics can take longer than the shared one-second
        // flush grace period to persist on a loaded Simulator. Do not terminate mid-write or the
        // permanent settle/baseline/post contract loses its final snapshot.
        Thread.sleep(forTimeInterval: 2.0)
        app.terminate()
    }
}
