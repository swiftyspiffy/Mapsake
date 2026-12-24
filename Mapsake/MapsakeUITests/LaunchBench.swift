//
//  LaunchBench.swift
//  MapsakeUITests
//
//  Cold-process launch: 6 terminate+relaunch cycles ("cold process on a warm system", which is
//  what a comparable baseline needs; true post-boot cold launch is a device-lane concern). The
//  first launch also seeds the fixture world, so bench/compare.py's fold step drops snapshot 0
//  and reports milestone medians across the remaining 5.
//

import XCTest

final class LaunchBench: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func test_launch_cold() {
        let app = XCUIApplication()
        for _ in 0..<6 {
            BenchUI.launch(app, scenario: "launch.cold@\(BenchUI.fixtureTier)")
            BenchUI.flush(app)
            app.terminate()
        }
    }
}
