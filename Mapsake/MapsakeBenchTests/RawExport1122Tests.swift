import XCTest
@testable import Mapsake

@MainActor
final class RawExport1122Tests: XCTestCase {
    func testCleanupFindsOnlyOwnedExportsAndNeverSymlinksOrPendingImports() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("raw-export-fixture-\(UUID())")
        let managed = root.appendingPathComponent("mapsake-generated")
        try FileManager.default.createDirectory(at: managed, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let owned = managed.appendingPathComponent("mapsake-raw-data-\(UUID()).zip")
        let legacy = root.appendingPathComponent("mapsake-raw-data-\(UUID()).zip")
        let pending = managed.appendingPathComponent("pending-import-\(UUID()).zip")
        let original = root.appendingPathComponent("original-notes.json")
        let bytes = Data("Keep exact handwritten notes and dates".utf8)
        for url in [owned, legacy, pending, original] { try bytes.write(to: url) }
        let link = managed.appendingPathComponent("mapsake-raw-data-\(UUID()).zip")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: original)
        let disposable = StorageConsumptionEngine.temporaryExportFiles(in: root)
        XCTAssertEqual(Set(disposable), [owned, legacy])
        for url in disposable { try FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try Data(contentsOf: original), bytes)
        XCTAssertEqual(try Data(contentsOf: pending), bytes)
        XCTAssertEqual(try Data(contentsOf: link), bytes)
        XCTAssertTrue(StorageConsumptionEngine.temporaryExportFiles(in: root).isEmpty)
    }

    func testRepeatedRawArchiveSharesAndCancellationsDoNotGrowStorageOrChangeSources() throws {
        guard Bench.allowsPersistentStores else { throw XCTSkip("Uses disposable managed temporary files") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("archive-cycle-fixture-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("manual-records.json")
        let bytes = Data(repeating: 41, count: 250_000)
        try bytes.write(to: source)
        let pending = TemporaryFileStore.makeURL(prefix: "pending-import", pathExtension: "json",
                                                  cleanupExpiredFiles: false)
        defer { TemporaryFileStore.remove(pending) }
        try bytes.write(to: pending)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)],
                                              ofItemAtPath: pending.path)
        try Bench.measure("export.rawArchiveCleanup@small", tier: .small, iterations: 5) {
            let output = TemporaryFileStore.makeURL(prefix: "mapsake-raw-data", pathExtension: "zip",
                                                    cleanupExpiredFiles: false)
            defer { TemporaryFileStore.remove(output) }
            try RawDataArchiveService.createArchive(roots: [RawDataArchiveRoot(archivePrefix: "UserData", url: root)], output: output)
            XCTAssertTrue(TemporaryFileStore.isManaged(output))
            XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
            TemporaryFileStore.remove(output) // shared successfully OR cancelled; idempotent
            TemporaryFileStore.remove(output)
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
            XCTAssertEqual(try Data(contentsOf: source), bytes)
            XCTAssertEqual(try Data(contentsOf: pending), bytes, "Export does not sweep an older pending import")
        }
    }
}
