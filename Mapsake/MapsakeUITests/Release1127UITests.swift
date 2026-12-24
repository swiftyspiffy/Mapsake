import XCTest

final class Release1127UITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testTripCoverCanBeSelectedAdjustedSavedAndReopened() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Synthetic trip and sample Photos library only")
        #endif
        let app = XCUIApplication()
        let tripName = "Cover fixture \(UUID().uuidString.prefix(8))"
        BenchUI.launch(app, scenario: "trips.coverSelection@\(BenchUI.fixtureTier)",
            additionalArguments: ["-benchDataProfile", "manualOnly"])
        BenchUI.tapTab(app, 1)
        app.buttons["Trips"].tap()
        let add = app.buttons["travelHistory.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        let place = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "travelHistory.add.place.")).firstMatch
        XCTAssertTrue(place.waitForExistence(timeout: 10))
        place.tap()
        let name = app.textFields["Trip name"]
        name.tap()
        name.typeText(tripName)
        app.buttons["travelHistory.add.save"].tap()
        let row = app.staticTexts[tripName].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        // Measure cover selection from the settled trips list, not unrelated Passport startup.
        BenchUI.flushAndResume(app)
        row.tap()
        let choose = app.buttons["Choose a photo"]
        for _ in 0..<8 where !choose.isHittable { app.swipeUp() }
        XCTAssertTrue(choose.isHittable)
        choose.tap()
        // PHPicker exposes image elements, while the covered SwiftUI Form still exposes cells.
        // Wait for an actual sample photo instead of tapping a cell behind the loading sheet.
        let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH %@", "Photo,")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15), "Use the simulator's sample Photos library")
        capture(app, "Photos picker before selection")
        // Repeated presentation and cancellation reproduce the reported Choose picture path.
        // Cancel belongs to the foremost Photos sheet, not the covered trip editor.
        let cancelPicker = app.navigationBars.matching(NSPredicate(
            format: "identifier IN %@", ["Photos", "PUSidebarView"]))
            .buttons["Cancel"].firstMatch
        XCTAssertTrue(cancelPicker.waitForExistence(timeout: 10))
        cancelPicker.tap()
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        XCTAssertTrue(choose.isHittable)
        choose.tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 15))
        // PHPicker's remote image elements report isHittable=false on iOS 26.3 even when
        // visibly on screen (retained screenshot evidence). Tap the actual element's center,
        // not a fixed screen point, and still require editor/save/relaunch outcomes below.
        XCTAssertTrue(app.frame.contains(CGPoint(x: photo.frame.midX, y: photo.frame.midY)),
                      "Photo \(photo.frame) must have a visible center inside \(app.frame)")
        XCTAssertGreaterThan(photo.frame.width, 40)
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let rotate = app.buttons["tripCover.rotateRight"]
        XCTAssertTrue(rotate.waitForExistence(timeout: 20), "A local cover must not wait for iCloud mapping")
        rotate.tap()
        app.buttons["tripCover.reset"].tap()
        capture(app, "Responsive trip cover editor")
        app.buttons["Done"].tap()
        app.buttons["Save"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        BenchUI.flush(app)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["bench.atlasReady"].waitForExistence(timeout: 60))
        BenchUI.tapTab(app, 1)
        app.buttons["Trips"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let change = app.buttons["Change photo"]
        for _ in 0..<8 where !change.isHittable { app.swipeUp() }
        XCTAssertTrue(change.isHittable, "The saved cover must survive a cold relaunch")
        capture(app, "Trip cover retained after relaunch")
        change.tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 15))
        XCTAssertTrue(cancelPicker.waitForExistence(timeout: 10))
        cancelPicker.tap()
        XCTAssertTrue(change.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Adjust photo"].exists, "Cancelling replacement keeps the saved cover")
        app.buttons["Cancel"].tap()
        app.terminate()
    }

    func testMemoryFallbackShowsRecoveryInsteadOfEditableEmptyAtlas() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Recovery fixture is restricted to disposable simulators")
        #endif
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "storage.recoveryShell@\(BenchUI.fixtureTier)",
            additionalArguments: ["-syncIssueFixture", "memory"], waitForAtlas: false,
            releaseNotesTimeout: 0.1)
        let recovery = app.descendants(matching: .any).matching(identifier: "storage.recovery").firstMatch
        XCTAssertTrue(recovery.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Your saved data could not be opened"].exists)
        XCTAssertFalse(app.buttons["atlas.recordButton"].exists)
        XCTAssertFalse(app.buttons["travelHistory.add"].exists)
        capture(app, "Read-only recovery after persistent storage failure")
        app.terminate()
        BenchUI.launch(app, scenario: "storage.recoveryReturn@\(BenchUI.fixtureTier)")
        XCTAssertFalse(recovery.exists)
        XCTAssertTrue(app.buttons["atlas.recordButton"].exists)
        app.terminate()
    }

    func testTimeZonesRetainGlobeAndAllowFlatMapWithoutLeavingAtlas() {
        let app = XCUIApplication()
        defer { XCUIDevice.shared.orientation = .portrait }
        BenchUI.launch(app, scenario: "atlas.timeZoneProjection@\(BenchUI.fixtureTier)",
                       additionalArguments: ["-globe.autoRotate", "NO"])
        BenchUI.flushAndResume(app)
        let menu = app.buttons["atlas.filters"]
        let configuration = app.staticTexts["bench.atlasConfigurationKind"]
        XCTAssertTrue(configuration.waitForExistence(timeout: 10))
        if !configuration.label.contains("Globe") {
            menu.tap()
            NativeNavigation.atlasFilter("atlas.baseMap", in: app).tap()
            BenchUI.tapAndWaitForAtlasRender(app.buttons["Globe"], in: app, timeout: 30)
            NativeNavigation.closeAtlasFilters(in: app)
        }
        menu.tap()
        BenchUI.tapAndWaitForAtlasRender(NativeNavigation.atlasFilter("atlas.timeZone.toggle", in: app), in: app, timeout: 30)
        XCTAssertTrue(app.textFields["atlas.timeZone.search"].waitForExistence(timeout: 15))
        XCTAssertTrue(configuration.label.contains("Globe"), configuration.label)
        let overlays = app.staticTexts["bench.atlasOverlayCount"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let count = Int(overlays.label) ?? 0
            return (10...12).contains(count)
        }, object: overlays)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 30), .completed)
        capture(app, "Time zones on the Atlas globe")

        for _ in 0..<2 {
            menu.tap()
            NativeNavigation.atlasFilter("atlas.baseMap", in: app).tap()
            BenchUI.tapAndWaitForAtlasRender(app.buttons["2D Map"], in: app, timeout: 30)
            NativeNavigation.closeAtlasFilters(in: app)
            XCTAssertEqual(configuration.label, "flatStandard")
            XCTAssertTrue(app.textFields["atlas.timeZone.search"].exists)
            capture(app, "Time zones on the flat Atlas")
            menu.tap()
            NativeNavigation.atlasFilter("atlas.baseMap", in: app).tap()
            BenchUI.tapAndWaitForAtlasRender(app.buttons["Globe"], in: app, timeout: 30)
            NativeNavigation.closeAtlasFilters(in: app)
            XCTAssertTrue(configuration.label.contains("Globe"))
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(app, wide: true)
        capture(app, "Time-zone globe controls in landscape")
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        XCTAssertTrue(menu.isHittable)
        let search = app.textFields["atlas.timeZone.search"]
        XCTAssertTrue(search.exists)
        // iPad's adaptive sidebar can leave XCTest's hittable flag stale after rotation.
        // Verify actual typing and filtering, not just that accessibility hint.
        XCTAssertTrue(app.frame.contains(CGPoint(x: search.frame.midX, y: search.frame.midY)))
        search.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        search.typeText("Berlin\n")
        XCTAssertEqual(search.value as? String, "Berlin")
        capture(app, "Working landscape time-zone search")
        XCUIDevice.shared.orientation = .portrait
        waitForLayout(app, wide: false)
        menu.tap()
        BenchUI.tapAndWaitForAtlasRender(NativeNavigation.atlasFilter("atlas.timeZone.toggle", in: app), in: app, timeout: 30)
        XCTAssertTrue(configuration.label.contains("Globe"), "Leaving Time Zones retains the selected projection")
        XCTAssertTrue(app.buttons["atlas.recordButton"].exists)
        BenchUI.flush(app)
        app.terminate()
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        // App snapshots can retain a portrait crop after rotation; capture the whole display.
        let evidence = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        evidence.name = name
        evidence.lifetime = .keepAlways
        add(evidence)
    }

    private func waitForLayout(_ app: XCUIApplication, wide: Bool) {
        let layout = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = app.windows.firstMatch.frame
            return !frame.isEmpty && (frame.width > frame.height) == wide
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [layout], timeout: 10), .completed)
        // UIKit reports its new bounds before finishing the rotation compositor transition.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }
}
