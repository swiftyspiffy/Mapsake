//
//  GlobeReelRenderer.swift
//  Mapsake
//
//  Renders the user's rotating globe (visited countries glowing) into a looping 9:16 MP4 for
//  sharing to Instagram Reels / Stories. Offscreen SceneKit (SCNRenderer.snapshot) one frame at a
//  time, composited over a branded gradient with a passport stats overlay, then encoded with
//  AVAssetWriter (H.264, 1080x1920). The scene mirrors RealisticGlobeView's recipe (minus labels,
//  pins, and gestures). iOS-only (SceneKit offscreen + AVFoundation).
//

import UIKit
import SceneKit
import AVFoundation
import OSLog

enum GlobeReelRenderer {
    enum ReelError: Error { case noDevice, noPool, noBuffer, encodeFailed }

    /// Build a looping MP4 of the rotating globe with `visited` countries glowing in `accent`, over a
    /// vertical `background` gradient, with `overlay` (a transparent stats image) on top. Returns the
    /// file URL. `onProgress` reports 0...1 on the main actor as frames are written. `theme` matches
    /// the user's globe style so the reel looks like the rest of the app.
    @MainActor
    static func makeReel(visited: Set<String>,
                         accent: UIColor,
                         theme: GlobeTheme,
                         overlay: UIImage,
                         background: [UIColor],
                         atmosphereColor: UIColor = UIColor(red: 0.35, green: 0.55, blue: 0.95, alpha: 1),
                         glowIntensity: Double = 0.9,
                         size: CGSize = CGSize(width: 1080, height: 1920),
                         duration: Double = 6,
                         fps: Int = 30,
                         onProgress: @escaping (Double) -> Void = { _ in }) async throws -> URL {
        try await Log.measure("reel.render") {
            try await makeReelImpl(visited: visited, accent: accent, theme: theme, overlay: overlay,
                                   background: background, atmosphereColor: atmosphereColor,
                                   glowIntensity: glowIntensity, size: size, duration: duration, fps: fps,
                                   onProgress: onProgress)
        }
    }

    private static func makeReelImpl(visited: Set<String>,
                                     accent: UIColor,
                                     theme: GlobeTheme,
                                     overlay: UIImage,
                                     background: [UIColor],
                                     atmosphereColor: UIColor,
                                     glowIntensity: Double,
                                     size: CGSize,
                                     duration: Double,
                                     fps: Int,
                                     onProgress: @escaping (Double) -> Void) async throws -> URL {
        let endDuration = 1.8
        Log.ui.info("Reel: rendering \(Int(duration))s + end frame @ \(fps)fps, \(visited.count) countries")

        // Rasterize the 4096x2048 texture pair off the main thread (inline it hung the UI for
        // 1.5-3s before the progress bar moved), mirroring RealisticGlobeView's pattern: load the
        // geometry on main first (rings are read-only afterwards), render on a utility queue.
        CountryGeometryStore.shared.loadIfNeeded()
        let colorByCountry = Dictionary(uniqueKeysWithValues: visited.map { ($0, accent) })
        let tex = await withCheckedContinuation { (cont: CheckedContinuation<GlobeTextureRenderer.Textures, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: GlobeTextureRenderer.themedTextures(colorByCountry: colorByCountry,
                                                                           theme: theme, isDark: true))
            }
        }
        let (scene, globe, camera) = makeScene(textures: tex, atmosphereColor: atmosphereColor, glowIntensity: glowIntensity)
        let renderer = SCNRenderer(device: nil, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        renderer.autoenablesDefaultLighting = false

        // Static layers, baked once.
        let bgImage = gradientImage(colors: background, size: size)
        let endFrame = ShareEndFrame.image(size: size, campaign: .reel, accent: accent)
        let globeSide = size.width                                   // square globe render
        let globeRect = CGRect(x: 0, y: size.height * 0.06, width: globeSide, height: globeSide)

        // Writer.
        let url = TemporaryFileStore.makeURL(prefix: "passport-reel", pathExtension: "mp4")
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        guard writer.canAdd(input) else { throw ReelError.encodeFailed }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? ReelError.encodeFailed }
        writer.startSession(atSourceTime: .zero)

        let motionFrames = max(1, Int(duration * Double(fps)))
        let total = motionFrames + max(1, Int(endDuration * Double(fps)))
        // The whole 180-frame render/composite/encode loop runs in a DETACHED task: the offscreen
        // SCNRenderer + AVAssetWriter don't need the main thread, and running them there froze the
        // app for the duration of the video. Progress hops back to the main actor explicitly.
        try await Task.detached(priority: .userInitiated) {
            for frame in 0..<total {
                guard let pool = adaptor.pixelBufferPool else { throw ReelError.noPool }
                var pbOut: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pbOut)
                guard let buffer = pbOut else { throw ReelError.noBuffer }
                let snapshot: UIImage?
                if frame < motionFrames {
                    globe.eulerAngles = SCNVector3(0.15, Float(2 * Double.pi * Double(frame) / Double(motionFrames)), 0)
                    snapshot = renderer.snapshot(atTime: 0,
                                                 with: CGSize(width: globeSide, height: globeSide),
                                                 antialiasingMode: .multisampling4X)
                } else {
                    snapshot = nil
                }
                draw(into: buffer, size: size) {
                    if let snapshot {
                        bgImage.draw(in: CGRect(origin: .zero, size: size))
                        snapshot.draw(in: globeRect)
                        overlay.draw(in: CGRect(origin: .zero, size: size))
                    } else {
                        endFrame.draw(in: CGRect(origin: .zero, size: size))
                    }
                }
                while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(8)) }
                adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps)))
                let progress = Double(frame + 1) / Double(total)
                Task { @MainActor in onProgress(progress) }
            }

            input.markAsFinished()
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                writer.finishWriting { cont.resume() }
            }
        }.value
        guard writer.status == .completed else {
            Log.ui.error("Reel encode failed: \(writer.error?.localizedDescription ?? "unknown", privacy: .public)")
            throw writer.error ?? ReelError.encodeFailed
        }
        Log.ui.info("Reel ready: \(url.lastPathComponent, privacy: .public)")
        return url
    }

    // MARK: Scene (a trimmed RealisticGlobeView: no labels / pins / gestures)

    private static func makeScene(textures tex: GlobeTextureRenderer.Textures,
                                  atmosphereColor: UIColor = UIColor(red: 0.35, green: 0.55, blue: 0.95, alpha: 1),
                                  glowIntensity: Double = 0.9) -> (SCNScene, SCNNode, SCNNode) {
        let scene = SCNScene()

        let sphere = SCNSphere(radius: 1)
        sphere.segmentCount = 140
        let mat = sphere.firstMaterial!
        // Textures arrive pre-rendered (off-main, honoring the user's globe theme).
        mat.diffuse.contents = tex.diffuse
        mat.diffuse.mipFilter = .linear
        mat.emission.contents = tex.emission
        mat.emission.intensity = CGFloat(glowIntensity)
        mat.specular.contents = UIColor(white: 0.18, alpha: 1)
        mat.lightingModel = .blinn
        let globe = SCNNode(geometry: sphere)
        globe.eulerAngles = SCNVector3(0.15, 0, 0)
        scene.rootNode.addChildNode(globe)

        let halo = SCNSphere(radius: 1.04)
        halo.segmentCount = 96
        let haloMat = halo.firstMaterial!
        haloMat.diffuse.contents = UIColor.clear
        haloMat.emission.contents = atmosphereColor.withAlphaComponent(0.16)
        haloMat.lightingModel = .constant
        haloMat.isDoubleSided = true
        scene.rootNode.addChildNode(SCNNode(geometry: halo))

        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 38
        camera.position = SCNVector3(0, 0, 3.4)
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

        return (scene, globe, camera)
    }

    // MARK: Compositing helpers

    private static func gradientImage(colors: [UIColor], size: CGSize) -> UIImage {
        let cols = colors.isEmpty ? [UIColor.black, UIColor.black] : colors
        // scale 1: the video composites at exactly `size` pixels; the default screen scale (3x)
        // produced a ~71MB gradient that every one of the 180 frames downsampled from.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: cols.map { $0.cgColor } as CFArray, locations: nil) {
                cg.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
        }
    }

    /// Draw UIKit content into a BGRA pixel buffer (flips so UIImage top-left coords land correctly).
    nonisolated private static func draw(into buffer: CVPixelBuffer, size: CGSize, _ body: () -> Void) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer),
                                  width: Int(size.width), height: Int(size.height),
                                  bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                            | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(ctx)
        body()
        UIGraphicsPopContext()
    }
}
