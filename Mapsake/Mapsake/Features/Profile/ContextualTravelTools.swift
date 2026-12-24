import SwiftUI
import OSLog

enum TravelToolContext {
    static func city(for place: GazetteerPlace) -> TravelToolCity? {
        let gaz = GazetteerService.shared
        if place.kind == .city, let row = gaz.clockCities(cityIDs: [place.rawID]).first { return TravelToolCity(row: row) }
        let iso = place.kind == .country ? place.rawID : place.countryISO2
        if place.kind != .country, let latitude = place.latitude, let longitude = place.longitude,
           let iso, let nearby = gaz.nearestCity(lat: latitude, lon: longitude, inCountry: iso),
           let row = gaz.clockCities(cityIDs: [nearby.rawID]).first,
           let city = TravelToolCity(row: row) {
            return TravelToolCity(id: place.id, name: place.localizedName, country: iso,
                latitude: latitude, longitude: longitude, timeZone: city.timeZone)
        }
        guard let iso, let facts = gaz.countryTravelFacts(iso2: iso), let capital = facts.capital,
              let row = gaz.capitalClockCity(countryISO2: iso, capital: capital) else { return nil }
        return TravelToolCity(row: row)
    }

    static func cities(for places: [GazetteerPlace]) -> [TravelToolCity] {
        Log.measure("tools.destinationContext") {
            var seen = Set<String>()
            return places.prefix(100).compactMap(city(for:)).filter { seen.insert($0.id).inserted }.prefix(12).map { $0 }
        }
    }
}

struct ContextualTravelTools: View {
    let places: [GazetteerPlace]
    let date: Date
    @State private var cities: [TravelToolCity] = []
    init(place: GazetteerPlace, date: Date) { self.places = [place]; self.date = date }
    init(places: [GazetteerPlace], date: Date) { self.places = places; self.date = date }
    private var country: String? {
        places.first.map { $0.kind == .country ? $0.rawID : ($0.countryISO2 ?? "") }
    }
    private var currency: String? { country.flatMap { GazetteerService.shared.countryTravelFacts(iso2: $0)?.currencyCode } }
    var body: some View {
        DisclosureGroup {
            if let city = cities.first {
                Text(city.name).font(.caption).foregroundStyle(.secondary)
                NavigationLink { SunMoonToolView(city: city, date: date) } label: { Label("Sun & Moon", systemImage: "sun.horizon") }
                    .accessibilityIdentifier("context.tools.sunMoon")
                NavigationLink { TravelMeetingPlannerView(cities: cities, date: date) } label: { Label("Meeting Planner", systemImage: "person.2") }
                    .accessibilityIdentifier("context.tools.meeting")
            }
            if let currency {
                NavigationLink { CurrencyConverterToolView(target: currency) } label: { Label("Currency Converter", systemImage: "dollarsign.arrow.circlepath") }
                    .accessibilityIdentifier("context.tools.currency")
            }
            if let country, !country.isEmpty {
                NavigationLink { TipCalculatorToolView(country: country) } label: { Label("Tip Calculator", systemImage: "percent") }
            }
        } label: { Label("Travel tools", systemImage: "wrench.and.screwdriver") }
        .task(id: places.map(\.id)) {
            cities = TravelToolContext.cities(for: places)
            Log.ui.info("Prepared destination-aware travel tools")
        }
    }
}
