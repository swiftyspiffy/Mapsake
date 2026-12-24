//
//  Release1120UITests.swift
//  MapsakeUITests
//
//  First-use journeys for 1.12.0 presentation modes and read-only Memories/export surfaces.
//

import XCTest

final class Release1120UITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    /// Build 88 flattened the selected Globe after its 82,000-photo fixture promoted Atlas to the
    /// critical resource tier, then briefly overlapped MapKit surfaces. Exercise that exact
    /// transition on the real renderer: a sequential remount is allowed, but two live surfaces and
    /// a flat substitute are not.
    func testStressPhotoLibraryPressureKeepsOneRealGlobeSurface() {
        let app = XCUIApplication()
        BenchUI.launch(
            app, scenario: "atlas.pressureGlobe@stress",
            additionalArguments: ["-map.photoPins", "0", "-globe.autoRotate", "YES",
                                  "-map.photoRoutes", "YES", "-map.photoRoutes.grouping", "trips"],
            fixtureTierOverride: "stress")

        let configuration = app.staticTexts["bench.atlasConfigurationKind"]
        let surfaces = app.staticTexts["bench.atlasSurfaceCreatedCount"]
        let dismantles = app.staticTexts["bench.atlasSurfaceDismantledCount"]
        let maximumActive = app.staticTexts["bench.atlasMaximumActiveSurfaceCount"]
        XCTAssertTrue(configuration.waitForExistence(timeout: 10))
        XCTAssertTrue(surfaces.waitForExistence(timeout: 10))
        XCTAssertTrue(dismantles.waitForExistence(timeout: 10))
        XCTAssertTrue(maximumActive.waitForExistence(timeout: 10))
        XCTAssertTrue(configuration.label.contains("Globe"))
        XCTAssertEqual(maximumActive.label, "1")

        // Keep this crash regression inside one foreground MapKit surface: two in-app captures
        // establish the settle/baseline members of the performance triplet, while the final
        // background flush records the measured post-pressure state. A lifecycle round trip here
        // would deliberately rebuild the surface and stop testing the reported failure mode.
        BenchUI.captureSettledBaseline(app)
        BenchUI.captureSettledBaseline(app)

        let mapMode = app.buttons["atlas.filters"]
        XCTAssertTrue(mapMode.waitForExistence(timeout: 10))
        mapMode.tap()
        let photoMemories = NativeNavigation.atlasFilter("atlas.photoMemories.toggle", in: app)
        XCTAssertTrue(photoMemories.waitForExistence(timeout: 5))
        NativeNavigation.setToggle(photoMemories, on: true)
        NativeNavigation.closeAtlasFilters(in: app)

        let sourceCount = app.staticTexts["bench.atlasPhotoBubbleSourcePoints"]
        let sourceLoaded = XCTNSPredicateExpectation(
            // Record filters intentionally remove screenshots and in-flight photos from the
            // 82,000-row source fixture. The retained projection still exceeds the 60k critical
            // threshold; assert completion without coupling this renderer test to filter math.
            predicate: NSPredicate(format: "label != '0'"), object: sourceCount)
        XCTAssertEqual(XCTWaiter.wait(for: [sourceLoaded], timeout: 45), .completed)
        XCTAssertGreaterThanOrEqual(Int(sourceCount.label) ?? 0, 60_000,
                                    "Pressure regression must retain a genuinely large photo projection")
        XCTAssertTrue(configuration.label.contains("Globe"),
                      "resource pressure silently applied \(configuration.label)")
        XCTAssertEqual(
            maximumActive.label, "1",
            "resource escalation overlapped \(surfaces.label) created map(s) after \(dismantles.label) dismantle(s)")
        XCTAssertEqual(app.state, .runningForeground)

        BenchUI.flush(app)
        app.terminate()
    }

    func testPhotoMemoriesBubblesRenderAndRegroupWithoutLeavingAtlas() {
        let app = XCUIApplication()
        BenchUI.launch(
            app, scenario: "atlas.photoBubbles@\(BenchUI.fixtureTier)",
            additionalArguments: ["-map.photoPins", "0"])
        BenchUI.flushAndResume(app)

        let mapMode = app.buttons["atlas.filters"]
        XCTAssertTrue(mapMode.waitForExistence(timeout: 10))
        mapMode.tap()
        let photoMemories = NativeNavigation.atlasFilter("atlas.photoMemories.toggle", in: app)
        XCTAssertTrue(photoMemories.waitForExistence(timeout: 5))
        NativeNavigation.setToggle(photoMemories, on: true)
        NativeNavigation.closeAtlasFilters(in: app)

        let sourceCount = app.staticTexts["bench.atlasPhotoBubbleSourcePoints"]
        let bubbleCount = app.staticTexts["bench.atlasPhotoBubbleCount"]
        XCTAssertTrue(sourceCount.waitForExistence(timeout: 5))
        XCTAssertTrue(bubbleCount.waitForExistence(timeout: 5))
        let sourceLoaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != '0'"), object: sourceCount)
        let bubblesRendered = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != '0'"), object: bubbleCount)
        XCTAssertEqual(XCTWaiter.wait(for: [sourceLoaded], timeout: 20), .completed)
        XCTAssertEqual(XCTWaiter.wait(for: [bubblesRendered], timeout: 20), .completed)

        let firstBubble = app.descendants(matching: .any).matching(
            identifier: "atlas.photoBubble").firstMatch
        XCTAssertTrue(firstBubble.waitForExistence(timeout: 20))
        XCTAssertTrue(
            (firstBubble.value as? String)?.contains("photos") == true,
            "Photo bubble should expose its aggregate photo count")
        firstBubble.tap()
        let photoSheet = app.descendants(matching: .any)["photoSpot.sheet"]
        XCTAssertTrue(photoSheet.waitForExistence(timeout: 10))
        let doesNotDisappear = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: photoSheet)
        doesNotDisappear.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [doesNotDisappear], timeout: 1.0), .completed)
        app.buttons["Done"].tap()
        XCTAssertFalse(photoSheet.waitForExistence(timeout: 2))
        app.windows.firstMatch.pinch(withScale: 2.2, velocity: 4)
        XCTAssertTrue(firstBubble.waitForExistence(timeout: 15))
        mapMode.tap()
        let mapPicker = NativeNavigation.atlasFilter("atlas.baseMap", in: app)
        mapPicker.tap()
        let flatMap = app.buttons["2D Map"]
        XCTAssertTrue(flatMap.waitForExistence(timeout: 5))
        BenchUI.tapAndWaitForAtlasRender(flatMap, in: app, timeout: 20)
        NativeNavigation.closeAtlasFilters(in: app)
        XCTAssertTrue(app.descendants(matching: .any).matching(
            identifier: "atlas.photoBubble").firstMatch.waitForExistence(timeout: 20))
        mapMode.tap()
        NativeNavigation.atlasFilter("atlas.baseMap", in: app).tap()
        let globe = app.buttons["Globe"]
        XCTAssertTrue(globe.waitForExistence(timeout: 5))
        BenchUI.tapAndWaitForAtlasRender(globe, in: app, timeout: 20)
        NativeNavigation.closeAtlasFilters(in: app)
        XCTAssertTrue(app.descendants(matching: .any).matching(
            identifier: "atlas.photoBubble").firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(app.state, .runningForeground)
        capture(app, name: "1.12 Photos overlay")

        BenchUI.flush(app)
        app.terminate()
    }

    func testExcludedPhotoRegionIsExplainedAndRestoredOnlyAfterExplicitInclude() {
        let app = XCUIApplication()
        BenchUI.launch(
            app, scenario: "atlas.photoExclusion@\(BenchUI.fixtureTier)",
            additionalArguments: ["-map.photoPins", "YES", "-map.photoRoutes", "YES",
                                  "-map.photoRoutes.grouping", "trips"])
        BenchUI.flushAndResume(app)

        let review = app.buttons["atlas.photoExclusions.review"]
        XCTAssertTrue(review.waitForExistence(timeout: 30))
        XCTAssertTrue(review.label.localizedCaseInsensitiveContains("excluded"))
        BenchUI.assertAtlasHasRenderedContent(app)
        capture(app, name: "Photo-backed region exclusion notice")
        review.tap()

        XCTAssertTrue(app.navigationBars["Photos not on map"].waitForExistence(timeout: 10))
        let include = app.buttons["atlas.photoExclusions.include.region:IT.15"]
        XCTAssertTrue(include.waitForExistence(timeout: 10))
        capture(app, name: "Review excluded photo-backed regions")
        include.tap()
        XCTAssertFalse(app.navigationBars["Photos not on map"].waitForExistence(timeout: 10))
        XCTAssertFalse(review.waitForExistence(timeout: 10))
        BenchUI.assertAtlasHasRenderedContent(app)
        capture(app, name: "Restored photo-backed region on a live Atlas")
        XCTAssertEqual(app.state, .runningForeground)

        BenchUI.flush(app)
        app.terminate()
    }

    func testBoundaryFlagAtlasRendersOnGlobeAnd2DWithoutChangingTheLens() {
        let app = XCUIApplication()
        BenchUI.launch(
            app, scenario: "atlas.boundaryFlags@\(BenchUI.fixtureTier)",
            additionalArguments: [
                "-map.labelMode", "flags",
                "-map.flagPresentation", "boundary",
            ])
        BenchUI.flushAndResume(app)

        let visited = app.buttons["atlas.lens.visited"]
        XCTAssertTrue(visited.waitForExistence(timeout: 10))
        if !visited.isSelected {
            visited.tap()
            let selected = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "isSelected == true"), object: visited)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 10), .completed)
        }
        XCTAssertTrue(visited.isSelected)
        let mapMode = app.buttons["atlas.filters"]
        mapMode.tap()
        let mapPicker = NativeNavigation.atlasFilter("atlas.baseMap", in: app)
        mapPicker.tap()
        let flatMap = app.buttons["2D Map"]
        XCTAssertTrue(flatMap.waitForExistence(timeout: 5))
        BenchUI.tapAndWaitForAtlasRender(flatMap, in: app, timeout: 20)
        NativeNavigation.closeAtlasFilters(in: app)
        XCTAssertTrue(visited.isSelected)
        XCTAssertEqual(app.state, .runningForeground)
        capture(app, name: "1.12 Boundary Flags")

        BenchUI.flush(app)
        app.terminate()
    }

    func testBoundaryFlagsAndItemizedCountryCountAreReachableSettings() {
        let app = XCUIApplication()
        BenchUI.launch(
            app, scenario: "settings.boundaryFlags@\(BenchUI.fixtureTier)",
            additionalArguments: [
                "-benchDataProfile", "manualOnly", "-benchOptionalEntities", "1", "-wiki.asked", "1",
                "-oec.asked", "1", "-weather.asked", "1",
            ])
        BenchUI.flushAndResume(app)
        openSettings(in: app)

        app.buttons["settings.category.customize"].tap()
        XCTAssertTrue(app.navigationBars["Customize"].waitForExistence(timeout: 10))
        let mapGlobe = app.buttons["settings.destination.mapGlobe"]
        XCTAssertTrue(mapGlobe.waitForExistence(timeout: 10))
        mapGlobe.tap()
        XCTAssertTrue(app.navigationBars["Map & Globe"].waitForExistence(timeout: 10))

        XCTAssertTrue(app.switches["settings.map.hideUnmarkedFlags"].waitForExistence(timeout: 10))

        let style = app.buttons["settings.map.flagPresentation"]
        XCTAssertTrue(style.waitForExistence(timeout: 10))
        style.tap()
        let boundary = app.buttons["Fill boundaries with flags"]
        XCTAssertTrue(boundary.waitForExistence(timeout: 10))
        boundary.tap()
        if !app.navigationBars["Map & Globe"].waitForExistence(timeout: 2) {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        XCTAssertTrue(app.navigationBars["Map & Globe"].waitForExistence(timeout: 10))

        let hideShading = app.switches["settings.map.hideStatusOnBoundaryFlags"]
        XCTAssertTrue(hideShading.waitForExistence(timeout: 10))
        enable(hideShading, in: app)
        capture(app, name: "1.12.1 Boundary flag appearance preferences")

        let standardColors = app.switches["settings.map.timeZoneStandardColors"]
        for _ in 0..<10 where !standardColors.exists || !standardColors.isHittable { app.swipeUp() }
        XCTAssertTrue(standardColors.exists && standardColors.isHittable)
        enable(standardColors, in: app)
        capture(app, name: "1.12.1 Standard-time color preferences")

        let countryCount = app.buttons["Country count"]
        for _ in 0..<12 where !countryCount.exists || !countryCount.isHittable { app.swipeUp() }
        XCTAssertTrue(countryCount.exists && countryCount.isHittable)
        countryCount.tap()
        XCTAssertTrue(app.navigationBars["Country count"].waitForExistence(timeout: 10))
        let search = app.searchFields["Country or territory"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        replaceSearch(search, with: "Greenland", in: app)
        let greenland = app.switches["countryCount.entity.GL"]
        XCTAssertTrue(greenland.waitForExistence(timeout: 10))
        enable(greenland, in: app)
        replaceSearch(search, with: "Svalbard", in: app)
        let svalbard = app.switches["countryCount.entity.SJ"]
        XCTAssertTrue(svalbard.waitForExistence(timeout: 10))
        enable(svalbard, in: app)
        replaceSearch(search, with: "Transnistria", in: app)
        let transnistria = app.switches["countryCount.entity.XT"]
        XCTAssertTrue(transnistria.waitForExistence(timeout: 10))
        enable(transnistria, in: app)
        XCTAssertFalse(app.buttons["UN members (195)"].exists)
        capture(app, name: "1.12 Itemized Country Count")

        // Relaunch from the persisted production preferences. This both avoids coupling the
        // regression to searchable-sheet animation details and proves the choices survive an
        // app restart before they feed the Profile inventory list.
        BenchUI.flush(app)
        app.terminate()
        BenchUI.launch(
            app, scenario: "settings.optionalCountryInventory@\(BenchUI.fixtureTier)",
            additionalArguments: [
                "-benchDataProfile", "manualOnly", "-benchOptionalEntities", "1",
                "-wiki.asked", "1", "-oec.asked", "1", "-weather.asked", "1",
            ])
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 20))
        let countries = app.buttons["profile.inventory.country"]
        for _ in 0..<10 where !countries.exists || !countries.isHittable { app.swipeUp() }
        XCTAssertTrue(countries.waitForExistence(timeout: 10) && countries.isHittable)
        countries.tap()
        XCTAssertTrue(app.navigationBars["Your visited places"].waitForExistence(timeout: 10))
        assertCountry("GL", named: "Greenland", in: app)
        assertCountry("SJ", named: "Svalbard & Jan Mayen", in: app)
        assertCountry("XT", named: "Transnistria", in: app)

        // Country totals are a preference, not permission to hide recorded travel. Exercise
        // the real production sheet, cancellation, both filters and the explicit bulk actions.
        let inventorySearch = app.searchFields.firstMatch
        enterSearch("Greenland", placeholder: "Search places", into: inventorySearch, in: app)
        app.buttons["places.countSettings"].tap()
        let exclude = app.buttons["countryCount.excludeTerritories"]
        XCTAssertTrue(exclude.waitForExistence(timeout: 10))
        // SwiftUI exposes a nested duplicate accessibility button for native alerts on some
        // runtimes. Scope to the active alert and select that control's first representation.
        let cancelTerritories = app.alerts.firstMatch.buttons.matching(identifier: "countryCount.cancelTerritories").firstMatch
        let confirmTerritories = app.alerts.firstMatch.buttons.matching(identifier: "countryCount.confirmTerritories").firstMatch
        exclude.tap()
        XCTAssertTrue(cancelTerritories.waitForExistence(timeout: 5))
        cancelTerritories.tap()
        XCTAssertTrue(exclude.waitForExistence(timeout: 5))
        exclude.tap()
        // The confirmation button is distinct from the identified settings row.
        XCTAssertTrue(confirmTerritories.waitForExistence(timeout: 5))
        confirmTerritories.tap()
        app.buttons["Done"].tap()
        assertCountry("GL", named: "Greenland", in: app)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", "Not included in totals")).firstMatch.exists)
        app.buttons["Counted only"].tap()
        XCTAssertFalse(app.staticTexts.matching(identifier: "places.country.GL").firstMatch.exists)
        app.buttons["All recorded"].tap()
        assertCountry("GL", named: "Greenland", in: app)
        for code in ["VG", "HK", "MO", "SJ", "FO", "PR"] {
            // Foundation's display names vary by OS/locale (Macao/Macau, for example).
            // Search by stable code, not an assumed English spelling.
            enterSearch(code, placeholder: "Search places", into: inventorySearch, in: app)
            XCTAssertTrue(app.staticTexts.matching(identifier: "places.country.\(code)")
                .firstMatch.waitForExistence(timeout: 10), "Recorded territory \(code) is hidden")
        }
        app.buttons["places.countSettings"].tap()
        let include = app.buttons["countryCount.includeTerritories"]
        XCTAssertTrue(include.waitForExistence(timeout: 10))
        include.tap()
        XCTAssertTrue(confirmTerritories.waitForExistence(timeout: 5))
        confirmTerritories.tap()
        app.buttons["Done"].tap()
        assertCountry("GL", named: "Greenland", in: app)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", "Included in totals")).firstMatch.exists)
        app.buttons["Counted only"].tap()
        assertCountry("GL", named: "Greenland", in: app)
        app.buttons["All recorded"].tap()
        capture(app, name: "1.12.5 Countries and territories inventory")

        BenchUI.flush(app)
        app.terminate()
    }

    func testMemoriesHubCalendarMotionAndPDFChoicesAreReachable() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "memories.hub@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)

        XCTAssertTrue(app.staticTexts["profile.since"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["profile.home.0"].exists)
        XCTAssertTrue(app.buttons["profile.home.1"].exists)
        XCTAssertTrue(app.buttons["profile.home.more"].exists)

        let memories = app.buttons["profile.memories"]
        for _ in 0..<8 where !memories.exists || !memories.isHittable { app.swipeUp() }
        XCTAssertTrue(memories.waitForExistence(timeout: 20) && memories.isHittable)
        let dna = app.buttons["profile.travelDNA"]
        let stamps = app.buttons["profile.stamps"]
        let games = app.buttons["profile.goals"]
        XCTAssertTrue(dna.exists && stamps.exists && games.exists)
        XCTAssertEqual(memories.frame.midY, dna.frame.midY, accuracy: 4)
        XCTAssertEqual(stamps.frame.midY, games.frame.midY, accuracy: 4)
        XCTAssertEqual(memories.frame.height, dna.frame.height, accuracy: 1)
        XCTAssertEqual(stamps.frame.height, games.frame.height, accuracy: 1)
        XCTAssertLessThan(memories.frame.midY, stamps.frame.midY)
        XCTAssertEqual(memories.frame.width, dna.frame.width, accuracy: 4)
        let profileGrid = XCTAttachment(screenshot: app.screenshot())
        profileGrid.name = "1.12 Profile grid"
        profileGrid.lifetime = .keepAlways
        add(profileGrid)
        memories.tap()
        XCTAssertTrue(app.navigationBars["Memories"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["memories.onThisDay"].exists)
        XCTAssertTrue(app.buttons["memories.constellations"].exists)
        XCTAssertTrue(app.buttons["memories.thenNow"].exists)
        capture(app, name: "1.12 Memories Hub")

        app.buttons["memories.travelCalendar"].tap()
        XCTAssertTrue(app.navigationBars["Travel Calendar"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.segmentedControls.buttons["Countries"].exists)
        XCTAssertTrue(app.segmentedControls.buttons["Photo Count"].exists)
        NativeNavigation.back(from: "Travel Calendar", in: app)

        app.buttons["memories.elevationSpeed"].tap()
        XCTAssertTrue(app.navigationBars["Elevation & Speed"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.segmentedControls.buttons["Month"].exists)
        NativeNavigation.back(from: "Elevation & Speed", in: app)
        app.buttons["Close"].tap()

        openSettings(in: app)
        app.buttons["settings.category.data"].tap()
        XCTAssertTrue(app.navigationBars["Your data"].waitForExistence(timeout: 10))
        app.buttons["settings.destination.manageData"].tap()
        XCTAssertTrue(app.navigationBars["Manage data"].waitForExistence(timeout: 10))
        let pdf = app.buttons["manageData.export.pdf"]
        for _ in 0..<8 where !pdf.exists || !pdf.isHittable { app.swipeUp() }
        XCTAssertTrue(pdf.waitForExistence(timeout: 10) && pdf.isHittable)
        pdf.tap()
        XCTAssertTrue(app.navigationBars["PDF travel story"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.switches["Country visits"].exists)
        let notes = app.switches["Notes"]
        revealFormControl(notes, in: app)
        XCTAssertTrue(notes.exists && notes.isHittable)
        XCTAssertEqual(notes.value as? String, "0")
        capture(app, name: "1.12 PDF Choices")

        NativeNavigation.back(from: "PDF travel story", in: app)
        XCTAssertTrue(app.navigationBars["Manage data"].waitForExistence(timeout: 10))
        NativeNavigation.back(from: "Manage data", in: app)
        XCTAssertTrue(app.navigationBars["Your data"].waitForExistence(timeout: 10))
        NativeNavigation.back(from: "Your data", in: app)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        app.buttons["settings.category.support"].tap()
        XCTAssertTrue(app.navigationBars["Support"].waitForExistence(timeout: 10))
        app.buttons["About Mapsake"].tap()
        XCTAssertTrue(app.navigationBars["About Mapsake"].waitForExistence(timeout: 10))
        let advanced = app.buttons["Advanced"]
        for _ in 0..<8 where !advanced.exists || !advanced.isHittable { app.swipeUp() }
        XCTAssertTrue(advanced.exists && advanced.isHittable)
        advanced.tap()
        XCTAssertTrue(app.navigationBars["Advanced"].waitForExistence(timeout: 10))
        let shake = app.switches["advanced.performanceShake"]
        revealFormControl(shake, in: app)
        XCTAssertTrue(shake.waitForExistence(timeout: 10) && shake.isHittable)
        let initialShakeValue = shake.value as? String
        // SwiftUI exposes the whole Form row as the switch accessibility frame. Exercise the
        // trailing control itself; a center tap lands on the descriptive label on iOS 26/27.
        shake.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let shakeChanged = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                (shake.value as? String) != initialShakeValue
            }, object: shake)
        XCTAssertEqual(XCTWaiter.wait(for: [shakeChanged], timeout: 5), .completed)

        BenchUI.flush(app)
        app.terminate()
    }

    private func revealFormControl(_ control: XCUIElement, in app: XCUIApplication) {
        // Popovers and large text can virtualize rows below the visible form.
        // Short drags avoid flinging past the control before the next visibility check.
        for _ in 0..<8 where !control.exists || !control.isHittable {
            let form = app.collectionViews.firstMatch
            form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                .press(forDuration: 0.1, thenDragTo:
                    form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
        }
    }

    private func openSettings(in app: XCUIApplication) {
        BenchUI.tapTab(app, 4)
        let settings = NativeNavigation.profileSettings(in: app)
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
    }

    private func assertCountry(_ code: String, named name: String, in app: XCUIApplication) {
        // Search each country independently. This exercises the same cached aggregation used by
        // customers while avoiding a brittle dependency on LazyVStack's off-screen row creation.
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), "Country inventory search is missing")
        enterSearch(name, placeholder: "Search places", into: search, in: app)

        // SwiftUI propagates a row identifier to its children on iOS 26. Match the localized
        // name child explicitly so the query remains unique across runtime representations.
        let country = app.staticTexts
            .matching(identifier: "places.country.\(code)")
            .matching(NSPredicate(format: "label == %@", name))
            .firstMatch
        XCTAssertTrue(country.waitForExistence(timeout: 15), "\(name) is missing from the country inventory")
        XCTAssertEqual(country.label, name, "\(name) is not the localized row label")
    }

    private func enable(_ toggle: XCUIElement, in app: XCUIApplication) {
        guard String(describing: toggle.value ?? "0") != "1" else { return }
        // SwiftUI exposes searchable Forms as a collection on some runtimes and a plain
        // scroll container on others. Swiping the application keeps this regression test
        // independent of that private accessibility representation.
        for _ in 0..<12 where !toggle.isHittable { app.swipeUp() }
        XCTAssertTrue(toggle.isHittable)
        // The identified accessibility element is the full settings row. Target its trailing
        // switch so XCTest does not treat the tap as a no-op on iOS 26.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let enabled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == '1'"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
    }

    private func replaceSearch(
        _ search: XCUIElement, with text: String, in app: XCUIApplication
    ) {
        enterSearch(text, placeholder: "Country or territory", into: search, in: app)
    }

    /// XCTest can drop a suffix from `typeText` while a searchable list is rebuilding on a loaded
    /// simulator. Clear atomically and enter one character at a time, then retry from a fresh
    /// focus if SwiftUI still reports a partial value. This keeps the repeated performance lane
    /// measuring Mapsake rather than failing on the automation keyboard bridge.
    private func enterSearch(
        _ text: String,
        placeholder: String,
        into search: XCUIElement,
        in app: XCUIApplication
    ) {
        for attempt in 0..<3 {
            search.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)).tap()
            if !app.keyboards.firstMatch.waitForExistence(timeout: 2) {
                search.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
            }
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            search.typeKey("a", modifierFlags: .command)
            search.typeKey(XCUIKeyboardKey.delete.rawValue, modifierFlags: [])
            for character in text {
                search.typeText(String(character))
            }
            let entered = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", text), object: search)
            if XCTWaiter.wait(for: [entered], timeout: 5) == .completed { return }
            if attempt < 2 {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.3)).tap()
            }
        }
        XCTFail(
            "Search did not finish entering \(text); value is \(String(describing: search.value)) " +
            "instead of \(placeholder)")
    }

    private func capture(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
