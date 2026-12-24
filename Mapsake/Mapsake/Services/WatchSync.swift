//
//  WatchSync.swift
//  Mapsake
//
//  Sends a compact stats snapshot to the paired Apple Watch over WatchConnectivity.
//  App Groups don't span devices, so the phone computes everything (counts honor the
//  user's settings; colors honor customization) and transfers the latest state; the
//  watch app + its complication render it. Mirrors the widget's app-owns-computation model.
//

import Foundation
import OSLog

#if !targetEnvironment(macCatalyst)
import WatchConnectivity

final class WatchSync: NSObject, @unchecked Sendable {
    static let shared = WatchSync()
    @MainActor static var tripPlans: [TripPlanCompanionSummary] = []

    /// Keep this Codable shape identical to the watch's `WatchSnapshot`.
    struct Snapshot: Codable {
        struct AchievementItem: Codable {
            var icon: String
            var title: String
        }

        var visitedCount: Int
        var worldPercent: Int
        var continents: Int
        var livedCount: Int
        var nextCount: Int
        var visitedISO: [String]
        var livedISO: [String]?
        var nextISO: [String]?
        var visitedHex: String
        var livedHex: String
        var nextHex: String
        var maplightLandPercent: Double?
        var maplightSquareKilometers: Double?
        var maplightCountries: Int?
        var maplightOrigins: Int?
        var maplightCells: [String]?
        var clockCities: [WidgetClockCity]?
        var nextDestinations: [WidgetNextDestination]?
        var recentTrips: [CrossPlatformTripSummary]?
        var plannedTrips: [TripPlanCompanionSummary]? = nil
        var featuredPlaces: [CrossPlatformFeaturedPlaceSummary]?
        var achievements: [AchievementItem]?
    }

    @MainActor var movementFileReceived: ((URL) throws -> UUID)?
    @MainActor private var movementPreferencesSent: Data?
    private let lock = NSLock()
    private var lastContext: [String: Any]?

    private override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    @MainActor
    func update(marks: MarkController, appState: AppState, achievements: [Achievement] = []) {
        guard WCSession.isSupported() else { return }
        Log.measure("watch.sync") {
            updateImpl(marks: marks, appState: appState, achievements: achievements)
        }
    }

    private func updateImpl(
        marks: MarkController, appState: AppState, achievements: [Achievement]
    ) {
        let visited = marks.countryCodes(status: .visited)
        let maplight = MaplightSnapshotStore.load()
        // WidgetExport runs immediately before WatchSync in the shared export pipeline. Read its
        // bounded value snapshot instead of repeating timezone, trip, and travel-fact work.
        let portable = WidgetExport.readForIntents()
        let clockCustomization = WidgetCustomizationStore.load()
        let watchClockCities = portable.map {
            TravelClockWidgetProjection.selection(
                from: $0.clockCities,
                preferredIDs: clockCustomization.travelClockPlaceIDs,
                at: .now, count: 6,
                placeOrder: clockCustomization.travelClockPlaceOrder)
        }
        let recentAchievements = achievements
            .filter(\.isUnlocked)
            .sorted { ($0.unlockedAt ?? .distantPast) > ($1.unlockedAt ?? .distantPast) }
            .prefix(8)
            .map { Snapshot.AchievementItem(icon: $0.icon, title: $0.title) }
        let snap = Snapshot(
            visitedCount: appState.countedCount(visited),
            worldPercent: appState.worldPercent(visited),
            continents: appState.continentCount(visited),
            livedCount: appState.countedCount(marks.countryCodes(status: .lived)),
            nextCount: appState.countedCount(marks.countryCodes(status: .next)),
            visitedISO: visited.sorted(),
            livedISO: marks.countryCodes(status: .lived).sorted(),
            nextISO: marks.countryCodes(status: .next).sorted(),
            visitedHex: appState.accent(for: .visited).hexRGBA,
            livedHex: appState.accent(for: .lived).hexRGBA,
            nextHex: appState.accent(for: .next).hexRGBA,
            maplightLandPercent: maplight.earthLandPercent,
            maplightSquareKilometers: maplight.landSquareKilometers,
            maplightCountries: maplight.countriesLit,
            maplightOrigins: maplight.originCount,
            maplightCells: maplight.generalizedCells,
            clockCities: watchClockCities,
            nextDestinations: portable.map { Array($0.nextDestinations.prefix(8)) },
            recentTrips: portable?.recentTrips,
            plannedTrips: Self.tripPlans,
            featuredPlaces: portable.map { Array($0.featuredPlaces.prefix(12)) },
            achievements: Array(recentAchievements)
        )
        guard let data = try? JSONEncoder().encode(snap) else { return }
        lock.lock(); lastContext = ["snapshot": data]; lock.unlock()
        send()
    }

    @MainActor func sendMovementPreferences(_ preferences: MovementPreferences) {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              let data = try? encoder.encode(preferences), data != movementPreferencesSent else { return }
        WCSession.default.transferUserInfo(["movementPreferences": data])
        movementPreferencesSent = data
    }
    @MainActor func sendMovementAvailability() { send() }
    @MainActor func replayMovementInbox() {
        guard WCSession.isSupported(), let receiver = movementFileReceived else { return }
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MovementIncoming", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for url in files where url.pathExtension == "movement" {
            do {
                let id = try receiver(url)
                if WCSession.default.activationState == .activated { WCSession.default.transferUserInfo(["movementAck": id.uuidString]) }
                else { continue }
                try FileManager.default.removeItem(at: url)
            } catch { Log.movement.error("Incoming Watch batch retained for retry") }
        }
    }
    @MainActor func discardMovementInbox() throws {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MovementIncoming", isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) {
            for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) where file.pathExtension == "movement" {
                try FileManager.default.removeItem(at: file)
            }
        }
        UserDefaults.standard.removeObject(forKey: "movement.watchConsentInbox")
        Log.movement.info("Discarded staged Watch evidence after confirmed history deletion")
    }
    @MainActor func replayMovementConsent() {
        guard MovementFeature.isEnabled(), let container = MovementRepository.shared.container,
              let values = UserDefaults.standard.dictionary(forKey: "movement.watchConsentInbox"),
              let enabled = values["enabled"] as? Bool, let stamp = values["stamp"] as? Double,
              stamp.isFinite, stamp > 0, stamp <= Date.now.timeIntervalSince1970 + 300 else { return }
        do {
            let date = Date(timeIntervalSince1970: stamp)
            let snapshot = try MovementRepository.read(container, from: .now, to: .now)
            if snapshot.preferencesUpdatedAt <= date {
                var prefs = snapshot.preferences
                prefs.automaticVisits = enabled; prefs.automaticVisitsSince = enabled ? date : nil
                try MovementRepository.shared.save(prefs, key: "preferences", updatedAt: date)
                MovementCoordinator.shared.cloudImport()
            }
            guard WCSession.default.activationState == .activated else { return }
            WCSession.default.transferUserInfo(["movementConsentAck": stamp])
            UserDefaults.standard.removeObject(forKey: "movement.watchConsentInbox")
        } catch { Log.movement.error("Watch Movement consent retained for retry") }
    }
    private func send() {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        lock.lock(); var ctx = lastContext ?? [:]; lock.unlock()
        ctx["movementFeatureEnabled"] = MovementFeature.isEnabled()
        do {
            try session.updateApplicationContext(ctx)
            Log.app.info("Watch snapshot sent")
        } catch {
            Log.app.error("Watch updateApplicationContext failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

extension WatchSync: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if activationState == .activated { send(); Task { @MainActor in self.replayMovementInbox(); self.replayMovementConsent() } }
    }
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        let pending = userInfo["movementPending"] as? Int
        let enabled = userInfo["movementEnabled"] as? Bool
        let last = userInfo["movementLast"] as? Double
        let consent = userInfo["movementVisitConsent"] as? Bool
        let consentStamp = userInfo["movementConsentStamp"] as? Double
        Task { @MainActor in
            if let consent, let stamp = consentStamp, stamp.isFinite {
                UserDefaults.standard.set(["enabled": consent, "stamp": stamp], forKey: "movement.watchConsentInbox")
                self.replayMovementConsent()
            }
            if let pending { MovementCompanionStatus.shared.pending = max(0, pending) }
            if let enabled { MovementCompanionStatus.shared.enabled = enabled }
            if let last, last > 0 { MovementCompanionStatus.shared.last = Date(timeIntervalSince1970: last) }
        }
    }
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard file.metadata?["movement"] as? Bool == true else { return }
        // WC deletes its temporary URL when this delegate returns. Preserve it before hopping.
        do {
            guard let size = try file.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size <= MovementDefaults.maxBytes else { throw MovementCodec.Failure.oversized }
            let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MovementIncoming", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(UUID().uuidString + ".movement")
            try FileManager.default.copyItem(at: file.fileURL, to: url)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
            Task { @MainActor in
                do {
                    guard let id = try self.movementFileReceived?(url) else { return }
                    WCSession.default.transferUserInfo(["movementAck": id.uuidString])
                    try FileManager.default.removeItem(at: url)
                } catch { Log.movement.error("Watch capture retained after save failure") }
            }
        } catch { Log.movement.error("Could not preserve incoming Watch capture") }
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}

#else
/// Mac Catalyst has no paired watch (WatchConnectivity is unavailable), so this is a no-op.
final class WatchSync {
    static let shared = WatchSync()
    @MainActor func update(
        marks: MarkController, appState: AppState, achievements: [Achievement] = []
    ) {}
}
#endif
