import XCTest

#if os(iOS) && !targetEnvironment(macCatalyst)

/// Shipping UI with real simulator hinge events supplied by ci/duo-fold-smoke.sh.
/// The handshake lives in this disposable UI runner's Documents, never the app's store.
final class DuoFoldUITests: XCTestCase {
    private var sequence = 0

    override func setUpWithError() throws {
        continueAfterFailure = false
        #if !RELEASE_LAUNCH_TEST || !targetEnvironment(simulator)
        throw XCTSkip("Dedicated Duo Release simulator lane only")
        #else
        guard ProcessInfo.processInfo.environment["MAPSAKE_DUO_HINGE_DRIVER"] == "1",
              ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4" else {
            throw XCTSkip("Requires the real Duo simulator and hinge driver")
        }
        #endif
    }

    func testAtlasAndUnsavedProfileSurviveRealFoldTransitions() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        try pose(0)
        app.launch()
        defer { app.terminate(); XCUIDevice.shared.orientation = .portrait }
        NativeNavigation.exploreIfNeeded(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch
            .waitForNonExistence(timeout: 30))
        NativeNavigation.usable(app.buttons["atlas.search"])
        let closedWidth = app.windows.firstMatch.frame.width
        let map = app.maps.firstMatch
        NativeNavigation.usable(map)
        let start = map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 80, dy: 20)))
        NativeNavigation.usable(app.buttons["atlas.reset"])
        try capture("Closed, map responds to pan", app: app)

        try pose(180)
        waitFor("Opening must switch to the actual larger display") {
            app.windows.firstMatch.frame.width > closedWidth + 80
        }
        NativeNavigation.usable(app.buttons["atlas.reset"])
        let rowY = app.buttons["atlas.reset"].frame.midY
        for id in ["atlas.granularity.countries", "atlas.granularity.regions", "atlas.granularity.cities",
                   "atlas.pickPlace", "atlas.savedViews", "atlas.filters"] {
            NativeNavigation.usable(app.buttons[id])
            XCTAssertLessThan(abs(app.buttons[id].frame.midY - rowY), 3,
                              "Open Duo Atlas controls must share one flush row: \(id)")
        }
        XCTAssertFalse(app.buttons["atlas.mapMode"].exists)
        let flatMap = map.frame
        try capture("Open flat, map position retained", app: app)
        try pose(90)
        waitFor("Partly folded Atlas must separate controls from the map") {
            let search = app.buttons["atlas.search"].frame
            let reset = app.buttons["atlas.reset"].frame
            let bounds = map.frame
            return !bounds.isEmpty && !search.isEmpty && !reset.isEmpty &&
                !bounds.intersects(search) && !bounds.intersects(reset) &&
                (bounds.width < flatMap.width - 40 || bounds.height < flatMap.height - 40)
        }
        for id in ["atlas.search", "atlas.recordButton", "atlas.filters"] {
            NativeNavigation.usable(app.buttons[id])
        }
        try capture("Partly folded, separate usable map and controls", app: app)
        try pose(180)
        NativeNavigation.tab("Profile", in: app).tap()
        NativeNavigation.usable(app.buttons["profile.edit"])
        try capture("Open profile tiles", app: app)
        app.buttons["profile.edit"].tap()
        let field = app.textFields["Your name"]
        NativeNavigation.usable(field)
        field.tap()
        let oldName = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: oldName.count))
        let draft = "Duo fold preservation"
        field.typeText(draft)
        for angle in [0, 180, 90, 180, 0] {
            try pose(angle)
            waitFor("Unsaved profile must survive angle \(angle)") {
                field.exists && field.value as? String == draft && app.buttons["Save"].isHittable
            }
            try capture("Unsaved profile, hinge \(angle)", app: app)
        }
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts[draft].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch
            .waitForNonExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts[draft].waitForExistence(timeout: 10))
        try capture("Closed relaunch retains saved profile", app: app)
    }

    func testRotationChangesTheVisibleWindowLayout() throws {
        try pose(180)
        var outcomes: [(String, Bool)] = []
        var frames: [String] = []
        for bundle in ["org.example.Mapsake", "com.apple.Preferences"] {
            let app = XCUIApplication(bundleIdentifier: bundle)
            app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            app.launch()
            defer { app.terminate() }
            XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 20))
            try orientation("portrait")
            let initial = app.windows.firstMatch.frame
            try capture(bundle + " initial", app: app)
            try orientation("landscapeLeft")
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                abs(app.windows.firstMatch.frame.width - initial.width) > 50
            }, object: nil)
            let hostRotated = XCTWaiter.wait(for: [changed], timeout: 10) == .completed
            frames.append("\(bundle) initial=\(initial), host landscape=\(app.windows.firstMatch.frame)")
            try capture(bundle + " host landscape", app: app)
            // Compare the supported XCTest route as well as the host orientation command.
            XCUIDevice.shared.orientation = .landscapeLeft
            XCUIDevice.shared.orientation = .portrait
            let xcChanged = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                abs(app.windows.firstMatch.frame.width - initial.width) > 50
            }, object: nil)
            let xcRotated = XCTWaiter.wait(for: [xcChanged], timeout: 10) == .completed
            frames.append("\(bundle) XCTest portrait=\(app.windows.firstMatch.frame)")
            try capture(bundle + " XCTest portrait", app: app)
            outcomes.append((bundle, hostRotated || xcRotated))
        }
        let evidence = XCTAttachment(string: frames.joined(separator: "\n"))
        evidence.name = "App and system rotation control"
        evidence.lifetime = .keepAlways
        add(evidence)
        for (bundle, rotated) in outcomes.reversed() {
            XCTAssertTrue(rotated, "Rotation must change the visible layout of \(bundle)")
        }
    }

    func testProfileMenuWorksAcrossRealFoldTransitions() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if let theme = ProcessInfo.processInfo.environment["MAPSAKE_TEST_THEME"] {
            app.launchArguments += ["-theme.mode", theme]
        }
        try pose(0)
        app.launch()
        defer { app.terminate() }
        NativeNavigation.exploreIfNeeded(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch
            .waitForNonExistence(timeout: 30))
        if app.buttons["whatsNew.continue"].exists { app.buttons["whatsNew.continue"].tap() }
        NativeNavigation.tab("Profile", in: app).tap()
        for angle in [0, 180, 0] {
            try pose(angle)
            NativeNavigation.usable(app.buttons["profile.edit"])
            try capture("Profile before menu, hinge \(angle)", app: app)
            let more = app.buttons["More"].firstMatch
            NativeNavigation.usable(more)
            more.tap()
            // Settings and Public link must be direct entries, never inside a nested "..." menu.
            let settings = app.buttons["Settings"].firstMatch
            XCTAssertTrue(settings.waitForExistence(timeout: 10), "More must expose Settings")
            XCTAssertTrue(app.buttons["Public link"].firstMatch.exists, "More must expose Public link")
            try capture("Profile menu open, hinge \(angle)", app: app)
            settings.tap()
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
            app.navigationBars["Settings"].buttons["Done"].tap()
            NativeNavigation.usable(more)
            more.tap()
            NativeNavigation.usable(app.buttons["Public link"].firstMatch)
            app.buttons["Public link"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Public link"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.switches["Share my map publicly"].exists)
            app.navigationBars["Public link"].buttons["Done"].tap()
            NativeNavigation.usable(app.buttons["profile.tools"])
            app.buttons["profile.tools"].tap()
            XCTAssertTrue(app.navigationBars["Tools"].waitForExistence(timeout: 10))
            app.navigationBars["Tools"].buttons["Done"].tap()
            NativeNavigation.usable(app.buttons["globalSearch.open"])
            app.buttons["globalSearch.open"].tap()
            XCTAssertTrue(app.navigationBars["Search Mapsake"].waitForExistence(timeout: 10))
            app.navigationBars["Search Mapsake"].buttons["Done"].tap()
            try capture("Profile actions returned, hinge \(angle)", app: app)
        }
    }

    func testRecordNextTripsButtonWorksWhenClosed() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if let theme = ProcessInfo.processInfo.environment["MAPSAKE_TEST_THEME"] {
            app.launchArguments += ["-theme.mode", theme]
        }
        try pose(0)
        app.launch()
        defer { app.terminate() }
        NativeNavigation.exploreIfNeeded(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch
            .waitForNonExistence(timeout: 30))
        if app.buttons["whatsNew.continue"].exists { app.buttons["whatsNew.continue"].tap() }
        NativeNavigation.tab("Atlas", in: app).tap()
        let record = app.buttons["atlas.recordButton"]
        NativeNavigation.usable(record)
        record.tap()
        // The button must stay a direct toolbar control on the narrow closed display,
        // not an entry inside the system overflow menu.
        let plans = app.buttons["record.tripPlans"]
        NativeNavigation.usable(plans)
        NativeNavigation.usable(app.buttons["record.assistant"])
        try capture("Record toolbar, closed", app: app)
        plans.tap()
        XCTAssertTrue(app.buttons["tripPlans.create"].waitForExistence(timeout: 10),
                      "Next trips must open from the Record toolbar")
        try capture("Next trips from Record, closed", app: app)
    }

    /// 1.19.1: on the closed display, Filters, Saved views and Reset move from a header row into
    /// the free space of the trailing system rail, stacked between the status items and the tabs.
    func testAtlasControlsUseTheClosedTrailingRail() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if let theme = ProcessInfo.processInfo.environment["MAPSAKE_TEST_THEME"] {
            app.launchArguments += ["-theme.mode", theme]
        }
        try pose(0)
        app.launch()
        defer { app.terminate() }
        NativeNavigation.exploreIfNeeded(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch
            .waitForNonExistence(timeout: 30))
        if app.buttons["whatsNew.continue"].exists { app.buttons["whatsNew.continue"].tap() }
        NativeNavigation.tab("Atlas", in: app).tap()
        let picker = app.buttons["atlas.pickPlace"]
        NativeNavigation.usable(picker)
        let map = app.maps.firstMatch
        NativeNavigation.usable(map)
        let start = map.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.55))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 60, dy: 15)))
        let ids = ["atlas.filters", "atlas.savedViews", "atlas.reset"]
        for id in ids { NativeNavigation.usable(app.buttons[id]) }
        let frames = ids.map { app.buttons[$0].frame }
        let tabs = ["Atlas", "Passport", "Achievements", "Friends", "Profile"]
            .map { NativeNavigation.tab($0, in: app) }.filter(\.exists).map(\.frame)
        XCTAssertFalse(tabs.isEmpty, "The closed display must expose its tab rail")
        for (id, frame) in zip(ids, frames) {
            XCTAssertGreaterThanOrEqual(frame.minX, picker.frame.maxX - 1, "\(id) must sit right of the picker")
            XCTAssertLessThan(abs(frame.midX - frames[0].midX), 3, "\(id) must share one column")
            XCTAssertLessThanOrEqual(frame.maxX, app.windows.firstMatch.frame.maxX)
            for tab in tabs { XCTAssertFalse(frame.intersects(tab), "\(id) must clear the tab rail") }
        }
        XCTAssertLessThan(frames[0].maxY, frames[1].minY)
        XCTAssertLessThan(frames[1].maxY, frames[2].minY)
        // Centered on the tab icons, clear of the status ring above and the tab rail below.
        let railMidX = tabs[0].midX
        let tabsTop = tabs.map(\.minY).min() ?? 0
        XCTAssertLessThan(abs(frames[0].midX - railMidX), 4, "The column must line up with the tab rail")
        // A device showing the location arrow, battery percentage and page dots ends its status
        // items near 202, lower than this Simulator's (near 151).
        XCTAssertGreaterThanOrEqual(frames[0].minY, 202 + 16, "The column must clear the status items")
        XCTAssertLessThan(frames[2].maxY, tabsTop - 8, "The column must stay clear of the tab rail")
        print("Atlas rail column \(frames[0].minY)...\(frames[2].maxY), tabs from \(tabsTop)")
        try capture("Closed Atlas controls in the trailing rail", app: app)
        app.buttons["atlas.filters"].tap()
        XCTAssertTrue(app.navigationBars["Map filters"].waitForExistence(timeout: 10))
        NativeNavigation.closeAtlasFilters(in: app)
        XCTAssertTrue(app.navigationBars["Map filters"].waitForNonExistence(timeout: 10))
        app.buttons["atlas.savedViews"].tap()
        NativeNavigation.usable(app.buttons["atlas.savedViews.save"])
        try capture("Saved views from the closed trailing rail", app: app)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["atlas.savedViews.save"].waitForNonExistence(timeout: 10))
        NativeNavigation.usable(app.buttons["atlas.reset"])
        app.buttons["atlas.reset"].tap()
        XCTAssertTrue(app.buttons["atlas.reset"].waitForNonExistence(timeout: 10),
                      "Reset must leave the rail once the map is back at its start")
        NativeNavigation.usable(app.buttons["atlas.filters"])
        XCTAssertEqual(app.buttons["atlas.filters"].frame, frames[0], "Filters must not move when Reset hides")
        try capture("Closed Atlas after Reset", app: app)
    }

    private func pose(_ angle: Int) throws {
        try request(["angle": angle])
    }

    private func orientation(_ value: String) throws {
        try request(["orientation": value])
    }

    private func request(_ payload: [String: Any]) throws {
        sequence += 1
        let request = sequence
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let data = try JSONSerialization.data(withJSONObject: payload.merging(["sequence": request]) { _, new in new })
        try data.write(to: directory.appendingPathComponent("mapsake-duo-request.json"), options: .atomic)
        waitFor("Host must deliver Duo event \(request)") {
            guard let response = try? Data(contentsOf: directory.appendingPathComponent("mapsake-duo-response.json")),
                  let receipt = try? JSONSerialization.jsonObject(with: response) as? [String: Any]
            else { return false }
            return receipt["sequence"] as? Int == request
        }
    }

    private func waitFor(_ message: String, _ condition: @escaping () -> Bool) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 25), .completed, message)
    }

    private func capture(_ name: String, app: XCUIApplication) throws {
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = name + " hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        // Xcode 27.1 RC can capture the inactive Duo panel. The host also takes
        // a screenshot of the explicitly selected, currently active display.
        try request(["capture": name])
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
#endif
