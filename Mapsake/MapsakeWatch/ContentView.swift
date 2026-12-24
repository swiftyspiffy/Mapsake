//
//  ContentView.swift
//  MapsakeWatch
//
//  A glanceable, read-only companion for the current Mapsake experience. The phone computes a
//  bounded value snapshot; the watch never edits or reconstructs the user's travel records.
//

import SwiftUI

struct ContentView: View {
    @Environment(WatchConnectivityManager.self) private var connectivity
    @AppStorage(MovementFeature.defaultsKey) private var movementEnabled = MovementFeature.defaultEnabled
    private var snap: WatchSnapshot { connectivity.snapshot }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 9) {
                    WatchMap(
                        visitedISO: Set(snap.visitedISO),
                        livedISO: Set(snap.livedISO ?? []),
                        nextISO: Set(snap.nextISO ?? []),
                        visited: Color(hexRGBA: snap.visitedHex),
                        lived: Color(hexRGBA: snap.livedHex),
                        next: Color(hexRGBA: snap.nextHex)
                    )
                    .frame(height: 88)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityLabel("Combined travel map")

                    VStack(spacing: 0) {
                        Text("\(snap.visitedCount)")
                            .font(.system(size: 40, weight: .bold, design: .rounded))
                            .foregroundStyle(Color(hexRGBA: snap.visitedHex))
                        Text("countries").font(.caption2).foregroundStyle(.secondary)
                    }

                    HStack(spacing: 8) {
                        stat("\(snap.worldPercent)%", "world")
                        stat("\(snap.continents)", "continents")
                    }
                    HStack(spacing: 8) {
                        stat("\(snap.livedCount)", "lived", Color(hexRGBA: snap.livedHex))
                        stat("\(snap.nextCount)", "next", Color(hexRGBA: snap.nextHex))
                    }

                    if movementEnabled {
                        NavigationLink { WatchMovementView() } label: { Label("Movement", systemImage: "figure.walk") }
                    }
                    destinationLink
                    clockLink
                    journeyLink
                    highlightsLink

                    if let percent = snap.maplightLandPercent {
                        VStack(spacing: 5) {
                            Label("Maplight", systemImage: "light.beacon.max.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                            Text(String(format: "%.3f%%", percent))
                                .font(.title3.bold())
                            HStack {
                                stat("\(snap.maplightCountries ?? 0)", "countries", .orange)
                                stat("\(snap.maplightOrigins ?? 0)", "origins", .orange)
                            }
                            Text("\((snap.maplightSquareKilometers ?? 0).formatted(.number.precision(.fractionLength(0)))) km² uncovered")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(7)
                        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
            }
            .navigationTitle("Mapsake")
        }
    }

    private var destinationLink: some View {
        NavigationLink {
            WatchNextView(destinations: snap.nextDestinations ?? [], accent: Color(hexRGBA: snap.nextHex))
        } label: {
            linkLabel("Next", "sparkles", detail: snap.nextDestinations?.first?.countryName)
        }
        .disabled((snap.nextDestinations ?? []).isEmpty)
    }

    private var clockLink: some View {
        NavigationLink {
            WatchClockView(cities: snap.clockCities ?? [])
        } label: {
            linkLabel("World Clock", "clock.badge.fill", detail: snap.clockCities?.first?.name)
        }
        .disabled((snap.clockCities ?? []).isEmpty)
    }

    private var journeyLink: some View {
        NavigationLink {
            WatchJourneysView(trips: snap.recentTrips ?? [], plans: snap.plannedTrips ?? [])
        } label: {
            linkLabel("Journeys", "point.topleft.down.to.point.bottomright.curvepath",
                      detail: snap.recentTrips?.first?.title)
        }
        .disabled((snap.recentTrips ?? []).isEmpty && (snap.plannedTrips ?? []).isEmpty)
    }

    private var highlightsLink: some View {
        let total = (snap.achievements ?? []).count + (snap.featuredPlaces ?? []).count
        return NavigationLink {
            WatchHighlightsView(
                achievements: snap.achievements ?? [], places: snap.featuredPlaces ?? [])
        } label: {
            linkLabel("Highlights", "rosette", detail: total > 0 ? "\(total)" : nil)
        }
        .disabled(total == 0)
    }

    private func linkLabel(_ title: LocalizedStringKey, _ symbol: String, detail: String?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 20)
            Text(title).font(.caption.weight(.semibold))
            Spacer(minLength: 2)
            if let detail, !detail.isEmpty {
                Text(verbatim: detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(8)
        .background(.gray.opacity(0.16), in: RoundedRectangle(cornerRadius: 9))
    }

    private func stat(_ value: String, _ label: LocalizedStringKey, _ color: Color = .primary) -> some View {
        VStack(spacing: 1) {
            Text(value).font(.headline).foregroundStyle(color)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .background(.gray.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct WatchNextView: View {
    let destinations: [WatchNextDestination]
    let accent: Color

    var body: some View {
        List(destinations) { destination in
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: "\(watchFlag(destination.countryISO2)) \(destination.countryName)")
                    .font(.headline)
                if let start = destination.startDate {
                    Text(start, format: .dateTime.month(.abbreviated).day().year())
                        .font(.caption).foregroundStyle(accent)
                }
                if let capital = destination.capital {
                    HStack {
                        Label(capital, systemImage: "building.columns.fill")
                        Spacer()
                        if let zone = destination.capitalTimeZoneIdentifier {
                            Text(verbatim: watchTime(in: zone)).monospacedDigit()
                        }
                    }
                    .font(.caption2)
                }
                Text(verbatim: [destination.currency, destination.plugTypes, destination.drivingSide]
                    .compactMap { $0 }.prefix(2).joined(separator: " · "))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
            .padding(.vertical, 3)
        }
        .navigationTitle("Next")
    }
}

private struct WatchClockView: View {
    let cities: [WatchClockCity]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            List(cities) { city in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "\(watchFlag(city.countryISO2)) \(city.name)")
                            .font(.caption.weight(.semibold)).lineLimit(1)
                        Text(verbatim: watchOffset(in: city.timeZoneIdentifier, at: context.date))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(verbatim: watchTime(in: city.timeZoneIdentifier, at: context.date))
                        .font(.headline.monospacedDigit())
                }
            }
        }
        .navigationTitle("World Clock")
    }
}

private struct WatchJourneysView: View {
    let trips: [WatchTripSummary]
    let plans: [WatchPlannedTrip]

    var body: some View {
        List {
            if !plans.isEmpty {
                Section("Next trips") {
                    ForEach(plans) { plan in
                        NavigationLink {
                            List(plan.days) { day in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(verbatim: day.title).font(.headline)
                                    if let date = day.date { Text(date, style: .date).font(.caption) }
                                    ForEach(Array(day.stops.enumerated()), id: \.offset) { _, title in Text(verbatim: title) }
                                }
                            }.navigationTitle(plan.title)
                        } label: { Label(plan.title, systemImage: "calendar") }
                    }
                }
            }
            ForEach(trips) { trip in
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: trip.countryISO2.map(watchFlag).joined())
                Text(verbatim: trip.title).font(.headline).lineLimit(2)
                Text(verbatim: watchDateRange(trip.startDate, trip.endDate))
                    .font(.caption2).foregroundStyle(.secondary)
                if trip.stopNames.count > 1 {
                    Text(verbatim: trip.stopNames.joined(separator: " · "))
                        .font(.caption2).lineLimit(2)
                }
                if trip.photoCount > 0 {
                    Label("\(trip.photoCount) photos", systemImage: "photo.stack.fill")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 3)
            }
        }
        .navigationTitle("Journeys")
    }
}

private struct WatchHighlightsView: View {
    let achievements: [WatchAchievement]
    let places: [WatchFeaturedPlace]

    var body: some View {
        List {
            if !achievements.isEmpty {
                Section("Achievements") {
                    ForEach(achievements) { achievement in
                        Label(achievement.title, systemImage: achievement.icon)
                    }
                }
            }
            if !places.isEmpty {
                Section("Parks & Heritage") {
                    ForEach(places) { place in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: "\(place.countryISO2.map(watchFlag) ?? "") \(place.name)")
                                .font(.caption.weight(.semibold))
                            Text(place.status == "next" ? "Next" : (place.status == "lived" ? "Lived" : "Visited"))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Highlights")
    }
}

private func watchFlag(_ iso2: String) -> String {
    let base: UInt32 = 0x1F1E6
    var output = ""
    for scalar in iso2.uppercased().unicodeScalars where (65...90).contains(scalar.value) {
        if let value = UnicodeScalar(base + scalar.value - 65) { output.unicodeScalars.append(value) }
    }
    return output
}

private func watchTime(in identifier: String, at date: Date = .now) -> String {
    guard let zone = TimeZone(identifier: identifier) else { return "" }
    let formatter = DateFormatter()
    formatter.locale = .autoupdatingCurrent
    formatter.timeZone = zone
    formatter.timeStyle = .short
    return formatter.string(from: date)
}

private func watchOffset(in identifier: String, at date: Date) -> String {
    guard let zone = TimeZone(identifier: identifier) else { return "" }
    let seconds = zone.secondsFromGMT(for: date)
    let sign = seconds < 0 ? "−" : "+"
    let totalMinutes = abs(seconds) / 60
    let hours = totalMinutes / 60
    let minutes = totalMinutes % 60
    return minutes == 0 ? "UTC\(sign)\(hours)" : String(format: "UTC%@%d:%02d", sign, hours, minutes)
}

private func watchDateRange(_ start: Date, _ end: Date) -> String {
    let style = Date.FormatStyle.dateTime.month(.abbreviated).day().year()
    guard !Calendar.current.isDate(start, inSameDayAs: end) else { return start.formatted(style) }
    return "\(start.formatted(.dateTime.month(.abbreviated).day())) – \(end.formatted(style))"
}
