//
//  TravelWorldClockWidget.swift
//  MapsakeWidgetsExtension
//
//  travel clock concept: the user's visited/lived footprint, a moving solar shadow,
//  three geographically-spread city clocks, and country progress in one read-only widget.
//

import AppIntents
import OSLog
import SwiftUI
import WidgetKit

private let travelClockWidgetKind = "TravelWorldClockWidget"
private let travelClockReferenceKey = "travelClock.referenceDate.v1"
private let travelClockWidgetLog = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "Mapsake",
    category: "travel-clock-widget")

struct SetTravelClockReferenceIntent: AppIntent {
    static var title: LocalizedStringResource { "Compare World Times" }
    static var description: IntentDescription {
        "Shows every selected city at the same reference time."
    }
    static var openAppWhenRun: Bool { false }

    @Parameter(title: "Reference time")
    var timestamp: Double

    init() { timestamp = 0 }
    init(timestamp: Double) { self.timestamp = timestamp }

    func perform() async throws -> some IntentResult {
        guard timestamp.isFinite, timestamp > 0,
              let defaults = UserDefaults(suiteName: appGroupID) else { return .result() }
        defaults.set(timestamp, forKey: travelClockReferenceKey)
        WidgetCenter.shared.reloadTimelines(ofKind: travelClockWidgetKind)
        return .result()
    }
}

struct ResetTravelClockReferenceIntent: AppIntent {
    static var title: LocalizedStringResource { "Return to Live Time" }
    static var description: IntentDescription { "Returns every city clock to its current time." }
    static var openAppWhenRun: Bool { false }

    func perform() async throws -> some IntentResult {
        UserDefaults(suiteName: appGroupID)?.removeObject(forKey: travelClockReferenceKey)
        WidgetCenter.shared.reloadTimelines(ofKind: travelClockWidgetKind)
        return .result()
    }
}

private struct TravelClockEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let selectedReferenceDate: Date?
}

private struct TravelClockProvider: TimelineProvider {
    func placeholder(in context: Context) -> TravelClockEntry {
        entry(at: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping (TravelClockEntry) -> Void) {
        completion(entry(at: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TravelClockEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetStore.load()
        let selected = WidgetTravelClockReference.storedSelection()
        // Solar shading moves hourly. Local-time labels refresh independently every minute inside
        // the view, keeping the timeline comfortably within WidgetKit's daily refresh budget.
        let entries = (0..<7).map {
            TravelClockEntry(
                date: now.addingTimeInterval(Double($0) * 3_600),
                snapshot: snapshot,
                selectedReferenceDate: selected)
        }
        travelClockWidgetLog.info(
            "Timeline built with \(snapshot.clockCities?.count ?? 0, privacy: .public) clock candidates")
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private func entry(at date: Date) -> TravelClockEntry {
        TravelClockEntry(
            date: date,
            snapshot: WidgetStore.load(),
            selectedReferenceDate: WidgetTravelClockReference.storedSelection())
    }
}

private struct TravelWorldClockView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TravelClockEntry

    private var accent: Color {
        Color(widgetHex: style.accent)
    }

    private var style: WidgetStylePreference {
        entry.snapshot.widgetCustomization?.travelClock ?? .travelClock
    }
    private var textColor: Color { Color(widgetHex: style.text) }

    private var footprint: [String: Color] {
        let codes = Set(entry.snapshot.fillISO["visited"] ?? [])
            .union(entry.snapshot.fillISO["lived"] ?? [])
        return Dictionary(uniqueKeysWithValues: codes.map { ($0, accent) })
    }

    private var stat: WStat {
        entry.snapshot.stats["visitedLived"]?["World"]
            ?? entry.snapshot.stats["visited"]?["World"]
            ?? WStat(count: 0, total: 195, percent: 0)
    }

    private var cities: [WidgetClockCity] {
        WidgetTravelClockSelection.cities(
            from: entry.snapshot.clockCities ?? [],
            preferredIDs: entry.snapshot.widgetCustomization?.travelClockPlaceIDs ?? [],
            at: entry.date,
            limit: family == .systemLarge ? 6 : 3,
            placeOrder: entry.snapshot.widgetCustomization?.travelClockPlaceOrder ?? .westToEast)
    }

    private var referenceDate: Date {
        WidgetTravelClockReference.effectiveDate(
            liveDate: entry.date, selectedDate: entry.selectedReferenceDate)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            WidgetMap(
                fill: footprint, land: Color(widgetHex: style.unvisitedLand),
                bbox: (-180, -58, 180, 84), nightDate: referenceDate,
                nightColor: Color(widgetHex: style.backgroundBottom),
                nightOpacity: 0.54)
                .opacity(style.layout == .details ? 0.48 : 0.9)
            if cities.isEmpty {
                Label("Add a visited or lived city", systemImage: "clock.badge.questionmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(textColor.opacity(0.82))
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .widgetChip(.black.opacity(0.62), in: Capsule())
                    .padding(.bottom, 34)
            } else {
                if family == .systemLarge, cities.count > 3 {
                    VStack(spacing: 7) {
                        WidgetClockStrip(
                            cities: Array(cities.prefix(3)), startDate: entry.date,
                            selectedReferenceDate: entry.selectedReferenceDate,
                            textColor: textColor, accent: accent,
                            showFullNames: true, columns: 3)
                        if style.showsTimeControls {
                            TravelClockTimeControls(
                                startDate: entry.date,
                                selectedReferenceDate: entry.selectedReferenceDate,
                                textColor: textColor,
                                accent: accent)
                        }
                        Spacer(minLength: 90)
                        WidgetClockStrip(
                            cities: Array(cities.dropFirst(3)), startDate: entry.date,
                            selectedReferenceDate: entry.selectedReferenceDate,
                            textColor: textColor, accent: accent,
                            showFullNames: true, columns: 3)
                        Spacer().frame(height: style.showsProgressBadge ? 38 : 7)
                    }
                    .padding(.horizontal, 7).padding(.top, 7)
                } else {
                    VStack(spacing: 6) {
                        if style.showsTimeControls {
                            TravelClockTimeControls(
                                startDate: entry.date,
                                selectedReferenceDate: entry.selectedReferenceDate,
                                textColor: textColor,
                                accent: accent)
                        }
                        Spacer(minLength: 30)
                        WidgetClockStrip(
                            cities: cities, startDate: entry.date,
                            selectedReferenceDate: entry.selectedReferenceDate,
                            textColor: textColor, accent: accent,
                            showFullNames: style.layout == .details,
                            columns: cities.count)
                        Spacer().frame(height: style.showsProgressBadge ? 29 : 1)
                    }
                    .padding(.horizontal, 7)
                    .padding(.top, 7)
                }
            }
            if style.showsProgressBadge { progressBadge }
        }
        .clipped()
        .widgetURL(URL(string: "mapsake://tab/atlas"))
        .mapsakeWidgetBackground(style)
    }

    private var progressBadge: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(stat.percent)%")
                .font(.system(size: family == .systemLarge ? 24 : 20,
                              weight: .heavy, design: .rounded))
                .foregroundStyle(accent)
                .widgetAccentable()
            Text("\(stat.count) Countries")
                .font(.caption.weight(.semibold))
                .foregroundStyle(textColor.opacity(0.92))
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .widgetChip(.black.opacity(0.62), in: Capsule())
        .padding(.bottom, 5)
    }
}

private struct WidgetClockStrip: View {
    let cities: [WidgetClockCity]
    let startDate: Date
    let selectedReferenceDate: Date?
    let textColor: Color
    let accent: Color
    let showFullNames: Bool
    let columns: Int

    var body: some View {
        TimelineView(.periodic(from: startDate, by: 60)) { timeline in
            let displayedDate = WidgetTravelClockReference.effectiveDate(
                liveDate: timeline.date, selectedDate: selectedReferenceDate)
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 5),
                               count: max(1, columns)),
                spacing: 5
            ) {
                ForEach(cities) { city in
                    VStack(spacing: 1) {
                        Text(verbatim: "\(flag(city.countryISO2)) \(showFullNames ? city.name : city.abbreviation)")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.7)
                        Text(verbatim: timeText(displayedDate, city.timeZoneIdentifier))
                            .font(.system(size: 12, weight: .heavy, design: .rounded))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(textColor)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 4).padding(.vertical, 5)
                    .widgetChip(Color.black.opacity(0.44), in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(accent.opacity(0.5), lineWidth: 0.6))
                }
            }
        }
    }

    private func timeText(_ date: Date, _ identifier: String) -> String {
        guard let zone = TimeZone(identifier: identifier) else { return "—" }
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.timeZone = zone
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter.string(from: date)
    }

    private func flag(_ iso2: String) -> String {
        let base: UInt32 = 0x1F1E6
        var result = ""
        for scalar in iso2.uppercased().unicodeScalars where scalar.value >= 65 && scalar.value <= 90 {
            if let flagScalar = UnicodeScalar(base + scalar.value - 65) {
                result.unicodeScalars.append(flagScalar)
            }
        }
        return result
    }
}

private struct TravelClockTimeControls: View {
    let startDate: Date
    let selectedReferenceDate: Date?
    let textColor: Color
    let accent: Color

    var body: some View {
        TimelineView(.periodic(from: startDate, by: 60)) { timeline in
            let choices = WidgetTravelClockReference.hourChoices(after: timeline.date)
            let effective = WidgetTravelClockReference.effectiveDate(
                liveDate: timeline.date, selectedDate: selectedReferenceDate)
            let isManual = abs(effective.timeIntervalSince(timeline.date)) > 1
            HStack(spacing: 3) {
                if isManual {
                    Button(intent: ResetTravelClockReferenceIntent()) {
                        Image(systemName: "arrow.uturn.backward")
                            .frame(maxWidth: .infinity)
                    }
                    .accessibilityLabel("Return to live time")
                } else {
                    Text(verbatim: WidgetTravelClockReference.liveTimeText(timeline.date))
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Live time")
                }
                ForEach(choices, id: \.self) { choice in
                    Button(intent: SetTravelClockReferenceIntent(
                        timestamp: choice.timeIntervalSince1970)) {
                        Text(verbatim: WidgetTravelClockReference.hourText(choice))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 2)
                            .widgetChip(
                                abs(effective.timeIntervalSince(choice)) < 1
                                    ? accent.opacity(0.52) : .clear,
                                in: Capsule())
                    }
                    .accessibilityLabel(
                        "Compare cities at \(WidgetTravelClockReference.fullTimeText(choice))")
                }
            }
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(textColor)
            .buttonStyle(.plain)
            .padding(3)
            .widgetChip(.black.opacity(0.52), in: Capsule())
            .overlay(Capsule().stroke(accent.opacity(0.48), lineWidth: 0.6))
        }
    }
}

/// Extension-local mirror of the app target's tested reference projection. Keeping the widget
/// independent avoids target-membership coupling while retaining identical Calendar semantics.
private enum WidgetTravelClockReference {
    static let choiceCount = 7
    static let maximumFutureInterval: TimeInterval = 25 * 3_600
    static let maximumPastInterval: TimeInterval = 60 * 60

    static func storedSelection() -> Date? {
        guard let defaults = UserDefaults(suiteName: appGroupID),
              defaults.object(forKey: travelClockReferenceKey) != nil else { return nil }
        let timestamp = defaults.double(forKey: travelClockReferenceKey)
        guard timestamp.isFinite, timestamp > 0 else { return nil }
        return Date(timeIntervalSince1970: timestamp)
    }

    static func hourChoices(
        after date: Date,
        calendar sourceCalendar: Calendar = .autoupdatingCurrent
    ) -> [Date] {
        let calendar = sourceCalendar
        let nextHour = calendar.nextDate(
            after: date,
            matching: DateComponents(minute: 0, second: 0),
            matchingPolicy: .nextTime,
            repeatedTimePolicy: .first,
            direction: .forward)
            ?? calendar.date(byAdding: .hour, value: 1, to: date)
            ?? date.addingTimeInterval(3_600)
        return (0..<choiceCount).compactMap {
            calendar.date(byAdding: .hour, value: $0, to: nextHour)
        }
    }

    static func effectiveDate(liveDate: Date, selectedDate: Date?) -> Date {
        guard let selectedDate else { return liveDate }
        let delta = selectedDate.timeIntervalSince(liveDate)
        guard delta >= -maximumPastInterval, delta <= maximumFutureInterval else {
            return liveDate
        }
        return selectedDate
    }

    static func liveTimeText(_ date: Date) -> String {
        formatter(dateStyle: .none, timeStyle: .short).string(from: date)
    }

    static func hourText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.timeZone = .autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate("H")
        return formatter.string(from: date)
    }

    static func fullTimeText(_ date: Date) -> String {
        formatter(dateStyle: .short, timeStyle: .short).string(from: date)
    }

    private static func formatter(
        dateStyle: DateFormatter.Style,
        timeStyle: DateFormatter.Style
    ) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateStyle = dateStyle
        formatter.timeStyle = timeStyle
        return formatter
    }
}

private enum WidgetTravelClockSelection {
    private static let rotationInterval: TimeInterval = 6 * 3_600

    static func cities(
        from candidates: [WidgetClockCity], preferredIDs: [String], at date: Date,
        limit: Int, placeOrder: WidgetClockPlaceOrder
    ) -> [WidgetClockCity] {
        let byID = Dictionary(candidates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        let preferred = preferredIDs.compactMap { id -> WidgetClockCity? in
            guard seen.insert(id).inserted else { return nil }
            return byID[id]
        }
        let pool = preferred.isEmpty ? candidates : preferred
        guard !pool.isEmpty else { return [] }
        let count = min(max(1, limit), pool.count)
        let slot = Int(floor(date.timeIntervalSince1970 / rotationInterval))
        let start = ((slot % pool.count) + pool.count) % pool.count
        let step = preferred.isEmpty ? max(1, pool.count / count) : 1
        var indices = Set<Int>()
        var result: [WidgetClockCity] = []
        var cursor = start
        while result.count < count {
            let index = cursor % pool.count
            if indices.insert(index).inserted { result.append(pool[index]) }
            cursor += step
            if indices.count == pool.count && result.count < count {
                cursor = start + result.count
            }
        }
        guard placeOrder == .westToEast else { return result }
        return result.sorted {
            if $0.longitude != $1.longitude { return $0.longitude < $1.longitude }
            if $0.latitude != $1.latitude { return $0.latitude < $1.latitude }
            return $0.id < $1.id
        }
    }
}

struct TravelWorldClockWidget: Widget {
    let kind = travelClockWidgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TravelClockProvider()) { entry in
            TravelWorldClockView(entry: entry)
        }
        .configurationDisplayName("Travel World Clock")
        .description("Local times, daylight, and progress across your travels.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}
