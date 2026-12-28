//
//  PhotoIndexCoordinator.swift
//  Mapsake
//
//  One removal/reconciliation path for every per-photo index. A photo exempted by the user, deleted
//  from Photos, or removed from Immich must disappear from metadata, scan watermarks, constellation
//  prints, and every feature that reads those stores.
//

import Foundation
import OSLog

extension Notification.Name {
    static let photoIndexDidChange = Notification.Name("mapsake.photoIndexDidChange")
    /// Photo-derived SwiftData rows were already rebuilt and saved by a background context.
    /// RootView reloads its read model but must not run the expensive derivation a second time.
    static let photoDerivedMarksDidChange = Notification.Name("mapsake.photoDerivedMarksDidChange")
}

nonisolated enum PhotoIndexCoordinator {
    static func remove(_ ids: Set<String>, permanentlyExclude: Bool = false,
                       notify: Bool = true, reason: String) {
        guard !ids.isEmpty else { return }
        if permanentlyExclude {
            var excluded = PhotoMetadataStore.excludedAssetIDs
            excluded.formUnion(ids)
            PhotoMetadataStore.excludedAssetIDs = excluded
        }
        PhotoMetadataStore.removeMetadata(ids)
        ScannedAssetsStore.remove(ids)
        ConstellationIndex.remove(ids)
        Log.imports.info("Photo index removal: \(ids.count, privacy: .public) asset(s), reason=\(reason, privacy: .public)")
        if notify { NotificationCenter.default.post(name: .photoIndexDidChange, object: nil) }
    }

    @discardableResult
    static func reconcilePhotos(currentLocatedIDs: Set<String>, authoritative: Bool) -> Set<String> {
        guard authoritative else { return [] }
        let stale = applePhotoAssetIDs(in: PhotoMetadataStore.load().keys)
            .subtracting(currentLocatedIDs)
        remove(stale, notify: false, reason: "Photos library refresh")
        return stale
    }

    /// Local PhotoKit identifiers are bare. Namespaced media belongs to another source and must
    /// never be pruned just because an Apple Photos album scope does not contain it.
    static func applePhotoAssetIDs<S: Sequence>(in ids: S) -> Set<String> where S.Element == String {
        Set(ids.filter { !PhotoMetadataStore.isImmich($0) && !PhotoMetadataStore.isDrive($0) })
    }

    @discardableResult
    static func replaceImmich(with current: [String: PhotoMeta]) -> Set<String> {
        let cache = PhotoMetadataStore.loadCache()
        let old = cache.metas.filter { PhotoMetadataStore.isImmich($0.key) }
        let stale = Set(old.keys).subtracting(current.keys)
        let changed = Set(current.compactMap { key, value in old[key] == value ? nil : key })
        // A write advances the metadata timestamp and invalidates the geographic search index.
        if stale.isEmpty, changed.isEmpty, cache.version == PhotoMetadataStore.schemaVersion {
            return []
        }
        PhotoMetadataStore.replaceMetadata(prefix: PhotoMetadataStore.immichPrefix, with: current)
        ScannedAssetsStore.remove(stale)
        ConstellationIndex.remove(stale.union(changed))
        if !stale.isEmpty || !changed.isEmpty {
            Log.imports.info("Immich snapshot reconciled: \(stale.count, privacy: .public) removed, \(changed.count, privacy: .public) changed")
        }
        return stale.union(changed)
    }

    /// Apply every current photo filter to the already-built visual index, then ask the app shell
    /// to rebuild all photo-derived features. Metadata stays intact so reversing a filter can
    /// re-derive and re-index those photos later.
    static func filtersDidChange(reason: String) {
        let assets = ConstellationIndex.loadAssets()
        var disallowed = Set(assets.keys).subtracting(PhotoMetadataStore.sharedFilteredSpots().map(\.id))
        let blacklist = RecordSettings.blacklist
        if !blacklist.isEmpty {
            let excluded = excludedPlaceKeys(in: ConstellationIndex.loadPlaces(), by: blacklist)
            for (assetID, asset) in assets where excluded.contains(asset.placeKey) {
                disallowed.insert(assetID)
            }
        }
        ConstellationIndex.remove(disallowed)
        Log.imports.info("Photo filters changed: \(disallowed.count, privacy: .public) visual asset(s) removed, reason=\(reason, privacy: .public)")
        NotificationCenter.default.post(name: .photoIndexDidChange, object: nil)
    }

    /// Photos at the same place share all exclusion checks, including region geometry.
    static func excludedPlaceKeys(in places: [String: ConstellationPlace],
                                  by blacklist: [String: String]) -> Set<String> {
        Set(places.compactMap { key, place in
            isExcluded(place, by: blacklist) ? key : nil
        })
    }

    private static func isExcluded(_ place: ConstellationPlace, by blacklist: [String: String]) -> Bool {
        let gaz = GazetteerService.shared
        for key in blacklist.keys {
            guard let colon = key.firstIndex(of: ":"),
                  let kind = PlaceKind(rawValue: String(key[..<colon])) else { continue }
            let id = String(key[key.index(after: colon)...])
            switch kind {
            case .country:
                if place.countryISO2?.caseInsensitiveCompare(id) == .orderedSame { return true }
            case .continent:
                if let iso = place.countryISO2,
                   gaz.continentByISO2[iso]?.caseInsensitiveCompare(id) == .orderedSame { return true }
            case .city:
                if place.key == "city:\(id)" { return true }
            case .region:
                let region = CountryGeometryStore.shared.regionContaining(lat: place.lat, lon: place.lon)
                    ?? gaz.nearestCity(lat: place.lat, lon: place.lon)?.regionCode
                if region?.caseInsensitiveCompare(id) == .orderedSame { return true }
            case .airport, .custom:
                continue
            }
        }
        return false
    }
}
