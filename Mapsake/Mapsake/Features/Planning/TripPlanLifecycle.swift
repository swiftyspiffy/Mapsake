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

    /// Adds the plan's destinations to Next. Saving a plan adds only places not yet reached on this
    /// trip; the explicit action adds every linked place. Existing marks and their dates are kept.
    @discardableResult
    static func addToNext(_ plan: TripPlan, marks: MarkController, includeReached: Bool = false,
                          now: Date = .now) throws -> Int {
        guard !plan.archived else { return 0 }
        let places = includeReached ? plan.places : pendingNextPlaces(for: plan, marks: marks.marks, now: now)
        guard !places.isEmpty else {
            Log.app.debug("Itinerary has no pending destinations for Next")
            return 0
        }
        try marks.ensureMarkedAtomically(all: places, .next, dateRange: nextDateRange(for: plan), completionDate: nil)
        Log.app.info("Added \(places.count, privacy: .public) itinerary destination(s) to Next without changing existing visits")
        return places.count
    }

    /// What saving a plan did to Next. Saving adds places once, so the editor reports the result
    /// instead of leaving a silent switch.
    enum SaveOutcome: Equatable {
        /// Destinations newly placed on Next.
        case added(Int)
        /// Every linked place was already in Next or reached on this trip.
        case unchanged
        /// The plan has stops, but none is linked to a place, so Next cannot change.
        case nothingLinked
    }

    /// Adds a saved plan's pending destinations to Next and reports what changed. Nil when there is
    /// nothing to report: an archived plan or a plan without stops.
    static func addToNextAfterSave(_ plan: TripPlan, marks: MarkController, now: Date = .now) throws -> SaveOutcome? {
        guard !plan.archived, !plan.stops.isEmpty else { return nil }
        guard !plan.places.isEmpty else {
            Log.app.debug("Saved itinerary has no stop linked to a place; Next is unchanged")
            return .nothingLinked
        }
        let new = pendingNextPlaces(for: plan, marks: marks.marks, now: now)
            .filter { marks.mark(for: $0, status: .next) == nil }.count
        try addToNext(plan, marks: marks, now: now)
        Log.app.debug("Saving an itinerary placed \(new, privacy: .public) new destination(s) on Next")
        return new > 0 ? .added(new) : .unchanged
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
