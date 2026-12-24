//
//  PhotoAccessSnapshotStore.swift
//  Mapsake
//
//  Device-local visibility for Apple Photos. Removing limited-library access hides source media
//  without deleting travel evidence or metadata that may still be supported on another device.
//

import Foundation
import Photos
import OSLog

extension Notification.Name {
    static let photoVisibilityDidChange = Notification.Name("mapsake.photoVisibilityDidChange")
}

enum PhotoAccessLevel: String, Codable, Equatable, Sendable {
    case full, limited, none

    init(_ status: PHAuthorizationStatus) {
        switch status {
        case .authorized: self = .full
        case .limited: self = .limited
        case .denied, .restricted, .notDetermined: self = .none
        @unknown default: self = .none
        }
    }
}

struct PhotoAccessSnapshot: Codable, Equatable, Sendable {
    var level: PhotoAccessLevel
    var accessibleAssetIDs: Set<String>
    var updatedAt: Date

    static let empty = PhotoAccessSnapshot(level: .none, accessibleAssetIDs: [], updatedAt: .distantPast)
}

/// Pure access policy used by the runtime store and regression tests. Namespaced remote sources
/// are not governed by Apple Photos authorization; Apple assets fail closed when access is absent
/// or the first limited-library snapshot has not completed yet.
nonisolated enum PhotoAccessPolicy {
    static func allows(
        _ assetID: String,
        liveLevel: PhotoAccessLevel,
        snapshot: PhotoAccessSnapshot
    ) -> Bool {
        if PhotoMetadataStore.isImmich(assetID) || PhotoMetadataStore.isDrive(assetID) { return true }
        switch liveLevel {
        case .full:
            return true
        case .none:
            return false
        case .limited:
            return snapshot.level == .limited && snapshot.accessibleAssetIDs.contains(assetID)
        }
    }

    static func viewableAssetIDs<S: Sequence>(
        _ ids: S,
        liveLevel: PhotoAccessLevel,
        snapshot: PhotoAccessSnapshot
    ) -> [String] where S.Element == String {
        ids.filter { allows($0, liveLevel: liveLevel, snapshot: snapshot) }
    }
}

struct HiddenPhotoRecord: Identifiable, Equatable, Sendable {
    let id: String
    let meta: PhotoMeta
}

/// Cached Apple Photos records that Mapsake can no longer display under the device's current
/// authorization. Remote-source records are governed by their own connections and are never listed.
nonisolated enum HiddenPhotoManager {
    static func records(
        in cache: [String: PhotoMeta],
        liveLevel: PhotoAccessLevel,
        snapshot: PhotoAccessSnapshot
    ) -> [HiddenPhotoRecord] {
        cache.compactMap { id, meta in
            guard !PhotoMetadataStore.isImmich(id), !PhotoMetadataStore.isDrive(id),
                  !PhotoAccessPolicy.allows(id, liveLevel: liveLevel, snapshot: snapshot) else { return nil }
            return HiddenPhotoRecord(id: id, meta: meta)
        }
        .sorted {
            if $0.meta.date != $1.meta.date { return ($0.meta.date ?? .distantPast) > ($1.meta.date ?? .distantPast) }
            return $0.id < $1.id
        }
    }

    static func records() -> [HiddenPhotoRecord] {
        let policy = PhotoAccessSnapshotStore.policySnapshot()
        return records(in: PhotoMetadataStore.load(), liveLevel: policy.liveLevel, snapshot: policy.snapshot)
    }
}

struct PhotoAccessPolicySnapshot: Sendable {
    let liveLevel: PhotoAccessLevel
    let snapshot: PhotoAccessSnapshot

    func allows(_ assetID: String) -> Bool {
        PhotoAccessPolicy.allows(assetID, liveLevel: liveLevel, snapshot: snapshot)
    }
}

nonisolated enum PhotoAccessSnapshotStore {
    static let revisionKey = "photos.accessSnapshot.revision"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var memo: PhotoAccessSnapshot?

    private static var fileURL: URL? {
        guard let directory = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else { return nil }
        return directory.appendingPathComponent("photo-access-snapshot.json")
    }

    static var revision: Int { UserDefaults.standard.integer(forKey: revisionKey) }
    static var fingerprint: Int {
        var hasher = Hasher()
        hasher.combine(revision)
        hasher.combine(benchmarkAssumesFullAccess)
        if !benchmarkAssumesFullAccess {
            hasher.combine(PHPhotoLibrary.authorizationStatus(for: .readWrite).rawValue)
        }
        return hasher.finalize()
    }

    static func snapshot() -> PhotoAccessSnapshot {
        lock.lock(); defer { lock.unlock() }
        if let memo { return memo }
        guard let url = fileURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(PhotoAccessSnapshot.self, from: data) else {
            let fallback = PhotoAccessSnapshot(
                level: PhotoAccessLevel(PHPhotoLibrary.authorizationStatus(for: .readWrite)),
                accessibleAssetIDs: [],
                updatedAt: .distantPast
            )
            memo = fallback
            return fallback
        }
        memo = decoded
        return decoded
    }

    static func allows(_ assetID: String) -> Bool {
        policySnapshot().allows(assetID)
    }

    static func viewableAssetIDs<S: Sequence>(_ ids: S) -> [String] where S.Element == String {
        let policy = policySnapshot()
        return ids.filter(policy.allows)
    }

    /// Capture live authorization and the persisted limited-library snapshot once for bulk reads.
    /// Calling PhotoKit and taking the snapshot lock once per cached photo is needlessly expensive.
    static func policySnapshot() -> PhotoAccessPolicySnapshot {
        if benchmarkAssumesFullAccess {
            return PhotoAccessPolicySnapshot(liveLevel: .full, snapshot: .empty)
        }
        return PhotoAccessPolicySnapshot(
            liveLevel: PhotoAccessLevel(PHPhotoLibrary.authorizationStatus(for: .readWrite)),
            snapshot: snapshot()
        )
    }

    /// Logic benchmarks seed synthetic Apple-photo identifiers that do not exist in PhotoKit.
    /// Their visibility must be deterministic without weakening the production fail-closed path.
    private static var benchmarkAssumesFullAccess: Bool {
        #if BENCH
        ProcessInfo.processInfo.environment["MAPSAKE_BENCH_ASSUME_PHOTOS_ACCESS"] == "1"
        #else
        false
        #endif
    }

    @discardableResult
    static func refresh() async -> Bool {
        let next = await Task.detached(priority: .utility) { buildSnapshot() }.value
        let previous = snapshot()
        guard next.level != previous.level || next.accessibleAssetIDs != previous.accessibleAssetIDs else {
            return false
        }
        persist(next)
        UserDefaults.standard.set(revision + 1, forKey: revisionKey)
        Log.imports.info("Photos access snapshot: level=\(next.level.rawValue, privacy: .public), accessible=\(next.accessibleAssetIDs.count, privacy: .public)")
        await MainActor.run {
            NotificationCenter.default.post(name: .photoVisibilityDidChange, object: nil)
        }
        return true
    }

    static func reset() {
        lock.lock()
        memo = nil
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
        lock.unlock()
        UserDefaults.standard.removeObject(forKey: revisionKey)
    }

    private static func buildSnapshot() -> PhotoAccessSnapshot {
        let level = PhotoAccessLevel(PHPhotoLibrary.authorizationStatus(for: .readWrite))
        var ids = Set<String>()
        if level == .limited {
            let options = PHFetchOptions()
            // PhotoKit otherwise omits images copied to the device through Finder/iTunes.
            options.includeAssetSourceTypes = [.typeUserLibrary, .typeiTunesSynced]
            options.includeHiddenAssets = false
            let result = PHAsset.fetchAssets(with: .image, options: options)
            ids.reserveCapacity(result.count)
            result.enumerateObjects { asset, _, stop in
                if Task.isCancelled { stop.pointee = true; return }
                ids.insert(asset.localIdentifier)
            }
        }
        return PhotoAccessSnapshot(level: level, accessibleAssetIDs: ids, updatedAt: .now)
    }

    private static func persist(_ snapshot: PhotoAccessSnapshot) {
        lock.lock(); defer { lock.unlock() }
        memo = snapshot
        guard let url = fileURL,
              let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
        StoragePolicy.excludeFromBackup(url)
    }
}

final class PhotoLibraryAccessMonitor: NSObject, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    static let shared = PhotoLibraryAccessMonitor()
    private let lock = NSLock()
    private var started = false

    func startAndRefresh() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        lock.lock()
        // Registering opens the Photos library too. An Explore-first launch must
        // not touch it or implicitly request access; retry after an explicit grant.
        let shouldStart = !started && (status == .authorized || status == .limited)
        if shouldStart { started = true }
        lock.unlock()
        if shouldStart { PHPhotoLibrary.shared().register(self) }
        Task { _ = await PhotoAccessSnapshotStore.refresh() }
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { _ = await PhotoAccessSnapshotStore.refresh() }
    }
}
