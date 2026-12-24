//
//  WebsiteScreenshotUITest.swift
//  MapsakeUITests
//
//  Drives current production UI while capture-website-screenshots.sh saves reusable marketing
//  stills. Markers keep build/setup time and transitions out of the images.
//

import Foundation
import XCTest

final class WebsiteScreenshotUITest: XCTestCase {
    private func marker(_ value: String) {
        FileHandle.standardOutput.write(Data((value + "\n").utf8))
        Thread.sleep(forTimeInterval: 1.2)
    }

    func testWebsiteScreenshots() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "app-preview", timeout: 240)

        marker("MAPSAKE_SITE_ATLAS")

        NativeNavigation.atlasFilter("atlas.baseMap", in: app).tap()
        app.buttons["2D Map"].tap()
        NativeNavigation.closeAtlasFilters(in: app)
        marker("MAPSAKE_SITE_MAP")
        NativeNavigation.atlasFilter("atlas.baseMap", in: app).tap()
        app.buttons["Globe"].tap()
        NativeNavigation.closeAtlasFilters(in: app)

        // Swipe the Atlas control from travel lenses to its data modes.
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.73))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.73))
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(app.buttons["photos"].waitForExistence(timeout: 10))
        marker("MAPSAKE_SITE_PHOTOS")

        app.buttons["time spent"].tap()
        marker("MAPSAKE_SITE_HEATMAP")

        app.buttons["Record places"].tap()
        XCTAssertTrue(app.navigationBars["Record"].waitForExistence(timeout: 15))
        marker("MAPSAKE_SITE_RECORD")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Record"].waitForNonExistence(timeout: 10))

        NativeNavigation.tab("Profile", in: app).tap()
        NativeNavigation.usable(app.buttons["profile.tools"])
        app.buttons["profile.tools"].tap()
        NativeNavigation.usable(app.buttons["tools.photo-explorer"])
        app.buttons["tools.photo-explorer"].tap()
        XCTAssertTrue(app.navigationBars["Photo Explorer"].waitForExistence(timeout: 30))
        let allowPhotos = app.buttons["Allow Full Access"]
        if allowPhotos.waitForExistence(timeout: 3) {
            allowPhotos.tap()
            XCTAssertTrue(allowPhotos.waitForNonExistence(timeout: 10))
        }
        marker("MAPSAKE_SITE_EXPLORER")

        app.buttons["Done"].tap()
        marker("MAPSAKE_SITE_DONE")
    }
}
