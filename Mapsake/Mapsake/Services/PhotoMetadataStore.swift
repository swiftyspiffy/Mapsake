//
//  PhotoMetadataStore.swift
//  Mapsake
//
//  A persisted, per-asset cache of the photo metadata the Record Settings filters need:
//  coordinate, date, capture device, GPS altitude / speed, and screenshot / edited flags.
//  The photo scan reads each NEW located asset's metadata once (device comes from the
//  image's EXIF, read locally so we never download an iCloud-optimized original); after
//  that the map can be rebuilt purely from this cache (apply the current filters, no
//  PhotoKit re-read), which is what makes "auto-rebuild on settings change" fast.
//
//  Stored as JSON ([assetID: PhotoMeta]) in Application Support; cleared by the factory reset.
//

import Foundation
import Photos
import ImageIO
import CoreLocation
import OSLog

/// `nonisolated`: the cache is lock/UserDefaults/file-based (thread-safe by design) and is read
/// from background tasks (photo spots, prewarm, launch warm-up). The PhotoKit readers below carry
/// explicit @MainActor annotations and keep them.
nonisolated enum PhotoMetadataStore {
    static let unknownDevice = "Unknown device"
    /// Cheap, durable cardinality used only to select a memory-safe Atlas presentation before
    /// MapKit creates its first terrain graph. The JSON cache remains authoritative; this value
    /// is never used to add, remove, or count travel records.
    static let cachedAssetCountKey = "photoMetadata.cachedAssetCount"

    /// Immich asset ids are namespaced in the cache (`immich:<id>`) so the place inspector knows to
    /// fetch their thumbnail over the network (Immich photos aren't in the local Photos library).
    /// Local PHAsset ids are stored bare. The filters/rebuild/exclusion treat both identically.
    static let immichPrefix = "immich:"
    static func immichKey(_ id: String) -> String { immichPrefix + id }
    static func isImmich(_ key: String) -> Bool { key.hasPrefix(immichPrefix) }
    static func immichAssetID(_ key: String) -> String { String(key.dropFirst(immichPrefix.count)) }
    /// Drive scans persist metadata only, namespaced so Maplight can preserve source attribution.
    static let drivePrefix = "drive:"
    static func driveKey(_ id: String) -> String { drivePrefix + id }
    static func isDrive(_ key: String) -> Bool { key.hasPrefix(drivePrefix) }

    /// The set of fields we capture per photo. Bump this whenever `PhotoMeta` gains a field, so
    /// caches written by an older build are treated as stale and every photo is re-indexed to
    /// fill in the new field (instead of the import seeing "no new photos" and skipping). v1 is
    /// the fields: coordinate, date, device, altitude, speed, screenshot, edited.
    static let schemaVersion = 2

    // The read path below is `nonisolated`: it is lock/UserDefaults/file-based (thread-safe by
    // design, see the memo comment) and is called from background tasks (photo spots, prewarm,
    // launch warm-up). Under the project's MainActor default isolation, leaving it implicit made
    // every "off-main" read hop back to the main actor, which froze the UI it was meant to spare.
    nonisolated private static var fileURL: URL? {
        guard let dir = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true) else { return nil }
        return dir.appendingPathComponent("photo-metadata.json")
    }

    // MARK: Persistence

    /// On-disk wrapper: the metadata plus the schema version it was written with and when.
    private struct Cache: Codable { var version: Int; var indexedAt: Date?; var metas: [String: PhotoMeta] }

    /// In-memory memo of the decoded cache. The on-disk JSON is multi-MB (tens of thousands of
    /// assets), so re-reading + re-decoding it on every `load()` cost ~1s and, called on the main
    /// thread (data counts, the photos heatmap, feedback diagnostics, ...), froze the UI. We decode
    /// once and keep the result; `save()` / `reset()` keep it in sync. Guarded by a lock because
    /// loads happen on both background and main threads.
    nonisolated(unsafe) private static let memoLock = NSLock()
    nonisolated(unsafe) private static var memoized: (version: Int, indexedAt: Date?, metas: [String: PhotoMeta])?

    nonisolated static func load() -> [String: PhotoMeta] { loadCache().metas }

    /// Load the cache with its schema version + last-index timestamp (memoized after the first decode).
    /// Migrates the original plain-`[String: PhotoMeta]` format (pre-versioning) by treating it as
    /// version 0, so those users re-index once and pick up the device / altitude / speed fields.
    nonisolated static func loadCache() -> (version: Int, indexedAt: Date?, metas: [String: PhotoMeta]) {
        memoLock.lock(); defer { memoLock.unlock() }
        if let m = memoized { return m }
        let result = decodeFromDisk()
        memoized = result
        return result
    }

    nonisolated private static func decodeFromDisk() -> (version: Int, indexedAt: Date?, metas: [String: PhotoMeta]) {
        Log.measure("photoMeta.decode") {
            guard let url = fileURL, let data = try? Data(contentsOf: url) else { return (schemaVersion, nil, [:]) }
            StoragePolicy.excludeFromBackup(url)
            // Cache size on disk: decode time tracks bytes more than entries, so this explains why
            // one user's decode is 300ms and another's is 6s in a field report.
            PerfStore.shared.updateDataCounts(["photoCacheKB": data.count / 1024])
            if let c = try? JSONDecoder().decode(Cache.self, from: data) { return (c.version, c.indexedAt, c.metas) }
            if let dict = try? JSONDecoder().decode([String: PhotoMeta].self, from: data) { return (0, nil, dict) }
            return (schemaVersion, nil, [:])
        }
    }

    nonisolated private static func save(_ dict: [String: PhotoMeta]) {
        guard let url = fileURL else { return }
        Log.measure("photoMeta.save") {
            let cache = Cache(version: schemaVersion, indexedAt: Date(), metas: dict)
            guard let data = try? JSONEncoder().encode(cache) else { return }
            try? data.write(to: url, options: .atomic)
            StoragePolicy.excludeFromBackup(url)
            PerfStore.shared.updateDataCounts(["photoCacheKB": data.count / 1024])
            // Keep the memo current so the next load() reflects the write without re-decoding from disk.
            memoLock.lock()
            memoized = (cache.version, cache.indexedAt, dict)
            advanceCacheGeneration()
            spotsMemo = nil
            viewableSpotsMemo = nil
            memoLock.unlock()
            UserDefaults.standard.set(dict.count, forKey: cachedAssetCountKey)
        }
    }

    /// Best-effort count that never decodes the metadata cache. New writes provide the exact
    /// value. An installation that predates the counter gets a conservative estimate from the
    /// JSON byte size, then receives an exact value on its next cache write.
    static var fastEstimatedAssetCount: Int {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: cachedAssetCountKey) != nil {
            return max(0, defaults.integer(forKey: cachedAssetCountKey))
        }
        guard let url = fileURL,
              let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              bytes > 0 else { return 0 }
        // A PhotoMeta JSON row is normally 170-260 bytes including its asset identifier. Use 128
        // so an old cache enters the reduced tier early rather than underestimating memory risk.
        return max(1, bytes / 128)
    }

    /// When the cache was last written (a scan/back-fill). nil if never indexed.
    static var lastIndexedAt: Date? { loadCache().indexedAt }
    /// The schema version the on-disk cache was written with (0 = pre-versioning / needs re-index).
    static var storedSchemaVersion: Int { loadCache().version }

    /// Asset IDs we already hold CURRENT-schema metadata for, so a scan can skip them. Returns
    /// empty when the stored schema predates the code's (we now capture more per photo) or there's
    /// no cache, which forces a full re-index that back-fills the new fields. This is what lets a
    /// user who imported before photo metadata existed re-import and pick the new data up.
    static func indexedAssetIDs() -> Set<String> {
        let c = loadCache()
        return c.version >= schemaVersion ? Set(c.metas.keys) : []
    }

    /// True when re-indexing would capture data the current cache is missing (old schema / empty).
    static func needsReindex(scannedCount: Int) -> Bool {
        let c = loadCache()
        if c.version < schemaVersion { return true }       // schema grew since this cache was written
        return scannedCount > c.metas.count                 // assets marked scanned but not in the cache
    }

    /// Add newly-scanned assets' metadata (keeps existing entries), persist, return the full cache.
    @discardableResult
    static func merge(_ new: [String: PhotoMeta]) -> [String: PhotoMeta] {
        var dict = load()
        for (id, meta) in new { dict[id] = meta }
        save(dict)
        Log.imports.info("Photo metadata cache now holds \(dict.count) assets (schema v\(schemaVersion))")
        return dict
    }

    /// Fill only missing camera models while preserving every other cached field. Backfill writes
    /// once per batch so a large iCloud library never re-encodes the cache for every photo.
    static func mergeDeviceModels(_ models: [String: String]) {
        guard !models.isEmpty else { return }
        var dict = load()
        var changed = 0
        for (id, model) in models {
            guard var meta = dict[id], meta.device != model else { continue }
            meta.device = model
            dict[id] = meta
            changed += 1
        }
        if changed > 0 {
            save(dict)
            Log.imports.info("Backfilled camera model for \(changed, privacy: .public) photo(s)")
        }
    }

    static func reset() {
        guard let url = fileURL else { return }
        try? FileManager.default.removeItem(at: url)
        memoLock.lock()
        memoized = (schemaVersion, nil, [:])
        advanceCacheGeneration()
        spotsMemo = nil
        viewableSpotsMemo = nil
        memoLock.unlock()
        UserDefaults.standard.set(0, forKey: cachedAssetCountKey)
        Log.imports.info("Photo metadata cache reset (forces a full re-index on next import)")
    }

    static func resetExclusions() {
        UserDefaults.standard.removeObject(forKey: excludedKey)
        UserDefaults.standard.removeObject(forKey: syncedExcludedKey)
        advanceCacheGeneration()
        ConfigurationSyncSignal.changed()
    }

    /// Drop the in-memory memo (tens of MB at 50k assets); the next load() re-decodes from disk.
    /// Called from the app's memory-warning handler.
    nonisolated static func releaseMemoryCaches() {
        memoLock.lock(); memoized = nil; spotsMemo = nil; viewableSpotsMemo = nil; memoLock.unlock()
        Log.imports.debug("Photo metadata memo released (memory pressure)")
    }

    // MARK: Per-asset removal + permanent exclusion (the place inspector's drop actions)

    /// Photos the user has permanently excluded from indexing (the "never index this photo" action).
    /// Scans skip these and the rebuild filters them out, so they never contribute to the map again.
    private static let excludedKey = "photo.excludedAssetIDs"
    private static let syncedExcludedKey = "photo.syncedExcludedAssetIDs"
    nonisolated static var excludedAssetIDs: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: excludedKey) ?? []) }
        set {
            UserDefaults.standard.set(Array(newValue), forKey: excludedKey)
            advanceCacheGeneration()
            ConfigurationSyncSignal.changed()
        }
    }

    /// Portable identities for excluded photos. Immich IDs are already stable; Apple Photos local
    /// IDs are converted to PHCloudIdentifier strings. Unresolved cloud IDs stay pending until the
    /// same photo becomes available on this device.
    @MainActor
    static func portableExcludedAssetIDs() -> Set<String> {
        var portable = Set(UserDefaults.standard.stringArray(forKey: syncedExcludedKey) ?? [])
        let current = excludedAssetIDs
        portable.formUnion(current.filter { $0.contains(":") })
        let photos = current.filter { !$0.contains(":") }
        if !photos.isEmpty {
            let mapping = PhotoIdentifierMapping.cloudIdentifiers(for: Array(photos))
            for id in photos {
                if case .success(let cloud)? = mapping[id] { portable.insert("photos:\(cloud.stringValue)") }
            }
        }
        UserDefaults.standard.set(Array(portable).sorted(), forKey: syncedExcludedKey)
        return portable
    }

    @MainActor
    static func applySyncedExcludedAssetIDs(active: Set<String>, removed: Set<String>) {
        var portable = Set(UserDefaults.standard.stringArray(forKey: syncedExcludedKey) ?? [])
        portable.formUnion(active)
        portable.subtract(removed)

        let photos = portable.filter { $0.hasPrefix("photos:") }
        let removedPhotos = removed.filter { $0.hasPrefix("photos:") }
        let allPhotos = photos.union(removedPhotos)
        let pairs = allPhotos.map { id in
            (id, PHCloudIdentifier(stringValue: String(id.dropFirst("photos:".count))))
        }
        let mapping = PhotoIdentifierMapping.localIdentifiers(for: pairs.map(\.1))
        var local = excludedAssetIDs
        for id in active where !id.hasPrefix("photos:") { local.insert(id) }
        for id in removed where !id.hasPrefix("photos:") { local.remove(id) }
        for (portableID, cloud) in pairs {
            guard case .success(let localID)? = mapping[cloud] else { continue }
            if portable.contains(portableID) { local.insert(localID) } else { local.remove(localID) }
        }
        UserDefaults.standard.set(Array(portable).sorted(), forKey: syncedExcludedKey)
        excludedAssetIDs = local
    }

    /// Permanently exclude one asset from all future imports/indexes.
    static func excludeAsset(_ id: String) {
        var s = excludedAssetIDs
        s.insert(id)
        excludedAssetIDs = s
        Log.imports.info("Photo permanently excluded from indexing")
    }

    /// Remove specific assets from the cached index (the inspector's drop actions). Persists.
    static func removeMetadata(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        var dict = load()
        for id in ids { dict.removeValue(forKey: id) }
        save(dict)
        Log.imports.info("Removed \(ids.count, privacy: .public) photo(s) from the index")
    }

    /// Atomically replace one namespaced source while preserving every other source.
    static func replaceMetadata(prefix: String, with current: [String: PhotoMeta]) {
        var dict = load()
        dict = dict.filter { !$0.key.hasPrefix(prefix) }
        dict.merge(current) { _, new in new }
        save(dict)
    }

    // MARK: Device summary (for the Record Settings device list)

    struct DeviceStat: Identifiable, Sendable {
        var id: String { name }
        let name: String
        let count: Int
        let first: Date?
        let last: Date?
    }

    static func devices(_ cache: [String: PhotoMeta]) -> [DeviceStat] {
        var map: [String: (count: Int, first: Date?, last: Date?)] = [:]
        for m in cache.values {
            let key = m.device ?? unknownDevice
            var e = map[key] ?? (0, nil, nil)
            e.count += 1
            if let d = m.date {
                e.first = min(e.first ?? d, d)
                e.last = max(e.last ?? d, d)
            }
            map[key] = e
        }
        return map
            .map { DeviceStat(name: $0.key, count: $0.value.count, first: $0.value.first, last: $0.value.last) }
            .sorted { $0.count > $1.count }
    }

    // MARK: Filtered located points (applies the current RecordSettings per-asset filters)

    /// Every cached photo as a located point, ignoring filters. Used by the rebuild to know which
    /// places the cache can account for (so it never removes marks it can't reconstruct).
    nonisolated static func allPoints(_ cache: [String: PhotoMeta]) -> [LocatedPoint] {
        cache.values.map { LocatedPoint(lat: $0.lat, lon: $0.lon, date: $0.date, city: nil, state: nil, country: nil) }
    }

    // MARK: Shared filtered-spots snapshot

    /// One immutable copy of the filtered library, shared by every surface that used to
    /// materialize its own (Atlas photo pins, the photo-count index, constellation status):
    /// each copy is ~12-15MB at 82k photos and tab cycling used to hold several concurrently.
    /// Keyed by the cache generation + a fingerprint of the filter inputs, so any change simply
    /// re-materializes on next use. Arrays are copy-on-write: callers share storage.
    nonisolated(unsafe) private static var spotsMemo: (generation: Int, filters: Int, spots: [(id: String, meta: PhotoMeta)])?
    nonisolated(unsafe) private static var viewableSpotsMemo: (generation: Int, filters: Int, access: Int, spots: [(id: String, meta: PhotoMeta)])?
    // Keep the tiny revision lock separate from memoLock, which is held during disk decoding.
    // Atlas reads this revision on the main actor and must never wait for a cold library decode.
    private static let generationLock = NSLock()
    nonisolated(unsafe) private static var storedGeneration = 0
    private static var cacheGeneration: Int {
        generationLock.withLock { storedGeneration }
    }
    private static func advanceCacheGeneration() {
        generationLock.withLock { storedGeneration &+= 1 }
    }

    nonisolated private static func filterFingerprint() -> Int {
        var h = Hasher()
        h.combine(RecordSettings.disabledDevices)
        h.combine(RecordSettings.altitudeEnabled)
        h.combine(RecordSettings.maxAltitudeMeters)
        h.combine(RecordSettings.speedEnabled)
        h.combine(RecordSettings.maxSpeedMetersPerSec)
        h.combine(RecordSettings.excludeScreenshots)
        h.combine(RecordSettings.excludeEdited)
        h.combine(excludedAssetIDs)
        return h.finalize()
    }

    /// Identity only, no metadata decode or reconstruction of large preference collections.
    /// Actual filtering stays in the worker. Releasing disposable memory does not change this
    /// revision; imports, photo/place exclusions, access changes and filter/threshold edits do.
    static var projectionFingerprint: Int {
        var hash = Hasher()
        hash.combine(cacheGeneration)
        hash.combine(RecordSettings.revision)
        hash.combine(PhotoAccessSnapshotStore.fingerprint)
        return hash.finalize()
    }

    nonisolated(unsafe) private static var driveMemo: (generation: Int, value: Bool)?

    /// Whether any Google Drive photo metadata is cached, memoized per cache generation so origin
    /// checks never rescan every key. Imports and resets advance the generation.
    nonisolated static func containsDriveMetadata() -> Bool {
        let generation = cacheGeneration
        memoLock.lock()
        if let memo = driveMemo, memo.generation == generation {
            memoLock.unlock()
            return memo.value
        }
        memoLock.unlock()
        let value = load().keys.contains(where: isDrive)   // outside the lock: load() takes it itself
        memoLock.lock()
        driveMemo = (generation, value)
        memoLock.unlock()
        return value
    }

    /// The shared filtered snapshot, materialized once per (cache generation, filter state).
    nonisolated static func sharedFilteredSpots() -> [(id: String, meta: PhotoMeta)] {
        let filters = filterFingerprint()
        memoLock.lock()
        if let memo = spotsMemo, memo.generation == cacheGeneration, memo.filters == filters {
            let spots = memo.spots
            memoLock.unlock()
            return spots
        }
        let generation = cacheGeneration
        memoLock.unlock()
        let spots = filteredSpots(load())   // outside the lock: load() takes it itself
        memoLock.lock()
        spotsMemo = (generation, filters, spots)
        memoLock.unlock()
        Log.imports.debug("Shared filtered-spots snapshot materialized: \(spots.count, privacy: .public) spot(s)")
        return spots
    }

    /// The shared display snapshot. Travel derivation deliberately continues to use
    /// `sharedFilteredSpots`; this narrower view only hides source media revoked on this device.
    nonisolated static func sharedViewableSpots() -> [(id: String, meta: PhotoMeta)] {
        let filters = filterFingerprint()
        let access = PhotoAccessSnapshotStore.fingerprint
        memoLock.lock()
        if let memo = viewableSpotsMemo, memo.generation == cacheGeneration,
           memo.filters == filters, memo.access == access {
            let spots = memo.spots
            memoLock.unlock()
            return spots
        }
        let generation = cacheGeneration
        memoLock.unlock()
        let spots = viewableSpots(load())
        memoLock.lock()
        viewableSpotsMemo = (generation, filters, access, spots)
        memoLock.unlock()
        return spots
    }

    nonisolated static func viewableSpots(_ cache: [String: PhotoMeta]) -> [(id: String, meta: PhotoMeta)] {
        let policy = PhotoAccessSnapshotStore.policySnapshot()
        return filteredSpots(cache).filter { policy.allows($0.id) }
    }

    /// The cached photos that pass the current per-asset filters (disabled device, too high, too
    /// fast, screenshot, edited, permanently excluded), keeping each asset's id + metadata. The map's
    /// photo pins use this so a tapped pin can show the actual photos there.
    nonisolated static func filteredSpots(_ cache: [String: PhotoMeta], settings: PhotoFilterConfiguration = .init()) -> [(id: String, meta: PhotoMeta)] {
        let disabled = settings.disabledDevices
        let altOn = settings.altitudeEnabled, maxAlt = settings.maxAltitude
        let spdOn = settings.speedEnabled, maxSpd = settings.maxSpeed
        let exScreens = settings.excludeScreenshots, exEdited = settings.excludeEdited
        let excluded = excludedAssetIDs
        var out: [(id: String, meta: PhotoMeta)] = []
        for (id, m) in cache {
            if excluded.contains(id) { continue }   // permanently dropped in the place inspector
            if exScreens && m.screenshot { continue }
            if exEdited && m.edited { continue }
            if disabled.contains(m.device ?? unknownDevice) { continue }
            if altOn, let a = m.altitude, a > maxAlt { continue }
            if spdOn, let s = m.speed, s > maxSpd { continue }
            out.append((id, m))
        }
        return out
    }

    /// The located points that should contribute to the map (filters applied), without ids.
    nonisolated static func filteredPoints(_ cache: [String: PhotoMeta]) -> [LocatedPoint] {
        filteredSpots(cache).map { LocatedPoint(lat: $0.meta.lat, lon: $0.meta.lon, date: $0.meta.date,
                                                city: nil, state: nil, country: nil) }
    }

    // MARK: Reading metadata from PhotoKit

    /// Read one located asset's metadata. Altitude/speed/screenshot/edited are free (PhotoKit
    /// already has them); device requires the image's EXIF, read locally only (no iCloud
    /// download), so cloud-optimized originals simply resolve to an unknown device.
    /// `nonisolated`: PHAsset reads are thread-safe, and this is the dominant import phase, so
    /// it must run where the caller put it (a detached task), not hop back to the main actor.
    nonisolated static func readMeta(for asset: PHAsset) async -> PhotoMeta? {
        guard let loc = asset.location else { return nil }
        let altitude: Double? = loc.verticalAccuracy >= 0 ? loc.altitude : nil
        let speed: Double? = loc.speed >= 0 ? loc.speed : nil
        let screenshot = asset.mediaSubtypes.contains(.photoScreenshot)
        let edited = PHAssetResource.assetResources(for: asset).contains { $0.type == .adjustmentData }
        let device = await deviceModel(for: asset, networkAccessAllowed: false)
        return PhotoMeta(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude, date: asset.creationDate,
                         device: device, altitude: altitude, speed: speed, screenshot: screenshot, edited: edited,
                         modifiedAt: asset.modificationDate)
    }

    /// Read metadata for many assets serially (each local EXIF read is fast); reports
    /// (processed, total) so the importer can show real "X of Y photos" progress.
    nonisolated static func readMetas(for assets: [PHAsset],
                                      onProgress: @Sendable (_ processed: Int, _ total: Int) -> Void,
                                      onBatch: @Sendable (_ metas: [String: PhotoMeta],
                                                          _ processedAssetIDs: [String],
                                                          _ processed: Int,
                                                          _ total: Int) -> Void = { _, _, _, _ in },
                                      onPreview: (@Sendable ([String: PhotoMeta]) async -> Void)? = nil) async -> [String: PhotoMeta] {
        var out: [String: PhotoMeta] = [:]
        var batch: [String: PhotoMeta] = [:]
        var batchAssetIDs: [String] = []
        var preview: [String: PhotoMeta] = [:]
        var lastPreview = ContinuousClock.now
        let total = assets.count
        var processed = 0
        out.reserveCapacity(total)
        batch.reserveCapacity(250)
        batchAssetIDs.reserveCapacity(250)
        Log.imports.info("Reading metadata for \(total, privacy: .public) located photos")
        for (i, asset) in assets.enumerated() {
            if Task.isCancelled { Log.imports.info("Metadata read cancelled at \(i, privacy: .public)/\(total, privacy: .public)"); break }
            if let meta = await readMeta(for: asset) {
                out[asset.localIdentifier] = meta
                batch[asset.localIdentifier] = meta
                if onPreview != nil { preview[asset.localIdentifier] = meta }
            }
            batchAssetIDs.append(asset.localIdentifier)
            processed = i + 1
            // First photo immediately, then small/time-bounded batches. Awaiting the consumer
            // bounds the work to one preview instead of queuing tasks for an entire library.
            if let onPreview, !preview.isEmpty, !Task.isCancelled,
               processed == 1 || preview.count >= 25 || lastPreview.duration(to: .now) >= .milliseconds(250) {
                await onPreview(preview)
                preview.removeAll(keepingCapacity: true)
                lastPreview = .now
            }
            if processed % 25 == 0 || processed == total { onProgress(processed, total) }
            if processed % 250 == 0 {
                onBatch(batch, batchAssetIDs, processed, total)
                batch.removeAll(keepingCapacity: true)
                batchAssetIDs.removeAll(keepingCapacity: true)
            }
            if processed % 10_000 == 0 { Log.imports.info("Metadata read progress: \(processed, privacy: .public)/\(total, privacy: .public)") }
        }
        // Persist the final partial batch even when none of those assets produced metadata. The
        // processed watermark still matters: a relaunch should resume after this work instead of
        // repeating the tail of a very large iCloud-backed library.
        if processed % 250 != 0 { onBatch(batch, batchAssetIDs, processed, total) }
        if let onPreview, !preview.isEmpty, !Task.isCancelled { await onPreview(preview) }
        if !Task.isCancelled { onProgress(total, total) }
        Log.imports.info("Metadata read done: \(out.count, privacy: .public) of \(processed, privacy: .public) processed assets had usable metadata")
        return out
    }

    // MARK: Diagnostics (the Image Database screen + feedback attachments)

    /// A deep, human-readable picture of the photo index, for the Image Database screen and for
    /// the feedback bundle, so users can report exactly what's in (or missing from) their cache.
    struct Diagnostics: Sendable {
        var total = 0
        var withAltitude = 0
        var withSpeed = 0
        var withDate = 0
        var screenshots = 0
        var edited = 0
        var unknownDevice = 0
        var devices: [DeviceStat] = []
        var earliest: Date?
        var latest: Date?
        var altMin: Double?      // meters
        var altMax: Double?
        var speedMin: Double?    // m/s
        var speedMax: Double?
        var lastIndexedAt: Date?
        var storedSchema = 0
        var currentSchema = schemaVersion
        var scannedAssetCount = 0     // ids recorded as committed (ScannedAssetsStore)
        var passingCurrentFilters = 0 // photos that survive the active Record filters
    }

    /// `nonisolated`: touches only the lock-guarded memo + thread-safe stores, so the Image
    /// Database / feedback flows can compute it off the main actor.
    nonisolated static func diagnostics() -> Diagnostics {
        let c = loadCache()
        var d = Diagnostics()
        d.lastIndexedAt = c.indexedAt
        d.storedSchema = c.version
        d.scannedAssetCount = ScannedAssetsStore.load().count
        for m in c.metas.values {
            d.total += 1
            if let a = m.altitude { d.withAltitude += 1; d.altMin = min(d.altMin ?? a, a); d.altMax = max(d.altMax ?? a, a) }
            if let s = m.speed { d.withSpeed += 1; d.speedMin = min(d.speedMin ?? s, s); d.speedMax = max(d.speedMax ?? s, s) }
            if let dt = m.date { d.withDate += 1; d.earliest = min(d.earliest ?? dt, dt); d.latest = max(d.latest ?? dt, dt) }
            if m.screenshot { d.screenshots += 1 }
            if m.edited { d.edited += 1 }
            if m.device == nil { d.unknownDevice += 1 }
        }
        d.devices = devices(c.metas)
        d.passingCurrentFilters = filteredPoints(c.metas).count
        return d
    }

    /// The same diagnostics as plain text, appended to feedback reports so a bug about photos
    /// arrives with the index already described.
    @MainActor
    static func diagnosticsText() -> String {
        let d = diagnostics()
        func line(_ k: String, _ v: String) -> String { "  \(k): \(v)" }
        let df = Date.FormatStyle.dateTime.year().month().day()
        func dstr(_ x: Date?) -> String { x.map { $0.formatted(df) } ?? "—" }
        var out = ["--- image database ---"]
        out.append(line("indexed photos", "\(d.total)"))
        out.append(line("schema", "stored v\(d.storedSchema) / current v\(d.currentSchema)\(d.storedSchema < d.currentSchema ? " (re-index available)" : "")"))
        out.append(line("last indexed", d.lastIndexedAt.map { $0.formatted(.dateTime.year().month().day().hour().minute()) } ?? "never"))
        out.append(line("committed asset ids", "\(d.scannedAssetCount)"))
        out.append(line("passing current filters", "\(d.passingCurrentFilters)"))
        out.append(line("with date", "\(d.withDate)"))
        out.append(line("date range", "\(dstr(d.earliest)) to \(dstr(d.latest))"))
        out.append(line("with altitude", "\(d.withAltitude)" + (d.altMax != nil ? " (max \(Int(d.altMax!)) m)" : "")))
        out.append(line("with speed", "\(d.withSpeed)" + (d.speedMax != nil ? " (max \(Int(d.speedMax! * 3.6)) km/h)" : "")))
        out.append(line("screenshots", "\(d.screenshots)"))
        out.append(line("edited", "\(d.edited)"))
        out.append(line("unknown device", "\(d.unknownDevice)"))
        out.append("  devices:")
        if d.devices.isEmpty { out.append("    (none)") }
        for dev in d.devices {
            out.append("    \(dev.name): \(dev.count)" + (dev.first != nil ? " (\(dstr(dev.first)) to \(dstr(dev.last)))" : ""))
        }
        return out.joined(separator: "\n")
    }

    /// Capture a device model from TIFF or EXIF lens metadata. Normal imports pass `false`; only
    /// the user-started camera backfill allows PhotoKit to retrieve an iCloud original.
    nonisolated static func deviceModel(for asset: PHAsset,
                                        networkAccessAllowed: Bool) async -> String? {
        guard !Task.isCancelled, asset.mediaType == .image else { return nil }
        // Camera metadata belongs to the original. Asking for editing input also makes
        // Photos deserialize the asset's adjustments, even though we never edit it.
        let options = PHImageRequestOptions()
        options.version = .original
        options.isNetworkAccessAllowed = networkAccessAllowed
        let data: Data? = await withCheckedContinuation { continuation in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                continuation.resume(returning: data)
            }
        }
        guard !Task.isCancelled, let data else { return nil }
        return PhotoDeviceMetadataResolver.model(from: data)
    }
}
