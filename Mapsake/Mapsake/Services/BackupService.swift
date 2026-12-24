//
//  BackupService.swift
//  Mapsake
//
//  Own-format portability: export and import the user's data (marks + profile + app settings) as
//  JSON (lossless round-trip), CSV and Excel (.xlsx, for spreadsheets), or a self-contained HTML
//  page (human-viewable, and re-importable via embedded JSON). Friends and logs are never included.
//  No lock-in: the user's data is always theirs to take out, and to bring back.
//

import Foundation
import SwiftData
import SwiftUI
import OSLog
import UIKit

enum BackupService {
    // This marker identifies existing backup files across app versions.
    static let formatName = "visited.lived.next"
    static let schemaVersion = 6   // v6 adds bounded profile media and additional homes

    // MARK: DTOs

    struct BackupFile: Codable, Sendable {
        var app: String
        var schemaVersion: Int
        var exportedAt: Date
        var profileName: String
        var marks: [MarkDTO]
        /// Additive (v2). Older backups decode with these nil.
        var profile: ProfileDTO? = nil
        var settings: SettingsDTO? = nil
        /// Additive (v3). The EXIF/location index is derived and intentionally excluded; only the
        /// user's small organization/search sidecar belongs in a lossless backup.
        var photoLibrary: PhotoLibraryBackup? = nil
        /// Additive (v4). Trip membership, writing, dates, and compact cover images are user-authored.
        var trips: [SavedTrip]? = nil
        /// Additive (v5). CSV/XLSX remain place-only; JSON/HTML preserve Maplight losslessly.
        var maplight: MaplightPortableSnapshot? = nil
        var personalRecords: [PersonalRecordDTO]? = nil
        nonisolated var containsRouteRecords: Bool {
            personalRecords?.contains { $0.key.hasPrefix(ImportedRouteStore.prefix) } == true
        }
    }

    struct PersonalRecordDTO: Codable, Sendable {
        var id: UUID
        var key: String
        var payload: Data?
        var updatedAt: Date
        init(_ record: SyncedConfigurationRecord) {
            id = record.id; key = record.key; payload = record.payload; updatedAt = record.updatedAt
        }
    }

    struct MarkDTO: Codable, Equatable, Sendable {
        var id: UUID
        var status: String
        var kind: String
        var gazetteerID: String?
        var name: String
        var subtitle: String?
        var latitude: Double?
        var longitude: Double?
        var countryISO2: String?
        var regionCode: String?
        var continentCode: String?
        var startDate: Date?
        var endDate: Date?
        var note: String?
        var source: String
        var createdAt: Date
        var updatedAt: Date
        // Additive (v2): the fields that make a backup lossless.
        var presenceDays: [Date]? = nil
        var photoCount: Int? = nil
        var dayCountOverride: Int? = nil
        var usesVisitDates: Bool? = nil

        init(_ m: PlaceMark) {
            id = m.id; status = m.statusRaw; kind = m.kindRaw; gazetteerID = m.gazetteerID
            name = m.name; subtitle = m.subtitle; latitude = m.latitude; longitude = m.longitude
            countryISO2 = m.countryISO2; regionCode = m.regionCode; continentCode = m.continentCode
            startDate = m.startDate; endDate = m.endDate; note = m.note; source = m.sourceRaw
            createdAt = m.createdAt; updatedAt = m.updatedAt
            presenceDays = m.presenceDays.isEmpty ? nil : m.presenceDays
            photoCount = m.photoCount == 0 ? nil : m.photoCount
            dayCountOverride = m.dayCountOverride
            usesVisitDates = m.usesVisitDates
        }

        /// Build a flat-row DTO (CSV / HTML / XLSX import), inferring a sensible gazetteerID so the
        /// place still merges + colors the map (country → ISO2, region → region code).
        nonisolated init(row status: String, kind: String, name: String, subtitle: String?, countryISO2: String?,
             regionCode: String?, continentCode: String?, latitude: Double?, longitude: Double?,
             startDate: Date?, endDate: Date?, note: String?) {
            self.id = UUID(); self.status = status; self.kind = kind; self.name = name
            self.subtitle = subtitle; self.countryISO2 = countryISO2; self.regionCode = regionCode
            self.continentCode = continentCode; self.latitude = latitude; self.longitude = longitude
            self.startDate = startDate; self.endDate = endDate; self.note = note
            self.source = EntrySource.imported.rawValue; self.createdAt = .now; self.updatedAt = .now
            if kind == PlaceKind.country.rawValue { self.gazetteerID = countryISO2 }
            else if kind == PlaceKind.region.rawValue { self.gazetteerID = regionCode }
            else { self.gazetteerID = nil }
        }

        func makeMark() -> PlaceMark {
            let m = PlaceMark(
                id: id,
                status: TravelStatus(rawValue: status) ?? .visited,
                kind: PlaceKind(rawValue: kind) ?? .custom,
                gazetteerID: gazetteerID, name: name, subtitle: subtitle,
                latitude: latitude, longitude: longitude, countryISO2: countryISO2,
                regionCode: regionCode, continentCode: continentCode,
                startDate: startDate, endDate: endDate, note: note,
                presenceDays: presenceDays ?? [], photoCount: photoCount ?? 0,
                source: EntrySource(rawValue: source) ?? .imported,
                createdAt: createdAt, updatedAt: updatedAt
            )
            m.dayCountOverride = dayCountOverride
            m.usesVisitDates = usesVisitDates
            return m
        }

        /// Equality at the exact one-second precision used by Mapsake's longstanding ISO-8601
        /// backup format. New Foundation releases can retain private subsecond clock state in a
        /// freshly created `Date`, causing synthesized `Date.==` to fail after a valid round trip.
        nonisolated func isStorageEquivalent(to other: MarkDTO) -> Bool {
            id == other.id
                && status == other.status
                && kind == other.kind
                && gazetteerID == other.gazetteerID
                && name == other.name
                && subtitle == other.subtitle
                && latitude == other.latitude
                && longitude == other.longitude
                && countryISO2 == other.countryISO2
                && regionCode == other.regionCode
                && continentCode == other.continentCode
                && Self.sameDate(startDate, other.startDate)
                && Self.sameDate(endDate, other.endDate)
                && note == other.note
                && source == other.source
                && Self.sameDate(createdAt, other.createdAt)
                && Self.sameDate(updatedAt, other.updatedAt)
                && Self.sameDates(presenceDays, other.presenceDays)
                && photoCount == other.photoCount
                && dayCountOverride == other.dayCountOverride
                && usesVisitDates == other.usesVisitDates
        }

        private nonisolated static func sameDate(_ lhs: Date?, _ rhs: Date?) -> Bool {
            switch (lhs, rhs) {
            case (.none, .none): true
            case let (.some(lhs), .some(rhs)):
                floor(lhs.timeIntervalSince1970) == floor(rhs.timeIntervalSince1970)
            default: false
            }
        }

        private nonisolated static func sameDates(_ lhs: [Date]?, _ rhs: [Date]?) -> Bool {
            switch (lhs, rhs) {
            case (.none, .none): true
            case let (.some(lhs), .some(rhs)):
                lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { sameDate($0, $1) }
            default: false
            }
        }

        var dedupeKey: String { "\(kind):\(gazetteerID ?? name):\(status)" }

        private var exportedDays: Int? {
            if let dayCountOverride { return dayCountOverride }
            if let startDate, usesVisitDates ?? (source == "manual" && (presenceDays == nil ||
                ((photoCount ?? 0) == 0 && VisitDuration.isLegacyStay(
                    from: startDate, through: endDate, evidence: presenceDays ?? [])))) {
                return VisitDuration.count(from: startDate, through: endDate ?? startDate)
            }
            return presenceDays.map { VisitDuration.distinctDays($0) }
        }

        /// The columns shared by the CSV / HTML / XLSX flat exports.
        static let columns = ["status", "kind", "name", "subtitle", "countryISO2", "regionCode",
                              "continentCode", "latitude", "longitude", "startDate", "endDate", "note", "days", "photos"]
        func row(_ iso: ISO8601DateFormatter) -> [String] {
            [status, kind, name, subtitle ?? "", countryISO2 ?? "", regionCode ?? "", continentCode ?? "",
             latitude.map { String($0) } ?? "", longitude.map { String($0) } ?? "",
             startDate.map(iso.string) ?? "", endDate.map(iso.string) ?? "", note ?? "",
             exportedDays.map(String.init) ?? "", photoCount.map(String.init) ?? ""]
        }
    }

    /// The local profile and its user-controlled media and home locations.
    struct ProfileDTO: Codable, Sendable {
        var displayName: String?
        var homeName: String?
        var homeSubtitle: String?
        var homeCountryISO2: String?
        var homeRegionCode: String?
        var homeLatitude: Double?
        var homeLongitude: Double?
        var shareHomeWithFriends: Bool?
        var avatarData: Data? = nil
        var bannerData: Data? = nil
        var additionalHomes: [ProfileHome]? = nil
        var additionalHomesData: Data? = nil
    }

    /// The user's appearance + behavior preferences (no device-only transient state).
    struct SettingsDTO: Codable, Sendable {
        var visitedColor: String?
        var livedColor: String?
        var nextColor: String?
        var countMode: String?
        var countryCountOverrides: [String: Bool]? = nil
        var themeMode: String?
        var mapLabelMode: String?
        var mapFlagPresentation: String? = nil
        var hideUnmarkedFlags: Bool? = nil
        var hideStatusOnBoundaryFlags: Bool? = nil
        var timeZoneStandardColors: Bool? = nil
        var atlasGranularity: String? = nil
        var language: String?
        var globeAutoRotate: Bool?
        var showAtlasLensSelector: Bool? = nil
        var countryFlagMaximumDistance: Double? = nil
        var regionFlagMaximumDistance: Double? = nil
        var statesWorldwide: Bool?
        var statesContinents: [String]?
        var statesCountries: [String]?
        var transcontinentalChoices: [String: String]?
        var shareMaplightTotalsWithFriends: Bool? = nil
    }

    struct ParsedImportDocument: Sendable {
        var marks: [MarkDTO]
        var backup: BackupFile?
        var tripIt: TripItImport.Report? = nil
    }

    struct BackupMergeSummary: Equatable, Sendable {
        var inserted = 0
        var additiveUpdates = 0
        var recoveredConflicts = 0
        var unchanged = 0

        var changed: Int { inserted + additiveUpdates + recoveredConflicts }
    }

    /// A reviewed, lossless merge plan. It stores values and stable target IDs rather than live
    /// model references, so parsing/review never mutates the SwiftData context.
    struct BackupMergePlan: Sendable {
        fileprivate struct Update: Sendable { var targetID: UUID; var value: MarkDTO }
        fileprivate var inserts: [MarkDTO] = []
        fileprivate var updates: [Update] = []
        fileprivate var conflictCopies: [MarkDTO] = []
        var summary = BackupMergeSummary()
        var insertedIDs: [UUID] { (inserts + conflictCopies).map(\.id) }
        var updatedIDs: [UUID] { Array(Set(updates.map(\.targetID))).sorted { $0.uuidString < $1.uuidString } }

        @MainActor
        func apply(context: ModelContext, profile: Profile?) throws -> BackupMergeSummary {
            let existing = try context.fetch(FetchDescriptor<PlaceMark>())
            // A malformed historical store may contain duplicate UUIDs. Never trap or collapse
            // those rows while restoring; mergePlan emits updates only for unambiguous IDs.
            let groupedByID = Dictionary(grouping: existing, by: \.id)
            let byID = groupedByID.compactMapValues { $0.count == 1 ? $0[0] : nil }
            var originalValues: [UUID: MarkDTO] = [:]
            for update in updates {
                guard let mark = byID[update.targetID] else { continue }
                if originalValues[update.targetID] == nil {
                    originalValues[update.targetID] = MarkDTO(mark)
                }
                BackupService.apply(update.value, to: mark)
            }
            var insertedMarks: [PlaceMark] = []
            for dto in inserts + conflictCopies {
                let mark = dto.makeMark()
                mark.profile = profile
                context.insert(mark)
                insertedMarks.append(mark)
            }
            do {
                try context.save()
            } catch {
                for (id, value) in originalValues {
                    if let mark = byID[id] { BackupService.apply(value, to: mark) }
                }
                for mark in insertedMarks { context.delete(mark) }
                throw error
            }
            return summary
        }
    }

    /// Plan a restore without overwriting any non-empty local value. Different record IDs are
    /// preserved independently. When the same UUID contains conflicting durable values, the local
    /// record wins and the backup becomes a recovered copy with a new UUID. Re-importing that same
    /// backup is idempotent because content-equivalent copies are recognized independent of UUID.
    static func mergePlan(
        _ incoming: [MarkDTO], existing: [PlaceMark],
        matchingCanonicalDatedRows: Bool = false
    ) -> BackupMergePlan {
        var plan = BackupMergePlan()
        var knownContent = Set(existing.map { MarkContentKey(MarkDTO($0)) })
        var knownCanonicalDatedRows: Set<CanonicalDatedRowKey> = matchingCanonicalDatedRows
            ? Set(existing.compactMap { CanonicalDatedRowKey(MarkDTO($0)) }) : []
        var uniqueExistingByID: [UUID: PlaceMark] = [:]
        var ambiguousExistingIDs = Set<UUID>()
        for mark in existing {
            if uniqueExistingByID[mark.id] != nil {
                uniqueExistingByID[mark.id] = nil
                ambiguousExistingIDs.insert(mark.id)
            } else if !ambiguousExistingIDs.contains(mark.id) {
                uniqueExistingByID[mark.id] = mark
            }
        }
        // DTOs are created lazily only for an ID that needs merging. The overwhelmingly common
        // idempotent restore exits through knownContent without paying a second full-library copy.
        var mergedByID: [UUID: MarkDTO] = [:]
        var claimedIncomingIDs = Set<UUID>()

        for original in incoming {
            let canonicalDatedRow = matchingCanonicalDatedRows
                ? CanonicalDatedRowKey(original) : nil
            if matchingCanonicalDatedRows, let canonicalDatedRow,
               knownCanonicalDatedRows.contains(canonicalDatedRow) {
                plan.summary.unchanged += 1
                continue
            }
            let originalContent = MarkContentKey(original)
            if knownContent.contains(originalContent) {
                plan.summary.unchanged += 1
                if let canonicalDatedRow { knownCanonicalDatedRows.insert(canonicalDatedRow) }
                continue
            }
            if ambiguousExistingIDs.contains(original.id) || claimedIncomingIDs.contains(original.id) {
                var recovered = original
                recovered.id = UUID()
                plan.conflictCopies.append(recovered)
                plan.summary.recoveredConflicts += 1
                knownContent.insert(MarkContentKey(recovered))
                if let canonicalDatedRow { knownCanonicalDatedRows.insert(canonicalDatedRow) }
                continue
            }
            let local = mergedByID[original.id]
                ?? uniqueExistingByID[original.id].map(MarkDTO.init)
            guard let local else {
                plan.inserts.append(original)
                plan.summary.inserted += 1
                knownContent.insert(originalContent)
                if let canonicalDatedRow { knownCanonicalDatedRows.insert(canonicalDatedRow) }
                claimedIncomingIDs.insert(original.id)
                continue
            }

            switch additiveMerge(local: local, restored: original) {
            case .unchanged:
                plan.summary.unchanged += 1
            case .update(let merged):
                plan.updates.append(.init(targetID: local.id, value: merged))
                plan.summary.additiveUpdates += 1
                knownContent.remove(MarkContentKey(local))
                knownContent.insert(MarkContentKey(merged))
                mergedByID[original.id] = merged
            case .conflict:
                var recovered = original
                recovered.id = UUID()
                plan.conflictCopies.append(recovered)
                plan.summary.recoveredConflicts += 1
                knownContent.insert(MarkContentKey(recovered))
                if let canonicalDatedRow { knownCanonicalDatedRows.insert(canonicalDatedRow) }
            }
        }
        return plan
    }

    /// Identity for a reviewed third-party visit whose display name may change with the export
    /// language. Dates and notes stay in the key so separate visits, and any conflicting durable
    /// detail, remain independent rows. Rows without a canonical id are never guessed at.
    private struct CanonicalDatedRowKey: Hashable {
        let status: String
        let kind: String
        let gazetteerID: String
        let startDate: Date?
        let endDate: Date?
        let note: String?
        let source: String

        init?(_ dto: MarkDTO) {
            guard let rawID = dto.gazetteerID?.trimmingCharacters(
                in: .whitespacesAndNewlines
            ), !rawID.isEmpty else { return nil }
            status = dto.status
            kind = dto.kind
            gazetteerID = rawID.uppercased()
            startDate = dto.startDate
            endDate = dto.endDate
            let trimmedNote = dto.note?.trimmingCharacters(in: .whitespacesAndNewlines)
            note = trimmedNote?.isEmpty == false ? trimmedNote : nil
            source = dto.source
        }
    }

    /// Hashable content identity for fast, id-independent idempotence checks. A restored library
    /// can contain thousands of records; scanning every known DTO for every incoming DTO made a
    /// large compatibility restore quadratic.
    private struct MarkContentKey: Hashable {
        var status: String
        var kind: String
        var gazetteerID: String?
        var name: String
        var subtitle: String?
        var latitude: Double?
        var longitude: Double?
        var countryISO2: String?
        var regionCode: String?
        var continentCode: String?
        var startDate: Date?
        var endDate: Date?
        var note: String?
        var source: String
        var presenceDays: [Date]
        var photoCount: Int
        var dayCountOverride: Int?
        var usesVisitDates: Bool?

        init(_ dto: MarkDTO) {
            status = dto.status
            kind = dto.kind
            gazetteerID = dto.gazetteerID
            name = dto.name
            subtitle = dto.subtitle
            latitude = dto.latitude
            longitude = dto.longitude
            countryISO2 = dto.countryISO2
            regionCode = dto.regionCode
            continentCode = dto.continentCode
            startDate = dto.startDate
            endDate = dto.endDate
            note = dto.note
            source = dto.source
            presenceDays = Array(Set(dto.presenceDays ?? [])).sorted()
            photoCount = dto.photoCount ?? 0
            dayCountOverride = dto.dayCountOverride
            usesVisitDates = dto.usesVisitDates
        }
    }

    private enum AdditiveMergeResult {
        case unchanged
        case update(MarkDTO)
        case conflict
    }

    private static func additiveMerge(local: MarkDTO, restored: MarkDTO) -> AdditiveMergeResult {
        guard local.status == restored.status, local.kind == restored.kind,
              local.name == restored.name, local.source == restored.source else { return .conflict }
        var merged = local
        var conflict = false

        func mergeOptional<T: Equatable>(_ current: inout T?, _ incoming: T?) {
            guard let incoming else { return }
            if let current, current != incoming { conflict = true }
            else if current == nil { current = incoming }
        }

        mergeOptional(&merged.gazetteerID, restored.gazetteerID)
        mergeOptional(&merged.subtitle, restored.subtitle)
        mergeOptional(&merged.latitude, restored.latitude)
        mergeOptional(&merged.longitude, restored.longitude)
        mergeOptional(&merged.countryISO2, restored.countryISO2)
        mergeOptional(&merged.regionCode, restored.regionCode)
        mergeOptional(&merged.continentCode, restored.continentCode)
        mergeOptional(&merged.startDate, restored.startDate)
        mergeOptional(&merged.endDate, restored.endDate)
        mergeOptional(&merged.note, restored.note)
        mergeOptional(&merged.dayCountOverride, restored.dayCountOverride)
        mergeOptional(&merged.usesVisitDates, restored.usesVisitDates)
        guard !conflict else { return .conflict }

        let days = Set(merged.presenceDays ?? []).union(restored.presenceDays ?? [])
        merged.presenceDays = days.isEmpty ? nil : days.sorted()
        merged.photoCount = max(merged.photoCount ?? 0, restored.photoCount ?? 0)
        if merged.photoCount == 0 { merged.photoCount = nil }
        merged.createdAt = min(merged.createdAt, restored.createdAt)
        merged.updatedAt = max(merged.updatedAt, restored.updatedAt)
        return contentEquivalent(local, merged, ignoringID: false) ? .unchanged : .update(merged)
    }

    private static func contentEquivalent(_ lhs: MarkDTO, _ rhs: MarkDTO,
                                          ignoringID: Bool) -> Bool {
        (ignoringID || lhs.id == rhs.id)
            && lhs.status == rhs.status && lhs.kind == rhs.kind
            && lhs.gazetteerID == rhs.gazetteerID && lhs.name == rhs.name
            && lhs.subtitle == rhs.subtitle && lhs.latitude == rhs.latitude
            && lhs.longitude == rhs.longitude && lhs.countryISO2 == rhs.countryISO2
            && lhs.regionCode == rhs.regionCode && lhs.continentCode == rhs.continentCode
            && lhs.startDate == rhs.startDate && lhs.endDate == rhs.endDate
            && lhs.note == rhs.note && lhs.source == rhs.source
            && lhs.createdAt == rhs.createdAt && lhs.updatedAt == rhs.updatedAt
            && Set(lhs.presenceDays ?? []) == Set(rhs.presenceDays ?? [])
            && (lhs.photoCount ?? 0) == (rhs.photoCount ?? 0)
            && lhs.dayCountOverride == rhs.dayCountOverride
            && lhs.usesVisitDates == rhs.usesVisitDates
    }

    @MainActor
    private static func apply(_ dto: MarkDTO, to mark: PlaceMark) {
        mark.statusRaw = dto.status
        mark.kindRaw = dto.kind
        mark.gazetteerID = dto.gazetteerID
        mark.name = dto.name
        mark.subtitle = dto.subtitle
        mark.latitude = dto.latitude
        mark.longitude = dto.longitude
        mark.countryISO2 = dto.countryISO2
        mark.regionCode = dto.regionCode
        mark.continentCode = dto.continentCode
        mark.startDate = dto.startDate
        mark.endDate = dto.endDate
        mark.note = dto.note
        mark.sourceRaw = dto.source
        mark.createdAt = dto.createdAt
        mark.updatedAt = dto.updatedAt
        mark.presenceDays = dto.presenceDays ?? []
        mark.photoCount = dto.photoCount ?? 0
        mark.dayCountOverride = dto.dayCountOverride
        mark.usesVisitDates = dto.usesVisitDates
    }

    /// Parse one generic import document without touching app state. Batch imports call this for
    /// every local or downloaded source off the main actor, then combine the results for review.
    nonisolated static func parseImportDocument(
        _ url: URL, preferredExtension: String? = nil
    ) -> ParsedImportDocument? {
        // Files providers may hand us an extensionless temporary URL even when the user selected
        // an Excel workbook. Honor the selected format before falling back to the filename.
        let ext = preferredExtension?.lowercased() ?? url.pathExtension.lowercased()
        if ext == "xlsx" {
            #if canImport(ZIPFoundation)
            return ParsedImportDocument(marks: parseXLSX(url), backup: nil)
            #else
            return nil
            #endif
        }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty else { return nil }
        if TripItParser.looksLikeExport(data), let document = TripItImport.document(data) { return document }
        switch ext {
        case "json":
            let file = decodeJSON(data)
            return ParsedImportDocument(marks: file?.marks ?? [], backup: file)
        case "html", "htm":
            let file = parseHTML(data)
            return ParsedImportDocument(marks: file?.marks ?? [], backup: file)
        case "csv", "txt":
            if let marks = parseBeenExport(data) {
                return ParsedImportDocument(marks: marks, backup: nil)
            }
            return ParsedImportDocument(marks: parseCSV(data), backup: nil)
        default:
            if let file = decodeJSON(data) {
                return ParsedImportDocument(marks: file.marks, backup: file)
            }
            if let file = parseHTML(data) {
                return ParsedImportDocument(marks: file.marks, backup: file)
            }
            if let marks = parseBeenExport(data) {
                return ParsedImportDocument(marks: marks, backup: nil)
            }
            return ParsedImportDocument(marks: parseCSV(data), backup: nil)
        }
    }

    nonisolated static func parseImportDocuments(_ urls: [URL]) -> [ParsedImportDocument?] {
        Log.measure("import.batch.parse") {
            urls.map { parseImportDocument($0) }
        }
    }

    // MARK: Export

    private static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        // .sortedKeys only: pretty-printing roughly doubled export size + encode time, and the
        // round-trip (decodeJSON, the HTML embed) is formatting-independent.
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }
    private nonisolated static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    static func exportJSON(marks: [PlaceMark], profileName: String,
                           profile: ProfileDTO?, settings: SettingsDTO?,
                           photoLibrary: PhotoLibraryBackup? = nil,
                           trips: [SavedTrip] = [],
                           maplight: MaplightPortableSnapshot? = nil,
                           personalRecords: [PersonalRecordDTO] = []) -> Data {
        Log.measure("backup.export.json") {
            let file = BackupFile(app: formatName, schemaVersion: schemaVersion, exportedAt: .now,
                                  profileName: profileName, marks: marks.map(MarkDTO.init),
                                  profile: profile, settings: settings, photoLibrary: photoLibrary,
                                  trips: trips.isEmpty ? nil : trips, maplight: maplight,
                                  personalRecords: personalRecords.isEmpty ? nil : personalRecords)
            return (try? encoder().encode(file)) ?? Data()
        }
    }

    static func exportCSV(marks: [PlaceMark]) -> Data {
        Log.measure("backup.export.csv") {
            let iso = ISO8601DateFormatter()
            var rows = [MarkDTO.columns.joined(separator: ",")]
            for m in marks { rows.append(MarkDTO(m).row(iso).map(csvEscape).joined(separator: ",")) }
            return Data(rows.joined(separator: "\n").utf8)
        }
    }

    /// A self-contained HTML page: a styled, readable table plus an embedded JSON copy of the full
    /// backup (so importing the HTML is lossless, not a lossy table scrape).
    static func exportHTML(marks: [PlaceMark], profileName: String,
                           profile: ProfileDTO?, settings: SettingsDTO?,
                           photoLibrary: PhotoLibraryBackup? = nil,
                           trips: [SavedTrip] = [],
                           maplight: MaplightPortableSnapshot? = nil,
                           personalRecords: [PersonalRecordDTO] = []) -> Data {
        Log.measure("backup.export.html") {
            exportHTMLImpl(marks: marks, profileName: profileName, profile: profile, settings: settings,
                           photoLibrary: photoLibrary, trips: trips, maplight: maplight, personalRecords: personalRecords)
        }
    }

    private static func exportHTMLImpl(marks: [PlaceMark], profileName: String,
                                       profile: ProfileDTO?, settings: SettingsDTO?,
                                       photoLibrary: PhotoLibraryBackup?, trips: [SavedTrip],
                                       maplight: MaplightPortableSnapshot?, personalRecords: [PersonalRecordDTO]) -> Data {
        let iso = ISO8601DateFormatter()
        let header = MarkDTO.columns.map { "<th>\(htmlEscape($0))</th>" }.joined()
        let body = marks.map { m in
            "<tr>" + MarkDTO(m).row(iso).map { "<td>\(htmlEscape($0))</td>" }.joined() + "</tr>"
        }.joined(separator: "\n")
        let json = String(data: exportJSON(marks: marks, profileName: profileName, profile: profile,
                                           settings: settings, photoLibrary: photoLibrary, trips: trips,
                                           maplight: maplight, personalRecords: personalRecords),
                          encoding: .utf8) ?? "{}"
        let date = Date().formatted(date: .abbreviated, time: .shortened)
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        let places = String(localized: "\(marks.count) places")
        let origins = maplight.map { String(localized: "\($0.origins.count) Maplight origins") }
        let exported = String(localized: "exported \(date)")
        var summaryParts = [places]
        if let origins { summaryParts.append(origins) }
        summaryParts.append(exported)
        let summary = summaryParts.joined(separator: " · ")
        let backupTitle = String(localized: "Mapsake backup")
        let html = """
        <!doctype html><html lang="\(htmlEscape(language))"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(htmlEscape(backupTitle))</title>
        <style>
          body{font-family:-apple-system,system-ui,sans-serif;margin:0;background:#0b1020;color:#e8eaf0;padding:24px}
          h1{font-size:20px;margin:0 0 4px} .sub{color:#8b93a7;font-size:13px;margin-bottom:18px}
          table{border-collapse:collapse;width:100%;font-size:13px}
          th,td{border:1px solid #232a3d;padding:6px 9px;text-align:left;white-space:nowrap}
          th{background:#151b2e;position:sticky;top:0} tr:nth-child(even) td{background:#10162a}
        </style></head><body>
        <h1>Mapsake</h1>
        <div class="sub">\(htmlEscape(profileName)) · \(htmlEscape(summary))</div>
        <table><thead><tr>\(header)</tr></thead><tbody>
        \(body)
        </tbody></table>
        <script type="application/json" id="vln-backup">\(json)</script>
        </body></html>
        """
        return Data(html.utf8)
    }

    private nonisolated static func csvEscape(_ s: String) -> String {
        guard s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) else { return s }
        return "\"\(s.replacingOccurrences(of: "\"", with: "\"\""))\""
    }
    private static func htmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: Decode / parse

    nonisolated static func decodeJSON(_ data: Data) -> BackupFile? {
        try? decoder().decode(BackupFile.self, from: data)
    }

    /// Strong release/repair gate for place backups. This compares every durable PlaceMark field,
    /// independent of row order, so a merely decodable or same-count export is never mistaken for
    /// a lossless safety copy.
    nonisolated static func verifiesJSONBackup(_ data: Data, marks: [PlaceMark]) -> Bool {
        guard let decoded = decodeJSON(data), decoded.app == formatName else { return false }
        let expected = marks.map(MarkDTO.init).sorted { $0.id.uuidString < $1.id.uuidString }
        let actual = decoded.marks.sorted { $0.id.uuidString < $1.id.uuidString }
        return actual.count == expected.count
            && zip(actual, expected).allSatisfy { pair in
                pair.0.isStorageEquivalent(to: pair.1)
            }
    }

    /// Parse Mapsake exports and simple legacy travel tables. A minimal table can contain only
    /// city/place, country, and arrival/departure dates; status defaults to visited and kind to city.
    nonisolated static func parseCSV(_ data: Data) -> [MarkDTO] {
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        let lines = splitCSVLines(text)
        return rowsToMarkDTOs(lines.filter { !$0.isEmpty }.map(parseCSVRow))
    }

    /// Parse the sectioned plain-text export produced by Been. Some Been versions emit malformed
    /// section counts (for example `CITIES VISITED 9)`), so section names — not parentheses — are
    /// authoritative. City rows duplicated by TRIPS are represented only by their dated trip rows;
    /// importing the file therefore cannot create an extra undated copy of the same visit.
    nonisolated static func parseBeenExport(_ data: Data) -> [MarkDTO]? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: .newlines)
        guard let first = lines.first(where: {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        })?.replacingOccurrences(of: "\u{feff}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines),
              first.caseInsensitiveCompare("BEEN - Data export") == .orderedSame else { return nil }

        enum Section { case none, visitedCountries, nextCountries, visitedCities, visitedRegions, trips }
        struct PlaceName: Hashable {
            let name: String
            let country: String

            var foldedKey: String {
                "\(name)|\(country)".folding(
                    options: [.caseInsensitive, .diacriticInsensitive], locale: nil
                ).lowercased()
            }
        }
        struct TripRow {
            let place: PlaceName
            let start: Date
            let end: Date
            let transport: String?
        }

        func placeName(_ value: String) -> PlaceName? {
            guard let comma = value.lastIndex(of: ",") else { return nil }
            let name = value[..<comma].trimmingCharacters(in: .whitespacesAndNewlines)
            let country = value[value.index(after: comma)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !country.isEmpty else { return nil }
            return PlaceName(name: name, country: country)
        }

        func tripRow(_ value: String) -> TripRow? {
            guard value.count >= 25 else { return nil }
            let startText = String(value.prefix(10))
            let separatorStart = value.index(value.startIndex, offsetBy: 10)
            guard value[separatorStart...].hasPrefix(" to ") else { return nil }
            let endStart = value.index(separatorStart, offsetBy: 4)
            let endEnd = value.index(endStart, offsetBy: 10, limitedBy: value.endIndex)
                ?? value.endIndex
            guard endEnd <= value.endIndex,
                  let start = parseFlatDate(startText),
                  let end = parseFlatDate(String(value[endStart..<endEnd])) else { return nil }
            var remainder = String(value[endEnd...]).trimmingCharacters(in: .whitespacesAndNewlines)
            var transport: String?
            if remainder.hasSuffix(")"), let open = remainder.lastIndex(of: "(") {
                let raw = remainder[remainder.index(after: open)..<remainder.index(before: remainder.endIndex)]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                transport = raw.isEmpty ? nil : raw
                remainder = String(remainder[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let place = placeName(remainder) else { return nil }
            return TripRow(place: place, start: start, end: max(start, end), transport: transport)
        }

        var section = Section.none
        var visitedCountries: [String] = []
        var nextCountries: [String] = []
        var cities: [PlaceName] = []
        var regions: [PlaceName] = []
        var trips: [TripRow] = []

        for rawLine in lines.dropFirst() {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.allSatisfy({ $0 == "-" }) else { continue }
            let header = line.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .uppercased()
            if header.hasPrefix("COUNTRIES I WANT TO VISIT") {
                section = .nextCountries; continue
            }
            if header.hasPrefix("COUNTRIES VISITED") {
                section = .visitedCountries; continue
            }
            if header.hasPrefix("CITIES VISITED") {
                section = .visitedCities; continue
            }
            if header.hasPrefix("REGIONS VISITED") {
                section = .visitedRegions; continue
            }
            if header.hasPrefix("TRIPS") {
                section = .trips; continue
            }
            if header.hasPrefix("GENERATED:") || header.hasPrefix("BEEN - DATA EXPORT") { continue }

            switch section {
            case .visitedCountries: visitedCountries.append(line)
            case .nextCountries: nextCountries.append(line)
            case .visitedCities:
                if let place = placeName(line) { cities.append(place) }
            case .visitedRegions:
                if let place = placeName(line) { regions.append(place) }
            case .trips:
                if let trip = tripRow(line) { trips.append(trip) }
            case .none: continue
            }
        }

        let datedCityKeys = Set(trips.map(\.place.foldedKey))
        var marks: [MarkDTO] = []
        marks.reserveCapacity(visitedCountries.count + nextCountries.count + cities.count
                              + regions.count + trips.count)
        for country in visitedCountries {
            marks.append(MarkDTO(
                row: TravelStatus.visited.rawValue, kind: PlaceKind.country.rawValue,
                name: country, subtitle: nil, countryISO2: country, regionCode: nil,
                continentCode: nil, latitude: nil, longitude: nil, startDate: nil,
                endDate: nil, note: nil
            ))
        }
        for country in nextCountries {
            marks.append(MarkDTO(
                row: TravelStatus.next.rawValue, kind: PlaceKind.country.rawValue,
                name: country, subtitle: nil, countryISO2: country, regionCode: nil,
                continentCode: nil, latitude: nil, longitude: nil, startDate: nil,
                endDate: nil, note: nil
            ))
        }
        for city in cities where !datedCityKeys.contains(city.foldedKey) {
            marks.append(MarkDTO(
                row: TravelStatus.visited.rawValue, kind: PlaceKind.city.rawValue,
                name: city.name, subtitle: nil, countryISO2: city.country, regionCode: nil,
                continentCode: nil, latitude: nil, longitude: nil, startDate: nil,
                endDate: nil, note: nil
            ))
        }
        for region in regions {
            marks.append(MarkDTO(
                row: TravelStatus.visited.rawValue, kind: PlaceKind.region.rawValue,
                name: region.name, subtitle: nil, countryISO2: region.country, regionCode: nil,
                continentCode: nil, latitude: nil, longitude: nil, startDate: nil,
                endDate: nil, note: nil
            ))
        }
        for trip in trips {
            marks.append(MarkDTO(
                row: TravelStatus.visited.rawValue, kind: PlaceKind.city.rawValue,
                name: trip.place.name, subtitle: nil, countryISO2: trip.place.country,
                regionCode: nil, continentCode: nil, latitude: nil, longitude: nil,
                startDate: trip.start, endDate: trip.end, note: trip.transport
            ))
        }
        return marks
    }

    /// Parse an HTML backup: prefer the embedded JSON (lossless), else fall back to the table.
    nonisolated static func parseHTML(_ data: Data) -> BackupFile? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        if let start = text.range(of: "<script type=\"application/json\" id=\"vln-backup\">"),
           let end = text.range(of: "</script>", range: start.upperBound..<text.endIndex) {
            let json = String(text[start.upperBound..<end.lowerBound])
            if let file = decodeJSON(Data(json.utf8)) { return file }
        }
        return nil
    }

    struct LocationResolution: Sendable {
        var marks: [MarkDTO]
        var resolvedCoordinates: Int
        var unresolvedCoordinates: Int
    }

    /// Normalize a flat import before review. Country names become ISO codes and coordinate-less
    /// city/region/country rows inherit their canonical gazetteer id, hierarchy, and coordinates.
    /// Unmatched rows are preserved rather than discarded, so their dates still reach the journal.
    nonisolated static func resolveImportedLocations(_ input: [MarkDTO]) -> LocationResolution {
        Log.measure("import.resolveNames") {
            let gazetteer = GazetteerService.shared
            let geometry = CountryGeometryStore.shared
            var marks: [MarkDTO] = []
            marks.reserveCapacity(input.count)
            var resolved = 0
            var unresolved = 0
            var countryCache: [String: String] = [:]
            var missingCountries = Set<String>()
            var cityCache: [String: GazetteerPlace] = [:]
            var missingCities = Set<String>()
            var nearestCache: [String: GazetteerPlace] = [:]
            var missingNearest = Set<String>()

            func normalizedCountry(_ value: String?) -> String? {
                guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                    return nil
                }
                let key = raw.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                    .lowercased()
                if let cached = countryCache[key] { return cached }
                if missingCountries.contains(key) { return nil }
                if let resolved = normalizedCountryCode(raw, gazetteer: gazetteer) {
                    countryCache[key] = resolved
                    return resolved
                }
                missingCountries.insert(key)
                return nil
            }

            func canonicalPlaceNamed(
                _ name: String, kind: PlaceKind, iso: String
            ) -> GazetteerPlace? {
                let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                    .lowercased()
                let key = "\(kind.rawValue):\(iso):\(folded)"
                if let cached = cityCache[key] { return cached }
                if missingCities.contains(key) { return nil }
                let direct: GazetteerPlace? = switch kind {
                case .city, .custom: gazetteer.cityNamed(name, inCountry: iso)
                case .region:
                    gazetteer.regions(inCountry: iso).first {
                        $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
                    }
                case .country: gazetteer.country(iso2: iso)
                default: nil
                }
                if let direct {
                    cityCache[key] = direct
                    return direct
                }

                // Been and other flat exports often use localized or alternate spellings. Search
                // the bundled alias index, but accept a result only when country and kind leave a
                // single candidate. Ambiguous names stay unmatched and no user row is discarded.
                let aliases: [String: String] = [
                    "city:RS:belgrad": "Belgrade",
                    "region:AT:salzburg": "State of Salzburg",
                    "region:GR:zentralmakedonien": "Central Macedonia",
                    "region:HR:zagreb": "City of Zagreb",
                ]
                let query = aliases[key] ?? name
                let candidates = gazetteer.search(query, limit: 80).filter {
                    $0.kind == kind && $0.countryISO2.map(normalizedISO2(_:)) == iso
                }
                let exact = candidates.filter {
                    $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                        .lowercased() == query.folding(
                            options: [.caseInsensitive, .diacriticInsensitive], locale: nil
                        ).lowercased()
                }
                if let match = exact.count == 1 ? exact[0] : (candidates.count == 1 ? candidates[0] : nil) {
                    cityCache[key] = match
                    return match
                }
                missingCities.insert(key)
                return nil
            }

            func nearestCity(latitude: Double, longitude: Double) -> GazetteerPlace? {
                let key = "\(latitude.bitPattern):\(longitude.bitPattern)"
                if let cached = nearestCache[key] { return cached }
                if missingNearest.contains(key) { return nil }
                if let city = gazetteer.nearestCity(lat: latitude, lon: longitude) {
                    nearestCache[key] = city
                    return city
                }
                missingNearest.insert(key)
                return nil
            }

            for raw in input {
                var dto = raw
                dto.status = TravelStatus(rawValue: dto.status.lowercased())?.rawValue
                    ?? TravelStatus.visited.rawValue
                dto.kind = PlaceKind(rawValue: dto.kind.lowercased())?.rawValue
                    ?? PlaceKind.city.rawValue

                var iso = normalizedCountry(dto.countryISO2)
                if iso == nil, dto.kind == PlaceKind.country.rawValue {
                    iso = gazetteer.countryISO2(forName: dto.name)
                }
                if iso == nil, let latitude = dto.latitude, let longitude = dto.longitude {
                    geometry.loadIfNeeded()
                    iso = geometry.countryISO2Containing(lat: latitude, lon: longitude)
                        .map(normalizedISO2(_:))
                }
                dto.countryISO2 = iso
                dto.continentCode = dto.continentCode
                    ?? iso.flatMap { gazetteer.continentByISO2[$0] }

                let hadCoordinates = dto.latitude != nil && dto.longitude != nil
                if !hadCoordinates, let iso {
                    let kind = PlaceKind(rawValue: dto.kind) ?? .city
                    let place = canonicalPlaceNamed(dto.name, kind: kind, iso: iso)
                    if let place, let latitude = place.latitude, let longitude = place.longitude {
                        dto.latitude = latitude
                        dto.longitude = longitude
                        dto.gazetteerID = place.rawID
                        dto.regionCode = dto.regionCode ?? place.regionCode
                        dto.continentCode = dto.continentCode ?? place.continentCode
                        if dto.subtitle?.isEmpty != false {
                            let region = place.regionCode.flatMap { gazetteer.region(code: $0)?.name }
                            let country = gazetteer.countryName(forISO2: iso)
                            dto.subtitle = [region, country].compactMap { $0 }.joined(separator: ", ")
                        }
                        resolved += 1
                    }
                } else if hadCoordinates, let latitude = dto.latitude, let longitude = dto.longitude {
                    if dto.regionCode == nil,
                       let city = nearestCity(latitude: latitude, longitude: longitude),
                       city.countryISO2.map(normalizedISO2(_:)) == iso {
                        dto.regionCode = city.regionCode
                    }
                    if dto.gazetteerID == nil, dto.kind == PlaceKind.city.rawValue,
                       let iso, let city = canonicalPlaceNamed(dto.name, kind: .city, iso: iso) {
                        dto.gazetteerID = city.rawID
                    }
                }
                if !hadCoordinates,
                   dto.latitude == nil || dto.longitude == nil,
                   dto.kind == PlaceKind.city.rawValue || dto.kind == PlaceKind.custom.rawValue {
                    unresolved += 1
                }
                marks.append(dto)
            }
            Log.imports.info("Flat import location resolution: \(resolved, privacy: .public) resolved, \(unresolved, privacy: .public) unmatched")
            return LocationResolution(marks: marks, resolvedCoordinates: resolved,
                                      unresolvedCoordinates: unresolved)
        }
    }

    nonisolated static func normalizedCountryCode(
        _ value: String?, gazetteer: GazetteerService
    ) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        let upper = value.uppercased()
        if upper.count == 2, gazetteer.country(iso2: upper) != nil { return upper }
        return gazetteer.countryISO2(forName: value)
    }

    // MARK: Import

    /// Insert marks (skipping duplicates by kind:gazetteerID:status). Returns count added. Does not save.
    @discardableResult
    static func insertMarks(_ dtos: [MarkDTO], context: ModelContext, profile: Profile?, existing: Set<String>) -> Int {
        var seen = existing
        var added = 0
        for dto in dtos where !seen.contains(dto.dedupeKey) {
            let mark = dto.makeMark()
            mark.profile = profile
            context.insert(mark)
            seen.insert(dto.dedupeKey)
            added += 1
        }
        if added > 0 { context.saveLogging() }
        return added
    }

    /// The dedupe-key set for the current marks (matches `MarkDTO.dedupeKey`), for `insertMarks`.
    static func existingKeys(_ marks: [PlaceMark]) -> Set<String> {
        Set(marks.map { "\($0.kindRaw):\($0.gazetteerID ?? $0.name):\($0.statusRaw)" })
    }

    /// A place restore can reuse a content-equivalent row with a different UUID. Resolve only
    /// unambiguous matches in the incoming sidecar; never edit existing places, guess among
    /// duplicate rows, or discard unresolved membership while iCloud is still delivering places.
    static func resolvedTripMembership(_ trips: [SavedTrip], source: [MarkDTO],
                                       existing: [PlaceMark]) -> [SavedTrip] {
        let local = existing.map(MarkDTO.init)
        let byID = Dictionary(grouping: local, by: \.id)
        let byContent = Dictionary(grouping: local, by: MarkContentKey.init)
        let sourceCounts = source.reduce(into: [UUID: Int]()) { $0[$1.id, default: 0] += 1 }
        var replacements: [UUID: UUID] = [:]
        for row in source {
            guard sourceCounts[row.id] == 1 else { continue }
            let key = MarkContentKey(row)
            if byID[row.id]?.contains(where: { MarkContentKey($0) == key }) == true { continue }
            guard let matches = byContent[key], matches.count == 1, let match = matches.first else { continue }
            replacements[row.id] = match.id
        }
        return trips.map { original in
            var trip = original
            trip.stopIDs = original.stopIDs.map { replacements[$0] ?? $0 }
            trip.excludedStopIDs = original.excludedStopIDs?.map { replacements[$0] ?? $0 }
            return trip
        }
    }

    /// Restore the profile (home) and app settings from a lossless backup (JSON / HTML). Shared by
    /// the Manage Data importer and the "open a backup file" import flow.
    @MainActor
    static func apply(_ file: BackupFile, appState: AppState, profile: Profile?, context: ModelContext) throws {
        try Log.measure("backup.apply") { try applyImpl(file, appState: appState, profile: profile, context: context) }
    }

    @MainActor
    private static func applyImpl(_ file: BackupFile, appState: AppState, profile: Profile?, context: ModelContext) throws {
        if let incoming = file.personalRecords {
            // Keep portability writes independent of the caller's pending mark edits.
            let personalContext = ModelContext(context.container)
            let existing = TravelPersonalization.winners(try personalContext.fetch(
                FetchDescriptor<SyncedConfigurationRecord>(predicate: #Predicate { $0.key.starts(with: "personal.") })))
            let routeRecords = incoming.filter { $0.key.hasPrefix(ImportedRouteStore.prefix) }.map {
                ImportedRouteRecord(id: $0.id, key: $0.key, payload: $0.payload, updatedAt: $0.updatedAt, deleted: $0.payload == nil)
            }
            let completeRouteIDs = Set(ImportedRouteStore.load(routeRecords, prepareGeometry: false).filter { $0.document != nil }.map(\.id))
            for value in incoming where value.key.hasPrefix(TravelPersonalization.prefix) && existing[value.key] == nil {
                if value.key.hasPrefix(ImportedRouteStore.prefix), value.payload != nil {
                    let id = String(value.key.dropFirst(ImportedRouteStore.prefix.count).prefix(64))
                    guard completeRouteIDs.contains(id) else { continue }
                }
                // Fill-only, so a backup cannot overwrite a current rating, goal or deletion.
                if let data = value.payload, data.count > 64_000 { continue }
                personalContext.insert(SyncedConfigurationRecord(id: value.id, key: value.key,
                    payload: value.payload, updatedAt: value.updatedAt))
            }
            // Persist these even when the backup contains no profile or settings.
            if personalContext.hasChanges { try personalContext.save() }
        }
        if let trips = file.trips, !trips.isEmpty {
            let existing = try context.fetch(FetchDescriptor<PlaceMark>())
            try SavedTripStore.shared.merge(resolvedTripMembership(trips, source: file.marks, existing: existing))
        }
        if let photoLibrary = file.photoLibrary { PhotoLibraryUserStore.shared.merge(photoLibrary) }
        if let maplight = file.maplight, let profile {
            appState.maplightGenerationID = maplight.generationID
            appState.maplightRadius = maplight.radius
            MaplightRepository.restore(maplight, context: context, profileID: profile.id)
        }
        if let p = file.profile, let prof = profile {
            if prof.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let n = p.displayName, !n.isEmpty { prof.displayName = n }
            if prof.homeName?.isEmpty != false { prof.homeName = p.homeName }
            if prof.homeSubtitle?.isEmpty != false { prof.homeSubtitle = p.homeSubtitle }
            if prof.homeCountryISO2?.isEmpty != false { prof.homeCountryISO2 = p.homeCountryISO2 }
            if prof.homeRegionCode?.isEmpty != false { prof.homeRegionCode = p.homeRegionCode }
            if prof.homeLatitude == nil { prof.homeLatitude = p.homeLatitude }
            if prof.homeLongitude == nil { prof.homeLongitude = p.homeLongitude }
            // Fill-only media restore. Existing local choices always win, and malformed or
            // unexpectedly huge payloads are ignored instead of being written to CloudKit.
            if prof.avatarData == nil, let data = p.avatarData,
               data.count <= ProfileMediaKind.avatar.maximumBytes, UIImage(data: data) != nil {
                prof.avatarData = data
            }
            if prof.bannerData == nil, let data = p.bannerData,
               data.count <= ProfileMediaKind.banner.maximumBytes, UIImage(data: data) != nil {
                prof.bannerData = data
            }
            if let incoming = p.additionalHomes {
                do {
                    let local = try prof.decodedAdditionalHomes()
                    try prof.replaceAdditionalHomes(ProfileHomeCollection.merged(
                        local: local, incoming: incoming))
                } catch {
                    // Existing undecodable bytes are evidence, not an empty collection. Preserve
                    // them and skip this optional part of restore.
                    Log.data.error("Additional homes restore skipped to preserve an unreadable local sidecar")
                }
            } else if prof.additionalHomesData == nil, let raw = p.additionalHomesData,
                      (try? ProfileHomeCollection.decode(raw)) != nil {
                // Restore the exact valid sidecar when no structured representation was present.
                prof.additionalHomesData = raw
            }
            // A backup may opt sharing out, but must not silently enable it on a profile that has
            // since chosen a value. Only initialize the legacy/default false state to false.
            if p.shareHomeWithFriends == false { prof.shareHomeWithFriends = false }
            context.saveLogging()
        }
        guard let s = file.settings else { return }
        if let h = s.visitedColor, let c = Color(hexRGBA: h) { appState.visitedColor = c }
        if let h = s.livedColor, let c = Color(hexRGBA: h) { appState.livedColor = c }
        if let h = s.nextColor, let c = Color(hexRGBA: h) { appState.nextColor = c }
        if let r = s.countMode, let m = CountMode(rawValue: r) {
            appState.countMode = m
            if s.countryCountOverrides == nil {
                appState.countryCountOverrides = WorldCount.legacyOverrides(mode: m)
            }
        }
        if let values = s.countryCountOverrides {
            appState.countryCountOverrides = values.filter {
                WorldCount.optionalEntityByID[$0.key] != nil
            }
        }
        if let r = s.themeMode, let m = ThemeMode(rawValue: r) { appState.themeMode = m }
        if let r = s.mapLabelMode, let m = MapLabelMode(rawValue: r) { appState.mapLabelMode = m }
        if let r = s.mapFlagPresentation, let value = MapFlagPresentation(rawValue: r) {
            appState.mapFlagPresentation = value
        }
        if let value = s.hideUnmarkedFlags { appState.hideUnmarkedFlags = value }
        if let value = s.hideStatusOnBoundaryFlags { appState.hideStatusOnBoundaryFlags = value }
        if let value = s.timeZoneStandardColors { appState.timeZoneStandardColors = value }
        if let r = s.atlasGranularity, let m = AtlasGranularity(rawValue: r) { appState.atlasGranularity = m }
        if let r = s.language, let m = AppLanguage(rawValue: r) { appState.language = m }
        appState.globeAutoRotate = false
        if let value = s.showAtlasLensSelector { appState.showAtlasLensSelector = value }
        if let value = s.countryFlagMaximumDistance {
            appState.countryFlagMaximumDistance = AtlasFlagVisibilityPolicy.clamped(value)
        }
        if let value = s.regionFlagMaximumDistance {
            appState.regionFlagMaximumDistance = AtlasFlagVisibilityPolicy.clamped(value)
        }
        if let b = s.statesWorldwide { appState.statesWorldwide = b }
        if let a = s.statesContinents { appState.statesContinents = Set(a) }
        if let a = s.statesCountries { appState.statesCountries = Set(a) }
        if let t = s.transcontinentalChoices { appState.transcontinentalChoices = t }
        if let value = s.shareMaplightTotalsWithFriends {
            appState.shareMaplightTotalsWithFriends = value
        }
    }

    // MARK: Temp files for sharing

    static func writeTemp(_ data: Data, fileName: String) -> URL {
        let url = TemporaryFileStore.makeURL(fileName: fileName)
        try? data.write(to: url, options: .atomic)
        return url
    }

    // MARK: CSV helpers

    /// Split into logical lines, respecting quoted newlines.
    private nonisolated static func splitCSVLines(_ text: String) -> [String] {
        var lines: [String] = []; var cur = ""; var inQuotes = false
        for ch in text {
            if ch == "\"" { inQuotes.toggle(); cur.append(ch) }
            else if (ch == "\n" || ch == "\r") && !inQuotes {
                if !cur.isEmpty { lines.append(cur); cur = "" }
            } else { cur.append(ch) }
        }
        if !cur.isEmpty { lines.append(cur) }
        return lines
    }
    private nonisolated static func parseCSVRow(_ line: String) -> [String] {
        var fields: [String] = []; var cur = ""; var inQuotes = false
        var i = line.startIndex
        while i < line.endIndex {
            let ch = line[i]
            if ch == "\"" {
                let next = line.index(after: i)
                if inQuotes && next < line.endIndex && line[next] == "\"" { cur.append("\""); i = next }
                else { inQuotes.toggle() }
            } else if ch == "," && !inQuotes { fields.append(cur); cur = "" }
            else { cur.append(ch) }
            i = line.index(after: i)
        }
        fields.append(cur)
        return fields
    }

    /// The shared CSV/XLSX column header → a flat MarkDTO (used by every flat parser).
    nonisolated static func rowsToMarkDTOs(_ rows: [[String]]) -> [MarkDTO] {
        guard rows.count > 1 else { return [] }
        let head = rows[0].map {
            $0.replacingOccurrences(of: "\u{feff}", with: "")
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: "_", with: "")
                .lowercased()
        }
        func idx(_ names: String...) -> Int? {
            names.compactMap { name in
                head.firstIndex(of: name.replacingOccurrences(of: "_", with: "").lowercased())
            }.first
        }
        let ci = (
            status: idx("status", "lens"), kind: idx("kind", "type"),
            name: idx("name", "city", "place", "location"), subtitle: idx("subtitle", "address"),
            iso: idx("countryiso2", "countrycode", "iso2", "country"),
            region: idx("regioncode", "statecode"), cont: idx("continentcode"),
            lat: idx("latitude", "lat"), lon: idx("longitude", "lon", "lng"),
            start: idx("startdate", "arrival", "arrived", "from"),
            end: idx("enddate", "departure", "departed", "to"), note: idx("note", "notes"))
        var out: [MarkDTO] = []
        for f in rows.dropFirst() {
            func g(_ i: Int?) -> String? {
                guard let i, i < f.count else { return nil }
                let value = f[i].trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
            guard let name = g(ci.name) else { continue }
            let kind = (g(ci.kind) ?? PlaceKind.city.rawValue).lowercased()
            let status = (g(ci.status) ?? TravelStatus.visited.rawValue).lowercased()
            out.append(MarkDTO(row: status, kind: kind, name: name, subtitle: g(ci.subtitle),
                               countryISO2: g(ci.iso), regionCode: g(ci.region), continentCode: g(ci.cont),
                               latitude: g(ci.lat).flatMap(Double.init), longitude: g(ci.lon).flatMap(Double.init),
                               startDate: g(ci.start).flatMap(parseFlatDate),
                               endDate: g(ci.end).flatMap(parseFlatDate), note: g(ci.note)))
        }
        return out
    }

    private nonisolated static func parseFlatDate(_ value: String) -> Date? {
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: value) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        for format in ["yyyy-MM-dd", "MM/dd/yyyy", "M/d/yyyy", "dd.MM.yyyy", "d.M.yyyy", "dd/MM/yyyy"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        // Native Excel date cells are stored in the worksheet as a day serial, even when Excel
        // displays them as a normal date. Its practical epoch is 1899-12-30 (which accounts for
        // Excel's historical 1900 leap-year bug). Build the result in the user's time zone so a
        // date-only visit does not appear as the previous day west of UTC.
        if let serial = Double(value), serial >= 1, serial < 2_958_466 {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            guard let epoch = calendar.date(from: DateComponents(year: 1899, month: 12, day: 30)) else {
                return nil
            }
            let wholeDays = Int(serial.rounded(.down))
            let seconds = (serial - Double(wholeDays)) * 86_400
            return calendar.date(byAdding: .day, value: wholeDays, to: epoch)?
                .addingTimeInterval(seconds)
        }
        return nil
    }

    fileprivate static func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    fileprivate static func columnLetter(_ index: Int) -> String {
        var n = index, s = ""
        repeat { s = String(UnicodeScalar(65 + n % 26)!) + s; n = n / 26 - 1 } while n >= 0
        return s
    }
}

#if canImport(ZIPFoundation)
import ZIPFoundation

extension BackupService {
    /// A minimal .xlsx (one sheet, inline strings) zipped with ZIPFoundation.
    static func exportXLSX(marks: [PlaceMark]) -> Data {
        Log.measure("backup.export.xlsx") { exportXLSXImpl(marks: marks) }
    }

    private static func exportXLSXImpl(marks: [PlaceMark]) -> Data {
        let iso = ISO8601DateFormatter()
        var rows: [[String]] = [MarkDTO.columns]
        for m in marks { rows.append(MarkDTO(m).row(iso)) }

        var sheet = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
        sheet += #"<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>"#
        for (r, cells) in rows.enumerated() {
            sheet += "<row r=\"\(r + 1)\">"
            for (c, value) in cells.enumerated() {
                let ref = "\(columnLetter(c))\(r + 1)"
                sheet += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(xmlEscape(value))</t></is></c>"
            }
            sheet += "</row>"
        }
        sheet += "</sheetData></worksheet>"

        let files: [(String, String)] = [
            ("[Content_Types].xml", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>"#),
            ("_rels/.rels", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>"#),
            ("xl/workbook.xml", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Places" sheetId="1" r:id="rId1"/></sheets></workbook>"#),
            ("xl/_rels/workbook.xml.rels", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>"#),
            ("xl/worksheets/sheet1.xml", sheet),
        ]
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".xlsx")
        guard let archive = Archive(url: tmp, accessMode: .create) else { return Data() }
        for (name, xml) in files {
            let d = Data(xml.utf8)
            try? archive.addEntry(with: name, type: .file, uncompressedSize: Int64(d.count),
                                  compressionMethod: .deflate) { position, size in
                let start = Int(position)
                return d.subdata(in: start ..< min(start + size, d.count))
            }
        }
        let out = (try? Data(contentsOf: tmp)) ?? Data()
        try? FileManager.default.removeItem(at: tmp)
        return out
    }

    /// Parse an .xlsx (ours or one Excel produced) into flat mark rows.
    /// `nonisolated` so the import's detached parse actually runs off the main actor.
    nonisolated static func parseXLSX(_ url: URL) -> [MarkDTO] {
        guard let archive = Archive(url: url, accessMode: .read) else { return [] }
        func read(_ name: String) -> Data? {
            guard let entry = archive[name] else { return nil }
            var out = Data()
            _ = try? archive.extract(entry) { out.append($0) }
            return out
        }
        let shared: [String] = read("xl/sharedStrings.xml").map { XLSXSheetParser.sharedStrings($0) } ?? []
        guard let sheetData = read("xl/worksheets/sheet1.xml") else { return [] }
        let rows = XLSXSheetParser.rows(sheetData, shared: shared)
        return rowsToMarkDTOs(rows)
    }
}

/// A tiny XMLParser that reads an xlsx worksheet into a grid of strings, resolving shared strings.
nonisolated private final class XLSXSheetParser: NSObject, XMLParserDelegate {
    static func sharedStrings(_ data: Data) -> [String] {
        let p = XLSXSheetParser(mode: .shared)
        let parser = XMLParser(data: data); parser.delegate = p; parser.parse()
        return p.shared
    }
    static func rows(_ data: Data, shared: [String]) -> [[String]] {
        let p = XLSXSheetParser(mode: .sheet); p.shared = shared
        let parser = XMLParser(data: data); parser.delegate = p; parser.parse()
        return p.grid
    }

    private enum Mode { case shared, sheet }
    private let mode: Mode
    private init(mode: Mode) { self.mode = mode }

    var shared: [String] = []
    var grid: [[String]] = []

    // shared-strings state
    private var inSI = false
    private var siText = ""
    // sheet state
    private var rowCells: [(col: Int, value: String)] = []
    private var cellType = ""        // "s", "inlineStr", "str", or "" (number)
    private var cellRef = ""
    private var capturing = false    // inside <v> or <t>
    private var cellText = ""

    func parser(_ parser: XMLParser, didStartElement el: String, namespaceURI: String?,
                qualifiedName: String?, attributes attrs: [String: String]) {
        switch mode {
        case .shared:
            if el == "si" { inSI = true; siText = "" }
            if el == "t" { capturing = true; cellText = "" }
        case .sheet:
            if el == "row" { rowCells = [] }
            if el == "c" { cellType = attrs["t"] ?? ""; cellRef = attrs["r"] ?? ""; cellText = "" }
            if el == "v" || el == "t" { capturing = true }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capturing { cellText += string }
        if mode == .shared && inSI && capturing { siText += string }
    }

    func parser(_ parser: XMLParser, didEndElement el: String, namespaceURI: String?, qualifiedName: String?) {
        switch mode {
        case .shared:
            if el == "t" { capturing = false }
            if el == "si" { shared.append(siText); inSI = false }
        case .sheet:
            if el == "v" || el == "t" { capturing = false }
            if el == "c" {
                let value: String
                if cellType == "s", let i = Int(cellText.trimmingCharacters(in: .whitespacesAndNewlines)), i < shared.count {
                    value = shared[i]
                } else { value = cellText }
                rowCells.append((column(of: cellRef), value))
            }
            if el == "row" {
                guard let maxCol = rowCells.map(\.col).max() else { grid.append([]); return }
                var line = Array(repeating: "", count: maxCol + 1)
                for c in rowCells where c.col >= 0 { line[c.col] = c.value }
                grid.append(line)
            }
        }
    }

    /// "B3" -> 1 (0-based column index).
    private func column(of ref: String) -> Int {
        let letters = ref.prefix { $0.isLetter }
        guard !letters.isEmpty else { return -1 }
        var n = 0
        for ch in letters.uppercased().unicodeScalars { n = n * 26 + (Int(ch.value) - 64) }
        return n - 1
    }
}
#endif
