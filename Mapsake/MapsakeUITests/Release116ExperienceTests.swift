import XCTest

/// Disposable simulator fixtures exercise the real new screens. Shipping first-launch and platform
/// journeys remain separate gates; these captures are labeled sample travel, never owner history.
final class Release116ExperienceTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = ProcessInfo.processInfo.environment["MAPSAKE_116_LANDSCAPE"] == "1" ? .landscapeLeft : .portrait
    }
    private func capture(_ name: String, _ app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "1.16 " + name; image.lifetime = .keepAlways; add(image)
    }

    private func reveal(_ heading: String, in app: XCUIApplication) {
        let text = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", heading)).firstMatch
        for _ in 0..<12 where !text.isHittable {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.78))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.20))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        NativeNavigation.usable(text)
        let desiredY = max(app.frame.minY + 140, app.navigationBars.firstMatch.frame.maxY + 24)
        let distance = text.frame.minY - desiredY
        if distance > 30 {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.80))
            let end = start.withOffset(CGVector(dx: 0, dy: -min(distance, app.frame.height * 0.55)))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
    }

    private func changeRatingScale(in app: XCUIApplication, restoreOriginal: Bool) {
        let settings = app.buttons["rating.criteria"]
        for _ in 0..<10 where !settings.exists || !settings.isHittable {
            (app.collectionViews.allElementsBoundByIndex.last ?? app.collectionViews.firstMatch).swipeUp()
        }
        NativeNavigation.usable(settings); settings.tap()
        let criterion = app.buttons["rating.criterion.atmosphere"]
        NativeNavigation.usable(criterion); criterion.tap()
        if restoreOriginal { app.buttons["Restore original criterion"].tap() }
        else {
            let stepper = app.steppers["rating.criterion.stars"]
            XCTAssertTrue(stepper.waitForExistence(timeout: 10))
            stepper.buttons["rating.criterion.stars-Increment"].tap()
        }
        app.buttons["Done"].tap()
        app.buttons["rating.criteria.save"].tap()
        XCTAssertTrue(app.navigationBars["Rate this place"].waitForExistence(timeout: 10))
        // Return the real Form to its header rather than relying on a stale scroll offset.
        let empty = app.staticTexts["How did it feel?"], average = app.staticTexts["80%"]
        for _ in 0..<7 {
            if (empty.exists && empty.isHittable) || (average.exists && average.isHittable) { break }
            (app.collectionViews.allElementsBoundByIndex.last ?? app.collectionViews.firstMatch).swipeDown()
        }
    }

    func testGoalsMemoriesInventoryAndRatings() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "app-preview", additionalArguments: ["-atlas.showLensSelector", "NO"])
        XCTAssertFalse(app.buttons["atlas.lens.visited"].exists)
        capture("Atlas combined", app)
        NativeNavigation.tab("Profile", in: app).tap()
        let goals = app.buttons["profile.goals"]
        for _ in 0..<5 where !goals.isHittable { app.swipeUp() }
        NativeNavigation.usable(goals)
        capture("Profile", app)
        goals.tap()
        let create = app.buttons["goals.create"]
        NativeNavigation.usable(create); create.tap()
        let name = app.textFields["Give your goal a name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10)); name.tap(); name.typeText("A year of discovery")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["A year of discovery"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Make room for what’s next"].exists)
        XCTAssertFalse(app.staticTexts["Small intentions. A world of possibilities."].exists)
        capture("Goals", app)
        NativeNavigation.back(from: "Goals", in: app)
        let memories = app.buttons["profile.memories"]
        NativeNavigation.usable(memories); memories.tap()
        XCTAssertTrue(app.buttons["memories.travelGames"].waitForExistence(timeout: 10))
        capture("Memories", app)
        app.buttons["memories.travelGames"].tap()
        XCTAssertTrue(app.navigationBars["Travel Games"].waitForExistence(timeout: 15))
        NativeNavigation.back(from: "Travel Games", in: app)
        app.buttons["Close"].tap()
        let inventory = app.buttons["profile.inventory.country"]
        for _ in 0..<6 where !inventory.isHittable { app.swipeUp() }
        NativeNavigation.usable(inventory); inventory.tap()
        if app.buttons["Not now"].waitForExistence(timeout: 3) { app.buttons["Not now"].tap() }
        let search = app.searchFields["Search places"]
        XCTAssertTrue(search.waitForExistence(timeout: 10)); search.tap(); search.typeText("France"); search.typeText(XCUIKeyboardKey.return.rawValue)
        let france = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR identifier BEGINSWITH %@",
            "places.country.FR", "places.country.FR-"
        )).firstMatch
        NativeNavigation.usable(france); france.tap()
        let rating = app.buttons["place.rating"]
        NativeNavigation.usable(rating); rating.tap()
        XCTAssertTrue(app.navigationBars["Rate this place"].waitForExistence(timeout: 10))
        let stars = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "4 of 5"))
        XCTAssertGreaterThan(stars.count, 0); stars.firstMatch.tap()
        capture("Place ratings", app)
        app.buttons["rating.save"].tap()
        XCTAssertTrue(app.navigationBars["Rate this place"].waitForNonExistence(timeout: 10))
        rating.tap()
        XCTAssertTrue(app.staticTexts["80%"].waitForExistence(timeout: 10))
        changeRatingScale(in: app, restoreOriginal: false)
        XCTAssertTrue(app.staticTexts["How did it feel?"].waitForExistence(timeout: 10))
        let sixStarScore = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "3 of 6")).firstMatch
        NativeNavigation.usable(sixStarScore); sixStarScore.tap()
        app.buttons["rating.save"].tap()
        rating.tap()
        XCTAssertTrue(app.staticTexts["50%"].waitForExistence(timeout: 10))
        changeRatingScale(in: app, restoreOriginal: true)
        XCTAssertTrue(app.staticTexts["80%"].waitForExistence(timeout: 10))
        capture("Recovered original rating after scale change", app)
        app.buttons["rating.save"].tap()
        rating.tap()
        XCTAssertTrue(app.staticTexts["80%"].waitForExistence(timeout: 10))
        app.buttons["Cancel"].tap()
        // A cold launch also proves the recovered scores and goal are durable, and starts the
        // Passport journey outside the nested search/place/rating presentation stack.
        app.terminate(); app.launch()
        XCTAssertTrue(app.staticTexts["bench.atlasReady"].waitForExistence(timeout: 180))
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 30))
        NativeNavigation.tab("Passport", in: app).tap()
        reveal("A year of discovery", in: app)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "A year of discovery")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Your goals"].exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "A year of discovery")).firstMatch.exists)
        capture("Passport goals", app)
        reveal("Your ratings", in: app)
        XCTAssertTrue(app.staticTexts["Your ratings"].exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Overall experience")).firstMatch.exists)
        capture("Passport ratings", app)
        let share = app.buttons["passport.share.stats.aggregate"]
        if !share.exists {
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "Personal Passport share actions"; hierarchy.lifetime = .keepAlways; add(hierarchy)
        }
        XCTAssertTrue(share.waitForExistence(timeout: 10), "The ratings card must expose an accessible share action")
        NativeNavigation.usable(share)
        share.tap()
        let copy = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Copy")).firstMatch
        NativeNavigation.usable(copy)
        capture("Shareable rating card", app)
        copy.tap()
        XCTAssertTrue(app.staticTexts["Copied to clipboard"].waitForExistence(timeout: 10))
        app.terminate()
    }

    func testPassportAndControls() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "app-preview", additionalArguments: ["-atlas.showLensSelector", "NO"])
        NativeNavigation.tab("Passport", in: app).tap()
        XCTAssertTrue(app.navigationBars["Passport"].waitForExistence(timeout: 10))
        capture("Passport", app)
        // A command-line UserDefaults override is immutable for that process. Relaunch without
        // it before testing an editable preference and its synchronized persisted value.
        app.terminate()
        if let index = app.launchArguments.firstIndex(of: "-atlas.showLensSelector") {
            app.launchArguments.removeSubrange(index...index + 1)
        }
        app.launch()
        XCTAssertTrue(app.staticTexts["bench.atlasReady"].waitForExistence(timeout: 180))
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 30))
        NativeNavigation.tab("Profile", in: app).tap()
        NativeNavigation.profileSettings(in: app).tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Customize")).firstMatch.tap()
        let controls = app.buttons["settings.controls"]
        NativeNavigation.usable(controls); controls.tap()
        let toggle = app.switches["settings.controls.lenses"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10)); XCTAssertEqual(toggle.value as? String, "0")
        // SwiftUI exposes both the full row and the trailing UISwitch as switches.
        // Tap the visible switch instead of the inert center of its label row.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed)
        capture("Controls", app)
        let criteria = app.buttons["settings.controls.ratingCriteria"]
        NativeNavigation.usable(criteria); criteria.tap()
        XCTAssertTrue(app.navigationBars["Rating criteria"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Atmosphere")).firstMatch.exists)
        capture("Rating criteria", app)
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Atmosphere")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Edit criterion"].waitForExistence(timeout: 10))
        let name = app.textFields["Criterion name"]
        XCTAssertTrue(name.exists)
        app.buttons["Restore original criterion"].tap()
        capture("Criterion editor", app)
        app.buttons["Done"].tap()
        app.buttons["rating.criteria.save"].tap()
        XCTAssertTrue(app.navigationBars["Controls"].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["bench.atlasReady"].waitForExistence(timeout: 180))
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 30))
        XCTAssertTrue(app.buttons["atlas.lens.visited"].waitForExistence(timeout: 10))
        app.terminate()
    }
}
