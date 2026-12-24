//
//  TemporaryFileStore.swift
//  Mapsake
//
//  Owns generated exports, import copies, and reel videos. Files are removed when their consumer
//  finishes and an age sweep at launch catches interrupted shares/renders from a killed process.
//

import Foundation
import OSLog

nonisolated enum TemporaryFileStore {
    private static let directoryName = "mapsake-generated"

    private static var directory: URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(directoryName, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func makeURL(prefix: String, pathExtension: String, cleanupExpiredFiles: Bool = true) -> URL {
        if cleanupExpiredFiles { cleanupExpired() }
        let safe = prefix.replacingOccurrences(of: "/", with: "-")
        return directory.appendingPathComponent("\(safe)-\(UUID().uuidString)")
            .appendingPathExtension(pathExtension)
    }

    static func makeURL(fileName: String) -> URL {
        let source = URL(fileURLWithPath: fileName)
        return makeURL(prefix: source.deletingPathExtension().lastPathComponent,
                       pathExtension: source.pathExtension)
    }

    /// Copy a dropped or file-picker document immediately while its security scope is valid. The
    /// import flow reads only this managed copy and still requires the normal review/commit step.
    static func importCopy(of source: URL) -> URL? {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let destination = makeURL(fileName: source.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: source, to: destination)
            Log.imports.info("Staged travel file for review: \(source.lastPathComponent, privacy: .public)")
            return destination
        } catch {
            Log.imports.error("Could not stage travel file \(source.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            remove(destination)
            return nil
        }
    }

    static func isManaged(_ url: URL) -> Bool {
        // iOS can spell the same temporary container as either `/var/...` or
        // `/private/var/...`. `resolvingSymlinksInPath()` does not normalize a URL whose final
        // file does not exist yet, so normalize that system alias explicitly after standardizing.
        // Managed imports are then returned to the batch screen and cleaned up correctly.
        let candidate = canonicalPath(url)
        let root = canonicalPath(directory)
        return candidate.hasPrefix(root + "/")
    }

    private static func canonicalPath(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        if path.hasPrefix("/private/var/") {
            return String(path.dropFirst("/private".count))
        }
        return path
    }

    static func remove(_ url: URL?) {
        guard let url, isManaged(url) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func cleanupExpired(olderThan age: TimeInterval = 24 * 3600) {
        let cutoff = Date().addingTimeInterval(-age)
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]) else { return }
        var removed = 0
        for url in urls {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if modified == nil || modified! < cutoff {
                if (try? FileManager.default.removeItem(at: url)) != nil { removed += 1 }
            }
        }
        if removed > 0 { Log.data.info("Removed \(removed, privacy: .public) expired temporary file(s)") }
    }

    static func reset() {
        try? FileManager.default.removeItem(at: directory)
    }
}
