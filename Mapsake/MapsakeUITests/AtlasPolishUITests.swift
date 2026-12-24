import XCTest
import UIKit

final class AtlasPolishUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        #if !targetEnvironment(simulator)
        throw XCTSkip("Synthetic fixture checks require a dedicated QA simulator")
        #endif
        addUIInterruptionMonitor(withDescription: "Photos authorization on the dedicated synthetic QA simulator") { alert in
            for title in ["Allow Full Access", "Allow Access to All Photos"] {
                let allow = alert.buttons[title]
                if allow.exists { allow.tap(); return true }
            }
            return false
        }
    }

    private func launch(_ scenario: String, tab: String = "atlas") -> XCUIApplication {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "atlasPolish.\(scenario)@small", additionalArguments: [
            "-atlas.showLensSelector", "NO", "-globe.autoRotate", "NO", "-labs.movement", "YES",
            "-theme.mode", ProcessInfo.processInfo.environment["MAPSAKE_TEST_APPEARANCE"] ?? "light"
        ], fixtureTierOverride: "small", initialTab: tab, waitForAtlas: tab == "atlas")
        return app
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        if !element.exists { _ = element.waitForExistence(timeout: 2) }
        // Place stories contain nested photo scroll views. Drive their outer story, while
        // trip editing uses its identified form above the underlying history collection.
        let tripForm = app.collectionViews["travelHistory.add.form"]
        if !tripForm.exists {
            let collection = app.collectionViews.firstMatch
            let scroll = app.scrollViews.firstMatch
            let content = collection.exists ? collection : (scroll.exists ? scroll : app)
            for attempt in 0..<20 {
                if element.exists, element.isHittable { return }
                if element.exists, element.frame.maxY < content.frame.midY {
                    content.swipeDown()
                } else if attempt < 12 {
                    content.swipeUp()
                } else {
                    content.swipeDown()
                }
            }
            NativeNavigation.usable(element)
            return
        }
        for attempt in 0..<24 {
            if element.exists, element.isHittable { return }
            let content = tripForm
            let above = element.exists && element.frame.maxY < content.frame.midY
            let downward = above || attempt >= 16
            let start = content.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            let end = content.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: downward ? 0.55 : 0.15))
            start.press(forDuration: 0.1, thenDragTo: end)
        }
        NativeNavigation.usable(element)
    }

    func testAtlasControlRowFitsTheCurrentDisplay() {
        let app = launch("controlRow")
        defer { app.terminate() }
        let map = app.maps.firstMatch
        NativeNavigation.usable(map)
        let start = map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 70, dy: 15)))
        let reset = app.buttons["atlas.reset"]
        NativeNavigation.usable(reset)
        let countries = app.buttons["atlas.granularity.countries"]
        if ProcessInfo.processInfo.environment["MAPSAKE_EXPECT_ATLAS_SINGLE_ROW"] == "1" {
            for id in ["atlas.granularity.countries", "atlas.granularity.regions", "atlas.granularity.cities",
                       "atlas.pickPlace", "atlas.savedViews", "atlas.filters"] {
                let control = app.buttons[id]
                NativeNavigation.usable(control)
                XCTAssertLessThan(abs(control.frame.midY - reset.frame.midY), 3, id)
            }
        } else if app.windows.firstMatch.frame.width < 500 {
            XCTAssertLessThan(countries.frame.maxY, reset.frame.minY)
        }
        XCTAssertFalse(app.buttons["atlas.mapMode"].exists)
        capture("Atlas controls on the current display", app)
        if UIDevice.current.userInterfaceIdiom == .pad,
           ProcessInfo.processInfo.environment["MAPSAKE_EXPECT_ATLAS_SINGLE_ROW"] != "1" {
            addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
            for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
                XCUIDevice.shared.orientation = orientation
                let wide = orientation == .landscapeLeft
                let resized = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    let frame = app.windows.firstMatch.frame
                    return !frame.isEmpty && (wide ? frame.width > frame.height : frame.height > frame.width)
                }, object: nil)
                XCTAssertEqual(XCTWaiter.wait(for: [resized], timeout: 15), .completed)
                for id in ["atlas.reset", "atlas.granularity.countries", "atlas.pickPlace", "atlas.filters"] {
                    NativeNavigation.usable(app.buttons[id])
                }
                capture("iPad Atlas controls, wide=\(wide)", app)
            }
        }
    }

    func testTravelLensesAndEveryMapModeAreReachableFromOneFiltersSheet() {
        let app = launch("filters")
        defer { app.terminate() }
        XCTAssertFalse(app.buttons["atlas.mapMode"].exists)
        XCTAssertTrue(app.staticTexts["atlas.summary.total"].exists)
        for lens in ["visited", "lived", "next", "combined"] {
            let choice = NativeNavigation.atlasFilter("atlas.filter.lens.\(lens)", in: app)
            choice.tap(); XCTAssertTrue(choice.isSelected)
            capture("Travel lens \(lens)", app)
            NativeNavigation.closeAtlasFilters(in: app)
            XCTAssertTrue(app.buttons["atlas.granularity.countries"].exists)
        }
        for id in ["atlas.filter.0", "atlas.filter.photos", "atlas.filter.recency", "atlas.filter.time",
                   "atlas.timeZone.toggle", "atlas.parks.toggle", "atlas.filter.1"] {
            NativeNavigation.atlasFilter(id, in: app).tap()
            XCTAssertTrue(app.navigationBars["Map filters"].waitForNonExistence(timeout: 10))
            NativeNavigation.usable(app.buttons["atlas.filters"])
            capture("Atlas view \(id)", app)
        }
        for id in ["atlas.movement.toggle", "atlas.photoRoutes.toggle", "atlas.photoMemories.toggle"] {
            let toggle = NativeNavigation.atlasFilter(id, in: app)
            NativeNavigation.setToggle(toggle, on: true)
            NativeNavigation.setToggle(toggle, on: false)
        }
        NativeNavigation.atlasFilter("atlas.filters.clear", in: app).tap()
        NativeNavigation.closeAtlasFilters(in: app)
        XCTAssertTrue(app.staticTexts["atlas.summary.total"].exists)
    }

    func testSavedViewRestoresLensGranularityLayersAndCameraAfterRelaunch() throws {
        let app = launch("savedView")
        defer { app.terminate() }
        NativeNavigation.atlasFilter("atlas.filter.lens.lived", in: app).tap()
        let layer = NativeNavigation.atlasFilter("atlas.photoRoutes.toggle", in: app)
        NativeNavigation.setToggle(layer, on: true)
        NativeNavigation.closeAtlasFilters(in: app)
        app.buttons["atlas.granularity.countries"].tap()
        let camera = app.staticTexts["bench.atlasPhotoRouteCameraMeters"]
        XCTAssertTrue(camera.waitForExistence(timeout: 10))
        let beforePinch = Double(camera.label) ?? 0
        XCTAssertGreaterThan(beforePinch, 0)
        app.maps.firstMatch.pinch(withScale: 2, velocity: 3)
        // The route camera readout updates after the viewport debounce. Wait for the actual
        // gesture outcome before using that readout as the expected saved-camera distance.
        let zoomed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let value = Double(camera.label) else { return false }
            return value > 0 && value < beforePinch * 0.95
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [zoomed], timeout: 15), .completed)
        let distance = Double(camera.label) ?? 0
        capture("Camera before saving the view", app)
        let cameraState = app.staticTexts["bench.atlasCameraState"]
        XCTAssertTrue(cameraState.waitForExistence(timeout: 5))
        let expectedCamera = try JSONDecoder().decode([String: Double].self, from: Data(cameraState.label.utf8))
        XCTAssertGreaterThan(distance, 0)
        app.buttons["atlas.savedViews"].tap()
        app.buttons["atlas.savedViews.save"].tap()
        let name = "Restore " + UUID().uuidString.prefix(6)
        app.alerts.textFields.firstMatch.typeText(String(name)); app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.buttons[String(name)].waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()
        app.buttons["atlas.granularity.cities"].tap()
        NativeNavigation.atlasFilter("atlas.filters.clear", in: app).tap()
        NativeNavigation.closeAtlasFilters(in: app)
        NativeNavigation.atlasFilter("atlas.filter.photos", in: app).tap()
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["atlas.savedViews"].waitForExistence(timeout: 45))
        app.buttons["atlas.savedViews"].tap(); app.buttons[String(name)].tap()
        XCTAssertTrue(app.buttons["atlas.granularity.countries"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["atlas.granularity.countries"].isSelected)
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let value = Double(camera.label),
                  let actual = try? JSONDecoder().decode([String: Double].self, from: Data(cameraState.label.utf8)),
                  let lat = actual["latitude"], let lon = actual["longitude"],
                  let pitch = actual["pitch"], let heading = actual["heading"],
                  let savedLat = expectedCamera["latitude"], let savedLon = expectedCamera["longitude"],
                  let savedPitch = expectedCamera["pitch"], let savedHeading = expectedCamera["heading"] else { return false }
            let longitudeDelta = abs(lon - savedLon).truncatingRemainder(dividingBy: 360)
            let headingDelta = abs(heading - savedHeading).truncatingRemainder(dividingBy: 360)
            return abs(value - distance) < distance * 0.08 && abs(lat - savedLat) < 0.05
                && min(longitudeDelta, 360 - longitudeDelta) < 0.05
                && abs(pitch - savedPitch) < 0.1 && min(headingDelta, 360 - headingDelta) < 0.1
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 20), .completed,
                       "Expected saved camera \(expectedCamera), observed \(cameraState.label)")
        capture("Saved view restores the actual camera and Countries", app)
        let lived = NativeNavigation.atlasFilter("atlas.filter.lens.lived", in: app)
        XCTAssertTrue(lived.isSelected)
        let restoredLayer = NativeNavigation.atlasFilter("atlas.photoRoutes.toggle", in: app)
        XCTAssertEqual(restoredLayer.value as? String, "1")
        NativeNavigation.closeAtlasFilters(in: app)
    }

    func testPhotoFilterCancelAndApplyPersistOnlyTheConfirmedSettings() {
        let app = launch("photoFilters")
        defer { app.terminate() }
        app.buttons["atlas.recordButton"].tap(); app.buttons["record.photoFilters"].tap()
        let altitude = app.switches["photoFilters.altitude"]
        NativeNavigation.usable(altitude)
        let initial = altitude.value as? String == "1"
        NativeNavigation.setToggle(altitude, on: !initial)
        app.buttons["photoFilters.preview"].tap()
        XCTAssertTrue(app.buttons["photoFilters.apply"].waitForExistence(timeout: 60))
        capture("Photo filter preview before any changes are applied", app)
        app.buttons["Cancel"].firstMatch.tap(); app.buttons["Cancel"].firstMatch.tap()
        app.buttons["record.photoFilters"].tap()
        XCTAssertEqual(altitude.value as? String, initial ? "1" : "0")
        NativeNavigation.setToggle(altitude, on: !initial)
        app.buttons["photoFilters.preview"].tap()
        XCTAssertTrue(app.buttons["photoFilters.apply"].waitForExistence(timeout: 60))
        app.buttons["photoFilters.apply"].tap()
        XCTAssertTrue(app.buttons["photoFilters.apply"].waitForNonExistence(timeout: 60))
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["atlas.recordButton"].waitForExistence(timeout: 45))
        app.buttons["atlas.recordButton"].tap(); app.buttons["record.photoFilters"].tap()
        NativeNavigation.usable(altitude)
        XCTAssertEqual(altitude.value as? String, initial ? "0" : "1")
        NativeNavigation.setToggle(altitude, on: initial)
        app.buttons["photoFilters.preview"].tap()
        XCTAssertTrue(app.buttons["photoFilters.apply"].waitForExistence(timeout: 60))
        app.buttons["photoFilters.apply"].tap()
        XCTAssertTrue(app.buttons["photoFilters.apply"].waitForNonExistence(timeout: 60))
    }

    func testTripDraftRelaunchInlineAdditionAndSaving() {
        let app = launch("trip", tab: "profile")
        defer { app.terminate() }
        let history = app.buttons["profile.quickAccess.history"]
        reveal(history, in: app); history.tap()
        let add = app.buttons["travelHistory.add"]
        NativeNavigation.usable(add); add.tap()
        let title = app.textFields["Trip name"]
        NativeNavigation.usable(title)
        let tripName = "Trip " + UUID().uuidString.prefix(6)
        title.tap(); title.typeText(String(tripName))
        app.buttons["Cancel"].firstMatch.tap(); app.buttons["Keep Draft"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 10))
        app.terminate(); app.launch()
        reveal(history, in: app); history.tap(); NativeNavigation.usable(add); add.tap()
        NativeNavigation.usable(app.buttons["draft.resume"])
        capture("Trip draft survives a cold relaunch", app)
        app.buttons["draft.resume"].tap(); XCTAssertEqual(title.value as? String, String(tripName))
        let search = app.textFields["Search your places"]
        reveal(search, in: app); search.tap(); search.typeText("Paris")
        let existing = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'travelHistory.add.place.'")).firstMatch
        reveal(existing, in: app); existing.tap(); XCTAssertTrue(existing.isSelected)
        let catalog = app.textFields["Find a missing place"]
        reveal(catalog, in: app); catalog.tap(); catalog.typeText("NRT")
        XCTAssertEqual(catalog.value as? String, "NRT")
        let airport = app.buttons["travelHistory.add.catalog.airport:NRT"]
        reveal(airport, in: app); airport.tap()
        capture("Trip includes a saved visit and an inline airport", app)
        app.buttons["travelHistory.add.save"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts[String(tripName)].firstMatch.waitForExistence(timeout: 15))
        // Explicitly adding a place is immediate; discarding a later trip must retain it.
        add.tap()
        let missing = app.textFields["Find a missing place"]
        reveal(missing, in: app); missing.tap(); missing.typeText("HND")
        XCTAssertEqual(missing.value as? String, "HND")
        let haneda = app.buttons["travelHistory.add.catalog.airport:HND"]
        reveal(haneda, in: app); haneda.tap()
        app.buttons["Cancel"].firstMatch.tap(); app.buttons["Discard"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 10))
        app.terminate(); app.launch()
        reveal(history, in: app); history.tap()
        XCTAssertTrue(app.staticTexts[String(tripName)].firstMatch.waitForExistence(timeout: 15))
        app.navigationBars.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(add.waitForNonExistence(timeout: 10))
        NativeNavigation.tab("Atlas", in: app).tap()
        app.buttons["atlas.search"].tap()
        let field = app.searchFields["Search the Atlas"]
        NativeNavigation.usable(field); field.tap(); field.typeText("HND")
        let retained = app.buttons["atlas.search.result.place:airport:HND"]
        NativeNavigation.usable(retained); retained.tap()
        NativeNavigation.usable(app.buttons["place.mark.visited"])
        XCTAssertTrue(app.buttons["place.mark.visited"].isSelected)
    }

    func testProfileAndPlaceDraftsPreserveTheSavedVersionAcrossRelaunch() {
        let app = launch("drafts", tab: "profile")
        defer { app.terminate() }
        let edit = app.buttons["profile.edit"]
        reveal(edit, in: app); edit.tap()
        // Normalize only this synthetic fixture's interrupted prior attempt before recording
        // the baseline. The recovery assertions below create and verify a new draft.
        if app.buttons["draft.discard"].waitForExistence(timeout: 2) { app.buttons["draft.discard"].tap() }
        let name = app.textFields["Your name"]
        NativeNavigation.usable(name)
        let original = name.value as? String ?? ""
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: original.count))
        name.typeText("Recoverable profile")
        app.buttons["Cancel"].firstMatch.tap(); app.buttons["Keep Draft"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 10))
        app.terminate(); app.launch()
        reveal(edit, in: app); edit.tap()
        NativeNavigation.usable(app.buttons["draft.resume"])
        app.buttons["draft.resume"].tap()
        XCTAssertEqual(name.value as? String, "Recoverable profile")
        app.buttons["Cancel"].firstMatch.tap(); app.buttons["Discard"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 10))
        edit.tap(); XCTAssertEqual(name.value as? String, original)
        app.buttons["Cancel"].firstMatch.tap()
        NativeNavigation.tab("Atlas", in: app).tap()
        func openPlace() {
            app.buttons["atlas.search"].tap()
            let field = app.searchFields["Search the Atlas"]
            NativeNavigation.usable(field); field.tap(); field.typeText("KIX")
            let result = app.buttons["atlas.search.result.place:airport:KIX"]
            NativeNavigation.usable(result); result.tap()
            let mark = app.buttons["place.mark.visited"]
            NativeNavigation.usable(mark)
            mark.tap()
            XCTAssertTrue(mark.isSelected)
            let history = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'place.history.'")).firstMatch
            XCTAssertTrue(history.waitForExistence(timeout: 10), "Selecting Visited must expose its saved history")
            reveal(history, in: app); history.tap()
        }
        openPlace()
        if app.buttons["draft.discard"].waitForExistence(timeout: 2) { app.buttons["draft.discard"].tap() }
        let displayName = app.textFields.matching(identifier: "placeDetails.displayName").firstMatch
        reveal(displayName, in: app)
        let savedName = displayName.value as? String ?? ""
        displayName.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        displayName.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: savedName.count))
        displayName.typeText("Recoverable airport")
        app.navigationBars.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(displayName.waitForNonExistence(timeout: 10))
        app.navigationBars.buttons["Close"].tap()
        app.terminate(); app.launch()
        NativeNavigation.tab("Atlas", in: app).tap(); openPlace()
        NativeNavigation.usable(app.buttons["draft.discard"])
        capture("Place edit is recoverable without changing the saved place", app)
        app.buttons["draft.discard"].tap()
        reveal(displayName, in: app)
        XCTAssertEqual(displayName.value as? String, savedName)
    }

    func testDaysWithoutPhotosCanBeEditedAndResetToVisitDates() {
        let app = launch("stayDuration")
        defer { app.terminate() }
        if app.buttons["View my Passport"].exists || app.buttons["See your travel memories"].exists {
            app.buttons["Close"].firstMatch.tap()
        }
        NativeNavigation.usable(app.buttons["atlas.search"])
        app.buttons["atlas.search"].tap()
        let search = app.searchFields["Search the Atlas"]
        NativeNavigation.usable(search)
        search.tap()
        search.typeText("KIX")
        let result = app.buttons["atlas.search.result.place:airport:KIX"]
        NativeNavigation.usable(result)
        result.tap()
        let visited = app.buttons["place.mark.visited"]
        NativeNavigation.usable(visited)
        visited.tap()
        XCTAssertTrue(visited.isSelected)
        let tile = app.buttons["place.days"]
        XCTAssertTrue(tile.waitForExistence(timeout: 8))
        // The initial medium sheet clips most of the Days button at the home indicator.
        if tile.frame.maxY > app.frame.maxY - 44 {
            app.navigationBars["Kansai International Airport"].swipeUp()
        }
        NativeNavigation.usable(tile)
        XCTAssertTrue(tile.isEnabled)
        let count = tile.label == "304 days" ? "305" : "304"
        tile.tap()
        // A previous interrupted synthetic run can leave a draft for this fixture.
        let discard = app.buttons["draft.discard"]
        if discard.waitForExistence(timeout: 3) {
            discard.tap()
            XCTAssertTrue(discard.waitForNonExistence(timeout: 5))
        }
        let dates = app.switches["placeDetails.hasDates"].firstMatch
        XCTAssertTrue(dates.waitForExistence(timeout: 8))
        if dates.value as? String != "1" {
            dates.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        }
        let reset = app.buttons["placeDetails.useDates"].firstMatch
        if reset.exists { reset.tap() }
        let preview = app.staticTexts["placeDetails.duration"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertEqual(preview.label, "1 day")
        let field = app.textFields["placeDetails.days"].firstMatch
        reveal(field, in: app)
        field.tap()
        field.typeText(count)
        XCTAssertEqual(field.value as? String, count)
        let save = app.buttons["placeDetails.save"].firstMatch
        reveal(save, in: app)
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        NativeNavigation.usable(tile)
        XCTAssertEqual(tile.label, "\(count) days")
        tile.tap()
        XCTAssertTrue(reset.waitForExistence(timeout: 8))
        reset.tap()
        reveal(save, in: app)
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        NativeNavigation.usable(tile)
        XCTAssertEqual(tile.label, "1 day")
    }

    func testCountryContextMapsForAirportCityAndRegion() {
        let app = launch("contextMaps")
        defer { app.terminate() }
        for (query, kind, id) in [("ANC", "airport", "ANC"), ("Anchorage", "city", "5879400"),
                                  ("Alaska", "region", "US.AK"), ("Paris", "city", "2988507"),
                                  ("California", "region", "US.CA")] {
            app.buttons["atlas.search"].tap()
            let field = app.searchFields["Search the Atlas"]
            NativeNavigation.usable(field); field.tap(); field.typeText(query)
            let result = app.buttons["atlas.search.result.place:\(kind):\(id)"]
            NativeNavigation.usable(result); result.tap()
            XCTAssertTrue(app.buttons["place.mark.visited"].waitForExistence(timeout: 15))
            let map = app.descendants(matching: .any)["place.contextMap"].firstMatch
            XCTAssertTrue(map.waitForExistence(timeout: 5))
            capture("Country context for \(query)", app)
            app.navigationBars.buttons["Close"].tap()
            XCTAssertTrue(map.waitForNonExistence(timeout: 10))
        }
    }
}
