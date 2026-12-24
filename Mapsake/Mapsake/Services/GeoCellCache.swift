//
//  GeoCellCache.swift
//  Mapsake
//
//  Persists the photo-derivation cell map (~2 km cell -> country ISO2 + admin-1 code) across
//  launches. Deriving photo marks is a pure geometry function of coordinates, so once a
//  cell is resolved it never needs the polygon ray casts or the ocean nearest-city fallback
//  again: the once-per-app-update rebuild repopulates this cache, and every later trigger
//  (photo-filter changes, the Places browser's first open) runs warm.
//
//  Invalidation is by construction: the file is dropped when the schema version, the app build
//  (geometry ships in the bundle, so any geometry change implies a new build), or the cell size
//  changes. Filter and blacklist changes do NOT invalidate it: cells are pure geometry, and
//  those settings apply after the cell lookup. Write-back stores only the cells touched by the
//  current run, so the file tracks the currently occupied cell set and self-prunes cells whose
//  photos were deleted.
//

import Foundation
import OSLog

nonisolated enum GeoCellCache {
    static let schemaVersion = 1
    /// Above this the file stops being worth its decode time; keep the run in-memory only.
    static let cellCap = 300_000

    private static let lock = NSLock()

    private struct Envelope: Codable {
        var version: Int
        var build: String
        var cellDeg: Double
        var cells: [String: String]   // "x:y" -> "ISO|region" (either side may be empty)
    }

    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("geo-cell-cache.json")
    }

    private static var currentBuild: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? ""
    }

    /// The persisted cell map, or empty when missing/invalidated.
    static func load() -> [ImportEngine.GeoCell: (iso: String, region: String?)] {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL) else {
            Log.imports.info("Geo cell cache: cold (no file)")
            return [:]
        }
        guard let env = try? JSONDecoder().decode(Envelope.self, from: data),
              env.version == schemaVersion,
              env.build == currentBuild,
              env.cellDeg == ImportEngine.geoCellDeg else {
            Log.imports.info("Geo cell cache: invalidated (schema/build/cell-size changed)")
            return [:]
        }
        var out: [ImportEngine.GeoCell: (iso: String, region: String?)] = [:]
        out.reserveCapacity(env.cells.count)
        for (key, value) in env.cells {
            let kp = key.split(separator: ":")
            guard kp.count == 2, let x = Int(kp[0]), let y = Int(kp[1]) else { continue }
            let vp = value.split(separator: "|", omittingEmptySubsequences: false)
            let iso = vp.isEmpty ? "" : String(vp[0])
            let region = vp.count > 1 && !vp[1].isEmpty ? String(vp[1]) : nil
            out[ImportEngine.GeoCell(x: x, y: y)] = (iso, region)
        }
        Log.imports.info("Geo cell cache: loaded \(out.count, privacy: .public) cell(s)")
        return out
    }

    /// Persist the cells touched by a derivation run (atomic, excluded from backups).
    static func persist(_ cells: [ImportEngine.GeoCell: (iso: String, region: String?)]) {
        guard !cells.isEmpty else { return }
        guard cells.count <= cellCap else {
            Log.imports.warning("Geo cell cache: \(cells.count, privacy: .public) cells exceeds the cap; keeping in-memory only")
            return
        }
        var dict: [String: String] = [:]
        dict.reserveCapacity(cells.count)
        for (cell, info) in cells {
            dict["\(cell.x):\(cell.y)"] = "\(info.iso)|\(info.region ?? "")"
        }
        let env = Envelope(version: schemaVersion, build: currentBuild,
                           cellDeg: ImportEngine.geoCellDeg, cells: dict)
        lock.lock(); defer { lock.unlock() }
        do {
            let data = try JSONEncoder().encode(env)
            var url = fileURL
            try data.write(to: url, options: .atomic)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true   // purely derivable, never worth iCloud space
            try? url.setResourceValues(values)
            let kb = data.count / 1024
            Log.imports.info("Geo cell cache: persisted \(dict.count, privacy: .public) cell(s), \(kb, privacy: .public) KB")
            PerfStore.shared.updateDataCounts(["geoCellCacheKB": kb])
        } catch {
            Log.imports.error("Geo cell cache: persist failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Delete the cache (re-scan places, factory reset, bench hygiene).
    static func reset() {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
        Log.imports.info("Geo cell cache: reset")
    }
}
