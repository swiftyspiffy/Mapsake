//
//  ConstellationShareView.swift
//  Mapsake
//
//  Sharing for Constellations (TravelDNAShareView pattern): a live card preview (the whole
//  sky's star chart, or one thread's match-cut pair), Story / Square formats, the standard
//  Instagram / Photos / Copy / More targets, and for the sky a rotating-constellation reel
//  video rendered through the AVAssetWriter pipeline.
//

import SwiftUI
import OSLog

enum ConstellationShareMode: Identifiable {
    case sky
    case thread(ConstellationThread)
    var id: String {
        switch self {
        case .sky: "sky"
        case .thread(let t): t.id
        }
    }
}

struct ConstellationShareView: View {
    @Environment(ConstellationModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let mode: ConstellationShareMode

    @State private var format: ConstellationShareFormat = .story
    @State private var pairImages: [String: UIImage] = [:]
    @State private var toast: String?
    @State private var reelProgress: Double?
    @State private var reelURL: URL?
    @State private var shareFile: ShareableFile?
    @State private var shareImage: UIImage?
    @State private var skySnapshot: UIImage?

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .padding(10)
                            .background(.white.opacity(0.12), in: Circle())
                    }
                    .accessibilityLabel(Text("Close"))
                    Spacer()
                    Text("Share")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Spacer()
                    Color.clear.frame(width: 40, height: 40)
                }
                card
                    .scaleEffect(0.86)
                    .frame(height: format.size.height * 0.86)
                formatPicker
                targets
                if case .sky = mode {
                    reelSection
                }
                if let toast {
                    Text(toast)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.white.opacity(0.15), in: Capsule())
                        .transition(.opacity)
                }
            }
            .padding(20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Color(red: 0.04, green: 0.05, blue: 0.10).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task { model.loadNodeImagesIfNeeded(); await loadPairImages() }
        .task(id: "\(format.rawValue)-\(model.nodeImages.count)") { await renderSnapshotIfNeeded() }
        .sheet(item: $shareFile) { file in
            ActivityView(items: ShareAttribution.activityItems(file.url, campaign: .constellation),
                         cleanupManagedURLs: false,
                         onComplete: { if $0 { ReviewPrompt.reached(.keepsakeShared) } })
        }
        .sheet(item: Binding(get: { shareImage.map { SharePayload(image: $0) } },
                             set: { if $0 == nil { shareImage = nil } })) { payload in
            ActivityView(items: ShareAttribution.activityItems(payload.image, campaign: .constellation),
                         onComplete: { if $0 { ReviewPrompt.reached(.keepsakeShared) } })
        }
        .onDisappear { TemporaryFileStore.remove(reelURL) }
    }

    private struct SharePayload: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    @ViewBuilder private var card: some View {
        switch mode {
        case .sky:
            ConstellationSkyShareCard(snapshot: skySnapshot,
                                      connectionCount: model.threads.count,
                                      placeCount: Set(model.threads.flatMap(\.placeKeys)).count,
                                      format: format)
        case .thread(let thread):
            ConstellationThreadShareCard(thread: thread, places: model.places,
                                         pairImages: pairImages, format: format)
        }
    }

    private var formatPicker: some View {
        HStack(spacing: 8) {
            ForEach(ConstellationShareFormat.allCases) { f in
                Button {
                    format = f
                } label: {
                    f.label
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(format == f ? .white.opacity(0.3) : .white.opacity(0.08), in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .mapsakeSensoryFeedback(.selection, trigger: format)
    }

    private var targets: some View {
        HStack(spacing: 12) {
            target(symbol: "camera.circle.fill", label: Text("Instagram")) {
                if !SocialShare.instagramStories(renderImage()) {
                    show(String(localized: "Instagram is not available"))
                }
            }
            target(symbol: "photo.circle.fill", label: Text("Photos")) {
                SocialShare.saveToPhotos(renderImage()) { ok in
                    show(ok ? String(localized: "Saved to Photos") : String(localized: "Could not save"))
                }
            }
            target(symbol: "doc.on.doc.fill", label: Text("Copy")) {
                UIPasteboard.general.image = renderImage()
                show(String(localized: "Copied"))
            }
            target(symbol: "square.and.arrow.up.circle.fill", label: Text("More")) {
                shareImage = renderImage()
            }
        }
    }

    private func target(symbol: String, label: Text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.title2)
                label.font(.caption2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    private var reelSection: some View {
        VStack(spacing: 10) {
            if let url = reelURL {
                HStack(spacing: 12) {
                    Button {
                        SocialShare.saveVideoToPhotos(url) { ok in
                            show(ok ? String(localized: "Saved to Photos") : String(localized: "Could not save"))
                        }
                    } label: {
                        Label("Save to Photos", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                    .primaryCTA(fill: .white)
                    Button {
                        shareFile = ShareableFile(url: url)
                    } label: {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .font(.subheadline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(.white.opacity(0.1), in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
            } else if let progress = reelProgress {
                ProgressView(value: progress)
                    .tint(.white)
                Text("Creating your video")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
            } else {
                Button {
                    createReel()
                } label: {
                    Label("Create a video", systemImage: "film")
                        .frame(maxWidth: .infinity)
                }
                .primaryCTA(fill: .white)
            }
        }
    }

    // MARK: Actions

    @MainActor private func renderImage() -> UIImage {
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        renderer.isOpaque = true
        return renderer.uiImage ?? UIImage()
    }

    private func createReel() {
        reelProgress = 0
        let threads = model.threads
        let layout = model.layout
        let title = String(localized: "My constellations")
        let subtitle = String(localized: "\(threads.count) connections across \(Set(threads.flatMap(\.placeKeys)).count) places")
        Task {
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    try await ConstellationReel.make(threads: threads, layout: layout,
                                                     title: title, subtitle: subtitle) { p in
                        Task { @MainActor in reelProgress = p }
                    }
                }.value
                reelURL = url
                reelProgress = nil
            } catch {
                Log.constellations.error("Reel failed: \(error.localizedDescription, privacy: .public)")
                reelProgress = nil
                show(String(localized: "Could not create the video"))
            }
        }
    }

    /// The card's centerpiece is the real SceneKit universe, snapshotted at export scale
    /// (same bloom / medallions / depth as the live sky; a flat chart of 150 places was mush).
    /// Debounced by task(id:) and rendered off-main.
    private func renderSnapshotIfNeeded() async {
        guard case .sky = mode else { return }
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        let inner = CGSize(width: (format.size.width - 24) * 3,
                           height: (format.size.height - 110) * 3)
        let threads = model.threads
        let layout = model.layout
        let images = model.nodeImages
        skySnapshot = await Task.detached(priority: .utility) {
            ConstellationSnapshot.render(threads: threads, layout: layout,
                                         nodeImages: images, size: inner)
        }.value
    }

    private func show(_ message: String) {
        withAnimation(.snappy) { toast = message }
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            withAnimation(.easeOut) { if toast == message { toast = nil } }
        }
    }

    private func loadPairImages() async {
        guard case .thread(let thread) = mode, let pair = thread.pairs.first else { return }
        for key in [pair.assetKeyA, pair.assetKeyB] where pairImages[key] == nil {
            if let image = await ConstellationThumbs.small(key, edge: 400) {
                pairImages[key] = image
            }
        }
    }
}
