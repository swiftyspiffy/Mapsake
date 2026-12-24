//
//  ThenAndNowView.swift
//  Mapsake
//
//  The "Then & Now" browser: pairs of photos taken near the same spot years apart, side by
//  side, with the years between them. Tapping opens the pair full-screen (the shared
//  PhotoViewer); each pair shares as a card through the passport share pipeline with the two
//  photos preloaded (ImageRenderer is synchronous).
//

import OSLog
import Photos
import SwiftUI

struct ThenAndNowView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var pairs: [PhotoPair] = []
    @State private var loading = true
    @State private var viewing: PhotoPair?
    @State private var sharing: PhotoPair?

    private var accent: Color { appState.accent }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 16) {
                    if loading {
                        ProgressView("Finding places you returned to")
                            .padding(.top, 120)
                    } else if pairs.isEmpty {
                        emptyState
                    } else {
                        Text("The same spot, years apart. Found in your own library, entirely on device.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(pairs) { pair in
                            pairCard(pair)
                        }
                    }
                }
                .padding()
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background)
            .navigationTitle("Then & Now")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                }
            }
            .task {
                pairs = await ThenAndNow.pairs()
                loading = false
                Log.ui.info("ThenAndNow: showing \(pairs.count) pairs")
            }
            .fullScreenCover(item: $viewing) { pair in
                PhotoViewer(assetIDs: [pair.thenID, pair.nowID], startIndex: 0,
                            metas: PhotoMetadataStore.load(), placeName: pair.placeName)
            }
            .fullScreenCover(item: $sharing) { pair in
                ThenNowShareView(pair: pair)
                    .environment(appState)
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label {
                Text("No pairs yet")
            } icon: {
                Image(systemName: "photo.on.rectangle.angled")
                    .foregroundStyle(accent)
            }
        } description: {
            Text("Once your photo library holds pictures taken in the same place at least 2 years apart, they'll show up here.")
        }
        .padding(.vertical, 80)
    }

    private func pairCard(_ pair: PhotoPair) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(pair.placeName.isEmpty ? String(localized: "Somewhere you returned to") : pair.placeName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text("\(pair.yearsApart) years apart")
                        .font(.caption)
                        .foregroundStyle(accent)
                }
                Spacer(minLength: 0)
                Button { sharing = pair } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Share")
            }
            Button { viewing = pair } label: {
                HStack(spacing: 8) {
                    pairPhoto(pair.thenID, year: pair.thenYear)
                    pairPhoto(pair.nowID, year: pair.nowYear)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func pairPhoto(_ assetID: String, year: Int) -> some View {
        VStack(spacing: 5) {
            PairThumbnail(assetID: assetID)
            Text(String(year))
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

/// A flexible square photo tile (AssetThumbnail is fixed-size; these must share the row width).
private struct PairThumbnail: View {
    let assetID: String
    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ZStack {
                        Rectangle().fill(.secondary.opacity(0.15))
                        Image(systemName: "photo").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .animation(.easeIn(duration: 0.18), value: image)
            .task {
                guard image == nil else { return }
                image = await Self.thumbnail(assetID)
                if image == nil {
                    Log.ui.debug("ThenAndNow: thumbnail load failed for a pair photo")
                }
            }
    }

    /// A tile-bounded thumbnail (not the screen-resolution decode the full-screen viewer needs):
    /// Immich's small grid render, or a 900pt PHImageManager request.
    private static func thumbnail(_ assetID: String) async -> UIImage? {
        if PhotoMetadataStore.isImmich(assetID) {
            guard let client = ImmichConfig.client(),
                  let data = await client.thumbnail(assetID: PhotoMetadataStore.immichAssetID(assetID))
            else { return nil }
            return UIImage(data: data)
        }
        guard PhotoAccessSnapshotStore.allows(assetID) else { return nil }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else { return nil }
        let opts = PHImageRequestOptions()
        opts.isNetworkAccessAllowed = true
        // .highQualityFormat fires the handler exactly once; .opportunistic would double-resume
        // the continuation.
        opts.deliveryMode = .highQualityFormat
        opts.resizeMode = .fast
        let target = CGSize(width: 900, height: 900)
        return await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
            PHImageManager.default().requestImage(for: asset, targetSize: target,
                                                  contentMode: .aspectFill, options: opts) { img, _ in
                cont.resume(returning: img)
            }
        }
    }
}

// MARK: - Share

/// Preloads the pair's two photos (ImageRenderer is synchronous), then rides the standard
/// passport share pipeline via cardOverride, like the stamp gallery share.
struct ThenNowShareView: View {
    let pair: PhotoPair
    @Environment(AppState.self) private var appState
    @State private var images: [String: UIImage] = [:]
    @State private var loading = true

    var body: some View {
        Group {
            if loading {
                ZStack {
                    Color.black.ignoresSafeArea()
                    ProgressView("Preparing your photos")
                        .tint(.white)
                        .foregroundStyle(.white)
                }
            } else {
                PassportShareView(
                    kind: .map,
                    data: .stampGallery(accent: appState.accent(for: .visited),
                                        brandColors: [appState.accent(for: .visited),
                                                      appState.accent(for: .lived),
                                                      appState.accent(for: .next)]),
                    breakdown: [],
                    cardOverride: { theme in AnyView(ThenNowShareCard(pair: pair, images: images, theme: theme)) },
                    headerTitle: String(localized: "Then & Now"))
                    .environment(appState)
            }
        }
        .task {
            var dict: [String: UIImage] = [:]
            for id in [pair.thenID, pair.nowID] {
                if let img = await PhotoImageLoader.fullImage(id) { dict[id] = img }
            }
            images = dict
            loading = false
        }
    }
}

struct ThenNowShareCard: View {
    let pair: PhotoPair
    let images: [String: UIImage]
    let theme: ShareTheme
    @Environment(AppState.self) private var appState

    private var accent: Color { appState.accent(for: .visited) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("THEN & NOW")
                .font(.system(size: 11, weight: .bold))
                .kerning(1.6)
                .foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(pair.placeName.isEmpty ? String(localized: "The same spot") : pair.placeName)
                    .font(.title3.bold())
                    .foregroundStyle(theme.text)
                    .lineLimit(2)
                Text("\(pair.yearsApart) years apart")
                    .font(.subheadline)
                    .foregroundStyle(theme.subtext)
            }
            HStack(spacing: 10) {
                sharePhoto(pair.thenID, year: pair.thenYear)
                sharePhoto(pair.nowID, year: pair.nowYear)
            }
            passportBrandFooter([appState.accent(for: .visited),
                                 appState.accent(for: .lived),
                                 appState.accent(for: .next)], theme)
        }
        .passportCard(accent, theme: theme)
    }

    private func sharePhoto(_ assetID: String, year: Int) -> some View {
        VStack(spacing: 6) {
            Group {
                if let img = images[assetID] {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                } else {
                    Rectangle().fill(theme.mapLand)
                }
            }
            .frame(width: 160, height: 200)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(String(year))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(theme.subtext)
        }
        .frame(maxWidth: .infinity)
    }
}
