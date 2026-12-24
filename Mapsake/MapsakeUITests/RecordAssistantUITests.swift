import XCTest
import UIKit

final class RecordAssistantUITests: XCTestCase {
    private var appearanceArguments: [String] {
        ["-theme.mode", ProcessInfo.processInfo.environment["MAPSAKE_TEST_THEME"] ?? "light"]
    }
    override func setUpWithError() throws {
        continueAfterFailure = false
        #if !targetEnvironment(simulator)
        throw XCTSkip("Record mutation journeys require disposable Simulator fixtures")
        #endif
    }

    func testRecordAssistantLandscapeComposerAndPreview() throws {
        let app = XCUIApplication()
        let fixture = #"[{"operation":"add","kind":"country","name":"Japan","status":"next"}]"#
        BenchUI.launch(app, scenario: "record.assistant.landscape@small", additionalArguments: [
            "-benchRecordAssistantIntent", fixture
        ] + appearanceArguments, fixtureTierOverride: "small")
        defer { XCUIDevice.shared.orientation = .portrait; app.terminate() }
        XCUIDevice.shared.orientation = .landscapeLeft
        let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height
        }, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [landscape], timeout: 10), .completed)
        openAssistant(app)
        let input = app.textFields["record.assistant.input"].exists
            ? app.textFields["record.assistant.input"] : app.textViews["record.assistant.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap(); input.typeText("Add Japan to Next")
        app.buttons["record.assistant.submit"].tap()
        XCTAssertTrue(["", "Describe the places to change"].contains(input.value as? String ?? ""), "Sending clears the composer")
        let approve = app.buttons["record.assistant.approve"]
        scrollToReview(app)
        XCTAssertTrue(approve.waitForExistence(timeout: 10))
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = "Record assistant landscape preview"; image.lifetime = .keepAlways; add(image)
        app.buttons["record.assistant.cancel"].tap()
        XCTAssertTrue(approve.waitForNonExistence(timeout: 5))
        app.buttons["Close"].tap()
        XCTAssertTrue(app.navigationBars["Record"].waitForExistence(timeout: 10))
    }

    func testRecordAssistantReviewUpdateCancelAndApprove() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        let fixture = #"[{"operation":"add","kind":"city","name":"Tbilisi","country":"Georgia","status":"next"}]"#
        BenchUI.launch(app, scenario: "record.assistant@small", additionalArguments: [
            "-benchRecordAssistantIntent", fixture
        ] + appearanceArguments, fixtureTierOverride: "small")
        openAssistant(app)
        let input = app.textFields["record.assistant.input"].exists
            ? app.textFields["record.assistant.input"] : app.textViews["record.assistant.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        let first = XCTAttachment(screenshot: app.screenshot())
        first.name = "Record assistant examples"; first.lifetime = .keepAlways; add(first)
        input.tap(); input.typeText("Add Tbilisi, Georgia to Next")
        app.buttons["record.assistant.submit"].tap()
        XCTAssertTrue(["", "Describe the places to change"].contains(input.value as? String ?? ""), "Sending clears the composer")
        let approve = app.buttons["record.assistant.approve"]
        scrollToReview(app)
        XCTAssertTrue(approve.waitForExistence(timeout: 10))
        XCTAssertTrue(approve.isEnabled)
        let review = XCTAttachment(screenshot: app.screenshot())
        review.name = "Record assistant action preview"; review.lifetime = .keepAlways; add(review)
        app.buttons["record.assistant.update"].tap()
        XCTAssertTrue(approve.waitForNonExistence(timeout: 5))
        app.buttons["record.assistant.submit"].tap()
        scrollToReview(app)
        app.buttons["record.assistant.cancel"].tap()
        XCTAssertTrue(approve.waitForNonExistence(timeout: 5))
        input.tap(); input.typeText("Add Tbilisi, Georgia to Next")
        app.buttons["record.assistant.submit"].tap()
        scrollToReview(app)
        approve.tap()
        XCTAssertTrue(app.staticTexts["record.assistant.saved"].waitForExistence(timeout: 10))
        XCTAssertTrue(approve.waitForNonExistence(timeout: 5))
        app.buttons["Close"].tap()
        XCTAssertTrue(app.navigationBars["Record"].waitForExistence(timeout: 10))
        app.terminate()
    }

    func testClarificationReplyProducesPreviewAndClearsComposer() throws {
        let app = XCUIApplication()
        let fixture = #"{"question":"Which places would you like to change?","actions":[{"operation":"add","kind":"country","name":"Namibia","status":"next"}]}"#
        BenchUI.launch(app, scenario: "record.assistant.clarification@small", additionalArguments: ["-benchRecordAssistantIntent", fixture] + appearanceArguments, fixtureTierOverride: "small")
        defer { app.terminate() }
        openAssistant(app)
        let input = app.textFields["record.assistant.input"].exists ? app.textFields["record.assistant.input"] : app.textViews["record.assistant.input"]
        input.tap(); input.typeText("Add these countries to Next")
        app.buttons["record.assistant.submit"].tap()
        XCTAssertTrue(app.buttons["record.assistant.cancelClarification"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["record.assistant.approve"].exists)
        input.tap(); input.typeText("Namibia")
        app.buttons["record.assistant.submit"].tap()
        scrollToReview(app)
        XCTAssertTrue(app.buttons["record.assistant.approve"].isEnabled)
        XCTAssertFalse(app.buttons["record.assistant.cancelClarification"].exists)
        app.buttons["record.assistant.cancel"].tap()
        XCTAssertFalse(app.buttons["record.assistant.approve"].exists)
        app.buttons["Close"].tap()
    }

    func testReportedCountryRequestReachesNextPreviewWithoutAQuestion() throws {
        let app = XCUIApplication()
        let fixture = #"[{"operation":"add","kind":"place","name":"Thailand","status":"next"}]"#
        BenchUI.launch(app, scenario: "record.assistant.country@small", additionalArguments: [
            "-benchRecordAssistantIntent", fixture
        ] + appearanceArguments, fixtureTierOverride: "small")
        defer { app.terminate() }
        openAssistant(app)
        let input = app.textFields["record.assistant.input"].exists ? app.textFields["record.assistant.input"] : app.textViews["record.assistant.input"]
        input.tap(); input.typeText("Go and add Thailand to my next as well")
        app.buttons["record.assistant.submit"].tap()
        scrollToReview(app)
        XCTAssertTrue(app.staticTexts["Add Thailand to next"].exists)
        XCTAssertTrue(app.buttons["record.assistant.approve"].isEnabled)
        XCTAssertFalse(app.buttons["record.assistant.cancelClarification"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Reported country request previews Next"; screenshot.lifetime = .keepAlways; add(screenshot)
        app.buttons["record.assistant.cancel"].tap()
        app.buttons["Close"].tap()
    }

    func testVoiceAutomaticallyProcessesAndReopensForClarification() throws {
        let app = XCUIApplication()
        let fixture = #"{"question":"Which places would you like to change?","actions":[{"operation":"add","kind":"country","name":"Botswana","status":"next"}]}"#
        BenchUI.launch(app, scenario: "record.assistant.voiceFollowUp@small", additionalArguments: [
            "-benchRecordAssistantIntent", fixture, "-benchRecordVoiceTranscripts", #"["Add these countries to Next", "Botswana"]"#
        ] + appearanceArguments, fixtureTierOverride: "small")
        defer { app.terminate() }
        openAssistant(app)
        app.buttons["record.assistant.microphone"].tap()
        XCTAssertTrue(app.buttons["record.assistant.cancelClarification"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Listening on this device…"].exists, "A voice clarification reopens the microphone")
        scrollToReview(app)
        XCTAssertTrue(app.buttons["record.assistant.approve"].isEnabled)
        XCTAssertFalse(app.staticTexts["Listening on this device…"].exists)
        app.buttons["record.assistant.cancel"].tap()
        app.buttons["Close"].tap()
    }

    func testReportedNextPairIgnoresContradictoryModelQuestionInBothThemes() throws {
        try assertNamedPairPreview(
            query: "Add Japan and Italy to my next list", names: ["Japan", "Italy"], status: "next", voice: false)
    }

    func testReportedVisitedVoicePairPreviewsWithoutReopeningMicrophoneInBothThemes() throws {
        try assertNamedPairPreview(
            query: "I have previously visited Thailand and Sri Lanka", names: ["Thailand", "Sri Lanka"], status: "visited", voice: true)
    }

    private func assertNamedPairPreview(query: String, names: [String], status: String, voice: Bool) throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        // Exercise both a country interpretation and an unspecified-kind interpretation.
        // Italy also names cities, so the latter must retain the real catalog choice.
        let actions = names.map { ["operation": "add", "kind": voice ? "country" : "place", "name": $0, "status": status] }
        let fixture = String(decoding: try JSONSerialization.data(withJSONObject: [
            "actions": actions, "issue": "needsPlaceNames"
        ]), as: UTF8.self)
        let transcripts = String(decoding: try JSONSerialization.data(withJSONObject: [query]), as: UTF8.self)
        for theme in ["light", "dark"] {
            XCUIDevice.shared.orientation = .portrait
            let app = XCUIApplication()
            var arguments = ["-benchRecordAssistantIntent", fixture, "-theme.mode", theme, "-benchDataProfile", "empty"]
            if voice { arguments += ["-benchRecordVoiceTranscripts", transcripts] }
            BenchUI.launch(app, scenario: "record.assistant.modelQuestion.\(status).\(theme)@small",
                           additionalArguments: arguments, fixtureTierOverride: "small")
            if UIDevice.current.userInterfaceIdiom == .pad && theme == "dark" {
                XCUIDevice.shared.orientation = .landscapeLeft
                let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height
                }, object: app)
                XCTAssertEqual(XCTWaiter.wait(for: [landscape], timeout: 10), .completed)
            }
            openAssistant(app)
            let input = app.textFields["record.assistant.input"].exists
                ? app.textFields["record.assistant.input"] : app.textViews["record.assistant.input"]
            if voice { app.buttons["record.assistant.microphone"].tap() }
            else { input.tap(); input.typeText(query); app.buttons["record.assistant.submit"].tap() }
            if !voice { chooseItalyCountry(app) }
            scrollToReview(app)
            for name in names { XCTAssertTrue(app.staticTexts["Add \(name) to \(status)"].exists) }
            let approve = app.buttons["record.assistant.approve"]
            XCTAssertTrue(approve.isEnabled)
            XCTAssertFalse(app.buttons["record.assistant.cancelClarification"].exists)
            XCTAssertFalse(app.staticTexts["Which places would you like to change?"].exists)
            XCTAssertFalse(app.staticTexts["Listening on this device…"].exists)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Named \(status) pair reaches review \(theme)"; shot.lifetime = .keepAlways; add(shot)
            // Cancellation must not save; the same request can still propose both additions.
            app.buttons["record.assistant.cancel"].tap()
            input.tap(); input.typeText(query); app.buttons["record.assistant.submit"].tap()
            if !voice { chooseItalyCountry(app) }
            scrollToReview(app)
            for name in names { XCTAssertTrue(app.staticTexts["Add \(name) to \(status)"].exists) }
            // Keep the empty fixture for the second theme; exercise saving after its review.
            if theme == "dark" {
                approve.tap()
                XCTAssertTrue(app.staticTexts["record.assistant.saved"].waitForExistence(timeout: 10))
            } else { app.buttons["record.assistant.cancel"].tap() }
            XCTAssertFalse(approve.exists)
            app.buttons["Close"].tap()
            app.terminate()
        }
    }

    private func chooseItalyCountry(_ app: XCUIApplication) {
        let country = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Italy' AND label CONTAINS[c] 'country'")).firstMatch
        XCTAssertTrue(country.waitForExistence(timeout: 10), "An ambiguous name needs a catalog choice, not another AI question")
        let scroll = app.scrollViews.allElementsBoundByIndex.last ?? app
        for _ in 0..<4 where !country.isHittable { scroll.swipeUp() }
        country.tap()
        XCTAssertFalse(app.buttons["record.assistant.cancelClarification"].exists)
    }

    func testUnresolvedRequestCanBeUpdatedAfterComposerClears() throws {
        let app = XCUIApplication()
        let fixture = #"[{"operation":"add","kind":"city","name":"UnresolvedTownFixture119","status":"next"}]"#
        BenchUI.launch(app, scenario: "record.assistant.unresolved@small", additionalArguments: ["-benchRecordAssistantIntent", fixture] + appearanceArguments, fixtureTierOverride: "small")
        defer { app.terminate() }
        openAssistant(app)
        let input = app.textFields["record.assistant.input"].exists ? app.textFields["record.assistant.input"] : app.textViews["record.assistant.input"]
        input.tap(); input.typeText("Add UnresolvedTownFixture119 to Next")
        app.buttons["record.assistant.submit"].tap()
        let update = app.buttons["record.assistant.update"]
        XCTAssertTrue(update.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["record.assistant.approve"].exists)
        update.tap()
        XCTAssertTrue((input.value as? String ?? "").contains("UnresolvedTownFixture119"))
        app.buttons["Close"].tap()
    }

    func testYandexEntryExplainsPermissionsAndCancelsWithoutConnecting() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "record.yandex@small", additionalArguments: appearanceArguments, fixtureTierOverride: "small")
        defer { app.terminate() }
        app.buttons["atlas.recordButton"].tap()
        XCTAssertTrue(app.navigationBars["Record"].waitForExistence(timeout: 10))
        let list = app.collectionViews.allElementsBoundByIndex.last ?? app
        let entry = app.buttons["record.yandex"]
        for _ in 0..<12 {
            let top = app.navigationBars["Record"].frame.maxY + 12
            let bottom = list.frame.maxY - 34
            if entry.exists, entry.isHittable, entry.frame.minY >= top, entry.frame.maxY <= bottom { break }
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -100)))
        }
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        XCTAssertEqual(entry.label, "Yandex Disk")
        let sources = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        sources.name = "Yandex Disk alongside travel import apps"; sources.lifetime = .keepAlways; add(sources)
        entry.tap()
        XCTAssertTrue(app.navigationBars["Yandex Disk"].waitForExistence(timeout: 10))
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = "Yandex read-only locations import"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Record"].waitForExistence(timeout: 10))
    }

    func testYandexDeniedDiskAccessShowsRecoveryGuidanceInBothThemes() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        for theme in ["light", "dark"] {
            XCUIDevice.shared.orientation = .portrait
            let app = XCUIApplication()
            BenchUI.launch(app, scenario: "record.yandex.denied@small", additionalArguments: [
                "-benchYandexAccessDenied", "1", "-theme.mode", theme
            ], fixtureTierOverride: "small")
            if UIDevice.current.userInterfaceIdiom == .pad && theme == "dark" {
                XCUIDevice.shared.orientation = .landscapeLeft
                let rotated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height
                }, object: app)
                XCTAssertEqual(XCTWaiter.wait(for: [rotated], timeout: 10), .completed)
            }
            app.buttons["atlas.recordButton"].tap()
            XCTAssertTrue(app.navigationBars["Record"].waitForExistence(timeout: 10))
            let list = app.collectionViews.allElementsBoundByIndex.last ?? app
            let entry = app.buttons["record.yandex"]
            for _ in 0..<12 {
                let top = app.navigationBars["Record"].frame.maxY + 12
                if entry.exists, entry.isHittable, entry.frame.minY >= top, entry.frame.maxY < list.frame.maxY - 34 { break }
                let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -100)))
            }
            XCTAssertTrue(entry.waitForExistence(timeout: 10)); entry.tap()
            XCTAssertTrue(app.navigationBars["Yandex Disk"].waitForExistence(timeout: 10))
            app.buttons["record.yandex.connect"].tap()
            let alert = app.alerts["Yandex Disk"]
            XCTAssertTrue(alert.waitForExistence(timeout: 10))
            XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Disk access was denied (HTTP 403)' ")).firstMatch.exists)
            XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS 'An empty Disk does not require any photos' ")).firstMatch.exists)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Yandex denied Disk access \(theme)"; shot.lifetime = .keepAlways; add(shot)
            alert.buttons["OK"].tap()
            XCTAssertTrue(app.buttons["record.yandex.connect"].isEnabled)
            app.buttons["Cancel"].tap()
            XCTAssertTrue(app.navigationBars["Record"].waitForExistence(timeout: 10))
            app.terminate()
        }
    }

    func testMovementGlobeLayerCanBeEnabledAndDisabled() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "atlas.movement.layer@small", additionalArguments: ["-labs.movement", "YES"] + appearanceArguments, fixtureTierOverride: "small")
        defer { app.terminate() }
        let menu = app.buttons["atlas.filters"]
        XCTAssertTrue(menu.waitForExistence(timeout: 15)); menu.tap()
        let toggle = NativeNavigation.atlasFilter("atlas.movement.toggle", in: app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 5)); NativeNavigation.setToggle(toggle, on: true)
        XCTAssertTrue(toggle.waitForExistence(timeout: 5)); NativeNavigation.setToggle(toggle, on: false)
        NativeNavigation.closeAtlasFilters(in: app)
        XCTAssertTrue(menu.exists)
    }

    private func scrollToReview(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["record.assistant.preview"].waitForExistence(timeout: 10))
        // SwiftUI can report lazy buttons as hittable before they enter the viewport.
        // Scroll the assistant itself to reveal its review controls above the composer.
        (app.scrollViews.allElementsBoundByIndex.last ?? app).swipeUp()
    }

    private func openAssistant(_ app: XCUIApplication) {
        let record = app.navigationBars["Record"]
        for _ in 0..<2 where !record.exists {
            let button = app.buttons["atlas.recordButton"]
            XCTAssertTrue(button.waitForExistence(timeout: 10))
            button.tap()
            if record.waitForExistence(timeout: 3) { break }
        }
        XCTAssertTrue(record.waitForExistence(timeout: 10))
        let entry = app.buttons["record.assistant"]
        // A full flick can skip this short row on small landscape screens. Scroll the
        // presented Record list in short steps, rather than Atlas's lens tray.
        let list = app.collectionViews.allElementsBoundByIndex.last ?? app
        for _ in 0..<8 where !entry.exists || !entry.isHittable {
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -100)))
        }
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
    }
}
