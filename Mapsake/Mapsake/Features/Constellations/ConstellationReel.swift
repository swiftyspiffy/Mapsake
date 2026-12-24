//
//  ConstellationReel.swift
//  Mapsake
//
//  The constellation as a video: one slow, full rotation of the 3D cloud rendered to a
//  1080x1920 H.264 MP4 for Instagram stories, on the RewindReel AVAssetWriter pattern (frames
//  drawn with CoreGraphics into a pixel-buffer pool, entirely off-main). Nodes are radial-
//  gradient glows, threads additive lines (plusLighter), both depth-scaled by the rotated z.
//

import Foundation
import SwiftUI
import UIKit
import AVFoundation
import CoreVideo
import OSLog

nonisolated enum ConstellationReel {
    static let size = CGSize(width: 1080, height: 1920)
    static let fps = 30
    static let seconds = 8.0

    struct Node: Sendable { let point: ConstellationPoint; let radius: CGFloat }
    struct Line: Sendable { let a: ConstellationPoint; let b: ConstellationPoint; let color: (r: CGFloat, g: CGFloat, b: CGFloat) }

    /// Render the rotating constellation. `title` / `subtitle` arrive pre-localized (this enum
    /// draws text, it does not compose copy). Returns the MP4's temporary URL.
    static func make(threads: [ConstellationThread],
                     layout: [String: ConstellationPoint],
                     title: String, subtitle: String,
                     onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        var weights: [String: Int] = [:]
        for t in threads { for k in t.placeKeys { weights[k, default: 0] += 1 } }
        let nodes: [Node] = layout.map { key, p in
            Node(point: p, radius: 7 + CGFloat(min(weights[key] ?? 1, 4)) * 4)
        }
        let lines: [Line] = threads.flatMap { thread -> [Line] in
            let ui = UIColor(threadTint(thread))
            var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
            ui.getRed(&r, green: &g, blue: &b, alpha: &a)
            var out: [Line] = []
            for n in 1..<thread.placeKeys.count {
                guard let p1 = layout[thread.placeKeys[n - 1]], let p2 = layout[thread.placeKeys[n]] else { continue }
                out.append(Line(a: p1, b: p2, color: (r, g, b)))
            }
            return out
        }

        let url = TemporaryFileStore.makeURL(prefix: "constellation-reel", pathExtension: "mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let total = Int(seconds * Double(fps))
        for frame in 0..<total {
            guard let pool = adaptor.pixelBufferPool else { throw ReelError.noPool }
            var pbOut: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pbOut)
            guard let buffer = pbOut else { throw ReelError.noBuffer }
            let angle = Double(frame) / Double(total) * 2 * .pi
            draw(into: buffer, angle: angle, nodes: nodes, lines: lines, title: title, subtitle: subtitle)
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(8))
            }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps)))
            if frame % 12 == 0 { onProgress(Double(frame) / Double(total)) }
            if Task.isCancelled { break }
        }
        input.markAsFinished()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writer.finishWriting { cont.resume() }
        }
        onProgress(1)
        Log.constellations.info("Reel rendered: \(total) frames")
        return url
    }

    enum ReelError: Error { case noPool, noBuffer }

    private static func threadTint(_ thread: ConstellationThread) -> Color {
        switch thread.family {
        case .motif(let m): m.tint
        case .visualEcho: .white
        case .ritual: .yellow
        case .light(let l): l.tint
        }
    }

    private static func draw(into buffer: CVPixelBuffer, angle: Double,
                             nodes: [Node], lines: [Line], title: String, subtitle: String) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              let ctx = CGContext(data: base,
                                  width: Int(size.width), height: Int(size.height),
                                  bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                      | CGBitmapInfo.byteOrder32Little.rawValue) else { return }

        // Background gradient.
        let colors = [UIColor(red: 0.03, green: 0.04, blue: 0.11, alpha: 1).cgColor,
                      UIColor.black.cgColor] as CFArray
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size.height),
                               end: CGPoint(x: 0, y: 0), options: [])

        let sinA = sin(angle), cosA = cos(angle)
        func project(_ p: ConstellationPoint) -> (point: CGPoint, depth: CGFloat) {
            let rx = p.x * cosA + p.z * sinA
            let rz = -p.x * sinA + p.z * cosA
            let s = 1.7 / (2.4 - rz)           // simple perspective
            let scale = min(size.width, size.height) * 0.42
            // CG origin is bottom-left; flip y so the cloud reads upright.
            return (CGPoint(x: size.width / 2 + rx * scale * s,
                            y: size.height * 0.52 + p.y * scale * s),
                    CGFloat(s))
        }

        ctx.setBlendMode(.plusLighter)
        ctx.setLineWidth(2.2)
        for line in lines {
            let a = project(line.a), b = project(line.b)
            let depth = (a.depth + b.depth) / 2
            ctx.setStrokeColor(CGColor(red: line.color.r, green: line.color.g, blue: line.color.b,
                                       alpha: 0.5 * depth))
            ctx.move(to: a.point)
            ctx.addLine(to: b.point)
            ctx.strokePath()
        }
        for node in nodes.sorted(by: { project($0.point).depth < project($1.point).depth }) {
            let p = project(node.point)
            let r = node.radius * p.depth * 1.6
            let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                  colors: [UIColor.white.withAlphaComponent(0.95 * p.depth).cgColor,
                                           UIColor.white.withAlphaComponent(0).cgColor] as CFArray,
                                  locations: [0, 1])!
            ctx.drawRadialGradient(glow, startCenter: p.point, startRadius: r * 0.15,
                                   endCenter: p.point, endRadius: r, options: [])
        }
        ctx.setBlendMode(.normal)

        // Title block (UIKit text needs the flipped coordinate dance).
        UIGraphicsPushContext(ctx)
        ctx.saveGState()
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 54, weight: .bold),
            .foregroundColor: UIColor.white,
        ]
        let subtitleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 30, weight: .medium),
            .foregroundColor: UIColor.white.withAlphaComponent(0.65),
        ]
        let titleString = NSAttributedString(string: title, attributes: titleAttrs)
        let subtitleString = NSAttributedString(string: subtitle, attributes: subtitleAttrs)
        titleString.draw(at: CGPoint(x: (size.width - titleString.size().width) / 2, y: 150))
        subtitleString.draw(at: CGPoint(x: (size.width - subtitleString.size().width) / 2, y: 224))
        let brand = NSAttributedString(string: "Mapsake", attributes: [
            .font: UIFont.systemFont(ofSize: 34, weight: .semibold),
            .foregroundColor: UIColor.white.withAlphaComponent(0.8),
        ])
        brand.draw(at: CGPoint(x: (size.width - brand.size().width) / 2, y: size.height - 170))
        ctx.restoreGState()
        UIGraphicsPopContext()
    }
}
