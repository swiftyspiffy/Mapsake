import XCTest
import CoreLocation
import UIKit

/// Run using ci/release-launch-smoke.sh on a NEW disposable simulator. Unlike BenchUI,
/// this exercises the shipping startup, persistent store and first-run UI without fixtures.
final class ReleaseLaunchUITests: XCTestCase {
    func testRemoteAISourcePolicyIsVisibleBeforeEnablingAccess() throws {
        #if RELEASE_LAUNCH_TEST && targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        let theme = ProcessInfo.processInfo.environment["MAPSAKE_TEST_THEME"] ?? "light"
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-theme.mode", theme]
        app.launch()
        defer { XCUIDevice.shared.orientation = .portrait; app.terminate() }
        let explore = app.buttons["Explore Mapsake first"]
        if explore.waitForExistence(timeout: 30) {
            for _ in 0..<4 where !explore.isHittable { app.swipeUp() }
            explore.tap()
            let skip = app.buttons["Skip"]
            if skip.waitForExistence(timeout: 15) { skip.tap() }
        }
        let notes = app.buttons["whatsNew.continue"]
        if notes.waitForExistence(timeout: 2) { notes.tap() }
        if ProcessInfo.processInfo.environment["MAPSAKE_TEST_LANDSCAPE"] == "1" {
            XCUIDevice.shared.orientation = .landscapeLeft
            let landscape = NSPredicate { _, _ in
                let frame = app.windows.firstMatch.frame
                return frame.width > frame.height
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: landscape, object: nil)], timeout: 15), .completed)
        }
        openLabsSettings(app)
        waitUntilUsable(app.buttons["settings.category.security"]); app.buttons["settings.category.security"].tap()
        waitUntilUsable(app.buttons["Remote AI Access"]); app.buttons["Remote AI Access"].tap()
        let policy = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Google-derived data and records")).firstMatch
        XCTAssertTrue(policy.waitForExistence(timeout: 10))
        XCTAssertTrue(policy.label.contains("Google-derived data"))
        XCTAssertTrue(policy.label.contains("unverified sources"))
        XCTAssertEqual(app.switches["remoteMCP.enabled"].value as? String, "0")
        XCTAssertFalse(app.alerts.firstMatch.exists)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Remote AI source policy, \(theme)"; shot.lifetime = .keepAlways; add(shot)
        #else
        throw XCTSkip("Shipping Release simulator only")
        #endif
    }

    func testGoogleCalendarReviewGateKeepsDeviceCalendarAndDriveAvailable() throws {
        #if RELEASE_LAUNCH_TEST && targetEnvironment(simulator) && !GOOGLE_CALENDAR_REVIEW
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        let explore = app.buttons["Explore Mapsake first"]
        if explore.waitForExistence(timeout: 30) {
            for _ in 0..<4 where !explore.isHittable { app.swipeUp() }
            explore.tap()
            let skip = app.buttons["Skip"]
            if skip.waitForExistence(timeout: 15) { skip.tap() }
        }
        let updateNotes = app.buttons["whatsNew.continue"]
        if updateNotes.waitForExistence(timeout: 2) { updateNotes.tap() }
        revealTab("Atlas", in: app).tap()
        let record = app.buttons["atlas.recordButton"]
        waitUntilUsable(record); record.tap()
        let calendar = app.buttons["record.googleCalendar"].firstMatch
        for _ in 0..<8 where !calendar.isHittable { app.swipeUp() }
        waitUntilUsable(calendar); calendar.tap()
        let connect = app.buttons["calendars.google.connect"]
        XCTAssertTrue(connect.waitForExistence(timeout: 10))
        XCTAssertFalse(connect.isEnabled, "Shipping Release cannot start unverified Google consent")
        XCTAssertTrue(app.staticTexts["calendars.google.pendingReview"].exists)
        XCTAssertTrue(app.buttons["calendars.device.connect"].isEnabled)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Google Calendar consent paused, Device calendar available"
        screenshot.lifetime = .keepAlways; add(screenshot)
        app.navigationBars["Calendar destinations"].buttons.element(boundBy: 0).tap()
        let drive = app.buttons["record.googleDrive"]
        for _ in 0..<8 where !drive.isHittable { app.swipeUp() }
        try XCTSkipUnless(drive.exists, "Requires a configured Google Drive client")
        waitUntilUsable(drive); drive.tap()
        XCTAssertTrue(app.buttons["drive.choosePhotos"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["drive.choosePhotos"].isEnabled)
        #else
        throw XCTSkip("Fresh shipping Release simulator only, without review consent enabled")
        #endif
    }

    func testSaverReceivesSimulatedMovementWhileAppIsBackgrounded() throws {
        #if RELEASE_LAUNCH_TEST && targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        device.location = XCUILocation(location: CLLocation(latitude: 37, longitude: -122))
        app.launchArguments = ["-labs.movement", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { device.location = nil; app.terminate() }
        let explore = app.buttons["Explore Mapsake first"]
        if explore.waitForExistence(timeout: 30) {
            for _ in 0..<4 where !explore.isHittable { app.swipeUp() }
            explore.tap()
            let skip = app.buttons["Skip"]
            if skip.waitForExistence(timeout: 15) { skip.tap() }
        }
        revealTab("Atlas", in: app).tap()
        waitUntilUsable(app.buttons["atlas.movementButton"]); app.buttons["atlas.movementButton"].tap()
        XCTAssertTrue(app.navigationBars["Movement settings"].waitForExistence(timeout: 10))
        let quality = app.descendants(matching: .any)["movement.captureQuality"].firstMatch
        waitUntilUsable(quality); quality.tap()
        let saver = app.buttons["Battery Saver"].firstMatch
        waitUntilUsable(saver); saver.tap()
        waitUntilUsable(app.buttons["movement.settings.recording"]); app.buttons["movement.settings.recording"].tap()
        waitUntilUsable(app.buttons["movement.confirmEnable"]); app.buttons["movement.confirmEnable"].tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // Native Location and Motion prompts, only on a fresh disposable simulator.
        for _ in 0..<3 {
            let alert = springboard.alerts.firstMatch
            if !alert.waitForExistence(timeout: 3) { break }
            let whileUsing = alert.buttons["Allow While Using App"]
            if whileUsing.exists { whileUsing.tap() }
            else if alert.buttons["Allow"].exists { alert.buttons["Allow"].tap() }
            else if alert.buttons["OK"].exists { alert.buttons["OK"].tap() }
            else { XCTFail("Unexpected permission prompt: \(alert.debugDescription)"); return }
        }
        device.location = XCUILocation(location: CLLocation(latitude: 37, longitude: -121.999))
        XCTAssertTrue(app.staticTexts["Last observation"].waitForExistence(timeout: 20), "Native location delivery must start before backgrounding")
        XCTAssertEqual(app.buttons["movement.enable"].label, "Turn off recording")
        device.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        // Exercise real Core Location delivery beyond both the old 20-second cutoff and
        // the 60-second diagnostic flush, with no app activation between observations.
        for n in 1...12 {
            Thread.sleep(forTimeInterval: 6)
            XCTAssertEqual(app.state, .runningBackground)
            device.location = XCUILocation(location: CLLocation(latitude: 37, longitude: -121.999 + Double(n) * 0.002))
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Native simulated route delivered with Mapsake backgrounded"; shot.lifetime = .keepAlways; add(shot)
        app.activate()
        waitUntilUsable(app.buttons["movement.enable"])
        XCTAssertEqual(app.buttons["movement.enable"].label, "Turn off recording")
        let pause = app.buttons["movement.pause.menu"]
        waitUntilUsable(pause); pause.tap()
        app.buttons["Pause for one hour"].tap()
        let resume = app.buttons["movement.pause.resume"]
        waitUntilUsable(resume)
        let paused = XCTAttachment(screenshot: app.screenshot())
        paused.name = "Timed pause on this device"; paused.lifetime = .keepAlways; add(paused)
        resume.tap()
        XCTAssertTrue(resume.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.buttons["movement.enable"].label, "Turn off recording")
        app.buttons["movement.enable"].tap()
        XCTAssertEqual(app.buttons["movement.enable"].label, "Enable recording")
        device.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        Thread.sleep(forTimeInterval: 3) // Allow normal background preference delivery before XCTest terminates the process.
        // The runner reads only allowlisted persisted capture counters after this method,
        // and requires multiple accepted background observations before declaring a pass.
        #else
        throw XCTSkip("Dedicated disposable Release iPhone simulator only")
        #endif
    }

    func testMovementLabsGatesDiscoveryFeedbackAndPreservesHistory() throws {
        #if RELEASE_LAUNCH_TEST && targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        let theme = ProcessInfo.processInfo.environment["MAPSAKE_TEST_THEME"] ?? "light"
        // Populate only the disposable in-memory history. Do not set the Labs preference:
        // exercise its real default, native toggle, persistence, and all navigation below.
        app.launchArguments = ["-movementPreview", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-theme.mode", theme]
        app.launch()
        if ProcessInfo.processInfo.environment["MAPSAKE_MOVEMENT_LANDSCAPE"] == "1" { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { XCUIDevice.shared.orientation = .portrait; app.terminate() }
        waitUntilUsable(app.buttons["atlas.recordButton"])
        waitUntilUsable(app.buttons["atlas.movementButton"])
        assertLabsLayer(app, enabled: true)
        openLabsFeedback(app, enabled: true)
        labsBackToSettings(app)
        setLabs(app, enabled: false)
        closeLabsSettings(app)
        revealTab("Atlas", in: app).tap()
        XCTAssertFalse(app.buttons["atlas.movementButton"].exists)
        assertLabsLayer(app, enabled: false)
        openLabsFeedback(app, enabled: false)
        labsBackToSettings(app)
        setLabs(app, enabled: true)
        closeLabsSettings(app)
        revealTab("Atlas", in: app).tap()
        waitUntilUsable(app.buttons["atlas.movementButton"])
        assertLabsLayer(app, enabled: true)
        assertLabsHistory(app)
        openLabsFeedback(app, enabled: true)
        labsBackToSettings(app)
        setLabs(app, enabled: false)
        closeLabsSettings(app)
        revealTab("Atlas", in: app).tap()
        XCTAssertFalse(app.buttons["atlas.movementButton"].exists)
        assertLabsLayer(app, enabled: false)
        openLabsFeedback(app, enabled: false)
        labsBackToSettings(app)
        setLabs(app, enabled: true)
        closeLabsSettings(app)
        revealTab("Atlas", in: app).tap()
        assertLabsHistory(app) // Disabling Labs must preserve the original populated history.
        openLabsSettings(app)
        setLabs(app, enabled: false)
        closeLabsSettings(app)
        app.terminate(); app.launch()
        if !app.navigationBars["Settings"].waitForExistence(timeout: 3) {
            waitUntilUsable(NativeNavigation.profileSettings(in: app)); NativeNavigation.profileSettings(in: app).tap()
        }
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        XCTAssertEqual(labsToggle(app).value as? String, "0", "Off persists across relaunch")
        let persisted = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        persisted.name = "Labs stays off after relaunch"; persisted.lifetime = .keepAlways; add(persisted)
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists,
                       "Revealing or hiding Labs must never request recording permissions")
        #else
        throw XCTSkip("Dedicated disposable Release simulator only")
        #endif
    }

    private func openLabsSettings(_ app: XCUIApplication) {
        revealTab("Profile", in: app).tap()
        waitUntilUsable(NativeNavigation.profileSettings(in: app)); NativeNavigation.profileSettings(in: app).tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
    }

    private func setLabs(_ app: XCUIApplication, enabled: Bool) {
        let toggle = labsToggle(app)
        XCTAssertEqual(toggle.value as? String, enabled ? "0" : "1")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, enabled ? "1" : "0")
        XCTAssertFalse(app.alerts.firstMatch.exists, "Visibility changes must not request recording permission")
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists,
                       "Visibility changes must not request system permission")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Movement Labs \(enabled ? "on" : "off")"; shot.lifetime = .keepAlways; add(shot)
    }

    private func labsToggle(_ app: XCUIApplication) -> XCUIElement {
        waitUntilUsable(app.buttons["settings.category.support"]); app.buttons["settings.category.support"].tap()
        waitUntilUsable(app.buttons["About Mapsake"]); app.buttons["About Mapsake"].tap()
        waitUntilUsable(app.buttons["Advanced"]); app.buttons["Advanced"].tap()
        let toggle = app.switches["advanced.labs.movement"]
        waitUntilUsable(toggle)
        return toggle
    }

    private func labsBackToSettings(_ app: XCUIApplication) {
        // An iPad can also expose Profile's bar behind the Settings sheet. Pop only
        // the named Settings destinations, never the first bar in the whole app.
        if app.navigationBars["Feedback"].exists {
            app.navigationBars["Feedback"].buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["Support"].waitForExistence(timeout: 10))
        }
        if app.navigationBars["Advanced"].exists {
            app.navigationBars["Advanced"].buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["About Mapsake"].waitForExistence(timeout: 10))
        }
        if app.navigationBars["About Mapsake"].exists {
            app.navigationBars["About Mapsake"].buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["Support"].waitForExistence(timeout: 10))
        }
        if app.navigationBars["Support"].exists {
            app.navigationBars["Support"].buttons.element(boundBy: 0).tap()
        }
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
    }

    private func closeLabsSettings(_ app: XCUIApplication) {
        labsBackToSettings(app)
        app.navigationBars["Settings"].buttons["Done"].tap()
    }

    private func assertLabsLayer(_ app: XCUIApplication, enabled: Bool) {
        let menu = app.buttons["atlas.filters"]
        waitUntilUsable(menu); menu.tap()
        _ = NativeNavigation.atlasFilter("atlas.photoRoutes.toggle", in: app)
        XCTAssertTrue(app.switches["atlas.photoRoutes.toggle"].exists)
        XCTAssertEqual(app.switches["atlas.movement.toggle"].exists, enabled)
        NativeNavigation.closeAtlasFilters(in: app)
    }

    private func assertLabsHistory(_ app: XCUIApplication) {
        waitUntilUsable(app.buttons["atlas.movementButton"]); app.buttons["atlas.movementButton"].tap()
        if app.navigationBars["Movement settings"].waitForExistence(timeout: 3) {
            app.navigationBars["Movement settings"].buttons["Done"].tap()
        }
        waitUntilUsable(app.buttons["movement.tab.timeline"]); app.buttons["movement.tab.timeline"].tap()
        let period = app.descendants(matching: .any)["movement.period"].firstMatch
        waitUntilUsable(period); period.tap(); app.descendants(matching: .any)["Last 30 days"].firstMatch.tap()
        revealMovementControl(app.staticTexts["Train"].firstMatch, in: app, towardsBottom: true)
        XCTAssertTrue(app.staticTexts["Train"].firstMatch.exists)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Labs preserves saved Movement history"; shot.lifetime = .keepAlways; add(shot)
        app.navigationBars["Movement"].buttons["Done"].tap()
    }

    private func openLabsFeedback(_ app: XCUIApplication, enabled: Bool) {
        openLabsSettings(app)
        app.buttons["settings.category.support"].tap()
        waitUntilUsable(app.buttons["settings.destination.feedback"]); app.buttons["settings.destination.feedback"].tap()
        let send = app.buttons["feedback.send"]
        revealMovementControl(send, in: app, towardsBottom: true, requiresHit: false, containerIdentifier: "feedback.form")
        XCTAssertTrue(send.exists)
        let toggle = app.switches["feedback.includeMovementData"]
        XCTAssertEqual(toggle.exists, enabled)
        if enabled {
            revealMovementControl(toggle, in: app, towardsBottom: false, containerIdentifier: "feedback.form")
            XCTAssertEqual(toggle.value as? String, "0")
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            XCTAssertEqual(toggle.value as? String, "1")
            let period = app.descendants(matching: .any)["Movement period"].firstMatch
            XCTAssertTrue(period.waitForExistence(timeout: 5))
        } else {
            XCTAssertFalse(app.descendants(matching: .any)["Movement period"].firstMatch.exists)
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Movement feedback \(enabled ? "available" : "hidden")"; shot.lifetime = .keepAlways; add(shot)
        // Never submit feedback from a synthetic interaction test.
    }

    func testRealFirstLaunchPhotosDenied() throws {
        try firstLaunchPhotos(allow: false)
    }

    func testRealFirstLaunchPhotosAllowedSampleLibrary() throws {
        try firstLaunchPhotos(allow: true)
    }

    func testRealFirstLaunchPhotosLimitedSampleLibrary() throws {
        try firstLaunchPhotos(allow: true, limited: true)
    }

    private func firstLaunchPhotos(allow: Bool, limited: Bool = false) throws {
        #if RELEASE_LAUNCH_TEST && targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        let permission = limited
            ? NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "Select Photos", "Limit Access")
            : (allow ? NSPredicate(format: "label == %@", "Allow Full Access")
                : NSPredicate(format: "label == %@ OR label == %@", "Don't Allow", "Don’t Allow"))
        app.launch()
        let build = app.buttons["Build from my Photos"]
        XCTAssertTrue(build.waitForExistence(timeout: 30))
        for _ in 0..<4 where !build.isHittable { app.swipeUp() }
        waitUntilUsable(build)
        build.tap()

        // Exercise the real system permission prompt, not a benchmark injection or
        // a pre-granted authorization. The shell lane creates a fresh simulator
        // for EACH method so neither permission nor onboarding state can leak.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let photoLibrary = NSPredicate(format: "label CONTAINS[c] %@", "photo library")
        let systemButton = springboard.alerts.containing(photoLibrary).buttons.matching(permission).firstMatch
        let appButton = app.alerts.containing(photoLibrary).buttons.matching(permission).firstMatch
        let prompt = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            systemButton.exists || appButton.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [prompt], timeout: 30), .completed)
        let choice = systemButton.exists ? systemButton : appButton
        // iPadOS 27 exposes the alert's buttons before its entrance animation
        // settles. A tap at that stale frame can miss and leave consent unanswered.
        // Scope to Photos (not another Don't Allow), wait for stable geometry, and
        // prove the prompt closed before judging the app's authorization handling.
        var lastFrame = CGRect.null
        var stableSince = Date()
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard choice.exists, choice.isHittable, choice.isEnabled else { return false }
            let frame = choice.frame
            if frame.isEmpty || frame != lastFrame {
                lastFrame = frame
                stableSince = Date()
                return false
            }
            return Date().timeIntervalSince(stableSince) >= 0.75
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed)
        choice.tap()
        XCTAssertTrue(choice.waitForNonExistence(timeout: 10), "The real Photos choice must be accepted")
        if limited {
            // The real limited-library picker is hosted by the system, with no
            // preauthorization or injected PhotoKit permission state.
            let hosts = [app, springboard]
            let hierarchy = XCTAttachment(string: hosts.map(\.debugDescription).joined(separator: "\n"))
            hierarchy.name = "Real limited Photos picker hierarchy"; hierarchy.lifetime = .keepAlways; add(hierarchy)
            // iOS 26's picker exposes photo thumbnails as Images, not Cells.
            let photos = hosts.map { $0.images.matching(NSPredicate(format: "label BEGINSWITH %@", "Photo,")).firstMatch }
            let picker = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                photos.contains { $0.exists }
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [picker], timeout: 15), .completed)
            let photo = try XCTUnwrap(photos.first { $0.exists })
            // Photos' rendered image reports no AX hit point on iOS 26.5. Use
            // the observed thumbnail's center, then verify real authorization below.
            XCTAssertFalse(photo.frame.isEmpty)
            photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let done = try XCTUnwrap(hosts.map { $0.buttons["Done"].firstMatch }.first { $0.exists })
            XCTAssertFalse(done.frame.isEmpty)
            done.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        // iOS 26.5's new Simulator includes Apple's sample library, including
        // located Iceland and US photos. Validate the real PhotoKit scan/preview,
        // then close the result and verify navigation with the imported places.
        let expected = allow ? "Here's what we found.\nEdit or add your countries" : "Photos access needed"
        if limited {
            let result = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                app.staticTexts[expected].exists || app.staticTexts["No located places"].exists
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [result], timeout: 45), .completed)
            XCTAssertFalse(app.staticTexts["Photos access needed"].exists)
        } else {
            XCTAssertTrue(app.staticTexts[expected].waitForExistence(timeout: 45),
                          "The shipping import must handle authorized or denied Photos without crashing")
        }
        if allow && !limited {
            XCTAssertTrue(app.staticTexts["2 countries logged on your map"].exists)
            XCTAssertTrue(app.staticTexts["Iceland"].exists)
            XCTAssertTrue(app.staticTexts["United States"].exists)
            // Resume the real pending import after an interruption before saving.
            XCUIDevice.shared.press(.home)
            app.activate()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
            XCTAssertTrue(app.staticTexts[expected].waitForExistence(timeout: 15))
            XCTAssertTrue(app.staticTexts["2 countries logged on your map"].exists)
            let confirm = app.buttons["import.review.confirm"]
            waitUntilUsable(confirm); confirm.tap()
        }
        waitUntilUsable(app.buttons["Close"])
        app.buttons["Close"].tap()
        if app.alerts["Keep your map up to date?"].waitForExistence(timeout: 2) {
            app.alerts["Keep your map up to date?"].buttons["Not now"].tap()
        }
        let skip = app.buttons["Skip"]
        if skip.waitForExistence(timeout: 15) { skip.tap() }
        let profileTab = revealTab("Profile", in: app)
        // The signed-out warning must not cover native iPad top tabs (or iPhone
        // bottom tabs). Do not dismiss it to make this real navigation check pass.
        let warning = app.buttons["syncWarning.openDetails"]
        if warning.exists {
            XCTAssertFalse(warning.frame.intersects(profileTab.frame),
                           "The iCloud warning must leave the Profile tab unobstructed")
        }
        profileTab.tap()
        waitUntilUsable(app.buttons["profile.edit"])
        XCUIDevice.shared.press(.home)
        app.activate()
        waitUntilUsable(app.buttons["profile.edit"])
        app.terminate()
        app.launch()
        // Continuity restores Profile after the initial launch overlay. Waiting only
        // for the tab bar can tap Atlas before that restoration overwrites selection.
        waitUntilUsable(app.buttons["profile.edit"])
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 30),
                      "Wait for the actual launch overlay to leave before navigating")
        revealTab("Atlas", in: app).tap()
        waitUntilUsable(app.buttons["atlas.search"])
        XCTAssertFalse(build.exists, "Photo permission failure must not reset onboarding")
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = allow ? "Release Photos sample-library result closed" : "Release Photos denied"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        if allow && !limited {
            app.open(try XCTUnwrap(URL(string: "vln://place/country/US?status=visited")))
            if app.buttons["Not now"].waitForExistence(timeout: 5) { app.buttons["Not now"].tap() }
            let saved = app.buttons["place.mark.visited"]
            waitUntilUsable(saved)
            XCTAssertTrue(saved.isSelected, "The confirmed Photos import must survive cold relaunch")
        }
        if limited {
            app.buttons["atlas.recordButton"].tap()
            waitUntilUsable(app.buttons["record.photosImport"])
            app.buttons["record.photosImport"].tap()
            let access = app.descendants(matching: .any)["photos.scope.access"].firstMatch
            for _ in 0..<5 where !access.exists { app.swipeUp() }
            XCTAssertTrue(access.waitForExistence(timeout: 10))
            XCTAssertTrue(access.label.contains("Limited access") || (access.value as? String)?.contains("Limited access") == true,
                          "The native scope must retain the real limited authorization after relaunch")
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Release Photos limited access survives relaunch"; shot.lifetime = .keepAlways
            add(shot)
        }
        app.terminate()
        #else
        throw XCTSkip("Dedicated fresh Release simulator lane; never reset a user device")
        #endif
    }

    func testManualMapAndWebsiteHandoffWithoutPhotos() throws {
        #if RELEASE_LAUNCH_TEST && targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        NativeNavigation.exploreIfNeeded(in: app)
        waitUntilUsable(app.buttons["atlas.search"])
        // Country details expose the shipping manual marking controls.
        let place = try XCTUnwrap(URL(string: "vln://place/country/IS?status=visited"))
        app.open(place)
        if app.buttons["Not now"].waitForExistence(timeout: 5) { app.buttons["Not now"].tap() }
        let visited = app.buttons["place.mark.visited"]
        waitUntilUsable(visited); visited.tap()
        XCTAssertTrue(visited.isSelected)
        XCTAssertFalse(app.staticTexts["Photos access needed"].exists)
        app.terminate(); app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 30))
        app.open(place)
        waitUntilUsable(visited)
        XCTAssertTrue(visited.isSelected, "A manual country must survive cold relaunch without Photos authorization")
        app.terminate(); app.launch()
        waitUntilUsable(app.buttons["atlas.search"])
        app.open(try XCTUnwrap(URL(string: "mapsake://tools/map-radius-calculator")))
        XCTAssertTrue(app.descendants(matching: .any)["tools.radius.map"].firstMatch.waitForExistence(timeout: 15))
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Manual country persists and website radius handoff opens the native tool"
        shot.lifetime = .keepAlways; add(shot)
        #else
        throw XCTSkip("Fresh shipping Release simulator only")
        #endif
    }

    func testRealFirstLaunchExploreBackgroundAndRelaunch() throws {
        #if RELEASE_LAUNCH_TEST && targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let explore = app.buttons["Explore Mapsake first"]
        XCTAssertTrue(explore.waitForExistence(timeout: 30),
            "A fresh Release install must reach onboarding without benchmark launch flags")
        for _ in 0..<4 where !explore.isHittable { app.swipeUp() }
        XCTAssertTrue(explore.isHittable)
        explore.tap()
        let skipTour = app.buttons["Skip"]
        if skipTour.waitForExistence(timeout: 15) { skipTour.tap() }
        for _ in 0..<3 {
            let profile = revealTab("Profile", in: app)
            waitUntilUsable(profile)
            profile.tap()
            waitUntilUsable(app.buttons["profile.edit"])
            XCTAssertEqual(app.state, .runningForeground)
            XCUIDevice.shared.press(.home)
            app.activate()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
            let atlas = revealTab("Atlas", in: app)
            waitUntilUsable(atlas)
            atlas.tap()
            waitUntilUsable(app.buttons["atlas.search"])
            app.terminate()
            app.launch()
            waitUntilUsable(app.buttons["Atlas"].firstMatch)
            waitUntilUsable(app.buttons["atlas.search"])
            XCTAssertFalse(explore.exists, "Completed onboarding must survive relaunch")
        }
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Release startup after repeated backgrounding and cold-process launches"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.terminate()
        #else
        throw XCTSkip("Dedicated fresh Release simulator lane; no user-device or benchmark-fixture reset")
        #endif
    }

    func testMovementDiscoveryAndRecordingRemainOptIn() throws {
        #if RELEASE_LAUNCH_TEST && targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        if ProcessInfo.processInfo.environment["MAPSAKE_MOVEMENT_LANDSCAPE"] == "1" { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { XCUIDevice.shared.orientation = .portrait }
        let explore = app.buttons["Explore Mapsake first"]
        if explore.waitForExistence(timeout: 30) {
            for _ in 0..<4 where !explore.isHittable { app.swipeUp() }
            explore.tap()
            let skip = app.buttons["Skip"]
            if skip.waitForExistence(timeout: 15) { skip.tap() }
        }
        let updateNotes = app.buttons["whatsNew.continue"]
        if updateNotes.waitForExistence(timeout: 2) { updateNotes.tap() }
        revealTab("Atlas", in: app).tap()
        let walk = app.buttons["atlas.movementButton"]
        waitUntilUsable(walk)
        let discovery = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        discovery.name = "Atlas Movement discovery button"; discovery.lifetime = .keepAlways; add(discovery)
        let record = app.buttons["atlas.recordButton"]
        XCTAssertLessThan(walk.frame.midX, record.frame.midX)
        walk.tap()
        let canRecord = UIDevice.current.userInterfaceIdiom == .phone
        if canRecord {
            XCTAssertTrue(app.navigationBars["Movement settings"].waitForExistence(timeout: 10), "Off must open configuration first")
            XCTAssertTrue(app.descendants(matching: .any)["movement.backgroundRecovery.status"].firstMatch.exists)
            XCTAssertEqual(app.buttons["movement.settings.recording"].label, "Enable recording")
            app.navigationBars["Movement settings"].buttons["Done"].tap()
        } else {
            XCTAssertTrue(app.navigationBars["Movement"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["movement.enable"].exists, "iPad views history without recording")
        }
        XCTAssertTrue(app.buttons["movement.customize"].waitForExistence(timeout: 10))
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertFalse(springboard.alerts.firstMatch.exists, "Opening Movement cannot request permission or enable capture")
        for title in ["Map", "Insights", "Timeline", "Overview"] {
            let button = app.buttons["movement.tab.\(title.lowercased())"]
            waitUntilUsable(button); button.tap()
        }
        app.buttons["movement.settings"].tap()
        XCTAssertTrue(app.navigationBars["Movement settings"].waitForExistence(timeout: 10))
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Movement settings, opt-in recording"; attachment.lifetime = .keepAlways; add(attachment)
        if canRecord {
            waitUntilUsable(app.buttons["movement.settings.recording"])
            app.buttons["movement.settings.recording"].tap()
            XCTAssertTrue(app.navigationBars["Movement settings"].waitForNonExistence(timeout: 10))
            XCTAssertTrue(app.buttons["movement.confirmEnable"].waitForExistence(timeout: 10))
            XCTAssertFalse(springboard.alerts.firstMatch.exists, "Enabling from settings must still show setup before requesting permission")
            app.buttons["Cancel"].tap()
        } else {
            XCTAssertFalse(app.buttons["movement.settings.recording"].exists)
            app.navigationBars["Movement settings"].buttons["Done"].tap()
        }
        let enable = app.buttons["movement.enable"]
        if enable.exists {
            waitUntilUsable(enable)
            enable.tap()
            XCTAssertTrue(app.buttons["movement.confirmEnable"].waitForExistence(timeout: 10))
            XCTAssertFalse(springboard.alerts.firstMatch.exists, "Setup must precede permission")
            app.buttons["Cancel"].tap()
        }
        app.navigationBars["Movement"].buttons["Done"].tap()
        app.terminate(); app.launch()
        revealTab("Atlas", in: app).tap(); waitUntilUsable(walk); walk.tap()
        if canRecord {
            XCTAssertTrue(app.navigationBars["Movement settings"].waitForExistence(timeout: 10), "Recording stayed off across relaunch")
            XCTAssertEqual(app.buttons["movement.settings.recording"].label, "Enable recording")
            app.navigationBars["Movement settings"].buttons["Done"].tap()
        } else {
            XCTAssertTrue(app.navigationBars["Movement"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["movement.enable"].exists)
        }
        app.navigationBars["Movement"].buttons["Done"].tap()
        openLabsSettings(app)
        waitUntilUsable(app.buttons["settings.category.support"]); app.buttons["settings.category.support"].tap()
        waitUntilUsable(app.buttons["About Mapsake"]); app.buttons["About Mapsake"].tap()
        waitUntilUsable(app.buttons["What's new"]); app.buttons["What's new"].tap()
        for title in ["Movement", "Describe your changes", "Yandex Disk", "Travel tools, refined"] {
            let item = app.staticTexts[title].firstMatch
            for _ in 0..<8 where !item.isHittable { app.scrollViews["whatsNew.items"].swipeUp() }
            waitUntilUsable(item)
            let notes = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            notes.name = "What's New: \(title)"; notes.lifetime = .keepAlways; add(notes)
        }
        XCTAssertFalse(app.staticTexts["Movement in Labs"].exists)
        app.buttons["whatsNew.continue"].tap()
        app.terminate()
        #else
        throw XCTSkip("Dedicated disposable Release simulator only")
        #endif
    }

    func testMovementPopulatedTimelineMapInsightsAndCorrection() throws {
        #if RELEASE_LAUNCH_TEST && targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-movementPreview", "-labs.movement", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        if ProcessInfo.processInfo.environment["MAPSAKE_MOVEMENT_LANDSCAPE"] == "1" { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { XCUIDevice.shared.orientation = .portrait }
        // The fixture opens Atlas. Wait for startup before choosing its native tab;
        // otherwise the iPad sidebar can appear after the driver chose button UI.
        waitUntilUsable(app.buttons["atlas.movementButton"])
        revealTab("Atlas", in: app).tap()
        waitUntilUsable(app.buttons["atlas.movementButton"]); app.buttons["atlas.movementButton"].tap()
        if app.navigationBars["Movement settings"].waitForExistence(timeout: 3) {
            app.navigationBars["Movement settings"].buttons["Done"].tap()
        }
        waitUntilUsable(app.buttons["movement.tab.timeline"]); app.buttons["movement.tab.timeline"].tap()
        let period = app.descendants(matching: .any)["movement.period"].firstMatch
        waitUntilUsable(period); period.tap()
        let week = app.descendants(matching: .any)["This week"].firstMatch
        waitUntilUsable(week); week.tap()
        revealMovementControl(app.staticTexts["Train"].firstMatch, in: app, towardsBottom: true)
        revealMovementControl(app.buttons["movement.reviewVisits"], in: app, towardsBottom: false)
        waitUntilUsable(app.buttons["movement.reviewVisits"])
        app.buttons["movement.reviewVisits"].tap()
        XCTAssertTrue(app.navigationBars["Review Atlas visits"].waitForExistence(timeout: 10))
        waitUntilUsable(app.buttons["Add reviewed stops"])
        let review = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        review.name = "Atlas visit backfill review"; review.lifetime = .keepAlways; add(review)
        app.navigationBars["Review Atlas visits"].buttons["Cancel"].tap()
        for title in ["Timeline", "Map", "Insights"] {
            let button = app.buttons["movement.tab.\(title.lowercased())"]; waitUntilUsable(button); button.tap()
            if title == "Timeline" { revealMovementControl(app.staticTexts["Train"].firstMatch, in: app, towardsBottom: true) }
            if title == "Insights" {
                let hierarchy = XCTAttachment(string: app.debugDescription)
                hierarchy.name = "Movement Insights accessibility"; hierarchy.lifetime = .keepAlways; add(hierarchy)
                // Regular-width LabeledContent combines its title and value.
                let distance = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Observed distance")).firstMatch
                revealMovementControl(distance, in: app, towardsBottom: true, requiresHit: false)
            }
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = "Populated Movement \(title)"; attachment.lifetime = .keepAlways; add(attachment)
        }
        // A Map selection must filter the actual Timeline and Overview too.
        app.buttons["movement.tab.map"].tap()
        let transport = app.descendants(matching: .any)["movement.transport"].firstMatch
        waitUntilUsable(transport); transport.tap()
        app.buttons["Walking"].firstMatch.tap()
        app.buttons["movement.tab.timeline"].tap()
        // The shared transport Menu also displays "Walking". Select the actual list row.
        let filteredWalk = app.collectionViews.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Walking")).firstMatch
        revealMovementControl(filteredWalk, in: app, towardsBottom: true)
        XCTAssertTrue(filteredWalk.exists)
        XCTAssertFalse(app.collectionViews.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Train")).firstMatch.exists,
                       "Map transport filters must also scope Timeline")
        app.buttons["movement.tab.overview"].tap()
        XCTAssertTrue(app.buttons["movement.moreFilters"].isHittable)
        app.buttons["movement.moreFilters"].tap()
        let query = app.textFields["Filter places"]
        func revealQuery() {
            for _ in 0..<8 where !query.exists || !query.isHittable {
                if let form = app.collectionViews.allElementsBoundByIndex.first(where: { $0.isHittable }) {
                    form.swipeUp()
                } else { app.swipeUp() }
            }
        }
        revealQuery()
        waitUntilUsable(query); query.tap(); query.typeText("No matching recorded place")
        XCTAssertEqual(query.value as? String, "No matching recorded place")
        app.navigationBars["More filters"].buttons["Done"].tap()
        app.buttons["movement.tab.timeline"].tap()
        XCTAssertTrue(app.staticTexts["Your movement history"].waitForExistence(timeout: 15))
        app.buttons["movement.moreFilters"].tap()
        revealQuery()
        waitUntilUsable(query); query.tap()
        let clear = app.buttons["movement.clearPlaceFilter"]
        waitUntilUsable(clear); clear.tap()
        let cleared = XCTNSPredicateExpectation(predicate: NSPredicate {
            _, _ in ["", "Filter places"].contains(query.value as? String ?? "missing")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [cleared], timeout: 5), .completed)
        let clearedFilter = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        clearedFilter.name = "Cleared Movement place filter"; clearedFilter.lifetime = .keepAlways; add(clearedFilter)
        app.navigationBars["More filters"].buttons["Done"].tap()
        transport.tap(); app.buttons["All transport"].firstMatch.tap()
        app.buttons["movement.tab.timeline"].tap()
        let walking = app.collectionViews.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Walking")).firstMatch
        revealMovementControl(walking, in: app, towardsBottom: true)
        waitUntilUsable(walking); walking.tap()
        XCTAssertTrue(app.staticTexts["Correct history"].waitForExistence(timeout: 10))
        let correction = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        correction.name = "Movement correction review"; correction.lifetime = .keepAlways; add(correction)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(walking.waitForExistence(timeout: 10))
        app.terminate()
        #else
        throw XCTSkip("In-memory fixture in a disposable simulator only")
        #endif
    }

    func testMovementDashboardAppearanceDataNavigationAndFeedbackRemainExplicit() throws {
        #if RELEASE_LAUNCH_TEST && targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-movementPreview", "-labs.movement", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        if ProcessInfo.processInfo.environment["MAPSAKE_MOVEMENT_LANDSCAPE"] == "1" { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { XCUIDevice.shared.orientation = .portrait }
        waitUntilUsable(app.buttons["atlas.movementButton"]); app.buttons["atlas.movementButton"].tap()
        if app.navigationBars["Movement settings"].waitForExistence(timeout: 3) { app.navigationBars["Movement settings"].buttons["Done"].tap() }
        waitUntilUsable(app.buttons["movement.customize"])
        let overview = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        overview.name = "Movement daily dashboard"; overview.lifetime = .keepAlways; add(overview)
        app.buttons["movement.customize"].tap()
        XCTAssertTrue(app.navigationBars["Customize dashboard"].waitForExistence(timeout: 10))
        let pink = app.buttons["movement.customize.color.EF476FFF"]
        revealMovementControl(pink,in: app,towardsBottom: true,containerIdentifier: "movement.customization"); waitUntilUsable(pink); pink.tap()
        let customization = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        customization.name = "Movement dashboard appearance options"; customization.lifetime = .keepAlways; add(customization)
        app.navigationBars["Customize dashboard"].buttons["Done"].tap()
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
        app.navigationBars["Movement"].buttons["Done"].tap()
        revealTab("Profile",in: app).tap()
        waitUntilUsable(NativeNavigation.profileSettings(in: app)); NativeNavigation.profileSettings(in: app).tap()
        waitUntilUsable(app.buttons["settings.category.data"]); app.buttons["settings.category.data"].tap()
        let data = app.buttons["settings.destination.movementData"]
        if !data.exists { app.swipeUp() }
        waitUntilUsable(data); data.tap()
        XCTAssertTrue(app.navigationBars["Movement data"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Import Movement backup"].exists)
        app.buttons["Import Movement backup"].tap()
        let cancelImport = app.buttons["Cancel"].firstMatch
        waitUntilUsable(cancelImport); cancelImport.tap()
        XCTAssertTrue(app.navigationBars["Movement data"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.alerts["Movement needs attention"].exists, "Cancelling a backup selection is not an import failure")
        let controls = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        controls.name = "Movement dedicated data controls"; controls.lifetime = .keepAlways; add(controls)
        app.buttons["Export timeline CSV"].tap()
        XCTAssertTrue(app.buttons["Save or share export"].waitForExistence(timeout: 10))
        app.navigationBars["Movement data"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Your data"].waitForExistence(timeout: 10))
        app.navigationBars["Your data"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        waitUntilUsable(app.buttons["settings.category.support"]); app.buttons["settings.category.support"].tap()
        waitUntilUsable(app.buttons["settings.destination.feedback"]); app.buttons["settings.destination.feedback"].tap()
        let details = app.descendants(matching: .any)["feedback.details"].firstMatch
        revealMovementControl(details,in: app,towardsBottom: false,containerIdentifier: "feedback.form"); waitUntilUsable(details)
        details.tap(); details.typeText("Synthetic opt-in UI check, cancel before sending.")
        let toggle = app.switches["feedback.includeMovementData"]
        revealMovementControl(toggle,in: app,towardsBottom: true,containerIdentifier: "feedback.form"); waitUntilUsable(toggle)
        XCTAssertEqual(toggle.value as? String,"0", "Detailed Movement feedback must default off")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String,"1", "Confirm the actual switch changed before testing Send")
        let send = app.buttons["feedback.send"]
        revealMovementControl(send,in: app,towardsBottom: true,containerIdentifier: "feedback.form"); waitUntilUsable(send)
        XCTAssertEqual(toggle.value as? String,"1", "Send must require the Movement confirmation")
        send.tap()
        let consent = app.alerts["Send detailed Movement data?"]
        XCTAssertTrue(consent.waitForExistence(timeout: 10))
        let privacy = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        privacy.name = "Detailed Movement feedback consent"; privacy.lifetime = .keepAlways; add(privacy)
        consent.buttons["Cancel"].tap()
        XCTAssertFalse(consent.exists,"UI evidence must cancel without submitting feedback")
        app.terminate()
        #else
        throw XCTSkip("Disposable Release simulator only")
        #endif
    }

    func testMovementFullDataDeletionClearsHistoryAndConsent() throws {
        #if RELEASE_LAUNCH_TEST && targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-movementPreview", "-labs.movement", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        if ProcessInfo.processInfo.environment["MAPSAKE_MOVEMENT_LANDSCAPE"] == "1" { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { XCUIDevice.shared.orientation = .portrait; app.terminate() }
        waitUntilUsable(app.buttons["atlas.movementButton"])
        app.buttons["atlas.movementButton"].tap()
        if app.navigationBars["Movement settings"].waitForExistence(timeout: 3) {
            app.navigationBars["Movement settings"].buttons["Done"].tap()
        }
        waitUntilUsable(app.buttons["movement.tab.timeline"]); app.buttons["movement.tab.timeline"].tap()
        let period = app.descendants(matching: .any)["movement.period"].firstMatch
        waitUntilUsable(period); period.tap()
        app.descendants(matching: .any)["This week"].firstMatch.tap()
        revealMovementControl(app.staticTexts["Train"].firstMatch, in: app, towardsBottom: true)
        app.navigationBars["Movement"].buttons["Done"].tap()
        revealTab("Profile", in: app).tap()
        waitUntilUsable(NativeNavigation.profileSettings(in: app)); NativeNavigation.profileSettings(in: app).tap()
        waitUntilUsable(app.buttons["settings.category.data"]); app.buttons["settings.category.data"].tap()
        waitUntilUsable(app.buttons["settings.destination.manageData"]); app.buttons["settings.destination.manageData"].tap()
        XCTAssertTrue(app.navigationBars["Manage data"].waitForExistence(timeout: 10))
        let erase = app.buttons["Delete all data"]
        revealDataControl(erase, in: app, towardsBottom: true); erase.tap()
        let confirmation = app.alerts["Delete all data?"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 10))
        let prompt = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        prompt.name = "Full deletion includes Movement and pauses recording"; prompt.lifetime = .keepAlways; add(prompt)
        confirmation.buttons["Delete"].tap()
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 10))
        let history = app.buttons["Movement history"].firstMatch
        revealDataControl(history, in: app, towardsBottom: false); history.tap()
        if app.navigationBars["Movement settings"].waitForExistence(timeout: 3) {
            app.navigationBars["Movement settings"].buttons["Done"].tap()
        }
        waitUntilUsable(app.buttons["movement.tab.timeline"]); app.buttons["movement.tab.timeline"].tap()
        waitUntilUsable(period); period.tap()
        app.descendants(matching: .any)["This week"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Your movement history"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Train"].exists)
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
        waitUntilUsable(app.buttons["movement.settings"]); app.buttons["movement.settings"].tap()
        let automatic = app.switches["Add meaningful stops to Atlas"]
        waitUntilUsable(automatic)
        XCTAssertEqual(automatic.value as? String, "0", "Full deletion must clear automatic visit consent")
        let recording = app.buttons["movement.settings.recording"]
        if recording.exists { XCTAssertEqual(recording.label, "Enable recording") }
        let result = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        result.name = "Deleted Movement consent and paused local recording"; result.lifetime = .keepAlways; add(result)
        #else
        throw XCTSkip("In-memory fixture in a disposable simulator only")
        #endif
    }

    private func revealDataControl(_ control: XCUIElement, in app: XCUIApplication, towardsBottom: Bool) {
        let list = app.collectionViews.allElementsBoundByIndex.last ?? app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        for _ in 0..<12 {
            if control.exists, control.isHittable, list.frame.contains(CGPoint(x: control.frame.midX, y: control.frame.midY)) { break }
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: towardsBottom ? 0.8 : 0.3))
            let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: towardsBottom ? 0.3 : 0.8))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        waitUntilUsable(control)
    }

    private func waitUntilUsable(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        // SwiftUI may expose tab elements while the launch overlay still covers them.
        // Existence alone is not evidence that startup finished or a tap can navigate.
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            element.exists && element.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 30), .completed,
            "Release UI must become usable after launch", file: file, line: line)
    }

    private func revealMovementControl(_ control: XCUIElement, in app: XCUIApplication,
                                       towardsBottom: Bool, requiresHit: Bool = true, containerIdentifier: String = "movement.view") {
        let view = app.descendants(matching: .any)[containerIdentifier].firstMatch
        func visibleTop() -> CGFloat {
            guard containerIdentifier == "movement.view" else { return view.frame.minY + 104 }
            let controls = ["movement.period", "movement.transport", "movement.moreFilters"]
                .map { app.descendants(matching: .any)[$0].firstMatch }
                .filter { $0.exists && !$0.frame.isEmpty }
            return max(view.frame.minY + 104, (controls.map { $0.frame.maxY }.max() ?? 0) + 6)
        }
        func visibleBottom() -> CGFloat {
            let keyboard = app.keyboards.firstMatch
            var bottom = keyboard.exists ? min(view.frame.maxY - 6, keyboard.frame.minY - 90) : view.frame.maxY - 6
            if containerIdentifier == "movement.view" {
                let pages = ["overview", "timeline", "map", "insights"]
                    .map { app.buttons["movement.tab.\($0)"] }.filter { $0.exists && !$0.frame.isEmpty }
                if let top = pages.map({ $0.frame.minY }).min() { bottom = min(bottom, top - 6) }
            }
            return bottom
        }
        func visible() -> Bool {
            guard control.exists, !control.frame.isEmpty else { return false }
            return control.frame.midY > visibleTop() && control.frame.midY < visibleBottom()
                && (!requiresHit || control.isHittable)
        }
        for _ in 0..<16 {
            if visible() { break }
            let top = visibleTop() + 6
            let bottom = visibleBottom() - 15
            let origin = view.coordinate(withNormalizedOffset: .zero)
            let start = origin.withOffset(CGVector(dx: 20, dy: (towardsBottom ? bottom : top) - view.frame.minY))
            let end = origin.withOffset(CGVector(dx: 20, dy: (towardsBottom ? top : bottom) - view.frame.minY))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        if requiresHit { waitUntilUsable(control) }
        else { XCTAssertTrue(visible(), "The metric must be visible inside the active Movement sheet") }
    }

    private func revealTab(_ title: String, in app: XCUIApplication) -> XCUIElement {
        let button = NativeNavigation.tab(title, in: app)
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "Native tabs before selecting \(title)"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        waitUntilUsable(button)
        return button
    }
}
