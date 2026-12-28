//
//  ConstellationIndex.swift
//  Mapsake
//
//  The Constellations visual-feature index: a persisted, per-asset cache of what each
//  representative photo LOOKS like (Vision feature print + scene labels + dominant palette +
//  light class), so the thread engine can find visual echoes between distant places without
//  ever re-reading the photo library. Mirrors PhotoMetadataStore's shape: a versioned JSON
//  attribute file decoded once into a lock-guarded memo, plus per-asset binary feature-print
//  files (too large for one JSON blob). Everything stays on device; cleared by factory reset.
//
//  Keys share PhotoMetadataStore's namespace (bare PHAsset localIdentifier, `immich:<id>`),
//  so the Record filters / exclusions line up 1:1. The index doubles as the indexing
//  watermark: an entry present means that asset is done.
//

import Foundation
import OSLog

nonisolated extension ConstellationIndex {
    /// Bump when `IndexedAsset` captures more per photo (new field / new print revision policy):
    /// an older on-disk index is then treated as empty and re-built, PhotoMetadataStore-style.
    static let schemaVersion = 1

    // MARK: Persistence

    private struct Cache: Codable {
        var version: Int
        var printRevision: Int
        var indexedAt: Date?
        var assets: [String: IndexedAsset]
        var places: [String: ConstellationPlace]
        // Older snapshots have no generation. Their first update writes a new snapshot.
        var generation: UUID?

        func accepts(printRevision revision: Int) -> Bool {
            version == ConstellationIndex.schemaVersion && (printRevision == 0 || printRevision == revision)
        }

        mutating func apply(_ batch: Cache) {
            assets.merge(batch.assets) { _, new in new }
            places.merge(batch.places) { old, _ in old }
            indexedAt = batch.indexedAt
        }
    }

    private static var batchesDirectory: URL? {
        directory?.appendingPathComponent("batches", isDirectory: true)
    }

    private static func batchURL(in directory: URL, generation: UUID, number: Int) -> URL {
        directory.appendingPathComponent("\(generation.uuidString)-\(number).json")
    }

    nonisolated private static var directory: URL? {
        guard let dir = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true) else { return nil }
        let sub = dir.appendingPathComponent("constellation", isDirectory: true)
        try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        return sub
    }
    nonisolated private static var indexURL: URL? { directory?.appendingPathComponent("index.json") }
    nonisolated private static var printsDirectory: URL? {
        guard let dir = directory?.appendingPathComponent("fp", isDirectory: true) else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        StoragePolicy.excludeFromBackup(dir)
        return dir
    }

    private static let memoLock = NSLock()
    nonisolated(unsafe) private static var memoized: Cache?
    nonisolated(unsafe) private static var pendingBatches = 0

    nonisolated static func loadAssets() -> [String: IndexedAsset] { loadCache().assets }
    nonisolated static func loadPlaces() -> [String: ConstellationPlace] { loadCache().places }

    /// The feature-print revision the on-disk index was built with (0 = none yet). A build whose
    /// Vision revision differs treats the index as stale and re-extracts (prints from different
    /// revisions are not comparable).
    static var storedPrintRevision: Int { loadCache().printRevision }
    static var lastIndexedAt: Date? { loadCache().indexedAt }

    nonisolated private static func loadCache() -> Cache {
        memoLock.lock(); defer { memoLock.unlock() }
        return loadLocked()
    }

    /// Hold memoLock across each read-modify-write so compaction cannot race an exclusion.
    private static func loadLocked() -> Cache {
        if let m = memoized { return m }
        pendingBatches = 0
        let result = decodeFromDisk()
        memoized = result
        return result
    }

    nonisolated private static func decodeFromDisk() -> Cache {
        Log.measure("constellation.index.decode") {
            guard let url = indexURL, let data = try? Data(contentsOf: url) else {
                return Cache(version: schemaVersion, printRevision: 0, indexedAt: nil, assets: [:], places: [:])
            }
            StoragePolicy.excludeFromBackup(url)
            let decoder = JSONDecoder()
            guard var cache = try? decoder.decode(Cache.self, from: data) else {
                Log.constellations.error("Could not decode the constellation index")
                return Cache(version: schemaVersion, printRevision: 0, indexedAt: nil, assets: [:], places: [:])
            }
            var bytes = data.count
            if let generation = cache.generation, let dir = batchesDirectory {
                // A suspended run may have stopped between any two atomic batch writes.
                while true {
                    let file = batchURL(in: dir, generation: generation, number: pendingBatches + 1)
                    guard let data = try? Data(contentsOf: file),
                          let batch = try? decoder.decode(Cache.self, from: data),
                          batch.version == cache.version, batch.printRevision == cache.printRevision else { break }
                    cache.apply(batch)
                    pendingBatches += 1
                    bytes += data.count
                }
            }
            PerfStore.shared.updateDataCounts(["constellationIndexKB": bytes / 1024])
            return cache
        }
    }

    private static func checkpointLocked(_ batch: Cache, generation: UUID) -> Bool {
        guard let dir = batchesDirectory else { return false }
        do {
            if pendingBatches == 0 {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                StoragePolicy.excludeFromBackup(dir)
            }
            let file = batchURL(in: dir, generation: generation, number: pendingBatches + 1)
            try JSONEncoder().encode(batch).write(to: file, options: .atomic)
            pendingBatches += 1
            return true
        } catch {
            Log.constellations.error("Falling back to a full snapshot after a checkpoint failure")
            return false
        }
    }

    /// Switch generations atomically before retiring old batches. If interrupted during
    /// cleanup, a subsequent load cannot replay them over a newer snapshot or removal.
    private static func saveLocked(_ cache: Cache) {
        guard let url = indexURL else { return }
        Log.measure("constellation.index.save") {
            var snapshot = cache
            snapshot.generation = UUID()
            do {
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: url, options: .atomic)
                StoragePolicy.excludeFromBackup(url)
                memoized = snapshot
                pendingBatches = 0
                if let dir = batchesDirectory { try? FileManager.default.removeItem(at: dir) }
                PerfStore.shared.updateDataCounts(["constellationIndexKB": data.count / 1024,
                                                   "constellationAssets": snapshot.assets.count])
            } catch {
                Log.constellations.error("Keeping checkpoints after a constellation snapshot failure")
            }
        }
    }

    static func compact() {
        memoLock.lock(); defer { memoLock.unlock() }
        let cache = loadLocked()
        if pendingBatches > 0 { saveLocked(cache) }
    }

    /// Asset keys already indexed at the CURRENT schema + print revision (the watermark).
    /// Returns empty when the schema grew or the Vision print revision changed, which forces a
    /// clean re-extract of everything.
    static func indexedAssetKeys(currentPrintRevision: Int) -> Set<String> {
        let c = loadCache()
        guard c.version >= schemaVersion else { return [] }
        guard c.printRevision == 0 || c.printRevision == currentPrintRevision else { return [] }
        return Set(c.assets.keys)
    }

    /// Clear incompatible prints before the extractor writes the first new one.
    static func prepareForExtraction(printRevision: Int) {
        memoLock.lock(); defer { memoLock.unlock() }
        let cache = loadLocked()
        if !cache.accepts(printRevision: printRevision) { resetLocked() }
    }

    /// Print files are already on disk. Only a durable batch advances the watermark.
    static func merge(assets new: [String: IndexedAsset], places newPlaces: [String: ConstellationPlace],
                      printRevision: Int, asCheckpoint: Bool = false) {
        memoLock.lock(); defer { memoLock.unlock() }
        var cache = loadLocked()
        let batch = Cache(version: schemaVersion, printRevision: printRevision, indexedAt: Date(),
                          assets: new, places: newPlaces)
        if !cache.accepts(printRevision: printRevision) {
            saveLocked(batch)
            return
        }
        if cache.printRevision != printRevision {
            cache.printRevision = printRevision
            cache.generation = nil
        }
        memoized = nil  // Allow in-place dictionary updates when no reader holds the previous values.
        cache.apply(batch)
        if asCheckpoint, let generation = cache.generation, checkpointLocked(batch, generation: generation) {
            memoized = cache
        } else {
            saveLocked(cache)
        }
    }

    /// Remove specific assets (e.g. after a photo exclusion) so they can never thread.
    static func remove(_ keys: Set<String>) {
        guard !keys.isEmpty else { return }
        memoLock.lock(); defer { memoLock.unlock() }
        var c = loadLocked()
        memoized = nil
        for k in keys {
            c.assets.removeValue(forKey: k)
            if let url = printURL(for: k) { try? FileManager.default.removeItem(at: url) }
        }
        let usedPlaces = Set(c.assets.values.map(\.placeKey))
        c.places = c.places.filter { usedPlaces.contains($0.key) }
        saveLocked(c)
        if memoized == nil {
            // Keep exclusions effective in memory after a failed write. Force another full
            // snapshot before accepting any further incremental checkpoints.
            c.generation = nil
            memoized = c
        }
        Log.constellations.info("Removed \(keys.count, privacy: .public) asset(s) from the constellation index")
    }

    static func reset() {
        memoLock.lock(); defer { memoLock.unlock() }
        resetLocked()
    }

    private static func resetLocked() {
        if let url = indexURL { try? FileManager.default.removeItem(at: url) }
        if let dir = batchesDirectory { try? FileManager.default.removeItem(at: dir) }
        removeAllPrints()
        memoized = nil
        pendingBatches = 0
        Log.constellations.info("Constellation index reset")
    }

    /// Drop the in-memory memo; the next load re-decodes from disk. Called from the app's
    /// memory-warning handler alongside PhotoMetadataStore's.
    nonisolated static func releaseMemoryCaches() {
        memoLock.lock(); memoized = nil; memoLock.unlock()
        Log.constellations.debug("Constellation index memo released (memory pressure)")
    }

    // MARK: Feature-print files

    /// Binary layout: UInt32 revision, UInt32 element count (both little-endian), then
    /// `count` Float32s. ~3KB per asset; kept as one small file each so the engine can load
    /// just the prints it needs (never the whole set).
    nonisolated static func encodePrint(_ floats: [Float], revision: Int) -> Data {
        var data = Data(capacity: 8 + floats.count * 4)
        var rev = UInt32(revision).littleEndian
        var count = UInt32(floats.count).littleEndian
        withUnsafeBytes(of: &rev) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &count) { data.append(contentsOf: $0) }
        floats.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }

    nonisolated static func decodePrint(_ data: Data) -> (revision: Int, floats: [Float])? {
        guard data.count >= 8 else { return nil }
        let rev = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self).littleEndian }
        let count = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self).littleEndian }
        guard data.count == 8 + Int(count) * 4 else { return nil }
        var floats = [Float](repeating: 0, count: Int(count))
        _ = floats.withUnsafeMutableBytes { data.copyBytes(to: $0, from: 8..<data.count) }
        return (Int(rev), floats)
    }

    /// Sanitized per-asset file name (PHAsset ids contain `/`).
    nonisolated private static func printURL(for key: String) -> URL? {
        let safe = key.replacingOccurrences(of: "/", with: "-")
        return printsDirectory?.appendingPathComponent(safe + ".fp")
    }

    static func writePrint(_ floats: [Float], for key: String, revision: Int) {
        guard let url = printURL(for: key) else { return }
        try? encodePrint(floats, revision: revision).write(to: url, options: .atomic)
        StoragePolicy.excludeFromBackup(url)
    }

    /// Load one asset's feature print (nil when the asset has none or the file is malformed).
    nonisolated static func printVector(for key: String) -> [Float]? {
        guard let url = printURL(for: key), let data = try? Data(contentsOf: url) else { return nil }
        return decodePrint(data)?.floats
    }

    nonisolated private static func removeAllPrints() {
        guard let dir = printsDirectory else { return }
        try? FileManager.default.removeItem(at: dir)
    }

    /// How many print files exist on disk (diagnostics).
    static func printFileCount() -> Int {
        guard let dir = printsDirectory,
              let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return 0 }
        return names.filter { $0.hasSuffix(".fp") }.count
    }
}
