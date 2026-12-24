//
//  PhotoLibraryScope.swift
//  Mapsake
//
//  Device-local selection of the Apple Photos content Mapsake indexes. PhotoKit album
//  identifiers are not portable between devices, so this deliberately never participates in
//  ConfigurationSyncCoordinator. The same scan plan is consumed by foreground imports and
//  background automation.
//

import Foundation
import Photos
import OSLog

enum PhotoLibraryScopeMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case entireLibrary
    case selectedAlbums

    var id: String { rawValue }
}

struct PhotoAlbumReference: Codable, Hashable, Identifiable, Sendable {
    let id: String
    var title: String
}

struct PhotoLibraryScopeConfiguration: Codable, Equatable, Sendable {
    var mode: PhotoLibraryScopeMode = .entireLibrary
    var albums: [PhotoAlbumReference] = []

    var normalized: Self {
        var seen = Set<String>()
        var copy = self
        copy.albums = albums.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        if copy.mode == .entireLibrary { copy.albums = [] }
        return copy
    }
}

enum PhotoLibraryScopeChangeBehavior: Equatable, Sendable {
    case futureImportsOnly
    case rebuild
}

struct PhotoLibraryScanPlan: Equatable, Sendable {
    let configuration: PhotoLibraryScopeConfiguration
    /// Selected albums become an authoritative local snapshot only after the user explicitly
    /// chooses Rebuild. Future-only changes append new evidence without deleting older evidence.
    let reconcilesSelection: Bool
    let requiresFullRescan: Bool

    var requestedAlbumIDs: Set<String> { Set(configuration.albums.map(\.id)) }

    func canReconcile(hasFullLibraryAccess: Bool, resolvedAlbumIDs: Set<String>) -> Bool {
        guard hasFullLibraryAccess else { return false }
        switch configuration.mode {
        case .entireLibrary:
            return true
        case .selectedAlbums:
            return reconcilesSelection && !requestedAlbumIDs.isEmpty && resolvedAlbumIDs == requestedAlbumIDs
        }
    }
}

nonisolated enum PhotoLibraryScopeStore {
    private struct PersistedState: Codable {
        var configuration = PhotoLibraryScopeConfiguration()
        var reconcilesSelection = false
        var requiresFullRescan = false
    }

    static let stateKey = "photos.libraryScope.v1"
    static let revisionKey = "photos.libraryScope.revision"

    static func configuration(defaults: UserDefaults = .standard) -> PhotoLibraryScopeConfiguration {
        state(defaults: defaults).configuration.normalized
    }

    static func scanPlan(defaults: UserDefaults = .standard) -> PhotoLibraryScanPlan {
        let stored = state(defaults: defaults)
        return PhotoLibraryScanPlan(configuration: stored.configuration.normalized,
                                    reconcilesSelection: stored.reconcilesSelection,
                                    requiresFullRescan: stored.requiresFullRescan)
    }

    /// Persists only on this device. Returns whether the caller must clear its scanned-asset
    /// watermark so the next run reads every asset in the new scope.
    @discardableResult
    static func apply(_ configuration: PhotoLibraryScopeConfiguration,
                      behavior: PhotoLibraryScopeChangeBehavior,
                      defaults: UserDefaults = .standard) -> Bool {
        let normalized = configuration.normalized
        let rebuild = behavior == .rebuild
        let state = PersistedState(
            configuration: normalized,
            reconcilesSelection: normalized.mode == .selectedAlbums && rebuild,
            requiresFullRescan: rebuild
        )
        persist(state, defaults: defaults)
        defaults.set(defaults.integer(forKey: revisionKey) + 1, forKey: revisionKey)
        Log.imports.info("Photos scope changed: mode=\(normalized.mode.rawValue, privacy: .public), albums=\(normalized.albums.count, privacy: .public), rebuild=\(rebuild, privacy: .public)")
        return rebuild
    }

    static func markFullRescanCompleted(defaults: UserDefaults = .standard) {
        var stored = state(defaults: defaults)
        guard stored.requiresFullRescan else { return }
        stored.requiresFullRescan = false
        persist(stored, defaults: defaults)
    }

    static func reset(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: stateKey)
        defaults.removeObject(forKey: revisionKey)
    }

    static func summary(_ configuration: PhotoLibraryScopeConfiguration? = nil) -> String {
        let value = (configuration ?? self.configuration()).normalized
        switch value.mode {
        case .entireLibrary:
            return String(localized: "Entire photo library")
        case .selectedAlbums:
            let count = value.albums.count
            if count == 0 { return String(localized: "No albums selected") }
            if count == 1 { return String(localized: "1 selected album") }
            return String.localizedStringWithFormat(String(localized: "%lld selected albums"), count)
        }
    }

    private static func state(defaults: UserDefaults) -> PersistedState {
        guard let data = defaults.data(forKey: stateKey),
              let decoded = try? JSONDecoder().decode(PersistedState.self, from: data) else {
            return PersistedState()
        }
        return decoded
    }

    private static func persist(_ state: PersistedState, defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: stateKey)
    }
}

/// Pure helper used by the scanner and benchmark suite. A photo may belong to several selected
/// albums; it must still be read exactly once.
nonisolated enum PhotoAlbumAssetIDPlanner {
    static func uniqueIDs(in albums: [[String]]) -> [String] {
        var seen = Set<String>()
        return albums.flatMap { $0 }.filter { seen.insert($0).inserted }
    }
}

struct LocatedPhotoAssetSnapshot: @unchecked Sendable {
    var assets: [PHAsset]
    var currentLocatedIDs: Set<String>
    var isComplete: Bool = false
    var authoritative: Bool = false
    var scopeRevision: Int = 0
    var requiresFullRescan: Bool = false
}

/// The one PhotoKit enumeration path used by both manual imports and background automation.
nonisolated enum PhotoLibraryAssetScanner {
    static func locatedNewAssets(skip requestedSkip: Set<String>) -> LocatedPhotoAssetSnapshot {
        guard !Task.isCancelled else {
            return LocatedPhotoAssetSnapshot(assets: [], currentLocatedIDs: [])
        }
        let scopeRevision = UserDefaults.standard.integer(forKey: PhotoLibraryScopeStore.revisionKey)
        let plan = PhotoLibraryScopeStore.scanPlan()
        let skip = plan.requiresFullRescan ? Set<String>() : requestedSkip
        let excluded = PhotoMetadataStore.excludedAssetIDs
        let cached = PhotoMetadataStore.load()
        let options = PHFetchOptions()
        // PhotoKit otherwise omits images copied to the device through Finder/iTunes.
        options.includeAssetSourceTypes = [.typeUserLibrary, .typeiTunesSynced]
        options.includeHiddenAssets = false
        var newAssets: [PHAsset] = []
        var currentLocatedIDs = Set<String>()
        var resolvedAlbumIDs = Set<String>()
        var seenAssets = Set<String>()

        func consume(_ asset: PHAsset) {
            guard !Task.isCancelled else { return }
            let id = asset.localIdentifier
            guard seenAssets.insert(id).inserted,
                  asset.location != nil,
                  !excluded.contains(id) else { return }
            currentLocatedIDs.insert(id)
            let changed = cached[id]?.modifiedAt != asset.modificationDate
            if !skip.contains(id) || changed { newAssets.append(asset) }
        }

        switch plan.configuration.mode {
        case .entireLibrary:
            let result = PHAsset.fetchAssets(with: .image, options: options)
            result.enumerateObjects { asset, _, stop in
                if Task.isCancelled { stop.pointee = true; return }
                consume(asset)
            }
        case .selectedAlbums:
            let requested = plan.configuration.albums.map(\.id)
            let collections = PHAssetCollection.fetchAssetCollections(
                withLocalIdentifiers: requested,
                options: nil
            )
            collections.enumerateObjects { collection, _, stop in
                if Task.isCancelled { stop.pointee = true; return }
                resolvedAlbumIDs.insert(collection.localIdentifier)
                let assets = PHAsset.fetchAssets(in: collection, options: options)
                assets.enumerateObjects { asset, _, assetStop in
                    if Task.isCancelled { assetStop.pointee = true; return }
                    consume(asset)
                }
            }
        }

        guard !Task.isCancelled else {
            return LocatedPhotoAssetSnapshot(assets: [], currentLocatedIDs: currentLocatedIDs,
                                             isComplete: false)
        }
        let fullAccess = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized
        let authoritative = plan.canReconcile(hasFullLibraryAccess: fullAccess,
                                              resolvedAlbumIDs: resolvedAlbumIDs)
        if plan.configuration.mode == .selectedAlbums && resolvedAlbumIDs != plan.requestedAlbumIDs {
            let missing = plan.requestedAlbumIDs.subtracting(resolvedAlbumIDs)
            Log.imports.error("Photos scope could not resolve \(missing.count, privacy: .public) selected album(s); destructive reconciliation skipped")
        }
        Log.imports.info("Photos scope scan: mode=\(plan.configuration.mode.rawValue, privacy: .public), albums=\(resolvedAlbumIDs.count, privacy: .public), located=\(currentLocatedIDs.count, privacy: .public), new=\(newAssets.count, privacy: .public), authoritative=\(authoritative, privacy: .public)")
        return LocatedPhotoAssetSnapshot(assets: newAssets,
                                         currentLocatedIDs: currentLocatedIDs,
                                         isComplete: true, authoritative: authoritative,
                                         scopeRevision: scopeRevision,
                                         requiresFullRescan: plan.requiresFullRescan)
    }

    /// Enumeration alone is not a completed import. Keep pruning and the rescan watermark
    /// behind successful metadata reading, and reject a snapshot from an obsolete album scope.
    static func complete(_ snapshot: LocatedPhotoAssetSnapshot) -> Set<String> {
        guard !Task.isCancelled, snapshot.isComplete,
              snapshot.scopeRevision == UserDefaults.standard.integer(forKey: PhotoLibraryScopeStore.revisionKey)
        else { return [] }
        let removed = PhotoIndexCoordinator.reconcilePhotos(
            currentLocatedIDs: snapshot.currentLocatedIDs,
            authoritative: snapshot.authoritative
                && PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized)
        if snapshot.requiresFullRescan { PhotoLibraryScopeStore.markFullRescanCompleted() }
        return removed
    }
}
