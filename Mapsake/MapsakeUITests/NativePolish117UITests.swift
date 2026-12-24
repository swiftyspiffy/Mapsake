import XCTest

#if targetEnvironment(macCatalyst)
import Darwin
/// Real Release editing, only in the owner's dedicated signed-out synthetic-data account.
final class NativePolish117UITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        #if !RELEASE_LAUNCH_TEST
        throw XCTSkip("Dedicated Release native lane only")
        #else
        guard ProcessInfo.processInfo.environment["MAPSAKE_DISPOSABLE_MAC_TEST_ACCOUNT"] == "1",
              getuid() == 502 else {
            throw XCTSkip("Requires the dedicated signed-out test account")
        }
        #endif
    }
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-theme.mode", ProcessInfo.processInfo.environment["MAPSAKE_TEST_THEME"] ?? "light"]
        app.launch(); ready(app)
        return app
    }
    private func ready(_ app: XCUIApplication) {
        let explore = app.buttons["Explore Mapsake first"]
        if explore.waitForExistence(timeout: 3) { explore.click() }
        if app.buttons["Skip"].waitForExistence(timeout: 2) { app.buttons["Skip"].click() }
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 45))
        if app.buttons["whatsNew.continue"].exists { app.buttons["whatsNew.continue"].click() }
        NativeNavigation.usable(NativeNavigation.tab("Profile", in: app))
    }
    private func reveal(_ item: XCUIElement, _ app: XCUIApplication) {
        // Earlier native journeys retain synthetic goals; their footer can be far below the fold.
        for _ in 0..<60 where !item.isHittable { app.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -360) }
        NativeNavigation.usable(item)
    }
    private func goals(_ app: XCUIApplication) {
        NativeNavigation.tab("Profile", in: app).click()
        let entry = app.buttons["profile.goals"]
        reveal(entry, app); entry.click()
        reveal(app.buttons["goals.create"], app)
    }
    private func capture(_ title: String, _ app: XCUIApplication) {
        let item = XCTAttachment(screenshot: app.screenshot())
        item.name = "1.17 Native " + title; item.lifetime = .keepAlways; add(item)
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = title + " hierarchy"; hierarchy.lifetime = .keepAlways; add(hierarchy)
    }
    func testNativeAtlasPlaceActionsAndSharedMovementFilters() {
        let app = XCUIApplication()
        app.launchArguments = ["-labs.movement", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-theme.mode", ProcessInfo.processInfo.environment["MAPSAKE_TEST_THEME"] ?? "light"]
        app.launch(); ready(app)
        defer { app.terminate() }
        NativeNavigation.tab("Atlas", in: app).click()
        for (query, kind, id) in [("ANC", "airport", "ANC"), ("Anchorage", "city", "5879400"),
                                  ("Alaska", "region", "US.AK"), ("United States", "country", "US")] {
            app.buttons["atlas.search"].click()
            let search = app.searchFields.firstMatch
            NativeNavigation.usable(search); search.click(); search.typeText(query)
            let result = app.buttons["atlas.search.result.place:\(kind):\(id)"]
            NativeNavigation.usable(result); result.click()
            if app.buttons["Not now"].waitForExistence(timeout: 2) { app.buttons["Not now"].click() }
            let visited = app.buttons["place.mark.visited"]
            reveal(visited, app)
            if kind != "airport" { XCTAssertTrue(visited.isSelected, "Airport marking must reach \(kind)") }
            visited.click()
            XCTAssertTrue(visited.isSelected)
            for status in ["lived", "next"] {
                let action = app.buttons["place.mark.\(status)"]
                NativeNavigation.usable(action); action.click(); XCTAssertTrue(action.isSelected)
            }
            capture("Inline \(kind) actions and hierarchy", app)
            app.navigationBars.buttons["Close"].click()
        }
        let movement = app.buttons["atlas.movementButton"]
        NativeNavigation.usable(movement); movement.click()
        for tab in ["overview", "timeline", "map", "insights"] {
            let button = app.buttons["movement.tab.\(tab)"]
            NativeNavigation.usable(button); button.click(); XCTAssertTrue(button.isSelected)
            for id in ["movement.period", "movement.transport", "movement.moreFilters"] {
                let control = app.descendants(matching: .any)[id].firstMatch
                NativeNavigation.usable(control)
                XCTAssertLessThan(control.frame.midY, button.frame.minY)
            }
            capture("Native shared Movement filters on \(tab)", app)
        }
    }

    func testNativeGoalDraftRecoveryAndGuardedUndo() {
        let app = launch(); defer { app.terminate() }
        let title = "Recovery " + String(UUID().uuidString.prefix(8))
        goals(app); app.buttons["goals.create"].click()
        if app.buttons["draft.discard"].waitForExistence(timeout: 2) { app.buttons["draft.discard"].click() }
        let name = app.textFields["Give your goal a name"]
        NativeNavigation.usable(name); name.click(); name.typeText(title)
        app.windows.buttons["Cancel"].firstMatch.click()
        NativeNavigation.usable(app.buttons["goals.create"])
        app.terminate(); app.launch(); ready(app)
        goals(app); app.buttons["goals.create"].click()
        let review = app.buttons["draft.resume"]
        NativeNavigation.usable(review); capture("Recover goal after cold launch", app); review.click()
        NativeNavigation.usable(name); XCTAssertEqual(name.value as? String, title)
        capture("Review recovered goal before Save", app)
        app.windows.buttons["Save"].firstMatch.click()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5))
        let undo = app.buttons["changes.undo"]
        NativeNavigation.usable(undo)
        capture("Saved goal with local save status and Undo", app)
        undo.click()
        XCTAssertTrue(app.staticTexts[title].waitForNonExistence(timeout: 10))
        capture("Undo restored the prior goal list", app)
    }
    func testNativeRatingSaveAndUndoStayAvailableInsideAtlasSearch() {
        let app = launch(); defer { app.terminate() }
        NativeNavigation.tab("Atlas", in: app).click()
        // Exercise the existing Add search and its rating Save/Undo boundary.
        let add = app.buttons["atlas.pickPlace"]
        NativeNavigation.usable(add); add.click()
        let placeSearch = app.buttons["atlas.searchPlace"]
        NativeNavigation.usable(placeSearch); placeSearch.click()
        let search = app.searchFields.firstMatch
        NativeNavigation.usable(search); search.click(); search.typeText("Kyoto")
        let result = app.buttons.containing(.staticText, identifier: "Kyoto").firstMatch
        NativeNavigation.usable(result); result.click()
        let rate = app.buttons["place.rating"]
        NativeNavigation.usable(rate); rate.click()
        if app.buttons["draft.discard"].waitForExistence(timeout: 2) { app.buttons["draft.discard"].click() }
        let three = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "3 of 5")).firstMatch
        NativeNavigation.usable(three)
        let choice = three.isSelected
            ? app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "4 of 5")).firstMatch : three
        XCTAssertFalse(choice.isSelected)
        choice.click()
        capture("Native rating before explicit Save", app)
        app.buttons["rating.save"].click()
        capture("Rating saved with search still open", app)
        let undoButtons = app.buttons.matching(identifier: "changes.undo")
        let visibleUndo = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            undoButtons.allElementsBoundByIndex.contains { $0.isHittable }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [visibleUndo], timeout: 5), .completed,
                       "Rating Undo must be usable in the foreground search sheet")
        guard let undo = undoButtons.allElementsBoundByIndex.first(where: { $0.isHittable }) else {
            capture("Missing foreground rating Undo", app); return
        }
        NativeNavigation.usable(undo)
        capture("Rating Undo in the foreground search flow", app)
        undo.click()
        NativeNavigation.usable(rate); rate.click()
        NativeNavigation.usable(choice)
        XCTAssertFalse(choice.isSelected, "Undo must restore the preceding private rating")
        app.windows.buttons["Cancel"].firstMatch.click()
    }
    func testNativePassportLayoutPersistsAndSharesExactFormats() {
        let app = launch(); defer { app.terminate() }
        NativeNavigation.tab("Passport", in: app).click()
        let edit = app.buttons["passport.layout.edit"]
        NativeNavigation.usable(edit); edit.click()
        let recovery = app.navigationBars["Recover your edits"]
        if recovery.waitForExistence(timeout: 2) {
            // An interrupted prior test can leave a long recovery summary. Its actions
            // are virtualized below the fold; discard that fixture through the real UI.
            let discard = app.buttons["draft.discard"]
            let list = app.sheets.collectionViews.allElementsBoundByIndex.last ?? app.sheets.collectionViews.firstMatch
            for _ in 0..<20 where !discard.exists || !discard.isHittable {
                list.scroll(byDeltaX: 0, deltaY: -180)
            }
            NativeNavigation.usable(discard); discard.click()
            XCTAssertTrue(recovery.waitForNonExistence(timeout: 15))
        }
        let map = app.switches.matching(NSPredicate(format: "label == %@", "Map")).firstMatch
        NativeNavigation.usable(map)
        let original = map.value as? String
        XCTAssertTrue(original == "0" || original == "1")
        NativeNavigation.setToggle(map, on: original != "1"); app.windows.buttons["Save"].firstMatch.click()
        XCTAssertTrue(app.navigationBars["Edit Passport layout"].waitForNonExistence(timeout: 15),
                      "Save must finish and close the editor before terminating the app")
        app.terminate(); app.launch(); ready(app)
        NativeNavigation.tab("Passport", in: app).click()
        NativeNavigation.usable(edit); edit.click()
        NativeNavigation.usable(map)
        XCTAssertEqual(map.value as? String, original == "1" ? "0" : "1")
        capture("Private Passport layout survives native relaunch", app)
        NativeNavigation.setToggle(map, on: original == "1"); app.windows.buttons["Save"].firstMatch.click()
        XCTAssertTrue(app.navigationBars["Edit Passport layout"].waitForNonExistence(timeout: 15),
                      "Restoring the layout must finish before opening its share preview")
        let shares = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "passport.share."))
        var visibleShare: XCUIElement?
        for _ in 0..<16 {
            // Lazy card order can change while scrolling. Choose a real visible control below
            // the navigation bar; a clipped button may still report itself as hittable on Mac.
            let top = app.navigationBars["Passport"].frame.maxY + 8
            let bottom = app.windows.firstMatch.frame.maxY - 20
            visibleShare = shares.allElementsBoundByIndex.first {
                $0.isHittable && $0.frame.minY > top && $0.frame.maxY < bottom
            }
            if visibleShare != nil { break }
            app.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -180)
        }
        guard let share = visibleShare else {
            capture("Missing fully visible native share control", app)
            XCTFail("A share control must be fully visible below the toolbar"); return
        }
        NativeNavigation.usable(share); capture("Native share control below toolbar", app); share.click()
        let preview = app.images["share.exactPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 30))
        let formats = app.segmentedControls["share.format"]
        for (title, height) in [("Square", 1080), ("Portrait", 1350), ("Story", 1920)] {
            formats.buttons[title].click()
            let expected = NativeNavigation.shareDimensions(height)
            let dimension = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: preview)
            XCTAssertEqual(XCTWaiter.wait(for: [dimension], timeout: 20), .completed)
            capture("Native exact \(title) share preview", app)
        }
        app.buttons["Close"].firstMatch.click()
    }

}
#endif
