import XCTest

/// Requires a disposable simulator seeded with the existing Bench small store and
/// ci/tv-photo-fixtures.swift images; set TEST_RUNNER_MAPSAKE_TV_LIBRARY_FIXTURE=1 when invoking xcodebuild.
@MainActor
final class TVPopulatedLibraryTests: TVRemoteTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MAPSAKE_TV_LIBRARY_FIXTURE"] == "1",
                          "This lane requires an explicitly seeded, disposable TV simulator")
    }

    func testPopulatedTVLaunchPerformance() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-tv.selectedTab", "home", "-tv.theme", "dark", "-tv.ambientTimeout", "0"]
        // XCTest's launch/memory metric exporters return no measurements on the installed
        // tvOS runtime. Keep explicit automation wall times, without calling them CPU or RSS.
        var samples: [Double] = []
        for _ in 0..<6 {
            let start = ProcessInfo.processInfo.systemUptime
            app.launch()
            XCTAssertTrue(app.buttons["tv.home.places"].waitForExistence(timeout: 20))
            XCTAssertTrue(app.staticTexts["86 countries visited"].exists)
            samples.append(ProcessInfo.processInfo.systemUptime - start)
            app.terminate()
        }
        let values: [String: Any] = ["metric": "launch_to_ready_xctest_wall_seconds",
            "firstLaunch": samples[0], "warmSystemColdProcess": Array(samples.dropFirst()),
            "includesAutomationOverhead": true, "memoryMeasured": false]
        let data = try! JSONSerialization.data(withJSONObject: values, options: [.sortedKeys, .prettyPrinted])
        let receipt = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        receipt.name = "tv-launch-wall-times"; receipt.lifetime = .keepAlways
        add(receipt)
    }

    func testTravelLibraryAndAllPassportCards() throws {
        for theme in ["light", "dark"] {
            var app = launch(tab: "home", theme: theme)
            XCTAssertTrue(app.staticTexts["86 countries visited"].waitForExistence(timeout: 20))
            try focus(app.buttons["Explore your places"], in: app)
            capture("populated-\(theme)-home", app: app)
            app.terminate()
            app = launch(tab: "journeys", theme: theme)
            let trip = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tv.trip.'")).firstMatch
            try focus(trip, in: app)
            remote.press(.select)
            try focus(app.buttons["Next"], in: app)
            remote.press(.select)
            XCTAssertTrue(app.buttons["Reset"].exists)
            capture("populated-\(theme)-journey", app: app)
            remote.press(.menu)
            XCTAssertTrue(trip.waitForExistence(timeout: 8))
            app.terminate()
            app = launch(tab: "passport", theme: theme)
            try focus(app.buttons["Your Passport"], in: app)
            remote.press(.select)
            try focus(app.buttons["tv.passport.nextCard"], in: app)
            let preview = app.descendants(matching: .any)["tv.passport.preview"].firstMatch
            var styles = Set<String>()
            for index in 0..<21 {
                XCTAssertTrue(preview.waitForExistence(timeout: 8))
                styles.insert(preview.value as? String ?? "")
                capture("populated-\(theme)-card-\(index)", app: app)
                XCTAssertGreaterThanOrEqual(preview.frame.minY, 0)
                XCTAssertLessThanOrEqual(preview.frame.maxY, app.frame.maxY, "Entire card must fit on screen")
                remote.press(.select)
            }
            XCTAssertEqual(styles.count, 21, "All 21 card renderers must be reachable")
            app.terminate()
        }
    }

    func testCountryCountContributionsAreReadableWithTheRemote() throws {
        for theme in ["light", "dark"] {
            let app = launch(tab: "passport", theme: theme)
            defer { app.terminate() }
            try focus(app.buttons["Explain country count"], in: app)
            remote.press(.select)
            let headline = app.staticTexts["tv.metrics.headline"]
            XCTAssertTrue(headline.waitForExistence(timeout: 10))
            XCTAssertTrue(headline.label.hasPrefix("86 of "), "Ledger count must match the seeded Passport's country count")
            XCTAssertTrue(app.staticTexts["Included"].exists)
            capture("populated-\(theme)-country-count-explanation", app: app)
        }
    }

    func testPhotosViewerAndAllFiveGames() throws {
        let app = launch(tab: "explore", theme: "dark")
        try focus(app.buttons["tv.explore.Photos"], in: app)
        remote.press(.select)
        let photo = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tv.photo.'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 90), "PhotoKit must index the real fixture assets")
        try focus(photo, in: app)
        capture("populated-photo-grid", app: app)
        remote.press(.select)
        try focus(app.buttons["Zoom"], in: app)
        remote.press(.select)
        for direction: XCUIRemote.Button in [.left, .up, .right, .down] { remote.press(direction) }
        remote.press(.menu) // First Back exits zoom, keeping the viewer open.
        XCTAssertTrue(app.buttons["Done"].exists)
        try focus(app.buttons["Details"], in: app)
        remote.press(.select)
        capture("populated-photo-details", app: app)
        remote.press(.menu)
        XCTAssertTrue(photo.waitForExistence(timeout: 8))
        remote.press(.menu)
        try focus(app.buttons["tv.explore.Travel Games"], in: app)
        remote.press(.select)
        for kind in ["whereWasThis", "pinThePhoto", "tripTimeline", "wikipediaTrivia", "countryOutline"] {
            let game = app.buttons["tv.game.\(kind)"]
            try focus(game, in: app)
            remote.press(.select)
            XCTAssertFalse(app.staticTexts["Not enough travel data"].exists, "Seeded library must support \(kind)")
            if kind == "whereWasThis" || kind == "countryOutline" {
                let answer = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tv.game.answer.'")).firstMatch
                try focus(answer, in: app)
                remote.press(.select)
                XCTAssertTrue(app.buttons["Next round"].waitForExistence(timeout: 8))
            } else if kind == "pinThePhoto" {
                try focus(app.buttons["Move pin"], in: app)
                remote.press(.select)
                let input = app.descendants(matching: .any)["tv.game.pinInput"].firstMatch
                XCTAssertTrue(input.waitForExistence(timeout: 5))
                assertFocus(input, in: app)
                let marker = app.images["tv.game.pin"]
                let start = marker.frame
                remote.press(.right)
                XCTAssertTrue(input.hasFocus)
                XCTAssertGreaterThan(marker.frame.midX, start.midX, "Right must move the pin east")
                remote.press(.up)
                XCTAssertTrue(input.hasFocus)
                XCTAssertLessThan(marker.frame.midY, start.midY, "Up must move the pin north")
                remote.press(.left)
                assertFocus(input, in: app)
                remote.press(.down)
                assertFocus(input, in: app)
                remote.press(.menu)
                try focus(app.buttons["Check answer"], in: app)
                remote.press(.select)
                XCTAssertTrue(app.buttons["Next round"].waitForExistence(timeout: 8))
            } else if kind == "tripTimeline" {
                try focus(app.buttons["Check answer"], in: app)
                remote.press(.select)
                XCTAssertTrue(app.buttons["Next round"].waitForExistence(timeout: 8))
            } else {
                XCTAssertTrue(app.buttons["Load question"].waitForExistence(timeout: 8), "Wikipedia requires an explicit network action")
            }
            capture("populated-game-\(kind)", app: app)
            remote.press(.menu)
            XCTAssertTrue(game.waitForExistence(timeout: 8))
        }
    }

    func testConstellationAnalysisSkyAndCinema() throws {
        let app = launch(tab: "explore", theme: "dark")
        try focus(app.buttons["tv.explore.Photos"], in: app)
        remote.press(.select)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tv.photo.'"))
            .firstMatch.waitForExistence(timeout: 90))
        remote.press(.menu)
        try focus(app.buttons["tv.explore.Constellations"], in: app)
        remote.press(.select)
        try focus(app.buttons["tv.constellations.analyze"], in: app)
        remote.press(.select)
        let thread = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tv.constellations.thread.'")).firstMatch
        XCTAssertTrue(thread.waitForExistence(timeout: 120), "Real fixture images must produce a shared-engine connection")
        let explore = app.buttons["tv.constellations.explore"]
        try focus(explore, in: app)
        remote.press(.select)
        let sky = app.descendants(matching: .any)["tv.constellations.sky"].firstMatch
        XCTAssertTrue(sky.waitForExistence(timeout: 10), "Explore must present the full-screen sky")
        let skyFocus = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasFocus == true"), object: sky)
        XCTAssertEqual(XCTWaiter.wait(for: [skyFocus], timeout: 5), .completed)
        for direction: XCUIRemote.Button in [.left, .up, .right, .down, .playPause] {
            remote.press(direction)
            XCTAssertTrue(sky.hasFocus, "Sky exploration must retain focus after \(direction)")
        }
        capture("populated-constellation-exploration", app: app)
        remote.press(.menu)
        assertFocus(explore, in: app)
        capture("populated-constellation-sky", app: app)
        try focus(thread, in: app)
        remote.press(.select)
        try focus(app.buttons["Play cinema"], in: app)
        remote.press(.select)
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 15))
        remote.press(.playPause)
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 5))
        try focus(app.buttons["Next"], in: app)
        remote.press(.select)
        capture("populated-constellation-cinema", app: app)
        remote.press(.menu)
        XCTAssertTrue(app.buttons["Play cinema"].waitForExistence(timeout: 8))
    }
}
