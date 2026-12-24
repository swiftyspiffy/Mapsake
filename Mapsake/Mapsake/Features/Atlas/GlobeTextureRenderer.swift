//
//  GlobeTextureRenderer.swift
//  Mapsake
//
//  Rasterizes the bundled country polygons into equirectangular textures for the
//  3D globe: a diffuse map (dark ocean + dim land, visited countries in the lens
//  accent) and an emission map (black except visited countries) so visited places
//  glow while the rest is shaded by scene lighting.
//

import UIKit
import CoreLocation
import OSLog

enum GlobeTextureRenderer {
    struct Textures {
        let diffuse: UIImage
        let emission: UIImage
    }

    /// Ocean/land/border colors for the globe surface, per appearance.
    struct Palette {
        let ocean: UIColor
        let land: UIColor
        let border: UIColor
        let markedBorder: UIColor
        var isLight = false

        static let dark = Palette(
            ocean: UIColor(red: 0.04, green: 0.08, blue: 0.16, alpha: 1),
            land: UIColor(red: 0.22, green: 0.29, blue: 0.34, alpha: 1),
            border: UIColor(red: 0.44, green: 0.52, blue: 0.58, alpha: 0.6),
            markedBorder: UIColor(white: 1, alpha: 0.5))

        static let light = Palette(
            ocean: UIColor(red: 0.78, green: 0.86, blue: 0.94, alpha: 1),
            land: UIColor(red: 0.85, green: 0.88, blue: 0.91, alpha: 1),
            border: UIColor(red: 0.52, green: 0.58, blue: 0.64, alpha: 0.7),
            markedBorder: UIColor(white: 0.15, alpha: 0.35),
            isLight: true)

        // Natural-color "realistic" theme: deep ocean blue + earthy green land, so visited countries
        // (drawn in the lens accent on top) still pop. Used in both appearances.
        static let realistic = Palette(
            ocean: UIColor(red: 0.09, green: 0.25, blue: 0.44, alpha: 1),
            land: UIColor(red: 0.25, green: 0.37, blue: 0.26, alpha: 1),
            border: UIColor(red: 0.15, green: 0.25, blue: 0.17, alpha: 0.55),
            markedBorder: UIColor(white: 1, alpha: 0.55))

        // Near-black Earth where the user's marked countries glow like city lights (the emission
        // layer over marked countries does the glowing).
        static let nightLights = Palette(
            ocean: UIColor(red: 0.01, green: 0.02, blue: 0.06, alpha: 1),
            land: UIColor(red: 0.05, green: 0.06, blue: 0.10, alpha: 1),
            border: UIColor(red: 0.20, green: 0.22, blue: 0.30, alpha: 0.5),
            markedBorder: UIColor(red: 1.0, green: 0.82, blue: 0.40, alpha: 0.85))

        // Earthy "terrain" recolor: muted sea + tan/green land + brown borders.
        static let terrain = Palette(
            ocean: UIColor(red: 0.16, green: 0.33, blue: 0.45, alpha: 1),
            land: UIColor(red: 0.46, green: 0.43, blue: 0.29, alpha: 1),
            border: UIColor(red: 0.30, green: 0.26, blue: 0.16, alpha: 0.55),
            markedBorder: UIColor(white: 1, alpha: 0.55))

        // Technical-drawing blueprint: deep navy with cyan outlines.
        static let blueprint = Palette(
            ocean: UIColor(red: 0.04, green: 0.10, blue: 0.24, alpha: 1),
            land: UIColor(red: 0.07, green: 0.16, blue: 0.34, alpha: 1),
            border: UIColor(red: 0.40, green: 0.75, blue: 0.95, alpha: 0.7),
            markedBorder: UIColor(red: 0.55, green: 0.90, blue: 1.0, alpha: 0.9))

        // Vintage parchment map: cream sea, tan land, sepia borders (a light theme).
        static let parchment = Palette(
            ocean: UIColor(red: 0.86, green: 0.80, blue: 0.66, alpha: 1),
            land: UIColor(red: 0.93, green: 0.88, blue: 0.74, alpha: 1),
            border: UIColor(red: 0.45, green: 0.35, blue: 0.22, alpha: 0.6),
            markedBorder: UIColor(red: 0.40, green: 0.28, blue: 0.16, alpha: 0.5),
            isLight: true)

        // Retro neon vaporwave: purple seas, magenta land, teal/pink outlines.
        static let vaporwave = Palette(
            ocean: UIColor(red: 0.16, green: 0.06, blue: 0.30, alpha: 1),
            land: UIColor(red: 0.40, green: 0.14, blue: 0.50, alpha: 1),
            border: UIColor(red: 0.20, green: 0.85, blue: 0.85, alpha: 0.6),
            markedBorder: UIColor(red: 0.95, green: 0.45, blue: 0.85, alpha: 0.85))
    }

    /// The bundled photoreal Earth daymap (equirectangular), used by the `satellite` theme. nil in
    /// targets that don't bundle it (e.g. the App Clip), where satellite falls back to procedural.
    /// `preparingForDisplay()` forces the 8MP JPEG decode up front so later uses (assigning it to a
    /// SceneKit material, drawing it in a canvas) are a cheap GPU upload, not a main-thread decode.
    /// Warm this OFF the main thread at launch (RootView) so that first decode never blocks the UI.
    /// Lock-guarded cache (not a static let): the decoded 8MP daymap is ~33MB resident, so it can
    /// be RELEASED under memory pressure (see `releaseEarthDaymapCache`, wired to the app's
    /// memory-warning handler) and re-decoded on the next use. Thread-safe; UIImage is immutable.
    nonisolated(unsafe) private static var daymapCache: UIImage??
    nonisolated(unsafe) private static let daymapLock = NSLock()

    static var earthDaymap: UIImage? {
        daymapLock.lock()
        if let cached = daymapCache { daymapLock.unlock(); return cached }
        daymapLock.unlock()
        let img: UIImage?
        if let url = Bundle.main.url(forResource: "earth_daymap", withExtension: "jpg"),
           let data = try? Data(contentsOf: url) { img = UIImage(data: data) }
        else { img = UIImage(named: "earth_daymap") }
        let prepared = img?.preparingForDisplay() ?? img
        daymapLock.lock(); daymapCache = .some(prepared); daymapLock.unlock()
        return prepared
    }

    /// Drop the decoded daymap (re-decoded lazily on next use). Called on memory warnings.
    nonisolated static func releaseEarthDaymapCache() {
        daymapLock.lock(); daymapCache = nil; daymapLock.unlock()
        Log.atlas.debug("Earth daymap cache released (memory pressure)")
    }

    /// Textures for a globe theme, so every globe surface (Atlas, a friend's map, the passport reel,
    /// place stories) renders the user's chosen style consistently.
    // (See GlobeTheme.palette(isDark:) below for the flat-map / achievement-map color mapping.) Cinematic + Realistic are pure
    /// procedural palettes; Satellite keeps the same procedural glow (emission) over visited countries
    /// but swaps the diffuse for the real daymap.
    static func themedTextures(
        colorByCountry: [String: UIColor],
        colorByState: [String: UIColor] = [:],
        theme: GlobeTheme,
        isDark: Bool,
        size: CGSize = CGSize(width: 4096, height: 2048)
    ) -> Textures {
        switch theme {
        case .cinematic:
            return render(colorByCountry: colorByCountry, colorByState: colorByState, palette: isDark ? .dark : .light, size: size)
        case .realistic:
            return render(colorByCountry: colorByCountry, colorByState: colorByState, palette: .realistic, size: size)
        case .satellite:
            // With the daymap available, only the emission layer is needed: rendering the full
            // procedural diffuse just to discard it doubled every satellite texture build.
            if let daymap = earthDaymap {
                let emission = render(colorByCountry: colorByCountry, colorByState: colorByState,
                                      palette: .realistic, size: size, diffuseNeeded: false).emission
                return Textures(diffuse: daymap, emission: emission)
            }
            return render(colorByCountry: colorByCountry, colorByState: colorByState, palette: .realistic, size: size)
        case .nightLights:
            return render(colorByCountry: colorByCountry, colorByState: colorByState, palette: .nightLights, size: size)
        case .terrain:
            return render(colorByCountry: colorByCountry, colorByState: colorByState, palette: .terrain, size: size)
        case .blueprint:
            return render(colorByCountry: colorByCountry, colorByState: colorByState, palette: .blueprint, size: size)
        case .parchment:
            return render(colorByCountry: colorByCountry, colorByState: colorByState, palette: .parchment, size: size)
        case .vaporwave:
            return render(colorByCountry: colorByCountry, colorByState: colorByState, palette: .vaporwave, size: size)
        case .custom:
            return render(colorByCountry: colorByCountry, colorByState: colorByState, palette: customPalette, size: size)
        }
    }

    /// Maplight-specific dark globe. Warm radial emission is based only on quantized origins; the
    /// underlying diffuse remains a readable, subdued Earth.
    static func maplightTextures(
        origins: [MaplightOrigin], radius: MaplightRadius,
        size: CGSize = CGSize(width: 4096, height: 2048)
    ) -> Textures {
        let base = render(colorByCountry: [:], palette: .nightLights, size: size)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let emission = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            context.setFillColor(UIColor.black.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            for origin in origins {
                let coordinate = origin.coordinate
                let centerX = (coordinate.longitude + 180) / 360 * size.width
                let centerY = (90 - coordinate.latitude) / 180 * size.height
                let latitudeRadius = radius.kilometers / 111.2 / 180 * size.height
                let longitudeRadius = min(
                    size.width / 2,
                    radius.kilometers / max(8, 111.2 * cos(coordinate.latitude * .pi / 180))
                        / 360 * size.width)
                for shift in [-size.width, 0, size.width] {
                    let center = CGPoint(x: centerX + shift, y: centerY)
                    let rect = CGRect(
                        x: center.x - longitudeRadius, y: center.y - latitudeRadius,
                        width: longitudeRadius * 2, height: latitudeRadius * 2)
                    context.saveGState()
                    context.translateBy(x: rect.minX, y: rect.minY)
                    context.scaleBy(x: max(rect.width, 0.1), y: max(rect.height, 0.1))
                    if let gradient = CGGradient(
                        colorsSpace: CGColorSpaceCreateDeviceRGB(),
                        colors: [
                            UIColor(red: 1, green: 0.80, blue: 0.34, alpha: 1).cgColor,
                            UIColor(red: 1, green: 0.45, blue: 0.12, alpha: 0).cgColor
                        ] as CFArray,
                        locations: [0, 1]) {
                        context.drawRadialGradient(
                            gradient, startCenter: CGPoint(x: 0.5, y: 0.5), startRadius: 0,
                            endCenter: CGPoint(x: 0.5, y: 0.5), endRadius: 0.5,
                            options: [])
                    }
                    context.restoreGState()
                }
            }
        }
        return Textures(diffuse: base.diffuse, emission: emission)
    }

    /// The user's custom-theme palette, kept in sync by `AppState.globeThemeOverride` (set at launch
    /// + whenever the editor changes it). A value type assigned wholesale, read on render.
    nonisolated(unsafe) static var customPalette: Palette = .realistic

    /// Single-lens convenience: every visited country in one accent color.
    static func render(
        visited: Set<String>,
        accent: UIColor,
        palette: Palette = .dark,
        size: CGSize = CGSize(width: 4096, height: 2048)
    ) -> Textures {
        var map: [String: UIColor] = [:]
        for iso in visited { map[iso] = accent }
        return render(colorByCountry: map, palette: palette, size: size)
    }

    /// General: each marked country drawn in its own color (used by the combined lens,
    /// where lived / visited / next get different colors). Unmarked countries are land.
    /// Marked states (admin-1) in `colorByState` are filled on top of their country.
    static func render(
        colorByCountry: [String: UIColor],
        colorByState: [String: UIColor] = [:],
        palette: Palette = .dark,
        size: CGSize = CGSize(width: 4096, height: 2048),
        diffuseNeeded: Bool = true
    ) -> Textures {
        let store = CountryGeometryStore.shared
        store.loadIfNeeded()
        // Draw from the store's CACHED simplified rings: at this texture resolution (~10km/px)
        // the 2km simplification is invisible, and it cuts the drawn point count to ~38%.
        let isoList = store.ringsByISO2.keys.sorted()
        var rings: [String: [[CLLocationCoordinate2D]]] = [:]
        rings.reserveCapacity(isoList.count)
        for iso in isoList { rings[iso] = store.overlayRings(iso2: iso) }
        var stateRings: [String: [[CLLocationCoordinate2D]]] = [:]
        if !colorByState.isEmpty {
            store.loadStatesIfNeeded()
            for code in colorByState.keys { stateRings[code] = store.overlayStateRings(code: code) }
        }

        let ocean = palette.ocean
        let land = palette.land
        let border = palette.border
        let markedBorder = palette.markedBorder
        // Keep border thickness visually constant regardless of texture resolution.
        let lineScale = size.width / 2048

        func fill(_ ring: [CLLocationCoordinate2D], _ cg: CGContext, _ color: UIColor, stroke: UIColor?, width: CGFloat) {
            let path = CGMutablePath()
            for (i, coord) in ring.enumerated() {
                let x = (coord.longitude + 180) / 360 * size.width
                let y = (90 - coord.latitude) / 180 * size.height
                if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
            path.closeSubpath()
            cg.addPath(path); cg.setFillColor(color.cgColor); cg.fillPath()
            if let stroke { cg.addPath(path); cg.setStrokeColor(stroke.cgColor); cg.setLineWidth(width); cg.strokePath() }
        }

        func draw(emissionOnly: Bool) -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            // Keep an alpha channel (RGBA8). Opaque images become RGB CGImages, which
            // Metal can't represent — SceneKit then aborts on texture validation.
            format.opaque = false
            return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
                let cg = ctx.cgContext
                cg.setFillColor((emissionOnly ? UIColor.black : ocean).cgColor)
                cg.fill(CGRect(origin: .zero, size: size))
                cg.setLineJoin(.round)

                for (iso2, polygons) in rings {
                    let markColor = colorByCountry[iso2]
                    if emissionOnly && markColor == nil { continue }
                    for ring in polygons where ring.count > 2 {
                        fill(ring, cg, markColor ?? land,
                             stroke: emissionOnly ? nil : (markColor != nil ? markedBorder : border),
                             width: (markColor != nil ? 2.2 : 1.2) * lineScale)
                    }
                }
                // Marked states on top of their (possibly unmarked) country.
                for (code, color) in colorByState {
                    for ring in stateRings[code, default: []] where ring.count > 2 {
                        fill(ring, cg, color, stroke: emissionOnly ? nil : markedBorder, width: 1.4 * lineScale)
                    }
                }
                // Note: country labels are NOT baked here. Equirectangular baking curves
                // and smears text near the poles; the globe renders labels as camera-facing
                // billboard nodes (see GlobeView) instead.
            }
        }

        return Log.measure("globe.texture.render") {
            let emission = draw(emissionOnly: true)
            // `diffuseNeeded: false` (satellite over the daymap): skip the procedural diffuse
            // entirely; the caller substitutes the daymap. The emission stands in structurally.
            let diffuse = diffuseNeeded ? draw(emissionOnly: false) : emission
            return Textures(diffuse: diffuse, emission: emission)
        }
    }

    /// A black emission texture with each country filled in its own colour (the combined lens, where
    /// precedence already collapsed each country to one colour). Same projection as the single-colour
    /// variant below.
    static func highlightTexture(
        colorByCountry: [String: UIColor],
        size: CGSize = CGSize(width: 4096, height: 2048)
    ) -> UIImage {
        let store = CountryGeometryStore.shared
        store.loadIfNeeded()
        var rings: [String: [[CLLocationCoordinate2D]]] = [:]
        for iso in colorByCountry.keys { rings[iso] = store.overlayRings(iso2: iso) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            cg.setFillColor(UIColor.black.cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
            for (iso2, color) in colorByCountry {
                cg.setFillColor(color.cgColor)
                for ring in rings[iso2, default: []] where ring.count > 2 {
                    let path = CGMutablePath()
                    for (i, c) in ring.enumerated() {
                        let x = (c.longitude + 180) / 360 * size.width
                        let y = (90 - c.latitude) / 180 * size.height
                        if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    path.closeSubpath()
                    cg.addPath(path)
                    cg.fillPath()
                }
            }
        }
    }

    /// A black texture with the given countries filled in `accent` — used as an
    /// emission overlay so discovered countries glow on the realistic import globe.
    static func highlightTexture(
        countries: Set<String>,
        accent: UIColor,
        size: CGSize = CGSize(width: 4096, height: 2048)
    ) -> UIImage {
        let store = CountryGeometryStore.shared
        store.loadIfNeeded()
        var rings: [String: [[CLLocationCoordinate2D]]] = [:]
        for iso in countries { rings[iso] = store.overlayRings(iso2: iso) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            cg.setFillColor(UIColor.black.cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
            cg.setFillColor(accent.cgColor)
            for iso2 in countries {
                for ring in rings[iso2, default: []] where ring.count > 2 {
                    let path = CGMutablePath()
                    for (i, c) in ring.enumerated() {
                        let x = (c.longitude + 180) / 360 * size.width
                        let y = (90 - c.latitude) / 180 * size.height
                        if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    path.closeSubpath()
                    cg.addPath(path)
                    cg.fillPath()
                }
            }
        }
    }
}

extension GlobeTheme {
    /// The procedural ocean/land/border palette for this theme, for the flat 2D map + achievement
    /// map (the SceneKit globe goes through `themedTextures`). Satellite reuses the realistic tints
    /// for any flat fallback; cinematic follows the dark/light appearance.
    func palette(isDark: Bool) -> GlobeTextureRenderer.Palette {
        switch self {
        case .cinematic: return isDark ? .dark : .light
        case .realistic, .satellite: return .realistic
        case .nightLights: return .nightLights
        case .terrain: return .terrain
        case .blueprint: return .blueprint
        case .parchment: return .parchment
        case .vaporwave: return .vaporwave
        case .custom: return GlobeTextureRenderer.customPalette
        }
    }
}
