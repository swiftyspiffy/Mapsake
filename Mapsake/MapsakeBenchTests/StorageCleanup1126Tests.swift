import XCTest
@testable import Mapsake

@MainActor
final class StorageCleanup1126Tests: XCTestCase {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cleanup-1126-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func write(_ root: URL, _ path: String, old: Bool = true) throws -> URL {
        // Fixture construction is outside timing. Do not let 30,000 synthetic writes retain
        // autoreleased Foundation objects and distort later unrelated benchmark workloads.
        try autoreleasepool {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("preserve manual visit, date and notes".utf8).write(to: url)
            if old { try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: url.path) }
            return url
        }
    }

    func testCleanupOnlyRemovesOldKnownProducerFilesAndNeverTravelDataOrImports() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let allowed = try [
            write(root, "sharedmap-\(UUID()).json"),
            write(root, "public-AbCd0123EfGh4567.json"),
            write(root, "public-AbCd0123EfGh4567.jpg"),
            write(root, "mapsake-raw-data-\(UUID()).zip"),
        ]
        let protected = try [
            write(root, "sharedmap-\(UUID()).json", old: false),
            write(root, "mapsake-my-only-backup.zip"),
            write(root, "mapsake-generated/sharedmap-\(UUID()).json"),
            write(root, "mapsake-generated/pending-import-\(UUID()).zip"),
            write(root, "private-import.json"),
            write(root, "public-not-a-generated-code.json"),
            write(root, "Documents/sharedmap-\(UUID()).json"),
            write(root, "Library/Application Support/default.store-wal"),
            write(root, "ShareInbox/mapsake-raw-data-\(UUID()).zip"),
            write(root, "PendingFeedback/manifest.json"),
        ]
        let before = try protected.map { try Data(contentsOf: $0) }
        let plan = StorageScratchCleanup.scan(temporaryRoot: root)
        XCTAssertTrue(plan.complete)
        XCTAssertEqual(Set(plan.files.map(\.url)), Set(allowed))
        XCTAssertTrue(allowed.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "Scanning is read-only")
        let outcome = StorageScratchCleanup.remove(plan)
        XCTAssertEqual(outcome.removedFiles, allowed.count)
        XCTAssertEqual(outcome.removedBytes, plan.reclaimableBytes)
        XCTAssertEqual(try protected.map { try Data(contentsOf: $0) }, before)
        XCTAssertEqual(StorageScratchCleanup.remove(plan).removedFiles, 0)
        XCTAssertTrue(StorageScratchCleanup.scan(temporaryRoot: root).files.isEmpty)
    }

    func testReplacedFreshOrSymlinkedFilesAreNotDeletedAfterPreview() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let changed = try write(root, "sharedmap-\(UUID()).json")
        let linked = try write(root, "sharedmap-\(UUID()).json")
        let outside = try write(root, "original-user-data.json")
        let plan = StorageScratchCleanup.scan(temporaryRoot: root)
        try Data("new active upload".utf8).write(to: changed)
        try FileManager.default.removeItem(at: linked)
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: outside)
        XCTAssertEqual(StorageScratchCleanup.remove(plan).removedFiles, 0)
        XCTAssertEqual(try Data(contentsOf: changed), Data("new active upload".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: linked.path))
    }

    func testCancellationAndEntryLimitsAreExplicitAndDoNotChangeFiles() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try write(root, "sharedmap-\(UUID()).json")
        XCTAssertFalse(StorageScratchCleanup.scan(temporaryRoot: root, maximumEntries: 0).complete)
        XCTAssertFalse(StorageScratchCleanup.scan(temporaryRoot: root, isCancelled: { true }).complete)
        let plan = StorageScratchCleanup.scan(temporaryRoot: root)
        XCTAssertEqual(StorageScratchCleanup.remove(plan, isCancelled: { true }).removedFiles, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testHardLinkedFilesAreNeverCleanupCandidates() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try write(root, "irreplaceable-manual-history.json")
        let linked = root.appendingPathComponent("sharedmap-\(UUID()).json")
        try FileManager.default.linkItem(at: original, to: linked)
        XCTAssertTrue(StorageScratchCleanup.scan(temporaryRoot: root).files.isEmpty)
        XCTAssertEqual(try Data(contentsOf: linked), try Data(contentsOf: original))
    }

    func testHardLinkAddedAfterPreviewIsProtectedDuringRemoval() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let candidate = try write(root, "sharedmap-\(UUID()).json")
        let plan = StorageScratchCleanup.scan(temporaryRoot: root)
        XCTAssertEqual(plan.files.count, 1)
        let backup = root.appendingPathComponent("manual-backup.json")
        try FileManager.default.linkItem(at: candidate, to: backup)
        let result = StorageScratchCleanup.remove(plan)
        XCTAssertEqual(result.removedFiles, 0)
        XCTAssertEqual(result.skippedFiles, 1)
        XCTAssertEqual(try Data(contentsOf: candidate), try Data(contentsOf: backup))
    }

    func testEquivalentParentURLRepresentationsDoNotSkipOwnedScratch() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try write(root, "sharedmap-\(UUID()).json")
        let plan = StorageScratchCleanup.scan(temporaryRoot: root)
        let file = try XCTUnwrap(plan.files.first)
        let relative = try XCTUnwrap(URL(string: file.name, relativeTo: plan.root.appendingPathComponent("", isDirectory: true)))
        let alternate = StorageScratchCleanup.File(url: relative, name: file.name, bytes: file.bytes,
            modified: file.modified, inode: file.inode, device: file.device, kind: file.kind)
        let equivalent = StorageScratchCleanup.Plan(root: URL(fileURLWithPath: plan.root.path, isDirectory: false),
                                                    files: [alternate], complete: true)
        XCTAssertEqual(StorageScratchCleanup.remove(equivalent).removedFiles, 1)
    }

    func testStartupSweepRemainsDelayedBackgroundOnlyAndCancellable() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let root = try String(contentsOf: repo.appendingPathComponent(
            "Mapsake/Mapsake/App/RootView.swift"), encoding: .utf8)
        XCTAssertTrue(root.contains("DeferredScratchCleanup(isActive: !showLaunch && scenePhase == .active)"))
        let start = try XCTUnwrap(root.range(of: "private struct DeferredScratchCleanup:"))
        let end = try XCTUnwrap(root.range(of: "private struct QualityOfLifeSheets:"))
        let maintenance = root[start.lowerBound..<end.lowerBound]
        XCTAssertTrue(maintenance.contains("content.task(id: isActive)"))
        XCTAssertTrue(maintenance.contains("guard isActive, !completed"))
        XCTAssertTrue(maintenance.contains("Task.sleep(for: .seconds(8))"))
        XCTAssertTrue(maintenance.contains("Task.detached(priority: .background)"))
        XCTAssertTrue(maintenance.contains("onCancel: { worker.cancel() }"))
        XCTAssertTrue(maintenance.contains("cleanupObsoleteUploads()"))
        XCTAssertFalse(maintenance.contains("StorageScratchCleanup.remove("))
    }

    func testAutomaticSweepPreservesExportsManualDataAndPendingWork() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let old = try write(root, "sharedmap-\(UUID()).json")
        let publicCopy = try write(root, "public-AbCd0123EfGh4567.json")
        let protected = try [
            write(root, "mapsake-raw-data-\(UUID()).zip"),
            write(root, "sharedmap-\(UUID()).json", old: false),
            write(root, "unknown-backup.zip"),
            write(root, "PendingFeedback/manifest.json"),
            write(root, "mapsake-generated/pending-import.json"),
            write(root, "Documents/manual-only.json"),
            write(root, "Library/Application Support/default.store-wal"),
            write(root, "Library/Application Support/photo-metadata.json"),
        ]
        let before = try protected.map { try Data(contentsOf: $0) }
        let result = StorageScratchCleanup.cleanupObsoleteUploads(temporaryRoot: root)
        XCTAssertEqual(result.removedFiles, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: publicCopy.path))
        XCTAssertEqual(try protected.map { try Data(contentsOf: $0) }, before)
        XCTAssertEqual(StorageScratchCleanup.cleanupObsoleteUploads(temporaryRoot: root).removedFiles, 0)
        XCTAssertEqual(StorageScratchCleanup.scan(temporaryRoot: root).files.filter { $0.kind == .rawExport }.count, 1,
                       "Raw exports still require the existing explicit preview/confirmation")
    }

    func testAutomaticSweepCancellationAndPerPassWorkLimit() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        for _ in 0..<8 { _ = try write(root, "sharedmap-\(UUID()).json") }
        XCTAssertEqual(StorageScratchCleanup.cleanupObsoleteUploads(temporaryRoot: root, isCancelled: { true }).removedFiles, 0)
        XCTAssertEqual(StorageScratchCleanup.cleanupObsoleteUploads(temporaryRoot: root, maximumEntries: 0).removedFiles, 0)
        XCTAssertEqual(StorageScratchCleanup.cleanupObsoleteUploads(temporaryRoot: root, maximumRemovals: 3).removedFiles, 3)
        XCTAssertEqual(StorageScratchCleanup.scan(temporaryRoot: root).files.count, 5)
    }

    func testAutomaticCleanupBenchmarksIncludeDeletionAndKeepExportBytes() throws {
        for (tier, count) in [(BenchFixtures.Tier.small, 100), (.medium, 2_000), (.stress, 10_000)] where BenchTiers.includes(tier) {
            let roots = try (0..<3).map { _ -> URL in
                let root = try fixture()
                for _ in 0..<count { _ = try write(root, "sharedmap-\(UUID()).json") }
                _ = try write(root, "mapsake-raw-data-00000000-0000-0000-0000-000000000001.zip")
                return root
            }
            defer { for root in roots { try? FileManager.default.removeItem(at: root) } }
            var iteration = 0
            var outcomes: [StorageScratchCleanup.Outcome] = []
            let measured = Bench.measure("storage.legacySweep@\(tier.rawValue)", op: "storage.legacySweep", tier: tier, iterations: 3, warmup: 0) {
                outcomes.append(StorageScratchCleanup.cleanupObsoleteUploads(temporaryRoot: roots[iteration]))
                iteration += 1
            }
            XCTAssertLessThan(measured.memDeltaMB, 50, "Bounded cleanup must not retain per-file Foundation temporaries")
            XCTAssertTrue(outcomes.allSatisfy { $0.removedFiles == min(count, 500) })
            for root in roots {
                XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("mapsake-raw-data-00000000-0000-0000-0000-000000000001.zip")),
                               Data("preserve manual visit, date and notes".utf8))
            }
        }
    }

    func testSevenDayBoundaryFutureDatesAndAliasedRoot() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date(timeIntervalSince1970: 2_000_000)
        let eligible = try write(root, "sharedmap-\(UUID()).json")
        let fresh = try write(root, "sharedmap-\(UUID()).json")
        let future = try write(root, "sharedmap-\(UUID()).json")
        for (file, age) in [(eligible, StorageScratchCleanup.minimumAge),
                            (fresh, StorageScratchCleanup.minimumAge - 1), (future, -1)] {
            try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: file.path)
        }
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
        let plan = StorageScratchCleanup.scan(temporaryRoot: alias, now: now)
        XCTAssertEqual(plan.files.map { $0.url.lastPathComponent }, [eligible.lastPathComponent])
        XCTAssertEqual(StorageScratchCleanup.remove(plan, now: now).removedFiles, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: future.path))
    }

    func testStorageScratchScanBenchmarksAndPreservation() throws {
        for (tier, count) in [(BenchFixtures.Tier.small, 100), (.medium, 2_000), (.stress, 10_000)] where BenchTiers.includes(tier) {
            let root = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            for _ in 0..<count { _ = try write(root, "sharedmap-\(UUID()).json") }
            let original = try write(root, "manual-only-backup.json")
            var plan: StorageScratchCleanup.Plan?
            Bench.measure("storage.scratchPlan@\(tier.rawValue)", op: "storage.scratchPlan", tier: tier, iterations: 3, warmup: 1) {
                plan = StorageScratchCleanup.scan(temporaryRoot: root)
            }
            XCTAssertEqual(plan?.files.count, count)
            XCTAssertEqual(StorageScratchCleanup.remove(try XCTUnwrap(plan)).removedFiles, count)
            XCTAssertEqual(try Data(contentsOf: original), Data("preserve manual visit, date and notes".utf8))
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [original.lastPathComponent])
        }
    }
}
