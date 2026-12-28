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

    func testOnlyBundledQueriesRecoverFromAnInvalidatedConnection() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "gazetteer", withExtension: "sqlite"))
        let bundled = try XCTUnwrap(SQLiteDatabase(bundledGazetteer: url))
        let ordinary = try XCTUnwrap(SQLiteDatabase(path: url.path))
        let query = "SELECT lower('BERLIN')"
        for database in [bundled, ordinary] {
            let handles = database.query("SELECT 1") { sqlite3_db_handle($0.stmt) }
            let handle = try XCTUnwrap(handles.compactMap { $0 }.first)
            // Fail only this connection. Reopening the same file restores SQLite's built-in lower().
            XCTAssertEqual(sqlite3_create_function_v2(handle, "lower", 1, SQLITE_UTF8, nil, { context, _, _ in
                sqlite3_result_error_code(context, SQLITE_IOERR)
            }, nil, nil, nil), SQLITE_OK)
        }
        XCTAssertTrue(ordinary.query(query) { $0.text(0) }.isEmpty)
        var mapped: [String] = []
        _ = bundled.query("SELECT 'first' UNION ALL SELECT lower('SECOND')") { row in
            mapped.append(row.text(0) ?? "")
        }
        XCTAssertEqual(mapped, ["first"], "Never replay a mapper after it received a row")
        for _ in 0..<2 {
            XCTAssertEqual(bundled.query(query) { $0.text(0) }, ["berlin"])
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
