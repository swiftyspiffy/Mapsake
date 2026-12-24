//
//  AchievementsWidget.swift
//  MapsakeWidgetsExtension
//
//  A home-screen widget for achievement progress. Small: unlocked/total with a progress ring.
//  Medium: that plus a row of your most-recent achievement icons. Large: a grid of recent ones.
//  Reads the app's shared snapshot (the app computes the summary; the widget just renders).
//

import WidgetKit
import SwiftUI
import OSLog

private let achLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Mapsake", category: "widget")

struct AchievementsProvider: TimelineProvider {
    func placeholder(in context: Context) -> AchievementsEntry {
        AchievementsEntry(date: .now, snapshot: WidgetStore.load())
    }
    func getSnapshot(in context: Context, completion: @escaping (AchievementsEntry) -> Void) {
        completion(AchievementsEntry(date: .now, snapshot: WidgetStore.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<AchievementsEntry>) -> Void) {
        let snap = WidgetStore.load()
        achLog.info("Achievements timeline: \(snap.achievements?.unlocked ?? 0, privacy: .public) unlocked")
        completion(Timeline(entries: [AchievementsEntry(date: .now, snapshot: snap)], policy: .never))
    }
}

struct AchievementsEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct AchievementsWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: AchievementsEntry

    private var summary: AchievementsSummary { entry.snapshot.achievements ?? .init(unlocked: 0, total: 0, recent: []) }
    private var style: WidgetStylePreference {
        entry.snapshot.widgetCustomization?.achievements ?? .achievements
    }
    private var accent: Color { Color(widgetHex: style.accent) }
    private var textColor: Color { Color(widgetHex: style.text) }
    private var fraction: Double { summary.total > 0 ? Double(summary.unlocked) / Double(summary.total) : 0 }

    var body: some View {
        ZStack {
            if style.layout == .visual {
                    small
            } else if style.layout == .details {
                family == .systemSmall ? AnyView(small) : AnyView(large)
            } else {
                switch family {
                case .systemSmall: small
                case .systemLarge: large
                default: medium
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .mapsakeWidgetBackground(style)
    }

    private var small: some View {
        VStack(spacing: 8) {
            ZStack {
                WidgetRing(fraction: fraction, accent: accent).frame(width: 64, height: 64)
                Image(systemName: "rosette").font(.title3).foregroundStyle(accent).widgetAccentable()
            }
            Text("\(summary.unlocked) of \(summary.total)")
                .font(.caption.weight(.bold)).foregroundStyle(textColor)
            Text("unlocked").font(.caption2).foregroundStyle(textColor.opacity(0.55))
        }
        .padding()
    }

    private var medium: some View {
        HStack(spacing: 16) {
            VStack(spacing: 6) {
                ZStack {
                    WidgetRing(fraction: fraction, accent: accent).frame(width: 58, height: 58)
                    Text("\(summary.unlocked)").font(.system(size: 20, weight: .heavy, design: .rounded)).foregroundStyle(textColor)
                }
                Text("of \(summary.total)").font(.caption2).foregroundStyle(textColor.opacity(0.55))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Achievements").font(.headline).foregroundStyle(textColor)
                iconRow(Array(summary.recent.prefix(5)))
                Text(summary.recent.first?.title ?? "Keep exploring to earn more")
                    .font(.caption2).foregroundStyle(textColor.opacity(0.65)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding()
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "rosette").foregroundStyle(accent).widgetAccentable()
                Text("Achievements").font(.headline).foregroundStyle(textColor)
                Spacer()
                Text("\(summary.unlocked) / \(summary.total)").font(.subheadline.weight(.bold)).foregroundStyle(accent)
            }
            WidgetProgressBar(fraction: fraction, accent: accent).frame(height: 6)
            let cols = [GridItem(.adaptive(minimum: 58), spacing: 12)]
            LazyVGrid(columns: cols, alignment: .leading, spacing: 12) {
                ForEach(Array(summary.recent.prefix(9).enumerated()), id: \.offset) { _, a in
                    VStack(spacing: 4) {
                        Image(systemName: a.icon).font(.title3).foregroundStyle(accent).frame(height: 24)
                            .widgetAccentable()
                        Text(a.title).font(.system(size: 9)).foregroundStyle(textColor.opacity(0.72))
                            .lineLimit(2).multilineTextAlignment(.center)
                    }
                    .frame(width: 58)
                }
            }
            Spacer(minLength: 0)
        }
        .padding()
    }

    private func iconRow(_ items: [AchievementsSummary.Recent]) -> some View {
        HStack(spacing: 10) {
            if items.isEmpty {
                Image(systemName: "lock").foregroundStyle(textColor.opacity(0.3))
            } else {
                ForEach(Array(items.enumerated()), id: \.offset) { _, a in
                    Image(systemName: a.icon).font(.body).foregroundStyle(accent).widgetAccentable()
                }
            }
        }
    }
}

/// A thin rounded progress bar (large widget).
struct WidgetProgressBar: View {
    let fraction: Double
    let accent: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.14))
                Capsule().fill(accent).frame(width: g.size.width * max(0.01, min(1, fraction)))
                    .widgetAccentable()
            }
        }
    }
}

struct AchievementsWidget: Widget {
    let kind: String = "AchievementsWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AchievementsProvider()) { entry in
            AchievementsWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Achievements")
        .description("Your achievement progress and recent unlocks.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}
