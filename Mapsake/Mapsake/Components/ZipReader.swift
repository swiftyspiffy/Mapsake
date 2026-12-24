//
//  ZipReader.swift
//  Mapsake
//
//  Minimal read-only ZIP extractor (no third-party dependency). Parses the central
//  directory ONCE into an `Index` (name → entry offsets), then extracts entries from it,
//  handling stored (method 0) and deflated (method 8, via the Compression framework) data.
//  Used for Tripsy backups (one SQLite entry) and Polarsteps exports, whose archives hold
//  many `trip/*/trip.json` files — re-scanning (and re-decoding every entry name in) the
//  central directory per extraction made multi-trip imports quadratic.
//

import Foundation
import Compression

nonisolated enum ZipReader {
    /// The parsed central directory of one archive.
    struct Index {
        fileprivate struct Entry {
            let method: Int
            let compSize: Int
            let uncompSize: Int
            let localOff: Int
        }
        fileprivate var entries: [String: Entry] = [:]
        /// All entry names in the archive.
        var names: [String] { Array(entries.keys) }
    }

    /// Parse the central directory once (name strings decoded a single time).
    static func index(of data: Data) -> Index {
        let n = data.count
        var out = Index()
        guard n > 22 else { return out }
        func u16(_ o: Int) -> Int { Int(data[o]) | (Int(data[o + 1]) << 8) }
        func u32(_ o: Int) -> Int {
            Int(data[o]) | (Int(data[o + 1]) << 8) | (Int(data[o + 2]) << 16) | (Int(data[o + 3]) << 24)
        }
        // Find End Of Central Directory (PK\x05\x06), scanning back over the comment.
        var eocd = -1
        let minStart = max(0, n - 65_557)
        var i = n - 22
        while i >= minStart {
            if data[i] == 0x50, data[i + 1] == 0x4B, data[i + 2] == 0x05, data[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { return out }

        let count = u16(eocd + 10)
        var cd = u32(eocd + 16)
        for _ in 0..<count {
            guard cd + 46 <= n, data[cd] == 0x50, data[cd + 1] == 0x4B, data[cd + 2] == 0x01, data[cd + 3] == 0x02
            else { break }
            let method = u16(cd + 10)
            let compSize = u32(cd + 20)
            let uncompSize = u32(cd + 24)
            let nameLen = u16(cd + 28)
            let extraLen = u16(cd + 30)
            let commentLen = u16(cd + 32)
            let localOff = u32(cd + 42)
            if let name = String(bytes: data[(cd + 46)..<min(cd + 46 + nameLen, n)], encoding: .utf8) {
                out.entries[name] = Index.Entry(method: method, compSize: compSize,
                                                uncompSize: uncompSize, localOff: localOff)
            }
            cd += 46 + nameLen + extraLen + commentLen
        }
        return out
    }

    /// Extract one entry using a pre-parsed index (cheap to call repeatedly).
    static func extract(named target: String, from data: Data, index: Index, limit: Int = .max) -> Data? {
        let n = data.count
        guard let e = index.entries[target], e.compSize <= limit, e.uncompSize <= limit else { return nil }
        func u16(_ o: Int) -> Int { Int(data[o]) | (Int(data[o + 1]) << 8) }
        guard e.localOff + 30 <= n, data[e.localOff] == 0x50, data[e.localOff + 1] == 0x4B,
              data[e.localOff + 2] == 0x03, data[e.localOff + 3] == 0x04 else { return nil }
        let lNameLen = u16(e.localOff + 26)
        let lExtraLen = u16(e.localOff + 28)
        let start = e.localOff + 30 + lNameLen + lExtraLen
        guard start + e.compSize <= n else { return nil }
        let payload = data.subdata(in: start..<(start + e.compSize))
        if e.method == 0 { return payload }
        if e.method == 8 { return inflate(payload, expectedSize: e.uncompSize) }
        return nil
    }

    /// One-shot convenience (single-entry archives like Tripsy).
    static func extract(named target: String, from data: Data) -> Data? {
        extract(named: target, from: data, index: index(of: data))
    }

    /// All entry names listed in the archive's central directory.
    static func entryNames(from data: Data) -> [String] {
        index(of: data).names
    }

    private static func inflate(_ data: Data, expectedSize: Int) -> Data? {
        guard expectedSize > 0 else { return nil }
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: expectedSize)
        defer { dst.deallocate() }
        let written = data.withUnsafeBytes { raw -> Int in
            guard let src = raw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_decode_buffer(dst, expectedSize, src, data.count, nil, COMPRESSION_ZLIB)
        }
        return written > 0 ? Data(bytes: dst, count: written) : nil
    }
}
