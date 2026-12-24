import XCTest
import UIKit

/// 1.20.0 feedback: "The Lüdao airport (GNI) in Lüdao Township Taitung, also known as Green Island
/// is missing." Find it the way the tester described it and mark it, in the shipping Release app.
@MainActor final class Release1200UITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        #if !RELEASE_LAUNCH_TEST
        throw XCTSkip("Shipping Release airport lane")
        #elseif targetEnvironment(macCatalyst)
        guard ProcessInfo.processInfo.environment["MAPSAKE_DISPOSABLE_MAC_TEST_ACCOUNT"] == "1" else {
            throw XCTSkip("Dedicated signed-out Mac test account required")
        }
        #elseif !targetEnvironment(simulator)
        throw XCTSkip("Disposable simulator only")
        #endif
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    private func activate(_ item: XCUIElement) {
        NativeNavigation.usable(item)
        #if targetEnvironment(macCatalyst)
        item.click()
        #else
        item.tap()
        #endif
    }

    func testGreenIslandAirportIsFoundByItsEverydayNameAndMarkedVisited() throws {
        let app = XCUIApplication(), theme = ProcessInfo.processInfo.environment["MAPSAKE_TEST_THEME"] ?? "light"
        #if !targetEnvironment(macCatalyst)
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = theme == "light" ? .portrait : .landscapeLeft
        }
        defer { XCUIDevice.shared.orientation = .portrait }
        #endif
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-theme.mode", theme,
                               "-globe.autoRotate", "NO"]
        app.launch()
        defer { app.terminate() }
        NativeNavigation.exploreIfNeeded(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 45))
        if app.buttons["whatsNew.continue"].exists { activate(app.buttons["whatsNew.continue"]) }

        activate(app.buttons["atlas.search"])
        let field = app.searchFields["Search the Atlas"]
        NativeNavigation.usable(field); field.tap(); field.typeText("Green Island")
        let result = app.buttons["atlas.search.result.place:airport:GNI"]
        NativeNavigation.usable(result)
        XCTAssertTrue(result.label.contains("Lüdao Airport"), "Green Island finds Lüdao Airport: \(result.label)")
        XCTAssertTrue(result.label.contains("Taiwan"), "The result names its country: \(result.label)")
        capture(app, "Green Island search finds Lüdao Airport (\(theme))")
        activate(result)

        let visited = app.buttons["place.mark.visited"]
        XCTAssertTrue(visited.waitForExistence(timeout: 15))
        for _ in 0..<5 where !visited.isHittable { app.swipeUp() }
        activate(visited)
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in visited.isSelected }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 10), .completed, "Lüdao Airport is marked visited")
        capture(app, "Lüdao Airport marked visited (\(theme))")
    }
}
