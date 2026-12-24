import XCTest

final class LanguageExpansionUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        #if !targetEnvironment(simulator)
        throw XCTSkip("Language fixtures require a dedicated QA simulator")
        #endif
    }

    func testFinnishAndBulgarianRenderThroughNativeNavigationAndAtlasFilters() {
        let languages = [
            ("fi", "fi_FI", ["Kartasto", "Passi", "Saavutukset", "Ystävät", "Profiili"], "Valmis"),
            ("bg", "bg_BG", ["Атлас", "Паспорт", "Постижения", "Приятели", "Профил"], "Готово"),
        ]
        for (language, locale, tabs, doneTitle) in languages {
            XCTContext.runActivity(named: "Native \(language) interface") { _ in
                let app = XCUIApplication()
                defer { app.terminate() }
                BenchUI.launch(app, scenario: "localization.expansion.\(language)@small",
                    timeout: 120, additionalArguments: [
                        "-AppleLanguages", "(\(language))", "-AppleLocale", locale,
                        "-theme.mode", ProcessInfo.processInfo.environment["MAPSAKE_TEST_APPEARANCE"] ?? "light",
                        "-wiki.asked", "1", "-oec.asked", "1", "-weather.asked", "1",
                        "-review.lastRequestAt", String(Date().timeIntervalSince1970),
                        "-atlas.showLensSelector", "NO", "-globe.autoRotate", "NO",
                        "-achievement.seen.initialized", "YES", "-achievement.seen", "()",
                    ], fixtureTierOverride: "small", initialTab: "atlas")

                NativeNavigation.openAtlasFilters(in: app)
                let lens = NativeNavigation.atlasFilter("atlas.filter.lens.visited", in: app)
                XCTAssertTrue(lens.label.localizedCaseInsensitiveContains(language == "fi" ? "käyty" : "посетено"))
                lens.tap()
                XCTAssertTrue(lens.isSelected)
                capture("Filters-\(language)", app)
                NativeNavigation.atlasFilter("atlas.filter.lens.combined", in: app).tap()
                NativeNavigation.usable(NativeNavigation.atlasFilter("atlas.parks.toggle", in: app))
                capture("Information-views-\(language)", app)
                NativeNavigation.closeAtlasFilters(in: app)
                XCTAssertTrue(app.staticTexts["atlas.summary.total"].exists)
                XCTAssertTrue(app.staticTexts["atlas.summary.total"].label.contains("%"),
                              "The localized country summary must retain its percent sign")

                for (index, title) in tabs.enumerated() {
                    let button = NativeNavigation.tab(title, in: app)
                    if index > 0 { button.tap() }
                    if index == 2 {
                        let done = app.buttons[doneTitle].firstMatch
                        XCTAssertTrue(done.waitForExistence(timeout: 10), "The celebration must use \(language)")
                        done.tap()
                        XCTAssertTrue(done.waitForNonExistence(timeout: 10))
                    }
                    switch index {
                    case 0: NativeNavigation.usable(app.buttons["atlas.filters"])
                    case 1: NativeNavigation.usable(app.buttons["passport.stamps"])
                    case 4: NativeNavigation.usable(app.buttons["profile.edit"])
                    default: XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10),
                                           "\(language): \(title) did not become visible")
                    }
                    XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(
                        format: "label CONTAINS %@ OR label CONTAINS %@ OR label CONTAINS %@ OR label CONTAINS %@",
                        "{{PH_", "<ph", "MAPSAKE_ITEM_", "MAPSAKE_ARGUMENT_"
                    )).count, 0, "Translation metadata must not appear in the interface")
                    capture("\(index)-\(language)", app)
                }
                NativeNavigation.usable(app.buttons["profile.edit"])
                app.buttons["profile.edit"].tap()
                let save = app.buttons[language == "fi" ? "Tallenna" : "Запазване"].firstMatch
                XCTAssertTrue(save.waitForExistence(timeout: 10))
                capture("Profile-editor-\(language)", app)
                let cancel = app.buttons[language == "fi" ? "Peruuta" : "Отказ"].firstMatch
                NativeNavigation.usable(cancel)
                cancel.tap()
                XCTAssertTrue(app.buttons["profile.edit"].waitForExistence(timeout: 10))
            }
        }
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
