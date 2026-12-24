import XCTest
import UIKit

@MainActor final class TravelTools114UITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        #if targetEnvironment(macCatalyst)
        guard ProcessInfo.processInfo.environment["MAPSAKE_DISPOSABLE_MAC_TEST_ACCOUNT"] == "1" else {
            throw XCTSkip("Dedicated signed-out Mac test account required")
        }
        #elseif !targetEnvironment(simulator)
        throw XCTSkip("Disposable simulator only")
        #endif
    }

    override func tearDown() {
        let app = XCUIApplication()
        if app.state != .notRunning { app.terminate() }
        super.tearDown()
    }

    func testToolsAndTimeControlsRemainReachableInBothThemes() throws {
        func revealMeetingAddCity(in app: XCUIApplication) {
            #if targetEnvironment(macCatalyst)
            reveal(app.buttons["tools.meeting.addCity"], in: app)
            #else
            let addCity = app.buttons["tools.meeting.addCity"]
            for _ in 0..<12 {
                let top = navigationBottom(in: app) + 12
                let bottom = app.buttons["tools.time.earlier"].frame.minY - 12
                if addCity.isHittable, addCity.frame.minY >= top, addCity.frame.maxY <= bottom { return }
                // The generic lower-edge drag can begin on Add city beneath the
                // pinned scrubber and open its picker. Drag visible read-only
                // meeting text, then assert the actual button is above the footer.
                let anchors = scrollingContent(in: app).staticTexts.matching(NSPredicate(
                    format: "label IN %@", ["Lisbon", "New York", "Time zone", "Outside hours", "Shared availability"]))
                    .allElementsBoundByIndex.filter {
                        $0.isHittable && $0.frame.minY >= top + 60 && $0.frame.maxY <= bottom
                    }
                let middle = (top + bottom) / 2
                guard let anchor = anchors.min(by: { abs($0.frame.midY - middle) < abs($1.frame.midY - middle) }) else {
                    XCTFail("Meeting Planner must expose visible read-only text for scrolling"); return
                }
                let start = anchor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                start.press(forDuration: 0.1,
                    thenDragTo: start.withOffset(CGVector(dx: 0, dy: -min(180, anchor.frame.midY - top))),
                    withVelocity: .slow, thenHoldForDuration: 0.1)
            }
            XCTFail("Add city must be visible above the pinned time controls")
            #endif
        }
        for theme in ["light", "dark"] {
            let app = launch(theme: theme)
            defer { app.terminate() }
            #if !targetEnvironment(macCatalyst)
            if UIDevice.current.userInterfaceIdiom == .pad {
                XCUIDevice.shared.orientation = theme == "light" ? .portrait : .landscapeLeft
                let rotated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    let frame = app.windows.firstMatch.frame
                    return theme == "light" ? frame.height > frame.width : frame.width > frame.height
                }, object: nil)
                XCTAssertEqual(XCTWaiter.wait(for: [rotated], timeout: 10), .completed)
            }
            #endif
            open("meeting-planner", in: app)
            NativeNavigation.usable(app.buttons["tools.time.later"])
            chooseCity(from: "tools.meeting.addCity", query: "Lisbon", in: app)
            revealMeetingAddCity(in: app)
            chooseCity(from: "tools.meeting.addCity", query: "New York", in: app)
            XCTAssertTrue(app.staticTexts["tools.meeting.shared"].waitForExistence(timeout: 10))
            let later = app.buttons["tools.time.later"]
            revealMeetingAddCity(in: app)
            NativeNavigation.usable(later)
            XCTAssertLessThanOrEqual(later.frame.maxY, app.frame.maxY)
            let selected = app.staticTexts["tools.time.selected"]
            let before = selected.label
            later.tap()
            XCTAssertNotEqual(selected.label, before)
            capture(app, "\(theme)-meeting-planner-scrolled")
            close("Meeting Planner", in: app)

            open("sun-moon", in: app)
            chooseCity(from: "tools.sunMoon.city", query: "Lisbon", in: app)
            XCTAssertTrue(app.staticTexts["Sunrise"].waitForExistence(timeout: 10))
            capture(app, "\(theme)-sunrise-and-photo-light")
            reveal(app.staticTexts["tools.sunMoon.illumination"], in: app)
            XCTAssertTrue(app.staticTexts["tools.sunMoon.illumination"].exists)
            capture(app, "\(theme)-moon-details")
            close("Sun & Moon", in: app)

            open("multi-city-clock", in: app)
            chooseCity(from: "tools.clock.addCity", query: "Lisbon", in: app)
            let dial = app.switches["tools.clock.showDial"]
            for _ in 0..<10 where !dial.isHittable { scroll(up: false, in: app) }
            NativeNavigation.usable(dial)
            if dial.value as? String == "1" { dial.tap() }
            XCTAssertEqual(dial.value as? String, "0")
            dial.tap()
            XCTAssertEqual(dial.value as? String, "1", "The optional dial must actually turn on")
            capture(app, "\(theme)-multi-city-dial")
            NativeNavigation.usable(app.buttons["tools.time.later"])
            app.buttons["tools.time.later"].tap()
            close("Multi-city Clock", in: app)

            open("compass", in: app)
            chooseCity(from: "tools.compass.origin", query: "Lisbon", in: app)
            chooseCity(from: "tools.compass.destination", query: "London", in: app)
            let bearing = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Initial bearing:'")).firstMatch
            reveal(bearing, in: app); XCTAssertTrue(bearing.exists)
            capture(app, "\(theme)-compass-geographic-bearing")
            close("Compass", in: app)

            open("currency-converter", in: app)
            NativeNavigation.usable(app.textFields["tools.currency.amount"])
            reveal(app.buttons["tools.currency.refresh"], in: app)
            capture(app, "\(theme)-currency-offline-start")
            close("Currency Converter", in: app)
            open("world-clock", in: app)
            let clockSlider = app.sliders["worldClock.timeSlider"]
            NativeNavigation.usable(clockSlider)
            clockSlider.adjust(toNormalizedSliderPosition: 0.75)
            let clockNow = app.buttons["worldClock.timeNow"]
            NativeNavigation.usable(clockNow)
            XCTAssertTrue(clockNow.isEnabled)
            clockNow.tap()
            XCTAssertFalse(clockNow.isEnabled)
            capture(app, "\(theme)-world-clock")
            close("World Clock", in: app)
            XCTAssertEqual(app.state, .runningForeground)
        }
    }

    func testClockDetailsCollapseWithoutRemovingCities() throws {
        for theme in ["light", "dark"] {
            let app = launch(theme: theme); defer { app.terminate() }
            open("multi-city-clock", in: app)
            for city in ["Lisbon", "London", "Berlin"] {
                chooseCity(from: "tools.clock.addCity", query: city, in: app)
            }
            let details = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tools.clock.details.'")).firstMatch
            reveal(details, in: app, up: false); NativeNavigation.usable(details)
            XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tools.clock.details.'")).count, 3)
            details.tap()
            let expanded = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tools.clock.expanded.'")).firstMatch
            XCTAssertTrue(expanded.waitForExistence(timeout: 5))
            details.tap(); XCTAssertTrue(expanded.waitForNonExistence(timeout: 5))
            XCTAssertTrue(details.exists, "Collapsing details must keep the city")
            let options = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tools.clock.options.'")).firstMatch
            options.tap(); app.buttons["Remove city"].tap()
            let cancel = app.buttons["Cancel"].firstMatch
            XCTAssertTrue(cancel.waitForExistence(timeout: 5)); cancel.tap()
            XCTAssertTrue(details.exists, "Cancelling removal must preserve the city")
            let dial = app.switches["tools.clock.showDial"]
            reveal(dial, in: app, up: false)
            if dial.value as? String != "1" { dial.tap() }
            XCTAssertTrue(app.switches["tools.clock.namedDial"].waitForExistence(timeout: 5))
            capture(app, "sample-\(theme)-compact-clock-named-dial")
            close("Multi-city Clock", in: app)
        }
    }

    func testSunMoonPinnedTimeAndDayControlsUpdatePreview() throws {
        for theme in ["light", "dark"] {
            let app = launch(theme: theme); defer { app.terminate() }
            #if !targetEnvironment(macCatalyst)
            if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = theme == "light" ? .portrait : .landscapeLeft }
            #endif
            open("sun-moon", in: app)
            chooseCity(from: "tools.sunMoon.city", query: "Lisbon", in: app)
            let age = app.staticTexts["tools.sunMoon.age"]
            reveal(age, in: app); XCTAssertTrue(age.waitForExistence(timeout: 15))
            XCTAssertTrue(age.label.contains("days since new moon"))
            let moon = app.staticTexts["Moon"].firstMatch
            // Keep the heading on screen and leave room below the card. At the scroll limit,
            // real Moonrise/Moonset row-height changes can legitimately adjust the offset.
            reveal(moon, in: app, up: false); NativeNavigation.usable(moon)
            let moonY = moon.frame.minY
            let next = app.buttons["tools.time.nextDay"]
            NativeNavigation.usable(next)
            let selected = app.staticTexts["tools.time.selected"], before = selected.label
            next.tap(); XCTAssertNotEqual(selected.label, before)
            XCTAssertEqual(moon.frame.minY, moonY, accuracy: 2,
                           "Recalculating daylight must not move the Moon section or reset scrolling")
            NativeNavigation.usable(app.sliders["tools.time.daySlider"])
            NativeNavigation.usable(app.sliders["tools.time.slider"])
            let daySlider = app.sliders["tools.time.daySlider"]
            for position in [0.25, 0.75, 0.4, 0.6] {
                let previousDate = selected.label
                let previousAge = age.label
                daySlider.adjust(toNormalizedSliderPosition: position)
                XCTAssertNotEqual(selected.label, previousDate)
                let updated = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "label != %@", previousAge), object: age)
                XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 5), .completed,
                               "Moon age must update to the selected day")
                XCTAssertEqual(moon.frame.minY, moonY, accuracy: 2,
                               "Day scrubbing must preserve the Moon section's position")
            }
            app.sliders["tools.time.slider"].adjust(toNormalizedSliderPosition: 0.75)
            XCTAssertEqual(moon.frame.minY, moonY, accuracy: 2,
                           "Time scrubbing must preserve the Moon section's position")
            capture(app, "sample-\(theme)-moon-age-pinned-sliders")
            close("Sun & Moon", in: app)
        }
    }

    func testSunMoonSelectedCityPersistsAndUpdatesLocalEvents() throws {
        let theme = ProcessInfo.processInfo.environment["MAPSAKE_TEST_THEME"] ?? "light"
        let app = launch(theme: theme)
        open("sun-moon", in: app)
        chooseCity(from: "tools.sunMoon.city", query: "Los Angeles", in: app)
        let sunrise = app.staticTexts["tools.sunMoon.event.sunrise.fill"]
        reveal(sunrise, in: app); XCTAssertTrue(sunrise.waitForExistence(timeout: 15))
        let laSunrise = sunrise.label
        let fullMoon = app.staticTexts["tools.sunMoon.fullMoon"], age = app.staticTexts["tools.sunMoon.age"]
        reveal(age, in: app); XCTAssertTrue(age.waitForExistence(timeout: 15))
        let originalAge = age.label
        XCTAssertFalse(originalAge.isEmpty)
        reveal(fullMoon, in: app); XCTAssertTrue(fullMoon.waitForExistence(timeout: 15))
        let laFullMoon = fullMoon.label
        capture(app, "\(theme)-los-angeles-local-moon-times")
        chooseCity(from: "tools.sunMoon.city", query: "Berlin", in: app)
        assertSunMoonTimeZone("Europe/Berlin", in: app)
        reveal(sunrise, in: app)
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", laSunrise), object: sunrise)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 15), .completed)
        reveal(fullMoon, in: app)
        XCTAssertNotEqual(fullMoon.label, laFullMoon, "Lunar event display must use the selected city's time zone")
        reveal(age, in: app); XCTAssertTrue(age.waitForExistence(timeout: 15))
        XCTAssertEqual(age.label, originalAge, "Moon age remains global at the unchanged selected instant")
        capture(app, "\(theme)-berlin-refreshed-local-moon-times")
        app.terminate()
        let reopened = launch(theme: theme)
        open("sun-moon", in: reopened)
        XCTAssertTrue(reopened.buttons["tools.sunMoon.city"].label.contains("Berlin"))
        assertSunMoonTimeZone("Europe/Berlin", in: reopened)
        capture(reopened, "\(theme)-remembered-city-after-cold-launch")
    }

    func testSunMoonCurrentLocationSwitchRestoresSelectedCity() throws {
        #if targetEnvironment(macCatalyst)
        allowMapsakeLocationIfPresented(timeout: 1)
        #endif
        let app = launch(theme: ProcessInfo.processInfo.environment["MAPSAKE_TEST_THEME"] ?? "light")
        open("sun-moon", in: app)
        chooseCity(from: "tools.sunMoon.city", query: "Los Angeles", in: app)
        #if targetEnvironment(macCatalyst)
        allowMapsakeLocationIfPresented(timeout: 1)
        #endif
        let current = app.buttons["Current location"].firstMatch
        reveal(current, in: app); NativeNavigation.usable(current); current.tap()
        #if targetEnvironment(macCatalyst)
        allowMapsakeLocationIfPresented(timeout: 5)
        #else
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        #endif
        let status = app.staticTexts["tools.sunMoon.locationStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["tools.sunMoon.city"].exists, "Current location must not display the saved city's heading")
        let expectation = ProcessInfo.processInfo.environment["MAPSAKE_TEST_LOCATION_EXPECTATION"]
        if expectation == "granted" {
            XCTAssertTrue(app.staticTexts["tools.sunMoon.coordinates"].waitForExistence(timeout: 25))
            XCTAssertEqual(status.label, "Location updated.")
            let sunrise = app.staticTexts["tools.sunMoon.event.sunrise.fill"]
            reveal(sunrise, in: app); XCTAssertTrue(sunrise.waitForExistence(timeout: 15))
        } else if expectation == "denied" {
            XCTAssertTrue(status.label.contains("Location access is unavailable"))
            XCTAssertFalse(app.staticTexts["tools.sunMoon.coordinates"].exists)
            XCTAssertFalse(app.staticTexts["tools.sunMoon.event.sunrise.fill"].exists)
        }
        capture(app, "sun-moon-current-location-\(expectation ?? "system-availability")")
        let chosen = app.buttons["Selected city"].firstMatch
        reveal(chosen, in: app, up: false); NativeNavigation.usable(chosen); chosen.tap()
        XCTAssertTrue(app.buttons["tools.sunMoon.city"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tools.sunMoon.city"].label.contains("Los Angeles"))
        assertSunMoonTimeZone("America/Los_Angeles", in: app)
        capture(app, "sun-moon-restored-selected-city")
    }

    #if targetEnvironment(macCatalyst)
    private func allowMapsakeLocationIfPresented(timeout: TimeInterval) {
        // CoreLocationAgent owns native location consent, which can outlive an interrupted app test.
        let consent = XCUIApplication(bundleIdentifier: "com.apple.CoreLocationAgent")
        let request = consent.staticTexts.matching(NSPredicate(format:
            "(label CONTAINS[c] %@ OR value CONTAINS[c] %@) AND (label CONTAINS[c] %@ OR value CONTAINS[c] %@)",
            "Mapsake", "Mapsake", "current location", "current location")).firstMatch
        guard request.waitForExistence(timeout: timeout) else { return }
        let allow = consent.buttons["Allow"].firstMatch
        NativeNavigation.usable(allow)
        allow.click()
        XCTAssertTrue(request.waitForNonExistence(timeout: 10))
    }
    #endif

    func testTipCalculatorSplitAndIncludedService() throws {
        for theme in ["light", "dark"] {
            let app = launch(theme: theme); defer { app.terminate() }
            open("tip-calculator", in: app)
            let bill = app.textFields["tools.tip.bill"], percent = app.textFields["tools.tip.percent"]
            let total = app.descendants(matching: .any)["tools.tip.total"].firstMatch
            let included = app.switches["tools.tip.serviceIncluded"]
            reveal(included, in: app); included.tap()
            XCTAssertEqual(percent.value as? String, "0")
            reveal(total, in: app); XCTAssertTrue(total.label.contains("100"), total.debugDescription)
            reveal(included, in: app, up: false); included.tap()
            let people = app.steppers["tools.tip.people"]
            reveal(people, in: app); NativeNavigation.usable(people)
            for expected in 2...3 {
                people.buttons["tools.tip.people-Increment"].tap()
                let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "People: \(expected)"), object: people)
                XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 5), .completed)
            }
            for (field, value) in [(bill, "200"), (percent, "18")] {
                reveal(field, in: app, up: false); NativeNavigation.usable(field)
                field.tap(); field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20) + value)
            }
            XCTAssertEqual(bill.value as? String, "200")
            XCTAssertEqual(percent.value as? String, "18")
            #if targetEnvironment(macCatalyst)
            percent.typeText("\n")
            #else
            if UIDevice.current.userInterfaceIdiom == .pad { percent.typeText("\n") }
            else { app.buttons["tools.tip.keyboardDone"].tap() }
            #endif
            reveal(total, in: app)
            XCTAssertTrue(total.label.contains("236"), total.debugDescription)
            let share = app.descendants(matching: .any)["tools.tip.perPerson"].firstMatch
            reveal(share, in: app)
            XCTAssertTrue(share.label.contains("78.66") && share.label.contains("78.67"), share.debugDescription)
            capture(app, "sample-\(theme)-tip-exact-split")
            close("Tip Calculator", in: app)
        }
    }

    func testCurrencyFetchDisplaysDatedRateAndSwap() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MAPSAKE_TOOLS_NETWORK_CHECK"] == "1",
                          "Explicit live Frankfurter integration lane")
        let app = launch(theme: "light"); defer { app.terminate() }
        open("currency-converter", in: app)
        reveal(app.buttons["tools.currency.refresh"], in: app)
        app.buttons["tools.currency.refresh"].tap()
        let allow = app.alerts.buttons["Allow and refresh"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        let provider = app.staticTexts["tools.currency.provider"]
        let downloaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "Frankfurter"), object: provider)
        XCTAssertEqual(XCTWaiter.wait(for: [downloaded], timeout: 30), .completed,
                       "A cached ECB result must not pass the live Frankfurter check")
        let result = app.staticTexts["tools.currency.result"]
        XCTAssertTrue(result.waitForExistence(timeout: 30))
        reveal(app.buttons["tools.currency.swap"], in: app, up: false)
        let original = result.label
        app.buttons["tools.currency.swap"].tap()
        XCTAssertNotEqual(result.label, original)
        capture(app, "currency-live-Frankfurter-reference-rate")
    }

    func testSunMoonBelowHorizonPreferencePersists() throws {
        let app = launch(theme: ProcessInfo.processInfo.environment["MAPSAKE_TEST_THEME"] ?? "light")
        open("sun-moon", in: app)
        chooseCity(from: "tools.sunMoon.city", query: "Lisbon", in: app)
        let details = app.buttons["tools.sunMoon.details"]
        reveal(details, in: app); details.tap()
        let preference = app.buttons["tools.sunMoon.belowHorizon"]
        reveal(preference, in: app); preference.tap()
        #if targetEnvironment(macCatalyst)
        app.typeKey("h", modifierFlags: []); app.typeKey(.return, modifierFlags: [])
        #else
        NativeNavigation.usable(app.buttons["Hide"]); app.buttons["Hide"].tap()
        #endif
        reveal(app.descendants(matching: .any)["tools.sunMoon.sunPosition"].firstMatch, in: app)
        capture(app, "Below-horizon bodies hidden")
        close("Sun & Moon", in: app)
        app.terminate()
        let relaunched = launch(theme: ProcessInfo.processInfo.environment["MAPSAKE_TEST_THEME"] ?? "light")
        open("sun-moon", in: relaunched)
        chooseCity(from: "tools.sunMoon.city", query: "Lisbon", in: relaunched)
        let newDetails = relaunched.buttons["tools.sunMoon.details"]
        reveal(newDetails, in: relaunched); newDetails.tap()
        let restored = relaunched.buttons["tools.sunMoon.belowHorizon"]
        reveal(restored, in: relaunched)
        XCTAssertTrue(restored.label.contains("Hide") || (restored.value as? String)?.contains("Hide") == true, "Below-horizon preference must survive relaunch")
        #if targetEnvironment(macCatalyst)
        restored.tap(); relaunched.typeKey("d", modifierFlags: []); relaunched.typeKey(.return, modifierFlags: [])
        #else
        restored.tap(); NativeNavigation.usable(relaunched.buttons["Dim"]); relaunched.buttons["Dim"].tap()
        #endif
        reveal(relaunched.descendants(matching: .any)["tools.sunMoon.sunPosition"].firstMatch, in: relaunched)
        capture(relaunched, "Below-horizon bodies dimmed")
    }

    private func launch(theme: String) -> XCUIApplication {
        #if !targetEnvironment(macCatalyst)
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = theme == "light" ? .portrait : .landscapeLeft }
        #endif
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-theme.mode", theme,
                               "-tools.clock.cityIDs", "()", "-tools.clock.showDetails", "NO", "-tools.clock.namedDial", "YES"]
        app.launch()
        #if targetEnvironment(macCatalyst)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        #endif
        NativeNavigation.exploreIfNeeded(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 30))
        let releaseNotes = app.buttons["whatsNew.continue"]
        if releaseNotes.exists {
            NativeNavigation.usable(releaseNotes); releaseNotes.tap()
            XCTAssertTrue(releaseNotes.waitForNonExistence(timeout: 10))
        }
        #if targetEnvironment(macCatalyst)
        let window = app.windows.firstMatch
        let width: CGFloat = theme == "light" ? 800 : 1150
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
        corner.click(forDuration: 0.2, thenDragTo: corner.withOffset(CGVector(dx: width - window.frame.width, dy: 0)))
        let resized = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            abs(window.frame.width - width) < 40
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [resized], timeout: 10), .completed)
        #endif
        NativeNavigation.tab("Profile", in: app).tap()
        NativeNavigation.usable(app.buttons["profile.tools"]); app.buttons["profile.tools"].tap()
        return app
    }
    private func open(_ tool: String, in app: XCUIApplication) {
        let row = app.buttons["tools.\(tool)"]
        reveal(row, in: app)
        if !row.isHittable { reveal(row, in: app, up: false) }
        NativeNavigation.usable(row); row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["tools.destination.\(tool)"].firstMatch.waitForExistence(timeout: 15))
    }
    private func close(_ title: String, in app: XCUIApplication) {
        let done = app.navigationBars[title].buttons["Done"]
        NativeNavigation.usable(done); done.tap()
        XCTAssertTrue(app.navigationBars["Tools"].waitForExistence(timeout: 10))
    }
    private func chooseCity(from identifier: String, query: String, in app: XCUIApplication) {
        let button = app.buttons[identifier]
        reveal(button, in: app)
        if !button.isHittable { reveal(button, in: app, up: false) }
        NativeNavigation.usable(button); button.tap()
        let search = app.searchFields.firstMatch
        NativeNavigation.usable(search); search.tap(); search.typeText(query)
        // Debounced search replaces the popular-city list; wait for a matching city label.
        let match = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tools.city.' AND label CONTAINS[c] %@", query)).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 10)); match.tap()
        XCTAssertTrue(app.descendants(matching: .any)["tools.cityPicker"].firstMatch.waitForNonExistence(timeout: 10))
    }
    private func assertSunMoonTimeZone(_ identifier: String, in app: XCUIApplication) {
        let rows = app.descendants(matching: .any).matching(identifier: "tools.sunMoon.timeZone")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        let elements = rows.allElementsBoundByIndex.flatMap { [$0] + $0.descendants(matching: .any).allElementsBoundByIndex }
        XCTAssertTrue(elements.contains {
            $0.label.contains(identifier) || ($0.value as? String)?.contains(identifier) == true
        }, "The displayed time zone must match the chosen city: \(identifier)")
    }
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, up: Bool = true) {
        for _ in 0..<12 {
            #if targetEnvironment(macCatalyst)
            let screen = app.sheets.allElementsBoundByIndex.last?.frame ?? app.windows.firstMatch.frame
            #else
            let screen = scrollingContent(in: app).frame
            #endif
            let top = max(screen.minY, navigationBottom(in: app)) + 12
            let footer = app.buttons["tools.time.earlier"]
            let bottom = footer.exists && footer.isHittable ? footer.frame.minY - 12 : screen.maxY - 34
            if element.exists, element.isHittable,
               element.frame.minY >= top, element.frame.maxY <= bottom { return }
            if element.exists, element.frame.maxY > bottom { scroll(up: true, in: app) }
            else if element.exists, element.frame.minY < top { scroll(up: false, in: app) }
            else { scroll(up: up, in: app) }
        }
        capture(app, "tool-control-not-revealed-\(element.exists ? element.identifier : "missing-element")")
        print(app.debugDescription)
    }
    private func scroll(up: Bool, in app: XCUIApplication) {
        #if targetEnvironment(macCatalyst)
        // Native sheet containers do not themselves report hittable. Target the
        // top sheet's content, while asserting visibility on each actual control.
        let sheet = app.sheets.allElementsBoundByIndex.last
        let scope = sheet ?? app
        let list = scope.scrollViews.firstMatch.exists
            ? scope.scrollViews.firstMatch : scope.collectionViews.firstMatch
        XCTAssertTrue(list.exists, "The active tool must expose scrollable content")
        list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .scroll(byDeltaX: 0, deltaY: up ? -180 : 180)
        #else
        // Scope gestures to the active tool so a landscape iPad sheet is scrolled,
        // rather than dismissed by a swipe beginning outside its content.
        let container = scrollingContent(in: app)
        let frame = container.frame
        let upper = max(frame.minY, navigationBottom(in: app)) + 24
        print("Tool gesture bounds", container.identifier, frame, upper, app.navigationBars.allElementsBoundByIndex.map { ($0.identifier, $0.frame) })
        var lower = frame.maxY - 24
        let footer = app.buttons["tools.time.earlier"]
        if footer.exists && footer.isHittable { lower = min(lower, footer.frame.minY - 24) }
        XCTAssertGreaterThan(lower - upper, 44, "The active tool needs a visible scroll area")
        // Start on visible read-only text. A fixed point can land on a native
        // date picker or the daylight chart's drag recognizer as content moves.
        let identifiers = ["tools.sunMoon.timeZone", "tools.sunMoon.coordinates",
                           "tools.sunMoon.locationStatus", "tools.sunMoon.illumination",
                           "tools.sunMoon.age", "tools.sunMoon.fullMoon"]
        let captions = ["Daylight", "Sunrise", "Sunset", "Day length", "Golden hour",
                        "Blue hour", "Moon", "Moonrise", "Moonset", "Moon age", "Sun",
                        "Bearings are clockwise from true north."]
        let readOnly = container.staticTexts.matching(NSPredicate(
            format: "identifier IN %@ OR identifier BEGINSWITH %@ OR label IN %@",
            identifiers as NSArray, "tools.sunMoon.event.", captions as NSArray))
        let anchors = readOnly.allElementsBoundByIndex.compactMap { element -> (XCUIElement, CGRect)? in
            let rect = element.frame
            guard !rect.isEmpty, rect.minY >= upper, rect.maxY <= lower,
                  (up ? rect.midY - upper : lower - rect.midY) >= 44,
                  element.isHittable else { return nil }
            return (element, rect)
        }
        let middle = (upper + lower) / 2
        let anchor = anchors.min { abs($0.1.midY - middle) < abs($1.1.midY - middle) }
        if let anchor {
            let start = anchor.0.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let distance = min(180, up ? anchor.1.midY - upper : lower - anchor.1.midY)
            let end = start.withOffset(CGVector(dx: 0, dy: up ? -distance : distance))
            print("Read-only tool scroll anchor", anchor.0.label, anchor.1, up)
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
            return
        }
        let origin = container.coordinate(withNormalizedOffset: .zero)
        // Use the left content column: the outer padding can pass gestures
        // through the sheet, while date/time picker controls are on the right.
        let start = origin.withOffset(CGVector(dx: 64, dy: (up ? lower : upper) - frame.minY))
        // Short, settled drags can reveal a heading without oscillating past it.
        let distance = min(180, lower - upper)
        let end = start.withOffset(CGVector(dx: 0, dy: up ? -distance : distance))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        #endif
    }
    private func navigationBottom(in app: XCUIApplication) -> CGFloat {
        // Covered Profile/Tools bars retain nonzero frames in AX. Only the active
        // bar's visible buttons determine the tool viewport, otherwise scrolling
        // starts on a date picker and can never reveal the city selector.
        let bars = app.navigationBars.allElementsBoundByIndex
        let active = bars.filter { bar in bar.buttons.allElementsBoundByIndex.contains { $0.isHittable } }
        return (active.isEmpty ? bars : active).map(\.frame)
            .filter { !$0.isEmpty }.map(\.maxY).max() ?? 0
    }

    private func scrollingContent(in app: XCUIApplication) -> XCUIElement {
        let destination = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'tools.destination.'"))
            .allElementsBoundByIndex.last
        if let destination {
            if destination.elementType == .scrollView { return destination }
            let content = destination.scrollViews.firstMatch
            if content.exists { return content }
        }
        // The catalog is a List. A Profile ScrollView can remain accessible behind
        // its iPad sheet, so it must never take precedence over the foreground List.
        if let list = app.collectionViews.allElementsBoundByIndex.last { return list }
        return app.scrollViews.allElementsBoundByIndex.last ?? app
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
    }
}
