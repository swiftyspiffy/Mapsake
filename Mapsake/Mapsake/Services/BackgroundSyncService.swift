//
//  BackgroundSyncService.swift
//  Mapsake
//
//  Opt-in background sync. When the user enables a source in the automation settings, iOS
//  occasionally runs a BGProcessingTask (and we also run on app-foreground): we incrementally
//  pull new locations from Photos (offline gazetteer), Immich, and Nomads, merge them into the
//  store via ImportEngine, and post new-place notifications at the chosen granularity. A
//  network source that fails three times in a row disables itself and notifies the user.
//

import Foundation
import BackgroundTasks
import SwiftData
import Photos
import OSLog
import os
import UIKit

/// A balanced, single-use UIKit assertion for SQLite/file work that must finish before suspension.
/// Apple documents this as the required protection for RUNNINGBOARD 0xdead10cc terminations.
/// The injectable handlers keep lifecycle and exactly-once behavior deterministic in tests.
nonisolated final class BackgroundFileAccessLease: @unchecked Sendable {
    typealias BeginHandler = (
        _ name: String,
        _ expirationHandler: @escaping () -> Void
    ) -> UIBackgroundTaskIdentifier
    typealias EndHandler = (_ identifier: UIBackgroundTaskIdentifier) -> Void

    private let stateLock = NSLock()
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    private var finished = false
    private let endHandler: EndHandler
    private let onExpiration: () -> Void

    init(
        name: String,
        onExpiration: @escaping () -> Void = {},
        begin: BeginHandler = { name, expirationHandler in
            if Thread.isMainThread {
                return MainActor.assumeIsolated {
                    UIApplication.shared.beginBackgroundTask(
                        withName: name, expirationHandler: expirationHandler)
                }
            }
            // Store projections and compaction also acquire leases from worker tasks.
            // UIKit's assertion must begin on the main executor before file work starts.
            return DispatchQueue.main.sync {
                UIApplication.shared.beginBackgroundTask(
                    withName: name, expirationHandler: expirationHandler)
            }
        },
        end: @escaping EndHandler = { identifier in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    UIApplication.shared.endBackgroundTask(identifier)
                }
            } else {
                DispatchQueue.main.async {
                    UIApplication.shared.endBackgroundTask(identifier)
                }
            }
        }
    ) {
        endHandler = end
        self.onExpiration = onExpiration
        let startedIdentifier = begin(name) { [weak self] in self?.finish(expired: true) }
        stateLock.lock()
        let shouldEndImmediately = finished && startedIdentifier != .invalid
        if !finished { identifier = startedIdentifier }
        stateLock.unlock()
        if shouldEndImmediately { endHandler(startedIdentifier) }
    }

    var isActive: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return !finished && identifier != .invalid
    }

    func permitsFileAccess(inForeground: Bool) -> Bool {
        inForeground || isActive
    }

    func finish() { finish(expired: false) }

    private func finish(expired: Bool) {
        stateLock.lock()
        guard !finished else {
            stateLock.unlock()
            return
        }
        finished = true
        let activeIdentifier = identifier
        identifier = .invalid
        stateLock.unlock()
        // Signal cancellation before relinquishing execution time.
        if expired { onExpiration() }
        if activeIdentifier != .invalid { endHandler(activeIdentifier) }
    }
}

/// CloudKit can overlap setup, import and export. Share one assertion until the last event ends.
@MainActor
final class CloudMirroringActivity {
    static let shared = CloudMirroringActivity()
    private var events: Set<UUID> = []
    private var lease: BackgroundFileAccessLease?
    private let begin: () -> BackgroundFileAccessLease

    init(begin: @escaping () -> BackgroundFileAccessLease = {
        BackgroundFileAccessLease(name: "mapsake.store.mirroring", onExpiration: {
            Log.sync.info("CloudKit mirroring background time expired")
        })
    }) {
        self.begin = begin
    }

    func update(id: UUID, completed: Bool) {
        if completed {
            guard events.remove(id) != nil, events.isEmpty else { return }
            lease?.finish()
            lease = nil
        } else if events.insert(id).inserted, lease?.isActive != true {
            lease = begin()
        }
    }
}

/// Keeps every `BGTaskScheduler.submit` call behind a successful handler registration. SwiftUI
/// constructs `App` before `UIApplicationDelegate.didFinishLaunching`, so services configured from
/// `App.init` can legitimately ask for background work before the delegate registers the handler.
/// Submitting in that window is not a throwable error: BackgroundTasks raises an Objective-C
/// exception and terminates the process. Remember one pending request and flush it after registration
/// instead. The gate is deliberately pure so cold launches from Spotlight, Shortcuts, notifications,
/// and ordinary icons can all exercise the exact production ordering in regression tests.
struct BackgroundTaskSubmissionGate {
    enum Decision: Equatable {
        case skip
        case deferUntilRegistration
        case submit
    }

    private(set) var isRegistered = false
    private(set) var hasDeferredSubmission = false

    mutating func decision(hasWork: Bool) -> Decision {
        guard hasWork else {
            hasDeferredSubmission = false
            return .skip
        }
        guard isRegistered else {
            hasDeferredSubmission = true
            return .deferUntilRegistration
        }
        return .submit
    }

    /// Returns true when registration should flush one deferred request. Failed registration never
    /// authorizes submission, and the pending request remains available for a later successful retry.
    mutating func completeRegistration(succeeded: Bool) -> Bool {
        isRegistered = succeeded
        guard succeeded, hasDeferredSubmission else { return false }
        hasDeferredSubmission = false
        return true
    }
}

/// A new app build may ship corrected region geometry or attribution logic while every photo is
/// already in the local metadata cache. An incremental scanner then reports no new assets and used
/// to leave the old photo-derived place rows stale forever. Reconcile once per build from the
/// existing cache. The operation is deterministic and never edits the photo metadata itself.
nonisolated enum PhotoMapUpgradeReconciliationPolicy {
    static var currentBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
    }

    static func shouldRun(
        cachedPhotoCount: Int, currentBuild: String, completedBuild: String?
    ) -> Bool {
        cachedPhotoCount > 0 && !currentBuild.isEmpty && completedBuild != currentBuild
    }
}

@MainActor
final class BackgroundSyncService {
    static let shared = BackgroundSyncService()
    static let taskID = "org.example.Mapsake.sync"
    /// Process launch instant: constellation batches never contend with the launch window.
    private static let processLaunch = Date()

    private var container: ModelContainer?
    private var running = false
    private var submissionGate = BackgroundTaskSubmissionGate()

    func configure(container: ModelContainer) { self.container = container }

    /// Register the BG task handler. Call once at launch (before the app finishes launching).
    func register() {
        guard !submissionGate.isRegistered else { return }
        // The launch handler MUST run somewhere `MainActor.assumeIsolated` is valid. With
        // `using: nil` iOS invokes it on a private *background* queue, so assumeIsolated trips
        // dispatch_assert_queue and crashes (EXC_BREAKPOINT) the instant the task actually
        // launches in the background. Pin the handler to the main queue.
        let registered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.taskID, using: .main
        ) { task in
            MainActor.assumeIsolated {
                Log.app.info("BG task launched (\(Self.taskID, privacy: .public))")
                guard let task = task as? BGProcessingTask else {
                    Log.app.error("BG task was not a BGProcessingTask; completing as failed")
                    task.setTaskCompleted(success: false)
                    return
                }
                BackgroundSyncService.shared.handle(task)
            }
        }
        let shouldFlush = submissionGate.completeRegistration(succeeded: registered)
        if registered {
            Log.app.info("BG task handler registered")
            if shouldFlush { schedule() }
        } else {
            Log.app.error("BG task handler registration failed; submissions remain disabled")
        }
    }

    /// Queue the next opportunistic run (iOS decides exactly when).
    func schedule() {
        let hasWork = SyncSettings.anyEnabled || SyncSettings.constellationIndexEnabled
            || RemoteMCPSettings.isEnabled || (CalendarNextOptions.current.automatic && CalendarNextOptions.current.hasCalendars)
        switch submissionGate.decision(hasWork: hasWork) {
        case .skip:
            return
        case .deferUntilRegistration:
            Log.app.debug("BG schedule deferred until handler registration completes")
            return
        case .submit:
            break
        }
        let req = BGProcessingTaskRequest(identifier: Self.taskID)
        req.requiresNetworkConnectivity = SyncSettings.immichEnabled || SyncSettings.nomadsEnabled
            || RemoteMCPSettings.isEnabled || (CalendarNextOptions.current.automatic && !CalendarNextOptions.current.googleCalendarIDs.isEmpty)
        req.requiresExternalPower = false
        // CloudKit's silent command notification is the fast path. Keep a substantially earlier
        // opportunistic fallback for Remote AI Access so a dropped push does not effectively make
        // foreground launch mandatory; iOS still decides the actual execution time.
        req.earliestBeginDate = Date(timeIntervalSinceNow:
            RemoteMCPSettings.isEnabled ? 5 * 60 : 6 * 3600)
        do { try BGTaskScheduler.shared.submit(req) }
        catch { Log.app.error("BG schedule failed: \(error.localizedDescription, privacy: .public)") }
    }

    private func handle(_ task: BGProcessingTask) {
        schedule()   // re-queue the following run
        guard container != nil else {
            task.setTaskCompleted(success: false)
            return
        }
        // Complete-once guard: the expiration handler must complete the task PROMPTLY (cancelling
        // alone left completion waiting on non-cancellable phases, risking a watchdog kill).
        let completed = OSAllocatedUnfairLock(initialState: false)
        func finish(_ ok: Bool) {
            let already = completed.withLock { done -> Bool in
                let was = done; done = true; return was
            }
            if !already { task.setTaskCompleted(success: ok) }
        }
        let work = Task { @MainActor in
            await runSync(reason: "background")
            finish(!Task.isCancelled)
        }
        task.expirationHandler = {
            work.cancel()
            finish(false)
        }
    }

    /// Run an incremental sync across enabled sources. Safe to call on app-foreground too.
    func runSync(reason: String) async {
        guard !Task.isCancelled, !running else { return }
        running = true
        defer { running = false }
        let work = Task { @MainActor in await runSyncImpl(reason: reason) }
        let lease = BackgroundFileAccessLease(name: "mapsake.sync", onExpiration: {
            work.cancel()
            Log.app.info("Sync execution time expired; cancelling owned work")
        })
        defer { lease.finish() }
        guard lease.permitsFileAccess(inForeground: UIApplication.shared.applicationState == .active) else {
            work.cancel()
            await work.value
            return
        }
        await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
    }

    private func runSyncImpl(reason: String) async {
        guard !Task.isCancelled else { return }
        if let container {
            await CalendarNextCoordinator.shared.refresh(container: container, force: reason == "manual")
        }
        guard !Task.isCancelled else { return }
        // Memory reminders are independent of the sync sources, so (re)schedule them on every
        // foreground / background run, before the sync-source gate below.
        scheduleMemoryNotification()
        // This gate needs only durable cardinality. Do not decode a 44k-photo JSON cache on the
        // main actor merely to decide whether the detached reconciliation should run.
        let cachedPhotoCount = PhotoMetadataStore.fastEstimatedAssetCount
        let currentBuild = PhotoMapUpgradeReconciliationPolicy.currentBuild
        let upgradePhotoReconciliationDue = PhotoMapUpgradeReconciliationPolicy.shouldRun(
            cachedPhotoCount: cachedPhotoCount, currentBuild: currentBuild,
            completedBuild: SyncSettings.photoMapReconciledBuild)
        let pendingPhotoReconciliation = PendingPhotoMapReconciliation.token() != nil
        guard !Task.isCancelled, let container,
              SyncSettings.anyEnabled || SyncSettings.constellationIndexEnabled
                || RemoteMCPSettings.isEnabled || upgradePhotoReconciliationDue
                || pendingPhotoReconciliation else { return }
        Log.app.info("Sync run (\(reason, privacy: .public))")
        if RemoteMCPSettings.isEnabled, !Task.isCancelled {
            await RemoteMCPService.shared.processPendingCommands(reason: reason)
            await RemoteMCPService.shared.refreshIfNeeded(reason: reason, force: false)
        }
        // Foreground activations fire on every app switch/unlock; a full scan that often is wasted
        // work (the photo path enumerates the whole library, Immich re-downloads its full asset
        // list). Gate each source on recency for foreground runs only; background-task and manual
        // "Sync Now" runs are never gated, and a source that has never synced always runs.
        func due(_ source: String, within window: TimeInterval) -> Bool {
            guard reason == "foreground" else { return true }
            guard let last = SyncSettings.lastSync(source) else { return true }
            let isDue = Date().timeIntervalSince(last) > window
            if !isDue { Log.app.debug("Sync \(source, privacy: .public) skipped (synced recently)") }
            return isDue
        }
        let photosDue = due("photos", within: 45 * 60)
        let immichDue = due("immich", within: 6 * 3600)
        let nomadsDue = due("nomads", within: 6 * 3600)
        let constellationDue = SyncSettings.constellationIndexEnabled && due("constellation", within: 45 * 60)
        // No-op runs (everything gated/disabled) skip the measure so they don't pollute the stats.
        guard (SyncSettings.photosEnabled && photosDue)
                || (SyncSettings.immichEnabled && immichDue)
                || (SyncSettings.nomadsEnabled && nomadsDue)
                || constellationDue || upgradePhotoReconciliationDue || pendingPhotoReconciliation else { return }
        await Log.measure("bgSync.run") {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let profiles = (try? context.fetch(FetchDescriptor<Profile>())) ?? []
        let profile = Profile.preferred(in: profiles, recoveredShareCode: FriendSharing.recoveredShareCode)
        func existing() -> [PlaceMark] { (try? context.fetch(FetchDescriptor<PlaceMark>())) ?? [] }
        let plansBefore = existing().filter { $0.status == .next }.map(BackupService.MarkDTO.init)
        var created: [PlaceMark] = []
        var mediaIndexChanged = pendingPhotoReconciliation
        var completedPhotoIDs: [String]?
        var completedSources = Set<String>()

        if SyncSettings.photosEnabled, photosDue, !Task.isCancelled {
            let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if status == .authorized || status == .limited {
                let skip = ScannedAssetsStore.load().intersection(PhotoMetadataStore.indexedAssetIDs())
                let scan = await ImportEngine.scanPhotoClusters(skip: skip)
                guard !Task.isCancelled else { return }
                mediaIndexChanged = mediaIndexChanged || scan.indexChanged || !scan.newIDs.isEmpty
                if !scan.clusters.isEmpty {
                    let clusters = scan.clusters
                    let locales = await CancellableImportWork.run {
                        ImportEngine.resolve(ImportEngine.clustersToPlaces(clusters))
                    }
                    guard !Task.isCancelled else { return }
                    created += ImportEngine.merge(locales, into: context, existing: existing(), profile: profile, dataOrigin: .independent)
                }
                // Only record progress if we ran to completion, so a cancelled (backgrounded)
                // run re-scans those assets next time instead of silently skipping them.
                if !Task.isCancelled {
                    completedPhotoIDs = scan.newIDs
                }
            }
        }

        if SyncSettings.immichEnabled, immichDue, !Task.isCancelled, let client = ImmichConfig.client() {
            do {
                let assets = try await client.locatedAssets()
                guard !Task.isCancelled else { return }
                let pts = assets.map { a in
                    LocatedPoint(lat: a.lat, lon: a.lon, date: a.date,
                                 city: a.city?.isEmpty == false ? a.city : nil,
                                 state: a.state?.isEmpty == false ? a.state : nil,
                                 country: a.country?.isEmpty == false ? a.country : nil)
                }
                // Cache each asset so the place inspector can show it + the rebuild/exclusion treat
                // Immich like local photos; resolve via the same gazetteer path as the foreground import.
                var cache: [String: PhotoMeta] = [:]
                for a in assets where !(a.lat == 0 && a.lon == 0) {
                    cache[PhotoMetadataStore.immichKey(a.id)] =
                        PhotoMeta(lat: a.lat, lon: a.lon, date: a.date, device: a.device, altitude: nil, speed: nil,
                                  screenshot: false, edited: false)
                }
                let reconciliation = await CancellableImportWork.run {
                    guard !Task.isCancelled else { return Set<String>() }
                    let changed = PhotoIndexCoordinator.replaceImmich(with: cache)
                    if !changed.isEmpty { PendingPhotoMapReconciliation.request() }
                    return changed
                }
                guard !Task.isCancelled else { return }
                mediaIndexChanged = mediaIndexChanged || !reconciliation.isEmpty
                let locales = await CancellableImportWork.run {
                    return ImportEngine.resolve(ImportEngine.clustersToPlaces(ImportEngine.clusterPoints(pts)))
                }
                guard !Task.isCancelled else { return }
                created += ImportEngine.merge(locales, into: context, existing: existing(), profile: profile, dataOrigin: .independent)
                SyncSettings.immichFailures = 0
                completedSources.insert("immich")
            } catch {
                guard !Task.isCancelled else { return }
                recordFailure(source: "Immich", failures: { SyncSettings.immichFailures },
                              set: { SyncSettings.immichFailures = $0 }, disable: { SyncSettings.immichEnabled = false })
            }
        }

        if SyncSettings.nomadsEnabled, nomadsDue, !Task.isCancelled {
            let user = UserDefaults.standard.string(forKey: "nomad.username") ?? ""
            if user.isEmpty {
                SyncSettings.nomadsEnabled = false
            } else {
                do {
                    let places = try await NomadListParser.fetchSnapshot(username: user)
                    guard !Task.isCancelled else { return }
                    let locales = await CancellableImportWork.run { ImportEngine.resolve(places) }
                    guard !Task.isCancelled else { return }
                    let before = existing()
                    let newMarks = ImportEngine.merge(locales, into: context, existing: before,
                                                      profile: profile, source: .imported, dataOrigin: .independent)
                    created += newMarks
                    let currentKeys = Set(locales.map {
                        "\($0.kind.rawValue):\($0.gazetteerID):\(TravelStatus.visited.rawValue)"
                    })
                    ImportedSourceSnapshotStore.reconcile(
                        sourceID: "nomads:\(user.lowercased())", currentKeys: currentKeys,
                        created: newMarks, allMarks: before + newMarks, context: context)
                    SyncSettings.nomadsFailures = 0
                    completedSources.insert("nomads")
                } catch {
                    guard !Task.isCancelled else { return }
                    recordFailure(source: "Nomads", failures: { SyncSettings.nomadsFailures },
                                  set: { SyncSettings.nomadsFailures = $0 }, disable: { SyncSettings.nomadsEnabled = false })
                }
            }
        }

        // Source snapshots are authoritative: after Photos/Immich additions, removals, or metadata
        // edits, replace every photo-derived mark/count/date from the reconciled cache. This runs in
        // background launches too, where RootView is absent and cannot perform the rebuild for us.
        var photoDerivationApplied = false
        var photoDerivedKeys: Set<String> = []
        let reconciliationToken = PendingPhotoMapReconciliation.token()
        if (mediaIndexChanged || upgradePhotoReconciliationDue), !Task.isCancelled {
            let derived = await CancellableImportWork.run {
                ImportEngine.derivePhotoMarks()
            }
            if !Task.isCancelled, let derived {
                if mediaIndexChanged {
                    ImportEngine.applyPhotoMarks(
                        derived, into: context, existing: existing(), profile: profile)
                    photoDerivedKeys = derived.coveredKeys
                } else {
                    // With no source change, an update only fills gaps. A partial local cache
                    // cannot justify deleting legacy evidence or changing user-authored dates.
                    ImportEngine.addMissingPhotoMarks(
                        derived.filtered, into: context, existing: existing(), profile: profile)
                    photoDerivedKeys = derived.coveredKeys.union(derived.previouslyCoveredKeys)
                }
                photoDerivationApplied = true
            }
        }

        guard !Task.isCancelled else { return }
        let insertedIDs = Set(context.insertedModelsArray.compactMap { ($0 as? PlaceMark)?.id })
        let changedIDs = Set(context.changedModelsArray.compactMap { ($0 as? PlaceMark)?.id }).subtracting(insertedIDs)
        let deletedIDs = Set(context.deletedModelsArray.compactMap { ($0 as? PlaceMark)?.id })
        let result = ImportOutcome(source: String(localized: "Automatic imports"),
            added: insertedIDs.subtracting(deletedIDs).count,
            updated: changedIDs.subtracting(deletedIDs).count,
            unchanged: nil, skippedSourceItems: nil, needsAttention: nil,
            addedIDs: insertedIDs.subtracting(deletedIDs).sorted { $0.uuidString < $1.uuidString },
            updatedIDs: changedIDs.subtracting(deletedIDs).sorted { $0.uuidString < $1.uuidString })
        let saved = context.saveLogging("background photo/source reconciliation")
        if saved, !completedSources.isEmpty || completedPhotoIDs != nil || photoDerivationApplied {
            ImportOutcomeStore.shared.record(result)
        }
        if saved, !plansBefore.isEmpty {
            let remainingIDs = Set(existing().map(\.id))
            let completed = plansBefore.filter { !remainingIDs.contains($0.id) }
            if !completed.isEmpty {
                let trips = SavedTripStore.shared.trips
                TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
                    id: UUID(), date: .now, title: String(localized: "Completed planned visits"),
                    before: completed, after: [], tripsBefore: trips, tripsAfter: trips))
            }
        }
        if saved, let completedPhotoIDs {
            ScannedAssetsStore.add(completedPhotoIDs)
            completedSources.insert("photos")
        }
        if saved {
            for source in completedSources { SyncSettings.setLastSync(source, Date()) }
        }
        if saved, photoDerivationApplied {
            // Advance derived sidecars only after the authoritative SwiftData transaction commits.
            // A failed save therefore retries the same build instead of accepting partial state.
            PhotoDerivedPlaceStore.save(photoDerivedKeys)
            PendingPhotoMapReconciliation.complete(reconciliationToken)
            if upgradePhotoReconciliationDue {
                SyncSettings.photoMapReconciledBuild = currentBuild
                Log.imports.info("Photo map reconciled for app build \(currentBuild, privacy: .public) from \(cachedPhotoCount, privacy: .public) cached photo(s)")
            }
        }
        if saved { notifyNewPlaces(created) }
        if saved, photoDerivationApplied {
            NotificationCenter.default.post(name: .photoDerivedMarksDidChange, object: nil)
        }

        // Constellations: work the visual index's long tail (the first-session pass indexed the
        // representatives; this keeps deepening the sky a batch at a time). Local thumbnails plus
        // whatever iCloud can serve; a cancelled run just retries the same batch next time.
        if constellationDue, !Task.isCancelled {
            await runConstellationBatch(reason: reason)
        }
        }
        // RootView already refreshes friends on every foreground activation; repeating it here
        // doubled the CloudKit traffic on each app switch. Background/manual runs still refresh.
        if reason != "foreground", !Task.isCancelled {
            await FriendUpdateService.shared.refreshAll(reason: reason)
        }
    }

    /// One background batch of Constellations visual indexing (~400 representatives). Planning
    /// and extraction both run detached; the plan is deterministic, so an expired task simply
    /// re-plans and continues where the last committed batch left off.
    private func runConstellationBatch(reason: String) async {
        // Vision over hundreds of photos is real CPU: never contend with a struggling device,
        // and NEVER with the launch window (a cold start's foreground sync used to kick a
        // multi-second plan + an 800-photo extraction while the splash was still rendering:
        // "freeze on app splash screen" on an 82k-photo library).
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled else {
            Log.constellations.debug("Constellation batch skipped (Low Power Mode)")
            return
        }
        if reason == "foreground", Date().timeIntervalSince(Self.processLaunch) < 45 {
            Log.constellations.debug("Constellation batch deferred (launch window)")
            return
        }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else {
            Log.constellations.debug("Constellation batch skipped (photos not authorized)")
            return
        }
        let indexed = ConstellationIndex.indexedAssetKeys(currentPrintRevision: ConstellationExtractor.printRevision)
        // Young indexes work in bigger bites so the sky has something early; foreground runs
        // take smaller bites than background ones (the user is holding the phone).
        let size: Int
        if reason == "foreground" {
            size = 250
        } else {
            size = indexed.count < 2_000 ? 800 : 400
        }
        let result = await CancellableImportWork.run { () -> (ConstellationExtractor.BatchResult, String?)? in
            guard !Task.isCancelled else { return nil }
            let spots = PhotoMetadataStore.sharedFilteredSpots()
            let plan = ConstellationPlanner.plan(spots: spots, alreadyIndexed: indexed)
            let batch = Array((plan.firstPass + plan.longTail).prefix(size))
            guard !batch.isEmpty else { return nil }
            let result = await ConstellationExtractor.indexAssets(batch, places: plan.places, allowNetwork: true)
            // Re-weave so new threads appear without the user doing anything (seconds, no images).
            if result.indexed > 0, !Task.isCancelled {
                let unseenBefore = ConstellationThreadStore.unseenIDs()
                let output = ConstellationEngine.recomputeAndStore()
                let newIDs = ConstellationThreadStore.unseenIDs().subtracting(unseenBefore)
                if let newest = output.threads.first(where: { newIDs.contains($0.id) }) {
                    let placeNames = ConstellationIndex.loadPlaces()
                    let names = newest.placeKeys.prefix(2).compactMap { placeNames[$0]?.name }
                    let headline: String = switch newest.family {
                    case .motif(let m): m.displayName
                    case .visualEcho: String(localized: "A visual echo")
                    case .ritual: String(localized: "Same week every year")
                    case .light(let l): l.displayName
                    }
                    if names.count == 2 { return (result, "\(headline): \(names[0]) + \(names[1])") }
                }
            }
            return (result, nil)
        }
        guard !Task.isCancelled else { return }
        if let (result, newThreadLine) = result {
            Log.constellations.info("Constellation background batch: \(result.indexed) indexed, \(result.cloudMisses.count) cloud misses")
            // "A new constellation formed": respects the map-growth notification level and
            // arrives at most once a day.
            if let newThreadLine, SyncSettings.newPlaceLevel != .off {
                let lastKey = "constellation.lastNotified"
                let last = UserDefaults.standard.object(forKey: lastKey) as? Date ?? .distantPast
                if Date().timeIntervalSince(last) > 20 * 3600 {
                    UserDefaults.standard.set(Date(), forKey: lastKey)
                    NotificationService.schedule(title: String(localized: "A new constellation formed"),
                                                 body: newThreadLine,
                                                 id: "constellation.new",
                                                 at: Date(timeIntervalSinceNow: 2),
                                                 url: "mapsake://constellations")
                }
            }
        } else {
            Log.constellations.debug("Constellation index is fully caught up")
        }
        if !Task.isCancelled { SyncSettings.setLastSync("constellation", Date()) }
    }

    /// Post a single summary notification for newly-added places at the chosen granularity.
    private func notifyNewPlaces(_ created: [PlaceMark]) {
        let notifiable = created.filter { SyncSettings.newPlaceLevel.notifies($0.kind) }
        guard !notifiable.isEmpty else { return }
        let countries = notifiable.filter { $0.kindRaw == PlaceKind.country.rawValue }.map {
            PlaceNameLocalization.name(
                $0.name, kind: .country, countryISO2: $0.countryISO2, locale: .current)
        }
        let body: String
        if !countries.isEmpty {
            let names = countries.prefix(3).joined(separator: ", ")
            body = countries.count > 3
                ? String(localized: "New: \(names), and more.")
                : String(localized: "New: \(names).")
        } else {
            body = String(localized: "\(notifiable.count) new places added to your map.")
        }
        NotificationService.post(title: String(localized: "Your map grew"), body: body)
    }

    // MARK: "On this day" memory reminders (opt-in, independent of sync sources)

    /// (Re)schedule the selected-day memory reminder for the next several days that have memories, so it
    /// keeps arriving even if the app isn't opened. No-op (and clears pending) when disabled.
    func scheduleMemoryNotification() {
        let dailyIDs = (0..<7).map { "memories.daily.\($0)" }
        let weeklyIDs = (0..<8).map { "atlas.weekly.\($0)" }
        NotificationService.cancel(ids: dailyIDs + weeklyIDs)
        let frequency = SyncSettings.atlasDigestFrequency
        guard frequency == .daily || frequency == .weekly, let container else {
            Log.app.info("Atlas Digest recurring memories disabled")
            return
        }
        let hour = SyncSettings.memoryNotifyHour
        let minute = SyncSettings.memoryNotifyMinute
        let cal = Calendar.current
        let now = Date()
        let marks = (try? ModelContext(container).fetch(FetchDescriptor<PlaceMark>())) ?? []
        Task { @MainActor in
            if frequency == .weekly {
                scheduleWeeklyDigests(ids: weeklyIDs, marks: marks, now: now, hour: hour)
                return
            }
            var slot = 0
            let candidates = MemoryNotificationPlanner.nextDates(
                after: now, weekdays: SyncSettings.memoryNotifyWeekdays,
                hour: hour, minute: minute, limit: 21, calendar: cal
            )
            for deliver in candidates where slot < dailyIDs.count {
                let c = cal.dateComponents([.month, .day], from: deliver)
                let years = await Memories.onThisDay(month: c.month ?? 1, day: c.day ?? 1, marks: marks,
                                                      excludeLived: SyncSettings.memoryExcludeLived)
                guard !years.isEmpty else { continue }
                NotificationService.schedule(title: String(localized: "On this day"), body: memoryBody(years),
                                             id: dailyIDs[slot], at: deliver, url: "mapsake://memories")
                slot += 1
            }
            Log.app.info("Scheduled \(slot, privacy: .public) memory notification(s)")
        }
    }

    @MainActor
    private func scheduleWeeklyDigests(ids: [String], marks: [PlaceMark], now: Date, hour: Int) {
        let cal = Calendar.current
        var scheduled = 0
        var weekOffset = 0
        while scheduled < ids.count && weekOffset < 12 {
            defer { weekOffset += 1 }
            guard let seed = cal.date(byAdding: .weekOfYear, value: weekOffset, to: now),
                  let deliver = cal.nextDate(after: seed, matching: DateComponents(hour: hour, weekday: 1),
                                             matchingPolicy: .nextTime), deliver > now,
                  let body = weeklyMemoryBody(endingAt: deliver, marks: marks) else { continue }
            NotificationService.schedule(title: String(localized: "Your weekly atlas"), body: body,
                                         id: ids[scheduled], at: deliver, url: "mapsake://memories")
            scheduled += 1
        }
        Log.app.info("Scheduled \(scheduled, privacy: .public) weekly Atlas Digest notification(s)")
    }

    private func weeklyMemoryBody(endingAt date: Date, marks: [PlaceMark]) -> String? {
        let cal = Calendar.current
        let days = (0..<7).compactMap { cal.date(byAdding: .day, value: -$0, to: date) }
        let monthDays = Set(days.map {
            let c = cal.dateComponents([.month, .day], from: $0)
            return "\(c.month ?? 0)-\(c.day ?? 0)"
        })
        var names: [String] = []
        var years = Set<Int>()
        for mark in marks where mark.kind == .city || mark.kind == .airport || mark.kind == .region {
            for presence in mark.presenceDays {
                let c = cal.dateComponents([.year, .month, .day], from: presence)
                guard monthDays.contains("\(c.month ?? 0)-\(c.day ?? 0)"), (c.year ?? 0) < cal.component(.year, from: date) else { continue }
                years.insert(c.year ?? 0)
                if !names.contains(mark.name) { names.append(mark.name) }
            }
        }
        guard !names.isEmpty else { return nil }
        let places = ListFormatter.localizedString(byJoining: Array(names.prefix(3)))
        if years.count == 1, let year = years.first {
            return String(localized: "This week in \(year), your atlas remembers \(places).")
        }
        return String(localized: "This week, your atlas remembers \(places) across \(years.count) years.")
    }

    /// Build copy from read-only snapshots so notification preferences cannot mutate travel data.
    private func memoryBody(_ years: [MemoryYear]) -> String {
        OnThisDayNotificationFormatter.body(
            snapshots: years.map { $0.notificationSnapshot() },
            configuration: SyncSettings.memoryNotificationConfiguration
        )
    }

    /// Bump a network source's failure counter; after 3 strikes disable it and notify.
    private func recordFailure(source: String, failures: () -> Int, set: (Int) -> Void, disable: () -> Void) {
        let n = failures() + 1
        set(n)
        Log.app.error("\(source, privacy: .public) background sync failed (\(n) in a row)")
        if n >= 3 {
            SyncSettings.setPausedAfterErrors(source.lowercased(), true)
            disable()
            set(0)
            NotificationService.post(
                title: String(localized: "\(source) updates paused"),
                body: String(localized: "We couldn't reach \(source) a few times in a row, so its background updates were turned off. Re-enable them anytime from Record."))
        }
    }
}

/// Pure calendar planner shared by notification scheduling and regression tests.
nonisolated enum MemoryNotificationPlanner {
    static func nextDates(
        after date: Date,
        weekdays: Set<Int>,
        hour: Int,
        minute: Int,
        limit: Int,
        calendar: Calendar = .current
    ) -> [Date] {
        guard limit > 0 else { return [] }
        let validDays = Set(weekdays.filter { (1...7).contains($0) })
        guard !validDays.isEmpty else { return [] }
        let safeHour = min(23, max(0, hour))
        let safeMinute = min(59, max(0, minute))
        let start = calendar.startOfDay(for: date)
        var result: [Date] = []
        var dayOffset = 0
        while result.count < limit && dayOffset < 366 * 3 {
            defer { dayOffset += 1 }
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: start),
                  validDays.contains(calendar.component(.weekday, from: day)),
                  let candidate = calendar.date(bySettingHour: safeHour, minute: safeMinute,
                                                second: 0, of: day),
                  candidate > date else { continue }
            result.append(candidate)
        }
        return result
    }
}
