import XCTest

/// Drive the shipping adaptive shell, not an iPhone-only approximation of it.
/// iPad/Mac can expose sidebar cells instead of buttons, including badge suffixes.
enum NativeNavigation {
    static func profileMore(in app: XCUIApplication) -> XCUIElement {
        #if targetEnvironment(macCatalyst)
        return app.popUpButtons["profile.more"]
        #else
        // iOS uses the system More menu (secondary actions), which carries no app identifier.
        return app.buttons["More"].firstMatch
        #endif
    }

    static func profileSettings(in app: XCUIApplication) -> XCUIElement {
        #if targetEnvironment(macCatalyst)
        if app.menuItems["Settings"].firstMatch.exists {
            return app.menuItems["Settings"].firstMatch
        }
        #endif
        let settings = app.buttons["Settings"].firstMatch
        if !settings.exists || !settings.isHittable {
            let more = profileMore(in: app)
            usable(more)
            #if targetEnvironment(macCatalyst)
            more.click()
            #else
            more.tap()
            #endif
        }
        #if targetEnvironment(macCatalyst)
        let menuItem = app.menuItems["Settings"].firstMatch
        if menuItem.waitForExistence(timeout: 2) { return menuItem }
        #endif
        usable(settings)
        return settings
    }

    static func openAtlasFilters(in app: XCUIApplication) {
        if !app.buttons["atlas.filters.done"].exists {
            usable(app.buttons["atlas.filters"])
            #if targetEnvironment(macCatalyst)
            app.buttons["atlas.filters"].click()
            #else
            app.buttons["atlas.filters"].tap()
            #endif
        }
        XCTAssertTrue(app.buttons["atlas.filters.done"].waitForExistence(timeout: 10))
    }

    static func atlasFilter(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        openAtlasFilters(in: app)
        let button = app.buttons[identifier]
        let toggle = app.switches[identifier]
        // A wide sheet's dismiss region extends beyond the display. Swiping the application
        // can miss its list entirely on Duo, so scroll the native list itself.
        let content = app.descendants(matching: .any)["atlas.filters.list"].firstMatch
        XCTAssertTrue(content.waitForExistence(timeout: 10), "The filter list must be scoped independently of the sidebar")
        for attempt in 0..<20 {
            let viewport = content.frame.intersection(app.windows.firstMatch.frame)
            let navigationBottom = app.navigationBars.allElementsBoundByIndex.last?.frame.maxY ?? viewport.minY
            let top = max(viewport.minY, navigationBottom) + 2
            let visible = CGRect(x: viewport.minX + 2, y: top, width: max(0, viewport.width - 4),
                                 height: max(0, viewport.maxY - 12 - top))
            // The Duo beta throws while checking a row clipped under its navigation bar.
            // First bring the complete row into the visible list, then ask for hit testing.
            for candidate in [button, toggle] where candidate.exists {
                if !candidate.frame.isEmpty, visible.contains(candidate.frame) {
                    let nested = candidate.switches.firstMatch
                    let hitTarget = nested.exists ? nested : candidate
                    if hitTarget.isHittable { return candidate }
                }
            }
            let target = button.exists ? button : toggle
            let frame = target.exists ? target.frame : .zero
            let downward = frame.isEmpty ? attempt >= 12 : frame.minY < visible.minY
            #if targetEnvironment(macCatalyst)
            content.scroll(byDeltaX: 0, deltaY: downward ? 180 : -180)
            #else
            let start = content.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
            let end = content.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: downward ? 0.75 : 0.35))
            start.press(forDuration: 0.1, thenDragTo: end)
            #endif
        }
        usable(button)
        return button
    }

    static func closeAtlasFilters(in app: XCUIApplication) {
        if app.buttons["atlas.filters.done"].exists {
            #if targetEnvironment(macCatalyst)
            app.buttons["atlas.filters.done"].click()
            #else
            app.buttons["atlas.filters.done"].tap()
            #endif
            XCTAssertTrue(app.buttons["atlas.filters.done"].waitForNonExistence(timeout: 10))
        }
    }

    static let titles = ["Atlas", "Passport", "Achievements", "Friends", "Profile"]

    static func setToggle(_ element: XCUIElement, on: Bool) {
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        let expected = on ? "1" : "0"
        // SwiftUI exposes a labelled switch containing the actual native switch. Its label's
        // midpoint can be empty space, so activate the native control rather than that wrapper.
        let nested = element.switches.firstMatch
        let control = nested.exists ? nested : element
        usable(control)
        if element.value as? String == expected { return }
        #if targetEnvironment(macCatalyst)
        control.click()
        #else
        control.tap()
        #endif
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed,
                       "The switch must change before the test saves or relaunches")
    }

    static func shareDimensions(_ height: Int) -> String {
        let locale = Locale(identifier: "en_US")
        return "\(Int(1080).formatted(.number.locale(locale))) by \(height.formatted(.number.locale(locale))) pixels"
    }

    static func exploreIfNeeded(in app: XCUIApplication) {
        let explore = app.buttons["Explore Mapsake first"]
        // The outer Duo display may virtualize Explore below the visible welcome
        // buttons. Detect onboarding from its visible Photos action before scrolling.
        if explore.exists || app.buttons["Build from my Photos"].waitForExistence(timeout: 5) {
            for _ in 0..<5 where !explore.exists || !explore.isHittable { app.swipeUp() }
            usable(explore)
            explore.tap()
            let skip = app.buttons["Skip"]
            if skip.waitForExistence(timeout: 10) { skip.tap() }
        }
    }

    static func tab(_ title: String, in app: XCUIApplication) -> XCUIElement {
        let sidebar = app.cells.matching(NSPredicate(
            format: "label == %@ OR label BEGINSWITH %@", title, title + ","
        )).firstMatch
        #if !targetEnvironment(macCatalyst)
        let sidebarToggle = app.buttons["ToggleSideBar"].firstMatch
        // After selecting a sidebar destination, iPadOS can expose stale hidden cells
        // whose hit-point lookup throws. Prefer the real, fully visible tab strip.
        // Keep the paging/sidebar path below for strips that cannot fit every tab.
        let stripButton = app.buttons[title].firstMatch
        if sidebarToggle.exists,
           !app.buttons["Next Page"].firstMatch.exists,
           !app.buttons["Previous Page"].firstMatch.exists,
           stripButton.exists,
           let snapshot = try? stripButton.snapshot(),
           !snapshot.frame.isEmpty,
           app.windows.firstMatch.frame.contains(snapshot.frame),
           stripButton.isHittable {
            return stripButton
        }
        // Off-strip tabs can report hittable frames over localized paging controls. The native
        // sidebar exposes the complete destination list without depending on those stale frames.
        if (!sidebar.exists || !sidebar.isHittable), sidebarToggle.exists, sidebarToggle.isHittable {
            // Returning from Home can expose the old strip geometry during its transition.
            // Wait for the actual control to settle so its tap cannot hit Previous Page.
            var lastFrame = CGRect.null
            var stableSince = Date()
            let stable = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                guard sidebarToggle.exists, sidebarToggle.isHittable else { return false }
                let frame = sidebarToggle.frame
                if frame.isEmpty || frame != lastFrame {
                    lastFrame = frame; stableSince = Date(); return false
                }
                return Date().timeIntervalSince(stableSince) >= 0.75
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [stable], timeout: 10), .completed)
            sidebarToggle.tap()
            // If the adaptive shell chose a tab strip instead, use its real paging
            // controls below rather than waiting on a stale, hidden sidebar cell.
            if sidebar.waitForExistence(timeout: 5), sidebar.isHittable { return sidebar }
        }
        #endif
        #if targetEnvironment(macCatalyst)
        if sidebar.exists {
            let titleText = sidebar.staticTexts[title].firstMatch
            if titleText.exists, titleText.isHittable { return titleText }
            // Sheet dismissal can expose the sidebar before its hit testing resumes.
            usable(sidebar)
            return sidebar
        }
        #else
        if sidebar.exists {
            if sidebar.isHittable { return sidebar }
            if !app.buttons[title].firstMatch.exists {
                // A real sidebar can be exposed before the splash or sheet has finished leaving.
                // Wait for that cell rather than looking for an iPhone-style button that is absent.
                usable(sidebar)
                return sidebar
            }
        }
        #endif

        let button = app.buttons[title].firstMatch
        #if !targetEnvironment(macCatalyst)
        // Adaptive tab strips can minimize after a full-screen celebration closes. The selected
        // item then exposes its symbol instead of a localized title, so reveal it before lookup.
        if !button.exists || !button.isHittable,
           let selected = app.toolbars.buttons.allElementsBoundByIndex.first(where: {
               $0.isSelected && $0.isHittable
           }) {
            selected.tap()
        }
        #endif
        // On iPadOS 27, fully off-strip tabs may not exist in the AX tree at all.
        for _ in 0..<3 where !button.exists {
            let page = app.buttons[title == "Atlas" ? "Previous Page" : "Next Page"].firstMatch
            guard page.exists, page.isHittable, page.frame.minY < 160 else { break }
            page.tap()
        }
        XCTAssertTrue(button.waitForExistence(timeout: 10), "Missing native destination: \(title)")
        // Duo's inner display can minimize the native vertical tab strip to the
        // selected destination. Its hidden tabs still exist in the AX tree.
        #if !targetEnvironment(macCatalyst)
        if !button.isHittable,
           let selected = app.toolbars.buttons.allElementsBoundByIndex.first(where: {
               $0.isSelected && $0.isHittable
           }) {
            selected.tap()
        }
        #endif
        // Off-strip buttons can claim to be hittable with a stale frame over the map.
        for _ in 0..<3 {
            let next = app.buttons["Next Page"].firstMatch
            let previous = app.buttons["Previous Page"].firstMatch
            // Paging controls can disappear during a rotation. Read each optional
            // control once; repeated live frame queries can fail between exists/frame.
            guard let targetFrame = (try? button.snapshot())?.frame else { continue }
            let nextFrame = (try? next.snapshot())?.frame
            let previousFrame = (try? previous.snapshot())?.frame
            if let frame = nextFrame, !frame.isEmpty,
               frame.minY <= targetFrame.midY, targetFrame.midY <= frame.maxY,
               targetFrame.maxX > frame.minX {
                if next.exists { next.tap() }
            } else if let frame = previousFrame, !frame.isEmpty,
                      frame.minY <= targetFrame.midY, targetFrame.midY <= frame.maxY,
                      targetFrame.minX < frame.maxX {
                if previous.exists { previous.tap() }
            } else { break }
        }
        usable(button)
        return button
    }

    static func usable(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            element.exists && element.isHittable
        }, object: nil)
        let result = XCTWaiter.wait(for: [ready], timeout: 30)
        if result != .completed {
            let hierarchy = XCTAttachment(string: XCUIApplication().debugDescription)
            hierarchy.name = "Unusable native control hierarchy"
            hierarchy.lifetime = .keepAlways
            #if targetEnvironment(macCatalyst)
            let screen = XCTAttachment(screenshot: XCUIApplication().screenshot())
            #else
            let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            #endif
            screen.name = "Unusable native control"
            screen.lifetime = .keepAlways
            XCTContext.runActivity(named: "Capture unavailable native control") {
                $0.add(hierarchy); $0.add(screen)
            }
        }
        XCTAssertEqual(result, .completed,
                       "The real UI must be interactive", file: file, line: line)
    }

    static func back(from title: String, in app: XCUIApplication) {
        let barButton = app.navigationBars[title].buttons.firstMatch
        // Duo can put the native back control in its side toolbar instead of the title bar.
        let back = barButton.exists && barButton.isHittable
            ? barButton : app.toolbars.buttons["BackButton"].firstMatch
        usable(back)
        back.tap()
    }
}
