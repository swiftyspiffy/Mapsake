//
//  BenchMode.swift
//  Mapsake
//
//  Runtime switches for the performance benchmark suite.
//  Compiled into Debug and Bench configurations only; Release archives contain none of this.
//

#if DEBUG || BENCH
import Foundation
import OSLog
import SwiftData
import SwiftUI

/// Detects which benchmark context this process is running in.
///
/// `quietHost`: `MapsakeBenchTests` runs app-hosted (TEST_HOST), so the full app would normally
/// launch underneath every logic benchmark. When the process is the unit-test host we swap the
/// root view for a placeholder and skip every background service, so scenario timings measure
/// the engine under test instead of app-startup noise.
///
/// `isUIBench`: `MapsakeUITests` drives the REAL app with launch args
/// (`-benchUI 1 -benchScenario <id> -benchFixture <tier>`). The app seeds a deterministic world
/// on first launch, quiets background work for interaction scenarios (so hitches attribute to
/// the surface under test), and dumps a PerfStore snapshot to a run-specific directory under
/// Documents/bench/ui/ whenever it backgrounds. ci/bench.sh pulls only that run's files and
/// bench/compare.py folds them into scenarios.
nonisolated enum BenchMode {
    /// True only in an app-hosted unit-test process: XCTest injects this env var into the test
    /// host. It is never set in a production launch, and the UI-tested app process (XCUITest)
    /// doesn't get it either (only the separate runner process does).
    static let isTestHosted = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// True when a UI benchmark drives the real app (`-benchUI 1` launch arg via NSArgumentDomain).
    static var isUIBench: Bool { UserDefaults.standard.bool(forKey: "benchUI") }

    /// Quiet host: in-memory store, no background services, placeholder UI.
    static var quietHost: Bool { isTestHosted && !isUIBench }

    /// The UI scenario being driven (e.g. "launch.cold@medium", "atlas.panzoom@medium").
    static var uiScenario: String { UserDefaults.standard.string(forKey: "benchScenario") ?? "unknown" }

    /// Isolates snapshot files from earlier device runs without deleting anything else in the
    /// user's app container. ci/bench.sh pulls only this run's directory.
    static var uiRunID: String {
        let raw = UserDefaults.standard.string(forKey: "benchRunID") ?? "legacy"
        let safe = raw.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return safe.isEmpty ? "legacy" : safe
    }

    /// The fixture tier a UI benchmark asked for (`-benchFixture medium`).
    static var uiFixtureTier: BenchFixtures.Tier? {
        UserDefaults.standard.string(forKey: "benchFixture").flatMap(BenchFixtures.Tier.init(rawValue:))
    }

    static var uiDataProfile: BenchFixtures.DataProfile {
        UserDefaults.standard.string(forKey: "benchDataProfile")
            .flatMap(BenchFixtures.DataProfile.init(rawValue:)) ?? .standard
    }

    /// Launch scenarios keep the app's real launch behavior (foreground sync, friend refresh,
    /// the constellation launch-window guard ARE the product). Interaction scenarios suppress
    /// that background work so hitches attribute to the gesture under test.
    static var suppressBackgroundWork: Bool {
        isUIBench && !uiScenario.hasPrefix("launch")
    }

    static func canReuseUIFixture(
        savedProfile: String?, savedTier: String?,
        profile: BenchFixtures.DataProfile, tier: BenchFixtures.Tier,
        fixtureExists: Bool
    ) -> Bool {
        fixtureExists && savedProfile == profile.rawValue && savedTier == tier.rawValue
    }

    /// Install the one UserDefaults-backed preference fixture that must exist before SwiftUI
    /// constructs AtlasView. RootView seeds the photo itself synchronously during bootstrap, but
    /// a retained simulator store can otherwise let Atlas begin its first projection just before
    /// bootstrap restores this exclusion. Keeping this tiny preparation ahead of container/view
    /// creation makes the regression independent of XCTest order without touching any model data.
    /// SIMULATOR ONLY: callers compile this path out of device and release runs.
    static func prepareProcessPreferenceFixtures() {
        #if targetEnvironment(simulator)
        guard isUIBench else { return }
        let key = RecordSettings.blacklistKey(.region, "IT.15")
        if uiScenario.hasPrefix("atlas.photoExclusion@")
            || uiScenario.hasPrefix("atlas.photoExclusionAcknowledgement@") {
            PhotoExclusionAcknowledgementStore.reset()
            PhotoIndexCoordinator.remove(
                ["bench-ack-new-outside", "bench-ack-new-excluded"], notify: false,
                reason: "reset acknowledgement UI fixture")
        }
        if uiScenario.hasPrefix("atlas.photoExclusion") {
            RecordSettings.addToBlacklist(.region, id: "IT.15", name: "Sicily")
            ensurePhotoExclusionAssets()
        } else if RecordSettings.blacklist[key] == "Sicily" {
            RecordSettings.removeFromBlacklist(key)
        }
        #endif
    }

    /// Seed the deterministic fixture world into the real store once per install (the UI lane
    /// uninstalls the app first, so "once per install" means once per scenario batch).
    /// SIMULATOR ONLY: on a real device the store is the user's actual CloudKit-synced data;
    /// device UI benchmarks run against the real library instead (their own envKey/baseline).
    @MainActor
    static func seedForUIBenchIfNeeded(context: ModelContext) {
        #if targetEnvironment(simulator)
        guard isUIBench, let tier = uiFixtureTier else { return }
        resetPhotoExclusionSyncFixture(in: context)
        if !uiScenario.hasPrefix("passport.revisits"),
           ConstellationThreadStore.load().layoutHash == "preview-revisit-fixture" {
            // Only our disposable Simulator fixture, never another scenario's or a device's sky.
            ConstellationThreadStore.applyEngineResult(threads: [], layout: [:],
                layoutHash: "", scoringVersion: ConstellationEngine.scoringVersion)
        }
        let profileKind = uiDataProfile
        let key = "bench.ui.seededProfile"
        let tierKey = "bench.ui.seededTier"
        let previewKey = "bench.ui.seededAppPreview"
        let wantsPreview = uiScenario == "app-preview"
        let savedProfileKind = UserDefaults.standard.string(forKey: key)
        var profileProbe = FetchDescriptor<Profile>()
        profileProbe.fetchLimit = 1
        var markProbe = FetchDescriptor<PlaceMark>()
        markProbe.fetchLimit = 1
        let fixtureStillExists = !((try? context.fetch(profileProbe)) ?? []).isEmpty
            && (profileKind == .empty || !((try? context.fetch(markProbe)) ?? []).isEmpty)
        if canReuseUIFixture(
            savedProfile: savedProfileKind,
            savedTier: UserDefaults.standard.string(forKey: tierKey),
            profile: profileKind, tier: tier, fixtureExists: fixtureStillExists
        ) && UserDefaults.standard.bool(forKey: previewKey) == wantsPreview {
            BenchFixtures.supplementOptionalEntityWorld(
                in: context, force: uiScenario.contains("optionalCountryInventory"))
            reconcileProfileMediaFixture(in: context)
            reconcileFriendRemovalFixture(in: context)
            reconcileFriendActivityFixture(in: context)
            reconcilePhotoExclusionFixture()
            reconcileBulkStampFixture(in: context)
            return
        }
        // Simulator-only fixture replacement, never user-data reconciliation. The old conditional
        // skipped cleanup specifically on manualOnly -> standard, doubling records in later Atlas
        // benchmarks. A changed tier also needs a fresh world, not a reused smaller/larger receipt.
        // Release archives and physical-device UI runs cannot enter this branch.
        BenchFixtures.clearSeededWorld(in: context)
        PhotoMetadataStore.reset()
        let profile: Profile
        if profileKind == .empty {
            profile = Profile(displayName: "Bench User")
            context.insert(profile)
            context.saveLogging("empty Atlas benchmark fixture")
        } else {
            profile = BenchFixtures.seed(into: context, tier: tier, dataProfile: profileKind)
        }
        if uiScenario == "app-preview" {
            profile.displayName = "Traveler"
            BenchFixtures.supplementAppPreviewWorld(in: context, tier: tier)
            context.saveLogging("app preview fixture profile")
        }
        if profileKind == .standard {
            _ = PhotoMetadataStore.merge(BenchFixtures.photoMetadataPayload(tier: tier))
        }
        UserDefaults.standard.set(profileKind.rawValue, forKey: key)
        UserDefaults.standard.set(tier.rawValue, forKey: tierKey)
        UserDefaults.standard.set(wantsPreview, forKey: previewKey)
        reconcileProfileMediaFixture(in: context)
        reconcileFriendRemovalFixture(in: context)
        reconcileFriendActivityFixture(in: context)
        reconcilePhotoExclusionFixture()
        reconcileBulkStampFixture(in: context)
        Log.app.info("Bench UI fixture seeded (tier \(tier.rawValue, privacy: .public), profile \(profileKind.rawValue, privacy: .public))")
        #else
        if isUIBench { Log.app.info("Bench UI on device: fixture seeding skipped (real library)") }
        #endif
    }

    @MainActor
    private static func reconcileBulkStampFixture(in context: ModelContext) {
        #if targetEnvironment(simulator)
        let ids = ["11700000-0000-4000-8000-000000000001", "11700000-0000-4000-8000-000000000002", "11700000-0000-4000-8000-000000000003"].compactMap(UUID.init(uuidString:))
        guard let all = try? context.fetch(FetchDescriptor<PassportStamp>()) else { return }
        let existing = all.filter { ids.contains($0.id) }
        guard uiScenario == "polish.stamps" else {
            for stamp in existing { context.delete(stamp) }
            if !existing.isEmpty { context.saveLogging("bulk-stamp fixture cleanup") }
            return
        }
        guard existing.isEmpty else { return }
        for (index, iso) in ["FR", "CA", "JP"].enumerated() {
            context.insert(PassportStamp(id: ids[index], countryISO2: iso, source: .immich,
                assetLocalID: "immich:polish-stamp-" + String(index),
                entryDate: BenchFixtures.baseDate.addingTimeInterval(Double(index) * 86400), note: "Fixture note"))
        }
        context.saveLogging("bulk-stamp UI fixture")
        #endif
    }

    /// The preceding Include journey leaves a durable exclusion tombstone. A new acknowledgement
    /// fixture needs its own active exclusion before configuration bootstrap; relaunches retain it.
    @MainActor
    private static func resetPhotoExclusionSyncFixture(in context: ModelContext) {
        #if targetEnvironment(simulator)
        guard uiScenario.hasPrefix("atlas.photoExclusion@")
            || uiScenario.hasPrefix("atlas.photoExclusionAcknowledgement@") else { return }
        let key = "exclude-place:" + RecordSettings.blacklistKey(.region, "IT.15")
        do {
            let records = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>(predicate: #Predicate { $0.key == key }))
            for record in records { context.delete(record) }
            if !records.isEmpty {
                try context.save()
                Log.app.info("Reset owned photo-exclusion UI fixture sync state")
            }
        } catch {
            Log.app.error("Could not reset photo-exclusion UI fixture: \(error.localizedDescription, privacy: .public)")
        }
        #endif
    }

    /// Simulator-only fixture for region imports. It creates the precise reported contradiction:
    /// qualifying Sicily photos are visible, while the region remains explicitly excluded. Other
    /// journeys remove only these owned fixture keys and assets so suite order cannot leak state.
    nonisolated private static func reconcilePhotoExclusionFixture() {
        let legacyAssetID = "bench-sicily"
        let assetIDs = photoExclusionAssetIDs
        let key = RecordSettings.blacklistKey(.region, "IT.15")
        if uiScenario.hasPrefix("atlas.photoExclusion") {
            ensurePhotoExclusionAssets()
            RecordSettings.addToBlacklist(.region, id: "IT.15", name: "Sicily")
            return
        }
        let ownedAssetIDs = Set(assetIDs + [legacyAssetID, "bench-ack-new-outside", "bench-ack-new-excluded"])
        if !ownedAssetIDs.isDisjoint(with: PhotoMetadataStore.load().keys) {
            PhotoIndexCoordinator.remove(
                ownedAssetIDs, notify: false, reason: "photo-exclusion UI fixture cleanup")
        }
        if RecordSettings.blacklist[key] == "Sicily" {
            RecordSettings.removeFromBlacklist(key)
        }
    }

    /// Atlas child tasks may begin before RootView's bootstrap task. Seed this tiny photo payload
    /// from app init as well as bootstrap so the first projection cannot race the test fixture.
    /// The equality guard avoids rewriting the retained 82k-photo stress cache on the second call.
    nonisolated private static func ensurePhotoExclusionAssets() {
        let payload = photoExclusionPayload
        let current = PhotoMetadataStore.load()
        guard payload.contains(where: { current[$0.key] != $0.value }) else { return }
        _ = PhotoMetadataStore.merge(payload)
    }

    nonisolated private static var photoExclusionAssetIDs: [String] {
        (0..<max(1, RecordSettings.minCount(.region))).map {
            "bench-sicily-\($0)"
        }
    }

    nonisolated private static var photoExclusionPayload: [String: PhotoMeta] {
        var payload = Dictionary(uniqueKeysWithValues: photoExclusionAssetIDs.enumerated().map { index, id in
            (id, PhotoMeta(
                lat: 38.1157 + Double(index) * 0.0001,
                lon: 13.3615 + Double(index) * 0.0001,
                date: BenchFixtures.baseDate.addingTimeInterval(Double(index)),
                device: "iPhone 17 Pro Max", altitude: 14, speed: 0,
                screenshot: false, edited: false))
        })
        if uiScenario.contains("Acknowledgement.newOutside") || uiScenario.contains("Acknowledgement.newExcluded") {
            payload["bench-ack-new-outside"] = PhotoMeta(
                lat: 52.52, lon: 13.405, date: Date(timeIntervalSince1970: 1),
                screenshot: false, edited: false)
        }
        if uiScenario.contains("Acknowledgement.newExcluded") {
            payload["bench-ack-new-excluded"] = PhotoMeta(
                lat: 38.1157, lon: 13.3615, date: Date(timeIntervalSince1970: 1),
                screenshot: false, edited: false)
        }
        return payload
    }

    /// Gives the Profile layout and crop journeys a real decodable image without involving the
    /// system picker. Other benchmark scenarios are restored to the ordinary no-banner fixture.
    @MainActor
    private static func reconcileProfileMediaFixture(in context: ModelContext) {
        var descriptor = FetchDescriptor<Profile>()
        descriptor.fetchLimit = 1
        guard let profile = try? context.fetch(descriptor).first else { return }
        let needsMedia = uiScenario.hasPrefix("profile.heroLayout")
            || uiScenario.hasPrefix("profile.bannerEditor")
        let wanted = needsMedia ? BenchFixtures.profileMediaPNG : nil
        guard profile.avatarData != wanted || profile.bannerData != wanted else { return }
        profile.avatarData = wanted
        profile.bannerData = wanted
        context.saveLogging("profile-media UI fixture")
    }

    /// A simulator-only friend for the confirmation journey. It is removed by the UI test itself,
    /// and any interrupted run is cleaned on the next unrelated scenario launch.
    @MainActor
    private static func reconcileFriendRemovalFixture(in context: ModelContext) {
        let code = "BENCH-FRIEND-REMOVAL"
        let existing = ((try? context.fetch(FetchDescriptor<Friend>())) ?? [])
            .filter { $0.shareCode == code }
        guard uiScenario.hasPrefix("friends.removeConfirmation") else {
            FriendRemovalRegistry.allow(code)
            guard !existing.isEmpty else { return }
            for friend in existing { context.delete(friend) }
            context.saveLogging("friend-removal UI fixture cleanup")
            return
        }
        // Every run must exercise creation of the cross-device removal guard, even when a prior
        // interrupted benchmark left its simulator-only tombstone behind.
        FriendRemovalRegistry.allow(code)
        guard existing.isEmpty else { return }
        let snapshot = SharedProfile(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000001111")!,
            displayName: "Removal Test Friend",
            exportedAt: BenchFixtures.baseDate,
            lenses: [TravelStatus.visited.rawValue],
            marks: [SharedMark(
                kind: PlaceKind.city.rawValue, status: TravelStatus.visited.rawValue,
                gazetteerID: "2950159", name: "Berlin", countryISO2: "DE",
                regionCode: "DE.16", latitude: 52.52, longitude: 13.405,
                daysSpent: 3, photoCount: 0)])
        let friend = Friend(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000001112")!,
            displayName: snapshot.displayName, colorHue: 0.58, isIncoming: true,
            cachedStatsJSON: String(data: snapshot.encoded(), encoding: .utf8),
            shareCode: code, addedAt: BenchFixtures.baseDate)
        context.insert(friend)
        context.saveLogging("friend-removal UI fixture")
    }

    /// A deterministic friend and mixed place/achievement log for the read-only timeline journey.
    @MainActor
    private static func reconcileFriendActivityFixture(in context: ModelContext) {
        let code = "BENCH-FRIEND-ACTIVITY"
        let existing = ((try? context.fetch(FetchDescriptor<Friend>())) ?? [])
            .filter { $0.shareCode == code }
        guard uiScenario.hasPrefix("friends.activityTimeline") else {
            FriendRemovalRegistry.allow(code)
            for friend in existing { context.delete(friend) }
            if !existing.isEmpty { context.saveLogging("friend-activity UI fixture cleanup") }
            FriendFeedStore.removeFriend(shareCode: code)
            return
        }

        FriendRemovalRegistry.allow(code)
        if existing.isEmpty {
            let snapshot = SharedProfile(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000001121")!,
                displayName: "Activity Test Friend",
                exportedAt: BenchFixtures.baseDate,
                lenses: [TravelStatus.visited.rawValue, TravelStatus.lived.rawValue],
                marks: [
                    SharedMark(
                        kind: PlaceKind.city.rawValue, status: TravelStatus.visited.rawValue,
                        gazetteerID: "2988507", name: "Paris", countryISO2: "FR",
                        regionCode: "FR.11", latitude: 48.8566, longitude: 2.3522,
                        daysSpent: 4, photoCount: 12),
                    SharedMark(
                        kind: PlaceKind.region.rawValue, status: TravelStatus.lived.rawValue,
                        gazetteerID: "DE.02", name: "Bavaria", countryISO2: "DE",
                        regionCode: "DE.02", latitude: 48.9468, longitude: 11.4039,
                        daysSpent: 20, photoCount: 30),
                ])
            context.insert(Friend(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000001122")!,
                displayName: snapshot.displayName, colorHue: 0.58, isIncoming: true,
                cachedStatsJSON: String(data: snapshot.encoded(), encoding: .utf8),
                shareCode: code, addedAt: BenchFixtures.baseDate))
            context.saveLogging("friend-activity UI fixture")
        }

        FriendFeedStore.removeFriend(shareCode: code)
        FriendFeedStore.record([
            FriendActivity(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000001125")!,
                friendShareCode: code, friendName: "Activity Test Friend", colorHue: 0.58,
                detectedAt: BenchFixtures.baseDate.addingTimeInterval(180),
                placeName: "Paris", countryISO2: "FR", kind: PlaceKind.city.rawValue,
                status: TravelStatus.visited.rawValue),
            FriendActivity(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000001124")!,
                friendShareCode: code, friendName: "Activity Test Friend", colorHue: 0.58,
                detectedAt: BenchFixtures.baseDate.addingTimeInterval(120),
                achievementTitle: "Explorer", achievementIcon: "star.fill"),
            FriendActivity(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000001123")!,
                friendShareCode: code, friendName: "Activity Test Friend", colorHue: 0.58,
                detectedAt: BenchFixtures.baseDate.addingTimeInterval(60),
                placeName: "Bavaria", countryISO2: "DE", kind: PlaceKind.region.rawValue,
                status: TravelStatus.lived.rawValue),
        ])
    }

    /// Inject the render fixture only AFTER bootstrap/configuration reconciliation has settled.
    /// A preceding exclusion test can restore synced filters during bootstrap and correctly
    /// re-weave an empty visual index, replacing any synthetic threads installed too early.
    /// This never suppresses production reconciliation or runs against a physical-device store.
    @MainActor
    static func seedConstellationPreviewIfRequested() {
        #if targetEnvironment(simulator)
        guard isUIBench else { return }
        if uiScenario.hasPrefix("constellations.lifecycle") {
            ConstellationFixtures.seedStoresIfRequested()
            return
        }
        guard uiScenario.hasPrefix("passport.revisits") else { return }
        let keys = (0..<60).map { "preview-fixture-\($0)" }
        let threads = (0..<20).map { index in
            ConstellationThread(id: "preview-\(index)",
                placeKeys: Array(keys[(index * 3)..<(index * 3 + 3)]), family: .visualEcho,
                whyChips: [], pairs: [], score: 1, discoveredAt: .distantPast)
        }
        let layout = Dictionary(uniqueKeysWithValues: keys.enumerated().map { index, key in
            (key, ConstellationPoint(x: sin(Double(index)), y: cos(Double(index)), z: 0))
        })
        ConstellationThreadStore.applyEngineResult(threads: threads, layout: layout,
            layoutHash: "preview-revisit-fixture", scoringVersion: ConstellationEngine.scoringVersion)
        #endif
    }

    /// Dump the full PerfStore snapshot, tagged with the scenario, to this run's UI directory.
    /// Called when the UI-tested app backgrounds (the XCUITest presses home to flush).
    @MainActor
    static func writeUISnapshot() {
        guard isUIBench else { return }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("bench/ui/\(uiRunID)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let scenario = uiScenario
        let safe = scenario.replacingOccurrences(of: "/", with: "-")
        let seq = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasPrefix(safe) }.count
        let url = dir.appendingPathComponent("\(safe)-\(seq).json")
        let payload: [String: Any] = [
            "scenario": scenario,
            "seq": seq,
            "snapshot": PerformanceMonitor.shared.snapshotJSON(),
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) {
            try? data.write(to: url, options: .atomic)
            Log.perf.info("Bench UI snapshot written: \(url.lastPathComponent, privacy: .public)")
        }
    }
}

/// Live, benchmark-only Atlas probes. XCUITest observes these through tiny accessibility markers,
/// so it can wait for MapKit's completed render instead of using fixed sleeps or runner-side clocks.
@MainActor
@Observable
final class BenchProbe {
    static let shared = BenchProbe()

    private(set) var atlasRenderRevision = 0
    private(set) var atlasOverlayCount = 0
    private(set) var atlasAnnotationCount = 0
    private(set) var atlasConfigurationKind = "unconfigured"
    private(set) var atlasSelectedClockCityID = ""
    private(set) var atlasPhotoRouteSourceLegs = 0
    private(set) var atlasPhotoRouteVisibleLegs = 0
    private(set) var atlasPhotoRouteCameraMeters = 0
    private(set) var atlasCameraState = "{}"
    private(set) var atlasPhotoBubbleSourcePoints = 0
    private(set) var atlasPhotoBubbleCount = 0
    private(set) var atlasSurfaceCreatedCount = 0
    private(set) var atlasSurfaceDismantledCount = 0
    private(set) var atlasActiveSurfaceCount = 0
    private(set) var atlasMaximumActiveSurfaceCount = 0
    private(set) var snapshotRevision = 0
    private(set) var passportPreviewRenderCount = 0
    private(set) var achievementRefreshCount = 0
    private(set) var dataMapPresentationCount = 0
    private(set) var passportPresentationCount = 0

    private init() {}

    func atlasDidRenderMutation() { atlasRenderRevision += 1 }
    func didCaptureSnapshot() { snapshotRevision += 1 }
    func passportPreviewRendered() { passportPreviewRenderCount += 1 }
    func achievementRefreshStarted() { achievementRefreshCount += 1 }
    // Cache misses can be measured while SwiftUI or ImageRenderer is evaluating a body.
    // Publish on the next main-queue turn so observation cannot mutate the active graph.
    // Keep one increment per actual build; scrolling/cache-hit checks still see exact counts.
    func dataMapPresentationBuilt() {
        DispatchQueue.main.async { self.dataMapPresentationCount += 1 }
    }
    func passportPresentationBuilt() {
        DispatchQueue.main.async { self.passportPresentationCount += 1 }
    }
    func updateAtlasContent(overlays: Int? = nil, annotations: Int? = nil) {
        if let overlays { atlasOverlayCount = overlays }
        if let annotations { atlasAnnotationCount = annotations }
    }
    func updateSelectedClockCity(_ cityID: String) {
        atlasSelectedClockCityID = cityID
    }
    func updateAtlasConfiguration(_ kind: String) {
        atlasConfigurationKind = kind
    }
    func updatePhotoRoutes(sourceLegs: Int, visibleLegs: Int) {
        atlasPhotoRouteSourceLegs = sourceLegs
        atlasPhotoRouteVisibleLegs = visibleLegs
    }
    func updatePhotoRouteCamera(_ distance: Double, latitude: Double, longitude: Double,
                               pitch: Double, heading: Double) {
        atlasPhotoRouteCameraMeters = distance.isFinite ? Int(distance) : 0
        if let data = try? JSONEncoder().encode([
            "latitude": latitude, "longitude": longitude, "distance": distance,
            "pitch": pitch, "heading": heading
        ]), let value = String(data: data, encoding: .utf8) { atlasCameraState = value }
    }
    func updatePhotoBubbles(sourcePoints: Int, bubbles: Int) {
        atlasPhotoBubbleSourcePoints = sourcePoints
        atlasPhotoBubbleCount = bubbles
    }
    func atlasSurfaceCreated() {
        atlasSurfaceCreatedCount += 1
        atlasActiveSurfaceCount += 1
        atlasMaximumActiveSurfaceCount = max(
            atlasMaximumActiveSurfaceCount, atlasActiveSurfaceCount)
    }
    func atlasSurfaceDismantled() {
        atlasSurfaceDismantledCount += 1
        atlasActiveSurfaceCount = max(0, atlasActiveSurfaceCount - 1)
    }
}

/// Shown instead of `RootView` while logic benchmarks run in the host process.
struct BenchHostView: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "speedometer")
                .font(.largeTitle)
            Text(verbatim: "Mapsake bench host")
        }
        .foregroundStyle(.secondary)
    }
}
#endif
