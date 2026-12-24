// Deterministic, generated media for disposable TV simulators. No personal images.
// xcrun swift ci/tv-photo-fixtures.swift /tmp/mapsake-tv-media
import AppKit
import ImageIO
import UniformTypeIdentifiers

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let cities: [(String, Double, Double)] = [("Paris", 48.8566, 2.3522), ("Berlin", 52.52, 13.405), ("Tokyo", 35.6762, 139.6503)]
for (cityIndex, city) in cities.enumerated() {
    for day in 0..<4 {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1920, pixelsHigh: 1080,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        // Repeat four annual scenes at each place. Real Vision feature prints and
        // the shared engine's three-year ritual rule both have independent evidence.
        NSGradient(starting: NSColor(calibratedHue: CGFloat(day) / 4, saturation: 0.65, brightness: 0.75, alpha: 1),
                   ending: .black)!.draw(in: NSRect(x: 0, y: 0, width: 1920, height: 1080), angle: 90)
        NSColor.white.withAlphaComponent(0.3).setFill()
        NSBezierPath(ovalIn: NSRect(x: 250 + day * 280, y: 380, width: 350, height: 350)).fill()
        let text = "Mapsake QA · \(day + 1)" as NSString
        text.draw(at: NSPoint(x: 120, y: 140), withAttributes: [.font: NSFont.systemFont(ofSize: 76, weight: .bold), .foregroundColor: NSColor.white])
        NSGraphicsContext.restoreGraphicsState()
        let url = output.appendingPathComponent("\(cityIndex)-\(day).jpg")
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        let hour = cityIndex == 2 ? "03" : "12"
        let date = "\(2021 + day):06:10 \(hour):00:00"
        CGImageDestinationAddImage(destination, bitmap.cgImage!, [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: city.1,
                kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: city.2,
                kCGImagePropertyGPSLongitudeRef: "E"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: date,
                kCGImagePropertyExifOffsetTimeOriginal: "+00:00"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Mapsake", kCGImagePropertyTIFFModel: "QA Camera"]
        ] as CFDictionary)
        precondition(CGImageDestinationFinalize(destination))
    }
}
print("Generated 12 located, dated QA images")
