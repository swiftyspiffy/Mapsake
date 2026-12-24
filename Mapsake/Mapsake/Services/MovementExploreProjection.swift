import Foundation
import OSLog

/// One read-only selection drives every Movement page. Original history and corrections stay intact.
nonisolated struct MovementExploreProjection: Sendable {
    var legs: [MovementLeg] = []
    var names: [String: String] = [:]
    var dashboard = MovementDashboardData()
    var summary = MovementDashboardDay(date: .now)
    var start = Date.now
    var end = Date.now

    static func make(_ source: [MovementLeg], filter: MovementTimeFilter,
                     mode: MovementMode?, query: String, names: [String: String]) -> Self {
        Log.measure("movement.exploreProjection") {
            let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let candidates = source.filter {
                (mode == nil || $0.mode == mode)
                    && (needle.isEmpty || (names[$0.id] ?? $0.name ?? $0.mode.title)
                        .localizedCaseInsensitiveContains(needle))
            }
            let selected = MovementAnalytics.filter(candidates, by: filter)
            let observed = selected.filter { !$0.gap && !$0.excluded }
            var result = Self(legs: selected, start: filter.start, end: filter.end)
            result.summary = MovementDashboardDay(date: filter.start)
            let byDevice = Dictionary(grouping: candidates, by: \.deviceID)
            var stops: Set<String> = []
            for leg in selected {
                let original = byDevice[leg.deviceID]?.first { $0.start <= leg.start && $0.end >= leg.end }
                let identity = original?.id ?? leg.id
                result.names[leg.id] = names[identity] ?? leg.name ?? leg.mode.title
                guard !leg.gap, !leg.excluded else { continue }
                if leg.isStop { stops.insert(identity) }
                for measure in leg.measures where !measure.gap {
                    if let steps = measure.steps {
                        result.summary.steps = (result.summary.steps ?? 0) + max(0, steps)
                    }
                    if leg.mode == .stationary { result.summary.stoppedSeconds += measure.seconds }
                    else {
                        result.summary.meters += measure.meters
                        result.summary.movingSeconds += measure.seconds
                        result.summary.transportMeters[leg.mode, default: 0] += measure.meters
                        if [.walking, .running, .cycling].contains(leg.mode) {
                            result.summary.activeSeconds += measure.seconds
                        }
                    }
                }
            }
            result.summary.stops = stops.count
            // Keep the compact daily chart anchored to the selected period, including historical dates.
            let chartEnd = max(filter.start, filter.end.addingTimeInterval(-0.001))
            result.dashboard = MovementDashboardData.make(observed, now: filter.end, anchorDate: chartEnd)
            result.dashboard.recentRoute = observed.filter { !$0.isStop && $0.mode != .stationary && $0.points.count >= 2 }
                .max { $0.end < $1.end }
            if var route = result.dashboard.recentRoute {
                route.points = Array(route.points.suffix(360)); result.dashboard.recentRoute = route
            }
            result.dashboard.recentStops = Array(observed.filter(\.isStop).sorted { $0.end > $1.end }.prefix(3))
            return result
        }
    }
}
