//
//  ConstellationSnapshot.swift
//  Mapsake
//
//  Offscreen stills of the constellation: the SAME SceneKit universe the live sky renders
//  (HDR bloom, photo medallions, hairline threads, starfield, real depth), built fresh and
//  snapshotted by an SCNRenderer from a hero three-quarter camera angle (GlobeReelRenderer
//  precedent). Also home to the sprite textures shared with the live scene coordinator.
//

import SwiftUI
import SceneKit
import OSLog

nonisolated enum ConstellationSnapshot {
    private static let renderLock = NSLock()
    // MARK: Shared sprite textures

    static let glowDotTexture: UIImage = {
        let size = CGSize(width: 64, height: 64)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let colors = [UIColor.white.cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: colors, locations: [0, 1])!
            ctx.cgContext.drawRadialGradient(gradient,
                                             startCenter: CGPoint(x: 32, y: 32), startRadius: 2,
                                             endCenter: CGPoint(x: 32, y: 32), endRadius: 30,
                                             options: [])
        }
    }()

    static func medallionTexture(_ image: UIImage) -> UIImage {
        let side: CGFloat = 128
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { ctx in
            let rect = CGRect(x: 3, y: 3, width: side - 6, height: side - 6)
            ctx.cgContext.saveGState()
            UIBezierPath(ovalIn: rect).addClip()
            let scale = max(rect.width / image.size.width, rect.height / image.size.height)
            let w = image.size.width * scale, h = image.size.height * scale
            image.draw(in: CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h))
            ctx.cgContext.restoreGState()
            UIColor.white.withAlphaComponent(0.9).setStroke()
            let ring = UIBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            ring.lineWidth = 3
            ring.stroke()
        }
    }

    static func labelTexture(text: String) -> UIImage {
        let font = UIFont.systemFont(ofSize: 22, weight: .medium)
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.9)
        shadow.shadowBlurRadius = 4
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.white.withAlphaComponent(0.9),
            .shadow: shadow,
        ]
        let string = NSAttributedString(string: text, attributes: attrs)
        let size = string.size()
        let padded = CGSize(width: ceil(size.width) + 8, height: ceil(size.height) + 6)
        return UIGraphicsImageRenderer(size: padded).image { _ in
            string.draw(at: CGPoint(x: 4, y: 3))
        }
    }

    static func lineGeometry(points: [SCNVector3], color: UIColor) -> SCNGeometry {
        let source = SCNGeometrySource(vertices: points)
        var indices: [Int32] = []
        indices.reserveCapacity(points.count)
        for i in 0..<points.count { indices.append(Int32(i)) }
        let element = SCNGeometryElement(indices: indices, primitiveType: .line)
        let geometry = SCNGeometry(sources: [source], elements: [element])
        let material = SCNMaterial()
        material.diffuse.contents = color.withAlphaComponent(0.75)
        material.emission.contents = color
        material.lightingModel = .constant
        material.blendMode = .add
        geometry.materials = [material]
        return geometry
    }

    static func starfieldNode() -> SCNNode {
        let sphere = SCNSphere(radius: 45)
        sphere.segmentCount = 48
        let material = SCNMaterial()
        material.diffuse.contents = starfieldTexture
        material.lightingModel = .constant
        material.cullMode = .front
        sphere.firstMaterial = material
        return SCNNode(geometry: sphere)
    }

    static let starfieldTexture: UIImage = {
        let size = CGSize(width: 1024, height: 512)
        var rng = ConstellationLayout.SplitMix64(seed: 0xC0FFEE)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            for _ in 0..<420 {
                let x = rng.nextUnit() * size.width
                let y = rng.nextUnit() * size.height
                let r = 0.4 + rng.nextUnit() * 1.2
                let alpha = 0.25 + rng.nextUnit() * 0.6
                UIColor.white.withAlphaComponent(alpha).setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: x, y: y, width: r, height: r))
            }
        }
    }()

    static func threadTint(_ thread: ConstellationThread) -> Color {
        switch thread.family {
        case .motif(let m): m.tint
        case .visualEcho: .white
        case .ritual: .yellow
        case .light(let l): l.tint
        }
    }

    // MARK: The still

    /// Render the constellation cloud to an image (points in the stored 3D layout, cloud
    /// scale matching the live sky). ~100ms of CPU/GPU: call it from a DETACHED task, never
    /// the main actor (the scene is built fresh and never attached to a view, so this is
    /// thread-safe, same as GlobeReelRenderer).
    nonisolated static func render(threads: [ConstellationThread],
                       layout: [String: ConstellationPoint],
                       nodeImages: [String: UIImage],
                       size: CGSize) -> UIImage? {
        // Detached task cancellation cannot interrupt SceneKit's synchronous GPU snapshot. Keep
        // successive previews/exports from constructing overlapping render graphs, and release
        // their Objective-C/Metal temporaries before returning the one final raster image.
        renderLock.lock()
        defer { renderLock.unlock() }
        guard !Task.isCancelled else { return nil }
        return autoreleasepool {
            Log.measure("constellation.snapshot") {
                renderImpl(threads: threads, layout: layout, nodeImages: nodeImages, size: size)
            }
        }
    }

    private static func renderImpl(threads: [ConstellationThread],
                                  layout: [String: ConstellationPoint],
                                  nodeImages: [String: UIImage], size: CGSize) -> UIImage? {
        let scene = SCNScene()
        scene.background.contents = UIColor(red: 0.02, green: 0.03, blue: 0.08, alpha: 1)

        let camera = SCNCamera()
        camera.zNear = 0.05
        camera.zFar = 120
        camera.wantsHDR = true
        camera.bloomThreshold = 0.4
        camera.bloomIntensity = 1.1
        camera.bloomBlurRadius = 10
        let cameraNode = SCNNode()
        cameraNode.camera = camera
        // Hero three-quarter angle, pulled back enough that the whole cloud breathes.
        let aspect = size.width / max(1, size.height)
        let distance: Float = aspect < 0.8 ? 4.4 : 4.9
        cameraNode.position = SCNVector3(distance * 0.42, distance * 0.30, distance * 0.86)
        cameraNode.look(at: SCNVector3Zero)
        scene.rootNode.addChildNode(cameraNode)

        let content = SCNNode()
        scene.rootNode.addChildNode(content)
        scene.rootNode.addChildNode(starfieldNode())

        let cloudScale: Float = 1.75
        func position(_ key: String) -> SCNVector3? {
            guard let p = layout[key] else { return nil }
            return SCNVector3(Float(p.x) * cloudScale, Float(p.y) * cloudScale, Float(p.z) * cloudScale)
        }

        var weights: [String: Int] = [:]
        for t in threads { for k in t.placeKeys { weights[k, default: 0] += 1 } }

        for key in Set(threads.flatMap(\.placeKeys)).sorted() {
            guard let pos = position(key) else { continue }
            let weight = min(weights[key] ?? 1, 4)
            let side = 0.055 + CGFloat(weight) * 0.02
            let plane = SCNPlane(width: side, height: side)
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.isDoubleSided = true
            if let image = nodeImages[key] {
                material.diffuse.contents = medallionTexture(image)
            } else {
                material.diffuse.contents = glowDotTexture
                material.blendMode = .add
            }
            plane.firstMaterial = material
            let node = SCNNode(geometry: plane)
            node.constraints = [SCNBillboardConstraint()]
            node.position = pos
            content.addChildNode(node)
        }

        for thread in threads {
            var points: [SCNVector3] = []
            for n in 1..<thread.placeKeys.count {
                guard let a = position(thread.placeKeys[n - 1]),
                      let b = position(thread.placeKeys[n]) else { continue }
                points.append(a); points.append(b)
            }
            guard !points.isEmpty else { continue }
            content.addChildNode(SCNNode(geometry: lineGeometry(points: points,
                                                                color: UIColor(threadTint(thread)))))
        }

        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = scene
        renderer.pointOfView = cameraNode
        defer {
            renderer.scene = nil
            renderer.pointOfView = nil
        }
        let image = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
        Log.constellations.debug("Snapshot rendered at \(Int(size.width))x\(Int(size.height))")
        return image
    }
}
