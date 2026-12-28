//
//  GazetteerService.swift
//  Mapsake
//
//  Read-only access to the bundled gazetteer.sqlite: unified FTS5 search plus
//  hierarchical browse (continents → countries → regions → cities / airports).
//

import Foundation
import OSLog

/// A place from the reference gazetteer (what the user selects from).
struct GazetteerPlace: Identifiable, Hashable, Sendable, Codable {
    let rawID: String          // gazetteer id: iso2 / geonameid / IATA / "US.CA" / continent code
    let kind: PlaceKind
    let name: String
    let subtitle: String
    let countryISO2: String?
    let regionCode: String?
    let continentCode: String?
    let latitude: Double?
    let longitude: Double?

    /// Kind-qualified id (continent "NA" and country "NA"=Namibia must not collide).
    var id: String { "\(kind.rawValue):\(rawID)" }
}

struct NearbyGazetteerCity: Identifiable, Hashable, Sendable {
    let place: GazetteerPlace
    let distanceKilometers: Double

    var id: String { place.id }
}

/// Lightweight population-aware row used by the Draw resolver. Keeping names and hierarchy out
/// of the spatial pass makes a world-sized route cheap; full places are fetched only for winners.
struct GazetteerCityPoint: Hashable, Sendable {
    let rowID: Int
    let latitude: Double
    let longitude: Double
    let population: Int
}

struct RankedGazetteerCity: Identifiable, Hashable, Sendable {
    let place: GazetteerPlace
    let population: Int

    var id: String { place.id }
}

/// Read-only city row for the Atlas time-zone catalog. The population is used only to keep the
/// world map's annotation budget deterministic; the full city table remains reachable through
/// search and paged country browsing without ever materializing 234,000 map pins at once.
struct GazetteerClockCity: Identifiable, Hashable, Sendable {
    let place: GazetteerPlace
    let timeZoneIdentifier: String
    let population: Int

    var id: String { place.id }
}

struct CountryEmergencyNumber: Codable, Hashable, Sendable {
    let number: String
    let use: String
}

struct CountryReferencePlug: Codable, Hashable, Sendable {
    let id: String
    let name: String
}

enum ElectricalPlugType: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case a = "A", b = "B", c = "C", d = "D", e = "E", f = "F", g = "G"
    case h = "H", i = "I", j = "J", k = "K", l = "L", m = "M", n = "N", o = "O"

    var id: String { rawValue }

    static func normalized(from references: [CountryReferencePlug], countryISO2: String)
        -> [ElectricalPlugType] {
        var result = Set<ElectricalPlugType>()
        for reference in references {
            switch reference.id {
            case "Q24288454": result.insert(.a) // NEMA 1-15
            case "Q24288456": result.insert(.b) // NEMA 5-15
            case "Q1378312": result.insert(.c)  // Europlug
            case "Q1383497": result.formUnion([.d, .m]) // BS 546 families
            case "Q2335536": result.insert(.e)
            case "Q1123613": result.insert(.f)  // Schuko
            case "Q1528507": result.insert(.g)  // BS 1363
            case "Q1266396": result.insert(.h)
            case "Q2335539": result.insert(.i)  // AS/NZS 3112
            case "Q2335530": result.insert(.j)  // SN 441011
            case "Q1502017": result.insert(.k)
            case "Q1520890": result.insert(.l)
            case "Q1653438": result.insert(.n)  // IEC 60906-1
            default: break
            }
        }
        // Thailand's TIS 166-2549 Type O is a country-specific standard that Wikidata's current
        // country statement omits. Keep the explicit supplement narrow instead of guessing gaps.
        if normalizedISO2(countryISO2) == "TH" { result.insert(.o) }
        return result.sorted { $0.rawValue < $1.rawValue }
    }
}

struct CountryTravelFacts: Hashable, Sendable {
    let iso2: String
    let areaSquareKilometers: Double?
    let capital: String?
    let capitalCityID: String?
    let capitalAirportIATA: String?
    let capitalAirportAnnualPassengers: Int?
    let capitalAirportPassengerYear: Int?
    let capitalAirportDistanceKM: Double?
    let capitalAirportSelectionBasis: String?
    let population: Int?
    let internetDomain: String?
    let currencyCode: String?
    let currencyName: String?
    let callingCode: String?
    let languageCodes: [String]
    let drivingSide: String?
    let emergencyNumbers: [CountryEmergencyNumber]
    let voltages: [Int]
    let frequencies: [Int]
    let plugTypes: [ElectricalPlugType]
}

extension GazetteerPlace {
    /// Reconstruct a gazetteer place from a stored mark (so Record rows can open detail).
    init(from mark: PlaceMark) {
        self.init(
            rawID: mark.gazetteerID ?? "",
            kind: mark.kind,
            name: mark.name,
            subtitle: mark.subtitle ?? "",
            countryISO2: mark.countryISO2,
            regionCode: mark.regionCode,
            continentCode: mark.continentCode,
            latitude: mark.latitude,
            longitude: mark.longitude
        )
    }

    /// Localized for presentation only. The gazetteer value remains the stable stored/exported
    /// value so changing the device language can never rewrite a user's place data.
    var localizedName: String {
        PlaceNameLocalization.name(
            name, kind: kind, countryISO2: countryISO2, locale: .current
        )
    }

    /// Localize reference-only descriptors when displayed without changing the value copied into
    /// a saved mark, export, or sync record.
    var localizedSubtitle: String {
        PlaceNameLocalization.subtitle(
            subtitle, kind: kind, countryISO2: countryISO2, regionCode: regionCode,
            locale: .current
        )
    }
}

extension PlaceMark {
    /// Localized for presentation only; `name` remains untouched for sync and backup fidelity.
    var localizedName: String {
        PlaceNameLocalization.name(
            name, kind: kind, countryISO2: countryISO2, locale: .current
        )
    }


    var localizedSubtitle: String? {
        subtitle.map {
            PlaceNameLocalization.subtitle(
                $0, kind: kind, countryISO2: countryISO2, regionCode: regionCode,
                locale: .current
            )
        }
    }
}

/// Region data is intentionally stored in a language-neutral form. German state names were a
/// visible mixed-language case because several happen to be spelled identically in English and
/// German while others do not. Keep localization at the display boundary instead of migrating or
/// rewriting any persisted `PlaceMark` names.
enum PlaceNameLocalization {
    nonisolated static func countryName(
        iso2: String, fallback: String? = nil, locale: Locale = .current
    ) -> String {
        let code = normalizedISO2(iso2)
        return locale.localizedString(forRegionCode: code) ?? fallback ?? code
    }

    nonisolated static func subtitle(
        _ rawValue: String,
        kind: PlaceKind,
        countryISO2: String? = nil,
        regionCode: String? = nil,
        locale: Locale
    ) -> String {
        if kind == .continent, rawValue == "Continent" {
            return localized(
                "Continent",
                fallback: String(localized: "Continent", bundle: .main, locale: locale),
                locale: locale
            )
        }
        guard !rawValue.isEmpty else { return rawValue }

        // Gazetteer region subtitles are country names. City subtitles are generally
        // "Region, Country". Localize that reference context at render time while preserving the
        // exact stored subtitle used by sync, backup, and import round trips.
        guard let countryISO2, kind == .region || kind == .city else { return rawValue }
        let localizedCountry = countryName(
            iso2: countryISO2,
            fallback: rawValue.split(separator: ",").last.map(String.init),
            locale: locale
        )
        if kind == .region { return localizedCountry }

        var components = rawValue.components(separatedBy: ", ")
        guard !components.isEmpty else { return localizedCountry }
        components[components.count - 1] = localizedCountry
        if components.count > 1 {
            components[0] = name(
                components[0], kind: .region, countryISO2: countryISO2, locale: locale
            )
        }
        _ = regionCode // Kept for future region-code catalogs without a persisted-data migration.
        return components.joined(separator: ", ")
    }

    nonisolated private static func localized(
        _ key: String, fallback: String, locale: Locale
    ) -> String {
        let bundle = Bundle.main
        let preferred = Bundle.preferredLocalizations(
            from: bundle.localizations,
            forPreferences: [locale.identifier]
        )
        guard
            let localization = preferred.first,
            let path = bundle.path(forResource: localization, ofType: "lproj"),
            let localizedBundle = Bundle(path: path)
        else {
            return fallback
        }
        return localizedBundle.localizedString(
            forKey: key, value: fallback, table: "Localizable"
        )
    }

    nonisolated static func name(
        _ rawName: String, kind: PlaceKind, countryISO2: String?, locale: Locale
    ) -> String {
        if kind == .country, let countryISO2 {
            return countryName(iso2: countryISO2, fallback: rawName, locale: locale)
        }
        if kind == .continent {
            switch rawName {
            case "Africa": return localized("Africa", fallback: rawName, locale: locale)
            case "Asia": return localized("Asia", fallback: rawName, locale: locale)
            case "Europe": return localized("Europe", fallback: rawName, locale: locale)
            case "North America": return localized("North America", fallback: rawName, locale: locale)
            case "Oceania": return localized("Oceania", fallback: rawName, locale: locale)
            case "South America": return localized("South America", fallback: rawName, locale: locale)
            case "Antarctica": return localized("Antarctica", fallback: rawName, locale: locale)
            default: return rawName
            }
        }
        guard kind == .region, countryISO2.map(normalizedISO2(_:)) == "DE" else {
            return rawName
        }
        switch rawName {
        case "Baden-Württemberg":
            return localized(
                "Baden-Württemberg",
                fallback: String(localized: "Baden-Württemberg", bundle: .main, locale: locale),
                locale: locale
            )
        case "Bavaria":
            return localized(
                "Bavaria", fallback: String(localized: "Bavaria", bundle: .main, locale: locale),
                locale: locale
            )
        case "Berlin":
            return localized(
                "Berlin", fallback: String(localized: "Berlin", bundle: .main, locale: locale),
                locale: locale
            )
        case "Brandenburg":
            return localized(
                "Brandenburg",
                fallback: String(localized: "Brandenburg", bundle: .main, locale: locale),
                locale: locale
            )
        case "Bremen":
            return localized(
                "Bremen", fallback: String(localized: "Bremen", bundle: .main, locale: locale),
                locale: locale
            )
        case "Hamburg":
            return localized(
                "Hamburg", fallback: String(localized: "Hamburg", bundle: .main, locale: locale),
                locale: locale
            )
        case "Hesse":
            return localized(
                "Hesse", fallback: String(localized: "Hesse", bundle: .main, locale: locale),
                locale: locale
            )
        case "Lower Saxony":
            return localized(
                "Lower Saxony",
                fallback: String(localized: "Lower Saxony", bundle: .main, locale: locale),
                locale: locale
            )
        case "Mecklenburg-Vorpommern":
            return localized(
                "Mecklenburg-Vorpommern",
                fallback: String(localized: "Mecklenburg-Vorpommern", bundle: .main, locale: locale),
                locale: locale
            )
        case "North Rhine-Westphalia":
            return localized(
                "North Rhine-Westphalia",
                fallback: String(localized: "North Rhine-Westphalia", bundle: .main, locale: locale),
                locale: locale
            )
        case "Rhineland-Palatinate":
            return localized(
                "Rhineland-Palatinate",
                fallback: String(localized: "Rhineland-Palatinate", bundle: .main, locale: locale),
                locale: locale
            )
        case "Saarland":
            return localized(
                "Saarland", fallback: String(localized: "Saarland", bundle: .main, locale: locale),
                locale: locale
            )
        case "Saxony":
            return localized(
                "Saxony", fallback: String(localized: "Saxony", bundle: .main, locale: locale),
                locale: locale
            )
        case "Saxony-Anhalt":
            return localized(
                "Saxony-Anhalt",
                fallback: String(localized: "Saxony-Anhalt", bundle: .main, locale: locale),
                locale: locale
            )
        case "Schleswig-Holstein":
            return localized(
                "Schleswig-Holstein",
                fallback: String(localized: "Schleswig-Holstein", bundle: .main, locale: locale),
                locale: locale
            )
        case "Thuringia":
            return localized(
                "Thuringia",
                fallback: String(localized: "Thuringia", bundle: .main, locale: locale),
                locale: locale
            )
        default: return rawName
        }
    }
}

/// `nonisolated` + internally locked: the connection itself serializes queries (SQLiteDatabase),
/// and the derived indexes below are built once under `memoLock`. This is what lets import
/// resolution, the photo-map rebuild, and place forensics run genuinely off the main thread
/// (they were the app's biggest main-thread stalls while this class was @MainActor).
nonisolated final class GazetteerService: @unchecked Sendable {
    static let shared = GazetteerService()

    private let db: SQLiteDatabase?
    /// Guards the lazily-built in-memory indexes (continent/country-name/airport maps).
    private let memoLock = NSLock()
    /// Immutable travel-reference rows are reused by country details and widget exports. Cache
    /// misses as well as hits so a large atlas never repeats the same SQLite/JSON work on every
    /// widget refresh. These values come only from the bundled read-only gazetteer.
    private var countryTravelFactsByISO2: [String: CountryTravelFacts?] = [:]
    private var capitalClockCityByKey: [String: GazetteerClockCity?] = [:]
    private var capitalAreaAirportByKey: [String: GazetteerPlace?] = [:]

    /// Compact coordinate-only index for unrestricted nearest-city lookups. The bundled city
    /// table is large enough that SQLite's `(lat, lon)` index still scans a latitude band and
    /// builds a temporary B-tree for every distance sort. Keeping row ids + coordinates sorted
    /// by latitude makes the hot path a binary search and a short linear scan; the winning row
    /// is then fetched by rowid so city strings are not duplicated in memory.
    private struct CityCoordinate: Sendable {
        let rowID: Int
        let lat: Double
        let lon: Double
        let population: Int
    }
    private var _cityCoordinates: [CityCoordinate]?
    private var cityPlacesByRowID: [Int: GazetteerPlace] = [:]
    private static let cityPlaceCacheCap = 10_000
    private var cityCoordinates: [CityCoordinate] {
        memoized(&_cityCoordinates) {
            db?.query("SELECT rowid, lat, lon, population FROM city WHERE lat IS NOT NULL AND lon IS NOT NULL ORDER BY lat") { r -> CityCoordinate? in
                guard let lat = r.double(1), let lon = r.double(2) else { return nil }
                return CityCoordinate(rowID: r.int(0), lat: lat, lon: lon,
                                      population: max(0, r.int(3)))
            }.compactMap { $0 } ?? []
        }
    }

    private init() {
        if let url = Bundle.main.url(forResource: "gazetteer", withExtension: "sqlite") {
            db = SQLiteDatabase(bundledGazetteer: url)
        } else {
            db = nil
        }
    }

    var isAvailable: Bool { db != nil }

    // MARK: Search

    func search(_ raw: String, limit: Int = 40) -> [GazetteerPlace] {
        guard let db else { return [] }
        return Log.measure("gazetteer.search") { searchImpl(raw, limit: limit, db: db) }
    }

    private func searchImpl(_ raw: String, limit: Int, db: SQLiteDatabase) -> [GazetteerPlace] {
        let folded = raw
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !folded.isEmpty else { return [] }

        let tokens = folded.split(separator: " ").map(sanitizeToken).filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return [] }
        let ftsQuery = tokens.map { "\($0)*" }.joined(separator: " ")
        let likeSafe = folded.replacingOccurrences(of: "%", with: "")
                             .replacingOccurrences(of: "_", with: "")

        let code = (3...4).contains(folded.count)
            && folded.utf8.allSatisfy({ (97...122).contains($0) }) ? folded.uppercased() : ""
        // One short word matches tens of thousands of rows ("s": 42,000) and ranking reads them all.
        // The gazetteer builder stores the ranked results of those broad prefixes.
        if tokens == [folded], limit <= Self.precomputedSearchLimit {
            let stored = precomputedSearch(folded, limit: limit, db: db)
            if !stored.isEmpty { return stored }
        }
        return rankedSearch(ftsQuery: ftsQuery, likeSafe: likeSafe, code: code, limit: limit, db: db)
    }

    /// PREFIX_LIMIT in tools/gazetteer/build_gazetteer.py: the rows stored per broad prefix.
    static let precomputedSearchLimit = 120

    /// Empty when the prefix matches too few rows to be stored; those rank live in a few ms or less.
    private func precomputedSearch(_ prefix: String, limit: Int, db: SQLiteDatabase) -> [GazetteerPlace] {
        let sql = """
        SELECT s.id, s.kind, s.name, s.subtitle, s.country_iso2, s.region_code, s.continent_code, s.lat, s.lon
        FROM prefix_results p CROSS JOIN search s ON s.rowid = p.search_rowid
        WHERE p.prefix = ?
        ORDER BY p.position
        LIMIT \(max(0, limit))
        """
        return db.query(sql, [prefix], place(from:))
    }

    private func rankedSearch(ftsQuery: String, likeSafe: String, code: String, limit: Int,
                              db: SQLiteDatabase) -> [GazetteerPlace] {
        // Rank exact codes inside the existing indexed result set, before LIMIT. Airport's
        // primary key validates ICAO matches without a second query or an unindexed FTS scan.
        // Exact city names retain precedence over an ambiguous airport code. Keep this ORDER BY
        // identical to PREFIX_RANKING_SQL in tools/gazetteer/build_gazetteer.py.
        let sql = """
        SELECT id, kind, name, subtitle, country_iso2, region_code, continent_code, lat, lon
        FROM search
        WHERE search MATCH ?
        ORDER BY (CASE WHEN norm = ? THEN 4
                       WHEN kind = 'airport' AND ? != '' AND
                            (id = ? OR EXISTS (
                                SELECT 1 FROM airport
                                WHERE airport.iata = search.id AND airport.icao = ?)) THEN 3
                       WHEN norm LIKE ? || '%' THEN 2
                       WHEN norm LIKE '%' || ? || '%' THEN 1
                       ELSE 0 END) DESC,
                 CAST(importance AS INTEGER) DESC, rowid
        LIMIT \(max(0, limit))
        """
        return db.query(sql, [ftsQuery, likeSafe, code, code, code, likeSafe, likeSafe], place(from:))
    }

    // MARK: Browse

    func continents() -> [GazetteerPlace] {
        db?.query("SELECT code, name FROM continent ORDER BY name") { r in
            GazetteerPlace(rawID: r.text(0) ?? "", kind: .continent, name: r.text(1) ?? "",
                           subtitle: "Continent", countryISO2: nil, regionCode: nil,
                           continentCode: r.text(0), latitude: nil, longitude: nil)
        } ?? []
    }

    func countries(inContinent code: String) -> [GazetteerPlace] {
        db?.query("SELECT iso2, name, lat, lon FROM country WHERE continent_code = ? ORDER BY name", [code]) { r in
            GazetteerPlace(rawID: r.text(0) ?? "", kind: .country, name: r.text(1) ?? "",
                           subtitle: "", countryISO2: r.text(0), regionCode: nil,
                           continentCode: code, latitude: r.double(2), longitude: r.double(3))
        } ?? []
    }

    /// Every country, used by the Add-flow lasso review. This is a small table (roughly 250 rows)
    /// and remains read-only; resolving a drawing must never mutate the user's travel data.
    func countries() -> [GazetteerPlace] {
        db?.query("SELECT iso2, name, continent_code, lat, lon FROM country ORDER BY name") { r in
            GazetteerPlace(rawID: r.text(0) ?? "", kind: .country, name: r.text(1) ?? "",
                           subtitle: "", countryISO2: r.text(0), regionCode: nil,
                           continentCode: r.text(2), latitude: r.double(3), longitude: r.double(4))
        } ?? []
    }

    /// Offline travel-preparation facts from the same bundled reference database as Atlas search.
    /// This method is deliberately read-only and never accepts or returns a user's PlaceMark.
    func countryTravelFacts(iso2: String) -> CountryTravelFacts? {
        let code = normalizedISO2(iso2)
        return memoizedLookup(&countryTravelFactsByISO2, key: code) {
            db?.query("""
                SELECT capital, capital_city_id, capital_airport_iata,
                       capital_airport_passengers, capital_airport_passenger_year,
                       capital_airport_distance_km, capital_airport_basis,
                       population, area_km2, tld, currency_code, currency_name, calling_code, languages,
                       driving_side, emergency_json, voltages_json, frequencies_json, plugs_json
                FROM country WHERE iso2 = ? LIMIT 1
            """, [code]) { row in
                let emergency = Self.decodeJSON(
                    [CountryEmergencyNumber].self, from: row.text(15)) ?? []
                let voltages = Self.decodeJSON([Int].self, from: row.text(16)) ?? []
                let frequencies = Self.decodeJSON([Int].self, from: row.text(17)) ?? []
                let references = Self.decodeJSON(
                    [CountryReferencePlug].self, from: row.text(18)) ?? []
                return CountryTravelFacts(
                    iso2: code,
                    areaSquareKilometers: row.double(8).flatMap { $0 > 0 ? $0 : nil },
                    capital: Self.nonempty(row.text(0)),
                    capitalCityID: Self.nonempty(row.text(1)),
                    capitalAirportIATA: Self.nonempty(row.text(2)),
                    capitalAirportAnnualPassengers: row.int(3) > 0 ? row.int(3) : nil,
                    capitalAirportPassengerYear: row.int(4) > 0 ? row.int(4) : nil,
                    capitalAirportDistanceKM: row.text(5) == nil ? nil : row.double(5),
                    capitalAirportSelectionBasis: Self.nonempty(row.text(6)),
                    population: row.int(7) > 0 ? row.int(7) : nil,
                    internetDomain: Self.nonempty(row.text(9)),
                    currencyCode: Self.nonempty(row.text(10)),
                    currencyName: Self.nonempty(row.text(11)),
                    callingCode: Self.nonempty(row.text(12)),
                    languageCodes: (row.text(13) ?? "").split(separator: ",").map(String.init),
                    drivingSide: Self.nonempty(row.text(14)),
                    emergencyNumbers: emergency,
                    voltages: voltages.sorted(),
                    frequencies: frequencies.sorted(),
                    plugTypes: ElectricalPlugType.normalized(from: references, countryISO2: code)
                )
            }.first
        }
    }

    /// Capital city with its IANA time zone. The reviewed stable GeoNames ID is authoritative, so
    /// accents, translations, and renamed capitals cannot break the clock/weather/solar path. The
    /// name fallback remains only for compatibility with an older bundled database.
    func capitalClockCity(countryISO2: String, capital: String) -> GazetteerClockCity? {
        guard let db, !capital.isEmpty else { return nil }
        let code = normalizedISO2(countryISO2)
        let foldedCapital = capital.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "en_US_POSIX"))
        let key = "\(code)|\(foldedCapital)"
        return memoizedLookup(&capitalClockCityByKey, key: key) {
            let reviewedID = db.query(
                "SELECT capital_city_id FROM country WHERE iso2 = ? LIMIT 1", [code]
            ) { $0.text(0) }.first ?? nil
            if let reviewedID, !reviewedID.isEmpty,
               let reviewed = db.query("""
                   SELECT c.id, c.name, c.country_iso2, c.region_code, c.lat, c.lon,
                          r.name, k.name, t.time_zone, c.population
                   FROM city c
                   JOIN city_timezone t ON t.id = c.id
                   LEFT JOIN region r ON r.id = c.region_code
                   LEFT JOIN country k ON k.iso2 = c.country_iso2
                   WHERE c.id = ? LIMIT 1
               """, [reviewedID], { Self.clockCity(from: $0) }).first {
                return reviewed
            }
            let exact = db.query("""
                SELECT c.id, c.name, c.country_iso2, c.region_code, c.lat, c.lon,
                       r.name, k.name, t.time_zone, c.population
                FROM city c
                JOIN city_timezone t ON t.id = c.id
                LEFT JOIN region r ON r.id = c.region_code
                LEFT JOIN country k ON k.iso2 = c.country_iso2
                WHERE c.country_iso2 = ? AND lower(c.name) = lower(?)
                ORDER BY c.population DESC, CAST(c.id AS TEXT) LIMIT 1
            """, [code, capital]) { Self.clockCity(from: $0) }.first
            if let exact { return exact }
            let escaped = capital.replacingOccurrences(of: "%", with: "\\%")
                .replacingOccurrences(of: "_", with: "\\_")
            return db.query("""
                SELECT c.id, c.name, c.country_iso2, c.region_code, c.lat, c.lon,
                       r.name, k.name, t.time_zone, c.population
                FROM city c
                JOIN city_timezone t ON t.id = c.id
                LEFT JOIN region r ON r.id = c.region_code
                LEFT JOIN country k ON k.iso2 = c.country_iso2
                WHERE c.country_iso2 = ? AND c.name LIKE ? ESCAPE '\\' COLLATE NOCASE
                ORDER BY c.population DESC, CAST(c.id AS TEXT) LIMIT 1
            """, [code, "\(escaped)%"]) { Self.clockCity(from: $0) }.first
        }
    }

    func countryTimeZoneIdentifiers(iso2: String) -> [String] {
        db?.query("""
            SELECT DISTINCT t.time_zone
            FROM city c JOIN city_timezone t ON t.id = c.id
            WHERE c.country_iso2 = ? AND t.time_zone != ''
            ORDER BY t.time_zone
        """, [normalizedISO2(iso2)]) { $0.text(0) ?? "" }
            .filter { !$0.isEmpty } ?? []
    }

    /// Reviewed capital passenger gateway. The bundled selection ranks scheduled capital-area
    /// airports by latest annual passenger traffic and records explicit cross-border/no-airport
    /// exceptions. This lookup is read-only and never touches a user's places.
    func capitalAreaAirport(countryISO2: String, capitalCoordinate: (Double, Double))
        -> GazetteerPlace? {
        let code = normalizedISO2(countryISO2)
        let key = "\(code)|\(capitalCoordinate.0.bitPattern)|\(capitalCoordinate.1.bitPattern)"
        return memoizedLookup(&capitalAreaAirportByKey, key: key) {
            let reviewed = db?.query("""
                SELECT capital_airport_iata, capital_airport_basis
                FROM country WHERE iso2 = ? LIMIT 1
            """, [code]) { ($0.text(0), $0.text(1)) }.first
            if let reviewed, let basis = reviewed.1, !basis.isEmpty {
                guard let iata = reviewed.0, !iata.isEmpty else { return nil }
                guard let selected = airport(iata: iata) else {
                    Log.data.error("Reviewed capital airport \(iata, privacy: .public) is missing for \(code, privacy: .public)")
                    return nil
                }
                return selected
            }
            // Compatibility only for a pre-snapshot database.
            return airports(inCountry: code).min { lhs, rhs in
                Self.distanceSquared(lhs, from: capitalCoordinate)
                    < Self.distanceSquared(rhs, from: capitalCoordinate)
            }
        }
    }

    private static func distanceSquared(
        _ place: GazetteerPlace, from coordinate: (Double, Double)
    ) -> Double {
        guard let latitude = place.latitude, let longitude = place.longitude else {
            return .greatestFiniteMagnitude
        }
        let latitudeDelta = latitude - coordinate.0
        let longitudeDelta = (longitude - coordinate.1)
            * cos((latitude + coordinate.0) * .pi / 360)
        return latitudeDelta * latitudeDelta + longitudeDelta * longitudeDelta
    }

    private static func decodeJSON<Value: Decodable>(
        _ type: Value.Type, from value: String?
    ) -> Value? {
        guard let value, let data = value.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func nonempty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    func regions(inCountry iso2: String) -> [GazetteerPlace] {
        let country = countryName(forISO2: iso2) ?? ""
        return db?.query("SELECT id, name, lat, lon FROM region WHERE country_iso2 = ? ORDER BY name", [iso2]) { r in
            GazetteerPlace(rawID: r.text(0) ?? "", kind: .region, name: r.text(1) ?? "",
                           subtitle: country, countryISO2: iso2, regionCode: r.text(0),
                           continentCode: nil, latitude: r.double(2), longitude: r.double(3))
        } ?? []
    }

    func cities(inRegion regionCode: String) -> [GazetteerPlace] {
        // Subtitle gives the city its place context (e.g. "California, United States").
        let reg = region(code: regionCode)
        let country = reg?.countryISO2.flatMap { countryName(forISO2: $0) }
        let context = [reg?.name, country].compactMap { $0 }.joined(separator: ", ")
        // Keep the 500 most significant cities (by population) but show them A→Z.
        return db?.query("""
            SELECT id, name, country_iso2, lat, lon FROM (
                SELECT id, name, country_iso2, lat, lon, population FROM city
                WHERE region_code = ? ORDER BY population DESC LIMIT 500
            ) ORDER BY name COLLATE NOCASE
        """, [regionCode]) { r in
            GazetteerPlace(rawID: r.text(0) ?? "", kind: .city, name: r.text(1) ?? "",
                           subtitle: context, countryISO2: r.text(2), regionCode: regionCode,
                           continentCode: nil, latitude: r.double(3), longitude: r.double(4))
        } ?? []
    }

    /// Most populous cities in one country, used for read-only game distractors. The caller's
    /// bounded limit is embedded only after clamping, while the country remains a bound parameter.
    func cities(inCountry iso2: String, limit: Int = 100) -> [GazetteerPlace] {
        guard let db, limit > 0 else { return [] }
        let bounded = min(limit, 500)
        let countryCode = normalizedISO2(iso2)
        let country = countryName(forISO2: countryCode) ?? countryCode
        return db.query("""
            SELECT id, name, country_iso2, region_code, lat, lon FROM city
            WHERE country_iso2 = ?
            ORDER BY population DESC, name COLLATE NOCASE
            LIMIT \(bounded)
        """, [countryCode]) { r in
            GazetteerPlace(rawID: r.text(0) ?? "", kind: .city, name: r.text(1) ?? "",
                           subtitle: country, countryISO2: r.text(2), regionCode: r.text(3),
                           continentCode: nil, latitude: r.double(4), longitude: r.double(5))
        }
    }

    /// Most significant cities in a geographic bounding box. The caller performs the final
    /// point-in-polygon check against the user's drawing. The limit keeps a world-sized lasso
    /// review usable while population ordering preserves the most recognizable destinations.
    func cities(
        minimumLatitude: Double,
        maximumLatitude: Double,
        minimumLongitude: Double,
        maximumLongitude: Double,
        limit: Int = 500
    ) -> [GazetteerPlace] {
        guard let db, limit > 0 else { return [] }
        let places = db.query("""
            SELECT id, name, country_iso2, region_code, lat, lon FROM city
            WHERE lat BETWEEN ? AND ? AND lon BETWEEN ? AND ?
            ORDER BY population DESC, name COLLATE NOCASE
            LIMIT \(min(limit, 2_000))
        """, [String(minimumLatitude), String(maximumLatitude),
                String(minimumLongitude), String(maximumLongitude)]) { r in
            return GazetteerPlace(
                rawID: r.text(0) ?? "", kind: .city, name: r.text(1) ?? "",
                subtitle: "", countryISO2: r.text(2), regionCode: r.text(3), continentCode: nil,
                latitude: r.double(4), longitude: r.double(5))
        }
        return places.map { place in
            let region = place.regionCode.flatMap { self.region(code: $0)?.name }
            let country = place.countryISO2.flatMap { self.countryName(forISO2: $0) }
            return GazetteerPlace(
                rawID: place.rawID, kind: place.kind, name: place.name,
                subtitle: [region, country].compactMap { $0 }.joined(separator: ", "),
                countryISO2: place.countryISO2, regionCode: place.regionCode,
                continentCode: place.continentCode, latitude: place.latitude,
                longitude: place.longitude)
        }
    }

    /// Coordinate/population rows in a bounding box, backed by the same latitude-sorted index as
    /// nearest-city resolution. Longitude ranges may be called separately on either side of the
    /// antimeridian. This method is read-only and returns no user-authored data.
    func cityPoints(
        minimumLatitude: Double,
        maximumLatitude: Double,
        minimumLongitude: Double,
        maximumLongitude: Double,
        minimumPopulation: Int
    ) -> [GazetteerCityPoint] {
        let coordinates = cityCoordinates
        guard !coordinates.isEmpty,
              minimumLatitude <= maximumLatitude,
              minimumLongitude <= maximumLongitude else { return [] }
        let start = lowerBound(in: coordinates, latitude: max(-90, minimumLatitude))
        let end = upperBound(in: coordinates, latitude: min(90, maximumLatitude))
        guard start < end else { return [] }
        var result: [GazetteerCityPoint] = []
        result.reserveCapacity(min(2_000, end - start))
        for index in start..<end {
            let city = coordinates[index]
            guard city.lon >= minimumLongitude, city.lon <= maximumLongitude,
                  city.population >= minimumPopulation else { continue }
            result.append(GazetteerCityPoint(
                rowID: city.rowID, latitude: city.lat, longitude: city.lon,
                population: city.population))
        }
        return result
    }

    /// Inflate already-ranked lightweight rows into full gazetteer places while retaining order.
    /// Chunking remains below SQLite's bind-variable ceiling and avoids one query per city.
    func rankedCities(for points: [GazetteerCityPoint]) -> [RankedGazetteerCity] {
        guard let db, !points.isEmpty else { return [] }
        var placesByRowID: [Int: GazetteerPlace] = [:]
        placesByRowID.reserveCapacity(points.count)
        for start in stride(from: 0, to: points.count, by: 400) {
            let chunk = Array(points[start..<min(points.count, start + 400)])
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let sql = """
                SELECT c.rowid, c.id, c.name, c.country_iso2, c.region_code, c.lat, c.lon,
                       r.name, k.name
                FROM city c
                LEFT JOIN region r ON r.id = c.region_code
                LEFT JOIN country k ON k.iso2 = c.country_iso2
                WHERE c.rowid IN (\(placeholders))
            """
            for pair in db.query(sql, chunk.map { String($0.rowID) }, { row -> (Int, GazetteerPlace) in
                let region = row.text(7)
                let country = row.text(8)
                let place = GazetteerPlace(
                    rawID: row.text(1) ?? "", kind: .city, name: row.text(2) ?? "",
                    subtitle: [region, country].compactMap { $0 }.filter { !$0.isEmpty }
                        .joined(separator: ", "),
                    countryISO2: row.text(3), regionCode: row.text(4), continentCode: nil,
                    latitude: row.double(5), longitude: row.double(6))
                return (row.int(0), place)
            }) {
                placesByRowID[pair.0] = pair.1
            }
        }
        return points.compactMap { point in
            placesByRowID[point.rowID].map {
                RankedGazetteerCity(place: $0, population: point.population)
            }
        }
    }

    // MARK: Ancestor lookups (for cascade-selecting a place's region / country / continent)

    /// A country place by ISO2, carrying its continent and center (for cascade + fly-to).
    func country(iso2: String) -> GazetteerPlace? {
        db?.query("SELECT iso2, name, continent_code, lat, lon FROM country WHERE iso2 = ? LIMIT 1",
                  [iso2.uppercased()]) { r in
            GazetteerPlace(rawID: r.text(0) ?? iso2, kind: .country, name: r.text(1) ?? iso2,
                           subtitle: "", countryISO2: r.text(0), regionCode: nil,
                           continentCode: r.text(2), latitude: r.double(3), longitude: r.double(4))
        }.first
    }

    /// A region (admin-1) place by its gazetteer id (e.g. "US.CA").
    func region(code: String) -> GazetteerPlace? {
        db?.query("SELECT id, country_iso2, name, lat, lon FROM region WHERE id = ? LIMIT 1",
                  [code]) { r in
            GazetteerPlace(rawID: r.text(0) ?? code, kind: .region, name: r.text(2) ?? code,
                           subtitle: "", countryISO2: r.text(1), regionCode: r.text(0),
                           continentCode: nil, latitude: r.double(3), longitude: r.double(4))
        }.first
    }

    /// GeoNames' IANA time zone for a bundled city. Keeping this in the read-only gazetteer lets
    /// World Clock remain global, DST-correct, offline, and independent of the user's locale.
    func timeZoneIdentifier(cityID: String) -> String? {
        db?.query("SELECT time_zone FROM city_timezone WHERE id = ? LIMIT 1", [cityID]) {
            $0.text(0)
        }.first ?? nil
    }

    /// Batched form for World Clock. Chunking remains below SQLite's variable limit and avoids a
    /// query round trip for every city in a large, manually maintained atlas.
    func timeZoneIdentifiers(cityIDs: [String]) -> [String: String] {
        guard let db else { return [:] }
        // Query order cannot affect the returned dictionary or the clock's final sorted display.
        // Avoid sorting large manual atlases and stay below SQLite's legacy 999-variable ceiling.
        let ids = Array(Set(cityIDs.filter { !$0.isEmpty }))
        var result: [String: String] = [:]
        result.reserveCapacity(ids.count)
        for start in stride(from: 0, to: ids.count, by: 900) {
            let chunk = Array(ids[start..<min(start + 900, ids.count)])
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            for pair in db.query(
                "SELECT id, time_zone FROM city_timezone WHERE id IN (\(placeholders))", chunk,
                { ($0.text(0) ?? "", $0.text(1) ?? "") }
            ) where !pair.0.isEmpty && !pair.1.isEmpty {
                result[pair.0] = pair.1
            }
        }
        return result
    }

    /// The most populous clock-capable cities worldwide. Atlas Time Zones uses this bounded set
    /// for clustered map annotations when All Cities is enabled. Search and country drill-down are
    /// deliberately separate APIs so every bundled city stays reachable without an unbounded map.
    func significantClockCities(limit: Int = 1_000) -> [GazetteerClockCity] {
        guard let db, limit > 0 else { return [] }
        let bounded = min(limit, 2_000)
        return worldClockPage(db, limit: bounded, offset: 0)
    }

    /// One deterministic page across the complete clock-capable city catalog. The Atlas browser
    /// pages this result so turning on All Cities never materializes the full database in memory.
    func clockCities(limit: Int = 250, offset: Int = 0) -> [GazetteerClockCity] {
        guard let db, limit > 0, offset >= 0 else { return [] }
        let bounded = min(limit, 500)
        return worldClockPage(db, limit: bounded, offset: offset)
    }

    private func worldClockPage(_ db: SQLiteDatabase, limit: Int, offset: Int) -> [GazetteerClockCity] {
        if offset == 0, limit <= 250 {
            // Drive the joins from the ranked IDs, including for the smaller map and picker limits.
            let first = db.query("""
                SELECT c.id, c.name, c.country_iso2, c.region_code, c.lat, c.lon,
                       r.name, k.name, t.time_zone, c.population
                FROM clock_first f CROSS JOIN city c ON c.id = f.city_id
                JOIN city_timezone t ON t.id = c.id
                LEFT JOIN region r ON r.id = c.region_code
                LEFT JOIN country k ON k.iso2 = c.country_iso2
                ORDER BY f.rank LIMIT ?
            """, [String(limit)]) { Self.clockCity(from: $0) }
            if first.count == limit { return first }
        }
        return db.query("""
            SELECT c.id, c.name, c.country_iso2, c.region_code, c.lat, c.lon,
                   r.name, k.name, t.time_zone, c.population
            FROM city c
            JOIN city_timezone t ON t.id = c.id
            LEFT JOIN region r ON r.id = c.region_code
            LEFT JOIN country k ON k.iso2 = c.country_iso2
            WHERE c.lat IS NOT NULL AND c.lon IS NOT NULL AND t.time_zone != ''
            ORDER BY c.population DESC, c.name COLLATE NOCASE, CAST(c.id AS TEXT)
            LIMIT ? OFFSET ?
        """, [String(limit), String(offset)]) { Self.clockCity(from: $0) }
    }

    /// One deterministic page of clock-capable cities in a country. A 500-row page keeps List
    /// updates bounded even for countries with tens of thousands of gazetteer rows.
    func clockCities(inCountry iso2: String, limit: Int = 250,
                     offset: Int = 0) -> [GazetteerClockCity] {
        guard let db, limit > 0, offset >= 0 else { return [] }
        let bounded = min(limit, 500)
        let code = normalizedISO2(iso2)
        return db.query("""
            SELECT c.id, c.name, c.country_iso2, c.region_code, c.lat, c.lon,
                   r.name, k.name, t.time_zone, c.population
            FROM city c
            JOIN city_timezone t ON t.id = c.id
            LEFT JOIN region r ON r.id = c.region_code
            LEFT JOIN country k ON k.iso2 = c.country_iso2
            WHERE c.country_iso2 = ? AND c.lat IS NOT NULL AND c.lon IS NOT NULL
                  AND t.time_zone != ''
            ORDER BY c.population DESC, c.name COLLATE NOCASE, CAST(c.id AS TEXT)
            LIMIT \(bounded) OFFSET \(offset)
        """, [code]) { Self.clockCity(from: $0) }
    }

    /// Resolve exact persisted widget selections from the complete offline catalog. Chunking keeps
    /// the query below SQLite's legacy parameter ceiling and preserves caller order without ever
    /// loading the full city table.
    func clockCities(cityIDs: [String]) -> [GazetteerClockCity] {
        guard let db else { return [] }
        var seen = Set<String>()
        let ids = cityIDs.filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !ids.isEmpty else { return [] }
        var byID: [String: GazetteerClockCity] = [:]
        byID.reserveCapacity(ids.count)
        for start in stride(from: 0, to: ids.count, by: 900) {
            let chunk = Array(ids[start..<min(start + 900, ids.count)])
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let rows = db.query("""
                SELECT id, name, country_iso2, region_code, lat, lon, population
                FROM city
                WHERE id IN (\(placeholders)) AND lat IS NOT NULL AND lon IS NOT NULL
            """, chunk) {
                (
                    id: $0.text(0) ?? "", name: $0.text(1) ?? "",
                    countryISO2: $0.text(2), regionCode: $0.text(3),
                    latitude: $0.double(4), longitude: $0.double(5),
                    population: max(0, $0.int(6))
                )
            }
            let zones = timeZoneIdentifiers(cityIDs: rows.map(\.id))
            for row in rows {
                guard !row.id.isEmpty, let zone = zones[row.id], !zone.isEmpty else { continue }
                let region = row.regionCode.flatMap { self.region(code: $0)?.name }
                let country = row.countryISO2.flatMap { self.countryName(forISO2: $0) }
                let place = GazetteerPlace(
                    rawID: row.id, kind: .city, name: row.name,
                    subtitle: [region, country].compactMap { $0 }.joined(separator: ", "),
                    countryISO2: row.countryISO2, regionCode: row.regionCode,
                    continentCode: nil, latitude: row.latitude, longitude: row.longitude)
                byID[row.id] = GazetteerClockCity(
                    place: place, timeZoneIdentifier: zone, population: row.population)
            }
        }
        return ids.compactMap { byID[$0] }
    }

    func clockCityCount(inCountry iso2: String? = nil) -> Int {
        guard let db else { return 0 }
        if let iso2 {
            let code = normalizedISO2(iso2)
            if let count = db.query("SELECT COALESCE(SUM(total), 0) FROM clock_counts WHERE country_iso2 = ?",
                                    [code], { $0.int(0) }).first { return count }
            return db.query("""
                SELECT COUNT(*) FROM city c
                JOIN city_timezone t ON t.id = c.id
                WHERE c.country_iso2 = ? AND c.lat IS NOT NULL AND c.lon IS NOT NULL
                      AND t.time_zone != ''
            """, [code]) { $0.int(0) }.first ?? 0
        }
        if let count = db.query("SELECT SUM(total) FROM clock_counts", [], { $0.int(0) }).first {
            return count
        }
        return db.query("""
            SELECT COUNT(*) FROM city c
            JOIN city_timezone t ON t.id = c.id
            WHERE c.lat IS NOT NULL AND c.lon IS NOT NULL AND t.time_zone != ''
        """) { $0.int(0) }.first ?? 0
    }

    /// Search the complete offline city catalog by city or country name. Results are ranked by
    /// population and bounded for interactive typing; a country filter powers drill-down search.
    func searchClockCities(_ text: String, inCountry iso2: String? = nil,
                           limit: Int = 100) -> [GazetteerClockCity] {
        guard let db, limit > 0 else { return [] }
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let bounded = min(limit, 250)
        let escaped = query
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        var conditions = "(c.name LIKE ? ESCAPE '\\' COLLATE NOCASE OR k.name LIKE ? ESCAPE '\\' COLLATE NOCASE)"
        var parameters = ["%\(escaped)%", "%\(escaped)%"]
        if let iso2 {
            conditions += " AND c.country_iso2 = ?"
            parameters.append(normalizedISO2(iso2))
        }
        parameters.append(String(bounded))

        func sql(from source: String) -> String {
            """
            SELECT c.id, c.name, c.country_iso2, c.region_code, c.lat, c.lon,
                   r.name, k.name, t.time_zone, c.population
            FROM \(source)
            JOIN city_timezone t ON t.id = c.id
            LEFT JOIN region r ON r.id = c.region_code
            LEFT JOIN country k ON k.iso2 = c.country_iso2
            WHERE \(conditions) AND c.lat IS NOT NULL AND c.lon IS NOT NULL
                  AND t.time_zone != ''
            ORDER BY c.population DESC, c.name COLLATE NOCASE, CAST(c.id AS TEXT)
            LIMIT ?
            """
        }

        // Candidate IDs only. Keep the escaped LIKE checks for literal substring semantics,
        // including matches that span words and queries containing FTS operators.
        if let match = Self.clockTrigrams(query) {
            let candidates = """
                (SELECT rowid AS city_id FROM clock_trigram WHERE clock_trigram MATCH ?
                 UNION
                 SELECT id FROM city WHERE country_iso2 IN
                    (SELECT iso2 FROM country WHERE name LIKE ? ESCAPE '\\' COLLATE NOCASE)
                ) AS hits CROSS JOIN city c ON c.id = hits.city_id
                """
            if let rows = db.queryIfAvailable(sql(from: candidates), [match, "%\(escaped)%"] + parameters,
                                              Self.clockCity(from:)) {
                return rows
            }
        }
        return db.query(sql(from: "city c"), parameters, Self.clockCity(from:))
    }

    private static func clockTrigrams(_ query: String) -> String? {
        // The compact FTS index stores no positions. Intersect up to 32 quoted three-scalar
        // tokens and let LIKE verify their order and the rest of long queries.
        let scalars = Array(query.unicodeScalars.prefix(34))
        guard scalars.count >= 3, !scalars.contains("\0") else { return nil }
        return (0..<(scalars.count - 2)).map { i in
            let token = String(String.UnicodeScalarView(scalars[i..<(i + 3)]))
            return "\"" + token.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }.joined(separator: " AND ")
    }

    private static func clockCity(from row: SQLiteDatabase.Row) -> GazetteerClockCity {
        let region = row.text(6)
        let country = row.text(7)
        return GazetteerClockCity(
            place: GazetteerPlace(
                rawID: row.text(0) ?? "", kind: .city, name: row.text(1) ?? "",
                subtitle: [region, country].compactMap { $0 }.filter { !$0.isEmpty }
                    .joined(separator: ", "),
                countryISO2: row.text(2), regionCode: row.text(3), continentCode: nil,
                latitude: row.double(4), longitude: row.double(5)),
            timeZoneIdentifier: row.text(8) ?? "UTC",
            population: max(0, row.int(9)))
    }

    /// A continent place by its code (e.g. "NA").
    func continent(code: String) -> GazetteerPlace? {
        db?.query("SELECT code, name FROM continent WHERE code = ? LIMIT 1", [code]) { r in
            GazetteerPlace(rawID: r.text(0) ?? code, kind: .continent, name: r.text(1) ?? code,
                           subtitle: "Continent", countryISO2: nil, regionCode: nil,
                           continentCode: r.text(0), latitude: nil, longitude: nil)
        }.first
    }

    /// Look up a single airport by IATA code (for flight-log imports).
    func airport(iata: String) -> GazetteerPlace? {
        db?.query("""
            SELECT iata, name, city, country_iso2, lat, lon FROM airport
            WHERE iata = ? LIMIT 1
        """, [iata.uppercased()]) { r in
            GazetteerPlace(rawID: r.text(0) ?? iata, kind: .airport, name: r.text(1) ?? iata,
                           subtitle: r.text(2) ?? "", countryISO2: r.text(3), regionCode: nil,
                           continentCode: nil, latitude: r.double(4), longitude: r.double(5))
        }.first
    }

    /// Look up a single airport by ICAO code (e.g. ForeFlight logbooks use ICAO: KLAX, EGLL). The
    /// rawID stays the IATA code so airport marks dedupe with other flight-log imports.
    func airport(icao: String) -> GazetteerPlace? {
        db?.query("""
            SELECT iata, name, city, country_iso2, lat, lon FROM airport
            WHERE icao = ? LIMIT 1
        """, [icao.uppercased()]) { r in
            GazetteerPlace(rawID: r.text(0) ?? icao, kind: .airport, name: r.text(1) ?? icao,
                           subtitle: r.text(2) ?? "", countryISO2: r.text(3), regionCode: nil,
                           continentCode: nil, latitude: r.double(4), longitude: r.double(5))
        }.first
    }

    /// Resolve the bundled served-city name within the airport's own country. A generous
    /// coordinate bound disambiguates repeated names without marking a foreign border city.
    func city(forAirport place: GazetteerPlace) -> GazetteerPlace? {
        guard place.kind == .airport,
              let airport = airport(iata: place.rawID) ?? airport(icao: place.rawID),
              let iso = airport.countryISO2, let latitude = airport.latitude,
              let longitude = airport.longitude, !airport.subtitle.isEmpty else { return nil }
        let names = airport.subtitle.components(separatedBy: "/").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
        var candidates: [GazetteerPlace] = []
        for name in names {
            candidates += search(name, limit: 80).filter {
                $0.kind == .city && $0.countryISO2.map(normalizedISO2(_:)) == normalizedISO2(iso)
            }
            if let exact = cityNamed(name, inCountry: iso),
               !candidates.contains(where: { $0.id == exact.id }) { candidates.append(exact) }
        }
        let nearby = candidates.filter {
            guard let lat = $0.latitude, let lon = $0.longitude else { return false }
            let dLat = (lat - latitude) * .pi / 180
            let dLon = (lon - longitude) * .pi / 180
            let a = pow(sin(dLat / 2), 2) + cos(latitude * .pi / 180)
                * cos(lat * .pi / 180) * pow(sin(dLon / 2), 2)
            return 12_742 * asin(min(1, sqrt(a))) <= 200
        }
        return nearby.max { (cityPopulation(id: $0.rawID) ?? 0) < (cityPopulation(id: $1.rawID) ?? 0) }
    }

    func airports(inCountry iso2: String) -> [GazetteerPlace] {
        // No LIMIT: airports are sorted by name (not importance), so a cap would chop the list
        // alphabetically. The US (then 873) was cut off around "M". Since 1.20.0 the whole table is
        // ~8.8k IATA airports, max ~1.9k per country (US), so loading a country's full set is cheap.
        db?.query("""
            SELECT iata, name, city, lat, lon FROM airport
            WHERE country_iso2 = ? ORDER BY name
        """, [iso2]) { r in
            let city = r.text(2) ?? ""
            let iata = r.text(0) ?? ""
            return GazetteerPlace(rawID: iata, kind: .airport, name: r.text(1) ?? "",
                                  subtitle: city.isEmpty ? iata : "\(city) (\(iata))",
                                  countryISO2: iso2, regionCode: nil, continentCode: nil,
                                  latitude: r.double(3), longitude: r.double(4))
        } ?? []
    }

    /// Airports that a nearby coordinate may infer, loaded once: the airport table has no latitude
    /// index, so the per-place SQL nearest query was a full table scan. A linear pass over this
    /// in-memory array (a few thousand entries) is faster than the scan and free of SQLite locking.
    /// Only `proximity = 1` rows (large, medium and scheduled small airports) are inferred. Small
    /// fields without scheduled flights (1.20.0) are searchable and markable by hand, but a photo,
    /// calendar event or passport stamp near one never records it.
    private struct AirportEntry { let iata: String; let name: String; let city: String; let iso2: String?; let lat: Double; let lon: Double }
    private struct AirportCell: Hashable { let x: Int; let y: Int }
    private var _airportIndex: [AirportEntry]?
    private var _airportGridIndex: [AirportCell: [AirportEntry]]?
    private var airportIndex: [AirportEntry] {
        memoized(&_airportIndex) {
            db?.query("SELECT iata, name, city, country_iso2, lat, lon FROM airport WHERE proximity = 1") { r -> AirportEntry? in
                guard let lat = r.double(4), let lon = r.double(5),
                      let iata = r.text(0), !iata.isEmpty else { return nil }
                return AirportEntry(iata: iata, name: r.text(1) ?? "", city: r.text(2) ?? "",
                                    iso2: r.text(3), lat: lat, lon: lon)
            }.compactMap { $0 } ?? []
        }
    }

    private var airportGridIndex: [AirportCell: [AirportEntry]] {
        let entries = airportIndex
        return memoized(&_airportGridIndex) {
            var grid: [AirportCell: [AirportEntry]] = [:]
            grid.reserveCapacity(entries.count)
            for entry in entries {
                let cell = AirportCell(
                    x: Int(entry.lon.rounded(.down)),
                    y: Int(entry.lat.rounded(.down)))
                grid[cell, default: []].append(entry)
            }
            return grid
        }
    }

    /// The gazetteer airport within `withinKm` of a coordinate (tight by default, so only a photo
    /// actually taken at an airport counts). Lets photo / Immich imports mark airports passed
    /// through, not just flight-log imports. nil if none is that close.
    func nearestAirport(lat: Double, lon: Double, withinKm: Double = 3) -> GazetteerPlace? {
        let cosLat = max(0.05, cos(lat * .pi / 180))
        let lonWeight = cosLat * cosLat
        let delta = withinKm / 111.0 + 0.01
        let grid = airportGridIndex
        let centerX = Int(lon.rounded(.down))
        let centerY = Int(lat.rounded(.down))
        let cellRadius = max(1, Int(ceil(delta)))
        var best: AirportEntry?
        var bestScore = Double.greatestFiniteMagnitude
        for y in (centerY - cellRadius)...(centerY + cellRadius) {
            for x in (centerX - cellRadius)...(centerX + cellRadius) {
                for a in grid[AirportCell(x: x, y: y)] ?? [] {
                    guard abs(a.lat - lat) <= delta, abs(a.lon - lon) <= delta else { continue }
                    let score = (a.lat - lat) * (a.lat - lat)
                        + (a.lon - lon) * (a.lon - lon) * lonWeight
                    if score < bestScore { bestScore = score; best = a }
                }
            }
        }
        guard let best else { return nil }
        let dLat = lat - best.lat, dLon = (lon - best.lon) * cosLat
        let dKm = sqrt(dLat * dLat + dLon * dLon) * 111.0
        guard dKm <= withinKm else { return nil }
        return GazetteerPlace(rawID: best.iata, kind: .airport, name: best.name,
                              subtitle: best.city, countryISO2: best.iso2, regionCode: nil,
                              continentCode: nil, latitude: best.lat, longitude: best.lon)
    }

    // MARK: Reverse resolution (coordinate / name → city + region + country)

    /// The row id of the gazetteer city nearest a coordinate. This is the allocation-free search
    /// half of `nearestCity`; the public place projection then performs one row lookup.
    func nearestCityRowID(lat: Double, lon: Double) -> Int? {
        nearestCityCoordinate(lat: lat, lon: lon)?.rowID
    }

    private func nearestCityCoordinate(lat: Double, lon: Double) -> CityCoordinate? {
        let coordinates = cityCoordinates
        guard !coordinates.isEmpty else { return nil }
        let cosLat = max(0.05, cos(lat * .pi / 180))
        let lonWeight = cosLat * cosLat

        // Preserve the existing query's widening semantics exactly: the closest city in the
        // first non-empty square wins, even if a later square contains a marginally closer city.
        for delta in [0.4, 1.5, 5.0, 12.0] {
            let start = lowerBound(in: coordinates, latitude: lat - delta)
            let end = upperBound(in: coordinates, latitude: lat + delta)
            var best: CityCoordinate?
            var bestScore = Double.greatestFiniteMagnitude
            if start < end {
                for i in start..<end {
                    let candidate = coordinates[i]
                    let dLon = candidate.lon - lon
                    guard abs(dLon) <= delta else { continue }
                    let dLat = candidate.lat - lat
                    let score = dLat * dLat + dLon * dLon * lonWeight
                    if score < bestScore || (score == bestScore && candidate.rowID < (best?.rowID ?? .max)) {
                        best = candidate
                        bestScore = score
                    }
                }
            }
            if let best { return best }
        }
        return nil
    }

    /// The gazetteer city nearest a coordinate, carrying its admin-1 region + country.
    /// Used by imports to upgrade a raw lat/lon (photo, trip stop, airport) into the full
    /// country → region → city chain. Widens the search box if nothing is nearby.
    func nearestCity(lat: Double, lon: Double) -> GazetteerPlace? {
        guard let db, let rowID = nearestCityRowID(lat: lat, lon: lon) else { return nil }
        return cityPlace(rowID: rowID, db: db)
    }

    /// Photo coordinates inside a major city often land closest to a separately indexed district
    /// (for example Landstraße rather than Vienna). Prefer a much larger same-country city within
    /// the local metropolitan radius, while retaining strict nearest-town behavior everywhere else.
    /// The population scan uses the existing latitude-sorted in-memory index and changes no data.
    func preferredPhotoCity(lat: Double, lon: Double) -> GazetteerPlace? {
        guard let db, let nearest = nearestCityCoordinate(lat: lat, lon: lon),
              let nearestPlace = cityPlace(rowID: nearest.rowID, db: db) else { return nil }
        // Keep promotion inside the dense urban core. A broader radius incorrectly turns real
        // neighboring destinations such as Versailles into their nearby metropolis.
        let radiusKilometers = 12.0
        let latitudeDelta = radiusKilometers / 110.574
        let longitudeDelta = min(
            180, radiusKilometers / (111.320 * max(0.05, cos(lat * .pi / 180))))
        let coordinates = cityCoordinates
        let start = lowerBound(in: coordinates, latitude: lat - latitudeDelta)
        let end = upperBound(in: coordinates, latitude: lat + latitudeDelta)
        guard start < end else { return nearestPlace }

        var metropolitan: CityCoordinate?
        var metropolitanDistance = Double.greatestFiniteMagnitude
        for index in start..<end {
            let candidate = coordinates[index]
            guard abs(candidate.lon - lon) <= longitudeDelta,
                  candidate.population >= 250_000,
                  candidate.population >= max(250_000, nearest.population * 4) else { continue }
            let distance = Self.distanceKilometers(
                fromLatitude: lat, longitude: lon,
                toLatitude: candidate.lat, longitude: candidate.lon)
            guard distance <= radiusKilometers else { continue }
            if candidate.population > (metropolitan?.population ?? -1)
                || (candidate.population == metropolitan?.population
                    && distance < metropolitanDistance) {
                metropolitan = candidate
                metropolitanDistance = distance
            }
        }
        guard let metropolitan,
              let metropolitanPlace = cityPlace(rowID: metropolitan.rowID, db: db),
              metropolitanPlace.countryISO2 == nearestPlace.countryISO2 else {
            return nearestPlace
        }
        return metropolitanPlace
    }

    private func cityPlace(rowID: Int, db: SQLiteDatabase) -> GazetteerPlace? {
        memoLock.lock()
        if let cached = cityPlacesByRowID[rowID] {
            memoLock.unlock()
            return cached
        }
        memoLock.unlock()
        let place = db.query("""
            SELECT id, name, country_iso2, region_code, lat, lon FROM city
            WHERE rowid = ? LIMIT 1
        """, [String(rowID)]) { r in
            GazetteerPlace(rawID: r.text(0) ?? "", kind: .city, name: r.text(1) ?? "",
                           subtitle: "", countryISO2: r.text(2), regionCode: r.text(3),
                           continentCode: nil, latitude: r.double(4), longitude: r.double(5))
        }.first
        if let place {
            memoLock.lock()
            if cityPlacesByRowID.count < Self.cityPlaceCacheCap { cityPlacesByRowID[rowID] = place }
            memoLock.unlock()
        }
        return place
    }

    private func lowerBound(in coordinates: [CityCoordinate], latitude: Double) -> Int {
        var low = 0, high = coordinates.count
        while low < high {
            let mid = low + (high - low) / 2
            if coordinates[mid].lat < latitude { low = mid + 1 } else { high = mid }
        }
        return low
    }

    private func upperBound(in coordinates: [CityCoordinate], latitude: Double) -> Int {
        var low = 0, high = coordinates.count
        while low < high {
            let mid = low + (high - low) / 2
            if coordinates[mid].lat <= latitude { low = mid + 1 } else { high = mid }
        }
        return low
    }

    #if DEBUG || BENCH
    /// Frozen pre-index implementation used only by the benchmark equivalence guard.
    func nearestCitySQLReference(lat: Double, lon: Double) -> GazetteerPlace? {
        guard let db else { return nil }
        let cosLat = max(0.05, cos(lat * .pi / 180))
        let lonWeight = cosLat * cosLat
        let sql = """
        SELECT id, name, country_iso2, region_code, lat, lon FROM city
        WHERE lat BETWEEN ? AND ? AND lon BETWEEN ? AND ?
        ORDER BY (((lat - ?) * (lat - ?)) + (((lon - ?) * (lon - ?)) * ?)) ASC
        LIMIT 1
        """
        for delta in [0.4, 1.5, 5.0, 12.0] {
            let params = [lat - delta, lat + delta, lon - delta, lon + delta,
                          lat, lat, lon, lon, lonWeight].map { String($0) }
            let rows = db.query(sql, params) { r in
                GazetteerPlace(rawID: r.text(0) ?? "", kind: .city, name: r.text(1) ?? "",
                               subtitle: "", countryISO2: r.text(2), regionCode: r.text(3),
                               continentCode: nil, latitude: r.double(4), longitude: r.double(5))
            }
            if let hit = rows.first { return hit }
        }
        return nil
    }
    #endif

    /// The gazetteer city nearest a coordinate, restricted to one country. Used to re-resolve a
    /// border photo after a country-polygon check overrides the raw nearest-city country (see
    /// `ImportEngine.resolveImpl`): a photo just inside a sparse border can have its true nearest
    /// city across the line, so once geometry says the photo is in country X we pick the nearest
    /// city that is actually in X (for the region/city label). Widens the search box if needed.
    func nearestCity(lat: Double, lon: Double, inCountry iso2: String) -> GazetteerPlace? {
        guard let db, !iso2.isEmpty else { return nil }
        let cosLat = max(0.05, cos(lat * .pi / 180))
        let lonWeight = cosLat * cosLat
        let sql = """
        SELECT id, name, country_iso2, region_code, lat, lon FROM city
        WHERE country_iso2 = ? AND lat BETWEEN ? AND ? AND lon BETWEEN ? AND ?
        ORDER BY (((lat - ?) * (lat - ?)) + (((lon - ?) * (lon - ?)) * ?)) ASC
        LIMIT 1
        """
        // 0.4 first: dense areas answer from a ~14x smaller candidate set; sparse areas
        // pay one extra cheap indexed probe before widening.
        for delta in [0.4, 1.5, 5.0, 12.0] {
            let params = [iso2.uppercased(), String(lat - delta), String(lat + delta),
                          String(lon - delta), String(lon + delta),
                          String(lat), String(lat), String(lon), String(lon), String(lonWeight)]
            let rows = db.query(sql, params) { r in
                GazetteerPlace(rawID: r.text(0) ?? "", kind: .city, name: r.text(1) ?? "",
                               subtitle: "", countryISO2: r.text(2), regionCode: r.text(3),
                               continentCode: nil, latitude: r.double(4), longitude: r.double(5))
            }
            if let hit = rows.first { return hit }
        }
        return nil
    }

    /// The gazetteer city nearest a coordinate, restricted to one admin-1 region (e.g. "US.MT").
    /// Used to re-resolve a photo whose raw nearest city is across a STATE line (a Montana photo whose
    /// closest town is in North Dakota): once the admin-1 polygon says the photo is in region X, pick
    /// the nearest city actually in X for the city + region label. Widens the search box if needed.
    func nearestCity(lat: Double, lon: Double, inRegion regionCode: String) -> GazetteerPlace? {
        guard let db, !regionCode.isEmpty else { return nil }
        let cosLat = max(0.05, cos(lat * .pi / 180))
        let lonWeight = cosLat * cosLat
        let sql = """
        SELECT id, name, country_iso2, region_code, lat, lon FROM city
        WHERE region_code = ? AND lat BETWEEN ? AND ? AND lon BETWEEN ? AND ?
        ORDER BY (((lat - ?) * (lat - ?)) + (((lon - ?) * (lon - ?)) * ?)) ASC
        LIMIT 1
        """
        // 0.4 first: dense areas answer from a ~14x smaller candidate set; sparse areas
        // pay one extra cheap indexed probe before widening.
        for delta in [0.4, 1.5, 5.0, 12.0] {
            let params = [regionCode, String(lat - delta), String(lat + delta),
                          String(lon - delta), String(lon + delta),
                          String(lat), String(lat), String(lon), String(lon), String(lonWeight)]
            let rows = db.query(sql, params) { r in
                GazetteerPlace(rawID: r.text(0) ?? "", kind: .city, name: r.text(1) ?? "",
                               subtitle: "", countryISO2: r.text(2), regionCode: r.text(3),
                               continentCode: nil, latitude: r.double(4), longitude: r.double(5))
            }
            if let hit = rows.first { return hit }
        }
        return nil
    }

    /// Cities close enough to plausibly match one map tap, ordered nearest first.
    func nearbyCities(
        lat: Double,
        lon: Double,
        inCountry iso2: String,
        withinKm: Double,
        limit: Int = 5
    ) -> [NearbyGazetteerCity] {
        guard !iso2.isEmpty else { return [] }
        return nearbyCitiesImpl(lat: lat, lon: lon, countryISO2: iso2,
                                withinKm: withinKm, limit: limit)
    }

    /// Cities close to a coordinate regardless of country. Atlas Add uses this near borders and
    /// microstates so the intended sovereign city is not excluded by a simplified country polygon.
    func nearbyCities(lat: Double, lon: Double, withinKm: Double, limit: Int = 5) -> [NearbyGazetteerCity] {
        nearbyCitiesImpl(lat: lat, lon: lon, countryISO2: nil,
                         withinKm: withinKm, limit: limit)
    }

    private func nearbyCitiesImpl(
        lat: Double,
        lon: Double,
        countryISO2: String?,
        withinKm: Double,
        limit: Int
    ) -> [NearbyGazetteerCity] {
        guard let db, lat.isFinite, lon.isFinite, withinKm.isFinite,
              withinKm > 0, limit > 0 else { return [] }
        return Log.measure("gazetteer.nearbyCities") {
            let latitudeDelta = withinKm / 110.574
            let longitudeDelta = min(180, withinKm / (111.320 * max(0.05, cos(lat * .pi / 180))))
            var longitudeClause = ""
            var params: [String] = []
            let countryClause: String
            if let countryISO2 {
                countryClause = "country_iso2 = ? AND"
                params.append(countryISO2.uppercased())
            } else {
                countryClause = ""
            }
            params.append(String(lat - latitudeDelta))
            params.append(String(lat + latitudeDelta))
            if longitudeDelta < 180 {
                let minimum = lon - longitudeDelta
                let maximum = lon + longitudeDelta
                if minimum < -180 {
                    longitudeClause = "AND (lon >= ? OR lon <= ?)"
                    params.append(String(minimum + 360))
                    params.append(String(maximum))
                } else if maximum > 180 {
                    longitudeClause = "AND (lon >= ? OR lon <= ?)"
                    params.append(String(minimum))
                    params.append(String(maximum - 360))
                } else {
                    longitudeClause = "AND lon BETWEEN ? AND ?"
                    params.append(String(minimum))
                    params.append(String(maximum))
                }
            }
            let rows = db.query("""
                SELECT id, name, country_iso2, region_code, lat, lon FROM city
                WHERE \(countryClause) lat BETWEEN ? AND ?
                \(longitudeClause)
            """, params) { r in
                GazetteerPlace(
                    rawID: r.text(0) ?? "",
                    kind: .city,
                    name: r.text(1) ?? "",
                    subtitle: "",
                    countryISO2: r.text(2),
                    regionCode: r.text(3),
                    continentCode: nil,
                    latitude: r.double(4),
                    longitude: r.double(5))
            }
            return rows.compactMap { place -> NearbyGazetteerCity? in
                guard let placeLatitude = place.latitude, let placeLongitude = place.longitude else {
                    return nil
                }
                let distance = Self.distanceKilometers(
                    fromLatitude: lat,
                    longitude: lon,
                    toLatitude: placeLatitude,
                    longitude: placeLongitude)
                guard distance <= withinKm else { return nil }
                return NearbyGazetteerCity(place: place, distanceKilometers: distance)
            }
            .sorted {
                if $0.distanceKilometers != $1.distanceKilometers {
                    return $0.distanceKilometers < $1.distanceKilometers
                }
                return $0.place.rawID < $1.place.rawID
            }
            .prefix(limit)
            .map { $0 }
        }
    }

    private static func distanceKilometers(
        fromLatitude latitude: Double,
        longitude: Double,
        toLatitude otherLatitude: Double,
        longitude otherLongitude: Double
    ) -> Double {
        let latitudeDelta = (otherLatitude - latitude) * .pi / 180
        let longitudeDelta = (otherLongitude - longitude) * .pi / 180
        let startLatitude = latitude * .pi / 180
        let endLatitude = otherLatitude * .pi / 180
        let a = sin(latitudeDelta / 2) * sin(latitudeDelta / 2)
            + cos(startLatitude) * cos(endLatitude)
            * sin(longitudeDelta / 2) * sin(longitudeDelta / 2)
        return 6_371.0088 * 2 * atan2(sqrt(a), sqrt(max(0, 1 - a)))
    }

    /// Keep a deliberately selected city even if another city shares its coordinates.
    /// Reject noncanonical spellings that SQLite would coerce to the same integer key.
    func city(id: String) -> GazetteerPlace? {
        guard let db, let rowID = Int(id), String(rowID) == id else { return nil }
        return cityPlace(rowID: rowID, db: db)
    }

    /// Best-effort city match by name within a country (for coordinate-less sources).
    /// Picks the most populous match.
    func cityNamed(_ name: String, inCountry iso2: String) -> GazetteerPlace? {
        guard let db else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return db.query("""
            SELECT id, name, country_iso2, region_code, lat, lon FROM city
            WHERE country_iso2 = ? AND name = ? COLLATE NOCASE
            ORDER BY population DESC LIMIT 1
        """, [iso2.uppercased(), trimmed]) { r in
            GazetteerPlace(rawID: r.text(0) ?? "", kind: .city, name: r.text(1) ?? "",
                           subtitle: "", countryISO2: r.text(2), regionCode: r.text(3),
                           continentCode: nil, latitude: r.double(4), longitude: r.double(5))
        }.first
    }

    struct ContinentStat: Identifiable { let code: String; let name: String; let visited: Int; let total: Int; var id: String { code } }

    /// Per-continent visited vs. total country counts (for the passport continents card).
    func continentBreakdown(visited: Set<String>) -> [ContinentStat] {
        guard let db else { return [] }
        let names = db.query("SELECT code, name FROM continent") { ($0.text(0) ?? "", $0.text(1) ?? "") }
        let totals = Dictionary(
            db.query("SELECT continent_code, COUNT(*) FROM country GROUP BY continent_code") { ($0.text(0) ?? "", $0.int(1)) },
            uniquingKeysWith: { a, _ in a })
        var visitedMap: [String: Int] = [:]
        if !visited.isEmpty {
            let ph = visited.map { _ in "?" }.joined(separator: ",")
            visitedMap = Dictionary(
                db.query("SELECT continent_code, COUNT(*) FROM country WHERE iso2 IN (\(ph)) GROUP BY continent_code",
                         Array(visited)) { ($0.text(0) ?? "", $0.int(1)) },
                uniquingKeysWith: { a, _ in a })
        }
        return names.map { ContinentStat(code: $0.0, name: $0.1, visited: visitedMap[$0.0] ?? 0, total: totals[$0.0] ?? 0) }
            .filter { $0.total > 0 }
            .sorted { $0.visited > $1.visited }
    }

    /// Thread-safe build-once memo (replaces `lazy var`, which is not safe off the main actor).
    private func memoized<T>(_ cache: inout T?, _ build: () -> T) -> T {
        memoLock.lock(); defer { memoLock.unlock() }
        if let cached = cache { return cached }
        let value = build()
        cache = value
        return value
    }

    /// Thread-safe per-key memo that preserves negative lookups. The build happens outside the
    /// lock because SQLiteDatabase already serializes queries and a nested gazetteer lookup must
    /// never deadlock this index lock.
    private func memoizedLookup<Value>(
        _ cache: inout [String: Value?], key: String, build: () -> Value?
    ) -> Value? {
        memoLock.lock()
        if let cached = cache[key] {
            memoLock.unlock()
            return cached
        }
        memoLock.unlock()

        let value = build()
        memoLock.lock()
        cache.updateValue(value, forKey: key)
        memoLock.unlock()
        return value
    }

    /// iso2 → continent code for every country (cached; used by the counting engine).
    private var _continentByISO2: [String: String]?
    var continentByISO2: [String: String] {
        memoized(&_continentByISO2) {
            var map: [String: String] = [:]
            let rows = db?.query("SELECT iso2, continent_code FROM country") { ($0.text(0) ?? "", $0.text(1) ?? "") } ?? []
            for (iso, code) in rows where !iso.isEmpty { map[iso] = code }
            return map
        }
    }

    /// continent code → display name (cached).
    private var _continentNames: [String: String]?
    var continentNames: [String: String] {
        memoized(&_continentNames) {
            var map: [String: String] = [:]
            let rows = db?.query("SELECT code, name FROM continent") { ($0.text(0) ?? "", $0.text(1) ?? "") } ?? []
            for (code, name) in rows where !code.isEmpty {
                map[code] = PlaceNameLocalization.name(
                    name, kind: .continent, countryISO2: nil, locale: .current)
            }
            return map
        }
    }

    /// iso2 → rarity score (0 common .. 100 rarest), built once. From the bundled gazetteer's
    /// World-Bank-derived arrivals ranking. Used by the Passport rarity card + place badges.
    private var _countryRarity: [String: Int]?
    var countryRarity: [String: Int] {
        memoized(&_countryRarity) {
            var map: [String: Int] = [:]
            let rows = db?.query("SELECT iso2, rarity FROM country WHERE rarity IS NOT NULL") { r -> (String, Int)? in
                guard let iso = r.text(0), !iso.isEmpty else { return nil }
                return (iso, r.int(1))
            }.compactMap { $0 } ?? []
            for (iso, r) in rows { map[iso] = r }
            return map
        }
    }

    /// Rarity for a country (0 common .. 100 rarest), or nil if unknown.
    func rarity(forCountry iso2: String) -> Int? { countryRarity[normalizedISO2(iso2)] }

    /// Explicit rarity for a popular city by gazetteer id; nil when the city has no score (the vast
    /// majority) — callers fall back to the city's country rarity.
    func cityRarity(id: String) -> Int? {
        db?.query("SELECT rarity FROM city WHERE id = ? LIMIT 1", [id]) { r in r.double(0).map(Int.init) }.first ?? nil
    }

    /// Population of a stored city id (unknown/zero -> nil), for the Travel DNA habitat axis.
    func cityPopulation(id: String) -> Int? {
        let pop = db?.query("SELECT population FROM city WHERE id = ? LIMIT 1", [id]) { $0.int(0) }.first
        return (pop ?? 0) > 0 ? pop : nil
    }

    /// Distinct continent codes for a set of country ISO2 codes (for passport rollups).
    func continents(forCountries iso2s: [String]) -> Set<String> {
        guard let db, !iso2s.isEmpty else { return [] }
        let placeholders = Array(repeating: "?", count: iso2s.count).joined(separator: ",")
        let rows = db.query(
            "SELECT DISTINCT continent_code FROM country WHERE iso2 IN (\(placeholders))",
            iso2s
        ) { $0.text(0) ?? "" }
        return Set(rows.filter { !$0.isEmpty })
    }

    /// Country display name for an ISO2 code. Served from a one-time index: achievement search
    /// calls this per member country per keystroke, which used to issue thousands of SQLite
    /// queries while typing.
    func countryName(forISO2 iso2: String) -> String? {
        countryNamesByISO2[iso2]
    }

    /// iso2 → display name, built once (the reverse of `countryNameIndex` below).
    private var _countryNamesByISO2: [String: String]?
    private var countryNamesByISO2: [String: String] {
        memoized(&_countryNamesByISO2) {
            var map: [String: String] = [:]
            let rows = db?.query("SELECT iso2, name FROM country") { r in (r.text(0) ?? "", r.text(1) ?? "") } ?? []
            for (iso2, name) in rows where !iso2.isEmpty { map[iso2] = name }
            return map
        }
    }

    /// Representative lat/lon for a country (for fly-to / centering).
    func countryCenter(forISO2 iso2: String) -> (lat: Double, lon: Double)? {
        db?.query("SELECT lat, lon FROM country WHERE iso2 = ? LIMIT 1", [iso2]) { r -> (Double, Double)? in
            guard let lat = r.double(0), let lon = r.double(1) else { return nil }
            return (lat, lon)
        }.first ?? nil
    }

    /// Map a country *name* (e.g. Immich's "United States") to its ISO2 code.
    func countryISO2(forName name: String) -> String? {
        let key = Self.normalize(name)
        guard !key.isEmpty else { return nil }
        return countryNameIndex[key] ?? localizedCountryNameIndex[key]
    }

    /// Cached normalized country-name → ISO2 index (built once from the gazetteer + a few aliases).
    private var _countryNameIndex: [String: String]?
    private var countryNameIndex: [String: String] {
        memoized(&_countryNameIndex) {
            var map: [String: String] = [:]
            let rows = db?.query("SELECT iso2, name FROM country") { r in (r.text(0) ?? "", r.text(1) ?? "") } ?? []
            for (iso2, name) in rows where !iso2.isEmpty {
                map[Self.normalize(name)] = iso2
            }
            // Common aliases where Immich's naming differs from the gazetteer.
            let aliases: [String: String] = [
                "usa": "US", "united states of america": "US", "america": "US",
                "uk": "GB", "england": "GB", "scotland": "GB", "wales": "GB", "great britain": "GB",
                "russia": "RU", "south korea": "KR", "north korea": "KP",
                "czech republic": "CZ", "czechia": "CZ", "turkey": "TR", "turkiye": "TR",
                "vietnam": "VN", "ivory coast": "CI", "uae": "AE",
                "vatican city": "VA", "vatican city state": "VA", "holy see": "VA",
            ]
            for (k, v) in aliases where map[k] == nil { map[k] = v }
            return map
        }
    }

    /// Localized country names are a fallback so the common English/alias path keeps its small,
    /// fast index. Flat imports pay this one-time cost only when their first country name misses.
    private var _localizedCountryNameIndex: [String: String]?
    private var localizedCountryNameIndex: [String: String] {
        memoized(&_localizedCountryNameIndex) {
            var map: [String: String] = [:]
            let validCodes = Set(
                db?.query("SELECT iso2 FROM country") { $0.text(0) ?? "" } ?? [])
            for language in ["de", "es", "fr", "it", "ja", "ko", "pt", "ru", "uk", "zh-Hans", "fi", "bg"] {
                let locale = Locale(identifier: language)
                for iso2 in validCodes where iso2.count == 2 {
                    guard let name = locale.localizedString(forRegionCode: iso2) else { continue }
                    map[Self.normalize(name)] = iso2
                }
            }
            // Some Foundation locale tables still expose the retired Serbia and Montenegro
            // code (CS) under Serbia's localized name. Prefer the current ISO code regardless
            // of Set iteration order so imports never persist a historical country identifier.
            if validCodes.contains("RS") {
                map[Self.normalize("Serbia")] = "RS"
                map[Self.normalize("Serbien")] = "RS"
            }
            return map
        }
    }

    private static func normalize(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Helpers

    private func place(from r: SQLiteDatabase.Row) -> GazetteerPlace {
        GazetteerPlace(
            rawID: r.text(0) ?? "",
            kind: PlaceKind(rawValue: r.text(1) ?? "") ?? .custom,
            name: r.text(2) ?? "",
            subtitle: r.text(3) ?? "",
            countryISO2: r.text(4),
            regionCode: r.text(5),
            continentCode: r.text(6),
            latitude: r.double(7),
            longitude: r.double(8)
        )
    }

    /// Keep only letters/digits per token so FTS syntax characters can't break the query.
    private func sanitizeToken(_ s: Substring) -> String {
        String(s.filter { $0.isLetter || $0.isNumber })
    }
}
