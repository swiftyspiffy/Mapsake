import AVFoundation
import CoreLocation
import OSLog
import UIKit

nonisolated enum MaplightReel {
    enum ReelError: Error { case noPool, noBuffer, encodeFailed }

    static func make(
        origins: [MaplightOrigin], snapshot: MaplightCoverageSnapshot,
        size: CGSize = CGSize(width: 1080, height: 1920), fps: Int = 30,
        onProgress: @escaping @MainActor (Double) -> Void = { _ in }
    ) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            try await render(
                origins: origins, snapshot: snapshot, size: size, fps: fps,
                onProgress: onProgress)
        }.value
    }

    private static func render(
        origins: [MaplightOrigin], snapshot: MaplightCoverageSnapshot,
        size: CGSize, fps: Int,
        onProgress: @escaping @MainActor (Double) -> Void
    ) async throws -> URL {
        let calendar = Calendar(identifier: .gregorian)
        var dated = Dictionary(grouping: origins.filter { $0.earliestDate != nil }) {
            calendar.component(.year, from: $0.earliestDate!)
        }
        let undated = origins.filter { $0.earliestDate == nil }
        var groups = dated.keys.sorted().map { (label: String($0), origins: dated.removeValue(forKey: $0) ?? []) }
        if !undated.isEmpty { groups.append((String(localized: "Undated"), undated)) }
        if groups.isEmpty { groups = [(String(localized: "All Time"), origins)] }

        let mapRect = CGRect(x: 40, y: 600, width: size.width - 80, height: (size.width - 80) / 2)
        let store = CountryGeometryStore.shared
        store.loadIfNeeded()
        let scale = mapRect.width / 360
        func point(_ origin: MaplightOrigin) -> CGPoint {
            let coordinate = origin.coordinate
            return CGPoint(
                x: mapRect.minX + (coordinate.longitude + 180) * scale,
                y: mapRect.minY + (90 - coordinate.latitude) * scale)
        }
        func projected(_ rings: [[CLLocationCoordinate2D]]) -> CGPath {
            let path = CGMutablePath()
            for ring in rings where ring.count > 2 {
                path.move(to: CGPoint(
                    x: mapRect.minX + (ring[0].longitude + 180) * scale,
                    y: mapRect.minY + (90 - ring[0].latitude) * scale))
                for coordinate in ring.dropFirst() {
                    path.addLine(to: CGPoint(
                        x: mapRect.minX + (coordinate.longitude + 180) * scale,
                        y: mapRect.minY + (90 - coordinate.latitude) * scale))
                }
                path.closeSubpath()
            }
            return path
        }
        let landPaths = store.ringsByISO2.values.map(projected)
        let renderFormat = UIGraphicsImageRendererFormat()
        renderFormat.scale = 1
        renderFormat.opaque = true
        let base = UIGraphicsImageRenderer(size: size, format: renderFormat).image { renderer in
            let context = renderer.cgContext
            let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [UIColor(red: 0.04, green: 0.05, blue: 0.10, alpha: 1).cgColor,
                         UIColor.black.cgColor] as CFArray,
                locations: [0, 1])!
            context.drawLinearGradient(
                gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            context.setFillColor(UIColor(white: 0.13, alpha: 1).cgColor)
            for path in landPaths { context.addPath(path) }
            context.fillPath()
            drawCentered("MAPLIGHT", size: size, y: 410,
                         font: .systemFont(ofSize: 30, weight: .black), color: .orange, kern: 8)
            drawCentered(String(localized: "Your photos light up the world"), size: size, y: 470,
                         font: .systemFont(ofSize: 52, weight: .bold), color: .white)
            drawCentered("Mapsake.", size: size, y: 1770,
                         font: .systemFont(ofSize: 38, weight: .semibold), color: .white)
        }
        let endFrame = ShareEndFrame.image(size: size, campaign: .rewind, accent: .orange)

        let url = TemporaryFileStore.makeURL(prefix: "maplight", pathExtension: "mp4")
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height),
            ])
        guard writer.canAdd(input) else { throw ReelError.encodeFailed }
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let reveal = 8.0, hold = 1.0, endDuration = 2.0
        let total = Int((reveal + hold + endDuration) * Double(fps))
        var cumulative: [MaplightOrigin] = []
        var renderedGroup = -1
        var mapFrame = base

        for frame in 0..<total {
            guard let pool = adaptor.pixelBufferPool else { throw ReelError.noPool }
            var output: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &output)
            guard let buffer = output else { throw ReelError.noBuffer }
            let time = Double(frame) / Double(fps)
            let progress = min(1, time / reveal)
            let groupIndex = min(groups.count - 1, Int(progress * Double(groups.count)))
            if groupIndex != renderedGroup {
                if groupIndex >= renderedGroup + 1 {
                    for index in (renderedGroup + 1)...groupIndex {
                        cumulative.append(contentsOf: groups[index].origins)
                    }
                }
                renderedGroup = groupIndex
                mapFrame = UIGraphicsImageRenderer(size: size, format: renderFormat).image { renderer in
                    base.draw(in: CGRect(origin: .zero, size: size))
                    let context = renderer.cgContext
                    for origin in cumulative {
                        let center = point(origin)
                        let radius: CGFloat = 18
                        if let gradient = CGGradient(
                            colorsSpace: CGColorSpaceCreateDeviceRGB(),
                            colors: [UIColor.yellow.cgColor,
                                     UIColor.orange.withAlphaComponent(0).cgColor] as CFArray,
                            locations: [0, 1]) {
                            context.drawRadialGradient(
                                gradient, startCenter: center, startRadius: 0,
                                endCenter: center, endRadius: radius, options: [])
                        }
                    }
                    drawCentered(groups[groupIndex].label, size: size, y: 1210,
                                 font: .monospacedDigitSystemFont(ofSize: 108, weight: .bold),
                                 color: .white)
                    drawCentered(
                        "\(cumulative.count) origins · \(snapshot.radius.label)",
                        size: size, y: 1360,
                        font: .systemFont(ofSize: 40, weight: .medium),
                        color: UIColor.white.withAlphaComponent(0.72))
                }
            }
            draw(into: buffer, size: size) {
                (time >= reveal + hold ? endFrame : mapFrame)
                    .draw(in: CGRect(origin: .zero, size: size))
            }
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(8))
            }
            adaptor.append(
                buffer,
                withPresentationTime: CMTime(
                    value: CMTimeValue(frame), timescale: CMTimeScale(fps)))
            Task { @MainActor in onProgress(Double(frame + 1) / Double(total)) }
        }
        input.markAsFinished()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        guard writer.status == .completed else { throw ReelError.encodeFailed }
        Log.data.info("Maplight reel finished: \(total, privacy: .public) frames")
        return url
    }

    private static func draw(into buffer: CVPixelBuffer, size: CGSize, _ body: () -> Void) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width),
            height: Int(size.height), bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        body()
        UIGraphicsPopContext()
    }

    private static func drawCentered(
        _ text: String, size: CGSize, y: CGFloat, font: UIFont,
        color: UIColor, kern: CGFloat = 0
    ) {
        let attributed = NSAttributedString(
            string: text,
            attributes: [.font: font, .foregroundColor: color, .kern: kern])
        let measured = attributed.size()
        attributed.draw(at: CGPoint(x: (size.width - measured.width) / 2, y: y))
    }
}
