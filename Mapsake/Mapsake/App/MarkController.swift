//
//  MarkController.swift
//  Mapsake
//
//  Single source of truth for the user's marks. Holds the loaded PlaceMarks plus
//  a membership index so any view — including ones pushed deep in a browse stack —
//  reflects marking live. All mutations go through here, then reload().
//

import Foundation
import SwiftData

/// Deleting one imported/photo row must not blacklist the entire logical place while another row
/// for that place still exists, regardless of provenance. The final derived row keeps the durable
/// "remove and never re-import" behavior. Manual rows never create import exclusions.
nonisolated enum ImportExclusionDeletionPolicy {
    static func shouldCreateExclusion(deleting mark: PlaceMark, among marks: [PlaceMark]) -> Bool {
        guard mark.status != .next, mark.source != .manual,
              let rawID = mark.gazetteerID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawID.isEmpty else { return false }
        let hasAnotherStoredRow = marks.contains { candidate in
            candidate.id != mark.id
                && candidate.kindRaw == mark.kindRaw
                && candidate.statusRaw == mark.statusRaw
                && candidate.gazetteerID?.caseInsensitiveCompare(rawID) == .orderedSame
        }
        return !hasAnotherStoredRow
    }
}
import OSLog

/// Only new evidence at or after a plan completes it. Importing old holiday photos must not
/// erase a return trip planned later. Matching is by canonical identity, never by display name.
enum NextVisitCompletion {
    struct Evidence {
        let kind: PlaceKind
        let id: String
        let date: Date

        init(kind: PlaceKind, id: String, date: Date) {
            self.kind = kind
            self.id = id.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            self.date = date
        }
    }

    static func completed(in marks: [PlaceMark], evidence: [Evidence], now: Date = .now) -> [PlaceMark] {
        guard !evidence.isEmpty, marks.contains(where: { $0.status == .next }) else { return [] }
        var latest: [String: Date] = [:]
        for item in evidence where item.date <= now {
            let key = "\(item.kind.rawValue):\(item.id)"
            latest[key] = max(latest[key] ?? .distantPast, item.date)
        }
        let calendar = Calendar.current
        return marks.filter { mark in
            guard mark.status == .next, !mark.isDeleted,
                  let place = CanonicalPlaceResolver.place(for: mark) else { return false }
            let key = "\(place.kind.rawValue):\(place.rawID.uppercased())"
            guard let visited = latest[key] else { return false }
            if let planned = mark.startDate {
                return calendar.startOfDay(for: visited) >= calendar.startOfDay(for: planned)
            }
            return visited >= mark.createdAt
        }
    }

    static func evidence(for places: [GazetteerPlace], date: Date) -> [Evidence] {
        places.flatMap { [$0] + MarkController.resolvedAncestors(of: $0) }
            .map { Evidence(kind: $0.kind, id: $0.rawID, date: date) }
    }

    /// Turning a parent off means no remaining child can roll it back onto the Next map.
    /// This applies only to plans; exact-record removal for actual visits remains unchanged.
    static func removalScope(_ place: GazetteerPlace, in marks: [PlaceMark]) -> [PlaceMark] {
        marks.filter { mark in
            guard mark.status == .next else { return false }
            if MarkController.membershipKeys(mark).contains(MarkController.key(place, .next)) { return true }
            switch place.kind {
            case .country:
                return CanonicalPlaceResolver.effectiveCountryISO2(mark) == normalizedISO2(place.countryISO2 ?? place.rawID)
            case .region:
                return CanonicalPlaceResolver.effectiveRegionCode(mark)?.uppercased() == place.rawID.uppercased()
            case .continent:
                let iso = CanonicalPlaceResolver.effectiveCountryISO2(mark)
                let continent = mark.continentCode ?? iso.flatMap { GazetteerService.shared.country(iso2: $0)?.continentCode }
                return continent == place.rawID
            default: return false
            }
        }
    }
}

/// Optional travel dates supplied by a reviewed bulk-add flow. The range is normalized at the
/// boundary so persistence code never has to handle an end date before its start date.
nonisolated struct MarkDateRange: Equatable, Sendable {
    let start: Date
    let end: Date

    init(start: Date, end: Date) {
        self.start = start
        self.end = max(start, end)
    }
}

/// A bulk date conflict is resolved once by the user and then applied to the whole reviewed batch.
/// `preserveExisting` still fills undated selected places; neither policy dates implicit ancestors.
nonisolated enum ExistingMarkDatePolicy: Sendable {
    case preserveExisting
    case replaceExisting
}

/// Distinct calendar days from `start` through `end` (inclusive), capped so a bad or very large
/// range cannot expand persisted visit metadata without bound. This lives with the cross-platform
/// mark model because manual repeat visits use it on every platform; import parsers share it.
nonisolated func presenceDays(from start: Date?, to end: Date?, cap: Int = 120) -> [Date] {
    guard let start else { return [] }
    let calendar = Calendar.current
    let first = calendar.startOfDay(for: start)
    guard let end, end > start else { return [first] }
    var days: [Date] = []
    var day = first
    let last = calendar.startOfDay(for: end)
    while day <= last && days.count < cap {
        days.append(day)
        guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
        day = next
    }
    return days
}

@Observable
@MainActor
final class MarkController {
    private var context: ModelContext?
    var profile: Profile?

    /// All marks, newest first.
    private(set) var marks: [PlaceMark] = []
    /// Monotonic, in-memory change token for views that need to refresh derived data after a
    /// reload. This avoids repeatedly hashing every persisted mark while SwiftUI evaluates body.
    private(set) var revision: UInt = 0
    private(set) var reloadError: String?
    /// Membership index: "kind:gazetteerID:status".
    private(set) var keys: Set<String> = []
    @ObservationIgnored private var firstMarkByKey: [String: PlaceMark]?
    @ObservationIgnored private var marksByID: [UUID: PlaceMark]?
    /// Per-status country / region code sets, rebuilt on reload: views (Atlas overlays, signatures,
    /// trays, widgets) read these 10+ times per render, and the O(n) scans added up.
    private var countryCodeCache: [String: Set<String>] = [:]
    private var regionCodeCache: [String: Set<String>] = [:]
    private var kindCountCache: [String: Int] = [:]

    func configure(context: ModelContext, profile: Profile?) {
        self.context = context
        self.profile = profile
        Log.marks.info("MarkController configured (profile: \(profile?.displayName ?? "none", privacy: .public))")
        reload()
        // A place the user excluded can be restored on launch by the CloudKit mirror; prune those
        // (any non-manual source) so an excluded place stays gone across restarts.
        #if !os(tvOS) && !APPCLIP
        enforceExcludeList()
        #endif
    }

    /// Reloading is deliberately read-only. Earlier builds merged and deleted logical duplicates
    /// here, which made an ordinary launch, CloudKit import, or backup restore capable of rewriting
    /// user-authored records. Duplicate suppression now belongs to presentation code; persisted
    /// rows are never changed merely because the app read them.
    ///
    /// Keep the legacy argument while older call sites migrate. It is intentionally ignored so an
    /// old `reload(deduplicating: true)` call can no longer opt back into destructive behavior.
    func reload(deduplicating _: Bool = false) {
        guard let context else { Log.marks.error("reload() called with no ModelContext"); return }
        // Measured: runs on the main actor at bootstrap and after EVERY mutation (full fetch +
        // dedupe pass), so its op row is the first suspect for "adding a place stutters".
        Log.measure("marks.reload") {
            let descriptor = FetchDescriptor<PlaceMark>(
                sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
            )
            do {
                let refreshed = try context.fetch(descriptor)
                marks = refreshed
                reloadError = nil
            } catch {
                Log.marks.error("reload() fetch failed: \(error.localizedDescription, privacy: .public)")
                reloadError = String(localized: "Your saved places could not be refreshed. Showing the last available data.")
                return
            }
            firstMarkByKey = nil
            marksByID = nil
            keys = Set(marks.flatMap(Self.membershipKeys))
            rebuildCodeCaches()
            revision &+= 1
        }
        Log.marks.debug("Marks reloaded: \(self.marks.count) total")
    }

    private func rebuildCodeCaches() {
        var countries: [String: Set<String>] = [:]
        var regions: [String: Set<String>] = [:]
        var identitiesByKind: [String: Set<String>] = [:]
        let regionRaw = PlaceKind.region.rawValue
        for m in marks {
            let kindKey = "\(m.kindRaw)|\(m.statusRaw)"
            let identity: String
            if let id = m.gazetteerID, !id.isEmpty {
                identity = "g:\(id)"
            } else {
                identity = CanonicalPlaceResolver.placeIdentity(m, includeDates: false)
            }
            identitiesByKind[kindKey, default: []].insert(identity)
            if let iso = CanonicalPlaceResolver.effectiveCountryISO2(m), !iso.isEmpty {
                countries[m.statusRaw, default: []].insert(iso)
            }
            if m.kindRaw == regionRaw {
                let id = m.gazetteerID
                    ?? CanonicalPlaceResolver.effectiveRegionCode(m)
                    ?? CanonicalPlaceResolver.place(for: m)?.rawID
                if let id, !id.isEmpty { regions[m.statusRaw, default: []].insert(id) }
            }
        }
        countryCodeCache = countries
        regionCodeCache = regions
        kindCountCache = identitiesByKind.mapValues(\.count)
    }

    /// Return one stable representative per logical place for read-only presentation. Despite the
    /// legacy method name/signature, this never mutates or deletes a stored row. Keeping the context
    /// parameter avoids breaking older benchmark callers while making the safety boundary explicit.
    static func deduplicate(_ all: [PlaceMark], context: ModelContext) -> [PlaceMark] {
        // Identity: the gazetteer entry when known (multi-device dupes always share it, since the
        // gazetteer is bundled + identical); else a normalized name + country + region for custom places.
        var groups: [String: [PlaceMark]] = [:]
        for m in all {
            groups[CanonicalPlaceResolver.placeIdentity(m, includeDates: false), default: []].append(m)
        }
        guard groups.contains(where: { $0.value.count > 1 }) else { return all }

        var survivors: [PlaceMark] = []
        survivors.reserveCapacity(groups.count)
        for group in groups.values {
            guard group.count > 1 else { survivors.append(group[0]); continue }
            // Prefer manual/user-authored and richer records, then stabilize with UUID. This is only
            // the displayed representative; every member remains independently exportable.
            let keep = group.sorted { lhs, rhs in
                let lhsManual = lhs.source == .manual
                let rhsManual = rhs.source == .manual
                if lhsManual != rhsManual { return lhsManual }
                let lhsRichness = metadataRichness(lhs)
                let rhsRichness = metadataRichness(rhs)
                if lhsRichness != rhsRichness { return lhsRichness > rhsRichness }
                if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
                return lhs.id.uuidString < rhs.id.uuidString
            }[0]
            survivors.append(keep)
        }
        _ = context // compatibility-only; presentation projection is side-effect free.
        Log.marks.info("Projected \(all.count - survivors.count, privacy: .public) duplicate mark row(s) without changing storage")
        return survivors.sorted { $0.updatedAt > $1.updatedAt }
    }

    private static func metadataRichness(_ mark: PlaceMark) -> Int {
        var score = mark.presenceDays.count + min(mark.photoCount, 100)
        if mark.startDate != nil { score += 4 }
        if mark.endDate != nil { score += 4 }
        if mark.dayCountOverride != nil { score += 4 }
        if mark.note?.isEmpty == false { score += 8 }
        if mark.latitude != nil, mark.longitude != nil { score += 2 }
        return score
    }

    // MARK: Queries

    func isMarked(_ place: GazetteerPlace, _ status: TravelStatus) -> Bool {
        if status == .next, place.kind == .country {
            return countryCodes(status: .next).contains(normalizedISO2(place.countryISO2 ?? place.rawID))
        }
        return keys.contains(Self.key(place, status))
    }

    /// Which lenses a place is currently marked in.
    func statuses(for place: GazetteerPlace) -> [TravelStatus] {
        TravelStatus.allCases.filter { isMarked(place, $0) }
    }

    /// The stored mark for a place in a given lens, if any (for editing dates/notes). When a list
    /// row supplies an exact UUID, never fall back to another occurrence of the same place: doing
    /// so can make a repeated visit appear to edit both rows or can edit the wrong saved record.
    func mark(for place: GazetteerPlace, status: TravelStatus,
              preferredID: UUID? = nil) -> PlaceMark? {
        // Observe the reload boundary even when a previously built lookup is reused. Build it
        // only when a detail view needs it, keeping ordinary reloads at their existing cost.
        _ = revision
        if firstMarkByKey == nil {
            var byKey: [String: PlaceMark] = [:]
            var byID: [UUID: PlaceMark] = [:]
            for mark in marks {
                if byID[mark.id] == nil { byID[mark.id] = mark }
                for key in Self.membershipKeys(mark) where byKey[key] == nil { byKey[key] = mark }
            }
            firstMarkByKey = byKey; marksByID = byID
        }
        let key = Self.key(place, status)
        if let preferredID {
            guard let mark = marksByID?[preferredID], Self.membershipKeys(mark).contains(key) else { return nil }
            return mark
        }
        return firstMarkByKey?[key]
    }

    /// Persist one explicitly selected visit. The UUID boundary is intentional: logical place
    /// identity is shared by repeat visits, while user-authored dates and notes belong to one row.
    /// A failed save restores only this row's draft fields and never rolls back unrelated work.
    func updateDetails(markID: UUID, startDate: Date?, endDate: Date?, note: String?,
                       dayCountOverride: Int?, displayName: String? = nil, useVisitDates: Bool? = nil) throws {
        guard let context,
              let mark = marks.first(where: { $0.id == markID }) else {
            throw NSError(
                domain: "Mapsake.MarkDetails", code: 1,
                userInfo: [NSLocalizedDescriptionKey:
                    String(localized: "This saved visit is no longer available.")]
            )
        }
        #if !os(tvOS) && !APPCLIP
        let before = BackupService.MarkDTO(mark)
        let trips = SavedTripStore.shared.trips
        #endif
        try Self.updateExactDetails(
            mark, context: context, startDate: startDate, endDate: endDate, note: note,
            dayCountOverride: dayCountOverride, displayName: displayName, useVisitDates: useVisitDates)
        #if !os(tvOS) && !APPCLIP
        TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
            id: UUID(), date: .now, title: String(localized: "Edited \(mark.name)"),
            before: [before], after: [BackupService.MarkDTO(mark)],
            tripsBefore: trips, tripsAfter: trips))
        #endif
        reload(deduplicating: false)
        Log.marks.info("Saved details for one exact visit record")
    }

    /// Save one already-resolved row without constructing an observable controller. Background
    /// command processors use this seam so their short-lived work cannot own or refault the UI's
    /// mark collection. Every draft field is restored if the single SwiftData save fails.
    static func updateExactDetails(
        _ mark: PlaceMark, context: ModelContext, startDate: Date?, endDate: Date?, note: String?,
        dayCountOverride: Int?, displayName: String? = nil, useVisitDates: Bool? = nil
    ) throws {
        #if !os(tvOS) && !APPCLIP
        let originBefore = BackupService.MarkDTO(mark)
        #endif
        let oldStart = mark.startDate
        let oldEnd = mark.endDate
        let oldNote = mark.note
        let oldOverride = mark.dayCountOverride
        let oldUsesDates = mark.usesVisitDates
        let oldName = mark.name
        let oldUpdatedAt = mark.updatedAt

        if let displayName {
            let normalizedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalizedName.isEmpty else {
                throw NSError(
                    domain: "Mapsake.MarkDetails", code: 3,
                    userInfo: [NSLocalizedDescriptionKey:
                        String(localized: "A saved place needs a display name.")]
                )
            }
            mark.name = normalizedName
        }
        let normalizedEnd = startDate.map { max($0, endDate ?? $0) }
        // Older repeat visits stored a generated day list. Retire only that exact list when
        // replacing its range, otherwise clearing the dates would resurrect the old stay.
        let generated = oldStart != startDate || (oldEnd ?? oldStart) != normalizedEnd
            ? mark.generatedVisitDays : nil
        if generated != nil { mark.presenceDays = [] }
        if let useVisitDates {
            mark.usesVisitDates = useVisitDates && startDate != nil
        } else if oldStart != startDate || (oldEnd ?? oldStart) != normalizedEnd {
            mark.usesVisitDates = startDate != nil
        }
        mark.startDate = startDate
        mark.endDate = normalizedEnd
        let normalizedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        mark.note = normalizedNote.isEmpty ? nil : normalizedNote
        mark.dayCountOverride = dayCountOverride.map { max(0, $0) }
        mark.updatedAt = .now
        #if !os(tvOS) && !APPCLIP
        let originRecords = RemoteAIProvenance.record(before: [originBefore], after: [mark], contribution: nil, context: context)
        #endif
        do {
            try context.save()
        } catch {
            #if !os(tvOS) && !APPCLIP
            for record in originRecords { context.delete(record) }
            #endif
            mark.startDate = oldStart
            mark.endDate = oldEnd
            mark.note = oldNote
            mark.dayCountOverride = oldOverride
            mark.usesVisitDates = oldUsesDates
            if let generated { mark.presenceDays = generated }
            mark.name = oldName
            mark.updatedAt = oldUpdatedAt
            Log.marks.error("Could not save exact visit details: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    /// Add a distinct occurrence of an existing place without widening or rewriting its current
    /// visit. A separate row is intentional: it keeps every previously authored date, note,
    /// source, photo count, and UUID byte-for-byte intact while allowing Travel History to show
    /// repeat visits independently.
    @discardableResult
    func addVisit(to markID: UUID, startDate: Date, endDate: Date) throws -> UUID {
        guard let context,
              let original = marks.first(where: { $0.id == markID }) else {
            throw NSError(
                domain: "Mapsake.MarkDetails", code: 2,
                userInfo: [NSLocalizedDescriptionKey:
                    String(localized: "This saved place is no longer available.")]
            )
        }
        let normalizedEnd = max(startDate, endDate)
        let visit = PlaceMark(
            status: original.status,
            kind: original.kind,
            gazetteerID: original.gazetteerID,
            name: original.name,
            subtitle: original.subtitle,
            latitude: original.latitude,
            longitude: original.longitude,
            countryISO2: original.countryISO2,
            regionCode: original.regionCode,
            continentCode: original.continentCode,
            startDate: startDate,
            endDate: normalizedEnd,
            // Retain short visit evidence for existing consumers. Long stays use their range.
            presenceDays: VisitDuration.count(from: startDate, through: normalizedEnd) <= 120
                ? presenceDays(from: startDate, to: normalizedEnd) : [],
            photoCount: 0,
            source: .manual
        )
        visit.usesVisitDates = true
        // Capture the stable value before SwiftData registers/reloads the object. Reading a newly
        // inserted model through its generated accessor after a fetch-based reload has triggered
        // an allocator crash in optimized test hosts even though the save itself succeeded.
        let visitID = visit.id
        visit.profile = original.profile ?? profile
        context.insert(visit)
        #if !os(tvOS) && !APPCLIP
        let inheritedOrigin = (try? RemoteAIProvenance.load(context: context))?
            .origin(of: BackupService.MarkDTO(original)) ?? .unknown
        let originRecords = RemoteAIProvenance.record(before: [], after: [visit], contribution: inheritedOrigin, context: context)
        #endif
        do {
            try context.save()
            #if !os(tvOS) && !APPCLIP
            TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
                id: UUID(), date: .now,
                title: String(localized: "Added another visit to \(original.name)"),
                before: [], after: [BackupService.MarkDTO(visit)],
                tripsBefore: SavedTripStore.shared.trips,
                tripsAfter: SavedTripStore.shared.trips))
            #endif
            reload(deduplicating: false)
            Log.marks.info("Added a separate visit without changing the existing place record")
            return visitID
        } catch {
            #if !os(tvOS) && !APPCLIP
            for record in originRecords { context.delete(record) }
            #endif
            context.delete(visit)
            Log.marks.error("Could not add separate visit: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    func count(kind: PlaceKind, status: TravelStatus) -> Int {
        kindCountCache["\(kind.rawValue)|\(status.rawValue)"] ?? 0
    }

    /// Distinct places of a kind across the given statuses, optionally filtered to a
    /// continent (by the mark's country). Used by the Passport's combined lens + region
    /// selector; dedupes a place marked in multiple lenses.
    func count(kind: PlaceKind, statuses: Set<String>, continent cc: String?) -> Int {
        var seen = Set<String>()
        for m in marks where m.kindRaw == kind.rawValue && statuses.contains(m.statusRaw) {
            if let cc, GazetteerService.shared.continentByISO2[m.countryISO2 ?? ""] != cc { continue }
            seen.insert(m.gazetteerID ?? m.name)
        }
        return seen.count
    }

    /// Distinct countries reached in a lens — rolled up from ANY mark's countryISO2
    /// (a city/region/airport counts its country). Shared by Atlas, Passport, and Record
    /// so the "countries" number is identical everywhere.
    func countryCodes(status: TravelStatus) -> Set<String> {
        countryCodeCache[status.rawValue] ?? []
    }

    /// Countries visited or lived in. Next marks are plans, so they are never counted as reached.
    func reachedCountryCodes() -> Set<String> {
        countryCodes(status: .visited).union(countryCodes(status: .lived))
    }

    /// Gazetteer region ids (e.g. "US.CA") marked in a lens, for filling states on the map.
    func regionCodes(status: TravelStatus) -> Set<String> {
        regionCodeCache[status.rawValue] ?? []
    }

    func total(status: TravelStatus) -> Int {
        marks.reduce(0) { $0 + ($1.statusRaw == status.rawValue ? 1 : 0) }
    }

    /// Distinct *places* in a lens, ignoring the ancestors that marking cascades up into. Marking
    /// a region (e.g. "New Jersey") also marks its country + continent, so a naive count over-counts
    /// "places you've lived." A place counts only as a leaf: a continent is never a place; a country
    /// is skipped when a finer (region/city) mark of the same lens rolls up into it; a region is
    /// skipped when a city does. Used by the "lived in N places" / "N places next" achievements.
    func leafPlaceCount(status: TravelStatus) -> Int {
        let lens = marks.filter { $0.statusRaw == status.rawValue }
        let countriesWithFiner = Set(lens
            .filter { $0.kindRaw == PlaceKind.region.rawValue || $0.kindRaw == PlaceKind.city.rawValue }
            .compactMap { $0.countryISO2.map(normalizedISO2(_:)) })
        let regionsWithFiner = Set(lens
            .filter { $0.kindRaw == PlaceKind.city.rawValue }
            .compactMap(\.regionCode))
        var count = 0
        for m in lens {
            switch m.kind {
            case .continent: continue
            case .country:
                if let iso = m.countryISO2.map(normalizedISO2(_:)), countriesWithFiner.contains(iso) { continue }
                count += 1
            case .region:
                if let id = m.gazetteerID, regionsWithFiner.contains(id) { continue }
                count += 1
            default:
                count += 1
            }
        }
        return count
    }

    func marks(status: TravelStatus) -> [PlaceMark] {
        marks.filter { $0.statusRaw == status.rawValue }
    }

    /// All visits to this place in the same lens, including repeat visits with distinct IDs.
    func visits(to mark: PlaceMark) -> [PlaceMark] {
        let identity = CanonicalPlaceResolver.placeIdentity(mark, includeDates: false)
        return marks.filter {
            $0.kindRaw == mark.kindRaw && $0.statusRaw == mark.statusRaw
                && CanonicalPlaceResolver.placeIdentity($0, includeDates: false) == identity
        }
    }

    // MARK: Mutations

    func toggle(_ place: GazetteerPlace, _ status: TravelStatus) {
        guard let context else { return }
        let key = Self.key(place, status)
        #if !os(tvOS) && !APPCLIP
        var before: [BackupService.MarkDTO] = []
        let trips = SavedTripStore.shared.trips
        let blacklistBefore = RecordSettings.blacklist
        #endif
        var inserted: [PlaceMark] = []
        let plannedRemoval = status == .next ? NextVisitCompletion.removalScope(place, in: marks) : []
        let wasMarked = !plannedRemoval.isEmpty || marks.contains { Self.membershipKeys($0).contains(key) }
        if !plannedRemoval.isEmpty {
            #if !os(tvOS) && !APPCLIP
            before = plannedRemoval.map(BackupService.MarkDTO.init)
            #endif
            plannedRemoval.forEach { context.delete($0) }
            Log.marks.info("Removed \(plannedRemoval.count) planned mark(s), including parent roll-up")
        } else if let existing = marks.first(where: { Self.membershipKeys($0).contains(key) }) {
            #if !os(tvOS) && !APPCLIP
            before = [BackupService.MarkDTO(existing)]
            #endif
            context.delete(existing)
            Log.marks.info("Unmarked \(place.kind.rawValue, privacy: .public) \(place.name, privacy: .public) as \(status.rawValue, privacy: .public)")
        } else {
            inserted.append(insertMark(for: place, status: status, context: context))
            // Cascade: marking a city/region also marks the region (for cities), country,
            // and continent it belongs to — so the parent place is selected automatically.
            // We only add missing ancestors and never remove them on un-toggle.
            var cascaded = 0
            for ancestor in ancestors(of: place) where !keys.contains(Self.key(ancestor, status)) {
                inserted.append(insertMark(for: ancestor, status: status, context: context))
                cascaded += 1
            }
            // Manually marking a place overrides a prior exclusion, so it sticks.
            #if !os(tvOS) && !APPCLIP
            clearExclusion(for: place)
            #endif
            Log.marks.info("Marked \(place.kind.rawValue, privacy: .public) \(place.name, privacy: .public) as \(status.rawValue, privacy: .public) (+\(cascaded) ancestors)")
            if status != .next {
                let completed = NextVisitCompletion.completed(in: marks,
                    evidence: NextVisitCompletion.evidence(for: [place], date: .now))
                #if !os(tvOS) && !APPCLIP
                before += completed.map(BackupService.MarkDTO.init)
                #endif
                completed.forEach { context.delete($0) }
                Log.marks.info("Completed \(completed.count) planned mark(s) with a manual visit")
            }
        }
        #if !os(tvOS) && !APPCLIP
        RemoteAIProvenance.record(before: [], after: inserted, contribution: .independent, context: context)
        #endif
        do {
            try context.save()
            #if !os(tvOS) && !APPCLIP
            let after = inserted.map(BackupService.MarkDTO.init)
            let entry = TravelChangeHistory.Entry(
                id: UUID(), date: .now,
                title: !wasMarked
                    ? String(localized: "Marked \(place.name) as \(status.title)")
                    : String(localized: "Removed \(place.name) from \(status.title)"),
                before: before, after: after, tripsBefore: trips, tripsAfter: trips,
                blacklistBefore: blacklistBefore, blacklistAfter: RecordSettings.blacklist)
            TravelChangeHistoryStore.shared.record(entry)
            #endif
        } catch {
            context.rollback()
            #if !os(tvOS) && !APPCLIP
            RecordSettings.blacklist = blacklistBefore
            #endif
            Log.marks.error("Could not toggle place; no travel rows were committed: \(error.localizedDescription, privacy: .public)")
        }
        reload(deduplicating: false)
    }

    /// Batch variant of `ensureMarked`: mark many places (plus their ancestors) with ONE save +
    /// reload, instead of a full save/refetch per item (the share-inbox drain used to pay that).
    func ensureMarked(all places: [GazetteerPlace], _ status: TravelStatus, visitDate: Date? = .now) {
        do { try ensureMarkedAtomically(all: places, status, completionDate: visitDate) }
        catch { Log.marks.error("Could not mark places: \(error.localizedDescription, privacy: .public)") }
    }

    /// Number of directly selected records whose existing dates differ from `range`. Implicit
    /// country/region/continent ancestors are deliberately ignored: Draw dates describe the places
    /// the user checked, not every hierarchy row Mapsake adds for map roll-up.
    func dateConflictCount(
        for places: [GazetteerPlace], status: TravelStatus, range: MarkDateRange
    ) -> Int {
        // Avoid building the full lookup for a single selection. Both paths use the
        // newest matching mark, including legacy places with a canonical alias.
        let scanSingle = places.count == 1 && firstMarkByKey == nil
        var seen = Set<String>()
        return places.reduce(into: 0) { count, place in
            let key = Self.key(place, status)
            guard seen.insert(key).inserted else { return }
            let match = scanSingle
                ? marks.first(where: { Self.membershipKeys($0).contains(key) })
                : mark(for: place, status: status)
            guard let existing = match, existing.startDate != nil || existing.endDate != nil else { return }
            let existingStart = existing.startDate
            let existingEnd = existing.endDate ?? existing.startDate
            if existingStart != range.start || existingEnd != range.end { count += 1 }
        }
    }

    /// Commit a reviewed batch in one SwiftData save. No stored mark is changed while the user is
    /// drawing or editing the review list; a failed save restores date edits and cancels only this
    /// batch's inserted models. Dates apply to directly selected places, never implicit ancestors.
    func ensureMarkedAtomically(
        all places: [GazetteerPlace], _ status: TravelStatus,
        dateRange: MarkDateRange? = nil,
        existingDatePolicy: ExistingMarkDatePolicy = .preserveExisting,
        completionDate: Date? = .now,
        tripPlanUpdate: TripPlanVisitUpdate? = nil,
        listUpdate: (key: String, payload: Data, expected: PersonalizationRevision)? = nil
    ) throws {
        guard let context else {
            if tripPlanUpdate != nil || listUpdate != nil { throw TripPlanStore.Failure.invalid }
            return
        }
        // Check the revision before touching any places, whether scheduling or recording a visit.
        var planRecord: SyncedConfigurationRecord?
        var planRecordBefore: (payload: Data?, updatedAt: Date, isDeleted: Bool)?
        var configuration = listUpdate
        if let update = tripPlanUpdate {
            configuration = (TripPlanStore.key(update.plan.id), try TripPlanStore.encoded(update.plan), update.expected)
        }
        if let update = configuration {
            let payload = update.payload, key = update.key
            let rows = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>(predicate: #Predicate { $0.key == key }))
            let previous = TravelPersonalization.winners(rows)[key]
            guard PersonalizationRevision(previous) == update.expected else { throw PersonalizationError.changedSinceEditing }
            // Reuse the existing record, as other private edits do. Completing many stops
            // must not accumulate a full copy of the itinerary for every visit.
            if let previous {
                planRecordBefore = (previous.payload, previous.updatedAt, previous.isDeleted)
                planRecord = previous
            } else {
                planRecord = SyncedConfigurationRecord(key: key, payload: payload)
                context.insert(planRecord!)
            }
            planRecord!.payload = payload
            planRecord!.isDeleted = false
            planRecord!.updatedAt = max(.now, (planRecordBefore?.updatedAt ?? .distantPast).addingTimeInterval(0.001))
        }
        var working = keys
        var added = 0
        var inserted: [PlaceMark] = []
        var markByKey: [String: PlaceMark] = [:]
        for mark in marks {
            // A later calendar import can have a separate Next row for this same destination.
            let owned = tripPlanUpdate?.reschedulableIDs.contains(mark.id) == true
            for key in Self.membershipKeys(mark) where markByKey[key] == nil || owned {
                markByKey[key] = mark
            }
        }
        for place in places {
            for candidate in [place] + ancestors(of: place) {
                let key = Self.key(candidate, status)
                guard !working.contains(key) else { continue }
                working.insert(key)
                let mark = insertMark(for: candidate, status: status, context: context)
                inserted.append(mark)
                markByKey[key] = mark
                added += 1
            }
        }

        // Capture every changed value so a failed save cannot leave a half-edited record in the
        // shared context. A selected country that was inserted earlier as a city's ancestor is still
        // considered direct when it appears in `places` and can therefore receive the chosen dates.
        var changedDates: [(mark: PlaceMark, start: Date?, end: Date?, usesDates: Bool?,
                            override: Int?, generated: [Date]?, updatedAt: Date)] = []
        var plannedIDs: [UUID] = []
        #if !os(tvOS) && !APPCLIP
        var originBeforeDates: [BackupService.MarkDTO] = []
        let insertedIDs = Set(inserted.map(\.id))
        #endif
        if let dateRange {
            var datedKeys = Set<String>()
            for place in places {
                let key = Self.key(place, status)
                guard datedKeys.insert(key).inserted, let mark = markByKey[key] else { continue }
                let alreadyDated = mark.startDate != nil || mark.endDate != nil
                if status == .next, let update = tripPlanUpdate {
                    // A cleared date or a manual duration is also an edit. Only fill a blank
                    // destination or move the exact dates the planner previously assigned.
                    let blank = !alreadyDated && mark.usesVisitDates == nil && mark.dayCountOverride == nil
                        && mark.source == .manual && mark.presenceDays.isEmpty && mark.photoCount == 0
                    guard blank || update.reschedulableIDs.contains(mark.id) else { continue }
                    plannedIDs.append(mark.id)
                } else if alreadyDated && existingDatePolicy != .replaceExisting { continue }
                guard mark.dayCountOverride != nil || !mark.hasVisitRange || mark.startDate != dateRange.start
                        || (mark.endDate ?? mark.startDate) != dateRange.end else {
                    continue
                }
                let generated = mark.generatedVisitDays
                changedDates.append((mark, mark.startDate, mark.endDate, mark.usesVisitDates,
                                     mark.dayCountOverride, generated, mark.updatedAt))
                #if !os(tvOS) && !APPCLIP
                if !insertedIDs.contains(mark.id) { originBeforeDates.append(BackupService.MarkDTO(mark)) }
                #endif
                mark.startDate = dateRange.start
                mark.endDate = dateRange.end
                mark.usesVisitDates = true
                mark.dayCountOverride = nil
                if generated != nil { mark.presenceDays = [] }
                mark.updatedAt = .now
            }
        }

        let visitDate = dateRange?.end ?? completionDate
        let evidence = visitDate.map { NextVisitCompletion.evidence(for: places, date: $0) } ?? []
        let completed = status == .next ? [] : NextVisitCompletion.completed(in: marks, evidence: evidence)
        #if !os(tvOS) && !APPCLIP
        let plansBefore = completed.map(BackupService.MarkDTO.init)
        #endif
        guard added > 0 || !changedDates.isEmpty || !completed.isEmpty || planRecord != nil else {
            #if !os(tvOS) && !APPCLIP
            for place in places { clearExclusion(for: place) }
            #endif
            return
        }
        completed.forEach { context.delete($0) }
        #if !os(tvOS) && !APPCLIP
        var originRecords = RemoteAIProvenance.record(before: [], after: inserted, contribution: .independent, context: context)
        originRecords += RemoteAIProvenance.record(before: originBeforeDates,
            after: changedDates.map(\.mark).filter { !insertedIDs.contains($0.id) }, contribution: nil, context: context)
        #endif
        do {
            if status == .next, var plan = tripPlanUpdate?.plan, let dateRange {
                plan.nextDates = TripPlan.NextDates(start: dateRange.start, end: dateRange.end, markIDs: plannedIDs)
                planRecord?.payload = try TripPlanStore.encoded(plan)
            }
            try context.save()
        } catch {
            if let planRecord {
                if let before = planRecordBefore {
                    planRecord.payload = before.payload
                    planRecord.updatedAt = before.updatedAt
                    planRecord.isDeleted = before.isDeleted
                } else { context.delete(planRecord) }
            }
            #if !os(tvOS) && !APPCLIP
            for record in originRecords { context.delete(record) }
            #endif
            // Save is transactional. Cancel only this batch's new models so unrelated pending
            // edits in the shared context are never discarded by a broad rollback.
            for changed in changedDates {
                changed.mark.startDate = changed.start
                changed.mark.endDate = changed.end
                changed.mark.usesVisitDates = changed.usesDates
                changed.mark.dayCountOverride = changed.override
                if let generated = changed.generated { changed.mark.presenceDays = generated }
                changed.mark.updatedAt = changed.updatedAt
            }
            for mark in inserted { context.delete(mark) }
            for mark in completed { context.insert(mark) }
            reload(deduplicating: false)
            throw error
        }
        #if !os(tvOS) && !APPCLIP
        for place in places { clearExclusion(for: place) }
        if planRecord != nil {
            UserDefaults.standard.removeObject(forKey: "export.lastSignature")
        }
        if status == .next, let planRecord, let update = configuration {
            let title = listUpdate == nil ? String(localized: "Save trip plan") : String(localized: "Save list")
            let additions = listUpdate == nil ? [] : inserted.map(BackupService.MarkDTO.init)
            TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
                id: UUID(), date: .now, title: title,
                before: originBeforeDates, after: additions + changedDates.compactMap {
                    insertedIDs.contains($0.mark.id) ? nil : BackupService.MarkDTO($0.mark)
                }, tripsBefore: [], tripsAfter: [],
                personalization: PersonalizationUndo(key: planRecord.key, before: update.expected.payload,
                                                     after: PersonalizationRevision(planRecord))))
        }
        if !plansBefore.isEmpty {
            let trips = SavedTripStore.shared.trips
            TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
                id: UUID(), date: .now, title: String(localized: "Completed planned visits"),
                before: plansBefore, after: [], tripsBefore: trips, tripsAfter: trips))
        }
        #endif
        Log.marks.info("Atomically saved \(places.count, privacy: .public) reviewed place(s) as \(status.rawValue, privacy: .public) (+\(added, privacy: .public) marks, \(changedDates.count, privacy: .public) dated)")
        reload(deduplicating: false)
    }

    /// Ensure a place and its ancestors are marked with `status`, adding only what's missing (never
    /// un-toggling). Used when picking a home location auto-adds it (and its region + country) to "lived".
    func ensureMarked(_ place: GazetteerPlace, _ status: TravelStatus) {
        ensureMarked(all: [place], status)
    }

    @discardableResult
    private func insertMark(for place: GazetteerPlace, status: TravelStatus,
                            context: ModelContext) -> PlaceMark {
        Self.insertManualMark(for: place, status: status, profile: profile, context: context)
    }

    @discardableResult
    static func insertManualMark(
        for place: GazetteerPlace, status: TravelStatus, profile: Profile?, context: ModelContext
    ) -> PlaceMark {
        let mark = PlaceMark(
            status: status,
            kind: place.kind,
            gazetteerID: place.rawID,
            name: place.name,
            subtitle: place.subtitle.isEmpty ? nil : place.subtitle,
            latitude: place.latitude,
            longitude: place.longitude,
            countryISO2: place.countryISO2,
            regionCode: place.regionCode,
            continentCode: place.continentCode,
            source: .manual
        )
        mark.profile = profile
        context.insert(mark)
        return mark
    }

    /// Add reviewed places and missing hierarchy rows in one save without ever rewriting an
    /// existing visit. Like the instance batch API, new visits complete matching older plans in
    /// the same transaction. Existing visited/lived metadata stays untouched.
    @discardableResult
    static func insertNewPlacesAtomically(
        _ places: [GazetteerPlace], status: TravelStatus, dateRange: MarkDateRange?, note: String?,
        existing: [PlaceMark], profile: Profile?, context: ModelContext
    ) throws -> [PlaceMark] {
        var working = Set(existing.flatMap(membershipKeys))
        var inserted: [PlaceMark] = []
        var directByKey: [String: PlaceMark] = [:]
        for place in places {
            for candidate in [place] + resolvedAncestors(of: place) {
                let key = Self.key(candidate, status)
                guard !working.contains(key) else { continue }
                working.insert(key)
                let mark = insertManualMark(
                    for: candidate, status: status, profile: profile, context: context)
                inserted.append(mark)
                if candidate.rawID == place.rawID && candidate.kind == place.kind {
                    directByKey[key] = mark
                }
            }
        }
        let normalizedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        for place in places {
            guard let mark = directByKey[key(place, status)] else { continue }
            if let dateRange {
                mark.startDate = dateRange.start
                mark.endDate = dateRange.end
                mark.usesVisitDates = true
            }
            mark.note = normalizedNote?.isEmpty == false ? normalizedNote : nil
            mark.updatedAt = .now
        }
        guard !inserted.isEmpty else { return [] }
        #if !os(tvOS) && !APPCLIP
        let originRecords = RemoteAIProvenance.record(before: [], after: inserted, contribution: .independent, context: context)
        #endif
        let completed = status == .next ? [] : NextVisitCompletion.completed(in: existing,
            evidence: NextVisitCompletion.evidence(for: places, date: dateRange?.end ?? .now))
        #if !os(tvOS) && !APPCLIP
        let plansBefore = completed.map(BackupService.MarkDTO.init)
        #endif
        completed.forEach { context.delete($0) }
        do {
            try context.save()
        } catch {
            #if !os(tvOS) && !APPCLIP
            for record in originRecords { context.delete(record) }
            #endif
            for mark in inserted { context.delete(mark) }
            for mark in completed { context.insert(mark) }
            throw error
        }
        #if !os(tvOS) && !APPCLIP
        for place in places { clearExclusionForExplicitMark(place) }
        if !plansBefore.isEmpty {
            let trips = SavedTripStore.shared.trips
            TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
                id: UUID(), date: .now, title: String(localized: "Completed planned visits"),
                before: plansBefore, after: [], tripsBefore: trips, tripsAfter: trips))
        }
        #endif
        return inserted
    }

    /// The parent places a city, custom place, or region rolls up into
    /// (region → country → continent), resolved from the gazetteer.
    func ancestors(of place: GazetteerPlace) -> [GazetteerPlace] {
        Self.resolvedAncestors(of: place)
    }

    static func resolvedAncestors(of place: GazetteerPlace) -> [GazetteerPlace] {
        let gaz = GazetteerService.shared
        var out: [GazetteerPlace] = []
        func addCountryAndContinent(_ iso: String?) {
            guard let iso, !iso.isEmpty, let country = gaz.country(iso2: iso) else { return }
            out.append(country)
            if let cc = country.continentCode, !cc.isEmpty, let cont = gaz.continent(code: cc) {
                out.append(cont)
            }
        }
        switch place.kind {
        case .airport:
            let airport = gaz.airport(iata: place.rawID) ?? gaz.airport(icao: place.rawID) ?? place
            if let city = gaz.city(forAirport: airport) {
                out.append(city)
                if let code = city.regionCode, let region = gaz.region(code: code) { out.append(region) }
            } else if let code = airport.regionCode, let region = gaz.region(code: code),
                      region.countryISO2 == airport.countryISO2 {
                out.append(region)
            }
            addCountryAndContinent(airport.countryISO2)
        case .city, .custom:
            if let rc = place.regionCode, !rc.isEmpty, let region = gaz.region(code: rc) { out.append(region) }
            addCountryAndContinent(place.countryISO2)
        case .region:
            addCountryAndContinent(place.countryISO2)
        case .country:
            // Marking a country selects its continent too (so a continent shows
            // selected when any of its countries is) — mirroring region/city cascade.
            let iso = place.countryISO2 ?? place.rawID
            if let country = gaz.country(iso2: iso), let cc = country.continentCode, !cc.isEmpty,
               let cont = gaz.continent(code: cc) {
                out.append(cont)
            }
        default:
            break
        }
        return out
    }

    /// Delete exactly the selected stored record. This method never cascades into a country or
    /// region's descendants. Whole-country removal is a separate, explicitly named operation.
    func delete(_ mark: PlaceMark) {
        guard let context else { return }
        #if !os(tvOS) && !APPCLIP
        let before = BackupService.MarkDTO(mark)
        let trips = SavedTripStore.shared.trips
        let blacklistBefore = RecordSettings.blacklist
        #endif
        Log.marks.info("Deleting exact \(mark.kindRaw, privacy: .public) record \(mark.name, privacy: .public) (\(mark.statusRaw, privacy: .public))")
        #if !os(tvOS) && !APPCLIP
        // Only derived/imported places need an exact exclusion to remain removed after a rebuild.
        // Manual records are user-owned and must not poison future imports when deleted.
        if ImportExclusionDeletionPolicy.shouldCreateExclusion(deleting: mark, among: marks),
           let id = mark.gazetteerID, !id.isEmpty {
            RecordSettings.addToBlacklist(mark.kind, id: id, name: mark.name)
        } else if mark.source != .manual {
            Log.marks.info("Deleted one duplicate derived row without excluding its remaining place")
        }
        #endif
        context.delete(mark)
        do {
            try context.save()
            #if !os(tvOS) && !APPCLIP
            TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
                id: UUID(), date: .now, title: String(localized: "Deleted \(before.name)"),
                before: [before], after: [], tripsBefore: trips, tripsAfter: trips,
                blacklistBefore: blacklistBefore, blacklistAfter: RecordSettings.blacklist))
            #endif
        } catch {
            context.rollback()
            #if !os(tvOS) && !APPCLIP
            RecordSettings.blacklist = blacklistBefore
            #endif
            Log.marks.error("Could not delete exact place; no travel rows were committed: \(error.localizedDescription, privacy: .public)")
        }
        reload(deduplicating: false)
    }

    func deleteAll() {
        guard let context else { return }
        Log.marks.info("Deleting ALL \(self.marks.count) marks")
        for mark in marks { context.delete(mark) }
        try? context.delete(model: PhotoImportBatch.self)
        context.saveLogging()
        // Passport stamps + books aren't tied to the Profile relationship, so wipe them explicitly.
        #if !os(tvOS) && !APPCLIP
        StampStore.deleteAll(in: context)
        TravelDataCleanup.clearLocalArtifacts()
        #endif
        reload(deduplicating: false)
    }

    /// Remove any "Test imports" marks whose 10-minute window has elapsed. Deletes them DIRECTLY (not
    /// via `delete(_:)`), so a test never adds those places to the photo blacklist and suppresses them
    /// from a real future import. See TestImportStore + the Advanced "Test imports" toggle.
    func purgeExpiredTestImports() {
        // Imports (and so test imports) only exist in the full app; tvOS / the App Clip are read-only
        // and don't include TestImportStore, so this is a no-op there.
        #if !os(tvOS) && !APPCLIP
        guard let context else { return }
        let expired = Set(TestImportStore.takeExpired())
        guard !expired.isEmpty else { return }
        let victims = marks.filter { expired.contains($0.id) }
        guard !victims.isEmpty else { return }
        for v in victims { context.delete(v) }
        context.saveLogging()
        reload(deduplicating: false)
        Log.imports.info("Test imports: removed \(victims.count, privacy: .public) expired marks")
        #endif
    }

    /// True while a photo-map rebuild is running (drives a progress indicator on Record Settings).
    var rebuildingPhotos = false

    // Photo-map rebuild relies on PhotoKit (ImportEngine / PhotoMetadataStore), absent on the
    // read-only tvOS viewer + App Clip, so it's compiled out there.
    #if !os(tvOS) && !APPCLIP
    /// Explicitly include a photo-backed region without saving or rolling back unrelated edits.
    /// A separate, non-autosaving context owns the entire insertion transaction. Preferences and
    /// derived coverage are changed only after that transaction succeeds.
    @discardableResult
    func includePhotoBackedRegion(
        _ issue: AtlasPhotoExclusionIssue,
        save: (ModelContext) throws -> Void = { try $0.save() }
    ) -> Bool {
        guard let context, let locales = issue.targetedRestorationLocales else { return false }
        guard RecordSettings.blacklist[issue.key] != nil else { return true }

        let operationContext = ModelContext(context.container)
        operationContext.autosaveEnabled = false
        do {
            let existing = try operationContext.fetch(FetchDescriptor<PlaceMark>())
            var operationProfile: Profile?
            if let profile {
                let profileID = profile.id
                operationProfile = try operationContext.fetch(FetchDescriptor<Profile>(
                    predicate: #Predicate { $0.id == profileID })).first
                guard operationProfile != nil else {
                    Log.marks.error("Region Include deferred because its profile has not been saved")
                    return false
                }
            }
            // Reserve logical places represented by pending UI edits too, but never attach a
            // model owned by the UI context to the operation's graph.
            let pendingModels = context.insertedModelsArray + context.changedModelsArray
                + context.deletedModelsArray
            let pendingMarks = pendingModels.compactMap { $0 as? PlaceMark }
            let reserved = Set(pendingMarks.filter { $0.status == .visited }.map {
                "\($0.kindRaw):\(($0.gazetteerID ?? "").uppercased())"
            })
            let missing = locales.filter {
                !reserved.contains("\($0.kind.rawValue):\($0.gazetteerID.uppercased())")
            }
            _ = ImportEngine.addMissingPhotoMarks(
                missing, into: operationContext, existing: existing, profile: operationProfile)
            try save(operationContext)
        } catch {
            operationContext.rollback()
            Log.marks.error(
                "Could not restore photo-backed region; exclusion and UI drafts were preserved: \(error.localizedDescription, privacy: .public)")
            return false
        }

        RecordSettings.removeFromBlacklist(issue.key)
        var covered = PhotoDerivedPlaceStore.load()
        covered.formUnion(locales.map { "\($0.kind.rawValue):\($0.gazetteerID)" })
        PhotoDerivedPlaceStore.save(covered)
        reload()
        Log.marks.info(
            "Restored explicitly included photo-backed region from \(issue.photoCount, privacy: .public) cached photo(s)")
        return true
    }

    /// Recompute photo-derived marks under the current filters. Expensive derivation runs off
    /// the main actor; only the SwiftData apply and reload remain on it.
    func rebuildPhotoMap() async {
        guard let context else { return }
        rebuildingPhotos = true
        defer { rebuildingPhotos = false }
        let derivation = await Task.detached(priority: .userInitiated) { ImportEngine.derivePhotoMarks() }.value
        guard let derived = derivation else {
            Log.marks.debug("Photo-map rebuild skipped (no photo cache)")
            return
        }
        Log.measure("photoMap.rebuild") {
            ImportEngine.applyPhotoMarks(derived, into: context, existing: marks, profile: profile)
            context.saveLogging()
            reload()
        }
        PhotoDerivedPlaceStore.save(derived.coveredKeys)
        // Belt-and-braces: drop any non-manual mark for an excluded place that slipped through
        // (e.g. a non-photo import or a CloudKit-restored mark the photo rebuild won't touch).
        enforceExcludeList()
        Log.marks.info("Photo-map rebuild complete: \(self.marks.count) marks")
    }

    /// Delete every non-manual mark the user has excluded (matched by the exact place, its country,
    /// or its continent), so an excluded place can't linger or be resurrected by a re-import or a
    /// CloudKit restore. Manual marks are explicit user intent and are never touched. No-op when the
    /// exclude list is empty or nothing matches. Saves + reloads only when it removed something.
    func enforceExcludeList() {
        guard let context else { return }
        let blacklist = RecordSettings.blacklist
        guard !blacklist.isEmpty else { return }
        let countries = Set(RecordSettings.blacklistedCountryISOs.map(normalizedISO2(_:)))
        let continents = RecordSettings.blacklistedContinents
        let gaz = GazetteerService.shared
        var removed = 0
        for m in marks where m.source != .manual {
            let exact = blacklist[RecordSettings.blacklistKey(m.kind, m.gazetteerID ?? "")] != nil
            let iso = m.countryISO2.map(normalizedISO2(_:))
            let byCountry = iso.map(countries.contains) ?? false
            let cc = m.continentCode ?? iso.flatMap { gaz.continentByISO2[$0] }
            let byContinent = cc.map(continents.contains) ?? false
            if exact || byCountry || byContinent {
                context.delete(m)
                removed += 1
            }
        }
        guard removed > 0 else { return }
        context.saveLogging()
        reload()
        Log.marks.info("Enforced exclude list: removed \(removed, privacy: .public) excluded mark(s)")
    }

    /// Manually marking / adding a place overrides a prior exclusion: drop it (and its country) from
    /// the exclude list so the mark sticks and `enforceExcludeList` won't prune it.
    private func clearExclusion(for place: GazetteerPlace) {
        Self.clearExclusionForExplicitMark(place)
    }

    static func clearExclusionForExplicitMark(_ place: GazetteerPlace) {
        RecordSettings.clearFromBlacklist(place.kind, id: place.rawID)
        let iso = (place.countryISO2 ?? (place.kind == .country ? place.rawID : nil)).map(normalizedISO2(_:))
        if let iso, !iso.isEmpty { RecordSettings.clearFromBlacklist(.country, id: iso) }
    }

    /// Remove a whole country from the map in a lens, even when there is no country-level mark (only
    /// child cities/airports): exclude the country (durable, so imports + CloudKit can't resurrect
    /// it) and delete every mark inside it for that lens. Re-marking the country clears the exclusion.
    func removeCountry(iso2: String, name: String, status: TravelStatus) {
        guard let context else { return }
        let iso = normalizedISO2(iso2)
        guard !iso.isEmpty else { return }
        let blacklistBefore = RecordSettings.blacklist
        let trips = SavedTripStore.shared.trips
        let victims = marks.filter {
            $0.status == status && CanonicalPlaceResolver.effectiveCountryISO2($0) == iso
        }
        let before = victims.map(BackupService.MarkDTO.init)
        // A wish-list removal is not permission to suppress actual visits from any source.
        if status != .next { RecordSettings.addToBlacklist(.country, id: iso, name: name) }
        for v in victims { context.delete(v) }
        do {
            try context.save()
            TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
                id: UUID(), date: .now,
                title: String(localized: "Removed \(name) from \(status.title)"),
                before: before, after: [], tripsBefore: trips, tripsAfter: trips,
                blacklistBefore: blacklistBefore, blacklistAfter: RecordSettings.blacklist))
        } catch {
            for mark in victims { context.insert(mark) }
            RecordSettings.blacklist = blacklistBefore
            Log.marks.error("Country removal failed: \(error.localizedDescription, privacy: .public)")
            reload(deduplicating: false)
            return
        }
        reload(deduplicating: false)
        Log.marks.info("Removed country \(iso, privacy: .public) from \(status.rawValue, privacy: .public) (\(victims.count, privacy: .public) mark(s))")
    }

    #endif

    // MARK: Keys

    static func key(_ mark: PlaceMark) -> String {
        "\(mark.kindRaw):\(mark.gazetteerID ?? ""):\(mark.statusRaw)"
    }

    /// Stored identity plus a read-only canonical compatibility identity for an old coordinate-less
    /// row. Keeping this in one seam prevents Atlas, Record, date editing, and toggle behavior from
    /// disagreeing or creating a second row merely because an import used a localized spelling.
    static func membershipKeys(_ mark: PlaceMark) -> [String] {
        var values = [key(mark)]
        if mark.gazetteerID?.isEmpty != false,
           let place = CanonicalPlaceResolver.place(for: mark) {
            values.append(key(place, mark.status))
        }
        return values
    }

    static func key(_ place: GazetteerPlace, _ status: TravelStatus) -> String {
        "\(place.kind.rawValue):\(place.rawID):\(status.rawValue)"
    }
}

// MARK: - TravelDataSource (so Passport / Achievements / Globe render "me" the same
// way they render a friend's shared snapshot). The query methods already exist above;
// these two derived totals match the friend snapshot's.
extension MarkController: TravelDataSource {
    var markCount: Int { marks.count }
    var totalPhotos: Int {
        marks.filter { $0.kindRaw == PlaceKind.country.rawValue }.reduce(0) { $0 + $1.photoCount }
    }
    var maxDaysAtLocale: Int { marks.map(\.daysSpent).max() ?? 0 }

    func countryDateRange(iso2: String, status: TravelStatus) -> (start: Date, end: Date)? {
        let target = normalizedISO2(iso2)
        let ms = marks.filter { $0.statusRaw == status.rawValue && normalizedISO2($0.countryISO2 ?? "") == target }
        var starts: [Date] = []
        var ends: [Date] = []
        for m in ms {
            if let s = m.startDate { starts.append(s); ends.append(m.endDate ?? s) }
            else if let lo = m.presenceDays.min() { starts.append(lo); ends.append(m.presenceDays.max() ?? lo) }
        }
        guard let lo = starts.min(), let hi = ends.max() else { return nil }
        return (lo, hi)
    }

    /// Exact leaf-place evidence for coordinate achievements. Cascaded country and region marks
    /// carry representative centroids, not proof the user visited that coordinate, so they are
    /// intentionally excluded.
    func achievementEvidence(status: TravelStatus) -> [AchievementEvidencePoint] {
        marks.compactMap { mark in
            guard mark.status == status,
                  mark.kind == .city || mark.kind == .airport || mark.kind == .custom,
                  let latitude = mark.latitude, let longitude = mark.longitude else { return nil }
            let date = mark.startDate ?? mark.presenceDays.min()
            return AchievementEvidencePoint(
                latitude: latitude, longitude: longitude,
                countryISO2: mark.countryISO2, regionCode: mark.regionCode,
                cityID: mark.kind == .city ? (mark.gazetteerID ?? mark.name) : nil,
                date: date, altitudeMeters: nil, isPhoto: false)
        }
    }

    /// Build all mark-derived achievement evidence in one pass. The previous per-country date
    /// lookup rescanned the full mark collection for every visited country.
    func achievementExplorerInput(status: TravelStatus) -> AchievementExplorerInput {
        let countries = countryCodes(status: status)
        var dates: [String: AchievementEvidenceDateRange] = [:]
        var points: [AchievementEvidencePoint] = []
        points.reserveCapacity(marks.count)

        for mark in marks where mark.status == status {
            if let rawISO = mark.countryISO2 {
                let iso = normalizedISO2(rawISO)
                if !iso.isEmpty {
                    if let start = mark.startDate {
                        dates[iso, default: .init()].include(start)
                        dates[iso, default: .init()].include(mark.endDate ?? start)
                    } else {
                        dates[iso, default: .init()].include(mark.presenceDays.min())
                        dates[iso, default: .init()].include(mark.presenceDays.max())
                    }
                }
            }

            guard mark.kind == .city || mark.kind == .airport || mark.kind == .custom,
                  let latitude = mark.latitude, let longitude = mark.longitude else { continue }
            points.append(AchievementEvidencePoint(
                latitude: latitude, longitude: longitude,
                countryISO2: mark.countryISO2, regionCode: mark.regionCode,
                cityID: mark.kind == .city ? (mark.gazetteerID ?? mark.name) : nil,
                date: mark.startDate ?? mark.presenceDays.min(),
                altitudeMeters: nil, isPhoto: false))
        }
        return AchievementExplorerInput(
            countries: countries, countryDates: dates, points: points)
    }
}
