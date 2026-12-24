import XCTest

final class Polish117StampUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        #if !targetEnvironment(simulator)
        throw XCTSkip("Stamp fixtures require a disposable simulator")
        #endif
    }
    private func capture(_ name: String, _ app: XCUIApplication) {
        let item = XCTAttachment(screenshot: app.screenshot())
        item.name = "1.17 " + name; item.lifetime = .keepAlways; add(item)
    }
    func testBulkStampReviewCancelsWithoutSavingThenCommitsAndUndoes() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "polish.stamps")
        defer { app.terminate() }
        NativeNavigation.tab("Passport", in: app).tap()
        let gallery = app.buttons["passport.stamps"]
        NativeNavigation.usable(gallery); gallery.tap()
        NativeNavigation.usable(app.buttons["stamps.bulk.edit"]); app.buttons["stamps.bulk.edit"].tap()
        let select = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "stamps.bulk.select.")).firstMatch
        NativeNavigation.usable(select)
        let selectedID = select.identifier, originalLabel = select.label
        select.tap()
        let dateMenu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Stamp date,")).firstMatch
        NativeNavigation.usable(dateMenu); dateMenu.tap()
        app.buttons["Clear date"].tap()
        app.buttons["stamps.bulk.review"].tap()
        XCTAssertTrue(app.staticTexts["Stamps that will change: 1"].waitForExistence(timeout: 10))
        capture("Bulk stamp metadata review", app)
        app.buttons["Back"].tap()
        app.buttons["stamps.bulk.review"].tap()
        app.buttons["stamps.bulk.save"].tap()
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "Bulk stamp saved hierarchy"; hierarchy.lifetime = .keepAlways; add(hierarchy)
        capture("Bulk stamp saved", app)
        // A sheet and its covered root both host Undo. Exercise the visible gallery
        // control rather than the matching button behind the presentation.
        let undoButtons = app.buttons.matching(identifier: "changes.undo")
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            undoButtons.allElementsBoundByIndex.contains { $0.isHittable }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        let undo = try XCTUnwrap(undoButtons.allElementsBoundByIndex.first { $0.isHittable })
        NativeNavigation.usable(undo)
        XCTAssertGreaterThanOrEqual(undo.frame.width, 44)
        XCTAssertGreaterThanOrEqual(undo.frame.height, 44)
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: 10))
        capture("Stamp metadata restored with Undo", app)
        app.buttons["stamps.bulk.edit"].tap()
        let restored = app.buttons[selectedID]
        NativeNavigation.usable(restored)
        XCTAssertEqual(restored.label, originalLabel, "Undo restores the selected stamp's visible metadata")
        app.buttons["Cancel"].tap()
    }
}
