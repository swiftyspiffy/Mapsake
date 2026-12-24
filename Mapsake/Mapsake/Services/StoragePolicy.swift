//
//  StoragePolicy.swift
//  Mapsake
//
//  Shared storage rules for local files. Regenerable indexes are excluded from device backups;
//  user-authored data (SwiftData, stamp edits, constellation curation) remains backup-eligible.
//

import Foundation
import OSLog

nonisolated enum StoragePolicy {
    static func excludeFromBackup(_ url: URL) {
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        do {
            try target.setResourceValues(values)
        } catch {
            Log.data.error("Could not exclude regenerable file from backup: \(error.localizedDescription, privacy: .public)")
        }
    }
}
