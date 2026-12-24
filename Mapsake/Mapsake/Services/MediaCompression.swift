//
//  MediaCompression.swift
//  Mapsake
//
//  Shrinks user-picked photos/videos before they're uploaded with feedback. Raw phone
//  video is huge (a 1-minute 4K clip can be 300MB+), which blew past the feedback upload
//  cap when several were attached. We transcode video to 720p H.264 and downscale large
//  photos so a handful of clips comfortably fits.
//

import Foundation
import AVFoundation
import CoreTransferable
import UniformTypeIdentifiers
import UIKit
import OSLog

/// A picked video delivered as a file URL (so we never load the whole raw clip into memory).
struct PickedVideo: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let tmp = TemporaryFileStore.makeURL(prefix: "feedback-pick", pathExtension: "mov")
            try FileManager.default.copyItem(at: received.file, to: tmp)
            return PickedVideo(url: tmp)
        }
    }
}

enum MediaCompression {
    /// Transcode a video file to a compact 720p MP4 and return its bytes. Returns nil on failure
    /// (the caller can fall back to skipping that attachment).
    static func compressedVideoData(at input: URL) async -> Data? {
        let asset = AVURLAsset(url: input)
        let preset = AVAssetExportPreset1280x720
        guard let export = AVAssetExportSession(asset: asset, presetName: preset) else {
            Log.network.error("Video compress: no export session")
            return nil
        }
        let out = TemporaryFileStore.makeURL(prefix: "feedback-compressed", pathExtension: "mp4")
        defer { TemporaryFileStore.remove(out) }
        export.shouldOptimizeForNetworkUse = true
        do {
            try await export.export(to: out, as: .mp4)
        } catch {
            Log.network.error("Video compress failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        let data = try? Data(contentsOf: out)
        if let data { Log.network.info("Video compressed to \(data.count) bytes") }
        return data
    }

    /// Downscale a large photo to <= maxDimension on its long edge and re-encode as JPEG.
    /// Small images are returned untouched. `nonisolated` (UIImage decode/render/encode are
    /// thread-safe) so callers can run the full-resolution decode off the main actor.
    nonisolated static func downscaledJPEG(_ data: Data, maxDimension: CGFloat = 2048, quality: CGFloat = 0.72) -> Data {
        guard let img = UIImage(data: data) else { return data }
        let longEdge = max(img.size.width, img.size.height)
        let scale = min(1, maxDimension / max(longEdge, 1))
        if scale >= 1 && data.count < 1_500_000 { return data }   // already small enough
        let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
        let fmt = UIGraphicsImageRendererFormat.default()
        fmt.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            img.draw(in: CGRect(origin: .zero, size: size))
        }
        return resized.jpegData(compressionQuality: quality) ?? data
    }
}
