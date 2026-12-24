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

    nonisolated(unsafe) private static let memoLock = NSLock()
    nonisolated(unsafe) private static var memoized: Cache?

    nonisolated static func loadAssets() -> [String: IndexedAsset] { loadCache().assets }
    nonisolated static func loadPlaces() -> [String: ConstellationPlace] { loadCache().places }

    /// The feature-print revision the on-disk index was built with (0 = none yet). A build whose
    /// Vision revision differs treats the index as stale and re-extracts (prints from different
    /// revisions are not comparable).
    static var storedPrintRevision: Int { loadCache().printRevision }
    static var lastIndexedAt: Date? { loadCache().indexedAt }

    nonisolated private static func loadCache() -> Cache {
        memoLock.lock(); defer { memoLock.unlock() }
        if let m = memoized { return m }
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
            PerfStore.shared.updateDataCounts(["constellationIndexKB": data.count / 1024])
            if let c = try? JSONDecoder().decode(Cache.self, from: data) { return c }
            Log.constellations.error("Constellation index failed to decode; starting fresh")
            return Cache(version: schemaVersion, printRevision: 0, indexedAt: nil, assets: [:], places: [:])
        }
    }

    nonisolated private static func save(_ cache: Cache) {
        guard let url = indexURL else { return }
        Log.measure("constellation.index.save") {
            guard let data = try? JSONEncoder().encode(cache) else { return }
            try? data.write(to: url, options: .atomic)
            StoragePolicy.excludeFromBackup(url)
            PerfStore.shared.updateDataCounts(["constellationIndexKB": data.count / 1024,
                                               "constellationAssets": cache.assets.count])
            memoLock.lock(); memoized = cache; memoLock.unlock()
        }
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

    /// Merge one completed extractor batch (assets + the places that anchor them). The batch's
    /// print files must already be on disk: attributes are the commit point, so a killed run
    /// leaves only harmless orphan prints that the retry reuses.
    static func merge(assets new: [String: IndexedAsset], places newPlaces: [String: ConstellationPlace],
                      printRevision: Int) {
        var c = loadCache()
        if c.printRevision != 0 && c.printRevision != printRevision {
            // Revision changed under us (OS update mid-index): drop the stale index first.
            Log.constellations.error("Print revision changed (\(c.printRevision) -> \(printRevision)); resetting index")
            removeAllPrints()
            c = Cache(version: schemaVersion, printRevision: 0, indexedAt: nil, assets: [:], places: [:])
        }
        for (k, v) in new { c.assets[k] = v }
        for (k, v) in newPlaces where c.places[k] == nil { c.places[k] = v }
        c.printRevision = printRevision
        c.version = schemaVersion
        c.indexedAt = Date()
        save(c)
        Log.constellations.info("Constellation index now holds \(c.assets.count) assets across \(c.places.count) places")
    }

    /// Remove specific assets (e.g. after a photo exclusion) so they can never thread.
    static func remove(_ keys: Set<String>) {
        guard !keys.isEmpty else { return }
        var c = loadCache()
        for k in keys {
            c.assets.removeValue(forKey: k)
            if let url = printURL(for: k) { try? FileManager.default.removeItem(at: url) }
        }
        let usedPlaces = Set(c.assets.values.map(\.placeKey))
        c.places = c.places.filter { usedPlaces.contains($0.key) }
        save(c)
        Log.constellations.info("Removed \(keys.count, privacy: .public) asset(s) from the constellation index")
    }

    static func reset() {
        if let url = indexURL { try? FileManager.default.removeItem(at: url) }
        removeAllPrints()
        memoLock.lock(); memoized = nil; memoLock.unlock()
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
