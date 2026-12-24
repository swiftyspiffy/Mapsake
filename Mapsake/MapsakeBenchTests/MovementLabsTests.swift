import XCTest
@testable import Mapsake

@MainActor final class MovementLabsTests: XCTestCase {
    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Labs preference mutations require a disposable simulator")
        #endif
    }

    func testMovementIsVisibleByDefaultButRecordingRemainsOptInAndExplicitOffIsRespected() throws {
        let suite = "MovementLabsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(MovementFeature.isEnabled(in: defaults))
        XCTAssertFalse(defaults.bool(forKey: "movement.capture.enabled"))
        defaults.set(true, forKey: "movement.capture.enabled")
        defaults.set(true, forKey: "map.movementRoutes")
        defaults.set(true, forKey: "movement.discovered")
        XCTAssertTrue(MovementFeature.isEnabled(in: defaults))
        defaults.set(false, forKey: MovementFeature.defaultsKey)
        XCTAssertFalse(MovementFeature.isEnabled(in: defaults), "An explicit choice to hide Movement survives the new default")
        defaults.set("NO", forKey: MovementFeature.defaultsKey)
        XCTAssertFalse(MovementFeature.isEnabled(in: defaults), "Respect UserDefaults boolean semantics for existing overrides")
        defaults.set(true, forKey: MovementFeature.defaultsKey)
        XCTAssertTrue(MovementFeature.isEnabled(in: defaults))
    }

    func testLabsControlsSettingsDiscoveryAndCannotBeEnabledBySettingsImport() throws {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: MovementFeature.defaultsKey)
        defer { defaults.set(previous, forKey: MovementFeature.defaultsKey) }
        for enabled in [false, true, false] {
            defaults.set(enabled, forKey: MovementFeature.defaultsKey)
            let ids = Set(SettingsSafetyCatalog.searchableFeatures.map(\.id))
            XCTAssertEqual(ids.contains("movementData"), enabled)
            XCTAssertEqual(ids.contains("movementDashboard"), enabled)
            XCTAssertTrue(ids.contains("feedback"))
            XCTAssertTrue(ids.contains("manageData"))
        }
        XCTAssertFalse(SettingsSafetyCatalog.isSafePreferenceKey(MovementFeature.defaultsKey))
        XCTAssertFalse(SettingsSafetyCatalog.allPreferenceKeys.contains(MovementFeature.defaultsKey))
        for hasPlaces in [false, true] {
            let hidden = FeatureTour.steps(hasPlaces: hasPlaces, movementEnabled: false)
            let shown = FeatureTour.steps(hasPlaces: hasPlaces, movementEnabled: true)
            XCTAssertFalse(hidden.contains { $0.anchor == .movement })
            XCTAssertEqual(hidden.map(\.anchor), shown.filter { $0.anchor != .movement }.map(\.anchor))
        }
    }

    func testOldRecordingOptInIsPausedAndCannotRestartWhileLabsIsOff() {
        let defaults = UserDefaults.standard
        let previousLabs = defaults.object(forKey: MovementFeature.defaultsKey)
        let previousCapture = defaults.object(forKey: "movement.capture.enabled")
        defer {
            defaults.set(previousLabs, forKey: MovementFeature.defaultsKey)
            defaults.set(previousCapture, forKey: "movement.capture.enabled")
        }
        defaults.set(false, forKey: MovementFeature.defaultsKey)
        defaults.set(true, forKey: "movement.capture.enabled")
        let recorder = MovementRecorder()
        XCTAssertFalse(recorder.enabled)
        recorder.configure()
        XCTAssertFalse(defaults.bool(forKey: "movement.capture.enabled"))
        recorder.setEnabled(true)
        recorder.foreground()
        recorder.restart()
        XCTAssertFalse(recorder.enabled)
        XCTAssertNil(recorder.lastObservation)
        XCTAssertEqual(recorder.pendingBatches, 0)
    }
}
