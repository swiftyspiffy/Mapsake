//
//  SQLiteDatabase.swift
//  Mapsake
//
//  Minimal read-only wrapper over the system SQLite3 (FTS5-capable). We use the
//  built-in library rather than a Swift package to keep the project dependency-free.
//
//  Thread-safe by serialization: one lock guards the connection + the prepared-statement
//  cache, so the gazetteer can be queried from background work (import resolve, photo
//  rebuild, forensics) and the main thread alike. Statements are prepared once per SQL
//  string and reused (hot paths like nearestCity during an import used to re-prepare the
//  identical SQL thousands of times).
//

import Foundation
import SQLite3

// SQLite wants to know whether to copy bound text. SQLITE_TRANSIENT = copy.
nonisolated private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

nonisolated final class SQLiteDatabase: @unchecked Sendable {
    private static let bundleFlags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
    private let bundleURI: String?
    private var handle: OpaquePointer
    private let lock = NSLock()
    /// SQL → prepared statement, reused across calls (finalized in deinit). Bounded in practice:
    /// every query in the app is a static SQL string (only IN-list placeholders vary).
    private var statements: [String: OpaquePointer] = [:]

    /// Only for a fixed file shipped in the signed app bundle. Never use for mutable stores.
    convenience init?(bundledGazetteer url: URL) {
        guard url.isFileURL else { return nil }
        let uri = URL(fileURLWithPath: url.path).absoluteString + "?immutable=1"
        self.init(filename: uri, flags: Self.bundleFlags)
    }

    /// Normal locking for other files, including writable WAL-mode import copies.
    convenience init?(path: String, readonly: Bool = true) {
        self.init(filename: path, flags: readonly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE)
    }

    private init?(filename: String, flags: Int32) {
        guard let db = Self.open(filename, flags: flags) else { return nil }
        handle = db
        bundleURI = flags == Self.bundleFlags ? filename : nil
    }

    private static func open(_ filename: String, flags: Int32) -> OpaquePointer? {
        var h: OpaquePointer?
        guard sqlite3_open_v2(filename, &h, flags, nil) == SQLITE_OK, let h else {
            if let h { sqlite3_close(h) }
            return nil
        }
        return h
    }

    deinit { close() }

    private func close() {
        for stmt in statements.values { sqlite3_finalize(stmt) }
        statements.removeAll()
        sqlite3_close(handle)
    }

    /// Prepares (or reuses) `sql`, binds `params` as text in order, and maps each result row.
    func query<T>(_ sql: String, _ params: [String] = [], _ map: (Row) -> T) -> [T] {
        queryIfAvailable(sql, params, map) ?? []
    }

    /// An optional index may be absent or unsupported on this SQLite build. Distinguish
    /// query failure from a valid empty result so callers can fall back only on failure.
    func queryIfAvailable<T>(_ sql: String, _ params: [String], _ map: (Row) -> T) -> [T]? {
        lock.lock(); defer { lock.unlock() }
        if let rows = execute(sql, params, map) { return rows }

        // The OS can invalidate a descriptor while the bundle resource is still readable.
        // FTS reports this as a virtual table error. Retry only the immutable database, once.
        guard let bundleURI,
              sqlite3_errcode(handle) == SQLITE_IOERR ||
                (sqlite3_errcode(handle) == SQLITE_ERROR &&
                 String(cString: sqlite3_errmsg(handle)).hasPrefix("vtable constructor failed")),
              let replacement = Self.open(bundleURI, flags: Self.bundleFlags) else { return nil }
        close()
        handle = replacement
        return execute(sql, params, map)
    }

    private func execute<T>(_ sql: String, _ params: [String], _ map: (Row) -> T) -> [T]? {
        let stmt: OpaquePointer
        if let cached = statements[sql] {
            stmt = cached
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
        } else {
            var prepared: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &prepared, nil) == SQLITE_OK, let prepared else {
                return nil
            }
            statements[sql] = prepared
            stmt = prepared
        }
        for (i, p) in params.enumerated() {
            sqlite3_bind_text(stmt, Int32(i + 1), p, -1, SQLITE_TRANSIENT)
        }
        var out: [T] = []
        var status = sqlite3_step(stmt)
        while status == SQLITE_ROW {
            out.append(map(Row(stmt: stmt)))
            status = sqlite3_step(stmt)
        }
        sqlite3_reset(stmt)   // release the read lock promptly between calls
        // A mapper may have side effects. Never replay rows it already received.
        return status == SQLITE_DONE || !out.isEmpty ? out : nil
    }

    /// A single result row with typed column accessors.
    struct Row {
        let stmt: OpaquePointer

        func text(_ i: Int32) -> String? {
            guard let c = sqlite3_column_text(stmt, i) else { return nil }
            return String(cString: c)
        }
        func double(_ i: Int32) -> Double? {
            sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, i)
        }
        func int(_ i: Int32) -> Int { Int(sqlite3_column_int64(stmt, i)) }
    }
}
