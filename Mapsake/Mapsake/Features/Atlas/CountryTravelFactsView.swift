//
//  CountryTravelFactsView.swift
//  Mapsake
//
//  Offline-first, read-only trip-preparation facts for every Atlas country.
//

import SwiftUI
import Foundation

struct SolarDayEvents: Equatable, Sendable {
    let sunrise: Date?
    let sunset: Date?
    let isPolarDay: Bool
    let isPolarNight: Bool
}

enum SolarDayEngine {
    /// Approximate civil sunrise/sunset at a coordinate. The existing solar-position calculation
    /// is sampled and each horizon crossing is refined by bisection, keeping the result deterministic
    /// and fully on-device while correctly handling polar day and night.
    static func events(
        on date: Date,
        latitude: Double,
        longitude: Double,
        timeZone: TimeZone
    ) -> SolarDayEvents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let start = calendar.startOfDay(for: date)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else {
            return SolarDayEvents(sunrise: nil, sunset: nil,
                                  isPolarDay: false, isPolarNight: false)
        }
        let horizon = -0.833
        func value(_ instant: Date) -> Double {
            TravelAstronomy.sunPosition(at: instant, latitude: latitude, longitude: longitude).altitude - horizon
        }
        func crossing(_ lower: Date, _ upper: Date) -> Date {
            var low = lower
            var high = upper
            let rising = value(low) <= value(high)
            for _ in 0..<18 {
                let middle = low.addingTimeInterval(high.timeIntervalSince(low) / 2)
                let isAbove = value(middle) >= 0
                if isAbove == rising { high = middle } else { low = middle }
            }
            return low.addingTimeInterval(high.timeIntervalSince(low) / 2)
        }

        var sunrise: Date?
        var sunset: Date?
        var previous = start
        var previousValue = value(start)
        var instant = start.addingTimeInterval(10 * 60)
        while instant <= end {
            let currentValue = value(instant)
            if previousValue < 0, currentValue >= 0, sunrise == nil {
                sunrise = crossing(previous, instant)
            } else if previousValue >= 0, currentValue < 0, sunset == nil {
                sunset = crossing(previous, instant)
            }
            previous = instant
            previousValue = currentValue
            instant = instant.addingTimeInterval(10 * 60)
        }
        if sunrise != nil || sunset != nil {
            return SolarDayEvents(sunrise: sunrise, sunset: sunset,
                                  isPolarDay: false, isPolarNight: false)
        }
        let midday = start.addingTimeInterval(end.timeIntervalSince(start) / 2)
        let daylight = value(midday) >= 0
        return SolarDayEvents(sunrise: nil, sunset: nil,
                              isPolarDay: daylight, isPolarNight: !daylight)
    }
}

struct CountryTravelFactsPanel: View {
    let countryISO2: String
    let accent: Color

    @Environment(\.locale) private var locale

    private var facts: CountryTravelFacts? {
        GazetteerService.shared.countryTravelFacts(iso2: countryISO2)
    }

    var body: some View {
        if let facts {
            SwiftUI.TimelineView(.periodic(from: .now, by: 60)) { context in
                content(facts, at: context.date)
            }
            .accessibilityIdentifier("country.travelFacts.\(facts.iso2)")
        }
    }

    private func content(_ facts: CountryTravelFacts, at date: Date) -> some View {
        let capitalCity = facts.capital.flatMap {
            GazetteerService.shared.capitalClockCity(countryISO2: facts.iso2, capital: $0)
        }
        let capitalZone = capitalCity.flatMap { TimeZone(identifier: $0.timeZoneIdentifier) }
        let airport = capitalCity.flatMap { city -> GazetteerPlace? in
            guard let lat = city.place.latitude, let lon = city.place.longitude else { return nil }
            return GazetteerService.shared.capitalAreaAirport(
                countryISO2: facts.iso2, capitalCoordinate: (lat, lon))
        }
        let solar = capitalCity.flatMap { city -> SolarDayEvents? in
            guard let lat = city.place.latitude, let lon = city.place.longitude,
                  let zone = capitalZone else { return nil }
            return SolarDayEngine.events(
                on: date, latitude: lat, longitude: lon, timeZone: zone)
        }

        return VStack(alignment: .leading, spacing: 14) {
            Label("Travel essentials", systemImage: "suitcase.rolling.fill")
                .font(.headline).foregroundStyle(accent)

            if let area = facts.areaSquareKilometers {
                TravelFactRow(
                    icon: "ruler.fill", title: "Area",
                    value: "\(area.formatted(.number.precision(.fractionLength(0)).locale(locale))) km²")
            }
            if let population = facts.population {
                TravelFactRow(
                    icon: "person.3.fill", title: "Population",
                    value: population.formatted(.number.locale(locale)))
            }
            if let capital = facts.capital {
                TravelFactRow(icon: "building.columns.fill", title: "Capital", value: capital)
            }
            if let capitalZone {
                TravelFactRow(
                    icon: "clock.fill",
                    title: "Local time",
                    value: timeText(date, in: capitalZone),
                    detail: timeZoneDetail(facts: facts, date: date, capitalZone: capitalZone)
                )
            }
            if let airport {
                TravelFactRow(
                    icon: "airplane",
                    title: "Capital-area airport",
                    value: airport.rawID,
                    detail: airport.name
                )
            }
            if let currency = currencyText(facts) {
                TravelFactRow(icon: "banknote.fill", title: "Currency", value: currency)
            }
            let languages = languageText(facts.languageCodes)
            if !languages.isEmpty {
                TravelFactRow(icon: "character.book.closed.fill", title: "Languages", value: languages)
            }
            if let calling = facts.callingCode {
                TravelFactRow(
                    icon: "phone.fill", title: "Calling code",
                    value: calling.hasPrefix("+") ? calling : "+\(calling)")
            }
            if let domain = facts.internetDomain {
                TravelFactRow(icon: "network", title: "Internet domain", value: domain)
            }
            if let side = facts.drivingSide {
                TravelFactRow(
                    icon: "car.fill", title: "Driving side",
                    value: side == "left" ? String(localized: "Left") : String(localized: "Right"))
            }
            if !facts.emergencyNumbers.isEmpty {
                TravelFactRow(
                    icon: "cross.case.fill", title: "Emergency numbers",
                    value: emergencyText(facts.emergencyNumbers),
                    detail: String(localized: "Verify locally before relying on an emergency number."))
            }
            if let electricity = electricityText(facts) {
                TravelFactRow(icon: "bolt.fill", title: "Electricity", value: electricity)
            }
            if !facts.plugTypes.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    Label("Plug types", systemImage: "powerplug.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(facts.plugTypes) { type in
                                PlugTypeDiagram(type: type, accent: accent)
                            }
                        }
                    }
                }
            }
            if let solar {
                TravelFactRow(
                    icon: "sun.horizon.fill", title: "Sunrise and sunset",
                    value: solarText(solar, timeZone: capitalZone),
                    detail: facts.capital.map { String(localized: "Today in \($0)") }
                )
            }

            Text("Country facts are bundled from GeoNames, OurAirports, IANA time zones, and a dated Wikidata reference snapshot. Times and solar events are calculated on this device.")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func timeText(_ date: Date, in timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("jm")
        return formatter.string(from: date)
    }

    private func timeZoneDetail(
        facts: CountryTravelFacts, date: Date, capitalZone: TimeZone
    ) -> String {
        let targetSeconds = capitalZone.secondsFromGMT(for: date)
        let localSeconds = TimeZone.current.secondsFromGMT(for: date)
        let offset = offsetText(seconds: targetSeconds)
        let difference = targetSeconds - localSeconds
        let relative: String
        if difference == 0 {
            relative = String(localized: "same time as you")
        } else {
            let amount = durationText(seconds: abs(difference))
            relative = difference > 0
                ? String(localized: "\(amount) ahead of you")
                : String(localized: "\(amount) behind you")
        }
        let daylight = capitalZone.isDaylightSavingTime(for: date)
            ? String(localized: "daylight saving time")
            : String(localized: "standard time")
        let zoneCount = GazetteerService.shared.countryTimeZoneIdentifiers(iso2: facts.iso2).count
        let zones = zoneCount > 1 ? String(localized: "\(zoneCount) time zones") : nil
        return ([offset, relative, daylight] + [zones].compactMap { $0 }).joined(separator: " • ")
    }

    private func offsetText(seconds: Int) -> String {
        let sign = seconds >= 0 ? "+" : "-"
        let totalMinutes = abs(seconds) / 60
        return String(format: "UTC%@%02d:%02d", sign, totalMinutes / 60, totalMinutes % 60)
    }

    private func durationText(seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        return minutes == 0 ? String(localized: "\(hours) hr")
            : String(localized: "\(hours) hr \(minutes) min")
    }

    private func currencyText(_ facts: CountryTravelFacts) -> String? {
        let parts = [facts.currencyCode, facts.currencyName].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " • ")
    }

    private func languageText(_ codes: [String]) -> String {
        var seen = Set<String>()
        return codes.compactMap { raw -> String? in
            let code = raw.split(separator: "-").first.map(String.init) ?? raw
            guard seen.insert(code).inserted else { return nil }
            return locale.localizedString(forLanguageCode: code) ?? code
        }.joined(separator: ", ")
    }

    private func emergencyText(_ values: [CountryEmergencyNumber]) -> String {
        values.prefix(5).map { item in
            let label: String
            switch item.use.lowercased() {
            case "police", "municipal police", "gendarmerie": label = String(localized: "Police")
            case "fire department", "firefighter", "wildfire": label = String(localized: "Fire")
            case "emergency medical services": label = String(localized: "Medical")
            default: label = String(localized: "General")
            }
            return "\(label) \(item.number)"
        }.joined(separator: " • ")
    }

    private func electricityText(_ facts: CountryTravelFacts) -> String? {
        let volts = facts.voltages.map { "\($0) V" }.joined(separator: "/")
        let frequency = facts.frequencies.map { "\($0) Hz" }.joined(separator: "/")
        let values = [volts, frequency].filter { !$0.isEmpty }
        return values.isEmpty ? nil : values.joined(separator: " • ")
    }

    private func solarText(_ events: SolarDayEvents, timeZone: TimeZone?) -> String {
        guard let timeZone else { return "" }
        if events.isPolarDay { return String(localized: "Sun above the horizon all day") }
        if events.isPolarNight { return String(localized: "Sun below the horizon all day") }
        let sunrise = events.sunrise.map { timeText($0, in: timeZone) } ?? String(localized: "Unavailable")
        let sunset = events.sunset.map { timeText($0, in: timeZone) } ?? String(localized: "Unavailable")
        return String(localized: "\(sunrise) sunrise • \(sunset) sunset")
    }
}

struct CapitalWeatherPanel: View {
    let countryISO2: String
    let accent: Color

    @Environment(AppState.self) private var appState
    @State private var snapshot: CapitalWeatherSnapshot?
    @State private var loading = true

    var body: some View {
        Group {
            if loading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Loading current capital weather…").foregroundStyle(.secondary)
                }
            } else if let snapshot {
                HStack(spacing: 12) {
                    Image(systemName: WeatherPresentation.symbol(for: snapshot.weatherCode))
                        .font(.title2).foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Current capital weather").font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(WeatherPresentation.temperature(
                            snapshot.temperatureCelsius, unit: appState.weatherTemperatureUnit))
                            .font(.title3.weight(.semibold))
                        Text(WeatherPresentation.description(for: snapshot.weatherCode))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 5) {
                        Picker("Temperature unit", selection: Binding(
                            get: { appState.weatherTemperatureUnit },
                            set: { appState.weatherTemperatureUnit = $0 }
                        )) {
                            Text(verbatim: "°C").tag(WeatherTemperatureUnit.celsius)
                            Text(verbatim: "°F").tag(WeatherTemperatureUnit.fahrenheit)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 94)
                        .accessibilityIdentifier("country.weather.unit")
                        Text("Open-Meteo").font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            } else {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Current capital weather").font(.caption.weight(.semibold))
                        Text("Unavailable").font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "wifi.slash").foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .task(id: normalizedISO2(countryISO2)) { await load() }
        .accessibilityIdentifier("country.weather.\(normalizedISO2(countryISO2))")
    }

    @MainActor
    private func load() async {
        loading = true
        snapshot = nil
        defer { loading = false }
        let gazetteer = GazetteerService.shared
        guard let facts = gazetteer.countryTravelFacts(iso2: countryISO2),
              let capital = facts.capital,
              let city = gazetteer.capitalClockCity(countryISO2: facts.iso2, capital: capital),
              let latitude = city.place.latitude, let longitude = city.place.longitude else { return }
        snapshot = try? await CapitalWeatherService.current(
            latitude: latitude, longitude: longitude)
    }

}

private struct TravelFactRow: View {
    let icon: String
    let title: LocalizedStringKey
    let value: String
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: icon).frame(width: 21).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(verbatim: value).font(.subheadline.weight(.medium))
                if let detail { Text(verbatim: detail).font(.caption).foregroundStyle(.tertiary) }
            }
            Spacer(minLength: 0)
        }
    }
}

struct PlugTypeDiagram: View {
    let type: ElectricalPlugType
    let accent: Color

    var body: some View {
        VStack(spacing: 5) {
            Canvas { context, size in
                let face = CGRect(origin: .zero, size: size).insetBy(dx: 3, dy: 3)
                context.fill(
                    Path(roundedRect: face, cornerRadius: 12),
                    with: .color(accent.opacity(0.12)))
                context.stroke(
                    Path(roundedRect: face, cornerRadius: 12),
                    with: .color(accent.opacity(0.55)), lineWidth: 1.5)
                for pin in pins {
                    let rect = CGRect(
                        x: pin.x * size.width - pin.width / 2,
                        y: pin.y * size.height - pin.height / 2,
                        width: pin.width, height: pin.height)
                    let path = pin.round ? Path(ellipseIn: rect) : Path(roundedRect: rect, cornerRadius: 1.5)
                    context.fill(path, with: .color(accent.opacity(0.9)))
                }
                if type == .f {
                    for y in [0.28, 0.72] {
                        let bar = CGRect(x: size.width * 0.12, y: size.height * y - 1.5,
                                         width: size.width * 0.76, height: 3)
                        context.fill(Path(roundedRect: bar, cornerRadius: 1.5),
                                     with: .color(accent.opacity(0.75)))
                    }
                }
            }
            .frame(width: 66, height: 58)
            Text("Type \(type.rawValue)").font(.caption2.weight(.semibold))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Plug type \(type.rawValue)"))
    }

    private struct Pin { let x: CGFloat; let y: CGFloat; let width: CGFloat; let height: CGFloat; let round: Bool }
    private func round(_ x: CGFloat, _ y: CGFloat, large: Bool = false) -> Pin {
        Pin(x: x, y: y, width: large ? 10 : 8, height: large ? 10 : 8, round: true)
    }
    private func flat(_ x: CGFloat, _ y: CGFloat, horizontal: Bool = false) -> Pin {
        Pin(x: x, y: y, width: horizontal ? 13 : 5, height: horizontal ? 5 : 14, round: false)
    }

    private var pins: [Pin] {
        switch type {
        case .a: [flat(0.38, 0.50), flat(0.62, 0.50)]
        case .b: [flat(0.38, 0.43), flat(0.62, 0.43), round(0.50, 0.70)]
        case .c: [round(0.36, 0.50), round(0.64, 0.50)]
        case .d: [round(0.50, 0.30, large: true), round(0.34, 0.65, large: true), round(0.66, 0.65, large: true)]
        case .e: [round(0.36, 0.56), round(0.64, 0.56), round(0.50, 0.27)]
        case .f: [round(0.36, 0.50), round(0.64, 0.50)]
        case .g: [flat(0.50, 0.28), flat(0.35, 0.62, horizontal: true), flat(0.65, 0.62, horizontal: true)]
        case .h: [flat(0.50, 0.28, horizontal: true), flat(0.35, 0.62, horizontal: true), flat(0.65, 0.62, horizontal: true)]
        case .i: [flat(0.35, 0.48, horizontal: true), flat(0.65, 0.48, horizontal: true), flat(0.50, 0.72)]
        case .j: [round(0.50, 0.31), round(0.37, 0.63), round(0.63, 0.63)]
        case .k: [round(0.36, 0.45), round(0.64, 0.45), round(0.50, 0.70)]
        case .l: [round(0.28, 0.50), round(0.50, 0.50), round(0.72, 0.50)]
        case .m: [round(0.50, 0.27, large: true), round(0.32, 0.66, large: true), round(0.68, 0.66, large: true)]
        case .n: [round(0.50, 0.30), round(0.35, 0.64), round(0.65, 0.64)]
        case .o: [round(0.50, 0.28), round(0.35, 0.61), round(0.65, 0.61)]
        }
    }
}
