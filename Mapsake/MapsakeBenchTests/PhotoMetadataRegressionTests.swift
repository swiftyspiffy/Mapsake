//
//  PhotoMetadataRegressionTests.swift
//  MapsakeBenchTests
//
//  Field regressions reported against photo import: cloud-only camera metadata and revoked
//  limited-library access must have deterministic, testable behavior.
//

import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Mapsake

final class PhotoMetadataRegressionTests: XCTestCase {
    func testOriginalPhotoDataProvidesCameraModelWithoutEditingInput() throws {
        let bytes = NSMutableData()
        let output = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil))
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let properties = [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Test Camera"]]
        CGImageDestinationAddImage(output, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(output))
        XCTAssertEqual(PhotoDeviceMetadataResolver.model(from: bytes as Data), "Test Camera")
        XCTAssertNil(PhotoDeviceMetadataResolver.model(from: Data([0, 1, 2])))
    }

    func testCameraModelUsesTIFFMetadataWhenPresent() {
        XCTAssertEqual(
            PhotoDeviceMetadataResolver.normalizedModel(
                tiffModel: "iPhone 17 Pro",
                lensModel: "Apple iPhone 17 Pro back triple camera 6.8mm f/1.78"
            ),
            "iPhone 17 Pro"
        )
    }

    func testCameraModelFallsBackToRecognizedLensMetadata() {
        XCTAssertEqual(
            PhotoDeviceMetadataResolver.normalizedModel(
                tiffModel: nil,
                lensModel: "Apple iPhone 15 Pro back triple camera 6.765mm f/1.78"
            ),
            "iPhone 15 Pro"
        )
        XCTAssertNil(PhotoDeviceMetadataResolver.normalizedModel(
            tiffModel: nil,
            lensModel: "24-70mm F2.8 DG DN | Art 019"
        ))
    }

    func testLimitedPhotosPolicyHidesRevokedAppleAssetsButKeepsRemoteSources() {
        let snapshot = PhotoAccessSnapshot(
            level: .limited,
            accessibleAssetIDs: ["apple-visible"],
            updatedAt: .now
        )

        XCTAssertEqual(
            PhotoAccessPolicy.viewableAssetIDs(
                ["apple-visible", "apple-revoked", "immich:remote", "drive:remote"],
                liveLevel: .limited,
                snapshot: snapshot
            ),
            ["apple-visible", "immich:remote", "drive:remote"]
        )
    }

    func testPhotosPolicyFailsClosedWithoutPermissionAndOpensWithFullAccess() {
        let stale = PhotoAccessSnapshot(
            level: .full,
            accessibleAssetIDs: ["apple-photo"],
            updatedAt: .now
        )
        XCTAssertFalse(PhotoAccessPolicy.allows("apple-photo", liveLevel: .none, snapshot: stale))
        XCTAssertTrue(PhotoAccessPolicy.allows("apple-photo", liveLevel: .full, snapshot: .empty))
        XCTAssertTrue(PhotoAccessPolicy.allows("immich:remote", liveLevel: .none, snapshot: .empty))
    }

    func testHiddenPhotoManagerListsOnlyInaccessibleAppleRecords() {
        let meta = PhotoMeta(
            lat: 48.2, lon: 16.37, date: Date(timeIntervalSince1970: 100), device: "iPhone",
            altitude: nil, speed: nil, screenshot: false, edited: false
        )
        let cache = [
            "apple-visible": meta,
            "apple-hidden": meta,
            "immich:remote": meta,
            "drive:remote": meta,
        ]
        let snapshot = PhotoAccessSnapshot(
            level: .limited, accessibleAssetIDs: ["apple-visible"], updatedAt: .now
        )

        let records = HiddenPhotoManager.records(
            in: cache, liveLevel: .limited, snapshot: snapshot
        )

        XCTAssertEqual(records.map(\.id), ["apple-hidden"])
        XCTAssertEqual(HiddenPhotoManager.records(
            in: cache, liveLevel: .full, snapshot: snapshot
        ), [])
    }
}
