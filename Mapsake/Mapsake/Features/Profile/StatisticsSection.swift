//
//  StatisticsSection.swift
//  Mapsake
//
//  The Profile "Statistics" section: a few fun, shareable numbers drawn from your photo metadata
//  and marks (photos from the sky, on the move, cameras used, most-photographed place, longest
//  stay, top continent). Computed off TravelStats; the whole set renders to a shareable card.
//

import SwiftUI
import OSLog

struct StatisticsSection: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.colorScheme) private var colorScheme

    @State private var items: [TravelStatItem] = []
    @State private var shareImage: Image?

    private let columns = [GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        Group {
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Statistics").font(.headline)
                        Spacer()
                        if let shareImage {
                            ShareLink(item: shareImage,
                                      preview: SharePreview("My travel stats", image: shareImage)) {
                                Label("Share", systemImage: "square.and.arrow.up").font(.subheadline.weight(.semibold))
                            }
                            .tint(Theme.controlTint)
                        }
                    }
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(items) { item in
                            StatisticTile(item: item, accent: appState.accent)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task { await load() }
    }

    @MainActor
    private func load() async {
        // Once per section lifetime: @State persists across tab switches, and this used to
        // recompute the full photo-cache scan + re-render the share card on every appearance.
        guard items.isEmpty else { return }
        // Off-main: the full-cache pass (50k+ entries) would hitch the Profile tab's first open.
        let cache = await Task.detached(priority: .userInitiated) { TravelStats.computeCacheStats() }.value
        let computed = TravelStats.compute(marks, cache: cache)
        withAnimation(.snappy) { items = computed }
        guard !computed.isEmpty else { return }
        // Pre-render the shareable card once so the Share button is instant, deferred at
        // background priority so the grid lands first (the render itself stays on main:
        // ImageRenderer draws a SwiftUI tree).
        Task(priority: .background) {
            let card = TravelStatsCard(items: computed, name: marks.profile?.displayName ?? String(localized: "Me"),
                                       accent: appState.accent)
            let renderer = ImageRenderer(content: card)
            renderer.scale = 3
            if let ui = renderer.uiImage { shareImage = Image(uiImage: ui) }
        }
    }
}

/// One statistic tile (icon + value + label + caption). Value can be a number or a place name.
struct StatisticTile: View {
    let item: TravelStatItem
    let accent: Color

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.icon)
                .font(.title3)
                .foregroundStyle(accent)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.value)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(item.label).font(.caption.weight(.semibold)).foregroundStyle(.primary.opacity(0.8))
                Text(item.caption).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(accent.opacity(0.18), lineWidth: 1))
    }
}

/// The shareable card: the same stats on a branded dark gradient, sized for sharing.
struct TravelStatsCard: View {
    let items: [TravelStatItem]
    let name: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(name)'s travel stats")
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .foregroundStyle(.white)
                Text("Mapsake")
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .foregroundStyle(accent)
            }
            VStack(spacing: 10) {
                ForEach(items) { item in
                    HStack(spacing: 14) {
                        Image(systemName: item.icon).font(.title3).foregroundStyle(accent).frame(width: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.label).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            Text(item.caption).font(.caption2).foregroundStyle(.white.opacity(0.6))
                        }
                        Spacer(minLength: 8)
                        Text(item.value).font(.title3.weight(.heavy)).foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .padding(.vertical, 10).padding(.horizontal, 14)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
        .padding(24)
        .frame(width: 360)
        .background(
            LinearGradient(colors: [Color(red: 0.06, green: 0.08, blue: 0.15), .black],
                           startPoint: .top, endPoint: .bottom)
        )
    }
}
