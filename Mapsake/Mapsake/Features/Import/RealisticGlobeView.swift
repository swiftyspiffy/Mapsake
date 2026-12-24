//
//  RealisticGlobeView.swift
//  Mapsake
//
//  A photorealistic, pannable Earth (SceneKit) for the import screen, with
//  discovered countries glowing (emission overlay) as they're found.
//  Earth texture: Solar System Scope (CC BY 4.0).
//

import SwiftUI
import SceneKit

struct RealisticGlobeView: UIViewRepresentable {
    var highlighted: Set<String> = []
    var accent: UIColor = .orange
    /// Per-country colors for the combined lens (precedence already collapsed). Overrides `accent`.
    var colors: [String: UIColor]? = nil
    /// The user's globe theme, so place stories + import match the rest of the app. Satellite (the
    /// photoreal daymap) is the default this view was originally built around.
    var theme: GlobeTheme = .satellite
    /// Seconds for one full rotation. The passport reel card passes the reel's own speed so the live
    /// card and the shared video spin alike.
    var rotationDuration: Double = 40
    /// Allow the user to drag/spin the globe. Off for a passport card so it can't fight the pager swipe.
    var interactive: Bool = true
    /// Rim-glow (atmosphere) color, personalizable in Settings → Globe.
    var atmosphereColor: Color = Color(red: 0.35, green: 0.55, blue: 0.95)
    /// Marked-country emission intensity (how strongly visited places glow), personalizable in Settings.
    var glowIntensity: Double = 0.9
    var maplightOrigins: [MaplightOrigin] = []
    var maplightRadius: MaplightRadius? = nil
    /// The import globe displays useful completed batches while newer discoveries are rendering.
    /// Other globe surfaces retain exact latest-request matching and their full-size textures.
    var progressiveHighlights = false
    /// Explicit camera controls for focus-driven surfaces. Nil preserves touch camera behavior.
    var remoteRotation: SIMD2<Float>? = nil
    var remoteDistance: Float = 3.4
    var remoteSelection = 0
    var remoteReset = 0
    var onSelectCountry: ((String) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }
    /// `isRendering`/`pendingRender` serialize texture renders latest-wins: during an import the
    /// country-reveal can change `sig` faster than a 4096x2048 render finishes, and dispatching one
    /// render per change pegged every core and spiked memory (N concurrent full-globe rasters).
    final class Coordinator {
        var lastSig = ""
        var isRendering = false
        var pendingRender: (() -> Void)?
        var requestedCountries: Set<String>?
        var requestedTheme: GlobeTheme = .satellite
        var appliedCountries: Set<String> = []
        var lastRemoteSelection = 0
        var lastRemoteReset = 0
        var lastRemoteDistance: Float = 3.4

        // Like ImportModel, this value-only coordinator must not synthesize the back-deployed
        // MainActor deinitializer that crashes optimized iOS 26 simulator/runtime teardown.
        nonisolated deinit {}

        func acceptsProgressiveRender(countries: Set<String>, theme: GlobeTheme) -> Bool {
            guard let requestedCountries, theme == requestedTheme else { return false }
            return appliedCountries.isSubset(of: countries) && countries.isSubset(of: requestedCountries)
        }
    }

    /// The most recent rendered texture pair, keyed by signature. Re-creating this view with an
    /// unchanged signature (tvOS ambient mode enter/exit, the passport card scrolling back on
    /// screen, a lens flipped away and back) applies instantly instead of re-rasterizing two
    /// 4096x2048 textures. ONE entry only (a pair is tens of MB); released on memory warnings.
    nonisolated(unsafe) private static var lastTextures: (sig: String, tex: GlobeTextureRenderer.Textures)?
    nonisolated(unsafe) private static let textureMemoLock = NSLock()

    nonisolated static func releaseTextureMemo() {
        textureMemoLock.lock(); lastTextures = nil; textureMemoLock.unlock()
    }

    private var colorByCountry: [String: UIColor] {
        colors ?? Dictionary(uniqueKeysWithValues: highlighted.map { ($0, accent) })
    }

    /// Signature of the current fills + theme, so updateUIView only rebuilds the (expensive) textures
    /// when something visible actually changes.
    private var sig: String {
        if let maplightRadius {
            return "m:\(maplightRadius.rawValue):"
                + maplightOrigins.map(\.geohash).sorted().joined(separator: ",")
        }
        // Color values belong in the key: data layers can recolor an unchanged set of countries.
        let fills = colorByCountry.sorted { $0.key < $1.key }.map { code, color in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: &a)
            return "\(code):\(r),\(g),\(b),\(a)"
        }.joined(separator: ";")
        return fills + "|t:" + theme.rawValue + (progressiveHighlights ? "|import" : "")
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = interactive    // pannable / spinnable (off for a card)
        view.preferredFramesPerSecond = AppEnergyPolicy.sceneFramesPerSecond(
            thermal: ProcessInfo.processInfo.thermalState,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)

        let scene = SCNScene()
        let sphere = SCNSphere(radius: 1)
        sphere.segmentCount = 140
        let material = sphere.firstMaterial!
        // Show an INSTANT placeholder (the real daymap for satellite, a solid ocean otherwise), then
        // rasterize the marked-country textures OFF the main thread and swap them in when ready. Building
        // the two 4096x2048 textures takes ~1.5s; doing it inline here froze the UI for that long every
        // time this globe (the passport card / import globe) appeared.
        material.diffuse.contents = placeholderDiffuse()
        material.diffuse.mipFilter = .linear
        material.emission.contents = UIColor.black
        material.emission.intensity = CGFloat(glowIntensity)
        material.specular.contents = UIColor(white: 0.18, alpha: 1)
        material.lightingModel = .blinn

        let globe = SCNNode(geometry: sphere)
        globe.name = "globe"
        globe.eulerAngles = SCNVector3(0.15, 0, 0)
        if rotationDuration > 0, remoteRotation == nil {
            globe.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: rotationDuration)), forKey: "rotation")
        }
        scene.rootNode.addChildNode(globe)

        let halo = SCNSphere(radius: 1.04)
        halo.segmentCount = 96
        let haloMat = halo.firstMaterial!
        haloMat.diffuse.contents = UIColor.clear
        haloMat.emission.contents = UIColor(atmosphereColor).withAlphaComponent(0.16)
        haloMat.lightingModel = .constant
        haloMat.isDoubleSided = true
        let haloNode = SCNNode(geometry: halo)
        haloNode.name = "halo"
        scene.rootNode.addChildNode(haloNode)

        let camera = SCNNode()
        camera.name = "camera"
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 38
        camera.position = SCNVector3(0, 0, remoteDistance)
        scene.rootNode.addChildNode(camera)

        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 1050
        sun.position = SCNVector3(6, 3, 6)
        sun.look(at: SCNVector3Zero)
        scene.rootNode.addChildNode(sun)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 420
        ambient.light?.color = UIColor(white: 0.75, alpha: 1)
        scene.rootNode.addChildNode(ambient)

        view.scene = scene
        context.coordinator.lastRemoteSelection = remoteSelection
        context.coordinator.lastRemoteReset = remoteReset
        context.coordinator.lastRemoteDistance = remoteDistance
        context.coordinator.lastSig = sig
        context.coordinator.requestedCountries = progressiveHighlights ? highlighted : nil
        context.coordinator.requestedTheme = theme
        renderTextures(sig: sig, into: material, coordinator: context.coordinator)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        view.preferredFramesPerSecond = AppEnergyPolicy.sceneFramesPerSecond(
            thermal: ProcessInfo.processInfo.thermalState,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        // Keep the personalizable atmosphere + glow in sync without a full texture rebuild.
        let globeNode = view.scene?.rootNode.childNode(withName: "globe", recursively: false)
        if remoteReset != context.coordinator.lastRemoteReset {
            context.coordinator.lastRemoteReset = remoteReset
            globeNode?.removeAction(forKey: "rotation")
            globeNode?.eulerAngles = SCNVector3(0.15, 0, 0)
        }
        if remoteDistance != context.coordinator.lastRemoteDistance {
            view.scene?.rootNode.childNode(withName: "camera", recursively: false)?.position.z = remoteDistance
            context.coordinator.lastRemoteDistance = remoteDistance
        }
        if let remoteRotation {
            globeNode?.removeAction(forKey: "rotation")
            globeNode?.eulerAngles = SCNVector3(remoteRotation.x, remoteRotation.y, 0)
            view.scene?.rootNode.childNode(withName: "camera", recursively: false)?.position.z = remoteDistance
        } else if rotationDuration <= 0 {
            globeNode?.removeAction(forKey: "rotation")
        } else if globeNode?.action(forKey: "rotation") == nil {
            globeNode?.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: rotationDuration)), forKey: "rotation")
        }
        if remoteSelection != context.coordinator.lastRemoteSelection {
            context.coordinator.lastRemoteSelection = remoteSelection
            if let globeNode, let hit = view.hitTest(CGPoint(x: view.bounds.midX, y: view.bounds.midY),
                options: [.rootNode: globeNode, .searchMode: SCNHitTestSearchMode.closest.rawValue]).first {
                // Same calibrated sphere coordinates as the shared touch globe.
                let point = hit.localCoordinates
                let length = sqrt(point.x * point.x + point.y * point.y + point.z * point.z)
                if length > 0.01 {
                    let lat = asin(Double(max(-1, min(1, point.y / length)))) * 180 / .pi
                    let lon = atan2(Double(point.x), Double(point.z)) * 180 / .pi
                    if let iso = CountryGeometryStore.shared.countryISO2Containing(lat: lat, lon: lon) {
                        DispatchQueue.main.async { onSelectCountry?(iso) }
                    }
                }
            }
        }
        globeNode?.geometry?.firstMaterial?.emission.intensity = CGFloat(glowIntensity)
        view.scene?.rootNode.childNode(withName: "halo", recursively: false)?
            .geometry?.firstMaterial?.emission.contents = UIColor(atmosphereColor).withAlphaComponent(0.16)

        guard sig != context.coordinator.lastSig else { return }
        context.coordinator.lastSig = sig
        context.coordinator.requestedCountries = progressiveHighlights ? highlighted : nil
        context.coordinator.requestedTheme = theme
        if let material = globeNode?.geometry?.firstMaterial {
            renderTextures(sig: sig, into: material, coordinator: context.coordinator)
        }
    }

    /// Rasterize the marked-country textures off the main thread, then apply them on the main thread,
    /// but only if `sig` is still the latest requested (a newer fills/theme change supersedes this one).
    private func renderTextures(sig: String, into material: SCNMaterial, coordinator: Coordinator) {
        // Instant path: an unchanged signature reuses the last rendered pair (no rasterization).
        Self.textureMemoLock.lock()
        let memo = Self.lastTextures
        Self.textureMemoLock.unlock()
        if let memo, memo.sig == sig {
            material.diffuse.contents = memo.tex.diffuse
            material.emission.contents = memo.tex.emission
            material.name = sig
            coordinator.appliedCountries = highlighted
            return
        }
        // Latest-wins serialization: at most ONE render in flight; a request arriving mid-render is
        // queued (replacing any earlier queued one) and dispatched when the current render lands.
        guard !coordinator.isRendering else {
            coordinator.pendingRender = { renderTextures(sig: sig, into: material, coordinator: coordinator) }
            return
        }
        coordinator.isRendering = true
        CountryGeometryStore.shared.loadIfNeeded()   // load on main (no-op once loaded); rings are then read-only
        let fills = colorByCountry
        let theme = self.theme
        let maplightOrigins = self.maplightOrigins
        let maplightRadius = self.maplightRadius
        let highlighted = self.highlighted
        let progressive = progressiveHighlights
        DispatchQueue.global(qos: .userInitiated).async {
            let tex = maplightRadius.map {
                GlobeTextureRenderer.maplightTextures(origins: maplightOrigins, radius: $0)
            } ?? GlobeTextureRenderer.themedTextures(
                colorByCountry: fills, theme: theme, isDark: true,
                size: progressive ? CGSize(width: 2048, height: 1024) : CGSize(width: 4096, height: 2048))
            DispatchQueue.main.async {
                coordinator.isRendering = false
                Self.textureMemoLock.lock()
                Self.lastTextures = (sig, tex)
                Self.textureMemoLock.unlock()
                if coordinator.lastSig == sig || (progressive && coordinator.acceptsProgressiveRender(countries: highlighted, theme: theme)) {
                    material.diffuse.contents = tex.diffuse
                    material.emission.contents = tex.emission
                    material.name = sig
                    coordinator.appliedCountries = highlighted
                }
                if let next = coordinator.pendingRender {
                    coordinator.pendingRender = nil
                    next()
                }
            }
        }
    }

    /// Instant stand-in shown while the real textures rasterize off the main thread: a solid ocean.
    /// (Using the full 4096x2048 daymap here forced an 8MP JPEG decode + texture upload on the main
    /// thread — a ~1s hitch when this globe appeared. The real diffuse, daymap included, arrives from
    /// the off-main render a moment later.)
    private func placeholderDiffuse() -> Any {
        let palette: GlobeTextureRenderer.Palette = theme == .cinematic ? .dark : .realistic
        return palette.ocean
    }
}
