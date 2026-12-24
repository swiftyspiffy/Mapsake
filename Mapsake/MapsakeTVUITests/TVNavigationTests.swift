import XCTest

@MainActor
class TVRemoteTestCase: XCTestCase {
    let remote = XCUIRemote.shared
    override func setUp() { continueAfterFailure = false }

    func launch(tab: String?, theme: String, language: String = "en") -> XCUIApplication {
        let app = XCUIApplication()
        // Existing production preferences, no fixture hooks or travel-store writes.
        app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", language == "de" ? "de_DE" : "en_US",
                               "-tv.theme", theme, "-tv.ambientTimeout", "0"]
        if let tab { app.launchArguments += ["-tv.selectedTab", tab] }
        if tab == "movement" { app.launchArguments += ["-labs.movement", "YES"] }
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        return app
    }

    func focus(_ target: XCUIElement, in app: XCUIApplication) throws {
        XCTAssertTrue(target.waitForExistence(timeout: 8))
        var repeated = 0
        var lastFrame = CGRect.null
        for _ in 0..<60 {
            // Menu pickers expose focus on their native child instead of the labeled wrapper.
            if target.hasFocus || target.descendants(matching: .any)
                .matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists { return }
            let current = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
            let frame = current.exists ? current.frame : .zero
            repeated = frame == lastFrame ? repeated + 1 : 0
            lastFrame = frame
            let sidebarFocus = app.collectionViews["Sidebar"].descendants(matching: .any)
                .matching(NSPredicate(format: "hasFocus == true")).firstMatch
            if sidebarFocus.exists {
                // Select also enters the current section when its first control is
                // vertically distant from the sidebar row (for example Ambient).
                remote.press(repeated > 0 ? .select : .right)
            } else if repeated > 2 {
                remote.press(.right)
                repeated = 0
            } else if abs(target.frame.midX - frame.midX) > max(target.frame.width, frame.width) * 0.6 {
                // Align columns before moving vertically: the last grid row can be incomplete.
                remote.press(target.frame.midX > frame.midX ? .right : .left)
            } else if target.frame.midY > frame.maxY + 10 { remote.press(.down) }
            else if target.frame.midY < frame.minY - 10 { remote.press(.up) }
            else { remote.press(target.frame.midX > frame.midX ? .right : .left) }
        }
        XCTFail("Remote could not reach \(target.identifier)\n\(app.debugDescription)")
    }

    func capture(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways
        add(attachment)
    }

    func assertFocus(_ target: XCUIElement, in app: XCUIApplication,
                     file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            target.hasFocus || target.descendants(matching: .any)
                .matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists
        }, object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed,
                       "Expected focus within \(target.identifier)\n\(app.debugDescription)", file: file, line: line)
    }
}

@MainActor
final class TVNavigationTests: TVRemoteTestCase {
    func testMovementIsAvailableByDefaultAndCanBeHidden() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Labs preference mutations require a disposable simulator")
        #endif
        for theme in ["light", "dark"] {
            let app = launch(tab: "profile", theme: theme)
            defer { app.terminate() }
            let sidebar = app.collectionViews["Sidebar"]
            XCTAssertTrue(sidebar.waitForExistence(timeout: 15))
            let movement = sidebar.cells.containing(.staticText, identifier: "Movement").firstMatch
            let toggle = app.descendants(matching: .any)["advanced.labs.movement"].firstMatch
            try focus(toggle, in: app)
            if theme == "light" { XCTAssertEqual(toggle.value as? String, "1", "Movement is visible on a fresh install") }
            if toggle.value as? String == "0" { remote.press(.select) }
            XCTAssertEqual(toggle.value as? String, "1")
            openLabsSidebar(sidebar)
            let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                movement.exists && movement.isEnabled && !movement.frame.isEmpty
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 10), .completed)
            capture("\(theme)-movement-labs-enabled", app: app)
            try focus(toggle, in: app)
            remote.press(.select)
            XCTAssertEqual(toggle.value as? String, "0")
            openLabsSidebar(sidebar)
            // TabView can retain a disabled, zero-size AX node after removing a tab.
            let hidden = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                !movement.exists || !movement.isEnabled || movement.frame.isEmpty
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 10), .completed)
            capture("\(theme)-movement-labs-disabled", app: app)
        }
    }

    private func openLabsSidebar(_ sidebar: XCUIElement) {
        let focused = sidebar.descendants(matching: .any)
            .matching(NSPredicate(format: "hasFocus == true")).firstMatch
        for _ in 0..<6 where !focused.exists { remote.press(.left) }
        XCTAssertTrue(focused.exists, "Enter the native sidebar before checking visible tabs")
    }

    func testMovementIsAReadOnlyHistoryViewer() throws {
        for theme in ["light", "dark"] {
            let app = launch(tab: "movement", theme: theme)
            defer { app.terminate() }
            XCTAssertTrue(app.staticTexts["Your movement history"].waitForExistence(timeout: 20))
            let period = app.descendants(matching: .any)["tv.movement.period"].firstMatch
            try focus(period, in: app)
            capture("\(theme)-movement-read-only-history", app: app)
            XCTAssertFalse(app.buttons["Enable recording"].exists)
            XCTAssertFalse(app.buttons["Delete Movement history"].exists)
        }
    }

    func testSidebarDownKeepsFocusInTheMenu() throws {
        for theme in ["light", "dark"] {
            // Do not pin tv.selectedTab in the argument domain: it overrides subsequent
            // persisted tab selections and would prevent testing real menu changes.
            let app = launch(tab: nil, theme: theme)
            let sidebar = app.collectionViews["Sidebar"]
            XCTAssertTrue(sidebar.waitForExistence(timeout: 15))
            for _ in 0..<8 { remote.press(.up) }
            var titles = ["Home", "Atlas", "Passport", "Journeys", "Explore", "Friends", "Ambient", "Profile"]
            // Movement is a configurable production tab between Atlas and Passport.
            if sidebar.cells.containing(.staticText, identifier: "Movement").firstMatch.exists {
                titles.insert("Movement", at: 2)
            }
            XCTAssertEqual(sidebar.cells.count, titles.count, "Check every currently configured sidebar row")
            assertFocus(sidebar.cells.containing(.staticText, identifier: "Home").firstMatch, in: app)
            for title in titles.dropFirst() {
                remote.press(.down)
                let row = sidebar.cells.containing(.staticText, identifier: title).firstMatch
                assertFocus(row, in: app)
                if title == "Atlas" { capture("\(theme)-sidebar-first-down", app: app) }
            }
            capture("\(theme)-sidebar-profile-focused", app: app)
            for title in titles.dropLast().reversed() {
                remote.press(.up)
                assertFocus(sidebar.cells.containing(.staticText, identifier: title).firstMatch, in: app)
            }
            remote.press(.down)
            assertFocus(sidebar.cells.containing(.staticText, identifier: "Atlas").firstMatch, in: app)
            remote.press(.select)
            let atlas = app.buttons["tv.atlas.explore"]
            XCTAssertTrue(atlas.waitForExistence(timeout: 10), "Selecting Atlas must change the displayed tab")
            XCTAssertFalse(sidebar.descendants(matching: .any)
                .matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists)
            capture("\(theme)-sidebar-atlas-selected", app: app)
            remote.press(.menu)
            assertFocus(sidebar.cells.containing(.staticText, identifier: "Atlas").firstMatch, in: app)
            remote.press(.up)
            assertFocus(sidebar.cells.containing(.staticText, identifier: "Home").firstMatch, in: app)
            remote.press(.select)
            assertFocus(app.buttons["tv.home.places"], in: app)
            app.terminate()
        }
    }

    func testHomeDownReachesDiscover() throws {
        for theme in ["light", "dark"] {
            let app = launch(tab: "home", theme: theme)
            XCTAssertTrue(app.buttons["tv.home.places"].waitForExistence(timeout: 20))
            remote.press(.select)
            assertFocus(app.buttons["tv.home.places"], in: app)
            remote.press(.down)
            assertFocus(app.buttons["tv.home.search"], in: app)
            let discovery = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tv.home.discover.'"))
            let destination = discovery.matching(NSPredicate(format: "hasFocus == true")).firstMatch
            for _ in 0..<5 {
                if destination.exists { break }
                remote.press(.down)
                let focused = app.descendants(matching: .any)
                    .matching(NSPredicate(format: "hasFocus == true")).firstMatch
                XCTAssertTrue(focused.waitForExistence(timeout: 3), "Down must leave an item focused")
                XCTAssertLessThan(focused.frame.height, app.frame.height * 0.8,
                                  "Home cards must fit in the viewport for reliable focus scrolling")
            }
            XCTAssertTrue(destination.exists,
                          "Down must reach Discover without sideways recovery\n\(app.debugDescription)")
            XCTAssertLessThanOrEqual(destination.frame.maxY, app.frame.maxY)
            capture("\(theme)-home-discover-after-down", app: app)
            // Visit every shortcut and verify Back restores the item that opened it.
            for _ in 0..<2 {
                if app.buttons["tv.home.discover.memories"].hasFocus { break }
                remote.press(.left)
            }
            for (index, name) in ["memories", "achievements", "next"].enumerated() {
                let link = app.buttons["tv.home.discover.\(name)"]
                assertFocus(link, in: app)
                remote.press(.select)
                XCTAssertFalse(link.isHittable)
                remote.press(.menu)
                assertFocus(link, in: app)
                if index < 2 { remote.press(.right) }
            }
            remote.press(.left); remote.press(.left)
            for _ in 0..<5 {
                if app.buttons["tv.home.search"].hasFocus { break }
                remote.press(.up)
            }
            assertFocus(app.buttons["tv.home.search"], in: app)
            app.terminate()
        }
    }

    func testExploreDownReachesTheLastRowAndReturns() throws {
        for theme in ["light", "dark"] {
            let app = launch(tab: "explore", theme: theme)
            XCTAssertTrue(app.buttons["tv.explore.Search"].waitForExistence(timeout: 15))
            remote.press(.select)
            assertFocus(app.buttons["tv.explore.Search"], in: app)
            for name in ["Photo Routes", "Photos"] {
                remote.press(.down)
                assertFocus(app.buttons["tv.explore.\(name)"], in: app)
            }
            remote.press(.right)
            assertFocus(app.buttons["tv.explore.Constellations"], in: app)
            remote.press(.right)
            let games = app.buttons["tv.explore.Travel Games"]
            assertFocus(games, in: app)
            XCTAssertLessThanOrEqual(games.frame.maxY, app.frame.maxY)
            capture("\(theme)-explore-last-row", app: app)
            remote.press(.select)
            XCTAssertFalse(games.isHittable)
            remote.press(.menu)
            assertFocus(games, in: app)
            for name in ["Tools", "Memories"] {
                remote.press(.up)
                assertFocus(app.buttons["tv.explore.\(name)"], in: app)
            }
            app.terminate()
        }
    }

    func testGermanAtlasLabelsAndPassportLayout() throws {
        var app = launch(tab: "atlas", theme: "light", language: "de")
        try focus(app.buttons["tv.atlas.explore"], in: app)
        capture("german-atlas-controls", app: app)
        remote.press(.select)
        assertFocus(app.descendants(matching: .any)["tv.atlas.map"].firstMatch, in: app)
        remote.press(.right); remote.press(.menu)
        assertFocus(app.buttons["tv.atlas.explore"], in: app)
        app.terminate()
        app = launch(tab: "passport", theme: "dark", language: "de")
        try focus(app.buttons["tv.passport.gallery"], in: app)
        remote.press(.select)
        XCTAssertTrue(app.descendants(matching: .any)["tv.passport.preview"].firstMatch.waitForExistence(timeout: 10))
        capture("german-passport", app: app)
    }

    func testAmbientPlaybackAndSceneMenu() throws {
        let app = launch(tab: "ambient", theme: "dark")
        try focus(app.buttons["tv.ambient.scene"], in: app)
        remote.press(.playPause)
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 5))
        remote.press(.playPause)
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
        remote.press(.select)
        let scene = app.cells.containing(.any, identifier: "World map").firstMatch
        try focus(scene, in: app)
        remote.press(.select)
        try focus(app.buttons["Next"], in: app)
        remote.press(.select)
        capture("ambient-map-playback", app: app)
    }

    func testExploreDestinationsAndBackInBothAppearances() throws {
        for theme in ["light", "dark"] {
            let app = launch(tab: "explore", theme: theme)
            for destination in ["Search", "Achievements", "Memories", "Travel DNA", "Photo Routes", "World Clock", "Parks & Heritage", "Photos", "Constellations", "Travel Games"] {
                let link = app.buttons["tv.explore.\(destination)"]
                try focus(link, in: app)
                remote.press(.select)
                XCTAssertFalse(link.isHittable, "Selecting a focused card must open its destination")
                capture("\(theme)-\(destination)", app: app)
                remote.press(.menu)
                XCTAssertTrue(link.waitForExistence(timeout: 8), "Back must return to Explore")
                XCTAssertTrue(link.hasFocus, "Back should restore the card that opened the destination")
            }
            app.terminate()
        }
    }

    func testAtlasFlatMapSelectionReturnsToControls() throws {
        let app = launch(tab: "atlas", theme: "light")
        remote.press(.select)
        assertFocus(app.buttons["Visited"], in: app)
        for name in ["Lived", "Next", "Combined", "Maplight", "Globe", "Flat map"] {
            remote.press(.right)
            assertFocus(app.buttons[name], in: app)
        }
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: app.buttons["Flat map"])
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed, app.debugDescription)
        // Leave the segmented picker vertically before moving along the control row.
        // Moving Left within a tvOS segmented picker changes its selected value.
        remote.press(.down)
        let controls = ["tv.atlas.explore", "Zoom", "Reset", "Lens", "0 countries"]
        let controlFocus = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            controls.contains {
                let button = app.buttons[$0].firstMatch
                return button.exists && button.hasFocus
            }
        }, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [controlFocus], timeout: 5), .completed, app.debugDescription)
        let explore = app.buttons["tv.atlas.explore"]
        try focus(explore, in: app)
        XCTAssertTrue(app.buttons["Flat map"].isSelected)
        remote.press(.select)
        let map = app.descendants(matching: .any)["tv.atlas.map"].firstMatch
        assertFocus(map, in: app)
        remote.press(.playPause)
        // Move north of the initial ocean crosshair onto land, then open that country.
        remote.press(.up); remote.press(.up)
        assertFocus(map, in: app)
        capture("atlas-flat-before-select", app: app)
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Country"].waitForExistence(timeout: 10),
                      "Selecting land must open the country detail within exploration\n\(app.debugDescription)")
        assertFocus(app.scrollViews.firstMatch, in: app)
        capture("atlas-selected-country", app: app)
        try focus(app.buttons["Places"], in: app)
        remote.press(.select)
        XCTAssertFalse(app.buttons["Places"].isHittable)
        XCTAssertTrue(app.searchFields["Search places"].waitForExistence(timeout: 5))
        assertFocus(app, in: app) // tvOS initially focuses the native search keyboard.
        remote.press(.menu)
        assertFocus(app, in: app)
        if !app.buttons["Places"].isHittable { remote.press(.menu) }
        assertFocus(app.buttons["Places"], in: app)
        remote.press(.menu)
        assertFocus(map, in: app)
        remote.press(.menu)
        assertFocus(explore, in: app)
    }

    func testAtlasRemoteExploreAndBackRestoreControls() throws {
        let app = launch(tab: "atlas", theme: "dark")
        let explore = app.buttons["tv.atlas.explore"]
        try focus(explore, in: app)
        remote.press(.select)
        let map = app.descendants(matching: .any)["tv.atlas.map"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 5))
        XCTAssertTrue(map.hasFocus)
        for direction: XCUIRemote.Button in [.left, .up, .right, .down, .playPause] {
            remote.press(direction)
            assertFocus(map, in: app)
        }
        remote.press(.menu)
        assertFocus(explore, in: app)
        XCTAssertFalse(map.hasFocus)
        XCTAssertTrue(explore.isHittable, "Back must leave exploration without leaving Atlas")
        capture("atlas-remote", app: app)
        remote.press(.menu)
        assertFocus(app.collectionViews["Sidebar"].cells.containing(.staticText, identifier: "Atlas").firstMatch, in: app)
    }

    func testPhotosRequireExplicitPermission() throws {
        let app = launch(tab: "explore", theme: "light")
        try focus(app.buttons["tv.explore.Photos"], in: app)
        remote.press(.select)
        XCTAssertTrue(app.buttons["Allow Photos access"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.alerts.count, 0, "Opening Photos must not request permission before the user selects Allow")
        remote.press(.menu)
        XCTAssertTrue(app.buttons["tv.explore.Photos"].waitForExistence(timeout: 5))
    }

    func testMainSectionsAndPassportCards() throws {
        for theme in ["light", "dark"] {
            for tab in ["home", "passport", "journeys", "friends", "profile"] {
                let app = launch(tab: tab, theme: theme)
                XCTAssertTrue(app.scrollViews.firstMatch.waitForExistence(timeout: 10))
                remote.press(.right) // Move from the sidebar into the content before the screenshot.
                capture("\(theme)-\(tab)", app: app)
                if tab == "passport" {
                    let gallery = app.buttons["Your Passport"]
                    try focus(gallery, in: app)
                    remote.press(.select)
                    XCTAssertTrue(app.buttons["tv.passport.nextCard"].waitForExistence(timeout: 8))
                    try focus(app.buttons["tv.passport.nextCard"], in: app)
                    for index in 0..<5 {
                        let preview = app.descendants(matching: .any)["tv.passport.preview"].firstMatch
                        XCTAssertTrue(preview.waitForExistence(timeout: 5))
                        let previous = preview.value as? String ?? ""
                        capture("\(theme)-passport-card-\(index)", app: app)
                        remote.press(.select)
                        XCTAssertTrue(preview.waitForExistence(timeout: 5))
                        XCTAssertNotEqual(preview.value as? String, previous, "Next must change the displayed card")
                    }
                    remote.press(.menu)
                    XCTAssertTrue(gallery.waitForExistence(timeout: 8))
                }
                app.terminate()
            }
        }
    }

}
