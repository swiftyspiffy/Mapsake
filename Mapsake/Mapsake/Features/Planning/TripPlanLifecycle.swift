#if !os(tvOS) && !APPCLIP
import SwiftUI
import SwiftData
import OSLog

/// Connects an itinerary to the rest of the atlas: its destinations on the Next map while the trip
/// is ahead, and its completed visits in Trips once it ends. Neither direction removes a mark,
/// changes an existing visit date, or saves a stop nobody completed.
enum TripPlanLifecycle {
    /// Linked destinations not yet reached since the plan began. Editing an itinerary mid-trip
    /// must not put a place already visited on this trip back onto Next.
    static func pendingNextPlaces(for plan: TripPlan, marks: [PlaceMark], now: Date = .now) -> [GazetteerPlace] {
        let places = plan.places
        guard !places.isEmpty else { return [] }
        func key(_ kind: String, _ id: String) -> String { kind + ":" + id.uppercased() }
        var reached = Set(plan.stops.compactMap { stop -> String? in
            guard stop.completedAt != nil, let place = stop.place else { return nil }
            return key(place.kind.rawValue, place.rawID)
        })
        let lower = Calendar.current.startOfDay(for: plan.firstDay?.date() ?? plan.createdAt)
        if lower <= now {
            let wanted = Set(places.map { key($0.kind.rawValue, $0.rawID) })
            for mark in marks where mark.status == .visited && !mark.isDeleted {
                guard let raw = mark.gazetteerID else { continue }
                let markKey = key(mark.kindRaw, raw)
                // Decode presence days only for the itinerary's own places.
                guard wanted.contains(markKey), !reached.contains(markKey) else { continue }
                let dates = mark.presenceDays.isEmpty ? [mark.startDate, mark.endDate].compactMap { $0 } : mark.presenceDays
                if dates.contains(where: { $0 >= lower && $0 <= now }) { reached.insert(markKey) }
            }
        }
        return places.filter { !reached.contains(key($0.kind.rawValue, $0.rawID)) }
    }

    static func nextDateRange(for plan: TripPlan) -> MarkDateRange? {
        guard let start = plan.firstDay?.date(), let end = plan.lastDay?.date() else { return nil }
        return MarkDateRange(start: start, end: end)
    }

    enum SaveOutcome: Equatable {
        case added(Int)
        case unchanged
        case nothingLinked
    }

    /// Commit the dates and the plan together. A stale draft must never move a destination.
    @discardableResult
    static func save(_ plan: TripPlan, expected: PersonalizationRevision, marks: MarkController,
                     container: ModelContainer, now: Date = .now) throws -> SaveOutcome? {
        let syncNext = plan.showsInNext == true && !plan.archived && !plan.hasEnded(today: TripPlanDate(now))
        guard syncNext, !plan.places.isEmpty else {
            try TripPlanStore.save(plan, container: container, expected: expected)
            return syncNext && !plan.stops.isEmpty ? .nothingLinked : nil
        }
        return try addToNext(plan, expected: expected, marks: marks, now: now)
    }

    /// The explicit action adds every linked place. Only pending stops can move existing dates.
    @discardableResult
    static func addToNext(_ plan: TripPlan, expected: PersonalizationRevision, marks: MarkController,
                          includeReached: Bool = false, now: Date = .now) throws -> SaveOutcome {
        guard !plan.archived else { return .unchanged }
        // A place editor or sync can have committed newer dates in another SwiftData context
        // while the plan editor was open. Compare against those dates before changing anything.
        if expected.payload != nil, plan.firstDay != nil {
            marks.reload()
            if let error = marks.reloadError {
                throw NSError(domain: "Mapsake.TripPlan", code: 1, userInfo: [NSLocalizedDescriptionKey: error])
            }
        }
        var pending = pendingNextPlaces(for: plan, marks: marks.marks, now: now)
        var update = TripPlanVisitUpdate(plan: plan, expected: expected)
        if let start = plan.firstDay, start >= TripPlanDate(now), let data = expected.payload {
            let previous = try JSONDecoder().decode(TripPlan.self, from: data)
            // Moving the start day forward must not make a visit on the old dates disappear
            // from the completion check and add the destination back to Next.
            let oldPending = Set(pendingNextPlaces(for: previous, marks: marks.marks, now: now).map(\.id))
            let reached = Set(previous.places.map(\.id)).subtracting(oldPending)
            pending.removeAll { reached.contains($0.id) }
            update.reschedulableIDs = reschedulableIDs(previous: previous, revision: expected,
                pending: pending.filter { oldPending.contains($0.id) }, marks: marks)
        }
        let places = includeReached ? plan.places : pending
        let new = places.filter { marks.mark(for: $0, status: .next) == nil }.count
        try marks.ensureMarkedAtomically(all: places, .next, dateRange: nextDateRange(for: plan),
                                         completionDate: nil, tripPlanUpdate: update)
        return new > 0 ? .added(new) : .unchanged
    }

    private static func reschedulableIDs(previous: TripPlan, revision: PersonalizationRevision,
                                         pending: [GazetteerPlace], marks: MarkController) -> Set<UUID> {
        guard !pending.isEmpty else { return [] }
        let places = Set(pending.map(\.id))
        let savedStops = Set(SavedTripStore.shared.trips.flatMap(\.stopIDs))
        let tracked = Set(previous.nextDates?.markIDs ?? [])
        let legacy = previous.nextDates == nil ? legacySchedules(previous, revision: revision) : []
        var result = Set<UUID>()
        for mark in marks.marks where mark.status == .next {
            guard let rawID = mark.gazetteerID, !mark.isDeleted,
                  mark.source == .manual, mark.usesVisitDates == true, mark.dayCountOverride == nil,
                  mark.photoCount == 0, mark.presenceDays.isEmpty, !savedStops.contains(mark.id) else { continue }
            let placeID = "\(mark.kindRaw):\(rawID)"
            guard places.contains(placeID) else { continue }
            if let dates = previous.nextDates {
                guard tracked.contains(mark.id), mark.startDate == dates.start, mark.endDate == dates.end else { continue }
            } else {
                // Pre-1.23.2 saves created manual rows immediately after writing the itinerary.
                // Require both the original date range and a creation/update in that save window.
                guard legacy.contains(where: { schedule in
                    schedule.places.contains(placeID) && mark.startDate == schedule.range.start
                        && mark.endDate == schedule.range.end && mark.createdAt >= schedule.saved
                        && mark.updatedAt <= schedule.saved.addingTimeInterval(5)
                }) else { continue }
            }
            result.insert(mark.id)
        }
        return result
    }

    /// A plan may already have been postponed by an older app. Look for the original save
    /// in the bounded local undo history, leaving ambiguous destinations alone.
    private static func legacySchedules(_ plan: TripPlan, revision: PersonalizationRevision)
        -> [(saved: Date, range: MarkDateRange, places: Set<String>)] {
        let key = TripPlanStore.key(plan.id)
        let earlier = TravelChangeHistoryStore.shared.entries.compactMap { entry -> PersonalizationRevision? in
            guard let change = entry.personalization, change.key == key, change.after.id == revision.id,
                  change.after.updatedAt != revision.updatedAt else { return nil }
            return change.after
        }
        return ([revision] + earlier).compactMap { source in
            guard let saved = source.updatedAt, let data = source.payload,
                  let past = try? JSONDecoder().decode(TripPlan.self, from: data),
                  past.showsInNext == true, !past.archived, past.nextDates == nil,
                  let range = nextDateRange(for: past) else { return nil }
            return (saved, range, Set(past.places.map(\.id)))
        }
    }

    struct CompletedVisits: Equatable {
        let markIDs: [UUID]
        let start: Date
        let end: Date
    }

    /// Recorded visits for linked stops, in itinerary order, ready to be saved to Trips.
    static func completedVisits(for plan: TripPlan, marks: MarkController, now: Date = .now) -> CompletedVisits? {
        let completed = TripPlanVisitProjection.completions(for: plan, marks: marks.marks, now: now)
        var seen = Set<UUID>(), ids: [UUID] = [], dates: [Date] = []
        for stop in plan.stops {
            guard let place = stop.place, let date = completed[stop.id],
                  let mark = marks.mark(for: place, status: .visited) ?? marks.mark(for: place, status: .lived) else { continue }
            dates.append(date)
            if seen.insert(mark.id).inserted { ids.append(mark.id) }
        }
        guard let start = dates.min(), let end = dates.max() else { return nil }
        return CompletedVisits(markIDs: ids, start: start, end: end)
    }

    /// The day after a dated plan's last day, saves its completed visits to Trips under the plan's
    /// name and archives the plan. A plan without a completed stop stays active, so late photos or a
    /// recorded visit can still finish it. Returns the number of plans handed off.
    @discardableResult
    static func finishEndedPlans(_ records: [SyncedConfigurationRecord], marks: MarkController,
                                 trips: SavedTripStore, container: ModelContainer,
                                 today: TripPlanDate = TripPlanDate(.now), now: Date = .now) -> Int {
        Log.measure("trips.planLifecycle") {
            var finished = 0
            for record in TravelPersonalization.winners(records).values {
                guard let plan = TripPlanStore.plan(record), !plan.archived, plan.hasEnded(today: today) else { continue }
                guard let visits = completedVisits(for: plan, marks: marks, now: now) else {
                    Log.app.debug("An ended itinerary has no completed stop yet; keeping it active")
                    continue
                }
                do {
                    // Trips first: if archiving fails, the next pass repeats this idempotent handoff.
                    _ = try trips.recordItineraryVisits(id: plan.id, stopIDs: visits.markIDs, title: plan.title,
                        notes: plan.notes, startDate: visits.start, endDate: visits.end)
                    var archived = plan
                    archived.archived = true
                    try TripPlanStore.save(archived, container: container, expected: PersonalizationRevision(record),
                        historyTitle: String(localized: "Archive finished trip plan"))
                    finished += 1
                    Log.app.info("Saved an ended itinerary's \(visits.markIDs.count, privacy: .public) visit(s) to Trips and archived it")
                } catch {
                    Log.app.error("Could not finish an ended itinerary: \(error.localizedDescription, privacy: .public)")
                }
            }
            return finished
        }
    }
}

/// Hands ended itineraries to Trips when plans change, places reload, or the app becomes active.
struct TripPlanLifecycleObserver: View {
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key.starts(with: "personal.tripPlan.") })
    private var records: [SyncedConfigurationRecord]
    var body: some View {
        let plans = records.map { "\($0.id)|\($0.updatedAt.timeIntervalSinceReferenceDate)" }.sorted().joined(separator: ";")
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .task(id: "\(plans)#\(marks.revision)#\(scenePhase == .active)") {
                guard scenePhase == .active, !records.isEmpty else { return }
                TripPlanLifecycle.finishEndedPlans(records, marks: marks, trips: .shared, container: context.container)
            }
    }
}
#endif
