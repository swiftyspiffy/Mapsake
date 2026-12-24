import Foundation
import SwiftData
import SwiftUI
import OSLog

nonisolated struct ImportedRoute: Codable, Identifiable, Equatable, Sendable {
    var id: String // SHA-256 of the original file, independent of filename and later edits.
    var name: String
    var pointCount: Int
    var pathCount: Int
    var distanceMeters: Double
    var startDate: Date?
    var endDate: Date?
    var visible = true
    var chunks: [String]
    var documentDigest: String
}

nonisolated struct ImportedRouteChunk: Codable, Sendable { var data: Data }
nonisolated struct ImportedRouteRecord: Sendable {
    var id: UUID
    var key: String
    var payload: Data?
    var updatedAt: Date
    var deleted: Bool
}
nonisolated struct LoadedImportedRoute: Identifiable, Sendable {
    var route: ImportedRoute
    var document: GPXDocument?
    var paths: [ImportedRoutePath] = []
    var id: String { route.id }
}

/// Normalized user-authored paths use the existing private store. Geometry is immutable and
/// chunked; only the small manifest changes on rename/visibility/delete. No capture ledger owns
/// this namespace, so older clients cannot mistake missing local routes for explicit deletion.
@Observable @MainActor final class ImportedRouteStore {
    static let shared = ImportedRouteStore()
    nonisolated static let prefix = "personal.route."
    nonisolated static let maximumPayloadBytes = 64_000
    private(set) var routes: [LoadedImportedRoute] = []
    private var loadingSignature = ""
    nonisolated static func key(_ id: String) -> String { prefix + id + ".metadata" }

    nonisolated static func winners(_ records: [ImportedRouteRecord]) -> [String: ImportedRouteRecord] {
        var result: [String: ImportedRouteRecord] = [:]
        for row in records where row.key.hasPrefix(prefix) {
            if let old = result[row.key], old.updatedAt > row.updatedAt ||
                (old.updatedAt == row.updatedAt && old.id.uuidString > row.id.uuidString) { continue }
            result[row.key] = row
        }
        return result
    }
    nonisolated static func load(_ records: [ImportedRouteRecord], prepareGeometry: Bool = true) -> [LoadedImportedRoute] {
        let current = winners(records)
        return current.values.compactMap { record -> LoadedImportedRoute? in
            guard record.key.hasSuffix(".metadata"), !record.deleted, let payload = record.payload,
                  payload.count <= maximumPayloadBytes,
                  let route = try? JSONDecoder().decode(ImportedRoute.self, from: payload),
                  validManifest(route), record.key == key(route.id) else { return nil }
            var bytes = Data()
            for (index, digest) in route.chunks.enumerated() {
                let chunkKey = prefix + route.id + ".chunk.\(index)." + digest
                guard let chunk = current[chunkKey], !chunk.deleted, let data = chunk.payload,
                      data.count <= maximumPayloadBytes,
                      let value = try? JSONDecoder().decode(ImportedRouteChunk.self, from: data),
                      GPXParser.digest(value.data) == digest,
                      bytes.count + value.data.count <= maximumDocumentBytes else {
                    return LoadedImportedRoute(route: route, document: nil)
                }
                bytes.append(value.data)
            }
            guard GPXParser.digest(bytes) == route.documentDigest,
                  let document = try? JSONDecoder().decode(GPXDocument.self, from: bytes),
                  (try? document.validated()) != nil, document.hasRoute,
                  document.points.count == route.pointCount, document.paths.count == route.pathCount else {
                return LoadedImportedRoute(route: route, document: nil)
            }
            return LoadedImportedRoute(route: route, document: document, paths: prepareGeometry ? ImportedRouteGeometry.paths(document, id: route.id + ":" + route.documentDigest) : [])
        }.sorted { $0.route.name.localizedStandardCompare($1.route.name) == .orderedAscending }
    }
    nonisolated static let maximumDocumentBytes = 64 * 1024 * 1024
    nonisolated static func validManifest(_ route: ImportedRoute) -> Bool {
        func digest(_ value: String) -> Bool { value.count == 64 && value.allSatisfy { $0.isHexDigit && !$0.isUppercase } }
        return digest(route.id) && digest(route.documentDigest) && !route.name.isEmpty && route.name.count <= 512
            && (2...GPXParser.maximumPoints).contains(route.pointCount)
            && (1...GPXParser.maximumPoints).contains(route.pathCount)
            && route.distanceMeters.isFinite && route.distanceMeters >= 0
            && !route.chunks.isEmpty && route.chunks.count <= 1700 && route.chunks.allSatisfy(digest)
    }
    static func snapshot(_ rows: [SyncedConfigurationRecord]) -> [ImportedRouteRecord] {
        rows.map { .init(id: $0.id, key: $0.key, payload: $0.payload, updatedAt: $0.updatedAt, deleted: $0.isTombstone) }
    }
    static func signature(_ rows: [SyncedConfigurationRecord]) -> String {
        var hash = Hasher()
        for row in rows.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            hash.combine(row.id); hash.combine(row.updatedAt); hash.combine(row.payload?.count); hash.combine(row.isTombstone)
        }
        return String(hash.finalize())
    }
    func reload(_ rows: [SyncedConfigurationRecord], signature: String) async {
        loadingSignature = signature
        let values = Self.snapshot(rows)
        let loaded = await Task.detached(priority: .utility) { Self.load(values) }.value
        guard !Task.isCancelled, loadingSignature == signature else { return }
        routes = loaded
    }
    @discardableResult
    nonisolated static func save(document: GPXDocument, source: Data, filename: String, container: ModelContainer) throws -> ImportedRoute {
        let document = try document.validated()
        guard document.hasRoute, source.count <= GPXParser.maximumFileBytes else { throw GPXParser.Failure.invalid }
        let id = GPXParser.digest(source), context = ModelContext(container), manifestKey = key(id)
        let existing = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>(predicate: #Predicate { $0.key == manifestKey }))
        let previous = existing.max {
            $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt < $1.updatedAt
        }
        if let previous, !previous.isTombstone, let bytes = previous.payload,
           let route = try? JSONDecoder().decode(ImportedRoute.self, from: bytes), validManifest(route) { return route }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(document)
        guard bytes.count <= maximumDocumentBytes else { throw GPXParser.Failure.invalid }
        var digests: [String] = []
        for offset in stride(from: 0, to: bytes.count, by: 40_000) {
            try Task.checkCancellation()
            let chunk = bytes.subdata(in: offset..<min(bytes.count, offset + 40_000)), digest = GPXParser.digest(chunk)
            let payload = try encoder.encode(ImportedRouteChunk(data: chunk))
            guard payload.count <= maximumPayloadBytes else { throw GPXParser.Failure.invalid }
            let chunkKey = prefix + id + ".chunk.\(digests.count)." + digest
            let prior = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>(predicate: #Predicate { $0.key == chunkKey })).map(\.updatedAt).max() ?? .distantPast
            context.insert(SyncedConfigurationRecord(key: chunkKey, payload: payload,
                updatedAt: max(.now, prior.addingTimeInterval(0.001))))
            digests.append(digest)
        }
        let title = document.name.isEmpty ? document.paths.first(where: { !$0.name.isEmpty })?.name : document.name
        let fallback = URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent
        let dates = document.dateRange
        let route = ImportedRoute(id: id, name: String((title?.isEmpty == false ? title! : (fallback.isEmpty ? String(localized: "GPX Routes") : fallback)).prefix(512)),
            pointCount: document.points.count, pathCount: document.paths.count, distanceMeters: document.distanceMeters,
            startDate: dates?.lowerBound, endDate: dates?.upperBound, chunks: digests, documentDigest: GPXParser.digest(bytes))
        let payload = try encoder.encode(route)
        guard payload.count <= maximumPayloadBytes else { throw GPXParser.Failure.invalid }
        let timestamp = max(.now, (previous?.updatedAt ?? .distantPast).addingTimeInterval(0.001))
        context.insert(SyncedConfigurationRecord(key: manifestKey, payload: payload, updatedAt: timestamp))
        try Task.checkCancellation()
        do { try context.save() }
        catch { context.rollback(); Log.imports.error("Imported route save failed"); throw error }
        Log.imports.info("Saved imported route: \(document.points.count, privacy: .public) points")
        return route
    }
    static func update(_ route: ImportedRoute, container: ModelContainer, deleting: Bool = false) throws {
        guard validManifest(route) else { throw GPXParser.Failure.invalid }
        // Revision checks prevent an open editor from reviving a route deleted by another device.
        let context = ModelContext(container), manifestKey = key(route.id)
        let rows = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>(predicate: #Predicate { $0.key == manifestKey }))
        guard let latest = TravelPersonalization.winners(rows)[manifestKey], !latest.isTombstone else { throw PersonalizationError.changedSinceEditing }
        let payload = deleting ? nil : try JSONEncoder().encode(route)
        guard (payload?.count ?? 0) <= maximumPayloadBytes else { throw GPXParser.Failure.invalid }
        context.insert(SyncedConfigurationRecord(key: manifestKey, payload: payload,
            updatedAt: max(.now, latest.updatedAt.addingTimeInterval(0.001))))
        if deleting {
            let chunkPrefix = prefix + route.id + ".chunk."
            let chunks = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>(predicate: #Predicate { $0.key.starts(with: chunkPrefix) }))
            for chunk in TravelPersonalization.winners(chunks).values where !chunk.isTombstone {
                context.insert(SyncedConfigurationRecord(key: chunk.key, payload: nil,
                    updatedAt: max(.now, chunk.updatedAt.addingTimeInterval(0.001))))
            }
        }
        try context.save()
        Log.imports.info("Updated imported route")
    }
    static func deleteAll(context: ModelContext) throws {
        let rows = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>(predicate: #Predicate { $0.key.starts(with: "personal.route.") }))
        let now = Date.now
        for row in TravelPersonalization.winners(rows).values where !row.isTombstone {
            context.insert(SyncedConfigurationRecord(key: row.key, payload: nil, updatedAt: max(now, row.updatedAt.addingTimeInterval(0.001))))
        }
        try context.save()
        Log.imports.info("Deleted imported routes")
    }
}

/// Query-driven invalidation also observes private CloudKit arrivals and cold relaunches.
struct ImportedRouteObserver: View {
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key.starts(with: "personal.route.") }) private var records: [SyncedConfigurationRecord]
    var body: some View {
        let signature = ImportedRouteStore.signature(records)
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .task(id: signature) { await ImportedRouteStore.shared.reload(records, signature: signature) }
    }
}
