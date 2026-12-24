import SwiftUI
import CoreLocation

struct TVWorldClockView: View {
    @Environment(MarkController.self) private var marks
    @State private var choosingCity = false
    @State private var selectedCity: TravelToolCity?
    @State private var allCities = false
    @State private var catalog: [WidgetClockCity] = []
    @State private var offset = 0
    @State private var hourOffset = 0
    private var visited: [WidgetClockCity] { TravelClockWidgetProjection.configurableCandidates(from: marks.marks) }
    private var cities: [WidgetClockCity] { allCities ? catalog : visited }

    var body: some View {
        SwiftUI.TimelineView(.periodic(from: .now, by: 30)) { context in
            let date = context.date.addingTimeInterval(Double(hourOffset) * 3600)
            TVPage(title: "World Clock") {
                Button { choosingCity = true } label: {
                    Label("Search cities or countries", systemImage: "magnifyingglass")
                }.accessibilityIdentifier("tools.worldClock.search")
                Toggle("All cities", isOn: $allCities)
                HStack {
                    NavigationLink { TravelMeetingPlannerView() } label: { Label("Meeting Planner", systemImage: "person.2") }
                    NavigationLink { MultiCityClockToolView() } label: { Label("Multi-city Clock", systemImage: "clock") }
                }
                TravelToolCard(focusable: true) {
                    ZStack {
                        WorldMapCanvas(visited: marks.countryCodes(status: .visited),
                            friendPins: cities.prefix(60).map {
                                MapPin(id: $0.id, coordinate: .init(latitude: $0.latitude, longitude: $0.longitude),
                                       name: $0.name, tint: daylight($0, at: date) ? .orange : .indigo)
                            })
                        TVNightOverlay(date: date).allowsHitTesting(false)
                    }.frame(height: 360)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("World time zones and approximate daylight")
                .accessibilityIdentifier("tools.worldClock.daylight")
                Text("Select a city for its local time and location. Daylight shading is approximate.")
                    .font(.callout).foregroundStyle(.secondary)
                LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                    ForEach(cities, id: \.id) { city in
                        NavigationLink { TVClockDetail(city: city, hourOffset: hourOffset) } label: {
                            TVClockCard(city: city, date: date)
                        }.buttonStyle(.card)
                    }
                }
                if allCities {
                    Button("Show more") { offset += 100; loadPage(append: true) }
                        .disabled(catalog.count < offset + 100)
                }
                if cities.isEmpty {
                    TVEmptyState(title: "No city clocks yet", message: "Search for any city, or browse the complete offline catalog.", icon: "clock")
                }
            }
        }
        .safeAreaInset(edge: .top) {
            HStack {
                Text("Compare time").font(.headline)
                Spacer()
                Picker("Compare time", selection: $hourOffset) {
                    Text("Now").tag(0)
                    ForEach(1...24, id: \.self) { Text("In \($0) hours").tag($0) }
                }
                .accessibilityLabel("Compare time")
                .accessibilityIdentifier("tools.worldClock.time")
            }
            .padding(24).frame(maxWidth: 1400).focusSection()
            .frame(maxWidth: .infinity).background(.regularMaterial)
        }
        .travelCityPicker(isPresented: $choosingCity) {
            selectedCity = $0; choosingCity = false
        }
        .navigationDestination(item: $selectedCity) { city in
            TVClockDetail(city: WidgetClockCity(id: city.id, name: city.name, abbreviation: "",
                countryISO2: city.country, timeZoneIdentifier: city.timeZone.identifier,
                latitude: city.latitude, longitude: city.longitude), hourOffset: hourOffset)
        }
        .task(id: allCities) {
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            offset = 0; loadPage(append: false)
        }
    }
    private func loadPage(append: Bool) {
        let rows = GazetteerService.shared.clockCities(limit: 100, offset: offset)
        let values = rows.compactMap { row -> WidgetClockCity? in
            guard let lat = row.place.latitude, let lon = row.place.longitude, let code = row.place.countryISO2 else { return nil }
            return WidgetClockCity(id: row.id, name: row.place.localizedName, abbreviation: "", countryISO2: code,
                                   timeZoneIdentifier: row.timeZoneIdentifier, latitude: lat, longitude: lon)
        }
        if append { catalog += values } else { catalog = values }
    }
    private func daylight(_ city: WidgetClockCity, at date: Date) -> Bool {
        SunPosition.elevation(lat: city.latitude, lon: city.longitude, at: date) > 0
    }
}

private struct TVClockCard: View {
    let city: WidgetClockCity
    let date: Date
    var body: some View {
        let day = SunPosition.elevation(lat: city.latitude, lon: city.longitude, at: date) > 0
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(verbatim: countryFlag(city.countryISO2)).font(.system(size: 38))
                Spacer()
                Image(systemName: day ? "sun.max.fill" : "moon.stars.fill").foregroundStyle(day ? Color.orange : Color.indigo)
            }
            Text(verbatim: city.name).font(.title2.weight(.semibold)).lineLimit(2)
            Text(verbatim: formatted(.short, .none)).font(.system(size: 48, weight: .bold, design: .rounded)).monospacedDigit()
            Text(verbatim: formatted(.none, .medium)).foregroundStyle(.secondary)
            Text(verbatim: TimeZone(identifier: city.timeZoneIdentifier)?.abbreviation(for: date) ?? city.timeZoneIdentifier)
                .font(.callout).foregroundStyle(.secondary)
        }.padding(30).frame(maxWidth: .infinity, minHeight: 290, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26)).accessibilityElement(children: .combine)
    }
    private func formatted(_ time: DateFormatter.Style, _ day: DateFormatter.Style) -> String {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.timeZone = TimeZone(identifier: city.timeZoneIdentifier) ?? .gmt
        formatter.timeStyle = time; formatter.dateStyle = day
        return formatter.string(from: date)
    }
}

private struct TVClockDetail: View {
    let city: WidgetClockCity
    let hourOffset: Int
    var body: some View {
        SwiftUI.TimelineView(.periodic(from: .now, by: 30)) { context in
            TVPage(title: "World Clock", subtitle: city.name) {
                TVClockCard(city: city, date: context.date.addingTimeInterval(Double(hourOffset) * 3600))
                TravelTimeZoneDetails(zone: TimeZone(identifier: city.timeZoneIdentifier) ?? .gmt,
                                      date: context.date.addingTimeInterval(Double(hourOffset) * 3600))
                NavigationLink {
                    SunMoonToolView(city: TravelToolCity(id: city.id, name: city.name, country: city.countryISO2,
                        latitude: city.latitude, longitude: city.longitude,
                        timeZone: TimeZone(identifier: city.timeZoneIdentifier) ?? .gmt))
                } label: { Label("Sun & Moon", systemImage: "sun.horizon") }
                TVGeographicMap(places: [GazetteerPlace(rawID: city.id, kind: .city, name: city.name,
                    subtitle: "", countryISO2: city.countryISO2, regionCode: nil, continentCode: nil,
                    latitude: city.latitude, longitude: city.longitude)]).frame(height: 440)
                NavigationLink { TVCountryView(iso2: city.countryISO2) } label: {
                    Label("Country details", systemImage: "globe")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tools.worldClock.detail")
    }
}

private struct TVNightOverlay: View {
    let date: Date
    var body: some View {
        Canvas { context, size in
            // Match the centered 2:1 world projection used by WorldMapCanvas.
            let scale = min(size.width / 360, size.height / 180)
            let x = (size.width - 360 * scale) / 2, y = (size.height - 180 * scale) / 2
            let sun = SunPosition.subsolar(at: date)
            let declination = sun.lat * .pi / 180
            // Trace a continuous terminator instead of thousands of visibly square cells.
            // Night occupies the pole opposite the solar declination.
            let poleY = declination >= 0 ? y + 180 * scale : y
            var night = Path()
            night.move(to: CGPoint(x: x, y: poleY))
            for longitude in stride(from: -180.0, through: 180.0, by: 0.5) {
                let hourAngle = (longitude - sun.lon) * .pi / 180
                let tangent = abs(tan(declination)) < 0.000_001 ? (declination >= 0 ? 0.000_001 : -0.000_001) : tan(declination)
                let latitude = atan(-cos(hourAngle) / tangent) * 180 / .pi
                night.addLine(to: CGPoint(x: x + (longitude + 180) * scale, y: y + (90 - latitude) * scale))
            }
            night.addLine(to: CGPoint(x: x + 360 * scale, y: poleY))
            night.closeSubpath()
            context.fill(night, with: .color(.indigo.opacity(0.2)))
        }.accessibilityHidden(true)
    }
}
