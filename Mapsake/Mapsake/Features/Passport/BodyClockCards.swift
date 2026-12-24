//
//  BodyClockCards.swift
//  Mapsake
//
//  The Body Clock passport card set: the jet-lag ledger of your life as shareable cards.
//  (a) the vivid headline (hours of jet lag + east/west split), (b) the 24 hour-bands strip,
//  (c) the classic facts list (longest day, biggest hop, ...). All derive from BodyClockStats
//  and the standard card chrome, so they recolor and share like every passport card.
//

import SwiftUI

// MARK: - Vivid headline

struct BodyClockHeadlineCard: View {
    let data: PassportData
    let stats: BodyClockStats
    var theme: ShareTheme = .dark

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("BODY CLOCK")
                .font(.system(size: 11, weight: .bold))
                .kerning(1.6)
                .foregroundStyle(PassportPalette.highlight(data.accent, theme))
            if stats.isEmpty {
                emptyMessage(theme)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(stats.jetLagHours.formatted())
                        .font(.system(size: 56, weight: .bold).monospacedDigit())
                        .foregroundStyle(theme.text)
                    Text("hours of jet lag")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(theme.text.opacity(0.85))
                }
                HStack(spacing: 18) {
                    stat(String(localized: "\(stats.zonesCrossed) time zones crossed"))
                    stat(String(localized: "\(stats.bandsVisited.count) of 24 hour bands"))
                }
                splitBar
            }
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCardVivid(data.accent, theme: theme)
    }

    private func stat(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(theme.text.opacity(0.8))
    }

    /// East vs west: which way your body clock has been pulled.
    private var splitBar: some View {
        let east = stats.eastShare
        let pctE = "\(Int((east * 100).rounded()))%"
        let pctW = "\(Int(((1 - east) * 100).rounded()))%"
        return VStack(spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    Capsule().fill(data.accent)
                        .frame(width: max(8, geo.size.width * east))
                    Capsule().fill(theme.text.opacity(0.35))
                }
            }
            .frame(height: 8)
            HStack {
                Text("\(pctE) east")
                Spacer()
                Text("\(pctW) west")
            }
            .font(.caption2)
            .foregroundStyle(theme.text.opacity(0.65))
        }
    }
}

// MARK: - Hour bands strip

struct BodyClockBandsCard: View {
    let data: PassportData
    let stats: BodyClockStats
    var theme: ShareTheme = .dark

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: "clock").foregroundStyle(data.accent)
                Text("Hour bands of the world").foregroundStyle(theme.text)
            }
            .font(.title3.bold())
            if stats.isEmpty {
                emptyMessage(theme)
            } else {
                Text("You've stood in \(stats.bandsVisited.count) of Earth's 24 hour bands.")
                    .font(.subheadline)
                    .foregroundStyle(theme.subtext)
                VStack(spacing: 5) {
                    HStack(spacing: 2.5) {
                        ForEach(-12..<12, id: \.self) { band in
                            Capsule()
                                .fill(stats.bandsVisited.contains(band) ? data.accent : theme.mapLand)
                                .frame(height: 44)
                        }
                    }
                    HStack {
                        Text(verbatim: "-12h")
                        Spacer()
                        Text(verbatim: "UTC")
                        Spacer()
                        Text(verbatim: "+11h")
                    }
                    .font(.caption2)
                    .foregroundStyle(theme.subtext)
                }
                Text("Approximate solar time bands, computed on this device.")
                    .font(.caption2)
                    .foregroundStyle(theme.subtext.opacity(0.8))
            }
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCard(data.accent, theme: theme)
    }
}

// MARK: - Classic facts

struct BodyClockFactsCard: View {
    let data: PassportData
    let stats: BodyClockStats
    var theme: ShareTheme = .dark

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "airplane.circle").foregroundStyle(data.accent)
                Text("Body Clock").foregroundStyle(theme.text)
            }
            .font(.title3.bold())
            if stats.isEmpty {
                emptyMessage(theme)
            } else {
                VStack(spacing: 0) {
                    if stats.longestDayHours > 24 {
                        row("sun.horizon", String(localized: "Longest day"),
                            hours(stats.longestDayHours, stats.longestDayYear))
                    }
                    if stats.shortestDayHours < 24 {
                        row("moon.stars", String(localized: "Shortest day"),
                            hours(stats.shortestDayHours, stats.shortestDayYear))
                    }
                    if let hop = stats.biggestHop, !hop.from.isEmpty, !hop.to.isEmpty {
                        row("airplane", String(localized: "Biggest hop"),
                            String(localized: "\(hop.zones) zones · \(hop.from) to \(hop.to)"))
                    }
                    row("arrow.left.arrow.right", String(localized: "Time zones crossed"),
                        stats.zonesCrossed.formatted())
                    if let far = stats.farthestFromHome, far > 0 {
                        row("house", String(localized: "Farthest from home"),
                            String(localized: "\(far) hours away"))
                    }
                }
            }
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCard(data.accent, theme: theme)
    }

    private func hours(_ h: Int, _ year: Int?) -> String {
        let base = String(localized: "\(h) hours")
        guard let year else { return base }
        return base + " · " + String(year)
    }

    private func row(_ icon: String, _ title: String, _ value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.footnote)
                .foregroundStyle(data.accent)
                .frame(width: 22)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(theme.text)
            Spacer(minLength: 8)
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.vertical, 9)
    }
}

private func emptyMessage(_ theme: ShareTheme) -> some View {
    Text("Add dated photos or places to wind up your body clock.")
        .font(.subheadline)
        .foregroundStyle(theme.subtext)
        .padding(.vertical, 18)
}
