//
//  TestImportStore.swift
//  Mapsake
//
//  Backs the "Test imports" toggle (Settings → Advanced). While that toggle is on, every import
//  records the PlaceMark ids it created here with a 10-minute expiry; a purge (run at launch, on
//  foreground, and on a timer) deletes them once expired — so a new third-party importer can be
//  tried without polluting the real profile.
//
//  Purely local + additive: it only remembers `PlaceMark.id` + a date in an Application Support JSON
//  file, so there's no SwiftData / CloudKit model change. The expiry survives relaunches.
//

import Foundation
import OSLog

enum TestImportStore {
    /// One recorded test import: the marks it created and when they should be removed.
    private struct Entry: Codable { let ids: [UUID]; let expiry: Date }

    /// How long an imported place sticks around in test mode.
    static let ttl: TimeInterval = 600   // 10 minutes

    private static let lock = NSLock()

    private static var fileURL: URL? {
        guard let dir = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true) else { return nil }
        return dir.appendingPathComponent("test-imports.json")
    }

    private static func load() -> [Entry] {
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        StoragePolicy.excludeFromBackup(url)
        return entries
    }

    private static func save(_ entries: [Entry]) {
        guard let url = fileURL else { return }
        if entries.isEmpty { try? FileManager.default.removeItem(at: url); return }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: url, options: .atomic)
        StoragePolicy.excludeFromBackup(url)
    }

    /// Record an import's created marks for removal after `ttl`.
    static func record(markIDs: [UUID]) {
        guard !markIDs.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        var entries = load()
        entries.append(Entry(ids: markIDs, expiry: Date().addingTimeInterval(ttl)))
        save(entries)
        Log.imports.info("Test imports: recorded \(markIDs.count, privacy: .public) marks, removing in \(Int(ttl / 60), privacy: .public) min")
    }

    /// Return the ids of every entry whose expiry has passed, removing those entries from the store.
    static func takeExpired(now: Date = Date()) -> [UUID] {
        lock.lock(); defer { lock.unlock() }
        let entries = load()
        guard !entries.isEmpty else { return [] }
        var expired: [UUID] = []
        var keep: [Entry] = []
        for e in entries {
            if e.expiry <= now { expired.append(contentsOf: e.ids) } else { keep.append(e) }
        }
        if !expired.isEmpty { save(keep) }
        return expired
    }

    /// Total marks currently pending removal (for the Advanced footer).
    static var pendingCount: Int {
        lock.lock(); defer { lock.unlock() }
        return load().reduce(0) { $0 + $1.ids.count }
    }

    /// Forget all pending test imports (factory reset; the marks themselves are deleted separately).
    static func reset() {
        lock.lock(); defer { lock.unlock() }
        save([])
    }
}
