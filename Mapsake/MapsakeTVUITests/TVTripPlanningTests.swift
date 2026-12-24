import XCTest

@MainActor final class TVTripPlanningTests: TVRemoteTestCase {
    func testSyncedItineraryDaysStopsAndRoutesAreReadOnly() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MAPSAKE_TV_PLANNING_FIXTURE"] == "1",
                          "Requires the phone-created itinerary store on a disposable TV")
        for theme in ["light", "dark"] {
            let app = launch(tab: "journeys", theme: theme)
            defer { app.terminate() }
            try focus(app.buttons["tv.journeys.tripPlans"], in: app); remote.press(.select)
            let plan = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tripPlans.plan.")).firstMatch
            XCTAssertTrue(plan.waitForExistence(timeout: 15))
            let row = app.cells.containing(.button, identifier: plan.identifier).firstMatch
            try focus(row, in: app); capture("\(theme)-next-trip-library", app: app); remote.press(.select)
            XCTAssertTrue(app.descendants(matching: .any)["tripPlans.detail"].firstMatch.waitForExistence(timeout: 15))
            XCTAssertFalse(app.buttons["tripPlans.create"].exists); XCTAssertFalse(app.buttons["tripPlans.edit"].exists)
            let day = app.cells.containing(.button, identifier: "tripPlans.day.0").firstMatch
            try focus(day, in: app); capture("\(theme)-daily-itinerary-read-only", app: app); remote.press(.select)
            XCTAssertTrue(app.descendants(matching: .any)["tripPlans.map"].firstMatch.waitForExistence(timeout: 15))
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tripPlans.recordVisit.")).firstMatch.exists)
            capture("\(theme)-day-map-and-real-route", app: app)
            remote.press(.menu)
            XCTAssertTrue(app.descendants(matching: .any)["tripPlans.detail"].firstMatch.waitForExistence(timeout: 10))
        }
    }
}
