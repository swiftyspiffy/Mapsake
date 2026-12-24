import Foundation
import OSLog

/// Only obsolete, directly-owned upload scratch and raw-export copies are eligible. No content
/// reads, recursive deletes, database maintenance or guesses based on a .json/.zip extension.
nonisolated enum StorageScratchCleanup {
    static let minimumAge: TimeInterval = 7 * 86_400

    enum Kind: String, Sendable, Hashable {
        case legacySharing = "legacy-sharing-scratch"
        case rawExport = "owned-raw-export"
    }

    struct File: Sendable {
        let url: URL
        let name: String
        let bytes: Int64
        let modified: Date
        let inode: UInt64
        let device: UInt64
        let kind: Kind
    }

    struct Plan: Sendable {
        let root: URL
        let files: [File]
        let complete: Bool
        var reclaimableBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
    }

    struct Outcome: Sendable {
        var removedFiles = 0
        var removedBytes: Int64 = 0
        var skippedFiles = 0
    }

    static func rawExportName(_ name: String) -> Bool {
        let prefix = "mapsake-raw-data-"
        guard name.hasPrefix(prefix), name.hasSuffix(".zip") else { return false }
        return UUID(uuidString: String(name.dropFirst(prefix.count).dropLast(4))) != nil
    }

    static func kind(relativePath: String) -> Kind? {
        let parts = relativePath.split(separator: "/")
        guard parts.count == 2, parts[0] == "tmp" else { return nil }
        let name = String(parts[1])
        if rawExportName(name) { return .rawExport }
        if name.hasPrefix("sharedmap-"), name.hasSuffix(".json"),
           UUID(uuidString: String(name.dropFirst(10).dropLast(5))) != nil { return .legacySharing }
        let ext = (name as NSString).pathExtension
        guard name.hasPrefix("public-"), ["json", "jpg"].contains(ext) else { return nil }
        let code = String(name.dropFirst(7).dropLast(ext.count + 1))
        guard code.count == 16, code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return .legacySharing
    }

    static func scan(temporaryRoot: URL = FileManager.default.temporaryDirectory,
                     now: Date = .now, maximumEntries: Int = 50_000,
                     kinds: Set<Kind> = [.legacySharing, .rawExport],
                     isCancelled: () -> Bool = { Task.isCancelled }) -> Plan {
        Log.measure("storage.scratchPlan") {
            let root = temporaryRoot.standardizedFileURL.resolvingSymlinksInPath()
            let start = ContinuousClock.now
            var files: [File] = []
            var complete = true
            // Stream direct children instead of allocating every filename before applying a cap.
            guard let urls = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [],
                options: [.skipsSubdirectoryDescendants], errorHandler: { _, _ in complete = false; return false }) else {
                return Plan(root: root, files: [], complete: false)
            }
            var index = 0
            while true {
                if isCancelled() || index >= maximumEntries || start.duration(to: .now) > .seconds(5) {
                    complete = false; break
                }
                // Foundation's URL/stat bridging creates autoreleased objects. Drain per entry
                // INCLUDING nextObject(), not just inspection. Do not prefetch URL properties:
                // nil requests Foundation's default set and retains unnecessary filesystem data.
                var foundEntry = false
                let eligible: File? = autoreleasepool {
                    guard let url = urls.nextObject() as? URL else { return nil }
                    foundEntry = true
                    guard
                          let kind = kind(relativePath: "/tmp/" + url.lastPathComponent), kinds.contains(kind) else { return nil }
                    guard let file = inspect(url, kind: kind) else { complete = false; return nil }
                    guard now.timeIntervalSince(file.modified) >= minimumAge else { return nil }
                    return file
                }
                guard foundEntry else { break }
                index += 1
                if let eligible { files.append(eligible) }
            }
            // Cache each basename once. NSURL.lastPathComponent inside O(n log n) comparisons
            // created tens of thousands of bridged temporary objects during one small sweep.
            return Plan(root: root, files: files.sorted { $0.name < $1.name }, complete: complete)
        }
    }

    /// Old upload copies are not backups and no current producer consumes these legacy paths.
    /// Do not include raw exports here: those still require the Inspector's explicit confirmation.
    /// Call off-main after first paint. Each pass is bounded and cancellation-aware; leftovers
    /// remain safe for a later launch or the existing explicit cleanup.
    static func cleanupObsoleteUploads(temporaryRoot: URL = FileManager.default.temporaryDirectory,
                                       now: Date = .now, maximumEntries: Int = 5_000,
                                       maximumRemovals: Int = 500,
                                       isCancelled: () -> Bool = { Task.isCancelled }) -> Outcome {
        Log.measure("storage.legacySweep") {
            let start = ContinuousClock.now
            func stop() -> Bool { isCancelled() || start.duration(to: .now) >= .seconds(3) }
            guard !stop() else { return Outcome() }
            let plan = scan(temporaryRoot: temporaryRoot, now: now,
                            maximumEntries: min(5_000, max(0, maximumEntries)),
                            kinds: [.legacySharing], isCancelled: stop)
            let bounded = Plan(root: plan.root,
                               files: Array(plan.files.prefix(min(500, max(0, maximumRemovals)))),
                               complete: plan.complete)
            return remove(bounded, now: now, isCancelled: stop)
        }
    }

    static func remove(_ plan: Plan, now: Date = .now,
                       isCancelled: () -> Bool = { Task.isCancelled }) -> Outcome {
        var outcome = Outcome()
        // Do not follow a replaced parent into some other storage container.
        guard plan.root.standardizedFileURL.resolvingSymlinksInPath().path == plan.root.path else { return outcome }
        for file in plan.files {
            if isCancelled() { break }
            autoreleasepool {
                guard file.url.deletingLastPathComponent().standardizedFileURL.path == plan.root.path,
                      kind(relativePath: "/tmp/" + file.url.lastPathComponent) == file.kind,
                      let current = inspect(file.url, kind: file.kind),
                      current.bytes == file.bytes, current.modified == file.modified,
                      current.inode == file.inode, current.device == file.device,
                      now.timeIntervalSince(current.modified) >= minimumAge else {
                    outcome.skippedFiles += 1; return
                }
                do {
                    try FileManager.default.removeItem(at: file.url)
                    outcome.removedFiles += 1; outcome.removedBytes += file.bytes
                } catch {
                    outcome.skippedFiles += 1
                    Log.data.error("Scratch cleanup failed (code \((error as NSError).code, privacy: .public))")
                }
            }
        }
        Log.data.info("Storage cleanup removed \(outcome.removedFiles, privacy: .public) old scratch files, \(outcome.removedBytes, privacy: .public) bytes; skipped \(outcome.skippedFiles, privacy: .public)")
        return outcome
    }

    private static func inspect(_ url: URL, kind: Kind) -> File? {
        guard let values = try? FileManager.default.attributesOfItem(atPath: url.path),
              values[.type] as? FileAttributeType == .typeRegular,
              (values[.referenceCount] as? NSNumber)?.intValue == 1,
              let bytes = values[.size] as? NSNumber,
              let modified = values[.modificationDate] as? Date,
              let inode = values[.systemFileNumber] as? NSNumber,
              let device = values[.systemNumber] as? NSNumber else { return nil }
        return File(url: url, name: url.lastPathComponent, bytes: bytes.int64Value, modified: modified,
                    inode: inode.uint64Value, device: device.uint64Value, kind: kind)
    }
}
