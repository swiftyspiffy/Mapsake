import CoreLocation
import XCTest
@testable import Mapsake

@MainActor final class MovementRecorderTests: XCTestCase {
    private final class Session: MovementLocationSession {
        // Match the repository workaround for optimized back-deployed actor deinitializers.
        nonisolated deinit {}
        var invalidations = 0
        func invalidate() { invalidations += 1 }
    }
    private final class LocationDriver: CLLocationManager {
        var permission: CLAuthorizationStatus = .authorizedWhenInUse
        var updating = false
        var starts = 0
        var permissionRequests = 0
        override var authorizationStatus: CLAuthorizationStatus { permission }
        override var accuracyAuthorization: CLAccuracyAuthorization { .fullAccuracy }
        override func requestWhenInUseAuthorization() { permissionRequests += 1 }
        override func requestAlwaysAuthorization() { permissionRequests += 1 }
        override func startUpdatingLocation() { updating = true; starts += 1 }
        override func stopUpdatingLocation() { updating = false }
        override func startMonitoringSignificantLocationChanges() {}
        override func stopMonitoringSignificantLocationChanges() {}
        override func startMonitoringVisits() {}
        override func stopMonitoringVisits() {}
    }
    private let keys = [MovementFeature.defaultsKey, "movement.capture.enabled", "movement.capture.quality", "movement.capture.diagnostics", "movement.device", MovementPauseSchedule.deadlineKey, MovementPauseSchedule.gapKey, MovementPauseSchedule.minimumDateKey]
    private var saved: [String: Any] = [:]
    private var recorder: MovementRecorder?
    private var directory: URL!
    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Capture mutations require a disposable simulator")
        #endif
        for key in keys { saved[key] = UserDefaults.standard.object(forKey: key) }
        UserDefaults.standard.set(true, forKey: MovementFeature.defaultsKey)
        UserDefaults.standard.set(true, forKey: "movement.capture.enabled")
        UserDefaults.standard.set("saver", forKey: "movement.capture.quality")
        UserDefaults.standard.removeObject(forKey: "movement.capture.diagnostics")
        for key in [MovementPauseSchedule.deadlineKey, MovementPauseSchedule.gapKey, MovementPauseSchedule.minimumDateKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    override func tearDownWithError() throws {
        recorder?.setEnabled(false); recorder = nil
        for key in keys { UserDefaults.standard.set(saved[key], forKey: key) }
        if let directory, FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }
    private func make(_ driver: LocationDriver, background: Session? = nil, service: Session? = nil,
                      created: @escaping () -> Void = {}) -> MovementRecorder {
        let background = background ?? Session(); let service = service ?? Session()
        let r = MovementRecorder(manager: driver, journalDirectory: directory,
                                 makeBackgroundSession: { created(); return background },
                                 makeServiceSession: { _ in created(); return service })
        recorder = r; return r
    }
    private func location(_ n: Int, since start: Date) -> CLLocation {
        CLLocation(coordinate: CLLocationCoordinate2D(latitude: 37, longitude: -122 + Double(n) * 0.001),
                   altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5, course: 90, speed: 10,
                   timestamp: start.addingTimeInterval(Double(n) * 10))
    }
    func testSaverContinuesBackgroundDeliveryPastOldTwentySecondCutoff() async throws {
        let driver = LocationDriver(); let r = make(driver)
        var points = 0
        r.onBatch = { url in
            let data = try Data(contentsOf: url)
            points += try MovementCodec.decode(data, digest: MovementCodec.checksum(data)).samples.count
            return true
        }
        r.restoreRecording(); r.foreground(); r.background()
        let start = Date.now.addingTimeInterval(-120)
        r.locationManager(driver, didUpdateLocations: [location(0, since: start)])
        // This specifically crosses the old GPS stop timer, rather than inspecting a policy flag.
        try await Task.sleep(for: .seconds(22))
        XCTAssertTrue(driver.updating, "Saver must still subscribe while the UI is backgrounded")
        XCTAssertEqual(driver.distanceFilter, 100)
        r.locationManager(driver, didUpdateLocations: (1...8).map { location($0, since: start) })
        try r.flush()
        XCTAssertEqual(points, 9)
        let counts = try XCTUnwrap(r.diagnosticSnapshot["counts"] as? [String: Int])
        XCTAssertEqual(counts["backgroundReceived"], 9)
        XCTAssertEqual(counts["backgroundAccepted"], 9)
        XCTAssertEqual(driver.permissionRequests, 0)
    }
    func testBackgroundQualityRestartKeepsSessionsUntilExplicitPause() throws {
        let driver = LocationDriver(); let background = Session(); let service = Session()
        var created = 0
        let r = make(driver, background: background, service: service) { created += 1 }
        r.restoreRecording(); r.background()
        XCTAssertEqual(created, 2)
        r.quality = .detailed; r.restart()
        r.quality = .saver; r.restart()
        XCTAssertTrue(driver.updating)
        XCTAssertEqual(created, 2, "A background restart must retain its original sessions")
        XCTAssertEqual(background.invalidations, 0); XCTAssertEqual(service.invalidations, 0)
        r.setEnabled(false)
        XCTAssertFalse(driver.updating)
        XCTAssertEqual(background.invalidations, 1); XCTAssertEqual(service.invalidations, 1)
        r.foreground(); r.restart()
        XCTAssertFalse(driver.updating, "Reopening after explicit pause must not opt in again")
        XCTAssertEqual(created, 2)
    }
    func testColdRestoreRejoinsWhileUsingWithoutStoreOrPermissionPrompt() throws {
        let driver = LocationDriver(); var created = 0
        let r = make(driver) { created += 1 }
        r.restoreRecording()
        XCTAssertTrue(driver.updating)
        XCTAssertEqual(created, 2)
        XCTAssertEqual(driver.permissionRequests, 0)
        r.locationManager(driver, didUpdateLocations: [location(0, since: .now)])
        try r.flush()
        let journal = try MovementJournal(deviceID: "recovered", directory: directory)
        let files = try journal.seal()
        XCTAssertEqual(files.count, 1, "Capture before SwiftData exists must remain durable and unacknowledged")
        let data = try Data(contentsOf: XCTUnwrap(files.first))
        XCTAssertEqual(try MovementCodec.decode(data, digest: MovementCodec.checksum(data)).samples.count, 1)
        var delivered = 0
        r.onBatch = { _ in delivered += 1; return true }
        XCTAssertEqual(delivered, 1, "Store readiness must publish the recovered batch without a UI visit or timer")
        XCTAssertTrue(try journal.seal().isEmpty, "Only the durable-save acknowledgement removes it")
    }
    func testGrantingAlwaysUpgradesServiceWithoutEndingBackgroundSession() {
        let driver = LocationDriver(); let background = Session()
        var backgroundCreations = 0
        var requirements: [Bool] = []
        var services: [Session] = []
        let r = MovementRecorder(manager: driver, journalDirectory: directory,
            makeBackgroundSession: { backgroundCreations += 1; return background },
            makeServiceSession: { always in
                requirements.append(always); let service = Session(); services.append(service); return service
            })
        recorder = r
        r.restoreRecording(); r.background()
        driver.permission = .authorizedAlways
        r.locationManagerDidChangeAuthorization(driver)
        XCTAssertTrue(driver.updating)
        XCTAssertEqual(requirements, [false, true])
        XCTAssertEqual(backgroundCreations, 1)
        XCTAssertEqual(background.invalidations, 0)
        XCTAssertEqual(services[0].invalidations, 1)
        XCTAssertEqual(services[1].invalidations, 0)
        XCTAssertEqual(driver.permissionRequests, 0)
    }
    func testUnrequestedPermissionAndLabsOffNeverStartOrPrompt() {
        let driver = LocationDriver(); driver.permission = .notDetermined
        var created = 0
        let r = make(driver) { created += 1 }
        r.restoreRecording()
        XCTAssertFalse(driver.updating); XCTAssertEqual(driver.permissionRequests, 0); XCTAssertEqual(created, 0)
        XCTAssertFalse(r.motionClientsCreated)
        r.setEnabled(false)
        XCTAssertFalse(r.motionClientsCreated, "Pausing a recorder that never started must not construct Core Motion clients")
        UserDefaults.standard.set(false, forKey: MovementFeature.defaultsKey)
        driver.permission = .authorizedAlways
        r.foreground(); r.restart()
        XCTAssertFalse(driver.updating); XCTAssertFalse(r.enabled); XCTAssertEqual(created, 0)
        XCTAssertFalse(r.motionClientsCreated)
    }
    func testLateLocationAfterPauseIsNeitherAppendedNorCounted() throws {
        let driver = LocationDriver(); let r = make(driver)
        r.restoreRecording(); r.background(); r.setEnabled(false)
        r.locationManager(driver, didUpdateLocations: [location(0, since: .now)])
        try r.flush()
        let counts = try XCTUnwrap(r.diagnosticSnapshot["counts"] as? [String: Int])
        XCTAssertEqual(counts["received", default: 0], 0)
        XCTAssertNil(r.lastObservation)
        XCTAssertEqual(r.pendingBatches, 0)
    }
    func testTimedPauseSurvivesRecorderRecreationAndOffCancelsResuming() {
        let driver = LocationDriver(), first = make(LocationDriver())
        first.restoreRecording()
        let deadline = Date.now.addingTimeInterval(3600)
        first.pause(until: deadline)
        defer { first.setEnabled(false) }
        XCTAssertTrue(first.enabled); XCTAssertTrue(first.isPaused)
        let reopened = make(driver)
        reopened.restoreRecording()
        XCTAssertEqual(reopened.pauseUntil, deadline)
        XCTAssertFalse(driver.updating)
        XCTAssertEqual(driver.permissionRequests, 0)
        reopened.setEnabled(false)
        XCTAssertNil(UserDefaults.standard.object(forKey: MovementPauseSchedule.deadlineKey))
        reopened.resumeNow()
        XCTAssertFalse(reopened.enabled); XCTAssertFalse(driver.updating)
    }
    func testTimedPauseDropsCachedLocationsAndMarksFirstDurableResumePointAsGap() throws {
        let driver = LocationDriver()
        let r = make(driver)
        r.restoreRecording()
        r.pause(until: .now.addingTimeInterval(3600))
        let stale = location(0, since: .now.addingTimeInterval(-60))
        r.locationManager(driver, didUpdateLocations: [stale])
        XCTAssertNil(r.lastObservation)
        r.resumeNow()
        var samples: [MovementSample] = []
        r.onBatch = { url in
            let data = try Data(contentsOf: url)
            samples += try MovementCodec.decode(data, digest: MovementCodec.checksum(data)).samples
            return true
        }
        r.locationManager(driver, didUpdateLocations: [stale, location(0, since: .now)])
        try r.flush()
        XCTAssertEqual(samples.count, 1)
        XCTAssertEqual(samples.first?.gapBefore, true)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: MovementPauseSchedule.gapKey))
    }

}
