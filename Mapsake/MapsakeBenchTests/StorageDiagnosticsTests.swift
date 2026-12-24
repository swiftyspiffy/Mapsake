import Foundation
import XCTest
@testable import Mapsake

@MainActor
final class StorageDiagnosticsTests: XCTestCase {
    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("storage-test-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func write(_ root: URL, _ path: String, bytes: Int) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 41, count: bytes).write(to: url)
        return url
    }

    func testInventoryIncludesHiddenSharedWALAndBundleWithoutReadingOrChangingUserData() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let files = try [
            write(root, "app/Mapsake", bytes: 100),
            write(root, "data/Library/Application Support/photo-metadata.json", bytes: 200),
            write(root, "data/Library/Caches/com.apple.MapKit/cache.db", bytes: 300),
            write(root, "group/Library/Application Support/default.store", bytes: 400),
            write(root, "group/Library/Application Support/default.store-wal", bytes: 500),
            write(root, "group/Library/Application Support/.default_SUPPORT/_EXTERNAL_DATA/private-name", bytes: 600),
            write(root, "group/ShareInbox/my-private-trip.json", bytes: 700),
            write(root, "data/tmp/mapsake-generated/pending-private-import.json", bytes: 800),
            write(root, "data/Library/Application Support/PendingFeedback/private-id/manifest.json", bytes: 900),
            write(root, "data/Library/Application Support/Movement/private-route.journal", bytes: 1_000),
            write(root, "data/Library/Application Support/MovementIncoming/private-device.packet", bytes: 1_100),
        ]
        let before = try files.map { try Data(contentsOf: $0) }
        let roots = [StorageDiagnostics.Root(id: "app", url: root.appendingPathComponent("app")),
                     .init(id: "data", url: root.appendingPathComponent("data")),
                     .init(id: "shared", url: root.appendingPathComponent("group")),
                     .init(id: "temporary", url: root.appendingPathComponent("data/tmp"))]
        let report = StorageDiagnostics.capture(roots: roots)
        XCTAssertTrue(report.complete)
        XCTAssertEqual(report.logicalBytes, 6_600)
        XCTAssertEqual(report.fileCount, 11)
        XCTAssertEqual(report.groups.first { $0.category == "database-wal" }?.logicalBytes, 500)
        XCTAssertEqual(report.groups.first { $0.category == "database-external-blobs" }?.logicalBytes, 600)
        XCTAssertEqual(report.groups.first { $0.category == "pending-feedback" }?.logicalBytes, 900)
        XCTAssertEqual(report.groups.first { $0.category == "movement-protected" }?.logicalBytes, 2_100)
        XCTAssertGreaterThanOrEqual(report.allocatedBytes, 0)
        let json = try report.encoded()
        let text = String(decoding: json, as: UTF8.self)
        for privateValue in [root.path, "my-private-trip", "private-name", "private-id", "pending-private-import",
                             "private-route", "private-device"] {
            XCTAssertFalse(text.contains(privateValue), privateValue)
        }
        XCTAssertTrue(text.contains("photo-metadata.json"))
        XCTAssertLessThan(json.count, 200_000)
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, before)
    }

    func testRootAliasesAreCanonicalizedBeforeOverlapOrdering() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try write(root, "actual/data/record.json", bytes: 100)
        _ = try write(root, "actual/data/tmp/pending-import.json", bytes: 200)
        let alias = root.appendingPathComponent("a-parent-alias-much-longer-than-the-nested-temporary-path")
        try FileManager.default.createSymbolicLink(at: alias,
            withDestinationURL: root.appendingPathComponent("actual/data"))
        let ancestorAlias = root.appendingPathComponent("another-long-alias-to-the-parent-of-the-data-directory")
        try FileManager.default.createSymbolicLink(at: ancestorAlias,
            withDestinationURL: root.appendingPathComponent("actual"))
        // Cover both a root alias and an aliased ancestor (like /var vs /private/var).
        // Unresolved paths can omit a root or sort a nested directory before its parent.
        for parent in [alias, ancestorAlias.appendingPathComponent("data")] {
            let report = StorageDiagnostics.capture(roots: [
                .init(id: "data", url: parent),
                .init(id: "temporary", url: root.appendingPathComponent("actual/data/tmp")),
            ])
            XCTAssertTrue(report.complete)
            XCTAssertEqual(report.logicalBytes, 300)
            XCTAssertEqual(report.fileCount, 2)
            XCTAssertEqual(report.skippedOverlappingRoots, 1)
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("actual/data/tmp/pending-import.json")).count, 200)
        }
    }

    func testMissingRootsSymlinksLimitsAndCancellationAreExplicitNotZeroSuccess() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = try write(root, "outside/private-user-document", bytes: 999)
        _ = try write(root, "data/small", bytes: 5)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("data/link"), withDestinationURL: outside)
        let roots = [StorageDiagnostics.Root(id: "data", url: root.appendingPathComponent("data"))]
        let report = StorageDiagnostics.capture(roots: roots)
        XCTAssertEqual(report.logicalBytes, 5)
        XCTAssertEqual(report.skippedSymlinks, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
        let limited = StorageDiagnostics.capture(roots: roots, maximumEntries: 1)
        XCTAssertFalse(limited.complete)
        XCTAssertEqual(limited.stopReason, "entry-limit")
        let cancelled = StorageDiagnostics.capture(roots: roots, isCancelled: { true })
        XCTAssertFalse(cancelled.complete)
        XCTAssertEqual(cancelled.stopReason, "cancelled")
        XCTAssertEqual(StorageDiagnostics.capture(roots: roots, maximumSeconds: 0).stopReason, "time-limit")
        let missing = StorageDiagnostics.capture(roots: [.init(id: "shared", url: root.appendingPathComponent("missing"))])
        XCTAssertFalse(missing.complete)
        XCTAssertFalse(missing.errors.isEmpty)
        XCTAssertEqual(try Data(contentsOf: outside).count, 999)
    }

    func testArchivesAreIdentifiedButNeverTreatedAsDisposableCache() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = try write(root, "Documents/private-history.zip", bytes: 600)
        _ = try write(root, "Library/Application Support/PendingFeedback/submission/attachments.zip", bytes: 200)
        _ = try write(root, "Library/Caches/download.zip", bytes: 100)
        let report = StorageDiagnostics.capture(roots: [.init(id: "data", url: root)])
        XCTAssertTrue(report.complete)
        XCTAssertEqual(report.groups.first { $0.category == "archives-protected" }?.logicalBytes, 600)
        XCTAssertEqual(report.groups.first { $0.category == "pending-feedback" }?.logicalBytes, 200)
        XCTAssertEqual(report.groups.first { $0.category == "other-cache" }?.logicalBytes, 100)
        XCTAssertEqual(try Data(contentsOf: archive), Data(repeating: 41, count: 600))
        XCTAssertFalse(String(decoding: try report.encoded(), as: UTF8.self).contains("private-history"))
    }

    func testRelativePathsHandleAliasedAncestorsAndRejectSiblingPrefixes() throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try write(root, "actual/tmp/export.zip", bytes: 100)
        let alias = root.appendingPathComponent("long-alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root.appendingPathComponent("actual"))
        XCTAssertEqual(StorageDiagnostics.relativePath(of: file, within: alias), "/tmp/export.zip")
        XCTAssertEqual(StorageDiagnostics.relativePath(of: alias.appendingPathComponent("tmp/export.zip"),
            within: root.appendingPathComponent("actual")), "/tmp/export.zip")
        XCTAssertNil(StorageDiagnostics.relativePath(of: root.appendingPathComponent("actual-other/export.zip"),
            within: root.appendingPathComponent("actual")))
        XCTAssertEqual(try Data(contentsOf: file).count, 100)
    }

    func testInventoryBenchmarksBoundPayloadAndPreserveLargeManualOnlyFixture() throws {
        for (tier, count) in [(BenchFixtures.Tier.small, 100), (.medium, 2_000), (.stress, 10_000)] where BenchTiers.includes(tier) {
            let root = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            for index in 0..<count { _ = try write(root, "Library/Application Support/user-note-\(index).json", bytes: 32) }
            var report: StorageDiagnostics.Report?
            Bench.measure("storage.diagnostics@\(tier.rawValue)", op: "storage.diagnostics", tier: tier, iterations: 3, warmup: 1) {
                report = StorageDiagnostics.capture(roots: [.init(id: "data", url: root)])
            }
            let value = try XCTUnwrap(report)
            XCTAssertTrue(value.complete)
            XCTAssertEqual(value.fileCount, count)
            XCTAssertEqual(value.logicalBytes, Int64(count * 32))
            XCTAssertLessThanOrEqual(value.largestFiles.count, 128)
            XCTAssertLessThan(try value.encoded().count, 200_000)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Library/Application Support").path).count, count)
        }
    }

    func testUploadScratchFilesAreRemovedOnlyAfterSuccessFailureAndCancellation() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try write(root, "user-import.json", bytes: 42)
        for shouldFail in [false, true] {
            do {
                try await UploadScratchFiles.withDirectory(in: root) { directory in
                    let file = directory.appendingPathComponent("payload.json")
                    try Data(repeating: 1, count: 100).write(to: file)
                    await Task.yield()
                    XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
                    if shouldFail { throw URLError(.networkConnectionLost) }
                }
                XCTAssertFalse(shouldFail)
            } catch { XCTAssertTrue(shouldFail) }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [original.lastPathComponent])
        }
        let (started, continuation) = AsyncStream<URL>.makeStream()
        let task = Task {
            defer { continuation.finish() }
            try await UploadScratchFiles.withDirectory(in: root) { directory in
                try Data([1]).write(to: directory.appendingPathComponent("payload.json"))
                continuation.yield(directory)
                try await Task.sleep(for: .seconds(30))
            }
        }
        let directory = await started.first { _ in true }
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(directory).appendingPathComponent("payload.json").path))
        task.cancel()
        _ = try? await task.value
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [original.lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: original).count, 42)
    }

    func testOverlappingUploadsHaveIsolatedLifetimes() async throws {
        let root = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = try await withThrowingTaskGroup(of: URL.self) { group in
            for index in 0..<10 {
                group.addTask {
                    try await UploadScratchFiles.withDirectory(in: root) { directory in
                        let payload = directory.appendingPathComponent("payload.json")
                        let data = Data(repeating: UInt8(index), count: 1_024)
                        try data.write(to: payload)
                        await Task.yield()
                        XCTAssertEqual(try Data(contentsOf: payload), data)
                        return directory
                    }
                }
            }
            var paths: [URL] = []
            for try await path in group { paths.append(path) }
            return paths
        }
        XCTAssertEqual(Set(paths).count, 10)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    func testStoragePrivacyDeclarationsShipInTheApp() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        let apis = try XCTUnwrap(plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let disk = try XCTUnwrap(apis.first { $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryDiskSpace" })
        XCTAssertTrue((disk["NSPrivacyAccessedAPITypeReasons"] as? [String] ?? []).contains("7D9E.1"))
        let files = try XCTUnwrap(apis.first { $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryFileTimestamp" })
        XCTAssertTrue((files["NSPrivacyAccessedAPITypeReasons"] as? [String] ?? []).contains("C617.1"))
    }
}
