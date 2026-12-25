//
//  QualityOfLife.swift
//  Mapsake
//
//  Read-only projections and fail-closed mutation plans used by the 1.11.12 data tools. None of
//  these types add fields to SwiftData or CloudKit. Existing records remain the source of truth.
//

import Foundation
import SwiftData
import OSLog

struct PlaceProvenanceSummary: Identifiable, Equatable {
    let id: String
    let name: String
    let kind: PlaceKind
    let status: TravelStatus
    let sources: Set<EntrySource>
    let sourceNames: Set<String>
    let recordCount: Int
    let visitCount: Int

    var hasMultipleSources: Bool { sources.count > 1 }
}

@MainActor
enum PlaceProvenanceProjection {
    /// One display summary per logical place and lens. Dates are deliberately excluded from the
    /// grouping key so repeat visits contribute provenance without ever being collapsed in storage.
    static func summaries(
        _ marks: [PlaceMark], importBatches: [PhotoImportBatch] = []
    ) -> [PlaceProvenanceSummary] {
        var importedNameByMarkID: [UUID: String] = [:]
        for batch in importBatches {
            let prefix = "Imported from "
            let name = batch.note?.hasPrefix(prefix) == true
                ? String(batch.note!.dropFirst(prefix.count)) : String(localized: "Imported file")
            for id in batch.createdMarkIDs { importedNameByMarkID[id] = name }
        }
        let groups = Dictionary(grouping: marks) { mark in
            "\(CanonicalPlaceResolver.placeIdentity(mark, includeDates: false))|\(mark.statusRaw)"
        }
        return groups.compactMap { key, rows -> PlaceProvenanceSummary? in
            guard let first = rows.sorted(by: stablePreference).first else { return nil }
            return PlaceProvenanceSummary(
                id: key, name: first.name, kind: first.kind, status: first.status,
                sources: Set(rows.map(\.source)),
                sourceNames: Set(rows.map { row in
                    if let detailed = importedNameByMarkID[row.id] { return detailed }
                    switch row.source {
                    case .manual: return String(localized: "Manual")
                    case .photo: return String(localized: "Photos")
                    case .imported: return String(localized: "Imported file")
                    case .tracked: return String(localized: "Movement")
                    case .calendar: return String(localized: "Calendar")
                    }
                }),
                recordCount: rows.count,
                visitCount: Set(rows.compactMap { row -> String? in
                    guard let date = row.startDate else { return nil }
                    return String(Int(date.timeIntervalSince1970 / 86_400))
                }).count)
        }.sorted {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    private static func stablePreference(_ lhs: PlaceMark, _ rhs: PlaceMark) -> Bool {
        if (lhs.source == .manual) != (rhs.source == .manual) { return lhs.source == .manual }
        if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}

enum BulkPlaceEdit {
    enum TripMembershipChange: Hashable, Sendable {
        case unchanged
        case addToTrip(UUID)
        case removeFromTrip(UUID)
    }

    struct Changes: Equatable, Sendable {
        var status: TravelStatus?
        var startDate: Date?
        var endDate: Date?
        var replacesDates: Bool
        var tripMembership: TripMembershipChange

        init(
            status: TravelStatus? = nil, startDate: Date? = nil, endDate: Date? = nil,
            replacesDates: Bool? = nil,
            tripMembership: TripMembershipChange = .unchanged
        ) {
            self.status = status
            self.startDate = startDate
            self.endDate = endDate
            self.replacesDates = replacesDates ?? (startDate != nil || endDate != nil)
            self.tripMembership = tripMembership
        }
    }

    struct Plan: Identifiable, Equatable, Sendable {
        let id: UUID
        let createdAt: Date
        let before: [BackupService.MarkDTO]
        let after: [BackupService.MarkDTO]
        let tripsBefore: [SavedTrip]
        let tripsAfter: [SavedTrip]
        let changes: Changes
    }

    enum PlanError: LocalizedError, Equatable {
        case emptySelection
        case noChanges
        case changedSinceReview
        case tripWouldBeEmpty

        var errorDescription: String? {
            switch self {
            case .emptySelection: String(localized: "Select at least one saved place.")
            case .noChanges: String(localized: "Choose a change before reviewing.")
            case .changedSinceReview:
                String(localized: "Your places changed after this review. Nothing was changed. Review the bulk edit again.")
            case .tripWouldBeEmpty:
                String(localized: "Removing every place would erase the trip. Delete the trip separately if that is what you want.")
            }
        }
    }

    nonisolated static func preview(
        rows: [BackupService.MarkDTO], selectedIDs: Set<UUID>, changes: Changes,
        trips: [SavedTrip] = [],
        now: Date = .now
    ) throws -> Plan {
        guard !selectedIDs.isEmpty else { throw PlanError.emptySelection }
        guard changes.status != nil || changes.replacesDates
                || changes.tripMembership != .unchanged else { throw PlanError.noChanges }
        let before = rows.filter { selectedIDs.contains($0.id) }
            .sorted { $0.id.uuidString < $1.id.uuidString }
        guard before.count == selectedIDs.count else { throw PlanError.changedSinceReview }
        let after = before.map { row -> BackupService.MarkDTO in
            var result = row
            if let status = changes.status { result.status = status.rawValue }
            if changes.replacesDates {
                result.startDate = changes.startDate
                result.endDate = changes.startDate.map { max($0, changes.endDate ?? $0) }
                result.usesVisitDates = result.startDate != nil
                result.dayCountOverride = nil
                if row.source == "manual", (row.photoCount ?? 0) == 0, let start = row.startDate,
                   let evidence = row.presenceDays, VisitDuration.isLegacyStay(
                    from: start, through: row.endDate, evidence: evidence) {
                    result.presenceDays = nil
                }
            }
            if result.status != row.status || result.startDate != row.startDate
                || result.endDate != row.endDate || result.usesVisitDates != row.usesVisitDates
                || result.dayCountOverride != row.dayCountOverride || result.presenceDays != row.presenceDays {
                result.updatedAt = now
            }
            return result
        }
        var tripsAfter = trips
        switch changes.tripMembership {
        case .unchanged: break
        case .addToTrip(let tripID):
            guard let index = tripsAfter.firstIndex(where: { $0.id == tripID }) else {
                throw PlanError.changedSinceReview
            }
            let original = tripsAfter[index]
            let existing = Set(tripsAfter[index].stopIDs)
            tripsAfter[index].stopIDs.append(contentsOf: selectedIDs
                .subtracting(existing).sorted { $0.uuidString < $1.uuidString })
            tripsAfter[index].excludedStopIDs = tripsAfter[index].excludedStopIDs?
                .filter { !selectedIDs.contains($0) }
            if tripsAfter[index].excludedStopIDs?.isEmpty == true {
                tripsAfter[index].excludedStopIDs = nil
            }
            if tripsAfter[index] != original { tripsAfter[index].updatedAt = now }
        case .removeFromTrip(let tripID):
            guard let index = tripsAfter.firstIndex(where: { $0.id == tripID }) else {
                throw PlanError.changedSinceReview
            }
            let original = tripsAfter[index]
            tripsAfter[index].stopIDs.removeAll(where: selectedIDs.contains)
            tripsAfter[index].excludedStopIDs = tripsAfter[index].excludedStopIDs?
                .filter { !selectedIDs.contains($0) }
            if tripsAfter[index].excludedStopIDs?.isEmpty == true {
                tripsAfter[index].excludedStopIDs = nil
            }
            guard !tripsAfter[index].stopIDs.isEmpty else { throw PlanError.tripWouldBeEmpty }
            if tripsAfter[index] != original { tripsAfter[index].updatedAt = now }
        }
        guard before != after || trips != tripsAfter else { throw PlanError.noChanges }
        return Plan(
            id: UUID(), createdAt: now, before: before, after: after,
            tripsBefore: trips, tripsAfter: tripsAfter, changes: changes)
    }

    nonisolated static func validate(
        _ plan: Plan, currentRows: [BackupService.MarkDTO], currentTrips: [SavedTrip]? = nil
    ) throws {
        guard Set(currentRows.map(\.id)).count == currentRows.count else {
            throw PlanError.changedSinceReview
        }
        let current = Dictionary(uniqueKeysWithValues: currentRows.map { ($0.id, $0) })
        guard plan.before.allSatisfy({ expected in
            current[expected.id]?.isStorageEquivalent(to: expected) == true
        }), currentTrips.map({ $0 == plan.tripsBefore }) ?? true else {
            throw PlanError.changedSinceReview
        }
    }

    @MainActor
    static func apply(_ plan: Plan, marks: [PlaceMark], context: ModelContext) throws {
        try validate(
            plan, currentRows: marks.map(BackupService.MarkDTO.init),
            currentTrips: SavedTripStore.shared.trips)
        let byID = Dictionary(uniqueKeysWithValues: marks.map { ($0.id, $0) })
        do {
            for dto in plan.after {
                guard let mark = byID[dto.id] else { throw PlanError.changedSinceReview }
                var changed = false
                if let status = plan.changes.status, mark.statusRaw != status.rawValue {
                    mark.statusRaw = status.rawValue
                    changed = true
                }
                if plan.changes.replacesDates,
                   mark.startDate != dto.startDate || mark.endDate != dto.endDate
                    || mark.usesVisitDates != dto.usesVisitDates || mark.dayCountOverride != dto.dayCountOverride
                    || mark.presenceDays != (dto.presenceDays ?? []) {
                    mark.startDate = dto.startDate
                    mark.endDate = dto.endDate
                    mark.usesVisitDates = dto.usesVisitDates
                    mark.dayCountOverride = dto.dayCountOverride
                    mark.presenceDays = dto.presenceDays ?? []
                    changed = true
                }
                if changed { mark.updatedAt = dto.updatedAt }
            }
            if plan.tripsBefore != plan.tripsAfter {
                try SavedTripStore.shared.replaceAllForChangeHistory(plan.tripsAfter)
            }
            #if !os(tvOS) && !APPCLIP
            RemoteAIProvenance.record(before: plan.before,
                after: plan.after.compactMap { byID[$0.id] }, contribution: nil, context: context)
            #endif
            try context.save()
            TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
                id: plan.id, date: plan.createdAt,
                title: String(localized: "Bulk edited \(plan.after.count) places"),
                before: plan.before, after: plan.after,
                tripsBefore: plan.tripsBefore, tripsAfter: plan.tripsAfter))
            Log.marks.info("Bulk edit committed for \(plan.after.count, privacy: .public) exact rows")
        } catch {
            context.rollback()
            if plan.tripsBefore != plan.tripsAfter {
                SavedTripStore.shared.restoreAfterFailedDuplicateRepair(plan.tripsBefore)
            }
            Log.marks.error("Bulk edit failed without partial changes: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    @MainActor
    static func apply(_ dto: BackupService.MarkDTO, to mark: PlaceMark) {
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
}

enum TravelChangeHistory {
    struct Entry: Codable, Identifiable, Equatable, Sendable {
        let id: UUID
        let date: Date
        let title: String
        let before: [BackupService.MarkDTO]
        let after: [BackupService.MarkDTO]
        let tripsBefore: [SavedTrip]
        let tripsAfter: [SavedTrip]
        var importBatchIDsBefore: [UUID]? = nil
        var importBatchIDsAfter: [UUID]? = nil
        var blacklistBefore: [String: String]? = nil
        var blacklistAfter: [String: String]? = nil
        var personalization: PersonalizationUndo? = nil
        var stamps: StampBulkUndo? = nil
    }

    nonisolated static func bounded(_ entries: [Entry], limit: Int = 50) -> [Entry] {
        guard limit > 0 else { return [] }
        return Array(entries.sorted {
            $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date
        }.prefix(limit))
    }
}

@MainActor
@Observable
final class TravelChangeHistoryStore {
    nonisolated deinit {}
    static let shared = TravelChangeHistoryStore()
    static let maximumEncodedBytes = 12 * 1_024 * 1_024

    private(set) var entries: [TravelChangeHistory.Entry] = []
    private(set) var recentEntry: TravelChangeHistory.Entry?
    private var feedbackEntryID: UUID?
    private let fileURL: URL

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = (try? FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
            let directory = base.appendingPathComponent("Mapsake", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            self.fileURL = directory.appendingPathComponent("change-history.json")
        }
        if let data = try? Data(contentsOf: self.fileURL),
           let decoded = try? JSONDecoder().decode([TravelChangeHistory.Entry].self, from: data) {
            entries = TravelChangeHistory.bounded(decoded)
        }
    }

    func record(_ entry: TravelChangeHistory.Entry) {
        var candidate = TravelChangeHistory.bounded(
            [entry] + entries.filter { $0.id != entry.id })
        while candidate.count > 1,
              ((try? JSONEncoder().encode(candidate).count) ?? Int.max)
                > Self.maximumEncodedBytes {
            candidate.removeLast()
        }
        guard let data = try? JSONEncoder().encode(candidate),
              data.count <= Self.maximumEncodedBytes else {
            Log.data.error("Change history entry exceeded its local size budget and was not recorded")
            return
        }
        guard persist(data) else { return }
        entries = candidate
        recentEntry = entry
    }

    /// One action may be observed by several windows and presented navigation hosts.
    func claimFeedback(for id: UUID) -> Bool {
        guard recentEntry?.id == id, feedbackEntryID != id else { return false }
        feedbackEntryID = id
        return true
    }

    func dismissRecent(_ id: UUID) {
        if recentEntry?.id == id { recentEntry = nil }
    }

    func reset() {
        guard let data = try? JSONEncoder().encode([TravelChangeHistory.Entry]()), persist(data) else { return }
        entries = []; recentEntry = nil; feedbackEntryID = nil
    }

    func undo(
        _ entry: TravelChangeHistory.Entry, marks: [PlaceMark], profile: Profile? = nil,
        context: ModelContext
    ) throws {
        if let change = entry.stamps {
            try BulkStampEdit.undo(change, container: context.container)
            entries.removeAll { $0.id == entry.id }
            if recentEntry?.id == entry.id { recentEntry = nil }
            persist()
            return
        }
        if let change = entry.personalization {
            try TravelPersonalization.write(
                change.before, key: change.key, container: context.container,
                expected: change.after, recordHistory: false
            ) { transaction in
                // A reschedule edits existing Next rows in the same save as the itinerary.
                // Refuse the whole undo if any of them has since changed or been completed.
                guard !entry.after.isEmpty else { return }
                let ids = entry.after.map(\.id)
                let rows = try transaction.fetch(FetchDescriptor<PlaceMark>(
                    predicate: #Predicate { ids.contains($0.id) }))
                let byID = Dictionary(grouping: rows, by: \.id)
                guard entry.before.map(\.id) == ids, Set(ids).count == ids.count else {
                    throw BulkPlaceEdit.PlanError.changedSinceReview
                }
                for (before, after) in zip(entry.before, entry.after) {
                    guard let matches = byID[after.id], matches.count == 1, let mark = matches.first,
                          mark.status == .next, BackupService.MarkDTO(mark).isStorageEquivalent(to: after)
                    else { throw BulkPlaceEdit.PlanError.changedSinceReview }
                    BulkPlaceEdit.apply(before, to: mark)
                }
                #if !os(tvOS) && !APPCLIP
                RemoteAIProvenance.record(before: entry.after, after: rows, contribution: nil, context: transaction)
                #endif
            }
            entries.removeAll { $0.id == entry.id }
            if recentEntry?.id == entry.id { recentEntry = nil }
            persist()
            return
        }
        guard Set(marks.map(\.id)).count == marks.count,
              Set(entry.before.map(\.id)).count == entry.before.count,
              Set(entry.after.map(\.id)).count == entry.after.count else {
            throw BulkPlaceEdit.PlanError.changedSinceReview
        }
        let currentByID = Dictionary(uniqueKeysWithValues: marks.map { ($0.id, $0) })
        let beforeByID = Dictionary(uniqueKeysWithValues: entry.before.map { ($0.id, $0) })
        let afterByID = Dictionary(uniqueKeysWithValues: entry.after.map { ($0.id, $0) })
        let batches = try context.fetch(FetchDescriptor<PhotoImportBatch>())
        guard Set(batches.map(\.id)).count == batches.count else {
            throw BulkPlaceEdit.PlanError.changedSinceReview
        }
        let batchByID = Dictionary(uniqueKeysWithValues: batches.map { ($0.id, $0) })
        let expectedBatchIDs = Set(entry.importBatchIDsAfter ?? [])
        #if !os(tvOS) && !APPCLIP
        let blacklistMatches = entry.blacklistAfter.map { RecordSettings.blacklist == $0 } ?? true
        #else
        let blacklistMatches = true
        #endif
        guard entry.after.allSatisfy({ expected in
            currentByID[expected.id].map(BackupService.MarkDTO.init)?
                .isStorageEquivalent(to: expected) == true
        }), entry.before.filter({ afterByID[$0.id] == nil }).allSatisfy({ currentByID[$0.id] == nil }),
              SavedTripStore.shared.trips == entry.tripsAfter,
              expectedBatchIDs.allSatisfy({ batchByID[$0] != nil }), blacklistMatches else {
            throw BulkPlaceEdit.PlanError.changedSinceReview
        }
        do {
            for removed in entry.after where beforeByID[removed.id] == nil {
                if let mark = currentByID[removed.id] { context.delete(mark) }
            }
            let beforeBatchIDs = Set(entry.importBatchIDsBefore ?? [])
            for id in expectedBatchIDs.subtracting(beforeBatchIDs) {
                if let batch = batchByID[id] { context.delete(batch) }
            }
            for dto in entry.before {
                if let mark = currentByID[dto.id] {
                    if !BackupService.MarkDTO(mark).isStorageEquivalent(to: dto) {
                        BulkPlaceEdit.apply(dto, to: mark)
                    }
                } else {
                    let restored = dto.makeMark()
                    restored.profile = profile
                    context.insert(restored)
                }
            }
            #if !os(tvOS) && !APPCLIP
            // Refresh proof only for existing rows whose verified values were reversed.
            // Deleted rows restored verbatim retain their original proof or lack of proof.
            let reversed = entry.after.filter { beforeByID[$0.id] != nil }
            RemoteAIProvenance.record(before: reversed,
                after: reversed.compactMap { currentByID[$0.id] }, contribution: nil, context: context)
            #endif
            try SavedTripStore.shared.replaceAllForChangeHistory(entry.tripsBefore)
            #if !os(tvOS) && !APPCLIP
            if let blacklist = entry.blacklistBefore { RecordSettings.blacklist = blacklist }
            #endif
            try context.save()
            entries.removeAll { $0.id == entry.id }
            if recentEntry?.id == entry.id { recentEntry = nil }
            persist()
            Log.marks.info("Undid one reviewed change-history operation")
        } catch {
            context.rollback()
            SavedTripStore.shared.restoreAfterFailedDuplicateRepair(entry.tripsAfter)
            #if !os(tvOS) && !APPCLIP
            if let blacklist = entry.blacklistAfter { RecordSettings.blacklist = blacklist }
            #endif
            throw error
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        persist(data)
    }

    @discardableResult
    private func persist(_ data: Data) -> Bool {
        do { try data.write(to: fileURL, options: .atomic); return true }
        catch {
            Log.data.error("Could not persist change history: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}

enum GlobalSearchCategory: String, CaseIterable, Sendable {
    case place, trip, photo, park, game, friend, setting, action
}

struct GlobalSearchFriend: Equatable, Sendable {
    let id: UUID
    let displayName: String
}

struct GlobalSearchDocument: Identifiable, Equatable, Sendable {
    enum Destination: Equatable, Sendable {
        case place(markID: UUID, kind: String, gazetteerID: String, status: TravelStatus)
        case trip(UUID)
        case featuredDestination(String)
        case travelGames
        case friend(UUID)
        case gazetteer(GazetteerPlace)
        case settings(String)
        case navigation(AppNavigation)
    }

    let id: String
    let title: String
    let subtitle: String
    let category: GlobalSearchCategory
    let searchableText: String
    let destination: Destination
    fileprivate let normalizedTitle: String
    fileprivate let normalizedSearchableText: String
    fileprivate let hasASCIISearchText: Bool

    init(
        id: String, title: String, subtitle: String, category: GlobalSearchCategory,
        searchableText: String, destination: Destination
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.searchableText = searchableText
        self.destination = destination
        normalizedTitle = GlobalSearchIndex.normalized(title)
        // A document's visible title is always searchable. Supplemental keywords may deliberately
        // omit filler words (for example “the”), but exact visible-title searches must still work.
        normalizedSearchableText = GlobalSearchIndex.normalized("\(title) \(searchableText)")
        hasASCIISearchText = normalizedSearchableText.utf8.allSatisfy { $0 < 128 }
    }
}

@MainActor
enum GlobalSearchIndex {
    static func build(
        marks: [PlaceMark], trips: [SavedTrip], friends: [GlobalSearchFriend] = []
    ) -> [GlobalSearchDocument] {
        var documents = marks.map { mark in
            GlobalSearchDocument(
                id: "place:\(mark.id.uuidString)", title: mark.name,
                subtitle: [mark.kind.title, mark.status.title, mark.subtitle]
                    .compactMap { $0 }.joined(separator: " · "), category: .place,
                searchableText: [mark.name, mark.subtitle, mark.note, mark.countryISO2,
                                 mark.regionCode, mark.kindRaw, mark.statusRaw]
                    .compactMap { $0 }.joined(separator: " "),
                destination: .place(
                    markID: mark.id, kind: mark.kindRaw,
                    gazetteerID: mark.gazetteerID ?? mark.countryISO2 ?? mark.name,
                    status: mark.status))
        }
        documents += trips.map { trip in
            GlobalSearchDocument(
                id: "trip:\(trip.id.uuidString)",
                title: trip.title.isEmpty ? String(localized: "Untitled trip") : trip.title,
                subtitle: String(localized: "Trip with \(trip.stopIDs.count) places"),
                category: .trip,
                searchableText: "\(trip.title) \(trip.notes)", destination: .trip(trip.id))
        }
        documents += FeaturedDestinationCatalog.destinations.map { destination in
            GlobalSearchDocument(
                id: "park:\(destination.id)", title: destination.name,
                subtitle: destination.kind.rowTitle, category: .park,
                searchableText: "\(destination.name) \(destination.countryISO2) \(destination.kind.rawValue) park heritage landmark monument",
                destination: .featuredDestination(destination.id))
        }
        documents += friends.map { friend in
            GlobalSearchDocument(
                id: "friend:\(friend.id.uuidString)", title: friend.displayName,
                subtitle: String(localized: "Friends"), category: .friend,
                searchableText: "\(friend.displayName) friend shared map compare",
                destination: .friend(friend.id))
        }
        documents += SettingsSafetyCatalog.searchableFeatures.map { feature in
            GlobalSearchDocument(
                id: "setting:\(feature.id)", title: feature.title,
                subtitle: String(localized: "Settings"), category: .setting,
                searchableText: "\(feature.title) \(feature.keywords)",
                destination: .settings(feature.id))
        }
        documents += [
            GlobalSearchDocument(
                id: "action:add", title: String(localized: "Add a place"),
                subtitle: String(localized: "Action"), category: .action,
                searchableText: "add record draw place", destination: .navigation(.record)),
            GlobalSearchDocument(
                id: "photo:explorer", title: String(localized: "View photos"),
                subtitle: String(localized: "Photo Explorer"), category: .photo,
                searchableText: "photos explorer images collections timeline map search compare organize",
                destination: .navigation(.photoExplorer)),
            GlobalSearchDocument(
                id: "game:where", title: String(localized: "Where Was This?"),
                subtitle: String(localized: "Travel Games"), category: .game,
                searchableText: "game photo destination guess where was this",
                destination: .travelGames),
            GlobalSearchDocument(
                id: "game:pin", title: String(localized: "Pin the Photo"),
                subtitle: String(localized: "Travel Games"), category: .game,
                searchableText: "game photo map location pin",
                destination: .travelGames),
            GlobalSearchDocument(
                id: "game:order", title: String(localized: "Put the Trip in Order"),
                subtitle: String(localized: "Travel Games"), category: .game,
                searchableText: "game trip timeline photo order",
                destination: .travelGames),
            GlobalSearchDocument(
                id: "game:trivia", title: String(localized: "Wikipedia Travel Trivia"),
                subtitle: String(localized: "Travel Games"), category: .game,
                searchableText: "game wikipedia trivia history economics geography",
                destination: .travelGames),
            GlobalSearchDocument(
                id: "game:country", title: String(localized: "Country and City Guessing"),
                subtitle: String(localized: "Travel Games"), category: .game,
                searchableText: "game country city outline guess",
                destination: .travelGames),
        ]
        return documents
    }

    static func gazetteerDocuments(_ places: [GazetteerPlace]) -> [GlobalSearchDocument] {
        places.map { place in
            GlobalSearchDocument(
                id: "gazetteer:\(place.id)", title: place.localizedName,
                subtitle: [place.kind.title, place.localizedSubtitle]
                    .filter { !$0.isEmpty }.joined(separator: " · "),
                category: .place,
                searchableText: [place.localizedName, place.localizedSubtitle,
                                 place.countryISO2, place.regionCode, place.kind.rawValue]
                    .compactMap { $0 }.joined(separator: " "),
                destination: .gazetteer(place))
        }
    }

    nonisolated static func search(
        _ text: String, in documents: [GlobalSearchDocument], limit: Int = 80
    ) -> [GlobalSearchDocument] {
        let query = normalized(text)
        guard !query.isEmpty else { return Array(documents.prefix(limit)) }
        // Longer terms usually narrow a multiword search sooner; ranking is order-independent.
        let tokens = query.split(separator: " ").map(String.init).sorted { $0.count > $1.count }
        let printableASCIIQuery = query.utf8.allSatisfy { $0 >= 32 && $0 < 127 }
        return documents.compactMap { document -> (GlobalSearchDocument, Int)? in
            let haystack = document.normalizedSearchableText
            // ASCII needs no canonical-equivalence search. Keep the existing Unicode
            // comparison whenever either side can contain non-ASCII text.
            let matches = printableASCIIQuery && document.hasASCIISearchText
                ? tokens.allSatisfy { haystack.range(of: $0, options: .literal) != nil }
                : tokens.allSatisfy { haystack.contains($0) }
            guard matches else { return nil }
            let title = document.normalizedTitle
            var score = title == query ? 1_000 : (title.hasPrefix(query) ? 700 : 0)
            score += tokens.reduce(0) { $0 + (title.contains($1) ? 100 : 10) }
            return (document, score)
        }.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            return $0.0.title.localizedCaseInsensitiveCompare($1.0.title) == .orderedAscending
        }.prefix(max(0, limit)).map(\.0)
    }

    nonisolated fileprivate static func normalized(_ value: String) -> String {
        var result = value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Materialize Foundation's folded strings once, rather than during repeated searches.
        result.makeContiguousUTF8()
        return result
    }
}

struct SettingsFeatureDescriptor: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let icon: String
    let keywords: String
    let preferenceKeys: Set<String>
}

enum SettingsSafetyCatalog {
    static let features: [SettingsFeatureDescriptor] = [
        .init(id: "appearance", title: String(localized: "Appearance"), icon: "paintpalette",
              keywords: "theme colors contrast text controls", preferenceKeys: [
                "theme.mode", "accent.visited", "accent.lived", "accent.next", BelowHorizonStyle.defaultsKey]),
        .init(id: "mapGlobe", title: String(localized: "Map & Globe"), icon: "globe.americas",
              keywords: "atlas map globe animation boundaries controls lens selector", preferenceKeys: [
                "globe.autoRotate", "atlas.showLensSelector", "map.detailLabels", "map.labelMode", "map.flagPresentation",
                "map.hideUnmarkedFlags", "map.hideStatusOnBoundaryFlags", "map.timeZoneStandardColors",
                WorldClockFavorites.defaultsKey, WorldClockFavorites.orderDefaultsKey,
                "worldClock.atlasFavoritesFirst",
                "atlas.fillStyle",
                "map.stateFlags", "map.countryFlagMaximumDistance", "map.regionFlagMaximumDistance",
                "map.photoPins", "map.photoPinZoom", "states.worldwide",
                "states.continents", "states.countries", "count.mode", "count.trans",
                "count.entities"]),
        .init(id: "photoRoutes", title: String(localized: "Photo Routes"),
              icon: "point.bottomleft.forward.to.point.topright.scurvepath",
              keywords: "photo tracing arrows lines distance trips", preferenceKeys: [
                "map.photoRoutes", "map.photoRoutes.grouping", "map.photoRoutes.line",
                "map.photoRoutes.arrow", "map.photoRoutes.label", "map.photoRoutes.gap",
                "map.photoRoutes.maxDistanceMeters", "map.photoRoutes.color",
                "map.photoRoutes.shading", "map.photoRoutes.width"]),
        .init(id: "features", title: String(localized: "Features"), icon: "sparkles",
              keywords: "wikipedia oec weather memories games", preferenceKeys: [
                "wiki.enabled", "oec.enabled", "weather.enabled", "weather.temperatureUnit",
                "travelGames.wikipediaTriviaEnabled"]),
        .init(id: "widgets", title: String(localized: "Widgets"), icon: "rectangle.grid.2x2.fill",
              keywords: "widget clock next colors layout", preferenceKeys: [
                WidgetCustomizationStore.defaultsKey]),
        .init(id: "accessibility", title: String(localized: "Accessibility & Motion"),
              icon: "accessibility", keywords: "motion confetti haptics rotation density contrast controls",
              preferenceKeys: Set(AccessibilityMotionPolicy.preferenceKeys)),
    ]

    /// Navigation-only settings are searchable but deliberately have no reset/export keys. This
    /// keeps Settings search complete without widening the data-safe preference whitelist.
    static let navigationFeatures: [SettingsFeatureDescriptor] = [
        .init(id: "security", title: String(localized: "App Lock"), icon: "lock.shield.fill",
              keywords: "security face id biometric pin export protection privacy", preferenceKeys: []),
        .init(id: "dataHealth", title: String(localized: "Data Health"), icon: "checkmark.shield",
              keywords: "backup icloud imports duplicates photos storage integrity", preferenceKeys: []),
        .init(id: "manageData", title: String(localized: "Manage data"), icon: "externaldrive",
              keywords: "import export raw zip backup restore files icloud diagnostics storage", preferenceKeys: []),
        .init(id: "movementData", title: String(localized: "Movement data"), icon: "figure.walk",
              keywords: "movement history routes backup zip restore export gpx csv delete", preferenceKeys: []),
        .init(id: "movementDashboard", title: String(localized: "Movement dashboard"), icon: "circle.dashed.inset.filled",
              keywords: "movement dashboard appearance color steps activity goal cards", preferenceKeys: []),
        .init(id: "storageConsumption", title: String(localized: "Storage Consumption"),
              icon: "internaldrive.fill",
              keywords: "storage disk cache cleanup binary database size", preferenceKeys: []),
        .init(id: "remoteAI", title: String(localized: "Remote AI Access"),
              icon: "bubble.left.and.bubble.right.fill",
              keywords: "mcp chatgpt claude self hosted ai access", preferenceKeys: []),
        .init(id: "provenance", title: String(localized: "Sources & duplicates"),
              icon: "list.bullet.clipboard",
              keywords: "manual photos been json importer source duplicate", preferenceKeys: []),
        .init(id: "bulkEdit", title: String(localized: "Bulk edit places"),
              icon: "checklist.checked",
              keywords: "multiple status dates trip membership reviewed edit", preferenceKeys: []),
        .init(id: "changeHistory", title: String(localized: "Change History"),
              icon: "clock.arrow.circlepath", keywords: "undo reverse restore changes", preferenceKeys: []),
        .init(id: "feedback", title: String(localized: "Feedback"),
              icon: "bubble.left.and.text.bubble.right",
              keywords: "support report issue suggestion thermal", preferenceKeys: []),
    ]

    static var searchableFeatures: [SettingsFeatureDescriptor] {
        (features + navigationFeatures).filter { isAvailable($0.id) }
    }

    static func isAvailable(_ featureID: String) -> Bool {
        !["movementData", "movementDashboard"].contains(featureID) || MovementFeature.isEnabled()
    }

    static var allPreferenceKeys: Set<String> { Set(features.flatMap(\.preferenceKeys)) }

    static func isSafePreferenceKey(_ key: String) -> Bool {
        allPreferenceKeys.contains(key)
    }

    static func exportPayload(featureID: String, values: [String: Any]) throws -> [String: Any] {
        guard let feature = features.first(where: { $0.id == featureID }) else { return [:] }
        return values.reduce(into: [:]) { result, row in
            guard feature.preferenceKeys.contains(row.key),
                  let safe = jsonSafeValue(row.value) else { return }
            result[row.key] = safe
        }
    }

    static func differsFromDefault(_ key: String, defaults: UserDefaults = .standard) -> Bool {
        guard let value = defaults.object(forKey: key) else { return false }
        switch key {
        case BelowHorizonStyle.defaultsKey: return (value as? String) != BelowHorizonStyle.dim.rawValue
        case "theme.mode": return (value as? String) != ThemeMode.system.rawValue
        case "accent.visited":
            return (value as? String) != TravelStatus.visited.defaultAccent.hexRGBA
        case "accent.lived":
            return (value as? String) != TravelStatus.lived.defaultAccent.hexRGBA
        case "accent.next":
            return (value as? String) != TravelStatus.next.defaultAccent.hexRGBA
        case "atlas.fillStyle": return (value as? String) != AtlasFillStyle.fill.rawValue
        case "map.labelMode": return (value as? String) != MapLabelMode.flags.rawValue
        case "map.flagPresentation": return (value as? String) != MapFlagPresentation.emoji.rawValue
        case "globe.autoRotate", "settings.accessibility.autoRotation": return false
        case "map.detailLabels", "map.photoPins",
             "worldClock.atlasFavoritesFirst",
             "settings.accessibility.mapAnimation", "settings.accessibility.confetti",
             "settings.accessibility.haptics",
             "settings.accessibility.routeMotion", "settings.accessibility.toolbarLabels": return (value as? Bool) != true
        case "atlas.showLensSelector", "map.stateFlags", "map.photoRoutes", "wiki.enabled", "oec.enabled",
             "map.hideUnmarkedFlags", "map.hideStatusOnBoundaryFlags", "map.timeZoneStandardColors",
             "weather.enabled", "travelGames.wikipediaTriviaEnabled",
             "settings.accessibility.highContrast", "settings.accessibility.largerControls",
             "settings.accessibility.textDensity": return (value as? Bool) != false
        case "map.photoRoutes.grouping":
            return (value as? String) != PhotoRouteGroupingMode.timeGaps.rawValue
        case "map.photoRoutes.line": return (value as? String) != PhotoRouteStyle.default.lineStyle.rawValue
        case "map.photoRoutes.arrow": return (value as? String) != PhotoRouteStyle.default.arrowStyle.rawValue
        case "map.photoRoutes.label": return (value as? String) != PhotoRouteStyle.default.labelStyle.rawValue
        case "map.photoRoutes.gap": return (value as? String) != PhotoRouteStyle.default.maximumGap.rawValue
        case "map.photoRoutes.maxDistanceMeters":
            return (value as? Double) != PhotoRouteDistancePolicy.defaultMaximumMeters(
                measurementSystem: RecordSettings.measurementSystem == .imperial
                    ? .imperial : .metric)
        case "map.photoRoutes.color": return (value as? String) != PhotoRouteStyle.default.colorHex
        case "map.photoRoutes.shading": return (value as? Bool) != PhotoRouteStyle.default.directionShading
        case "map.photoRoutes.width":
            return abs((value as? Double ?? 0) - PhotoRouteStyle.default.lineWidth) > 0.001
        case "weather.temperatureUnit":
            let unit: WeatherTemperatureUnit = Locale.current.measurementSystem == .us
                ? .fahrenheit : .celsius
            return (value as? String) != unit.rawValue
        case "map.photoPinZoom": return abs((value as? Double ?? 0) - 3_500_000) > 0.001
        case "map.countryFlagMaximumDistance":
            return abs((value as? Double ?? 0)
                - AtlasFlagVisibilityPolicy.countryDefaultMaximumDistance) > 0.001
        case "map.regionFlagMaximumDistance":
            return abs((value as? Double ?? 0)
                - AtlasFlagVisibilityPolicy.regionDefaultMaximumDistance) > 0.001
        case "count.mode": return (value as? String) != CountMode.un.rawValue
        case "count.trans": return decodedDictionary(value)?.isEmpty != true
        case "count.entities": return decodedBoolDictionary(value) != WorldCount.defaultOverrides
        case "states.worldwide": return (value as? Bool) != false
        case "states.continents": return decodedStringSet(value) != []
        case "states.countries": return decodedStringSet(value) != Set(["US", "CA"])
        case WidgetCustomizationStore.defaultsKey:
            return WidgetCustomizationStore.load(defaults: defaults) != .default
        case WorldClockFavorites.defaultsKey: return (value as? [String] ?? []).isEmpty == false
        case WorldClockFavorites.orderDefaultsKey:
            return (value as? String) != WorldClockFavoriteOrder.westToEast.rawValue
        default: return true
        }
    }

    private static func jsonSafeValue(_ value: Any) -> Any? {
        switch value {
        case let data as Data:
            return ["encoding": "base64", "value": data.base64EncodedString()]
        case let date as Date: return date.ISO8601Format()
        case let url as URL: return url.absoluteString
        case let array as [Any]: return array.compactMap(jsonSafeValue)
        case let dictionary as [String: Any]:
            return dictionary.reduce(into: [:]) { result, row in
                result[row.key] = jsonSafeValue(row.value)
            }
        case is String, is NSNumber, is NSNull: return value
        default: return nil
        }
    }

    private static func decodedStringSet(_ value: Any) -> Set<String> {
        guard let data = value as? Data,
              let values = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(values)
    }

    private static func decodedDictionary(_ value: Any) -> [String: String]? {
        guard let data = value as? Data else { return nil }
        return try? JSONDecoder().decode([String: String].self, from: data)
    }

    private static func decodedBoolDictionary(_ value: Any) -> [String: Bool]? {
        guard let data = value as? Data else { return nil }
        return try? JSONDecoder().decode([String: Bool].self, from: data)
    }
}

/// Stable, presentation-only grouping for the Settings hub. The catalog contains identifiers only:
/// opening or reorganizing Settings cannot read, rewrite, or migrate any user travel record.
struct SettingsNavigationCategory: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let featureIDs: [String]
}

enum SettingsNavigationCatalog {
    static let categories: [SettingsNavigationCategory] = [
        .init(
            id: "customize", title: String(localized: "Customize"),
            subtitle: String(localized: "Personalize Mapsake's appearance, maps, Photo Routes, widgets, and accessibility."),
            icon: "paintpalette.fill",
            featureIDs: ["appearance", "mapGlobe", "photoRoutes", "features", "widgets", "movementDashboard", "accessibility"]),
        .init(
            id: "security", title: String(localized: "Security"),
            subtitle: String(localized: "Protect Mapsake, exports, and optional Remote AI access."),
            icon: "lock.shield.fill",
            featureIDs: ["security", "remoteAI"]),
        .init(
            id: "data", title: String(localized: "Your data"),
            subtitle: String(localized: "Review data health, imports, backups, sources, and carefully managed changes."),
            icon: "externaldrive.fill",
            featureIDs: ["dataHealth", "manageData", "movementData", "storageConsumption", "provenance", "bulkEdit", "changeHistory"]),
        .init(
            id: "support", title: String(localized: "Support"),
            subtitle: String(localized: "Send feedback, rate Mapsake, and find app information."),
            icon: "questionmark.circle.fill",
            featureIDs: ["feedback"]),
    ]

    static func category(containing featureID: String) -> SettingsNavigationCategory? {
        categories.first { $0.featureIDs.contains(featureID) }
    }

    static func feature(_ id: String) -> SettingsFeatureDescriptor? {
        SettingsSafetyCatalog.searchableFeatures.first { $0.id == id }
    }
}

struct DataHealthSnapshot: Equatable, Sendable {
    let placeCount: Int
    let tripCount: Int
    let duplicateCandidateCount: Int
    let protectedSourceMatchCount: Int
    let inaccessiblePhotoCount: Int
    let pendingImportCount: Int
    let storageBytes: Int64
    let backupDate: Date?
    let iCloudSummary: String
    let checkedAt: Date

    var shareableReport: String {
        [
            "Mapsake Data Health",
            "Checked: \(checkedAt.ISO8601Format())",
            "Places: \(placeCount)", "Trips: \(tripCount)",
            "Duplicate candidates: \(duplicateCandidateCount)",
            "Protected multi-source matches: \(protectedSourceMatchCount)",
            "Inaccessible photos: \(inaccessiblePhotoCount)",
            "Pending imports: \(pendingImportCount)",
            "Local storage bytes: \(storageBytes)",
            "Backup recorded: \(backupDate != nil ? "yes" : "no")",
            "iCloud state: \(iCloudSummary)",
            "This report contains counts and status only, never place names, coordinates, notes, or dates.",
        ].joined(separator: "\n")
    }
}

@MainActor
enum DataHealthProjection {
    static func build(
        marks: [PlaceMark], trips: [SavedTrip], inaccessiblePhotoCount: Int,
        pendingImportCount: Int, storageBytes: Int64, backupDate: Date?,
        iCloudSummary: String, now: Date = .now
    ) -> DataHealthSnapshot {
        let duplicateClassification = DuplicatePlaceRepair.classificationCounts(marks)
        return DataHealthSnapshot(
            placeCount: marks.count, tripCount: trips.count,
            duplicateCandidateCount: duplicateClassification.candidateRowsRemoved,
            protectedSourceMatchCount: duplicateClassification.protectedCrossSourceGroups,
            inaccessiblePhotoCount: max(0, inaccessiblePhotoCount),
            pendingImportCount: max(0, pendingImportCount), storageBytes: max(0, storageBytes),
            backupDate: backupDate, iCloudSummary: iCloudSummary, checkedAt: now)
    }
}

enum ContentAvailability: Equatable, Sendable {
    case content
    case noData
    case noMatches
    case permissionRequired
    case loading
    case error(String)

    static func resolve(
        total: Int, visible: Int, isLoading: Bool = false,
        permissionDenied: Bool = false, errorDescription: String? = nil
    ) -> ContentAvailability {
        if let errorDescription { return .error(errorDescription) }
        if permissionDenied { return .permissionRequired }
        if isLoading { return .loading }
        if total == 0 { return .noData }
        if visible == 0 { return .noMatches }
        return .content
    }
}

enum AccessibilityMotionPolicy {
    enum Effect: Sendable { case mapAnimation, confetti, haptics, autoRotation, routeMotion }

    struct Settings: Equatable, Sendable {
        var mapAnimationEnabled: Bool
        var confettiEnabled: Bool
        var hapticsEnabled: Bool
        var autoRotationEnabled: Bool
        var routeMotionEnabled: Bool
        var highContrast: Bool
        var largerControls: Bool
        var compactText: Bool

        static let `default` = Settings(
            mapAnimationEnabled: true, confettiEnabled: true, hapticsEnabled: true,
            autoRotationEnabled: true, routeMotionEnabled: true, highContrast: false,
            largerControls: false, compactText: false)
    }

    static let preferenceKeys = [
        "settings.accessibility.mapAnimation", "settings.accessibility.confetti",
        "settings.accessibility.haptics", "settings.accessibility.autoRotation",
        "settings.accessibility.routeMotion", "settings.accessibility.highContrast",
        "settings.accessibility.largerControls", "settings.accessibility.textDensity", "settings.accessibility.toolbarLabels",
    ]

    static func reduceMotion(systemReduceMotion: Bool, settings: Settings) -> Bool {
        systemReduceMotion || !settings.mapAnimationEnabled
    }

    static func allows(
        _ effect: Effect, systemReduceMotion: Bool, settings: Settings
    ) -> Bool {
        switch effect {
        case .mapAnimation: return !systemReduceMotion && settings.mapAnimationEnabled
        case .confetti: return !systemReduceMotion && settings.confettiEnabled
        case .haptics: return settings.hapticsEnabled
        case .autoRotation: return !systemReduceMotion && settings.autoRotationEnabled
        case .routeMotion: return !systemReduceMotion && settings.routeMotionEnabled
        }
    }
}
