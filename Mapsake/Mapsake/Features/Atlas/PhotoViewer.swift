//
//  PhotoViewer.swift
//  Mapsake
//
//  Tapping a photo pin on the Atlas opens `PhotoSpotSheet`: a grid of the photos taken at that spot,
//  titled with the place ("Kyiv, Ukraine: 163 photos"). Tapping a photo opens `PhotoViewer`, a
//  full-screen, swipeable image viewer with the photo's EXIF below it (date, device, coordinates,
//  altitude/speed when present — Photos records those, Immich does not) and Share / Copy actions.
//

import SwiftUI
import Photos
import CoreLocation
import OSLog

// MARK: - Reusable photo grid (opens the viewer)

/// A grid of photo thumbnails that opens the full-screen, swipeable `PhotoViewer` on tap. Reused
/// everywhere photo thumbnails appear (the pin popup, a place's photos, the image inspector). `metas`
/// is optional: if empty the viewer reads the metadata cache for each photo's EXIF.
struct PhotoGrid: View {
    let assetIDs: [String]
    var metas: [String: PhotoMeta] = [:]
    var placeName: String = ""
    var locationContext: PhotoLocationContext? = nil
    var thumbSize: CGFloat = 110
    var spacing: CGFloat = 6
    @State private var viewer: ViewerStart?
    @State private var userData = PhotoLibraryUserStore.shared
    @AppStorage(PhotoAccessSnapshotStore.revisionKey) private var photoAccessRevision = 0

    private var columns: [GridItem] { [GridItem(.adaptive(minimum: thumbSize, maximum: thumbSize * 1.4), spacing: spacing)] }

    var body: some View {
        LazyVGrid(columns: columns, spacing: spacing) {
            ForEach(Array(orderedAssetIDs.enumerated()), id: \.offset) { i, id in
                Button { viewer = ViewerStart(index: i) } label: {
                    AssetThumbnail(assetID: id, size: thumbSize)
                        .overlay(alignment: .topTrailing) {
                            HStack(spacing: 4) {
                                if let label = userData.annotation(for: id)?.colorLabel {
                                    Circle().fill(label.color).frame(width: 13, height: 13)
                                        .overlay(Circle().stroke(.white, lineWidth: 1))
                                }
                                if userData.note(for: id) != nil { photoBadge("note.text", color: .blue) }
                                if userData.isFavorite(id, at: locationContext) { photoBadge("star.fill", color: .yellow) }
                            }
                            .padding(6)
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .fullScreenCover(item: $viewer) { start in
            PhotoViewer(assetIDs: orderedAssetIDs, startIndex: start.index, metas: resolvedMetas,
                        placeName: placeName, favoriteContext: locationContext)
        }
    }

    /// Feature only the photos favorited for THIS location. The remaining photos retain their
    /// existing order (normally newest first), so changing a star never scrambles the gallery.
    private var orderedAssetIDs: [String] {
        _ = photoAccessRevision
        let viewable = PhotoAccessSnapshotStore.viewableAssetIDs(assetIDs)
        guard let locationContext else { return viewable }
        let favorites = viewable.filter { userData.isFavorite($0, at: locationContext) }
        guard !favorites.isEmpty else { return viewable }
        let favoriteSet = Set(favorites)
        return favorites + viewable.filter { !favoriteSet.contains($0) }
    }

    private var resolvedMetas: [String: PhotoMeta] {
        if !metas.isEmpty { return metas }
        let all = PhotoMetadataStore.load()
        return Dictionary(uniqueKeysWithValues: orderedAssetIDs.compactMap { id in all[id].map { (id, $0) } })
    }

    private func photoBadge(_ icon: String, color: Color) -> some View {
        Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(color)
            .frame(width: 24, height: 24).background(.black.opacity(0.7), in: Circle())
    }

    struct ViewerStart: Identifiable { let id = UUID(); let index: Int }
}

// MARK: - Grid of the photos at a pin

struct PhotoSpotSheet: View {
    let assetIDs: [String]
    var placeName: String = ""
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PhotoAccessSnapshotStore.revisionKey) private var photoAccessRevision = 0

    private var title: String {
        _ = photoAccessRevision
        let n = PhotoAccessSnapshotStore.viewableAssetIDs(assetIDs).count
        let count = n == 1 ? String(localized: "1 photo") : String(localized: "\(n) photos")
        return placeName.isEmpty ? count : "\(placeName): \(count)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                PhotoGrid(assetIDs: assetIDs, placeName: placeName, thumbSize: 112).padding()
            }
            .background(Theme.background)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("photoSpot.sheet")
    }
}

// MARK: - Full-screen swipeable viewer

struct PhotoViewer: View {
    /// Mutable so exempting a photo can drop it from the viewer in place (and dismiss when none remain).
    @State private var ids: [String]
    @State var index: Int
    let metas: [String: PhotoMeta]
    var placeName: String = ""
    var favoriteContext: PhotoLocationContext? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var userData = PhotoLibraryUserStore.shared
    private struct Preview {
        let image: UIImage
        let target: PhotoViewportTarget
    }
    private struct Request: Equatable {
        let target: PhotoViewportTarget
        let localOnly: Bool
    }
    @State private var loaded: [String: Preview] = [:]
    @State private var target = PhotoViewportTarget(size: .zero, scale: 1)
    @Environment(\.displayScale) private var displayScale
    @State private var shareItem: ShareItem?
    @Environment(\.layoutDirection) private var layoutDirection
    @GestureState(resetTransaction: Transaction(animation: .snappy(duration: 0.25)))
    private var drag: CGSize = .zero
    private var dragDown: CGFloat { drag.height }
    private var direction: CGFloat { layoutDirection == .rightToLeft ? -1 : 1 }
    @State private var showExcludeConfirm = false
    @State private var showNoteEditor = false
    @State private var showOrganizationEditor = false
    @State private var zoomedPageID: String?

    init(assetIDs: [String], startIndex: Int, metas: [String: PhotoMeta], placeName: String,
         favoriteContext: PhotoLocationContext? = nil) {
        let selectedID = assetIDs.indices.contains(startIndex) ? assetIDs[startIndex] : nil
        let viewable = PhotoAccessSnapshotStore.viewableAssetIDs(assetIDs)
        self._ids = State(initialValue: viewable)
        self._index = State(initialValue: selectedID.flatMap { viewable.firstIndex(of: $0) } ?? 0)
        self.metas = metas
        self.placeName = placeName
        self.favoriteContext = favoriteContext
    }

    private var currentID: String { ids.indices.contains(index) ? ids[index] : (ids.first ?? "") }
    /// The background dims toward transparent as you pull the photo down to dismiss.
    private var backdropOpacity: Double { 1 - min(Double(max(0, dragDown)) / 500, 0.75) }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.opacity(backdropOpacity).ignoresSafeArea()
                GeometryReader { proxy in
                    let width = proxy.size.width
                    ZStack {
                        ForEach(previewIndices, id: \.self) { i in
                            let id = ids[i]
                            let request = Request(target: target, localOnly: i != index)
                            PhotoPage(assetID: id, meta: metas[id], image: loaded[id]?.image) { zoomed in
                                if zoomed { zoomedPageID = id }
                                else if zoomedPageID == id { zoomedPageID = nil }
                            }
                            .id(id)
                            .frame(width: width, height: proxy.size.height)
                            .clipped()
                            .offset(x: CGFloat(i - index) * width * direction + drag.width)
                            .accessibilityHidden(i != index)
                            .transition(.identity)
                            .task(id: request) { await loadPreview(id, request) }
                        }
                    }
                    .contentShape(Rectangle())
                    .simultaneousGesture(pageDrag(width: width))
                }
                .clipped()
                .onGeometryChange(for: PhotoViewportTarget.self) {
                    PhotoViewportTarget(size: CGSize(width: $0.size.width,
                        height: max(0, $0.size.height - ExifPanel.minimumHeight)), scale: displayScale)
                } action: { next in
                    if !next.isEmpty { target = next }
                }
                .onChange(of: previewIDs) { _, keep in
                    loaded = loaded.filter { keep.contains($0.key) }
                }
                .onChange(of: currentID) { zoomedPageID = nil }
                .offset(y: dragDown)
                .scaleEffect(max(0.85, 1 - dragDown / 2000), anchor: .center)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                }
                ToolbarItem(placement: .principal) {
                    if ids.count > 1 {
                        Text("\(index + 1) of \(ids.count)").font(.subheadline).foregroundStyle(.white)
                            .accessibilityIdentifier("photoViewer.position")
                            .accessibilityAdjustableAction { adjustment in
                                switch adjustment {
                                case .increment: move(by: 1)
                                case .decrement: move(by: -1)
                                @unknown default: break
                                }
                            }
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { userData.toggleFavorite(currentID, at: favoriteContext) } label: {
                        Image(systemName: userData.isFavorite(currentID, at: favoriteContext) ? "star.fill" : "star")
                            .foregroundStyle(userData.isFavorite(currentID, at: favoriteContext) ? .yellow : .white)
                    }
                    .accessibilityLabel(favoriteContext == nil ? "Favorite photo" : "Feature for this location")
                    Button { showNoteEditor = true } label: {
                        Image(systemName: "note.text")
                            .foregroundStyle(userData.note(for: currentID) == nil ? .white : .yellow)
                    }
                    .accessibilityLabel("Photo note")
                    Menu {
                        Button { showOrganizationEditor = true } label: {
                            Label("Tags, Rating, and Label", systemImage: "tag.fill")
                        }
                        Divider()
                        Button {
                            if let img = loaded[currentID]?.image { UIPasteboard.general.image = img }
                        } label: { Label("Copy photo", systemImage: "doc.on.doc") }
                            .disabled(loaded[currentID] == nil)
                        Button {
                            if let img = loaded[currentID]?.image { shareItem = ShareItem(image: img) }
                        } label: { Label("Share photo", systemImage: "square.and.arrow.up") }
                            .disabled(loaded[currentID] == nil)
                        Divider()
                        Button(role: .destructive) { showExcludeConfirm = true } label: {
                            Label("Exempt from my maps", systemImage: "mappin.slash")
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityIdentifier("photoViewer.actions")
                }
            }
            .toolbarBackground(.black, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $shareItem) { item in
                ActivityView(items: [item.image])
            }
            .sheet(isPresented: $showNoteEditor) {
                PhotoNoteEditor(assetID: currentID).environment(userData)
            }
            .sheet(isPresented: $showOrganizationEditor) {
                PhotoOrganizationEditor(assetID: currentID)
            }
            .confirmationDialog("Exempt this photo from your maps?", isPresented: $showExcludeConfirm, titleVisibility: .visible) {
                Button("Exempt photo", role: .destructive) { exemptCurrent() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This photo will no longer count toward the places on your map. It stays in your photo library, and any place kept on the map only by this photo is removed.")
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { if ids.isEmpty { dismiss() } }
        .onReceive(NotificationCenter.default.publisher(for: .photoVisibilityDidChange)) { _ in
            let current = currentID
            ids = PhotoAccessSnapshotStore.viewableAssetIDs(ids)
            loaded = loaded.filter { ids.contains($0.key) }
            if ids.isEmpty {
                dismiss()
            } else {
                index = ids.firstIndex(of: current) ?? min(index, ids.count - 1)
            }
        }
    }

    // Keep page identity across swipes without constructing a view for every search result.
    private var previewIndices: [Int] {
        [index, index - 1, index + 1].filter { ids.indices.contains($0) }
    }

    private var previewIDs: [String] { previewIndices.map { ids[$0] } }

    private func move(by delta: Int) {
        guard zoomedPageID == nil, ids.indices.contains(index + delta) else { return }
        withAnimation(.snappy(duration: 0.25)) { index += delta }
    }

    private func pageDrag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($drag) { value, state, _ in
                guard zoomedPageID == nil else { return }
                let delta = value.translation
                if abs(delta.width) > abs(delta.height) {
                    let next = index + (delta.width * direction < 0 ? 1 : -1)
                    state = CGSize(width: ids.indices.contains(next) ? delta.width : delta.width * 0.15,
                                   height: 0)
                } else {
                    state = CGSize(width: 0, height: max(0, delta.height))
                }
            }
            .onEnded { value in
                guard zoomedPageID == nil else { return }
                let delta = value.translation
                if abs(delta.width) > abs(delta.height) {
                    let projected = value.predictedEndTranslation.width
                    guard abs(delta.width) > width * 0.3 || abs(projected) > width * 0.5 else { return }
                    move(by: delta.width * direction < 0 ? 1 : -1)
                } else if delta.height > 150 { dismiss() }
            }
    }

    // Only the selected page may trigger an iCloud or Immich download.
    private func loadPreview(_ id: String, _ request: Request) async {
        guard !request.target.isEmpty, loaded[id]?.target.contains(request.target) != true else { return }
        // Keep the existing preview while the window settles during resize.
        if loaded[id] != nil {
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
        }
        guard let image = await PhotoPage.fullImage(id, targetSize: request.target.size,
                                                   localOnly: request.localOnly),
              !Task.isCancelled, previewIDs.contains(id) else { return }
        loaded[id] = Preview(image: image, target: request.target)
    }

    /// Permanently exempt the current photo from the map: drop it from the index + future scans, tell
    /// RootView to recompute the photo-sourced marks, and remove it from the viewer (dismissing when it
    /// was the last one).
    private func exemptCurrent() {
        let id = currentID
        guard !id.isEmpty else { return }
        PhotoIndexCoordinator.remove([id], permanentlyExclude: true, reason: "user exempted photo")
        Log.atlas.info("Exempted a photo from the map via the viewer")
        loaded[id] = nil
        if let pos = ids.firstIndex(of: id) { ids.remove(at: pos) }
        if ids.isEmpty { dismiss() } else { index = min(index, ids.count - 1) }
    }

    private struct ShareItem: Identifiable { let id = UUID(); let image: UIImage }
}

// MARK: - One page: the image + its EXIF

/// Size Photos requests from the actual presentation, which can move between displays or resize.
/// Quantization avoids repeated downloads for single-point layout changes; the cap bounds decoded
/// memory on large windows without requesting the full camera original.
nonisolated struct PhotoViewportTarget: Hashable {
    let width: Int
    let height: Int

    init(size: CGSize, scale: CGFloat) {
        guard size.width.isFinite, size.height.isFinite, scale.isFinite,
              size.width > 0, size.height > 0, scale > 0 else {
            width = 0; height = 0
            return
        }
        let boundedScale = min(scale, 4)
        let w = min(size.width, 16_384) * boundedScale
        let h = min(size.height, 16_384) * boundedScale
        let reduction = min(1, 3072 / max(w, h), sqrt(6_000_000 / (w * h)))
        width = max(1, Int((w * reduction / 64).rounded(.up)) * 64)
        height = max(1, Int((h * reduction / 64).rounded(.up)) * 64)
    }

    var size: CGSize { CGSize(width: width, height: height) }
    var isEmpty: Bool { width == 0 || height == 0 }

    func contains(_ other: Self) -> Bool {
        width >= other.width && height >= other.height
    }
}

private struct PhotoPage: View {
    let assetID: String
    let meta: PhotoMeta?
    let image: UIImage?
    let onZoomChanged: (Bool) -> Void
    @State private var userData = PhotoLibraryUserStore.shared

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if let image {
                    ZoomablePhotoSurface(image: image, onZoomChanged: onZoomChanged)
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            ExifPanel(meta: meta, isImmich: PhotoMetadataStore.isImmich(assetID),
                      note: userData.note(for: assetID),
                      favoriteLocations: userData.favoriteLocationNames(for: assetID),
                      tags: userData.annotation(for: assetID)?.tags ?? [],
                      rating: userData.annotation(for: assetID)?.rating ?? 0,
                      colorLabel: userData.annotation(for: assetID)?.colorLabel)
        }
    }

    /// Full(ish)-resolution image: a local PHAsset's image data, or Immich's larger "preview" render.
    static func fullImage(_ assetID: String,
                          targetSize: CGSize = CGSize(width: 2048, height: 2048),
                          localOnly: Bool = false) async -> UIImage? {
        #if BENCH
        if BenchMode.isUIBench, assetID.hasPrefix("bench-") {
            return UIGraphicsImageRenderer(size: CGSize(width: 320, height: 420)).image { context in
                UIColor.systemIndigo.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 320, height: 420))
                NSString(string: assetID).draw(at: CGPoint(x: 60, y: 190),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 24), .foregroundColor: UIColor.white])
            }
        }
        #endif
        if PhotoMetadataStore.isImmich(assetID) {
            guard !localOnly, let client = ImmichConfig.client(),
                  let data = await client.thumbnail(assetID: PhotoMetadataStore.immichAssetID(assetID), size: "preview")
            else { return nil }
            return UIImage(data: data)
        }
        guard PhotoAccessSnapshotStore.allows(assetID) else { return nil }
        return await localImage(assetID, targetSize: targetSize, localOnly: localOnly)
    }

    // PHAsset lookup is synchronous. Keep it off the main actor during a swipe.
    @concurrent
    private static func localImage(_ assetID: String, targetSize: CGSize, localOnly: Bool) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else {
            Log.atlas.error("PhotoViewer: asset not found for id")
            return nil
        }
        let opts = PHImageRequestOptions()
        opts.isNetworkAccessAllowed = !localOnly
        // .highQualityFormat fires the handler exactly once; .opportunistic would call it twice and
        // double-resume the continuation below. A viewport-bounded target avoids the
        // 48-195MB a full 12-48MP original decodes to (and avoids pulling
        // full originals from iCloud per swipe).
        opts.deliveryMode = .highQualityFormat
        return await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
            PHImageManager.default().requestImage(for: asset, targetSize: targetSize,
                                                  contentMode: .aspectFit, options: opts) { img, _ in
                cont.resume(returning: img)
            }
        }
    }
}

/// Photos-style bounded zoom/pan used by full image previews. Paging and pull-to-dismiss are
/// disabled by the parent while this surface is zoomed so gestures have one unambiguous owner.
private struct ZoomablePhotoSurface: View {
    let image: UIImage
    let onZoomChanged: (Bool) -> Void
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    @State private var containerSize: CGSize = .zero

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(uiImage: image)
                .resizable().scaledToFit()
                .scaleEffect(scale)
                .offset(offset)
                .contentShape(Rectangle())
                .accessibilityLabel("Photo")
                .accessibilityIdentifier("photoViewer.image")
                .overlay {
                    // No drag recognizer competes with paging at the fitted scale.
                    if scale > 1 {
                        Color.clear.contentShape(Rectangle()).gesture(pan)
                    }
                }
                .simultaneousGesture(magnify)
                .onTapGesture(count: 2) {
                    withAnimation(.snappy) { scale > 1 ? reset() : setScale(2.5) }
                }

            HStack(spacing: 8) {
                Button { withAnimation(.snappy) { setScale(scale - 0.5) } } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .disabled(scale <= 1)
                Button { withAnimation(.snappy) { setScale(scale + 0.5) } } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .disabled(scale >= 4)
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .padding(16)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Photo zoom controls")
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            containerSize = size
            offset = clamped(offset)
            baseOffset = offset
        }
        .onDisappear { onZoomChanged(false) }
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                scale = min(max(baseScale * value.magnification, 1), 4)
                onZoomChanged(scale > 1.001)
            }
            .onEnded { _ in
                if scale <= 1.001 { reset() }
                else {
                    baseScale = scale
                    offset = clamped(offset)
                    baseOffset = offset
                    onZoomChanged(true)
                }
            }
    }

    private var pan: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard scale > 1 else { return }
                offset = CGSize(width: baseOffset.width + value.translation.width,
                                height: baseOffset.height + value.translation.height)
            }
            .onEnded { _ in
                offset = clamped(offset)
                baseOffset = offset
            }
    }

    private func setScale(_ proposed: CGFloat) {
        scale = min(max(proposed, 1), 4)
        baseScale = scale
        if scale == 1 { offset = .zero; baseOffset = .zero }
        else { offset = clamped(offset); baseOffset = offset }
        onZoomChanged(scale > 1)
    }

    private func reset() {
        scale = 1
        baseScale = 1
        offset = .zero
        baseOffset = .zero
        onZoomChanged(false)
    }

    private func fittedSize() -> CGSize {
        guard containerSize.width > 0, containerSize.height > 0 else { return .zero }
        let imageAspect = image.size.width / max(image.size.height, 1)
        let containerAspect = containerSize.width / max(containerSize.height, 1)
        if imageAspect > containerAspect {
            return CGSize(width: containerSize.width, height: containerSize.width / imageAspect)
        }
        return CGSize(width: containerSize.height * imageAspect, height: containerSize.height)
    }

    private func clamped(_ value: CGSize) -> CGSize {
        let fitted = fittedSize()
        let maxX = max(0, (fitted.width * scale - containerSize.width) / 2)
        let maxY = max(0, (fitted.height * scale - containerSize.height) / 2)
        return CGSize(width: min(max(value.width, -maxX), maxX),
                      height: min(max(value.height, -maxY), maxY))
    }
}

/// Shared full(ish)-image loader for features that render photos outside the viewer
/// (the Then & Now pairs + their share card). Same source as the viewer's pages.
enum PhotoImageLoader {
    static func fullImage(_ assetID: String) async -> UIImage? {
        await PhotoPage.fullImage(assetID)
    }
}

// MARK: - EXIF panel

private struct ExifPanel: View {
    static let minimumHeight: CGFloat = 230
    let meta: PhotoMeta?
    let isImmich: Bool
    let note: String?
    let favoriteLocations: [String]
    let tags: [String]
    let rating: Int
    let colorLabel: PhotoColorLabel?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let note {
                    VStack(alignment: .leading, spacing: 5) {
                        Label("Your note", systemImage: "note.text").font(.caption.weight(.semibold))
                            .foregroundStyle(.yellow)
                        Text(note).font(.subheadline).foregroundStyle(.white).lineLimit(3)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 9)
                }
                if !favoriteLocations.isEmpty {
                    row("Featured for", icon: "star.fill", favoriteLocations.joined(separator: ", "))
                }
                if rating > 0 { row("Rating", icon: "star.circle.fill", String(repeating: "★", count: rating)) }
                if !tags.isEmpty { row("Private tags", icon: "tag.fill", tags.joined(separator: ", ")) }
                if let colorLabel { row("Color label", icon: "circle.fill", colorLabel.title) }
                if let meta {
                    row("Taken", icon: "calendar",
                        meta.date.map { $0.formatted(.dateTime.weekday().month().day().year().hour().minute()) }
                            ?? String(localized: "No date"))
                    row("Camera", icon: "camera", meta.device ?? String(localized: "Unknown device"))
                    row("Coordinates", icon: "mappin.and.ellipse",
                        String(format: "%.5f, %.5f", meta.lat, meta.lon))
                    if let alt = meta.altitude {
                        row("Altitude", icon: "mountain.2",
                            "\(Int(alt)) m  (\(Int(alt * 3.28084)) ft)")
                    }
                    if let spd = meta.speed {
                        row("Speed", icon: "speedometer",
                            "\(Int(spd * 3.6)) km/h  (\(Int(spd * 2.23694)) mph)")
                    }
                    if meta.screenshot || meta.edited {
                        row("Flags", icon: "tag",
                            [meta.screenshot ? String(localized: "Screenshot") : nil,
                             meta.edited ? String(localized: "Edited") : nil].compactMap { $0 }.joined(separator: ", "))
                    }
                    row("Source", icon: "externaldrive",
                        isImmich ? String(localized: "Immich") : String(localized: "Photos"))
                    if isImmich {
                        Text("Altitude and speed aren't recorded by Immich.")
                            .font(.caption2).foregroundStyle(.white.opacity(0.5))
                            .padding(.top, 8).padding(.horizontal, 16)
                    }
                } else {
                    Text("No details for this photo.")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.6))
                        .frame(maxWidth: .infinity).padding()
                }
            }
            .padding(.vertical, 12)
        }
        .frame(height: note == nil && favoriteLocations.isEmpty && tags.isEmpty && rating == 0 && colorLabel == nil
               ? Self.minimumHeight : 310)
        .background(.ultraThinMaterial)
        .environment(\.colorScheme, .dark)
    }

    private func row(_ label: LocalizedStringKey, icon: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.subheadline).foregroundStyle(.white.opacity(0.7)).frame(width: 22)
            Text(label).font(.subheadline).foregroundStyle(.white.opacity(0.6))
            Spacer(minLength: 12)
            Text(value).font(.subheadline.weight(.medium)).foregroundStyle(.white)
                .multilineTextAlignment(.trailing).lineLimit(2).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 16).padding(.vertical, 7)
    }
}

// MARK: - User-authored notes

struct PhotoNoteEditor: View {
    let assetID: String
    @Environment(PhotoLibraryUserStore.self) private var userData
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Label("A private note for this photo", systemImage: "lock.fill")
                    .font(.subheadline).foregroundStyle(.secondary)
                TextEditor(text: $draft)
                    .font(.body).padding(10)
                    .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.secondary.opacity(0.16)))
                Text("You can find this photo later by searching any word in your note.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding()
            .navigationTitle("Photo note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { userData.setNote(draft, for: assetID); dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { draft = userData.note(for: assetID) ?? "" }
    }
}

struct LocationNoteEditor: View {
    let location: PhotoLocationContext
    var fallbackNote: String? = nil
    @State private var userData = PhotoLibraryUserStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Label("A private note about \(location.name)", systemImage: "mappin.and.ellipse")
                    .font(.subheadline).foregroundStyle(.secondary)
                TextEditor(text: $draft)
                    .font(.body).padding(10)
                    .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.secondary.opacity(0.16)))
                Text("Location notes are included in your Mapsake backup.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding()
            .navigationTitle("Location note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { userData.setLocationNote(draft, for: location); dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { draft = userData.locationNote(for: location) ?? fallbackNote ?? "" }
    }
}
