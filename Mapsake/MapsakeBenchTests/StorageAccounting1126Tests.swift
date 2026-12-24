import XCTest
@testable import Mapsake

@MainActor
final class StorageAccounting1126Tests: XCTestCase {
    private func write(_ root: URL, _ path: String, bytes: Int) throws -> URL {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 37, count: bytes).write(to: file)
        return file
    }

    func testAliasedStorageRootsDoNotHideCachesOrExportOwnership() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("storage-1126-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let actual = root.appendingPathComponent("actual")
        let files = try [
            write(actual, "data/Library/Caches/photo-explorer-index.plist", bytes: 10),
            write(actual, "data/Library/Caches/network.db", bytes: 20),
            write(actual, "data/tmp/mapsake-raw-data-\(UUID()).zip", bytes: 30),
            write(actual, "data/tmp/private-import.json", bytes: 40),
            write(actual, "shared/Library/Application Support/default.store", bytes: 50),
        ]
        let before = try files.map { try Data(contentsOf: $0) }
        let alias = root.appendingPathComponent("much-longer-ancestor-alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: actual)
        for base in [actual, alias] {
            let items = StorageConsumptionEngine.measure(bundleURL: root.appendingPathComponent("missing.app"),
                dataRoot: base.appendingPathComponent("data"), sharedContainerURL: base.appendingPathComponent("shared"))
            let totals = Dictionary(uniqueKeysWithValues: items.map { ($0.category, $0.bytes) })
            XCTAssertEqual(totals[.photoIndexes], 10)
            XCTAssertEqual(totals[.cache], 20)
            XCTAssertEqual(totals[.temporaryExports], 30)
            XCTAssertEqual(totals[.other], 40)
            XCTAssertEqual(totals[.travelDatabase], 50)
            XCTAssertEqual(items.reduce(0) { $0 + $1.bytes }, 150)
        }
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, before)
    }

    func testInstalledSizeIncludesExtensionsAndFrameworksWithoutFollowingLinks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bundle-1126-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Mapsake.app")
        _ = try write(app, "Mapsake", bytes: 10)
        _ = try write(app, "PlugIns/Widget.appex/Localizable.strings", bytes: 20)
        _ = try write(app, "Frameworks/Library.framework/Library", bytes: 30)
        let outside = try write(root, "outside/private-notes", bytes: 500)
        try FileManager.default.createSymbolicLink(at: app.appendingPathComponent("linked"),
                                                 withDestinationURL: outside.deletingLastPathComponent())
        let items = StorageConsumptionEngine.measure(bundleURL: app, dataRoot: root.appendingPathComponent("missing"))
        XCTAssertEqual(items.first { $0.category == .appBinary }?.bytes, 60)
        let report = StorageDiagnostics.capture(roots: [.init(id: "app", url: app)])
        XCTAssertEqual(report.logicalBytes, 60)
        XCTAssertEqual(report.skippedSymlinks, 1)
        XCTAssertEqual(try Data(contentsOf: outside).count, 500)
    }

    func testTemporaryOwnershipNeverUsesBroadFilenamePrefixes() {
        let id = UUID().uuidString
        XCTAssertTrue(StorageConsumptionEngine.isTemporaryExport(relativePath: "/tmp/mapsake-raw-data-\(id).zip"))
        for path in ["/tmp/mapsake-my-only-backup.zip", "/tmp/mapsake-private-notes.json",
                     "/tmp/mapsake-raw-data-not-a-uuid.zip", "/tmp/mapsake-generated/import-\(id).zip",
                     "/Documents/mapsake-raw-data-\(id).zip", "/ShareInbox/mapsake-raw-data-\(id).zip"] {
            XCTAssertFalse(StorageConsumptionEngine.isTemporaryExport(relativePath: path), path)
        }
    }

    func testReportIdentifiesOldProducerPatternsWithoutPrivateNamesOrContents() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostic-1126-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID().uuidString
        let files = try [write(root, "tmp/sharedmap-\(id).json", bytes: 120),
                         write(root, "tmp/mapsake-raw-data-\(id).zip", bytes: 60),
                         write(root, "tmp/my-private-travel-backup.zip", bytes: 40),
                         write(root, "tmp/mapsake-generated/sharedmap-\(id).json", bytes: 20)]
        let report = StorageDiagnostics.capture(roots: [.init(id: "data", url: root)])
        XCTAssertEqual(report.groups.first { $0.category == "legacy-sharing-scratch" }?.logicalBytes, 120)
        XCTAssertEqual(report.groups.first { $0.category == "legacy-sharing-scratch" }?.fileTypes, ["json": 120])
        XCTAssertEqual(report.groups.first { $0.category == "owned-raw-export" }?.logicalBytes, 60)
        XCTAssertEqual(report.groups.first { $0.category == "archives-protected" }?.logicalBytes, 40)
        XCTAssertEqual(report.groups.first { $0.category == "other-temporary-protected" }?.logicalBytes, 20)
        let json = String(decoding: try report.encoded(), as: UTF8.self)
        for privateValue in [id, root.path, "my-private-travel-backup"] { XCTAssertFalse(json.contains(privateValue)) }
        XCTAssertEqual(try files.map { try Data(contentsOf: $0).count }, [120, 60, 40, 20])
    }

    func testRootFailuresRemainUsefulWithoutLeakingPaths() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("private-name-\(UUID())")
        let report = StorageDiagnostics.capture(roots: [.init(id: "shared", url: missing)])
        XCTAssertFalse(report.complete)
        XCTAssertEqual(report.rootErrors["shared"], report.errors)
        XCTAssertFalse(String(decoding: try report.encoded(), as: UTF8.self).contains(missing.lastPathComponent))
    }
}
