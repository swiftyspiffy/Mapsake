//
//  StampImageLoader.swift
//  Mapsake
//
//  Loads a stamp's image from its source library on demand (we never store the bytes). The full
//  raw image is shown in the stamp detail; thumbnails are cache-first (StampThumbnailCache) and
//  self-populate the cache on first load so the wall + story sections stay fast and offline.
//  Photos + Immich are supported now (reusing PhotoViewer's loaders); Google Drive is reserved for
//  when its (gated) picker lands.
//

import Foundation
#if canImport(UIKit)
import UIKit
#endif
#if canImport(Photos)
import Photos
#endif

@MainActor
enum StampImageLoader {

    /// Full(ish)-resolution raw stamp image from the source. Prefers an on-device-only edit overlay (the
    /// "show edit on this device only" save option), then the source. nil when neither resolves.
    static func fullImage(for stamp: PassportStamp,
                          targetSize: CGSize = CGSize(width: 2048, height: 2048)) async -> ThumbnailImage? {
        #if !os(tvOS) && !APPCLIP && canImport(Photos)
        if stamp.source == .photos,
           !(await photosSourceIsViewable(localID: stamp.assetLocalID,
                                          cloudID: stamp.assetCloudID)) {
            return nil
        }
        #endif
        #if canImport(UIKit)
        if let local = StampEditStore.image(for: stamp.id) { return local }
        #endif
        return await fullImage(source: stamp.source, assetLocalID: stamp.assetLocalID,
                               assetCloudID: stamp.assetCloudID, targetSize: targetSize)
    }

    /// Full(ish)-resolution image for any source reference (shared by stamps + passport books).
    static func fullImage(source: StampSource, assetLocalID: String?, assetCloudID: String?,
                          targetSize: CGSize = CGSize(width: 2048, height: 2048)) async -> ThumbnailImage? {
        #if canImport(UIKit)
        switch source {
        case .photos, .immich:
            guard let key = assetLocalID else { return nil }
            if let img = await loadFull(key, targetSize: targetSize) { return img }
            // Cross-device Photos fallback: this device's local id differs, so resolve the stable cloud id.
            #if !os(tvOS) && !APPCLIP && canImport(Photos)
            if source == .photos, let resolved = await resolvedLocalID(cloud: assetCloudID) {
                return await loadFull(resolved, targetSize: targetSize)
            }
            #endif
            return nil
        case .gdrive:
            // Reserved: Google Drive source (its picker is gated, see GoogleDriveConfig).
            return nil
        }
        #else
        return nil
        #endif
    }

    #if canImport(UIKit)
    /// Load a full(ish) image for a namespaced asset key: Immich (`immich:<id>`) over the network,
    /// else a local PHAsset render sized by the presenting view, not an arbitrary device screen.
    private static func loadFull(_ assetKey: String, targetSize: CGSize) async -> UIImage? {
        #if canImport(Photos)
        if PhotoMetadataStore.isImmich(assetKey) {
            guard let client = ImmichConfig.client(),
                  let data = await client.thumbnail(assetID: PhotoMetadataStore.immichAssetID(assetKey), size: "preview")
            else { return nil }
            return UIImage(data: data)
        }
        #if !os(tvOS) && !APPCLIP
        guard PhotoAccessSnapshotStore.allows(assetKey) else { return nil }
        #endif
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetKey], options: nil).firstObject else { return nil }
        let opts = PHImageRequestOptions()
        opts.isNetworkAccessAllowed = true
        opts.deliveryMode = .highQualityFormat
        return await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
            PHImageManager.default().requestImage(for: asset, targetSize: targetSize,
                                                  contentMode: .aspectFit, options: opts) { img, _ in
                cont.resume(returning: img)
            }
        }
        #else
        return nil
        #endif
    }
    #endif

    /// A small thumbnail for the wall / story rows. Returns the cached JPEG instantly when present,
    /// else loads the full image once, caches a downscaled copy, and returns it.
    static func thumbnail(for stamp: PassportStamp) async -> ThumbnailImage? {
        await thumbnail(id: stamp.id, source: stamp.source,
                        assetLocalID: stamp.assetLocalID, assetCloudID: stamp.assetCloudID)
    }

    /// Cache-first thumbnail for any source reference, cached on disk under `id` (a stamp or book id).
    static func thumbnail(id: UUID, source: StampSource, assetLocalID: String?, assetCloudID: String?) async -> ThumbnailImage? {
        #if canImport(UIKit)
        #if !os(tvOS) && !APPCLIP && canImport(Photos)
        if source == .photos,
           !(await photosSourceIsViewable(localID: assetLocalID, cloudID: assetCloudID)) {
            return nil
        }
        #endif
        if let cached = StampThumbnailCache.image(for: id) { return cached }
        guard let full = await fullImage(source: source, assetLocalID: assetLocalID, assetCloudID: assetCloudID) else { return nil }
        StampThumbnailCache.write(full, for: id)
        return StampThumbnailCache.image(for: id) ?? full
        #else
        return nil
        #endif
    }

    #if !os(tvOS) && !APPCLIP && canImport(Photos)
    private static func photosSourceIsViewable(localID: String?, cloudID: String?) async -> Bool {
        if let localID, PhotoAccessSnapshotStore.allows(localID) { return true }
        guard let resolved = await resolvedLocalID(cloud: cloudID) else { return false }
        return PhotoAccessSnapshotStore.allows(resolved)
    }

    /// Resolve a Photos-sourced reference's stable cloud id back to a local id on this device.
    private static func resolvedLocalID(cloud: String?) async -> String? {
        guard let cloud else { return nil }
        let cid = PHCloudIdentifier(stringValue: cloud)
        let mapping = PhotoIdentifierMapping.localIdentifiers(for: [cid])
        if case .success(let local)? = mapping[cid] { return local }
        return nil
    }
    #endif
}
