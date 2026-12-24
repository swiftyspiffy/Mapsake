import XCTest

final class StorageDiagnosticsUITests: XCTestCase {
    func testAboutDeveloperProfileAndFeedback() {
        let app = XCUIApplication()
        continueAfterFailure = false
        BenchUI.launch(app, scenario: "about.developer@small", fixtureTierOverride: "small",
                       initialTab: "profile", waitForAtlas: false)
        defer { app.terminate() }
        NativeNavigation.profileSettings(in: app).tap()
        for identifier in ["settings.category.support", "About Mapsake"] {
            let button = app.buttons[identifier]
            NativeNavigation.usable(button)
            button.tap()
        }
        let developer = app.buttons["about.developer"]
        NativeNavigation.usable(developer)
        let repository = app.descendants(matching: .any)["about.github"].firstMatch
        XCTAssertTrue(repository.exists)
        developer.tap()
        XCTAssertTrue(app.navigationBars["Developer"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Cole"].exists)
        XCTAssertTrue(app.staticTexts["Developer of Mapsake"].exists)
        XCTAssertFalse(repository.exists)
        let feedback = app.buttons["developer.feedback"]
        if feedback.exists {
            feedback.tap()
            XCTAssertTrue(app.navigationBars["Feedback"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.descendants(matching: .any)["feedback.detailedStorageNotice"].firstMatch.exists)
            NativeNavigation.back(from: "Feedback", in: app)
        } else {
            // Source builds offer email. Don't leave the app or compose a message in this test.
            let email = app.descendants(matching: .any)["developer.feedback.email"].firstMatch
            XCTAssertTrue(email.exists && email.isHittable)
        }
        let discord = app.buttons["developer.discord"]
        for _ in 0..<5 where !discord.exists || !discord.isHittable { app.swipeUp() }
        XCTAssertTrue(discord.isHittable)
        XCTAssertTrue(discord.label.contains("swiftyspiffy"))
    }

    func testAdvancedFeedbackIncludesDetailedStorageOnlyAfterSendConfirmation() throws {
        let app = XCUIApplication()
        continueAfterFailure = false
        BenchUI.launch(app, scenario: "feedback.advancedDetailed@\(BenchUI.fixtureTier)")
        defer { BenchUI.flush(app); app.terminate() }
        BenchUI.flushAndResume(app)
        openAdvanced(app)
        let feedback = app.buttons["advanced.feedback"]
        for _ in 0..<8 where !feedback.isHittable { app.swipeUp() }
        XCTAssertTrue(feedback.isHittable); feedback.tap()
        assertDetailedFeedback(app)
    }

    func testStorageInspectorFeedbackIncludesDetailedStorageWithoutAStickyPreference() throws {
        let app = XCUIApplication()
        continueAfterFailure = false
        BenchUI.launch(app, scenario: "feedback.inspectorDetailed@\(BenchUI.fixtureTier)")
        defer { BenchUI.flush(app); app.terminate() }
        BenchUI.flushAndResume(app)
        openAdvanced(app)
        let inspector = app.buttons["advanced.storageInspector"]
        for _ in 0..<8 where !inspector.isHittable { app.swipeUp() }
        XCTAssertTrue(inspector.isHittable); inspector.tap()
        XCTAssertTrue(app.descendants(matching: .any)["storageInspector.total"].firstMatch.waitForExistence(timeout: 30))
        let feedback = app.buttons["storageInspector.feedback"]
        for _ in 0..<12 where !feedback.isHittable { app.swipeUp() }
        XCTAssertTrue(feedback.isHittable); feedback.tap()
        assertDetailedFeedback(app)
        // Go back to Support in the same process. The ordinary route must remain opt-in/redacted.
        for title in ["Feedback", "Storage inspector", "Advanced", "About Mapsake"] {
            XCTAssertTrue(app.navigationBars[title].exists)
            app.navigationBars[title].buttons.element(boundBy: 0).tap()
        }
        let ordinary = app.buttons["Feedback"]
        for _ in 0..<8 where !ordinary.isHittable { app.swipeDown() }
        XCTAssertTrue(ordinary.isHittable); ordinary.tap()
        XCTAssertFalse(app.descendants(matching: .any)["feedback.detailedStorageNotice"].firstMatch.exists)
        let toggle = app.switches["feedback.includeStorageDiagnostics"]
        for _ in 0..<8 where !toggle.isHittable { app.swipeUp() }
        XCTAssertEqual(toggle.value as? String, "0")
    }

    private func openAdvanced(_ app: XCUIApplication) {
        BenchUI.tapTab(app, 4)
        let settings = NativeNavigation.profileSettings(in: app)
        XCTAssertTrue(settings.waitForExistence(timeout: 20)); settings.tap()
        let support = app.buttons["settings.category.support"]
        XCTAssertTrue(support.waitForExistence(timeout: 10)); support.tap()
        for title in ["About Mapsake", "Advanced"] {
            let link = app.buttons[title]
            for _ in 0..<8 where !link.isHittable { app.swipeUp() }
            XCTAssertTrue(link.isHittable); link.tap()
        }
    }

    private func assertDetailedFeedback(_ app: XCUIApplication) {
        XCTAssertTrue(app.navigationBars["Feedback"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["feedback.detailedStorageNotice"].firstMatch.exists)
        let form = app.collectionViews["feedback.form"]
        let details = app.descendants(matching: .any)["feedback.details"].firstMatch
        for _ in 0..<4 where !details.isHittable { form.swipeUp() }
        XCTAssertTrue(details.waitForExistence(timeout: 5)); details.tap(); details.typeText("Storage test, do not send")
        let toggle = app.switches["feedback.includeStorageDiagnostics"]
        for _ in 0..<12 where !toggle.isHittable { scrollFeedbackUp(app, form: form) }
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertTrue(app.descendants(matching: .any)["feedback.storageMeasured"].firstMatch.waitForExistence(timeout: 30))
        let send = app.buttons["feedback.send"]
        for _ in 0..<12 where !send.isHittable { scrollFeedbackUp(app, form: form) }
        XCTAssertTrue(send.isEnabled); send.tap()
        let consent = app.alerts["Send detailed storage report?"]
        XCTAssertTrue(consent.waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Detailed storage filename consent"
        shot.lifetime = .keepAlways; add(shot)
        consent.buttons["Cancel"].tap() // Never confirm an actual network upload in UI tests.
        XCTAssertTrue(consent.waitForNonExistence(timeout: 5))
    }

    private func scrollFeedbackUp(_ app: XCUIApplication, form: XCUIElement) {
        // Forms extend behind the keyboard. Keep every drag inside the visible viewport;
        // interactive dismissal may leave the keyboard visible while scrolling upward.
        guard app.keyboards.firstMatch.exists else { form.swipeUp(); return }
        let top = form.frame.minY + 100
        // XCTest's keyboard frame can omit the prediction/accessory row above the keys.
        let bottom = min(form.frame.maxY - 30, app.keyboards.firstMatch.frame.minY - 100)
        let origin = form.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: 20, dy: bottom - form.frame.minY))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 20, dy: top - form.frame.minY)))
    }

    func testAdvancedStorageInspectorIsReachable() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "storage.advancedInspector@\(BenchUI.fixtureTier)")
        defer { BenchUI.flush(app); app.terminate() }
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        let settings = NativeNavigation.profileSettings(in: app)
        XCTAssertTrue(settings.waitForExistence(timeout: 20)); settings.tap()
        let support = app.buttons["settings.category.support"]
        XCTAssertTrue(support.waitForExistence(timeout: 10)); support.tap()
        for title in ["About Mapsake", "Advanced"] {
            let button = app.buttons[title]
            for _ in 0..<8 where !button.isHittable { app.swipeUp() }
            XCTAssertTrue(button.isHittable); button.tap()
        }
        let inspector = app.buttons["advanced.storageInspector"]
        for _ in 0..<8 where !inspector.isHittable { app.swipeUp() }
        XCTAssertTrue(inspector.isHittable); inspector.tap()
        XCTAssertTrue(app.navigationBars["Storage inspector"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["storageInspector.total"].firstMatch.waitForExistence(timeout: 30))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Advanced storage inspector"
        screenshot.lifetime = .keepAlways; add(screenshot)
    }

    func testStorageInspectorIsReadOnlyUntilConfirmationAndCanRefresh() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "storage.inspector@\(BenchUI.fixtureTier)")
        defer { BenchUI.flush(app); app.terminate() }
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        let settings = NativeNavigation.profileSettings(in: app)
        XCTAssertTrue(settings.waitForExistence(timeout: 20)); settings.tap()
        let data = app.buttons["settings.category.data"]
        XCTAssertTrue(data.waitForExistence(timeout: 10)); data.tap()
        let storage = app.buttons["settings.destination.storageConsumption"]
        XCTAssertTrue(storage.waitForExistence(timeout: 10)); storage.tap()
        let inspector = app.buttons["storageConsumption.inspector"]
        for _ in 0..<8 where !inspector.isHittable { app.swipeUp() }
        XCTAssertTrue(inspector.isHittable); inspector.tap()
        XCTAssertTrue(app.navigationBars["Storage inspector"].waitForExistence(timeout: 10))
        let total = app.descendants(matching: .any)["storageInspector.total"].firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["Clear travel database"].exists)
        let refresh = app.buttons["storageInspector.refresh"]
        XCTAssertTrue(refresh.isEnabled); refresh.tap()
        let ready = NSPredicate(format: "enabled == true")
        expectation(for: ready, evaluatedWith: refresh)
        waitForExpectations(timeout: 30)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Storage inspector read-only breakdown"
        screenshot.lifetime = .keepAlways; add(screenshot)
        let cleanup = app.buttons["storageInspector.cleanup"]
        for _ in 0..<10 where !cleanup.isHittable { app.swipeUp() }
        XCTAssertTrue(cleanup.exists)
        if cleanup.isEnabled {
            cleanup.tap()
            XCTAssertTrue(app.alerts["Remove old temporary copies?"].waitForExistence(timeout: 5))
            app.alerts.buttons["Cancel"].tap()
        }
        // No upload and no deletion. Mutation behavior uses isolated filesystem fixtures.
    }

    func testStorageReportRequiresOptInAndPreviewsCapacityWithoutSending() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "feedback.storageConsent@\(BenchUI.fixtureTier)")
        defer { BenchUI.flush(app); app.terminate() }
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        let settings = NativeNavigation.profileSettings(in: app)
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()
        let support = app.buttons["settings.category.support"]
        XCTAssertTrue(support.waitForExistence(timeout: 10))
        support.tap()
        let feedback = app.buttons["Feedback"]
        for _ in 0..<4 where !feedback.isHittable { app.swipeUp() }
        XCTAssertTrue(feedback.isHittable)
        feedback.tap()
        XCTAssertTrue(app.navigationBars["Feedback"].waitForExistence(timeout: 10))
        let form = app.collectionViews["feedback.form"]
        XCTAssertTrue(form.waitForExistence(timeout: 10))
        let toggle = app.switches["feedback.includeStorageDiagnostics"]
        // Lazy Forms may not create the row until it is scrolled into view.
        for _ in 0..<6 where !toggle.isHittable { form.swipeUp() }
        XCTAssertTrue(toggle.isHittable)
        // Use the actual form viewport, including a smaller centered iPad sheet.
        if toggle.frame.maxY > form.frame.maxY - 240 { form.swipeUp() }
        for _ in 0..<6 where !toggle.isHittable { form.swipeUp() }
        XCTAssertTrue(toggle.isHittable)
        XCTAssertEqual(toggle.value as? String, "0")
        let preview = app.descendants(matching: .any)["feedback.storageMeasured"].firstMatch
        XCTAssertFalse(preview.exists)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertTrue(app.staticTexts["Device capacity"].exists)
        XCTAssertTrue(app.staticTexts["Available storage"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Storage feedback consent and capacity preview"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(preview.exists)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 20))
        // Never tap Send in automated UI tests; upload tests use an isolated URLProtocol/server.
    }
}
