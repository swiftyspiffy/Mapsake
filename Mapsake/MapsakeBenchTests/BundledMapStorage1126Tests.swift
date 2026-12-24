import CryptoKit
import Foundation
import XCTest
@testable import Mapsake

@MainActor
final class BundledMapStorage1126Tests: XCTestCase {
    // Hashes of the shipped build-104 canonical bytes. Compression must not round a coordinate,
    // drop a territory, change grid coverage, or alter a park/time-zone identifier.
    private let resources: [(String, Int, String)] = [
        ("countries-10m.geojson", 6_563_198, "5044296b0322f24c4621fdd9b9a9fd751748cc860e1ff0d372c9a653880230d8"),
        ("states-10m.geojson", 5_121_240, "51f7baea02e445cf4fdd2a5d805f0a80b2ea58de315abb1616b0de4736aea5b7"),
        ("timezones-1970-2026c.geojson", 1_435_228, "ead0b833b04ce05bdbaad6396129b0a7d7313e2538d3c0620a44e7bdb9626d3b"),
        ("maplight-land-grid-v1.json", 2_256_851, "42126e408023743685631eedad5da08ee55a017b56b5efff82ba54092cff71a0"),
        ("featured-destination-boundaries.json", 1_195_913, "ad7cb1760c821506610d6c036d4b2d707a9a60062d1cfdfb54a1dc030341c597"),
    ]

    func testPackagedMapsAreSmallerAndExactlyMatchPreviouslyShippedBytes() throws {
        var compressedTotal = 0
        for (name, count, hash) in resources {
            let packed = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "lzfse"), name)
            XCTAssertNil(Bundle.main.url(forResource: name, withExtension: nil), "Do not ship both copies: \(name)")
            let bytes = try Data(contentsOf: packed)
            compressedTotal += bytes.count
            let restored = try (bytes as NSData).decompressed(using: .lzfse) as Data
            XCTAssertEqual(restored.count, count, name)
            XCTAssertEqual(SHA256.hash(data: restored).map { String(format: "%02x", $0) }.joined(), hash, name)
            XCTAssertEqual(try BundledMapData.load(name), restored, "Production loader: \(name)")
        }
        XCTAssertLessThan(compressedTotal, 8_000_000, "Lossless storage reduction must be material")
    }

    func testColdResourceReadAndDecompressionBenchmarks() throws {
        guard BenchTiers.includes(.medium) else { return }
        for (name, count, _) in resources {
            var restored: Data?
            try Bench.measure("storage.mapResourceDecode.\(name)@medium", op: "storage.mapResourceDecode", tier: .medium,
                              iterations: 5, warmup: 1) {
                restored = try BundledMapData.load(name)
            }
            XCTAssertEqual(restored?.count, count)
        }
    }

    func testOlderBundleFallbackAndCorruptPackedResourceDoNotWriteFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("resource-test-\(UUID()).bundle")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let plain = root.appendingPathComponent("fixture.geojson")
        let payload = Data("{\"features\":[]}".utf8)
        try payload.write(to: plain)
        let corrupt = root.appendingPathComponent("broken.geojson.lzfse")
        try Data([1, 2, 3]).write(to: corrupt)
        let bundle = try XCTUnwrap(Bundle(url: root))
        XCTAssertEqual(try BundledMapData.load("fixture.geojson", bundle: bundle), payload)
        XCTAssertThrowsError(try BundledMapData.load("missing.json", bundle: bundle))
        XCTAssertNotNil(bundle.url(forResource: "broken.geojson", withExtension: "lzfse"))
        XCTAssertThrowsError(try BundledMapData.load("broken.geojson", bundle: bundle))
        XCTAssertEqual(try Data(contentsOf: plain), payload)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: root.path)),
                       ["fixture.geojson", "broken.geojson.lzfse"])
    }
}
