//
//  PhotoDerivedPlaceStore.swift
//  Mapsake
//
//  Remembers which place keys the prior photo derivation could account for. Without this, removing
//  the last photo for a place makes that key disappear from the current derivation, so a mixed-source
//  mark can retain a phantom photo count forever. This is fully derived and excluded from backup.
//

import Foundation

nonisolated enum PhotoDerivedPlaceStore {
    private static let lock = NSLock()

    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("photo-derived-place-keys.json")
    }

    static func load() -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL),
              let keys = try? JSONDecoder().decode(Set<String>.self, from: data) else { return [] }
        return keys
    }

    static func save(_ keys: Set<String>) {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? JSONEncoder().encode(keys) else { return }
        try? data.write(to: fileURL, options: .atomic)
        StoragePolicy.excludeFromBackup(fileURL)
    }

    static func reset() {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }
}
