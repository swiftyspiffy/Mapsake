import XCTest
import UIKit

/// Actual GPX documents and shipping UI. No seeded routes or parser/commit shortcuts.
@MainActor final class ImportedRoutesUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        #if targetEnvironment(macCatalyst)
        guard ProcessInfo.processInfo.environment["MAPSAKE_DISPOSABLE_MAC_TEST_ACCOUNT"] == "1" else { throw XCTSkip("Dedicated signed-out Mac test account required") }
        #elseif !targetEnvironment(simulator)
        throw XCTSkip("Disposable simulator only")
        #endif
    }
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        let theme = ProcessInfo.processInfo.environment["MAPSAKE_TEST_THEME"] ?? "light"
        #if !targetEnvironment(macCatalyst)
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = theme == "light" ? .portrait : .landscapeLeft }
        #endif
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-theme.mode", theme, "-globe.autoRotate", "NO"]
        app.launch()
        NativeNavigation.exploreIfNeeded(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 40))
        if app.buttons["whatsNew.continue"].exists { app.buttons["whatsNew.continue"].tap() }
        return app
    }
    private func fixture(_ name: String) throws -> URL {
        let bundle = Bundle(for: Self.self)
        return try XCTUnwrap(bundle.url(forResource: name, withExtension: "gpx")
            ?? bundle.url(forResource: name, withExtension: "gpx", subdirectory: "Fixtures/GPX"))
    }
    #if targetEnvironment(macCatalyst)
    private func selectNativeFixture(_ name: String, in app: XCUIApplication) throws {
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(try fixture(name).path)
        app.typeKey(.return, modifierFlags: [])
        let open = app.windows.buttons["Open"].firstMatch
        NativeNavigation.usable(open); open.click()
    }
    #endif
    private func reveal(_ control: XCUIElement, in app: XCUIApplication) {
        #if targetEnvironment(macCatalyst)
        // Scope to the active sheet, excluding the sidebar and Touch Bar. Catalyst
        // can report rows behind the navigation bar as hittable.
        let form = app.sheets.collectionViews.firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 15))
        func visible() -> Bool {
            guard control.exists, control.isHittable else { return false }
            let frame = control.frame
            return !frame.isEmpty && frame.midY >= form.frame.minY + 64
                && frame.midY <= form.frame.maxY - 12
        }
        for _ in 0..<18 where !visible() {
            let above = control.exists && !control.frame.isEmpty
                && control.frame.midY < form.frame.minY + 64
            // The center is often the noninteractive map, which has no native hit
            // point. Send the wheel event over the visible metadata near the bottom.
            form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
                .scroll(byDeltaX: 0, deltaY: above ? 140 : -140)
        }
        XCTAssertTrue(visible(), "The control must be visible inside the active form")
        #else
        for _ in 0..<14 {
            if control.exists, control.isHittable { return }
            let detail = app.descendants(matching: .any)["importedRoutes.form"].firstMatch
            let review = app.descendants(matching: .any)["gpxRoutes.form"].firstMatch
            let scope = detail.exists ? detail : (review.exists ? review : app)
            let start = scope.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            let end = scope.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            start.press(forDuration: 0.1, thenDragTo: end)
        }
        NativeNavigation.usable(control)
        #endif
    }
    private func ready(_ app: XCUIApplication) {
        XCTAssertTrue(app.descendants(matching: .any)["importedRoutes.map"].firstMatch.waitForExistence(timeout: 30))
    }
    private func savedName(in app: XCUIApplication) -> XCUIElement {
        let form = app.descendants(matching: .any)["importedRoutes.form"].firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 30))
        let name = app.textFields["importedRoutes.name"]
        reveal(name, in: app)
        return name
    }
    private func pointCount(_ count: Int, in app: XCUIApplication, saved: Bool = false) {
        let row = app.descendants(matching: .any)[saved ? "importedRoutes.pointCount" : "gpxRoutes.pointCount"].firstMatch
        reveal(row, in: app)
        XCTAssertTrue(row.label.contains(String(count)) || (row.value as? String) == String(count))
    }
    private func capture(_ app: XCUIApplication, _ name: String) {
        #if targetEnvironment(macCatalyst)
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = name; attachment.lifetime = .keepAlways
        #else
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); attachment.name = name; attachment.lifetime = .keepAlways
        #endif
        add(attachment)
    }
    func testSampleGPXOpenSaveRelaunchAndDelete() throws {
        let app = launch(); defer { app.terminate() }
        app.open(try fixture("sample-track"))
        #if targetEnvironment(macCatalyst)
        // Reclaim foreground ownership after native open-file delivery.
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        #endif
        let save = app.buttons["gpxRoutes.save"]
        ready(app)
        capture(app, "Sample path preview")
        pointCount(222, in: app)
        let optionalPlaces = app.switches["gpxRoutes.alsoAddPlaces"]
        reveal(optionalPlaces, in: app); XCTAssertEqual(optionalPlaces.value as? String, "0")
        capture(app, "Sample GPX review")
        reveal(save, in: app); save.tap()
        let name = savedName(in: app)
        // Place the caret at the end and clear the actual value. A simulator
        // Command-A can leave the old text unselected on the 13-inch iPad.
        let originalName = try XCTUnwrap(name.value as? String)
        let end = name.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5))
        #if targetEnvironment(macCatalyst)
        end.click()
        #else
        end.tap()
        #endif
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: originalName.count))
        name.typeText("Test route\n")
        XCTAssertEqual((name.value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), "Test route")
        let rename = app.buttons["importedRoutes.rename"]
        reveal(rename, in: app); rename.tap()
        let visible = app.switches["importedRoutes.visible"]
        reveal(visible, in: app); NativeNavigation.setToggle(visible, on: false)
        XCTAssertEqual(visible.value as? String, "0")
        NativeNavigation.setToggle(visible, on: true); XCTAssertEqual(visible.value as? String, "1")
        capture(app, "Saved sample route and controls")
        reveal(app.buttons["importedRoutes.showOnMap"], in: app); app.buttons["importedRoutes.showOnMap"].tap()
        XCTAssertTrue(app.maps.firstMatch.waitForExistence(timeout: 20))
        for mode in ["Globe", "2D Map"] {
            NativeNavigation.atlasFilter("atlas.baseMap", in: app).tap()
            let button = app.buttons[mode].firstMatch
            #if targetEnvironment(macCatalyst)
            // Select the native menu with its keyboard behavior; XCTest menu
            // traversal times out for this picker. Retain its selected-value evidence.
            app.typeKey(mode == "Globe" ? "g" : "2", modifierFlags: [])
            app.typeKey(.return, modifierFlags: [])
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "Native map-mode selection: \(mode)"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            capture(app, "Selected \(mode) in native Map mode picker")
            #else
            let option = button
            NativeNavigation.usable(option); option.tap()
            #endif
            NativeNavigation.closeAtlasFilters(in: app)
            // MapKit finishes camera/projection rendering outside XCTest's UIKit idle wait.
            Thread.sleep(forTimeInterval: 2)
            capture(app, "Sample path on \(mode)")
        }
        app.terminate(); app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 40))
        // Reopening identical bytes must reach the same renamed route without creating a copy.
        #if targetEnvironment(macCatalyst)
        // Each isolated Mac journey exercises external open-file once. Reimport
        // through the real native picker to avoid a second XCTest URL launch.
        NativeNavigation.tab("Atlas", in: app).tap()
        NativeNavigation.atlasFilter("atlas.importedRoutes", in: app).tap()
        NativeNavigation.usable(app.buttons["importedRoutes.import"]); app.buttons["importedRoutes.import"].tap()
        NativeNavigation.usable(app.buttons["gpxRoutes.chooseFile"]); app.buttons["gpxRoutes.chooseFile"].tap()
        try selectNativeFixture("sample-track", in: app)
        #else
        app.open(try fixture("sample-track"))
        #endif
        ready(app); reveal(save, in: app); save.tap()
        XCTAssertEqual(savedName(in: app).value as? String, "Test route")
        let delete = app.buttons["importedRoutes.delete"]
        reveal(delete, in: app); delete.tap()
        #if targetEnvironment(macCatalyst)
        let confirmation = app.sheets["alert"].buttons["Delete"]
        NativeNavigation.usable(confirmation); confirmation.click()
        #else
        NativeNavigation.usable(app.alerts.buttons["Delete"]); app.alerts.buttons["Delete"].tap()
        #endif
        XCTAssertTrue(name.waitForNonExistence(timeout: 10))
    }
    #if targetEnvironment(simulator)
    /// Seed only this disposable simulator's Files-provider folder, using the downloaded fixture
    /// bytes. The application still receives the document from the native picker and reviews it.
    private func stageFilesFixture() throws {
        let env = ProcessInfo.processInfo.environment
        let host = try XCTUnwrap(env["SIMULATOR_HOST_HOME"])
        let udid = try XCTUnwrap(env["SIMULATOR_UDID"])
        let groups = URL(fileURLWithPath: host).appendingPathComponent("Library/Developer/CoreSimulator/Devices/\(udid)/data/Containers/Shared/AppGroup")
        let folders = try FileManager.default.contentsOfDirectory(at: groups, includingPropertiesForKeys: nil)
        let provider = try XCTUnwrap(folders.first { folder in
            let info = folder.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
            guard let data = try? Data(contentsOf: info), let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return false }
            return dict["MCMMetadataIdentifier"] as? String == "group.com.apple.FileProvider.LocalStorage"
        })
        let directory = provider.appendingPathComponent("File Provider Storage/Mapsake GPX tests")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent("Sample track.gpx")
        try Data(contentsOf: fixture("sample-track")).write(to: destination, options: .atomic)
    }
    #endif
    func testSelectSampleGPXInFilesPicker() throws {
        let app = launch(); defer { app.terminate() }
        NativeNavigation.tab("Atlas", in: app).tap()
        NativeNavigation.usable(app.buttons["atlas.recordButton"]); app.buttons["atlas.recordButton"].tap()
        NativeNavigation.usable(app.buttons["record.gpxRoutes"]); app.buttons["record.gpxRoutes"].tap()
        NativeNavigation.usable(app.buttons["importedRoutes.import"]); app.buttons["importedRoutes.import"].tap()
        // Initialize the provider using the real picker before installing its test document.
        let choose = app.buttons["gpxRoutes.chooseFile"]
        NativeNavigation.usable(choose); choose.tap()
        #if targetEnvironment(macCatalyst)
        try selectNativeFixture("sample-track", in: app)
        #else
        try stageFilesFixture()
        let browse = app.buttons["Browse"].firstMatch
        if browse.waitForExistence(timeout: 3) { browse.tap() }
        let phone = app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", ["On My iPhone", "On My iPad"])).firstMatch
        if phone.waitForExistence(timeout: 5) { phone.tap() }
        let folder = app.cells.matching(NSPredicate(format: "identifier BEGINSWITH %@", "Mapsake GPX tests")).firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 10)); folder.tap()
        capture(app, "GPX Files folder contents")
        let file = app.cells.matching(NSPredicate(format: "label CONTAINS %@", "Sample track")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 10)); file.tap()
        #endif
        ready(app)
        pointCount(222, in: app)
        capture(app, "Sample file selected through native Files picker")
        let save = app.buttons["gpxRoutes.save"]; reveal(save, in: app); save.tap()
        _ = savedName(in: app)
    }
    func testRealFilePickerCancellationAndOptionalPlaces() throws {
        let app = launch(); defer { app.terminate() }
        app.open(try fixture("sample-segments"))
        #if targetEnvironment(macCatalyst)
        // Reclaim foreground ownership after native open-file delivery.
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        #endif
        let choose = app.buttons["gpxRoutes.chooseFile"]
        ready(app)
        NativeNavigation.usable(choose); choose.tap()
        #if targetEnvironment(macCatalyst)
        let cancel = app.windows.buttons["Cancel"].firstMatch
        #else
        let cancel = app.buttons["Cancel"].firstMatch
        #endif
        XCTAssertTrue(cancel.waitForExistence(timeout: 15))
        capture(app, "Native GPX Files picker")
        cancel.tap()
        ready(app)
        pointCount(303, in: app)
        let optional = app.switches["gpxRoutes.alsoAddPlaces"]
        reveal(optional, in: app); NativeNavigation.setToggle(optional, on: true)
        let save = app.buttons["gpxRoutes.save"]
        reveal(save, in: app); save.tap()
        // The existing import review must open after saving the independent route.
        let review = app.staticTexts["Here's what we found.\nEdit or add your countries"]
        XCTAssertTrue(review.waitForExistence(timeout: 40))
        capture(app, "Optional places review after multi-segment import")
        app.buttons["import.review.cancel"].tap()
        NativeNavigation.tab("Atlas", in: app).tap()
        let library = NativeNavigation.atlasFilter("atlas.importedRoutes", in: app)
        library.tap()
        let route = app.buttons["importedRoutes.route.27d279d50fa36612965176eb0ba97b5aa4fea71d2fe4591b53ac02d2ac74f412"]
        NativeNavigation.usable(route); route.tap()
        _ = savedName(in: app)
        pointCount(303, in: app, saved: true)
    }
}
