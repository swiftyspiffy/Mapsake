import XCTest
import Darwin
import Network

/// Real Release journeys, without BENCH flags or fixtures. The shell owns a disposable
/// simulator; Mac execution requires an explicitly designated, signed-out test account.
/// Never launch these mutations against the owner's existing Mac/iCloud store.
final class PlatformExperienceUITests: XCTestCase {
    private var restoreInteractionIdleWait: (() -> Void)?

    override func setUpWithError() throws {
        continueAfterFailure = false
        #if !RELEASE_LAUNCH_TEST
        throw XCTSkip("Dedicated Release platform lane only")
        #elseif targetEnvironment(macCatalyst)
        guard ProcessInfo.processInfo.environment["MAPSAKE_DISPOSABLE_MAC_TEST_ACCOUNT"] == "1" else {
            throw XCTSkip("Use a dedicated signed-out macOS test account, never the owner's account")
        }
        #elseif !targetEnvironment(simulator)
        throw XCTSkip("Never seed a physical user device")
        #endif
        if !name.contains("testColdLaunchResponsiveness") {
            try boundInteractionIdleWait()
        }
    }

    override func tearDownWithError() throws {
        restoreInteractionIdleWait?()
        restoreInteractionIdleWait = nil
    }

    private func boundInteractionIdleWait() throws {
        // Background globe/keyboard animations can keep UIKit non-idle on iPadOS.
        // Retain explicit readiness/outcome assertions; do not alter launch metrics.
        let symbols = try XCTUnwrap(dlopen(nil, RTLD_NOW))
        defer { dlclose(symbols) }
        let getter = try XCTUnwrap(dlsym(symbols, "_XCTApplicationStateTimeout"))
        let setter = try XCTUnwrap(dlsym(symbols, "_XCTSetApplicationStateTimeout"))
        typealias ReadTimeout = @convention(c) () -> Double
        typealias WriteTimeout = @convention(c) (Double) -> Void
        let readTimeout = unsafeBitCast(getter, to: ReadTimeout.self)
        let writeTimeout = unsafeBitCast(setter, to: WriteTimeout.self)
        let originalTimeout = readTimeout()
        writeTimeout(2)
        restoreInteractionIdleWait = { writeTimeout(originalTimeout) }
        print("Interaction driver idle wait: 2 seconds; original: \(originalTimeout)")
    }

    func testAllFiveDestinationsAcrossLayouts() {
        let app = launch()
        defer { app.terminate(); resetOrientation() }
        for wide in [false, true, false] {
            setWideLayout(wide, app: app)
            for title in NativeNavigation.titles {
                NativeNavigation.tab(title, in: app).tap()
                assertDestination(title, in: app)
                assertWarningDoesNotCoverToolbar(in: app)
                if title == "Profile" { exerciseProfileMenu(in: app) }
                XCTAssertEqual(app.state, .runningForeground)
            }
            capture("All destinations usable, wide=\(wide)", app: app)
        }
        // Exercise the new inventory and nested settings sheet with shipping Release startup,
        // no fixture flags and no Photos access. Repeat in compact and wide layouts.
        let inventory = app.buttons["profile.inventory.country"]
        for _ in 0..<8 where !inventory.exists || !inventory.isHittable { app.swipeUp() }
        NativeNavigation.usable(inventory)
        inventory.tap()
        if app.buttons["Not now"].waitForExistence(timeout: 3) { app.buttons["Not now"].tap() }
        for wide in [false, true] {
            setWideLayout(wide, app: app)
            NativeNavigation.usable(app.buttons["places.countSettings"])
            XCTAssertTrue(app.staticTexts["places.countrySummary"].exists)
            app.buttons["places.countSettings"].tap()
            let include = app.buttons["countryCount.includeTerritories"]
            NativeNavigation.usable(include)
            include.tap()
            #if targetEnvironment(macCatalyst)
            // Catalyst's native alert drops the UIKit identifier and also exposes
            // a Touch Bar Cancel. Scope to a window to click the actual dialog.
            let cancel = cancelButton(in: app)
            #else
            let cancel = app.alerts.firstMatch.buttons.matching(identifier: "countryCount.cancelTerritories").firstMatch
            #endif
            NativeNavigation.usable(cancel)
            cancel.tap()
            NativeNavigation.usable(include)
            capture("Territory controls and cancellation, wide=\(wide)", app: app)
            app.navigationBars["Country count"].buttons["Done"].tap()
            NativeNavigation.usable(app.buttons["places.countSettings"])
        }
        app.navigationBars["Your visited places"].buttons["Close"].tap()
        NativeNavigation.tab("Atlas", in: app).tap()
        for wide in [false, true] {
            setWideLayout(wide, app: app)
            let movement = app.buttons["atlas.movementButton"]
            NativeNavigation.usable(movement); movement.tap()
            if app.navigationBars["Movement settings"].waitForExistence(timeout: 3) {
                app.navigationBars["Movement settings"].buttons["Done"].tap()
            }
            NativeNavigation.usable(app.buttons["movement.customize"])
            capture("Movement dashboard, wide=\(wide)", app: app)
            for title in ["Map", "Insights", "Timeline", "Overview"] {
                let control = app.buttons["movement.tab.\(title.lowercased())"]
                NativeNavigation.usable(control); control.tap()
            }
            NativeNavigation.usable(app.buttons["movement.customize"])
            app.buttons["movement.customize"].tap()
            let customization = app.navigationBars["Customize dashboard"]
            let customizationOpened = customization.waitForExistence(timeout: 15)
            if !customizationOpened {
                let hierarchy = XCTAttachment(string: app.debugDescription)
                hierarchy.name = "Movement customization transition hierarchy"
                hierarchy.lifetime = .keepAlways
                add(hierarchy)
                capture("Movement customization transition failure", app: app)
            }
            XCTAssertTrue(customizationOpened)
            capture("Movement dashboard customization, wide=\(wide)", app: app)
            NativeNavigation.usable(customization.buttons["Done"])
            customization.buttons["Done"].tap()
            app.buttons["movement.settings"].tap()
            let settings = app.navigationBars["Movement settings"]
            XCTAssertTrue(settings.waitForExistence(timeout: 15))
            NativeNavigation.usable(settings.buttons["Done"])
            capture("Movement settings, wide=\(wide)", app: app)
            let settingsCustomization = app.buttons["movement.settings.customize"]
            #if targetEnvironment(macCatalyst)
            revealImportControl(settingsCustomization, in: app, towardsBottom: false)
            #else
            revealImportControl(settingsCustomization, in: app, towardsBottom: true)
            #endif
            settingsCustomization.tap()
            XCTAssertTrue(customization.waitForExistence(timeout: 15))
            NativeNavigation.back(from: "Customize dashboard", in: app)
            NativeNavigation.usable(settings.buttons["Done"])
            settings.buttons["Done"].tap()
            app.navigationBars["Movement"].buttons["Done"].tap()
            NativeNavigation.usable(movement)
        }
    }

    func testProfileSaveCancelAndColdRelaunchPreserveInput() {
        let app = launch()
        defer { app.terminate() }
        NativeNavigation.tab("Profile", in: app).tap()
        NativeNavigation.usable(app.buttons["profile.edit"])
        app.buttons["profile.edit"].tap()
        replaceName("Platform preservation fixture", in: app)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Platform preservation fixture"].waitForExistence(timeout: 10))
        app.buttons["profile.edit"].tap()
        replaceName("This must never be saved", in: app)
        app.buttons["Cancel"].tap()
        let keepDraft = app.windows.buttons["Keep Draft"].firstMatch
        NativeNavigation.usable(keepDraft)
        keepDraft.tap()
        XCTAssertTrue(app.textFields["Your name"].waitForNonExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["This must never be saved"].exists)
        app.terminate()
        app.launch()
        waitForLaunch(in: app)
        NativeNavigation.usable(app.buttons["profile.edit"])
        XCTAssertTrue(app.staticTexts["Platform preservation fixture"].exists)
        XCTAssertFalse(app.buttons["Explore Mapsake first"].exists)
        app.buttons["profile.edit"].tap()
        NativeNavigation.usable(app.buttons["draft.resume"])
        app.buttons["draft.resume"].tap()
        XCTAssertEqual(app.textFields["Your name"].value as? String, "This must never be saved")
        app.buttons["Cancel"].tap()
        let discard = app.windows.buttons["Discard"].firstMatch
        NativeNavigation.usable(discard)
        discard.tap()
        XCTAssertTrue(app.textFields["Your name"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Platform preservation fixture"].exists)
        capture("Saved name survives cancelled edit and relaunch", app: app)
    }

    func testSettingsImportAndExportCancellation() {
        let app = launch()
        defer { app.terminate() }
        NativeNavigation.tab("Profile", in: app).tap()
        NativeNavigation.usable(NativeNavigation.profileSettings(in: app))
        assertWarningDoesNotCoverToolbar(in: app)
        NativeNavigation.profileSettings(in: app).tap()
        for category in ["customize", "security", "data", "support"] {
            NativeNavigation.usable(app.buttons["settings.category.\(category)"])
        }
        app.buttons["settings.category.data"].tap()
        NativeNavigation.usable(app.buttons["settings.destination.manageData"])
        app.buttons["settings.destination.manageData"].tap()
        NativeNavigation.usable(app.navigationBars["Manage data"])
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "Active Manage data hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        let list = contentList(in: app)
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        // A popover List can report no hit point when its center is section spacing.
        // Verify a visible action instead; the workflow also checks every target row.
        NativeNavigation.usable(app.buttons["manageData.iCloudStatus"])
        let pdf = app.buttons["manageData.export.pdf"]
        // The shorter Duo outer display virtualizes export rows below the fold.
        revealImportControl(pdf, in: app, towardsBottom: true)
        app.buttons["manageData.export.pdf"].tap()
        let exportHierarchy = XCTAttachment(string: app.debugDescription)
        exportHierarchy.name = "PDF export tap hierarchy"
        exportHierarchy.lifetime = .keepAlways
        add(exportHierarchy)
        NativeNavigation.usable(app.buttons["Create PDF"])
        XCTAssertEqual(app.switches["Notes"].value as? String, "0")
        app.buttons["Cancel"].tap()
        NativeNavigation.usable(app.buttons["manageData.export.pdf"])
        let importRow = app.buttons["manageData.import"].firstMatch
        revealImportControl(importRow, in: app, towardsBottom: true)
        importRow.tap()
        let review = app.buttons["batchImport.start"]
        NativeNavigation.usable(app.buttons["batchImport.addFiles"])
        revealImportControl(review, in: app, towardsBottom: true)
        XCTAssertFalse(review.isEnabled, "An empty import must not mutate the travel store")
        let files = app.buttons["batchImport.addFiles"]
        revealImportControl(files, in: app, towardsBottom: false)
        files.tap()
        let cancel = cancelButton(in: app)
        NativeNavigation.usable(cancel)
        cancel.tap()
        revealImportControl(review, in: app, towardsBottom: true)
        XCTAssertFalse(review.isEnabled)
        capture("File picker cancellation returns to unchanged empty review", app: app)
    }

    /// Regression: Mac crashed as soon as "Review sources" opened the combined review for
    /// any CSV. Open the real review from both entry points, then close it without importing.
    func testBatchCSVReviewOpensAndClosesWithoutImporting() throws {
        // A short TripAdvisor-style export, like the report's five-row reduction.
        let csv = """
        Name,Address,City,Country,Latitude,Longitude,Date visited,Rating,Type
        "Brandenburger Tor","Pariser Platz, 10117 Berlin",Berlin,Germany,52.516275,13.377704,2024-05-12,5,Attraction
        "Marienplatz","Marienplatz 1, 80331 München",München,Germany,48.137154,11.575490,2023-09-30,4,Attraction
        "Grossmünster","Grossmünsterplatz, 8001 Zürich",Zürich,Switzerland,47.370150,8.544100,2022-07-04,5,Attraction
        "Stephansdom","Stephansplatz 3, 1010 Wien",Wien,Austria,48.208490,16.373120,2021-12-18,4,Attraction
        "Rijksmuseum","Museumstraat 1, 1071 XX Amsterdam",Amsterdam,Netherlands,52.359998,4.885219,2020-03-02,5,Museum

        """
        let server = try LoopbackFileServer(fileName: "tripadvisor-sample.csv",
                                            contentType: "text/csv; charset=utf-8", body: Data(csv.utf8))
        let port = try server.start()
        defer { server.stop() }
        let source = "http://127.0.0.1:\(port)/tripadvisor-sample.csv"
        let app = launch()
        defer { app.terminate() }

        NativeNavigation.tab("Atlas", in: app).tap()
        NativeNavigation.usable(app.buttons["atlas.recordButton"])
        app.buttons["atlas.recordButton"].tap()
        XCTAssertTrue(app.navigationBars["Record"].waitForExistence(timeout: 15))
        let recordImport = app.buttons["record.batchImport"]
        revealImportControl(recordImport, in: app, towardsBottom: true)
        recordImport.tap()
        reviewFixtureBatch(source, in: app, entry: "Record")
        NativeNavigation.back(from: "Import files and URLs", in: app)
        XCTAssertTrue(app.navigationBars["Record"].waitForExistence(timeout: 10))
        app.navigationBars["Record"].buttons["Done"].tap()

        NativeNavigation.tab("Profile", in: app).tap()
        NativeNavigation.usable(NativeNavigation.profileSettings(in: app))
        NativeNavigation.profileSettings(in: app).tap()
        NativeNavigation.usable(app.buttons["settings.category.data"])
        app.buttons["settings.category.data"].tap()
        NativeNavigation.usable(app.buttons["settings.destination.manageData"])
        app.buttons["settings.destination.manageData"].tap()
        NativeNavigation.usable(app.navigationBars["Manage data"])
        let settingsImport = app.buttons["manageData.import"].firstMatch
        revealImportControl(settingsImport, in: app, towardsBottom: true)
        settingsImport.tap()
        reviewFixtureBatch(source, in: app, entry: "Manage data")
    }

    func testTripItHelpAndJSONReviewWithoutSaving() throws {
        let json = #"""
        {"Trips":[
          {"TripData":{"id":"old","display_name":"A weekend in Berlin","primary_location":"Berlin, DE","start_date":"2022-07-16","end_date":"2022-07-17"}},
          {"TripData":{"id":"new","display_name":"Japan by rail","primary_location":"Tokyo, JP","start_date":"2090-03-02","end_date":"2090-03-06"}}
        ]}
        """#
        let server = try LoopbackFileServer(fileName: "history.json", contentType: "application/json", body: Data(json.utf8))
        let port = try server.start()
        defer { server.stop() }
        let app = launch()
        defer { app.terminate() }
        NativeNavigation.tab("Atlas", in: app).tap()
        NativeNavigation.usable(app.buttons["atlas.recordButton"])
        app.buttons["atlas.recordButton"].tap()
        XCTAssertTrue(app.navigationBars["Record"].waitForExistence(timeout: 15))
        let provider = app.buttons["record.tripit"]
        revealImportControl(provider, in: app, towardsBottom: true)
        provider.tap()
        let request = app.descendants(matching: .any)["import.tripit.request"]
        XCTAssertTrue(request.waitForExistence(timeout: 10))
        capture("TripIt export instructions", app: app)
        // Only inspect the mail link. Never open Mail or ask a provider for live data in a test.
        let cancel = app.buttons["Cancel"].firstMatch
        NativeNavigation.usable(cancel)
        cancel.tap()
        XCTAssertTrue(request.waitForNonExistence(timeout: 10))
        let files = app.buttons["record.batchImport"]
        revealImportControl(files, in: app, towardsBottom: false)
        files.tap()
        reviewFixtureBatch("http://127.0.0.1:\(port)/history.json", in: app, entry: "TripIt")
    }

    private func reviewFixtureBatch(_ source: String, in app: XCUIApplication, entry: String) {
        XCTAssertTrue(app.navigationBars["Import files and URLs"].waitForExistence(timeout: 15))
        let addURL = app.buttons["batchImport.showURLPrompt"]
        NativeNavigation.usable(addURL)
        addURL.tap()
        // SwiftUI alerts do not forward the field identifier on every runtime; it owns one field.
        let input = app.alerts.textFields.firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()
        input.typeText(source)
        let addButton = app.alerts.buttons["Add"]
        NativeNavigation.usable(addButton)
        // iPadOS 27 can spend the first tap ending the field's keyboard focus.
        for _ in 0..<3 where app.alerts.firstMatch.exists {
            XCTAssertTrue(addButton.isEnabled, "A valid URL must enable Add")
            addButton.tap()
            _ = app.alerts.firstMatch.waitForNonExistence(timeout: 3)
        }
        assertSourceCount("1", in: app, context: "after adding the file from \(entry)")

        let review = app.buttons["batchImport.start"]
        revealImportControl(review, in: app, towardsBottom: true)
        XCTAssertTrue(review.isEnabled)
        review.tap()
        let confirm = app.buttons["import.review.confirm"]
        let opened = confirm.waitForExistence(timeout: 45)
        if !opened {
            capture("Batch CSV review did not open from \(entry)", app: app)
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "Batch CSV review hierarchy from \(entry)"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
        }
        XCTAssertEqual(app.state, .runningForeground, "Opening the file review must not terminate Mapsake")
        XCTAssertTrue(opened, "The combined review must list the file's places before anything is written")
        if entry == "TripIt" {
            let trips = app.buttons["import.tripit.itineraries"]
            NativeNavigation.usable(trips)
            trips.tap()
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Japan by rail")).firstMatch.waitForExistence(timeout: 8))
            capture("TripIt itinerary preview", app: app)
        } else {
            capture("Batch CSV review from \(entry)", app: app)
        }

        let cancel = app.buttons["import.review.cancel"]
        NativeNavigation.usable(cancel)
        cancel.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 15))
        XCTAssertTrue(app.navigationBars["Import files and URLs"].waitForExistence(timeout: 15))
        // Closing the review returns to the same prepared source without importing it. The
        // list stays scrolled to Review sources, which is enabled only while a source remains.
        NativeNavigation.usable(review)
        XCTAssertTrue(review.isEnabled, "Closing the review must keep the prepared source \(entry)")
        capture("Batch source kept after closing review from \(entry)", app: app)
    }

    private func assertSourceCount(_ expected: String, in app: XCUIApplication, context: String) {
        let count = app.staticTexts["batchImport.sourceCount"]
        let matched = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            count.exists && count.label == expected
        }, object: nil)
        guard XCTWaiter.wait(for: [matched], timeout: 10) == .completed else {
            capture("Unexpected batch source count \(context)", app: app)
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "Batch source hierarchy \(context)"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            XCTFail("Expected \(expected) batch source(s) \(context); found \(count.exists ? count.label : "none")")
            return
        }
    }

    func testToolsRepeatedPresentationAndDismissal() {
        let app = launch()
        defer { app.terminate() }
        NativeNavigation.tab("Profile", in: app).tap()
        NativeNavigation.usable(app.buttons["profile.tools"])
        assertWarningDoesNotCoverToolbar(in: app)
        app.buttons["profile.tools"].tap()
        for _ in 0..<2 {
            for (tool, marker, title) in [("flight-distance-calculator", "tools.flightDistance", "Flight Distance"),
                                          ("map-radius-calculator", "tools.radius.map", "Map Radius")] {
                let row = app.buttons["tools.\(tool)"]
                NativeNavigation.usable(row)
                row.tap()
                XCTAssertTrue(app.descendants(matching: .any)[marker].firstMatch.waitForExistence(timeout: 15))
                // Nested iPad sheets expose the covered hub's Done before this tool's.
                // Scope to the active navigation bar, not the first matching label.
                let done = app.navigationBars[title].buttons["Done"]
                NativeNavigation.usable(done)
                capture("Active \(title) tool", app: app)
                done.tap()
                NativeNavigation.usable(row)
                XCTAssertEqual(app.state, .runningForeground)
            }
        }
        app.navigationBars["Tools"].buttons["Done"].tap()
        NativeNavigation.usable(app.buttons["profile.edit"])
        NativeNavigation.tab("Atlas", in: app).tap()
        NativeNavigation.usable(app.buttons["atlas.recordButton"])
        app.buttons["atlas.recordButton"].tap()
        let assistant = app.buttons["record.assistant"]
        NativeNavigation.usable(assistant)
        assistant.tap()
        let assistantBar = app.navigationBars["Record with Apple Intelligence"]
        XCTAssertTrue(assistantBar.waitForExistence(timeout: 15))
        XCTAssertTrue(app.descendants(matching: .any)["record.assistant.input"].firstMatch.exists)
        XCTAssertTrue(app.buttons["record.assistant.microphone"].exists)
        capture("Record assistant shipping availability and composer", app: app)
        NativeNavigation.usable(assistantBar.buttons["Close"])
        assistantBar.buttons["Close"].tap()
        XCTAssertTrue(app.navigationBars["Record"].waitForExistence(timeout: 10))
        // Next trips sits beside Describe as a direct toolbar control on every layout.
        NativeNavigation.usable(app.buttons["record.tripPlans"])
        capture("Record toolbar with Next trips", app: app)
        let yandex = app.buttons["record.yandex"]
        #if targetEnvironment(macCatalyst)
        revealImportControl(yandex, in: app, towardsBottom: true)
        #else
        for _ in 0..<10 where !yandex.isHittable { app.swipeUp() }
        #endif
        NativeNavigation.usable(yandex)
        yandex.tap()
        let yandexBar = app.navigationBars["Yandex Disk"]
        XCTAssertTrue(yandexBar.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["record.yandex.connect"].exists)
        capture("Yandex shipping connection and permissions", app: app)
        yandexBar.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Record"].waitForExistence(timeout: 10))
        app.navigationBars["Record"].buttons["Done"].tap()
    }

    func testColdLaunchResponsiveness() {
        let app = launch()
        NativeNavigation.tab("Profile", in: app).tap()
        NativeNavigation.usable(app.buttons["profile.edit"])
        app.terminate()
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)], options: options) {
            app.launch()
            waitForLaunch(in: app)
            NativeNavigation.usable(app.buttons["profile.edit"])
            app.terminate()
        }
        // Metrics are retained per device/OS in xcresult, never compared to iPhone timings.
    }

    func testMacKeyboardDestinationsAndFileReview() throws {
        #if targetEnvironment(macCatalyst)
        let app = launch()
        defer { app.terminate() }
        for (index, title) in NativeNavigation.titles.enumerated() {
            app.typeKey(String(index + 1), modifierFlags: .command)
            assertDestination(title, in: app)
        }
        XCTAssertTrue(app.menuItems["Review travel files…"].exists)
        XCTAssertTrue(app.menuItems["Review travel files…"].isEnabled)
        app.typeKey("o", modifierFlags: .command)
        // The File command stages selected documents before opening review.
        // Cancelling the native picker must return to the unchanged Profile.
        let cancel = cancelButton(in: app)
        NativeNavigation.usable(cancel)
        capture("Mac keyboard opens the native file picker", app: app)
        cancel.tap()
        NativeNavigation.usable(app.buttons["profile.edit"])
        XCTAssertFalse(app.buttons["batchImport.start"].exists)
        capture("Mac file picker cancellation returns to Profile", app: app)
        exerciseMacGoalsAndControlsPersist(in: app)
        #else
        throw XCTSkip("Native Mac keyboard contract")
        #endif
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-labs.movement", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if let theme = ProcessInfo.processInfo.environment["MAPSAKE_TEST_THEME"],
           ["light", "dark"].contains(theme) {
            app.launchArguments += ["-theme.mode", theme]
        }
        app.launch()
        NativeNavigation.exploreIfNeeded(in: app)
        waitForLaunch(in: app)
        return app
    }

    private func waitForLaunch(in app: XCUIApplication) {
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch
            .waitForNonExistence(timeout: 30), "Do not count controls behind the splash as usable UI")
        // Reusing the disposable account across real builds exercises upgrades.
        // Close the actual release notes through their UI, without seeding defaults.
        let releaseNotes = app.buttons["whatsNew.continue"]
        if releaseNotes.exists {
            NativeNavigation.usable(releaseNotes)
            releaseNotes.tap()
            XCTAssertTrue(releaseNotes.waitForNonExistence(timeout: 10))
        }
    }

    private func assertDestination(_ title: String, in app: XCUIApplication) {
        switch title {
        case "Atlas": NativeNavigation.usable(app.buttons["atlas.search"])
        case "Profile": NativeNavigation.usable(app.buttons["profile.edit"])
        case "Passport": NativeNavigation.usable(app.buttons["passport.stamps"])
        case "Achievements":
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 15))
            // Existing marks in the disposable account can unlock achievements.
            // Close the real celebration before judging the next destination.
            let sharing = app.buttons["Share these"].firstMatch
            if sharing.waitForExistence(timeout: 3) {
                let done = app.buttons["Done"].firstMatch
                NativeNavigation.usable(done); done.tap()
                XCTAssertTrue(sharing.waitForNonExistence(timeout: 10))
            }
        default:
            let appeared = app.navigationBars[title].waitForExistence(timeout: 15)
            if !appeared {
                capture("Missing \(title) destination", app: app)
                let hierarchy = XCTAttachment(string: app.debugDescription)
                hierarchy.name = "Missing \(title) destination hierarchy"
                hierarchy.lifetime = .keepAlways
                add(hierarchy)
            }
            XCTAssertTrue(appeared)
        }
    }

    private func exerciseProfileMenu(in app: XCUIApplication) {
        let more = NativeNavigation.profileMore(in: app)
        NativeNavigation.usable(more)
        more.tap()
        #if targetEnvironment(macCatalyst)
        let nativePublicLink = app.menuItems["Public link"].firstMatch
        let publicLink = nativePublicLink.waitForExistence(timeout: 2)
            ? nativePublicLink : app.buttons["Public link"].firstMatch
        #else
        let publicLink = app.buttons["Public link"].firstMatch
        #endif
        XCTAssertTrue(publicLink.waitForExistence(timeout: 10))
        capture("Profile More exposes both actions", app: app)
        NativeNavigation.profileSettings(in: app).tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        app.navigationBars["Settings"].buttons["Done"].tap()
        NativeNavigation.usable(more)
        more.tap()
        NativeNavigation.usable(publicLink)
        publicLink.tap()
        XCTAssertTrue(app.navigationBars["Public link"].waitForExistence(timeout: 10))
        capture("Profile menu opens Public link without publishing", app: app)
        app.navigationBars["Public link"].buttons["Done"].tap()
        NativeNavigation.usable(app.buttons["profile.edit"])
    }

    private func replaceName(_ value: String, in app: XCUIApplication) {
        let field = app.textFields["Your name"]
        NativeNavigation.usable(field)
        // A center tap can place the caret in the old name instead of at its end.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        let current = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        field.typeText(value)
        XCTAssertEqual(field.value as? String, value, "Replace the complete fixture name before testing persistence")
    }

    private func revealImportControl(_ control: XCUIElement, in app: XCUIApplication,
                                     towardsBottom: Bool) {
        // Form rows are virtualized below the fold on smaller windows. The import
        // action follows template options; it is not initially visible on iPhone.
        let list = contentList(in: app)
        func isVisible() -> Bool {
            guard control.exists, control.isHittable else { return false }
            #if targetEnvironment(macCatalyst)
            // Catalyst can report a scrolled-off row as hittable, with its center
            // behind the sheet's navigation bar. Require a visible click point.
            let frame = control.frame
            return !frame.isEmpty && frame.midY >= list.frame.minY + 64
                && frame.midY <= list.frame.maxY - 12
            #else
            return true
            #endif
        }
        for _ in 0..<18 where !isVisible() {
            #if targetEnvironment(macCatalyst)
            // A touch-style fling overshoots the Import row in a short Mac sheet.
            // Use small wheel movements and reverse if the target moved above us.
            let above = control.exists && !control.frame.isEmpty
                && control.frame.midY < list.frame.minY + 64
            list.scroll(byDeltaX: 0, deltaY: above || !towardsBottom ? 140 : -140)
            #else
            // Explicit points stay within the active list, even if the collection's
            // geometric center falls on non-interactive section spacing.
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: towardsBottom ? 0.8 : 0.3))
            let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: towardsBottom ? 0.3 : 0.8))
            start.press(forDuration: 0.05, thenDragTo: end)
            #endif
        }
        XCTAssertTrue(isVisible(), "The control must be visible inside the active form")
        NativeNavigation.usable(control)
    }

    private func contentList(in app: XCUIApplication) -> XCUIElement {
        #if targetEnvironment(macCatalyst)
        // The native sidebar remains first in the hierarchy behind a modal form.
        return app.sheets.collectionViews.firstMatch
        #else
        // The active popover follows the underlying content in the hierarchy. A dismissing
        // file picker briefly leaves its own list last (13-inch iPad, dark, 1.20.0 build 153),
        // so take the last list only once the count has held for a full second.
        var count = app.collectionViews.count, stableSince = Date()
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, Date().timeIntervalSince(stableSince) < 1 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            let current = app.collectionViews.count
            if current != count { count = current; stableSince = Date() }
        }
        return count > 0 ? app.collectionViews.element(boundBy: count - 1) : app.collectionViews.firstMatch
        #endif
    }

    private func cancelButton(in app: XCUIApplication) -> XCUIElement {
        #if targetEnvironment(macCatalyst)
        return app.windows.buttons["Cancel"].firstMatch
        #else
        return app.buttons["Cancel"].firstMatch
        #endif
    }

    private func assertWarningDoesNotCoverToolbar(in app: XCUIApplication) {
        // Sidebar collapse can remove a navigation bar between enumerating live
        // index queries and reading their frames. Compare one coherent snapshot
        // so every visible toolbar is checked without resolving stale indexes.
        guard let snapshot = try? app.snapshot() else {
            XCTFail("Could not capture toolbar geometry"); return
        }
        var pending: [any XCUIElementSnapshot] = [snapshot]
        var elements: [any XCUIElementSnapshot] = []
        while let element = pending.popLast() {
            elements.append(element)
            pending.append(contentsOf: element.children)
        }
        let warnings = elements.filter {
            $0.elementType == .button && ["syncWarning.openDetails", "syncWarning.dismiss"].contains($0.identifier)
        }
        let toolbars = elements.filter { $0.elementType == .navigationBar && !$0.frame.isEmpty }
        let tabs = elements.filter {
            $0.elementType == .button && NativeNavigation.titles.contains($0.label) && !$0.frame.isEmpty
        }
        for warning in warnings {
            for toolbar in toolbars {
                XCTAssertFalse(warning.frame.intersects(toolbar.frame),
                               "The sync warning must not intercept any tab's toolbar actions")
            }
            for tab in tabs {
                XCTAssertFalse(warning.frame.intersects(tab.frame),
                               "The warning must not cover the native tab strip either")
            }
        }
    }

    private func setWideLayout(_ wide: Bool, app: XCUIApplication) {
        #if targetEnvironment(macCatalyst)
        let window = app.windows.firstMatch
        let before = window.frame
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
        let width: CGFloat = wide ? 1150 : 800
        let target = corner.withOffset(CGVector(dx: width - before.width, dy: 0))
        corner.click(forDuration: 0.2, thenDragTo: target)
        let resized = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            abs(window.frame.width - width) < 40
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [resized], timeout: 10), .completed,
                       "The native Mac window must actually resize before judging its layout")
        #else
        XCUIDevice.shared.orientation = wide ? .landscapeLeft : .portrait
        let rotated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = app.windows.firstMatch.frame
            return !frame.isEmpty && (wide ? frame.width > frame.height : frame.height > frame.width)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [rotated], timeout: 10), .completed,
                       "Orientation requests must actually change the visible window layout")
        #endif
    }

    private func resetOrientation() {
        #if !targetEnvironment(macCatalyst)
        XCUIDevice.shared.orientation = .portrait
        #endif
    }

    private func capture(_ name: String, app: XCUIApplication) {
        // App-only snapshots can retain a portrait crop after iPadOS 27 rotation.
        // Preserve the entire display so clipping/safe-area issues remain visible.
        #if targetEnvironment(macCatalyst)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        #else
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        #endif
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    #if targetEnvironment(macCatalyst)
    private func exerciseMacGoalsAndControlsPersist(in app: XCUIApplication) {
        NativeNavigation.tab("Profile", in: app).tap()
        let goals = app.buttons["profile.goals"]
        for _ in 0..<10 where !goals.isHittable {
            (app.scrollViews.allElementsBoundByIndex.last ?? app.scrollViews.firstMatch)
                .scroll(byDeltaX: 0, deltaY: -180)
        }
        NativeNavigation.usable(goals); goals.tap()
        let create = app.buttons["goals.create"]
        // This signed-out account retains earlier synthetic goals. The footer
        // can move beyond twenty wheel events as those fixtures accumulate.
        for _ in 0..<60 where !create.isHittable {
            (app.scrollViews.allElementsBoundByIndex.last ?? app.scrollViews.firstMatch)
                .scroll(byDeltaX: 0, deltaY: -360)
        }
        NativeNavigation.usable(create); create.tap()
        let name = app.textFields["Give your goal a name"]
        NativeNavigation.usable(name); name.tap()
        let title = "Mac release goal " + String(UUID().uuidString.prefix(6))
        name.typeText(title)
        app.windows.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 15))
        capture("Native Mac saved travel goal", app: app)
        app.terminate(); app.launch(); waitForLaunch(in: app)
        NativeNavigation.tab("Profile", in: app).tap()
        NativeNavigation.profileSettings(in: app).tap()
        let customize = app.buttons["settings.category.customize"]
        NativeNavigation.usable(customize); customize.tap()
        let controls = app.buttons["settings.controls"]
        revealImportControl(controls, in: app, towardsBottom: true)
        controls.tap()
        let toggle = app.switches["settings.controls.lenses"]
        NativeNavigation.usable(toggle)
        if toggle.value as? String == "1" {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
            let off = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "0"), object: toggle)
            XCTAssertEqual(XCTWaiter.wait(for: [off], timeout: 10), .completed)
        }
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [on], timeout: 10), .completed)
        capture("Native Mac Atlas controls", app: app)
        let criteria = app.buttons["settings.controls.ratingCriteria"]
        revealImportControl(criteria, in: app, towardsBottom: true)
        criteria.tap()
        XCTAssertTrue(app.navigationBars["Rating criteria"].waitForExistence(timeout: 15))
        capture("Native Mac rating sections", app: app)
        let atmosphere = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Atmosphere")).firstMatch
        NativeNavigation.usable(atmosphere); atmosphere.tap()
        XCTAssertTrue(app.navigationBars["Edit criterion"].waitForExistence(timeout: 15))
        capture("Native Mac criterion editor", app: app)
        app.windows.buttons["Done"].firstMatch.tap()
        app.buttons["rating.criteria.save"].tap()
        app.terminate(); app.launch(); waitForLaunch(in: app)
        // A cold Mac window can consume the first sidebar click for activation.
        // Use the shipping native destination shortcut, as verified by the core keyboard test.
        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(app.buttons["atlas.lens.visited"].waitForExistence(timeout: 15))
        capture("Native Mac lens controls after relaunch", app: app)
    }
    #endif

}

/// Serves one in-memory file over loopback HTTP so a UI test can drive the shipping web-source
/// import without network access, Files pickers or a separately started fixture server.
/// The runner is unsandboxed on Simulator and Mac; the app already has the network client entitlement.
nonisolated final class LoopbackFileServer: @unchecked Sendable {
    private let listener: NWListener
    private let response: Data
    private let queue = DispatchQueue(label: "mapsake.uitests.loopback")
    private let lock = NSLock()
    private var readyPort: UInt16?
    private var startError: NWError?

    init(fileName: String, contentType: String, body: Data) throws {
        var header = "HTTP/1.1 200 OK\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Disposition: attachment; filename=\"\(fileName)\"\r\n"
        header += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        response = Data(header.utf8) + body
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    /// Starts listening and returns the bound loopback port.
    func start(timeout: TimeInterval = 10) throws -> UInt16 {
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                lock.lock(); readyPort = listener.port?.rawValue; lock.unlock()
                ready.signal()
            case .failed(let error):
                lock.lock(); startError = error; lock.unlock()
                ready.signal()
            default:
                break
            }
        }
        listener.newConnectionHandler = { [response, queue] connection in
            connection.start(queue: queue)
            // Any request receives the file. The importer issues a single GET.
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in
                connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + timeout) == .success else {
            throw LoopbackFileServerError.timedOut
        }
        lock.lock(); defer { lock.unlock() }
        if let startError { throw startError }
        guard let readyPort, readyPort > 0 else { throw LoopbackFileServerError.noPort }
        return readyPort
    }

    func stop() {
        listener.cancel()
    }
}

nonisolated enum LoopbackFileServerError: Error {
    case timedOut
    case noPort
}
