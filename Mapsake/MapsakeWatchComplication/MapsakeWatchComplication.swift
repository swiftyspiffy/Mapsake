//
//  MapsakeWatchComplication.swift
//  MapsakeWatchComplication
//
//  A watch-face complication showing your visited country count, read from the
//  watch App Group snapshot the watch app writes (synced from the iPhone).
//

import WidgetKit
import SwiftUI
import OSLog

private let watchAppGroupID = "group.org.example.Mapsake"
private let complicationLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Mapsake", category: "complication")

/// Minimal decode of the watch snapshot (Codable ignores the other fields).
private struct CompSnapshot: Codable {
    var visitedCount = 0
    var worldPercent = 0
    var maplightLandPercent: Double?
    var nextDestinations: [CompNextDestination]?
}

private struct CompNextDestination: Codable {
    var countryISO2: String
    var countryName: String
    var startDate: Date?
    var capitalTimeZoneIdentifier: String?
}

struct MaplightEntry: TimelineEntry {
    let date: Date
    let percent: Double
}

struct MaplightProvider: TimelineProvider {
    func placeholder(in context: Context) -> MaplightEntry {
        MaplightEntry(date: .now, percent: 0)
    }
    func getSnapshot(in context: Context, completion: @escaping (MaplightEntry) -> Void) {
        completion(load())
    }
    func getTimeline(in context: Context,
                     completion: @escaping (Timeline<MaplightEntry>) -> Void) {
        completion(Timeline(entries: [load()], policy: .never))
    }
    private func load() -> MaplightEntry {
        guard let data = UserDefaults(suiteName: watchAppGroupID)?
            .data(forKey: "watchSnapshot"),
              let snapshot = try? JSONDecoder().decode(CompSnapshot.self, from: data) else {
            return MaplightEntry(date: .now, percent: 0)
        }
        return MaplightEntry(date: .now, percent: snapshot.maplightLandPercent ?? 0)
    }
}

struct MaplightComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MaplightEntry

    var body: some View {
        switch family {
        case .accessoryInline:
            Label("Maplight \(String(format: "%.3f%%", entry.percent))",
                  systemImage: "light.beacon.max.fill")
        case .accessoryCircular:
            Gauge(value: entry.percent, in: 0...100) {
                Image(systemName: "light.beacon.max.fill")
            } currentValueLabel: {
                Text(String(format: "%.2f", entry.percent))
                    .minimumScaleFactor(0.45)
            }
            .gaugeStyle(.accessoryCircular)
        default:
            VStack(alignment: .leading, spacing: 2) {
                Label("Maplight", systemImage: "light.beacon.max.fill")
                    .font(.caption2).foregroundStyle(.orange)
                Text(String(format: "%.3f%%", entry.percent)).font(.headline)
                Text("Earth land uncovered").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct MaplightWatchComplication: Widget {
    let kind = "MaplightWatchComplication"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MaplightProvider()) { entry in
            MaplightComplicationView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Maplight Coverage")
        .description("Your estimated Earth land coverage.")
        .supportedFamilies([.accessoryCircular, .accessoryInline, .accessoryRectangular])
    }
}

struct Entry: TimelineEntry {
    let date: Date
    let count: Int
    let percent: Int
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, count: 0, percent: 0) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(load()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let entry = load()
        complicationLog.info("Complication timeline: \(entry.count, privacy: .public) visited, \(entry.percent, privacy: .public)%")
        completion(Timeline(entries: [entry], policy: .never))
    }
    private func load() -> Entry {
        guard let data = UserDefaults(suiteName: watchAppGroupID)?.data(forKey: "watchSnapshot"),
              let s = try? JSONDecoder().decode(CompSnapshot.self, from: data) else {
            return Entry(date: .now, count: 0, percent: 0)
        }
        return Entry(date: .now, count: s.visitedCount, percent: s.worldPercent)
    }
}

struct MapsakeWatchComplicationEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: Entry

    var body: some View {
        switch family {
        case .accessoryInline:
            Text("\(entry.count) countries")
        case .accessoryCircular:
            VStack(spacing: 0) {
                Image(systemName: "globe.americas.fill").font(.system(size: 12))
                Text("\(entry.count)").font(.system(size: 20, weight: .bold, design: .rounded))
            }
        default: // accessoryRectangular
            VStack(alignment: .leading, spacing: 1) {
                Label("Mapsake", systemImage: "globe.americas.fill")
                    .font(.caption2).foregroundStyle(.secondary)
                Text("\(entry.count) countries").font(.headline)
                Text("\(entry.percent)% of the world").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct MapsakeWatchComplication: Widget {
    // Existing watch faces refer to this complication by its original kind.
    let kind: String = "VisitedWatchComplication"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            MapsakeWatchComplicationEntryView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Countries Visited")
        .description("Your visited country count.")
        .supportedFamilies([.accessoryCircular, .accessoryInline, .accessoryRectangular])
    }
}

private struct NextEntry: TimelineEntry {
    let date: Date
    let destination: CompNextDestination?
}

private struct NextProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextEntry {
        NextEntry(date: .now, destination: CompNextDestination(
            countryISO2: "DE", countryName: "Germany", startDate: nil,
            capitalTimeZoneIdentifier: "Europe/Berlin"))
    }

    func getSnapshot(in context: Context, completion: @escaping (NextEntry) -> Void) {
        completion(load())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NextEntry>) -> Void) {
        let entry = load()
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60))))
    }

    private func load() -> NextEntry {
        guard let data = UserDefaults(suiteName: watchAppGroupID)?.data(forKey: "watchSnapshot"),
              let snapshot = try? JSONDecoder().decode(CompSnapshot.self, from: data) else {
            return NextEntry(date: .now, destination: nil)
        }
        return NextEntry(date: .now, destination: snapshot.nextDestinations?.first)
    }
}

private struct NextComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NextEntry

    var body: some View {
        if let destination = entry.destination {
            switch family {
            case .accessoryInline:
                Text(verbatim: "\(complicationFlag(destination.countryISO2)) \(destination.countryName)")
            case .accessoryCircular:
                VStack(spacing: 0) {
                    Text(verbatim: complicationFlag(destination.countryISO2)).font(.title3)
                    Image(systemName: "sparkles").font(.caption2)
                }
            default:
                VStack(alignment: .leading, spacing: 1) {
                    Label("Next", systemImage: "sparkles")
                        .font(.caption2).foregroundStyle(.secondary)
                    Text(verbatim: "\(complicationFlag(destination.countryISO2)) \(destination.countryName)")
                        .font(.headline).lineLimit(1)
                    if let zone = destination.capitalTimeZoneIdentifier {
                        Text(verbatim: complicationTime(in: zone, at: entry.date))
                            .font(.caption2.monospacedDigit())
                    }
                }
            }
        } else {
            Label("Add a Next place", systemImage: "sparkles")
        }
    }
}

struct NextDestinationWatchComplication: Widget {
    let kind = "NextDestinationWatchComplication"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NextProvider()) { entry in
            NextComplicationView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Next Destination")
        .description("Your next country and its local time.")
        .supportedFamilies([.accessoryCircular, .accessoryInline, .accessoryRectangular])
    }
}

private func complicationFlag(_ iso2: String) -> String {
    let base: UInt32 = 0x1F1E6
    var output = ""
    for scalar in iso2.uppercased().unicodeScalars where (65...90).contains(scalar.value) {
        if let value = UnicodeScalar(base + scalar.value - 65) { output.unicodeScalars.append(value) }
    }
    return output
}

private func complicationTime(in identifier: String, at date: Date) -> String {
    guard let zone = TimeZone(identifier: identifier) else { return "" }
    let formatter = DateFormatter()
    formatter.locale = .autoupdatingCurrent
    formatter.timeZone = zone
    formatter.timeStyle = .short
    return formatter.string(from: date)
}
