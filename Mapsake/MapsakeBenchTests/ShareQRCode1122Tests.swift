import XCTest
import CoreImage
import UIKit
@testable import Mapsake

@MainActor
final class ShareQRCode1122Tests: XCTestCase {
    func testRepeatedPassportFootersReuseTheSameOfflineImage() throws {
        let first = try XCTUnwrap(ShareQRCode.image(for: .passport, dimension: 128))
        for _ in 0..<40 {
            XCTAssertTrue(ShareQRCode.image(for: .passport, dimension: 128) === first,
                          "Scrolling must not regenerate the same QR for every card body")
        }
    }

    func testCachedCodesRemainDistinctAndDecodeToTheirOriginalURLs() throws {
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        for campaign: ShareCampaign in [.passport, .reel, .rewind, .constellation, .travelDNA, .tripCapsule] {
            for size: CGFloat in [128, 256, 440] {
                let image = try XCTUnwrap(ShareQRCode.image(for: campaign, dimension: size))
                let ci = try XCTUnwrap(CIImage(image: image))
                let decoded = detector.features(in: ci).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
                XCTAssertEqual(decoded, [ShareAttribution.downloadURL(campaign).absoluteString])
                XCTAssertLessThanOrEqual(image.size.width, size)
            }
        }
        let small = try XCTUnwrap(ShareQRCode.image(for: .passport, dimension: 128))
        let large = try XCTUnwrap(ShareQRCode.image(for: .passport, dimension: 440))
        XCTAssertLessThan(small.size.width, large.size.width)
    }

    func testPassportFooterQRColdAndRepeatedRenderBenchmarks() throws {
        var image: UIImage?
        let prefix = UUID().uuidString
        var iteration = 0
        Bench.measure("share.qrCold@small", tier: .small, iterations: 10) {
            iteration += 1
            image = ShareQRCode.image(for: URL(string: "https://mapsake.app/d/passport?fixture=\(prefix)-\(iteration)")!, dimension: 128)
        }
        XCTAssertNotNil(image)
        _ = ShareQRCode.image(for: .passport, dimension: 128)
        Bench.measure("share.qrWarm@small", tier: .small, iterations: 20) {
            for _ in 0..<8 { image = ShareQRCode.image(for: .passport, dimension: 128) }
        }
        XCTAssertNotNil(image)
    }

    func testInvalidDimensionsFailClosedAndConcurrentReadersShareAnImage() throws {
        for dimension: CGFloat in [0, -1, .infinity, .nan, 100_000] {
            XCTAssertNil(ShareQRCode.image(for: .passport, dimension: dimension))
        }
        let expected = try XCTUnwrap(ShareQRCode.image(for: .passport, dimension: 192))
        DispatchQueue.concurrentPerform(iterations: 32) { _ in
            XCTAssertTrue(ShareQRCode.image(for: .passport, dimension: 192) === expected)
        }
    }
}
