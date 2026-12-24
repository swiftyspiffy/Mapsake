import XCTest

final class Polish117PassportUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        #if !targetEnvironment(simulator)
        throw XCTSkip("Passport fixtures require a disposable simulator")
        #endif
    }
    private func capture(_ name: String, _ app: XCUIApplication) {
        let item = XCTAttachment(screenshot: app.screenshot())
        item.name = "1.17 " + name; item.lifetime = .keepAlways; add(item)
    }
    func testPassportLayoutSavePersistsAndSharePreviewUsesExactOutputDimensions() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "app-preview")
        defer { app.terminate() }
        NativeNavigation.tab("Passport", in: app).tap()
        NativeNavigation.usable(app.buttons["passport.layout.edit"]); app.buttons["passport.layout.edit"].tap()
        if app.buttons["draft.discard"].waitForExistence(timeout: 2) { app.buttons["draft.discard"].tap() }
        let mapToggle = app.switches.matching(NSPredicate(format: "label == %@", "Map")).firstMatch
        NativeNavigation.usable(mapToggle)
        NativeNavigation.setToggle(mapToggle, on: false)
        capture("Passport section layout", app)
        app.buttons["Save"].tap()
        app.terminate(); app.launch()
        XCTAssertTrue(app.staticTexts["bench.atlasReady"].waitForExistence(timeout: 180))
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 30))
        NativeNavigation.tab("Passport", in: app).tap()
        app.buttons["passport.layout.edit"].tap()
        NativeNavigation.usable(mapToggle); XCTAssertEqual(mapToggle.value as? String, "0")
        NativeNavigation.setToggle(mapToggle, on: true); app.buttons["Save"].tap()
        let share = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "passport.share.")).firstMatch
        NativeNavigation.usable(share); share.tap()
        let preview = app.images["share.exactPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 30))
        let formats = app.segmentedControls["share.format"]
        for (title, height) in [("Square", 1080), ("Portrait", 1350), ("Story", 1920)] {
            formats.buttons[title].tap()
            let expected = NativeNavigation.shareDimensions(height)
            let dimension = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: preview)
            XCTAssertEqual(XCTWaiter.wait(for: [dimension], timeout: 20), .completed)
            capture("Exact \(title) share preview", app)
        }
        app.buttons["Privacy"].tap()
        capture("Share privacy options", app)
    }
    func testGoalArchiveRepeatAndRestoreKeepHistoryAcrossRelaunch() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "app-preview")
        defer { app.terminate() }
        NativeNavigation.tab("Profile", in: app).tap()
        let goals = app.buttons["profile.goals"]
        for _ in 0..<8 where !goals.isHittable { app.swipeUp() }
        NativeNavigation.usable(goals); goals.tap()
        app.buttons["goals.create"].tap()
        if app.buttons["draft.discard"].waitForExistence(timeout: 2) { app.buttons["draft.discard"].tap() }
        let title = "A new season " + String(UUID().uuidString.prefix(6))
        let field = app.textFields["Give your goal a name"]
        NativeNavigation.usable(field); field.tap(); field.typeText(title)
        app.buttons["Save"].tap()
        let name = app.staticTexts[title]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        app.buttons["Goal actions"].firstMatch.tap(); app.buttons["Archive goal"].tap()
        XCTAssertTrue(app.staticTexts["Archive goal"].waitForExistence(timeout: 5))
        XCTAssertTrue(name.waitForNonExistence(timeout: 10))
        let lifecycle = app.segmentedControls["goals.lifecycle"]
        lifecycle.buttons["History"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Archived"].exists)
        capture("Archived goal retains its history", app)
        app.buttons["Goal actions"].firstMatch.tap(); app.buttons["Repeat goal"].tap()
        XCTAssertTrue(app.staticTexts["Repeat goal"].waitForExistence(timeout: 5))
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts.matching(identifier: title).count, 1)
        lifecycle.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["Archived"].waitForExistence(timeout: 10))
        app.buttons["Goal actions"].firstMatch.tap(); app.buttons["Restore goal"].tap()
        XCTAssertTrue(app.staticTexts["Restore goal"].waitForExistence(timeout: 5))
        XCTAssertTrue(name.waitForNonExistence(timeout: 10))
        lifecycle.buttons["Active"].tap()
        XCTAssertEqual(app.staticTexts.matching(identifier: title).count, 2)
        capture("Repeated and restored goals have separate lives", app)
        app.terminate(); app.launch()
        XCTAssertTrue(app.staticTexts["bench.atlasReady"].waitForExistence(timeout: 180))
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 30))
        NativeNavigation.tab("Profile", in: app).tap()
        for _ in 0..<8 where !goals.isHittable { app.swipeUp() }
        NativeNavigation.usable(goals); goals.tap()
        lifecycle.buttons["Active"].tap()
        XCTAssertEqual(app.staticTexts.matching(identifier: title).count, 2)
    }

    func testRecentDestinationSurvivesRelaunchAndClearingKeepsTheMap() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "app-preview")
        defer { app.terminate() }
        app.buttons["atlas.search"].tap()
        let search = app.searchFields.firstMatch
        NativeNavigation.usable(search); search.tap(); search.typeText("Kyoto")
        let result = app.buttons.containing(.staticText, identifier: "Kyoto").firstMatch
        NativeNavigation.usable(result); result.tap()
        XCTAssertTrue(app.navigationBars["Atlas Search"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["place.mark.visited"].waitForExistence(timeout: 10))
        app.navigationBars.buttons["Close"].tap()
        BenchUI.assertAtlasHasRenderedContent(app)
        app.terminate(); app.launch()
        XCTAssertTrue(app.staticTexts["bench.atlasReady"].waitForExistence(timeout: 180))
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 30))
        app.buttons["atlas.search"].tap()
        let clear = app.buttons["Clear history"]
        XCTAssertTrue(app.staticTexts["Kyoto"].waitForExistence(timeout: 10))
        capture("Recent destination retained on this device", app)
        // Earlier journeys can fill the twenty-row recent list. Its Clear action is a footer,
        // so reveal it through the list rather than assuming a one-row fixture after relaunch.
        let recentList = app.collectionViews.firstMatch
        XCTAssertTrue(recentList.waitForExistence(timeout: 10))
        for _ in 0..<15 where !clear.exists || !clear.isHittable { recentList.swipeUp() }
        NativeNavigation.usable(clear)
        clear.tap()
        recentList.swipeDown()
        XCTAssertTrue(app.staticTexts["Kyoto"].waitForNonExistence(timeout: 10))
        XCTAssertFalse(clear.exists)
        app.navigationBars["Atlas Search"].buttons["Close"].tap()
        BenchUI.assertAtlasHasRenderedContent(app)
        capture("Clearing recents keeps the travel map", app)
    }

    func testPassportCardFamiliesKeepSeparateFormatsIncludingTravelDNA() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "app-preview")
        defer { app.terminate() }
        NativeNavigation.tab("Passport", in: app).tap()
        func share(_ family: String, down: Bool = false) {
            let query = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "passport.share." + family + "."))
            for _ in 0..<20 {
                if let button = query.allElementsBoundByIndex.first(where: { $0.isHittable }) { button.tap(); return }
                if down { app.swipeDown() } else { app.swipeUp() }
            }
            XCTFail("The selected Passport card's share button must be reachable")
        }
        func format(_ title: String, height: Int) {
            let preview = app.images["share.exactPreview"]
            XCTAssertTrue(preview.waitForExistence(timeout: 30))
            app.segmentedControls["share.format"].buttons[title].tap()
            let value = NativeNavigation.shareDimensions(height)
            let rendered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: preview)
            XCTAssertEqual(XCTWaiter.wait(for: [rendered], timeout: 20), .completed)
        }
        share("map"); format("Portrait", height: 1350)
        app.buttons["Close"].tap()
        share("dna"); format("Square", height: 1080)
        capture("Selected Travel DNA card uses the exact preview", app)
        app.buttons["Close"].tap()
        share("map", down: true)
        let preview = app.images["share.exactPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 30))
        XCTAssertEqual(preview.value as? String, NativeNavigation.shareDimensions(1350))
        app.buttons["Close"].tap()
        share("dna")
        XCTAssertTrue(preview.waitForExistence(timeout: 30))
        XCTAssertEqual(preview.value as? String, NativeNavigation.shareDimensions(1080))
    }

    func testSelectedPassportCardSurvivesBackgroundAndColdRelaunch() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "app-preview")
        defer { app.terminate() }
        NativeNavigation.tab("Passport", in: app).tap()
        let pager = app.otherElements["passport.pager.map"].firstMatch
        XCTAssertTrue(pager.waitForExistence(timeout: 15))
        let second = pager.buttons.matching(NSPredicate(format: "label == %@ AND value == %@", "Show card", "2 of 3")).firstMatch
        NativeNavigation.usable(second)
        XCTAssertGreaterThanOrEqual(second.frame.width, 44)
        XCTAssertGreaterThanOrEqual(second.frame.height, 44)
        second.tap()
        let share = app.buttons["passport.share.map.1"]
        NativeNavigation.usable(share)
        capture("Selected Passport variant before leaving", app)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        app.terminate(); app.launch()
        XCTAssertTrue(app.staticTexts["bench.atlasReady"].waitForExistence(timeout: 180))
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 30))
        NativeNavigation.tab("Passport", in: app).tap()
        NativeNavigation.usable(share)
        XCTAssertTrue(second.isSelected)
        capture("The same Passport variant restored after relaunch", app)
    }

}
