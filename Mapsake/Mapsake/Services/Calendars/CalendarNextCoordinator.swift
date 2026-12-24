#if !os(tvOS) && !APPCLIP
import Foundation
import SwiftData
import OSLog

@MainActor
final class CalendarNextCoordinator {
    static let shared = CalendarNextCoordinator()
    private var running = false
    private var lastRefresh = Date.distantPast
    private var lastOptions: CalendarNextOptions?

    struct Preview: Equatable {
        let options: CalendarNextOptions
        let suggestions: [CalendarNextSuggestion]
        let profileID: UUID
    }
    func preview(options: CalendarNextOptions, container: ModelContainer, profileID: UUID,
                 now: Date = .now, includeManaged: Bool = false) async throws -> Preview {
        guard options.deviceCalendarIDs.count + options.googleCalendarIDs.count <= 50 else { throw CalendarNextError.limit }
        let interval = options.interval(now: now)
        var events = try DeviceCalendarReader.shared.events(calendarIDs: options.deviceCalendarIDs, interval: interval)
        if !options.googleCalendarIDs.isEmpty {
            let reader = GoogleCalendarReader()
            let available = try await reader.calendars()
            let selected = available.filter { options.googleCalendarIDs.contains($0.id) }
            guard selected.count == options.googleCalendarIDs.count else { throw CalendarNextError.response }
            events += try await reader.events(calendars: selected, interval: interval)
        }
        try Task.checkCancellation()
        let context = ModelContext(container)
        guard let profile = try context.fetch(FetchDescriptor<Profile>()).first(where: { $0.id == profileID }) else {
            throw CalendarNextError.changed
        }
        let homes = profile.allHomes.compactMap { home -> (Double, Double)? in
            guard let a = home.latitude, let b = home.longitude else { return nil }; return (a, b)
        }
        let sourceEvents = events
        let candidates = await CancellableImportWork.run {
            CalendarNextEngine.suggestions(events: sourceEvents, options: options, home: homes, now: now)
        }
        try Task.checkCancellation()
        let receipts = try CalendarNextStore.receipts(context: context, profileID: profileID)
        return Preview(options: options,
            suggestions: candidates.filter { receipts[$0.id] == nil || (includeManaged && receipts[$0.id]?.outcome == .added) },
            profileID: profileID)
    }
    func approve(_ preview: Preview, choices: [String: GazetteerPlace], dismissing: [String] = [],
                 container: ModelContainer) async throws -> Int {
        // Re-read the sources before committing, including permission, cancellation, dates and
        // ambiguity. A failed/partial fetch leaves every place and receipt unchanged.
        let fresh = try await self.preview(options: preview.options, container: container, profileID: preview.profileID)
        guard fresh == preview else { throw CalendarNextError.changed }
        let selected = preview.suggestions.compactMap { suggestion -> (CalendarNextSuggestion, GazetteerPlace)? in
            guard let choice = choices[suggestion.id] else { return nil }
            // Explicit manual resolution from the bundled search is allowed for ambiguous rows.
            return (suggestion, choice)
        }
        return try CalendarNextStore.apply(selected, dismissing: dismissing, container: container, profileID: preview.profileID)
    }
    func refresh(container: ModelContainer, force: Bool = false) async {
        let options = CalendarNextOptions.current
        guard options.automatic, options.hasCalendars, !running,
              force || options != lastOptions || Date.now.timeIntervalSince(lastRefresh) > 15 * 60 else { return }
        running = true; defer { running = false }
        do {
            let context = ModelContext(container)
            let profiles = try context.fetch(FetchDescriptor<Profile>())
            guard let profile = Profile.preferred(in: profiles, recoveredShareCode: nil) else { return }
            let value = try await preview(options: options, container: container, profileID: profile.id, includeManaged: true)
            try Task.checkCancellation()
            guard CalendarNextOptions.current == options else { return }
            let selected = value.suggestions.filter { $0.certain && $0.places.count == 1 }.map { ($0, $0.places[0]) }
            _ = try CalendarNextStore.apply(selected, container: container, profileID: profile.id)
            lastRefresh = .now; lastOptions = options
        } catch is CancellationError { }
        catch {
            // No provider URLs or arbitrary descriptions in diagnostics.
            Log.feature("calendarNext.refresh", "failed")
        }
    }
}
#endif
