//
//  PhotoLibraryScopeTests.swift
//  MapsakeBenchTests
//
//  Regression coverage for the device-local Photos album scope shared by foreground imports
//  and background automation.
//

import XCTest
@testable import Mapsake

final class PhotoLibraryScopeTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "PhotoLibraryScopeTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
    }

    func test_defaultScopeUsesEntireLibraryWithoutARescan() {
        let plan = PhotoLibraryScopeStore.scanPlan(defaults: defaults)
        XCTAssertEqual(plan.configuration.mode, .entireLibrary)
        XCTAssertTrue(plan.configuration.albums.isEmpty)
        XCTAssertFalse(plan.reconcilesSelection)
        XCTAssertFalse(plan.requiresFullRescan)
        XCTAssertTrue(plan.canReconcile(hasFullLibraryAccess: true, resolvedAlbumIDs: []))
        XCTAssertFalse(plan.canReconcile(hasFullLibraryAccess: false, resolvedAlbumIDs: []))
    }

    func test_selectedAlbumsArePersistedAndDeduplicatedOnThisDefaultsStore() {
        let configuration = PhotoLibraryScopeConfiguration(
            mode: .selectedAlbums,
            albums: [
                PhotoAlbumReference(id: "trip", title: "Trip"),
                PhotoAlbumReference(id: "family", title: "Family"),
                PhotoAlbumReference(id: "trip", title: "Trip duplicate")
            ]
        )
        PhotoLibraryScopeStore.apply(configuration, behavior: .futureImportsOnly, defaults: defaults)

        let stored = PhotoLibraryScopeStore.configuration(defaults: defaults)
        XCTAssertEqual(stored.mode, .selectedAlbums)
        XCTAssertEqual(Set(stored.albums.map(\.id)), Set(["trip", "family"]))
        XCTAssertEqual(stored.albums.count, 2)
    }

    func test_futureOnlySelectionCannotPruneEarlierPhotoEvidence() {
        let configuration = PhotoLibraryScopeConfiguration(
            mode: .selectedAlbums,
            albums: [PhotoAlbumReference(id: "trip", title: "Trip")]
        )
        XCTAssertFalse(PhotoLibraryScopeStore.apply(
            configuration, behavior: .futureImportsOnly, defaults: defaults))
        let plan = PhotoLibraryScopeStore.scanPlan(defaults: defaults)
        XCTAssertFalse(plan.reconcilesSelection)
        XCTAssertFalse(plan.canReconcile(hasFullLibraryAccess: true, resolvedAlbumIDs: ["trip"]))
    }

    func test_rebuildRequiresFullScanAndAllSelectedAlbumsToResolveBeforePruning() {
        let configuration = PhotoLibraryScopeConfiguration(
            mode: .selectedAlbums,
            albums: [
                PhotoAlbumReference(id: "a", title: "A"),
                PhotoAlbumReference(id: "b", title: "B")
            ]
        )
        XCTAssertTrue(PhotoLibraryScopeStore.apply(configuration, behavior: .rebuild, defaults: defaults))
        var plan = PhotoLibraryScopeStore.scanPlan(defaults: defaults)
        XCTAssertTrue(plan.requiresFullRescan)
        XCTAssertTrue(plan.reconcilesSelection)
        XCTAssertFalse(plan.canReconcile(hasFullLibraryAccess: true, resolvedAlbumIDs: ["a"]))
        XCTAssertFalse(plan.canReconcile(hasFullLibraryAccess: false, resolvedAlbumIDs: ["a", "b"]))
        XCTAssertTrue(plan.canReconcile(hasFullLibraryAccess: true, resolvedAlbumIDs: ["a", "b"]))

        PhotoLibraryScopeStore.markFullRescanCompleted(defaults: defaults)
        plan = PhotoLibraryScopeStore.scanPlan(defaults: defaults)
        XCTAssertFalse(plan.requiresFullRescan)
        XCTAssertTrue(plan.reconcilesSelection)
    }

    func test_assetsSharedBySeveralAlbumsAreScannedOnceInStableOrder() {
        XCTAssertEqual(
            PhotoAlbumAssetIDPlanner.uniqueIDs(in: [
                ["1", "2", "3"],
                ["3", "4", "2"],
                ["5", "1"]
            ]),
            ["1", "2", "3", "4", "5"]
        )
    }

    func test_appleAlbumReconciliationNeverClaimsImmichOrDriveAssets() {
        XCTAssertEqual(
            PhotoIndexCoordinator.applePhotoAssetIDs(in: [
                "apple-local-id", "immich:remote-id", "drive:remote-id"
            ]),
            Set(["apple-local-id"])
        )
    }
}
