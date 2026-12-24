import Foundation
import CryptoKit

/// Opt-in metadata inventory. Never opens file contents, databases, PhotoKit or CloudKit.
/// Ordinary feedback redacts names. Detailed capture is explicitly scoped to diagnostic entry points.
nonisolated enum StorageDiagnostics {
    enum DetailLevel: String, Codable, Sendable { case redacted, detailed }
    static let maximumAttachmentBytes = 32 * 1024 * 1024
    static let maximumManifestBytes = 24 * 1024 * 1024
    struct Root: Sendable { let id: String; let url: URL }
    struct Capacity: Codable, Sendable {
        let totalBytes: Int64?
        let availableBytes: Int64?
    }
    struct Group: Codable, Sendable {
        let root: String
        let category: String
        var files = 0
        var logicalBytes: Int64 = 0
        var allocatedBytes: Int64 = 0
        var allocatedSizeUnavailable = 0
        var excludedFromBackupFiles = 0
        var ageBuckets: [String: Int64] = [:]
        var sizeBuckets: [String: Int] = [:]
        var fileTypes: [String: Int64] = [:]
    }
    struct File: Codable, Sendable {
        let root: String
        let category: String
        let identifier: String
        let knownName: String?
        let fileType: String
        let logicalBytes: Int64
        let allocatedBytes: Int64?
        let ageBucket: String
        let excludedFromBackup: Bool?
        var relativePath: String?
        var modifiedAt: Date?
        var createdAt: Date?
        var permissions: Int?
        var linkCount: Int?
        var fileNumber: UInt64?
        var deviceNumber: UInt64?
    }
    struct FileError: Codable, Sendable {
        let root: String
        let relativePath: String?
        let domain: String
        let code: Int
    }
    struct Report: Codable, Sendable {
        let schemaVersion = 1
        let reportKind = "mapsake.storage"
        let explicitUserConsent = true
        let capturedAt: Date
        let appVersion: String
        let osVersion: String
        let capacity: Capacity?
        let maximumEntries: Int
        let maximumSeconds: Double
        var durationMilliseconds = 0.0
        var complete = true
        var stopReason: String?
        var entriesVisited = 0
        var fileCount = 0
        var logicalBytes: Int64 = 0
        var allocatedBytes: Int64 = 0
        var skippedSymlinks = 0
        var skippedOverlappingRoots = 0
        var errors: [String: Int] = [:]
        var rootErrors: [String: [String: Int]] = [:]
        var groups: [Group] = []
        var largestFiles: [File] = []
        var detailLevel: DetailLevel?
        var files: [File]?
        var fileErrors: [FileError]?
        var accountingNotes = [
            "Metadata only. No file contents, original names, absolute paths, travel records, photos, credentials or device identifiers.",
            "Logical bytes and allocated bytes are separate measures; never add them together. Missing allocated sizes are counted explicitly.",
            "Live files may change during enumeration. APFS clones/hard links, purgeable storage, OS caches outside the sandbox and Settings accounting can differ. Not an atomic backup or exact physical ownership total.",
            "App bundle is reported separately from Documents & Data. Shared app-group data can contain the authoritative travel database.",
            "Database journals/external blobs, photo metadata, pending feedback/imports and unknown files are not cleanup recommendations. No files are changed. Recognized scratch names identify historical producers, not eligibility: local cleanup separately checks age, location and unchanged file identity.",
            "Age buckets describe file modification age, not photo capture or travel dates. Unknown names use a one-report salted hash, never stable identifiers.",
        ]
        func encoded() throws -> Data {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(self)
            guard data.count <= StorageDiagnostics.maximumAttachmentBytes else {
                throw EncodingError.invalidValue(data.count,
                    .init(codingPath: [], debugDescription: "Storage report exceeds attachment limit"))
            }
            return data
        }
    }

    static func captureDevice(detailLevel: DetailLevel = .redacted) -> Report {
        let manager = FileManager.default
        let documents = manager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let root = documents.deletingLastPathComponent()
        var roots = [Root(id: "app", url: Bundle.main.bundleURL), .init(id: "data", url: root)]
        if let shared = manager.containerURL(forSecurityApplicationGroupIdentifier: "group.org.example.Mapsake") {
            roots.append(.init(id: "shared", url: shared))
        }
        roots.append(.init(id: "temporary", url: manager.temporaryDirectory))
        let values = try? root.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey])
        let capacity = Capacity(totalBytes: values?.volumeTotalCapacity.map(Int64.init),
            availableBytes: values?.volumeAvailableCapacity.map(Int64.init))
        return capture(roots: roots, capacity: capacity, detailLevel: detailLevel, isCancelled: { Task.isCancelled })
    }

    static func capture(roots: [Root], capacity: Capacity? = nil, detailLevel: DetailLevel = .redacted,
                        maximumEntries: Int = 50_000, maximumSeconds: Double = 10,
                        maximumManifestBytes: Int = StorageDiagnostics.maximumManifestBytes,
                        isCancelled: @escaping () -> Bool = { false }) -> Report {
        Log.measure(detailLevel == .detailed ? "storage.detailed" : "storage.diagnostics") {
            captureImpl(roots: roots, capacity: capacity, maximumEntries: maximumEntries,
                        maximumSeconds: maximumSeconds, detailLevel: detailLevel,
                        maximumManifestBytes: maximumManifestBytes, isCancelled: isCancelled)
        }
    }

    private static func captureImpl(roots: [Root], capacity: Capacity?, maximumEntries: Int,
                                    maximumSeconds: Double, detailLevel: DetailLevel,
                                    maximumManifestBytes: Int, isCancelled: @escaping () -> Bool) -> Report {
        let start = ContinuousClock.now
        let now = Date()
        let salt = UUID().uuidString
        var report = Report(capturedAt: now,
            appVersion: "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))",
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString, capacity: capacity,
            maximumEntries: max(0, maximumEntries), maximumSeconds: max(0, maximumSeconds))
        report.detailLevel = detailLevel
        let detailed = detailLevel == .detailed
        if detailed {
            report.files = []
            report.fileErrors = []
            report.accountingNotes[0] = "Detailed metadata: original filenames, root-relative paths, sizes, dates, permissions, link counts and file identifiers. No file contents, absolute sandbox paths, photos or credential values."
            report.accountingNotes[5] = "Age buckets and timestamps describe file modification/creation, not photo capture or travel dates. All measured regular files are included until a declared entry, time or payload limit; symlinks are never followed."
        }
        let manifestEncoder = JSONEncoder()
        manifestEncoder.dateEncodingStrategy = .iso8601
        var manifestBytes = 0
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey,
            .fileSizeKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
            .contentModificationDateKey, .isExcludedFromBackupKey]
        var groups: [String: Group] = [:]
        var scannedRoots: [String] = []
        var activeRoot = "unknown"
        var activeRootURL: URL?
        func recordError(_ error: Error, at url: URL? = nil) {
            let ns = error as NSError
            // Never expose localized descriptions/userInfo: they can contain private file paths.
            let domain = [NSCocoaErrorDomain, NSPOSIXErrorDomain].contains(ns.domain) ? ns.domain : "other"
            report.errors["\(domain):\(ns.code)", default: 0] += 1
            report.rootErrors[activeRoot, default: [:]]["\(domain):\(ns.code)", default: 0] += 1
            if detailed, (report.fileErrors?.count ?? 0) < 1_000 {
                report.fileErrors?.append(.init(root: activeRoot,
                    relativePath: url.flatMap { file in activeRootURL.flatMap { relativePath(of: file, within: $0) } },
                    domain: domain, code: ns.code))
            }
            report.complete = false
        }
        func shouldStop() -> Bool {
            if isCancelled() { report.stopReason = "cancelled" }
            else if report.entriesVisited >= report.maximumEntries { report.stopReason = "entry-limit" }
            else if start.duration(to: .now) >= .seconds(report.maximumSeconds) { report.stopReason = "time-limit" }
            if report.stopReason != nil { report.complete = false; return true }
            return false
        }
        // Resolve root aliases before parent-first ordering; do not follow enumerated symlinks.
        let sorted = roots.map {
            Root(id: $0.id, url: $0.url.standardizedFileURL.resolvingSymlinksInPath())
        }.sorted { $0.url.path.count < $1.url.path.count }
        for root in sorted {
            if shouldStop() { break }
            activeRoot = root.id
            activeRootURL = root.url
            let url = root.url
            let canonical = url.path
            if scannedRoots.contains(where: { canonical == $0 || canonical.hasPrefix($0 + "/") }) {
                report.skippedOverlappingRoots += 1
                continue
            }
            do {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey])
                guard values.isDirectory == true else { throw CocoaError(.fileReadUnknown) }
            } catch { recordError(error, at: url); continue }
            scannedRoots.append(canonical)
            guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys),
                options: [], errorHandler: { failedURL, failure in recordError(failure, at: failedURL); return !shouldStop() }) else {
                report.errors["enumerator-unavailable", default: 0] += 1
                report.rootErrors[root.id, default: [:]]["enumerator-unavailable", default: 0] += 1
                report.complete = false
                continue
            }
            while let file = enumerator.nextObject() as? URL {
                if shouldStop() { break }
                report.entriesVisited += 1
                do {
                    let values = try file.resourceValues(forKeys: keys)
                    if values.isSymbolicLink == true {
                        report.skippedSymlinks += 1
                        continue
                    }
                    guard values.isRegularFile == true else { continue }
                    guard let originalRelative = relativePath(of: file, within: url) else {
                        report.errors["path-outside-root", default: 0] += 1
                        report.rootErrors[root.id, default: [:]]["path-outside-root", default: 0] += 1
                        report.complete = false
                        continue
                    }
                    let relative = originalRelative.lowercased()
                    let category = category(relative, root: root.id)
                    let logical = Int64(max(0, values.fileSize ?? 0))
                    let allocated = (values.totalFileAllocatedSize ?? values.fileAllocatedSize).map { Int64(max(0, $0)) }
                    let age = values.contentModificationDate.map { now.timeIntervalSince($0) }
                    let ageBucket = age.map { $0 < 0 ? "future" : $0 < 86_400 ? "under-1-day" : $0 < 604_800 ? "1-7-days" : $0 < 2_592_000 ? "7-30-days" : "over-30-days" } ?? "unknown"
                    let sizeBucket = logical < 1_024 ? "under-1-KiB" : logical < 1_048_576 ? "1-KiB-1-MiB" : logical < 10_485_760 ? "1-10-MiB" : "over-10-MiB"
                    let key = root.id + ":" + category
                    var group = groups[key] ?? Group(root: root.id, category: category)
                    group.files += 1; group.logicalBytes += logical; group.allocatedBytes += allocated ?? 0
                    if allocated == nil { group.allocatedSizeUnavailable += 1 }
                    if values.isExcludedFromBackup == true { group.excludedFromBackupFiles += 1 }
                    group.ageBuckets[ageBucket, default: 0] += logical
                    group.sizeBuckets[sizeBucket, default: 0] += 1
                    let fileType = knownTypes.contains(file.pathExtension.lowercased()) ? file.pathExtension.lowercased() : "other"
                    group.fileTypes[fileType, default: 0] += logical
                    groups[key] = group
                    report.fileCount += 1; report.logicalBytes += logical; report.allocatedBytes += allocated ?? 0
                    // Retain only the top 128 rows, not a potentially enormous per-file manifest.
                    let belongsInLargest = report.largestFiles.count < 128 || logical > (report.largestFiles.last?.logicalBytes ?? 0)
                    if detailed || belongsInLargest {
                        let identifier = SHA256.hash(data: Data((salt + root.id + relative).utf8)).prefix(12)
                            .map { String(format: "%02x", $0) }.joined()
                        var row = File(root: root.id, category: category, identifier: identifier,
                            knownName: detailed ? file.lastPathComponent : root.id == "app" ? String(relative.prefix(200))
                                : knownNames.contains(file.lastPathComponent) ? file.lastPathComponent : nil,
                            fileType: knownTypes.contains(file.pathExtension.lowercased()) ? file.pathExtension.lowercased() : "other",
                            logicalBytes: logical, allocatedBytes: allocated, ageBucket: ageBucket,
                            excludedFromBackup: values.isExcludedFromBackup)
                        if detailed {
                            row.relativePath = originalRelative
                            row.modifiedAt = values.contentModificationDate
                            do {
                                let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
                                row.createdAt = attributes[.creationDate] as? Date
                                row.permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue
                                row.linkCount = (attributes[.referenceCount] as? NSNumber)?.intValue
                                row.fileNumber = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
                                row.deviceNumber = (attributes[.systemNumber] as? NSNumber)?.uint64Value
                            } catch { recordError(error, at: file) }
                            let rowBytes = (try? manifestEncoder.encode(row).count) ?? Self.maximumManifestBytes
                            guard manifestBytes + rowBytes + 1 <= max(0, min(maximumManifestBytes, Self.maximumManifestBytes)) else {
                                report.stopReason = "manifest-byte-limit"
                                report.complete = false
                                break
                            }
                            manifestBytes += rowBytes + 1
                            report.files?.append(row)
                        }
                        if belongsInLargest {
                            report.largestFiles.append(row)
                            report.largestFiles.sort { $0.logicalBytes > $1.logicalBytes }
                            if report.largestFiles.count > 128 { report.largestFiles.removeLast() }
                        }
                    }
                } catch { recordError(error, at: file) }
            }
        }
        report.groups = groups.values.sorted {
            $0.logicalBytes == $1.logicalBytes ? $0.root + $0.category < $1.root + $1.category : $0.logicalBytes > $1.logicalBytes
        }
        let elapsed = start.duration(to: .now).components
        report.durationMilliseconds = Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15
        return report
    }

    private static let knownNames: Set<String> = ["default.store", "default.store-wal", "default.store-shm",
        "photo-metadata.json", "photo-explorer-index.plist", "geo-cell-cache.json", "cloudkit-mirroring-events.json"]
    private static let knownTypes: Set<String> = ["json", "plist", "zip", "jpg", "jpeg", "png", "heic", "mp4",
        "mov", "pdf", "sqlite", "sqlite3", "db", "store", "csv", "xlsx", "html", "geojson", "lzfse", "car"]

    /// Foundation can return /var URLs when enumeration began at /private/var (or vice versa).
    /// Validate the boundary before removing a prefix; never silently truncate an unrelated path.
    static func relativePath(of file: URL, within root: URL) -> String? {
        func relative(_ path: String, _ base: String) -> String? {
            let prefix = base.hasSuffix("/") ? base : base + "/"
            guard path.hasPrefix(prefix) else { return nil }
            return "/" + path.dropFirst(prefix.count)
        }
        if let path = relative(file.path, root.path) { return path }
        return relative(file.standardizedFileURL.resolvingSymlinksInPath().path,
                        root.standardizedFileURL.resolvingSymlinksInPath().path)
    }

    private static func category(_ path: String, root: String) -> String {
        if root == "app" { return "installed-app" }
        if path.hasPrefix("/library/application support/movement/")
            || path.hasPrefix("/library/application support/movementincoming/") { return "movement-protected" }
        if path.contains("/pendingfeedback/") { return "pending-feedback" }
        if path.contains("/shareinbox/") { return "pending-imports" }
        if path.contains("/caches/") {
            if path.contains("mapkit") || path.contains("geoservices") { return "system-map-cache" }
            if path.hasSuffix("/photo-explorer-index.plist") { return "derived-photo-search-index" }
            if path.contains("cloudkit") { return "cloudkit-cache" }
            return "other-cache"
        }
        if path.contains("_support/_external_data/") { return "database-external-blobs" }
        if path.hasSuffix("-wal") { return "database-wal" }
        if path.hasSuffix("-shm") || path.hasSuffix("-journal") { return "database-journal" }
        if [".store", ".sqlite", ".sqlite3", ".db"].contains(where: path.hasSuffix) { return "database" }
        if path.hasSuffix("/photo-metadata.json") { return "photo-metadata" }
        if path.hasSuffix("/geo-cell-cache.json") { return "derived-geocell-cache" }
        if path.contains("/diagnostics/") { return "diagnostic-history" }
        if root == "temporary" || path.hasPrefix("/tmp/") {
            let temporaryPath = root == "temporary" ? "/tmp" + path : path
            if let kind = StorageScratchCleanup.kind(relativePath: temporaryPath) { return kind.rawValue }
            if path.contains("/mapsake-upload-") { return "upload-scratch" }
            if path.hasSuffix(".zip") { return "archives-protected" }
            return "other-temporary-protected"
        }
        if path.contains("/preferences/") { return "preferences" }
        if path.hasSuffix(".zip") { return "archives-protected" }
        return "other-protected"
    }
}
