//
//  PhotoExplorerUITests.swift
//  MapsakeUITests
//
//  Individually measured Photo Explorer surfaces. The deterministic fixture contains metadata
//  only, so these tests never modify a Photos library or rely on photo pixels.
//

import XCTest

final class PhotoExplorerUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func test_photoExplorer_open() {
        let app = openExplorer(scenario: "photoExplorer.open@\(BenchUI.fixtureTier)")
        keepScreenshot("Photo Explorer")
        finish(app)
    }

    func test_photoExplorer_naturalLanguageSearch() {
        let app = openExplorer(scenario: "photoExplorer.search@\(BenchUI.fixtureTier)")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("photos abve 3000 meters")
        XCTAssertTrue(app.staticTexts["photos above 3000 meters"].waitForExistence(timeout: 10))
        let expectedMatches = switch BenchUI.fixtureTier {
        case "small": "20"
        case "stress": "1,640"
        default: "200"
        }
        let count = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "\(expectedMatches) of")).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 15))
        keepScreenshot("Photo Explorer Natural Language Search")
        finish(app)
    }

    func test_photoExplorer_collections() {
        let app = openExplorer(scenario: "photoExplorer.collections@\(BenchUI.fixtureTier)")
        app.buttons["Collections"].tap()
        XCTAssertTrue(app.navigationBars["Smart Collections"].waitForExistence(timeout: 15))
        keepScreenshot("Photo Explorer Smart Collections")
        finish(app)
    }

    func test_photoExplorer_map() {
        let app = openExplorer(scenario: "photoExplorer.map@\(BenchUI.fixtureTier)")
        app.buttons["Map Area"].tap()
        XCTAssertTrue(app.navigationBars["Search the Map"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Show ")).firstMatch.exists)
        keepScreenshot("Photo Explorer Map Search")
        finish(app)
    }

    func test_photoExplorer_timeline() {
        let app = openExplorer(scenario: "photoExplorer.timeline@\(BenchUI.fixtureTier)")
        app.buttons["Timeline"].tap()
        XCTAssertTrue(app.navigationBars["Travel Timeline"].waitForExistence(timeout: 15))
        keepScreenshot("Photo Explorer Travel Timeline")
        finish(app)
    }

    func test_photoExplorer_searches() {
        let app = openExplorer(scenario: "photoExplorer.searches@\(BenchUI.fixtureTier)")
        app.buttons["Searches"].tap()
        XCTAssertTrue(app.navigationBars["Your Searches"].waitForExistence(timeout: 15))
        keepScreenshot("Photo Explorer Saved Searches and History")
        finish(app)
    }

    func test_photoExplorer_compare() {
        let app = openExplorer(scenario: "photoExplorer.compare@\(BenchUI.fixtureTier)")
        app.buttons["Photo Explorer tools"].tap()
        XCTAssertTrue(app.buttons["Find Missing Locations"].waitForExistence(timeout: 5))
        app.buttons["Compare Photos"].tap()

        let photos = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "photoExplorer.photo."))
        XCTAssertGreaterThanOrEqual(photos.count, 2)
        photos.element(boundBy: 0).tap()
        photos.element(boundBy: 1).tap()
        let compare = app.buttons["Compare (2)"]
        XCTAssertTrue(compare.waitForExistence(timeout: 5))
        compare.tap()
        XCTAssertTrue(app.navigationBars["Compare Photos"].waitForExistence(timeout: 15))
        keepScreenshot("Photo Explorer Comparison")
        finish(app)
    }

    func test_photoExplorer_swipePhoto() {
        let app = openExplorer(scenario: "photoExplorer.swipe@\(BenchUI.fixtureTier)")
        let photos = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "photoExplorer.photo."))
        XCTAssertTrue(photos.element(boundBy: 1).waitForExistence(timeout: 10))
        photos.element(boundBy: 1).tap()

        func expectPage(_ number: Int) {
            let position = app.staticTexts.matching(NSPredicate(
                format: "identifier == %@ AND label BEGINSWITH %@", "photoViewer.position", "\(number) of ")).firstMatch
            XCTAssertTrue(position.waitForExistence(timeout: 5))
        }
        expectPage(2)
        XCTAssertTrue(app.images["photoViewer.image"].firstMatch.waitForExistence(timeout: 5))
        // Drag through the middle of the photo, well above the metadata panel.
        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.32))
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.32))
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32))
        right.press(forDuration: 0.05, thenDragTo: left, withVelocity: .fast, thenHoldForDuration: 0)
        expectPage(3)
        keepScreenshot("Photo after swipe")
        center.doubleTap()
        right.press(forDuration: 0.05, thenDragTo: left, withVelocity: .fast, thenHoldForDuration: 0)
        expectPage(3)
        center.doubleTap()
        left.press(forDuration: 0.05, thenDragTo: right, withVelocity: .fast, thenHoldForDuration: 0)
        expectPage(2)
        finish(app)
    }

    func test_photoExplorer_organize() {
        let app = openExplorer(scenario: "photoExplorer.organize@\(BenchUI.fixtureTier)")
        let firstPhoto = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "photoExplorer.photo.")).firstMatch
        XCTAssertTrue(firstPhoto.waitForExistence(timeout: 10))
        firstPhoto.tap()
        let actions = app.buttons["photoViewer.actions"]
        XCTAssertTrue(actions.waitForExistence(timeout: 15))
        actions.tap()
        app.buttons["Tags, Rating, and Label"].tap()
        XCTAssertTrue(app.navigationBars["Organize Photo"].waitForExistence(timeout: 15))
        keepScreenshot("Photo Explorer Private Organization")
        finish(app)
    }

    private func openExplorer(scenario: String) -> XCUIApplication {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: scenario)
        let whatsNewContinue = app.buttons["Continue"]
        if whatsNewContinue.waitForExistence(timeout: 2) {
            whatsNewContinue.tap()
            XCTAssertTrue(whatsNewContinue.waitForNonExistence(timeout: 5))
        }
        BenchUI.flushAndResume(app)

        NativeNavigation.tab("Profile", in: app).tap()
        NativeNavigation.usable(app.buttons["profile.tools"])
        app.buttons["profile.tools"].tap()
        let explorerButton = app.buttons["tools.photo-explorer"]
        XCTAssertTrue(explorerButton.waitForExistence(timeout: 20))
        explorerButton.tap()
        XCTAssertTrue(app.navigationBars["Photo Explorer"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["Collections"].waitForExistence(timeout: 30))
        return app
    }

    private func finish(_ app: XCUIApplication) {
        BenchUI.flush(app)
        app.terminate()
    }

    private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
