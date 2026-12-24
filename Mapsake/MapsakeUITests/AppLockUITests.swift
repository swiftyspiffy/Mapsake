//
//  AppLockUITests.swift
//  MapsakeUITests
//

import XCTest

final class AppLockUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testBiometricLockAutomaticallyAuthenticatesOnLaunchAndBackgroundReturn() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "-benchUI", "1",
            "-benchScenario", "security.biometricAuto@\(BenchUI.fixtureTier)",
            "-benchFixture", BenchUI.fixtureTier,
            "-benchRunID", BenchUI.runID,
            "-appLockFixture", "biometricAuto",
            "-continuity.lastTab", "atlas",
        ]
        app.launchEnvironment["SWIFT_DETERMINISTIC_HASHING"] = "1"
        app.launchEnvironment["TZ"] = "UTC"
        #if targetEnvironment(simulator)
        app.launchEnvironment["MAPSAKE_BENCH_ASSUME_PHOTOS_ACCESS"] = "1"
        #endif
        app.launch()

        let lockedTitle = app.staticTexts["Mapsake is locked"]
        XCTAssertTrue(lockedTitle.waitForExistence(timeout: 10),
                      "Cold launch must visibly shield Mapsake before authentication")
        XCTAssertTrue(lockedTitle.waitForNonExistence(timeout: 10),
                      "Biometrics should start automatically without tapping the unlock button")
        let whatsNewContinue = app.buttons["Continue"]
        if whatsNewContinue.waitForExistence(timeout: 2) {
            whatsNewContinue.tap()
            XCTAssertTrue(whatsNewContinue.waitForNonExistence(timeout: 5))
        }
        XCTAssertTrue(app.staticTexts["bench.atlasReady"].waitForExistence(timeout: 180))

        // Snapshot 0 also backgrounds an already-unlocked app and creates a fresh lock episode.
        BenchUI.flush(app)
        app.activate()
        XCTAssertTrue(lockedTitle.waitForExistence(timeout: 10),
                      "Returning from the background must visibly shield Mapsake")
        XCTAssertTrue(lockedTitle.waitForNonExistence(timeout: 10),
                      "Background return should start biometrics without an unlock-button tap")
        XCTAssertTrue(app.staticTexts["bench.atlasReady"].exists,
                      "Automatic authentication must restore the existing Atlas session")

        BenchUI.captureSettledBaseline(app)
        BenchUI.flush(app)
    }

    func testPINLockCoversLaunchAndUnlocksTheExistingAtlas() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = [
            "-benchUI", "1",
            "-benchScenario", "security.pinUnlock@\(BenchUI.fixtureTier)",
            "-benchFixture", BenchUI.fixtureTier,
            "-benchRunID", BenchUI.runID,
            "-appLockFixture", "pin",
            "-appLockTestPIN", "2468",
            "-continuity.lastTab", "atlas",
        ]
        app.launchEnvironment["SWIFT_DETERMINISTIC_HASHING"] = "1"
        app.launchEnvironment["TZ"] = "UTC"
        #if targetEnvironment(simulator)
        app.launchEnvironment["MAPSAKE_BENCH_ASSUME_PHOTOS_ACCESS"] = "1"
        #endif
        app.launch()

        let lockedTitle = app.staticTexts["Mapsake is locked"]
        XCTAssertTrue(lockedTitle.waitForExistence(timeout: 20), app.debugDescription)
        for digit in [2, 4, 6, 8] {
            let matches = app.buttons.matching(identifier: "appLock.pin.digit.\(digit)")
            let button = matches.firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertEqual(matches.count, 1, "App Lock must expose one interactive shield per scene")
            button.tap()
        }
        let unlock = app.buttons["appLock.pin.action"]
        XCTAssertTrue(unlock.isEnabled)
        unlock.tap()

        XCTAssertTrue(lockedTitle.waitForNonExistence(timeout: 10))
        let whatsNewContinue = app.buttons["Continue"]
        if whatsNewContinue.waitForExistence(timeout: 2) {
            whatsNewContinue.tap()
            XCTAssertTrue(whatsNewContinue.waitForNonExistence(timeout: 5))
        }
        XCTAssertTrue(app.staticTexts["bench.atlasReady"].waitForExistence(timeout: 180),
                      "Unlocking must reveal the already-loaded Atlas without rebuilding user data")

        // First background is the settle checkpoint and must also engage the privacy shield.
        BenchUI.flush(app)
        app.activate()
        XCTAssertTrue(lockedTitle.waitForExistence(timeout: 10),
                      "Mapsake must lock again when reopened from the background")
        for digit in [2, 4, 6, 8] {
            app.buttons["appLock.pin.digit.\(digit)"].tap()
        }
        app.buttons["appLock.pin.action"].tap()
        XCTAssertTrue(lockedTitle.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["bench.atlasReady"].exists,
                      "Background unlock must preserve the existing Atlas session")

        // Publish the baseline/post pair required by the UI performance contract. The post
        // snapshot is written while backgrounding, after the window-level shield is installed.
        BenchUI.captureSettledBaseline(app)
        BenchUI.flush(app)
    }

    func testExportPINAuthorizesBeforeCreatingADataExport() {
        let app = XCUIApplication()
        BenchUI.launch(
            app,
            scenario: "security.exportPIN@\(BenchUI.fixtureTier)",
            additionalArguments: [
                "-appLockFixture", "export",
                "-appLockTestPIN", "2468",
            ])
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        let settings = NativeNavigation.profileSettings(in: app)
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()
        let data = app.buttons["settings.category.data"]
        XCTAssertTrue(data.waitForExistence(timeout: 10))
        data.tap()
        XCTAssertTrue(app.navigationBars["Your data"].waitForExistence(timeout: 10))
        let manageData = app.buttons["Manage data"]
        XCTAssertTrue(manageData.waitForExistence(timeout: 10))
        manageData.tap()
        XCTAssertTrue(app.navigationBars["Manage data"].waitForExistence(timeout: 10))

        let json = app.buttons["manageData.export.json"]
        XCTAssertTrue(json.waitForExistence(timeout: 10))
        json.tap()
        let protectedExport = app.navigationBars["Protected export"]
        XCTAssertTrue(protectedExport.waitForExistence(timeout: 10))

        for digit in [0, 0, 0, 0] {
            app.buttons["appLock.pin.digit.\(digit)"].tap()
        }
        app.buttons["appLock.pin.action"].tap()
        XCTAssertTrue(protectedExport.exists,
                      "an incorrect PIN must not create or present an export")
        XCTAssertTrue(app.staticTexts["Incorrect PIN. Try again."].waitForExistence(timeout: 5))

        for digit in [2, 4, 6, 8] {
            app.buttons["appLock.pin.digit.\(digit)"].tap()
        }
        app.buttons["appLock.pin.action"].tap()
        XCTAssertTrue(protectedExport.waitForNonExistence(timeout: 10))
        // UIActivityViewController is hosted by a remote UIKit view service on current iOS and
        // is no longer exposed to XCUITest as an XCUIElementTypeSheet. The exported filename is
        // still part of that service's accessibility tree, so assert the exact artifact instead
        // of depending on the system controller's private element type.
        let exportedFile = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "mapsake-backup-"))
            .firstMatch
        XCTAssertTrue(exportedFile.waitForExistence(timeout: 10),
                      "a verified PIN should create and present the requested export")

        BenchUI.flush(app)
        app.terminate()
    }
}
