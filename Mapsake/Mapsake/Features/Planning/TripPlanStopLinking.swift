#if !os(tvOS) && !APPCLIP
import Foundation
import OSLog

/// Suggests the destination a map waypoint belongs to, so a stop placed only on the map can still
/// reach Next and Travel History. It reuses the photo import's coordinate resolver, including its
/// border, state-line and microstate rules, so a waypoint links to the same city its photos would.
nonisolated enum TripPlanStopLinking {
    /// A waypoint farther than this from every city links to its region (or country) instead, so a
    /// remote trailhead is never presented as a visit to a distant town.
    static let cityRadiusKilometers = 40.0

    static func suggestedPlace(latitude: Double, longitude: Double) -> GazetteerPlace? {
        guard latitude.isFinite, longitude.isFinite, abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
        return Log.measure("trips.waypointPlace") { () -> GazetteerPlace? in
            let point = InferredPlace(name: "", subtitle: "", kind: .city, countryISO2: nil,
                lat: latitude, lon: longitude, geoKey: ImportModel.geoKey(latitude, longitude),
                photoCount: 0, firstDate: nil, lastDate: nil)
            // An explicit user choice: photo-import exclusions must not hide the suggestion.
            let locales = ImportEngine.resolve([point], respectExclusions: false)
            let gazetteer = GazetteerService.shared
            func context(region: String?, country: String?) -> String {
                [region.flatMap { gazetteer.region(code: $0)?.name },
                 country.flatMap { gazetteer.countryName(forISO2: $0) }]
                    .compactMap { $0 }.joined(separator: ", ")
            }
            if let city = locales.first(where: { $0.kind == .city }), let cityLatitude = city.lat,
               let cityLongitude = city.lon,
               ImportEngine.distanceKm(latitude, longitude, cityLatitude, cityLongitude) <= cityRadiusKilometers {
                Log.app.debug("Waypoint resolves to a nearby city")
                return GazetteerPlace(rawID: city.gazetteerID, kind: .city, name: city.name,
                    subtitle: context(region: city.regionCode, country: city.countryISO2),
                    countryISO2: city.countryISO2, regionCode: city.regionCode,
                    continentCode: city.continentCode, latitude: cityLatitude, longitude: cityLongitude)
            }
            // Without a nearby city, only a point inside a country's land border is placed there.
            // Open water resolves to the nearest coast's town, which is not where the stop is.
            guard CountryAttributionResolver.microstateOverride(lat: latitude, lon: longitude) != nil
                    || CountryGeometryStore.shared.countryISO2Containing(lat: latitude, lon: longitude) != nil else {
                Log.app.debug("Waypoint is outside every country; no place to suggest")
                return nil
            }
            if let region = locales.first(where: { $0.kind == .region }),
               let place = gazetteer.region(code: region.gazetteerID) {
                Log.app.debug("Waypoint has no nearby city; suggesting its region")
                return GazetteerPlace(rawID: place.rawID, kind: .region, name: place.name,
                    subtitle: context(region: nil, country: place.countryISO2), countryISO2: place.countryISO2,
                    regionCode: place.regionCode, continentCode: region.continentCode,
                    latitude: place.latitude, longitude: place.longitude)
            }
            if let country = locales.first(where: { $0.kind == .country }) {
                Log.app.debug("Waypoint has no nearby city or region; suggesting its country")
                return gazetteer.country(iso2: country.gazetteerID)
            }
            Log.app.debug("Waypoint is outside every country; no place to suggest")
            return nil
        }
    }
}
#endif
