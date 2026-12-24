import Foundation
import XCTest
@testable import Mapsake

@MainActor
final class StorageDetailed1126Tests: XCTestCase {
    func testOnlyDiagnosticEntryPointsEnableDetailedCapture() {
        XCTAssertFalse(FeedbackDiagnosticOrigin.standard.includesDetailedStorage)
        XCTAssertEqual(FeedbackDiagnosticOrigin.standard.storageDetailLevel, .redacted)
        for origin in [FeedbackDiagnosticOrigin.advanced, .storageInspector] {
            XCTAssertTrue(origin.includesDetailedStorage)
            XCTAssertEqual(origin.storageDetailLevel, .detailed)
        }
    }
    func testDetailedInventoryPreservesNamesBeyondTop128WithoutReadingOrChangingContents() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("detailed-storage-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let secret = Data("CONTENTS-MUST-NEVER-BE-UPLOADED".utf8)
        for index in 0..<150 {
            try secret.write(to: root.appendingPathComponent("Private Reise 日本 \(index).json"))
        }
        let original = root.appendingPathComponent("Private Reise 日本 0.json")
        let roots = [StorageDiagnostics.Root(id: "data", url: root)]
        let detailed = StorageDiagnostics.capture(roots: roots, detailLevel: .detailed)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: detailed.encoded()) as? [String: Any])
        XCTAssertEqual(object["detailLevel"] as? String, "detailed")
        let files = try XCTUnwrap(object["files"] as? [[String: Any]])
        XCTAssertEqual(files.count, 150)
        XCTAssertEqual(files.filter { $0["relativePath"] as? String == "/Private Reise 日本 0.json" }.count, 1)
        let first = try XCTUnwrap(files.first)
        XCTAssertNotNil(first["modifiedAt"])
        XCTAssertNotNil(first["permissions"])
        XCTAssertNotNil(first["linkCount"])
        let text = String(decoding: try detailed.encoded(), as: UTF8.self)
        XCTAssertFalse(text.contains(root.path))
        XCTAssertFalse(text.contains(String(decoding: secret, as: UTF8.self)))
        XCTAssertEqual(try Data(contentsOf: original), secret)
        let redacted = String(decoding: try StorageDiagnostics.capture(roots: roots).encoded(), as: UTF8.self)
        XCTAssertFalse(redacted.contains("Private Reise"))
        XCTAssertFalse(redacted.contains("relativePath"))
        XCTAssertFalse(redacted.contains("permissions"))
    }

    func testDetailedInventoryNeverFollowsLinksAndReportsLimitsHonestly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("detailed-limits-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data([1, 2, 3]).write(to: root.appendingPathComponent("original.json"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("outside-link"), withDestinationURL: root.deletingLastPathComponent())
        let roots = [StorageDiagnostics.Root(id: "data", url: root)]
        let report = StorageDiagnostics.capture(roots: roots, detailLevel: .detailed)
        XCTAssertEqual(report.fileCount, 1)
        XCTAssertEqual(report.skippedSymlinks, 1)
        XCTAssertFalse(StorageDiagnostics.capture(roots: roots, detailLevel: .detailed, maximumEntries: 1).complete)
        XCTAssertEqual(StorageDiagnostics.capture(roots: roots, detailLevel: .detailed, isCancelled: { true }).stopReason, "cancelled")
        XCTAssertEqual(StorageDiagnostics.capture(roots: roots, detailLevel: .detailed, maximumSeconds: 0).stopReason, "time-limit")
        let bounded = StorageDiagnostics.capture(roots: roots, detailLevel: .detailed, maximumManifestBytes: 1)
        XCTAssertFalse(bounded.complete)
        XCTAssertEqual(bounded.stopReason, "manifest-byte-limit")
        XCTAssertTrue(bounded.files?.isEmpty == true)
        let missing = StorageDiagnostics.capture(roots: [.init(id: "data", url: root.appendingPathComponent("missing"))], detailLevel: .detailed)
        XCTAssertFalse(missing.complete)
        XCTAssertEqual(missing.fileErrors?.first?.root, "data")
        XCTAssertFalse(String(decoding: try missing.encoded(), as: UTF8.self).contains(root.path))
    }

    func testDetailedInventoryBenchmarksIncludeSerializationAndProtectManualOnlyData() throws {
        for (tier, count) in [(BenchFixtures.Tier.small, 100), (.medium, 2_000), (.stress, 10_000)] where BenchTiers.includes(tier) {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("detailed-bench-\(UUID())")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            for index in 0..<count { try Data([1, 2, 3]).write(to: root.appendingPathComponent("manual-note-\(index).json")) }
            var report: StorageDiagnostics.Report?
            var encoded: Data?
            Bench.measure("storage.detailed@\(tier.rawValue)", op: "storage.detailed", tier: tier, iterations: 3, warmup: 1) {
                report = StorageDiagnostics.capture(roots: [.init(id: "data", url: root)], detailLevel: .detailed)
                encoded = try? report?.encoded()
            }
            let value = try XCTUnwrap(report)
            XCTAssertTrue(value.complete)
            XCTAssertEqual(value.fileCount, count)
            let data = try XCTUnwrap(encoded)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual((object["files"] as? [Any])?.count, count)
            XCTAssertLessThan(data.count, 32 * 1024 * 1024)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).count, count)
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("manual-note-0.json")), Data([1, 2, 3]))
        }
    }
}
