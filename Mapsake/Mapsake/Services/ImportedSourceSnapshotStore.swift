//
//  ImportedSourceSnapshotStore.swift
//  Mapsake
//
//  Tracks marks created by replaceable external datasets. Refreshed sources can remove rows they
//  created without risking pre-existing legacy, manual, or unrelated imported data.
//

import Foundation
import SwiftData
import OSLog

@MainActor
enum ImportedSourceSnapshotStore {
    private struct Snapshot: Codable {
        var present: Set<String> = []
        var owned: Set<String> = []
    }

    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("imported-source-snapshots.json")
    }

    private static func load() -> [String: Snapshot] {
        guard let data = try? Data(contentsOf: fileURL),
              let value = try? JSONDecoder().decode([String: Snapshot].self, from: data) else { return [:] }
        StoragePolicy.excludeFromBackup(fileURL)
        return value
    }

    private static func save(_ value: [String: Snapshot]) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: fileURL, options: .atomic)
        StoragePolicy.excludeFromBackup(fileURL)
    }

    static func reconcile(sourceID: String, currentKeys: Set<String>, created: [PlaceMark],
                          allMarks: [PlaceMark], context: ModelContext) {
        var stores = load()
        let old = stores[sourceID] ?? Snapshot()
        var next = Snapshot(present: currentKeys,
                            owned: old.owned.intersection(currentKeys)
                                .union(created.map(MarkController.key)))
        let staleOwned = old.owned.subtracting(currentKeys)
        var removed = 0
        for key in staleOwned {
            let other = stores.keys.sorted().first { id in
                id != sourceID && stores[id]?.present.contains(key) == true
            }
            if let other {
                stores[other]?.owned.insert(key)
            } else if let mark = allMarks.first(where: { MarkController.key($0) == key }),
                      mark.source != .manual {
                context.delete(mark)
                removed += 1
            }
        }
        next.owned.subtract(staleOwned)
        stores[sourceID] = next
        save(stores)
        Log.imports.info("Source snapshot \(sourceID, privacy: .public): \(currentKeys.count, privacy: .public) current, \(removed, privacy: .public) stale mark(s) removed")
    }

    static func reset() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
