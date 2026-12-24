//
//  ChartingOverlay.swift
//  Mapsake
//
//  The live discovery experience layered over the sky canvas while the first charting pass
//  runs: honest progress ("X of about Y memories charted"), rotating status verbs, motif
//  counters lighting up as they accumulate, a sliding strip of the photos being read right
//  now, and a toast whenever a provisional thread forms. The canvas behind it ignites place
//  nodes live (litPlaceKeys), so the whole screen breathes. Under Reduce Motion the strip
//  stops sliding and everything crossfades.
//
//  Also home to ConstellationIntroView (the pre-charting explainer + opt-in CTA) and the
//  small-thumbnail loader the sky's photo medallions use.
//

import SwiftUI
#if canImport(Photos)
import Photos
#endif

// MARK: - Small thumbnails (96px, cheap enough to hold dozens)

nonisolated enum ConstellationThumbs {
    static func small(_ assetKey: String, edge: CGFloat = 96) async -> UIImage? {
        if PhotoMetadataStore.isImmich(assetKey) {
            guard let client = ImmichConfig.client(),
                  let data = await client.thumbnail(assetID: PhotoMetadataStore.immichAssetID(assetKey)),
                  let image = UIImage(data: data) else { return nil }
            return image
        }
        #if canImport(Photos)
        guard PhotoAccessSnapshotStore.allows(assetKey) else { return nil }
        // Passive surfaces never prompt: without existing authorization the medallion simply
        // stays a dot (PHAsset.fetchAssets would otherwise raise the system permission dialog).
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return nil }
        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: [assetKey], options: nil)
        guard let asset = fetch.firstObject else { return nil }
        return await withCheckedContinuation { cont in
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .highQualityFormat
            opts.resizeMode = .fast
            opts.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(for: asset,
                                                  targetSize: CGSize(width: edge * 2, height: edge * 2),
                                                  contentMode: .aspectFill, options: opts) { image, _ in
                cont.resume(returning: image)
            }
        }
        #else
        return nil
        #endif
    }
}

// MARK: - The charting overlay

struct ChartingOverlay: View {
    @Environment(ConstellationModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var verbIndex = 0
    @State private var stripImages: [(id: String, image: Image)] = []
    @State private var toast: String?
    @State private var lastThreadCount = 0

    private let verbs: [LocalizedStringKey] = [
        "Reading your photos...",
        "Studying the light...",
        "Tracing coastlines...",
        "Noticing doorways...",
        "Following the seasons...",
        "Comparing skylines...",
    ]

    var body: some View {
        VStack {
            Spacer()
            if let toast {
                Text(toast)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.white.opacity(0.14), in: Capsule())
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .padding(.bottom, 6)
            }
            recentStrip
            panel
        }
        .padding(.horizontal)
        .padding(.bottom, 10)
        .task { await rotateVerbs() }
        .task(id: model.recentIndexed.last?.id) { await syncStrip() }
        .onChange(of: model.threads.count) { _, count in
            guard model.isCharting, count > lastThreadCount, let newest = model.threads.first else {
                lastThreadCount = count; return
            }
            lastThreadCount = count
            showToast(for: newest)
        }
        .mapsakeSensoryFeedback(.impact(weight: .light), trigger: model.threads.count)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbs[verbIndex % verbs.count])
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .contentTransition(.opacity)
                Spacer()
                if model.phase == .weaving {
                    ProgressView().tint(.white)
                }
            }
            ProgressView(value: Double(min(model.progressDone, model.progressPlanned)),
                         total: Double(max(1, model.progressPlanned)))
                .tint(.white)
            HStack {
                Text("\(model.progressDone) of about \(model.progressPlanned) memories charted")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .contentTransition(.numericText())
                Spacer()
                if model.backfillWaiting > 0 {
                    Text("\(model.backfillWaiting) waiting for iCloud")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            motifCounters
        }
        .padding(14)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.12)))
    }

    private var motifCounters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.motifCounts.sorted { $0.value > $1.value }.prefix(6), id: \.key) { motif, count in
                    HStack(spacing: 4) {
                        Image(systemName: motif.systemImage).font(.caption2)
                        Text(verbatim: "\(count)").font(.caption2.monospacedDigit())
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(motif.tint.opacity(0.25), in: Capsule())
                    .foregroundStyle(.white)
                    .transition(.scale.combined(with: .opacity))
                }
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: model.motifCounts)
    }

    /// The photos being read right now, sliding through as the extractor works.
    private var recentStrip: some View {
        HStack(spacing: 6) {
            ForEach(stripImages, id: \.id) { entry in
                entry.image
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .opacity))
            }
            Spacer(minLength: 0)
        }
        .frame(height: 46)
        .animation(reduceMotion ? nil : .snappy, value: stripImages.map(\.id))
        .padding(.bottom, 2)
    }

    private func syncStrip() async {
        guard let newest = model.recentIndexed.last else { return }
        guard !stripImages.contains(where: { $0.id == newest.id }) else { return }
        if let ui = await ConstellationThumbs.small(newest.id, edge: 42) {
            stripImages.append((newest.id, Image(uiImage: ui)))
            if stripImages.count > 7 { stripImages.removeFirst(stripImages.count - 7) }
        }
    }

    private func rotateVerbs() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(4))
            withAnimation(.easeInOut(duration: 0.4)) { verbIndex += 1 }
        }
    }

    private func showToast(for thread: ConstellationThread) {
        let names = thread.placeKeys.prefix(2).compactMap { model.places[$0]?.name }
        guard names.count == 2 else { return }
        let title: String
        switch thread.family {
        case .motif(let m): title = m.displayName
        case .light(let l): title = l.displayName
        case .ritual: title = String(localized: "Same week every year")
        case .visualEcho: title = String(localized: "A visual echo")
        }
        withAnimation(.snappy) { toast = "\(title): \(names[0]) + \(names[1])" }
        Task {
            try? await Task.sleep(for: .seconds(3.5))
            withAnimation(.easeOut) { if toast?.hasPrefix(title) == true { toast = nil } }
        }
    }
}

// MARK: - Indexing status sheet (from the small progress ring in the sky chrome)

struct ConstellationIndexStatusView: View {
    @Environment(ConstellationModel.self) private var model

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: model.indexingComplete ? "checkmark.circle" : "photo.stack")
                .font(.system(size: 34))
                .foregroundStyle(.white)
                .padding(.top, 26)
            Group {
                if model.indexingComplete {
                    Text("All caught up")
                } else {
                    Text("Studying your photos")
                }
            }
            .font(.title3.bold())
            .foregroundStyle(.white)
            if model.indexTotal > 0 {
                ProgressView(value: Double(model.indexDone), total: Double(max(1, model.indexTotal)))
                    .tint(.white)
                    .padding(.horizontal, 32)
                Text("\(model.indexDone) of \(model.indexTotal) photos studied")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.8))
                if !model.indexingComplete {
                    Text("\(model.indexTotal - model.indexDone) remaining")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            Text("Mapsake keeps studying new photos automatically in the background.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .background(Color(red: 0.04, green: 0.05, blue: 0.10).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear { model.refreshIndexStatus() }
    }
}

// MARK: - First-run intro (the opt-in moment)

struct ConstellationIntroView: View {
    @Environment(ConstellationModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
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
            }
            Spacer()
            Image(systemName: "sparkles")
                .font(.system(size: 44))
                .foregroundStyle(.white)
            Text("Constellations")
                .font(.largeTitle.bold())
                .foregroundStyle(.white)
            Text("Your memories have a geography of their own. Mapsake studies the photos already on your map, finds the things you keep returning to, and connects distant places into constellations.")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.8))
                .multilineTextAlignment(.center)
            if model.phase == .denied {
                Text("Mapsake needs photo access to chart your constellation. You can allow it in Settings.")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
            Spacer()
            Button {
                model.startCharting()
            } label: {
                Text("Chart my constellation")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .primaryCTA(fill: .white)
            Text("Every photo is studied on this device. Nothing about your pictures ever leaves it.")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.55))
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: 460)
    }
}
