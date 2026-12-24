import XCTest

#if targetEnvironment(macCatalyst)
import Darwin

final class NativeLanguageExpansionUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        #if !RELEASE_LAUNCH_TEST
        throw XCTSkip("Dedicated Release native lane only")
        #else
        guard ProcessInfo.processInfo.environment["MAPSAKE_DISPOSABLE_MAC_TEST_ACCOUNT"] == "1",
              getuid() == 502 else {
            throw XCTSkip("Requires the dedicated signed-out test account")
        }
        #endif
    }

    func testFinnishAndBulgarianNativeWindowsAndFilters() {
        for (language, locale, tabs, explore, skip, done, save, cancel) in [
            ("fi", "fi_FI", ["Kartasto", "Passi", "Saavutukset", "Ystävät", "Profiili"],
             "Tutustu ensin Mapsakeen", "Ohita", "Valmis", "Tallenna", "Peruuta"),
            ("bg", "bg_BG", ["Атлас", "Паспорт", "Постижения", "Приятели", "Профил"],
             "Първо разгледайте Mapsake", "Пропусни", "Готово", "Запазване", "Отказ"),
        ] {
            let app = XCUIApplication()
            defer { app.terminate() }
            app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", locale,
                "-theme.mode", ProcessInfo.processInfo.environment["MAPSAKE_TEST_THEME"] ?? "light"]
            app.launch()
            if app.buttons[explore].waitForExistence(timeout: 3) { app.buttons[explore].click() }
            if app.buttons[skip].waitForExistence(timeout: 2) { app.buttons[skip].click() }
            XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch
                .waitForNonExistence(timeout: 45))
            if app.buttons["whatsNew.continue"].exists { app.buttons["whatsNew.continue"].click() }

            NativeNavigation.tab(tabs[0], in: app).click()
            NativeNavigation.openAtlasFilters(in: app)
            let visited = NativeNavigation.atlasFilter("atlas.filter.lens.visited", in: app)
            XCTAssertTrue(visited.label.localizedCaseInsensitiveContains(language == "fi" ? "käyty" : "посетено"))
            visited.click()
            XCTAssertTrue(visited.isSelected)
            capture("\(language)-native-filters", app)
            NativeNavigation.atlasFilter("atlas.filter.lens.combined", in: app).click()
            NativeNavigation.closeAtlasFilters(in: app)
            XCTAssertTrue(app.staticTexts["atlas.summary.total"].label.contains("%"))

            for (index, title) in tabs.enumerated() {
                NativeNavigation.tab(title, in: app).click()
                if index == 2, app.buttons[done].waitForExistence(timeout: 3) {
                    app.buttons[done].click()
                }
                switch index {
                case 0: NativeNavigation.usable(app.buttons["atlas.search"])
                case 1: NativeNavigation.usable(app.buttons["passport.stamps"])
                case 4: NativeNavigation.usable(app.buttons["profile.edit"])
                default: XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 15))
                }
                XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(
                    format: "label CONTAINS %@ OR label CONTAINS %@", "MAPSAKE_ITEM_", "MAPSAKE_ARGUMENT_"
                )).count, 0)
                capture("\(language)-native-\(index)", app)
            }
            NativeNavigation.usable(app.buttons["profile.edit"])
            app.buttons["profile.edit"].click()
            XCTAssertTrue(app.buttons[save].firstMatch.waitForExistence(timeout: 10))
            NativeNavigation.usable(app.buttons[cancel].firstMatch)
            capture("\(language)-native-profile-editor", app)
            app.buttons[cancel].firstMatch.click()
            XCTAssertTrue(app.buttons["profile.edit"].waitForExistence(timeout: 10))
        }
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        let item = XCTAttachment(screenshot: app.screenshot())
        item.name = name; item.lifetime = .keepAlways; add(item)
    }
}
#endif
