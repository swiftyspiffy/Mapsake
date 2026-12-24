import XCTest

@MainActor final class TVTravelToolsTests: TVRemoteTestCase {
    func testSunMoonLocationSourceAndSelectedCityRemainReachable() throws {
        for theme in ["light", "dark"] {
            let app = launch(tab: "explore", theme: theme)
            defer { app.terminate() }
            try focus(app.buttons["tv.explore.Tools"], in: app); remote.press(.select)
            try focus(app.buttons["tools.sun-moon"], in: app); remote.press(.select)
            try focus(app.buttons["tools.sunMoon.city"], in: app); remote.press(.select)
            try selectCity(in: app)
            let selected = app.buttons["tools.sunMoon.city"].label
            let source = app.buttons["tools.sunMoon.source"]
            try focus(source, in: app); remote.press(.select)
            try focus(app.cells.containing(.other, identifier: "Current location").firstMatch, in: app); remote.press(.select)
            XCTAssertTrue(app.staticTexts["tools.sunMoon.locationStatus"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["tools.sunMoon.city"].exists)
            capture("\(theme)-sun-moon-current-location-denied", app: app)
            try focus(source, in: app); remote.press(.select)
            try focus(app.cells.containing(.other, identifier: "Selected city").firstMatch, in: app); remote.press(.select)
            XCTAssertTrue(app.buttons["tools.sunMoon.city"].waitForExistence(timeout: 10))
            XCTAssertEqual(app.buttons["tools.sunMoon.city"].label, selected)
            capture("\(theme)-sun-moon-selected-city-restored", app: app)
        }
    }

    func testWorldClockCatalogScrollsPastTimeControls() throws {
        let app = launch(tab: "explore", theme: "dark")
        defer { app.terminate() }
        try focus(app.buttons["tv.explore.Tools"], in: app); remote.press(.select)
        try focus(app.buttons["tools.world-clock"], in: app); remote.press(.select)
        let allCities = app.switches["All cities"]
        try focus(allCities, in: app); remote.press(.select)
        XCTAssertEqual(allCities.value as? String, "1")
        let time = app.buttons["tools.worldClock.time"]
        var visited = Set<String>()
        for _ in 0..<12 {
            remote.press(.down)
            let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
            // Native scrolling briefly clears focus while it brings the next row onscreen.
            XCTAssertTrue(focused.waitForExistence(timeout: 3), app.debugDescription)
            XCTAssertFalse(time.hasFocus || time.descendants(matching: .any)
                .matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists,
                "Time controls must not interrupt downward city browsing")
            visited.insert(focused.label)
        }
        XCTAssertGreaterThanOrEqual(visited.count, 6, "Down must continue through multiple city rows")
        capture("world-clock-catalog-after-twelve-down", app: app)
        let search = app.buttons["tools.worldClock.search"]
        try focus(search, in: app); remote.press(.select)
        try selectCity(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["tools.worldClock.detail"].firstMatch.waitForExistence(timeout: 10))
        capture("world-clock-selected-city", app: app)
        remote.press(.menu)
        assertFocus(search, in: app)
    }

    func testToolsReachableWithRemoteAndBackRestoresCatalog() throws {
        for theme in ["light", "dark"] {
            let app = launch(tab: "explore", theme: theme)
            defer { app.terminate() }
            let tools = app.buttons["tv.explore.Tools"]
            try focus(tools, in: app); remote.press(.select)
            for tool in ["meeting-planner", "sun-moon", "multi-city-clock", "compass", "currency-converter", "world-clock", "tip-calculator"] {
                let card = app.buttons["tools.\(tool)"]
                try focus(card, in: app); remote.press(.select)
                let destination = app.descendants(matching: .any)["tools.destination.\(tool)"].firstMatch
                XCTAssertTrue(destination.waitForExistence(timeout: 10))
                XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true"))
                    .firstMatch.waitForExistence(timeout: 8), "A newly opened tool must own a focused control")
                if tool == "meeting-planner" || tool == "multi-city-clock" {
                    try focusTimeAdvance(in: app)
                    let selected = app.staticTexts["tools.time.selected"]
                    let original = selected.label
                    remote.press(.select)
                    XCTAssertNotEqual(selected.label, original)
                    let add = app.buttons[tool == "meeting-planner" ? "tools.meeting.addCity" : "tools.clock.addCity"]
                    if tool == "multi-city-clock" {
                        try focus(app.switches["tools.clock.showDial"], in: app)
                        for _ in 0..<30 where !add.hasFocus { remote.press(.down) }
                        assertFocus(add, in: app)
                    }
                    try focus(add, in: app)
                    remote.press(.select)
                    try selectCity(in: app)
                    try focusTimeAdvance(in: app)
                    if tool == "meeting-planner" {
                        let edit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tools.meeting.editAvailability.'")).firstMatch
                        try focus(edit, in: app); remote.press(.select)
                        let start = app.buttons["tools.meeting.availability.start"]
                        try focus(start, in: app)
                        let originalHours = start.value as? String
                        remote.press(.select); remote.press(.down); remote.press(.select)
                        XCTAssertNotNil(originalHours)
                        XCTAssertNotEqual(start.value as? String, originalHours)
                        capture("\(theme)-meeting-availability", app: app)
                        let done = app.buttons["tools.meeting.availability.done"]
                        for _ in 0..<8 where !done.hasFocus { remote.press(.down) }
                        assertFocus(done, in: app)
                        remote.press(.down)
                        assertFocus(app.buttons["tools.meeting.availability.remove"], in: app)
                        capture("\(theme)-meeting-remove-focused", app: app)
                        remote.press(.up)
                        assertFocus(done, in: app); remote.press(.select)
                        XCTAssertTrue(done.waitForNonExistence(timeout: 10))
                        assertFocus(edit, in: app)
                    }
                } else if tool == "sun-moon" {
                    try focus(app.buttons["tools.sunMoon.city"], in: app); remote.press(.select)
                    try selectCity(in: app)
                    let details = app.buttons["tools.sunMoon.details"]
                    // Ordinary Down presses must cross the read-only daylight and moon cards.
                    // Do not let the geometric recovery helper conceal a scrolling dead end.
                    for _ in 0..<15 where !details.hasFocus { remote.press(.down) }
                    assertFocus(details, in: app)
                    remote.press(.select)
                } else if tool == "currency-converter" {
                    try focus(app.buttons["tools.currency.refresh"], in: app)
                } else if tool == "tip-calculator" {
                    let included = app.switches["tools.tip.serviceIncluded"]
                    try focus(included, in: app); remote.press(.select)
                    XCTAssertEqual(included.value as? String, "1")
                    remote.press(.down)
                    XCTAssertTrue(app.descendants(matching: .any)["tools.tip.total"].firstMatch.exists)
                } else if tool == "world-clock" {
                    let time = app.buttons["tools.worldClock.time"]
                    for _ in 0..<12 {
                        if time.hasFocus || time.descendants(matching: .any)
                            .matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists { break }
                        remote.press(.up)
                    }
                    assertFocus(time, in: app)
                }
                capture("\(theme)-tools-\(tool)", app: app)
                remote.press(.menu)
                XCTAssertTrue(card.waitForExistence(timeout: 10))
                assertFocus(card, in: app)
            }
            remote.press(.menu)
            XCTAssertTrue(tools.waitForExistence(timeout: 10))
            assertFocus(tools, in: app)
        }
    }

    private func selectCity(in app: XCUIApplication) throws {
        let selected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tools.city.' AND selected == true")).firstMatch
        if selected.exists {
            let selectedCell = app.cells.containing(.button, identifier: selected.identifier).firstMatch
            for _ in 0..<8 where !selectedCell.hasFocus && !selected.hasFocus { remote.press(.down) }
            assertFocus(selectedCell.exists ? selectedCell : selected, in: app)
            remote.press(.select)
            XCTAssertTrue(app.descendants(matching: .any)["tools.cityPicker"].firstMatch.exists,
                          "Selecting an existing city must not add it again or dismiss the picker")
        }
        let city = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tools.city.' AND selected == false")).firstMatch
        XCTAssertTrue(city.waitForExistence(timeout: 10))
        // Native tvOS List focus belongs to the containing cell, not its Button label.
        let cell = app.cells.containing(.button, identifier: city.identifier).firstMatch
        // A reused simulator can have every visible leading city already selected.
        // Use native Down navigation to reveal the first enabled row before frame-based focus.
        for _ in 0..<25 where !city.hasFocus && !cell.hasFocus { remote.press(.down) }
        try focus(cell.exists ? cell : city, in: app)
        capture("city-search-full-screen", app: app)
        remote.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["tools.cityPicker"].firstMatch.waitForNonExistence(timeout: 10))
    }

    private func focusTimeAdvance(in app: XCUIApplication) throws {
        let earlier = app.buttons["tools.time.earlier"]
        let now = app.buttons["tools.time.now"]
        let later = app.buttons["tools.time.later"]
        // Reach the fixed header vertically before traversing its controls.
        // Trying to align left from a city's right-hand Remove button returns
        // to the full-width dial toggle instead of moving toward the time controls.
        for _ in 0..<30 where !earlier.hasFocus && !now.hasFocus && !later.hasFocus {
            remote.press(.up)
        }
        XCTAssertTrue(earlier.hasFocus || now.hasFocus || later.hasFocus,
                      "Up must reach the fixed time controls")
        for _ in 0..<3 where !later.hasFocus { remote.press(.right) }
        assertFocus(later, in: app)
    }
}
