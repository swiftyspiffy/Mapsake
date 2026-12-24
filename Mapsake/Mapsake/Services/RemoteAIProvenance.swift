import Foundation
import SwiftData
import OSLog

/// Private origin receipts use the existing configuration store and backup envelope. Missing,
/// stale or conflicting proof never grants permission to publish a record to an AI client.
@MainActor
enum RemoteAIProvenance {
    static let dataPolicyVersion = 2
    /// Local evaluation-rule revision. It changes snapshot signatures (so existing snapshots are
    /// republished after a rule fix) without changing the relay's wire `dataPolicyVersion`.
    static let ruleRevision = 3
    static let prefix = "personal.remoteAIOrigin.v1."
    /// Origin receipts started on 26 October 2026 (1.17). Rows created earlier never had a chance
    /// to carry one, so they are trusted only by the pre-tracking rule in `Index` (1.19.4).
    static let trackingStarted = Date(timeIntervalSince1970: 1_792_972_800)
    private static var container: ModelContainer?

    enum Origin: String, Codable, Sendable { case independent, google, unknown }
    struct Receipt: Codable, Sendable {
        var origin: Origin
        var fingerprint: String
        var placeHash: String?
    }

    struct Index {
        private var receipts: [String: Receipt] = [:]
        private var blockedPlaces: [String: Origin] = [:]
        private let knownKeys: Set<String>
        /// True only when this library has no Google Drive import history. Places created before
        /// origin tracking could otherwise hold Drive data that no receipt or restriction records.
        let trustsPreTrackingRows: Bool
        let signature: String

        init(records: [SyncedConfigurationRecord] = [], includeSignature: Bool = true,
             trustsPreTrackingRows: Bool = false) throws {
            knownKeys = Set(records.map(\.key))
            self.trustsPreTrackingRows = trustsPreTrackingRows
            var winners: [String: SyncedConfigurationRecord] = [:]
            var conflicts = Set<String>()
            for record in records where record.key.hasPrefix(prefix) {
                // Restrictions are monotonic, including duplicate records and tombstones.
                if record.key.hasPrefix(prefix + "blocked.") {
                    let hash = String(record.key.dropFirst((prefix + "blocked.").count))
                    let origin = record.payload.flatMap { try? JSONDecoder().decode(Receipt.self, from: $0).origin } ?? .unknown
                    if blockedPlaces[hash] != .google { blockedPlaces[hash] = origin == .google ? .google : .unknown }
                }
                if let old = winners[record.key] {
                    if old.updatedAt > record.updatedAt { continue }
                    if old.updatedAt == record.updatedAt {
                        if old.payload != record.payload || old.isTombstone != record.isTombstone {
                            conflicts.insert(record.key)
                        }
                        continue
                    }
                }
                conflicts.remove(record.key)
                winners[record.key] = record
            }
            for (key, record) in winners where !key.hasPrefix(prefix + "blocked.") {
                guard !conflicts.contains(key), !record.isTombstone, let data = record.payload else { continue }
                guard let value = try? JSONDecoder().decode(Receipt.self, from: data) else {
                    throw RemoteMCPError.provenanceUnavailable
                }
                receipts[key] = value
            }
            guard includeSignature else { signature = ""; return }
            let lines = records.filter { $0.key.hasPrefix(prefix) }.map {
                $0.key + ":" + String($0.updatedAt.timeIntervalSince1970) + ":" + String($0.isTombstone)
                    + ":" + RemoteMCPProtocol.sha256Hex($0.payload ?? Data())
            }.sorted() + ["pre-tracking:\(trustsPreTrackingRows)"]
            signature = RemoteMCPProtocol.sha256Hex(Data(lines.joined(separator: "\n").utf8))
        }

        func restriction(for hash: String) -> Origin? { blockedPlaces[hash] }
        func hasReceipt(for id: UUID) -> Bool { knownKeys.contains(markKey(id)) }
        var hasMarkHistory: Bool { knownKeys.contains { $0.hasPrefix(prefix + "mark.") } }

        /// A row created before origin tracking began, from a source that is never Google data.
        /// Calendar rows are excluded because Google Calendar rows keep the calendar source.
        func isPreTrackingCandidate(source: String, createdAt: Date) -> Bool {
            trustsPreTrackingRows && createdAt < RemoteAIProvenance.trackingStarted
                && source != EntrySource.calendar.rawValue
        }

        func origin(of mark: BackupService.MarkDTO) -> Origin {
            let restriction = blockedPlaces[placeHash(mark)]
            if restriction == .google { return .google }
            let receipt = receipts[markKey(mark.id)]
            if let value = receipt, value.fingerprint.count == 64, value.fingerprint == fingerprint(mark) {
                // An unknown restriction records that unverifiable data reached this place. It keeps
                // withholding changed and new rows there, but a row that still equals its independent
                // receipt exposes only verified data. (1.19.0 photo reconciliation restricted
                // unchanged verified places this way.) Google restrictions above always win.
                return value.origin
            }
            if receipt?.origin == .google { return .google }
            // Places imported from the user's own files (CSV, spreadsheets, travel-app exports) are
            // the user's data (1.19.1). Google's limits cover data Mapsake receives from Google:
            // Drive imports are photo rows with Google restrictions, and Calendar rows keep their
            // own source, so neither becomes eligible here.
            if mark.source == EntrySource.imported.rawValue { return .independent }
            // A place made before receipts existed, in a library that never imported from Google
            // Drive, has no Google path left (1.19.4). Any receipt or restriction decides instead.
            if receipt == nil, restriction == nil,
               isPreTrackingCandidate(source: mark.source, createdAt: mark.createdAt) { return .independent }
            return restriction ?? .unknown
        }

        func allows(_ mark: PlaceMark) -> Bool {
            // Without a receipt only user-imported rows can qualify; skip fingerprinting the rest.
            guard receipts[markKey(mark.id)] != nil || mark.sourceRaw == EntrySource.imported.rawValue
                    || isPreTrackingCandidate(source: mark.sourceRaw, createdAt: mark.createdAt) else {
                return false
            }
            return origin(of: BackupService.MarkDTO(mark)) == .independent
        }

        func origin(of trip: SavedTrip) -> Origin {
            guard let value = receipts[tripKey(trip.id)] else {
                // A trip saved before tracking still needs every place it links to be eligible.
                return trustsPreTrackingRows && trip.createdAt < RemoteAIProvenance.trackingStarted
                    ? .independent : .unknown
            }
            guard value.fingerprint.count == 64,
                  value.fingerprint == fingerprint(trip) else { return .unknown }
            return value.origin
        }

        func allows(_ trip: SavedTrip, markIDs: Set<UUID>) -> Bool {
            origin(of: trip) == .independent && !trip.stopIDs.isEmpty
                && Set(trip.stopIDs + (trip.excludedStopIDs ?? [])).isSubset(of: markIDs)
        }
    }

    static func configure(container: ModelContainer) { self.container = container }

    static func load(context: ModelContext, includeSignature: Bool = true) throws -> Index {
        let value = prefix
        return try Index(records: context.fetch(FetchDescriptor<SyncedConfigurationRecord>(
            predicate: #Predicate { $0.key.starts(with: value) })), includeSignature: includeSignature,
            trustsPreTrackingRows: !hasGoogleDriveHistory(context: context))
    }

    /// Cached Drive photo metadata or a recorded Drive import batch (which survives a photo cache
    /// reset and syncs from other devices). A failed read counts as history, so it never widens access.
    static func hasGoogleDriveHistory(context: ModelContext) -> Bool {
        if PhotoMetadataStore.containsDriveMetadata() { return true }
        let note: String? = ImportSource.googleDrive([]).batchNote
        var descriptor = FetchDescriptor<PhotoImportBatch>(predicate: #Predicate { $0.note == note })
        descriptor.fetchLimit = 1
        do { return try !context.fetch(descriptor).isEmpty }
        catch {
            Log.data.error("Remote AI could not read import history; places made before origin tracking stay private")
            return true
        }
    }

    static func hasMarkHistory(context: ModelContext) -> Bool {
        let key = prefix + "mark."
        var descriptor = FetchDescriptor<SyncedConfigurationRecord>(predicate: #Predicate { $0.key.starts(with: key) })
        descriptor.fetchLimit = 1
        // A failed read must take the full enforcement path, never assume that proof is absent.
        do { return try !context.fetch(descriptor).isEmpty }
        catch {
            Log.data.error("Remote AI origin history lookup failed; checking complete receipts")
            return true
        }
    }

    static func markKey(_ id: UUID) -> String { prefix + "mark." + id.uuidString }
    static func tripKey(_ id: UUID) -> String { prefix + "trip." + id.uuidString }

    static func fingerprint<T: Encodable>(_ value: T) -> String {
        // Encoding failure cannot match an independently verified receipt.
        guard let data = try? RemoteMCPProtocol.encode(value) else { return "unverifiable" }
        return RemoteMCPProtocol.sha256Hex(data)
    }

    static func fingerprint(_ value: BackupService.MarkDTO) -> String {
        let dates = [value.startDate, value.endDate, value.createdAt, value.updatedAt]
            + (value.presenceDays ?? []).map(Optional.some)
        guard dates.compactMap({ $0 }).allSatisfy({ $0.timeIntervalSince1970.isFinite }),
              [value.latitude, value.longitude].compactMap({ $0 }).allSatisfy(\.isFinite) else {
            return "unverifiable"
        }
        // Match the whole-second ISO 8601 precision of every remote/export wire format, so
        // CloudKit's subsecond timestamp normalization cannot erase otherwise valid proof.
        func stamp(_ date: Date?) -> String? { date.map { String(floor($0.timeIntervalSince1970)) } }
        let parts: [String?] = [value.id.uuidString, value.status, value.kind, value.gazetteerID,
            value.name, value.subtitle, value.latitude.map { String($0.bitPattern) },
            value.longitude.map { String($0.bitPattern) }, value.countryISO2, value.regionCode,
            value.continentCode, stamp(value.startDate), stamp(value.endDate), value.note,
            value.source, stamp(value.createdAt), stamp(value.updatedAt),
            value.photoCount.map(String.init), value.dayCountOverride.map(String.init),
            value.presenceDays.map { String($0.count) }]
            + (value.presenceDays ?? []).sorted().map { stamp($0) }
        // Keep existing receipts valid for rows created before explicit stay dates.
        if let explicit = value.usesVisitDates { return hashParts(parts + [String(explicit)]) }
        return hashParts(parts)
    }

    private static func hashParts(_ values: [String?]) -> String {
        var data = Data()
        for value in values {
            guard let value else { data.append(0); continue }
            data.append(1)
            let bytes = Data(value.utf8)
            var length = UInt64(bytes.count).bigEndian
            withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
            data.append(bytes)
        }
        return RemoteMCPProtocol.sha256Hex(data)
    }

    static func fingerprint(_ trip: SavedTrip) -> String { fingerprint([portableTrip(trip, includeNotes: true)]) }

    static func placeHash(_ mark: BackupService.MarkDTO) -> String {
        let identity = [mark.kind, mark.gazetteerID ?? mark.name.lowercased(),
                        mark.countryISO2 ?? "", mark.regionCode ?? ""]
        return hashParts(identity.map(Optional.some))
    }

    static func placeHash(_ mark: PlaceMark) -> String {
        hashParts(placeIdentity(mark).map(Optional.some))
    }

    private static func placeIdentity(_ mark: PlaceMark) -> [String] {
        [mark.kindRaw, mark.gazetteerID ?? mark.name.lowercased(), mark.countryISO2 ?? "", mark.regionCode ?? ""]
    }

    static func requireRemoteInput(_ rows: [BackupService.MarkDTO], backups: [BackupService.BackupFile],
                                   existing: [PlaceMark], context: ModelContext) throws {
        // Remote imports only add: the merge never overwrites an existing value, and record() keeps
        // any private place private after an AI contribution (1.19.1). The assistant can learn only
        // that a matching place exists, from the preview's update counts, never its contents.
        // A Mapsake backup can contain previously merged Google fields even on a manual row.
        // Only its original, matching private receipts can establish an independent source.
        for backup in backups {
            let records = (backup.personalRecords ?? []).filter { $0.key.hasPrefix(prefix) }.map {
                SyncedConfigurationRecord(id: $0.id, key: $0.key, payload: $0.payload, updatedAt: $0.updatedAt)
            }
            let incoming = try Index(records: records)
            guard backup.marks.allSatisfy({ incoming.origin(of: $0) == .independent }) else {
                throw RemoteMCPError.sourceRestricted
            }
        }
    }

    /// A later manual edit or unrelated import cannot erase Google/unknown ancestry. Receipts
    /// are saved in the same SwiftData transaction as the corresponding mark changes.
    @discardableResult
    static func record(before: [BackupService.MarkDTO], after: [PlaceMark],
                       contribution: Origin?, context: ModelContext) -> [SyncedConfigurationRecord] {
        guard !after.isEmpty else { return [] }
        var inserted: [SyncedConfigurationRecord] = []
        do {
            let index = try load(context: context, includeSignature: false)
            if contribution == .unknown && before.isEmpty && !index.hasMarkHistory { return [] }
            let previous = Dictionary(grouping: before, by: \.id)
            let changing = Set(after.map(\.id))
            let newIndependent = contribution == .independent && after.contains { previous[$0.id] == nil }
            let affectedIdentities: Set<[String]> = newIndependent ? Set(after.map { placeIdentity($0) }) : []
            let uncertainPlaces: Set<String> = newIndependent
                ? Set(try context.fetch(FetchDescriptor<PlaceMark>()).filter {
                    !changing.contains($0.id) && affectedIdentities.contains(placeIdentity($0)) && !index.allows($0)
                }.map { placeHash($0) }) : []
            var blocked = Set<String>()
            var unchanged = 0
            for mark in after {
                let old = previous[mark.id]?.first
                // A non-Google contribution that left the row exactly as it was added no data to
                // it, so it neither grants nor revokes proof. Google contact always taints.
                if contribution != .google, let old, old == BackupService.MarkDTO(mark) {
                    unchanged += 1; continue
                }
                let hash = placeHash(mark)
                let restriction = index.restriction(for: hash)
                let inherited = old.map { index.origin(of: $0) }
                let origin: Origin
                if contribution == .google || inherited == .google || restriction == .google { origin = .google }
                else if let old {
                    // A verified row stays verified through independent or manual changes even when
                    // another contribution restricted its place; its own unverified rows stay out.
                    origin = inherited == .independent && contribution != .unknown ? .independent : .unknown
                } else if restriction == .unknown {
                    origin = .unknown
                } else {
                    origin = contribution == .independent && uncertainPlaces.contains(hash)
                        ? .unknown : contribution ?? .unknown
                }
                if origin != .independent {
                    // Missing proof already withholds legacy/unknown rows. A persistent marker
                    // is needed for known Google data, or to revoke any prior positive proof.
                    // Repeated imports never create another copy of the same restriction.
                    if restriction == .google || restriction == origin { continue }
                    if origin == .unknown && !index.hasReceipt(for: mark.id) {
                        // A pre-tracking row is trusted only while no receipt exists. Once data of
                        // unknown origin reaches it, an unknown receipt withdraws that trust.
                        guard let old, inherited == .independent else { continue }
                        let receipt = Receipt(origin: .unknown, fingerprint: "", placeHash: hash)
                        let record = SyncedConfigurationRecord(key: markKey(old.id), payload: try JSONEncoder().encode(receipt))
                        context.insert(record); inserted.append(record)
                        continue
                    }
                    guard blocked.insert(hash).inserted else { continue }
                    let receipt = Receipt(origin: origin, fingerprint: "", placeHash: hash)
                    let restriction = SyncedConfigurationRecord(key: prefix + "blocked." + hash,
                        payload: try JSONEncoder().encode(receipt))
                    context.insert(restriction); inserted.append(restriction)
                } else {
                    let value = BackupService.MarkDTO(mark)
                    if index.origin(of: value) == .independent { continue }
                    let receipt = Receipt(origin: origin, fingerprint: fingerprint(value), placeHash: hash)
                    let record = SyncedConfigurationRecord(key: markKey(mark.id), payload: try JSONEncoder().encode(receipt))
                    context.insert(record); inserted.append(record)
                }
            }
            Log.data.debug("Remote AI origin: \(after.count, privacy: .public) row(s), \(unchanged, privacy: .public) unchanged, \(blocked.count, privacy: .public) new restriction(s), \(inserted.count - blocked.count, privacy: .public) receipt(s)")
        } catch {
            // The app may still save the user's edit. Its missing/stale receipt withholds it from AI.
            for record in inserted { context.delete(record) }
            Log.data.error("Remote AI origin tracking unavailable; affected records remain unverified")
            return []
        }
        return inserted
    }

    static func recordTripChanges(before: [SavedTrip], after: [SavedTrip], independentNewIDs: Set<UUID> = []) {
        guard let container else { return }
        do {
            let context = ModelContext(container)
            let index = try load(context: context, includeSignature: false)
            let marks = try context.fetch(FetchDescriptor<PlaceMark>())
            let eligible = Set(marks.filter { index.allows($0) }.map(\.id))
            let previous = Dictionary(grouping: before, by: \.id)
            for trip in after where previous[trip.id]?.contains(trip) != true {
                let old = previous[trip.id]?.first
                let inherited = old.map { index.origin(of: $0) }
                let sourceAllowed = old.map { index.allows($0, markIDs: eligible) }
                    ?? independentNewIDs.contains(trip.id)
                let dependenciesAllowed = !trip.stopIDs.isEmpty
                    && Set(trip.stopIDs + (trip.excludedStopIDs ?? [])).isSubset(of: eligible)
                let origin: Origin = inherited == .google ? .google
                    : sourceAllowed && dependenciesAllowed ? .independent : .unknown
                let receipt = Receipt(origin: origin, fingerprint: fingerprint(trip))
                context.insert(SyncedConfigurationRecord(key: tripKey(trip.id), payload: try JSONEncoder().encode(receipt)))
            }
            if context.hasChanges { try context.save() }
        } catch { Log.data.error("Remote AI trip origin tracking unavailable; changed trips remain unverified") }
    }

    static func portableTrip(_ value: SavedTrip, includeNotes: Bool) -> SavedTrip {
        var trip = value
        trip.coverImageData = nil; trip.coverAssetLocalID = nil; trip.coverAssetCloudID = nil
        trip.coverRemovedAt = nil; trip.coverPosition = nil
        if !includeNotes { trip.notes = "" }
        return trip
    }
}
