import Photos
import UIKit
import ImageIO

nonisolated struct TVLoadedPhoto: Sendable {
    let image: CGImage
    let orientation: CGImagePropertyOrientation
    var uiOrientation: UIImage.Orientation {
        switch orientation {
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
}

/// One final PhotoKit callback, a bounded network wait, and cancellation all share one completion gate.
nonisolated final class TVPhotoRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<TVLoadedPhoto?, Never>?
    private var request: PHImageRequestID = PHInvalidImageRequestID
    private var finished = false

    static func load(_ id: String, edge: CGFloat = 512, network: Bool = true) async -> TVLoadedPhoto? {
        if id.hasPrefix("immich:") {
            guard let client = await MainActor.run(body: { ImmichConfig.client() }),
                  let bytes = await client.thumbnail(assetID: String(id.dropFirst(7)), size: edge > 600 ? "preview" : "thumbnail"),
                  !Task.isCancelled,
                  let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: edge
                  ] as CFDictionary) else { return nil }
            return TVLoadedPhoto(image: cg, orientation: .up)
        }
        let operation = TVPhotoRequest()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                operation.start(id, edge: edge, network: network, continuation: continuation)
            }
        } onCancel: { operation.complete(nil) }
    }
    private func start(_ id: String, edge: CGFloat, network: Bool,
                       continuation: CheckedContinuation<TVLoadedPhoto?, Never>) {
        lock.lock()
        if finished { lock.unlock(); continuation.resume(returning: nil); return }
        self.continuation = continuation
        lock.unlock()
        let authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard authorization == .authorized || authorization == .limited,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
        else { complete(nil); return }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.version = .current
        options.isNetworkAccessAllowed = network
        let identifier = PHImageManager.default().requestImage(for: asset,
            targetSize: CGSize(width: edge, height: edge), contentMode: .aspectFit, options: options) { [weak self] image, info in
                guard (info?[PHImageResultIsDegradedKey] as? Bool) != true else { return }
                guard let image, let cg = image.cgImage else { self?.complete(nil); return }
                self?.complete(TVLoadedPhoto(image: cg, orientation: Self.orientation(image.imageOrientation)))
            }
        lock.lock(); request = identifier; let cancel = finished; lock.unlock()
        if cancel { PHImageManager.default().cancelImageRequest(identifier) }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 30) { [weak self] in self?.complete(nil) }
    }
    private func complete(_ value: TVLoadedPhoto?) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        let callback = continuation, identifier = request
        continuation = nil
        lock.unlock()
        callback?.resume(returning: value)
        if identifier != PHInvalidImageRequestID { PHImageManager.default().cancelImageRequest(identifier) }
    }
    private static func orientation(_ value: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch value {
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
}
