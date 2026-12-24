import XCTest

/// The disposable TV receives a copy of the store produced by the phone's real-file UI
/// journey. This checks synced-record consumption, separately from physical iCloud delivery.
@MainActor final class TVImportedRoutesTests: TVRemoteTestCase {
    func testDownloadedGPXPathIsReadableWithoutMutationControls() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MAPSAKE_TV_GPX_FIXTURE"] == "1",
                          "Requires the real-file store on a disposable TV simulator")
        for theme in ["light", "dark"] {
            let app = launch(tab: "explore", theme: theme)
            defer { app.terminate() }
            let library = app.buttons["tv.explore.Imported Routes"]
            try focus(library, in: app); remote.press(.select)
            let id = "importedRoutes.route.27d279d50fa36612965176eb0ba97b5aa4fea71d2fe4591b53ac02d2ac74f412"
            // tvOS focuses the enclosing table cell, rather than its navigation button.
            // Keep this query live while the private-record list loads asynchronously.
            let route = app.cells.containing(.button, identifier: id).firstMatch
            try focus(route, in: app)
            capture("\(theme)-imported-routes-library", app: app)
            remote.press(.select)
            XCTAssertTrue(app.descendants(matching: .any)["importedRoutes.map"].firstMatch.waitForExistence(timeout: 20))
            let points = app.descendants(matching: .any)["importedRoutes.pointCount"].firstMatch
            XCTAssertTrue(points.exists)
            XCTAssertTrue(points.label.contains("303") || (points.value as? String) == "303")
            XCTAssertFalse(app.buttons["importedRoutes.import"].exists)
            XCTAssertFalse(app.buttons["importedRoutes.delete"].exists)
            XCTAssertFalse(app.buttons["importedRoutes.rename"].exists)
            XCTAssertFalse(app.switches["importedRoutes.visible"].exists)
            capture("\(theme)-sample-route-read-only", app: app)
            remote.press(.menu)
            XCTAssertTrue(route.waitForExistence(timeout: 10))
        }
    }
}
