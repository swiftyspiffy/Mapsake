import XCTest

#if targetEnvironment(macCatalyst)
/// Shipping Release flows against synthetic files and the signed-out GUI test account only.
final class NativeMacDataUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        #if !RELEASE_LAUNCH_TEST
        throw XCTSkip("Dedicated Release Mac data lane only")
        #else
        guard ProcessInfo.processInfo.environment["MAPSAKE_DISPOSABLE_MAC_TEST_ACCOUNT"] == "1",
              ProcessInfo.processInfo.environment["MAPSAKE_MAC_FIXTURE_DIRECTORY"] != nil else {
            throw XCTSkip("Requires the dedicated signed-out GUI account and synthetic fixtures")
        }
        #endif
        dismissPendingMapsakePhotosConsent()
    }

    override func tearDownWithError() throws {
        if ProcessInfo.processInfo.environment["MAPSAKE_DISPOSABLE_MAC_TEST_ACCOUNT"] == "1" {
            dismissPendingMapsakePhotosConsent()
            XCUIApplication().terminate()
        }
    }

    func testNativeFileReviewCancelAndColdRelaunch() {
        let app = launch()
        defer { app.terminate() }
        NativeNavigation.tab("Profile", in: app).click()
        let originalCountries = visitedCountryCount(in: app)
        openFixture("travel.json", in: app)
        capture("Native file selection result", app: app)
        XCTAssertTrue(app.staticTexts["Safe restore preview"].waitForExistence(timeout: 45))
        XCTAssertTrue(app.staticTexts["Monaco"].exists)
        XCTAssertTrue(app.staticTexts["Singapore"].exists)
        capture("Native file staged for review before any restore", app: app)
        let close = app.buttons["Close"].firstMatch
        NativeNavigation.usable(close)
        close.click()
        NativeNavigation.tab("Profile", in: app).click()
        XCTAssertTrue(app.staticTexts["Platform preservation fixture"].exists,
                      "Cancelling a backup must preserve the existing profile")
        XCTAssertEqual(visitedCountryCount(in: app), originalCountries)
        openFixture("travel.json", in: app)
        let restore = app.buttons["Restore 2 reviewed places"]
        XCTAssertTrue(restore.waitForExistence(timeout: 45))
        NativeNavigation.usable(restore)
        restore.click()
        NativeNavigation.usable(app.buttons["Close"].firstMatch)
        app.buttons["Close"].firstMatch.click()
        app.terminate()
        app.launch()
        waitForLaunch(app)
        NativeNavigation.tab("Profile", in: app).click()
        XCTAssertTrue(app.staticTexts["Platform preservation fixture"].exists)
        let countries = app.buttons["profile.inventory.country"]
        NativeNavigation.usable(countries)
        countries.click()
        if app.buttons["Not now"].waitForExistence(timeout: 2) { app.buttons["Not now"].click() }
        XCTAssertTrue(app.staticTexts["Monaco"].waitForExistence(timeout: 10))
        let search = app.searchFields.firstMatch
        NativeNavigation.usable(search); search.click(); search.typeText("Singapore")
        XCTAssertTrue(app.staticTexts["Singapore"].exists)
        capture("Both restored countries survive cold relaunch", app: app)
    }

    func testPhotosDeniedRetainsExistingTravelData() throws {
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .photos)
        configure(app)
        app.launch()
        defer { app.terminate() }
        waitForLaunch(app)
        NativeNavigation.tab("Profile", in: app).click()
        let originalCountries = visitedCountryCount(in: app)
        app.typeKey("n", modifierFlags: [.command, .shift])
        NativeNavigation.usable(app.buttons["record.photosImport"])
        app.buttons["record.photosImport"].click()
        let consent = try mapsakePhotosConsent()
        let deny = consent.buttons["Don’t Allow"].exists
            ? consent.buttons["Don’t Allow"] : consent.buttons["Don't Allow"]
        NativeNavigation.usable(deny)
        deny.click()
        XCTAssertTrue(deny.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
            "photos.scope.access", "No access")).firstMatch.waitForExistence(timeout: 15))
        let start = app.buttons["photos.scope.import"]
        reveal(start, app: app)
        start.click()
        XCTAssertTrue(app.staticTexts["Photos access needed"].waitForExistence(timeout: 30))
        capture("Denied Photos import provides recovery without resetting data", app: app)
        app.buttons["Close"].firstMatch.click()
        app.terminate()
        app.launch()
        waitForLaunch(app)
        NativeNavigation.tab("Profile", in: app).click()
        XCTAssertTrue(app.staticTexts["Platform preservation fixture"].exists)
        XCTAssertEqual(visitedCountryCount(in: app), originalCountries)
    }

    func testPhotosAllowedSyntheticLibrary() throws {
        let directory = ProcessInfo.processInfo.environment["MAPSAKE_MAC_FIXTURE_DIRECTORY"]!
        if ProcessInfo.processInfo.environment["MAPSAKE_SEED_PHOTOS"] == "1" {
            let photos = XCUIApplication(bundleIdentifier: "com.apple.Photos")
            photos.launch()
            defer { photos.terminate() }
            let start = photos.buttons["Get Started"]
            if start.waitForExistence(timeout: 3) { start.click() }
            for name in ["reykjavik.jpg", "tokyo.jpg"] {
                photos.typeKey("i", modifierFlags: [.command, .shift])
                photos.typeKey("g", modifierFlags: [.command, .shift])
                photos.typeText(directory + "/" + name)
                photos.typeKey(.return, modifierFlags: [])
                capture("Synthetic photo selected in native picker", app: photos)
                let review = photos.windows.buttons["Import"].firstMatch
                NativeNavigation.usable(review)
                review.click()
                let all = photos.windows.buttons["Import All New Photos"].firstMatch
                if all.waitForExistence(timeout: 3) {
                    NativeNavigation.usable(all)
                    all.click()
                    XCTAssertTrue(all.waitForNonExistence(timeout: 30))
                }
                XCTAssertTrue(review.waitForNonExistence(timeout: 15))
            }
            capture("Synthetic Iceland and Japan images in the test Photos library", app: photos)
            photos.terminate()
        }
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .photos)
        configure(app)
        app.launch()
        defer { app.terminate() }
        waitForLaunch(app)
        app.typeKey("n", modifierFlags: [.command, .shift])
        NativeNavigation.usable(app.buttons["record.photosImport"])
        app.buttons["record.photosImport"].click()
        let consent = try mapsakePhotosConsent()
        let allow = consent.buttons["Allow Full Access"]
        NativeNavigation.usable(allow)
        allow.click()
        XCTAssertTrue(allow.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
            "photos.scope.access", "Full access")).firstMatch.waitForExistence(timeout: 15))
        let start = app.buttons["photos.scope.import"]
        reveal(start, app: app)
        start.click()
        let rescan = app.buttons["Re-scan all photos"]
        if rescan.waitForExistence(timeout: 3) { rescan.click() }
        XCTAssertTrue(app.staticTexts["Here's what we found.\nEdit or add your countries"].waitForExistence(timeout: 60))
        XCTAssertTrue(app.staticTexts["Iceland"].exists)
        XCTAssertTrue(app.staticTexts["Japan"].exists)
        capture("Real PhotoKit import resolves both synthetic photo locations", app: app)
        NativeNavigation.usable(app.buttons["Reveal my map"])
        app.buttons["Reveal my map"].click()
        NativeNavigation.usable(app.buttons["Close"].firstMatch)
        app.buttons["Close"].firstMatch.click()
        app.terminate()
        app.launch()
        waitForLaunch(app)
        NativeNavigation.tab("Profile", in: app).click()
        XCTAssertTrue(app.staticTexts["Platform preservation fixture"].exists)
        NativeNavigation.usable(app.buttons["profile.inventory.country"])
        app.buttons["profile.inventory.country"].click()
        if app.buttons["Not now"].waitForExistence(timeout: 2) { app.buttons["Not now"].click() }
        XCTAssertTrue(app.staticTexts["Iceland"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Japan"].exists)
        capture("Photo-imported countries survive cold relaunch", app: app)
    }

    func testWindowRestoration() {
        let app = launch()
        defer { app.terminate() }
        NativeNavigation.tab("Profile", in: app).click()
        XCTAssertEqual(app.windows.matching(identifier: "SceneWindow").count, 1)
        XCTAssertFalse(app.menuItems["New Window"].exists,
                       "This shipping build declares a single-window lifecycle")
        let original = app.windows["SceneWindow"].frame
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(app.windows["SceneWindow"].waitForNonExistence(timeout: 10))
        app.activate()
        waitForLaunch(app)
        NativeNavigation.tab("Profile", in: app).click()
        XCTAssertTrue(app.staticTexts["Platform preservation fixture"].exists)
        XCTAssertEqual(app.windows.matching(identifier: "SceneWindow").count, 1)
        XCTAssertEqual(app.windows["SceneWindow"].frame.width, original.width, accuracy: 40)
        capture("Single Mac window reopens with saved profile and size", app: app)
    }

    func testNativeExportSaveAndCancellation() throws {
        let app = launch()
        defer { app.terminate() }
        NativeNavigation.tab("Profile", in: app).click()
        let originalCountries = visitedCountryCount(in: app)
        XCTAssertTrue(app.staticTexts["Platform preservation fixture"].exists)
        NativeNavigation.profileSettings(in: app).click()
        app.buttons["settings.category.data"].click()
        app.buttons["settings.destination.manageData"].click()
        let export = app.buttons["manageData.export.json"]
        reveal(export, app: app)
        export.click()
        capture("Native JSON export actions", app: app)
        let save = app.windows.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 10), "Export must offer a native Save dialog")
        capture("Native JSON save dialog", app: app)
        app.windows.buttons["Cancel"].firstMatch.click()
        NativeNavigation.usable(export)
        export.click()
        NativeNavigation.usable(save)
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(ProcessInfo.processInfo.environment["MAPSAKE_MAC_FIXTURE_DIRECTORY"]!)
        app.typeKey(.return, modifierFlags: [])
        capture("Native JSON destination selection", app: app)
        save.click()
        let replace = app.windows.buttons["Replace"].firstMatch
        if replace.waitForExistence(timeout: 2) { replace.click() }
        XCTAssertTrue(save.waitForNonExistence(timeout: 15))
        capture("Native JSON export saved", app: app)
        let destination = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MAPSAKE_MAC_FIXTURE_DIRECTORY"]!)
            .appendingPathComponent("mapsake-backup.json")
        let backup = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: destination)) as? [String: Any])
        XCTAssertEqual(backup["profileName"] as? String, "Platform preservation fixture")
        let records = try XCTUnwrap(backup["marks"] as? [[String: Any]])
        let countries = Set(records.filter { $0["kind"] as? String == "country" && $0["status"] as? String == "visited" }
            .compactMap { $0["countryISO2"] as? String })
        XCTAssertEqual(originalCountries, "Visited: \(countries.count) Countries")
        app.terminate()
        app.launch()
        waitForLaunch(app)
        NativeNavigation.tab("Profile", in: app).click()
        XCTAssertTrue(app.staticTexts["Platform preservation fixture"].exists)
        XCTAssertEqual(visitedCountryCount(in: app), originalCountries)
    }

    private func mapsakePhotosConsent() throws -> XCUIElement {
        let consent = XCUIApplication(bundleIdentifier: "com.apple.UserNotificationCenter")
        // Native privacy panels are Dialogs, not Windows. AppKit exposes the
        // request text as value and its actions through their native titles.
        let dialog = consent.dialogs.containing(.button, identifier: "Allow Full Access").firstMatch
        guard dialog.waitForExistence(timeout: 30) else {
            capture("Missing native Photos dialog", app: consent)
            XCTFail("Mapsake's Photos permission dialog did not appear")
            throw NSError(domain: "NativeMacDataUITests", code: 1)
        }
        XCTAssertTrue(isMapsakePhotosRequest(dialog), "Only respond to Mapsake's Photos permission request")
        capture("Verified native Mapsake Photos consent", app: consent)
        return dialog
    }

    private func isMapsakePhotosRequest(_ dialog: XCUIElement) -> Bool {
        dialog.staticTexts.matching(NSPredicate(
            format: "value CONTAINS[c] %@ AND value CONTAINS[c] %@",
            "Mapsake", "Photo Library")).firstMatch.exists
    }

    private func dismissPendingMapsakePhotosConsent() {
        // A failed UI assertion can leave native consent alive after the app exits.
        // Dismiss only this app's stale request before resetting its authorization.
        let consent = XCUIApplication(bundleIdentifier: "com.apple.UserNotificationCenter")
        let dialog = consent.dialogs.containing(.button, identifier: "Allow Full Access").firstMatch
        guard dialog.exists, isMapsakePhotosRequest(dialog) else { return }
        let deny = dialog.buttons["Don’t Allow"]
        NativeNavigation.usable(deny)
        deny.click()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 10))
    }

    private func visitedCountryCount(in app: XCUIApplication) -> String {
        let count = app.buttons.matching(NSPredicate(format:
            "label BEGINSWITH %@ AND label ENDSWITH %@", "Visited:", " Countries")).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        return count.label
    }

    private func configure(_ app: XCUIApplication) {
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-theme.mode", ProcessInfo.processInfo.environment["MAPSAKE_TEST_THEME"] ?? "light"]
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        configure(app)
        app.launch()
        waitForLaunch(app)
        return app
    }

    private func waitForLaunch(_ app: XCUIApplication) {
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 30))
        let notes = app.buttons["whatsNew.continue"]
        if notes.exists { NativeNavigation.usable(notes); notes.click() }
        NativeNavigation.usable(NativeNavigation.tab("Profile", in: app))
    }

    private func openFixture(_ name: String, in app: XCUIApplication) {
        let directory = ProcessInfo.processInfo.environment["MAPSAKE_MAC_FIXTURE_DIRECTORY"]!
        app.typeKey("o", modifierFlags: .command)
        let cancel = app.windows.buttons["Cancel"].firstMatch
        NativeNavigation.usable(cancel)
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(directory + "/" + name)
        app.typeKey(.return, modifierFlags: [])
        let open = app.windows.buttons["Open"].firstMatch
        NativeNavigation.usable(open)
        capture("Native file picker selection", app: app)
        open.click()
    }

    private func reveal(_ control: XCUIElement, app: XCUIApplication) {
        let list = app.sheets.collectionViews.firstMatch
        for _ in 0..<20 {
            if control.exists, control.isHittable, !control.frame.isEmpty,
               control.frame.midY >= list.frame.minY + 64,
               control.frame.midY <= list.frame.maxY - 12 { break }
            let above = control.exists && !control.frame.isEmpty && control.frame.midY < list.frame.minY + 64
            list.scroll(byDeltaX: 0, deltaY: above ? 140 : -140)
        }
        NativeNavigation.usable(control)
    }

    private func capture(_ title: String, app: XCUIApplication) {
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = title + " hierarchy"; hierarchy.lifetime = .keepAlways; add(hierarchy)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = title; picture.lifetime = .keepAlways; add(picture)
    }
}
#endif
