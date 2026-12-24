//
//  RecordBench.swift
//  MapsakeUITests
//
//  Record sheet open cost: repeatedly present + dismiss the Record sheet from the Atlas top-right
//  button. Each presentation builds the mark tree + the import source list under the sheet's "record"
//  frame context, so this captures the sheet-open hitch that plain scrolling misses. The Record button
//  is addressed by accessibility identifier (atlas.recordButton), never by its localized label.
//

import XCTest

final class RecordBench: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func test_record_open() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "record.open@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)   // pre-gesture snapshot: launch hitches subtract out

        let recordButton = app.buttons["atlas.recordButton"]
        guard recordButton.waitForExistence(timeout: 15) else {
            BenchUI.flush(app)
            app.terminate()
            throw XCTSkip("record button not found (expected atlas.recordButton on the Atlas top-right)")
        }

        let window = app.windows.firstMatch
        // Open + dismiss the Record sheet five times; each open builds the mark tree + import list.
        for _ in 0..<5 {
            if recordButton.isHittable { recordButton.tap() }
            Thread.sleep(forTimeInterval: 1.0)   // let the Record sheet present + settle
            // Dismiss by dragging down from the sheet's top (grabber) to the bottom of the window.
            let top = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06))
            let bottom = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
            top.press(forDuration: 0.1, thenDragTo: bottom)
            Thread.sleep(forTimeInterval: 0.6)   // let the dismissal settle before the next open
        }

        BenchUI.flush(app)
        app.terminate()
    }
}
