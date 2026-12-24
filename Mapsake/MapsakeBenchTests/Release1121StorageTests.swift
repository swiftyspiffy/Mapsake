import XCTest
@testable import Mapsake

@MainActor
final class Release1121StorageTests: XCTestCase {
    func testSharedSwiftDataIsTravelDataNotWidgetStorageAndMeasurementIsReadOnly() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapsake-storage-1121-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = root.appendingPathComponent("Mapsake.app")
        let local = root.appendingPathComponent("Data")
        let shared = root.appendingPathComponent("Group")
        let files: [(URL, Int)] = [
            (bundle.appendingPathComponent("Mapsake"), 50),
            (shared.appendingPathComponent("Library/Application Support/default.store"), 500),
            (shared.appendingPathComponent("Library/Application Support/default.store-wal"), 200),
            (shared.appendingPathComponent("Library/Application Support/default.store-shm"), 30),
            (shared.appendingPathComponent("Library/Application Support/.default_SUPPORT/_EXTERNAL_DATA/blob"), 70),
            (shared.appendingPathComponent("Library/Preferences/widgets.plist"), 10),
            (shared.appendingPathComponent("ShareInbox/pending-backup.json"), 60),
            (local.appendingPathComponent("Library/Caches/photo-explorer-index.plist"), 100),
            (local.appendingPathComponent("Library/Caches/network/Cache.db"), 17),
            (local.appendingPathComponent("Library/Application Support/saved-trips.json"), 80),
            (local.appendingPathComponent("Library/Application Support/photo-metadata.json"), 90),
            (local.appendingPathComponent("tmp/mapsake-raw-data-\(UUID()).zip"), 20),
            (local.appendingPathComponent("tmp/pending-user-import.json"), 40),
        ]
        for (url, count) in files {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try Data(repeating: 23, count: count).write(to: url)
        }
        let before = try files.map { try Data(contentsOf: $0.0) }
        for _ in 0..<3 {
            let items = StorageConsumptionEngine.measure(
                bundleURL: bundle, dataRoot: local, sharedContainerURL: shared)
            let totals = Dictionary(uniqueKeysWithValues: items.map { ($0.category, $0.bytes) })
            XCTAssertEqual(totals[.travelDatabase], 800)
            XCTAssertEqual(totals[.sharedContainer], 70)
            XCTAssertEqual(totals[.photoIndexes], 100)
            XCTAssertEqual(totals[.cache], 17, "Network cache databases are not the travel database")
            XCTAssertEqual(totals[.temporaryExports], 20)
            XCTAssertEqual(items.reduce(0) { $0 + $1.bytes }, Int64(files.reduce(0) { $0 + $1.1 }))
        }
        XCTAssertEqual(try files.map { try Data(contentsOf: $0.0) }, before)
    }

    func testProfileMediaBreakoutCannotInventBytesOrUnderflowDatabase() {
        for database in [Int64(0), 10, 1_000] {
            for media in [Int64(-100), 0, 5, 50, 100_000] {
                let input = [StorageConsumptionItem(category: .travelDatabase, bytes: database),
                             StorageConsumptionItem(category: .profileMedia, bytes: 12)]
                let result = StorageConsumptionEngine.breakingOutEmbeddedProfileMedia(
                    input, profileMediaBytes: media)
                XCTAssertEqual(result.reduce(0) { $0 + $1.bytes }, database + 12)
                XCTAssertTrue(result.allSatisfy { $0.bytes >= 0 })
            }
        }
    }

    func testSharedContainerNestedInsideDataIsCountedOnlyOnce() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapsake-nested-1121-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("Group")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 100).write(to: shared.appendingPathComponent("snapshot.json"))
        let result = StorageConsumptionEngine.measure(
            bundleURL: root.appendingPathComponent("Missing.app"), dataRoot: root,
            sharedContainerURL: shared)
        XCTAssertEqual(result.reduce(0) { $0 + $1.bytes }, 100)
    }

    func testLargeSharedStoreAccountingIsBoundedAndPreservesFiles() throws {
        guard BenchTiers.includes(.stress) else { return }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapsake-shared-bench-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let shared = root.appendingPathComponent("Group/Library/Application Support/.default_SUPPORT/_EXTERNAL_DATA")
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        for index in 0..<2_000 {
            try Data(repeating: UInt8(index % 251), count: 64)
                .write(to: shared.appendingPathComponent("blob-\(index)"))
        }
        var total: Int64 = 0
        Bench.measure("storage.measureShared@stress", op: "storage.measure", tier: .stress,
                      iterations: 4, warmup: 1) {
            total = StorageConsumptionEngine.measure(
                bundleURL: root.appendingPathComponent("Missing.app"),
                dataRoot: root.appendingPathComponent("Data"),
                sharedContainerURL: root.appendingPathComponent("Group"))
                .reduce(0) { $0 + $1.bytes }
        }
        XCTAssertEqual(total, 128_000)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: shared.path).count, 2_000)
        XCTAssertFalse(StorageCleanupPolicy.canClean(.sharedContainer))
        XCTAssertFalse(StorageCleanupPolicy.canClean(.travelDatabase))
    }
}
