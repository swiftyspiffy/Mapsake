//
//  AtlasBench.swift
//  MapsakeUITests
//
//  Atlas interaction: pan and pinch the live MapKit globe/map while the app's "atlas" frame
//  context records hitches. Overlay rebuild cost belongs to LensSwitchBench; pan/zoom itself
//  does not rebuild overlays, so this scenario intentionally reports frame behavior only.
//  Known variance source: MapKit tile streaming over the network; medians across repeated
//  gestures absorb most of it.
//

import XCTest

final class AtlasBench: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func test_atlas_panzoom() {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "atlas.panzoom@\(BenchUI.fixtureTier)")
        BenchUI.flushAndResume(app)   // pre-gesture snapshot: launch hitches subtract out

        let window = app.windows.firstMatch
        let center = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        let offsets: [CGVector] = [
            CGVector(dx: 0.85, dy: 0.45), CGVector(dx: 0.15, dy: 0.45),
            CGVector(dx: 0.5, dy: 0.2), CGVector(dx: 0.5, dy: 0.7),
        ]
        for _ in 0..<3 {
            for offset in offsets {
                center.press(forDuration: 0.05,
                             thenDragTo: window.coordinate(withNormalizedOffset: offset))
            }
            window.pinch(withScale: 2.0, velocity: 4.0)
            window.pinch(withScale: 0.5, velocity: -4.0)
        }

        BenchUI.flush(app)
        app.terminate()
    }

    /// A deliberately long Atlas session for energy and thermal regression detection. The app's
    /// two-second resource sampler provides enough points to fold average/p95 CPU, CPU core-seconds,
    /// battery drop, and thermal-state rise. A short gesture benchmark cannot expose a render loop
    /// that keeps the GPU or main thread awake after the interaction has settled.
    func test_atlas_sustainedEnergy() {
        let app = XCUIApplication()
        let legacyControl = ProcessInfo.processInfo.environment["MAPSAKE_BENCH_LEGACY_SPIN"] == "1"
        let staticControl = ProcessInfo.processInfo.environment["MAPSAKE_BENCH_STATIC_GLOBE"] == "1"
        let scenario = legacyControl ? "atlas.sustainedEnergyLegacy" : "atlas.sustainedEnergy"
        var energyArguments = ["-globe.autoRotate", staticControl ? "NO" : "YES"]
        if staticControl { energyArguments += ["-benchDisableAtlasSpin", "YES"] }
        if legacyControl { energyArguments += ["-benchAtlasSpinFPS", "60"] }
        BenchUI.launch(
            app, scenario: "\(scenario)@\(BenchUI.fixtureTier)",
            additionalArguments: energyArguments)
        BenchUI.flushAndResume(app)
        BenchUI.assertAtlasHasRenderedContent(app)

        // Physical-device passes dwell for a full minute so thermal state and the battery gauge
        // have time to move. Simulator passes use a 30-second idle-only window because they measure
        // process CPU, not real phone temperature or battery chemistry.
        let idleDwell = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == nil
            ? 60.0 : 30.0
        Thread.sleep(forTimeInterval: idleDwell)

        BenchUI.flush(app)
        app.terminate()
    }

    /// Measures only geographic-detail changes. Map style, Political Boundaries, and Add mode have
    /// separate scenarios so a regression names the subsystem that caused it.
    func test_atlas_granularity() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "atlas.granularity@\(BenchUI.fixtureTier)")

        let countries = app.buttons["atlas.granularity.countries"]
        let regions = app.buttons["atlas.granularity.regions"]
        let cities = app.buttons["atlas.granularity.cities"]
        guard countries.waitForExistence(timeout: 10), regions.exists, cities.exists else {
            app.terminate()
            throw XCTSkip("atlas granularity picker not found")
        }
        XCTAssertTrue(countries.isSelected, "Atlas should start in Countries view")
        BenchUI.flushAndResume(app)
        for identifier in ["bench.captureSettledBaseline", "bench.resetTimeZoneScope"] {
            let measurementControl = app.buttons[identifier]
            XCTAssertFalse(measurementControl.frame.intersects(countries.frame),
                           "Benchmark controls must not cover the real Atlas picker")
        }
        func select(_ button: XCUIElement) {
            XCTAssertTrue(button.isHittable)
            XCTAssertTrue(button.isEnabled)
            BenchUI.tapAndWaitForAtlasRender(button, in: app)
            XCTAssertTrue(button.isSelected, "The granularity tap must actually change selection")
        }
        select(regions)
        select(cities)
        let annotations = app.staticTexts["bench.atlasAnnotationCount"]
        XCTAssertGreaterThan(Int(annotations.label) ?? 0, 0, "Cities rendered no annotations")
        select(countries)
        BenchUI.flush(app)
        app.terminate()
    }

    func test_atlas_mapModes() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "atlas.mapModes@\(BenchUI.fixtureTier)")
        let mapMode = app.buttons["atlas.filters"]
        guard mapMode.waitForExistence(timeout: 10) else {
            app.terminate(); throw XCTSkip("Atlas map-mode control not found")
        }
        let liveLocation = app.buttons["atlas.liveLocation.toggle"]
        XCTAssertTrue(liveLocation.waitForExistence(timeout: 5))
        XCTAssertTrue(liveLocation.isHittable, "Live location must be directly reachable on Atlas")
        XCTAssertTrue(liveLocation.label.contains("Show live location"))
        let combinedLens = app.buttons["atlas.lens.combined"]
        XCTAssertTrue(combinedLens.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(
            liveLocation.frame.maxY, combinedLens.frame.minY + 2,
            "Live location belongs above the lens selector, not in the Atlas header")
        let visitedLens = app.buttons["atlas.lens.visited"]
        XCTAssertTrue(visitedLens.exists)
        // Lens buttons sit inside the tray's six-point padding; GPS aligns to the tray itself.
        XCTAssertEqual(
            liveLocation.frame.maxX, combinedLens.frame.maxX + 6,
            accuracy: 2, "Live location belongs above the right edge of the tray")
        let controls = XCTAttachment(screenshot: app.screenshot())
        controls.name = "Live location at the right edge above the tray"
        controls.lifetime = .keepAlways
        add(controls)
        let configuration = app.staticTexts["bench.atlasConfigurationKind"]
        XCTAssertTrue(configuration.waitForExistence(timeout: 5),
                      "Atlas configuration probe is missing")
        XCTAssertTrue(configuration.label.contains("Globe"),
                      "Atlas starts in Globe mode but applied \(configuration.label)")
        BenchUI.flushAndResume(app)
        mapMode.tap()
        let mapPicker = NativeNavigation.atlasFilter("atlas.baseMap", in: app)
        mapPicker.tap()
        let flatMap = app.buttons["2D Map"]
        XCTAssertTrue(flatMap.waitForExistence(timeout: 5))
        BenchUI.tapAndWaitForAtlasRender(flatMap, in: app)
        NativeNavigation.closeAtlasFilters(in: app)
        XCTAssertEqual(configuration.label, "flatStandard",
                       "2D Map applied the wrong MapKit configuration")

        for _ in 0..<2 {
            let boundaries = NativeNavigation.atlasFilter("atlas.politicalBoundaries", in: app)
            let revision = BenchUI.atlasRenderRevision(app)
            NativeNavigation.setToggle(boundaries, on: boundaries.value as? String != "1")
            NativeNavigation.closeAtlasFilters(in: app)
            BenchUI.waitForAtlasRender(app, after: revision)
        }
        NativeNavigation.atlasFilter("atlas.baseMap", in: app).tap()
        let globe = app.buttons["Globe"]
        XCTAssertTrue(globe.waitForExistence(timeout: 5))
        BenchUI.tapAndWaitForAtlasRender(globe, in: app)
        NativeNavigation.closeAtlasFilters(in: app)
        XCTAssertTrue(configuration.label.contains("Globe"),
                      "Globe silently rendered as \(configuration.label)")

        BenchUI.flush(app)
        app.terminate()
    }

    /// Keeps repeated projection switching in its own performance scenario. This preserves the
    /// historical atlas.mapModes workload while guarding against the 1.11.16 flattening regression.
    func test_atlas_globeProjection() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "atlas.globeProjection@\(BenchUI.fixtureTier)")
        let mapMode = app.buttons["atlas.filters"]
        guard mapMode.waitForExistence(timeout: 10) else {
            app.terminate(); throw XCTSkip("Atlas map-mode control not found")
        }
        let configuration = app.staticTexts["bench.atlasConfigurationKind"]
        XCTAssertTrue(configuration.waitForExistence(timeout: 5),
                      "Atlas configuration probe is missing")
        XCTAssertTrue(configuration.label.contains("Globe"),
                      "Atlas starts in Globe mode but applied \(configuration.label)")

        BenchUI.flushAndResume(app)
        for _ in 0..<3 {
            NativeNavigation.atlasFilter("atlas.baseMap", in: app).tap()
            let flatMap = app.buttons["2D Map"]
            XCTAssertTrue(flatMap.waitForExistence(timeout: 5))
            BenchUI.tapAndWaitForAtlasRender(flatMap, in: app)
            NativeNavigation.closeAtlasFilters(in: app)
            XCTAssertEqual(configuration.label, "flatStandard",
                           "2D Map applied the wrong MapKit configuration")
            NativeNavigation.atlasFilter("atlas.baseMap", in: app).tap()
            let globe = app.buttons["Globe"]
            XCTAssertTrue(globe.waitForExistence(timeout: 5))
            BenchUI.tapAndWaitForAtlasRender(globe, in: app)
            NativeNavigation.closeAtlasFilters(in: app)
            XCTAssertTrue(configuration.label.contains("Globe"),
                          "Globe silently rendered as \(configuration.label)")
        }

        BenchUI.flush(app)
        app.terminate()
    }

    func test_atlas_timeZones() throws {
        let app = XCUIApplication()
        func closeFilters() {
            let done = app.buttons["atlas.filters.done"]
            guard done.exists else { return }
            let window = app.windows.firstMatch
            let bounds = window.frame, frame = done.frame
            // After a projection change, XCTest can report (-1, -1) for the visible native Done button.
            // Deliver a physical touch at its verified frame, retaining the dismissal assertion.
            guard done.isEnabled, !frame.isEmpty, bounds.width > 0, bounds.height > 0,
                  bounds.contains(frame) else { XCTFail("Map filters Done must be visible in the window"); return }
            window.coordinate(withNormalizedOffset: CGVector(
                dx: (frame.midX - bounds.minX) / bounds.width,
                dy: (frame.midY - bounds.minY) / bounds.height)).tap()
            XCTAssertTrue(done.waitForNonExistence(timeout: 10))
        }
        // Keep the map stationary while resolving an annotation's accessibility frame. Auto
        // rotation has dedicated energy and resume coverage elsewhere in this suite; leaving it
        // active here lets the marker move between XCTest reading its frame and delivering the
        // physical touch, which turns a valid hit-target check into a simulator race.
        BenchUI.launch(
            app, scenario: "atlas.timeZones@\(BenchUI.fixtureTier)",
            additionalArguments: ["-globe.autoRotate", "NO"])
        let mapMode = app.buttons["atlas.filters"]
        guard mapMode.waitForExistence(timeout: 10) else {
            app.terminate(); throw XCTSkip("Atlas map-mode control not found")
        }
        BenchUI.flushAndResume(app)

        mapMode.tap()
        let timeZones = NativeNavigation.atlasFilter("atlas.timeZone.toggle", in: app)
        XCTAssertTrue(timeZones.waitForExistence(timeout: 5))
        BenchUI.tapAndWaitForAtlasRender(timeZones, in: app, timeout: 30)
        let timeZoneSearch = app.textFields["atlas.timeZone.search"]
        XCTAssertTrue(timeZoneSearch.waitForExistence(timeout: 15))
        XCTAssertLessThan(timeZoneSearch.frame.minY, 120,
                          "the Time Zones header should not retain the ordinary Atlas title gap")
        XCTAssertFalse(app.buttons["atlas.recordButton"].exists)
        XCTAssertFalse(app.buttons["atlas.granularity.countries"].exists)
        XCTAssertFalse(app.buttons["atlas.lens.visited"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["atlas.statsChip"].exists)

        let scope = app.buttons["atlas.timeZone.scope"]
        let browse = app.buttons["atlas.timeZone.browse"]
        XCTAssertTrue(scope.waitForExistence(timeout: 5))
        XCTAssertTrue(browse.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["atlas.filters"].isHittable, "Filters must remain accessible in Time Zones")
        XCTAssertLessThan(abs(scope.frame.midY - browse.frame.midY), 3,
                          "scope and browser controls should share one row")

        // The scope is a real remembered preference. Normalize it so repeated benchmark iterations
        // exercise personal -> worldwide in the same order instead of toggling unpredictably.
        let allPlaces = scope
        XCTAssertTrue(allPlaces.waitForExistence(timeout: 5))
        if allPlaces.label == "Showing all cities" {
            BenchUI.tapAndWaitForAtlasRender(allPlaces, in: app, timeout: 30)
        }
        XCTAssertEqual(allPlaces.label, "Showing your cities")

        let overlays = app.staticTexts["bench.atlasOverlayCount"]
        let zonesReady = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                let count = Int(overlays.label) ?? 0
                // The fixed print-map palette has twelve possible hues, but the bundled geometry
                // does not contain every half-hour modulo band. Require broad contrast while
                // keeping the renderer count tightly bounded.
                return count >= 10 && count <= 12
            },
            object: overlays)
        XCTAssertEqual(
            XCTWaiter.wait(for: [zonesReady], timeout: 30), .completed,
            "unexpected time-zone color-batch count: \(overlays.label)")
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'atlas.timeZone.slice.'"))
            .firstMatch.waitForExistence(timeout: 10),
            "the map should expose live time and UTC-offset slice labels")
        let personalMap = XCTAttachment(screenshot: app.screenshot())
        personalMap.name = "Atlas Time Zones, personal cities"
        personalMap.lifetime = .keepAlways
        add(personalMap)

        let revision = BenchUI.atlasRenderRevision(app)
        allPlaces.tap()
        BenchUI.waitForAtlasRender(app, after: revision, timeout: 30)
        let annotations = app.staticTexts["bench.atlasAnnotationCount"]
        let citiesReady = XCTNSPredicateExpectation(
            // Keep this in lockstep with AtlasTimeZoneEngine.maximumMapCityPins. UI tests run in
            // a separate process and intentionally cannot import app-internal implementation.
            predicate: NSPredicate { _, _ in (Int(annotations.label) ?? 0) >= 64 },
            object: annotations)
        XCTAssertEqual(XCTWaiter.wait(for: [citiesReady], timeout: 30), .completed)

        // Production exposes only settled, visible, nonclustered clock markers to accessibility.
        // Resolve one directly: materializing every matching element and reading every frame makes
        // XCTest itself block the app's main thread and pollutes the journey's hitch measurement.
        let selectionProbe = app.staticTexts["bench.atlasSelectedClockCityID"]
        XCTAssertTrue(selectionProbe.waitForExistence(timeout: 5))
        let previousSelection = selectionProbe.label
        // A repeated benchmark iteration can reopen the map with its last clock city still
        // selected. Tapping that same marker is a valid no-op, so explicitly choose a different
        // visible marker when one is already selected before asserting that selection changes.
        let candidatePredicate = NSPredicate(
            format: "identifier BEGINSWITH %@ AND identifier != %@",
            "atlas.timeZone.city.",
            "atlas.timeZone.city.\(previousSelection)")
        var didSelectClockCity = false
        var attemptedClockCityIDs: Set<String> = []
        let window = app.windows.firstMatch
        // AtlasMapView pauses ambient motion as soon as any finger lands. Resolve the marker and
        // deliver a real physical tap directly; an artificial pre-tap pan used to trigger MapKit
        // clustering and could add two retry gestures to one benchmark iteration. Bounded retries
        // still protect against a marker being reclustered between accessibility resolution and
        // touch delivery, without measuring unrelated pans as Time Zones rendering cost.
        for _ in 0..<6 where !didSelectClockCity {
            let windowFrame = window.frame
            let candidateQuery = app.descendants(matching: .any)
                .matching(candidatePredicate)
            guard candidateQuery.firstMatch.waitForExistence(timeout: 5) else { continue }
            let safeTop = timeZoneSearch.frame.maxY + 86
            let safeHorizontalBounds = windowFrame.insetBy(dx: 64, dy: 0)
            var candidate: XCUIElement?
            var markerFrame = CGRect.null
            // `isHittable` is false for MapKit's private marker bridge even when a marker is fully
            // visible. Choose a real marker whose published frame is clear of the top clock cards
            // and bottom home indicator, scanning only a bounded prefix of the accessibility list.
            for index in 0..<60 {
                let possible = candidateQuery.element(boundBy: index)
                guard possible.exists else { break }
                guard !attemptedClockCityIDs.contains(possible.identifier) else { continue }
                let frame = possible.frame
                guard frame.width.rounded() >= 44, frame.height.rounded() >= 44,
                      frame.midY > safeTop, frame.midY < windowFrame.maxY - 80,
                      safeHorizontalBounds.contains(
                        CGPoint(x: frame.midX, y: frame.midY)) else { continue }
                candidate = possible
                markerFrame = frame
                break
            }
            guard candidate != nil else { continue }
            attemptedClockCityIDs.insert(candidate?.identifier ?? "")
            // UIKit's hosted-view conversion may represent an exact 44-point target as
            // 43.99999999999994. Compare display-point dimensions after normal rounding.
            guard markerFrame.width.rounded() >= 44, markerFrame.height.rounded() >= 44,
                  windowFrame.contains(CGPoint(x: markerFrame.midX, y: markerFrame.midY)),
                  windowFrame.width > 0, windowFrame.height > 0 else { continue }
            // XCTest's private MapKit bridge can report a (-1, -1) visible point for an otherwise
            // valid annotation view. Deliver the same physical touch through the window at the
            // marker's published accessibility-frame center. This still exercises production
            // hit-testing and cannot call the selection closure programmatically.
            window.coordinate(withNormalizedOffset: CGVector(
                dx: (markerFrame.midX - windowFrame.minX) / windowFrame.width,
                dy: (markerFrame.midY - windowFrame.minY) / windowFrame.height
            )).tap()
            let selectionChanged = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in
                    let value = selectionProbe.label
                    return !value.isEmpty && value != previousSelection
                },
                object: selectionProbe)
            didSelectClockCity = XCTWaiter.wait(for: [selectionChanged], timeout: 5) == .completed
        }
        XCTAssertTrue(
            didSelectClockCity,
            "a physical clock-city map tap should select one resolved annotation")
        let selectedCityID = selectionProbe.label
        let selectedCard = app.buttons["atlas.timeZone.card.\(selectedCityID)"]
        XCTAssertTrue(selectedCard.waitForExistence(timeout: 30))
        XCTAssertTrue(selectedCard.isHittable,
                      "selecting a map city should show its clock card in view")
        XCTAssertEqual(selectedCard.value as? String, "Selected")
        let worldMap = XCTAttachment(screenshot: app.screenshot())
        worldMap.name = "Atlas Time Zones, worldwide cities"
        worldMap.lifetime = .keepAlways
        add(worldMap)

        mapMode.tap()
        // Time Zones preserves the user's globe/flat choice. Political boundaries are a
        // flat-map control, so explicitly select that surface before exercising the toggle.
        // Return to the globe afterward to keep covering the original restoration assertion.
        NativeNavigation.atlasFilter("atlas.baseMap", in: app).tap()
        let flatMap = app.buttons["2D Map"]
        XCTAssertTrue(flatMap.waitForExistence(timeout: 5))
        BenchUI.tapAndWaitForAtlasRender(flatMap, in: app)
        closeFilters()
        let boundaries = NativeNavigation.atlasFilter("atlas.politicalBoundaries", in: app)
        XCTAssertTrue(boundaries.waitForExistence(timeout: 5))
        let boundaryRevision = BenchUI.atlasRenderRevision(app)
        NativeNavigation.setToggle(boundaries, on: boundaries.value as? String != "1")
        closeFilters()
        BenchUI.waitForAtlasRender(app, after: boundaryRevision)
        NativeNavigation.atlasFilter("atlas.baseMap", in: app).tap()
        let globe = app.buttons["Globe"]
        XCTAssertTrue(globe.waitForExistence(timeout: 5))
        BenchUI.tapAndWaitForAtlasRender(globe, in: app)
        closeFilters()
        XCTAssertTrue(app.staticTexts["bench.atlasConfigurationKind"].label.contains("Globe"))

        XCTAssertTrue(browse.waitForExistence(timeout: 5))
        browse.tap()
        XCTAssertTrue(app.navigationBars["Time Zones"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.segmentedControls.buttons["Countries"].exists)
        XCTAssertTrue(app.segmentedControls.buttons["Cities"].exists)
        XCTAssertTrue(app.switches["atlas.timeZone.browser.showAll"].exists)
        XCTAssertTrue(app.buttons["Done"].exists)

        let countrySearch = app.searchFields["Country"]
        XCTAssertTrue(countrySearch.waitForExistence(timeout: 5))
        countrySearch.tap()
        countrySearch.typeText("Germany")
        let germany = app.buttons["atlas.timeZone.country.DE"]
        XCTAssertTrue(germany.waitForExistence(timeout: 10))
        germany.tap()
        XCTAssertTrue(app.navigationBars.matching(
            NSPredicate(format: "identifier CONTAINS %@", "Germany")
        ).firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'atlas.timeZone.city.'"))
            .firstMatch.waitForExistence(timeout: 10))

        let sheetTop = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08))
        let sheetBottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.92))
        sheetTop.press(forDuration: 0.1, thenDragTo: sheetBottom)
        XCTAssertTrue(mapMode.waitForExistence(timeout: 5))
        mapMode.tap()
        let disableTimeZones = NativeNavigation.atlasFilter("atlas.timeZone.toggle", in: app)
        XCTAssertTrue(disableTimeZones.waitForExistence(timeout: 5))
        BenchUI.tapAndWaitForAtlasRender(disableTimeZones, in: app, timeout: 30)
        XCTAssertTrue(app.buttons["atlas.lens.visited"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["atlas.granularity.countries"].exists)
        XCTAssertTrue(app.staticTexts["bench.atlasConfigurationKind"].label.contains("Globe"),
                      "Leaving Time Zones must restore the previous globe configuration")

        BenchUI.flush(app)
        BenchUI.resetTimeZoneScopeAfterMeasurement(app)
        app.terminate()
    }

    func test_atlas_parks() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "atlas.parks@\(BenchUI.fixtureTier)")
        let mapMode = app.buttons["atlas.filters"]
        guard mapMode.waitForExistence(timeout: 10) else {
            app.terminate(); throw XCTSkip("Atlas map-mode control not found")
        }
        BenchUI.flushAndResume(app)
        mapMode.tap()
        let parks = NativeNavigation.atlasFilter("atlas.parks.toggle", in: app)
        XCTAssertTrue(parks.waitForExistence(timeout: 5))
        BenchUI.tapAndWaitForAtlasRender(parks, in: app, timeout: 30)
        XCTAssertFalse(app.buttons["atlas.recordButton"].exists)
        XCTAssertFalse(app.buttons["atlas.lens.visited"].exists)

        let scope = app.buttons["atlas.parks.showAll"]
        let browse = app.buttons["atlas.parks.browse"]
        XCTAssertTrue(scope.waitForExistence(timeout: 5))
        XCTAssertTrue(browse.waitForExistence(timeout: 5))
        if scope.value as? String == "Visited" {
            BenchUI.tapAndWaitForAtlasRender(scope, in: app, timeout: 30)
        }
        XCTAssertEqual(scope.value as? String, "All")
        let overlays = app.staticTexts["bench.atlasOverlayCount"]
        let boundariesReady = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in (Int(overlays.label) ?? 0) >= 50 },
            object: overlays)
        XCTAssertEqual(XCTWaiter.wait(for: [boundariesReady], timeout: 30), .completed,
                       "Parks mode should render bundled boundaries, not only point pins")
        let annotations = app.staticTexts["bench.atlasAnnotationCount"]
        let pinsReady = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in (Int(annotations.label) ?? 0) >= 100 },
            object: annotations)
        XCTAssertEqual(XCTWaiter.wait(for: [pinsReady], timeout: 30), .completed)

        let mapAttachment = XCTAttachment(screenshot: app.screenshot())
        mapAttachment.name = "Atlas Parks and Heritage"
        mapAttachment.lifetime = .keepAlways
        add(mapAttachment)

        browse.tap()
        XCTAssertTrue(app.navigationBars["Parks & Heritage"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["North America"].waitForExistence(timeout: 5))
        let search = app.searchFields["Park, landmark, or country"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Yellowstone")
        let yellowstone = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Yellowstone National Park")).firstMatch
        XCTAssertTrue(yellowstone.waitForExistence(timeout: 10))
        yellowstone.tap()
        XCTAssertTrue(app.navigationBars["National Park"].waitForExistence(timeout: 10))
        let header = app.descendants(matching: .any)["featuredDestination.header"]
        let map = app.descendants(matching: .any)["featuredDestination.map"]
        let statuses = app.buttons["featuredDestination.status.visited"]
        XCTAssertTrue(header.exists)
        XCTAssertTrue(map.exists)
        XCTAssertTrue(statuses.exists)
        XCTAssertLessThanOrEqual(header.frame.maxY, map.frame.minY + 2)
        XCTAssertGreaterThanOrEqual(statuses.frame.minY, map.frame.maxY - 2)
        XCTAssertTrue(app.descendants(matching: .any)["featuredDestination.website"].exists)
        let tabs = app.segmentedControls["featuredDestination.tabs"]
        XCTAssertTrue(tabs.waitForExistence(timeout: 10))
        tabs.buttons["Photos"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["featuredDestination.photos"].exists)

        BenchUI.flush(app)
        app.terminate()
    }

    func test_atlas_addFlow() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "atlas.addFlow@\(BenchUI.fixtureTier)")
        let pickPlace = app.buttons["atlas.pickPlace"]
        guard pickPlace.waitForExistence(timeout: 10) else {
            app.terminate(); throw XCTSkip("Atlas place picker not found")
        }
        BenchUI.flushAndResume(app)
        let pickPlaceReady = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"),
            object: pickPlace)
        XCTAssertEqual(
            XCTWaiter.wait(for: [pickPlaceReady], timeout: 5),
            .completed,
            "Atlas place picker never became tappable")
        pickPlace.tap()
        let pickerPrompt = app.staticTexts["atlas.placePickerPrompt"]
        XCTAssertTrue(pickerPrompt.waitForExistence(timeout: 2))
        XCTAssertTrue(pickPlace.isSelected)

        // Exercise coordinate resolution and preserve the UI gate's nearby-city coverage. Add
        // mode pauses the globe; every valid outcome is handled because a
        // user may intentionally tap land with one/many nearby cities or open water with none.
        app.windows.firstMatch
            .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .tap()
        let done = app.buttons["Done"]
        let firstChoice = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'atlas.placeChoice.'"))
            .firstMatch
        let noCityAlert = app.alerts["No city found"]
        let lookupFinished = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                done.exists || firstChoice.exists || noCityAlert.exists
            },
            object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [lookupFinished], timeout: 10), .completed)
        if firstChoice.exists {
            firstChoice.tap()
            XCTAssertTrue(done.waitForExistence(timeout: 5))
            done.tap()
        } else if done.exists {
            done.tap()
        } else {
            noCityAlert.buttons["OK"].tap()
        }
        XCTAssertTrue(pickerPrompt.waitForExistence(timeout: 5))

        let cities = app.buttons["atlas.granularity.cities"]
        BenchUI.tapAndWaitForAtlasRender(cities, in: app)
        XCTAssertFalse(pickerPrompt.exists)
        XCTAssertFalse(pickPlace.isSelected)
        BenchUI.flush(app)
        app.terminate()
    }

    /// Offline search is a separate user journey from coordinate lookup, so each path keeps its
    /// own complete snapshot triplet and the same strict per-journey hitch ceiling.
    func test_atlas_searchAddFlow() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "atlas.searchAddFlow@\(BenchUI.fixtureTier)")
        let pickPlace = app.buttons["atlas.pickPlace"]
        guard pickPlace.waitForExistence(timeout: 10) else {
            app.terminate(); throw XCTSkip("Atlas place picker not found")
        }
        BenchUI.flushAndResume(app)
        let pickPlaceReady = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"), object: pickPlace)
        XCTAssertEqual(XCTWaiter.wait(for: [pickPlaceReady], timeout: 5), .completed)
        pickPlace.tap()
        let pickerPrompt = app.staticTexts["atlas.placePickerPrompt"]
        XCTAssertTrue(pickerPrompt.waitForExistence(timeout: 2))
        XCTAssertTrue(pickPlace.isSelected)

        let search = app.buttons["atlas.searchPlace"]
        XCTAssertTrue(search.waitForExistence(timeout: 2))
        search.tap()
        XCTAssertTrue(app.navigationBars["Search for a place"].waitForExistence(timeout: 5))
        let searchField = app.searchFields["City, street, or hotel"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        searchField.tap()
        searchField.typeText("Paris")
        let paris = app.staticTexts.matching(
            NSPredicate(format: "label == %@", "Paris")
        ).firstMatch
        XCTAssertTrue(paris.waitForExistence(timeout: 10))
        paris.tap()

        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(pickerPrompt.waitForExistence(timeout: 5))
        XCTAssertTrue(pickPlace.isSelected)

        let cities = app.buttons["atlas.granularity.cities"]
        BenchUI.tapAndWaitForAtlasRender(cities, in: app)
        XCTAssertFalse(pickerPrompt.exists)
        XCTAssertFalse(pickPlace.isSelected)
        BenchUI.flush(app)
        app.terminate()
    }

    /// Repeated render mutations catch cache growth and slowdowns that a short interaction misses.
    func test_atlas_endurance() throws {
        let app = XCUIApplication()
        BenchUI.launch(app, scenario: "atlas.endurance@\(BenchUI.fixtureTier)")
        let countries = app.buttons["atlas.granularity.countries"]
        let regions = app.buttons["atlas.granularity.regions"]
        let combined = app.buttons["atlas.lens.combined"]
        let visited = app.buttons["atlas.lens.visited"]
        guard countries.waitForExistence(timeout: 10), regions.exists,
              combined.exists, visited.exists else {
            app.terminate(); throw XCTSkip("Atlas endurance controls not found")
        }
        BenchUI.flushAndResume(app)
        for _ in 0..<5 {
            if !regions.isSelected { BenchUI.tapAndWaitForAtlasRender(regions, in: app) }
            if !combined.isSelected { BenchUI.tapAndWaitForAtlasRender(combined, in: app) }
            if !countries.isSelected { BenchUI.tapAndWaitForAtlasRender(countries, in: app) }
            if !visited.isSelected { BenchUI.tapAndWaitForAtlasRender(visited, in: app) }
        }
        BenchUI.flush(app)
        app.terminate()
    }
}
