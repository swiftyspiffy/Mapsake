//
//  GlobeView.swift
//  Mapsake
//
//  A cinematic 3D globe (SceneKit): a textured sphere with glowing marked
//  countries that gently auto-rotates until you touch it, then drag to spin and
//  pinch to zoom. The Atlas centerpiece.
//

import SwiftUI
import SceneKit
import simd
import CoreLocation
import UIKit
import OSLog

/// A country label to float on the globe: either a name or a flag emoji, anchored at
/// the country centroid. Rendered as a camera-facing billboard node (not baked into
/// the equirectangular texture, which would distort it near the poles).
struct GlobeLabel {
    let id: String                          // iso2, or a region id like "US.CA" for state flags
    let coordinate: CLLocationCoordinate2D  // country / region centroid
    let text: String                        // country name or flag emoji ("" for an image label)
    let isFlag: Bool
    /// A pre-rendered image (a state/province flag) to float instead of `text`. When set, the
    /// billboard shows this image directly; `text` is ignored.
    var image: UIImage? = nil
}

struct GlobeView: UIViewRepresentable {
    var textures: GlobeTextureRenderer.Textures
    /// Country labels to float over the globe (empty when the atlas label mode is None).
    var labels: [GlobeLabel] = []
    /// The user's home coordinate, marked with a pin (nil = no home set).
    var homeCoordinate: CLLocationCoordinate2D?
    /// The user's profile picture; when set, it becomes the head of the home pin.
    var homeAvatar: UIImage?
    /// Friends' shared home locations, each pinned with their avatar (or a tinted teardrop) so
    /// the globe shows where your friends live alongside your own home. Empty = none.
    var friendPins: [MapPin] = []
    /// Reports a discrete zoom tier (0 = far, 3 = close) as the user pinches, so the
    /// Atlas can surface more country labels when zoomed in.
    var onZoomTier: (Int) -> Void = { _ in }
    /// Whether the globe gently auto-rotates when idle (a user setting; touching it still pauses it).
    var autoRotate: Bool = true
    /// Initial camera distance (smaller = more zoomed in). The friend map passes a closer value
    /// so a friend's globe opens framed tighter than the full-screen Atlas.
    var initialZoom: Float = 10.5
    /// Called true when the user starts manipulating the globe and false when they finish, so a
    /// parent ScrollView can disable scrolling while the globe is being dragged/pinched/rotated
    /// (you scroll the page by swiping outside the globe).
    var onInteracting: ((Bool) -> Void)? = nil
    /// Tapping a point on the globe reports its geographic coordinate, so the Atlas can open the
    /// country/region there (the same place story a flat-map tap opens).
    var onSelectCoordinate: ((CLLocationCoordinate2D) -> Void)? = nil
    /// Called once the user first pans/zooms the globe (so the Atlas can show a Reset button and we
    /// stop the idle spin until they reset).
    var onManipulated: (() -> Void)? = nil
    /// Bumping this re-frames the globe to the default zoom and resumes the idle spin (the Reset button).
    var resetToken: Int = 0

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        // SceneKit's built-in camera control auto-frames the sphere to fill the view
        // (ignoring our camera distance). We frame it ourselves and add manual gestures
        // so the globe stays manipulable AND keeps the floating default framing.
        view.allowsCameraControl = false
        view.scene = makeScene()
        let globe = view.scene?.rootNode.childNode(withName: "globe", recursively: false)
        view.pointOfView = view.scene?.rootNode.childNode(withName: "camera", recursively: false)
        context.coordinator.globe = globe
        context.coordinator.camera = view.pointOfView
        context.coordinator.onZoomTier = onZoomTier
        context.coordinator.autoRotate = autoRotate
        context.coordinator.onInteracting = onInteracting ?? { _ in }
        context.coordinator.onSelectCoordinate = onSelectCoordinate
        context.coordinator.onManipulated = onManipulated ?? {}
        context.coordinator.defaultZ = initialZoom
        context.coordinator.lastResetToken = resetToken

        // Labels live under a child node of the globe so they rotate with it; each label
        // is a camera-facing billboard, so it stays upright and readable as the globe spins.
        let labelRoot = SCNNode()
        labelRoot.name = "labelRoot"
        globe?.addChildNode(labelRoot)
        context.coordinator.labelRoot = labelRoot
        context.coordinator.labelSignature = labelsSignature
        rebuildLabels(in: context.coordinator)
        context.coordinator.homeSignature = homeSignature
        updateHomePin(in: context.coordinator)

        // Friends' home pins live under their own child of the globe so they rotate with it.
        let friendPinsRoot = SCNNode()
        friendPinsRoot.name = "friendPinsRoot"
        globe?.addChildNode(friendPinsRoot)
        context.coordinator.friendPinsRoot = friendPinsRoot
        context.coordinator.friendPinsSignature = friendPinsSignature
        rebuildFriendPins(in: context.coordinator)

        // Pan (spin), pinch (zoom), and rotation (two-finger twist → roll) all share the
        // coordinator as delegate so they recognize simultaneously — the Google-Maps feel
        // where you can drag, pinch, and twist in one continuous two-finger move.
        let pan = UIPanGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        let pinch = UIPinchGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))
        let rotate = UIRotationGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handleRotation(_:)))
        for gesture in [pan, pinch, rotate] as [UIGestureRecognizer] {
            gesture.delegate = context.coordinator
            view.addGestureRecognizer(gesture)
        }
        // A single tap opens the place under the finger. It fails (yielding to the pan) on a drag.
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        // React live to the user toggling the "spin the globe" setting while the Atlas is open.
        if autoRotate != context.coordinator.autoRotate {
            context.coordinator.autoRotate = autoRotate
            context.coordinator.setIdleSpin(autoRotate)
        }
        context.coordinator.onSelectCoordinate = onSelectCoordinate
        // The Reset button bumps resetToken: re-frame to the default zoom + resume the idle spin.
        if resetToken != context.coordinator.lastResetToken {
            context.coordinator.lastResetToken = resetToken
            context.coordinator.resetView()
        }
        if let material = view.scene?
            .rootNode.childNode(withName: "globe", recursively: false)?
            .geometry?.firstMaterial {
            material.diffuse.contents = textures.diffuse
            material.emission.contents = textures.emission
        }
        // Rebuild label billboards only when the label set actually changes, so unrelated
        // SwiftUI updates don't thrash the scene.
        if labelsSignature != context.coordinator.labelSignature {
            context.coordinator.labelSignature = labelsSignature
            rebuildLabels(in: context.coordinator)
        }
        if homeSignature != context.coordinator.homeSignature {
            context.coordinator.homeSignature = homeSignature
            updateHomePin(in: context.coordinator)
        }
        if friendPinsSignature != context.coordinator.friendPinsSignature {
            context.coordinator.friendPinsSignature = friendPinsSignature
            rebuildFriendPins(in: context.coordinator)
        }
        // Keep the interaction callback fresh (the closure captures the latest parent state).
        context.coordinator.onInteracting = onInteracting ?? { _ in }
    }

    /// Changes when the label set changes — gates rebuilds.
    private var labelsSignature: String {
        labels.map { "\($0.id):\($0.text)" }.joined(separator: ",")
    }

    /// Changes when the home coordinate (or avatar presence) changes — gates pin rebuilds.
    private var homeSignature: String {
        (homeCoordinate.map { "\($0.latitude),\($0.longitude)" } ?? "none") + (homeAvatar == nil ? "" : ":avatar")
    }

    /// Changes when the friend-pin set changes (who, where, avatar present) — gates rebuilds.
    private var friendPinsSignature: String {
        friendPins.map { "\($0.id):\($0.coordinate.latitude),\($0.coordinate.longitude):\($0.avatar == nil ? 0 : 1)" }
            .joined(separator: ",")
    }

    /// Rebuild the floating country labels: clear the old billboards, render each label
    /// to a small image, and place it on the surface at the country centroid. The sphere
    /// occludes labels on the far hemisphere via the depth buffer (labels read depth but
    /// don't write it, so the globe hides them when they swing to the back).
    private func rebuildLabels(in coordinator: Coordinator) {
        guard let root = coordinator.labelRoot else { return }
        root.childNodes.forEach { $0.removeFromParentNode() }
        Log.atlas.debug("Globe labels rebuilt: \(labels.count, privacy: .public) nodes")
        for label in labels {
            // A state flag carries its own rendered image; everything else renders text/emoji now.
            guard let image = label.image ?? Self.labelImage(text: label.text, isFlag: label.isFlag) else { continue }
            let aspect = image.size.width / max(image.size.height, 1)
            // Modest at the default (far) zoom; perspective grows them as the user pinches in. State
            // flags are small (sub-national detail) and waved, so they read as little flags, not big tiles.
            let height: CGFloat = label.image != nil ? 0.022 : (label.isFlag ? 0.11 : 0.09)
            let plane = SCNPlane(width: height * aspect, height: height)
            let material = plane.firstMaterial!
            material.diffuse.contents = image
            material.lightingModel = .constant       // labels stay bright on the night side too
            material.isDoubleSided = true
            material.writesToDepthBuffer = false      // don't let labels occlude each other
            material.readsFromDepthBuffer = true       // but DO let the globe occlude back-side labels

            let node = SCNNode(geometry: plane)
            let latR = Float(label.coordinate.latitude * .pi / 180)
            let lonR = Float(label.coordinate.longitude * .pi / 180)
            let r: Float = 1.03   // float just above the surface (texture maps lon 0 → +Z)
            node.position = SCNVector3(cos(latR) * sin(lonR) * r, sin(latR) * r, cos(latR) * cos(lonR) * r)
            node.constraints = [SCNBillboardConstraint()]   // always face the camera
            node.renderingOrder = 10                          // draw after the globe surface
            root.addChildNode(node)
        }
    }

    /// Render a label to a transparent image: a country name in warm cream with a dark
    /// halo (legible on the dark globe and its day/night terminator), or a flag emoji.
    private static func labelImage(text: String, isFlag: Bool) -> UIImage? {
        guard !text.isEmpty else { return nil }
        let fontSize: CGFloat = isFlag ? 84 : 54
        let font = isFlag
            ? UIFont.systemFont(ofSize: fontSize)
            : UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        // The globe surface is dark in both themes, so warm cream + a dark halo reads best.
        let textColor: UIColor = isFlag ? .white : UIColor(red: 0.97, green: 0.95, blue: 0.88, alpha: 1)
        let haloColor = UIColor(white: 0, alpha: 0.78)
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
        if !isFlag {
            // Negative stroke width = stroke + fill, giving a crisp halo on any background.
            attrs[.strokeColor] = haloColor
            attrs[.strokeWidth] = -3.5
        }
        let str = NSAttributedString(string: text, attributes: attrs)
        let textSize = str.size()
        let pad: CGFloat = isFlag ? 8 : 12
        let size = CGSize(width: ceil(textSize.width) + pad * 2, height: ceil(textSize.height) + pad * 2)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 2
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            str.draw(at: CGPoint(x: pad, y: pad))
        }
    }

    /// Place (or clear) the home pin: a small camera-facing teardrop billboard at the
    /// home coordinate, parented to the globe and occluded on the back hemisphere.
    private func updateHomePin(in coordinator: Coordinator) {
        coordinator.homePin?.removeFromParentNode()
        coordinator.homePin = nil
        guard let coord = homeCoordinate, let globe = coordinator.globe,
              let image = Self.pinImage(avatar: homeAvatar) else { return }
        let aspect = image.size.width / max(image.size.height, 1)
        let height: CGFloat = 0.13
        let plane = SCNPlane(width: height * aspect, height: height)
        let material = plane.firstMaterial!
        material.diffuse.contents = image
        material.lightingModel = .constant
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
        material.readsFromDepthBuffer = true

        let node = SCNNode(geometry: plane)
        let latR = Float(coord.latitude * .pi / 180)
        let lonR = Float(coord.longitude * .pi / 180)
        let r: Float = 1.05   // float just above the surface; billboard keeps it upright
        node.position = SCNVector3(cos(latR) * sin(lonR) * r, sin(latR) * r, cos(latR) * cos(lonR) * r)
        node.constraints = [SCNBillboardConstraint()]
        node.renderingOrder = 11   // above the country labels
        globe.addChildNode(node)
        coordinator.homePin = node
        Log.atlas.debug("Home pin placed at \(coord.latitude, privacy: .public), \(coord.longitude, privacy: .public)")
    }

    /// Rebuild the friends' home pins: clear the old billboards and place one per friend at their
    /// shared home, headed by their avatar (or a tinted teardrop), tinted by their color so they
    /// read apart from your home and each other. Same billboard + depth setup as the home pin.
    private func rebuildFriendPins(in coordinator: Coordinator) {
        guard let root = coordinator.friendPinsRoot else { return }
        root.childNodes.forEach { $0.removeFromParentNode() }
        Log.atlas.debug("Friend home pins rebuilt: \(friendPins.count, privacy: .public) nodes")
        for pin in friendPins {
            guard let image = Self.pinImage(avatar: pin.avatar, tint: UIColor(pin.tint)) else { continue }
            let aspect = image.size.width / max(image.size.height, 1)
            let height: CGFloat = 0.13
            let plane = SCNPlane(width: height * aspect, height: height)
            let material = plane.firstMaterial!
            material.diffuse.contents = image
            material.lightingModel = .constant
            material.isDoubleSided = true
            material.writesToDepthBuffer = false
            material.readsFromDepthBuffer = true

            let node = SCNNode(geometry: plane)
            let latR = Float(pin.coordinate.latitude * .pi / 180)
            let lonR = Float(pin.coordinate.longitude * .pi / 180)
            let r: Float = 1.05
            node.position = SCNVector3(cos(latR) * sin(lonR) * r, sin(latR) * r, cos(latR) * cos(lonR) * r)
            node.constraints = [SCNBillboardConstraint()]
            node.renderingOrder = 11
            root.addChildNode(node)
        }
    }

    /// A map pin. With no avatar: a classic teardrop (the `tint` color) with a white center.
    /// With an avatar: the same teardrop tail but a circular photo (ringed in the tint) as the
    /// head. The default warm red marks the user's home; friends pass their own tint so their
    /// pins read apart. Reads on the dark globe against any lens accent.
    private static func pinImage(avatar: UIImage? = nil,
                                 tint: UIColor = UIColor(red: 0.90, green: 0.26, blue: 0.31, alpha: 1)) -> UIImage? {
        let s: CGFloat = 4                 // supersample for a crisp billboard texture
        let r: CGFloat = (avatar == nil ? 22 : 26) * s   // head radius (avatar a touch bigger)
        let drop: CGFloat = 26 * s         // head center → tip
        let pad: CGFloat = 12 * s
        let w = r * 2 + pad * 2
        let h = r + drop + pad * 2
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { ctx in
            let cg = ctx.cgContext
            let center = CGPoint(x: w / 2, y: pad + r)
            let tip = CGPoint(x: w / 2, y: pad + r + drop)
            cg.setShadow(offset: CGSize(width: 0, height: 1.5 * s), blur: 6 * s,
                         color: UIColor(white: 0, alpha: 0.5).cgColor)
            // Teardrop tail = a triangle tapering from the head to the tip.
            let tri = UIBezierPath()
            tri.move(to: CGPoint(x: center.x - r * 0.72, y: center.y + r * 0.30))
            tri.addLine(to: CGPoint(x: center.x + r * 0.72, y: center.y + r * 0.30))
            tri.addLine(to: tip)
            tri.close()
            tint.setFill()
            tri.fill()

            if let avatar {
                // Tinted ring head, then the photo clipped to a circle (aspect-fill).
                tint.setFill()
                UIBezierPath(ovalIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)).fill()
                cg.setShadow(offset: .zero, blur: 0, color: nil)
                let inner = r - 3 * s
                let rect = CGRect(x: center.x - inner, y: center.y - inner, width: inner * 2, height: inner * 2)
                cg.saveGState()
                UIBezierPath(ovalIn: rect).addClip()
                let fill = max(rect.width / max(avatar.size.width, 1), rect.height / max(avatar.size.height, 1))
                let ds = CGSize(width: avatar.size.width * fill, height: avatar.size.height * fill)
                avatar.draw(in: CGRect(x: rect.midX - ds.width / 2, y: rect.midY - ds.height / 2, width: ds.width, height: ds.height))
                cg.restoreGState()
            } else {
                tint.setFill()
                UIBezierPath(ovalIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)).fill()
                cg.setShadow(offset: .zero, blur: 0, color: nil)
                let dotR = r * 0.42
                UIColor.white.setFill()
                UIBezierPath(ovalIn: CGRect(x: center.x - dotR, y: center.y - dotR, width: dotR * 2, height: dotR * 2)).fill()
            }
        }
    }

    private func makeScene() -> SCNScene {
        let scene = SCNScene()

        let sphere = SCNSphere(radius: 1)
        sphere.segmentCount = 120
        let material = sphere.firstMaterial!
        material.diffuse.contents = textures.diffuse
        material.emission.contents = textures.emission
        material.emission.intensity = 0.85
        material.lightingModel = .blinn
        material.specular.contents = UIColor(white: 0.18, alpha: 1)
        material.shininess = 0.1

        let globe = SCNNode(geometry: sphere)
        globe.name = "globe"
        globe.eulerAngles = SCNVector3(0.35, 0, 0)   // slight tilt
        globe.position = SCNVector3(0, 0.5, 0)       // nudged down ~5% of screen height from the old 0.8
        if autoRotate {   // honor the user's "spin the globe" setting
            globe.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 90)))
        }
        scene.rootNode.addChildNode(globe)

        // Clean rim glow: two faint, double-sided atmosphere shells parented to the
        // globe so they track its raised position. Grazing angles accumulate more, so
        // the silhouette edge glows brighter than the center.
        let shells: [(radius: CGFloat, alpha: CGFloat)] = [(1.045, 0.24), (1.16, 0.10)]
        for shell in shells {
            let halo = SCNSphere(radius: shell.radius)
            halo.segmentCount = 96
            let mat = halo.firstMaterial!
            mat.diffuse.contents = UIColor.clear
            mat.emission.contents = UIColor(red: 0.32, green: 0.54, blue: 0.95, alpha: shell.alpha)
            mat.lightingModel = .constant
            mat.isDoubleSided = true
            mat.writesToDepthBuffer = false
            globe.addChildNode(SCNNode(geometry: halo))
        }

        let camera = SCNNode()
        camera.name = "camera"
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 30
        camera.position = SCNVector3(0, 0, initialZoom)   // floats with margin; friend maps pass a closer value
        scene.rootNode.addChildNode(camera)

        // Day/night: place the sun at the current subsolar point and parent it to the
        // globe, so the lit hemisphere tracks real geography (and the current time of day)
        // as the globe spins. Texture longitude→3D offset is `lon0` (calibrated).
        let (sunLat, sunLon) = SunPosition.subsolar(at: Date())
        let lon0: Float = 0   // calibrated: gazetteer texture maps lon 0 to +Z at zero rotation
        let latR = Float(sunLat * .pi / 180), lonR = Float(sunLon * .pi / 180)
        let dir = SCNVector3(cos(latR) * sin(lonR + lon0), sin(latR), cos(latR) * cos(lonR + lon0))

        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 1100
        sun.position = SCNVector3(dir.x * 10, dir.y * 10, dir.z * 10)
        sun.look(at: SCNVector3Zero)
        globe.addChildNode(sun)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 140   // dim, so the night side reads clearly darker
        ambient.light?.color = UIColor(white: 0.6, alpha: 1)
        scene.rootNode.addChildNode(ambient)

        return scene
    }

    /// Drag to spin, pinch to zoom, two-finger twist to roll. Touching stops the gentle auto-rotation.
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        weak var globe: SCNNode?
        weak var camera: SCNNode?
        weak var labelRoot: SCNNode?
        var labelSignature = ""
        weak var homePin: SCNNode?
        var homeSignature = ""
        weak var friendPinsRoot: SCNNode?
        var friendPinsSignature = ""
        private var startZ: Float = 0
        var onZoomTier: (Int) -> Void = { _ in }
        /// Mirrors the user's "spin the globe" setting; gates the idle auto-rotation.
        var autoRotate = true
        private var currentTier = 0
        /// Reports globe manipulation start/stop (true while any gesture is active) so a parent
        /// ScrollView can pause scrolling. Counts active gestures so a two-finger pan+pinch+twist
        /// only toggles false once the LAST one ends.
        var onInteracting: (Bool) -> Void = { _ in }
        private var activeGestures = 0
        private func gestureDidBegin() {
            if activeGestures == 0 { onInteracting(true) }
            activeGestures += 1
        }
        private func gestureDidEnd() {
            activeGestures = max(0, activeGestures - 1)
            if activeGestures == 0 { onInteracting(false) }
        }
        // Flick momentum: a decaying free-spin after the finger lifts.
        private var displayLink: CADisplayLink?
        private var velYaw: Float = 0
        private var velPitch: Float = 0
        // Tap-to-open + Reset.
        var onSelectCoordinate: ((CLLocationCoordinate2D) -> Void)?
        var onManipulated: () -> Void = {}
        var defaultZ: Float = 10.5
        var lastResetToken = 0
        /// True once the user pans/zooms away from the default framing; suppresses the idle spin
        /// (so a zoomed-in view doesn't drift) until they tap Reset.
        private var manipulated = false
        private func markManipulated() {
            guard !manipulated else { return }
            manipulated = true
            onManipulated()
        }

        /// Tap: open the place under the finger (hit-test the sphere → lat/lon in its local frame,
        /// which is independent of the current spin orientation).
        @objc func handleTap(_ g: UITapGestureRecognizer) {
            guard let view = g.view as? SCNView, let globe else { return }
            let hits = view.hitTest(g.location(in: view), options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
            guard let hit = hits.first(where: { $0.node === globe }) else { return }
            let p = hit.localCoordinates
            let r = sqrt(p.x * p.x + p.y * p.y + p.z * p.z)
            guard r > 0.01 else { return }
            let lat = asin(Double(max(-1, min(1, p.y / r)))) * 180 / .pi
            let lon = atan2(Double(p.x), Double(p.z)) * 180 / .pi
            onSelectCoordinate?(CLLocationCoordinate2D(latitude: lat, longitude: lon))
        }

        /// Reset: animate the camera back to the default distance and resume the idle spin.
        func resetView() {
            manipulated = false
            stopMomentum()
            globe?.removeAllActions()
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.55
            camera?.position.z = defaultZ
            SCNTransaction.completionBlock = { [weak self] in self?.resumeIdleSpin() }
            SCNTransaction.commit()
            currentTier = 0
            onZoomTier(0)
        }

        /// Quaternion arcball: each drag delta rotates the globe about the camera-aligned
        /// world axes (yaw about Y, pitch about X), pre-multiplied onto the current
        /// orientation. This gives full multi-touch freedom (no gimbal-locked feel) like
        /// Google Earth, instead of clamped Euler angles.
        @objc func handlePan(_ g: UIPanGestureRecognizer) {
            guard let globe, let view = g.view else { return }
            let k: Float = 0.006
            switch g.state {
            case .began:
                gestureDidBegin()
                markManipulated()
                stopMomentum()
                globe.removeAllActions()
            case .changed:
                let t = g.translation(in: view)
                let yaw = simd_quatf(angle: Float(t.x) * k, axis: SIMD3<Float>(0, 1, 0))
                let pitch = simd_quatf(angle: Float(t.y) * k, axis: SIMD3<Float>(1, 0, 0))
                globe.simdOrientation = yaw * pitch * globe.simdOrientation
                g.setTranslation(.zero, in: view)
            case .ended, .cancelled, .failed:
                gestureDidEnd()
                // Flick → keep spinning at the release velocity, then slow like friction.
                let v = g.velocity(in: view)
                velYaw = max(-8, min(8, Float(v.x) * k))
                velPitch = max(-8, min(8, Float(v.y) * k))
                if abs(velYaw) > 0.05 || abs(velPitch) > 0.05 { startMomentum() } else { resumeIdleSpin() }
            default:
                break
            }
        }

        // MARK: Momentum (flick-to-spin with friction)

        private func startMomentum() {
            stopMomentum()
            let link = CADisplayLink(target: self, selector: #selector(stepMomentum(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        @objc private func stepMomentum(_ link: CADisplayLink) {
            guard let globe else { stopMomentum(); return }
            let dt = Float(link.duration)
            let yaw = simd_quatf(angle: velYaw * dt, axis: SIMD3<Float>(0, 1, 0))
            let pitch = simd_quatf(angle: velPitch * dt, axis: SIMD3<Float>(1, 0, 0))
            globe.simdOrientation = yaw * pitch * globe.simdOrientation
            let decay = powf(0.95, dt * 60)   // ~5%/frame at 60fps, frame-rate independent
            velYaw *= decay; velPitch *= decay
            if abs(velYaw) < 0.05 && abs(velPitch) < 0.05 { stopMomentum(); resumeIdleSpin() }
        }

        private func stopMomentum() {
            displayLink?.invalidate()
            displayLink = nil
        }

        private func resumeIdleSpin() {
            guard autoRotate, !manipulated else { return }   // don't drift a zoomed-in view
            globe?.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 90)))
        }

        /// Start or stop the idle spin when the user's "spin the globe" setting changes.
        func setIdleSpin(_ on: Bool) {
            if on { resumeIdleSpin() } else { globe?.removeAllActions() }
        }

        @objc func handlePinch(_ g: UIPinchGestureRecognizer) {
            guard let camera else { return }
            if g.state == .began { gestureDidBegin(); markManipulated(); stopMomentum(); startZ = camera.position.z }
            if g.state == .ended || g.state == .cancelled || g.state == .failed { gestureDidEnd() }
            // Allow much closer zoom (was min 4.0): with state-level rendering on, people want to
            // get close enough to resolve European admin regions. 2.2 sits just off the surface
            // (sphere radius 1) without clipping into it.
            let z = max(2.2, min(16.0, startZ / Float(g.scale)))
            camera.position.z = z
            // More tiers near the surface so labels/states keep resolving as you push in.
            let tier = z > 9 ? 0 : z > 6.5 ? 1 : z > 4 ? 2 : z > 3 ? 3 : 4
            if tier != currentTier { currentTier = tier; onZoomTier(tier) }
        }

        /// Two-finger twist rolls the globe about the view axis (world +Z, pointing at the
        /// camera). The negative sign makes the globe follow the fingers: a clockwise twist
        /// rolls the visible face clockwise, like rotating a map. Applied as an incremental
        /// delta (rotation reset to 0 each callback) so it composes with pan + pinch.
        @objc func handleRotation(_ g: UIRotationGestureRecognizer) {
            guard let globe else { return }
            if g.state == .began { gestureDidBegin(); markManipulated(); stopMomentum(); globe.removeAllActions() }
            if g.state == .ended || g.state == .cancelled || g.state == .failed { gestureDidEnd() }
            let roll = simd_quatf(angle: -Float(g.rotation), axis: SIMD3<Float>(0, 0, 1))
            globe.simdOrientation = roll * globe.simdOrientation
            g.rotation = 0
        }

        /// Let pan, pinch, and rotation fire together so a two-finger gesture can spin,
        /// zoom, and twist the globe in one fluid motion.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
