//
//  PassportCardVariants.swift
//  Mapsake
//
//  Alternate visual styles for each Passport dataset. The Passport (and a friend's passport) wrap
//  each card in a horizontal pager so the same numbers can be viewed (and shared) several ways.
//  All variants reuse PassportData + the shared `.passportCard()` chrome + brand footer.
//

import SwiftUI

enum PassportPreviewPolicy {
    static func shouldRender(isActive: Bool, isVisible: Bool,
                             isLoading: Bool, hasThreads: Bool) -> Bool {
        isActive && isVisible && !isLoading && hasThreads
    }
}

/// Exact preview inputs, including same-count image replacement and photo privacy changes.
/// This small identity never decodes or copies the full photo library.
struct ConstellationPreviewKey: Hashable {
    let threads: [ConstellationThread]
    let layout: [String: ConstellationPoint]
    let images: [String: ObjectIdentifier]
    let photos: Int

    init(threads: [ConstellationThread], layout: [String: ConstellationPoint],
         images: [String: UIImage], photos: Int) {
        self.threads = threads
        self.layout = layout
        self.images = images.mapValues(ObjectIdentifier.init)
        self.photos = photos
    }
}

struct ConstellationPreviewRequest: Hashable {
    let key: ConstellationPreviewKey
    let visible: Bool
    let loading: Bool
}

// MARK: Pager

/// One swipeable style of a dataset: a themed view builder reused for both display and sharing,
/// plus the `kind` that identifies it for the per-card color editor.
struct PassportCardStyle: Identifiable {
    let id: String
    let kind: PassportCardKind
    let build: (ShareTheme) -> AnyView
    /// A live rotating-globe card: it has no static colors (so no paintbrush editor) and its share
    /// renders the rotating-globe reel video instead of a still image.
    var isReel: Bool = false
    /// Hide the per-card color editor (the data-map heatmap cards color by metric, not a lens accent).
    var hidesEditor: Bool = false
    var shareFamily: String? = nil
}

extension PassportCardStyle {
    init(id: Int, kind: PassportCardKind, build: @escaping (ShareTheme) -> AnyView,
         isReel: Bool = false, hidesEditor: Bool = false, shareFamily: String? = nil) {
        self.init(id: String(id), kind: kind, build: build, isReel: isReel, hidesEditor: hidesEditor, shareFamily: shareFamily)
    }
}

/// Carries a chosen style's builder up to a `.fullScreenCover` so any variant can be shared.
struct PassportShareOverride: Identifiable {
    let id = UUID()
    let build: (ShareTheme) -> AnyView
    var preferenceFamily = "passport"
}

/// Whether a passport card is the pager's CURRENT page. The pager sets this so live cards (the
/// rotating SceneKit globe) can idle while parked off-page instead of rendering at 60fps for the
/// whole Passport visit. Defaults to true so share renders and non-pager uses are unaffected.
private struct PassportCardIsCurrentKey: EnvironmentKey {
    static let defaultValue = true
}
extension EnvironmentValues {
    var passportCardIsCurrent: Bool {
        get { self[PassportCardIsCurrentKey.self] }
        set { self[PassportCardIsCurrentKey.self] = newValue }
    }
}

/// Wraps a dataset's styles in a horizontal paging scroll with page dots and a per-style share
/// button. iOS only; the tvOS passport keeps the single canonical card.
#if !os(tvOS)
struct PassportCardPager: View {
    let styles: [PassportCardStyle]
    let cardTheme: ShareTheme
    let onShare: (@escaping (ShareTheme) -> AnyView, String) -> Void
    var onEdit: (PassportCardKind) -> Void = { _ in }
    /// Called when the reel card's share button is tapped (renders the rotating-globe video).
    var onShareReel: (() -> Void)? = nil
    @SceneStorage private var current: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let family: String
    init(styles: [PassportCardStyle], cardTheme: ShareTheme,
         onShare: @escaping (@escaping (ShareTheme) -> AnyView, String) -> Void,
         onEdit: @escaping (PassportCardKind) -> Void = { _ in },
         onShareReel: (() -> Void)? = nil, restorationKey: String? = nil) {
        self.styles = styles; self.cardTheme = cardTheme; self.onShare = onShare
        self.onEdit = onEdit; self.onShareReel = onShareReel
        let key = restorationKey ?? styles.first?.kind.section.rawValue ?? "empty"
        self.family = key
        _current = SceneStorage("passport.card." + key)
    }

    var body: some View {
        VStack(spacing: 8) {
            ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                // Lazy: hidden pages (full-world canvas maps, the live SceneKit globe) don't build
                // until swiped to; eagerly building every variant hitched the tab switch.
                LazyHStack(alignment: .top, spacing: 0) {
                    ForEach(styles) { style in
                        style.build(cardTheme)
                            .environment(\.passportCardIsCurrent, (current ?? styles.first?.id) == style.id)
                            .overlay(alignment: .topTrailing) {
                                HStack(spacing: 8) {
                                    if !style.isReel && !style.hidesEditor { editButton(style.kind) }
                                    shareButton(style)
                                }
                                .padding(12)
                            }
                            .containerRelativeFrame(.horizontal)
                            .id(style.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $current, anchor: .center)
            .task(id: styles.map(\.id)) {
                // SceneStorage can restore the selection before the lazy pager has its width.
                // Apply that existing identity after layout so the visible page matches its dot.
                guard let restored = current, styles.contains(where: { $0.id == restored }) else { return }
                await Task.yield()
                guard !Task.isCancelled, current == restored else { return }
                proxy.scrollTo(restored, anchor: .center)
            }
            }
            if styles.count > 1 {
                Group {
                if styles.count <= 5 {
                HStack(spacing: 0) {
                    ForEach(Array(styles.enumerated()), id: \.element.id) { index, style in
                        Button { current = style.id } label: {
                            Circle()
                                .fill((current ?? styles.first?.id) == style.id ? Color.primary.opacity(0.8) : Color.secondary.opacity(0.3))
                                .frame(width: 6, height: 6).frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                         .accessibilityLabel("Show card")
                         .accessibilityValue(Text("\(index + 1) of \(styles.count)"))
                         .accessibilityAddTraits(current == style.id ? .isSelected : [])
                    }
                }
                } else {
                    let index = styles.firstIndex { $0.id == current } ?? 0
                    HStack {
                        Button("Previous card", systemImage: "chevron.left") { current = styles[index - 1].id }.disabled(index == 0)
                        Spacer()
                        Text("\(index + 1) of \(styles.count)").font(.caption.monospacedDigit())
                        Spacer()
                        Button("Next card", systemImage: "chevron.right") { current = styles[index + 1].id }.disabled(index + 1 >= styles.count)
                    }.labelStyle(.iconOnly).buttonStyle(.bordered)
                }
                }
                .animation(reduceMotion ? nil : .snappy, value: current)
            }
        }
        .onChange(of: styles.map(\.id), initial: true) { _, ids in
            if current == nil || !ids.contains(current ?? "") { current = ids.first }
        }
        .accessibilityAdjustableAction { direction in
            guard let index = styles.firstIndex(where: { $0.id == current }) else { return }
            let next = direction == .increment ? index + 1 : index - 1
            if styles.indices.contains(next) { current = styles[next].id }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("passport.pager.\(family)")
    }

    private func shareButton(_ style: PassportCardStyle) -> some View {
        Button { if style.isReel { onShareReel?() } else { onShare(style.build, style.shareFamily ?? style.kind.section.rawValue) } } label: {
            Image(systemName: "square.and.arrow.up")
                .font(.subheadline).foregroundStyle(.white)
                .frame(width: 44, height: 44).background(.black.opacity(0.4), in: Circle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Share card")
        .accessibilityIdentifier("passport.share.\(style.shareFamily ?? style.kind.section.rawValue).\(style.id)")
    }

    private func editButton(_ kind: PassportCardKind) -> some View {
        Button { onEdit(kind) } label: {
            Image(systemName: "paintbrush.fill")
                .font(.caption).foregroundStyle(.white)
                .frame(width: 44, height: 44).background(.black.opacity(0.4), in: Circle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Edit card colors")
    }
}

#endif

// MARK: - Data map card (photos / recency / time spent heatmap, shareable)

/// A flat 2D world map shading each country by a data metric (photos taken, recency of the latest
/// visit, or time spent), with a discrete legend, for sharing to social media. Colors come from the
/// shared `DataMapMetric` (the same coloring the Atlas data-mode page uses).
struct DataMapCard: View {
    let data: PassportData
    let metric: DataMapMetric
    let colors: [String: Color]      // ISO2 -> heat color
    let swatches: [Color]            // sorted low -> high, for the legend
    var theme: ShareTheme = .dark

    private var headline: String {
        switch metric {
        case .photos: String(localized: "Photos by country")
        case .recency: String(localized: "Latest visits")
        case .time: String(localized: "Time spent by country")
        }
    }

    /// At most 24 legend blocks, sampled evenly across the sorted colors.
    private var legend: [Color] {
        let maxN = 24
        guard swatches.count > maxN else { return swatches }
        return (0..<maxN).map { swatches[Int(Double($0) / Double(maxN - 1) * Double(swatches.count - 1))] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: metric.icon).foregroundStyle(metric.accent)
                Text(headline).foregroundStyle(theme.text)
            }
            .font(.title3.bold())

            WorldMapCanvas(visited: Set(colors.keys), land: theme.mapLand, visitedColor: metric.accent,
                           colors: colors, cropBounds: data.cropBounds)
                .aspectRatio(2, contentMode: .fit)

            if !legend.isEmpty {
                VStack(spacing: 5) {
                    HStack(spacing: 1.5) {
                        ForEach(Array(legend.enumerated()), id: \.offset) { _, c in Rectangle().fill(c) }
                    }
                    .frame(height: 10)
                    .clipShape(Capsule())
                    HStack {
                        Text(metric.lowLabel)
                        Spacer()
                        Text(metric.highLabel)
                    }
                    .font(.caption2).foregroundStyle(theme.subtext)
                }
            } else {
                Text("Import photos or add visit dates to fill this map in.")
                    .font(.caption).foregroundStyle(theme.subtext)
            }
            #if !os(tvOS)
            if metric == .photos, !colors.isEmpty, PhotoMetadataStore.load().isEmpty {
                Text("Using saved photo totals").font(.caption2).foregroundStyle(theme.subtext)
            }
            #endif
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCard(metric.accent, theme: theme)
    }
}

// MARK: - Vivid styling (colorful card chrome + decorations)

/// A rich, colorful card backdrop derived from the lens accent: a deep navy/indigo gradient blended
/// toward the accent in dark, a soft accent-tinted wash in light. Cohesive across lenses; both schemes.
enum PassportPalette {
    /// The vivid gradient's color stops, derived from the lens accent.
    static func vividStops(_ accent: Color, _ theme: ShareTheme) -> [Color] {
        if theme.isLight {
            return [Color(white: 0.99), accent.mix(with: .white, by: 0.78), accent.mix(with: .white, by: 0.55)]
        }
        let base = Color(red: 0.05, green: 0.05, blue: 0.17)
        return [base, base.mix(with: accent, by: 0.32), accent.mix(with: .black, by: 0.42)]
    }

    static func vivid(_ accent: Color, _ theme: ShareTheme) -> LinearGradient {
        LinearGradient(colors: vividStops(accent, theme), startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// A high-contrast highlight for stat numbers that reads on the vivid backdrop.
    static func highlight(_ accent: Color, _ theme: ShareTheme) -> Color {
        theme.isLight ? accent.mix(with: .black, by: 0.18) : accent.mix(with: .white, by: 0.3)
    }
}

/// Distinct, vivid per-continent colors for the colorful continent grid.
enum ContinentPalette {
    static func color(for code: String) -> Color {
        switch code {
        case "EU": return Color(red: 0.20, green: 0.55, blue: 0.92)   // blue
        case "AF": return Color(red: 0.16, green: 0.70, blue: 0.46)   // green
        case "AS": return Color(red: 0.18, green: 0.66, blue: 0.66)   // teal
        case "NA": return Color(red: 0.46, green: 0.40, blue: 0.86)   // indigo
        case "SA": return Color(red: 0.91, green: 0.49, blue: 0.24)   // orange
        case "OC": return Color(red: 0.85, green: 0.34, blue: 0.62)   // magenta
        case "AN": return Color(red: 0.42, green: 0.52, blue: 0.62)   // slate
        default:   return Color(red: 0.45, green: 0.50, blue: 0.60)
        }
    }
}

extension View {
    /// Colorful sibling of `.passportCard()`: same padding/corner/border, vivid gradient backdrop.
    func passportCardVivid(_ accent: Color, theme: ShareTheme = .dark) -> some View {
        self
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.bgOverride.map { LinearGradient(colors: $0, startPoint: .topLeading, endPoint: .bottomTrailing) }
                        ?? PassportPalette.vivid(accent, theme))
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(accent.opacity(theme.isLight ? 0.28 : 0.34), lineWidth: 1))
    }
}

/// A subtle dashed flight path with a little plane, decorating the map card.
struct FlightPathDecoration: View {
    var color: Color = .white
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                Path { p in
                    p.move(to: CGPoint(x: w * 0.06, y: h * 0.9))
                    p.addCurve(to: CGPoint(x: w * 0.88, y: h * 0.28),
                               control1: CGPoint(x: w * 0.36, y: h * 1.08),
                               control2: CGPoint(x: w * 0.55, y: h * 0.04))
                }
                .stroke(color.opacity(0.45), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [5, 6]))
                Image(systemName: "airplane")
                    .font(.system(size: 20)).foregroundStyle(color.opacity(0.92))
                    .rotationEffect(.degrees(38))   // SF airplane points NE at 0; rotated clockwise to aim down-right
                    .position(x: w * 0.88, y: h * 0.28)   // sit exactly on the path's end point
            }
        }
        .allowsHitTesting(false)
    }
}

/// A stylized glowing sphere for the headline stats card (a globe peeking off the edge, glowing limb).
struct GlowingGlobeDecoration: View {
    var accent: Color
    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [accent.opacity(0.0), accent.opacity(0.10), accent.opacity(0.30)],
                                 center: .center, startRadius: 20, endRadius: 170))
            .overlay(
                Circle().stroke(
                    LinearGradient(colors: [accent.opacity(0.0), accent, .white.opacity(0.92)],
                                   startPoint: .topTrailing, endPoint: .bottomLeading),
                    lineWidth: 2.5).blur(radius: 2))
            .overlay(
                Circle().stroke(
                    LinearGradient(colors: [.clear, accent.opacity(0.55)],
                                   startPoint: .top, endPoint: .bottomLeading),
                    lineWidth: 1))
            .allowsHitTesting(false)
    }
}

// MARK: Map dataset — big numbers

/// The hero map card: the world map with visited countries tinted, a dashed flight
/// path, a bold "I've seen X% of the world" headline, and colored stat lines. Colorful + both schemes.
struct MapBigNumbersCard: View {
    let data: PassportData
    var theme: ShareTheme = .dark

    private var landTint: Color { theme.isLight ? Color.black.opacity(0.10) : Color.white.opacity(0.14) }
    private var visitedTint: Color { data.accent.mix(with: .white, by: 0.35) }
    private var hi: Color { PassportPalette.highlight(data.accent, theme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            WorldMapCanvas(visited: Set(data.iso), land: landTint, visitedColor: visitedTint, colors: data.colors,
                           cropBounds: data.cropBounds)
                .aspectRatio(1.7, contentMode: .fit)
                .overlay(FlightPathDecoration(color: theme.isLight ? Color(white: 0.3) : .white))
            Text(data.region.seenHeadline(percent: data.percent)).shareSensitive(.places)
                .font(.title3.weight(.bold)).foregroundStyle(theme.text)
            VStack(alignment: .leading, spacing: 8) {
                statLine("\(data.countries)/\(data.total)",
                         data.total == 1 ? "country" : "countries")
                statLine("\(data.continents)/\(data.continentsTotal)",
                         data.continentsTotal == 1 ? "continent" : "continents")
                statLine("\(data.livedCount)",
                         data.livedCount == 1 ? "country lived in" : "countries lived in")
            }
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCardVivid(data.accent, theme: theme)
    }

    /// Keep the label as a localization key. Accepting `String` here silently made computed
    /// singular/plural labels verbatim English even though equivalent static `Text` values localize.
    private func statLine(_ value: String, _ label: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(value).font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(hi)
            Text(label).font(.system(size: 18, weight: .medium)).foregroundStyle(theme.text)
        }
    }
}

// MARK: Map dataset — live rotating globe (the reel preview)

/// A live, slowly-rotating Earth card (the third map style). It spins at the reel's speed so it is a
/// live preview of the shareable rotating-globe video; its share button renders that reel.
struct RotatingGlobeCard: View {
    let data: PassportData
    var theme: ShareTheme = .dark
    /// Show the "Theme" button (only on the live Passport card, not in the share render).
    var showThemeButton: Bool = false
    /// Passport's tab lifecycle is explicit because its pager may stay mounted while another tab is
    /// selected. Share/export cards keep the default true because they are frontmost by definition.
    var isActive: Bool = true
    @Environment(\.passportCardIsCurrent) private var isCurrent
    @Environment(AppState.self) private var appState
    @State private var showThemeSheet = false
    private var hi: Color { PassportPalette.highlight(data.accent, theme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Only run the live SceneKit globe while this is the pager's current page: parked
            // off-page it rendered at full frame rate (GPU + battery) for the whole tab visit.
            // The stand-in matches RealisticGlobeView's own solid-ocean placeholder.
            ZStack(alignment: .topTrailing) {
                if isCurrent && isActive {
                    RealisticGlobeView(highlighted: Set(data.iso), accent: UIColor(data.accent),
                                       colors: data.colors.map { $0.mapValues { UIColor($0) } },
                                       theme: appState.globeTheme, rotationDuration: 6, interactive: false,
                                       atmosphereColor: appState.atmosphereColor, glowIntensity: appState.globeGlowIntensity)
                        .aspectRatio(1.25, contentMode: .fit)
                        .allowsHitTesting(false)   // let the pager swipe through the globe
                } else {
                    Circle()
                        .fill(Color(GlobeTextureRenderer.Palette.realistic.ocean))
                        .aspectRatio(1.25, contentMode: .fit)
                }
                #if !os(tvOS)
                if showThemeButton { themeButton }
                #endif
            }
            Text(data.region.seenHeadline(percent: data.percent)).shareSensitive(.places)
                .font(.title3.weight(.bold)).foregroundStyle(theme.text)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(data.countries)/\(data.total)")
                    .font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(hi)
                Text(data.total == 1
                     ? String(localized: "country") : String(localized: "countries"))
                    .font(.system(size: 18, weight: .medium)).foregroundStyle(theme.text)
            }
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCardVivid(data.accent, theme: theme)
        #if !os(tvOS)
        .sheet(isPresented: $showThemeSheet) { GlobeThemeSheet().environment(appState) }
        #endif
    }

    /// A small "Theme" pill on the globe, opening the globe personalization sheet (map theme, custom
    /// theme, atmosphere + marked glow). Lives here, not in Settings, so it's clear it styles this
    /// globe and the other showpiece surfaces, not the live Atlas.
    #if !os(tvOS)
    private var themeButton: some View {
        Button { showThemeSheet = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "paintbrush.pointed.fill")
                Text("Theme")
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.18)))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .padding(10)
        .mapsakeSensoryFeedback(.impact(weight: .light), trigger: showThemeSheet)
    }
    #endif
}

// MARK: Map / continents dataset — colored continent grid

/// A grid of colorful per-continent tiles, each its own brand color with the percentage you've
/// covered. Visited continents glow; unseen ones dim. Colorful + both schemes.
struct ContinentGridCard: View {
    let data: PassportData
    let stats: [WorldCount.ContinentStat]
    var theme: ShareTheme = .dark
    private let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("How much of the world I've seen")
                .font(.headline).foregroundStyle(theme.text)
            LazyVGrid(columns: cols, spacing: 10) {
                ForEach(stats) { s in
                    let frac = s.total > 0 ? Double(s.visited) / Double(s.total) : 0
                    let pct = Int((frac * 100).rounded())
                    // Dim by muting the tile color, never by tile opacity: the white text must stay
                    // legible in light mode and in shared images.
                    let c = ContinentPalette.color(for: s.code).mix(with: Color(white: 0.45), by: (1 - frac) * 0.6)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(s.name).shareSensitive(.places).font(.subheadline.weight(.bold))
                            .foregroundStyle(.white.opacity(frac > 0 ? 1 : 0.85))
                            .lineLimit(1).minimumScaleFactor(0.7)
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text("\(pct)").font(.system(size: 28, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                            Text("%").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.85))
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
                    .padding(12)
                    .background(
                        LinearGradient(colors: [c, c.mix(with: .black, by: 0.28)], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCardVivid(data.accent, theme: theme)
    }
}

// MARK: Map / continents dataset — sub-region breakdown (one continent)

/// When the Passport is scoped to a single continent, this replaces the continent grid with a
/// breakdown of that continent into named sub-regions (Southeast Asia, the Balkans, US States, ...),
/// each a tile with how many of its members you've reached and a coverage bar. Colorful, both schemes.
struct SubregionGridCard: View {
    let data: PassportData
    let continentCode: String
    let continentName: String
    let subregions: [PassportSubregion]
    var theme: ShareTheme = .dark
    private let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("How much of \(continentName) I've seen").shareSensitive(.places)
                .font(.headline).foregroundStyle(theme.text)
            LazyVGrid(columns: cols, spacing: 10) {
                ForEach(subregions) { s in
                    let c = ContinentPalette.color(for: continentCode)
                        .mix(with: Color(white: 0.45), by: (1 - s.fraction) * 0.6)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(s.name).shareSensitive(.places).font(.subheadline.weight(.bold))
                            .foregroundStyle(.white.opacity(s.fraction > 0 ? 1 : 0.85))
                            .lineLimit(1).minimumScaleFactor(0.6)
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text("\(s.shown)").font(.system(size: 24, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                            Text("/ \(s.total)").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.85))
                        }
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.25))
                                Capsule().fill(.white).frame(width: max(3, g.size.width * s.fraction))
                            }
                        }
                        .frame(height: 4)
                    }
                    .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
                    .padding(12)
                    .background(
                        LinearGradient(colors: [c, c.mix(with: .black, by: 0.28)], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCardVivid(data.accent, theme: theme)
    }
}

// MARK: Stats dataset — headline focus

/// The hero stats card: huge Visited / Not visited / Want to visit counts with a
/// glowing globe peeking off the right edge. Colorful + both schemes.
struct StatsHeadlineCard: View {
    let data: PassportData
    var theme: ShareTheme = .dark

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            bigStat("Visited", data.visitedCount)
            bigStat("Not Visited", data.notVisitedCount)
            bigStat("Want to Visit", data.nextCount)
            passportBrandFooter(data.brandColors, theme)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .trailing) {
            GlowingGlobeDecoration(accent: data.accent)
                .frame(width: 300, height: 300)
                .offset(x: 150)
        }
        .passportCardVivid(data.accent, theme: theme)
    }

    private func bigStat(_ label: LocalizedStringKey, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.subheadline.weight(.medium)).foregroundStyle(theme.subtext)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(value)").font(.system(size: 54, weight: .heavy, design: .rounded)).foregroundStyle(theme.text)
                    .minimumScaleFactor(0.5).lineLimit(1)
                Text(value == 1
                     ? String(localized: "country") : String(localized: "countries"))
                    .font(.title3.weight(.semibold)).foregroundStyle(theme.text)
            }
        }
    }
}

// MARK: Stamps dataset — flag grid

/// A roomy grid of flag emoji (vs the canonical wrapped row).
struct StampsGridCard: View {
    let data: PassportData
    var theme: ShareTheme = .dark
    private let cols = [GridItem(.adaptive(minimum: 44), spacing: 6)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("PASSPORT STAMPS")
                .font(.caption.weight(.bold)).tracking(2).foregroundStyle(data.accent)
            if data.flags.isEmpty {
                Text("No stamps yet. Mark some countries to fill your passport.")
                    .font(.subheadline).foregroundStyle(theme.subtext)
            } else {
                LazyVGrid(columns: cols, spacing: 8) {
                    ForEach(Array(data.flags.enumerated()), id: \.offset) { _, flag in
                        Text(flag).font(.system(size: 30))
                    }
                }
            }
            Text(data.region.countriesCaption(count: data.countries, percent: data.percent)).shareSensitive(.places)
                .font(.subheadline).foregroundStyle(theme.text.opacity(0.7))
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCardVivid(data.accent, theme: theme)
    }
}

// MARK: Time-spent dataset — ranked

/// The same top locales, ranked with the day count leading in big type.
struct TimeSpentRankedCard: View {
    let data: PassportData
    let locales: [TopLocale]
    var theme: ShareTheme = .dark

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("TIME SPENT").font(.caption.weight(.bold)).tracking(2).foregroundStyle(data.accent)
            if locales.isEmpty {
                Text("No days tracked yet. Import photos or trips with dates to see where you've spent the most time.")
                    .font(.subheadline).foregroundStyle(theme.subtext)
            } else {
                ForEach(Array(locales.prefix(6).enumerated()), id: \.element.id) { i, loc in
                    HStack(spacing: 14) {
                        Text("\(i + 1)").font(.headline).foregroundStyle(theme.subtext).frame(width: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(loc.days) days").font(.title2.weight(.bold))
                                .foregroundStyle(PassportPalette.highlight(data.accent, theme))
                            Text((loc.iso.map { countryFlag($0) + " " } ?? "") + loc.name).shareSensitive(.places)
                                .font(.subheadline).foregroundStyle(theme.text).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCardVivid(data.accent, theme: theme)
    }
}

// MARK: Achievements dataset — progress ring

/// A big unlocked/total ring with a few recent icons.
struct AchievementsProgressCard: View {
    let data: PassportData
    let achievements: [Achievement]
    var theme: ShareTheme = .dark

    private var unlocked: [Achievement] { achievements.filter(\.isUnlocked) }
    private var fraction: Double {
        achievements.isEmpty ? 0 : Double(unlocked.count) / Double(achievements.count)
    }

    private let cols = [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("ACHIEVEMENTS").font(.caption.weight(.bold)).tracking(2).foregroundStyle(data.accent)
            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(theme.text.opacity(0.12), lineWidth: 10)
                    Circle().trim(from: 0, to: fraction)
                        .stroke(data.accent, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(Int((fraction * 100).rounded()))%")
                        .font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(theme.text)
                }
                .frame(width: 88, height: 88)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(unlocked.count) of \(achievements.count)")
                        .font(.title2.weight(.bold)).foregroundStyle(theme.text)
                    Text("unlocked").font(.subheadline).foregroundStyle(theme.subtext)
                }
                Spacer(minLength: 0)
            }
            if unlocked.isEmpty {
                Text("Mark places to start unlocking achievements.")
                    .font(.subheadline).foregroundStyle(theme.subtext)
            } else {
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(Array(unlocked.prefix(6))) { a in
                        HStack(spacing: 8) {
                            AchievementIcon(achievement: a, point: 18, color: data.accent)
                            Text(a.title).font(.subheadline.weight(.semibold)).foregroundStyle(theme.text)
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                }
            }
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCardVivid(data.accent, theme: theme)
    }
}
