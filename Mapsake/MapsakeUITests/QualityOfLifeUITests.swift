//
//  QualityOfLifeUITests.swift
//  MapsakeUITests
//
//  Reachability, review gating, search, and precise-state coverage for 1.11.12.
//

import XCTest

final class QualityOfLifeUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func test_dataSafetyToolsAreReachableAndBulkEditRequiresReview() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "qualityOfLife.dataTools@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        openSettings(in: app)
        openSettingsCategory("settings.category.data", title: "Your data", in: app)

        tapSettingsRow("settings.dataHealth", in: app)
        XCTAssertTrue(app.navigationBars["Data Health"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Integrity check"].waitForExistence(timeout: 15))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        tapSettingsRow("settings.provenance", in: app)
        XCTAssertTrue(app.navigationBars["Sources & duplicates"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Review likely duplicates"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        tapSettingsRow("settings.bulkEdit", in: app)
        XCTAssertTrue(app.navigationBars["Bulk edit places"].waitForExistence(timeout: 10))
        let review = app.buttons["Review bulk edit"]
        XCTAssertTrue(review.waitForExistence(timeout: 10))
        XCTAssertFalse(review.isEnabled, "No bulk mutation may bypass selection and review")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        tapSettingsRow("settings.changeHistory", in: app)
        XCTAssertTrue(app.navigationBars["Change History"].waitForExistence(timeout: 10))

        BenchUI.flush(app)
        app.terminate()
    }

    func test_settingsSearchAndAccessibilityControlsUseConsistentRows() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "qualityOfLife.settingsSearch@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        openSettings(in: app)

        let search = app.searchFields["Search Settings"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("motion")
        XCTAssertTrue(app.buttons["Accessibility & Motion"].waitForExistence(timeout: 10))
        app.buttons["Accessibility & Motion"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Accessibility & Motion"].waitForExistence(timeout: 10))
        for label in ["Map animation", "Celebrations and confetti", "Haptics",
                      "Photo Route motion", "Higher contrast",
                      "Larger controls", "Compact text density"] {
            let control = app.switches[label]
            for _ in 0..<6 where !control.isHittable { app.swipeUp() }
            XCTAssertTrue(control.waitForExistence(timeout: 10), "Missing \(label)")
            XCTAssertTrue(control.isHittable, "Inaccessible \(label)")
        }

        BenchUI.flush(app)
        app.terminate()
    }

    func test_globalSearchFindsPlacesPhotosParksGamesSettingsAndActions() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "qualityOfLife.globalSearch@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)

        XCTAssertFalse(
            app.buttons["globalSearch.open"].firstMatch.isHittable,
            "Global search must not add an unexplained floating control to Atlas")
        let mapMode = app.buttons["atlas.filters"]
        XCTAssertTrue(mapMode.waitForExistence(timeout: 10))
        mapMode.tap()
        XCTAssertFalse(
            app.buttons["Customize Photo Routes"].waitForExistence(timeout: 2),
            "Photo Route customization belongs in Settings, not the Atlas map menu")
        NativeNavigation.closeAtlasFilters(in: app)
        BenchUI.tapTab(app, 4)
        let button = app.buttons["globalSearch.open"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 20))
        XCTAssertTrue(button.isHittable, "Profile must own the global search button")
        button.tap()
        XCTAssertTrue(app.navigationBars["Search Mapsake"].waitForExistence(timeout: 10))
        let search = app.searchFields["Places, trips, settings, and actions"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("Berlin")
        XCTAssertTrue(app.staticTexts["Berlin"].firstMatch.waitForExistence(timeout: 10))
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6))
        search.typeText("Yellowstone")
        XCTAssertTrue(app.staticTexts["Yellowstone National Park"].firstMatch.waitForExistence(timeout: 10))
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 11))
        search.typeText("Pin the Photo")
        XCTAssertTrue(app.staticTexts["Pin the Photo"].firstMatch.waitForExistence(timeout: 10))
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 13))
        search.typeText("View photos")
        XCTAssertTrue(app.staticTexts["View photos"].firstMatch.waitForExistence(timeout: 10))

        BenchUI.flush(app)
        app.terminate()
    }

    func test_settingsHomeUsesFourOrganizedCategories() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "qualityOfLife.settingsCategories@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        openSettings(in: app)

        let expected = [
            ("settings.category.customize", "Customize", "Personalize Mapsake's appearance"),
            ("settings.category.security", "Security", "Protect Mapsake, exports"),
            ("settings.category.data", "Your data", "Review data health, imports"),
            ("settings.category.support", "Support", "Send feedback, rate Mapsake"),
        ]
        for (identifier, _, description) in expected {
            let row = app.buttons[identifier]
            XCTAssertTrue(row.waitForExistence(timeout: 10), "Missing organized Settings category \(identifier)")
            XCTAssertTrue(row.isHittable)
            XCTAssertTrue(row.label.contains(description),
                          "Each condensed category needs a useful visible description")
        }
        XCTAssertFalse(app.buttons["settings.photoRoutes.open"].exists)
        XCTAssertFalse(app.buttons["settings.dataHealth"].exists)
        XCTAssertFalse(app.buttons["Feedback"].exists)

        for (identifier, title, _) in expected {
            openSettingsCategory(identifier, title: title, in: app)
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
            app.navigationBars[title].buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        }

        BenchUI.flush(app)
        app.terminate()
    }

    func test_backgroundImportProgressIsDirectlyConfigurable() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "settings.importLiveActivity@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        openSettings(in: app)
        openSettingsCategory("settings.category.customize", title: "Customize", in: app)

        tapSettingsRow("settings.destination.features", in: app)
        XCTAssertTrue(app.navigationBars["Features"].waitForExistence(timeout: 10))

        let progress = app.switches["Background import progress"]
        // List materializes this lower section only after scrolling it into view.
        for _ in 0..<6 {
            if progress.exists, progress.frame.minY >= 120,
               progress.frame.maxY <= app.frame.maxY - 100 {
                break
            }
            app.swipeUp()
        }
        XCTAssertTrue(progress.waitForExistence(timeout: 10))
        XCTAssertTrue(progress.isHittable)
        XCTAssertLessThanOrEqual(
            progress.frame.maxY, app.frame.maxY - 100,
            "Background import progress must scroll clear of the tab bar")
        func isOn(_ element: XCUIElement) -> Bool {
            if let number = element.value as? NSNumber { return number.boolValue }
            guard let value = element.value as? String else { return false }
            return value == "1" || value.caseInsensitiveCompare("true") == .orderedSame
        }
        let initialValue = isOn(progress)
        let control = progress.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        control.tap()
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(
                    predicate: NSPredicate { _, _ in isOn(progress) != initialValue }, object: progress)],
                timeout: 5),
            .completed)
        control.tap()
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(
                    predicate: NSPredicate { _, _ in isOn(progress) == initialValue }, object: progress)],
                timeout: 5),
            .completed)

        BenchUI.flush(app)
        app.terminate()
    }

    func test_profileToolsListOnlyFlightDistanceAndMapRadius() {
        let app = XCUIApplication()
        BenchUI.launch(
            app, scenario: "profile.tools@\(BenchUI.fixtureTier)",
            additionalArguments: [
                "-wiki.asked", "YES", "-oec.asked", "YES", "-weather.asked", "YES",
            ],
            waitForAtlas: false)
        BenchUI.tapTab(app, 4)

        let edit = app.buttons["profile.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 20))
        XCTAssertTrue(edit.isHittable, "Edit profile must remain directly reachable under the name")

        let tools = app.buttons["profile.tools"]
        XCTAssertTrue(tools.waitForExistence(timeout: 10))
        XCTAssertTrue(tools.isHittable)

        // Emit the settle and baseline members before exercising the complete Tools journey.
        // Without this checkpoint the strict UI fold only sees the final background snapshot,
        // so a passing destination test cannot satisfy the benchmark's measurement contract.
        BenchUI.flushAndResume(app)

        tools.tap()
        XCTAssertTrue(app.navigationBars["Tools"].waitForExistence(timeout: 10))

        let expected: [(id: String, title: String)] = [
            ("flight-distance-calculator", "Flight Distance"),
            ("map-radius-calculator", "Map Radius"),
        ]

        XCTAssertFalse(app.buttons["tools.photo-map-maker"].exists)
        XCTAssertFalse(app.buttons["tools.photo-location-finder"].exists)
        XCTAssertFalse(app.buttons["tools.states-counties-visited-map"].exists)

        // Exercise both catalog destinations twice so navigation restoration remains covered.
        for cycle in 0..<2 {
            for tool in expected {
                openNativeTool(tool.id, expectedTitle: tool.title, in: app, cycle: cycle)
                dismissNativeTool(tool.id, expectedTitle: tool.title, in: app)
            }
        }

        BenchUI.flush(app)
        app.terminate()
    }

    func test_flightTimeZonesAndArrivalPlannerRemainUsableAcrossMapModes() {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        BenchUI.launch(app, scenario: "profile.flightTimeZones@\(BenchUI.fixtureTier)",
                       additionalArguments: ["-wiki.asked", "YES", "-oec.asked", "YES", "-weather.asked", "YES"],
                       waitForAtlas: false)
        BenchUI.tapTab(app, 4)
        let tools = app.buttons["profile.tools"]
        XCTAssertTrue(tools.waitForExistence(timeout: 20))
        BenchUI.flushAndResume(app)
        tools.tap()
        let flight = app.buttons["tools.flight-distance-calculator"]
        XCTAssertTrue(flight.waitForExistence(timeout: 10))
        flight.tap()
        let zones = app.switches["tools.flight.timeZones"]
        XCTAssertTrue(zones.waitForExistence(timeout: 10))
        XCTAssertTrue(zones.isHittable)
        // The accessibility wrapper spans the label and switch; operate the switch track.
        zones.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(zones.value as? String, "1")
        let search = app.textFields["tools.flight.airportSearch"]
        for airport in ["SEA", "NRT"] {
            for _ in 0..<5 where !search.isHittable { app.swipeUp() }
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            search.tap()
            search.typeText(airport)
            let add = app.buttons["tools.flight.add.\(airport)"]
            XCTAssertTrue(add.waitForExistence(timeout: 10))
            add.tap()
        }
        let open = app.buttons["tools.flight.openMap"]
        for _ in 0..<6 where !open.isHittable {
            // Scroll inside list content, not from the sheet's grabber or embedded map.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.42))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(
                    withNormalizedOffset: CGVector(dx: 0.9, dy: 0.70)))
        }
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        XCTAssertTrue(app.navigationBars["Atlas Flight Route"].waitForExistence(timeout: 10))
        let modes = app.segmentedControls.firstMatch
        for _ in 0..<2 {
            modes.buttons["2D Map"].tap()
            modes.buttons["Globe"].tap()
            XCTAssertEqual(app.state, .runningForeground)
        }
        let evidence = XCTAttachment(screenshot: app.screenshot())
        evidence.name = "Flight route and time zones"
        evidence.lifetime = .keepAlways
        add(evidence)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in app.frame.width > app.frame.height }, object: nil
        )], timeout: 10), .completed)
        XCTAssertTrue(modes.buttons["2D Map"].waitForExistence(timeout: 10))
        modes.buttons["2D Map"].tap()
        let landscape = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        landscape.name = "Flight route landscape"
        landscape.lifetime = .keepAlways
        add(landscape)
        XCUIDevice.shared.orientation = .portrait
        app.navigationBars["Atlas Flight Route"].buttons.element(boundBy: 0).tap()
        let originClock = app.staticTexts["tools.flight.clock.SEA"]
        let destinationClock = app.staticTexts["tools.flight.clock.NRT"]
        for _ in 0..<10 where !destinationClock.isHittable { app.swipeUp() }
        XCTAssertTrue(originClock.exists)
        XCTAssertTrue(destinationClock.exists)
        XCTAssertNotEqual(originClock.label, destinationClock.label,
                          "Clock labels must honor each airport's zone, not the device's zone")
        let arrival = app.descendants(matching: .any)["tools.flight.arrival"].firstMatch
        for _ in 0..<10 where !arrival.isHittable { app.swipeUp() }
        XCTAssertTrue(arrival.waitForExistence(timeout: 10))
        XCTAssertTrue(arrival.isHittable)
        XCTAssertTrue(app.descendants(matching: .any)["tools.flight.duration"].exists)
        let planner = XCTAttachment(screenshot: app.screenshot())
        planner.name = "Flight arrival planner"
        planner.lifetime = .keepAlways
        add(planner)
        BenchUI.flush(app)
        app.terminate()
    }

    func test_lastSelectedTabRestoresAcrossAColdProcessLaunch() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "qualityOfLife.continuitySeed@\(BenchUI.fixtureTier)")
        BenchUI.tapTab(app, 3)
        XCTAssertTrue(app.navigationBars["Friends"].waitForExistence(timeout: 15))
        app.terminate()

        let resumed = XCUIApplication()
        BenchUI.launch(
            resumed, scenario: "qualityOfLife.continuityRestore@\(BenchUI.fixtureTier)",
            initialTab: nil, waitForAtlas: false)
        XCTAssertTrue(
            resumed.navigationBars["Friends"].waitForExistence(timeout: 20),
            "A normal cold-process launch should resume the user's last selected tab")
        resumed.terminate()
    }

    private func openSettings(in app: XCUIApplication) {
        BenchUI.tapTab(app, 4)
        let settings = NativeNavigation.profileSettings(in: app)
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 15))
    }

    private func openNativeTool(
        _ identifier: String, expectedTitle: String, in app: XCUIApplication, cycle: Int
    ) {
        XCTAssertTrue(app.navigationBars["Tools"].waitForExistence(timeout: 10))
        let list = app.tables.firstMatch
        let firstRow = app.buttons["tools.flight-distance-calculator"]
        for _ in 0..<6 where !firstRow.exists { list.swipeDown() }
        let row = app.buttons["tools.\(identifier)"]
        for _ in 0..<8 where !row.exists || !row.isHittable { list.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Missing native tool \(identifier)")
        XCTAssertTrue(row.isHittable, "Tool \(identifier) is not reachable on cycle \(cycle + 1)")
        row.tap()

        let destination = app.descendants(matching: .any)["tools.destination.\(identifier)"]
        XCTAssertTrue(destination.waitForExistence(timeout: 15),
                      "Tool \(identifier) did not present on cycle \(cycle + 1)")
        if !expectedTitle.isEmpty {
            XCTAssertTrue(app.navigationBars[expectedTitle].waitForExistence(timeout: 10),
                          "Tool \(identifier) opened the wrong destination")
        }

        switch identifier {
        case "flight-distance-calculator":
            XCTAssertTrue(app.descendants(matching: .any)["tools.flight.map"]
                .waitForExistence(timeout: 10))
            // SwiftUI exposes a segmented Picker as the native segmented control and its buttons;
            // the identifier attached to the Picker itself is not a separate accessibility node.
            let style = app.segmentedControls.firstMatch
            XCTAssertTrue(style.waitForExistence(timeout: 10))
            XCTAssertTrue(style.buttons["Globe"].exists)
            style.buttons["2D Map"].tap()
            style.buttons["Globe"].tap()
            XCTAssertEqual(app.state, .runningForeground)
        case "map-radius-calculator":
            XCTAssertTrue(app.descendants(matching: .any)["tools.radius.map"]
                .waitForExistence(timeout: 10))
            let area = app.descendants(matching: .any)["tools.radius.area"]
            for _ in 0..<6 where !area.exists { app.swipeUp() }
            XCTAssertTrue(area.waitForExistence(timeout: 10))
            XCTAssertFalse(app.navigationBars["Draw places"].exists,
                           "Map Radius must never route into the mutating Draw Places flow")
            XCTAssertFalse(app.buttons["add.draw.commit"].exists,
                           "The read-only radius calculator must not expose a data-write action")
        default:
            break
        }
    }

    private func dismissNativeTool(
        _ identifier: String, expectedTitle: String, in app: XCUIApplication
    ) {
        let closeLabel = identifier == "states-counties-visited-map" ? "Close" : "Done"
        let candidates = app.buttons.matching(identifier: closeLabel)
        XCTAssertTrue(candidates.firstMatch.waitForExistence(timeout: 10),
                      "Tool \(identifier) has no close action")
        let deadline = Date().addingTimeInterval(10)
        var close: XCUIElement?
        repeat {
            close = candidates.allElementsBoundByIndex.first(where: \.isHittable)
            if close == nil { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        } while close == nil && Date() < deadline
        XCTAssertNotNil(close, "Tool \(identifier) has no reachable close action")
        guard let close else { return }
        close.tap()

        let destination = app.descendants(matching: .any)["tools.destination.\(identifier)"]
        XCTAssertTrue(destination.waitForNonExistence(timeout: 10),
                      "Tool \(identifier) did not dismiss cleanly")
        XCTAssertTrue(app.navigationBars["Tools"].waitForExistence(timeout: 10))
    }

    private func tapSettingsRow(_ identifier: String, in app: XCUIApplication) {
        let row = app.buttons[identifier]
        for _ in 0..<6 {
            if row.exists, row.isHittable,
               row.frame.minY >= 120,
               row.frame.maxY <= app.frame.maxY - 100 {
                break
            }
            app.swipeUp()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Missing Settings row \(identifier)")
        XCTAssertTrue(row.isHittable, "Settings row \(identifier) is not reachable")
        XCTAssertLessThanOrEqual(
            row.frame.maxY, app.frame.maxY - 100,
            "Settings row \(identifier) is obscured by the tab bar")
        row.tap()
    }

    private func openSettingsCategory(
        _ identifier: String, title: String, in app: XCUIApplication
    ) {
        let row = app.buttons[identifier]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Missing Settings category \(identifier)")
        row.tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10))
    }
}
