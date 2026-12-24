import XCTest
import MapKit
import UIKit
@testable import Mapsake

@MainActor
final class BoundaryFlagRendererTests: XCTestCase {
    func testRegionalFlagCreditsAreAvailableOffline() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt"))
        let notices = try String(contentsOf: url, encoding: .utf8)
        let records = notices.components(separatedBy: "\n\n").filter {
            $0.contains("https://commons.wikimedia.org/wiki/File:")
        }
        let codes = records.map { String($0.prefix(while: { !$0.isWhitespace })) }
        XCTAssertEqual(codes.count, 219)
        XCTAssertEqual(Set(codes).count, codes.count)
        for code in codes {
            XCTAssertNotNil(stateFlatFlagImage(code.replacingOccurrences(of: "-", with: ".")), code)
        }
    }

    func testServiceSymbolsAreAvailableWithoutOptionalArtwork() {
        let services = [
            "airbnb", "apple_calendar", "discord", "expedia", "files", "flightradar24",
            "flighty", "foreflight", "github", "google_calendar", "immich", "nomadlist",
            "photos", "polarsteps", "skratch", "tripit", "tripsy", "twitch", "visited", "x", "yandex_disk"
        ]
        for service in services {
            let symbol = ServiceIcon.symbol(for: "logo_" + service)
            XCTAssertNotEqual(symbol, "square.and.arrow.down", service)
            XCTAssertNotNil(UIImage(systemName: symbol), service)
        }
    }

    func testFlagGeometryIsPreparedOnceBeforeConcurrentTileDrawing() throws {
        let fixture = FlagRendererFixture()
        let original = try XCTUnwrap(fixture.renderer.path,
            "Geometry must be prepared before MapKit starts concurrent tile draws")
        let pixels = fixture.drawPixels()
        for _ in 0..<20 {
            XCTAssertEqual(fixture.drawPixels(), pixels)
            XCTAssertTrue(fixture.renderer.path === original,
                "Drawing a tile must not replace the renderer's shared path")
        }
        XCTAssertEqual(fixture.overlay.polygons.count, 2)
        XCTAssertEqual(fixture.overlay.polygons.first?.interiorPolygons?.count, 1)
    }

    func testBoundaryFlagsPreserveHolesIslandsAndOutsideClipping() {
        let fixture = FlagRendererFixture()
        let pixels = fixture.drawPixels()
        XCTAssertGreaterThan(fixture.alpha(in: pixels, latitude: 1, longitude: 1), 0)
        XCTAssertEqual(fixture.alpha(in: pixels, latitude: 5, longitude: 5), 0, "Lake/hole")
        XCTAssertEqual(fixture.alpha(in: pixels, latitude: 5, longitude: 11), 0, "Outside")
        XCTAssertGreaterThan(fixture.alpha(in: pixels, latitude: 1, longitude: 13), 0, "Island")
    }

    func testConcurrentTilesMatchSerialDrawingWhileSharingOneRenderer() {
        let fixture = FlagRendererFixture()
        let expected = fixture.drawPixels()
        let mismatches = FlagRendererFailures()
        DispatchQueue.concurrentPerform(iterations: 256) { _ in
            if fixture.drawPixels() != expected { mismatches.record() }
        }
        XCTAssertEqual(mismatches.count, 0)
    }

    func testConcurrentRestylingAndDrawingKeepsGeometryIntact() throws {
        let fixture = FlagRendererFixture()
        let original = try XCTUnwrap(fixture.renderer.path)
        DispatchQueue.concurrentPerform(iterations: 256) { index in
            if index % 3 == 0 {
                fixture.renderer.lensColor = index.isMultiple(of: 2) ? .systemBlue : .systemRed
                fixture.renderer.atlasStyle = index.isMultiple(of: 2) ? .fill : .outline
            }
            _ = fixture.drawPixels()
        }
        XCTAssertTrue(fixture.renderer.path === original)
        XCTAssertEqual(fixture.overlay.fillUIColor, .clear, "Rendering must not rewrite source metadata")
    }

    func testConcurrentFlagTileRenderingBenchmark() {
        for (tier, points) in [(BenchFixtures.Tier.small, 100), (.medium, 1_000), (.stress, 10_000)]
        where BenchTiers.includes(tier) {
            let fixture = FlagRendererFixture(pointCount: points)
            Bench.measure("atlas.boundaryFlags.draw@\(tier.rawValue)", op: "atlas.boundaryFlags.draw",
                tier: tier, iterations: 3, warmup: 1) {
                DispatchQueue.concurrentPerform(iterations: 64) { _ in _ = fixture.drawPixels() }
            }
        }
    }
}

/// MapKit explicitly permits concurrent draw callbacks. Each invocation owns its bitmap/context;
/// only the immutable geometry/image and synchronized renderer style are shared.
nonisolated private final class FlagRendererFixture: @unchecked Sendable {
    let overlay: ColoredMultiPolygon
    let renderer: FlagFilledMultiPolygonRenderer
    let bounds: CGRect
    private let size = 96

    init(pointCount: Int? = nil) {
        func polygon(_ coordinates: [(Double, Double)], holes: [MKPolygon]? = nil) -> MKPolygon {
            let points = coordinates.map { CLLocationCoordinate2D(latitude: $0.0, longitude: $0.1) }
            return points.withUnsafeBufferPointer {
                MKPolygon(coordinates: $0.baseAddress!, count: $0.count, interiorPolygons: holes)
            }
        }
        if let pointCount {
            let ring = (0..<pointCount).map { index -> (Double, Double) in
                let angle = Double(index) * 2 * .pi / Double(pointCount)
                return (5 + sin(angle) * 5, 5 + cos(angle) * 5)
            }
            overlay = ColoredMultiPolygon([polygon(ring)])
        } else {
            let hole = polygon([(3, 3), (7, 3), (7, 7), (3, 7)])
            let mainland = polygon([(0, 0), (10, 0), (10, 10), (0, 10)], holes: [hole])
            let island = polygon([(0, 12), (2, 12), (2, 14), (0, 14)])
            overlay = ColoredMultiPolygon([mainland, island])
        }
        overlay.fillUIColor = .clear
        let bitmap = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8,
            bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        bitmap.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        renderer = FlagFilledMultiPolygonRenderer(
            overlay: overlay, flagImage: UIImage(cgImage: bitmap.makeImage()!), style: .fill)
        bounds = renderer.rect(for: overlay.boundingMapRect)
    }

    func drawPixels() -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: size, height: size,
                bitsPerComponent: 8, bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
            context.scaleBy(x: CGFloat(size) / bounds.width, y: CGFloat(size) / bounds.height)
            context.translateBy(x: -bounds.minX, y: -bounds.minY)
            renderer.draw(overlay.boundingMapRect, zoomScale: CGFloat(size) / bounds.width, in: context)
        }
        return bytes
    }

    func alpha(in bytes: [UInt8], latitude: Double, longitude: Double) -> UInt8 {
        let point = renderer.point(for: MKMapPoint(CLLocationCoordinate2D(latitude: latitude, longitude: longitude)))
        let x = min(size - 1, max(0, Int((point.x - bounds.minX) * CGFloat(size) / bounds.width)))
        let y = min(size - 1, max(0, Int((point.y - bounds.minY) * CGFloat(size) / bounds.height)))
        // Core Graphics' user-space origin is bottom-left, but bitmap storage starts at the
        // top row. Without this conversion an asymmetric island is sampled outside its bounds.
        return bytes[((size - 1 - y) * size + x) * 4 + 3]
    }
}

nonisolated private final class FlagRendererFailures: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func record() { lock.withLock { value += 1 } }
}
