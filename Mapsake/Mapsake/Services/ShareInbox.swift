//
//  ShareInbox.swift
//  Mapsake
//
//  The app side of the Share Extension handoff: reads what was shared into the app (a backup/export
//  file, a Maps/web URL, or text) from the App Group, so the app can run the real import or mark a
//  shared location. The extension only captures; the app does the work (keeps SwiftData in-process).
//

import Foundation
import OSLog

enum ShareInbox {
    static let groupID = "group.org.example.Mapsake"

    struct Item { let kind: String; let value: String }

    /// Read and clear the inbox.
    static func drain() -> [Item] {
        guard let defaults = UserDefaults(suiteName: groupID) else { return [] }
        let raw = (defaults.array(forKey: "share.inbox") as? [[String: String]]) ?? []
        defaults.removeObject(forKey: "share.inbox")
        return raw.compactMap { dict in
            guard let kind = dict["kind"], let value = dict["value"] else { return nil }
            return Item(kind: kind, value: value)
        }
    }

    private static var directory: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)?
            .appendingPathComponent("ShareInbox", isDirectory: true)
    }

    static func removeImportedFileIfOwned(_ url: URL) {
        guard let directory,
              url.standardizedFileURL.path.hasPrefix(directory.standardizedFileURL.path + "/") else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// The shell currently opens one shared backup at a time. Delete any additional copied files
    /// from the drained batch instead of losing their inbox references and leaking the copies.
    static func removeDiscardedFiles(from items: [Item], keeping keptPath: String?) {
        for item in items where item.kind == "file" && item.value != keptPath {
            removeImportedFileIfOwned(URL(fileURLWithPath: item.value))
        }
    }

    static func reset() {
        if let directory { try? FileManager.default.removeItem(at: directory) }
        UserDefaults(suiteName: groupID)?.removeObject(forKey: "share.inbox")
    }

    /// Pull a `lat,lon` pair out of a shared Maps/web URL or text (ll=, q=, sll=, or @lat,lng).
    static func coordinate(in string: String) -> (lat: Double, lon: Double)? {
        let patterns = ["[?&](?:ll|q|sll|center)=(-?\\d+\\.\\d+),(-?\\d+\\.\\d+)", "@(-?\\d+\\.\\d+),(-?\\d+\\.\\d+)"]
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(string.startIndex..., in: string)
            if let m = re.firstMatch(in: string, range: range), m.numberOfRanges >= 3,
               let latR = Range(m.range(at: 1), in: string), let lonR = Range(m.range(at: 2), in: string),
               let lat = Double(string[latR]), let lon = Double(string[lonR]),
               (-90...90).contains(lat), (-180...180).contains(lon) {
                return (lat, lon)
            }
        }
        return nil
    }
}
