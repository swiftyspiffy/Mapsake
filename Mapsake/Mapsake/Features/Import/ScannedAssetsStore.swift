//
//  ScannedAssetsStore.swift
//  Mapsake
//
//  Remembers which photo-library assets we've already scanned, so repeat imports only
//  process NEW photos (and merge their days/counts into existing marks). Stored as a JSON
//  array of PHAsset localIdentifiers in Application Support; cleared by the factory reset.
//
//  `nonisolated` + memoized: the id list is multi-MB at 100k+ assets, is read on every sync
//  run (including from background tasks), and used to be re-read + re-decoded from disk on
//  every call. The memo is lock-guarded; writes keep it in sync.
//

import Foundation
import OSLog

nonisolated enum ScannedAssetsStore {
    nonisolated(unsafe) private static var memo: Set<String>?
    nonisolated(unsafe) private static let lock = NSLock()

    private static var fileURL: URL? {
        guard let dir = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true) else { return nil }
        return dir.appendingPathComponent("scanned-photo-assets.json")
    }

    /// Asset ids scanned in previous imports (memoized after the first decode).
    static func load() -> Set<String> {
        lock.lock()
        if let memo { lock.unlock(); return memo }
        lock.unlock()
        var set: Set<String> = []
        if let url = fileURL, let data = try? Data(contentsOf: url),
           let arr = try? JSONDecoder().decode([String].self, from: data) {
            StoragePolicy.excludeFromBackup(url)
            set = Set(arr)
        }
        lock.lock(); memo = set; lock.unlock()
        return set
    }

    /// Record newly scanned asset ids (union with what's already stored).
    static func add(_ ids: [String]) {
        guard let url = fileURL, !ids.isEmpty else { return }
        var set = load()
        set.formUnion(ids)
        if let data = try? JSONEncoder().encode(Array(set)) {
            try? data.write(to: url, options: .atomic)
            StoragePolicy.excludeFromBackup(url)
            lock.lock(); memo = set; lock.unlock()
            Log.imports.info("Scanned-assets store now holds \(set.count) ids")
        }
    }

    /// Remove assets that disappeared or changed so a future scan may read them again.
    static func remove(_ ids: Set<String>) {
        guard !ids.isEmpty, let url = fileURL else { return }
        var set = load()
        guard !set.isDisjoint(with: ids) else { return }
        set.subtract(ids)
        if let data = try? JSONEncoder().encode(Array(set)) {
            try? data.write(to: url, options: .atomic)
            StoragePolicy.excludeFromBackup(url)
            lock.lock(); memo = set; lock.unlock()
        }
    }

    /// Forget everything (so a fresh import re-scans the whole library).
    static func reset() {
        guard let url = fileURL else { return }
        try? FileManager.default.removeItem(at: url)
        lock.lock(); memo = []; lock.unlock()
    }
}
