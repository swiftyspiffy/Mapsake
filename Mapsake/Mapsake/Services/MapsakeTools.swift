//
//  MapsakeTools.swift
//  Mapsake
//
//  Stable, presentation-only catalog shared by Profile and website deep links. Tool input is
//  bounded and disposable; opening or calculating never writes a PlaceMark or SavedTrip.
//

import Foundation

enum MapsakeTool: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case photoExplorer = "photo-explorer"
    case passportNFC = "passport-nfc"
    case photoMapMaker = "photo-map-maker"
    case photoLocationFinder = "photo-location-finder"
    case flightDistanceCalculator = "flight-distance-calculator"
    case visitedAreasMap = "states-counties-visited-map"
    case mapRadiusCalculator = "map-radius-calculator"
    case worldClock = "world-clock"
    case meetingPlanner = "meeting-planner"
    case sunMoon = "sun-moon"
    case multiCityClock = "multi-city-clock"
    case compass = "compass"
    case currencyConverter = "currency-converter"
    case tipCalculator = "tip-calculator"

    /// Tools intentionally shown in the in-app Tools catalog. Retired catalog entries remain
    /// decodable so an existing website deep link or restored navigation value cannot fail.
    static let listedCases: [MapsakeTool] = [
        .photoExplorer, .passportNFC,
        .flightDistanceCalculator,
        .mapRadiusCalculator,
        .worldClock, .meetingPlanner, .sunMoon, .multiCityClock, .compass, .currencyConverter, .tipCalculator,
    ]

    var id: String { rawValue }
    var title: String {
        switch self {
        case .photoExplorer: String(localized: "Photo Explorer")
        case .passportNFC: String(localized: "Passport NFC")
        case .photoMapMaker: String(localized: "Photo Map Maker")
        case .photoLocationFinder: String(localized: "Photo Location Finder")
        case .flightDistanceCalculator: String(localized: "Flight Distance Calculator")
        case .visitedAreasMap: String(localized: "States, Counties, and Provinces Map")
        case .mapRadiusCalculator: String(localized: "Map Radius Calculator")
        case .worldClock: String(localized: "World Clock")
        case .meetingPlanner: String(localized: "Meeting Planner")
        case .sunMoon: String(localized: "Sun & Moon")
        case .multiCityClock: String(localized: "Multi-city Clock")
        case .compass: String(localized: "Compass")
        case .currencyConverter: String(localized: "Currency Converter")
        case .tipCalculator: String(localized: "Tip Calculator")
        }
    }
    var detail: String {
        switch self {
        case .photoExplorer:
            String(localized: "Explore the places and routes found in your private photo library.")
        case .passportNFC:
            String(localized: "Read your passport chip offline and view your private keepsakes.")
        case .photoMapMaker:
            String(localized: "Explore the places and routes found in your private photo library.")
        case .photoLocationFinder:
            String(localized: "Inspect photo location metadata and review missing-location suggestions.")
        case .flightDistanceCalculator:
            String(localized: "Build a direct or multi-city airport route and compare its distance.")
        case .visitedAreasMap:
            String(localized: "Browse the states, counties, provinces, and regions recorded in your atlas.")
        case .mapRadiusCalculator:
            String(localized: "Measure an adjustable straight-line radius and view it on your 2D map or 3D globe.")
        case .worldClock: String(localized: "Browse local times, daylight and time zones around the world.")
        case .meetingPlanner: String(localized: "Find shared availability across cities and time zones.")
        case .sunMoon: String(localized: "Plan sunrise, sunset, photo light and moon viewing for your destination.")
        case .multiCityClock: String(localized: "Compare city clocks with a fixed time slider and an optional dial.")
        case .compass: String(localized: "Check your heading or calculate a bearing between cities.")
        case .currencyConverter: String(localized: "Convert currencies with dated reference rates available offline after downloading.")
        case .tipCalculator: String(localized: "Compare restaurant tipping customs and split a bill, including service charges.")
        }
    }
    var symbol: String {
        switch self {
        case .photoExplorer: "photo.stack.fill"
        case .passportNFC: "wave.3.right.circle"
        case .photoMapMaker: "photo.on.rectangle.angled"
        case .photoLocationFinder: "location.magnifyingglass"
        case .flightDistanceCalculator: "airplane"
        case .visitedAreasMap: "map.fill"
        case .mapRadiusCalculator: "circle.dashed.inset.filled"
        case .worldClock: "globe"
        case .meetingPlanner: "person.2.fill"
        case .sunMoon: "sun.horizon.fill"
        case .multiCityClock: "clock.fill"
        case .compass: "location.north.circle.fill"
        case .currencyConverter: "dollarsign.arrow.circlepath"
        case .tipCalculator: "percent"
        }
    }
}

enum FlightDistanceUnit: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case miles = "mi"
    case kilometers = "km"
    case nauticalMiles = "nm"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .miles: String(localized: "Miles")
        case .kilometers: String(localized: "Kilometers")
        case .nauticalMiles: String(localized: "Nautical miles")
        }
    }
    func value(kilometers: Double) -> Double {
        switch self {
        case .miles: kilometers * 0.621371192
        case .kilometers: kilometers
        case .nauticalMiles: kilometers * 0.539956803
        }
    }

    func kilometers(from value: Double) -> Double {
        switch self {
        case .miles: value / 0.621371192
        case .kilometers: value
        case .nauticalMiles: value / 0.539956803
        }
    }
}

struct FlightToolInput: Codable, Equatable, Hashable, Sendable {
    let airportCodes: [String]
    let unit: FlightDistanceUnit
    let roundTrip: Bool

    init(airportCodes: [String] = [], unit: FlightDistanceUnit = .miles,
         roundTrip: Bool = false) {
        var seen = Set<String>()
        self.airportCodes = airportCodes.prefix(12).compactMap { value in
            let code = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard (3...4).contains(code.count), code.allSatisfy(\.isLetter),
                  seen.insert(code).inserted else { return nil }
            return code
        }
        self.unit = unit
        self.roundTrip = roundTrip
    }
}

struct ToolLaunch: Codable, Equatable, Hashable, Identifiable, Sendable {
    let tool: MapsakeTool
    let flight: FlightToolInput?

    init(tool: MapsakeTool, flight: FlightToolInput? = nil) {
        self.tool = tool
        self.flight = tool == .flightDistanceCalculator ? (flight ?? FlightToolInput()) : nil
    }

    var id: String {
        "\(tool.rawValue)|\(flight?.airportCodes.joined(separator: ",") ?? "")|\(flight?.unit.rawValue ?? "")|\(flight?.roundTrip == true)"
    }
}

struct FlightToolAirport: Identifiable, Equatable, Sendable {
    let iata: String
    let name: String
    let city: String
    let countryISO2: String?
    let latitude: Double
    let longitude: Double
    var id: String { iata }
}

struct FlightRouteLeg: Identifiable, Equatable, Sendable {
    let from: FlightToolAirport
    let to: FlightToolAirport
    let kilometers: Double
    var id: String { "\(from.id)-\(to.id)" }
}

struct FlightRouteProjection: Equatable, Sendable {
    let airports: [FlightToolAirport]
    let legs: [FlightRouteLeg]
    let totalKilometers: Double
}

struct MapRadiusMeasurement: Equatable, Sendable {
    let radiusKilometers: Double
    let diameterKilometers: Double
    let circumferenceKilometers: Double
    let areaSquareKilometers: Double
}

struct MapRadiusAtlasProjection: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
    let radiusMeters: Double
    /// Radius results intentionally use a flat map so the circle remains metrically legible.
    let usesFlatMap = true

    static func make(
        latitude: Double, longitude: Double, measurement: MapRadiusMeasurement
    ) -> MapRadiusAtlasProjection? {
        guard latitude.isFinite, longitude.isFinite,
              (-90...90).contains(latitude), (-180...180).contains(longitude),
              measurement.radiusKilometers.isFinite,
              measurement.radiusKilometers >= 0 else { return nil }
        return MapRadiusAtlasProjection(
            latitude: latitude, longitude: longitude,
            radiusMeters: measurement.radiusKilometers * 1_000)
    }
}

/// Pure calculator shared by the native radius UI and its release benchmark. It has no dependency
/// on MarkController or SwiftData, so measuring or redrawing a circle cannot alter travel data.
nonisolated enum MapRadiusProjection {
    static func measurement(distance: Double, unit: FlightDistanceUnit) -> MapRadiusMeasurement {
        let finiteDistance = distance.isFinite ? max(0, distance) : 0
        let radius = unit.kilometers(from: finiteDistance)
        return MapRadiusMeasurement(
            radiusKilometers: radius,
            diameterKilometers: radius * 2,
            circumferenceKilometers: 2 * .pi * radius,
            areaSquareKilometers: .pi * radius * radius)
    }
}

enum FlightDistanceProjection {
    static func airport(iata: String) -> FlightToolAirport? {
        guard let place = GazetteerService.shared.airport(iata: iata),
              let latitude = place.latitude, let longitude = place.longitude else { return nil }
        return FlightToolAirport(
            iata: place.rawID.uppercased(), name: place.name, city: place.subtitle,
            countryISO2: place.countryISO2, latitude: latitude, longitude: longitude)
    }

    static func search(_ query: String, limit: Int = 8) -> [FlightToolAirport] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var values: [GazetteerPlace] = []
        if let exact = GazetteerService.shared.airport(iata: trimmed) { values.append(exact) }
        if trimmed.count == 4, let exact = GazetteerService.shared.airport(icao: trimmed) {
            values.append(exact)
        }
        values += GazetteerService.shared.search(trimmed, limit: max(20, limit * 3))
            .filter { $0.kind == .airport }
        var seen = Set<String>()
        return values.compactMap { place -> FlightToolAirport? in
            guard seen.insert(place.rawID).inserted,
                  let latitude = place.latitude, let longitude = place.longitude else { return nil }
            return FlightToolAirport(
                iata: place.rawID.uppercased(), name: place.name, city: place.subtitle,
                countryISO2: place.countryISO2, latitude: latitude, longitude: longitude)
        }.prefix(limit).map { $0 }
    }

    static func route(airports: [FlightToolAirport], roundTrip: Bool) -> FlightRouteProjection {
        var pairs = Array(zip(airports, airports.dropFirst()))
        if roundTrip, airports.count > 1, let first = airports.first, let last = airports.last {
            pairs.append((last, first))
        }
        let legs = pairs.map { from, to in
            FlightRouteLeg(from: from, to: to, kilometers: distance(from, to))
        }
        return FlightRouteProjection(
            airports: airports, legs: legs,
            totalKilometers: legs.reduce(0) { $0 + $1.kilometers })
    }

    private static func distance(_ lhs: FlightToolAirport, _ rhs: FlightToolAirport) -> Double {
        let radius = 6_371.0088
        let lat1 = lhs.latitude * .pi / 180
        let lat2 = rhs.latitude * .pi / 180
        let dLat = (rhs.latitude - lhs.latitude) * .pi / 180
        let dLon = (rhs.longitude - lhs.longitude) * .pi / 180
        let value = pow(sin(dLat / 2), 2)
            + cos(lat1) * cos(lat2) * pow(sin(dLon / 2), 2)
        return radius * 2 * atan2(sqrt(value), sqrt(max(0, 1 - value)))
    }
}
