//
//  LensSwitchBench.swift
//  MapsakeUITests
//
//  Lens switching: tap through the Atlas lens picker (visited / lived / next / combined) while the
//  app's "atlas" frame context records hitches. Each lens change updates every marked-country fill,
//  so this isolates switching behavior from the pan/zoom cost AtlasBench covers. Lens options are
//  addressed by accessibility identifier (atlas.lens.*), never by their localized labels.
//

import XCTest

final class LensSwitchBench: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func test_atlas_lensSwitch() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "atlas.lensSwitch@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)   // pre-gesture snapshot: launch hitches subtract out

        // The four lens options are distinct buttons tagged by lens raw value in AtlasLensPicker.
        // The app starts on Combined. Begin with Visited so the first tap is never a no-op; every
        // subsequent target differs from the previous one without relying on XCUITest's unreliable
        // `isSelected` bridge for custom SwiftUI button traits.
        let lensIDs = ["atlas.lens.visited", "atlas.lens.lived", "atlas.lens.next", "atlas.lens.combined"]
        guard app.buttons["atlas.lens.visited"].waitForExistence(timeout: 15) else {
            BenchUI.flush(app)
            app.terminate()
            throw XCTSkip("atlas lens picker not found (expected atlas.lens.* identifiers on AtlasLensPicker)")
        }

        // One full cycle per repetition. The runner repeats this entire pre/post journey three
        // times, yielding a real distribution without conflating sample size with workload size.
        for id in lensIDs {
            let button = app.buttons[id]
            if button.exists {
                BenchUI.tapAndWaitForAtlasRender(button, in: app)
            }
        }

        BenchUI.flush(app)
        app.terminate()
    }
}
