//
//  ConstellationModel.swift
//  Mapsake
//
//  The main-actor state for Constellations: owns the charting pipeline (planner -> extractor
//  -> engine), consumes its live event stream into published state the sky renders from, and
//  fronts the thread store for the UI (keep / dismiss / seen). Created once in RootView and
//  injected via the environment (TravelDNAModel pattern). The pipeline itself runs detached
//  and outlives the view: leaving mid-charting never cancels it (a background-task assertion
//  covers app backgrounding, the BackgroundSyncService long tail picks up whatever remains).
//

import Foundation
import CoreGraphics
import SwiftUI
import OSLog
#if canImport(Photos)
import Photos
#endif

/// Live events from the charting pipeline to the UI (coalesced by the model).
enum ChartingEvent: Sendable {
    case phase(ConstellationModel.Phase)
    case planned(count: Int, places: [String: ConstellationPlace])
    case progress(done: Int)
    case photoIndexed(assetKey: String, placeKey: String, motifs: [ConstellationMotif], light: LightClass)
    case backfillWaiting(Int)
    case provisionalTick          // enough new photos landed; the model re-scores off to the side
    case provisional(threads: [ConstellationThread], layout: [String: ConstellationPoint])
}

@MainActor @Observable
final class ConstellationModel {
    enum Phase: Sendable, Equatable {
        case idle          // never charted, nothing indexed
        case planning
        case extracting
        case weaving
        case ready         // threads + layout available
        case denied        // photo access refused
    }

    private(set) var phase: Phase = .idle
    private(set) var progressDone = 0
    private(set) var progressPlanned = 0
    private(set) var backfillWaiting = 0
    private(set) var threads: [ConstellationThread] = []
    private(set) var layout: [String: ConstellationPoint] = [:]
    private(set) var places: [String: ConstellationPlace] = [:]
    private(set) var litPlaceKeys: Set<String> = []
    private(set) var motifCounts: [ConstellationMotif: Int] = [:]
    /// The most recent indexed photos (newest last), for the flying-medallion animation.
    private(set) var recentIndexed: [(id: String, placeKey: String)] = []
    /// Fired when the final reveal should play (weaving finished with threads).
    private(set) var revealStamp: Date?
    private(set) var unseenCount = 0
    /// Library-wide indexing status (representatives indexed vs the full plan), for the small
    /// progress ring + status sheet. Refreshed lazily; 0/0 until first computed.
    private(set) var indexDone = 0
    private(set) var indexTotal = 0
    /// One exemplar photo per threaded place (the sky's medallions + share snapshots).
    private(set) var nodeImages: [String: UIImage] = [:]
    @ObservationIgnored private var nodeImagesKey = ""
    private(set) var isLoadingNodeImages = false
    @ObservationIgnored private var nodeImageTask: Task<Void, Never>?
    @ObservationIgnored private var nodeImageGeneration = UUID()

    var indexingComplete: Bool { indexTotal > 0 && indexDone >= indexTotal }

    @ObservationIgnored private var lastStatusKey = ""

    /// Recompute the status off-main (a planner pass over the metadata cache: seconds on a
    /// very large library, so memoized on the index + cache sizes).
    func refreshIndexStatus() {
        let key = "i\(ConstellationIndex.loadAssets().count)|p\(PhotoMetadataStore.load().count)|a\(PhotoAccessSnapshotStore.fingerprint)"
        guard key != lastStatusKey else { return }
        lastStatusKey = key
        Task {
            let status = await Task.detached(priority: .utility) { () -> (done: Int, total: Int) in
                let indexed = ConstellationIndex.indexedAssetKeys(
                    currentPrintRevision: ConstellationExtractor.printRevision)
                let spots = PhotoMetadataStore.sharedViewableSpots()
                let plan = ConstellationPlanner.plan(spots: spots, alreadyIndexed: indexed)
                let pending = plan.firstPass.count + plan.longTail.count
                return (plan.totalCandidates - pending, plan.totalCandidates)
            }.value
            indexDone = status.done
            indexTotal = status.total
        }
    }

    /// Load a medallion for every threaded place: its thread-pair asset when the engine chose
    /// one, else any indexed photo there. Progressive; re-runs when the thread set changes.
    func loadNodeImagesIfNeeded() {
        let key = threads.map(\.id).sorted().joined()
        guard key != nodeImagesKey else { return }
        nodeImageTask?.cancel()
        let generation = UUID()
        nodeImageGeneration = generation
        nodeImagesKey = key
        let currentThreads = threads
        isLoadingNodeImages = true
        nodeImageTask = Task {
            defer { if nodeImageGeneration == generation { isLoadingNodeImages = false } }
            var wanted: [String: String] = [:]
            for thread in currentThreads {
                for pair in thread.pairs {
                    if wanted[pair.placeKeyA] == nil,
                       PhotoAccessSnapshotStore.allows(pair.assetKeyA) {
                        wanted[pair.placeKeyA] = pair.assetKeyA
                    }
                    if wanted[pair.placeKeyB] == nil,
                       PhotoAccessSnapshotStore.allows(pair.assetKeyB) {
                        wanted[pair.placeKeyB] = pair.assetKeyB
                    }
                }
            }
            let threadedKeys = Set(currentThreads.flatMap(\.placeKeys))
            let missing = threadedKeys.subtracting(wanted.keys)
            if !missing.isEmpty {
                let fallbacks = await Task.detached(priority: .utility) { () -> [String: String] in
                    var out: [String: String] = [:]
                    for (assetKey, asset) in ConstellationIndex.loadAssets().sorted(by: { $0.key < $1.key }) {
                        if missing.contains(asset.placeKey), out[asset.placeKey] == nil,
                           PhotoAccessSnapshotStore.allows(assetKey) {
                            out[asset.placeKey] = assetKey
                        }
                    }
                    return out
                }.value
                wanted.merge(fallbacks) { a, _ in a }
            }
            guard !Task.isCancelled, nodeImagesKey == key else { return }
            // Publish in batches: 60 per-image mutations of an @Observable dict re-render
            // every watching surface 60 times.
            var pending: [String: UIImage] = [:]
            for (placeKey, assetKey) in wanted.sorted(by: { $0.key < $1.key }) where nodeImages[placeKey] == nil {
                if Task.isCancelled { return }
                if let image = await ConstellationThumbs.small(assetKey, edge: 256) {
                    guard !Task.isCancelled, nodeImagesKey == key else { return }
                    pending[placeKey] = image
                    if pending.count >= 8 {
                        nodeImages.merge(pending) { a, _ in a }
                        pending = [:]
                    }
                }
            }
            if !pending.isEmpty { nodeImages.merge(pending) { a, _ in a } }
            Log.constellations.debug("Node medallions loaded: \(self.nodeImages.count)/\(threadedKeys.count)")
        }
    }

    func photoVisibilityChanged() {
        nodeImageTask?.cancel()
        isLoadingNodeImages = false
        lastStatusKey = ""
        nodeImages = [:]
        nodeImagesKey = ""
        refreshIndexStatus()
        loadNodeImagesIfNeeded()
    }

    @ObservationIgnored private var chartingTask: Task<Void, Never>?
    @ObservationIgnored private var provisionalPending = false
    @ObservationIgnored private var quickFingerprint = ""

    var isCharting: Bool { phase == .planning || phase == .extracting || phase == .weaving }
    var hasSky: Bool { !threads.isEmpty }
    /// True when the feature has never produced anything and charting hasn't started.
    var needsFirstChart: Bool { phase == .idle && threads.isEmpty }

    // MARK: Loading what already exists

    /// Cheap gate called from tiles / onAppear: loads persisted threads, or re-scores when the
    /// scoring version moved on, without ever re-extracting.
    func refreshIfNeeded() {
        let store = ConstellationThreadStore.load()
        let indexCount = ConstellationIndex.loadAssets().count
        let quick = "t\(store.threads.count)|s\(store.scoringVersion)|i\(indexCount)|d\(store.dismissedIDs.count)"
        guard quick != quickFingerprint, !isCharting else { return }
        quickFingerprint = quick
        let indexGrewPastScore = indexCount > (store.scoredAssetCount ?? 0) + 150
        if !store.threads.isEmpty, store.scoringVersion == ConstellationEngine.scoringVersion,
           store.layoutVersion == ConstellationLayout.layoutVersion, !indexGrewPastScore {
            adopt(threads: store.threads, layout: store.layout)
            phase = .ready
        } else if indexCount > 0 {
            // Index exists but threads are stale/missing: re-score off-main (seconds, no images).
            Task {
                let output = await Task.detached(priority: .userInitiated) {
                    ConstellationEngine.recomputeAndStore()
                }.value
                self.adopt(threads: output.threads, layout: output.layout)
                if !output.threads.isEmpty { self.phase = .ready }
                self.quickFingerprint = ""
            }
        }
    }

    /// Re-weave immediately after an asset is removed or changed so no card, sky, or reel can keep
    /// showing a constellation that depended on an exempted/deleted photo.
    func reconcileAfterPhotoIndexChange() async {
        nodeImageTask?.cancel()
        isLoadingNodeImages = false
        let output = await Task.detached(priority: .userInitiated) {
            ConstellationEngine.recomputeAndStore()
        }.value
        nodeImages = [:]
        nodeImagesKey = ""
        adopt(threads: output.threads, layout: output.layout)
        phase = output.threads.isEmpty && ConstellationIndex.loadAssets().isEmpty ? .idle : .ready
        lastStatusKey = ""
        refreshIndexStatus()
        Log.constellations.info("Reconciled constellations after photo index change")
    }

    private func adopt(threads newThreads: [ConstellationThread], layout newLayout: [String: ConstellationPoint]) {
        threads = newThreads
        layout = newLayout
        places = ConstellationIndex.loadPlaces()
        litPlaceKeys = Set(newThreads.flatMap(\.placeKeys))
        unseenCount = ConstellationThreadStore.unseenIDs().count
        var counts: [ConstellationMotif: Int] = [:]
        for asset in ConstellationIndex.loadAssets().values {
            for m in ConstellationMotif.motifs(in: asset.labels) { counts[m, default: 0] += 1 }
        }
        motifCounts = counts
    }

    // MARK: Charting (the first-run experience)

    /// Start (or resume) the representatives-first charting pass. Safe to call again: the plan
    /// is deterministic and the index is the watermark, so it continues where it left off.
    func startCharting() {
        guard !isCharting else { return }
        chartingTask?.cancel()
        phase = .planning
        progressDone = 0
        Log.constellations.info("Charting started")
        SyncSettings.constellationIndexEnabled = true   // the explicit opt-in moment
        chartingTask = Task { [weak self] in
            await self?.runChartingPipeline()
        }
    }

    private func runChartingPipeline() async {
        #if canImport(Photos)
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            phase = .denied
            Log.constellations.info("Charting stopped: photos not authorized")
            return
        }
        #endif
        // Keep going if the app is backgrounded mid-pass (same discipline as BackgroundSyncService).
        #if canImport(UIKit) && !os(tvOS)
        var assertion: UIBackgroundTaskIdentifier = .invalid
        assertion = UIApplication.shared.beginBackgroundTask(withName: "mapsake.constellation.chart") {
            if assertion != .invalid { UIApplication.shared.endBackgroundTask(assertion); assertion = .invalid }
        }
        defer { if assertion != .invalid { UIApplication.shared.endBackgroundTask(assertion) } }
        #endif

        let (stream, continuation) = AsyncStream.makeStream(of: ChartingEvent.self,
                                                            bufferingPolicy: .bufferingNewest(256))
        let consumer = Task { [weak self] in
            for await event in stream { self?.apply(event) }
        }

        let indexed = ConstellationIndex.indexedAssetKeys(currentPrintRevision: ConstellationExtractor.printRevision)
        await Task.detached(priority: .userInitiated) {
            let spots = PhotoMetadataStore.sharedViewableSpots()
            let plan = ConstellationPlanner.plan(spots: spots, alreadyIndexed: indexed)
            continuation.yield(.planned(count: plan.firstPass.count, places: plan.places))
            continuation.yield(.phase(.extracting))
            // Serial extractor loop mutating these; the box keeps @Sendable closures legal.
            final class Counters: @unchecked Sendable { var done = 0; var sinceTick = 0 }
            let counters = Counters()
            let onAsset: @Sendable (String, ConstellationIndex.IndexedAsset) -> Void = { key, asset in
                counters.done += 1
                counters.sinceTick += 1
                continuation.yield(.progress(done: counters.done))
                continuation.yield(.photoIndexed(assetKey: key, placeKey: asset.placeKey,
                                                 motifs: Array(ConstellationMotif.motifs(in: asset.labels)),
                                                 light: asset.light))
                if counters.sinceTick >= 250 {
                    counters.sinceTick = 0
                    continuation.yield(.provisionalTick)   // re-score runs concurrently, never stalls this loop
                }
            }
            // Pass 1: local thumbnails only (fast); iCloud misses queue for pass 2.
            let pass1 = await ConstellationExtractor.indexAssets(plan.firstPass, places: plan.places,
                                                                 allowNetwork: false, onAsset: onAsset)
            if !pass1.cloudMisses.isEmpty, !Task.isCancelled {
                continuation.yield(.backfillWaiting(pass1.cloudMisses.count))
                _ = await ConstellationExtractor.indexAssets(pass1.cloudMisses, places: plan.places,
                                                             allowNetwork: true, onAsset: onAsset)
                continuation.yield(.backfillWaiting(0))
            }
            continuation.yield(.phase(.weaving))
            let output = ConstellationEngine.recomputeAndStore()
            continuation.yield(.provisional(threads: output.threads, layout: output.layout))
            continuation.yield(.phase(.ready))
            continuation.finish()
        }.value
        _ = await consumer.value
        // Adopt final store state + arm the reveal.
        adopt(threads: ConstellationThreadStore.load().threads, layout: ConstellationThreadStore.load().layout)
        phase = .ready
        revealStamp = Date()
        quickFingerprint = ""
        BackgroundSyncService.shared.schedule()   // the long tail continues in the background
        Log.constellations.info("Charting finished: \(self.threads.count) threads")
    }

    nonisolated private static func engineInput() -> ConstellationEngine.Input {
        let store = ConstellationThreadStore.load()
        return ConstellationEngine.Input(assets: ConstellationIndex.loadAssets(),
                                         places: ConstellationIndex.loadPlaces(),
                                         kept: store.keptIDs,
                                         dismissed: store.dismissedIDs,
                                         loadPrint: { ConstellationIndex.printVector(for: $0) })
    }

    private func apply(_ event: ChartingEvent) {
        switch event {
        case .phase(let p):
            phase = p
        case .planned(let count, let plannedPlaces):
            progressPlanned = count
            places = ConstellationIndex.loadPlaces().merging(plannedPlaces) { old, _ in old }
        case .progress(let done):
            progressDone = done
        case .photoIndexed(let assetKey, let placeKey, let motifs, _):
            litPlaceKeys.insert(placeKey)
            for m in motifs { motifCounts[m, default: 0] += 1 }
            recentIndexed.append((assetKey, placeKey))
            if recentIndexed.count > 8 { recentIndexed.removeFirst(recentIndexed.count - 8) }
        case .backfillWaiting(let n):
            backfillWaiting = n
        case .provisionalTick:
            guard !provisionalPending else { break }
            provisionalPending = true
            Task {
                let output = await Task.detached(priority: .utility) {
                    ConstellationEngine.run(Self.engineInput())
                }.value
                self.apply(.provisional(threads: output.threads, layout: output.layout))
                self.provisionalPending = false
            }
        case .provisional(let newThreads, let newLayout):
            threads = newThreads
            layout = newLayout
            litPlaceKeys.formUnion(newThreads.flatMap(\.placeKeys))
        }
    }

    // MARK: Curation

    func keep(_ thread: ConstellationThread) {
        ConstellationThreadStore.keep(thread.id)
        unseenCount = ConstellationThreadStore.unseenIDs().count
    }

    /// Dismiss forever, then re-score so a replacement thread can surface behind it.
    func dismiss(_ thread: ConstellationThread) {
        ConstellationThreadStore.dismiss(thread.id)
        threads.removeAll { $0.id == thread.id }
        Task {
            let output = await Task.detached(priority: .userInitiated) {
                ConstellationEngine.recomputeAndStore()
            }.value
            self.adopt(threads: output.threads, layout: output.layout)
        }
    }

    func markAllSeen() {
        ConstellationThreadStore.markSeen(Set(threads.map(\.id)))
        unseenCount = 0
        ConstellationSeen.markSeen()
    }

    #if DEBUG
    /// Headless-verification replay (`-constellationReplay 1`): re-enacts a charting session
    /// from the fixture-seeded stores on a timer, so the overlay + reveal can be screenshotted
    /// in the Simulator with no photo permission. Uses the real event path end to end.
    func runFixtureReplay() {
        guard !isCharting else { return }
        let store = ConstellationThreadStore.load()
        let finalThreads = store.threads
        let finalLayout = store.layout
        let entries = Array(ConstellationIndex.loadAssets())
        phase = .planning
        places = ConstellationIndex.loadPlaces()
        threads = []; layout = [:]; litPlaceKeys = []; motifCounts = [:]
        progressDone = 0
        progressPlanned = 3500
        chartingTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .seconds(1))
            self.apply(.phase(.extracting))
            for step in 0..<40 {
                try? await Task.sleep(for: .milliseconds(200))
                self.apply(.progress(done: (step + 1) * 87))
                if !entries.isEmpty {
                    let (key, asset) = entries[step % entries.count]
                    self.apply(.photoIndexed(assetKey: key, placeKey: asset.placeKey,
                                             motifs: Array(ConstellationMotif.motifs(in: asset.labels)),
                                             light: asset.light))
                }
                if step == 14 { self.apply(.provisional(threads: Array(finalThreads.prefix(1)), layout: finalLayout)) }
                if step == 28 { self.apply(.provisional(threads: finalThreads, layout: finalLayout)) }
            }
            self.apply(.phase(.weaving))
            try? await Task.sleep(for: .seconds(1.4))
            self.apply(.provisional(threads: finalThreads, layout: finalLayout))
            self.apply(.phase(.ready))
            self.adopt(threads: finalThreads, layout: finalLayout)
            self.revealStamp = Date()
        }
    }
    #endif
}

/// NEW-badge seen state for the Profile tile (TravelDNASeen pattern).
nonisolated enum ConstellationSeen {
    private static let key = "constellation.seen"
    static var isSeen: Bool { UserDefaults.standard.bool(forKey: key) }
    static func markSeen() { UserDefaults.standard.set(true, forKey: key) }
}
