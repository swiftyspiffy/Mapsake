//
//  FeatureSurfaceBench.swift
//  MapsakeUITests
//
//  First-render and interaction coverage for the major surfaces outside Atlas, Passport, and
//  Achievements. Each destination owns a frame context so the fold reports only that surface.
//

import XCTest

final class FeatureSurfaceBench: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func test_friends_scroll() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "friends.scroll@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 3)
        Thread.sleep(forTimeInterval: 1.5)
        let window = app.windows.firstMatch
        for _ in 0..<4 { window.swipeUp(velocity: .fast) }
        for _ in 0..<2 { window.swipeDown(velocity: .fast) }
        BenchUI.flush(app)
        app.terminate()
    }

    func test_friendUpdateOpensReadOnlyNewestFirstTimelineThenProfile() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "friends.activityTimeline@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 3)
        XCTAssertTrue(app.navigationBars["Friends"].waitForExistence(timeout: 15))

        let update = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "friends.feed.BENCH-FRIEND-ACTIVITY."
        )).firstMatch
        XCTAssertTrue(update.waitForExistence(timeout: 10))
        update.tap()
        XCTAssertTrue(app.navigationBars["Activity history"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Close"].exists)
        XCTAssertTrue(app.buttons["Open profile"].exists)
        XCTAssertTrue(app.staticTexts["3 updates"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@", "This history includes updates Mapsake has discovered"
        )).firstMatch.exists)

        let parisID = "friends.timeline.update.00000000-0000-0000-0000-000000001125"
        let explorerID = "friends.timeline.update.00000000-0000-0000-0000-000000001124"
        let bavariaID = "friends.timeline.update.00000000-0000-0000-0000-000000001123"
        let paris = app.descendants(matching: .any)[parisID]
        let explorer = app.descendants(matching: .any)[explorerID]
        let bavaria = app.descendants(matching: .any)[bavariaID]
        XCTAssertTrue(paris.waitForExistence(timeout: 5))
        XCTAssertTrue(explorer.exists)
        XCTAssertTrue(bavaria.exists)
        XCTAssertLessThan(paris.frame.minY, explorer.frame.minY)
        XCTAssertLessThan(explorer.frame.minY, bavaria.frame.minY,
                          "activity must remain newest to oldest")
        XCTAssertFalse(app.buttons[parisID].exists,
                       "individual history entries must be informational, not clickable")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@", "France"
        )).firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Visited"].exists)

        app.buttons["Open profile"].tap()
        XCTAssertTrue(app.navigationBars["Activity Test Friend"].waitForExistence(timeout: 10))

        BenchUI.flush(app)
        app.terminate()
    }

    func test_friendRemovalRequiresConfirmation() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "friends.removeConfirmation@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 3)

        let manage = app.buttons["Manage friends"]
        XCTAssertTrue(manage.waitForExistence(timeout: 15))
        manage.tap()
        XCTAssertTrue(app.navigationBars["Manage Friends"].waitForExistence(timeout: 10))

        let row = app.buttons["friends.manage.friend.00000000-0000-0000-0000-000000001112"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.navigationBars["Removal Test Friend"].waitForExistence(timeout: 10))

        let remove = app.buttons["friends.remove"]
        // The centered swipe hits the interactive friend map and rotates it instead of
        // scrolling the page. Drag through the page's padded gutter, outside the map.
        let window = app.windows.firstMatch
        let scrollStart = window.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.82))
        let scrollEnd = window.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.22))
        for _ in 0..<6 where !remove.isHittable {
            scrollStart.press(forDuration: 0.05, thenDragTo: scrollEnd)
        }
        XCTAssertTrue(remove.isHittable, "the visible friend-removal action should be reachable")
        remove.tap()
        XCTAssertTrue(app.staticTexts["Remove Removal Test Friend?"].waitForExistence(timeout: 5))
        let cancel = app.alerts.buttons["Cancel"]
        XCTAssertTrue(cancel.exists)
        cancel.tap()
        XCTAssertTrue(app.navigationBars["Removal Test Friend"].exists,
                      "cancelling must keep the friend")

        remove.tap()
        XCTAssertTrue(app.staticTexts["Remove Removal Test Friend?"].waitForExistence(timeout: 5))
        let confirmed = app.alerts.buttons["Remove friend"]
        XCTAssertTrue(confirmed.waitForExistence(timeout: 2))
        confirmed.tap()
        XCTAssertTrue(app.navigationBars["Manage Friends"].waitForExistence(timeout: 10))
        XCTAssertFalse(row.exists, "confirmed removal must delete the friend row")
        XCTAssertTrue(app.staticTexts["No friends yet"].waitForExistence(timeout: 5))

        BenchUI.flush(app)
        app.terminate()
    }

    func test_profile_scroll() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "profile.scroll@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        Thread.sleep(forTimeInterval: 2.0)
        let parks = app.buttons["profile.inventory.parksHeritage"]
        for _ in 0..<5 where !parks.isHittable { app.swipeUp() }
        XCTAssertTrue(parks.isHittable, "Parks & Heritage should fill the sixth Inventory slot")
        let window = app.windows.firstMatch
        for _ in 0..<4 { window.swipeUp(velocity: .fast) }
        for _ in 0..<2 { window.swipeDown(velocity: .fast) }
        BenchUI.flush(app)
        app.terminate()
    }

    func test_settings_open() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "settings.open@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        let button = NativeNavigation.profileSettings(in: app)
        guard button.waitForExistence(timeout: 20) else {
            BenchUI.flush(app); app.terminate()
            throw XCTSkip("Profile Settings button not found")
        }
        button.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 15))
        let window = app.windows.firstMatch
        for _ in 0..<3 { window.swipeUp() }
        BenchUI.flush(app)
        app.terminate()
    }

    func test_firstMapAutomationOpensPhotoScope() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "settings.firstMapPhotoScope@small",
                       additionalArguments: ["-hasOnboarded", "YES", "-firstMap.savedAt", "86400", "-sync.photos", "YES"],
                       fixtureTierOverride: "small")
        defer { app.terminate() }

        let more = app.buttons["firstMap.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        app.buttons["Automatic updates"].tap()
        XCTAssertTrue(app.navigationBars["Automation"].waitForExistence(timeout: 10))
        let scope = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Photos to include")).firstMatch
        XCTAssertTrue(scope.waitForExistence(timeout: 5))
        scope.tap()
        XCTAssertTrue(app.navigationBars["Photos"].waitForExistence(timeout: 10))
        BenchUI.flush(app)
    }

    func test_photoLibraryScopePrimaryActionIsVisibleAndUsable() {
        XCUIDevice.shared.orientation = .portrait
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "record.photoScopePrimaryAction@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)

        let recordButton = app.buttons["atlas.recordButton"]
        XCTAssertTrue(recordButton.waitForExistence(timeout: 10))
        recordButton.tap()
        XCTAssertTrue(app.navigationBars["Record"].waitForExistence(timeout: 10))

        let photos = app.buttons["record.photosImport"]
        XCTAssertTrue(photos.waitForExistence(timeout: 15))
        photos.tap()
        XCTAssertTrue(app.navigationBars["Photos"].waitForExistence(timeout: 10))
        #if targetEnvironment(simulator)
        // iOS can retain a pending sheet after simctl grants the fresh install access.
        let allowPhotos = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Full Access"]
        if allowPhotos.waitForExistence(timeout: 3) {
            allowPhotos.tap()
            XCTAssertTrue(allowPhotos.waitForNonExistence(timeout: 10))
        }
        #endif

        let importButton = app.buttons["photos.scope.import"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 5))
        XCTAssertTrue(importButton.isHittable)
        XCTAssertEqual(importButton.label, "Import from Photos")
        XCTAssertGreaterThanOrEqual(importButton.frame.height, 44,
                                    "the primary Photos action needs a full touch target")

        let access = app.descendants(matching: .any)["photos.scope.access"].firstMatch
        XCTAssertTrue(access.exists)
        #if targetEnvironment(simulator)
        let fullAccess = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND (label CONTAINS %@ OR value CONTAINS %@)",
            "photos.scope.access", "Full access", "Full access")).firstMatch
        XCTAssertTrue(fullAccess.waitForExistence(timeout: 5),
                      "The simulator fixture grants full Photos access before launch")
        #endif
        let settings = app.buttons["photos.scope.settings"]
        XCTAssertTrue(settings.isHittable)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Photos permission and album scope are separate"
        capture.lifetime = .keepAlways
        add(capture)

        XCUIDevice.shared.orientation = .landscapeLeft
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        for _ in 0..<4 where !importButton.isHittable { list.swipeUp() }
        XCTAssertTrue(importButton.isHittable, "Photos import remains reachable in landscape")
        let landscape = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        landscape.name = "Photos access landscape"
        landscape.lifetime = .keepAlways
        add(landscape)
        BenchUI.flush(app)
        app.terminate()
    }

    func test_remoteMCPSettings_open() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "settings.remoteMCP@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        let settings = NativeNavigation.profileSettings(in: app)
        guard settings.waitForExistence(timeout: 20) else {
            BenchUI.flush(app); app.terminate()
            throw XCTSkip("Profile Settings button not found")
        }
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 15))
        let security = app.buttons["settings.category.security"]
        XCTAssertTrue(security.waitForExistence(timeout: 10))
        security.tap()
        XCTAssertTrue(app.navigationBars["Security"].waitForExistence(timeout: 10))

        let remoteAccess = app.buttons["Remote AI Access"]
        for _ in 0..<4 where !remoteAccess.isHittable { app.swipeUp() }
        XCTAssertTrue(remoteAccess.isHittable)
        remoteAccess.tap()
        XCTAssertTrue(app.navigationBars["Remote AI Access"].waitForExistence(timeout: 10))
        let enabled = app.switches["remoteMCP.enabled"]
        XCTAssertTrue(enabled.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Your private Mapsake database remains the source of truth."].exists)
        if enabled.value as? String == "0" {
            XCTAssertFalse(app.buttons["Create one-time pairing code"].exists,
                           "pairing controls must stay hidden until the user opts in")
            enabled.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            XCTAssertTrue(app.alerts["Share selected data with an AI assistant?"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.alerts.buttons["Allow and Enable"].exists)
            XCTAssertTrue(app.alerts.buttons["Cancel"].exists)
            app.alerts.buttons["Cancel"].tap()
            XCTAssertEqual(enabled.value as? String, "0",
                           "dismissing informed consent must leave Remote AI Access disabled")
        } else {
            XCTAssertTrue(app.staticTexts["https://mcp.mapsake.app/mcp"].exists)
        }
        XCTAssertTrue(app.buttons["Privacy Policy"].exists)

        BenchUI.flush(app)
        app.terminate()
    }

    func test_thermalFeedbackKeepsPrivatePerformanceAttachment() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "feedback.thermalReport@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        let settings = NativeNavigation.profileSettings(in: app)
        guard settings.waitForExistence(timeout: 20) else {
            BenchUI.flush(app); app.terminate()
            throw XCTSkip("Profile Settings button not found")
        }
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 15))
        let support = app.buttons["settings.category.support"]
        XCTAssertTrue(support.waitForExistence(timeout: 10))
        support.tap()
        XCTAssertTrue(app.navigationBars["Support"].waitForExistence(timeout: 10))
        let feedback = app.buttons["Feedback"]
        for _ in 0..<4 where !feedback.isHittable { app.swipeUp() }
        XCTAssertTrue(feedback.isHittable)
        feedback.tap()
        XCTAssertTrue(app.navigationBars["Feedback"].waitForExistence(timeout: 10))

        let type = app.buttons["feedback.type"]
        XCTAssertTrue(type.waitForExistence(timeout: 5))
        type.tap()
        let thermal = app.buttons["Phone Getting Hot"]
        XCTAssertTrue(thermal.waitForExistence(timeout: 5))
        thermal.tap()
        XCTAssertTrue(app.descendants(matching: .any)["feedback.thermalNotice"]
            .waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@", "It does not include your locations"
        )).firstMatch.exists)

        let logs = app.switches["feedback.includeLogs"]
        for _ in 0..<4 where !logs.isHittable { app.swipeUp() }
        XCTAssertTrue(logs.isHittable)
        if logs.value as? String == "1" {
            // Tapping an XCUI Switch by element can hit its SwiftUI label on some simulator
            // runtimes without changing the value. Target the trailing control explicitly.
            logs.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            let switchedOff = expectation(
                for: NSPredicate(format: "value == %@", "0"),
                evaluatedWith: logs
            )
            wait(for: [switchedOff], timeout: 3)
        }
        XCTAssertEqual(logs.value as? String, "0")

        BenchUI.flush(app)
        app.terminate()
    }

    func test_dna_open() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "dna.open@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        let button = app.buttons["Travel DNA"]
        guard button.waitForExistence(timeout: 20) else {
            BenchUI.flush(app); app.terminate()
            throw XCTSkip("Travel DNA tile not found")
        }
        button.tap()
        XCTAssertTrue(app.scrollViews.firstMatch.waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 3.0)
        app.windows.firstMatch.swipeUp()
        BenchUI.flush(app)
        app.terminate()
    }

    func test_stamps_open() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "stamps.open@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        let button = app.buttons["profile.stamps"]
        guard button.waitForExistence(timeout: 20) else {
            BenchUI.flush(app); app.terminate()
            throw XCTSkip("Stamps tile not found")
        }
        button.tap()
        XCTAssertTrue(app.navigationBars["Passport Stamps"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 1.5)
        BenchUI.flush(app)
        app.terminate()
    }

    func test_passportFavoriteWorldClock() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "passport.favoriteClock@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 1)
        XCTAssertTrue(app.navigationBars["Passport"].waitForExistence(timeout: 20))
        let clock = app.buttons["World Clock"]
        XCTAssertTrue(clock.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Trips"].exists,
                      "adding favorite clocks must not remove the Trips entry")
        clock.tap()
        XCTAssertTrue(app.navigationBars["World Clock"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.descendants(matching: .any)["worldClock.list"].exists)
        // SwiftUI's Slider accessibility role varies between iOS releases when it is hosted in a
        // bottom safe-area inset. The stable app-owned identifier and hittability are the contract.
        let planner = app.descendants(matching: .any)["worldClock.timeSlider"]
        XCTAssertTrue(planner.waitForExistence(timeout: 15))
        XCTAssertTrue(planner.isHittable)
        XCTAssertTrue(app.buttons["worldClock.timeNow"].waitForExistence(timeout: 5))
        let favorite = app.buttons["Pin city"].firstMatch
        XCTAssertTrue(favorite.waitForExistence(timeout: 10))
        favorite.tap()
        XCTAssertTrue(app.buttons["Unpin city"].firstMatch.waitForExistence(timeout: 5))
        BenchUI.flush(app)
        app.terminate()
    }

    func test_passportStampsMovedBesideWorldClock() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "passport.stampsToolbar@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 1)
        XCTAssertTrue(app.navigationBars["Passport"].waitForExistence(timeout: 20))

        let clock = app.buttons["World Clock"]
        let stamps = app.buttons["passport.stamps"]
        XCTAssertTrue(clock.waitForExistence(timeout: 10))
        XCTAssertTrue(stamps.waitForExistence(timeout: 10))
        XCTAssertLessThan(clock.frame.minX, stamps.frame.minX,
                          "Passport stamps belongs immediately to the right of World Clock")
        XCTAssertEqual(
            app.buttons.matching(NSPredicate(format: "label == %@", "Passport stamps")).count, 1,
            "the former bottom Passport stamps button must not remain")

        stamps.tap()
        XCTAssertTrue(app.navigationBars["Passport Stamps"].waitForExistence(timeout: 10))

        BenchUI.flush(app)
        app.terminate()
    }

    func test_passportWorldClockMovedToAtlasRemainsSupplemental() throws {
        let app = XCUIApplication()
        // Preserve the historical journey ID: Atlas Time Zones remains the map experience even
        // though Passport once again offers a compact, favorite-focused clock list.
        BenchUI.launch(app, scenario: "passport.worldClockMovedToAtlas@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        let mapMode = app.buttons["atlas.filters"]
        XCTAssertTrue(mapMode.waitForExistence(timeout: 15))
        mapMode.tap()
        let timeZones = NativeNavigation.atlasFilter("atlas.timeZone.toggle", in: app)
        XCTAssertTrue(timeZones.waitForExistence(timeout: 5),
                      "Atlas must retain its full Time Zones map mode")
        BenchUI.tapAndWaitForAtlasRender(timeZones, in: app, timeout: 30)
        XCTAssertTrue(app.textFields["atlas.timeZone.search"].waitForExistence(timeout: 15))
        BenchUI.tapTab(app, 1)
        XCTAssertTrue(app.navigationBars["Passport"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["World Clock"].exists,
                      "Passport should expose the supplemental favorite clock list")
        XCTAssertTrue(app.buttons["Trips"].exists,
                      "the clock entry must not remove the neighboring Trips entry")
        BenchUI.flush(app)
        app.terminate()
    }

    func test_passportChipRequiresConsentAndPhysicalNFC() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "passport.chipConsent@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        openPassportNFCTool(app)
        let scan = app.buttons["Scan passport chip"]
        XCTAssertTrue(scan.waitForExistence(timeout: 10))
        scan.tap()
        XCTAssertTrue(app.navigationBars["Read passport chip"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Nothing is uploaded. The NFC read happens directly between this iPhone and your passport."].exists)

        XCTAssertTrue(app.staticTexts["Find the two passport code lines"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@", "page with your photo")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@", "machine-readable zone")).firstMatch.exists)

        let mrz = app.buttons["Scan passport code lines"]
        XCTAssertTrue(mrz.exists)
        XCTAssertFalse(mrz.isEnabled, "camera capture must remain disabled before explicit consent")
        let consent = app.switches["I understand and want to continue"]
        XCTAssertTrue(consent.exists)
        let consentValue = consent.value as? String
        consent.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let consentChanged = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in (consent.value as? String) != consentValue },
            object: consent
        )
        XCTAssertEqual(XCTWaiter.wait(for: [consentChanged], timeout: 3), .completed)
        let cameraEnabled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isEnabled == true"),
            object: app.buttons["Scan passport code lines"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [cameraEnabled], timeout: 3), .completed)

        let hold = app.buttons["Hold iPhone to passport"]
        for _ in 0..<3 where !hold.exists { app.swipeUp() }
        XCTAssertTrue(hold.exists)
        XCTAssertFalse(hold.isEnabled, "simulator must never pretend it can begin a Core NFC passport read")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@", "supported physical iPhone")).firstMatch.exists)

        app.navigationBars["Read passport chip"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Passport NFC"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Scan passport chip"].exists,
                      "cancelling the opt-in flow must not create a saved passport")
        app.navigationBars["Passport NFC"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Tools"].waitForExistence(timeout: 10))
        app.navigationBars["Tools"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 10))
        BenchUI.flush(app)
        app.terminate()
    }

    func test_passportChipWarnsBeforeImmediateAppLockSystemScanner() throws {
        let app = XCUIApplication()
        BenchUI.launch(
            app,
            scenario: "passport.immediateLockGuard@\(BenchUI.fixtureTier)",
            additionalArguments: ["-appLockFixture", "passportImmediate"])
        // App Lock cannot be backgrounded to create the ordinary settle snapshot here: doing so
        // would intentionally lock the fixture before the scanner journey begins. Capture both
        // settle and pre-interaction snapshots in-app, then background once for the post snapshot.
        BenchUI.captureSettledBaseline(app)
        BenchUI.captureSettledBaseline(app)
        openPassportNFCTool(app)
        app.buttons["Scan passport chip"].tap()
        XCTAssertTrue(app.navigationBars["Read passport chip"].waitForExistence(timeout: 10))

        let consent = app.switches["I understand and want to continue"]
        XCTAssertTrue(consent.waitForExistence(timeout: 5))
        consent.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let camera = app.buttons["Scan passport code lines"]
        XCTAssertTrue(camera.waitForExistence(timeout: 5))
        XCTAssertTrue(camera.isEnabled)
        camera.tap()

        XCTAssertTrue(app.staticTexts["App Lock is set to Immediately"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@", "Switching to another app still locks Mapsake")).firstMatch.exists)
        XCTAssertTrue(app.buttons["Continue passport scan"].exists)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Read passport chip"].exists)
        XCTAssertFalse(app.staticTexts["Mapsake is locked"].exists)

        BenchUI.flush(app)
        app.terminate()
    }

    private func openPassportNFCTool(_ app: XCUIApplication) {
        BenchUI.tapTab(app, 4)
        NativeNavigation.usable(app.buttons["profile.tools"]); app.buttons["profile.tools"].tap()
        let row = app.buttons["tools.passport-nfc"]
        NativeNavigation.usable(row); row.tap()
        XCTAssertTrue(app.navigationBars["Passport NFC"].waitForExistence(timeout: 10))
    }

    func test_memories_notificationSettings() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "memories.notificationSettings@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        app.open(try XCTUnwrap(URL(string: "mapsake://memories")))
        let firstRunPrompt = app.alerts["Daily memories"].buttons["Not now"]
        if firstRunPrompt.waitForExistence(timeout: 3) { firstRunPrompt.tap() }

        let settings = app.buttons["On This Day settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        let calendar = app.buttons["Pick a date"]
        XCTAssertTrue(calendar.exists)
        XCTAssertLessThan(settings.frame.minX, calendar.frame.minX)
        settings.tap()

        let notificationsToggle = app.switches["memories.notifications.toggle"]
        let excludeLivedToggle = app.switches["memories.excludeLived.toggle"]
        XCTAssertTrue(notificationsToggle.waitForExistence(timeout: 10))
        XCTAssertTrue(excludeLivedToggle.waitForExistence(timeout: 10))
        XCTAssertLessThan(notificationsToggle.frame.minY, excludeLivedToggle.frame.minY)
        let initialExcludeValue = excludeLivedToggle.value as? String
        // In a medium-height Form sheet, XCTest's generic switch tap can resolve to the row's
        // leading label. Hit the trailing control area explicitly, matching a user's thumb tap.
        excludeLivedToggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                (excludeLivedToggle.value as? String) != initialExcludeValue
            },
            object: excludeLivedToggle
        )
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 3), .completed)
        excludeLivedToggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let restored = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                (excludeLivedToggle.value as? String) == initialExcludeValue
            },
            object: excludeLivedToggle
        )
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 3), .completed)
        XCTAssertTrue(app.staticTexts["Notification preview"].exists)
        let locationStyle = app.buttons["memories.notifications.locationStyle"]
        let maximumPlaces = app.buttons["memories.notifications.maximumPlaces"]
        XCTAssertTrue(locationStyle.exists)
        XCTAssertTrue(maximumPlaces.exists)
        locationStyle.tap()
        XCTAssertTrue(app.buttons["City and country"].waitForExistence(timeout: 3))
        app.buttons["City and country"].tap()
        let countryStyle = app.buttons["memories.notifications.countryStyle"]
        XCTAssertTrue(countryStyle.waitForExistence(timeout: 3))
        XCTAssertTrue(countryStyle.isEnabled)
        locationStyle.tap()
        XCTAssertTrue(app.buttons["Place name"].waitForExistence(timeout: 3))
        app.buttons["Place name"].tap()
        let notificationTime = app.datePickers["memories.notifications.time"]
        for _ in 0..<5 where !notificationTime.exists { app.swipeUp() }
        XCTAssertTrue(notificationTime.exists)
        for weekday in 1...7 {
            let day = app.buttons["memories.notifications.weekday.\(weekday)"]
            for _ in 0..<5 where !day.exists { app.swipeUp() }
            XCTAssertTrue(day.exists)
            XCTAssertEqual(day.value as? String, "On")
        }

        BenchUI.flush(app)
        app.terminate()
    }

    func test_constellations_open() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "constellations.open@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)

        let memories = app.buttons["profile.memories"]
        for _ in 0..<8 where !memories.exists || !memories.isHittable { app.swipeUp() }
        XCTAssertTrue(memories.waitForExistence(timeout: 20) && memories.isHittable)
        memories.tap()
        XCTAssertTrue(app.navigationBars["Memories"].waitForExistence(timeout: 10))

        let constellations = app.buttons["memories.constellations"]
        XCTAssertTrue(constellations.waitForExistence(timeout: 10))
        constellations.tap()
        XCTAssertTrue(app.staticTexts["Constellations"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 4.0)
        BenchUI.flush(app)
        app.terminate()
    }

    func test_templateExamples_followSelectedFormatAndTemplate() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "import.templateExamples@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        let recordButton = app.buttons["atlas.recordButton"]
        XCTAssertTrue(recordButton.waitForExistence(timeout: 10))
        recordButton.tap()
        XCTAssertTrue(app.navigationBars["Record"].waitForExistence(timeout: 10))

        let batchImport = app.buttons["record.batchImport"]
        XCTAssertTrue(batchImport.waitForExistence(timeout: 10))
        batchImport.tap()
        XCTAssertTrue(app.navigationBars["Import files and URLs"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["batchImport.generateTemplateFile"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["batchImport.generateTemplateURL"].waitForExistence(timeout: 10))

        addBatchURL("example.com/travels.csv", to: app)
        addBatchURL("example.com/travels.json", to: app)

        // SwiftUI applies the source-row identifier to its nested navigation links on iOS 26.3,
        // so select these two visible links by their stable localized label.
        let examples = app.buttons.matching(identifier: "View file format examples")
        for _ in 0..<4 where examples.count < 2 {
            app.swipeUp()
        }
        XCTAssertEqual(examples.count, 2)
        examples.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["File format example"].waitForExistence(timeout: 10))
        let csvContent = app.staticTexts["templateExample.content"]
        XCTAssertTrue(csvContent.waitForExistence(timeout: 10))
        XCTAssertTrue(csvContent.label.contains("name,countryISO2"))

        app.navigationBars["File format example"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(examples.element(boundBy: 1).waitForExistence(timeout: 10))
        examples.element(boundBy: 1).tap()
        XCTAssertTrue(app.navigationBars["File format example"].waitForExistence(timeout: 10))
        let jsonContent = app.staticTexts["templateExample.content"]
        XCTAssertTrue(jsonContent.waitForExistence(timeout: 10))
        XCTAssertTrue(jsonContent.label.contains("\"marks\""))
        XCTAssertTrue(jsonContent.label.contains("\"name\""))

        BenchUI.flush(app)
        app.terminate()
    }

    func test_batchImport_collectsMultipleWebSources() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "import.batchSources@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        let recordButton = app.buttons["atlas.recordButton"]
        XCTAssertTrue(recordButton.waitForExistence(timeout: 10))
        recordButton.tap()
        XCTAssertTrue(app.navigationBars["Record"].waitForExistence(timeout: 10))

        let batchImport = app.buttons["record.batchImport"]
        XCTAssertTrue(batchImport.waitForExistence(timeout: 10))
        batchImport.tap()
        XCTAssertTrue(app.navigationBars["Import files and URLs"].waitForExistence(timeout: 10))

        addBatchURL("example.com/travels.csv", to: app)
        addBatchURL("https://localhost:8080/backup.json", to: app)

        let sourceCount = app.staticTexts["batchImport.sourceCount"]
        XCTAssertTrue(sourceCount.waitForExistence(timeout: 10))
        XCTAssertEqual(sourceCount.label, "2")
        let start = app.buttons["batchImport.start"]
        for _ in 0..<4 where !start.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(start.isEnabled)

        BenchUI.flush(app)
        app.terminate()
    }

    private func addBatchURL(_ value: String, to app: XCUIApplication) {
        let button = app.buttons["batchImport.showURLPrompt"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        // SwiftUI alerts do not consistently forward a TextField accessibility identifier on
        // every supported iOS runtime, but this alert owns exactly one field.
        let input = app.alerts.textFields.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()
        input.typeText(value)
        app.alerts.buttons["Add"].tap()
    }
}

/// Runs after PhotoExplorerUITests so this new journey cannot consume the established explorer
/// lane's first-index/cache measurements and make those regression signals disappear.
final class TravelGamesBench: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func test_travelGames_openAsQuietProfileDestination() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "travelGames.open@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        let memories = app.buttons["profile.memories"]
        for _ in 0..<5 where !memories.isHittable { app.swipeUp() }
        NativeNavigation.usable(memories); memories.tap()
        let games = app.buttons["memories.travelGames"]
        for _ in 0..<5 where !games.isHittable { app.swipeUp() }
        XCTAssertTrue(games.waitForExistence(timeout: 20))
        games.tap()

        XCTAssertTrue(app.navigationBars["Travel Games"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.descendants(matching: .any)["travelGames.where"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.descendants(matching: .any)["travelGames.timeline"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["travelGames.pinThePhoto"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["travelGames.wikipediaTrivia"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["travelGames.countryOutline"].exists)
        BenchUI.flush(app)
        app.terminate()
    }
}

/// Runs last because it intentionally swaps the simulator fixture to a no-photo/manual-only world.
final class ZZManualOnlyBench: XCTestCase {
    func test_manualOnlyProfileKeepsLocationGamesAndDisablesPhotoGames() {
        let app = XCUIApplication()
        BenchUI.launch(
            app, scenario: "manualOnly.games@\(BenchUI.fixtureTier)",
            additionalArguments: ["-benchDataProfile", "manualOnly"]
        )
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        let memories = app.buttons["profile.memories"]
        for _ in 0..<5 where !memories.isHittable { app.swipeUp() }
        NativeNavigation.usable(memories); memories.tap()
        let games = app.buttons["memories.travelGames"]
        XCTAssertTrue(games.waitForExistence(timeout: 20)); games.tap()
        XCTAssertTrue(app.navigationBars["Travel Games"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.descendants(matching: .any)["travelGames.countryOutline"].waitForExistence(timeout: 30))
        let trivia = app.buttons["travelGames.wikipediaTrivia"]
        XCTAssertTrue(trivia.exists)
        XCTAssertTrue(trivia.isEnabled, "manual locations should unlock the opt-in trivia game")
        XCTAssertTrue(app.staticTexts["Add photos from at least two destinations to play."].exists)
        XCTAssertTrue(app.staticTexts["Add a location-enabled photo to play."].exists)
        XCTAssertTrue(app.staticTexts["A trip needs at least three accessible dated photos."].exists)
        BenchUI.flush(app); app.terminate()
    }
}

/// Runs after the manual-only swap and verifies the actual first-use Atlas affordance.
final class ZZZEmptyAtlasBench: XCTestCase {
    func test_emptyAtlasProminentlyLabelsTheRecordButton() {
        let app = XCUIApplication()
        BenchUI.launch(
            app, scenario: "emptyAtlas.firstAction@\(BenchUI.fixtureTier)",
            additionalArguments: ["-benchDataProfile", "empty"]
        )
        let record = app.buttons["atlas.recordButton"]
        XCTAssertTrue(record.waitForExistence(timeout: 20))
        XCTAssertEqual(record.label, "Start your map")
        XCTAssertTrue(record.isHittable)
        // This is a functional empty-state assertion, not a performance interaction. There is no
        // post-gesture measurement window to fold, so do not emit an incomplete snapshot triplet.
        app.terminate()
    }
}
