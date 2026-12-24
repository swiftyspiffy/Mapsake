import XCTest
import UIKit
import CryptoKit

/// Exercise the shipping planner through visible controls, a sample GPX file and cold relaunches.
@MainActor final class TripPlanningUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        #if !RELEASE_LAUNCH_TEST
        throw XCTSkip("Shipping Release planner lane")
        #elseif targetEnvironment(macCatalyst)
        guard ProcessInfo.processInfo.environment["MAPSAKE_DISPOSABLE_MAC_TEST_ACCOUNT"] == "1" else {
            throw XCTSkip("Dedicated signed-out Mac test account required")
        }
        #elseif !targetEnvironment(simulator)
        throw XCTSkip("Disposable simulator only")
        #endif
    }
    private func launch() -> XCUIApplication {
        let app = XCUIApplication(), theme = ProcessInfo.processInfo.environment["MAPSAKE_TEST_THEME"] ?? "light"
        #if !targetEnvironment(macCatalyst)
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = theme == "light" ? .portrait : .landscapeLeft }
        #endif
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-theme.mode", theme, "-globe.autoRotate", "NO"]
        app.launch()
        #if targetEnvironment(macCatalyst)
        // Reclaim foreground ownership before querying a freshly registered Mac build.
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        #endif
        NativeNavigation.exploreIfNeeded(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 45))
        if app.buttons["whatsNew.continue"].exists { activate(app.buttons["whatsNew.continue"]) }
        return app
    }
    private func activate(_ item: XCUIElement) {
        NativeNavigation.usable(item)
        #if targetEnvironment(macCatalyst)
        item.click()
        #else
        if UIDevice.current.userInterfaceIdiom == .pad {
            item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        } else { item.tap() }
        #endif
    }
    private func reveal(_ item: XCUIElement, app: XCUIApplication, towardsBottom: Bool = true) {
        #if targetEnvironment(macCatalyst)
        revealNative(item, app: app, towardsBottom: towardsBottom)
        #else
        for _ in 0..<16 {
            let bars = app.navigationBars.allElementsBoundByIndex
            if item.exists, item.isHittable,
               bars.contains(where: { $0.frame.contains(item.frame) }) { return }
            let form = app.collectionViews.allElementsBoundByIndex.last(where: { $0.frame.height > 150 }) ?? app
            let viewport = form.frame.intersection(app.windows.firstMatch.frame)
            let navigationBottom = bars.map(\.frame)
                .filter { !$0.isEmpty && $0.intersects(viewport) && $0.width > viewport.width / 2 }
                .map(\.maxY).max() ?? viewport.minY
            let top = max(viewport.minY + 12, navigationBottom + 12)
            let keyboard = app.keyboards.firstMatch
            let bottom = keyboard.exists && !keyboard.frame.isEmpty
                ? min(viewport.maxY - 12, keyboard.frame.minY - 90) : viewport.maxY - 12
            if item.exists, !item.frame.isEmpty,
               item.frame.minY > top, item.frame.maxY < bottom, item.isHittable { return }
            let above = item.exists && !item.frame.isEmpty ? item.frame.minY <= top : !towardsBottom
            XCTAssertGreaterThan(bottom, top + 40)
            let origin = form.coordinate(withNormalizedOffset: .zero)
            let x = max(20, viewport.minX - form.frame.minX + 20)
            let targetDistance = item.exists && !item.frame.isEmpty
                ? abs(item.frame.midY - (top + bottom) / 2) : 140
            let distance = min(bottom - top - 24, min(140, max(40, targetDistance)))
            let startY = above ? top + 12 : bottom - 12
            let start = origin.withOffset(CGVector(dx: x, dy: startY - form.frame.minY))
            let end = origin.withOffset(CGVector(dx: x, dy: startY + (above ? distance : -distance) - form.frame.minY))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
        }
        NativeNavigation.usable(item)
        #endif
    }
    #if targetEnvironment(macCatalyst)
    private func revealNative(_ item: XCUIElement, app: XCUIApplication, towardsBottom: Bool) {
        func flatten(_ root: any XCUIElementSnapshot) -> [any XCUIElementSnapshot] {
            var pending: [any XCUIElementSnapshot] = [root], result: [any XCUIElementSnapshot] = []
            while let node = pending.popLast() {
                result.append(node); pending.append(contentsOf: node.children.reversed())
            }
            return result
        }
        func finite(_ frame: CGRect) -> Bool {
            !frame.isNull && !frame.isInfinite && frame.width > 40 && frame.height > 40
        }
        let formIDs = ["gpxRoutes.form", "importedRoutes.form", "tripPlans.editor",
                       "tripPlans.library", "tripPlans.detail", "tripPlans.dayDetail"]
        for _ in 0..<16 {
            // Read one immutable tree. Native navigation can replace a sheet/form's
            // role and index between individual live-query frame lookups.
            guard let tree = try? app.snapshot() else { XCTFail("Could not read native form geometry"); return }
            let all = flatten(tree)
            guard let window = all.first(where: { $0.elementType == .window && finite($0.frame) }) else {
                XCTFail("No native application window"); return
            }
            let scope = all.last(where: { $0.elementType == .sheet && finite($0.frame) }) ?? window
            let scoped = flatten(scope)
            let form = scoped.last(where: {
                finite($0.frame) && $0.frame.intersects(scope.frame)
                    && (formIDs.contains($0.identifier) || $0.elementType == .collectionView)
            }) ?? scope
            let viewport = form.frame
            let bars = scoped.filter { $0.elementType == .navigationBar && finite($0.frame) }
            let top = max(viewport.minY + 12, bars.map(\.frame)
                .filter { $0.intersects(viewport) && $0.width > viewport.width / 2 }
                .map(\.maxY).max().map { $0 + 12 } ?? viewport.minY + 12)
            let bottom = viewport.maxY - 12
            let exists = item.exists
            let frame = exists ? item.frame : .zero
            if exists, item.isHittable,
               bars.contains(where: { $0.frame.contains(frame) })
                    || (!frame.isEmpty && frame.minY > top && frame.maxY < bottom) { return }
            let above = exists && !frame.isEmpty ? frame.minY <= top : !towardsBottom
            let anchor = app.windows.firstMatch
            let anchorFrame = anchor.frame
            XCTAssertTrue(finite(anchorFrame), "Native scroll anchor must have a finite frame")
            anchor.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: viewport.midX - anchorFrame.minX,
                                     dy: viewport.minY + viewport.height * 0.8 - anchorFrame.minY))
                .scroll(byDeltaX: 0, deltaY: above ? 180 : -180)
        }
        NativeNavigation.usable(item)
    }
    #endif
    private func startNewPlan(_ app: XCUIApplication) {
        activate(app.buttons["tripPlans.create"])
        // A preceding interrupted journey may leave a recoverable draft. Clear it
        // through the same visible recovery control a user would use.
        if app.buttons["draft.discard"].waitForExistence(timeout: 3) {
            activate(app.buttons["draft.discard"])
        }
        XCTAssertTrue(app.textFields["tripPlans.name"].waitForExistence(timeout: 10))
    }
    private func multiline(_ identifier: String, app: XCUIApplication) -> XCUIElement {
        #if targetEnvironment(macCatalyst)
        return app.textViews[identifier]
        #else
        return app.textFields[identifier]
        #endif
    }
    private func dialogButton(_ title: String, app: XCUIApplication) -> XCUIElement {
        #if targetEnvironment(macCatalyst)
        // Native alerts also expose off-display Touch Bar actions with the same title.
        return app.windows.buttons[title].firstMatch
        #else
        return app.buttons[title].firstMatch
        #endif
    }
    private func enter(_ value: String, into field: XCUIElement, app: XCUIApplication) {
        reveal(field, app: app); activate(field)
        acknowledgeTypingHelp(app)
        field.typeKey("a", modifierFlags: .command); field.typeText(value)
    }
    private func acknowledgeTypingHelp(_ app: XCUIApplication) {
        #if !targetEnvironment(macCatalyst)
        let help = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Speed up your typing")).firstMatch
        if help.exists, let button = app.buttons.matching(identifier: "Continue").allElementsBoundByIndex.first(where: { $0.isHittable }) {
            activate(button)
        }
        #endif
    }
    private func dismissNumericKeyboard(_ app: XCUIApplication) {
        #if !targetEnvironment(macCatalyst)
        // iPadOS can show a floating numeric keypad above the ordinary keyboard.
        // Its outside-dismiss region intercepts the editor's Save button until
        // the user dismisses that specific keypad preview.
        guard UIDevice.current.userInterfaceIdiom == .pad else { return }
        let preview = app.popovers.containing(.other, identifier: "UIKeyboardLayoutStar Preview").firstMatch
        if preview.waitForExistence(timeout: 3) {
            // The outside-dismiss region is visible in AX dumps before it is
            // queryable. Tap an app point outside the resolved keypad itself.
            let frame = app.frame, keypad = preview.frame
            let points = [CGVector(dx: 0.9, dy: 0.2), CGVector(dx: 0.1, dy: 0.2), CGVector(dx: 0.9, dy: 0.8)]
            let point = points.first { !keypad.contains(CGPoint(x: frame.minX + frame.width * $0.dx,
                                                               y: frame.minY + frame.height * $0.dy)) }
            guard let point else { XCTFail("No visible numeric-keypad dismissal point"); return }
            app.coordinate(withNormalizedOffset: point).tap()
            let dismissed = preview.waitForNonExistence(timeout: 5)
            if !dismissed { capture(app, "Numeric keypad did not dismiss after an outside tap") }
            XCTAssertTrue(dismissed, "Tapping outside the numeric keypad must dismiss it")
        }
        let hide = app.keyboards.buttons["Hide keyboard"].firstMatch
        if hide.exists, hide.isHittable { activate(hide) }
        #endif
    }
    private func dismissSaveFeedback(_ app: XCUIApplication) {
        // The save/undo banner can cover a row that AX still calls hittable.
        // Close that success feedback using its own visible Dismiss control.
        let undos = app.buttons.matching(identifier: "changes.undo")
        guard undos.firstMatch.waitForExistence(timeout: 2),
              let undo = undos.allElementsBoundByIndex.last(where: { $0.isHittable }) else { return }
        let y = undo.frame.midY
        let closes = app.buttons.matching(NSPredicate(format: "label == %@", "Dismiss"))
        guard let close = closes.allElementsBoundByIndex.last(where: {
            $0.isHittable && abs($0.frame.midY - y) < 8
        }) else {
            XCTAssertTrue(undos.firstMatch.waitForNonExistence(timeout: 5), "Save feedback must be dismissible")
            return
        }
        activate(close)
        XCTAssertTrue(undos.firstMatch.waitForNonExistence(timeout: 5))
    }
    private func openPlans(_ app: XCUIApplication) {
        activate(NativeNavigation.tab("Atlas", in: app))
        activate(app.buttons["atlas.recordButton"])
        activate(app.buttons["record.tripPlans"])
        XCTAssertTrue(app.buttons["tripPlans.create"].waitForExistence(timeout: 10))
    }
    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    func testDailyPlanPlacesCostsRoutesVisitAndRelaunch() throws {
        let app = launch(); defer { app.terminate() }
        let bundle = Bundle(for: Self.self)
        let url = try XCTUnwrap(bundle.url(forResource: "sample-track", withExtension: "gpx")
            ?? bundle.url(forResource: "sample-track", withExtension: "gpx", subdirectory: "Fixtures/GPX"))
        let routeID = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
        app.open(url); app.activate()
        XCTAssertTrue(app.descendants(matching: .any)["importedRoutes.map"].firstMatch.waitForExistence(timeout: 30))
        let saveRoute = app.buttons["gpxRoutes.save"]
        reveal(saveRoute, app: app); activate(saveRoute)
        XCTAssertTrue(app.descendants(matching: .any)["importedRoutes.form"].firstMatch.waitForExistence(timeout: 30))
        let showMap = app.buttons["importedRoutes.showOnMap"]
        reveal(showMap, app: app); activate(showMap)
        openPlans(app)
        startNewPlan(app)
        let title = "QA Portugal " + String(UUID().uuidString.prefix(6))
        enter(title, into: app.textFields["tripPlans.name"], app: app)
        enter("Bike holiday itinerary", into: multiline("tripPlans.notes", app: app), app: app)
        let editFirstDay = app.buttons["tripPlans.editDay.0"]
        reveal(editFirstDay, app: app); activate(editFirstDay)
        let addStop = app.buttons["tripPlans.addStop"]
        reveal(addStop, app: app); activate(addStop)
        #if targetEnvironment(macCatalyst)
        // An interrupted prior journey can retain a new-stop draft separately
        // from its parent itinerary. Resolve that visible recovery sheet first.
        if app.buttons["draft.discard"].waitForExistence(timeout: 3) {
            activate(app.buttons["draft.discard"])
            XCTAssertTrue(app.navigationBars["Recover your edits"].waitForNonExistence(timeout: 10))
        }
        XCTAssertTrue(app.textFields["tripPlans.stopName"].isEnabled)
        #endif
        enter("Portugal", into: app.textFields["tripPlans.placeSearch"], app: app)
        app.textFields["tripPlans.placeSearch"].typeText("\n")
        let portugal = app.buttons["tripPlans.searchResult.country:PT"]
        reveal(portugal, app: app)
        #if targetEnvironment(macCatalyst)
        // Native Form rows can reflow after search loses focus. Click the visible
        // label after its geometry settles, rather than the enclosing row's midpoint.
        let countryLabel = portugal.staticTexts["Portugal"]
        var previousFrame = CGRect.null, stableSince = Date()
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard countryLabel.exists, countryLabel.isHittable else { return false }
            let frame = countryLabel.frame
            if frame.isEmpty || frame != previousFrame {
                previousFrame = frame; stableSince = Date(); return false
            }
            return Date().timeIntervalSince(stableSince) >= 0.75
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 10), .completed)
        capture(app, "Visible destination result before native selection")
        activate(countryLabel)
        #else
        activate(portugal)
        #endif
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Portugal"),
                                                 object: app.textFields["tripPlans.stopName"])
        let selection = XCTWaiter.wait(for: [selected], timeout: 5)
        if selection != .completed {
            capture(app, "Destination selection did not populate stop")
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "Planner destination selection hierarchy"; hierarchy.lifetime = .keepAlways; add(hierarchy)
        }
        XCTAssertEqual(selection, .completed, "Choosing a destination must populate the stop name")
        XCTAssertEqual(app.textFields["tripPlans.stopName"].value as? String, "Portugal")
        enter("Meet at the riverside", into: multiline("tripPlans.stopNotes", app: app), app: app)
        enter("https://example.org/sight", into: app.textFields["tripPlans.stopLink"], app: app)
        enter("12.50", into: app.textFields["tripPlans.cost"], app: app)
        XCTAssertEqual(app.textFields["tripPlans.cost"].value as? String, "12.50")
        capture(app, "Entered stop estimate before keyboard dismissal")
        dismissNumericKeyboard(app)
        capture(app, "Planner stop notes, link and estimated cost")
        activate(app.buttons["tripPlans.saveStop"])
        let route = app.switches["tripPlans.route.\(routeID)"]
        reveal(route, app: app); NativeNavigation.setToggle(route, on: true)
        capture(app, "Day itinerary with a sample track")
        NativeNavigation.back(from: "Day 1", in: app)
        acknowledgeTypingHelp(app)
        let addDay = app.buttons["tripPlans.addDay"]
        reveal(addDay, app: app); activate(addDay)
        capture(app, "Two-day itinerary with separate daily stops")
        activate(app.buttons["tripPlans.save"])
        // The dedicated Mac account can already have Portugal in Next.
        acknowledgeNextResult(["Destinations added to Next: 1", "No new destinations were added"], app: app,
                              "Saved new plan reports what reached Next")
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10))
        dismissSaveFeedback(app)
        activate(app.staticTexts[title])
        let addNext = app.buttons["tripPlans.addToNext"]
        reveal(addNext, app: app)
        print("Visible Next action: frame=\(addNext.frame), enabled=\(addNext.isEnabled), hittable=\(addNext.isHittable)")
        capture(app, "Visible Next action before recording destinations")
        activate(addNext)
        capture(app, "Next action after its visible center tap")
        let nextConfirmation = app.staticTexts["Destinations added to Next."]
        reveal(nextConfirmation, app: app)
        XCTAssertTrue(nextConfirmation.exists)
        capture(app, "Destinations explicitly added to Next")
        // Return to the first day using the real navigation link, then record an actual visit.
        let day = app.buttons["tripPlans.day.0"]
        reveal(day, app: app, towardsBottom: false); activate(day)
        // The dedicated Mac account retains its synthetic visits between themes.
        // Exercise the visible reopen action if today's existing evidence completed this stop.
        let visitOrReopen = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ OR label == %@",
            "tripPlans.recordVisit.", "Reopen stop")).firstMatch
        reveal(visitOrReopen, app: app)
        if !visitOrReopen.identifier.hasPrefix("tripPlans.recordVisit.") {
            activate(visitOrReopen); dismissSaveFeedback(app)
        }
        let visit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tripPlans.recordVisit.")).firstMatch
        reveal(visit, app: app); activate(visit); activate(app.buttons["tripPlans.confirmVisit"])
        XCTAssertTrue(app.staticTexts["Completed"].waitForExistence(timeout: 15))
        capture(app, "Completed visit, stop map and linked route")
        app.terminate(); app.launch()
        #if targetEnvironment(macCatalyst)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        #endif
        XCTAssertTrue(app.descendants(matching: .any)["launch.overlay"].firstMatch.waitForNonExistence(timeout: 45))
        openPlans(app); activate(app.staticTexts[title])
        let notes = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Bike holiday itinerary")).firstMatch
        reveal(notes, app: app, towardsBottom: false)
        XCTAssertEqual(notes.label.trimmingCharacters(in: .whitespacesAndNewlines), "Bike holiday itinerary")
        dismissSaveFeedback(app)
        // New plans default to showing their destinations in Next. Check the saved preference after a
        // cold launch, from the editor without a keyboard covering its last row.
        activate(app.buttons["tripPlans.edit"])
        let savedShowsInNext = app.switches["tripPlans.showsInNext"]
        reveal(savedShowsInNext, app: app)
        XCTAssertEqual(savedShowsInNext.value as? String, "1", "A saved plan keeps showing its destinations in Next")
        capture(app, "Saved plan keeps its destinations in Next after cold launch")
        activate(dialogButton("Cancel", app: app))
        if dialogButton("Discard", app: app).waitForExistence(timeout: 2) { activate(dialogButton("Discard", app: app)) }
        XCTAssertTrue(app.buttons["tripPlans.edit"].waitForExistence(timeout: 10))
        let history = app.buttons["tripPlans.saveHistory"]
        reveal(history, app: app); activate(history)
        dismissSaveFeedback(app)
        let historyConfirmation = app.staticTexts["Completed visits saved to Travel History."]
        reveal(historyConfirmation, app: app)
        XCTAssertTrue(historyConfirmation.exists)
        reveal(history, app: app, towardsBottom: false)
        activate(history)
        dismissSaveFeedback(app)
        capture(app, "Saved itinerary and repeat-safe Travel History handoff after cold launch")
    }
    /// Saving with "Show destinations in Next" on says what reached Next; OK closes the editor.
    private func acknowledgeNextResult(_ prefixes: [String], app: XCUIApplication, _ label: String) {
        let predicate = NSCompoundPredicate(orPredicateWithSubpredicates: prefixes.map {
            NSPredicate(format: "label BEGINSWITH %@", $0)
        })
        let message = app.staticTexts.matching(predicate).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 10), "Saving reports one of \(prefixes)")
        capture(app, label)
        activate(dialogButton("OK", app: app))
        XCTAssertTrue(message.waitForNonExistence(timeout: 10), "OK closes the saved-plan message")
    }
    /// Return on the single-line plan name closes the keyboard, so the editor's last row can scroll into view.
    private func closeNameKeyboard(_ app: XCUIApplication) {
        #if !targetEnvironment(macCatalyst)
        guard app.keyboards.firstMatch.exists else { return }
        app.textFields["tripPlans.name"].typeText("\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "The keyboard closes")
        #endif
    }
    /// Links the first city result for `search` to Day 1 and returns the stop's name.
    private func addLinkedCityStop(_ search: String, app: XCUIApplication) -> String {
        let editFirstDay = app.buttons["tripPlans.editDay.0"]
        reveal(editFirstDay, app: app); activate(editFirstDay)
        let addStop = app.buttons["tripPlans.addStop"]
        reveal(addStop, app: app); activate(addStop)
        if app.buttons["draft.discard"].waitForExistence(timeout: 3) { activate(app.buttons["draft.discard"]) }
        enter(search, into: app.textFields["tripPlans.placeSearch"], app: app)
        app.textFields["tripPlans.placeSearch"].typeText("\n")
        let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tripPlans.searchResult.city:")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 10), "A city result for \(search)")
        reveal(result, app: app); activate(result)
        let name = app.textFields["tripPlans.stopName"].value as? String ?? ""
        XCTAssertFalse(name.isEmpty, "Choosing a city names the stop")
        activate(app.buttons["tripPlans.saveStop"])
        NativeNavigation.back(from: "Day 1", in: app)
        acknowledgeTypingHelp(app)
        return name
    }
    /// A fresh stop editor with an empty search lists the places on the Next map.
    private func nextContains(_ name: String, app: XCUIApplication, _ label: String) -> Bool {
        startNewPlan(app)
        let editFirstDay = app.buttons["tripPlans.editDay.0"]
        reveal(editFirstDay, app: app); activate(editFirstDay)
        let addStop = app.buttons["tripPlans.addStop"]
        reveal(addStop, app: app); activate(addStop)
        if app.buttons["draft.discard"].waitForExistence(timeout: 3) { activate(app.buttons["draft.discard"]) }
        XCTAssertTrue(app.textFields["tripPlans.placeSearch"].waitForExistence(timeout: 10))
        let found = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch.waitForExistence(timeout: 5)
        capture(app, label)
        print("Next suggestions for \(label): \(app.buttons.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty })")
        activate(dialogButton("Cancel", app: app))
        NativeNavigation.back(from: "Day 1", in: app)
        activate(dialogButton("Cancel", app: app))
        if dialogButton("Discard", app: app).waitForExistence(timeout: 2) { activate(dialogButton("Discard", app: app)) }
        XCTAssertTrue(app.buttons["tripPlans.create"].waitForExistence(timeout: 10))
        return found
    }
    /// Tester report (Dec 3, 2026): switching an existing plan to "Show destinations in Next", and
    /// saving a new plan, must both put the plan's linked destinations on the Next map and say so.
    /// A plan whose stops are only typed names must say that nothing could be added.
    func testSavingPlansPutsLinkedDestinationsInNext() throws {
        let app = launch(); defer { app.terminate() }
        openPlans(app)
        // A plan saved without the preference, as every 1.19.0 plan was.
        startNewPlan(app)
        let existing = "QA Next existing " + String(UUID().uuidString.prefix(4))
        enter(existing, into: app.textFields["tripPlans.name"], app: app)
        closeNameKeyboard(app)
        let first = addLinkedCityStop("Porto", app: app)
        closeNameKeyboard(app)
        let toggle = app.switches["tripPlans.showsInNext"]
        reveal(toggle, app: app); NativeNavigation.setToggle(toggle, on: false)
        activate(app.buttons["tripPlans.save"])
        // With the switch off, saving closes the editor without a Next message.
        XCTAssertTrue(app.staticTexts[existing].waitForExistence(timeout: 10))
        XCTAssertFalse(dialogButton("OK", app: app).exists, "No Next message while the switch is off")
        dismissSaveFeedback(app)
        XCTAssertFalse(nextContains(first, app: app, "Next before switching the existing plan on"))
        // Switch it on from the editor and save, as the owner did.
        activate(app.staticTexts[existing])
        activate(app.buttons["tripPlans.edit"])
        reveal(toggle, app: app); NativeNavigation.setToggle(toggle, on: true)
        capture(app, "Existing plan switched to show destinations in Next")
        activate(app.buttons["tripPlans.save"])
        acknowledgeNextResult(["Destinations added to Next: 1"], app: app, "Switching an existing plan on reports the added destination")
        XCTAssertTrue(app.buttons["tripPlans.edit"].waitForExistence(timeout: 10))
        dismissSaveFeedback(app)
        NativeNavigation.back(from: "Trip plan", in: app)
        XCTAssertTrue(nextContains(first, app: app, "Next after switching the existing plan on"),
                      "Saving with the switch on adds \(first) to Next")
        // A new plan keeps the default switch on.
        startNewPlan(app)
        let fresh = "QA Next new " + String(UUID().uuidString.prefix(4))
        enter(fresh, into: app.textFields["tripPlans.name"], app: app)
        closeNameKeyboard(app)
        let second = addLinkedCityStop("Bergen", app: app)
        activate(app.buttons["tripPlans.save"])
        acknowledgeNextResult(["Destinations added to Next: 1"], app: app, "Saving a new plan reports the added destination")
        XCTAssertTrue(app.staticTexts[fresh].waitForExistence(timeout: 10))
        dismissSaveFeedback(app)
        XCTAssertTrue(nextContains(second, app: app, "Next after saving a new plan"),
                      "Saving a new plan adds \(second) to Next")
        // A stop typed without choosing a place cannot reach Next, and saving says so.
        startNewPlan(app)
        let unlinked = "QA Next unlinked " + String(UUID().uuidString.prefix(4))
        enter(unlinked, into: app.textFields["tripPlans.name"], app: app)
        closeNameKeyboard(app)
        let editFirstDay = app.buttons["tripPlans.editDay.0"]
        reveal(editFirstDay, app: app); activate(editFirstDay)
        let addStop = app.buttons["tripPlans.addStop"]
        reveal(addStop, app: app); activate(addStop)
        if app.buttons["draft.discard"].waitForExistence(timeout: 3) { activate(app.buttons["draft.discard"]) }
        enter("Harbour walk", into: app.textFields["tripPlans.stopName"], app: app)
        activate(app.buttons["tripPlans.saveStop"])
        NativeNavigation.back(from: "Day 1", in: app)
        acknowledgeTypingHelp(app)
        activate(app.buttons["tripPlans.save"])
        acknowledgeNextResult(["None of this plan's stops are linked to a place"], app: app,
                              "Saving a plan without linked stops explains that Next did not change")
        XCTAssertTrue(app.staticTexts[unlinked].waitForExistence(timeout: 10))
        dismissSaveFeedback(app)
    }
    /// Tester report (Dec 5, 2026): a stop placed on the map was not linked, so it never reached
    /// Next, and removing a day was hard to find. The map waypoint now offers its city, and a day
    /// can be removed from its row (swipe) or from inside the day.
    func testMapWaypointLinksItsCityAndDaysAreEasyToRemove() throws {
        let app = launch(); defer { app.terminate() }
        openPlans(app); startNewPlan(app)
        let title = "QA Waypoint " + String(UUID().uuidString.prefix(4))
        enter(title, into: app.textFields["tripPlans.name"], app: app)
        closeNameKeyboard(app)
        let editFirstDay = app.buttons["tripPlans.editDay.0"]
        reveal(editFirstDay, app: app); activate(editFirstDay)
        let addStop = app.buttons["tripPlans.addStop"]
        reveal(addStop, app: app); activate(addStop)
        if app.buttons["draft.discard"].waitForExistence(timeout: 3) { activate(app.buttons["draft.discard"]) }
        enter("Hotel on the Avenida", into: app.textFields["tripPlans.stopName"], app: app)
        enter("38.7166", into: app.textFields["tripPlans.latitude"], app: app)
        enter("-9.1399", into: app.textFields["tripPlans.longitude"], app: app)
        dismissNumericKeyboard(app)
        let link = app.buttons["tripPlans.linkWaypointPlace"]
        XCTAssertTrue(link.waitForExistence(timeout: 15), "A waypoint without a place offers its destination")
        reveal(link, app: app, towardsBottom: false)
        XCTAssertTrue(link.label.contains("Lisbon"), "The waypoint offers Lisbon: \(link.label)")
        capture(app, "Map waypoint offers to link its city")
        activate(link)
        XCTAssertTrue(app.buttons["Clear place"].waitForExistence(timeout: 10), "The stop is now linked")
        // The name row sits above the Place section; off-screen form rows leave the hierarchy.
        let stopName = app.textFields["tripPlans.stopName"]
        reveal(stopName, app: app, towardsBottom: false)
        XCTAssertEqual(stopName.value as? String, "Hotel on the Avenida", "Linking keeps the stop's own name")
        capture(app, "Waypoint stop linked to Lisbon")
        activate(app.buttons["tripPlans.saveStop"])
        NativeNavigation.back(from: "Day 1", in: app)
        acknowledgeTypingHelp(app)
        let addDay = app.buttons["tripPlans.addDay"]
        reveal(addDay, app: app); activate(addDay)
        reveal(addDay, app: app); activate(addDay)
        XCTAssertTrue(app.buttons["tripPlans.editDay.2"].waitForExistence(timeout: 10))
        // Remove the third day from inside it.
        let third = app.buttons["tripPlans.editDay.2"]
        reveal(third, app: app); activate(third)
        let removeHere = app.buttons["tripPlans.removeThisDay"]
        reveal(removeHere, app: app); activate(removeHere)
        let confirm = app.buttons["tripPlans.confirmRemoveDay"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        capture(app, "Removing a day from inside it explains where its stops go")
        activate(confirm)
        XCTAssertTrue(app.textFields["tripPlans.name"].waitForExistence(timeout: 10), "Back in the plan editor")
        XCTAssertTrue(app.buttons["tripPlans.editDay.2"].waitForNonExistence(timeout: 10))
        #if !targetEnvironment(macCatalyst)
        // Remove the second day by swiping its row.
        let second = app.buttons["tripPlans.editDay.1"]
        reveal(second, app: app); second.swipeLeft()
        let swipeRemove = app.buttons["tripPlans.removeDay.1"]
        XCTAssertTrue(swipeRemove.waitForExistence(timeout: 10), "Swiping a day reveals Remove day")
        capture(app, "Swipe to remove a day")
        activate(swipeRemove)
        let swipeConfirm = app.buttons["tripPlans.confirmRemoveDay"].firstMatch
        XCTAssertTrue(swipeConfirm.waitForExistence(timeout: 10)); activate(swipeConfirm)
        XCTAssertTrue(app.buttons["tripPlans.editDay.1"].waitForNonExistence(timeout: 10))
        #endif
        XCTAssertTrue(app.buttons["tripPlans.editDay.0"].exists, "The first day and its stop remain")
        activate(app.buttons["tripPlans.save"])
        acknowledgeNextResult(["Destinations added to Next: 1", "No new destinations were added"], app: app,
                              "A linked waypoint stop reaches Next")
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10))
        dismissSaveFeedback(app)
        XCTAssertTrue(nextContains("Lisbon", app: app, "Next after saving a linked waypoint stop"))
    }
    func testUnfinishedPlanRecoveryAndCancellation() {
        let app = launch(); defer { app.terminate() }
        openPlans(app); startNewPlan(app)
        enter("Unfinished cycling plan", into: app.textFields["tripPlans.name"], app: app)
        activate(dialogButton("Cancel", app: app)); activate(dialogButton("Keep Draft", app: app))
        activate(app.buttons["tripPlans.create"])
        XCTAssertTrue(app.buttons["draft.resume"].waitForExistence(timeout: 10))
        capture(app, "Unfinished itinerary recovered without changing visited places")
        activate(app.buttons["draft.resume"])
        XCTAssertEqual(app.textFields["tripPlans.name"].value as? String, "Unfinished cycling plan")
        activate(dialogButton("Cancel", app: app)); activate(dialogButton("Discard", app: app))
        XCTAssertTrue(app.buttons["tripPlans.create"].waitForExistence(timeout: 10))
    }
}
