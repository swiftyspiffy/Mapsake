import XCTest
import UIKit
import os
@testable import Mapsake

@MainActor
final class PhotoScanLifetimeTests: XCTestCase {
    func testWorkerStaysOffMainThread() async {
        let ranOnMain = await CancellableImportWork.run { Thread.isMainThread }
        XCTAssertFalse(ranOnMain, "Photo and gazetteer work must not move onto the UI thread")
    }

    func testCancellationReachesAnAlreadyRunningWorker() async {
        let started = expectation(description: "worker started")
        let release = AsyncGate()
        let parent = Task {
            await CancellableImportWork.run {
                started.fulfill()
                await release.wait()
                return Task.isCancelled
            }
        }
        await fulfillment(of: [started], timeout: 5)
        parent.cancel()
        await release.open()
        let cancelled = await parent.value
        XCTAssertTrue(cancelled, "Detached scans must not outlive their cancelled owner")
    }

    func testCancellationBeforeWorkerCreationIsNotLost() async {
        let release = AsyncGate()
        let parent = Task {
            await release.wait()
            return await CancellableImportWork.run { Task.isCancelled }
        }
        parent.cancel()
        await release.open()
        let cancelled = await parent.value
        XCTAssertTrue(cancelled)
    }

    func testSuccessfulWorkerReturnsItsCompleteResult() async {
        let result = await CancellableImportWork.run { Array(0..<100_000) }
        XCTAssertEqual(result.count, 100_000)
        XCTAssertEqual(result.last, 99_999)
    }

    func test100kItemWorkerStopsAtCancellationBoundaryInsteadOfFinishingScan() async {
        let started = expectation(description: "first metadata batch read")
        let release = AsyncGate()
        let parent = Task {
            await CancellableImportWork.run {
                var processed = 0
                for _ in 0..<100_000 {
                    guard !Task.isCancelled else { break }
                    processed += 1
                    if processed == 1_000 {
                        started.fulfill()
                        await release.wait()
                    }
                }
                return processed
            }
        }
        await fulfillment(of: [started], timeout: 5)
        parent.cancel()
        await release.open()
        let processed = await parent.value
        XCTAssertEqual(processed, 1_000)
    }

    func testStoreOpeningDefersOnlyWhileUnprotectedAndOffscreen() {
        let denied = BackgroundFileAccessLease(name: "test.store", begin: { _, _ in .invalid })
        XCTAssertFalse(denied.permitsFileAccess(inForeground: false))
        XCTAssertTrue(denied.permitsFileAccess(inForeground: true))

        var expire: (() -> Void)?
        let granted = BackgroundFileAccessLease(name: "test.store", begin: { _, handler in
            expire = handler
            return UIBackgroundTaskIdentifier(rawValue: 1)
        }, end: { _ in })
        XCTAssertTrue(granted.permitsFileAccess(inForeground: false))
        expire?()
        XCTAssertFalse(granted.permitsFileAccess(inForeground: false))
    }

    func testMirroringSharesBackgroundTimeUntilAllTransfersFinish() {
        var started = 0
        var ended = 0
        let activity = CloudMirroringActivity {
            started += 1
            return BackgroundFileAccessLease(name: "test.mirror",
                begin: { _, _ in UIBackgroundTaskIdentifier(rawValue: 1) },
                end: { _ in ended += 1 })
        }
        let first = UUID(), second = UUID()
        activity.update(id: first, completed: true)
        XCTAssertEqual(started, 0)
        activity.update(id: first, completed: false)
        activity.update(id: first, completed: false)
        activity.update(id: second, completed: false)
        XCTAssertEqual(started, 1)
        activity.update(id: first, completed: true)
        XCTAssertEqual(ended, 0)
        activity.update(id: second, completed: true)
        activity.update(id: second, completed: true)
        XCTAssertEqual(ended, 1)
    }

    func testNewMirroringEventCanRecoverAfterDenialOrExpiration() {
        var started = 0
        var ended = 0
        var expire: (() -> Void)?
        let activity = CloudMirroringActivity {
            started += 1
            return BackgroundFileAccessLease(name: "test.mirror", begin: { _, handler in
                expire = handler
                return started == 1 ? .invalid : UIBackgroundTaskIdentifier(rawValue: started)
            }, end: { _ in ended += 1 })
        }
        let ids = [UUID(), UUID(), UUID()]
        activity.update(id: ids[0], completed: false)
        activity.update(id: ids[1], completed: false)
        expire?()
        activity.update(id: ids[2], completed: false)
        XCTAssertEqual(started, 3)
        XCTAssertEqual(ended, 1)
        for id in ids { activity.update(id: id, completed: true) }
        XCTAssertEqual(ended, 2)
    }

    func testExpirationCancelsBeforeEndingAndOnlyOnce() {
        var events: [String] = []
        var expire: (() -> Void)?
        let lease = BackgroundFileAccessLease(name: "test.sync", onExpiration: {
            events.append("cancel")
        }, begin: { _, handler in
            expire = handler
            return UIBackgroundTaskIdentifier(rawValue: 123)
        }, end: { _ in events.append("end") })
        expire?()
        expire?()
        lease.finish()
        XCTAssertEqual(events, ["cancel", "end"])
        XCTAssertFalse(lease.isActive)
    }

    func testNormalCompletionDoesNotCancelAndLateExpirationIsIgnored() {
        var events: [String] = []
        var expire: (() -> Void)?
        let lease = BackgroundFileAccessLease(name: "test.sync", onExpiration: {
            events.append("cancel")
        }, begin: { _, handler in
            expire = handler
            return UIBackgroundTaskIdentifier(rawValue: 124)
        }, end: { _ in events.append("end") })
        lease.finish()
        expire?()
        XCTAssertEqual(events, ["end"])
    }

    func testCancelledEnumerationDoesNotTouchMetadataOrManualRecords() async {
        guard Bench.allowsPersistentStores else { return }
        let manual = PlaceMark(status: .lived, kind: .city, gazetteerID: "my-home",
            name: "My home", note: "Keep my handwritten history", source: .manual)
        let original = BackupService.MarkDTO(manual)
        let metas = PhotoMetadataStore.load()
        let scanned = ScannedAssetsStore.load()
        let scope = UserDefaults.standard.data(forKey: PhotoLibraryScopeStore.stateKey)
        let release = AsyncGate()
        let parent = Task {
            await release.wait()
            return await CancellableImportWork.run {
                let snapshot = PhotoLibraryAssetScanner.locatedNewAssets(skip: [])
                let removed = PhotoLibraryAssetScanner.complete(snapshot)
                return (snapshot.isComplete, snapshot.assets.count, removed.count,
                        ImportEngine.derivePhotoMarks() == nil)
            }
        }
        parent.cancel()
        await release.open()
        let result = await parent.value
        XCTAssertFalse(result.0)
        XCTAssertEqual(result.1, 0)
        XCTAssertEqual(result.2, 0)
        XCTAssertTrue(result.3, "Cancelled derivation must not return an empty map that could prune places")
        XCTAssertEqual(PhotoMetadataStore.load(), metas)
        XCTAssertEqual(ScannedAssetsStore.load(), scanned)
        XCTAssertEqual(UserDefaults.standard.data(forKey: PhotoLibraryScopeStore.stateKey), scope)
        XCTAssertEqual(BackupService.MarkDTO(manual), original)
    }

    func testIncompleteOrObsoleteScopeCannotPruneOrCompleteARescan() {
        guard Bench.allowsPersistentStores else { return }
        let defaults = UserDefaults.standard
        let oldScope = defaults.data(forKey: PhotoLibraryScopeStore.stateKey)
        let oldRevision = defaults.object(forKey: PhotoLibraryScopeStore.revisionKey)
        defer {
            defaults.set(oldScope, forKey: PhotoLibraryScopeStore.stateKey)
            defaults.set(oldRevision, forKey: PhotoLibraryScopeStore.revisionKey)
        }
        PhotoLibraryScopeStore.apply(.init(), behavior: .rebuild)
        let revision = defaults.integer(forKey: PhotoLibraryScopeStore.revisionKey)
        let metas = PhotoMetadataStore.load()
        for snapshot in [
            LocatedPhotoAssetSnapshot(assets: [], currentLocatedIDs: [], isComplete: false,
                authoritative: true, scopeRevision: revision, requiresFullRescan: true),
            LocatedPhotoAssetSnapshot(assets: [], currentLocatedIDs: [], isComplete: true,
                authoritative: true, scopeRevision: revision - 1, requiresFullRescan: true)
        ] {
            XCTAssertTrue(PhotoLibraryAssetScanner.complete(snapshot).isEmpty)
            XCTAssertTrue(PhotoLibraryScopeStore.scanPlan().requiresFullRescan)
            XCTAssertEqual(PhotoMetadataStore.load(), metas)
        }
    }

    func testRepeatedCancellationLeasesStayBalancedWithinBudget() {
        guard BenchTiers.includes(.stress) else { return }
        Bench.measure("import.cancellationLease100k@stress", op: "import.cancellationLease",
                      tier: .stress, iterations: 5, warmup: 1) {
            var cancellations = 0
            var endings = 0
            for _ in 0..<100_000 {
                let lease = BackgroundFileAccessLease(name: "test.sync", onExpiration: {
                    cancellations += 1
                }, begin: { _, expiration in
                    expiration()
                    return UIBackgroundTaskIdentifier(rawValue: 125)
                }, end: { _ in endings += 1 })
                lease.finish()
            }
            XCTAssertEqual(cancellations, 100_000)
            XCTAssertEqual(endings, 100_000)
        }
    }

    func testInterruptedMapCommitRetriesWithoutOverwritingANewerReceipt() throws {
        let name = "PhotoScanLifetimeTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertNil(PendingPhotoMapReconciliation.token(defaults: defaults))
        PendingPhotoMapReconciliation.request(defaults: defaults)
        let first = try XCTUnwrap(PendingPhotoMapReconciliation.token(defaults: defaults))
        // A cancellation/failed save never calls complete: retry remains due after reopening.
        XCTAssertEqual(PendingPhotoMapReconciliation.token(defaults: UserDefaults(suiteName: name)!), first)
        PendingPhotoMapReconciliation.request(defaults: defaults)
        let second = try XCTUnwrap(PendingPhotoMapReconciliation.token(defaults: defaults))
        XCTAssertNotEqual(first, second)
        PendingPhotoMapReconciliation.complete(first, defaults: defaults)
        XCTAssertEqual(PendingPhotoMapReconciliation.token(defaults: defaults), second)
        PendingPhotoMapReconciliation.complete(second, defaults: defaults)
        XCTAssertNil(PendingPhotoMapReconciliation.token(defaults: defaults))
    }

    private actor AsyncGate {
        private var isOpen = false
        private var waiters: [CheckedContinuation<Void, Never>] = []
        func wait() async {
            if isOpen { return }
            await withCheckedContinuation { waiters.append($0) }
        }
        func open() {
            isOpen = true
            let pending = waiters
            waiters.removeAll()
            for waiter in pending { waiter.resume() }
        }
    }
}
