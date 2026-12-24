//
//  AccessoryWidgets.swift
//  MapsakeWidgetsExtension
//
//  Lock-screen + StandBy accessory widgets: an inline "world %" line, a circular world-% gauge, and
//  a rectangular "visited N/total, C continents" summary. All read the same App-Group snapshot the
//  home-screen widgets use. (The system home-screen widgets already cover StandBy.)
//

import WidgetKit
import SwiftUI

private let accessoryContinents = ["AF", "AS", "EU", "NA", "OC", "SA"]

/// Regional-indicator flag from an ISO2 code (the widget target has no gazetteer; this is enough).
private func accessoryFlag(_ iso2: String) -> String {
    let base: UInt32 = 0x1F1E6
    var s = ""
    for u in iso2.uppercased().unicodeScalars where ("A"..."Z").contains(Character(u)) {
        if let scalar = UnicodeScalar(base + (u.value - 65)) { s.unicodeScalars.append(scalar) }
    }
    return s
}

private struct AccessoryEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

private struct AccessoryProvider: TimelineProvider {
    func placeholder(in context: Context) -> AccessoryEntry { AccessoryEntry(date: .now, snapshot: WidgetStore.load()) }
    func getSnapshot(in context: Context, completion: @escaping (AccessoryEntry) -> Void) {
        completion(AccessoryEntry(date: .now, snapshot: WidgetStore.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<AccessoryEntry>) -> Void) {
        completion(Timeline(entries: [AccessoryEntry(date: .now, snapshot: WidgetStore.load())], policy: .never))
    }
}

private struct StatsAccessoryView: View {
    @Environment(\.widgetFamily) private var family
    let snapshot: WidgetSnapshot

    private var style: WidgetStylePreference {
        snapshot.widgetCustomization?.travelStats ?? .travelStats
    }
    private var accent: Color { Color(widgetHex: style.accent) }

    private var world: WStat { snapshot.stats["visited"]?["World"] ?? WStat(count: 0, total: 195, percent: 0) }
    private var continents: Int { accessoryContinents.filter { (snapshot.stats["visited"]?[$0]?.count ?? 0) > 0 }.count }
    private var nextFlags: String {
        (snapshot.fillISO["next"] ?? []).prefix(4).map(accessoryFlag).joined(separator: " ")
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            if style.layout == .details {
                Label("\(world.count) of \(world.total) countries", systemImage: "globe.americas.fill")
            } else if style.layout == .visual, let maplight = snapshot.maplight {
                Label("Maplight \(String(format: "%.3f%%", maplight.landPercent))",
                      systemImage: "light.beacon.max.fill")
            } else {
                Label("\(world.count) countries · \(world.percent)%", systemImage: "globe.americas.fill")
            }
        case .accessoryCircular:
            Gauge(value: Double(world.percent), in: 0...100) {
                Image(systemName: "globe.americas.fill")
            } currentValueLabel: {
                Text("\(world.percent)")
            }
            .gaugeStyle(.accessoryCircular)
            .tint(accent)
            .containerBackground(for: .widget) { Color.clear }
        default:   // accessoryRectangular
            VStack(alignment: .leading, spacing: 2) {
                Label("Visited \(world.count)/\(world.total)", systemImage: "globe.americas.fill")
                    .font(.headline).foregroundStyle(accent).widgetAccentable()
                Text("\(world.percent)% of the world · \(continents) continents").font(.caption2)
                if let maplight = snapshot.maplight {
                    Text("Maplight \(String(format: "%.3f%%", maplight.landPercent)) · \(maplight.origins) origins")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if !nextFlags.isEmpty { Text("Next: \(nextFlags)").font(.caption2).foregroundStyle(.secondary) }
            }
            .containerBackground(for: .widget) { Color.clear }
        }
    }
}

struct StatsAccessoryWidget: Widget {
    let kind = "StatsAccessoryWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AccessoryProvider()) { entry in
            StatsAccessoryView(snapshot: entry.snapshot)
                .widgetURL(URL(string: "mapsake://tab/passport"))
        }
        .configurationDisplayName("Travel stats")
        .description("Your world percentage and countries, on the Lock Screen.")
        .supportedFamilies([.accessoryInline, .accessoryCircular, .accessoryRectangular])
    }
}
