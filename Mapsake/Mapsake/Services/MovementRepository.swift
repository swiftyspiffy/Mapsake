import Foundation
import SwiftData
import OSLog

/// File work cooperates with suspension instead of continuing after its UIKit assertion expires.
nonisolated final class MovementWorkCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var expired = false
    func cancel() { lock.lock(); expired = true; lock.unlock() }
    func check() throws {
        try Task.checkCancellation()
        lock.lock(); let cancelled = expired; lock.unlock()
        if cancelled { throw CancellationError() }
    }
}

nonisolated struct MovementSnapshot: Sendable {
    var packets: [MovementPacket] = []
    var edits: [MovementEdit] = []
    var places: [MovementPrivatePlace] = []
    var preferences = MovementPreferences()
    var preferencesUpdatedAt = Date.distantPast
    var bytes = 0
    var earliest: Date? = nil
}

@Observable @MainActor final class MovementRepository {
    static let shared = MovementRepository()
    var revision = 0
    var error: String?
    private(set) var container: ModelContainer?
    private var context: ModelContext?
    func configure(_ container: ModelContainer) {
        guard self.container == nil else { return }
        self.container = container; context = ModelContext(container)
        Log.movement.info("Movement private store configured")
    }
    private nonisolated static func readSettings(_ context: ModelContext) throws -> MovementSnapshot {
        var snapshot = MovementSnapshot()
        let changes = try context.fetch(FetchDescriptor<MovementChange>(sortBy: [SortDescriptor(\.updatedAt)]))
        let latest = Dictionary(grouping: changes, by: \.key).compactMapValues { $0.last }
        let deletedPlaces = Set(changes.filter { $0.kind == "place" && (try? JSONDecoder().decode(MovementPrivatePlace.self, from: $0.payload).deleted) == true }.map(\.key))
        for (key, change) in latest.sorted(by: { $0.value.updatedAt < $1.value.updatedAt }) {
            if key == "preferences" { snapshot.preferences = try JSONDecoder().decode(MovementPreferences.self, from: change.payload); snapshot.preferencesUpdatedAt = change.updatedAt }
            if key.hasPrefix("edit:") || key.hasPrefix("delete:") {
                snapshot.edits.append(try JSONDecoder().decode(MovementEdit.self, from: change.payload))
            }
            if key.hasPrefix("place:"), !deletedPlaces.contains(key) {
                let place = try JSONDecoder().decode(MovementPrivatePlace.self, from: change.payload)
                if !place.deleted { snapshot.places.append(place) }
            }
        }
        var first = FetchDescriptor<MovementChunk>(sortBy: [SortDescriptor(\.start)])
        first.fetchLimit = 1; snapshot.earliest = try context.fetch(first).first?.start
        return snapshot
    }

    nonisolated static func read(_ container: ModelContainer, from start: Date, to end: Date) throws -> MovementSnapshot {
        try read(container, from: start, to: end, shared: nil)
    }

    private nonisolated static func read(_ container: ModelContainer, from start: Date, to end: Date,
                                         shared: MovementSnapshot?) throws -> MovementSnapshot {
        let work = MovementWorkCancellation()
        let lease = BackgroundFileAccessLease(name: "mapsake.movement.read", onExpiration: { work.cancel() }); defer { lease.finish() }
        let context = ModelContext(container)
        return try Log.measure("movement.query") {
            var snapshot = try shared ?? readSettings(context)
            let deletions = snapshot.edits.filter(\.deleted)
            var descriptor = FetchDescriptor<MovementChunk>(predicate: #Predicate { $0.end >= start && $0.start <= end }, sortBy: [SortDescriptor(\.privacyRevision, order: .reverse), SortDescriptor(\.updatedAt, order: .reverse)])
            let pageSize = 200
            descriptor.fetchLimit = pageSize
            var offset = 0
            var seen: Set<UUID> = []
            repeat {
                try work.check()
                descriptor.fetchOffset = offset
                let chunks = try context.fetch(descriptor)
                guard !chunks.isEmpty else { break }
                for chunk in chunks where seen.insert(chunk.id).inserted {
                    let packet = redacted(try MovementCodec.decode(chunk.payload, digest: chunk.digest), deletions: deletions)
                    guard !packet.samples.isEmpty else { continue }
                    snapshot.bytes += chunk.payload.count; snapshot.packets.append(packet)
                }
                if chunks.count < pageSize { break }
                offset += chunks.count
            } while true
            return snapshot
        }
    }
    /// Decode at most one day of raw evidence at a time. Exports use the same source arbitration
    /// as the UI, including neighboring batches so a chunk boundary is not a recording gap.
    nonisolated static func streamTimeline(_ container: ModelContainer, from start: Date, to end: Date,
                                          reuseSettings: Bool = false,
                                          consume: ([MovementLeg]) throws -> Void) throws {
        // Atlas renders one revision at a time. Exports still recheck deletions on every day.
        var shared: MovementSnapshot?
        var cursor = start
        while cursor < end {
            let upper = min(end, cursor.addingTimeInterval(86_400))
            try autoreleasepool {
                let snapshot = try read(container, from: cursor.addingTimeInterval(-300), to: upper.addingTimeInterval(300), shared: shared)
                if reuseSettings, shared == nil {
                    shared = MovementSnapshot(edits: snapshot.edits)
                }
                let projected = MovementEngine.timeline(snapshot.packets, edits: snapshot.edits)
                try consume(MovementAnalytics.filter(projected, by: MovementTimeFilter(start: cursor, end: upper)))
            }
            cursor = upper
        }
    }
    nonisolated static func projected(_ container: ModelContainer, from start: Date, to end: Date) throws -> (MovementSnapshot, [MovementLeg]) {
        // The snapshot carries preferences/private names, not an entire lifetime of raw points.
        var snapshot = try read(container, from: start, to: min(end, start.addingTimeInterval(86_400)))
        snapshot.packets = []; snapshot.bytes = 0
        var result: [MovementLeg] = []
        let splitBoundaries = Set(snapshot.edits.compactMap(\.splitAt))
        try streamTimeline(container, from: start, to: end) { legs in
            for var leg in legs {
                if leg.points.count > 360 {
                    let step = Int(ceil(Double(leg.points.count) / 360))
                    leg.points = leg.points.enumerated().filter { $0.offset % step == 0 || $0.offset == leg.points.count - 1 }.map(\.element)
                }
                MovementEngine.append(leg, to: &result, splitBoundaries: splitBoundaries, pointBudget: 360)
            }
        }
        let context = ModelContext(container)
        var request = FetchDescriptor<MovementChunk>(predicate: #Predicate { $0.end >= start && $0.start <= end })
        request.fetchLimit = 200
        var offset = 0; var seen: Set<UUID> = []
        while true {
            try Task.checkCancellation()
            request.fetchOffset = offset
            let rows = try context.fetch(request); if rows.isEmpty { break }
            for row in rows where seen.insert(row.id).inserted { snapshot.bytes += row.payload.count }
            offset += rows.count
        }
        return (snapshot, result)
    }
    func save<T: Encodable>(_ value: T, key: String, updatedAt: Date = .now) throws {
        let lease = BackgroundFileAccessLease(name: "mapsake.movement.write"); defer { lease.finish() }
        guard let context else { throw CocoaError(.fileWriteUnknown) }
        let record = MovementChange(key: key, payload: try JSONEncoder().encode(value), updatedAt: updatedAt)
        context.insert(record)
        do { try context.save(); revision += 1; Log.movement.info("Saved Movement change") }
        catch { context.rollback(); Log.movement.error("Movement change save failed"); throw error }
    }
    func privatePlace(near point: MovementSample) throws -> MovementPrivatePlace? {
        guard let context else { return nil }
        let rows = try context.fetch(FetchDescriptor<MovementChange>(predicate: #Predicate { $0.kind == "place" }, sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))
        let deleted = Set(try rows.filter { try JSONDecoder().decode(MovementPrivatePlace.self, from: $0.payload).deleted }.map(\.key))
        var seen: Set<String> = []
        for row in rows where !deleted.contains(row.key) && seen.insert(row.key).inserted {
            let place = try JSONDecoder().decode(MovementPrivatePlace.self, from: row.payload)
            if MovementEngine.distance(point, MovementSample(date: point.date, latitude: place.latitude, longitude: place.longitude, accuracy: 0)) <= place.radius { return place }
        }
        return nil
    }
    func saveChanges(_ values: [(String, Data)]) throws {
        let lease = BackgroundFileAccessLease(name: "mapsake.movement.write"); defer { lease.finish() }
        guard let context else { throw CocoaError(.fileWriteUnknown) }
        guard values.allSatisfy({ $0.0.count <= 512 && $0.1.count <= MovementDefaults.maxBytes }) else { throw MovementCodec.Failure.oversized }
        for (key, data) in values { context.insert(MovementChange(key: key, payload: data)) }
        do { try context.save(); revision += 1 }
        catch { context.rollback(); Log.movement.error("Movement correction transaction failed"); throw error }
    }
    /// Keep the reset barrier in the private store so old backups and disconnected devices cannot
    /// restore deleted evidence. Read alias keys without decoding potentially damaged payloads.
    func prepareFullDeletion() throws {
        guard let context else { throw CocoaError(.fileWriteUnknown) }
        let encoder = JSONEncoder()
        var preferences = MovementPreferences(); preferences.automaticVisits = false
        var values = [("delete:all:\(UUID().uuidString)", try encoder.encode(MovementEdit(start: .distantPast, end: .now, deleted: true))),
                      ("preferences", try encoder.encode(preferences))]
        let names = try context.fetch(FetchDescriptor<MovementChange>(predicate: #Predicate { $0.kind == "place" }))
        for key in Set(names.map(\.key)).sorted() {
            guard let id = UUID(uuidString: String(key.dropFirst("place:".count))) else { continue }
            let tombstone = MovementPrivatePlace(id: id, name: "", latitude: 0, longitude: 0, deleted: true)
            values.append((key, try encoder.encode(tombstone)))
        }
        try saveChanges(values)
        Log.movement.info("Saved full Movement deletion and cleared automatic visit consent")
    }
    nonisolated static func redacted(_ packet: MovementPacket, deletions: [MovementEdit]) -> MovementPacket {
        guard let firstDate = packet.samples.first?.date, let lastDate = packet.samples.last?.date,
              deletions.contains(where: { $0.deleted && $0.start <= lastDate && $0.end >= firstDate }) else { return packet }
        var result = packet
        result.samples.removeAll { p in deletions.contains { $0.deleted && p.date >= $0.start && p.date <= $0.end } }
        // Preserve only edges with surviving endpoints. Removing a short interval must never
        // create a fresh line between the observations on either side of that deletion.
        result.measures = packet.measures ?? zip(packet.samples, packet.samples.dropFirst()).map(MovementEngine.measure)
        result.measures?.removeAll { m in deletions.contains { $0.deleted && m.start <= $0.end && m.end >= $0.start } }
        if let first = result.samples.first?.date, let last = result.samples.last?.date { result.measures?.removeAll { $0.start < first || $0.end > last } }
        return result
    }
    func purgeDeleted() async throws {
        guard let container else { return }
        let changed = try await Task.detached(priority: .utility) {
            let work = MovementWorkCancellation()
            let lease = BackgroundFileAccessLease(name: "mapsake.movement.redact", onExpiration: { work.cancel() }); defer { lease.finish() }
            let ctx = ModelContext(container)
            let changes = try ctx.fetch(FetchDescriptor<MovementChange>(predicate: #Predicate { $0.kind == "delete" }))
            guard let revision = changes.map(\.updatedAt).max() else { return 0 }
            let deletions = try changes.map { try JSONDecoder().decode(MovementEdit.self, from: $0.payload) }
            if let reset = changes.filter({ $0.key.hasPrefix("delete:all:") }).map(\.updatedAt).max() {
                var names = FetchDescriptor<MovementChange>(predicate: #Predicate { ($0.kind == "place" || $0.kind == "edit" || $0.kind == "visit") && $0.updatedAt <= reset })
                names.fetchLimit = 100
                while true {
                    try work.check()
                    let page = ModelContext(container)
                    let rows = try page.fetch(names); if rows.isEmpty { break }
                    for row in rows { page.delete(row) }
                    try work.check(); try page.save()
                }
            }
            var request = FetchDescriptor<MovementChunk>(predicate: #Predicate { $0.privacyRevision < revision })
            request.fetchLimit = 100
            var changed = 0
            while true {
                try work.check()
                let count = try autoreleasepool {
                    let page = ModelContext(container)
                    let rows = try page.fetch(request)
                    for row in rows {
                        try work.check()
                        if deletions.contains(where: { $0.deleted && $0.start <= row.start && $0.end >= row.end }) {
                            page.delete(row); continue
                        }
                        let old = try MovementCodec.decode(row.payload, digest: row.digest)
                        let packet = Self.redacted(old, deletions: deletions)
                        if packet.samples.isEmpty { page.delete(row) }
                        else {
                            let (data, digest) = try MovementCodec.encode(packet)
                            row.payload = data; row.digest = digest; row.start = packet.samples.first!.date; row.end = packet.samples.last!.date
                            row.privacyRevision = revision; row.updatedAt = .now
                        }
                    }
                    try work.check(); try page.save(); return rows.count
                }
                changed += count
                if count == 0 { break }
            }
            return changed
        }.value
        if changed > 0 { revision += 1; Log.movement.info("Applied Movement deletion barriers to \(changed, privacy: .public) batches") }
    }
    func ingest(_ data: Data) throws -> UUID {
        let lease = BackgroundFileAccessLease(name: "mapsake.movement.write"); defer { lease.finish() }
        guard let context else { throw CocoaError(.fileWriteUnknown) }
        let digest = MovementCodec.checksum(data)
        let original = try MovementCodec.decode(data, digest: digest)
        let changes = try context.fetch(FetchDescriptor<MovementChange>(predicate: #Predicate { $0.kind == "delete" }))
        let deletions = try changes.map { try JSONDecoder().decode(MovementEdit.self, from: $0.payload) }
        let packet = Self.redacted(original, deletions: deletions)
        let id = packet.id
        guard !packet.samples.isEmpty else { return id }
        if try context.fetch(FetchDescriptor<MovementChunk>(predicate: #Predicate { $0.id == id })).isEmpty {
            let (safeData, safeDigest) = try MovementCodec.encode(packet)
            let row = MovementChunk(packet: packet, payload: safeData, digest: safeDigest)
            row.privacyRevision = changes.map(\.updatedAt).max() ?? Date(timeIntervalSince1970: 0)
            context.insert(row)
            do { try context.save(); revision += 1 }
            catch { context.rollback(); Log.movement.error("Movement batch save failed"); throw error }
            Log.movement.debug("Saved Movement batch: \(packet.samples.count, privacy: .public) observations")
        }
        return id
    }
    func compact(retentionDays: Int, now: Date = .now) async throws {
        guard retentionDays > 0, let container else { return }
        let cutoff = now.addingTimeInterval(-Double(retentionDays) * 86_400)
        let changed = try await Task.detached(priority: .utility) {
            let work = MovementWorkCancellation()
            let lease = BackgroundFileAccessLease(name: "mapsake.movement.compact", onExpiration: { work.cancel() }); defer { lease.finish() }
            let context = ModelContext(container)
            var request = FetchDescriptor<MovementChunk>(predicate: #Predicate { !$0.compacted && $0.end < cutoff }, sortBy: [SortDescriptor(\.start)])
            request.fetchLimit = 100
            var count = 0
            for row in try context.fetch(request) {
                try work.check()
                let old = try MovementCodec.decode(row.payload, digest: row.digest)
                let packet = Log.measure("movement.compact") { MovementEngine.compact(old) }
                let (data, digest) = try MovementCodec.encode(packet)
                // Retain validated summaries, even if a tiny batch has no space savings.
                row.payload = data; row.digest = digest; row.compacted = true; row.updatedAt = now
                count += 1
            }
            try work.check(); try context.save()
            return count
        }.value
        if changed > 0 { revision += 1; Log.movement.info("Compacted \(changed, privacy: .public) Movement batches") }
    }
    private func canAttribute(_ point: MovementSample, to iso2: String) -> Bool {
        guard !point.reducedAccuracy, point.accuracy <= 100 else { return false }
        let latitudeRadius = max(1, point.accuracy) / 111_320
        let longitudeRadius = latitudeRadius / max(0.01, cos(point.latitude * .pi / 180))
        let probes = [(point.latitude, point.longitude),
                      (point.latitude - latitudeRadius, point.longitude - longitudeRadius),
                      (point.latitude - latitudeRadius, point.longitude + longitudeRadius),
                      (point.latitude + latitudeRadius, point.longitude - longitudeRadius),
                      (point.latitude + latitudeRadius, point.longitude + longitudeRadius)]
        return probes.allSatisfy { lat, lon in
            CountryGeometryStore.shared.countryISO2Containing(lat: lat, lon: lon) != nil &&
            CountryAttributionResolver.resolve(lat: lat, lon: lon)?.iso2 == iso2
        }
    }
    func atlasPlaces(for leg: MovementLeg) -> [GazetteerPlace] {
        guard leg.isStop, !leg.excluded, let point = leg.points.first,
              CountryGeometryStore.shared.countryISO2Containing(lat: point.latitude, lon: point.longitude) != nil,
              let attribution = CountryAttributionResolver.resolve(lat: point.latitude, lon: point.longitude),
              leg.points.allSatisfy({ canAttribute($0, to: attribution.iso2) }),
              let city = GazetteerService.shared.nearestCity(lat: point.latitude, lon: point.longitude, inCountry: attribution.iso2) else { return [] }
        let nearby = city.latitude.flatMap { lat in city.longitude.map { lon in
            MovementEngine.distance(point, MovementSample(date: point.date, latitude: lat, longitude: lon, accuracy: 0)) <= 5000
        } } ?? false
        return ((nearby ? [city] : []) + MarkController.resolvedAncestors(of: city)).filter { place in
            let key = "\(place.kind.rawValue):\(place.rawID)"
            return !RecordSettings.blacklist.keys.contains(where: { $0.uppercased() == key.uppercased() || $0.uppercased() == "COUNTRY:\(place.countryISO2 ?? "")".uppercased() || $0.uppercased() == "CONTINENT:\(place.continentCode ?? "")".uppercased() })
        }
    }
    func addQualifiedVisits(_ legs: [MovementLeg], enabledSince: Date, selectedStops: [MovementLeg]? = nil) throws {
        guard let context else { return }
        let profile = try context.fetch(FetchDescriptor<Profile>()).first(where: \.isActive)
        guard let profile else { return }
        let changes = try context.fetch(FetchDescriptor<MovementChange>())
        var minimumStart = enabledSince
        if selectedStops == nil {
            guard let record = changes.filter({ $0.key == "preferences" }).max(by: { $0.updatedAt < $1.updatedAt }),
                  let preferences = try? JSONDecoder().decode(MovementPreferences.self, from: record.payload),
                  preferences.automaticVisits, let since = preferences.automaticVisitsSince else { return }
            minimumStart = max(minimumStart, since)
        }
        let deletions = try changes.filter { $0.kind == "delete" }.map { try JSONDecoder().decode(MovementEdit.self, from: $0.payload) }
        let reset = changes.filter { $0.key.hasPrefix("delete:all:") }.map(\.updatedAt).max() ?? .distantPast
        let visitChanges = changes.filter { $0.key.hasPrefix("visit:") && $0.updatedAt > reset }
        let links = Set(visitChanges.map(\.key))
        let profileID = profile.id
        let existing = try context.fetch(FetchDescriptor<PlaceMark>()).filter { $0.profile?.id == profileID }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        // Only extensions need the saved baselines. Decode once per pass and keep the
        // first match if several visit keys point to the same tracked mark.
        lazy var linksByMark: [UUID: MovementVisitLink] = {
            let latest = Dictionary(grouping: visitChanges, by: \.key)
                .compactMapValues { $0.max(by: { $0.updatedAt < $1.updatedAt }) }
            let decoder = JSONDecoder()
            var result: [UUID: MovementVisitLink] = [:]
            for change in latest.values {
                guard let link = try? decoder.decode(MovementVisitLink.self, from: change.payload),
                      result[link.markID] == nil else { continue }
                result[link.markID] = link
            }
            return result
        }()
        var extensions = 0
        var last = Dictionary(grouping: existing.filter { $0.source == .tracked }, by: { "\($0.kindRaw):\($0.gazetteerID ?? "")" })
            .compactMapValues { $0.map { $0.endDate ?? $0.startDate ?? .distantPast }.max() }
        var added = 0
        let g = GazetteerService.shared
        for leg in (selectedStops ?? legs).sorted(by: { $0.start < $1.start }) where leg.isStop && !leg.excluded && leg.start >= minimumStart {
            guard !deletions.contains(where: { $0.deleted && $0.start < leg.end && $0.end > leg.start }) else { continue }
            let places = atlasPlaces(for: leg)
            for place in places {
                let key = "\(place.kind.rawValue):\(place.rawID)"
                let link = "visit:\(key):\(Int(leg.start.timeIntervalSince1970))"
                if let original = existing.filter({ $0.source == .tracked && $0.kind == place.kind && $0.gazetteerID == place.rawID && ($0.endDate ?? .distantPast) >= leg.start.addingTimeInterval(-600) }).max(by: { ($0.endDate ?? .distantPast) < ($1.endDate ?? .distantPast) }),
                   let saved = linksByMark[original.id],
                   try JSONDecoder().decode(BackupService.MarkDTO.self, from: saved.baseline).isStorageEquivalent(to: BackupService.MarkDTO(original)) {
                    if leg.end > saved.end {
                        original.endDate = leg.end; original.updatedAt = .now
                        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: leg.offset) ?? .gmt
                        original.presenceDays = Self.days(from: original.startDate ?? leg.start, through: leg.end, calendar: calendar)
                        var update = saved; update.end = leg.end; update.baseline = try encoder.encode(BackupService.MarkDTO(original))
                        context.insert(MovementChange(key: "visit:\(key):\(Int(saved.start.timeIntervalSince1970))", payload: try encoder.encode(update)))
                        extensions += 1
                    }
                    continue
                }
                guard !links.contains(link) else { continue }
                if let previousEnd = last[key] {
                    let departure = legs.filter { !$0.gap && $0.mode != .stationary && $0.start >= previousEnd && $0.end <= leg.start }
                    let outside = departure.filter { candidate in
                        guard let p = candidate.points.first else { return false }
                        let attribution = CountryAttributionResolver.resolve(lat: p.latitude, lon: p.longitude)
                        switch place.kind {
                        case .country: return attribution?.iso2 != place.countryISO2
                        case .region: return attribution?.regionCode != place.regionCode
                        case .continent: return attribution.flatMap { g.country(iso2: $0.iso2)?.continentCode } != place.continentCode
                        case .city: return g.nearestCity(lat: p.latitude, lon: p.longitude)?.rawID != place.rawID
                        default: return false
                        }
                    }
                    guard outside.reduce(0, { $0 + $1.seconds }) >= 1800 else { continue }
                }
                var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: leg.offset) ?? .gmt
                let mark = PlaceMark(status: .visited, kind: place.kind, gazetteerID: place.rawID, name: place.name,
                    subtitle: place.subtitle, latitude: place.latitude, longitude: place.longitude,
                    countryISO2: place.countryISO2, regionCode: place.regionCode, continentCode: place.continentCode,
                    startDate: leg.start, endDate: leg.end, presenceDays: Self.days(from: leg.start, through: leg.end, calendar: calendar), source: .tracked)
                let markID = mark.id
                let baseline = try encoder.encode(BackupService.MarkDTO(mark))
                mark.profile = profile; context.insert(mark)
                context.insert(MovementChange(key: link, payload: try encoder.encode(MovementVisitLink(markID: markID, placeKey: key, start: leg.start, end: leg.end, baseline: baseline))))
                last[key] = leg.end; added += 1
            }
        }
        if added > 0 || extensions > 0 {
            do { try context.save(); revision += 1; NotificationCenter.default.post(name: .movementVisitsChanged, object: nil) }
            catch { context.rollback(); Log.movement.error("Automatic visits save failed"); throw error }
            Log.movement.info("Added \(added, privacy: .public) tracked visit records")
        }
    }
    private static func days(from start: Date, through end: Date, calendar: Calendar) -> [Date] {
        var days: [Date] = []; var date = calendar.startOfDay(for: start)
        while date <= end && days.count < 3660 {
            days.append(date); guard let next = calendar.date(byAdding: .day, value: 1, to: date), next > date else { break }; date = next
        }
        return days
    }
}
extension Notification.Name { static let movementVisitsChanged = Notification.Name("mapsake.movement.visitsChanged") }
