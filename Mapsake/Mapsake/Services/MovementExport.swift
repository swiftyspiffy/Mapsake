import Foundation
import SwiftData
import ZIPFoundation

nonisolated enum MovementExport {
    enum Format { case backup, gpx, csv }
    struct Change: Codable { var id: UUID; var key: String; var payload: Data; var updatedAt: Date }
    struct Manifest: Codable { var format = "mapsake.movement"; var version = 1; var changes: [Change]; var chunks: [String: String] }
    struct Preview: Sendable { var batches: Int; var changes: Int; var start: Date?; var end: Date? }
    private static func safeChanges(_ changes: [Change]) -> [Change] {
        let deleted = Set(changes.filter { $0.key.hasPrefix("place:") && (try? JSONDecoder().decode(MovementPrivatePlace.self, from: $0.payload).deleted) == true }.map(\.key))
        let reset = changes.filter { $0.key.hasPrefix("delete:all:") }.map(\.updatedAt).max()
        return changes.filter { row in
            if deleted.contains(row.key) { return (try? JSONDecoder().decode(MovementPrivatePlace.self, from: row.payload).deleted) == true }
            if let reset, row.updatedAt <= reset && (row.key.hasPrefix("place:") || row.key.hasPrefix("edit:") || row.key.hasPrefix("visit:")) { return false }
            return true
        }
    }
    @MainActor static func inspect(_ url: URL) async throws -> Preview {
        let work = MovementWorkCancellation()
        let lease = BackgroundFileAccessLease(name: "mapsake.movement.review", onExpiration: { work.cancel() }); defer { lease.finish() }
        return try await Task.detached(priority: .utility) {
            let archive = try Archive(url: url, accessMode: .read)
            guard let entry = archive["manifest.json"], entry.uncompressedSize < 64 * 1024 * 1024 else { throw MovementCodec.Failure.invalid }
            var data = Data(); _ = try archive.extract(entry) { data.append($0) }
            let manifest = try JSONDecoder().decode(Manifest.self, from: data)
            guard manifest.format == "mapsake.movement", manifest.version == 1, manifest.chunks.count <= 250_000 else { throw MovementCodec.Failure.invalid }
            var result = Preview(batches: manifest.chunks.count, changes: manifest.changes.count)
            for (path, digest) in manifest.chunks {
                try work.check()
                guard path.hasPrefix("chunks/"), !path.contains(".."), let entry = archive[path], entry.uncompressedSize <= MovementDefaults.maxBytes else { throw MovementCodec.Failure.invalid }
                var data = Data(); _ = try archive.extract(entry) { data.append($0) }
                let packet = try MovementCodec.decode(data, digest: digest)
                if let start = packet.samples.first?.date { result.start = min(result.start ?? start, start) }
                if let end = packet.samples.last?.date { result.end = max(result.end ?? end, end) }
            }
            for change in manifest.changes { try validate(change) }
            return result
        }.value
    }
    private static func validate(_ change: Change) throws {
        guard change.payload.count <= MovementDefaults.maxBytes, change.key.count <= 512, change.updatedAt.timeIntervalSince1970.isFinite else { throw MovementCodec.Failure.invalid }
        if change.key == "preferences" {
            let value = try JSONDecoder().decode(MovementPreferences.self, from: change.payload)
            guard [0,30,90,180,365].contains(value.retentionDays) else { throw MovementCodec.Failure.invalid }
        } else if change.key.hasPrefix("edit:") || change.key.hasPrefix("delete:") {
            let value = try JSONDecoder().decode(MovementEdit.self, from: change.payload)
            guard value.start < value.end, (value.name?.count ?? 0) <= 200,
                  value.splitAt.map({ $0 >= value.start && $0 <= value.end }) ?? true else { throw MovementCodec.Failure.invalid }
        } else if change.key.hasPrefix("place:") {
            let value = try JSONDecoder().decode(MovementPrivatePlace.self, from: change.payload)
            guard value.name.count <= 200, (-90...90).contains(value.latitude), (-180...180).contains(value.longitude), (10...5000).contains(value.radius) else { throw MovementCodec.Failure.invalid }
        } else if change.key.hasPrefix("visit:") { _ = try JSONDecoder().decode(MovementVisitLink.self, from: change.payload) }
        else { throw MovementCodec.Failure.invalid }
    }
    @MainActor static func write(_ container: ModelContainer, format: Format, from lowerBound: Date? = nil, to upperBound: Date? = nil, diagnostics: Data? = nil) async throws -> URL {
        let work = MovementWorkCancellation()
        let lease = BackgroundFileAccessLease(name: "mapsake.movement.export", onExpiration: { work.cancel() }); defer { lease.finish() }
        return try await Task.detached(priority: .utility) {
            let context = ModelContext(container)
            let url = TemporaryFileStore.makeURL(prefix: "Movement", pathExtension: format == .backup ? "zip" : format == .gpx ? "gpx" : "csv")
            var complete = false
            defer { if !complete { TemporaryFileStore.remove(url) } }
            let archive = format == .backup ? try Archive(url: url, accessMode: .create) : nil
            var handle: FileHandle?
            if archive == nil {
                guard FileManager.default.createFile(atPath: url.path, contents: Data()) else { throw CocoaError(.fileWriteUnknown) }
                handle = try FileHandle(forWritingTo: url)
                try handle?.write(contentsOf: Data((format == .gpx ? "<?xml version=\"1.0\" encoding=\"UTF-8\"?><gpx version=\"1.1\" creator=\"Mapsake\" xmlns=\"http://www.topografix.com/GPX/1/1\">" : "start_utc,end_utc,transport,distance_m,observed_seconds,gap,compacted\n").utf8))
            }
            defer { try? handle?.close() }
            let changes = safeChanges(try context.fetch(FetchDescriptor<MovementChange>(sortBy: [SortDescriptor(\.updatedAt)]))
                .map { Change(id: $0.id, key: $0.key, payload: $0.payload, updatedAt: $0.updatedAt) })
            let edits = changes.filter { $0.key.hasPrefix("edit:") || $0.key.hasPrefix("delete:") }
                .compactMap { try? JSONDecoder().decode(MovementEdit.self, from: $0.payload) }
            var manifest = Manifest(changes: changes, chunks: [:])
            let lower = lowerBound ?? .distantPast, upper = upperBound ?? .distantFuture
            guard lower < upper else { throw MovementCodec.Failure.invalid }
            var descriptor = FetchDescriptor<MovementChunk>(predicate: #Predicate { $0.end >= lower && $0.start <= upper }, sortBy: [SortDescriptor(\.privacyRevision, order: .reverse), SortDescriptor(\.updatedAt, order: .reverse)])
            descriptor.fetchLimit = 100
            var offset = 0; var seen: Set<UUID> = []
            let iso = ISO8601DateFormatter()
            repeat {
                try work.check()
                descriptor.fetchOffset = offset
                let chunks = try context.fetch(descriptor); if chunks.isEmpty { break }
                for chunk in chunks where seen.insert(chunk.id).inserted {
                    if let archive {
                        var packet = MovementRepository.redacted(try MovementCodec.decode(chunk.payload, digest: chunk.digest), deletions: edits.filter(\.deleted))
                        if lowerBound != nil || upperBound != nil {
                            packet.measures = (packet.measures ?? zip(packet.samples, packet.samples.dropFirst()).map(MovementEngine.measure))
                                .filter { $0.start >= lower && $0.end <= upper }
                            packet.samples.removeAll { $0.date < lower || $0.date > upper }
                        }
                        guard !packet.samples.isEmpty else { continue }
                        let path = "chunks/\(chunk.id.uuidString).movement"
                        let (data, digest) = try MovementCodec.encode(packet); manifest.chunks[path] = digest
                        try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count), provider: { position, size in
                            data.subdata(in: Int(position)..<min(data.count, Int(position) + size))
                        })
                    }
                }
                offset += chunks.count
                if archive == nil { break }
            } while true
            if archive == nil {
                var first = FetchDescriptor<MovementChunk>(sortBy: [SortDescriptor(\.start)]); first.fetchLimit = 1
                var last = FetchDescriptor<MovementChunk>(sortBy: [SortDescriptor(\.end, order: .reverse)]); last.fetchLimit = 1
                if let lower = try context.fetch(first).first?.start, let upper = try context.fetch(last).first?.end {
                    try MovementRepository.streamTimeline(container, from: lower, to: upper) { legs in
                        try work.check()
                        for leg in legs where !leg.excluded && (format == .csv || !leg.gap) {
                            let text: String
                            if format == .gpx {
                                text = "<trk><name>\(leg.mode.rawValue)</name><trkseg>" + leg.points.map {
                                    "<trkpt lat=\"\($0.latitude)\" lon=\"\($0.longitude)\"><time>\(iso.string(from: $0.date))</time></trkpt>"
                                }.joined() + "</trkseg></trk>"
                            } else {
                                text = "\(iso.string(from: leg.start)),\(iso.string(from: leg.end)),\(leg.mode.rawValue),\(leg.meters),\(leg.seconds),\(leg.gap),\(leg.compacted)\n"
                            }
                            try handle?.write(contentsOf: Data(text.utf8))
                        }
                    }
                }
            }
            if let archive {
                if let diagnostics {
                    guard diagnostics.count <= MovementDefaults.maxBytes else { throw MovementCodec.Failure.oversized }
                    try archive.addEntry(with: "diagnostics.json", type: .file, uncompressedSize: Int64(diagnostics.count), provider: { p, n in diagnostics.subdata(in: Int(p)..<min(diagnostics.count, Int(p) + n)) })
                }
                let data = try JSONEncoder().encode(manifest)
                try archive.addEntry(with: "manifest.json", type: .file, uncompressedSize: Int64(data.count), provider: { p, n in data.subdata(in: Int(p)..<min(data.count, Int(p) + n)) })
            } else if format == .gpx { try handle?.write(contentsOf: Data("</gpx>".utf8)) }
            complete = true
            return url
        }.value
    }
    @MainActor static func restore(_ url: URL, repository: MovementRepository) async throws {
        guard let container = repository.container else { throw CocoaError(.fileWriteUnknown) }
        let work = MovementWorkCancellation()
        let lease = BackgroundFileAccessLease(name: "mapsake.movement.restore", onExpiration: { work.cancel() }); defer { lease.finish() }
        try await Task.detached(priority: .utility) {
            let archive = try Archive(url: url, accessMode: .read)
            guard let entry = archive["manifest.json"], entry.uncompressedSize < 64 * 1024 * 1024 else { throw MovementCodec.Failure.invalid }
            var raw = Data(); _ = try archive.extract(entry, consumer: { raw.append($0) })
            let manifest = try JSONDecoder().decode(Manifest.self, from: raw)
            guard manifest.format == "mapsake.movement", manifest.version == 1, manifest.chunks.count <= 250_000 else { throw MovementCodec.Failure.invalid }
            for change in manifest.changes { try validate(change) }
            let context = ModelContext(container); context.autosaveEnabled = false
            let existingChanges = try context.fetch(FetchDescriptor<MovementChange>()).map { Change(id: $0.id, key: $0.key, payload: $0.payload, updatedAt: $0.updatedAt) }
            let allowedChanges = Set(safeChanges(existingChanges + manifest.changes).map(\.id))
            let existingDeletes = try context.fetch(FetchDescriptor<MovementChange>(predicate: #Predicate { $0.kind == "delete" }))
                .map { try JSONDecoder().decode(MovementEdit.self, from: $0.payload) }
            let importedDeletes = try manifest.changes.filter { $0.key.hasPrefix("delete:") }
                .map { try JSONDecoder().decode(MovementEdit.self, from: $0.payload) }
            // Validate everything before publishing any records; one final save makes import atomic.
            for (path, digest) in manifest.chunks.sorted(by: { $0.key < $1.key }) {
                try work.check()
                guard path.hasPrefix("chunks/"), !path.contains(".."), let entry = archive[path], entry.uncompressedSize <= MovementDefaults.maxBytes else { throw MovementCodec.Failure.invalid }
                var data = Data(); _ = try archive.extract(entry, consumer: { data.append($0) })
                let packet = MovementRepository.redacted(try MovementCodec.decode(data, digest: digest), deletions: existingDeletes + importedDeletes)
                guard !packet.samples.isEmpty else { continue }
                let id = packet.id
                if try context.fetch(FetchDescriptor<MovementChunk>(predicate: #Predicate { $0.id == id })).isEmpty {
                    let (safeData, safeDigest) = try MovementCodec.encode(packet)
                    context.insert(MovementChunk(packet: packet, payload: safeData, digest: safeDigest))
                }
            }
            for change in manifest.changes where allowedChanges.contains(change.id) {
                try work.check()
                let id = change.id
                if try context.fetch(FetchDescriptor<MovementChange>(predicate: #Predicate { $0.id == id })).isEmpty {
                    let row = MovementChange(key: change.key, payload: change.payload, updatedAt: change.updatedAt); row.id = id; context.insert(row)
                }
            }
            try work.check(); try context.save()
        }.value
        repository.revision += 1
    }
}
