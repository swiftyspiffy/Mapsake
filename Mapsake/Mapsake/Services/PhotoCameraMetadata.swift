//
//  PhotoCameraMetadata.swift
//  Mapsake
//
//  Camera-model extraction plus the explicit iCloud metadata backfill. Normal imports remain
//  local-only; the backfill is the sole path that may download an optimized original.
//

import Foundation
import Photos
import ImageIO
import OSLog

nonisolated enum PhotoDeviceMetadataResolver {
    static func model(fromImageProperties properties: [CFString: Any]) -> String? {
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let exifAux = properties[kCGImagePropertyExifAuxDictionary] as? [CFString: Any]
        return normalizedModel(
            tiffModel: tiff?[kCGImagePropertyTIFFModel] as? String,
            lensModel: exifAux?[kCGImagePropertyExifAuxLensModel] as? String
        )
    }

    static func normalizedModel(tiffModel: String?, lensModel: String?) -> String? {
        if let model = cleaned(tiffModel), !model.isEmpty { return model }
        guard var lens = cleaned(lensModel), !lens.isEmpty else { return nil }

        if lens.hasPrefix("Apple ") { lens.removeFirst("Apple ".count) }
        let recognizedPrefixes = ["iPhone ", "iPad ", "Google Pixel ", "Pixel ", "Samsung SM-", "SM-"]
        guard recognizedPrefixes.contains(where: { lens.hasPrefix($0) }) else { return nil }

        for marker in [" back ", " front ", " rear ", " camera "] {
            if let range = lens.range(of: marker, options: [.caseInsensitive]) {
                lens = String(lens[..<range.lowerBound])
                break
            }
        }
        return cleaned(lens)
    }

    static func model(from data: Data) -> String? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(
                data as CFData,
                [kCGImageSourceShouldCache: false] as CFDictionary
            ), let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            else { return nil }
            return model(fromImageProperties: properties)
        }
    }

    private static func cleaned(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }
}

#if !os(tvOS)
struct PhotoCameraBackfillResult: Equatable, Sendable {
    var requested = 0
    var attempted = 0
    var resolved = 0
    var inaccessible = 0
    var unresolved = 0
    var cancelled = false
}

nonisolated enum PhotoCameraMetadataBackfill {
    static let batchSize = 50
    static let writeBatchSize = 500

    static func eligibleAssetIDs(cache: [String: PhotoMeta] = PhotoMetadataStore.load()) -> [String] {
        cache.compactMap { id, meta in
            guard meta.device == nil,
                  !PhotoMetadataStore.isImmich(id),
                  !PhotoMetadataStore.isDrive(id) else { return nil }
            return id
        }.sorted()
    }

    static func run(
        assetIDs: [String]? = nil,
        onProgress: @escaping @MainActor @Sendable (PhotoCameraBackfillResult) -> Void
    ) async -> PhotoCameraBackfillResult {
        let requestedIDs = assetIDs ?? eligibleAssetIDs()
        var result = PhotoCameraBackfillResult(requested: requestedIDs.count)
        var pendingUpdates: [String: String] = [:]
        await onProgress(result)

        for offset in stride(from: 0, to: requestedIDs.count, by: batchSize) {
            if Task.isCancelled { result.cancelled = true; break }
            let end = min(offset + batchSize, requestedIDs.count)
            let batch = Array(requestedIDs[offset..<end])
            let fetched = PHAsset.fetchAssets(withLocalIdentifiers: batch, options: nil)
            var assetsByID: [String: PHAsset] = [:]
            fetched.enumerateObjects { asset, _, stop in
                if Task.isCancelled { stop.pointee = true; return }
                assetsByID[asset.localIdentifier] = asset
            }
            result.inaccessible += batch.count - assetsByID.count

            for id in batch {
                if Task.isCancelled { result.cancelled = true; break }
                guard let asset = assetsByID[id] else { continue }
                result.attempted += 1
                if let model = await PhotoMetadataStore.deviceModel(
                    for: asset,
                    networkAccessAllowed: true
                ) {
                    pendingUpdates[id] = model
                    result.resolved += 1
                } else {
                    result.unresolved += 1
                }
                await onProgress(result)
            }
            if pendingUpdates.count >= writeBatchSize {
                PhotoMetadataStore.mergeDeviceModels(pendingUpdates)
                pendingUpdates.removeAll(keepingCapacity: true)
            }
            await onProgress(result)
            if result.cancelled { break }
        }

        if !pendingUpdates.isEmpty { PhotoMetadataStore.mergeDeviceModels(pendingUpdates) }

        Log.imports.info("Camera metadata backfill: requested=\(result.requested, privacy: .public), attempted=\(result.attempted, privacy: .public), resolved=\(result.resolved, privacy: .public), inaccessible=\(result.inaccessible, privacy: .public), unresolved=\(result.unresolved, privacy: .public), cancelled=\(result.cancelled, privacy: .public)")
        return result
    }
}

#endif
