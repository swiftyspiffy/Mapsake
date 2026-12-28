//
//  ConstellationExtractor.swift
//  Mapsake
//
//  The visual-feature pipeline: for each planned representative photo, load ONE ~512px
//  thumbnail and extract everything from that single decode: a Vision feature print (the
//  visual-similarity embedding), the top scene-classification labels (raw ids), and a
//  3-color dominant palette. Light class costs no image work (GPS + timestamp math).
//  Local-thumbnail-first: pass 1 never touches the network; iCloud-optimized misses queue
//  for a network retry. Serial batches of 24, committed batch-by-batch so an expiring
//  background task loses at most one batch. All heavy work is explicitly `nonisolated`
//  (the project defaults declarations to the main actor).
//

import Foundation
import CoreGraphics
import ImageIO
import OSLog
#if canImport(Vision)
import Vision
import CoreML
#endif
#if canImport(UIKit)
import UIKit
#endif
#if canImport(Photos)
import Photos
#endif

nonisolated enum ConstellationExtractor {
    /// Thumbnail edge for feature extraction: Vision's models ingest small inputs, so 512px
    /// keeps decode + memory cheap without costing accuracy.
    static let thumbnailEdge: CGFloat = 512
    /// Batch size between index commits (also the progress granularity).
    static let batchSize = 24

    /// The feature-print revision this build extracts with. Prints from different revisions
    /// are not comparable, so the index records it and re-extracts on mismatch. Prefer
    /// revision 2 when the OS supports it.
    static var printRevision: Int {
        #if canImport(Vision)
        return VNGenerateImageFeaturePrintRequest.supportedRevisions.contains(2) ? 2 : 1
        #else
        return 1
        #endif
    }

    #if !os(tvOS)
    struct BatchResult: Sendable {
        var indexed = 0
        var failed = 0
        /// Assets whose thumbnail was not local (iCloud-optimized): retry with network allowed.
        var cloudMisses: [ConstellationPlanner.PlannedAsset] = []
    }

    /// Extract + index a run of planned assets. Commits every `batchSize`; checks cancellation
    /// between assets and thermal pressure between batches. `onProgress(done, total)` fires per
    /// asset on the caller's executor.
    static func indexAssets(_ planned: [ConstellationPlanner.PlannedAsset],
                            places: [String: ConstellationPlace],
                            allowNetwork: Bool,
                            onProgress: (@Sendable (Int, Int) -> Void)? = nil,
                            onAsset: (@Sendable (String, ConstellationIndex.IndexedAsset) -> Void)? = nil) async -> BatchResult {
        var result = BatchResult()
        guard !planned.isEmpty else { return result }
        return await Log.measure("constellation.extract") {
            await extractImpl(planned, places: places, allowNetwork: allowNetwork,
                              onProgress: onProgress, onAsset: onAsset)
        }
    }

    private static func extractImpl(_ planned: [ConstellationPlanner.PlannedAsset],
                                    places: [String: ConstellationPlace],
                                    allowNetwork: Bool,
                                    onProgress: (@Sendable (Int, Int) -> Void)? = nil,
                                    onAsset: (@Sendable (String, ConstellationIndex.IndexedAsset) -> Void)? = nil) async -> BatchResult {
        var result = BatchResult()
        let revision = printRevision
        ConstellationIndex.prepareForExtraction(printRevision: revision)
        let unknown = ConstellationMotif.unknownLabelIDs()
        if !unknown.isEmpty {
            Log.constellations.error("Motif labels missing from this OS taxonomy: \(unknown.joined(separator: ", "), privacy: .public)")
        }
        Log.constellations.info("Extractor starting: \(planned.count) assets (network \(allowNetwork ? "on" : "off"), print rev \(revision))")

        var pendingAssets: [String: ConstellationIndex.IndexedAsset] = [:]
        var pendingPlaces: [String: ConstellationPlace] = [:]
        func commit() {
            guard !pendingAssets.isEmpty else { return }
            ConstellationIndex.merge(assets: pendingAssets, places: pendingPlaces,
                                     printRevision: revision, asCheckpoint: true)
            pendingAssets = [:]; pendingPlaces = [:]
        }

        for (i, asset) in planned.enumerated() {
            if Task.isCancelled {
                Log.constellations.info("Extractor cancelled at \(i)/\(planned.count); committing partial batch")
                break
            }
            // Between batches: commit, breathe under thermal pressure.
            if i > 0, i % batchSize == 0 {
                commit()
                if ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical {
                    Log.constellations.info("Thermal pressure: extractor pausing 10s")
                    try? await Task.sleep(for: .seconds(10))
                }
            }
            let loaded = await thumbnail(for: asset.key, allowNetwork: allowNetwork)
            switch loaded {
            case .cloudMiss:
                result.cloudMisses.append(asset)
            case .failed:
                result.failed += 1
            case .image(let cg, let orientation):
                let extracted = await features(from: cg, orientation: orientation, revision: revision)
                var indexed = extracted.asset
                indexed.placeKey = asset.placeKey
                indexed.date = asset.meta.date
                indexed.light = LightClass.classify(lat: asset.meta.lat, lon: asset.meta.lon, date: asset.meta.date)
                // Print file first, attributes second: the attribute merge is the commit point.
                if let print = extracted.print {
                    ConstellationIndex.writePrint(print, for: asset.key, revision: revision)
                }
                pendingAssets[asset.key] = indexed
                if let place = places[asset.placeKey] { pendingPlaces[asset.placeKey] = place }
                result.indexed += 1
                onAsset?(asset.key, indexed)
            }
            onProgress?(i + 1, planned.count)
        }
        commit()
        ConstellationIndex.compact()
        Log.constellations.info("Extractor done: \(result.indexed) indexed, \(result.cloudMisses.count) cloud misses, \(result.failed) failed")
        return result
    }

    #endif

    // MARK: Feature extraction (one decode feeds everything)

    struct Extracted: Sendable {
        var asset: ConstellationIndex.IndexedAsset
        var print: [Float]?    // L2-normalized; nil when Vision produced none
    }

    /// Run Vision (feature print + classification) and the palette pass on one thumbnail.
    /// Never throws: a Vision failure yields an asset with empty labels / no print, which the
    /// engine simply can't thread (better than losing the whole batch).
    static func features(from cg: CGImage, orientation: CGImagePropertyOrientation,
                         revision: Int) async -> Extracted {
        var out = ConstellationIndex.IndexedAsset(placeKey: "", date: nil, labels: [], palette: [],
                                                  light: .unknown, hasPrint: false)
        out.palette = dominantColors(cg)
        #if canImport(Vision)
        let visionResult: (labels: [ConstellationIndex.LabelHit], print: [Float]?) =
            await withCheckedContinuation { cont in
                DispatchQueue.global(qos: .utility).async {
                    autoreleasepool {
                        let fpReq = VNGenerateImageFeaturePrintRequest()
                        if VNGenerateImageFeaturePrintRequest.supportedRevisions.contains(revision) {
                            fpReq.revision = revision
                        }
                        let clReq = VNClassifyImageRequest()
                        #if targetEnvironment(simulator)
                        // The Simulator often can't create Vision's ANE/GPU ("espresso") context;
                        // pin both requests to the CPU there. Device builds keep the default.
                        if let cpu = MLComputeDevice.allComputeDevices.first(where: {
                            if case .cpu = $0 { return true } else { return false }
                        }) {
                            fpReq.setComputeDevice(cpu, for: .main)
                            clReq.setComputeDevice(cpu, for: .main)
                        }
                        #endif
                        let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:])
                        do {
                            try handler.perform([fpReq, clReq])
                        } catch {
                            Log.constellations.error("Vision perform failed: \(error.localizedDescription, privacy: .public)")
                            cont.resume(returning: ([], nil)); return
                        }
                        let labels: [ConstellationIndex.LabelHit] = (clReq.results ?? [])
                            .filter { $0.confidence >= 0.1 }
                            .sorted { $0.confidence > $1.confidence }
                            .prefix(12)
                            .map { .init(id: $0.identifier.lowercased(), c: $0.confidence) }
                        var floats: [Float]?
                        if let obs = fpReq.results?.first as? VNFeaturePrintObservation,
                           obs.elementType == .float, obs.elementCount > 0 {
                            var v = [Float](repeating: 0, count: obs.elementCount)
                            v.withUnsafeMutableBytes { obs.data.copyBytes(to: $0) }
                            floats = v
                        }
                        cont.resume(returning: (labels, floats))
                    }
                }
            }
        out.labels = visionResult.labels
        var normalizedPrint: [Float]?
        if let floats = visionResult.print {
            // Prints are stored L2-normalized so the engine's similarity is a plain dot product.
            var norm: Float = 0
            for f in floats { norm += f * f }
            norm = norm.squareRoot()
            normalizedPrint = norm > 0 ? floats.map { $0 / norm } : floats
            out.hasPrint = true
        }
        return Extracted(asset: out, print: normalizedPrint)
        #else
        return Extracted(asset: out, print: nil)
        #endif
    }

    #if !os(tvOS)
    // MARK: Thumbnail loading

    enum LoadedThumbnail: Sendable {
        case image(CGImage, CGImagePropertyOrientation)
        case cloudMiss   // exists but not local and network was off
        case failed
    }

    /// Load one asset's ~512px thumbnail from Photos or Immich.
    static func thumbnail(for key: String, allowNetwork: Bool) async -> LoadedThumbnail {
        if PhotoMetadataStore.isImmich(key) {
            guard allowNetwork else { return .cloudMiss }
            guard let client = ImmichConfig.client(),
                  let data = await client.thumbnail(assetID: PhotoMetadataStore.immichAssetID(key), size: "preview"),
                  let cg = cgImage(from: data) else { return .failed }
            return .image(cg, .up)
        }
        #if canImport(Photos) && canImport(UIKit)
        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: [key], options: nil)
        guard let asset = fetch.firstObject else { return .failed }
        return await withCheckedContinuation { cont in
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .highQualityFormat   // exactly one callback (single-fire continuation)
            opts.resizeMode = .fast
            opts.isNetworkAccessAllowed = allowNetwork
            opts.isSynchronous = false
            let target = CGSize(width: thumbnailEdge, height: thumbnailEdge)
            PHImageManager.default().requestImage(for: asset, targetSize: target,
                                                  contentMode: .aspectFit, options: opts) { image, info in
                if let cg = image?.cgImage {
                    let orientation = cgOrientation(image?.imageOrientation ?? .up)
                    cont.resume(returning: .image(cg, orientation))
                } else if (info?[PHImageResultIsInCloudKey] as? Bool) == true {
                    cont.resume(returning: .cloudMiss)
                } else {
                    cont.resume(returning: .failed)
                }
            }
        }
        #else
        return .failed
        #endif
    }

    #if canImport(UIKit)
    nonisolated private static func cgImage(from data: Data) -> CGImage? {
        UIImage(data: data)?.cgImage
    }

    nonisolated private static func cgOrientation(_ o: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch o {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .upMirrored: .upMirrored
        case .downMirrored: .downMirrored
        case .leftMirrored: .leftMirrored
        case .rightMirrored: .rightMirrored
        @unknown default: .up
        }
    }
    #endif

    #endif

    // MARK: Dominant palette (tiny deterministic k-means on a 32x32 downsample)

    /// Up to 3 dominant colors (0xRRGGBB), biggest cluster first. Deterministic: fixed initial
    /// centroids (dark / mid / bright picks from the sorted samples), fixed 8 iterations.
    static func dominantColors(_ cg: CGImage) -> [UInt32] {
        let side = 32
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                  bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let buf = ctx.data else { return [] }
        let px = buf.bindMemory(to: UInt8.self, capacity: side * side * 4)
        var samples: [(r: Float, g: Float, b: Float)] = []
        samples.reserveCapacity(side * side)
        for i in 0..<(side * side) {
            samples.append((Float(px[i * 4]), Float(px[i * 4 + 1]), Float(px[i * 4 + 2])))
        }
        guard !samples.isEmpty else { return [] }
        // Fixed seeding: sort by luma, take the 10th / 50th / 90th percentile samples.
        let byLuma = samples.sorted { (0.299 * $0.r + 0.587 * $0.g + 0.114 * $0.b) < (0.299 * $1.r + 0.587 * $1.g + 0.114 * $1.b) }
        var centroids = [byLuma[byLuma.count / 10], byLuma[byLuma.count / 2], byLuma[byLuma.count * 9 / 10]]
        var assignment = [Int](repeating: 0, count: samples.count)
        for _ in 0..<8 {
            for (i, s) in samples.enumerated() {
                var best = 0; var bestD = Float.greatestFiniteMagnitude
                for (c, cen) in centroids.enumerated() {
                    let d = (s.r - cen.r) * (s.r - cen.r) + (s.g - cen.g) * (s.g - cen.g) + (s.b - cen.b) * (s.b - cen.b)
                    if d < bestD { bestD = d; best = c }
                }
                assignment[i] = best
            }
            var sums = [(r: Float, g: Float, b: Float, n: Float)](repeating: (0, 0, 0, 0), count: centroids.count)
            for (i, s) in samples.enumerated() {
                let a = assignment[i]
                sums[a].r += s.r; sums[a].g += s.g; sums[a].b += s.b; sums[a].n += 1
            }
            for c in 0..<centroids.count where sums[c].n > 0 {
                centroids[c] = (sums[c].r / sums[c].n, sums[c].g / sums[c].n, sums[c].b / sums[c].n)
            }
        }
        var counts = [Int](repeating: 0, count: centroids.count)
        for a in assignment { counts[a] += 1 }
        return centroids.enumerated()
            .sorted { counts[$0.offset] > counts[$1.offset] }
            .filter { counts[$0.offset] > 0 }
            .map { (_, c) in
                (UInt32(max(0, min(255, c.r))) << 16) | (UInt32(max(0, min(255, c.g))) << 8) | UInt32(max(0, min(255, c.b)))
            }
    }
}
