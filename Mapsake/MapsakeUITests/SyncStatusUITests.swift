//
//  SyncStatusUITests.swift
//  MapsakeUITests
//
//  Deterministic UI coverage for the user-visible iCloud account and store warning flow.
//

import XCTest

final class SyncStatusUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func test_syncWarningExplainsIssueAndPreselectsDiagnostics() {
        let app = XCUIApplication()
        BenchUI.launch(
            app,
            scenario: "sync.warning@\(BenchUI.fixtureTier)",
            // Exercise post-onboarding UI even on a reused simulator with older What's New state.
            additionalArguments: [
                "-hasOnboarded", "true",
                "-syncIssueFixture", "noAccount",
                "-resetSyncWarningDismissal", "1",
            ]
        )
        BenchUI.flushAndResume(app)

        let banner = app.buttons["syncWarning.openDetails"]
        XCTAssertTrue(banner.waitForExistence(timeout: 10))
        XCTAssertTrue(banner.label.contains("Stored on this device"))
        XCTAssertFalse(banner.label.contains("Sign in to iCloud to sync"))
        banner.tap()

        XCTAssertTrue(app.navigationBars["iCloud Sync"].waitForExistence(timeout: 10))
        XCTAssertTrue(
            app.descendants(matching: .any)["syncStatus.summary"].waitForExistence(timeout: 5)
        )
        let context = app.buttons["syncStatus.additionalContext"]
        XCTAssertTrue(context.waitForExistence(timeout: 5))
        for _ in 0..<3 where !context.isHittable {
            app.collectionViews.allElementsBoundByIndex.last?.swipeUp()
        }
        XCTAssertTrue(context.isHittable)
        context.tap()
        XCTAssertTrue(app.navigationBars["iCloud Sync Context"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.descendants(matching: .any)["syncContext.screen"].waitForExistence(timeout: 5))
        app.navigationBars["iCloud Sync Context"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["iCloud Sync"].waitForExistence(timeout: 5))

        let feedback = app.buttons["syncStatus.feedback"]
        for _ in 0..<3 where !feedback.isHittable {
            // Scroll the topmost sheet's list, not Atlas controls behind it on iPad.
            app.collectionViews.allElementsBoundByIndex.last?.swipeUp()
        }
        XCTAssertTrue(feedback.waitForExistence(timeout: 5))
        XCTAssertTrue(feedback.isHittable)
        XCTAssertTrue(app.buttons["syncStatus.checkAgain"].exists)
        XCTAssertTrue(app.buttons["syncStatus.openSettings"].exists)
        feedback.tap()
        XCTAssertTrue(app.navigationBars["Feedback"].waitForExistence(timeout: 10))
        let diagnostics = app.switches["feedback.includeICloudDiagnostics"]
        // Optional diagnostic sections can place this row below the initial Form viewport.
        for _ in 0..<6 where !diagnostics.isHittable { app.collectionViews.allElementsBoundByIndex.last?.swipeUp() }
        XCTAssertTrue(diagnostics.waitForExistence(timeout: 5))
        XCTAssertTrue(diagnostics.isHittable)
        XCTAssertEqual(diagnostics.value as? String, "1")

        app.navigationBars["Feedback"].buttons.element(boundBy: 0).tap()
        app.navigationBars["iCloud Sync"].buttons["Done"].tap()
        XCTAssertTrue(banner.waitForExistence(timeout: 5))
        app.buttons["syncWarning.dismiss"].tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 5))

        BenchUI.flush(app)
        app.terminate()
    }

    func test_healthySyncDoesNotShowWarning() {
        let app = XCUIApplication()
        BenchUI.launch(
            app,
            scenario: "sync.healthy@\(BenchUI.fixtureTier)",
            additionalArguments: ["-hasOnboarded", "true", "-syncIssueFixture", "healthy"]
        )
        BenchUI.flushAndResume(app)

        XCTAssertFalse(app.buttons["syncWarning.openDetails"].waitForExistence(timeout: 2))

        BenchUI.flush(app)
        app.terminate()
    }

    func test_localNoticeLeavesMapUsableInBothThemes() {
        for theme in ["light", "dark"] {
            let app = XCUIApplication()
            BenchUI.launch(app, scenario: "sync.local.\(theme)@small",
                additionalArguments: [
                    "-hasOnboarded", "true", "-syncIssueFixture", "noAccount",
                    "-resetSyncWarningDismissal", "1", "-theme.mode", theme,
                    "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                    "-review.lastRequestAt", String(Date.now.timeIntervalSince1970),
                ], fixtureTierOverride: "small")
            XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 30),
                "Wait for visible startup to finish before checking signed-out navigation")
            let notice = app.buttons["syncWarning.openDetails"]
            XCTAssertTrue(notice.waitForExistence(timeout: 10))
            XCTAssertTrue(notice.label.contains("Stored on this device"))
            XCTAssertLessThanOrEqual(notice.frame.height, 60,
                "The default-text signed-out notice should remain a compact row")
            let search = app.buttons["atlas.search"]
            let usableSearch = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                search.exists && search.isHittable
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [usableSearch], timeout: 10), .completed)
            XCTAssertFalse(notice.frame.intersects(search.frame))
            let profile = NativeNavigation.tab("Profile", in: app)
            XCTAssertTrue(profile.isHittable)
            XCTAssertFalse(notice.frame.intersects(profile.frame))
            let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            capture.name = "Compact signed-out status, \(theme)"
            capture.lifetime = .keepAlways
            add(capture)
            notice.tap()
            XCTAssertTrue(app.navigationBars["iCloud Sync"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["Sign in to iCloud to sync"].exists,
                "The compact notice must retain the full account explanation")
            app.terminate()
        }
    }

    func test_storageFailureKeepsRecoveryProtection() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "sync.memory@small",
            additionalArguments: [
                "-hasOnboarded", "true", "-syncIssueFixture", "memory",
                "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            ], fixtureTierOverride: "small", waitForAtlas: false)
        // A failed persistent store deliberately blocks the entire app before Atlas.
        // Do not wait for fixture map readiness or weaken that recovery protection.
        XCTAssertTrue(app.staticTexts["Your saved data could not be opened"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["syncWarning.openDetails"].exists)
        XCTAssertFalse(app.buttons["atlas.search"].exists)
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Failed store retains recovery protection"
        capture.lifetime = .keepAlways
        add(capture)
        app.terminate()
    }

    func test_syncFailureKeepsWarningAndExplanation() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "sync.localStore@small",
            additionalArguments: [
                "-hasOnboarded", "true", "-syncIssueFixture", "local",
                "-resetSyncWarningDismissal", "1",
                "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            ], fixtureTierOverride: "small")
        let warning = app.buttons["syncWarning.openDetails"]
        XCTAssertTrue(warning.waitForExistence(timeout: 10))
        XCTAssertTrue(warning.label.contains("iCloud sync is off for this launch"))
        XCTAssertTrue(warning.label.contains("Tap to see why syncing is unavailable."))
        XCTAssertFalse(warning.label.contains("Stored on this device"))
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Local fallback retains sync warning"
        capture.lifetime = .keepAlways
        add(capture)
        app.terminate()
    }
}
