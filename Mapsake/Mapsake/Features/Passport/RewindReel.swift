//
//  RewindReel.swift
//  Mapsake
//
//  The shareable Rewind video: a 1080x1920 H.264 MP4 of the map drawing itself in
//  chronological order, with the year, running counters, and the brand mark. Same
//  AVAssetWriter pipeline as the passport globe reel, but frames are drawn with
//  CoreGraphics (country polygons from CountryGeometryStore) instead of SceneKit.
//

import AVFoundation
import CoreLocation
import OSLog
import UIKit

nonisolated enum RewindReel {
    enum ReelError: Error { case noPool, noBuffer, encodeFailed }

    /// Render the full rewind. Reveal phase scales with the number of events (6-20s), the finished
    /// map holds briefly, then a scannable end frame closes the reel. Runs off-main; `onProgress`
    /// is delivered on the main actor.
    static func make(timeline: RewindTimeline,
                     accent: (r: Double, g: Double, b: Double),
                     size: CGSize = CGSize(width: 1080, height: 1920),
                     fps: Int = 30,
                     onProgress: @escaping @MainActor (Double) -> Void = { _ in }) async throws -> URL {
        let events = timeline.events
        let reveal = max(6.0, min(20.0, Double(events.count) * 0.4))
        let hold = 1.2
        let endDuration = 1.8

        return try await Task.detached(priority: .userInitiated) {
            try await Log.measure("rewind.render") {
                try await render(timeline: timeline, accent: accent, size: size, fps: fps,
                                 reveal: reveal, hold: hold, endDuration: endDuration,
                                 onProgress: onProgress)
            }
        }.value
    }

    private static func render(timeline: RewindTimeline,
                               accent: (r: Double, g: Double, b: Double),
                               size: CGSize, fps: Int, reveal: Double, hold: Double, endDuration: Double,
                               onProgress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let events = timeline.events
        let accentColor = UIColor(red: accent.r, green: accent.g, blue: accent.b, alpha: 1)
        let qrCode = ShareQRCode.image(for: .rewind, dimension: 120)
        let endFrame = ShareEndFrame.image(size: size, campaign: .rewind, accent: accentColor)

        // Geometry: project every country into the map rect once (CGPath per ISO).
        let store = CountryGeometryStore.shared
        store.loadIfNeeded()
        let mapRect = CGRect(x: 40, y: 640, width: size.width - 80, height: (size.width - 80) / 2)
        let s = mapRect.width / 360
        func projected(_ iso: String) -> CGPath {
            let path = CGMutablePath()
            for ring in store.overlayRings(iso2: iso) where ring.count > 2 {
                path.move(to: CGPoint(x: mapRect.minX + (ring[0].longitude + 180) * s,
                                      y: mapRect.minY + (90 - ring[0].latitude) * s))
                for c in ring.dropFirst() {
                    path.addLine(to: CGPoint(x: mapRect.minX + (c.longitude + 180) * s,
                                             y: mapRect.minY + (90 - c.latitude) * s))
                }
                path.closeSubpath()
            }
            return path
        }
        var drawn = Set<String>()
        let revealPaths: [(index: Int, path: CGPath)] = events.enumerated().compactMap {
            drawn.insert($0.element.iso).inserted ? ($0.offset, projected($0.element.iso)) : nil
        }

        // Static base: background gradient, all land in gray, title block, brand mark.
        let base = UIGraphicsImageRenderer(size: size, format: {
            let f = UIGraphicsImageRendererFormat()
            f.scale = 1; f.opaque = true
            return f
        }()).image { ctx in
            let colors = [UIColor(red: 0.05, green: 0.06, blue: 0.10, alpha: 1).cgColor, UIColor.black.cgColor]
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: colors as CFArray, locations: [0, 1])!
            ctx.cgContext.drawLinearGradient(gradient, start: .zero,
                                             end: CGPoint(x: 0, y: size.height), options: [])
            ctx.cgContext.setFillColor(UIColor(white: 0.20, alpha: 1).cgColor)
            for iso in store.ringsByISO2.keys {
                ctx.cgContext.addPath(projected(iso))
            }
            ctx.cgContext.fillPath()

            drawCentered(String(localized: "Rewind").uppercased(), size: size, y: 470,
                         font: .systemFont(ofSize: 30, weight: .bold), color: accentColor, kern: 8)
            drawCentered(timeline.year.map { String($0) } ?? String(localized: "My map, drawn in order"), size: size, y: 520,
                         font: .systemFont(ofSize: 54, weight: .bold), color: .white)
            // Brand mark: "Mapsake" + accent dot.
            let brand = NSMutableAttributedString(
                string: "Mapsake",
                attributes: [.font: UIFont.systemFont(ofSize: 40, weight: .semibold), .foregroundColor: UIColor.white])
            brand.append(NSAttributedString(
                string: ".",
                attributes: [.font: UIFont.systemFont(ofSize: 40, weight: .semibold), .foregroundColor: accentColor]))
            let brandSize = brand.size()
            brand.draw(at: CGPoint(x: (size.width - brandSize.width) / 2, y: 1770))
            if let qrCode {
                let quiet = CGRect(x: size.width - 162, y: 1700, width: 130, height: 130)
                UIColor.white.setFill()
                UIBezierPath(roundedRect: quiet, cornerRadius: 14).fill()
                qrCode.draw(in: quiet.insetBy(dx: 7, dy: 7))
            }
        }

        // Writer (same setup as the globe reel).
        let url = TemporaryFileStore.makeURL(prefix: "rewind", pathExtension: "mp4")
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        defer {
            if writer.status == .writing { writer.cancelWriting() }
            if writer.status != .completed { TemporaryFileStore.remove(url) }
        }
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
        guard writer.canAdd(input) else { throw ReelError.encodeFailed }
        writer.add(input)
        guard writer.startWriting() else { throw ReelError.encodeFailed }
        writer.startSession(atSourceTime: .zero)

        let total = max(1, Int((reveal + hold + endDuration) * Double(fps)))
        for frame in 0..<total {
            guard let pool = adaptor.pixelBufferPool else { throw ReelError.noPool }
            var pbOut: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pbOut)
            guard let buffer = pbOut else { throw ReelError.noBuffer }

            let t = Double(frame) / Double(fps)
            let p = min(1, t / reveal)
            let eventIndex = p * Double(events.count)

            draw(into: buffer, size: size) {
                if t >= reveal + hold {
                    endFrame.draw(in: CGRect(origin: .zero, size: size))
                    return
                }
                base.draw(in: CGRect(origin: .zero, size: size))
                guard let cg = UIGraphicsGetCurrentContext() else { return }
                for (index, path) in revealPaths {
                    let d = eventIndex - Double(index)
                    guard d >= 0 else { break }
                    let alpha = min(1, 0.25 + d * 0.75)
                    cg.setFillColor(accentColor.withAlphaComponent(alpha).cgColor)
                    cg.addPath(path)
                    cg.fillPath()
                }
                let shown = timeline.revealed(at: eventIndex)
                let i = min(events.count - 1, max(0, Int(eventIndex.rounded(.down))))
                if !events.isEmpty {
                    let label = timeline.year == nil ? String(events[i].year) :
                        events[i].date.formatted(date: .abbreviated, time: .omitted)
                    drawCentered(label, size: size, y: 1230,
                                 font: .monospacedDigitSystemFont(ofSize: timeline.year == nil ? 110 : 68, weight: .bold), color: .white)
                    if let summary = timeline.summary {
                        drawCentered(summary, size: size, y: 1480, font: .systemFont(ofSize: 30, weight: .medium), color: .white)
                    }
                    drawCentered(rewindCounters(shown.countries, shown.continents),
                                 size: size, y: 1380,
                                 font: .systemFont(ofSize: 44, weight: .medium),
                                 color: UIColor(white: 1, alpha: 0.7))
                }
            }

            let deadline = ContinuousClock.now + .seconds(10)
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, ContinuousClock.now < deadline else { throw ReelError.encodeFailed }
                try await Task.sleep(for: .milliseconds(8))
            }
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))) else { throw ReelError.encodeFailed }
            let done = Double(frame + 1) / Double(total)
            Task { @MainActor in onProgress(done) }
        }

        input.markAsFinished()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writer.finishWriting { cont.resume() }
        }
        guard writer.status == .completed else { throw ReelError.encodeFailed }
        Log.data.info("Rewind reel finished: \(total) frames")
        return url
    }

    /// Lock a pixel buffer, wrap it in a UIKit drawing context (flipped to top-left), run `body`.
    private static func draw(into buffer: CVPixelBuffer, size: CGSize, _ body: () -> Void) {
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

    /// "12 countries · 3 continents", with each half properly pluralized.
    static func rewindCounters(_ countries: Int, _ continents: Int) -> String {
        String(localized: "\(countries) countries") + " · " + String(localized: "\(continents) continents")
    }

    private static func drawCentered(_ text: String, size: CGSize, y: CGFloat,
                                     font: UIFont, color: UIColor, kern: CGFloat = 0) {
        let attributed = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color, .kern: kern,
        ])
        let textSize = attributed.size()
        attributed.draw(at: CGPoint(x: (size.width - textSize.width) / 2, y: y))
    }
}
