//
//  CountryAttributionResolver.swift
//  Mapsake
//
//  Exact coordinate attribution shared by photo import and Atlas selection. Tiny sovereign states
//  need a city-aware fast path because simplified display polygons and 2 km memo cells can erase
//  them inside a surrounding country.
//

import Foundation

struct CountryAttribution: Equatable, Sendable {
    let iso2: String
    let regionCode: String?
}

nonisolated enum CountryAttributionResolver {
    static let vaticanRadiusKilometers = 0.8

    static func microstateOverride(lat: Double, lon: Double) -> CountryAttribution? {
        guard abs(lat - 41.90268) <= 0.02, abs(lon - 12.45414) <= 0.02 else { return nil }
        let gazetteer = GazetteerService.shared
        guard let city = gazetteer.nearestCity(lat: lat, lon: lon),
              city.countryISO2?.uppercased() == "VA",
              let cityLat = city.latitude, let cityLon = city.longitude,
              ImportEngine.distanceKm(lat, lon, cityLat, cityLon) <= vaticanRadiusKilometers else {
            return nil
        }
        return CountryAttribution(iso2: "VA", regionCode: nil)
    }

    static func resolve(lat: Double, lon: Double) -> CountryAttribution? {
        if let microstate = microstateOverride(lat: lat, lon: lon) { return microstate }
        let geometry = CountryGeometryStore.shared
        let gazetteer = GazetteerService.shared
        if let regionCode = geometry.regionContaining(lat: lat, lon: lon),
           let iso = gazetteer.region(code: regionCode)?.countryISO2?.uppercased() {
            return CountryAttribution(iso2: iso, regionCode: regionCode)
        }
        if let iso = geometry.countryISO2Containing(lat: lat, lon: lon)?.uppercased() {
            return CountryAttribution(iso2: iso, regionCode: nil)
        }
        guard let city = gazetteer.nearestCity(lat: lat, lon: lon),
              let iso = city.countryISO2?.uppercased() else { return nil }
        return CountryAttribution(iso2: iso, regionCode: city.regionCode)
    }

    static func countryISO2(lat: Double, lon: Double) -> String? {
        if let microstate = microstateOverride(lat: lat, lon: lon) { return microstate.iso2 }
        if let iso = CountryGeometryStore.shared.countryISO2Containing(lat: lat, lon: lon) {
            return iso.uppercased()
        }
        return GazetteerService.shared.nearestCity(lat: lat, lon: lon)?.countryISO2?.uppercased()
    }
}
