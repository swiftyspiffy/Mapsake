//
//  SourcePhotoViewer.swift
//  Mapsake
//
//  A full-screen, pinch-to-zoom + pan viewer for a photo referenced in the user's library (a stamp or a
//  passport identity page). Loads the full-resolution image on demand via StampImageLoader, falling back
//  to the cached thumbnail when the source isn't reachable. iOS / iPad / Mac only.
//

#if !os(tvOS) && !APPCLIP
import SwiftUI
import UIKit
import OSLog

struct SourcePhotoViewer: View {
    let source: StampSource
    let assetLocalID: String?
    let assetCloudID: String?
    /// Cached-thumbnail id to fall back on if the full image can't be loaded (stamp or book id).
    var cacheID: UUID?
    /// When set, an Edit button appears that hands back the loaded image for cropping/rotating.
    var onEdit: ((UIImage) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?
    @State private var loading = true
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var containerSize: CGSize = .zero
    @State private var loadedTarget: PhotoViewportTarget?

    private var target: PhotoViewportTarget {
        PhotoViewportTarget(size: containerSize, scale: displayScale)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
                .onGeometryChange(for: CGSize.self) { $0.size } action: {
                    containerSize = $0
                    offset = clampedOffset(offset)
                    lastOffset = offset
                }
            if let image {
                Image(uiImage: image)
                    .resizable().scaledToFit()
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(magnify.simultaneously(with: drag))
                    .onTapGesture(count: 2) { withAnimation(.snappy) { resetZoom() } }
                    .ignoresSafeArea()
            } else if loading {
                ProgressView().controlSize(.large).tint(.white)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "photo.badge.exclamationmark").font(.largeTitle).foregroundStyle(.secondary)
                    Text("Photo not available on this device.").font(.caption).foregroundStyle(.secondary)
                }
            }
            VStack {
                HStack {
                    if let onEdit, let image {
                        Button { onEdit(image) } label: { Label("Edit", systemImage: "crop.rotate") }
                            .tint(.white).padding()
                    }
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title) }
                        .tint(.white).padding()
                }
                Spacer()
            }
        }
        .environment(\.colorScheme, .dark)
        .task(id: target) {
            let requestTarget = target
            guard !requestTarget.isEmpty else { return }
            guard image == nil || loadedTarget?.contains(requestTarget) != true else { return }
            let replacement: UIImage?
            if let cacheID, let local = StampEditStore.image(for: cacheID) {
                replacement = local   // on-device-only edit overlay
            } else if let full = await StampImageLoader.fullImage(
                source: source, assetLocalID: assetLocalID, assetCloudID: assetCloudID,
                targetSize: requestTarget.size) {
                replacement = full
            } else if let cacheID {
                replacement = StampThumbnailCache.image(for: cacheID)
            } else {
                replacement = nil
            }
            guard !Task.isCancelled else { return }
            if let replacement { image = replacement; loadedTarget = requestTarget }
            Log.stamps.debug("Source photo preview updated for \(requestTarget.width)x\(requestTarget.height) viewport, available: \(replacement != nil)")
            loading = false
        }
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { scale = min(max(lastScale * $0.magnification, 1), 8) }
            .onEnded { _ in
                lastScale = scale
                withAnimation(.snappy) {
                    if scale <= 1 { resetZoom() } else { offset = clampedOffset(offset); lastOffset = offset }
                }
            }
    }

    private var drag: some Gesture {
        DragGesture()
            .onChanged { offset = CGSize(width: lastOffset.width + $0.translation.width,
                                         height: lastOffset.height + $0.translation.height) }
            .onEnded { _ in withAnimation(.snappy) { offset = clampedOffset(offset); lastOffset = offset } }
    }

    /// The on-screen size of the scaledToFit image at scale 1, from the image's aspect ratio vs the container.
    private func fittedSize(of image: UIImage) -> CGSize {
        guard containerSize.width > 0, containerSize.height > 0 else { return .zero }
        let a = image.size.width / max(image.size.height, 1)
        let containerA = containerSize.width / max(containerSize.height, 1)
        if a > containerA { return CGSize(width: containerSize.width, height: containerSize.width / a) }
        return CGSize(width: containerSize.height * a, height: containerSize.height)
    }

    /// Clamp the pan so the image can only move on an axis while it actually overflows that axis
    /// (at scale 1 the max pan is zero), the way Photos behaves.
    private func clampedOffset(_ o: CGSize) -> CGSize {
        guard let image else { return .zero }
        let fitted = fittedSize(of: image)
        let maxX = max(0, (fitted.width * scale - containerSize.width) / 2)
        let maxY = max(0, (fitted.height * scale - containerSize.height) / 2)
        return CGSize(width: min(max(o.width, -maxX), maxX),
                      height: min(max(o.height, -maxY), maxY))
    }

    private func resetZoom() {
        scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero
    }
}
#endif
