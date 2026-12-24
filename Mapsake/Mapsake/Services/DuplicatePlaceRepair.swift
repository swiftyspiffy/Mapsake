//
//  DuplicatePlaceRepair.swift
//  Mapsake
//
//  Explicit, backup-gated repair for compatible duplicate place rows. Planning is read-only;
//  separate visits and conflicting notes are protected, and saved-trip references are repointed.
//

import Foundation
import SwiftData

@MainActor
enum DuplicatePlaceRepair {
    fileprivate struct RowState: Equatable {
        let id: UUID
        let profileID: UUID?
        let statusRaw: String
        let kindRaw: String
        let sourceRaw: String
        let gazetteerID: String?
        let name: String
        let subtitle: String?
        let latitude: Double?
        let longitude: Double?
        let countryISO2: String?
        let regionCode: String?
        let continentCode: String?
        let startDate: Date?
        let endDate: Date?
        let note: String?
        let presenceDays: [Date]
        let dayCountOverride: Int?
        let usesVisitDates: Bool?
        let photoCount: Int
        let createdAt: Date
        let updatedAt: Date

        init(_ mark: PlaceMark) {
            id = mark.id
            profileID = mark.profile?.id
            statusRaw = mark.statusRaw
            kindRaw = mark.kindRaw
            sourceRaw = mark.sourceRaw
            gazetteerID = mark.gazetteerID
            name = mark.name
            subtitle = mark.subtitle
            latitude = mark.latitude
            longitude = mark.longitude
            countryISO2 = mark.countryISO2
            regionCode = mark.regionCode
            continentCode = mark.continentCode
            startDate = mark.startDate
            endDate = mark.endDate
            note = mark.note
            presenceDays = mark.presenceDays
            dayCountOverride = mark.dayCountOverride
            usesVisitDates = mark.usesVisitDates
            photoCount = mark.photoCount
            createdAt = mark.createdAt
            updatedAt = mark.updatedAt
        }
    }

    struct Group: Identifiable {
        let id: String
        let name: String
        let status: TravelStatus
        let rowCount: Int
        let sources: Set<EntrySource>
        let survivorID: UUID
        fileprivate let duplicateIDs: [UUID]
        fileprivate let merged: BackupService.MarkDTO
        fileprivate let expectedRows: [RowState]
        fileprivate let expectedReferencedIDs: Set<UUID>
    }

    struct Preview {
        let groups: [Group]
        let skippedConflicts: Int
        /// Same canonical visit recorded by more than one acquisition source. These rows are
        /// evidence, not disposable copies, because the model stores one provenance per row.
        let protectedCrossSourceGroups: Int
        var rowsRemoved: Int { groups.reduce(0) { $0 + $1.duplicateIDs.count } }
    }

    struct ClassificationCounts: Equatable, Sendable {
        let candidateRowsRemoved: Int
        let protectedCrossSourceGroups: Int
    }

    /// Counts reviewable duplicate rows without constructing merge DTOs, resolving bundled
    /// gazetteer fallbacks, or sorting repair plans. Data Health only presents this count; the
    /// full, fail-closed preview is still rebuilt when the user chooses to review duplicates.
    static func candidateRowsRemovedCount(_ marks: [PlaceMark]) -> Int {
        classificationCounts(marks).candidateRowsRemoved
    }

    static func protectedCrossSourceGroupCount(_ marks: [PlaceMark]) -> Int {
        classificationCounts(marks).protectedCrossSourceGroups
    }

    private static func conflictingDurations(_ rows: [PlaceMark]) -> Bool {
        Set(rows.compactMap(\.dayCountOverride)).count > 1 || Set(rows.compactMap(\.usesVisitDates)).count > 1
    }

    /// Data Health needs both counts together. Classify each canonical visit once so adding the
    /// protected-evidence count does not double CPU, allocations, or thermal cost on large maps.
    static func classificationCounts(_ marks: [PlaceMark]) -> ClassificationCounts {
        var candidateRowsRemoved = 0
        var protectedCrossSourceGroups = 0
        let canonicalGroups = Dictionary(grouping: marks) {
            CanonicalPlaceResolver.placeIdentity($0, includeDates: true)
        }
        for rows in canonicalGroups.values where rows.count > 1 {
            let bySource = Dictionary(grouping: rows, by: \.sourceRaw)
            if bySource.count > 1 { protectedCrossSourceGroups += 1 }
            for sourceRows in bySource.values where sourceRows.count > 1 {
                var note: String?
                var hasConflict = conflictingDurations(sourceRows)
                for row in sourceRows {
                    let value = row.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    guard !value.isEmpty else { continue }
                    if let note, note != value {
                        hasConflict = true
                        break
                    }
                    note = value
                }
                if !hasConflict { candidateRowsRemoved += sourceRows.count - 1 }
            }
        }
        return ClassificationCounts(
            candidateRowsRemoved: candidateRowsRemoved,
            protectedCrossSourceGroups: protectedCrossSourceGroups)
    }

    static func preview(_ marks: [PlaceMark], savedTrips: [SavedTrip] = []) -> Preview {
        let grouped = Dictionary(grouping: marks) {
            CanonicalPlaceResolver.placeIdentity($0, includeDates: true)
        }
        let referencedIDs = Set(savedTrips.flatMap(\.stopIDs))
        var result: [Group] = []
        var conflicts = 0
        var protectedCrossSourceGroups = 0
        for (identity, allRows) in grouped where allRows.count > 1 {
            let rowsBySource = Dictionary(grouping: allRows, by: \.sourceRaw)
            if rowsBySource.count > 1 { protectedCrossSourceGroups += 1 }
            for (source, rows) in rowsBySource where rows.count > 1 {
            let notes = Set(rows.compactMap { $0.note?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty })
            guard notes.count <= 1, !conflictingDurations(rows) else {
                conflicts += 1
                continue
            }
            let referenced = Set(rows.map(\.id)).intersection(referencedIDs)
            // Prefer a referenced row as the survivor. When separate trips reference different
            // copies, the apply phase atomically repoints every sidecar before removing duplicates.
            // This preserves each trip instead of making an otherwise compatible group unrepairable.
            let ordered = rows.sorted { lhs, rhs in
                let lhsReferenced = referenced.contains(lhs.id)
                let rhsReferenced = referenced.contains(rhs.id)
                if lhsReferenced != rhsReferenced { return lhsReferenced }
                return preferred(lhs, rhs)
            }
            guard let survivor = ordered.first else { continue }
            var merged = BackupService.MarkDTO(survivor)
            for row in ordered.dropFirst() {
                let dto = BackupService.MarkDTO(row)
                merged.gazetteerID = merged.gazetteerID ?? dto.gazetteerID
                merged.subtitle = nonempty(merged.subtitle) ?? nonempty(dto.subtitle)
                merged.latitude = merged.latitude ?? dto.latitude
                merged.longitude = merged.longitude ?? dto.longitude
                merged.countryISO2 = merged.countryISO2 ?? dto.countryISO2
                merged.regionCode = merged.regionCode ?? dto.regionCode
                merged.continentCode = merged.continentCode ?? dto.continentCode
                merged.note = nonempty(merged.note) ?? nonempty(dto.note)
                merged.usesVisitDates = merged.usesVisitDates ?? dto.usesVisitDates
                merged.dayCountOverride = merged.dayCountOverride ?? dto.dayCountOverride
                merged.presenceDays = Array(Set(merged.presenceDays ?? [])
                    .union(dto.presenceDays ?? [])).sorted()
                merged.photoCount = max(merged.photoCount ?? 0, dto.photoCount ?? 0)
                merged.createdAt = min(merged.createdAt, dto.createdAt)
                merged.updatedAt = max(merged.updatedAt, dto.updatedAt)
            }
            // Existing user/import metadata wins. The bundled gazetteer is only a final fallback
            // for fields that are still empty after every compatible row has been considered.
            if let canonical = CanonicalPlaceResolver.place(for: survivor) {
                merged.gazetteerID = merged.gazetteerID ?? canonical.rawID
                merged.countryISO2 = merged.countryISO2 ?? canonical.countryISO2
                merged.regionCode = merged.regionCode ?? canonical.regionCode
                merged.continentCode = merged.continentCode ?? canonical.continentCode
                merged.latitude = merged.latitude ?? canonical.latitude
                merged.longitude = merged.longitude ?? canonical.longitude
                if merged.subtitle?.isEmpty != false, !canonical.subtitle.isEmpty {
                    merged.subtitle = canonical.subtitle
                }
            }
            result.append(Group(
                id: "\(identity)|source:\(source)", name: survivor.name, status: survivor.status,
                rowCount: rows.count, sources: Set(rows.map(\.source)),
                survivorID: survivor.id,
                duplicateIDs: ordered.dropFirst().map(\.id), merged: merged,
                expectedRows: rows.map(RowState.init).sorted {
                    $0.id.uuidString < $1.id.uuidString
                },
                expectedReferencedIDs: referenced
            ))
            }
        }
        return Preview(
            groups: result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending },
            skippedConflicts: conflicts,
            protectedCrossSourceGroups: protectedCrossSourceGroups
        )
    }

    static func apply(_ preview: Preview, context: ModelContext) throws -> Int {
        guard !preview.groups.isEmpty else { return 0 }
        let all = try context.fetch(FetchDescriptor<PlaceMark>())
        let byID = Dictionary(grouping: all, by: \.id)
        let reviewedIDs = Set(preview.groups.flatMap { [$0.survivorID] + $0.duplicateIDs })
        let historyBefore = all.filter { reviewedIDs.contains($0.id) }
            .map(BackupService.MarkDTO.init)
        let historyTripsBefore = SavedTripStore.shared.trips
        let currentlyReferencedIDs = Set(SavedTripStore.shared.trips.flatMap(\.stopIDs))
        for group in preview.groups {
            let ids = [group.survivorID] + group.duplicateIDs
            let current = ids.compactMap { id -> RowState? in
                guard let rows = byID[id], rows.count == 1, let row = rows.first else { return nil }
                return RowState(row)
            }.sorted { $0.id.uuidString < $1.id.uuidString }
            guard current == group.expectedRows else {
                throw RepairError.changedSincePreview
            }
            guard Set(ids).intersection(currentlyReferencedIDs) == group.expectedReferencedIDs else {
                throw RepairError.changedSincePreview
            }
        }
        var tripSnapshot: [SavedTrip]?
        do {
            let replacements = preview.groups.reduce(into: [UUID: UUID]()) { values, group in
                for duplicateID in group.duplicateIDs {
                    values[duplicateID] = group.survivorID
                }
            }
            tripSnapshot = try SavedTripStore.shared
                .replaceStopIDsForDuplicateRepair(replacements)
            for group in preview.groups {
                guard let survivor = byID[group.survivorID]?.first else { continue }
                apply(group.merged, to: survivor)
                for id in group.duplicateIDs {
                    if let duplicate = byID[id]?.first { context.delete(duplicate) }
                }
            }
            try context.save()
            let historyAfter = preview.groups.compactMap {
                byID[$0.survivorID]?.first.map(BackupService.MarkDTO.init)
            }
            TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
                id: UUID(), date: .now,
                title: String(localized: "Combined \(preview.rowsRemoved) reviewed duplicate places"),
                before: historyBefore, after: historyAfter,
                tripsBefore: historyTripsBefore, tripsAfter: SavedTripStore.shared.trips))
            return preview.rowsRemoved
        } catch {
            context.rollback()
            // Repointing first is the crash-safe order: a trip can temporarily point at the chosen
            // survivor while both rows exist, but never at a row already removed. Restore the exact
            // sidecar snapshot when SwiftData rejects the repair.
            if let tripSnapshot {
                SavedTripStore.shared.restoreAfterFailedDuplicateRepair(tripSnapshot)
            }
            throw error
        }
    }

    private static func preferred(_ lhs: PlaceMark, _ rhs: PlaceMark) -> Bool {
        if (lhs.source == .manual) != (rhs.source == .manual) { return lhs.source == .manual }
        let lhsRich = richness(lhs), rhsRich = richness(rhs)
        if lhsRich != rhsRich { return lhsRich > rhsRich }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func richness(_ mark: PlaceMark) -> Int {
        (mark.note?.isEmpty == false ? 20 : 0) + (mark.gazetteerID == nil ? 0 : 8)
            + (mark.latitude == nil ? 0 : 4) + mark.presenceDays.count + min(mark.photoCount, 100)
    }

    private static func nonempty(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }

    private static func apply(_ dto: BackupService.MarkDTO, to mark: PlaceMark) {
        mark.gazetteerID = dto.gazetteerID
        mark.subtitle = dto.subtitle
        mark.latitude = dto.latitude
        mark.longitude = dto.longitude
        mark.countryISO2 = dto.countryISO2
        mark.regionCode = dto.regionCode
        mark.continentCode = dto.continentCode
        mark.note = dto.note
        mark.presenceDays = dto.presenceDays ?? []
        mark.photoCount = dto.photoCount ?? 0
        mark.dayCountOverride = dto.dayCountOverride
        mark.usesVisitDates = dto.usesVisitDates
        mark.createdAt = dto.createdAt
        mark.updatedAt = dto.updatedAt
    }

    private enum RepairError: LocalizedError {
        case changedSincePreview
        var errorDescription: String? {
            String(localized: "Your places changed after this review. Nothing was changed. Review duplicates again.")
        }
    }
}
