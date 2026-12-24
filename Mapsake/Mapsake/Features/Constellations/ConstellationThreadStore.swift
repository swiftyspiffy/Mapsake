//
//  ConstellationThreadStore.swift
//  Mapsake
//
//  Persistence for discovered threads + the user's curation state (keep / dismiss / seen) and
//  the precomputed constellation layout. Local JSON in Application Support (FriendFeedStore
//  pattern), deliberately NOT SwiftData: threads are derived data, recomputable from the index,
//  and keeping them out of the CloudKit container means zero schema changes to deploy.
//
//  Dismissed ids are never pruned: thread ids are content-derived, so a recompute that finds
//  the same connection again produces the same id and stays dismissed forever.
//

import Foundation
import OSLog

nonisolated enum ConstellationThreadStore {
    struct Store: Codable, Sendable {
        var scoringVersion: Int = 0
        var layoutVersion: Int? = nil     // optional: older stores decode fine and re-layout
        var scoredAssetCount: Int? = nil  // index size at the last weave (staleness detection)
        var layoutHash: String = ""
        var threads: [ConstellationThread] = []
        var layout: [String: ConstellationPoint] = [:]   // placeKey -> 3D cloud position
        var keptIDs: Set<String> = []
        var dismissedIDs: Set<String> = []
        var seenIDs: Set<String> = []
    }

    nonisolated private static var fileURL: URL? {
        guard let dir = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true) else { return nil }
        let sub = dir.appendingPathComponent("constellation", isDirectory: true)
        try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        return sub.appendingPathComponent("threads.json")
    }

    nonisolated(unsafe) private static let memoLock = NSLock()
    nonisolated(unsafe) private static var memoized: Store?

    nonisolated static func load() -> Store {
        memoLock.lock(); defer { memoLock.unlock() }
        if let m = memoized { return m }
        let result = decodeFromDisk()
        memoized = result
        return result
    }

    nonisolated private static func decodeFromDisk() -> Store {
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let store = try? JSONDecoder().decode(Store.self, from: data) else { return Store() }
        return store
    }

    nonisolated private static func save(_ store: Store) {
        guard let url = fileURL, let data = try? JSONEncoder().encode(store) else { return }
        try? data.write(to: url, options: .atomic)
        PerfStore.shared.updateDataCounts(["constellationThreads": store.threads.count])
        memoLock.lock(); memoized = store; memoLock.unlock()
    }

    /// Persist a completed engine run. Curation state survives; `discoveredAt` is preserved for
    /// threads that already existed (so "new constellation" detection compares against seenIDs,
    /// not timestamps).
    static func applyEngineResult(threads: [ConstellationThread], layout: [String: ConstellationPoint],
                                  layoutHash: String, scoringVersion: Int) {
        var store = load()
        let existing = Dictionary(store.threads.map { ($0.id, $0.discoveredAt) },
                                  uniquingKeysWith: { first, second in min(first, second) })
        store.threads = threads.map { t in
            var t = t
            if let was = existing[t.id] { t.discoveredAt = was }
            return t
        }
        store.layout = layout
        store.layoutHash = layoutHash
        store.layoutVersion = ConstellationLayout.layoutVersion
        store.scoredAssetCount = ConstellationIndex.loadAssets().count
        store.scoringVersion = scoringVersion
        save(store)
        Log.constellations.info("Thread store: \(store.threads.count) threads (\(store.dismissedIDs.count) dismissed, \(store.keptIDs.count) kept)")
    }

    /// Thread ids discovered but not yet seen or dismissed (drives the NEW badge + notification).
    static func unseenIDs() -> Set<String> {
        let s = load()
        return Set(s.threads.map(\.id)).subtracting(s.seenIDs).subtracting(s.dismissedIDs)
    }

    static func markSeen(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        var s = load()
        s.seenIDs.formUnion(ids)
        save(s)
    }

    static func keep(_ id: String) {
        var s = load()
        s.keptIDs.insert(id)
        s.dismissedIDs.remove(id)
        save(s)
        Log.constellations.info("Thread kept")
    }

    /// Dismiss a thread forever (content-stable id, so recomputes can't resurrect it).
    static func dismiss(_ id: String) {
        var s = load()
        s.dismissedIDs.insert(id)
        s.keptIDs.remove(id)
        s.threads.removeAll { $0.id == id }
        save(s)
        Log.constellations.info("Thread dismissed permanently")
    }

    static func reset() {
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
        memoLock.lock(); memoized = nil; memoLock.unlock()
        Log.constellations.info("Thread store reset")
    }

    nonisolated static func releaseMemoryCaches() {
        memoLock.lock(); memoized = nil; memoLock.unlock()
    }
}
