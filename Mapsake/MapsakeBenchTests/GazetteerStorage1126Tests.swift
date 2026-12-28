import XCTest
import SQLite3
@testable import Mapsake

final class GazetteerStorage1126Tests: XCTestCase {
    func testBundledQueriesDoNotHoldAReadLock() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "gazetteer", withExtension: "sqlite"))
        let database = try XCTUnwrap(SQLiteDatabase(bundledGazetteer: url))
        let query = "SELECT time_zone FROM city_timezone LIMIT 2"
        for _ in 0..<2 {
            let zones = database.query(query) { row in
                let handle = sqlite3_db_handle(row.stmt)
                var state: Int32 = -1
                XCTAssertEqual(sqlite3_db_readonly(handle, "main"), 1)
                XCTAssertEqual(sqlite3_file_control(handle, "main", SQLITE_FCNTL_LOCKSTATE, &state), SQLITE_OK)
                XCTAssertEqual(state, SQLITE_LOCK_NONE)
                return row.text(0)
            }
            XCTAssertEqual(zones.compactMap { $0 }.count, 2)
        }
    }

    func testBundledReferenceSizeDoesNotGrowByRestoringUnusedFTSBookkeeping() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "gazetteer", withExtension: "sqlite"))
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        // The owner raised the cap from 70 MB to 75 MB for 1.20.0's small airports (70.83 MB).
        XCTAssertLessThanOrEqual(try XCTUnwrap(size), 75_000_000,
            "Review reference-data growth explicitly; do not silently restore unused search_docsize")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        func scalar(_ sql: String) throws -> Int {
            var statement: OpaquePointer?
            XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &statement, nil), SQLITE_OK)
            defer { sqlite3_finalize(statement) }
            XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
            return Int(sqlite3_column_int64(statement, 0))
        }
        XCTAssertEqual(try scalar("SELECT COUNT(*) FROM sqlite_master WHERE name='search_docsize'"), 0)
        XCTAssertEqual(try scalar("SELECT COUNT(*) FROM search"), 246_957)
        XCTAssertEqual(try scalar("SELECT COUNT(*) FROM city"), 234_045)
        XCTAssertEqual(try scalar("SELECT COUNT(*) FROM city_timezone"), 234_045)
        XCTAssertEqual(try scalar("SELECT COUNT(*) FROM country"), 252)
        XCTAssertEqual(try scalar("SELECT COUNT(*) FROM region"), 3_861)
        // 1.20.0 adds every small airport with an IATA code (4,228). Photos and other nearby
        // coordinates infer only the 5,332 large, medium and scheduled small ones.
        XCTAssertEqual(try scalar("SELECT COUNT(*) FROM airport"), 8_792)
        XCTAssertEqual(try scalar("SELECT COUNT(*) FROM airport WHERE proximity = 1"), 5_332)
    }
}
