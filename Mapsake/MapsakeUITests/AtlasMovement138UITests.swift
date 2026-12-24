import XCTest

final class AtlasMovement138UITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func orient() {
        XCUIDevice.shared.orientation = .portrait
        if ProcessInfo.processInfo.environment["MAPSAKE_TEST_ORIENTATION"] == "landscapeLeft" {
            XCUIDevice.shared.orientation = .landscapeLeft
        }
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
    }

    private func reveal(_ pin: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<4 {
            if pin.isHittable { break }
            let cluster = app.buttons["atlas.cityCluster"].firstMatch
            if cluster.exists && cluster.isHittable {
                let previousFrame = cluster.frame
                cluster.tap()
                let zoom = app.buttons["atlas.cluster.zoom"]
                if zoom.waitForExistence(timeout: 2) {
                    XCTAssertTrue(app.navigationBars["Choose a place"].exists)
                    XCTAssertTrue(zoom.isHittable)
                    capture("Crowded places offer selection and zoom", app)
                    zoom.tap()
                }
                let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    pin.isHittable || !cluster.exists || cluster.frame != previousFrame
                }, object: nil)
                XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 10), .completed,
                               "Expanding a cluster must visibly reveal or move its members")
            } else if !pin.isHittable {
                app.maps.firstMatch.pinch(withScale: 2, velocity: 3)
            } else { break }
        }
    }

    private func search(_ query: String, kind: String, id: String, in app: XCUIApplication) {
        NativeNavigation.usable(app.buttons["atlas.search"]); app.buttons["atlas.search"].tap()
        let field = app.searchFields["Search the Atlas"]
        NativeNavigation.usable(field); field.tap(); field.typeText(query)
        let result = app.buttons["atlas.search.result.place:\(kind):\(id)"]
        NativeNavigation.usable(result); result.tap()
        XCTAssertTrue(app.buttons["place.mark.visited"].waitForExistence(timeout: 15))
    }
    private func choose(_ status: String, in app: XCUIApplication) {
        let action = app.buttons["place.mark.\(status)"]
        for _ in 0..<5 where !action.isHittable { app.swipeUp() }
        NativeNavigation.usable(action); action.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in action.isSelected }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 10), .completed)
    }
    private func close(_ app: XCUIApplication) {
        app.navigationBars.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["place.mark.visited"].waitForNonExistence(timeout: 10))
    }
    private func capture(_ title: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = title; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testAirportSearchOpensStoryAndStatusCascadesToAnchorageAlaskaAndUSA() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "atlas.inlineMarking@small", additionalArguments: ["-atlas.showLensSelector", "NO"], fixtureTierOverride: "small")
        orient()
        defer { app.terminate() }
        search("ANC", kind: "airport", id: "ANC", in: app)
        choose("visited", in: app)
        capture("Airport story with inline marking", app)
        close(app)
        for (query, kind, id) in [("Anchorage", "city", "5879400"), ("Alaska", "region", "US.AK"), ("United States", "country", "US")] {
            search(query, kind: kind, id: id, in: app)
            XCTAssertTrue(app.buttons["place.mark.visited"].isSelected, query)
            choose("lived", in: app)
            choose("next", in: app)
            choose("visited", in: app)
            XCTAssertTrue(app.buttons["place.mark.next"].isSelected,
                "Viewing an existing visit must preserve the return plan")
            capture("\(kind) story supports all travel statuses", app)
            close(app)
        }
        XCTAssertTrue(app.buttons["atlas.reset"].exists, "Selecting a search result still focuses the map")
        app.buttons["atlas.granularity.cities"].tap()
        let city = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND label == %@", "atlas.city", "Anchorage")).firstMatch
        // Search the city to bring its annotation into view before tapping the actual map pin.
        search("Anchorage", kind: "city", id: "5879400", in: app); close(app)
        reveal(city, in: app)
        NativeNavigation.usable(city); city.tap()
        XCTAssertTrue(app.buttons["place.mark.visited"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["place.mark.visited"].isSelected)
        choose("lived", in: app)
        capture("City map pin opens the same editable story", app)
        close(app)
        search("ANC", kind: "airport", id: "ANC", in: app); close(app)
        let airport = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND label == %@",
            "atlas.city", "Ted Stevens Anchorage International Airport")).firstMatch
        reveal(airport, in: app)
        NativeNavigation.usable(airport); airport.tap()
        XCTAssertTrue(app.buttons["place.mark.visited"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["place.mark.visited"].isSelected)
        choose("next", in: app)
        capture("Airport map pin opens inline status actions", app)
        close(app)
        // Use an inland sibling as the camera anchor. Alaska's full extent includes ocean, and
        // the landscape map midpoint is covered by the summary tray's drag target.
        search("Fairbanks", kind: "city", id: "5861897", in: app); close(app)
        for (granularity, title) in [("regions", "Alaska"), ("countries", "United States")] {
            app.buttons["atlas.granularity.\(granularity)"].tap()
            let map = app.maps.firstMatch
            let y = map.frame.width > map.frame.height ? 0.35 : 0.5
            map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)).tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["place.mark.visited"].isSelected)
            choose("lived", in: app)
            capture("Direct \(granularity) map tap opens inline status actions", app)
            close(app)
        }
    }

    func testMovementFiltersRemainVisibleOnEveryBottomTab() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "movement.sharedFilters@small", additionalArguments: ["-labs.movement", "YES", "-atlas.showLensSelector", "NO"], fixtureTierOverride: "small")
        orient()
        defer { app.terminate() }
        NativeNavigation.usable(app.buttons["atlas.movementButton"]); app.buttons["atlas.movementButton"].tap()
        if app.navigationBars["Movement settings"].waitForExistence(timeout: 3) {
            app.navigationBars["Movement settings"].buttons["Done"].tap()
        }
        for tab in ["overview", "timeline", "map", "insights"] {
            let button = app.buttons["movement.tab.\(tab)"]
            NativeNavigation.usable(button); button.tap()
            XCTAssertTrue(button.isSelected)
            for identifier in ["movement.period", "movement.transport", "movement.moreFilters"] {
                let control = app.descendants(matching: .any)[identifier].firstMatch
                NativeNavigation.usable(control)
                XCTAssertLessThan(control.frame.midY, button.frame.minY)
            }
            app.buttons["movement.moreFilters"].tap()
            XCTAssertTrue(app.navigationBars["More filters"].waitForExistence(timeout: 10))
            let field = app.textFields["Filter places"]
            for _ in 0..<8 where !field.exists || !field.isHittable {
                if let form = app.collectionViews.allElementsBoundByIndex.first(where: { $0.isHittable }) {
                    form.swipeUp()
                } else { app.swipeUp() }
            }
            XCTAssertTrue(app.textFields["Filter places"].exists)
            NativeNavigation.usable(field)
            capture("More filters remain reachable on \(tab)", app)
            app.navigationBars["More filters"].buttons["Done"].tap()
            if tab == "map" {
                let map = app.descendants(matching: .any)["movement.map"].firstMatch
                NativeNavigation.usable(map)
                XCTAssertGreaterThanOrEqual(map.frame.height, 96,
                    "Movement must leave a useful map viewport at the selected text size")
            }
            capture("Shared Movement filters on \(tab)", app)
        }
    }
}
