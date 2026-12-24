import XCTest
import Photos
@testable import Mapsake

@MainActor
final class PhotoIdentifierMappingTests: XCTestCase {
    func testEmptyMappingNeverChecksPermissionOrOpensPhotos() {
        let mapped: [String: String] = PhotoIdentifierMapping.resolve([], authorization: {
            XCTFail("Empty requests must not even check authorization")
            return .authorized
        }, lookup: { _ in
            XCTFail("Empty requests caused the iPadOS 27 blank-launch hang")
            return [:]
        })
        XCTAssertTrue(mapped.isEmpty)
        XCTAssertTrue(PhotoIdentifierMapping.localIdentifiers(for: []).isEmpty)
        XCTAssertTrue(PhotoIdentifierMapping.cloudIdentifiers(for: []).isEmpty)
    }

    func testUnapprovedPhotosAccessNeverCallsMapping() {
        for status in [PHAuthorizationStatus.notDetermined, .denied, .restricted] {
            let mapped: [String: String] = PhotoIdentifierMapping.resolve(["pending"], authorization: { status }) { _ in
                XCTFail("Startup must not implicitly request Photos access for \(status.rawValue)")
                return [:]
            }
            XCTAssertTrue(mapped.isEmpty)
        }
    }

    func testGrantedAndLimitedAccessPassThroughOnlyActualResults() {
        for status in [PHAuthorizationStatus.authorized, .limited] {
            var calls = 0
            let mapped = PhotoIdentifierMapping.resolve(["resolved", "unavailable"], authorization: { status }) { requested in
                calls += 1
                XCTAssertEqual(requested, ["resolved", "unavailable"])
                return ["resolved": "local-id"]
            }
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(mapped, ["resolved": "local-id"])
        }
    }

    func testPermissionCanBeGrantedOrRevokedBetweenAttempts() {
        var permission = PHAuthorizationStatus.notDetermined
        var calls = 0
        func attempt() -> [String: String] {
            PhotoIdentifierMapping.resolve(["pending"], authorization: { permission }) { _ in
                calls += 1
                return ["pending": "resolved"]
            }
        }
        XCTAssertTrue(attempt().isEmpty)
        permission = .authorized
        XCTAssertEqual(attempt(), ["pending": "resolved"])
        permission = .denied
        XCTAssertTrue(attempt().isEmpty)
        XCTAssertEqual(calls, 1, "Never cache an authorization grant across calls")
    }

    func testEmptySyncedExclusionsPreserveExistingLocalAndRemoteData() {
        guard Bench.allowsPersistentStores else { return }
        let keys = ["photo.excludedAssetIDs", "photo.syncedExcludedAssetIDs"]
        let defaults = UserDefaults.standard
        let previous = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        let local = ["manual-local-id", "immich:preserved", "drive:preserved"]
        defaults.set(local, forKey: keys[0])
        defaults.set([String](), forKey: keys[1])
        PhotoMetadataStore.applySyncedExcludedAssetIDs(active: [], removed: [])
        XCTAssertEqual(PhotoMetadataStore.excludedAssetIDs, Set(local))
        PhotoMetadataStore.applySyncedExcludedAssetIDs(active: ["immich:new"], removed: ["drive:preserved"])
        XCTAssertEqual(PhotoMetadataStore.excludedAssetIDs,
                       ["manual-local-id", "immich:preserved", "immich:new"])
        // A reference from another device may arrive before Photos permission or
        // before iCloud Photos has downloaded it. Retain it for a later retry.
        let pending = "photos:unavailable-fixture-cloud-reference"
        PhotoMetadataStore.applySyncedExcludedAssetIDs(active: [pending], removed: [])
        XCTAssertTrue(PhotoMetadataStore.portableExcludedAssetIDs().contains(pending))
        XCTAssertEqual(PhotoMetadataStore.excludedAssetIDs,
                       ["manual-local-id", "immich:preserved", "immich:new"])
        PhotoMetadataStore.applySyncedExcludedAssetIDs(active: [], removed: [])
        XCTAssertTrue(PhotoMetadataStore.portableExcludedAssetIDs().contains(pending))
    }

    func testDeniedMappingFor100kReferencesDoesNoPhotoKitWork() {
        guard BenchTiers.includes(.stress) else { return }
        let pending = (0..<100_000).map { "pending-cloud-\($0)" }
        Bench.measure("photos.identifierMappingDenied100k@stress", op: "photos.identifierMapping",
                      tier: .stress, iterations: 5, warmup: 1) {
            var permissionChecks = 0
            let result: [String: String] = PhotoIdentifierMapping.resolve(pending, authorization: {
                permissionChecks += 1
                return .notDetermined
            }, lookup: { _ in
                XCTFail("100k pending references must not open Photos without consent")
                return [:]
            })
            XCTAssertTrue(result.isEmpty)
            XCTAssertEqual(permissionChecks, 1)
            XCTAssertEqual(pending.count, 100_000)
        }
    }

    func testUnresolvedStampReferencesNeverProveDeletion() {
        for status in [PHAuthorizationStatus.notDetermined, .denied, .restricted, .limited, .authorized] {
            XCTAssertFalse(PhotoIdentifierMapping.confirmsMissingAsset(
                localIdentifier: "old-device-local-id", cloudIdentifier: "pending-cloud-id",
                authorization: { status }, localAssetExists: { _ in false },
                resolveCloudIdentifier: { _ in nil }))
        }
        XCTAssertFalse(PhotoIdentifierMapping.confirmsMissingAsset(
            localIdentifier: nil, cloudIdentifier: nil, authorization: { .authorized },
            localAssetExists: { _ in XCTFail("No identifier to fetch"); return false },
            resolveCloudIdentifier: { _ in XCTFail("No identifier to resolve"); return nil }))
    }

    func testStampResolvedOnAnotherDeviceIsPreserved() {
        XCTAssertFalse(PhotoIdentifierMapping.confirmsMissingAsset(
            localIdentifier: "old-device-id", cloudIdentifier: "cloud-id",
            authorization: { .authorized }, localAssetExists: { $0 == "this-device-id" },
            resolveCloudIdentifier: { _ in "this-device-id" }))
        XCTAssertFalse(PhotoIdentifierMapping.confirmsMissingAsset(
            localIdentifier: "existing-local", cloudIdentifier: "cloud-id",
            authorization: { .authorized }, localAssetExists: { _ in true },
            resolveCloudIdentifier: { _ in XCTFail("A present local photo needs no cloud lookup"); return nil }))
    }

    func testStampDeletionRequiresStableFullAccessAndMissingResolvedPhoto() {
        XCTAssertTrue(PhotoIdentifierMapping.confirmsMissingAsset(
            localIdentifier: "deleted-local", cloudIdentifier: nil,
            authorization: { .authorized }, localAssetExists: { _ in false },
            resolveCloudIdentifier: { _ in XCTFail("No cloud ID to resolve"); return nil }))
        XCTAssertTrue(PhotoIdentifierMapping.confirmsMissingAsset(
            localIdentifier: nil, cloudIdentifier: "resolved-cloud",
            authorization: { .authorized }, localAssetExists: { _ in false },
            resolveCloudIdentifier: { _ in "deleted-local" }))
        for changedStatus in [PHAuthorizationStatus.denied, .limited] {
            var status = PHAuthorizationStatus.authorized
            XCTAssertFalse(PhotoIdentifierMapping.confirmsMissingAsset(
                localIdentifier: "old-local", cloudIdentifier: "cloud",
                authorization: { status }, localAssetExists: { _ in false },
                resolveCloudIdentifier: { _ in status = changedStatus; return "resolved-local" }))
        }
    }
}
