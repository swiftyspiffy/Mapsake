//
//  LocalizationRenderUITests.swift
//  MapsakeUITests
//
//  Launches the actual Atlas in every supported language. The benchmark fixture keeps the screen
//  deterministic while this test catches missing resources, launch crashes, placeholder leaks,
//  and empty accessible screens. Kept screenshots provide clipping and layout review.
//

import XCTest

final class LocalizationRenderUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testAtlasRendersInAllSupportedLanguages() {
        let locales = [
            ("en", "en_US"), ("de", "de_DE"), ("es", "es_ES"), ("fr", "fr_FR"),
            ("it", "it_IT"), ("ja", "ja_JP"), ("ko", "ko_KR"), ("pt", "pt_BR"),
            ("ru", "ru_RU"), ("uk", "uk_UA"), ("zh-Hans", "zh_Hans_CN"),
            ("fi", "fi_FI"), ("bg", "bg_BG"),
        ]
        // Existing catalog values, not English-only selectors for a multilingual sweep.
        let doneLabels = ["en": "Done", "de": "Fertig", "es": "Listo", "fr": "Terminé",
                          "it": "Fatto", "ja": "完了", "ko": "완료", "pt": "Concluído",
                          "ru": "Готово", "uk": "Готово", "zh-Hans": "完成",
                          "fi": "Valmis", "bg": "Готово"]

        for (language, locale) in locales {
            let app = XCUIApplication()
            var languageArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", locale]
            languageArguments += ["-wiki.asked", "1", "-oec.asked", "1", "-weather.asked", "1"]
            // Keep the positive-moment rating popup out of this rendering/celebration sweep.
            languageArguments += ["-review.lastRequestAt", String(Date().timeIntervalSince1970)]
            #if targetEnvironment(simulator)
            // Reproduce the modal that previously made this sweep capture a celebration
            // repeatedly instead of the requested tab. Never seed this on a user's device.
            languageArguments += ["-achievement.seen.initialized", "YES", "-achievement.seen", "()"]
            #endif
            BenchUI.launch(
                app,
                scenario: "localization.render.\(language)@\(BenchUI.fixtureTier)",
                timeout: 120,
                additionalArguments: languageArguments)

            for (tab, name) in ["Atlas", "Passport", "Achievements", "Friends", "Profile"].enumerated() {
                let tabBar = app.tabBars.firstMatch
                XCTAssertTrue(tabBar.waitForExistence(timeout: 10), "\(language): tab bar missing")
                let button = tabBar.buttons.element(boundBy: tab)
                XCTAssertTrue(button.exists)
                if tab > 0 {
                    NativeNavigation.usable(button)
                    XCTAssertTrue(button.isHittable, "\(language): \(name) is obscured before selection")
                    button.tap()
                    Thread.sleep(forTimeInterval: 0.6)
                }
                if tab == 2 {
                    let done = app.buttons[doneLabels[language]!].firstMatch
                    let appeared = done.waitForExistence(timeout: 5)
                    #if targetEnvironment(simulator)
                    XCTAssertTrue(appeared, "\(language): celebration fixture did not appear")
                    #endif
                    if appeared {
                        done.tap()
                        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
                    }
                }
                NativeNavigation.usable(button)
                XCTAssertTrue(button.isHittable, "\(language): \(name) is obscured by another screen")
                XCTAssertTrue(button.isSelected, "\(language): \(name) did not become the selected tab")
                let screenshot = XCTAttachment(screenshot: app.screenshot())
                screenshot.name = "\(name)-\(language)"
                screenshot.lifetime = .keepAlways
                add(screenshot)

                let descendants = app.descendants(matching: .any)
                XCTAssertTrue(
                    app.staticTexts.firstMatch.exists || app.buttons.firstMatch.exists,
                    "\(language) rendered no accessible content in \(name)")
                XCTAssertEqual(
                    descendants.matching(NSPredicate(
                        format: "label CONTAINS %@ OR label CONTAINS %@", "{{PH_", "<ph"
                    )).count,
                    0,
                    "\(language) leaked placeholder text in \(name)")
            }
            let inventory = app.buttons["profile.inventory.country"]
            for _ in 0..<10 where !inventory.exists || !inventory.isHittable { app.swipeUp() }
            XCTAssertTrue(inventory.isHittable, "\(language): inventory unavailable")
            inventory.tap()
            let settings = app.buttons["places.countSettings"]
            XCTAssertTrue(settings.waitForExistence(timeout: 10) && settings.isHittable)
            let summary = app.staticTexts["places.countrySummary"]
            XCTAssertTrue(summary.exists && !summary.label.contains("%lld"))
            let inventoryShot = XCTAttachment(screenshot: app.screenshot())
            inventoryShot.name = "Countries-and-Territories-\(language)"
            inventoryShot.lifetime = .keepAlways
            add(inventoryShot)
            settings.tap()
            XCTAssertTrue(app.buttons["countryCount.includeTerritories"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["countryCount.excludeTerritories"].isHittable)
            let settingsShot = XCTAttachment(screenshot: app.screenshot())
            settingsShot.name = "Territory-count-settings-\(language)"
            settingsShot.lifetime = .keepAlways
            add(settingsShot)
            app.terminate()
        }
    }
}
