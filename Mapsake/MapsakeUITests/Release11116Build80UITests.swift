//
//  Release11116Build80UITests.swift
//  MapsakeUITests
//
//  First-use journeys for the Atlas radius/search controls and the reorganized data settings.
//  These drive the real sheet and NavigationStack boundaries that previously caused launch-time
//  and tool crashes, while the benchmark harness records frame hitches and resource use.
//

import XCTest

final class Release11116Build80UITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testAtlasNavigationSearchFocusesThenResetRestoresTheMap() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "atlas.searchAndReset@\(BenchUI.fixtureTier)")
        let search = app.buttons["atlas.search"]
        guard search.waitForExistence(timeout: 10) else {
            XCTFail("Atlas search button not found")
            app.terminate()
            return
        }
        BenchUI.flushAndResume(app)
        search.tap()
        XCTAssertTrue(app.navigationBars["Atlas Search"].waitForExistence(timeout: 10))
        let field = app.searchFields["Search the Atlas"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Munich")
        let result = app.buttons.containing(.staticText, identifier: "Munich").firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        result.tap()
        XCTAssertTrue(app.buttons["place.mark.visited"].waitForExistence(timeout: 10))
        app.navigationBars.buttons["Close"].tap()

        let reset = app.buttons["atlas.reset"]
        XCTAssertTrue(reset.waitForExistence(timeout: 10))
        let revision = BenchUI.atlasRenderRevision(app)
        let surfaces = app.staticTexts["bench.atlasSurfaceCreatedCount"]
        let dismantles = app.staticTexts["bench.atlasSurfaceDismantledCount"]
        XCTAssertTrue(surfaces.waitForExistence(timeout: 5))
        XCTAssertTrue(dismantles.waitForExistence(timeout: 5))
        let surfaceCount = Int(surfaces.label) ?? 0
        let dismantleCount = Int(dismantles.label) ?? 0
        reset.tap()
        XCTAssertTrue(
            reset.waitForNonExistence(timeout: 5),
            "Reset must clear the manipulated/search-focused Atlas state")
        BenchUI.waitForAtlasRender(app, after: revision, timeout: 20)
        XCTAssertEqual(Int(surfaces.label), surfaceCount + 1,
                       "search Reset must create exactly one clean world surface")
        XCTAssertEqual(Int(dismantles.label), dismantleCount + 1,
                       "search Reset must dismantle the detailed surface before replacement")
        BenchUI.flush(app)
        app.terminate()
    }

    func testRadiusToolHandsOffToTheRealAtlasAndKeepsAtlasControls() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "atlas.radiusToolHandoff@\(BenchUI.fixtureTier)",
                       additionalArguments: ["-map.photoRoutes", "YES",
                                             "-map.photoRoutes.grouping", "trips"])
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        let tools = app.buttons["profile.tools"]
        guard tools.waitForExistence(timeout: 10) else {
            XCTFail("Profile Tools button not found")
            app.terminate()
            return
        }
        tools.tap()
        let radiusTool = app.buttons["tools.map-radius-calculator"]
        XCTAssertTrue(radiusTool.waitForExistence(timeout: 10))
        radiusTool.tap()
        XCTAssertTrue(app.navigationBars["Map Radius"].waitForExistence(timeout: 10))

        let radiusMap = app.maps.firstMatch
        XCTAssertTrue(radiusMap.waitForExistence(timeout: 5))
        radiusMap.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.5)).tap()
        let showAtlas = app.buttons["tools.radius.showAtlas"]
        XCTAssertTrue(showAtlas.waitForExistence(timeout: 5))
        showAtlas.tap()

        XCTAssertTrue(app.descendants(matching: .any)["atlas.radius.status"]
            .waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["atlas.filters"].exists)
        XCTAssertTrue(app.buttons["atlas.lens.visited"].exists)
        XCTAssertTrue(app.buttons["atlas.lens.lived"].exists)
        XCTAssertTrue(app.buttons["atlas.lens.next"].exists)
        XCTAssertTrue(app.buttons["atlas.lens.combined"].exists)
        XCTAssertTrue(app.switches["Show your places"].exists)
        BenchUI.flush(app)
        app.terminate()
    }

    func testStorageConsumptionIsReachableWithoutExposingCleanupForUserData() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "settings.storageConsumption@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        let settings = NativeNavigation.profileSettings(in: app)
        guard settings.waitForExistence(timeout: 10) else {
            XCTFail("Settings button not found")
            app.terminate()
            return
        }
        settings.tap()
        let data = app.buttons["settings.category.data"]
        XCTAssertTrue(data.waitForExistence(timeout: 10))
        data.tap()
        let storage = app.buttons["settings.destination.storageConsumption"]
        XCTAssertTrue(storage.waitForExistence(timeout: 10))
        storage.tap()
        XCTAssertTrue(app.navigationBars["Storage Consumption"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["storageConsumption.list"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["storageConsumption.breakdownBar"].exists)
        XCTAssertTrue(app.staticTexts["Protected"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Delete travel database"].exists)
        XCTAssertFalse(app.buttons["Clear profile media"].exists)
        XCTAssertFalse(app.staticTexts["Widgets and extensions"].exists)
        let database = app.buttons["storageConsumption.category.travelDatabase"]
        XCTAssertTrue(database.waitForExistence(timeout: 10))
        do {
            let total = app.staticTexts["storageConsumption.total"].label
            database.tap()
            let explanation = app.staticTexts.matching(NSPredicate(format: "label == %@",
                "Includes the travel database, transaction journals, and attached data, even when stored in the shared app container. These files keep your places and iCloud state safe. They are not widget copies and must not be deleted to free space."
            )).firstMatch
            XCTAssertTrue(explanation.waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["Clear"].exists)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "1.12.1 Protected travel database explanation"
            attachment.lifetime = .keepAlways
            add(attachment)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["Storage Consumption"].waitForExistence(timeout: 10))
            XCTAssertEqual(app.staticTexts["storageConsumption.total"].label, total)
            XCTAssertFalse(app.staticTexts["Measuring storage"].exists)
        }
        BenchUI.flush(app)
        app.terminate()
    }

    func testFeatureTourCardStaysBelowTheLandscapeStatusArea() {
        let app = XCUIApplication()
        BenchUI.launch(
            app, scenario: "tour.safeArea@\(BenchUI.fixtureTier)",
            additionalArguments: ["-hasOnboarded", "true"])
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        XCTAssertTrue(NativeNavigation.profileSettings(in: app).waitForExistence(timeout: 10))
        NativeNavigation.profileSettings(in: app).tap()
        let support = app.buttons["settings.category.support"]
        XCTAssertTrue(support.waitForExistence(timeout: 10))
        support.tap()
        let about = app.buttons["About Mapsake"]
        XCTAssertTrue(about.waitForExistence(timeout: 10))
        about.tap()
        let takeTour = app.buttons["Take the tour"]
        XCTAssertTrue(takeTour.waitForExistence(timeout: 10))
        takeTour.tap()

        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let card = app.otherElements["tour.card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        let statusBar = app.statusBars.firstMatch
        if statusBar.exists {
            XCTAssertGreaterThanOrEqual(
                card.frame.minY, statusBar.frame.maxY,
                "The feature tour card overlapped the iOS status area")
        } else {
            XCTAssertGreaterThan(card.frame.minY, 0)
        }
        app.buttons["Skip"].tap()
        BenchUI.flush(app)
        app.terminate()
    }

    func testProfileHeroKeepsAvatarBelowTitleAndBannerBehindHome() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "profile.heroLayout@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)

        let navigationBar = app.navigationBars["Profile"]
        let hero = app.otherElements["profile.hero"]
        let avatar = app.buttons["profile.avatar"]
        // The empty-profile fixture exposes the "Set home" capsule, while fixtures with one or
        // more stored homes expose the first projected home. Both occupy the same hero slot.
        let home = app.buttons.matching(NSPredicate(
            format: "identifier == 'profile.home' OR identifier == 'profile.home.0'"
        )).firstMatch
        XCTAssertTrue(navigationBar.waitForExistence(timeout: 10))
        XCTAssertTrue(hero.waitForExistence(timeout: 10))
        XCTAssertTrue(avatar.waitForExistence(timeout: 5))
        XCTAssertTrue(home.waitForExistence(timeout: 5))

        XCTAssertGreaterThanOrEqual(avatar.frame.minY, navigationBar.frame.maxY)
        XCTAssertLessThanOrEqual(
            avatar.frame.minY - navigationBar.frame.maxY, 72,
            "The profile picture should remain directly below the Profile title")
        XCTAssertLessThanOrEqual(hero.frame.minY, avatar.frame.minY)
        XCTAssertGreaterThanOrEqual(
            hero.frame.maxY, home.frame.maxY,
            "The profile banner should extend behind the home control")
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(
            hero.frame.minX, window.minX,
            "A wide banner image must not expand the Profile content past the leading screen edge")
        XCTAssertLessThanOrEqual(
            hero.frame.maxX, window.maxX,
            "A wide banner image must not expand the Profile content past the trailing screen edge")
        BenchUI.flush(app)
        app.terminate()
    }

    func testExistingBannerEditorOpensWithoutClearingTheProfileDraft() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "profile.bannerEditor@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        BenchUI.tapTab(app, 4)
        app.buttons["profile.edit"].tap()

        let name = app.textFields["Your name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        XCTAssertEqual(name.value as? String, "Bench User")
        let adjust = app.buttons["profile.banner.adjust"]
        XCTAssertTrue(adjust.waitForExistence(timeout: 5))
        adjust.tap()

        XCTAssertTrue(app.navigationBars["Adjust profile banner"].waitForExistence(timeout: 10))
        let preview = app.descendants(matching: .any)
            .matching(identifier: "profile.mediaCrop.preview").firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Use Photo"].waitForExistence(timeout: 5))
        let reset = app.buttons["profile.mediaCrop.reset"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        XCTAssertTrue(reset.isHittable)
        let rotateLeft = app.buttons["profile.mediaCrop.rotateLeft"]
        XCTAssertTrue(rotateLeft.waitForExistence(timeout: 5))
        rotateLeft.tap()
        XCTAssertTrue(
            app.staticTexts["profile.mediaCrop.rotationValue"].label.hasSuffix("-90°"))
        reset.tap()
        XCTAssertTrue(
            app.staticTexts["profile.mediaCrop.rotationValue"].label.hasSuffix("0°"))
        let cancel = app.buttons["profile.mediaCrop.cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        XCTAssertTrue(cancel.isHittable,
                      "Adjust must open the crop editor without leaving the Photos picker over it")
        cancel.tap()

        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Bench User",
                       "Canceling media adjustment must not recreate or clear the edit draft")
        BenchUI.flush(app)
        app.terminate()
    }

    func testAtlasFilterMenuReplacesBottomModePaging() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "atlas.filters@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)
        let filter = app.buttons["atlas.filters"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["atlas.controlCue.left"].exists)
        XCTAssertFalse(app.buttons["atlas.controlCue.right"].exists)
        for mode in ["0", "photos", "recency", "time", "1"] {
            filter.tap()
            XCTAssertTrue(app.navigationBars["Map filters"].waitForExistence(timeout: 10))
            let option = app.buttons["atlas.filter.\(mode)"]
            for _ in 0..<4 where !option.exists || !option.isHittable { app.swipeUp() }
            XCTAssertTrue(option.waitForExistence(timeout: 10))
            option.tap()
            XCTAssertTrue(app.navigationBars["Map filters"].waitForNonExistence(timeout: 10))
            filter.tap()
            XCTAssertTrue(app.navigationBars["Map filters"].waitForExistence(timeout: 10))
            for _ in 0..<4 where !option.exists || !option.isHittable { app.swipeUp() }
            XCTAssertTrue(option.waitForExistence(timeout: 10))
            XCTAssertTrue(option.isSelected)
            app.buttons["Done"].tap()
        }
        BenchUI.flush(app)
        app.terminate()
    }
}
