//
//  BenchUI.swift
//  MapsakeUITests
//
//  Shared driver for the UI benchmark lane. Each scenario
//  launches the REAL app with bench launch args; the app seeds a deterministic fixture world,
//  records its own PerfStore metrics (launch milestones, frame-context hitches, op timings),
//  and dumps snapshots to Documents/bench/ui/ on backgrounding or a benchmark-only capture.
//  ci/bench.sh pulls those files and bench/compare.py folds them into scenario results. XCUITest only DRIVES;
//  it never measures.
//

import XCTest

enum BenchUI {
    static let fixtureTier = ProcessInfo.processInfo.environment["MAPSAKE_BENCH_UI_TIER"] ?? "medium"
    static let runID = ProcessInfo.processInfo.environment["MAPSAKE_BENCH_RUN_ID"] ?? UUID().uuidString

    /// Launch the app for a scenario and wait for the Atlas to be genuinely ready
    /// (the app surfaces a bench.atlasReady marker after a fully rendered content frame).
    static func launch(
        _ app: XCUIApplication,
        scenario: String,
        timeout: TimeInterval = 180,
        additionalArguments: [String] = [],
        fixtureTierOverride: String? = nil,
        initialTab: String? = "atlas",
        waitForAtlas: Bool = true,
        releaseNotesTimeout: TimeInterval = 8
    ) {
        let selectedFixtureTier = fixtureTierOverride ?? fixtureTier
        var arguments = [
            "-benchUI", "1",
            "-benchScenario", scenario,
            "-benchFixture", selectedFixtureTier,
            "-benchRunID", runID,
        ]
        // Production restores the last selected tab. Benchmark journeys that exercise Atlas must
        // pin their starting surface so one preceding test cannot change another test's meaning.
        // Continuity tests explicitly omit this override and verify the persisted production path.
        if let initialTab { arguments += ["-continuity.lastTab", initialTab] }
        if !additionalArguments.contains("-atlas.showLensSelector") {
            arguments += ["-atlas.showLensSelector", "YES"]
        }
        app.launchArguments = arguments + additionalArguments
        // Same determinism pins as the logic lane: Dictionary iteration order (geometry
        // hit-test work) and Calendar.current day-bucketing (fixture dates).
        app.launchEnvironment["SWIFT_DETERMINISTIC_HASHING"] = "1"
        app.launchEnvironment["TZ"] = "UTC"
        #if targetEnvironment(simulator)
        // Synthetic fixture photo IDs do not exist in PhotoKit. Keep simulator UI journeys
        // deterministic while production and physical-device runs retain the fail-closed policy.
        app.launchEnvironment["MAPSAKE_BENCH_ASSUME_PHOTOS_ACCESS"] = "1"
        #endif
        app.launch()
        // A fresh simulator (and every new minor-version What's New reset) presents the release
        // sheet above Atlas. XCTest correctly hides accessibility elements behind that modal, so
        // dismiss it before waiting on the app-owned Atlas readiness marker. This keeps every UI
        // journey valid on both a clean install and a simulator that has already seen the release.
        let whatsNewContinue = app.buttons["whatsNew.continue"]
        if whatsNewContinue.waitForExistence(timeout: releaseNotesTimeout) {
            whatsNewContinue.tap()
            XCTAssertTrue(
                whatsNewContinue.waitForNonExistence(timeout: 5),
                "What's New did not dismiss for \(scenario)")
        }
        #if targetEnvironment(simulator)
        // A pending TCC sheet can survive a failed launch even after simctl grants Photos for the
        // next install. Resolve that synthetic-device prompt before judging lifecycle/rendering;
        // iOS correctly keeps the app inactive while the system permission sheet is visible.
        // Never change the user's authorization in physical-device benchmark runs.
        let allowPhotos = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            .buttons["Allow Full Access"]
        if allowPhotos.exists {
            allowPhotos.tap()
            XCTAssertTrue(allowPhotos.waitForNonExistence(timeout: 10),
                          "Photos permission sheet still covers \(scenario)")
        }
        #endif
        guard waitForAtlas else { return }
        let marker = app.staticTexts["bench.atlasReady"]
        XCTAssertTrue(marker.waitForExistence(timeout: timeout),
                      "atlas never became ready for \(scenario)")
        let usesEmptyFixture = additionalArguments.enumerated().contains { index, argument in
            argument == "-benchDataProfile"
                && additionalArguments.indices.contains(index + 1)
                && additionalArguments[index + 1] == "empty"
        }
        if !usesEmptyFixture {
            assertAtlasHasRenderedContent(app)
        }
    }

    static func atlasRenderRevision(_ app: XCUIApplication) -> String {
        let marker = app.staticTexts["bench.atlasRenderRevision"]
        XCTAssertTrue(marker.waitForExistence(timeout: 5), "Atlas render revision marker is missing")
        return marker.label
    }

    /// Wait for a MapKit fully-rendered callback caused by an Atlas mutation. The app owns the
    /// timing; this runner-side wait only prevents one interaction from overlapping the next.
    static func waitForAtlasRender(
        _ app: XCUIApplication, after revision: String, timeout: TimeInterval = 15,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let marker = app.staticTexts["bench.atlasRenderRevision"]
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", revision), object: marker)
        XCTAssertEqual(
            XCTWaiter.wait(for: [changed], timeout: timeout), .completed,
            "Atlas did not present a completed frame after its mutation", file: file, line: line)
    }

    static func tapAndWaitForAtlasRender(
        _ element: XCUIElement, in app: XCUIApplication, timeout: TimeInterval = 15,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let revision = atlasRenderRevision(app)
        element.tap()
        waitForAtlasRender(app, after: revision, timeout: timeout, file: file, line: line)
    }

    static func assertAtlasHasRenderedContent(
        _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) {
        let created = app.staticTexts["bench.atlasSurfaceCreatedCount"]
        let dismantled = app.staticTexts["bench.atlasSurfaceDismantledCount"]
        let liveSurface = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard created.exists, dismantled.exists,
                  let total = Int(created.label), let retired = Int(dismantled.label)
            else { return false }
            return total - retired == 1
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [liveSurface], timeout: 10), .completed,
                       "Atlas controls survived without a live map surface", file: file, line: line)
        let overlays = app.staticTexts["bench.atlasOverlayCount"]
        XCTAssertTrue(overlays.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertGreaterThan(
            Int(overlays.label) ?? 0, 0,
            "Atlas reported ready without any rendered travel overlays", file: file, line: line)
    }

    /// Background the app so it flushes its PerfStore snapshot, then wait for the write.
    static func flush(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        // The iOS 26.5 Simulator occasionally acknowledges the Home event without moving the
        // foreground scene. Activating SpringBoard is the public XCTest fallback and produces the
        // same real scene-phase transition used by the app's synchronous snapshot writer.
        let homeDeadline = Date().addingTimeInterval(2)
        while app.state == .runningForeground, Date() < homeDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        if app.state == .runningForeground {
            XCUIApplication(bundleIdentifier: "com.apple.springboard").activate()
        }
        // XCUIApplication.state is not reliably KVO-observable on every Xcode 26 Simulator
        // runtime. Poll the value directly so the benchmark waits on the actual process state
        // instead of an NSPredicate expectation that can remain asleep after SpringBoard opens.
        let deadline = Date().addingTimeInterval(15)
        while app.state == .runningForeground, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertTrue(
            app.state == .runningBackground || app.state == .runningBackgroundSuspended,
            "app never backgrounded to flush its snapshot (state: \(app.state.rawValue))")
        // The scene-phase callback writes synchronously, but XCUIApplication can report the
        // background state before SwiftUI has delivered that callback. Large Atlas/tab-cycle
        // snapshots occasionally needed more than one second on the stress fixture and were
        // then truncated by app.terminate(). Keep a bounded two-second persistence grace period
        // so every measured journey reliably emits its post-interaction snapshot.
        Thread.sleep(forTimeInterval: 2.0)
    }

    /// Capture a PRE-GESTURE settle checkpoint and baseline without changing app lifecycle.
    /// Backgrounding every scenario immediately before its unrelated gesture made MapKit detach
    /// and restore its renderer graph, contaminating Atlas memory measurements with lifecycle work.
    /// Dedicated App Lock/background tests exercise that transition directly; ordinary journeys
    /// use the in-app snapshot control and flush to the background only after their measured work.
    static func flushAndResume(_ app: XCUIApplication) {
        captureSettledBaseline(app)
        // Let the two-second resource sampler and deferred rendering work settle before defining
        // the interaction window. The first capture remains the non-measured settle checkpoint.
        Thread.sleep(forTimeInterval: 3.0)
        captureSettledBaseline(app)
    }

    /// Capture the second member of a settle/baseline/post triplet without changing lifecycle.
    /// App Lock uses this after proving that the first background/resume required a fresh unlock.
    static func captureSettledBaseline(_ app: XCUIApplication) {
        let capture = app.buttons["bench.captureSettledBaseline"]
        XCTAssertTrue(capture.waitForExistence(timeout: 5),
                      "settled-baseline benchmark control is missing")
        XCTAssertTrue(capture.isHittable, "settled-baseline benchmark control is not hittable")
        let revision = app.staticTexts["bench.snapshotRevision"]
        XCTAssertTrue(revision.waitForExistence(timeout: 5),
                      "snapshot revision marker is missing")
        let previousRevision = revision.label
        capture.tap()
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", previousRevision), object: revision)
        XCTAssertEqual(
            XCTWaiter.wait(for: [changed], timeout: 5), .completed,
            "settled-baseline snapshot was not captured")
        Thread.sleep(forTimeInterval: 0.25)
    }

    /// Reset the remembered Time Zones scope only after the measured post snapshot. Xcode's
    /// repeated-test runner preserves app defaults between processes; without this cleanup,
    /// iteration two and later perform an extra all -> personal transition before the identical
    /// personal -> all journey and cease to be comparable samples.
    static func resetTimeZoneScopeAfterMeasurement(_ app: XCUIApplication) {
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15),
                      "app did not return for benchmark preference cleanup")
        let reset = app.buttons["bench.resetTimeZoneScope"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5),
                      "Time Zones benchmark reset control is missing")
        reset.tap()
        Thread.sleep(forTimeInterval: 0.15)
    }

    static func tapTab(_ app: XCUIApplication, _ index: Int) {
        guard NativeNavigation.titles.indices.contains(index) else {
            XCTFail("Unknown tab index: \(index)")
            return
        }
        NativeNavigation.tab(NativeNavigation.titles[index], in: app).tap()
    }
}
