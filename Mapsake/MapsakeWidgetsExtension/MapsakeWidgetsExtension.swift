//
//  MapsakeWidgetsExtension.swift
//  MapsakeWidgetsExtension
//
//  The "Map and Stats" widget (2x2 / 4x2 / 4x4). Reads the app's shared snapshot
//  and renders a region-cropped map with the chosen variant's fills + stats.
//

import WidgetKit
import SwiftUI
import OSLog

private let widgetLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Mapsake", category: "widget")

struct Provider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: .now, config: ConfigurationAppIntent(), snapshot: WidgetStore.load())
    }
    func snapshot(for configuration: ConfigurationAppIntent, in context: Context) async -> Entry {
        Entry(date: .now, config: configuration, snapshot: WidgetStore.load())
    }
    func timeline(for configuration: ConfigurationAppIntent, in context: Context) async -> Timeline<Entry> {
        // The app reloads timelines whenever data changes, so we don't poll.
        let snapshot = WidgetStore.load()
        let visited = snapshot.fillISO["visited"]?.count ?? 0
        widgetLog.info("Timeline built: variant=\(configuration.variant.rawValue, privacy: .public), region=\(configuration.region.rawValue, privacy: .public), \(visited, privacy: .public) visited countries")
        return Timeline(entries: [Entry(date: .now, config: configuration, snapshot: snapshot)], policy: .never)
    }
}

struct Entry: TimelineEntry {
    let date: Date
    let config: ConfigurationAppIntent
    let snapshot: WidgetSnapshot
}

struct MapsakeWidgetsExtensionEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: Entry

    private func color(_ key: String) -> Color {
        key == "maplight"
            ? .orange
            : Color(widgetHex: entry.snapshot.colors[key] ?? "F59E33FF")
    }

    private var style: WidgetStylePreference {
        entry.snapshot.widgetCustomization?.mapStats ?? .mapStats
    }
    private var accent: Color { Color(widgetHex: style.accent) }
    private var textColor: Color { Color(widgetHex: style.text) }
    private var widgetBackground: some View { WidgetGradient(style: style) }

    /// Resolve both layers together so state geometry is decoded only when this widget needs it.
    /// A reached country always keeps its full rolled-up fill. Renderable state/province detail is
    /// layered on top with an outline, so the United Kingdom, Canada, the United States, and every
    /// other country remain equally legible at compact widget scale.
    private func mapColors() -> (countries: [String: Color], states: [String: Color]) {
        let snap = entry.snapshot
        let statuses = entry.config.variant.statuses
        let needsStates = style.showsRegionalDetail
            && statuses.contains { !(snap.stateISO?[$0] ?? []).isEmpty }
        let geometry = needsStates ? WidgetGeometry.states : [:]
        var countries: [String: Color] = [:]
        var states: [String: Color] = [:]

        for status in entry.config.variant.statuses {
            let c = color(status)
            let renderableCodes = (snap.stateISO?[status] ?? []).filter {
                !(geometry[$0] ?? []).isEmpty
            }
            for iso in snap.fillISO[status] ?? [] {
                countries[iso] = c
            }
            for code in renderableCodes { states[code] = c }
        }
        return (countries, states)
    }

    private var stat: WStat {
        entry.snapshot.stats[entry.config.variant.rawValue]?[entry.config.region.statsKey]
            ?? WStat(count: 0, total: 0, percent: 0)
    }

    private var isWorld: Bool { entry.config.region == .world }
    private var isMaplight: Bool { entry.config.variant == .maplight }

    var body: some View {
        let colors = mapColors()
        let map = WidgetMap(fill: colors.countries,
                            land: Color(widgetHex: style.unvisitedLand)
                                .opacity(isMaplight ? 0.92 : 0.82),
                            bbox: entry.config.region.bbox,
                            regionContinent: entry.config.region.continentName,
                            stateColors: colors.states,
                            maplightCells: isMaplight ? (entry.snapshot.maplight?.cells ?? []) : [])
        Group {
            if style.layout == .details {
                statPanel(showRing: family == .systemLarge && isWorld)
            } else if family == .systemMedium || style.layout == .visual {
                ZStack(alignment: .bottomLeading) {
                    widgetBackground; map
                    cornerBadge.padding(14)
                }
            } else {
                VStack(spacing: 0) {
                    ZStack { widgetBackground; map }
                    statPanel(showRing: family == .systemLarge && isWorld)
                        .frame(height: family == .systemLarge ? 96 : 64)
                }
            }
        }
        .mapsakeWidgetBackground(style)
    }

    // MARK: Overlays

    private var cornerBadge: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(isMaplight
                 ? String(format: "%.3f%%", entry.snapshot.maplight?.landPercent ?? 0)
                 : "\(stat.percent)%")
                .font(.system(size: 27, weight: .heavy, design: .rounded)).foregroundStyle(accent)
                .widgetAccentable()
            Text(isMaplight
                 ? "\(entry.snapshot.maplight?.origins ?? 0) Origins"
                 : (isWorld ? "\(stat.count) Countries" : "\(stat.count) / \(stat.total)"))
                .font(.caption2.weight(.semibold)).foregroundStyle(textColor.opacity(0.85))
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .widgetChip(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func statPanel(showRing: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(isMaplight
                     ? String(format: "%.3f%%", entry.snapshot.maplight?.landPercent ?? 0)
                     : "\(stat.percent)%")
                    .font(.system(size: 26, weight: .heavy, design: .rounded)).foregroundStyle(accent)
                    .widgetAccentable()
                Text(isMaplight ? "Maplight" : entry.config.region.label)
                    .font(.caption2).foregroundStyle(textColor.opacity(0.58))
            }
            Spacer()
            if showRing { WidgetRing(fraction: Double(stat.percent) / 100, accent: accent).frame(width: 56, height: 56) }
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Text(isMaplight
                     ? (entry.snapshot.maplight?.landSquareKilometers.formatted(
                        .number.precision(.fractionLength(0))) ?? "0")
                     : "\(stat.count)")
                    .font(.system(size: 30, weight: .heavy, design: .rounded)).foregroundStyle(textColor)
                Text(isMaplight ? "km² uncovered" : (isWorld ? "Countries" : "of \(stat.total)"))
                    .font(.caption2).foregroundStyle(textColor.opacity(0.58))
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(widgetBackground)
    }
}

struct WidgetRing: View {
    let fraction: Double
    let accent: Color
    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.14), lineWidth: 7)
            Circle().trim(from: 0, to: max(0.001, min(1, fraction)))
                .stroke(accent, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .widgetAccentable()
        }
    }
}

struct MapsakeWidgetsExtension: Widget {
    // Installed widgets keep this identifier across app updates.
    let kind: String = "VisitedWidgetsExtension"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: ConfigurationAppIntent.self, provider: Provider()) { entry in
            MapsakeWidgetsExtensionEntryView(entry: entry)
        }
        .configurationDisplayName("Map and Stats")
        .description("Shows where you have been on a map.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}
