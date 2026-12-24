//
//  WorldMapCanvas.swift
//  Mapsake
//
//  A flat equirectangular world map drawn from the bundled country polygons,
//  with visited countries filled. Reused by the scratch-reveal, celebrate, and
//  share surfaces (static), and by the Atlas (interactive: pinch-zoom, pan, and
//  optional country-name labels with level-of-detail).
//

import SwiftUI
import CoreLocation
import UIKit

/// A pin to drop on the maps for a person: the user's own home, or a friend's shared home.
/// `avatar` is used as the head on the 3D globe (the flat map draws a colored teardrop instead);
/// `tint` colors the teardrop so a friend's pin reads apart from your home and from other friends.
struct MapPin: Identifiable {
    let id: String
    let coordinate: CLLocationCoordinate2D
    var name: String = ""
    var avatar: UIImage? = nil
    var tint: Color = Color(red: 0.90, green: 0.26, blue: 0.31)
}

/// A geographic crop window (degrees), used to zoom a static map to one continent.
struct MapBounds: Equatable {
    let minLat: Double, maxLat: Double, minLon: Double, maxLon: Double
}

struct WorldMapCanvas: View {
    let visited: Set<String>
    var land: Color = Color(white: 0.28)
    var visitedColor: Color = .orange
    var background: Color = .clear
    /// Optional per-country colors (e.g. the combined lens). Overrides `visitedColor`.
    var colors: [String: Color]? = nil
    /// Optional per-state (admin-1) colors, filled on top of countries.
    var stateColors: [String: Color]? = nil
    /// Atlas mode: enable pinch-zoom + pan.
    var interactive: Bool = false
    /// Label marked countries with names or flags (zoom-based level-of-detail), or not at all.
    var labelMode: MapLabelMode = .none
    /// The user's home coordinate, marked with a pin (nil = none).
    var homeCoordinate: CLLocationCoordinate2D? = nil
    /// Friends' shared home locations, each drawn as a teardrop tinted by their color.
    var friendPins: [MapPin] = []
    /// Fill the view's height (cover), letting the width overflow and clip, instead of fitting
    /// the whole map (letterbox). Used by the Atlas for an immersive full-height, scroll-the-world map.
    var fill: Bool = false
    /// When set, the flat map's ocean + land follow the chosen globe theme (so it matches the globe):
    /// cinematic dark, realistic blue/green, or the satellite daymap. nil keeps the explicit
    /// `background`/`land` colors (used by the styled share / passport maps).
    var theme: GlobeTheme? = nil
    /// Float state/region/province flags at their anchors once zoomed in close enough to read them.
    /// Only regions with bundled flag art appear (US, Canada, Mexico, major Europe); off by default.
    var showStateFlags: Bool = false
    /// Called with the geographic coordinate the user tapped (interactive maps only), so the Atlas can
    /// open the place they touched. nil = taps do nothing (the static / share maps).
    var onSelectCoordinate: ((CLLocationCoordinate2D) -> Void)? = nil
    /// Crop a static (non-interactive) map to these geographic bounds, e.g. the Passport map cards
    /// zooming to the selected continent. nil = fit/fill the whole world.
    var cropBounds: MapBounds? = nil
    /// Gently drift the map east-west when idle (the Atlas, gated by the "spin" setting). Stops once
    /// the user pans/zooms (which calls `onManipulated`), until they Reset.
    var autoScroll: Bool = false
    /// Called once the user first pans/zooms (so the Atlas can show a Reset button).
    var onManipulated: (() -> Void)? = nil
    /// Bumping this re-frames the map to the default zoom and resumes the idle drift (the Reset button).
    var resetToken: Int = 0

    @State private var revision = 0
    @State private var zoom: CGFloat = 1
    @State private var baseZoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var basePan: CGSize = .zero
    @State private var momentumTask: Task<Void, Never>?
    @State private var nameCache: [String: String] = [:]
    @State private var manipulated = false
    @State private var zoomHaptic = 1          // discrete zoom step, drives pinch haptics (#5)
    @State private var driftTask: Task<Void, Never>?
    @State private var lastSize: CGSize = .zero
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if interactive {
                GeometryReader { geo in
                    canvas
                        .contentShape(Rectangle())
                        #if !os(tvOS)
                        .gesture(magnify(geo.size))
                        .simultaneousGesture(dragMap(geo.size))
                        .simultaneousGesture(
                            SpatialTapGesture().onEnded { value in
                                if let coord = unproject(value.location, in: geo.size) {
                                    onSelectCoordinate?(coord)
                                }
                            }
                        )
                        .mapsakeSensoryFeedback(.selection, trigger: zoomHaptic)
                        .onAppear { lastSize = geo.size; startDrift() }
                        .onChange(of: geo.size) { _, s in lastSize = s }
                        .onChange(of: autoScroll) { _, _ in startDrift() }
                        .onChange(of: resetToken) { _, _ in resetView() }
                        .onDisappear { driftTask?.cancel() }
                        #endif
                        .clipped()
                }
            } else {
                canvas
            }
        }
        .task(id: visited) { await load() }
    }

    private var canvas: some View {
        Canvas { ctx, size in
            _ = revision
            draw(ctx, size)
        }
    }

    private func load() async {
        CountryGeometryStore.shared.loadIfNeeded()
        if stateColors != nil { CountryGeometryStore.shared.loadStatesIfNeeded() }
        if showStateFlags && stateFlagsAvailable {
            CountryGeometryStore.shared.loadStatesIfNeeded()
            CountryGeometryStore.shared.loadStateAnchorsIfNeeded()
        }
        if labelMode.isOn {
            CountryGeometryStore.shared.loadAnchorsIfNeeded()
            if labelMode == .names {
                var names: [String: String] = [:]
                for iso in visited { names[iso] = PlaceNameLocalization.countryName(iso2: iso) }
                nameCache = names
            }
        }
        revision += 1
    }

    // MARK: Drawing

    private var isSatellite: Bool { theme == .satellite }
    /// The ocean color for the current theme, or nil for satellite / no theme (uses `background`).
    private var themedOcean: Color? {
        guard let theme, theme != .satellite else { return nil }
        return Color(uiColor: theme.palette(isDark: colorScheme == .dark).ocean)
    }
    /// The unmarked-land color for the current theme, or nil for satellite / no theme (uses `land`).
    private var themedLand: Color? {
        guard let theme, theme != .satellite else { return nil }
        return Color(uiColor: theme.palette(isDark: colorScheme == .dark).land)
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        // Satellite paints the real Earth, so fill a deep-ocean base under it; otherwise the themed
        // (or explicit) ocean color.
        let bg = isSatellite ? Color(uiColor: GlobeTextureRenderer.Palette.realistic.ocean) : (themedOcean ?? background)
        if bg != .clear {
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(bg))
        }
        // A continent crop (static maps only): scale + center so the bounds fill the canvas.
        if let b = cropBounds, !interactive {
            let spanLon = max(1, b.maxLon - b.minLon), spanLat = max(1, b.maxLat - b.minLat)
            let cs = min(size.width / spanLon, size.height / spanLat)
            guard cs.isFinite, cs > 0 else { return }
            let cx = (size.width - spanLon * cs) / 2 - (b.minLon + 180) * cs
            let cy = (size.height - spanLat * cs) / 2 - (90 - b.maxLat) * cs
            // A country crop may unwrap its islands past the dateline. Paint the adjacent
            // world tile with the same transform so pins and region fills stay on that country.
            if b.minLon < -180 || b.maxLon > 180 {
                let worldWidth = 360 * cs
                let firstTile = Int(floor((0 - cx) / worldWidth))
                let lastTile = Int(floor((size.width - cx) / worldWidth))
                for tile in firstTile...lastTile {
                    drawWorld(ctx, size, offX: cx + CGFloat(tile) * worldWidth, offY: cy, s: cs)
                }
            } else {
                drawWorld(ctx, size, offX: cx, offY: cy, s: cs)
            }
            return
        }

        let s = baseScale(size) * zoom
        let worldW = 360 * s
        let baseX = (size.width - worldW) / 2 + pan.width
        let offY = (size.height - 180 * s) / 2 + pan.height

        // Interactive Atlas map wraps east-west infinitely: draw a world copy for every
        // horizontal tile that overlaps the viewport (longitude has no edge on a globe). The
        // static share / scratch maps draw a single copy.
        let tiles: [Int]
        if interactive, worldW > 0 {
            let kMin = Int(floor((0 - baseX) / worldW)) - 1
            let kMax = Int(floor((size.width - baseX) / worldW)) + 1
            tiles = Array(kMin...kMax)
        } else {
            tiles = [0]
        }
        for k in tiles {
            drawWorld(ctx, size, offX: baseX + CGFloat(k) * worldW, offY: offY, s: s)
        }
    }

    /// Draw one copy of the world at the given pixel offset (for seamless horizontal wrap).
    private func drawWorld(_ ctx: GraphicsContext, _ size: CGSize, offX: CGFloat, offY: CGFloat, s: CGFloat) {
        func project(_ c: CLLocationCoordinate2D) -> CGPoint {
            CGPoint(x: offX + (c.longitude + 180) / 360 * 360 * s,
                    y: offY + (90 - c.latitude) / 180 * 180 * s)
        }
        func ringPath(_ ring: [CLLocationCoordinate2D]) -> Path {
            var path = Path()
            for (i, c) in ring.enumerated() {
                let p = project(c)
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.closeSubpath()
            return path
        }

        // Draw the CACHED simplified rings (same ones the MapKit overlays use): the canvas redraws
        // on every pan/zoom tick, and the full 10m geometry tripled the points per frame.
        let store = CountryGeometryStore.shared
        let isoList = store.ringsByISO2.keys.sorted()
        if isSatellite, let earth = GlobeTextureRenderer.earthDaymap {
            ctx.draw(Image(uiImage: earth), in: CGRect(x: offX, y: offY, width: 360 * s, height: 180 * s))
        }
        let landColor = themedLand ?? land
        for iso2 in isoList {
            let polygons = store.overlayRings(iso2: iso2)
            let color: Color?
            if isSatellite {
                // Over the real Earth, only marked countries tint; unmarked land shows through.
                if let colors { color = colors[iso2] } else { color = visited.contains(iso2) ? visitedColor : nil }
            } else if let colors {
                color = colors[iso2] ?? landColor
            } else {
                color = visited.contains(iso2) ? visitedColor : landColor
            }
            guard let color else { continue }
            for ring in polygons where ring.count > 2 {
                ctx.fill(ringPath(ring), with: .color(isSatellite ? color.opacity(0.62) : color))
            }
        }
        if let stateColors {
            for (code, color) in stateColors {
                for ring in store.overlayStateRings(code: code) where ring.count > 2 {
                    ctx.fill(ringPath(ring), with: .color(color))
                }
            }
        }

        if labelMode.isOn { drawLabels(ctx, size, project) }
        if showStateFlags { drawStateFlags(ctx, size, project) }

        // Friends' homes first (tinted by their color), then the user's own home on top.
        for pin in friendPins {
            let p = project(pin.coordinate)
            if p.x > -30, p.x < size.width + 30, p.y > -40, p.y < size.height + 10 {
                drawPin(ctx, at: p, headRadius: min(11, 6 + zoom), color: pin.tint)
            }
        }
        if let home = homeCoordinate {
            let p = project(home)
            if p.x > -30, p.x < size.width + 30, p.y > -40, p.y < size.height + 10 {
                drawPin(ctx, at: p, headRadius: min(11, 6 + zoom))
            }
        }
    }

    /// A classic minimal map pin (a colored teardrop + white center) with its tip at `tip`.
    /// The default warm red marks the user's home; friends pass their own tint.
    private func drawPin(_ ctx: GraphicsContext, at tip: CGPoint, headRadius r: CGFloat,
                         color: Color = Color(red: 0.90, green: 0.26, blue: 0.31)) {
        let center = CGPoint(x: tip.x, y: tip.y - r * 2)
        var body = Path()
        body.move(to: CGPoint(x: center.x - r * 0.72, y: center.y + r * 0.30))
        body.addLine(to: CGPoint(x: center.x + r * 0.72, y: center.y + r * 0.30))
        body.addLine(to: tip)
        body.closeSubpath()
        body.addEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        ctx.drawLayer { layer in
            layer.addFilter(.shadow(color: .black.opacity(0.45), radius: 2, y: 1))
            layer.fill(body, with: .color(color))
        }
        let dotR = r * 0.42
        ctx.fill(Path(ellipseIn: CGRect(x: center.x - dotR, y: center.y - dotR, width: dotR * 2, height: dotR * 2)),
                 with: .color(.white))
    }

    private func drawLabels(_ ctx: GraphicsContext, _ size: CGSize,
                            _ project: (CLLocationCoordinate2D) -> CGPoint) {
        let anchors = CountryGeometryStore.shared.countryAnchors
        let flags = labelMode == .flags
        // Warm off-white on the dark map, slate on the light map — never pure white.
        let textColor: Color = colorScheme == .dark
            ? Color(red: 0.97, green: 0.95, blue: 0.88)
            : Color(red: 0.13, green: 0.16, blue: 0.21)
        let haloColor: Color = colorScheme == .dark ? .black.opacity(0.75) : .white.opacity(0.9)
        let fontSize = flags ? min(20, 12 + zoom) : min(13, 8 + zoom)
        // Collision-cull instead of area-cull: zoomed out, the old area threshold dropped every small
        // or clustered country (all of Europe) and kept only giants like China / Kazakhstan. Now place
        // the largest countries first (most prominent) and fill the gaps with smaller ones, skipping
        // only those that would overlap an already-placed label. Zooming in spreads the anchors apart
        // so more flags appear — proper level-of-detail without hiding whole regions.
        let minGap = flags ? fontSize * 1.25 : fontSize * 3.2
        let minGapSq = Double(minGap * minGap)
        var placed: [CGPoint] = []
        let candidates = visited
            .compactMap { iso in anchors[iso].map { (iso: iso, area: $0.area, center: $0.center) } }
            .sorted { $0.area > $1.area }
        for c in candidates {
            let label = flags ? countryFlag(c.iso) : nameCache[c.iso]
            guard let label, !label.isEmpty else { continue }
            let p = project(c.center)
            guard p.x > -60, p.x < size.width + 60, p.y > -16, p.y < size.height + 16 else { continue }
            if placed.contains(where: {
                let dx = Double($0.x - p.x), dy = Double($0.y - p.y); return dx * dx + dy * dy < minGapSq
            }) { continue }
            placed.append(p)
            let text = Text(label).font(.system(size: fontSize, weight: .semibold))
            ctx.drawLayer { layer in
                layer.addFilter(.shadow(color: haloColor, radius: flags ? 2 : 1.5))
                layer.draw(flags ? text : text.foregroundStyle(textColor), at: p)
            }
        }
    }

    /// Float state/region flags at their anchors, but only once zoomed past country level (so they
    /// never clutter the whole-world view) and only where flag art exists. Collision-culled
    /// largest-region-first, mirroring the country labels, so they spread apart as you zoom in.
    private func drawStateFlags(_ ctx: GraphicsContext, _ size: CGSize,
                                _ project: (CLLocationCoordinate2D) -> CGPoint) {
        guard zoom >= 2.5 else { return }
        let anchors = CountryGeometryStore.shared.stateAnchors
        guard !anchors.isEmpty else { return }
        let flagW = min(15, 5 + zoom)
        let minGap = flagW * 1.25
        let minGapSq = Double(minGap * minGap)
        var placed: [CGPoint] = []
        let candidates = anchors
            .compactMap { (code, a) in stateFlagImage(code).map { (img: $0, area: a.area, center: a.center) } }
            .sorted { $0.area > $1.area }
        for c in candidates {
            // Preserve the flag's aspect (the waved art is a bit taller than the raw flag); clamp loosely.
            let aspect = max(0.5, min(1.0, c.img.size.height / max(c.img.size.width, 1)))
            let w = flagW, h = flagW * aspect
            let p = project(c.center)
            guard p.x > -w, p.x < size.width + w, p.y > -h, p.y < size.height + h else { continue }
            if placed.contains(where: {
                let dx = Double($0.x - p.x), dy = Double($0.y - p.y); return dx * dx + dy * dy < minGapSq
            }) { continue }
            placed.append(p)
            // The art is pre-waved (curved edges + ripple), so just drop it in with a soft shadow so
            // it lifts off the map; no rectangular border, which would box the wavy silhouette.
            let rect = CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h)
            ctx.drawLayer { layer in
                layer.addFilter(.shadow(color: .black.opacity(0.45), radius: 1.5, y: 0.5))
                layer.draw(Image(uiImage: c.img), in: rect)
            }
        }
    }

    // MARK: Gestures

    private func baseScale(_ size: CGSize) -> CGFloat {
        // fill = cover the view by height (overflow + clip width); else fit the whole map.
        fill ? max(size.width / 360, size.height / 180) : min(size.width / 360, size.height / 180)
    }

    /// Inverse of the equirectangular projection in `draw`: a screen point -> lat/lon, with longitude
    /// wrapped into [-180, 180] (the interactive map tiles east-west). Returns nil off the poles.
    private func unproject(_ p: CGPoint, in size: CGSize) -> CLLocationCoordinate2D? {
        let s = baseScale(size) * zoom
        guard s > 0 else { return nil }
        let baseX = (size.width - 360 * s) / 2 + pan.width
        let offY = (size.height - 180 * s) / 2 + pan.height
        let lat = 90 - Double((p.y - offY) / s)
        guard lat <= 90, lat >= -90 else { return nil }
        var lon = Double((p.x - baseX) / s) - 180
        lon = (lon + 180).truncatingRemainder(dividingBy: 360)
        if lon < 0 { lon += 360 }
        lon -= 180
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    private func clampPan(_ p: CGSize, _ size: CGSize) -> CGSize {
        let s = baseScale(size) * zoom
        let maxY = max(0, (180 * s - size.height) / 2)
        let y = min(maxY, max(-maxY, p.height))
        // Interactive map: longitude wraps, so don't clamp X — just keep it bounded (mod one
        // world width) so the value can't drift to infinity over many flicks. Seamless because
        // each world width is a whole map copy. Vertical still clamps (poles have no wrap).
        if interactive {
            let worldW = 360 * s
            let x = worldW > 0 ? p.width.truncatingRemainder(dividingBy: worldW) : p.width
            return CGSize(width: x, height: y)
        }
        let maxX = max(0, (360 * s - size.width) / 2)
        return CGSize(width: min(maxX, max(-maxX, p.width)), height: y)
    }

    #if !os(tvOS)
    private func magnify(_ size: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { v in
                let newZoom = min(8, max(1, baseZoom * v.magnification))
                // Zoom about the pinch focal point (where the fingers are), not the world center:
                // keep the geographic point currently under the focal point pinned there as the
                // scale changes, adjusting pan to compensate.
                let f = v.startLocation
                let sOld = baseScale(size) * zoom
                let sNew = baseScale(size) * newZoom
                guard sOld > 0 else { zoom = newZoom; return }
                // World-unit point (0..360 lon-ish / 0..180 lat-ish) under the focal point now.
                let worldX = (f.x - (size.width - 360 * sOld) / 2 - pan.width) / sOld
                let worldY = (f.y - (size.height - 180 * sOld) / 2 - pan.height) / sOld
                let newPan = CGSize(width: f.x - (size.width - 360 * sNew) / 2 - worldX * sNew,
                                    height: f.y - (size.height - 180 * sNew) / 2 - worldY * sNew)
                zoom = newZoom
                pan = clampPan(newPan, size)
                markManipulated()
                let step = Int(newZoom.rounded())
                if step != zoomHaptic { zoomHaptic = step }   // pinch haptic (#5)
            }
            .onEnded { _ in baseZoom = zoom; basePan = pan; pan = clampPan(pan, size) }
    }
    #endif

    #if !os(tvOS)
    private func dragMap(_ size: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { v in
                momentumTask?.cancel()
                markManipulated()
                pan = clampPan(CGSize(width: basePan.width + v.translation.width,
                                      height: basePan.height + v.translation.height), size)
            }
            .onEnded { v in
                basePan = pan
                startMomentum(velocity: v.velocity, size: size)
            }
    }

    /// Stop the idle drift + tell the Atlas to show Reset the first time the user pans/zooms.
    private func markManipulated() {
        guard !manipulated else { return }
        manipulated = true
        driftTask?.cancel()
        onManipulated?()
    }

    /// Idle east-west drift, gated by the "spin" setting and only until the user touches the map.
    private func startDrift() {
        driftTask?.cancel()
        guard interactive, autoScroll, !manipulated else { return }
        driftTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                guard autoScroll, !manipulated, lastSize != .zero else { break }
                pan = clampPan(CGSize(width: pan.width - 0.35, height: pan.height), lastSize)
                basePan = pan
            }
        }
    }

    /// Reset (the Atlas Reset button): animate back to the whole-world default and resume the drift.
    private func resetView() {
        manipulated = false
        momentumTask?.cancel()
        withAnimation(.easeInOut(duration: 0.5)) {
            zoom = 1; baseZoom = 1; pan = .zero; basePan = .zero
        }
        zoomHaptic = 1
        startDrift()
    }

    /// Flick momentum: coast the pan in the fling direction, decelerating, until it slows or
    /// reaches a clamp edge (mirrors the globe's coast-after-flick feel).
    private func startMomentum(velocity: CGSize, size: CGSize) {
        momentumTask?.cancel()
        guard hypot(velocity.width, velocity.height) > 80 else { return }
        momentumTask = Task { @MainActor in
            var vx = velocity.width, vy = velocity.height
            while !Task.isCancelled && hypot(vx, vy) > 24 {
                let next = clampPan(CGSize(width: pan.width + vx / 60, height: pan.height + vy / 60), size)
                if next == pan { break }   // hit a clamp edge
                pan = next; basePan = next
                vx *= 0.93; vy *= 0.93
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
    #endif
}
