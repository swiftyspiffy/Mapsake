//
//  PhotoSearchIndexStore.swift
//  Mapsake
//
//  Versioned, regenerable Photo Explorer index. The expensive geographic matches are kept across
//  launches in Caches and excluded from backup. It contains metadata/search text only, never image
//  bytes or irreplaceable user data. User organization is refreshed without resolving geography.
//

import Foundation
import OSLog

nonisolated enum PhotoSearchIndexStore {
    private static let schemaVersion = 2

    private struct UserProjection: Codable, Equatable {
        var photos: [String: PhotoUserAnnotation]
        var locationNotes: [String: String]

        init(_ backup: PhotoLibraryBackup) {
            photos = backup.photos
            locationNotes = backup.locationNotes
        }

        var backup: PhotoLibraryBackup { PhotoLibraryBackup(photos: photos, locationNotes: locationNotes) }
    }

    private struct Envelope: Codable {
        var version: Int
        var metadataSchemaVersion: Int
        var metadataIndexedAt: Date?
        var metadataCount: Int
        var localeIdentifier: String
        var excludedAssetIDs: Set<String>
        /// Only fields that affect individual search records. Saved searches and history should
        /// never duplicate themselves into this derived cache or trigger an 82k-record refresh.
        var userData: UserProjection
        var records: [PhotoSearchRecord]
    }

    private static var fileURL: URL? {
        guard let dir = try? FileManager.default.url(for: .cachesDirectory,
                                                     in: .userDomainMask,
                                                     appropriateFor: nil,
                                                     create: true) else { return nil }
        return dir.appendingPathComponent("photo-explorer-index.plist")
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var memoized: Envelope?

    // One writer, with at most one replacement waiting. Never let a late encode
    // recreate a cleared index or replace a newer generation.
    private static let writer = DispatchQueue(label: "mapsake.photo-index.save", qos: .utility)
    nonisolated(unsafe) private static var generation: UInt64 = 0
    nonisolated(unsafe) private static var pending: Envelope?

    /// Return the current search index. A valid in-memory or disk copy avoids all geographic work;
    /// an organization-only change performs a cheap projection refresh over the saved records.
    static func records(userData: PhotoLibraryBackup) -> [PhotoSearchRecord] {
        lock.lock(); defer { lock.unlock() }
        let metadata = PhotoMetadataStore.loadCache()
        let excluded = PhotoMetadataStore.excludedAssetIDs
        let locale = Locale.current.identifier
        let userProjection = UserProjection(userData)

        if var cached = memoized, metadataMatches(cached, metadata: metadata,
                                                  excluded: excluded, locale: locale) {
            if cached.userData != userProjection {
                cached.records = refresh(cached.records, userData: userData)
                cached.userData = userProjection
                persist(cached)
                memoized = cached
            }
            Log.imports.debug("Photo Explorer index memory hit: \(cached.records.count, privacy: .public) records")
            return cached.records
        }

        if var cached = loadFromDisk(), metadataMatches(cached, metadata: metadata,
                                                        excluded: excluded, locale: locale) {
            if cached.userData != userProjection {
                cached.records = refresh(cached.records, userData: userData)
                cached.userData = userProjection
                persist(cached)
            }
            memoized = cached
            Log.imports.info("Photo Explorer restored \(cached.records.count, privacy: .public) records from disk")
            return cached.records
        }

        Log.imports.info("Building Photo Explorer index for \(metadata.metas.count, privacy: .public) photos")
        let built = Log.measure("photoExplorer.index") {
            PhotoSearchEngine.build(metadata: metadata.metas, userData: userData)
        }
        let envelope = Envelope(
            version: schemaVersion,
            metadataSchemaVersion: metadata.version,
            metadataIndexedAt: metadata.indexedAt,
            metadataCount: metadata.metas.count,
            localeIdentifier: locale,
            excludedAssetIDs: excluded,
            userData: userProjection,
            records: built)
        persist(envelope)
        memoized = envelope
        Log.imports.info("Photo Explorer index ready: \(built.count, privacy: .public) records")
        return built
    }

    /// Clear only the derived search index. Photo metadata, favorites, notes, and images remain.
    static func reset() {
        lock.lock(); defer { lock.unlock() }
        memoized = nil
        generation &+= 1
        pending = nil
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
        PerfStore.shared.updateDataCounts(["photoSearchCacheKB": 0])
        Log.imports.info("Photo Explorer derived index cleared")
    }

    /// Drop RAM under pressure; the next open restores the same index from disk.
    static func releaseMemoryCache() {
        lock.lock(); memoized = nil; lock.unlock()
        Log.imports.debug("Photo Explorer memory index released")
    }

    static var diskSizeBytes: Int {
        guard let url = fileURL,
              let values = try? url.resourceValues(forKeys: [.fileSizeKey]) else { return 0 }
        return values.fileSize ?? 0
    }

    private static func metadataMatches(
        _ cached: Envelope,
        metadata: (version: Int, indexedAt: Date?, metas: [String: PhotoMeta]),
        excluded: Set<String>,
        locale: String
    ) -> Bool {
        cached.version == schemaVersion
            && cached.metadataSchemaVersion == metadata.version
            && cached.metadataIndexedAt == metadata.indexedAt
            && cached.metadataCount == metadata.metas.count
            && cached.localeIdentifier == locale
            && cached.excludedAssetIDs == excluded
    }

    private static func refresh(_ records: [PhotoSearchRecord],
                                userData: PhotoLibraryBackup) -> [PhotoSearchRecord] {
        Log.measure("photoExplorer.userDataRefresh") {
            PhotoSearchEngine.refreshUserData(in: records, userData: userData)
        }
    }

    private static func loadFromDisk() -> Envelope? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        StoragePolicy.excludeFromBackup(url)
        PerfStore.shared.updateDataCounts(["photoSearchCacheKB": data.count / 1024])
        return Log.measure("photoExplorer.cache.decode") {
            do {
                return try decode(data)
            } catch {
                Log.imports.error("Could not read Photo Explorer index: \(error.localizedDescription, privacy: .public)")
                try? FileManager.default.removeItem(at: url)
                return nil
            }
        }
    }

    /// Called under lock. Queued work captures no photo records.
    private static func persist(_ envelope: Envelope) {
        generation &+= 1
        let ticket = generation
        pending = envelope
        writer.async {
            let next = lock.withLock { () -> Envelope? in
                guard ticket == generation else { return nil }
                defer { pending = nil }
                return pending
            }
            guard let next else { return }
            save(next, ticket: ticket)
        }
    }

    private static func save(_ envelope: Envelope, ticket: UInt64) {
        guard let url = fileURL else { return }
        Log.measure("photoExplorer.cache.save") {
            do {
                let data = try encode(envelope)
                lock.lock(); defer { lock.unlock() }
                guard generation == ticket else { return }
                try data.write(to: url, options: .atomic)
                StoragePolicy.excludeFromBackup(url)
                PerfStore.shared.updateDataCounts(["photoSearchCacheKB": data.count / 1024])
                Log.imports.debug("Saved Photo Explorer index: \(data.count / 1024, privacy: .public) KB")
            } catch {
                Log.imports.error("Could not save Photo Explorer index: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func encode(_ envelope: Envelope) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let plist = try encoder.encode(envelope)
        return try (plist as NSData).compressed(using: .lzfse) as Data
    }

    private static func decode(_ data: Data) throws -> Envelope {
        // The direct decode is a migration fallback for the brief uncompressed development build.
        let plist = (try? (data as NSData).decompressed(using: .lzfse) as Data) ?? data
        return try PropertyListDecoder().decode(Envelope.self, from: plist)
    }

    #if DEBUG || BENCH
    static func waitForPendingWritesForTesting() { writer.sync {} }

    /// Exercises the exact on-disk codec without touching the simulator's real cache file.
    static func encodedCacheForTesting(records: [PhotoSearchRecord],
                                       userData: PhotoLibraryBackup) throws -> Data {
        let envelope = Envelope(version: schemaVersion,
                                metadataSchemaVersion: PhotoMetadataStore.schemaVersion,
                                metadataIndexedAt: .now,
                                metadataCount: records.count,
                                localeIdentifier: Locale.current.identifier,
                                excludedAssetIDs: [],
                                userData: UserProjection(userData),
                                records: records)
        return try encode(envelope)
    }

    static func decodedCacheForTesting(_ data: Data) throws
        -> (records: [PhotoSearchRecord], userData: PhotoLibraryBackup) {
        let decoded = try decode(data)
        return (decoded.records, decoded.userData.backup)
    }
    #endif
}
