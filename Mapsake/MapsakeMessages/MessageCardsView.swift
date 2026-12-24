//
//  MessageCardsView.swift
//  MapsakeMessages
//
//  The "Cards" mode of the iMessage extension: a few shareable travel cards built from the
//  App-Group snapshot. Tapping a card renders it to an image and inserts it into the conversation.
//

import SwiftUI

struct MessageCardsView: View {
    let snapshot: MessagesSnapshot
    let onSend: (UIImage) -> Void

    private var accent: Color { snapshot.color() }
    private var iso: [String] { snapshot.countries().sorted() }
    private var world: MStat? { snapshot.worldStat() }
    private var combinedISO: [String] {
        Array(Set(snapshot.countries("visited"))
            .union(snapshot.countries("lived"))
            .union(snapshot.countries("next"))).sorted()
    }
    private var hasShareableContent: Bool {
        !combinedISO.isEmpty
            || !(snapshot.nextDestinations ?? []).isEmpty
            || !(snapshot.clockCities ?? []).isEmpty
            || !(snapshot.recentTrips ?? []).isEmpty
            || !(snapshot.featuredPlaces ?? []).isEmpty
            || snapshot.achievements?.recent.isEmpty == false
            || snapshot.maplight != nil
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if !hasShareableContent {
                    VStack(spacing: 8) {
                        Image(systemName: "globe").font(.system(size: 40)).foregroundStyle(accent)
                        Text("Open the app and mark some places, then your travel cards will appear here to send.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .padding(.top, 40).padding(.horizontal, 24)
                } else {
                    Text("Tap a card to add it to your message")
                        .font(.caption).foregroundStyle(.secondary)
                    if !combinedISO.isEmpty {
                        let combined = snapshot.worldStat("combined")
                        cardButton(MapCard(
                            fills: MapFills.combined(snapshot),
                            count: combined?.count ?? combinedISO.count,
                            percent: combined?.percent ?? 0, accent: accent))
                    }
                    if !iso.isEmpty {
                        cardButton(CountriesCard(
                            count: world?.count ?? iso.count, total: world?.total ?? 195,
                            percent: world?.percent ?? 0, accent: accent))
                        cardButton(FlagsCard(
                            flags: iso.map(flagEmoji), count: world?.count ?? iso.count,
                            accent: accent))
                    }
                    if let destination = snapshot.nextDestinations?.first {
                        cardButton(NextMessageCard(destination: destination, accent: snapshot.color("next")))
                    }
                    if let cities = snapshot.clockCities, !cities.isEmpty {
                        cardButton(ClockMessageCard(cities: Array(cities.prefix(3)), accent: accent))
                    }
                    if let trip = snapshot.recentTrips?.first {
                        cardButton(JourneyMessageCard(trip: trip, accent: accent))
                    }
                    if let achievements = snapshot.achievements,
                       let recent = achievements.recent.first {
                        cardButton(AchievementMessageCard(
                            achievement: recent, unlocked: achievements.unlocked,
                            total: achievements.total, accent: accent))
                    }
                    if let maplight = snapshot.maplight {
                        cardButton(MaplightMessageCard(maplight: maplight))
                    }
                    if let places = snapshot.featuredPlaces, !places.isEmpty {
                        cardButton(ParksMessageCard(places: places, accent: .green))
                    }
                }
            }
            .padding()
        }
    }

    @ViewBuilder
    private func cardButton<C: View>(_ card: C) -> some View {
        Button { onSend(render(card)) } label: { card }
            .buttonStyle(.plain)
    }

    @MainActor
    private func render<C: View>(_ card: C) -> UIImage {
        let renderer = ImageRenderer(content: card.frame(width: 360))
        renderer.scale = 3
        return renderer.uiImage ?? UIImage()
    }
}

private func cardChrome<C: View>(_ accent: Color, @ViewBuilder _ content: () -> C) -> some View {
    content()
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [Color(white: 0.10), .black], startPoint: .top, endPoint: .bottom))
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(accent.opacity(0.3), lineWidth: 1))
}

private func brandFooter() -> some View {
    Text("Mapsake")
        .font(.system(.caption, design: .rounded).weight(.semibold))
        .foregroundStyle(.white.opacity(0.65))
}

struct MapCard: View {
    let fills: [String: Color]
    let count: Int, percent: Int
    let accent: Color
    var body: some View {
        cardChrome(accent) {
            VStack(alignment: .leading, spacing: 14) {
                Text("MY TRAVEL MAP").font(.caption.weight(.bold)).tracking(2).foregroundStyle(accent)
                MiniMap(fills: fills)
                    .frame(height: 170)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(count)").font(.system(size: 38, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                    Text("countries · \(percent)% of the world").font(.subheadline).foregroundStyle(.white.opacity(0.7))
                }
                brandFooter()
            }
        }
    }
}

struct CountriesCard: View {
    let count: Int, total: Int, percent: Int
    let accent: Color
    var body: some View {
        cardChrome(accent) {
            VStack(alignment: .leading, spacing: 14) {
                Text("MY TRAVELS").font(.caption.weight(.bold)).tracking(2).foregroundStyle(accent)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(count)").font(.system(size: 64, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                    Text("/ \(total) countries").font(.headline).foregroundStyle(.white.opacity(0.6))
                }
                Text("I've been to \(percent)% of the world")
                    .font(.title3.weight(.semibold)).foregroundStyle(accent)
                brandFooter()
            }
        }
    }
}

struct FlagsCard: View {
    let flags: [String], count: Int
    let accent: Color
    private let cols = [GridItem(.adaptive(minimum: 38), spacing: 6)]
    var body: some View {
        cardChrome(accent) {
            VStack(alignment: .leading, spacing: 14) {
                Text("PASSPORT STAMPS").font(.caption.weight(.bold)).tracking(2).foregroundStyle(accent)
                LazyVGrid(columns: cols, spacing: 6) {
                    ForEach(Array(flags.prefix(48).enumerated()), id: \.offset) { _, f in
                        Text(f).font(.system(size: 26))
                    }
                }
                Text("\(count) countries and counting").font(.subheadline).foregroundStyle(.white.opacity(0.7))
                brandFooter()
            }
        }
    }
}

struct NextMessageCard: View {
    let destination: MNextDestination
    let accent: Color

    var body: some View {
        cardChrome(accent) {
            VStack(alignment: .leading, spacing: 13) {
                Text("UP NEXT").font(.caption.weight(.bold)).tracking(2).foregroundStyle(accent)
                Text(verbatim: "\(flagEmoji(destination.countryISO2)) \(destination.countryName)")
                    .font(.system(size: 34, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                if let date = destination.startDate {
                    Label {
                        Text(date, format: .dateTime.month(.abbreviated).day().year())
                    } icon: { Image(systemName: "calendar") }
                    .foregroundStyle(accent)
                }
                HStack(spacing: 14) {
                    if let capital = destination.capital {
                        Label(capital, systemImage: "building.columns.fill")
                    }
                    if let zone = destination.capitalTimeZoneIdentifier {
                        Label(messageTime(in: zone), systemImage: "clock.fill")
                    }
                }
                .font(.subheadline).foregroundStyle(.white.opacity(0.72))
                Text(verbatim: [destination.currency, destination.plugTypes]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.white.opacity(0.62))
                brandFooter()
            }
        }
    }
}

struct ClockMessageCard: View {
    let cities: [MClockCity]
    let accent: Color

    var body: some View {
        cardChrome(accent) {
            VStack(alignment: .leading, spacing: 13) {
                Text("MY WORLD CLOCK").font(.caption.weight(.bold)).tracking(2).foregroundStyle(accent)
                ForEach(cities) { city in
                    HStack {
                        Text(verbatim: "\(flagEmoji(city.countryISO2)) \(city.name)")
                            .font(.headline).foregroundStyle(.white).lineLimit(1)
                        Spacer()
                        Text(verbatim: messageTime(in: city.timeZoneIdentifier))
                            .font(.headline.monospacedDigit()).foregroundStyle(accent)
                    }
                }
                brandFooter()
            }
        }
    }
}

struct JourneyMessageCard: View {
    let trip: MTripSummary
    let accent: Color

    var body: some View {
        cardChrome(accent) {
            VStack(alignment: .leading, spacing: 12) {
                Text("RECENT JOURNEY").font(.caption.weight(.bold)).tracking(2).foregroundStyle(accent)
                Text(verbatim: trip.countryISO2.map(flagEmoji).joined()).font(.title2)
                Text(verbatim: trip.title)
                    .font(.system(size: 32, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                Text(verbatim: messageDateRange(trip.startDate, trip.endDate))
                    .font(.subheadline).foregroundStyle(accent)
                if trip.stopNames.count > 1 {
                    Text(verbatim: trip.stopNames.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.white.opacity(0.68)).lineLimit(2)
                }
                brandFooter()
            }
        }
    }
}

struct AchievementMessageCard: View {
    let achievement: MAchievements.Recent
    let unlocked: Int
    let total: Int
    let accent: Color

    var body: some View {
        cardChrome(accent) {
            VStack(alignment: .leading, spacing: 14) {
                Text("LATEST ACHIEVEMENT").font(.caption.weight(.bold)).tracking(2).foregroundStyle(accent)
                HStack(spacing: 16) {
                    Image(systemName: achievement.icon)
                        .font(.system(size: 48)).foregroundStyle(accent)
                    Text(verbatim: achievement.title)
                        .font(.system(size: 28, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white).lineLimit(3)
                }
                Text("\(unlocked) of \(total) unlocked")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.68))
                brandFooter()
            }
        }
    }
}

struct MaplightMessageCard: View {
    let maplight: MMaplight

    var body: some View {
        cardChrome(.orange) {
            VStack(alignment: .leading, spacing: 12) {
                Text("MAPLIGHT").font(.caption.weight(.bold)).tracking(2).foregroundStyle(.orange)
                Text(String(format: "%.3f%%", maplight.landPercent))
                    .font(.system(size: 54, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                Text("of Earth’s land uncovered")
                    .font(.title3.weight(.semibold)).foregroundStyle(.orange)
                Text("\(maplight.countries) countries · \(maplight.origins) origins")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.68))
                brandFooter()
            }
        }
    }
}

struct ParksMessageCard: View {
    let places: [MFeaturedPlace]
    let accent: Color

    var body: some View {
        cardChrome(accent) {
            VStack(alignment: .leading, spacing: 12) {
                Text("PARKS & HERITAGE").font(.caption.weight(.bold)).tracking(2).foregroundStyle(accent)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(places.count)")
                        .font(.system(size: 52, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                    Text("places marked").font(.headline).foregroundStyle(.white.opacity(0.65))
                }
                Text(verbatim: places.prefix(3).map {
                    "\($0.countryISO2.map(flagEmoji) ?? "") \($0.name)"
                }.joined(separator: "  ·  "))
                .font(.subheadline).foregroundStyle(.white.opacity(0.72)).lineLimit(3)
                brandFooter()
            }
        }
    }
}

private func messageTime(in identifier: String, at date: Date = .now) -> String {
    guard let zone = TimeZone(identifier: identifier) else { return "" }
    let formatter = DateFormatter()
    formatter.locale = .autoupdatingCurrent
    formatter.timeZone = zone
    formatter.timeStyle = .short
    return formatter.string(from: date)
}

private func messageDateRange(_ start: Date, _ end: Date) -> String {
    let style = Date.FormatStyle.dateTime.month(.abbreviated).day().year()
    if Calendar.current.isDate(start, inSameDayAs: end) { return start.formatted(style) }
    return "\(start.formatted(.dateTime.month(.abbreviated).day())) – \(end.formatted(style))"
}
