//
//  Release11116Build80Support.swift
//  Mapsake
//
//  Small, testable policies shared by the build-80 Atlas, profile, Journal, and data-ownership UI.
//

import CryptoKit
import Foundation
import MapKit
import OSLog
import UIKit
#if canImport(ZIPFoundation)
import ZIPFoundation
#endif

enum AtlasProjectionKind: String, Codable, Sendable {
    case standard
    case globe
}

enum AtlasRadiusPresentation {
    static func supports(_ projection: AtlasProjectionKind) -> Bool {
        switch projection {
        case .standard, .globe: true
        }
    }
}

struct AtlasCameraResetCommand: Equatable, Sendable {
    let centerLatitude: Double
    let centerLongitude: Double
    let distance: Double
    let pitch: Double
    let heading: Double
}

enum AtlasCameraResetPolicy {
    static func command(projection: AtlasProjectionKind) -> AtlasCameraResetCommand {
        switch projection {
        case .globe:
            AtlasCameraResetCommand(
                centerLatitude: 20, centerLongitude: 0, distance: 42_000_000,
                pitch: 0, heading: 0)
        case .standard:
            AtlasCameraResetCommand(
                centerLatitude: 15, centerLongitude: 0, distance: 38_000_000,
                pitch: 0, heading: 0)
        }
    }
}

enum FeaturedDestinationIconPolicy {
    static func symbol(
        for kind: FeaturedDestinationKind, landmarkAsset: String?
    ) -> String {
        landmarkAsset ?? (kind == .nationalPark ? "leaf.fill" : "building.columns.fill")
    }
}

enum AtlasControlPagingDirection: Sendable {
    case left
    case right
}

/// The Atlas control has exactly three ordered pages. Cues are derived from this policy so a page
/// never hides a direction that can still be swiped, and never advertises a direction past an edge.
enum AtlasControlPagingPolicy {
    static let pages = 0...2

    static func destination(
        from page: Int, direction: AtlasControlPagingDirection
    ) -> Int? {
        guard pages.contains(page) else { return nil }
        let candidate = direction == .left ? page - 1 : page + 1
        return pages.contains(candidate) ? candidate : nil
    }
}

enum ProfileMediaKind: String, Codable, Identifiable, Hashable, Sendable {
    case avatar
    case banner

    var id: String { rawValue }

    var pixelSize: CGSize {
        self == .avatar ? CGSize(width: 768, height: 768) : CGSize(width: 1_600, height: 600)
    }

    /// Keep both synced images comfortably below CloudKit's per-record payload ceiling after the
    /// other Profile fields are included. The crop editor never stores the selected original.
    var maximumBytes: Int { self == .avatar ? 250_000 : 500_000 }
}

/// One atomic navigation value for the profile media editor. Keeping the kind and source bytes in
/// one item prevents SwiftUI from presenting an empty crop destination while a PhotosPicker sheet
/// is still dismissing.
struct ProfileMediaEditorRequest: Identifiable, Hashable, Sendable {
    enum ResetBehavior: Hashable, Sendable {
        /// Reset an existing picture to the exact saved image supplied to the editor.
        case restoreSavedImage
        /// Reset a newly selected picture to its initial centered, unrotated aspect-fill framing.
        case selectedImageDefaults
    }

    let id: UUID
    let kind: ProfileMediaKind
    let resetBehavior: ResetBehavior
    let source: Data

    init(
        id: UUID = UUID(), kind: ProfileMediaKind,
        resetBehavior: ResetBehavior = .selectedImageDefaults, source: Data
    ) {
        self.id = id
        self.kind = kind
        self.resetBehavior = resetBehavior
        self.source = source
    }
}

/// Unsaved profile edits remain isolated from SwiftData until the user taps Save. Navigating to,
/// cancelling, or retrying the crop editor therefore cannot clear or partially save the form.
struct ProfileEditDraft: Codable, Equatable, Sendable {
    var name: String
    var avatar: Data?
    var banner: Data?

    mutating func apply(_ data: Data, for kind: ProfileMediaKind) {
        switch kind {
        case .avatar: avatar = data
        case .banner: banner = data
        }
    }
}

struct ProfileMediaTransform: Equatable, Sendable {
    var scale: CGFloat
    var offsetX: CGFloat
    var offsetY: CGFloat
    var rotationDegrees: CGFloat

    static let identity = ProfileMediaTransform(
        scale: 1, offsetX: 0, offsetY: 0, rotationDegrees: 0)

    static func fromPreview(
        scale: CGFloat, offset: CGSize, previewSize: CGSize, rotationDegrees: CGFloat
    ) -> ProfileMediaTransform {
        guard previewSize.width > 0, previewSize.height > 0 else { return .identity }
        return ProfileMediaTransform(
            scale: scale,
            offsetX: offset.width / previewSize.width,
            offsetY: offset.height / previewSize.height,
            rotationDegrees: rotationDegrees)
    }
}

enum ProfileMediaCropEngine {
    static func render(
        _ data: Data, kind: ProfileMediaKind, transform: ProfileMediaTransform
    ) -> Data? {
        Log.measure("profileMedia.crop") {
            renderImpl(data, kind: kind, transform: transform)
        }
    }

    private static func renderImpl(
        _ data: Data, kind: ProfileMediaKind, transform: ProfileMediaTransform
    ) -> Data? {
        guard let input = UIImage(data: data), input.size.width > 0, input.size.height > 0 else {
            return nil
        }
        let target = kind.pixelSize
        let safeScale = min(8, max(1, transform.scale))
        let radians = transform.rotationDegrees * .pi / 180
        let rotatedBounds = CGRect(origin: .zero, size: input.size)
            .applying(CGAffineTransform(rotationAngle: radians)).standardized.size
        let aspectFill = max(target.width / max(1, rotatedBounds.width),
                             target.height / max(1, rotatedBounds.height))
        let drawScale = aspectFill * safeScale
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let result = UIGraphicsImageRenderer(size: target, format: format).image { renderer in
            UIColor.black.setFill()
            renderer.fill(CGRect(origin: .zero, size: target))
            let context = renderer.cgContext
            context.translateBy(
                x: target.width / 2 + transform.offsetX * target.width,
                y: target.height / 2 + transform.offsetY * target.height)
            context.rotate(by: radians)
            context.scaleBy(x: drawScale, y: drawScale)
            input.draw(at: CGPoint(x: -input.size.width / 2, y: -input.size.height / 2))
        }
        var quality: CGFloat = kind == .avatar ? 0.88 : 0.86
        var encoded = result.jpegData(compressionQuality: quality)
        while let data = encoded, data.count > kind.maximumBytes, quality > 0.42 {
            quality -= 0.08
            encoded = result.jpegData(compressionQuality: quality)
        }
        guard let encoded, encoded.count <= kind.maximumBytes else { return nil }
        return encoded
    }
}

enum RawDataArchiveError: Error {
    case unavailable
    case invalidRoot
}

struct RawDataArchiveRoot: Equatable, Sendable {
    let archivePrefix: String
    let url: URL
}

enum RawDataArchiveService {
    /// Only directories Mapsake writes through public container APIs. The container root also
    /// contains Apple-owned metadata that an app cannot read and that is not user data.
    static func ownedDataRoots(appContainer: URL, sharedContainer: URL?) -> [RawDataArchiveRoot] {
        var candidates: [(String, URL)] = [
            ("AppData-Documents", appContainer.appendingPathComponent("Documents", isDirectory: true)),
            ("AppData-ApplicationSupport", appContainer.appendingPathComponent(
                "Library/Application Support", isDirectory: true)),
            ("AppData-Caches", appContainer.appendingPathComponent("Library/Caches", isDirectory: true)),
            ("AppData-Preferences", appContainer.appendingPathComponent(
                "Library/Preferences", isDirectory: true)),
        ]
        if let sharedContainer {
            candidates += [
                ("SharedData-ShareInbox", sharedContainer.appendingPathComponent(
                    "ShareInbox", isDirectory: true)),
                ("SharedData-ApplicationSupport", sharedContainer.appendingPathComponent(
                    "Library/Application Support", isDirectory: true)),
                ("SharedData-Caches", sharedContainer.appendingPathComponent(
                    "Library/Caches", isDirectory: true)),
                ("SharedData-Preferences", sharedContainer.appendingPathComponent(
                    "Library/Preferences", isDirectory: true)),
            ]
        }
        return candidates.compactMap { prefix, url in
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { return nil }
            return RawDataArchiveRoot(archivePrefix: prefix, url: url)
        }
    }

    static func snapshot(root: URL) throws -> [String: String] {
        var result: [String: String] = [:]
        for (relative, url) in try files(root: root, excluding: nil) {
            result[relative] = SHA256.hash(data: try Data(contentsOf: url))
                .map { String(format: "%02x", $0) }.joined()
        }
        return result
    }

    static func createArchive(root: URL, output: URL) throws {
        try Log.measure("rawDataArchive.create") {
            try createArchiveImpl(root: root, output: output)
        }
    }

    static func createArchive(roots: [RawDataArchiveRoot], output: URL) throws {
        try Log.measure("rawDataArchive.create") {
            #if canImport(ZIPFoundation)
            guard !roots.isEmpty, output.isFileURL else { throw RawDataArchiveError.invalidRoot }
            try? FileManager.default.removeItem(at: output)
            guard let archive = Archive(url: output, accessMode: .create) else {
                throw RawDataArchiveError.unavailable
            }
            for root in roots {
                let prefix = safeArchivePrefix(root.archivePrefix)
                guard !prefix.isEmpty else { throw RawDataArchiveError.invalidRoot }
                for (relative, fileURL) in try files(root: root.url, excluding: output) {
                    let size = try fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    let handle = try FileHandle(forReadingFrom: fileURL)
                    defer { try? handle.close() }
                    try archive.addEntry(
                        with: "\(prefix)/\(relative)", type: .file,
                        uncompressedSize: Int64(size), compressionMethod: .deflate
                    ) { position, count in
                        try handle.seek(toOffset: UInt64(position))
                        return try handle.read(upToCount: count) ?? Data()
                    }
                }
            }
            #else
            throw RawDataArchiveError.unavailable
            #endif
        }
    }

    private static func createArchiveImpl(root: URL, output: URL) throws {
        #if canImport(ZIPFoundation)
        guard root.isFileURL, output.isFileURL else { throw RawDataArchiveError.invalidRoot }
        try? FileManager.default.removeItem(at: output)
        guard let archive = Archive(url: output, accessMode: .create) else {
            throw RawDataArchiveError.unavailable
        }
        for (relative, _) in try files(root: root, excluding: output) {
            try archive.addEntry(with: relative, relativeTo: root)
        }
        #else
        throw RawDataArchiveError.unavailable
        #endif
    }

    static func extractArchive(_ archiveURL: URL, to destination: URL) throws {
        #if canImport(ZIPFoundation)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        guard let archive = Archive(url: archiveURL, accessMode: .read) else {
            throw RawDataArchiveError.unavailable
        }
        for entry in archive {
            let target = destination.appendingPathComponent(entry.path)
            let resolvedRoot = destination.standardizedFileURL.path + "/"
            guard target.standardizedFileURL.path.hasPrefix(resolvedRoot) else { continue }
            try FileManager.default.createDirectory(
                at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            _ = try archive.extract(entry, to: target)
        }
        #else
        throw RawDataArchiveError.unavailable
        #endif
    }

    private static func files(root: URL, excluding output: URL?) throws -> [(String, URL)] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: Array(keys),
            options: [.skipsPackageDescendants], errorHandler: { _, _ in true }) else {
            throw RawDataArchiveError.invalidRoot
        }
        let rootPath = root.standardizedFileURL.path + "/"
        let outputPath = output?.standardizedFileURL.path
        var result: [(String, URL)] = []
        for case let url as URL in enumerator {
            guard FileManager.default.isReadableFile(atPath: url.path),
                  let values = try? url.resourceValues(forKeys: keys) else {
                Log.data.debug("Raw archive skipped unreadable app-owned item")
                continue
            }
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  url.standardizedFileURL.path != outputPath else { continue }
            let absolute = url.standardizedFileURL.path
            guard absolute.hasPrefix(rootPath) else { continue }
            result.append((String(absolute.dropFirst(rootPath.count)), url))
        }
        return result.sorted { $0.0 < $1.0 }
    }

    private static func safeArchivePrefix(_ value: String) -> String {
        value.split(separator: "/").filter { $0 != "." && $0 != ".." }
            .joined(separator: "_")
    }
}

enum StorageConsumptionCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case appBinary
    case travelDatabase
    case profileMedia
    case passportData
    case sharedContainer
    case photoIndexes
    case cache
    case temporaryExports
    case other

    var id: String { rawValue }
}

enum StorageCleanupPolicy {
    static func canClean(_ category: StorageConsumptionCategory) -> Bool {
        category == .temporaryExports || category == .photoIndexes
    }
}

enum StorageConsumptionRefreshPolicy {
    /// Retain the latest read-only measurement while the storage screen remains in the
    /// navigation stack. A pull-to-refresh or cleanup can explicitly request a fresh scan.
    static func shouldMeasure(hasSnapshot: Bool, explicitlyRequested: Bool) -> Bool {
        explicitlyRequested || !hasSnapshot
    }
}

struct StorageConsumptionItem: Identifiable, Equatable, Sendable {
    var id: String { category.rawValue }
    let category: StorageConsumptionCategory
    let bytes: Int64
}

enum StorageConsumptionEngine {
    static func sortedBySize(_ items: [StorageConsumptionItem]) -> [StorageConsumptionItem] {
        items.sorted {
            if $0.bytes == $1.bytes { return $0.category.rawValue < $1.category.rawValue }
            return $0.bytes > $1.bytes
        }
    }

    /// Profile media is stored inside the SwiftData SQLite files, not as separately named files.
    /// Break it out as a logical category while preserving the measured total and without opening,
    /// rewriting, or migrating the database.
    static func breakingOutEmbeddedProfileMedia(
        _ items: [StorageConsumptionItem], profileMediaBytes: Int64
    ) -> [StorageConsumptionItem] {
        var totals = Dictionary(uniqueKeysWithValues: items.map { ($0.category, $0.bytes) })
        let current = totals[.profileMedia, default: 0]
        let requested = max(current, max(0, profileMediaBytes))
        let additional = requested - current
        let database = totals[.travelDatabase, default: 0]
        let transferred = min(database, additional)
        totals[.travelDatabase] = database - transferred
        totals[.profileMedia] = current + transferred
        return StorageConsumptionCategory.allCases.map {
            StorageConsumptionItem(category: $0, bytes: totals[$0, default: 0])
        }
    }

    static func measure(
        bundleURL: URL, dataRoot: URL, sharedContainerURL: URL? = nil
    ) -> [StorageConsumptionItem] {
        Log.measure("storage.measure") {
            measureImpl(
                bundleURL: bundleURL, dataRoot: dataRoot,
                sharedContainerURL: sharedContainerURL)
        }
    }

    private static func measureImpl(
        bundleURL: URL, dataRoot: URL, sharedContainerURL: URL?
    ) -> [StorageConsumptionItem] {
        var totals = Dictionary(uniqueKeysWithValues: StorageConsumptionCategory.allCases.map { ($0, Int64(0)) })
        totals[.appBinary] = directorySize(bundleURL)
        // SwiftData's default groupContainer is .automatic: the shared container can contain the
        // authoritative travel store, not just widget snapshots. Classify BOTH roots identically,
        // except that cleanup is only offered for the exact local files our cleanup action owns.
        let shared = sharedContainerURL?.standardizedFileURL.resolvingSymlinksInPath()
        let roots: [(URL, Bool)] = [(dataRoot.standardizedFileURL.resolvingSymlinksInPath(), false)]
            + (shared.map { [($0, true)] } ?? [])
        var measuredRoots = Set<String>()
        for (root, isShared) in roots {
            guard measuredRoots.insert(root.path).inserted,
                  let enumerator = FileManager.default.enumerator(
                    at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
                    options: [], errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in enumerator {
                if !isShared, let shared, root != shared,
                   url.standardizedFileURL.path == shared.path {
                    enumerator.skipDescendants()
                    continue
                }
                guard let values = try? url.resourceValues(
                    forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                    values.isSymbolicLink != true, values.isRegularFile == true else { continue }
                // Never classify by an absolute sandbox path: Simulator/test roots often contain
                // "tmp", "profile", or "passport", which previously reclassified every file.
                guard let relative = StorageDiagnostics.relativePath(of: url, within: root)?.lowercased() else {
                    Log.data.error("Storage measurement skipped a path outside its root")
                    continue
                }
                totals[category(for: relative, isShared: isShared), default: 0]
                    += Int64(values.fileSize ?? 0)
            }
        }
        return totals.map { StorageConsumptionItem(category: $0.key, bytes: $0.value) }
            .sorted { $0.category.rawValue < $1.category.rawValue }
    }

    private static func category(for path: String, isShared: Bool) -> StorageConsumptionCategory {
        if !isShared, path.hasPrefix("/library/caches/") {
            return path == "/library/caches/photo-explorer-index.plist" ? .photoIndexes : .cache
        }
        let name = URL(fileURLWithPath: path).lastPathComponent
        let databaseExtensions = [".store", ".sqlite", ".sqlite3", ".db"]
        if databaseExtensions.contains(where: {
            name.hasSuffix($0) || name.hasSuffix($0 + "-wal") || name.hasSuffix($0 + "-shm")
                || name.hasSuffix($0 + "-journal")
        }) || path.contains("_support/_external_data/") {
            return .travelDatabase
        }
        // Pending share imports can be the only remaining copy of user-provided files. Do not
        // mistake one named "photo-index" or "export" for a disposable application cache.
        if isShared { return .sharedContainer }
        if path.hasPrefix("/tmp/") {
            return isTemporaryExport(relativePath: path) ? .temporaryExports : .other
        }
        if path.contains("passport") || path.contains("stamp") { return .passportData }
        if path.contains("avatar") || path.contains("profile") || path.contains("banner") {
            return .profileMedia
        }
        return .other
    }

    /// The storage label and the cleanup button must use the same narrow ownership rule.
    static func isTemporaryExport(relativePath: String) -> Bool {
        let parts = relativePath.split(separator: "/")
        // The managed directory also contains pending import copies. Only our uniquely named
        // raw-export ZIPs are disposable here; never treat every managed file as an export.
        if parts.count == 3, parts[0] == "tmp", parts[1] == "mapsake-generated" {
            let name = String(parts[2])
            let prefix = "mapsake-raw-data-"
            guard name.hasPrefix(prefix), name.hasSuffix(".zip") else { return false }
            return UUID(uuidString: String(name.dropFirst(prefix.count).dropLast(4))) != nil
        }
        guard parts.count == 2, parts[0] == "tmp" else { return false }
        return StorageScratchCleanup.rawExportName(String(parts[1]))
    }

    static func temporaryExportFiles(in root: URL) -> [URL] {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        let managed = root.appendingPathComponent("mapsake-generated", isDirectory: true)
        return [root, managed].flatMap { directory -> [URL] in
            guard (try? directory.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true,
                  let files = try? manager.contentsOfDirectory(at: directory,
                    includingPropertiesForKeys: Array(keys)) else { return [] }
            return files.filter { file in
                let path = directory == root ? "tmp/\(file.lastPathComponent)"
                    : "tmp/mapsake-generated/\(file.lastPathComponent)"
                guard isTemporaryExport(relativePath: path),
                      let attributes = try? file.resourceValues(forKeys: keys) else { return false }
                return attributes.isRegularFile == true && attributes.isSymbolicLink != true
            }
        }
    }

    private static func directorySize(_ root: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [], errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            // Foundation does not descend through symlinks. Calling skipDescendants on a
            // non-directory can also omit siblings on some runtimes.
            if values?.isSymbolicLink == true { continue }
            if values?.isRegularFile == true { total += Int64(values?.fileSize ?? 0) }
        }
        return total
    }
}

struct JournalPostSummary: Codable, Identifiable, Equatable, Sendable {
    var id: String { slug }
    let slug: String
    let title: String
    let summary: String
    let publishedAt: Date
    let readingMinutes: Int
    let url: URL
    let heroImageURL: URL?
}

struct JournalPost: Codable, Identifiable, Equatable, Sendable {
    var id: String { slug }
    let slug: String
    let title: String
    let summary: String
    let publishedAt: Date
    let readingMinutes: Int
    let url: URL
    let heroImageURL: URL?
    let bodyMarkdown: String
}

struct JournalListResponse: Codable, Equatable, Sendable {
    let posts: [JournalPostSummary]
}

extension JSONDecoder {
    static var mapsakeJournal: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

@MainActor
final class JournalService {
    static let shared = JournalService()
    private let baseURL = URL(string: "https://mapsake.app/api/journal")!

    func list() async throws -> [JournalPostSummary] {
        var request = URLRequest(url: baseURL)
        request.cachePolicy = .returnCacheDataElseLoad
        request.setValue("Mapsake iOS Journal", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.httpsDownloads.data(for: request)
        try Self.validate(response)
        return try JSONDecoder.mapsakeJournal.decode(JournalListResponse.self, from: data).posts
    }

    func post(slug: String) async throws -> JournalPost {
        let safeSlug = slug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? slug
        var request = URLRequest(url: baseURL.appendingPathComponent(safeSlug))
        request.cachePolicy = .returnCacheDataElseLoad
        request.setValue("Mapsake iOS Journal", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.httpsDownloads.data(for: request)
        try Self.validate(response)
        return try JSONDecoder.mapsakeJournal.decode(JournalPost.self, from: data)
    }

    private static func validate(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }
}
