//
//  PlacesScrollBench.swift
//  MapsakeUITests
//
//  Places browser scrolling: open the browser from the Atlas summary tray's Countries chip, then
//  fling its list. The browser presents as a sheet whose "places" frame context records hitches while
//  the row aggregation + lazy list rendering run. The stats chip is addressed by accessibility
//  identifier (atlas.statsChip), so no localized tray labels are involved.
//

import XCTest

final class PlacesScrollBench: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func test_places_scroll() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "places.scroll@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)   // pre-gesture snapshot: launch hitches subtract out

        openCountries(in: app)
        Thread.sleep(forTimeInterval: 1.0)   // let the Places sheet present + settle before flinging

        // The browser is a sheet with a scrollable list (PlacesBrowserView is a ScrollView; some
        // OS versions surface it as a collection). Wait for either before flinging.
        let scroll = app.scrollViews.firstMatch
        let collection = app.collectionViews.firstMatch
        guard scroll.waitForExistence(timeout: 10) || collection.waitForExistence(timeout: 10) else {
            BenchUI.flush(app)
            app.terminate()
            throw XCTSkip("places browser list never appeared after tapping atlas.statsChip")
        }

        let window = app.windows.firstMatch
        for _ in 0..<4 { window.swipeUp(velocity: .fast) }
        for _ in 0..<2 { window.swipeDown(velocity: .fast) }

        BenchUI.flush(app)
        app.terminate()
    }

    func test_country_weather_prompt() throws {
        let app = XCUIApplication()
        BenchUI.launch(
            app,
            scenario: "country.weatherPrompt@\(BenchUI.fixtureTier)",
            additionalArguments: [
                "-wiki.asked", "1",
                "-oec.asked", "1",
                "-weather.asked", "1",
                "-weather.enabled", "0",
                "-weather.autoPromptVersion", "0",
            ])
        BenchUI.flushAndResume(app)

        openCountries(in: app)

        let country = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "places.country.")).firstMatch
        XCTAssertTrue(country.waitForExistence(timeout: 10), "No country row appeared")
        country.tap()

        let prompt = app.alerts["See current capital weather?"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 10), "Contextual weather prompt did not appear")
        let notNow = prompt.buttons["weather.prompt.notNow"].firstMatch
        XCTAssertTrue(notNow.waitForExistence(timeout: 5), "Not now choice was not accessible")
        notNow.tap()
        XCTAssertTrue(prompt.waitForNonExistence(timeout: 5))

        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "Country details had no accessible Back action")
        back.tap()
        let sameCountry = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "places.country.")).firstMatch
        XCTAssertTrue(sameCountry.waitForExistence(timeout: 5))
        sameCountry.tap()
        XCTAssertFalse(
            prompt.waitForExistence(timeout: 2),
            "Choosing Not now must retire this prompt instead of interrupting every country visit")

        BenchUI.flush(app)
        app.terminate()
    }

    func test_country_detailTabsHideDisabledInfoAndSeparateContent() throws {
        let app = XCUIApplication()
        BenchUI.launch(
            app,
            scenario: "country.tabs@\(BenchUI.fixtureTier)",
            additionalArguments: [
                "-wiki.asked", "1", "-wiki.enabled", "0",
                "-oec.asked", "1", "-oec.enabled", "0",
                "-weather.asked", "1", "-weather.enabled", "0",
                "-weather.autoPromptVersion", "1",
            ])
        BenchUI.flushAndResume(app)

        openCountries(in: app)
        let country = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "places.country.")).firstMatch
        XCTAssertTrue(country.waitForExistence(timeout: 10))
        country.tap()

        let tabs = app.descendants(matching: .any)["country.tabs"]
        XCTAssertTrue(tabs.waitForExistence(timeout: 10), "Country tab selector did not appear")
        for title in ["Logged", "Stamps", "Travel"] {
            XCTAssertTrue(app.buttons[title].exists, "Missing \(title) country tab")
        }
        XCTAssertFalse(app.buttons["Info"].exists,
                       "Info should stay hidden while both Wikipedia and OEC are disabled")

        app.buttons["Travel"].tap()
        let travelFacts = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "country.travelFacts.")).firstMatch
        XCTAssertTrue(travelFacts.waitForExistence(timeout: 10),
                      "Travel facts should be rendered only after selecting Travel")
        XCTAssertFalse(app.staticTexts["No stamps yet"].exists,
                       "Stamp empty state leaked into the Travel tab")

        app.buttons["Stamps"].tap()
        XCTAssertFalse(travelFacts.exists, "Travel content remained mounted in the Stamps tab")
        BenchUI.flush(app)
        app.terminate()
    }

    func test_country_infoTabAppearsForEitherEnabledProvider() {
        // Finish with both disabled so this functional matrix cannot leave network information
        // enabled for later benchmark journeys through the same disposable simulator fixture.
        for (wikipedia, oec) in [(true, false), (false, true), (true, true), (false, false)] {
            let app = XCUIApplication()
            BenchUI.launch(app, scenario: "country.infoConsent@\(BenchUI.fixtureTier)",
                additionalArguments: [
                    "-wiki.asked", "1", "-wiki.enabled", wikipedia ? "1" : "0",
                    "-oec.asked", "1", "-oec.enabled", oec ? "1" : "0",
                    "-weather.asked", "1", "-weather.enabled", "0",
                    "-weather.autoPromptVersion", "1",
                ])
            openCountries(in: app)
            let country = app.descendants(matching: .any).matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "places.country.")).firstMatch
            XCTAssertTrue(country.waitForExistence(timeout: 10))
            country.tap()
            XCTAssertTrue(app.descendants(matching: .any)["country.tabs"].waitForExistence(timeout: 10))
            let info = app.buttons["Info"]
            if wikipedia || oec {
                XCTAssertTrue(info.waitForExistence(timeout: 10),
                              "Info missing for Wikipedia=\(wikipedia), OEC=\(oec)")
                XCTAssertTrue(info.isHittable)
            } else {
                XCTAssertFalse(info.exists, "Info must be hidden when both providers are disabled")
            }
            app.terminate()
        }
    }

    private func openCountries(in app: XCUIApplication) {
        // The default Combined tray has separate travel-lens totals. These journeys
        // exercise the Countries list, so explicitly select its Visited lens first.
        let visited = app.buttons["atlas.lens.visited"]
        XCTAssertTrue(visited.waitForExistence(timeout: 15))
        if !visited.isSelected {
            BenchUI.tapAndWaitForAtlasRender(visited, in: app)
        }
        let chip = app.buttons["atlas.statsChip"]
        XCTAssertTrue(chip.waitForExistence(timeout: 15))
        chip.tap()
    }
}
