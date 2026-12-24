//
//  PhotoRoutesUITests.swift
//  MapsakeUITests
//
//  Drives the real MapKit surface far enough to instantiate renderers on the globe and 2D map.
//

import XCTest

final class PhotoRoutesUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func test_photoRoutesRenderOnGlobeAnd2DWithoutCrashing() throws {
        let app = XCUIApplication()
        BenchUI.launch(
            app, scenario: "atlas.photoRoutes@\(BenchUI.fixtureTier)",
            additionalArguments: [
                "-map.photoRoutes", "0",
                "-map.photoRoutes.grouping", "timeGaps",
                "-map.photoPinZoom", "3500000",
                // This renderer journey needs worldwide lines in its initial camera. Viewport
                // work remains capped; stress cutoff coverage stays in logic tests.
                "-map.photoRoutes.maxDistanceMeters", "20000000",
            ])
        BenchUI.flushAndResume(app)
        XCTAssertEqual(app.staticTexts["bench.atlasPhotoRouteSourceLegs"].label, "0",
            "Photo Routes must start disabled in this fixture")

        let mapMode = app.buttons["atlas.filters"]
        XCTAssertTrue(mapMode.waitForExistence(timeout: 10))
        mapMode.tap()
        let routes = NativeNavigation.atlasFilter("atlas.photoRoutes.toggle", in: app)
        XCTAssertTrue(routes.waitForExistence(timeout: 5))
        NativeNavigation.setToggle(routes, on: true)
        NativeNavigation.closeAtlasFilters(in: app)

        XCTAssertTrue(waitForPositiveValue(
            app.staticTexts["bench.atlasPhotoRouteSourceLegs"], timeout: 20),
            "The fixture did not produce chronological photo-route legs")
        // A memory-pressure surface replacement can interrupt an in-flight pinch. Verify the
        // actual camera instead of assuming four window-wide gestures reached the route threshold.
        // Keep using native pinches: double taps can also select a country via the map's tap handler.
        let camera = app.staticTexts["bench.atlasPhotoRouteCameraMeters"]
        func isCloseEnough() -> Bool {
            let distance = Int(camera.label) ?? 0
            return distance > 0 && distance < 3_500_000
        }
        for _ in 0..<12 {
            if isCloseEnough() { break }
            app.maps.firstMatch.pinch(withScale: 2.5, velocity: 5)
        }
        XCTAssertTrue(isCloseEnough(), "Native gestures did not reach Photo Routes zoom: \(camera.label)m")
        XCTAssertTrue(waitForPositiveValue(
            app.staticTexts["bench.atlasPhotoRouteVisibleLegs"], timeout: 20),
            "The 3D Atlas did not instantiate visible Photo Route renderers")
        XCTAssertEqual(app.state, .runningForeground)
        capture(app, "Photo Routes rendered on Globe")

        mapMode.tap()
        let mapPicker = NativeNavigation.atlasFilter("atlas.baseMap", in: app)
        mapPicker.tap()
        let flatMap = app.buttons["2D Map"]
        XCTAssertTrue(flatMap.waitForExistence(timeout: 5))
        BenchUI.tapAndWaitForAtlasRender(flatMap, in: app)
        NativeNavigation.closeAtlasFilters(in: app)
        XCTAssertTrue(waitForPositiveValue(
            app.staticTexts["bench.atlasPhotoRouteVisibleLegs"], timeout: 10),
            "The 2D Atlas did not retain visible Photo Route renderers")
        capture(app, "Photo Routes rendered on 2D Map")

        BenchUI.flush(app)
        app.terminate()
    }

    func test_photoRouteCustomizationIsDirectlyInSettingsAndOffersTrips() {
        let app = XCUIApplication()
        BenchUI.launch(
            app, scenario: "settings.photoRoutes@\(BenchUI.fixtureTier)",
            additionalArguments: ["-map.photoRoutes", "0", "-map.photoRoutes.grouping", "timeGaps"])
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        let settings = NativeNavigation.profileSettings(in: app)
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        let customize = app.buttons["settings.category.customize"]
        XCTAssertTrue(customize.waitForExistence(timeout: 10))
        customize.tap()
        XCTAssertTrue(app.navigationBars["Customize"].waitForExistence(timeout: 10))

        let routes = app.buttons["settings.photoRoutes.open"]
        XCTAssertTrue(routes.waitForExistence(timeout: 10))
        routes.tap()
        NativeNavigation.closeAtlasFilters(in: app)
        XCTAssertTrue(app.navigationBars["Photo Routes"].waitForExistence(timeout: 10))
        let enabled = app.switches["settings.photoRoutes.enabled"]
        XCTAssertTrue(enabled.waitForExistence(timeout: 5))
        if (enabled.value as? String) == "0" || (enabled.value as? String) == "Off" {
            enabled.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        let grouping = app.buttons["settings.photoRoutes.grouping"]
        XCTAssertTrue(grouping.waitForExistence(timeout: 5))
        let maximumDistance = app.steppers["settings.photoRoutes.maximumDistance"]
        XCTAssertTrue(maximumDistance.waitForExistence(timeout: 5))
        XCTAssertTrue(maximumDistance.isHittable)
        grouping.tap()
        XCTAssertTrue(app.buttons["Trips"].waitForExistence(timeout: 5))
        app.buttons["Trips"].tap()

        BenchUI.flush(app)
        app.terminate()
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func waitForPositiveValue(
        _ element: XCUIElement, timeout: TimeInterval
    ) -> Bool {
        guard element.waitForExistence(timeout: 5) else { return false }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if (Int(element.label) ?? 0) > 0 { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return false
    }
}
