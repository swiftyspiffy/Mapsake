//
//  MapsakeApp.swift
//  Mapsake
//
//

import SwiftUI
import SwiftData
import OSLog
import UserNotifications
#if canImport(UIKit)
import UIKit
#endif

/// A tiny main-actor mailbox kept from the legacy CKShare path. Friends now arrive via universal
/// links (handled directly in `RootView`), so nothing fills this anymore; `RootView` still drains
/// it harmlessly in case an older in-flight CKShare invite is delivered to the app.
@Observable
@MainActor
final class IncomingShareInbox {
    static let shared = IncomingShareInbox()
    private(set) var pending: [SharedProfile] = []
    func add(_ profile: SharedProfile) { pending.append(profile) }
    func drain() -> [SharedProfile] { let p = pending; pending = []; return p }
}

/// Registers the background-sync task and shows local notifications in the foreground. (Friends
/// invites are universal links now, accepted in `RootView`, not CKShare.)
@MainActor
final class AppDelegate: UIResponder, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    #if targetEnvironment(macCatalyst)
    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        // Catalyst reserves Command-O for its document menu, suppressing a
        // duplicate SwiftUI shortcut. Replace that command with our review flow.
        guard builder.system == .main else { return }
        let review = UIKeyCommand(title: String(localized: "Review travel files…"),
                                  action: #selector(reviewTravelFiles(_:)),
                                  input: "o", modifierFlags: .command)
        builder.replace(menu: .open, with: UIMenu(title: "", identifier: .open,
                                                options: .displayInline, children: [review]))
        Log.ui.debug("Installed native Mac travel-file command")
    }

    @objc private func reviewTravelFiles(_ sender: UIKeyCommand) {
        Log.imports.info("Opening native travel-file picker from Mac menu")
        PlatformCommand.post(.mapsakeOpenFiles)
    }
    #endif

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        #if DEBUG && targetEnvironment(macCatalyst)
        if MovementSchemaInitializer.requested { return true }
        #endif
        #if DEBUG || BENCH
        // Bench quiet host (app-hosted unit benchmarks): no background work in the host process.
        if BenchMode.quietHost { return true }
        #endif
        // Must register BG task handlers before launch completes.
        BackgroundSyncService.shared.register()
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func applicationWillResignActive(_ application: UIApplication) {
        AppLockController.shared.handleScenePhase(.inactive)
        AppLockWindowPresenter.shared.showIfNeeded()
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        AppLockController.shared.handleScenePhase(.background)
        AppLockWindowPresenter.shared.showIfNeeded()
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        let appLock = AppLockController.shared
        appLock.handleLifecycleEvent(.active)
        AppLockWindowPresenter.shared.showIfNeeded()
    }

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        Task { @MainActor in
            let result = await RemoteMCPService.shared.handleRemoteNotification(userInfo: userInfo)
            completionHandler(result)
        }
    }

    /// Show notifications even when the app is in the foreground.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    /// A tapped notification carrying a `mapsake://` deep link (e.g. the daily memory reminder) routes
    /// through the normal incoming-URL path: stash it and ping RootView, which drains it.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        if let s = response.notification.request.content.userInfo["url"] as? String, let url = URL(string: s) {
            PendingDeepLink.set(url)
            await MainActor.run { NotificationCenter.default.post(name: .deepLinkReceived, object: nil) }
        }
    }
}

@main
struct MapsakeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    /// One shared store. We try a CloudKit-backed private database first so the user's
    /// marks sync across their iPhone / iPad / Mac, and fall back to a local-only store
    /// if CloudKit is unavailable (no entitlement, signed out of iCloud, the Simulator),
    /// so the app always launches.
    @State private var container: ModelContainer?
    @Environment(\.scenePhase) private var scenePhase

    init() {
        _container = State(initialValue: Self.bootstrap())
    }

    private static func bootstrap() -> ModelContainer? {
        #if RELEASE_LAUNCH_TEST && targetEnvironment(simulator)
        if MovementPreviewFixture.requested { return MovementPreviewFixture.make(Self.schema) }
        #endif
        #if DEBUG && targetEnvironment(macCatalyst)
        if MovementSchemaInitializer.requested {
            let container = Self.makeInMemoryContainer()
            Task { await MovementSchemaInitializer.run() }
            return container
        }
        #endif
        // Begin observing before SwiftData opens the CloudKit-backed store. Otherwise setup and the
        // first import/export event can finish before a diagnostic observer exists.
        CloudSyncEventRecorder.shared.start()
        TemporaryFileStore.cleanupExpired()
        // Touch the performance store first so it pins the true process-start time, then record the
        // launch milestones (init → container ready) for the perf dataset.
        PerfStore.shared.markLaunch("appInit")
        // Route every Log.measure(...) timing into the structured performance dataset (the main app
        // owns PerfStore; Log.swift itself stays dependency-free for the other targets).
        Log.opSink = { name, ms in PerfStore.shared.recordOp(name, ms: ms) }
        #if DEBUG || BENCH
        // Bench quiet host: benchmarks build their own fixtures, so the host app must not spin up
        // CloudKit, background sync, friend polling, or the geometry prewarm (the cold-load
        // scenarios measure first-touch themselves).
        if BenchMode.quietHost {
            let container = Self.makeInMemoryContainer()
            PerfStore.shared.markLaunch("containerReady")
            Log.app.info("Bench quiet host active: in-memory store, background services skipped")
            return container
        }
        // Preferences participate in Atlas construction before RootView's model bootstrap. Prepare
        // the simulator-only exclusion fixture now so its UI journey is deterministic in any test
        // order; the method is a no-op for real devices and production archives.
        BenchMode.prepareProcessPreferenceFixtures()
        #endif
        // Location relaunches get only a short window to rejoin outstanding sessions. Restore
        // the independently durable journal before SwiftData recovery, sync setup or any view.
        MovementRecorder.shared.restoreRecording()
        return openStore(inForeground: UIApplication.shared.applicationState == .active)
    }

    private static func openStore(inForeground: Bool) -> ModelContainer? {
        // Opening SwiftData can hold SQLite/WAL locks while Core Data recovers the CloudKit store.
        // If a cold or background launch is suspended in that window, iOS terminates it with
        // RUNNINGBOARD 0xdead10cc. Keep the existing store alive long enough to finish opening;
        // this assertion never changes, repairs, replaces, or deletes a persistent file.
        let storeOpenLease = BackgroundFileAccessLease(name: "mapsake.store.open", onExpiration: {
            Log.data.info("Store opening background time expired")
        })
        guard storeOpenLease.permitsFileAccess(inForeground: inForeground) else {
            Log.data.info("Deferring store opening until foreground")
            return nil
        }
        // Allow queued CloudKit event callbacks to acquire their own assertion first.
        defer { DispatchQueue.main.async { storeOpenLease.finish() } }
        let container = Self.makeContainer()
        PerfStore.shared.markLaunch("containerReady")
        // An in-memory fallback is only a recovery shell. It must not accept edits or publish
        // an empty replacement snapshot to iCloud, friends, or AI clients.
        guard DataSyncStatus.shared.modelStoreMode.permitsDurableWork else {
            Log.data.error("Persistent storage unavailable; durable work and sync are blocked")
            return container
        }
        // Configure here (not in a view's .task) so background launches — where no scene
        // appears — still have the container ready for the BG sync + friend refresh.
        BackgroundSyncService.shared.configure(container: container)
        RemoteMCPService.shared.configure(container: container)
        FriendUpdateService.shared.configure(container: container)
        MovementCoordinator.shared.configure(container)
        // Decode the country + state GeoJSON off-main, starting now: by the time the Atlas (or
        // bootstrap) asks for geometry, the loaders just consume the pre-decoded maps instead of
        // parsing 10MB of GeoJSON on the main thread.
        Task.detached(priority: .userInitiated) { CountryGeometryStore.prewarm() }
        return container
    }

    /// The one app schema, shared by every container variant (and the bench fixtures).
    static let schemaModelTypes: [any PersistentModel.Type] = [
        Profile.self, PlaceMark.self, PhotoImportBatch.self, Friend.self,
        PassportStamp.self, PassportBook.self, SyncedConfigurationRecord.self,
        MaplightChunk.self, MovementChunk.self, MovementChange.self]
    static let schema = Schema(schemaModelTypes)

    #if DEBUG || BENCH
    /// A throwaway store with the exact app schema (bench quiet host + fixture seeding).
    static func makeInMemoryContainer() -> ModelContainer {
        try! ModelContainer(for: schema, configurations: ModelConfiguration(
            schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }
    #endif

    /// Build the shared store: CloudKit private DB first (cross-device sync), then local,
    /// then in-memory, so the app always launches.
    private static func makeContainer() -> ModelContainer {
        let schema = Self.schema
        let cloud = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false,
                                       cloudKitDatabase: .private("iCloud.org.example.Mapsake"))
        if let c = try? ModelContainer(for: schema, configurations: cloud) {
            DataSyncStatus.shared.setModelStoreMode(.cloud)
            Log.data.info("Model container ready (CloudKit private DB) — syncing across devices")
            return c
        }
        // `.none` is required: with the iCloud entitlement present, the default `.automatic`
        // would retry CloudKit and fail the same way (e.g. on the Simulator).
        Log.data.error("CloudKit container unavailable; trying local-only")
        if let c = try? ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: false, cloudKitDatabase: .none)) {
            DataSyncStatus.shared.setModelStoreMode(.local)
            Log.data.info("Model container ready (local-only)")
            return c
        }
        Log.data.error("Local on-disk container failed; using in-memory")
        DataSyncStatus.shared.setModelStoreMode(.memory)
        return try! ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    var body: some Scene {
        WindowGroup {
            if let container {
                normalRoot.modelContainer(container)
            } else {
                // A denied background launch must never select a different or empty store.
                ProgressView().onChange(of: scenePhase, initial: true) { _, phase in
                    guard phase == .active, self.container == nil else { return }
                    self.container = Self.openStore(inForeground: true)
                }
            }
        }
        .commands { MapsakeCommands() }
    }

    @ViewBuilder private var normalRoot: some View {
        #if DEBUG && targetEnvironment(macCatalyst)
        if MovementSchemaInitializer.requested {
            Color.clear
        } else {
            appContent
        }
        #else
        appContent
        #endif
    }

    @ViewBuilder private var appContent: some View {
        #if DEBUG || BENCH
        if BenchMode.quietHost {
            BenchHostView()
        } else {
            storageRoot
        }
        #else
        storageRoot
        #endif
    }

    @ViewBuilder
    private var storageRoot: some View {
        if DataSyncStatus.shared.modelStoreMode.permitsDurableWork {
            RootView()
        } else {
            ContentUnavailableView("Your saved data could not be opened",
                systemImage: "externaldrive.badge.exclamationmark",
                description: Text("Mapsake has paused editing and syncing to protect your data. Close and reopen the app, or restart your device. Do not delete the app or your iCloud data."))
                .accessibilityIdentifier("storage.recovery")
        }
    }
}
