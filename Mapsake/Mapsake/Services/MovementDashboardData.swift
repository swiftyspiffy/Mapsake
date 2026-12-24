import Foundation

/// Dashboard values come from the same arbitrated, corrected evidence as history. Missing steps
/// remain missing, and gaps, excluded periods and stationary drift never inflate progress.
nonisolated struct MovementDashboardDay: Identifiable, Sendable {
    var date: Date
    var id: Date { date }
    var steps: Int?
    var meters = 0.0
    var activeSeconds = 0.0
    var movingSeconds = 0.0
    var stoppedSeconds = 0.0
    var stops = 0
    var transportMeters: [MovementMode: Double] = [:]
}

nonisolated struct MovementDashboardData: Sendable {
    var days: [MovementDashboardDay] = []
    var recentRoute: MovementLeg?
    var recentStops: [MovementLeg] = []
    var today: MovementDashboardDay { days.last ?? MovementDashboardDay(date: .now) }

    static func make(_ legs: [MovementLeg], now: Date, calendar: Calendar = .current,
                     anchorDate: Date? = nil) -> Self {
        let today = calendar.startOfDay(for: anchorDate ?? now)
        let days = (-6...0).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        var result = Self(days: days.map { MovementDashboardDay(date: $0) })
        let boundaries = days + [calendar.date(byAdding: .day, value: 1, to: today) ?? now]
        let windowStart = days.first ?? today
        // Timeline legs bound their measures. Older legs cannot contribute to this week
        // or its recent route/stops, so avoid scanning their historical measures.
        for leg in legs where !leg.gap && !leg.excluded && leg.end > windowStart {
            var stopDays: Set<Int> = []
            for measure in leg.measures where !measure.gap {
                var cursor = max(measure.start, days.first ?? today)
                let end = min(measure.end, now)
                while cursor < end {
                    guard let index = days.lastIndex(where: { $0 <= cursor }) else { break }
                    let upper = min(end, boundaries[index + 1])
                    guard upper > cursor else { break }
                    do {
                        let part = MovementEngine.clipped(measure, from: cursor, to: upper)
                        if let steps = measure.steps {
                            // Cumulative allocation retains the exact integer total across midnight.
                            let span = measure.end.timeIntervalSince(measure.start)
                            if span > 0 {
                                let low = max(0, cursor.timeIntervalSince(measure.start) / span)
                                let high = min(1, upper.timeIntervalSince(measure.start) / span)
                                let count = Int(floor(Double(steps) * high)) - Int(floor(Double(steps) * low))
                                result.days[index].steps = (result.days[index].steps ?? 0) + max(0, count)
                            }
                        }
                        if leg.mode == .stationary {
                            result.days[index].stoppedSeconds += part.seconds
                            if leg.isStop { stopDays.insert(index) }
                        } else {
                            result.days[index].meters += part.meters
                            result.days[index].movingSeconds += part.seconds
                            result.days[index].transportMeters[leg.mode, default: 0] += part.meters
                            if [.walking, .running, .cycling].contains(leg.mode) {
                                result.days[index].activeSeconds += part.seconds
                            }
                        }
                    }
                    cursor = upper
                }
            }
            for index in stopDays { result.days[index].stops += 1 }
            if leg.end >= today {
                if leg.isStop { result.recentStops.append(leg) }
                else if leg.mode != .stationary, leg.points.count >= 2,
                        result.recentRoute == nil || leg.end > result.recentRoute!.end {
                    var route = leg
                    route.points = Array(leg.points.filter { $0.date >= today && $0.date <= now }.suffix(360))
                    if route.points.count >= 2 { result.recentRoute = route }
                }
            }
        }
        result.recentStops = Array(result.recentStops.sorted { $0.end > $1.end }.prefix(3))
        return result
    }
}

nonisolated enum MovementDashboardMetric: String, Codable, CaseIterable, Identifiable {
    case steps, activeTime, distance
    var id: String { rawValue }
    var title: String {
        switch self {
        case .steps: String(localized: "Recorded steps")
        case .activeTime: String(localized: "Active time")
        case .distance: String(localized: "Observed distance")
        }
    }
    func value(_ day: MovementDashboardDay) -> Double? {
        switch self {
        case .steps: day.steps.map(Double.init)
        case .activeTime: day.activeSeconds / 60
        case .distance: day.meters
        }
    }
}

nonisolated enum MovementDashboardSection: String, Codable, CaseIterable, Identifiable {
    case metrics, week, route, stops, transport
    var id: String { rawValue }
    var title: String {
        switch self {
        case .metrics: String(localized: "Today's summary")
        case .week: String(localized: "Last seven days")
        case .route: String(localized: "Recent route")
        case .stops: String(localized: "Recent stops")
        case .transport: String(localized: "Transport")
        }
    }
}

/// Appearance only: this document cannot enable capture or change private history.
nonisolated struct MovementDashboardPreferences: Codable, Equatable {
    static let defaultsKey = "movement.dashboard.appearance"
    var metric: MovementDashboardMetric = .steps
    var stepsGoal = 6_000
    var activeMinutesGoal = 45
    var distanceGoalMeters = 5_000
    var showsGoal = true
    var compactHero = false
    var colorHex = ""
    var appearance = "system"
    var sections = MovementDashboardSection.allCases
    var hiddenSections: Set<MovementDashboardSection> = []
    var valid: Bool {
        (500...100_000).contains(stepsGoal) && (5...600).contains(activeMinutesGoal)
            && (500...100_000).contains(distanceGoalMeters)
            && (colorHex.isEmpty || (colorHex.count == 8 && colorHex.allSatisfy(\.isHexDigit)))
            && ["system", "light", "dark"].contains(appearance)
            && sections.count == MovementDashboardSection.allCases.count
            && Set(sections) == Set(MovementDashboardSection.allCases)
    }
    var goal: Double {
        Double(metric == .steps ? stepsGoal : metric == .activeTime ? activeMinutesGoal : distanceGoalMeters)
    }
    static var defaultData: Data { (try? JSONEncoder().encode(Self())) ?? Data() }
    static func decode(_ data: Data) -> Self {
        guard let value = try? JSONDecoder().decode(Self.self, from: data), value.valid else { return Self() }
        return value
    }
}
