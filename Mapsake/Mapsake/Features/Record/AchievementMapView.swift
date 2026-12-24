//
//  AchievementMapView.swift
//  Mapsake
//
//  A small, non-interactive 2D map for an achievement's detail card. It auto-crops to the
//  full continents the achievement's countries span (so an all-Europe achievement shows
//  Europe, a Europe+Americas one shows both) — whole continents, never sliced mid-landmass —
//  fills the ones you've reached in the accent color, and draws a soft glowing outline around
//  the ones still missing.
//

import SwiftUI
import CoreLocation

struct AchievementMapView: View {
    let required: Set<String>     // the achievement's countries (empty for count milestones)
    let visited: Set<String>      // which of them you've reached
    /// Optional map-only framing for coordinate/geography achievements. Unlike `required`, this
    /// does not draw unvisited countries as missing checklist items.
    var focus: Set<String>? = nil
    let accent: Color
    /// The user's map theme, so the achievement map matches the globe + atlas. Defaults to satellite.
    var theme: GlobeTheme = .satellite
    @State private var loaded = false

    private var isSatellite: Bool { theme == .satellite }
    private var themeOcean: Color { Color(uiColor: theme.palette(isDark: true).ocean) }
    private var contextLand: Color {
        theme == .satellite ? .clear : Color(uiColor: theme.palette(isDark: true).land)
    }

    var body: some View {
        Canvas { ctx, size in
            _ = loaded   // redraw once geometry finishes loading
            draw(ctx, size)
        }
        .background(themeOcean)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .task {
            CountryGeometryStore.shared.loadIfNeeded()
            CountryGeometryStore.shared.loadAnchorsIfNeeded()
            loaded = true
        }
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let store = CountryGeometryStore.shared
        let renderFocus = focus ?? (required.isEmpty ? visited : required)
        guard !renderFocus.isEmpty else { return }

        // Frame the focus countries. Use each country's bounding box, but for one that crosses the
        // antimeridian (longitude span > 180°, e.g. the US with its Aleutian islands, Russia, Fiji)
        // fall back to its anchor longitude, so a few stray islands don't blow the window out to the
        // whole globe and leave the real members as invisible specks.
        var minLat = 90.0, maxLat = -90.0, minLon = 180.0, maxLon = -180.0
        for iso in renderFocus {
            guard let b = store.countryBounds[iso] else { continue }
            minLat = min(minLat, b.minLat); maxLat = max(maxLat, b.maxLat)
            if b.maxLon - b.minLon <= 180 {
                minLon = min(minLon, b.minLon); maxLon = max(maxLon, b.maxLon)
            } else if let lon = store.countryAnchors[iso]?.center.longitude {
                minLon = min(minLon, lon); maxLon = max(maxLon, lon)
            }
        }
        guard maxLat > minLat, maxLon > minLon else { return }
        let padLat = (maxLat - minLat) * 0.12 + 2, padLon = (maxLon - minLon) * 0.12 + 2
        minLat -= padLat; maxLat += padLat; minLon -= padLon; maxLon += padLon
        let spanLat = maxLat - minLat, spanLon = maxLon - minLon
        let scale = min(size.width / spanLon, size.height / spanLat)
        let offX = (size.width - spanLon * scale) / 2
        let offY = (size.height - spanLat * scale) / 2
        func project(_ c: CLLocationCoordinate2D) -> CGPoint {
            CGPoint(x: offX + (c.longitude - minLon) * scale, y: offY + (maxLat - c.latitude) * scale)
        }
        func path(_ iso: String) -> Path {
            var p = Path()
            for ring in store.rings(for: iso) {
                guard let first = ring.first else { continue }
                p.move(to: project(first))
                for c in ring.dropFirst() { p.addLine(to: project(c)) }
                p.closeSubpath()
            }
            return p
        }

        // 0) Satellite theme: paint the real Earth (positioned so the focus region aligns), clipped
        //    to the card. Other themes use a flat ocean + context-land fills below.
        if isSatellite, let earth = GlobeTextureRenderer.earthDaymap {
            let worldOrigin = project(CLLocationCoordinate2D(latitude: 90, longitude: -180))
            ctx.draw(Image(uiImage: earth), in: CGRect(origin: worldOrigin, size: CGSize(width: 360 * scale, height: 180 * scale)))
        }
        // 1) Context land for nearby countries, in the theme's land color. Only draw a country whose
        //    WHOLE geometry fits inside the window, so the crop edge never slices a continent in half.
        if !isSatellite {
            for (iso, b) in store.countryBounds where !renderFocus.contains(iso) {
                guard b.minLat >= minLat, b.maxLat <= maxLat, b.minLon >= minLon, b.maxLon <= maxLon else { continue }
                ctx.fill(path(iso), with: .color(contextLand))
            }
        }
        // 2) Missing required countries: faint fill + a glowing outline.
        for iso in required.subtracting(visited) {
            let p = path(iso)
            ctx.fill(p, with: .color(accent.opacity(0.10)))
            var glow = ctx
            glow.addFilter(.shadow(color: accent, radius: 5))
            glow.stroke(p, with: .color(accent.opacity(0.9)), lineWidth: 1.5)
        }
        // 3) Reached countries: solid accent.
        for iso in (required.isEmpty ? visited : required.intersection(visited)) {
            ctx.fill(path(iso), with: .color(accent))
        }
        // 4) Guaranteed-visible marker for any member too small to read at this scale (e.g. a single
        //    European port country between the US and China). Without it, members of globe-spanning
        //    achievements render as invisible specks. Solid dot = reached, glowing ring = still
        //    missing. Count-only milestones have no explicit focus and skip these markers.
        if focus != nil || !required.isEmpty {
            for iso in renderFocus {
                guard let b = store.countryBounds[iso], let center = store.countryAnchors[iso]?.center else { continue }
                let onScreen = min((b.maxLon - b.minLon) * scale, (b.maxLat - b.minLat) * scale)
                guard onScreen < 14 else { continue }   // already big enough to read as a shape
                let pt = project(center)
                let dot = CGRect(x: pt.x - 4, y: pt.y - 4, width: 8, height: 8)
                if visited.contains(iso) {
                    ctx.fill(Path(ellipseIn: dot), with: .color(accent))
                    ctx.stroke(Path(ellipseIn: dot), with: .color(.white.opacity(0.85)), lineWidth: 1)
                } else if required.contains(iso) {
                    var glow = ctx
                    glow.addFilter(.shadow(color: accent, radius: 4))
                    glow.stroke(Path(ellipseIn: dot), with: .color(accent.opacity(0.95)), lineWidth: 2)
                }
            }
        }
    }
}
