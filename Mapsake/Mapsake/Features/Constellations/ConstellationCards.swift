//
//  ConstellationCards.swift
//  Mapsake
//
//  The tap-through payoff surfaces: a thread card (the places, the why, the paired photos,
//  keep / dismiss) and a node card (one place's motifs, partners, and photos). Presented as
//  sheets over the sky; both stay dark to match it.
//

import SwiftUI

// MARK: - Why-chip rendering (localized here, structured in the engine)

extension WhyChip {
    @ViewBuilder var label: some View {
        switch self {
        case .motif(let m):
            chipView(Text(m.displayName), symbol: m.systemImage, tint: m.tint)
        case .light(let l):
            chipView(Text(l.displayName), symbol: l.systemImage, tint: l.tint)
        case .season(let s):
            chipView(seasonText(s), symbol: "calendar", tint: .green)
        case .ritualWeek:
            chipView(Text("Same week every year"), symbol: "arrow.triangle.2.circlepath", tint: .yellow)
        case .distanceKm(let km):
            let distance = Measurement(value: Double(km), unit: UnitLength.kilometers)
                .formatted(.measurement(width: .abbreviated, usage: .road))
            chipView(Text("\(distance) apart"), symbol: "point.topleft.down.to.point.bottomright.curvepath", tint: .cyan)
        case .yearSpan(let a, let b):
            chipView(Text("\(String(a)) to \(String(b))"), symbol: "clock", tint: .gray)
        }
    }

    private func seasonText(_ s: Int) -> Text {
        switch s {
        case 0: Text("Spring")
        case 1: Text("Summer")
        case 2: Text("Autumn")
        default: Text("Winter")
        }
    }

    private func chipView(_ text: Text, symbol: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.caption2)
            text.font(.caption.weight(.medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(tint.opacity(0.22), in: Capsule())
        .overlay(Capsule().strokeBorder(tint.opacity(0.5), lineWidth: 0.8))
        .foregroundStyle(.white)
    }
}

// MARK: - Thread card

struct ConstellationThreadCard: View {
    @Environment(ConstellationModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let thread: ConstellationThread
    @State private var confirmDismiss = false
    @State private var pairImages: [String: Image] = [:]
    @State private var showCinema = false
    @State private var showShare = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                WhyChipRow(chips: thread.whyChips)
                pairsSection
                if !thread.pairs.isEmpty {
                    playRow
                }
                actions
            }
            .padding(20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Color(red: 0.04, green: 0.05, blue: 0.10).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task { await loadPairImages() }
        .fullScreenCover(isPresented: $showCinema) {
            ConstellationCinemaView(thread: thread)
                .environment(model)
        }
        .sheet(isPresented: $showShare) {
            ConstellationShareView(mode: .thread(thread))
                .environment(model)
        }
    }

    /// The match-cut cinema entry plus the thread share.
    private var playRow: some View {
        HStack(spacing: 12) {
            Button {
                showCinema = true
            } label: {
                Label("Play the match cut", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .primaryCTA(fill: .white)
            Button {
                showShare = true
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(12)
                    .background(.white.opacity(0.1), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Share"))
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: familySymbol)
                familyTitle.font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white.opacity(0.75))
            Text(verbatim: thread.placeKeys.compactMap { placeName($0) }.joined(separator: " · "))
                .font(.title3.bold())
                .foregroundStyle(.white)
        }
    }

    private var familySymbol: String {
        switch thread.family {
        case .motif(let m): m.systemImage
        case .visualEcho: "sparkles"
        case .ritual: "arrow.triangle.2.circlepath"
        case .light(let l): l.systemImage
        }
    }

    private var familyTitle: Text {
        switch thread.family {
        case .motif(let m): Text(m.displayName)
        case .visualEcho: Text("A visual echo")
        case .ritual: Text("Same week every year")
        case .light(let l): Text(l.displayName)
        }
    }

    private func placeName(_ key: String) -> String? {
        model.places[key].map { place in
            (place.countryISO2.map { countryFlag($0) + " " } ?? "") + place.name
        }
    }

    private var pairsSection: some View {
        VStack(spacing: 10) {
            ForEach(Array(thread.pairs.prefix(3).enumerated()), id: \.offset) { _, pair in
                HStack(spacing: 8) {
                    pairImage(pair.assetKeyA, caption: model.places[pair.placeKeyA]?.name)
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.5))
                    pairImage(pair.assetKeyB, caption: model.places[pair.placeKeyB]?.name)
                }
            }
        }
    }

    private func pairImage(_ assetKey: String, caption: String?) -> some View {
        VStack(spacing: 4) {
            Group {
                if let image = pairImages[assetKey] {
                    image.resizable().aspectRatio(contentMode: .fill)
                } else {
                    Rectangle().fill(.white.opacity(0.06))
                        .overlay(ProgressView().tint(.white.opacity(0.4)))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 150)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            if let caption {
                Text(verbatim: caption)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
        }
    }

    private var actions: some View {
        HStack {
            Button {
                model.keep(thread)
                dismiss()
            } label: {
                Label("Keep", systemImage: "star")
                    .frame(maxWidth: .infinity)
            }
            .primaryCTA(fill: .white)
            Button(role: .destructive) {
                confirmDismiss = true
            } label: {
                Label("Not a real connection", systemImage: "xmark")
                    .font(.subheadline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(.white.opacity(0.08), in: Capsule())
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)
        }
        .confirmationDialog(Text("Remove this connection?"), isPresented: $confirmDismiss, titleVisibility: .visible) {
            Button(role: .destructive) {
                model.dismiss(thread)
                dismiss()
            } label: { Text("Remove forever") }
        } message: {
            Text("It will never be suggested again. Your photos and places are not affected.")
        }
    }

    private func loadPairImages() async {
        for pair in thread.pairs.prefix(3) {
            for key in [pair.assetKeyA, pair.assetKeyB] where pairImages[key] == nil {
                if let ui = await ConstellationThumbs.small(key, edge: 300) {
                    pairImages[key] = Image(uiImage: ui)
                }
            }
        }
    }
}

/// Simple wrapping chip row (few enough chips that a two-row flow is plenty).
struct WhyChipRow: View {
    let chips: [WhyChip]
    var body: some View {
        FlexibleWrap(spacing: 8) {
            ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                chip.label
            }
        }
    }
}

/// Minimal wrapping layout for chips.
struct FlexibleWrap: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth == .infinity ? x : maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            sub.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Node card

struct ConstellationNodeCard: View {
    @Environment(ConstellationModel.self) private var model
    let place: ConstellationPlace
    @State private var photoImages: [String: Image] = [:]

    private var touchingThreads: [ConstellationThread] {
        model.threads.filter { $0.placeKeys.contains(place.key) }
    }

    private var topMotifs: [ConstellationMotif] {
        var seen: Set<ConstellationMotif> = []
        var out: [ConstellationMotif] = []
        for thread in touchingThreads {
            if case .motif(let m) = thread.family, !seen.contains(m) {
                seen.insert(m); out.append(m)
            }
        }
        return out
    }

    private var partners: [ConstellationPlace] {
        var seen: Set<String> = []
        var out: [ConstellationPlace] = []
        for thread in touchingThreads {
            for key in thread.placeKeys where key != place.key && !seen.contains(key) {
                seen.insert(key)
                if let p = model.places[key] { out.append(p) }
            }
        }
        return out
    }

    private var photoKeys: [String] {
        var keys: [String] = []
        for thread in touchingThreads {
            for pair in thread.pairs {
                if pair.placeKeyA == place.key { keys.append(pair.assetKeyA) }
                if pair.placeKeyB == place.key { keys.append(pair.assetKeyB) }
            }
        }
        return Array(Set(keys)).sorted().prefix(6).map { $0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(verbatim: (place.countryISO2.map { countryFlag($0) + " " } ?? "") + place.localizedName)
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                if !topMotifs.isEmpty {
                    FlexibleWrap(spacing: 8) {
                        ForEach(topMotifs) { m in
                            WhyChip.motif(m).label
                        }
                    }
                }
                if !partners.isEmpty {
                    Text("Connected to")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.7))
                    ForEach(partners) { partner in
                        Text(verbatim: (partner.countryISO2.map { countryFlag($0) + " " } ?? "") + partner.name)
                            .font(.callout)
                            .foregroundStyle(.white)
                    }
                }
                if !photoKeys.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(photoKeys, id: \.self) { key in
                                Group {
                                    if let image = photoImages[key] {
                                        image.resizable().aspectRatio(contentMode: .fill)
                                    } else {
                                        Rectangle().fill(.white.opacity(0.06))
                                    }
                                }
                                .frame(width: 92, height: 92)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(red: 0.04, green: 0.05, blue: 0.10).ignoresSafeArea())
        .preferredColorScheme(.dark)
        .task {
            for key in photoKeys where photoImages[key] == nil {
                if let ui = await ConstellationThumbs.small(key) {
                    photoImages[key] = Image(uiImage: ui)
                }
            }
        }
    }
}
