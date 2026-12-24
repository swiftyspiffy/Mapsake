import XCTest

/// Actual native UI with disposable Simulator fixtures. Attachments are marketing source
/// captures, not painted-over UI; retain light/dark evidence alongside published dark images.
final class AcquisitionScreenshotUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private let copy: [String: [String: String]] = [
        "ja": ["Atlas": "地理旅行ガイド", "Passport": "パスポート", "Achievements": "実績", "Explore photos": "写真の閲覧", "Photo Explorer": "写真閲覧", "Done": "完了", "Continue": "続ける", "Europe": "ヨーロッパ", "World": "世界", "Map Area": "地図の範囲", "Search the Map": "地図を検索"],
        "ko": ["Atlas": "지리 여행 가이드", "Passport": "여권", "Achievements": "업적", "Explore photos": "사진 보기", "Photo Explorer": "사진 탐색기", "Done": "완료", "Continue": "계속", "Europe": "유럽", "World": "세계", "Map Area": "지도 영역", "Search the Map": "지도 검색"],
        "pt": ["Atlas": "Atlas", "Passport": "Passaporte", "Achievements": "Conquistas", "Explore photos": "Explorar fotos", "Photo Explorer": "Explorador de fotos", "Done": "Concluído", "Continue": "Continuar", "Europe": "Europa", "World": "Mundo", "Map Area": "Área do mapa", "Search the Map": "Pesquisar no mapa"],
        "uk": ["Atlas": "Географічний атлас", "Passport": "Паспорт", "Achievements": "Досягнення", "Explore photos": "Перегляд фотографій", "Photo Explorer": "Перегляд фотографій", "Done": "Готово", "Continue": "Продовжити", "Europe": "Європа", "World": "Світ", "Map Area": "Область карти", "Search the Map": "Пошук на карті"],
        "zh-Hans": ["Atlas": "地理旅行指南", "Passport": "护照", "Achievements": "成就", "Explore photos": "浏览照片", "Photo Explorer": "照片浏览", "Done": "完成", "Continue": "继续", "Europe": "欧洲", "World": "世界", "Map Area": "地图区域", "Search the Map": "搜索地图"],
        "en": ["Atlas": "Atlas", "Passport": "Passport", "Achievements": "Achievements", "Explore photos": "Explore photos", "Photo Explorer": "Photo Explorer", "Done": "Done", "Continue": "Continue", "Europe": "Europe", "World": "World", "Map Area": "Map Area", "Search the Map": "Search the Map"],
        "de": ["Atlas": "Atlas", "Passport": "Pass", "Achievements": "Erfolge", "Explore photos": "Fotos entdecken", "Photo Explorer": "Foto-Explorer", "Done": "Fertig", "Continue": "Weiter", "Europe": "Europa", "World": "Welt", "Map Area": "Kartenbereich", "Search the Map": "Karte durchsuchen"],
        "es": ["Atlas": "Atlas", "Passport": "Pasaporte", "Achievements": "Logros", "Explore photos": "Explorar fotos", "Photo Explorer": "Explorador de fotos", "Done": "Listo", "Continue": "Continuar", "Europe": "Europa", "World": "Mundo", "Map Area": "Área del mapa", "Search the Map": "Buscar en el mapa"],
        "fr": ["Atlas": "Atlas", "Passport": "Passeport", "Achievements": "Succès", "Explore photos": "Explorer les photos", "Photo Explorer": "Explorateur de photos", "Done": "Terminé", "Continue": "Continuer", "Europe": "Europe", "World": "Monde", "Map Area": "Zone de la carte", "Search the Map": "Rechercher sur la carte"],
        "it": ["Atlas": "Atlante", "Passport": "Passaporto", "Achievements": "Obiettivi", "Explore photos": "Esplora le foto", "Photo Explorer": "Esplora foto", "Done": "Fatto", "Continue": "Continua", "Europe": "Europa", "World": "Mondo", "Map Area": "Area della mappa", "Search the Map": "Cerca nella mappa"],
        "ru": ["Atlas": "Географический атлас", "Passport": "Паспорт", "Achievements": "Достижения", "Explore photos": "Просмотр фотографий", "Photo Explorer": "Просмотр фотографий", "Done": "Готово", "Continue": "Продолжить", "Europe": "Европа", "World": "Мир", "Map Area": "Область карты", "Search the Map": "Поиск на карте"],
    ]

    func testLocalizedAcquisitionScreens() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Acquisition fixtures are Simulator-only")
        #else
        let languages = (ProcessInfo.processInfo.environment["MAPSAKE_CAPTURE_LANGS"] ?? "en,de,es,fr,it,ru").split(separator: ",").map(String.init)
        let themes = (ProcessInfo.processInfo.environment["MAPSAKE_CAPTURE_THEMES"] ?? "dark,light").split(separator: ",").map(String.init)
        let passportOnly = ProcessInfo.processInfo.environment["MAPSAKE_CAPTURE_PASSPORT_ONLY"] == "1"
        let leadOnly = ProcessInfo.processInfo.environment["MAPSAKE_CAPTURE_LEAD_ONLY"] == "1"
        for language in languages {
            let labels = try XCTUnwrap(copy[language])
            for theme in themes {
                XCUIDevice.shared.orientation = .portrait
                let app = XCUIApplication()
                BenchUI.launch(app, scenario: "app-preview", timeout: 180,
                    additionalArguments: ["-AppleLanguages", "(\(language))", "-AppleLocale", language,
                        "-theme.mode", theme, "-wiki.asked", "1", "-oec.asked", "1", "-weather.asked", "1"],
                    waitForAtlas: false, releaseNotesTimeout: 0)
                let proceed = app.buttons[labels["Continue"]!]
                if proceed.waitForExistence(timeout: 8) { proceed.tap() }
                XCTAssertTrue(app.staticTexts["bench.atlasReady"].waitForExistence(timeout: 180))
                BenchUI.assertAtlasHasRenderedContent(app)
                keep(app, "atlas", language, theme)
                if !passportOnly && !leadOnly {
                    let filters = app.buttons["atlas.filters"]
                    NativeNavigation.usable(filters)
                    filters.tap()
                    NativeNavigation.atlasFilter("atlas.filter.photos", in: app).tap()
                    keep(app, "heatmap", language, theme)
                    filters.tap()
                    NativeNavigation.atlasFilter("atlas.filter.1", in: app).tap()
                }

                NativeNavigation.tab(labels["Passport"]!, in: app).tap()
                XCTAssertTrue(app.buttons["passport.region"].waitForExistence(timeout: 15))
                assertCaption(app, language: language, europe: false)
                keep(app, "passport", language, theme)
                if language == "it" || language == "fr" {
                    app.buttons["passport.region"].tap()
                    app.buttons[labels["Europe"]!].firstMatch.tap()
                    assertCaption(app, language: language, europe: true)
                    keep(app, "passport-europe", language, theme)
                    app.buttons["passport.region"].tap()
                    app.buttons[labels["World"]!].firstMatch.tap()
                }

                if passportOnly {
                    XCUIDevice.shared.orientation = .landscapeLeft
                    let rotated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                        let frame = app.windows.firstMatch.frame
                        return !frame.isEmpty && frame.width > frame.height
                    }, object: nil)
                    XCTAssertEqual(XCTWaiter.wait(for: [rotated], timeout: 10), .completed)
                    keep(app, "passport-landscape-overview", language, theme)
                    assertCaption(app, language: language, europe: false, ensureVisible: true)
                    keep(app, "passport-landscape", language, theme)
                    XCUIDevice.shared.orientation = .portrait
                    app.terminate()
                    continue
                }

                NativeNavigation.tab(labels["Achievements"]!, in: app).tap()
                let done = app.buttons[labels["Done"]!].firstMatch
                if done.waitForExistence(timeout: 4) { done.tap(); XCTAssertTrue(done.waitForNonExistence(timeout: 10)) }
                keep(app, "achievements", language, theme)

                if leadOnly { app.terminate(); continue }
                let profileNames = ["en": "Profile", "de": "Profil", "es": "Perfil", "fr": "Profil", "it": "Profilo", "ru": "Профиль", "ja": "プロフィール", "ko": "프로필", "pt": "Perfil", "uk": "Профіль", "zh-Hans": "个人资料"]
                NativeNavigation.tab(profileNames[language]!, in: app).tap()
                NativeNavigation.usable(app.buttons["profile.tools"])
                app.buttons["profile.tools"].tap()
                let explorer = app.buttons["tools.photo-explorer"]
                NativeNavigation.usable(explorer)
                explorer.tap()
                XCTAssertTrue(app.navigationBars[labels["Photo Explorer"]!].waitForExistence(timeout: 30))
                XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10))
                keep(app, "photo-explorer-overview", language, theme)
                app.buttons[labels["Map Area"]!].tap()
                XCTAssertTrue(app.navigationBars[labels["Search the Map"]!].waitForExistence(timeout: 20))
                keep(app, "photo-explorer", language, theme)
                app.terminate()
            }
        }
        #endif
    }

    private func assertCaption(_ app: XCUIApplication, language: String, europe: Bool, ensureVisible: Bool = false) {
        let suffix: String?
        switch language {
        case "it": suffix = europe ? "dell’Europa" : "del mondo"
        case "fr": suffix = europe ? "de l’Europe" : "du monde"
        case "en": suffix = "of the world"
        default: suffix = nil
        }
        guard let suffix else { return }
        let caption = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "%", suffix)).firstMatch
        XCTAssertTrue(caption.waitForExistence(timeout: 15), "Missing grammatical caption: \(language), \(suffix)")
        if ensureVisible {
            let list = app.scrollViews.firstMatch
            for _ in 0..<5 where !caption.isHittable {
                // Drag in the list gutter so the card's horizontal pager cannot consume it.
                let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.65))
                let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.15))
                start.press(forDuration: 0.05, thenDragTo: end)
            }
            if !caption.isHittable {
                let failure = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                failure.name = "landscape-caption-scroll-failure"
                failure.lifetime = .keepAlways
                add(failure)
            }
            XCTAssertTrue(caption.isHittable, "The caption must be visible in the rotated window")
        }
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "di il mondo", "de le monde")).count, 0)
    }

    private func keep(_ app: XCUIApplication, _ surface: String, _ language: String, _ theme: String) {
        Thread.sleep(forTimeInterval: 1)
        if surface == "passport-landscape" {
            XCTAssertGreaterThan(app.frame.width, app.frame.height, "The native window must actually rotate")
        }
        // The application screenshot API can crop using stale portrait bounds after rotation.
        // Capture the physical screen so landscape evidence includes the entire native window.
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "acquisition-\(language)-\(theme)-\(surface)"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
