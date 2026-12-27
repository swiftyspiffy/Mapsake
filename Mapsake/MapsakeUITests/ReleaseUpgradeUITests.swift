import XCTest

/// ci/release-upgrade-smoke.sh owns the disposable simulator. The first method runs
/// against the previous Release binary; the second runs after an in-place install.
/// Neither app gets benchmark flags, fixture seeding, nor a database reset.
final class ReleaseUpgradeUITests: XCTestCase {
    private let savedName = "Release upgrade preservation"

    func testPreparePreviousReleaseThroughRealUI() throws {
        #if RELEASE_LAUNCH_TEST && targetEnvironment(simulator)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = application()
        app.launch()
        let explore = app.buttons["Explore Mapsake first"]
        XCTAssertTrue(explore.waitForExistence(timeout: 30))
        for _ in 0..<4 where !explore.isHittable { app.swipeUp() }
        usable(explore)
        capture("Previous Release first-run onboarding")
        explore.tap()
        let skip = app.buttons["Skip"]
        if skip.waitForExistence(timeout: 15) { skip.tap() }
        usable(app.buttons["atlas.search"])
        // Build 99 has the separately documented top-tab/banner overlap. Dismiss
        // only in this OLD-build setup phase; the current fresh-launch tests must
        // continue proving navigation works with the warning left visible.
        let dismissWarning = app.buttons["syncWarning.dismiss"]
        if dismissWarning.exists, dismissWarning.isHittable { dismissWarning.tap() }
        NativeNavigation.tab("Profile", in: app).tap()
        usable(app.buttons["profile.edit"])
        app.buttons["profile.edit"].tap()
        let name = app.textFields["Your name"]
        usable(name)
        name.tap()
        let oldName = name.value as? String ?? ""
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: oldName.count))
        name.typeText(savedName)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts[savedName].waitForExistence(timeout: 10))
        capture("Previous Release saved profile before in-place upgrade")
        app.terminate()
        #else
        throw XCTSkip("Only run on the upgrade lane's disposable simulator")
        #endif
    }

    func testExistingInstallSurvivesUpdateRotationAndRelaunch() throws {
        try verifyUpdate(expectsAnnouncement: true)
    }

    func testMaintenanceUpdatePreservesProfileWithoutRepeatingAnnouncement() throws {
        try verifyUpdate(expectsAnnouncement: false)
    }

    private func verifyUpdate(expectsAnnouncement: Bool) throws {
        #if RELEASE_LAUNCH_TEST && targetEnvironment(simulator)
        continueAfterFailure = false
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = application()
        var acknowledgedReleaseNotes = false
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait, .landscapeRight] {
            XCUIDevice.shared.orientation = orientation
            app.launch()
            // A feature release shows its announcement once. A maintenance update keeps the seen key.
            // Exercise that UI, never pre-seed its preference or dismiss arbitrary warnings.
            let releaseNotes = app.staticTexts["Here's what changed in this update."]
            if releaseNotes.waitForExistence(timeout: 5) {
                XCTAssertTrue(expectsAnnouncement, "A maintenance update must not repeat the previous announcement")
                XCTAssertFalse(acknowledgedReleaseNotes, "Release notes must not reappear after acknowledgement")
                usable(app.buttons["Continue"])
                usable(app.staticTexts["Places and plans"])
                for title in ["1.24.0", "Flight connections", "Lived calendar", "Destination lists", "Travel workspace"] {
                    XCTAssertTrue(app.staticTexts[title].exists, "Missing announcement: \(title)")
                }
                capture("Updated Release notes before acknowledgement")
                app.buttons["Continue"].tap()
                XCTAssertTrue(releaseNotes.waitForNonExistence(timeout: 10))
                acknowledgedReleaseNotes = true
            }
            // These are existing persisted user inputs, not launch-argument fixtures.
            // Never auto-complete onboarding here: it would hide a reset store.
            usable(app.buttons["profile.edit"])
            XCTAssertTrue(app.staticTexts[savedName].exists, "An update must retain the saved profile")
            XCTAssertFalse(app.buttons["Explore Mapsake first"].exists)
            NativeNavigation.tab("Atlas", in: app).tap()
            usable(app.buttons["atlas.search"])
            capture("Updated Release Atlas, orientation \(orientation.rawValue)")
            XCUIDevice.shared.press(.home)
            app.activate()
            usable(app.buttons["atlas.search"])
            // Wide orientation keeps all native top tabs visible without relying
            // on an offscreen tab's misleading accessibility isHittable value.
            XCUIDevice.shared.orientation = .landscapeLeft
            NativeNavigation.tab("Profile", in: app).tap()
            usable(app.buttons["profile.edit"])
            XCTAssertTrue(app.staticTexts[savedName].exists)
            capture("Updated Release retained profile")
            app.terminate()
        }
        XCTAssertEqual(acknowledgedReleaseNotes, expectsAnnouncement, "Unexpected upgrade announcement state")
        #else
        throw XCTSkip("Only run on the upgrade lane's disposable simulator")
        #endif
    }

    private func application() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        return app
    }

    private func usable(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            element.exists && element.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 30), .completed,
                       "Shipping Release UI must become interactive", file: file, line: line)
    }

    private func capture(_ name: String) {
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
