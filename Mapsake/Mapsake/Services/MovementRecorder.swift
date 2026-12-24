import Foundation
import CoreLocation
import CoreMotion
import Observation
import OSLog
#if os(iOS)
import UIKit
#endif

@MainActor protocol MovementLocationSession: AnyObject {
    func invalidate()
}
extension CLBackgroundActivitySession: MovementLocationSession {}
extension CLServiceSession: MovementLocationSession {}

/// Device-local opt-in. The app owns this service for its entire lifetime, independent of any map.
@Observable @MainActor final class MovementRecorder: NSObject, CLLocationManagerDelegate {
    static let shared = MovementRecorder()
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Mapsake", category: "movement")
    private(set) var enabled = MovementFeature.isEnabled() && UserDefaults.standard.bool(forKey: "movement.capture.enabled")
    private(set) var pauseUntil: Date? = UserDefaults.standard.object(forKey: MovementPauseSchedule.deadlineKey) as? Date
    var isPaused: Bool { enabled && pauseUntil.map { $0 > .now } == true }
    private var pauseTask: Task<Void, Never>?
    private(set) var lastObservation: Date?
    private(set) var status = String(localized: "Off")
    private(set) var pendingBatches = 0
    var quality = MovementQuality(rawValue: UserDefaults.standard.string(forKey: "movement.capture.quality") ?? "") ?? .balanced {
        didSet { UserDefaults.standard.set(quality.rawValue, forKey: "movement.capture.quality") }
    }
    var onBatch: ((URL) throws -> Bool)? {
        didSet {
            // Early restoration can seal files before SwiftData/Watch delivery is ready.
            // Hand them off immediately when the durable-save handler becomes available.
            guard configured else { return }
            do { try flush() } catch { fail(error) }
        }
    }
    private let manager: CLLocationManager
    private let journalDirectory: URL?
    private let makeBackgroundSession: () -> any MovementLocationSession
    private let makeServiceSession: (Bool) -> any MovementLocationSession
    #if !targetEnvironment(macCatalyst)
    // Construct Core Motion clients only after the user enables recording.
    // Even stopping an unused client can cause a system authorization prompt.
    private var motion: CMMotionActivityManager?
    private var pedometer: CMPedometer?
    #endif
    private var journal: MovementJournal?
    private var liveTask: Task<Void, Never>?
    private var maintenanceTask: Task<Void, Never>?
    private var backgroundSession: (any MovementLocationSession)?
    private var serviceSession: (any MovementLocationSession)?
    private var serviceAlways = false
    private var backgroundDiagnosticsTask: Task<Void, Never>?
    private var serviceDiagnosticsTask: Task<Void, Never>?
    private var recoveryTask: Task<Void, Never>?
    private var previous: MovementSample?
    private var count = 0
    private var stableMode = MovementMode.unknown
    private var proposedMode = MovementMode.unknown
    private var proposedSince = Date.distantPast
    private var motionConfidence = 0
    private var streamFailures = 0
    private var lastDeliveryLog = Date.distantPast
    private var lastBackgroundDeliveryLog = Date.distantPast
    private var captureCounts = UserDefaults.standard.dictionary(forKey: "movement.capture.diagnostics") as? [String: Int] ?? [:]
    private var sessionDiagnostics: [String: Int] = [:]
    private var steps = 0
    private var totalSteps = 0
    private var configured = false
    private var isForeground = false
    private var needsRestart = false
    private var activeQuality: MovementQuality?
    private var captureSession = UUID()
    private(set) var permission: CLAuthorizationStatus = .notDetermined
    private(set) var latestMode: MovementMode = .unknown
    var canCapture: Bool {
        #if targetEnvironment(macCatalyst)
        false
        #elseif os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        true
        #endif
    }
    override convenience init() {
        self.init(manager: CLLocationManager(), journalDirectory: nil,
                  makeBackgroundSession: { CLBackgroundActivitySession() },
                  makeServiceSession: { CLServiceSession(authorization: $0 ? .always : .whenInUse) })
    }
    init(manager: CLLocationManager, journalDirectory: URL?,
         makeBackgroundSession: @escaping () -> any MovementLocationSession,
         makeServiceSession: @escaping (Bool) -> any MovementLocationSession) {
        self.manager = manager; self.journalDirectory = journalDirectory
        self.makeBackgroundSession = makeBackgroundSession; self.makeServiceSession = makeServiceSession
        super.init(); permission = manager.authorizationStatus; manager.delegate = self
        if !MovementFeature.isEnabled() { UserDefaults.standard.set(false, forKey: "movement.capture.enabled") }
    }
    /// Rejoin Core Location before opening SwiftData/CloudKit or constructing any scene.
    /// A persisted opt-in can restore a When In Use session too; this never requests new consent.
    func restoreRecording() {
        guard enabled, MovementFeature.isEnabled(), canCapture else { return }
        trace("movement.restore", "started", status: Int(permission.rawValue))
        configure()
    }
    var diagnosticSnapshot: [String: Any] {
        ["counts": captureCounts, "foreground": isForeground, "streamActive": liveTask != nil,
         "motionClientsCreated": motionClientsCreated,
         "backgroundSessionHeld": backgroundSession != nil, "serviceSessionHeld": serviceSession != nil,
         "sessionDiagnosticFlags": sessionDiagnostics, "effectiveQuality": effectiveQuality.rawValue,
         "reducedAccuracy": manager.accuracyAuthorization == .reducedAccuracy]
    }
    var motionClientsCreated: Bool {
        #if targetEnvironment(macCatalyst)
        false
        #else
        motion != nil || pedometer != nil
        #endif
    }
    private func increment(_ key: String, by value: Int = 1) { captureCounts[key, default: 0] += value }
    private func persistCounts() { UserDefaults.standard.set(captureCounts, forKey: "movement.capture.diagnostics") }
    private func trace(_ operation: StaticString, _ outcome: StaticString, count: Int? = nil,
                       status: Int? = nil, error: Error? = nil) {
        #if os(iOS)
        Log.feature(operation, outcome, count: count, status: status, error: error)
        #else
        // Watch keeps its own unified-log subsystem; phone feedback never reads the Watch log.
        Self.log.notice("\(String(describing: operation), privacy: .public) \(String(describing: outcome), privacy: .public) count=\(count ?? 0, privacy: .public) status=\(status ?? 0, privacy: .public)")
        if let error { Self.log.error("Movement failure code=\((error as NSError).code, privacy: .public)") }
        #endif
    }
    func configure() {
        guard MovementFeature.isEnabled() else { setEnabled(false); return }
        guard !configured, canCapture else { return }
        do {
            let defaults = UserDefaults.standard
            #if os(watchOS)
            let prefix = "watch:"
            #else
            let prefix = "phone:"
            #endif
            let device = defaults.string(forKey: "movement.device") ?? prefix + UUID().uuidString
            defaults.set(device, forKey: "movement.device")
            journal = try MovementJournal(deviceID: device, directory: journalDirectory)
            configured = true
            trace("movement.configure", "succeeded")
            try flush()
        } catch { fail(error) }
        guard configured else { return }
        #if os(iOS) || os(watchOS)
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.restart() }
        }
        NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.restart() }
        }
        #endif
        #if os(iOS)
        // Recovery never requests permission on a background launch.
        if enabled { start() }
        #endif
    }
    func pause(until deadline: Date) {
        guard enabled, canCapture, deadline > .now else { return }
        pauseTask?.cancel(); pauseTask = nil
        pauseUntil = deadline
        UserDefaults.standard.set(deadline, forKey: MovementPauseSchedule.deadlineKey)
        UserDefaults.standard.set(true, forKey: MovementPauseSchedule.gapKey)
        stop()
        previous = nil; steps = 0
        _ = pauseAllowsCapture()
        trace("movement.pause", "scheduled")
    }
    func resumeNow() {
        guard enabled else { return }
        clearPause(markResume: true)
        start()
        trace("movement.pause", "resumed")
    }
    private func clearPause(markResume: Bool) {
        pauseTask?.cancel(); pauseTask = nil; pauseUntil = nil
        UserDefaults.standard.removeObject(forKey: MovementPauseSchedule.deadlineKey)
        if markResume { UserDefaults.standard.set(Date.now, forKey: MovementPauseSchedule.minimumDateKey) }
    }
    private func pauseAllowsCapture(now: Date = .now) -> Bool {
        guard let deadline = pauseUntil else { return true }
        guard deadline > now else { clearPause(markResume: true); return true }
        status = String(localized: "Paused until \(deadline.formatted(date: .abbreviated, time: .shortened))")
        if pauseTask == nil {
            pauseTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(max(0.01, deadline.timeIntervalSinceNow))) } catch { return }
                guard let self else { return }
                self.pauseTask = nil
                self.start()
            }
        }
        return false
    }
    func setEnabled(_ value: Bool) {
        guard !value || (canCapture && MovementFeature.isEnabled()) else { return }
        if !value {
            if enabled { UserDefaults.standard.set(true, forKey: MovementPauseSchedule.gapKey) }
            clearPause(markResume: false)
        } else if !enabled {
            UserDefaults.standard.set(Date.now, forKey: MovementPauseSchedule.minimumDateKey)
        }
        enabled = value; UserDefaults.standard.set(value, forKey: "movement.capture.enabled")
        trace("movement.capture", value ? "enabled" : "disabled")
        if value {
            if manager.authorizationStatus == .notDetermined { status = String(localized: "Location permission needed"); manager.requestWhenInUseAuthorization() }
            else { start() }
        } else { stop(); status = String(localized: "Off") }
    }
    func requestBackgroundPermission() {
        #if os(iOS)
        guard enabled, manager.authorizationStatus == .authorizedWhenInUse else { return }
        manager.requestAlwaysAuthorization()
        #endif
    }
    func discardHistory() throws {
        guard !enabled else { throw CocoaError(.fileWriteUnknown) }
        try journal?.discardHistory()
        clearPause(markResume: false)
        UserDefaults.standard.removeObject(forKey: MovementPauseSchedule.gapKey)
        UserDefaults.standard.removeObject(forKey: MovementPauseSchedule.minimumDateKey)
        previous = nil; count = 0; steps = 0; pendingBatches = 0; lastObservation = nil
        stableMode = .unknown; proposedMode = .unknown; motionConfidence = 0; totalSteps = 0
    }
    func foreground() {
        isForeground = true
        trace("movement.lifecycle", "foreground")
        guard MovementFeature.isEnabled() else {
            if enabled { setEnabled(false) }
            return
        }
        if !configured { configure() }
        guard configured else { return }
        if needsRestart { needsRestart = false; restart() }
        if enabled && liveTask == nil { start() }
        do { try flush() } catch { fail(error) }
    }
    func background() {
        isForeground = false
        trace("movement.lifecycle", "background", count: captureCounts["accepted", default: 0])
        // A paused stream may never wake the five-minute task. Publish its durable tail now.
        do { try flush() } catch { fail(error) }
    }
    func restart() {
        guard enabled else { return }
        increment("restarts")
        #if os(watchOS)
        if !isForeground && backgroundSession == nil && ProcessInfo.processInfo.thermalState != .critical { needsRestart = true; return }
        #endif
        // An ongoing feature owns its sessions across power/quality changes, including heat
        // pauses. Invalidating them in the background can prevent a When In Use restart.
        stop(invalidateSessions: false); start()
    }
    private var effectiveQuality: MovementQuality {
        if ProcessInfo.processInfo.isLowPowerModeEnabled || ProcessInfo.processInfo.thermalState == .serious { return .saver }
        return quality
    }
    private func start() {
        guard MovementFeature.isEnabled(), canCapture, enabled, journal != nil else { return }
        guard pauseAllowsCapture() else { return }
        #if os(watchOS)
        guard isForeground || backgroundSession != nil else { status = String(localized: "Reopen Movement to resume"); trace("movement.capture", "watch_session_required"); return }
        #endif
        guard permission == .authorizedAlways || permission == .authorizedWhenInUse else {
            status = String(localized: "Location permission needed"); trace("movement.capture", "permission_required", status: Int(permission.rawValue)); return
        }
        guard ProcessInfo.processInfo.thermalState != .critical else { status = String(localized: "Paused for temperature"); trace("movement.capture", "thermal_pause"); return }
        guard liveTask == nil else { return }
        #if os(iOS)
        let wantsAlways = permission == .authorizedAlways
        #else
        let wantsAlways = false
        #endif
        if serviceSession != nil && serviceAlways != wantsAlways {
            serviceDiagnosticsTask?.cancel(); serviceDiagnosticsTask = nil
            serviceSession?.invalidate(); serviceSession = nil
        }
        if serviceSession == nil { serviceSession = makeServiceSession(wantsAlways); serviceAlways = wantsAlways }
        if backgroundSession == nil { backgroundSession = makeBackgroundSession() }
        observeSessionDiagnostics()
        let session = UUID(); captureSession = session
        manager.allowsBackgroundLocationUpdates = true
        #if os(iOS)
        manager.showsBackgroundLocationIndicator = true
        if CLLocationManager.significantLocationChangeMonitoringAvailable() { manager.startMonitoringSignificantLocationChanges() }
        manager.startMonitoringVisits()
        #endif
        #if !targetEnvironment(macCatalyst)
        if CMMotionActivityManager.isActivityAvailable() {
            let motion = motion ?? CMMotionActivityManager()
            self.motion = motion
            motion.startActivityUpdates(to: .main) { [weak self] activity in
                guard let activity else { return }
                Task { @MainActor in
                    guard let self, self.captureSession == session else { return }
                    self.apply(activity)
                }
            }
        }
        if CMPedometer.isStepCountingAvailable() {
            let pedometer = pedometer ?? CMPedometer()
            self.pedometer = pedometer
            totalSteps = 0; steps = 0
            pedometer.startUpdates(from: .now) { [weak self] data, _ in
                guard let data else { return }
                Task { @MainActor in
                    guard let self, self.enabled, self.captureSession == session, self.activeQuality != nil else { return }
                    let total = data.numberOfSteps.intValue
                    self.steps += max(0, total - self.totalSteps); self.totalSteps = total
                }
            }
        }
        #endif
        let quality = effectiveQuality; activeQuality = quality
        if quality == .balanced {
            liveTask = Task { [weak self] in
                do {
                    for try await update in CLLocationUpdate.liveUpdates(.default) {
                        guard let self, !Task.isCancelled, self.enabled, self.captureSession == session else { return }
                        if update.authorizationDenied || update.authorizationRestricted { self.status = String(localized: "Location permission needed") }
                        else if update.locationUnavailable || update.insufficientlyInUse { self.status = String(localized: "Signal interrupted") }
                        if let location = update.location {
                            self.streamFailures = 0
                            self.receive(location, stationary: update.stationary, reduced: update.accuracyLimited)
                        }
                        self.recordSessionDiagnostic(source: "movement.liveSession", denied: update.authorizationDenied || update.authorizationRestricted,
                                                     insufficient: update.insufficientlyInUse,
                                                     sessionRequired: update.serviceSessionRequired,
                                                     unavailable: update.locationUnavailable, approximate: update.accuracyLimited)
                    }
                    self?.streamEnded(session: session)
                } catch {
                    guard !Task.isCancelled, self?.captureSession == session else { return }
                    self?.trace("movement.liveStream", "failed", error: error)
                    self?.streamEnded(session: session)
                }
            }
        } else {
            manager.desiredAccuracy = quality == .detailed ? kCLLocationAccuracyBest : kCLLocationAccuracyHundredMeters
            manager.distanceFilter = quality == .detailed ? 10 : 100
            #if !os(watchOS)
            manager.pausesLocationUpdatesAutomatically = false
            #endif
            // Saver changes precision and distance, not whether updates remain subscribed.
            // The old 20-second burst stopped GPS and depended on rare visit/cell events to wake it.
            manager.startUpdatingLocation()
            // Retain a task as the running marker, without waking it for sample polling.
            liveTask = Task { try? await Task.sleep(for: .seconds(31_536_000)) }
        }
        status = String(localized: "Recording")
        trace("movement.capture", "started", status: Int(permission.rawValue))
        trace("movement.quality", effectiveQuality == .saver ? "saver" : effectiveQuality == .detailed ? "detailed" : "balanced")
        maintenanceTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(300)) } catch { return }
                guard let self else { return }
                do { try self.flush() } catch { self.fail(error); self.stop(); return }
                if ProcessInfo.processInfo.thermalState == .critical { self.restart(); return }
                if self.activeQuality != self.effectiveQuality { self.restart(); return }
            }
        }
    }
    private func stop(invalidateSessions: Bool = true) {
        if liveTask != nil { trace("movement.capture", "stopped") }
        captureSession = UUID()
        liveTask?.cancel(); liveTask = nil; maintenanceTask?.cancel(); maintenanceTask = nil
        recoveryTask?.cancel(); recoveryTask = nil; manager.stopUpdatingLocation()
        #if os(iOS)
        manager.stopMonitoringVisits(); manager.stopMonitoringSignificantLocationChanges()
        #endif
        #if !targetEnvironment(macCatalyst)
        motion?.stopActivityUpdates(); pedometer?.stopUpdates()
        #endif
        if invalidateSessions {
            backgroundDiagnosticsTask?.cancel(); backgroundDiagnosticsTask = nil
            serviceDiagnosticsTask?.cancel(); serviceDiagnosticsTask = nil
            backgroundSession?.invalidate(); backgroundSession = nil
            serviceSession?.invalidate(); serviceSession = nil
            sessionDiagnostics = [:]
        }
        activeQuality = nil
        do { try flush() } catch { fail(error) }
    }
    private func streamEnded(session: UUID) {
        guard captureSession == session, enabled else { return }
        liveTask = nil; status = String(localized: "Signal interrupted")
        increment("streamInterruptions"); persistCounts()
        trace("movement.liveStream", "ended", count: streamFailures)
        // Bound retries, and retain the session that already authorizes background work.
        guard streamFailures < 3 else { return }
        streamFailures += 1
        recoveryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard let self, self.captureSession == session, self.enabled else { return }
            self.restart()
        }
    }
    private func recordSessionDiagnostic(source: StaticString, denied: Bool, insufficient: Bool, sessionRequired: Bool,
                                         unavailable: Bool = false, approximate: Bool = false) {
        let flags = (denied ? 1 : 0) | (insufficient ? 2 : 0) | (sessionRequired ? 4 : 0)
            | (unavailable ? 8 : 0) | (approximate ? 16 : 0)
        let key = String(describing: source)
        guard flags != sessionDiagnostics[key] else { return }
        sessionDiagnostics[key] = flags
        trace(source, flags == 0 ? "ready" : "limited", status: flags)
    }
    private func observeSessionDiagnostics() {
        #if !targetEnvironment(macCatalyst)
        if serviceDiagnosticsTask == nil, let session = serviceSession as? CLServiceSession {
            serviceDiagnosticsTask = Task { [weak self] in
                do {
                    for try await diagnostic in session.diagnostics {
                        guard !Task.isCancelled, let self else { return }
                        self.recordSessionDiagnostic(source: "movement.serviceSession", denied: diagnostic.authorizationDenied || diagnostic.authorizationRestricted,
                            insufficient: diagnostic.insufficientlyInUse, sessionRequired: diagnostic.serviceSessionRequired)
                    }
                } catch { if !Task.isCancelled { self?.trace("movement.serviceDiagnostics", "failed", error: error) } }
            }
        }
        if backgroundDiagnosticsTask == nil, let session = backgroundSession as? CLBackgroundActivitySession {
            backgroundDiagnosticsTask = Task { [weak self] in
                do {
                    for try await diagnostic in session.diagnostics {
                        guard !Task.isCancelled, let self else { return }
                        self.recordSessionDiagnostic(source: "movement.backgroundSession", denied: diagnostic.authorizationDenied || diagnostic.authorizationRestricted,
                            insufficient: diagnostic.insufficientlyInUse, sessionRequired: diagnostic.serviceSessionRequired)
                    }
                } catch { if !Task.isCancelled { self?.trace("movement.backgroundDiagnostics", "failed", error: error) } }
            }
        }
        #endif
    }
    #if !targetEnvironment(macCatalyst)
    private func apply(_ activity: CMMotionActivity) {
        guard enabled, activeQuality != nil else { return }
        let mode: MovementMode
        if activity.automotive { mode = .vehicle }
        else if activity.cycling { mode = .cycling }
        else if activity.running { mode = .running }
        else if activity.walking { mode = .walking }
        else if activity.stationary { mode = .stationary }
        else { mode = .unknown }
        motionConfidence = activity.confidence.rawValue
        if proposedMode != mode { proposedMode = mode; proposedSince = .now }
        // Multiple observations or elapsed time are necessary before changing a broad mode.
        if Date.now.timeIntervalSince(proposedSince) >= 30 && activity.confidence != .low { stableMode = mode }
    }
    #endif
    private func receive(_ location: CLLocation, stationary: Bool = false, reduced: Bool = false, visit: Bool = false) {
        guard MovementFeature.isEnabled(), enabled, !isPaused, activeQuality != nil else { return }
        if let minimum = UserDefaults.standard.object(forKey: MovementPauseSchedule.minimumDateKey) as? Date,
           location.timestamp < minimum { return }
        increment("received")
        if !isForeground { increment("backgroundReceived") }
        if Date.now.timeIntervalSince(isForeground ? lastDeliveryLog : lastBackgroundDeliveryLog) >= 60 {
            trace("movement.locationDelivery", isForeground ? "foreground" : "background", count: captureCounts["received", default: 0])
            if isForeground { lastDeliveryLog = .now } else { lastBackgroundDeliveryLog = .now }
            persistCounts()
        }
        if let free = try? journal?.directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           free < 50 * 1024 * 1024 { status = String(localized: "Paused: storage is low"); trace("movement.capture", "storage_pause"); stop(); return }
        #if !targetEnvironment(macCatalyst)
        if motionConfidence > 0 && Date.now.timeIntervalSince(proposedSince) >= 30 { stableMode = proposedMode }
        #endif
        var sample = MovementSample(date: location.timestamp, latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude, accuracy: location.horizontalAccuracy,
            speed: location.speed >= 0 ? location.speed : nil, course: location.course >= 0 ? location.course : nil,
            altitude: location.verticalAccuracy >= 0 ? location.altitude : nil,
            verticalAccuracy: location.verticalAccuracy >= 0 ? location.verticalAccuracy : nil,
            mode: stationary && ![MovementMode.vehicle, .car, .train, .ferry, .plane].contains(stableMode) ? .stationary : stableMode, confidence: motionConfidence,
            offset: TimeZone.current.secondsFromGMT(for: location.timestamp), reducedAccuracy: reduced || manager.accuracyAuthorization == .reducedAccuracy,
            stationary: stationary || stableMode == .stationary, visit: visit)
        if (sample.mode == .walking || sample.mode == .running), (sample.speed ?? 0) > 8 { sample.mode = .unknown }
        #if os(watchOS)
        // GPS fallback supplies only the broad Vehicle category.
        if sample.mode == .unknown, let speed = sample.speed, speed >= 8 { sample.mode = .vehicle }
        #endif
        guard MovementEngine.accept(sample, after: previous, now: .now) else { increment("filtered"); return }
        #if os(iOS)
        let lease = BackgroundFileAccessLease(name: "mapsake.movement.append"); defer { lease.finish() }
        #endif
        do {
            sample.steps = steps > 0 ? steps : nil
            if UserDefaults.standard.bool(forKey: MovementPauseSchedule.gapKey) { sample.gapBefore = true }
            guard let journal else { return }
            try journal.append(sample)
            UserDefaults.standard.removeObject(forKey: MovementPauseSchedule.gapKey)
             previous = sample; steps = 0; count += 1; lastObservation = sample.date; latestMode = sample.mode
            increment("accepted")
            if !isForeground { increment("backgroundAccepted") }
            status = sample.mode == .stationary ? String(localized: "Waiting for movement") : String(localized: "Recording")
            if count >= MovementDefaults.maxSamples { try flush() }
        } catch { fail(error); stop() }
    }
    func flush() throws {
        persistCounts()
        guard let journal else { return }
        #if os(iOS)
        let lease = BackgroundFileAccessLease(name: "mapsake.movement.seal"); defer { lease.finish() }
        #endif
        let files = try journal.seal(); count = 0; pendingBatches = files.count
        if !files.isEmpty { trace("movement.flush", "sealed", count: files.count) }
        for file in files {
            if try onBatch?(file) == true {
                guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { continue }
                try journal.acknowledge(id); pendingBatches -= 1
            }
        }
    }
    func acknowledge(_ id: UUID) { do { try journal?.acknowledge(id); try flush() } catch { fail(error) } }
    private func fail(_ error: Error? = nil) { status = String(localized: "Recording needs attention"); trace("movement.storage", "failed", error: error) }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let previousPermission = permission
        permission = manager.authorizationStatus
        if permission != previousPermission { trace("movement.authorization", "changed", status: Int(permission.rawValue)) }
        guard enabled else { return }
        if permission == .authorizedAlways || permission == .authorizedWhenInUse {
            if previousPermission != permission { restart() } else { start() }
        }
        else if permission == .denied || permission == .restricted { stop(); status = String(localized: "Location permission needed") }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // Significant-change delivery can wake a recorder whose live sequence ended.
        if enabled && liveTask == nil { start() }
        for location in locations.sorted(by: { $0.timestamp < $1.timestamp }) { receive(location) }
    }
    #if os(iOS)
    func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        guard MovementFeature.isEnabled(), enabled, !isPaused, activeQuality != nil, visit.horizontalAccuracy >= 0, visit.horizontalAccuracy <= 100 else { return }
        guard let journal else { return }
        let minimum = UserDefaults.standard.object(forKey: MovementPauseSchedule.minimumDateKey) as? Date ?? .distantPast
        var points = Set([visit.arrivalDate, visit.departureDate].filter { $0 != .distantPast && $0 != .distantFuture && $0 >= minimum }).sorted().map {
            MovementSample(date: $0, latitude: visit.coordinate.latitude, longitude: visit.coordinate.longitude,
                accuracy: visit.horizontalAccuracy, mode: .stationary, confidence: 2,
                offset: TimeZone.current.secondsFromGMT(for: $0), stationary: true, visit: true)
        }
        do {
            if !points.isEmpty {
                if UserDefaults.standard.bool(forKey: MovementPauseSchedule.gapKey) { points[0].gapBefore = true }
                var packet = MovementPacket(deviceID: journal.deviceID, samples: points)
                if points.count == 2 { packet.measures = [MovementEngine.measure(points[0], points[1])] }
                _ = try journal.enqueue(packet)
                UserDefaults.standard.removeObject(forKey: MovementPauseSchedule.gapKey)
                try flush()
            }
        } catch { fail(error) }
    }
    #endif
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        status = String(localized: "Signal interrupted"); trace("movement.locationDelivery", "failed", error: error)
    }
}
