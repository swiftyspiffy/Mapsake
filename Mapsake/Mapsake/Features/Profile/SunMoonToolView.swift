import SwiftUI
import OSLog
import CoreLocation
import Combine

struct SunMoonToolView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedCity: TravelToolCity?
    @State private var usesCurrentLocation = false
    @StateObject private var location = SunMoonLocation()
    @State private var date = Date()
    @State private var choosingCity = false
    @State private var day: TravelAstronomy.Day?
    @State private var fullMoon: Date?
    @State private var moonAge: Double?
    @State private var details = false
    @AppStorage(BelowHorizonStyle.defaultsKey) private var belowHorizonStyle = BelowHorizonStyle.dim.rawValue

    init(city: TravelToolCity? = nil, date: Date = .now) {
        _selectedCity = State(initialValue: SunMoonCitySelection.initial(explicit: city))
        _date = State(initialValue: date)
    }

    private var city: TravelToolCity? {
        usesCurrentLocation ? location.city : selectedCity
    }

    var body: some View {
        TravelToolPage(title: "Sun & Moon") {
            TravelToolCard {
                Picker("Location", selection: $usesCurrentLocation) {
                    Text("Selected city").tag(false)
                    Text("Current location").tag(true)
                }
                .accessibilityIdentifier("tools.sunMoon.source")
                #if !os(tvOS)
                .pickerStyle(.segmented)
                #endif
                if !usesCurrentLocation {
                    Button { choosingCity = true } label: {
                        Label(selectedCity?.name ?? String(localized: "Choose city"), systemImage: "mappin.and.ellipse")
                            .font(.title2.bold())
                    }.accessibilityIdentifier("tools.sunMoon.city")
                } else {
                    Label("Current location", systemImage: "location.fill").font(.headline)
                    if let city {
                        Text(verbatim: city.latitude.formatted(.number.precision(.fractionLength(3))) + ", "
                            + city.longitude.formatted(.number.precision(.fractionLength(3))))
                            .font(.caption.monospacedDigit()).accessibilityIdentifier("tools.sunMoon.coordinates")
                    }
                    Text(location.message).font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("tools.sunMoon.locationStatus")
                    Button("Refresh location") { location.request() }
                        .disabled(location.waiting).accessibilityIdentifier("tools.sunMoon.refreshLocation")
                    Text("Times use this device's time zone. Your location is used only for this calculation, without recording a visit.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let city {
                    LabeledContent("Time zone", value: city.timeZone.identifier)
                        .font(.caption).accessibilityIdentifier("tools.sunMoon.timeZone")
                }
                TravelToolDateControl(date: $date, timeZone: city?.timeZone ?? .current)
            }
            if let city {
                let moon = TravelAstronomy.illumination(at: date)
                TravelToolCard(focusable: true) {
                    Label("Daylight", systemImage: "sun.max.fill").font(.title2.bold()).foregroundStyle(.orange)
                    if let day {
                        GeometryReader { geometry in
                            TravelDaylightBand(samples: day.samples, interval: day.interval, date: date)
                                #if !os(tvOS)
                                .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { value in
                                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                                    let fraction = min(1, max(0, value.location.x / max(1, geometry.size.width)))
                                    date = day.interval.start.addingTimeInterval(min(day.interval.duration - 1, fraction * day.interval.duration))
                                })
                                #endif
                        }.frame(height: 38)
                        HStack {
                            Text(verbatim: TravelToolFormat.time(day.interval.start, zone: city.timeZone))
                            Spacer()
                            Text(verbatim: city.timeZone.abbreviation(for: date) ?? city.timeZone.identifier)
                            Spacer()
                            Text(verbatim: TravelToolFormat.time(day.interval.end, zone: city.timeZone))
                        }.font(.caption).foregroundStyle(.secondary)
                        LazyVGrid(columns: [.init(.adaptive(minimum: 220), spacing: 20)], alignment: .leading, spacing: 22) {
                            event("Sunrise", "sunrise.fill", day.sunrise, city)
                            event("Sunset", "sunset.fill", day.sunset, city)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Day length").font(.caption).foregroundStyle(.secondary)
                                Text(Duration.seconds(day.daylight).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
                                    .font(.title3.monospacedDigit().bold())
                            }
                        }
                        if day.sunrise == nil && day.sunset == nil {
                            Text(day.sunAlwaysUp ? "The sun stays above the horizon all day" : "The sun stays below the horizon all day")
                        }
                        windows("Golden hour", intervals: day.golden, city: city, color: .orange)
                        windows("Blue hour", intervals: day.blue, city: city, color: .blue)
                    } else { ProgressView() }
                    Text("Times are local to the selected city. Golden hour uses sun elevations from −4° to 6°; blue hour uses −6° to −4°.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                TravelToolCard(focusable: true) {
                    Label("Moon", systemImage: "moon.fill").font(.title2.bold()).foregroundStyle(.indigo)
                    HStack(spacing: 24) {
                        MoonPhaseDisc(phase: moon.phase).frame(width: 110, height: 110)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(phaseName(moon.phase)).font(.headline)
                            Text("\(Int((moon.fraction * 100).rounded()))% illuminated")
                                .accessibilityIdentifier("tools.sunMoon.illumination")
                            Text(verbatim: moon.distance.formatted(.number.precision(.fractionLength(0))) + " km")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let day {
                        LazyVGrid(columns: [.init(.adaptive(minimum: 220))], alignment: .leading, spacing: 20) {
                            event("Moonrise", "moonrise.fill", day.moonrise, city)
                            if let moonAge {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Moon age").font(.caption).foregroundStyle(.secondary)
                                    Text("\(moonAge.formatted(.number.precision(.fractionLength(1)))) days since new moon")
                                        .font(.title3.monospacedDigit().bold())
                                        .accessibilityIdentifier("tools.sunMoon.age")
                                }
                            }
                            event("Moonset", "moonset.fill", day.moonset, city)
                        }
                        if day.moonrise == nil && day.moonset == nil {
                            Text(day.moonAlwaysUp ? "The moon stays above the horizon all day" : "The moon stays below the horizon all day")
                        }
                    }
                    if let fullMoon {
                        LabeledContent("Next full moon") {
                            Text(verbatim: TravelToolFormat.date(fullMoon, zone: city.timeZone, time: true))
                                .accessibilityIdentifier("tools.sunMoon.fullMoon")
                        }
                    }
                    Text("Moon phase and age are the same worldwide at the selected instant. Rise and set times depend on location.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button { details.toggle() } label: {
                    HStack {
                        Text("Sky directions and time zone")
                        Spacer()
                        Image(systemName: details ? "chevron.up" : "chevron.down")
                    }
                }.accessibilityIdentifier("tools.sunMoon.details")
                if details {
                    TravelToolCard(focusable: true) {
                        let sun = TravelAstronomy.sunPosition(at: date, latitude: city.latitude, longitude: city.longitude)
                        let moonPosition = TravelAstronomy.moonPosition(at: date, latitude: city.latitude, longitude: city.longitude)
                        LabeledContent("Below horizon") {
                            Picker("Below horizon", selection: $belowHorizonStyle) {
                                Text("Dim").tag(BelowHorizonStyle.dim.rawValue)
                                Text("Hide").tag(BelowHorizonStyle.hidden.rawValue)
                            }.labelsHidden().accessibilityIdentifier("tools.sunMoon.belowHorizon")
                        }
                        TravelCompassRose(heading: 0, sun: sun.azimuth, moon: moonPosition.azimuth,
                            sunAltitude: sun.altitude, moonAltitude: moonPosition.altitude,
                            belowHorizonStyle: BelowHorizonStyle(rawValue: belowHorizonStyle) ?? .dim)
                            .frame(height: 240)
                        Text("Bearings are clockwise from true north.").font(.caption).foregroundStyle(.secondary)
                        position("Sun", sun).accessibilityIdentifier("tools.sunMoon.sunPosition")
                        position("Moon", moonPosition)
                        Divider()
                        TravelTimeZoneDetails(zone: city.timeZone, date: date)
                    }
                }
                Text("Offline planning estimates. Terrain, buildings, elevation and atmospheric conditions can change what you see.")
                    .font(.caption).foregroundStyle(.secondary)
                NavigationLink("Calculation credits") { TravelAstronomyCreditsView() }
            } else {
                ContentUnavailableView("Choose a destination", systemImage: "sun.horizon.fill",
                    description: Text("Explore daylight, photo light and the moon for any city and date."))
            }
        }
        .safeAreaInset(edge: TravelTimeScrubber.insetEdge) {
            TravelTimeScrubber(date: $date, timeZone: city?.timeZone ?? .current, showsDaySlider: true)
        }
        .travelCityPicker(isPresented: $choosingCity) {
            selectedCity = $0
            SunMoonCitySelection.remember($0)
            usesCurrentLocation = false
            choosingCity = false
            Log.feature("tools.sunMoon", "selected city changed")
        }
        .onChange(of: usesCurrentLocation) { _, current in
            if current { location.request() } else { location.stop() }
            Log.feature("tools.sunMoon", "location source changed")
        }
        .onDisappear { location.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, usesCurrentLocation, !location.waiting { location.request() }
            else if phase != .active { location.stop() }
        }
        .task(id: calculationID) {
            guard let city else { day = nil; return }
            // Keep the last day's layout while scrubbing instead of collapsing it to a spinner.
            // Coalesce rapid day changes before starting another offline calculation.
            if day != nil {
                do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
            }
            let selectedDate = date
            let result = await Task.detached(priority: .userInitiated) {
                TravelAstronomy.day(at: selectedDate, latitude: city.latitude, longitude: city.longitude, timeZone: city.timeZone)
            }.value
            guard !Task.isCancelled else { return }
            day = result
        }
        .task(id: date) {
            // Keep lunar rows in place until the replacement values are ready.
            if fullMoon != nil {
                do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
            }
            let selectedDate = date
            let result = await Task.detached(priority: .utility) {
                (TravelAstronomy.nextPhase(0.5, after: selectedDate), TravelAstronomy.moonAgeDays(at: selectedDate))
            }.value
            guard !Task.isCancelled else { return }
            fullMoon = result.0; moonAge = result.1
        }
        .onChange(of: belowHorizonStyle) { _, _ in Log.feature("tools.sunMoon", "appearance changed") }
        .onAppear {
            if usesCurrentLocation, !location.waiting { location.request() }
            Log.feature("tools.sunMoon", "opened")
        }
    }
    private var calculationID: String {
        guard let city else { return "" }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = city.timeZone
        return "\(city.id)|\(city.latitude)|\(city.longitude)|\(city.timeZone.identifier)|\(calendar.startOfDay(for: date).timeIntervalSince1970)"
    }
    private func event(_ title: LocalizedStringKey, _ icon: String, _ date: Date?, _ city: TravelToolCity) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            if let date {
                Text(verbatim: TravelToolFormat.time(date, zone: city.timeZone)).font(.title3.monospacedDigit().bold())
                    .accessibilityIdentifier("tools.sunMoon.event.\(icon)")
            }
            else { Text("No event today").font(.callout) }
        }
    }
    private func windows(_ title: LocalizedStringKey, intervals: [DateInterval], city: TravelToolCity, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: "camera.aperture").font(.headline).foregroundStyle(color)
            if intervals.isEmpty { Text("No window today").foregroundStyle(.secondary) }
            ForEach(intervals, id: \.start) { interval in
                Text(verbatim: TravelToolFormat.interval(interval, zone: city.timeZone)).monospacedDigit()
            }
        }
    }
    private func position(_ title: LocalizedStringKey, _ value: TravelAstronomy.Position) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text("Bearing \(Int(value.azimuth.rounded()))°, altitude \(Int(value.altitude.rounded()))°")
            Text(value.altitude >= 0 ? "Above the horizon" : "Below the horizon").foregroundStyle(.secondary)
        }
    }
    private func phaseName(_ phase: Double) -> LocalizedStringKey {
        switch phase {
        case ..<0.025, 0.975...: "New moon"
        case ..<0.225: "Waxing crescent"
        case ..<0.275: "First quarter"
        case ..<0.475: "Waxing gibbous"
        case ..<0.525: "Full moon"
        case ..<0.725: "Waning gibbous"
        case ..<0.775: "Last quarter"
        default: "Waning crescent"
        }
    }
}

enum SunMoonCitySelection {
    static let key = "tools.sunMoon.cityID"
    static func initial(explicit: TravelToolCity? = nil, defaults: UserDefaults = .standard) -> TravelToolCity? {
        if let explicit { return explicit }
        if let id = defaults.string(forKey: key), id.count <= 128,
           let row = GazetteerService.shared.clockCities(cityIDs: [id]).first,
           let city = TravelToolCity(row: row) { return city }
        let ids = defaults.stringArray(forKey: "tools.clock.cityIDs")
            ?? defaults.stringArray(forKey: "worldClock.pinnedCityIDs") ?? []
        return GazetteerService.shared.clockCities(cityIDs: Array(ids.prefix(12))).compactMap { TravelToolCity(row: $0) }.first
    }
    static func remember(_ city: TravelToolCity, defaults: UserDefaults = .standard) {
        defaults.set(city.id, forKey: key)
    }
}

/// A foreground, one-shot calculation input. Coordinates never enter defaults or the travel store.
@MainActor final class SunMoonLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var requested = false
    private var timeout: Task<Void, Never>?
    @Published private(set) var city: TravelToolCity?
    @Published private(set) var waiting = false
    @Published private(set) var message: LocalizedStringKey = "Waiting for location."

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }
    func request() {
        stop()
        requested = true
        city = nil
        waiting = true
        message = "Waiting for location."
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            guard let self, self.requested else { return }
            self.unavailable()
        }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        default:
            message = "Location access is unavailable. Choose a city or enable location in Settings."
            stop()
        }
        Log.feature("tools.sunMoon", "requested current location")
    }
    func stop() {
        requested = false
        waiting = false
        timeout?.cancel()
        timeout = nil
        manager.stopUpdatingLocation()
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if requested { request() }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard requested, let fix = Self.usableFix(locations, now: .now) else { return }
        city = TravelToolCity(id: "device-location", name: String(localized: "Current location"), country: "",
            latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude, timeZone: .current)
        message = "Location updated."
        stop()
        Log.feature("tools.sunMoon", "current location ready")
    }
    static func usableFix(_ locations: [CLLocation], now: Date) -> CLLocation? {
        locations.last {
            $0.horizontalAccuracy.isFinite && $0.horizontalAccuracy >= 0
                && abs($0.timestamp.timeIntervalSince(now)) <= 300
                && TravelAstronomy.valid(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)
        }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard requested else { return }
        unavailable()
    }
    private func unavailable() {
        city = nil
        message = "Location unavailable. Choose a city or try again."
        stop()
        Log.app.error("Sun and Moon current location unavailable")
    }
}

struct MoonPhaseDisc: View {
    let phase: Double
    var body: some View {
        Canvas { context, size in
            let diameter = min(size.width, size.height)
            let rect = CGRect(x: (size.width - diameter) / 2, y: (size.height - diameter) / 2, width: diameter, height: diameter)
            context.fill(Path(ellipseIn: rect), with: .color(.gray.opacity(0.25)))
            let r = diameter / 2, center = CGPoint(x: rect.midX, y: rect.midY)
            var light = Path()
            for i in 0...120 {
                let y = -1 + Double(i) / 60
                let extent = sqrt(max(0, 1 - y * y))
                let edge = phase <= 0.5 ? extent : -extent
                let p = CGPoint(x: center.x + edge * r, y: center.y + y * r)
                if i == 0 { light.move(to: p) } else { light.addLine(to: p) }
            }
            for i in (0...120).reversed() {
                let y = -1 + Double(i) / 60
                let extent = sqrt(max(0, 1 - y * y)) * cos(2 * .pi * phase)
                light.addLine(to: CGPoint(x: center.x + (phase <= 0.5 ? extent : -extent) * r, y: center.y + y * r))
            }
            light.closeSubpath()
            context.fill(light, with: .linearGradient(.init(colors: [.white, .gray]),
                startPoint: rect.origin, endPoint: CGPoint(x: rect.maxX, y: rect.maxY)))
        }.accessibilityHidden(true)
    }
}

struct TravelAstronomyCreditsView: View {
    private var license: String {
        (Bundle.main.url(forResource: "SunCalc-LICENSE", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }) ?? "SunCalc, Vladimir Agafonkin. BSD-2-Clause."
    }
    var body: some View {
        TravelToolPage(title: "Calculation credits") {
            Text("SunCalc 1.9.0").font(.title2)
            #if os(tvOS)
            ForEach(Array(license.components(separatedBy: "\n\n").enumerated()), id: \.offset) { _, paragraph in
                TravelToolCard(focusable: true) { Text(verbatim: paragraph).font(.caption) }
            }
            #else
            Text(verbatim: license).font(.caption)
            #endif
        }
    }
}
