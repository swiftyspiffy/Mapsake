import SwiftUI
import MapKit
import OSLog

struct TVParksView: View {
    @Environment(MarkController.self) private var marks
    @State private var scope = "marked"
    @State private var kind = "all"
    @State private var search = ""
    @State private var limit = 90
    private var marked: Set<String> {
        Set(marks.marks.compactMap(\.gazetteerID).filter { $0.hasPrefix("destination:") }.map { String($0.dropFirst(12)) })
    }
    private var places: [FeaturedDestination] {
        FeaturedDestinationCatalog.destinations.filter {
            (scope == "all" || marked.contains($0.id))
            && (kind == "all" || $0.kind.rawValue == kind)
            && (search.isEmpty || $0.name.localizedStandardContains(search))
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    var body: some View {
        TVPage(title: "Parks & Heritage") {
            HStack(spacing: 26) {
                Picker("Show", selection: $scope) { Text("Marked").tag("marked"); Text("All").tag("all") }
                Picker("Type", selection: $kind) {
                    Text("All").tag("all")
                    ForEach(FeaturedDestinationKind.allCases) { Text($0.title).tag($0.rawValue) }
                }
            }
            LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                ForEach(places.prefix(limit)) { destination in
                    NavigationLink { TVParkDetailView(destination: destination) } label: {
                        TVTile(title: destination.name, subtitle: PlaceNameLocalization.countryName(iso2: destination.countryISO2),
                               icon: destination.kind.icon, color: marked.contains(destination.id) ? .green : .secondary)
                    }.buttonStyle(.card)
                }
            }
            if places.count > limit { Button("Show more") { limit += 90 } }
            if places.isEmpty { TVEmptyState(title: "No places found", message: "Try a different search or filter.", icon: "leaf") }
        }.searchable(text: $search, prompt: "Search")
    }
}

struct TVParkDetailView: View {
    @Environment(MarkController.self) private var marks
    let destination: FeaturedDestination
    var body: some View {
        let rings = FeaturedDestinationBoundaryStore.rings(for: destination.id)
        TVPage(title: "Parks & Heritage", subtitle: destination.name) {
            Map(initialPosition: .automatic, interactionModes: []) {
                Marker(destination.name, coordinate: CLLocationCoordinate2D(latitude: destination.latitude, longitude: destination.longitude))
                ForEach(rings.indices, id: \.self) { index in
                    MapPolygon(coordinates: rings[index]).foregroundStyle(.green.opacity(0.28)).stroke(.green, lineWidth: 3)
                }
            }.frame(height: 480).clipShape(RoundedRectangle(cornerRadius: 30))
            Text(destination.kind.title).font(.title2)
            if let area = destination.areaSquareKilometers { Text("\(area.formatted()) km²").font(.title3) }
            if let established = destination.establishedYear { Text("Established \(String(established))").font(.title3) }
            ForEach(marks.marks.filter { $0.gazetteerID == "destination:\(destination.id)" }) { mark in
                NavigationLink { TVPlaceDetailView(mark: mark) } label: {
                    Label(mark.status.localizedTitle, systemImage: mark.status.systemImage)
                }
            }
            NavigationLink { TVCountryView(iso2: destination.countryISO2) } label: { Label("Country", systemImage: "globe") }
            if !rings.isEmpty { Text(verbatim: FeaturedDestinationBoundaryStore.attribution).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct TVCountryReferenceView: View {
    @Environment(AppState.self) private var appState
    let iso2: String
    @State private var weather: CapitalWeatherSnapshot?
    @State private var economics: OECCountrySnapshot?
    @State private var fetchingWeather = false
    @State private var fetchingEconomics = false
    @State private var weatherAttempted = false
    @State private var economicsAttempted = false
    @State private var summary: WikiSummary?
    @State private var loading = false
    @State private var requested = false
    var body: some View {
        TVSection(title: "Reference") {
            if let summary {
                Text(verbatim: summary.extract).font(.title3).fixedSize(horizontal: false, vertical: true)
                if let url = summary.pageURL { Text(verbatim: url.absoluteString).font(.caption).foregroundStyle(.secondary) }
            } else {
                if loading { ProgressView() }
                Button("Load Wikipedia information") {
                    requested = true
                    Task {
                        loading = true
                        summary = await WikipediaService.summary(forTitle: PlaceNameLocalization.countryName(iso2: iso2), countryISO2: iso2)
                        loading = false
                    }
                }
                Text("Requests information from Wikipedia for this country.").font(.body).foregroundStyle(.secondary)
                if requested && !loading { Text("Information unavailable").foregroundStyle(.secondary) }
            }
            if let capital = GazetteerService.shared.countryTravelFacts(iso2: iso2)?.capital,
               let city = GazetteerService.shared.capitalClockCity(countryISO2: iso2, capital: capital),
               let lat = city.place.latitude, let lon = city.place.longitude {
                Divider()
                if let weather {
                    Label(WeatherPresentation.temperature(weather.temperatureCelsius, unit: appState.weatherTemperatureUnit),
                          systemImage: WeatherPresentation.symbol(for: weather.weatherCode)).font(.largeTitle)
                    Text(verbatim: WeatherPresentation.description(for: weather.weatherCode)).font(.title3)
                    Text(verbatim: city.place.localizedName).font(.title3)
                    Text("Source: Open-Meteo").font(.caption).foregroundStyle(.secondary)
                }
                Button("Load capital weather") {
                    Task {
                        fetchingWeather = true; weatherAttempted = true
                        defer { fetchingWeather = false }
                        do { weather = try await WorldClockWeatherCache.shared.current(latitude: lat, longitude: lon) }
                        catch { weather = nil; Log.app.error("tvOS weather request failed: \(error.localizedDescription, privacy: .public)") }
                    }
                }.disabled(fetchingWeather)
                Text("Requests weather from Open-Meteo using the capital's coordinates.").font(.callout).foregroundStyle(.secondary)
                if fetchingWeather { ProgressView() }
                if weatherAttempted && !fetchingWeather && weather == nil { Text("Information unavailable").foregroundStyle(.secondary) }
            }
            Divider()
            if let economics {
                Text("Trade in \(String(economics.year))").font(.title2)
                HStack(spacing: 40) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Exports").font(.title3.weight(.bold))
                        ForEach(economics.exports) { product in
                            Text(verbatim: "\(product.name) · \(product.share.formatted(.percent.precision(.fractionLength(1))))")
                        }
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Imports").font(.title3.weight(.bold))
                        ForEach(economics.imports) { product in
                            Text(verbatim: "\(product.name) · \(product.share.formatted(.percent.precision(.fractionLength(1))))")
                        }
                    }
                }
                Text(verbatim: economics.profileURL.absoluteString).font(.caption).foregroundStyle(.secondary)
            }
            Button("Load trade information") {
                Task {
                    fetchingEconomics = true; economicsAttempted = true
                    economics = await OECService.snapshot(forCountryISO2: iso2)
                    fetchingEconomics = false
                }
            }.disabled(fetchingEconomics)
            Text("Requests country trade information from the Observatory of Economic Complexity.").font(.callout).foregroundStyle(.secondary)
            if fetchingEconomics { ProgressView() }
            if economicsAttempted && !fetchingEconomics && economics == nil { Text("Information unavailable").foregroundStyle(.secondary) }
        }
    }
}
