//
//  DrawPlacesUITests.swift
//  MapsakeUITests
//
//  Regression coverage for the Atlas long-press entry point and all three drawing inputs. It
//  never taps the final Add button, so the fixture's travel data remains untouched.
//

import XCTest

final class DrawPlacesUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testAtlasLongPressOpensLandscapeAreaAndRouteDrawing() throws {
        XCUIDevice.shared.orientation = .portrait
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "draw.regression@\(BenchUI.fixtureTier)")

        let recordButton = app.buttons["atlas.recordButton"]
        XCTAssertTrue(recordButton.waitForExistence(timeout: 15))
        recordButton.press(forDuration: 1)

        let drawMenuItem = app.buttons["Draw areas or routes"].firstMatch
        XCTAssertTrue(drawMenuItem.waitForExistence(timeout: 5))
        drawMenuItem.tap()

        XCTAssertTrue(app.navigationBars["Draw places"].waitForExistence(timeout: 10))
        let map = app.descendants(matching: .any)["add.draw.map"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        // UI automation owns the simulated device orientation and can override an app-requested
        // geometry update. Rotate explicitly so this regression still proves the Draw surface's
        // landscape layout and gestures work when the user turns a physical device.
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(waitForLandscape(app.windows.firstMatch))
        let landscape = XCTAttachment(screenshot: app.screenshot())
        landscape.name = "Drawing controls in landscape"
        landscape.lifetime = .keepAlways
        add(landscape)

        // Draw preferences intentionally persist between launches, so start explicitly instead
        // of depending on the mode a prior device or automation run left behind.
        app.buttons["Area"].tap()
        map.pinch(withScale: 2, velocity: 1)
        XCTAssertTrue(app.buttons["add.draw.resetView"].waitForExistence(timeout: 5))

        drawStroke(on: map, from: CGVector(dx: 0.20, dy: 0.25), to: CGVector(dx: 0.36, dy: 0.42))
        XCTAssertTrue(waitForGeometryCount("1", in: app))
        drawStroke(on: map, from: CGVector(dx: 0.60, dy: 0.30), to: CGVector(dx: 0.76, dy: 0.50))
        XCTAssertTrue(waitForGeometryCount("2", in: app))

        app.buttons["Route"].tap()
        app.buttons["Freehand"].tap()
        drawStroke(on: map, from: CGVector(dx: 0.25, dy: 0.45), to: CGVector(dx: 0.75, dy: 0.55))
        XCTAssertTrue(waitForGeometryCount("1", in: app))
        let distance = app.sliders["add.draw.routeDistance"].firstMatch
        XCTAssertTrue(distance.waitForExistence(timeout: 5))
        distance.adjust(toNormalizedSliderPosition: 0.35)

        app.buttons["Segments"].tap()
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: 0.38)).tap()
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.68, dy: 0.57)).tap()
        XCTAssertTrue(waitForGeometryCount("2", in: app))
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: 0.38))
            .press(
                forDuration: 0.2,
                thenDragTo: map.coordinate(withNormalizedOffset: CGVector(dx: 0.38, dy: 0.33)),
                withVelocity: .slow,
                thenHoldForDuration: 0.1)

        app.buttons["Close"].tap()
        XCTAssertTrue(app.navigationBars["Draw places"].waitForNonExistence(timeout: 10))
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
    }

    private func drawStroke(on map: XCUIElement, from: CGVector, to: CGVector) {
        map.coordinate(withNormalizedOffset: from)
            .press(
                forDuration: 0.1,
                thenDragTo: map.coordinate(withNormalizedOffset: to),
                withVelocity: .slow,
                thenHoldForDuration: 0.1)
    }

    private func waitForLandscape(_ window: XCUIElement) -> Bool {
        let deadline = Date().addingTimeInterval(15)
        repeat {
            let frame = window.frame
            if frame.width > frame.height { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return false
    }

    private func waitForGeometryCount(_ expected: String, in app: XCUIApplication) -> Bool {
        let count = app.descendants(matching: .any)["add.draw.geometryCount"].firstMatch
        let deadline = Date().addingTimeInterval(5)
        repeat {
            if count.exists, String(describing: count.value ?? "") == expected { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return false
    }
}
