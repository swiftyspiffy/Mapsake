//
//  WatchConnectivityManager.swift
//  MapsakeWatch
//
//  Receives the phone's stats snapshot over WatchConnectivity, persists it to the
//  watch App Group (so the complication can read it), and publishes it to the UI.
//

import SwiftUI
import WatchConnectivity
import WidgetKit
import OSLog

@Observable
final class WatchConnectivityManager: NSObject, WCSessionDelegate {
    var snapshot: WatchSnapshot = WatchStore.load()

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Mapsake", category: "watch")

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func sendMovement(_ url: URL) {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        guard !session.outstandingFileTransfers.contains(where: { $0.file.fileURL.lastPathComponent == url.lastPathComponent }) else { return }
        session.transferFile(url, metadata: ["movement": true])
        Task { @MainActor in self.sendMovementStatus(); self.sendPendingMovementConsent() }
    }
    @MainActor func setMovementVisitConsent(_ enabled: Bool) {
        UserDefaults.standard.set(["enabled": enabled, "stamp": Date.now.timeIntervalSince1970], forKey: "movement.pendingConsent")
        sendPendingMovementConsent()
    }
    @MainActor private func sendPendingMovementConsent() {
        let session = WCSession.default
        guard session.activationState == .activated, let values = UserDefaults.standard.dictionary(forKey: "movement.pendingConsent"),
              let enabled = values["enabled"] as? Bool, let stamp = values["stamp"] as? Double,
              !session.outstandingUserInfoTransfers.contains(where: { ($0.userInfo["movementConsentStamp"] as? Double) == stamp }) else { return }
        session.transferUserInfo(["movementVisitConsent": enabled, "movementConsentStamp": stamp])
    }
    @MainActor func sendMovementStatus() {
        sendPendingMovementConsent()
        guard WCSession.default.activationState == .activated else { return }
        let r = MovementRecorder.shared
        WCSession.default.transferUserInfo(["movementPending": r.pendingBatches, "movementEnabled": r.enabled,
                                           "movementLast": r.lastObservation?.timeIntervalSince1970 ?? 0])
    }
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        if let stamp = userInfo["movementConsentAck"] as? Double,
           UserDefaults.standard.dictionary(forKey: "movement.pendingConsent")?["stamp"] as? Double == stamp {
            UserDefaults.standard.removeObject(forKey: "movement.pendingConsent")
        }
        if let data = userInfo["movementPreferences"] as? Data, let prefs = try? JSONDecoder().decode(MovementPreferences.self, from: data) {
            UserDefaults.standard.set(data, forKey: "movement.preferences")
            Task { @MainActor in
                if MovementRecorder.shared.quality != prefs.quality {
                    MovementRecorder.shared.quality = prefs.quality; MovementRecorder.shared.restart()
                }
            }
        }
        guard let raw = userInfo["movementAck"] as? String, let id = UUID(uuidString: raw) else { return }
        Task { @MainActor in MovementRecorder.shared.acknowledge(id); self.sendMovementStatus() }
    }
    private func apply(_ context: [String: Any]) {
        let movementEnabled = context["movementFeatureEnabled"] as? Bool ?? false
        DispatchQueue.main.async {
            UserDefaults.standard.set(movementEnabled, forKey: MovementFeature.defaultsKey)
            if movementEnabled { MovementRecorder.shared.configure() }
            else { MovementRecorder.shared.setEnabled(false) }
            Self.log.notice("Movement Labs availability \(movementEnabled, privacy: .public)")
        }
        guard let data = context["snapshot"] as? Data else { return }
        WatchStore.save(data)
        if let s = try? JSONDecoder().decode(WatchSnapshot.self, from: data) {
            DispatchQueue.main.async { self.snapshot = s }
            Self.log.info("Applied phone snapshot: \(s.visitedCount, privacy: .public) visited, \(s.worldPercent, privacy: .public)%")
        } else {
            Self.log.error("Failed to decode WatchSnapshot from received context")
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if let error { Self.log.error("WCSession activation failed: \(error.localizedDescription, privacy: .public)") }
        else { Self.log.info("WCSession activated (state \(activationState.rawValue, privacy: .public))") }
        // The most recent application context is available once activated.
        DispatchQueue.main.async { self.apply(session.receivedApplicationContext); self.sendPendingMovementConsent() }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Self.log.info("Received application context from phone")
        apply(applicationContext)
    }
}
