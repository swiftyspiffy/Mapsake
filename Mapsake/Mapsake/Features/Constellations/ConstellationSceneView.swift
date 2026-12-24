//
//  ConstellationSceneView.swift
//  Mapsake
//
//  The 3D constellation: a SceneKit universe you orbit with a drag and dolly with a pinch.
//  In Earth mode your places sit on an invisible globe (their true latitudes and longitudes on
//  a unit sphere); the reveal explodes that globe into the force-directed constellation cloud,
//  and the Earth <-> Sky toggle animates the same lerp back and forth. Nodes are billboarded
//  photo medallions (or glow dots until their photo loads), threads are 1px emissive lines
//  that the camera's HDR bloom turns into luminous hairlines, and the whole universe drifts
//  slowly until touched. Labels are pre-rendered sprite planes on the weightier nodes.
//

import SwiftUI
import SceneKit
import OSLog

struct ConstellationSceneView: UIViewRepresentable {
    var threads: [ConstellationThread]
    var layout: [String: ConstellationPoint]
    var places: [String: ConstellationPlace]
    var litKeys: Set<String>
    var dissolve: Double                 // 0 = Earth sphere, 1 = constellation cloud
    var filter: ConstellationMotif?
    var nodeImages: [String: UIImage]
    var revealStamp: Date?
    var reduceMotion: Bool
    var isActive = true
    var onTapPlace: (String) -> Void
    var onTapThread: (ConstellationThread) -> Void

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.isPlaying = false
        view.rendersContinuously = false
        view.preferredFramesPerSecond = AppEnergyPolicy.sceneFramesPerSecond(
            thermal: ProcessInfo.processInfo.thermalState,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        context.coordinator.attach(to: view, reduceMotion: reduceMotion)
        context.coordinator.setActivity(isActive, reduceMotion: reduceMotion)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.onTapPlace = onTapPlace
        context.coordinator.onTapThread = onTapThread
        context.coordinator.setActivity(isActive, reduceMotion: reduceMotion)
        context.coordinator.apply(threads: threads, layout: layout, places: places,
                                  litKeys: litKeys, dissolve: dissolve, filter: filter,
                                  nodeImages: nodeImages, revealStamp: revealStamp,
                                  reduceMotion: reduceMotion)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    static func dismantleUIView(_ view: SCNView, coordinator: Coordinator) {
        coordinator.detach()
    }

    // MARK: - Coordinator (owns the scene graph)

    @MainActor
    final class Coordinator: NSObject {
        var onTapPlace: ((String) -> Void)?
        var onTapThread: ((ConstellationThread) -> Void)?

        private weak var scnView: SCNView?
        private let orbit = SCNNode()        // user-controlled yaw/pitch
        private let drift = SCNNode()        // slow idle rotation (child of orbit)
        private let content = SCNNode()      // nodes + lines (child of drift)
        private var cameraNode = SCNNode()
        private var nodeMap: [String: SCNNode] = [:]
        private var lineMap: [String: SCNNode] = [:]
        private var texturedKeys: Set<String> = []
        private var labeledKeys: Set<String> = []
        private var cameraDistance: Float = 3.3
        private var pinchStartDistance: Float = 3.3
        private var lastDissolve: Double?
        private var lastThreadsHash = 0
        private var lastFilterToken = ""
        private var playedReveal: Date?
        private var reduceMotion = false
        private var presentationActive = false
        private var applicationActive = false
        // Current data snapshot (hit-testing + rebuilds).
        private var threads: [ConstellationThread] = []
        private var layout: [String: ConstellationPoint] = [:]
        private var places: [String: ConstellationPlace] = [:]
        private var dissolve: Double = 1

        private static let cloudScale: Float = 1.75
        private static let sphereRadius: Float = 1.0

        func attach(to view: SCNView, reduceMotion: Bool) {
            self.reduceMotion = reduceMotion
            scnView = view
            applicationActive = UIApplication.shared.applicationState == .active
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(willResignActive), name: UIApplication.willResignActiveNotification, object: nil)
            center.addObserver(self, selector: #selector(didBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
            center.addObserver(self, selector: #selector(energyChanged), name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
            center.addObserver(self, selector: #selector(energyChanged), name: NSNotification.Name.NSProcessInfoPowerStateDidChange, object: nil)
            let scene = SCNScene()
            view.scene = scene

            let camera = SCNCamera()
            camera.zNear = 0.05
            camera.zFar = 120
            camera.wantsHDR = true
            camera.bloomThreshold = 0.4
            camera.bloomIntensity = 1.1
            camera.bloomBlurRadius = 10
            cameraNode.camera = camera
            cameraNode.position = SCNVector3(0, 0, cameraDistance)
            scene.rootNode.addChildNode(cameraNode)

            scene.rootNode.addChildNode(orbit)
            orbit.addChildNode(drift)
            drift.addChildNode(content)
            drift.addChildNode(ConstellationSnapshot.starfieldNode())
            startDrift()

            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            view.addGestureRecognizer(pan)
            view.addGestureRecognizer(pinch)
            view.addGestureRecognizer(tap)
        }

        deinit { NotificationCenter.default.removeObserver(self) }

        func setActivity(_ active: Bool, reduceMotion: Bool) {
            presentationActive = active
            self.reduceMotion = reduceMotion
            refreshPlayback()
        }

        @objc private func willResignActive() {
            applicationActive = false
            refreshPlayback()
        }

        @objc private func didBecomeActive() {
            applicationActive = true
            refreshPlayback()
        }

        @objc nonisolated private func energyChanged() {
            // ProcessInfo notifications can arrive on a worker thread. SceneKit belongs to main.
            if Thread.isMainThread {
                MainActor.assumeIsolated { refreshPlayback() }
            } else {
                DispatchQueue.main.async { [weak self] in self?.refreshPlayback() }
            }
        }

        private var allowsDrift: Bool {
            presentationActive && applicationActive && !reduceMotion
                && !ProcessInfo.processInfo.isLowPowerModeEnabled
                && ProcessInfo.processInfo.thermalState == .nominal
        }

        private func refreshPlayback() {
            guard let view = scnView else { return }
            let active = presentationActive && applicationActive
            #if BENCH
            view.isAccessibilityElement = true
            view.accessibilityIdentifier = "bench.constellationScene"
            view.accessibilityLabel = "Constellations"
            view.accessibilityValue = active ? "playing" : "paused"
            #endif
            view.isPlaying = active
            view.scene?.isPaused = !active
            view.preferredFramesPerSecond = AppEnergyPolicy.sceneFramesPerSecond(
                thermal: ProcessInfo.processInfo.thermalState,
                lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
            if allowsDrift {
                if drift.action(forKey: "drift") == nil { startDrift() }
            } else { stopDrift() }
        }

        func detach() {
            NotificationCenter.default.removeObserver(self)
            presentationActive = false
            scnView?.isPlaying = false
            scnView?.scene?.isPaused = true
            scnView?.scene?.rootNode.enumerateChildNodes { node, _ in node.removeAllActions() }
            scnView?.scene = nil
            scnView = nil
            orbit.removeFromParentNode()
            content.childNodes.forEach { $0.removeFromParentNode() }
            nodeMap.removeAll(); lineMap.removeAll()
            texturedKeys.removeAll(); labeledKeys.removeAll()
            threads = []; layout = [:]; places = [:]
            onTapPlace = nil; onTapThread = nil
        }

        // MARK: State application

        func apply(threads: [ConstellationThread], layout: [String: ConstellationPoint],
                   places: [String: ConstellationPlace], litKeys: Set<String>, dissolve: Double,
                   filter: ConstellationMotif?, nodeImages: [String: UIImage], revealStamp: Date?,
                   reduceMotion: Bool) {
            self.reduceMotion = reduceMotion
            self.threads = threads
            self.layout = layout
            self.places = places

            let threadKeys = Set(threads.flatMap(\.placeKeys))
            let visibleKeys = threadKeys.union(litKeys)
            let weights = nodeWeights(threads: threads)

            // Nodes: create / position / retexture.
            for key in visibleKeys.sorted() {
                guard let place = places[key] else { continue }
                let node = nodeMap[key] ?? makeNode(for: key, place: place)
                let weight = weights[key] ?? 0
                let size = nodeSize(weight: weight)
                if let plane = node.geometry as? SCNPlane, abs(plane.width - size) > 0.001 {
                    plane.width = size; plane.height = size
                }
                if let image = nodeImages[key], !texturedKeys.contains(key) {
                    texturedKeys.insert(key)
                    (node.geometry as? SCNPlane)?.firstMaterial?.diffuse.contents =
                        ConstellationSnapshot.medallionTexture(image)
                }
                if weight >= 2 || (threadKeys.count <= 14 && threadKeys.contains(key)),
                   !labeledKeys.contains(key) {
                    labeledKeys.insert(key)
                    node.addChildNode(makeLabel(place: place, below: size))
                }
            }
            for (key, node) in nodeMap where !visibleKeys.contains(key) {
                node.removeFromParentNode()
                nodeMap.removeValue(forKey: key)
                texturedKeys.remove(key)
                labeledKeys.remove(key)
            }

            // Reveal beats a plain dissolve change.
            if let stamp = revealStamp, stamp != playedReveal {
                playedReveal = stamp
                self.dissolve = 1
                lastDissolve = 1
                playReveal()
            } else if lastDissolve != dissolve {
                let animated = lastDissolve != nil
                lastDissolve = dissolve
                self.dissolve = dissolve
                moveNodes(to: dissolve, duration: animated && !reduceMotion ? 1.4 : 0) {
                    self.rebuildLines(fadeIn: animated)
                }
                if animated { fadeOutLines() }
            } else {
                let threadsHash = threads.map(\.id).hashValue
                if threadsHash != lastThreadsHash {
                    lastThreadsHash = threadsHash
                    positionNodesInstantly()
                    rebuildLines(fadeIn: true)
                }
            }

            // Filter dimming.
            let filterToken = filter?.rawValue ?? ""
            if filterToken != lastFilterToken {
                lastFilterToken = filterToken
                SCNTransaction.begin()
                SCNTransaction.animationDuration = 0.3
                for thread in threads {
                    let matches = filter == nil || thread.family == .motif(filter!)
                    lineMap[thread.id]?.opacity = matches ? 1.0 : 0.05
                }
                let inFilter: (String) -> Bool = { key in
                    filter == nil || self.threads.contains {
                        $0.family == .motif(filter!) && $0.placeKeys.contains(key)
                    }
                }
                for (key, node) in nodeMap {
                    node.opacity = inFilter(key) ? 1.0 : 0.18
                }
                SCNTransaction.commit()
            }
        }

        private func nodeWeights(threads: [ConstellationThread]) -> [String: Int] {
            var counts: [String: Int] = [:]
            for t in threads { for k in t.placeKeys { counts[k, default: 0] += 1 } }
            return counts
        }

        private func nodeSize(weight: Int) -> CGFloat {
            0.055 + CGFloat(min(weight, 4)) * 0.02
        }

        // MARK: Positions

        private func targetPosition(_ key: String, dissolve: Double) -> SCNVector3 {
            guard let place = places[key] else { return SCNVector3Zero }
            let sphere = ConstellationLayout.geoSphere(place)
            let cloud = layout[key] ?? sphere
            let p = ConstellationPoint.lerp(sphere, cloud, dissolve)
            let scale = Float(1 - dissolve) * Self.sphereRadius + Float(dissolve) * Self.cloudScale
            return SCNVector3(Float(p.x) * scale, Float(p.y) * scale, Float(p.z) * scale)
        }

        private func positionNodesInstantly() {
            for (key, node) in nodeMap {
                node.position = targetPosition(key, dissolve: dissolve)
            }
        }

        private func moveNodes(to dissolve: Double, duration: TimeInterval,
                               completion: @escaping () -> Void) {
            SCNTransaction.begin()
            SCNTransaction.animationDuration = duration
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            SCNTransaction.completionBlock = completion
            for (key, node) in nodeMap {
                node.position = targetPosition(key, dissolve: dissolve)
            }
            SCNTransaction.commit()
        }

        /// The signature moment: snap everything onto the globe, then blossom into the cloud
        /// while the threads draw themselves in, brightest first.
        private func playReveal() {
            removeAllLines()
            for (key, node) in nodeMap {
                node.position = targetPosition(key, dissolve: 0)
            }
            let duration: TimeInterval = reduceMotion ? 0 : 2.4
            moveNodes(to: 1, duration: duration) {
                self.rebuildLines(fadeIn: true, stagger: self.reduceMotion ? 0 : 0.06)
            }
            Log.constellations.info("Reveal played (\(self.nodeMap.count) nodes)")
        }

        // MARK: Lines

        private func removeAllLines() {
            for node in lineMap.values { node.removeFromParentNode() }
            lineMap.removeAll()
        }

        private func fadeOutLines() {
            for node in lineMap.values {
                node.runAction(.sequence([.fadeOut(duration: 0.25), .removeFromParentNode()]))
            }
            lineMap.removeAll()
        }

        private func rebuildLines(fadeIn: Bool, stagger: TimeInterval = 0) {
            guard scnView?.scene != nil else { return }
            removeAllLines()
            for (rank, thread) in threads.enumerated() {
                var points: [SCNVector3] = []
                for n in 1..<thread.placeKeys.count {
                    let a = targetPosition(thread.placeKeys[n - 1], dissolve: dissolve)
                    let b = targetPosition(thread.placeKeys[n], dissolve: dissolve)
                    points.append(a); points.append(b)
                }
                guard !points.isEmpty else { continue }
                let node = SCNNode(geometry: ConstellationSnapshot.lineGeometry(points: points,
                                                               color: UIColor(threadTint(thread))))
                node.name = "thread:\(thread.id)"
                if fadeIn {
                    node.opacity = 0
                    node.runAction(.sequence([.wait(duration: stagger * Double(rank)),
                                              .fadeOpacity(to: 1, duration: 0.5)]))
                }
                content.addChildNode(node)
                lineMap[thread.id] = node
            }
        }

        func threadTint(_ thread: ConstellationThread) -> Color {
            switch thread.family {
            case .motif(let m): m.tint
            case .visualEcho: .white
            case .ritual: .yellow
            case .light(let l): l.tint
            }
        }

        // MARK: Node factory

        private func makeNode(for key: String, place: ConstellationPlace) -> SCNNode {
            let plane = SCNPlane(width: 0.06, height: 0.06)
            let material = SCNMaterial()
            material.diffuse.contents = ConstellationSnapshot.glowDotTexture
            material.lightingModel = .constant
            material.isDoubleSided = true
            material.blendMode = .add
            plane.firstMaterial = material
            let node = SCNNode(geometry: plane)
            node.name = "place:\(key)"
            node.constraints = [SCNBillboardConstraint()]
            node.position = targetPosition(key, dissolve: dissolve)
            if !reduceMotion {
                node.scale = SCNVector3(0.01, 0.01, 0.01)
                node.runAction(.scale(to: 1, duration: 0.45))
            }
            content.addChildNode(node)
            nodeMap[key] = node
            return node
        }

        private func makeLabel(place: ConstellationPlace, below size: CGFloat) -> SCNNode {
            let image = ConstellationSnapshot.labelTexture(text: (place.countryISO2.map { countryFlag($0) + " " } ?? "") + place.localizedName)
            let aspect = image.size.width / max(1, image.size.height)
            let height: CGFloat = 0.05
            let plane = SCNPlane(width: height * aspect, height: height)
            let material = SCNMaterial()
            material.diffuse.contents = image
            material.lightingModel = .constant
            material.isDoubleSided = true
            plane.firstMaterial = material
            let node = SCNNode(geometry: plane)
            node.position = SCNVector3(0, -Float(size / 2) - 0.045, 0)
            return node
        }

        // MARK: Gestures

        @objc private func handlePan(_ g: UIPanGestureRecognizer) {
            guard let view = scnView else { return }
            if g.state == .began { stopDrift() }
            let t = g.translation(in: view)
            g.setTranslation(.zero, in: view)
            // Trackball tumble: world-space rotations about the screen axes, composed in front
            // of the current orientation. Free rotation in every direction, no poles, no clamps.
            let dx = simd_quatf(angle: Float(t.x) * 0.006, axis: SIMD3(0, 1, 0))
            let dy = simd_quatf(angle: Float(t.y) * 0.006, axis: SIMD3(1, 0, 0))
            orbit.simdOrientation = simd_normalize(dx * dy * orbit.simdOrientation)
            if g.state == .ended || g.state == .cancelled { resumeDriftSoon() }
        }

        @objc private func handlePinch(_ g: UIPinchGestureRecognizer) {
            if g.state == .began { pinchStartDistance = cameraDistance }
            // Fly all the way INTO the cloud, or pull far back for the overview.
            cameraDistance = max(0.15, min(8.0, pinchStartDistance / Float(g.scale)))
            cameraNode.position = SCNVector3(0, 0, cameraDistance)
        }

        @objc private func handleTap(_ g: UITapGestureRecognizer) {
            guard let view = scnView else { return }
            let point = g.location(in: view)
            let hits = view.hitTest(point, options: [.boundingBoxOnly: true, .searchMode: 1])
            for hit in hits {
                if let name = hit.node.name ?? hit.node.parent?.name,
                   name.hasPrefix("place:") {
                    onTapPlace?(String(name.dropFirst("place:".count)))
                    return
                }
            }
            // No node hit: nearest thread by projected segment midpoints.
            var best: (ConstellationThread, CGFloat)?
            for thread in threads {
                guard let line = lineMap[thread.id], line.opacity > 0.5 else { continue }
                for n in 1..<thread.placeKeys.count {
                    let a = targetPosition(thread.placeKeys[n - 1], dissolve: dissolve)
                    let b = targetPosition(thread.placeKeys[n], dissolve: dissolve)
                    let mid = SCNVector3((a.x + b.x) / 2, (a.y + b.y) / 2, (a.z + b.z) / 2)
                    let world = content.convertPosition(mid, to: nil)
                    let projected = view.projectPoint(world)
                    guard projected.z < 1 else { continue }
                    let d = hypot(CGFloat(projected.x) - point.x, CGFloat(projected.y) - point.y)
                    if d < 30, d < (best?.1 ?? .infinity) { best = (thread, d) }
                }
            }
            if let best { onTapThread?(best.0) }
        }

        // MARK: Drift

        private func startDrift() {
            guard allowsDrift else { return }
            drift.runAction(.repeatForever(.rotateBy(x: 0, y: 2 * .pi, z: 0, duration: 260)), forKey: "drift")
        }

        private func stopDrift() {
            drift.removeAction(forKey: "drift")
        }

        private func resumeDriftSoon() {
            guard allowsDrift else { return }
            drift.runAction(.sequence([.wait(duration: 5),
                                       .repeatForever(.rotateBy(x: 0, y: 2 * .pi, z: 0, duration: 260))]),
                            forKey: "drift")
        }

        // MARK: Textures + geometry helpers

    }
}
