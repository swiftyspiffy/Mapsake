//
//  WidgetSettingsUITests.swift
//  MapsakeUITests
//
//  End-to-end coverage for the 1.11.3 widget settings hub. The logic suite owns exact
//  persistence and projection checks; this journey verifies that every family is reachable,
//  previews render, layout controls work, and more than three ordered clocks are accepted.
//

import XCTest

final class WidgetSettingsUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func test_widgetCustomizationHubAndUnlimitedClockSelection() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "widgets.customize@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        openWidgetSettings(in: app)

        let kinds = ["mapStats", "nextDestination", "achievements", "travelStats"]
        for kind in kinds {
            let row = app.buttons["widget.settings.row.\(kind)"]
            XCTAssertTrue(row.waitForExistence(timeout: 10), "Missing \(kind) widget settings")
            row.tap()
            XCTAssertTrue(
                app.otherElements["widget.settings.preview.\(kind)"].waitForExistence(timeout: 10)
                    || app.descendants(matching: .any)["widget.settings.preview.\(kind)"].exists,
                "Missing \(kind) widget preview")
            let visual = app.buttons["Visual"]
            XCTAssertTrue(visual.waitForExistence(timeout: 5), "Missing widget layout selector")
            visual.tap()
            if kind == "mapStats" {
                let detail = app.switches["widget.settings.regionalDetail"]
                XCTAssertTrue(detail.waitForExistence(timeout: 5))
                let initial = detail.value as? String
                // The SwiftUI toggle exposes its full Form row as the accessibility frame on
                // iOS 26. Tap the trailing control rather than the row center/label.
                detail.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
                let changed = XCTNSPredicateExpectation(
                    // SwiftUI reports a switch as either 0/1 or localized Off/On depending on the
                    // simulator runtime. Gate the actual state transition instead of one encoding.
                    predicate: NSPredicate(format: "value != %@", initial ?? ""), object: detail)
                XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 5))
        }

        let clock = app.buttons["widget.settings.row.travelClock"]
        XCTAssertTrue(clock.waitForExistence(timeout: 10))
        clock.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["widget.settings.preview.travelClock"]
                .waitForExistence(timeout: 10))
        let timeControls = app.switches["widget.clock.showTimeControls"]
        XCTAssertTrue(timeControls.waitForExistence(timeout: 5))
        let initialTimeControls = timeControls.value as? String
        timeControls.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let timeControlsChanged = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value != %@", initialTimeControls ?? ""),
            object: timeControls)
        XCTAssertEqual(XCTWaiter.wait(for: [timeControlsChanged], timeout: 5), .completed)
        let progressBadge = app.switches["widget.clock.showProgressBadge"]
        XCTAssertTrue(progressBadge.waitForExistence(timeout: 5))
        let initialBadge = progressBadge.value as? String
        progressBadge.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let badgeChanged = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value != %@", initialBadge ?? ""),
            object: progressBadge)
        XCTAssertEqual(XCTWaiter.wait(for: [badgeChanged], timeout: 5), .completed)
        let places = app.buttons["widget.clockPlaces.open"]
        XCTAssertTrue(places.waitForExistence(timeout: 5))
        places.tap()
        XCTAssertTrue(app.navigationBars["Clock Places"].waitForExistence(timeout: 10))

        let automatic = app.buttons["widget.clockPlaces.automatic"]
        XCTAssertTrue(automatic.waitForExistence(timeout: 5))
        automatic.tap()

        let candidates = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "widget.clockPlace."))
        XCTAssertGreaterThanOrEqual(candidates.count, 4, "The fixture needs at least four clock places")
        for index in 0..<4 {
            let row = candidates.element(boundBy: index)
            for _ in 0..<6 where !row.isHittable { app.swipeUp() }
            XCTAssertTrue(row.isHittable, "Clock place \(index + 1) was not reachable")
            row.tap()
        }

        app.navigationBars["Clock Places"].buttons.element(boundBy: 0).tap()
        let count = app.staticTexts["widget.clockPlaces.count"]
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        XCTAssertEqual(count.label, "4", "Clock settings must recommend three without enforcing a cap")

        app.navigationBars["Travel World Clock"].buttons.element(boundBy: 0).tap()
        app.navigationBars["Widgets"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Customize"].waitForExistence(timeout: 5))
        app.buttons["Widgets"].tap()
        app.buttons["widget.settings.row.travelClock"].tap()
        XCTAssertEqual(app.staticTexts["widget.clockPlaces.count"].label, "4",
                       "Clock place order should survive leaving and reopening widget settings")

        BenchUI.flush(app)
        app.terminate()
    }

    func test_worldClockCanSelectAnyOfflineCatalogCity() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "widgets.clockCatalog@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        openWidgetSettings(in: app)
        app.buttons["widget.settings.row.travelClock"].tap()
        app.buttons["widget.clockPlaces.open"].tap()
        app.buttons["widget.clockPlaces.automatic"].tap()

        let showAll = app.switches["widget.clockPlaces.showAllCities"]
        XCTAssertTrue(showAll.waitForExistence(timeout: 5))
        showAll.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let search = app.searchFields["City or country"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))

        search.tap()
        search.typeText("Detroit")
        let detroit = app.buttons["widget.clockPlace.4990729"]
        XCTAssertTrue(detroit.waitForExistence(timeout: 10))
        detroit.tap()

        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Los Angeles")
        let losAngeles = app.buttons["widget.clockPlace.5368361"]
        XCTAssertTrue(losAngeles.waitForExistence(timeout: 10))
        losAngeles.tap()

        let done = app.buttons["widget.clockPlaces.done"]
        for _ in 0..<6 where !done.isHittable { app.swipeDown() }
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertEqual(app.staticTexts["widget.clockPlaces.count"].label, "2")
        BenchUI.flush(app)
        app.terminate()
    }

    private func openWidgetSettings(in app: XCUIApplication) {
        BenchUI.tapTab(app, 4)
        let settings = NativeNavigation.profileSettings(in: app)
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 15))
        let customize = app.buttons["settings.category.customize"]
        XCTAssertTrue(customize.waitForExistence(timeout: 10))
        customize.tap()
        XCTAssertTrue(app.navigationBars["Customize"].waitForExistence(timeout: 10))
        let widgets = app.buttons["Widgets"]
        XCTAssertTrue(widgets.waitForExistence(timeout: 10))
        widgets.tap()
        XCTAssertTrue(app.navigationBars["Widgets"].waitForExistence(timeout: 10))
    }
}
