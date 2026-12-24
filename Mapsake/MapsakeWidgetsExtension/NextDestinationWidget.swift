//
//  NextDestinationWidget.swift
//  MapsakeWidgetsExtension
//
//  A read-only glance at countries on the user's Next list. WidgetKit owns horizontal Home Screen
//  gestures, so explicit previous/next controls provide reliable paging while the timeline also
//  rotates destinations automatically.
//

import AppIntents
import OSLog
import SwiftUI
import WidgetKit

private let nextWidgetLog = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "Mapsake", category: "next-widget")
private let nextWidgetKind = "NextDestinationWidget"
private let nextWidgetOffsetKey = "nextWidget.manualOffset.v1"

enum NextDestinationDirection: String, AppEnum {
    case previous
    case next

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Direction" }
    static var caseDisplayRepresentations: [NextDestinationDirection: DisplayRepresentation] {
        [.previous: "Previous", .next: "Next"]
    }
}

struct ChangeNextDestinationIntent: AppIntent {
    static var title: LocalizedStringResource { "Change Next destination" }
    static var description: IntentDescription { "Shows another country from your Next list." }
    static var openAppWhenRun: Bool { false }

    @Parameter(title: "Direction")
    var direction: NextDestinationDirection

    init() { direction = .next }
    init(direction: NextDestinationDirection) { self.direction = direction }

    func perform() async throws -> some IntentResult {
        guard let defaults = UserDefaults(suiteName: appGroupID) else { return .result() }
        let current = defaults.integer(forKey: nextWidgetOffsetKey)
        let delta = direction == .next ? 1 : -1
        defaults.set(current + delta, forKey: nextWidgetOffsetKey)
        WidgetCenter.shared.reloadTimelines(ofKind: nextWidgetKind)
        return .result()
    }
}

private struct NextDestinationEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let manualOffset: Int
}

private struct NextDestinationProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextDestinationEntry {
        entry(at: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping (NextDestinationEntry) -> Void) {
        completion(entry(at: .now))
    }

    func getTimeline(
        in context: Context,
        completion: @escaping (Timeline<NextDestinationEntry>) -> Void
    ) {
        let now = Date()
        let snapshot = WidgetStore.load()
        let offset = UserDefaults(suiteName: appGroupID)?.integer(forKey: nextWidgetOffsetKey) ?? 0
        let entries = (0..<7).map { step in
            NextDestinationEntry(
                date: now.addingTimeInterval(
                    Double(step) * NextDestinationWidgetProjectionConstants.rotationInterval),
                snapshot: snapshot, manualOffset: offset)
        }
        nextWidgetLog.info(
            "Timeline built with \(snapshot.nextDestinations?.count ?? 0, privacy: .public) Next destinations")
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private func entry(at date: Date) -> NextDestinationEntry {
        NextDestinationEntry(
            date: date, snapshot: WidgetStore.load(),
            manualOffset: UserDefaults(suiteName: appGroupID)?.integer(
                forKey: nextWidgetOffsetKey) ?? 0)
    }
}

/// Duplicated constants keep the widget extension independent of the app target's projection
/// implementation while preserving the exact, documented rotation cadence.
private enum NextDestinationWidgetProjectionConstants {
    static let rotationInterval: TimeInterval = 4 * 3_600

    static func index(count: Int, at date: Date, manualOffset: Int) -> Int? {
        guard count > 0 else { return nil }
        let slot = Int(floor(date.timeIntervalSince1970 / rotationInterval))
        let value = (slot + manualOffset) % count
        return value >= 0 ? value : value + count
    }
}

private struct NextDestinationWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NextDestinationEntry

    private var style: WidgetStylePreference {
        entry.snapshot.widgetCustomization?.nextDestination ?? .nextDestination
    }
    private var accent: Color { Color(widgetHex: style.accent) }
    private var textColor: Color { Color(widgetHex: style.text) }
    private var destinations: [WidgetNextDestination] { entry.snapshot.nextDestinations ?? [] }
    private var selectedIndex: Int? {
        NextDestinationWidgetProjectionConstants.index(
            count: destinations.count, at: entry.date, manualOffset: entry.manualOffset)
    }
    private var selected: WidgetNextDestination? {
        selectedIndex.map { destinations[$0] }
    }

    var body: some View {
        ZStack {
            if let destination = selected, let index = selectedIndex {
                destinationContent(destination, index: index)
                    .widgetURL(URL(string: "mapsake://place/country/\(destination.countryISO2)?status=next"))
            } else {
                emptyContent
                    .widgetURL(URL(string: "mapsake://tab/atlas?lens=next"))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .mapsakeWidgetBackground(style)
    }

    private func destinationContent(_ destination: WidgetNextDestination, index: Int) -> some View {
        VStack(alignment: .leading, spacing: family == .systemLarge ? 10 : 6) {
            header(destination, index: index)
            HStack(alignment: .top, spacing: family == .systemLarge ? 14 : 10) {
                countryMap(destination)
                    .frame(width: mapWidth)
                    .frame(maxHeight: .infinity)
                TimelineView(.periodic(from: entry.date, by: 60)) { context in
                    factsGrid(destination, at: context.date)
                }
            }
        }
        .padding(family == .systemLarge ? 16 : 12)
    }

    private func header(_ destination: WidgetNextDestination, index: Int) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: "\(flag(destination.countryISO2)) \(destination.countryName)")
                    .font(.system(size: family == .systemLarge ? 23 : 17,
                                  weight: .heavy, design: .rounded))
                    .foregroundStyle(textColor)
                    .lineLimit(1).minimumScaleFactor(0.72)
                if let dateText = dateText(destination) {
                    Text(verbatim: dateText)
                        .font(.caption2.weight(.semibold)).foregroundStyle(textColor.opacity(0.7))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Text("\(index + 1) of \(destinations.count)")
                .font(.caption2.bold()).foregroundStyle(textColor.opacity(0.72))
                .monospacedDigit()
            pageButton(.previous, systemImage: "chevron.left")
            pageButton(.next, systemImage: "chevron.right")
        }
    }

    private func pageButton(
        _ direction: NextDestinationDirection, systemImage: String
    ) -> some View {
        Button(intent: ChangeNextDestinationIntent(direction: direction)) {
            Image(systemName: systemImage)
                .font(.caption.bold()).foregroundStyle(textColor)
                .frame(width: 27, height: 27)
                .background(accent.opacity(0.24), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(direction == .next ? "Next destination" : "Previous destination")
    }

    private func countryMap(_ destination: WidgetNextDestination) -> some View {
        ZStack(alignment: .bottomLeading) {
            Color.black.opacity(0.16)
            WidgetMap(
                fill: [destination.countryISO2: accent],
                land: Color(widgetHex: style.unvisitedLand),
                bbox: WidgetGeometry.shared.bbox(forCountry: destination.countryISO2))
                .padding(6)
            Text(verbatim: destination.countryISO2)
                .font(.caption2.bold()).foregroundStyle(textColor.opacity(0.9))
                .padding(.horizontal, 7).padding(.vertical, 4)
                .widgetChip(.black.opacity(0.4), in: Capsule())
                .padding(7)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(accent.opacity(0.45), lineWidth: 0.7))
    }

    private func factsGrid(_ destination: WidgetNextDestination, at date: Date) -> some View {
        let facts = facts(destination, at: date)
        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 2),
            alignment: .leading, spacing: family == .systemLarge ? 8 : 4
        ) {
            ForEach(facts) { fact in
                HStack(alignment: .top, spacing: 4) {
                    Image(systemName: fact.icon)
                        .font(.system(size: family == .systemLarge ? 11 : 9, weight: .bold))
                        .foregroundStyle(accent).frame(width: 13)
                        .widgetAccentable()
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: fact.title)
                            .font(.system(size: family == .systemLarge ? 9 : 7.5,
                                          weight: .semibold))
                            .foregroundStyle(textColor.opacity(0.58)).lineLimit(1)
                        Text(verbatim: fact.value)
                            .font(.system(size: family == .systemLarge ? 12 : 9.5,
                                          weight: .bold, design: .rounded))
                            .foregroundStyle(textColor).lineLimit(1).minimumScaleFactor(0.62)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var mapWidth: CGFloat {
        if family == .systemLarge {
            switch style.layout {
            case .visual: 150
            case .details: 104
            case .balanced: 128
            }
        } else {
            switch style.layout {
            case .visual: 112
            case .details: 74
            case .balanced: 92
            }
        }
    }

    private var emptyContent: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 42, weight: .semibold)).foregroundStyle(accent)
                .widgetAccentable()
            Text("Your Next destination")
                .font(.headline).foregroundStyle(textColor)
            Text("Mark a country as Next to see its map and travel essentials here.")
                .font(.caption).foregroundStyle(textColor.opacity(0.72))
                .multilineTextAlignment(.center)
        }
        .padding(22)
    }

    private func facts(_ destination: WidgetNextDestination, at date: Date) -> [NextFact] {
        var values: [NextFact] = []
        func add(_ icon: String, _ title: String, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            values.append(NextFact(icon: icon, title: title, value: value))
        }
        add("building.columns.fill", String(localized: "Capital"), destination.capital)
        add("person.3.fill", String(localized: "Population"), populationText(destination.population))
        add("map.fill", String(localized: "Area"), areaText(destination.areaSquareKilometers))
        add("clock.fill", String(localized: "Local time"), localTime(destination, at: date))
        add("airplane", String(localized: "Capital-area airport"), airportText(destination))
        add("banknote.fill", String(localized: "Currency"), destination.currency)
        add("character.book.closed.fill", String(localized: "Languages"), destination.languages)
        add("phone.fill", String(localized: "Calling code"), destination.callingCode)
        add("network", String(localized: "Internet domain"), destination.internetDomain)
        add("car.fill", String(localized: "Driving side"), drivingSide(destination.drivingSide))
        add("cross.case.fill", String(localized: "Emergency"), destination.emergencyNumbers)
        add("bolt.fill", String(localized: "Electricity"), destination.electricity)
        add("powerplug.fill", String(localized: "Plug types"), destination.plugTypes)
        return values
    }

    private func populationText(_ population: Int?) -> String? {
        guard let population, population > 0 else { return nil }
        return population.formatted(.number.notation(.compactName))
    }

    private func areaText(_ squareKilometers: Double?) -> String? {
        guard let squareKilometers, squareKilometers > 0 else { return nil }
        return "\(Int(squareKilometers.rounded()).formatted()) km²"
    }

    private func localTime(_ destination: WidgetNextDestination, at date: Date) -> String? {
        guard let identifier = destination.capitalTimeZoneIdentifier,
              let timeZone = TimeZone(identifier: identifier) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("jm")
        return formatter.string(from: date)
    }

    private func airportText(_ destination: WidgetNextDestination) -> String? {
        guard let code = destination.capitalAirportCode else { return nil }
        return destination.capitalAirportName.map { "\(code) · \($0)" } ?? code
    }

    private func drivingSide(_ value: String?) -> String? {
        switch value?.lowercased() {
        case "left": String(localized: "Left")
        case "right": String(localized: "Right")
        default: value
        }
    }

    private func dateText(_ destination: WidgetNextDestination) -> String? {
        guard let start = destination.startDate ?? destination.endDate else { return nil }
        let formatter = DateIntervalFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: start, to: destination.endDate ?? start)
    }

    private func flag(_ iso2: String) -> String {
        iso2.uppercased().unicodeScalars.compactMap {
            UnicodeScalar(127_397 + Int($0.value)).map(String.init)
        }.joined()
    }
}

private struct NextFact: Identifiable {
    let icon: String
    let title: String
    let value: String
    var id: String { "\(title):\(icon)" }
}

struct NextDestinationWidget: Widget {
    let kind = nextWidgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NextDestinationProvider()) { entry in
            NextDestinationWidgetView(entry: entry)
        }
        .configurationDisplayName("Next Destination")
        .description("Maps and travel essentials for countries on your Next list.")
        .supportedFamilies([.systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}
