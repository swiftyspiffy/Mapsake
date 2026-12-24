//
//  ImportParsers.swift
//  Mapsake
//
//  Tolerant parsers for third-party travel exports. Each seeks the specific data
//  we need (countries, places, dates) and skips anything missing or unexpected,
//  producing [InferredPlace] that feeds the shared import celebration flow.
//

import Foundation
import SwiftData
import OSLog

// MARK: - CSV helper

enum CSV {
    /// Split one CSV line, honoring double-quoted fields and "" escapes.
    nonisolated static func fields(_ line: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var inQuotes = false
        var i = line.startIndex
        while i < line.endIndex {
            let c = line[i]
            if inQuotes {
                if c == "\"" {
                    let next = line.index(after: i)
                    if next < line.endIndex, line[next] == "\"" { cur.append("\""); i = next }
                    else { inQuotes = false }
                } else { cur.append(c) }
            } else if c == "\"" {
                inQuotes = true
            } else if c == "," {
                out.append(cur); cur = ""
            } else {
                cur.append(c)
            }
            i = line.index(after: i)
        }
        out.append(cur)
        return out
    }
}

private func place(_ name: String, kind: PlaceKind, iso: String?, lat: Double, lon: Double,
                   start: Date? = nil, end: Date? = nil, gazetteerID: String? = nil,
                   days: [Date]? = nil) -> InferredPlace {
    // Default to the start date's single calendar day; callers with a stay (e.g. NomadList)
    // pass the expanded set so time-spent reflects the full trip.
    let presence = days ?? start.map { [Calendar.current.startOfDay(for: $0)] } ?? []
    return InferredPlace(name: name, subtitle: "", kind: kind, countryISO2: iso, lat: lat, lon: lon,
                         geoKey: ImportModel.geoKey(lat, lon), photoCount: 1, firstDate: start, lastDate: end,
                         gazetteerID: gazetteerID, days: presence)
}

// MARK: - Visited (Travel Tracker & Map) — sectioned CSV

nonisolated enum VisitedCSVParser {
    @MainActor
    static func parse(_ url: URL) -> [InferredPlace] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let gaz = GazetteerService.shared
        var out: [InferredPlace] = []
        var section = ""
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let f = CSV.fields(line)
            if f.count == 1 { section = f[0]; continue }                 // section header
            if f.first == "Area" || f.first == "City" { continue }       // column header
            let selection = (f.last ?? "")
            guard selection == "Been" || selection == "Live" else { continue }   // visited only
            if section.contains("Country"), let iso = gaz.countryISO2(forName: f[0]) {
                if let c = gaz.countryCenter(forISO2: iso) {
                    out.append(place(f[0], kind: .country, iso: iso, lat: c.lat, lon: c.lon))
                } else {
                    out.append(place(f[0], kind: .country, iso: iso, lat: 0, lon: 0))
                }
            } else if section.contains("City"), f.count >= 2 {
                let iso = gaz.countryISO2(forName: f[1])
                out.append(place(f[0], kind: .city, iso: iso, lat: 0, lon: 0))
            }
        }
        Log.imports.info("Visited CSV: parsed \(out.count) places")
        return out
    }
}

// MARK: - Flighty — flight-log CSV (airports → countries)

nonisolated enum FlightyCSVParser {
    @MainActor
    static func parse(_ url: URL) -> [InferredPlace] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !lines.isEmpty else { return [] }
        let header = CSV.fields(lines.removeFirst())
        func idx(_ name: String) -> Int? { header.firstIndex(of: name) }
        guard let fromI = idx("From"), let toI = idx("To") else { return [] }
        let dateI = idx("Date")
        let gaz = GazetteerService.shared
        let iso = ISO8601DateFormatter()
        let ymd = DateFormatter(); ymd.dateFormat = "yyyy-MM-dd"; ymd.timeZone = .gmt

        var out: [InferredPlace] = []
        for line in lines {
            let f = CSV.fields(line)
            guard f.count > max(fromI, toI) else { continue }
            var date: Date?
            if let dateI, f.count > dateI {
                date = ymd.date(from: f[dateI]) ?? iso.date(from: f[dateI])
            }
            for code in [f[fromI], f[toI]] where code.count == 3 {
                if let ap = gaz.airport(iata: code) {
                    out.append(place(ap.name, kind: .airport, iso: ap.countryISO2,
                                     lat: ap.latitude ?? 0, lon: ap.longitude ?? 0, start: date, end: date,
                                     gazetteerID: ap.rawID))
                }
            }
        }
        Log.imports.info("Flighty CSV: parsed \(out.count) airport visits")
        return out
    }
}

// MARK: - ForeFlight — pilot logbook CSV (Flights Table: ICAO airports → countries)

nonisolated enum ForeFlightParser {
    @MainActor
    static func parse(_ url: URL) -> [InferredPlace] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let gaz = GazetteerService.shared
        let ymd = DateFormatter(); ymd.dateFormat = "yyyy-MM-dd"; ymd.timeZone = .gmt
        let iso = ISO8601DateFormatter()

        // The export has two tables; the flights live under "Flights Table", whose own header row
        // (Date,AircraftID,From,To,...) gives the column positions. Section markers carry trailing
        // commas, so match on the first field rather than the field count.
        var inFlights = false
        var fromI = -1, toI = -1, dateI = -1
        var out: [InferredPlace] = []

        // ForeFlight uses ICAO codes (KLAX, EGLL); fall back to IATA for anything 3-letter.
        func resolve(_ code: String) -> GazetteerPlace? {
            let c = code.trimmingCharacters(in: .whitespaces).uppercased()
            guard c.count == 3 || c.count == 4 else { return nil }
            return gaz.airport(icao: c) ?? gaz.airport(iata: c)
        }

        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let f = CSV.fields(line)
            guard let first = f.first else { continue }
            if !inFlights {
                if first == "Flights Table" { inFlights = true }
                continue
            }
            if fromI < 0 {                                   // the row right after the marker is the header
                fromI = f.firstIndex(of: "From") ?? -1
                toI = f.firstIndex(of: "To") ?? -1
                dateI = f.firstIndex(of: "Date") ?? -1
                if fromI < 0 || toI < 0 { return [] }        // unexpected format
                continue
            }
            guard f.count > max(fromI, toI) else { continue }
            var date: Date?
            if dateI >= 0, f.count > dateI { date = ymd.date(from: f[dateI]) ?? iso.date(from: f[dateI]) }
            for code in [f[fromI], f[toI]] {
                guard let ap = resolve(code) else { continue }
                out.append(place(ap.name, kind: .airport, iso: ap.countryISO2,
                                 lat: ap.latitude ?? 0, lon: ap.longitude ?? 0, start: date, end: date,
                                 gazetteerID: ap.rawID))
            }
        }
        Log.imports.info("ForeFlight CSV: parsed \(out.count) airport visits")
        return out
    }
}

// MARK: - NomadList / Nomads.com — JSON API

nonisolated enum NomadListParser {
    enum FetchError: Error { case invalidUser, unavailable }
    private struct Response: Decodable { let trips: [Trip]? }
    private struct Trip: Decodable {
        let place: String?
        let country: String?
        let country_code: String?
        let latitude: Double?
        let longitude: Double?
        let epoch_start: Double?
        let epoch_end: Double?
    }

    static func fetch(username: String) async -> [InferredPlace] {
        do { return try await fetchSnapshot(username: username) }
        catch { return [] }
    }

    /// A successful empty snapshot is distinct from a network/decode failure, so background sync
    /// removes trips only when Nomads actually returned an authoritative response.
    static func fetchSnapshot(username: String) async throws -> [InferredPlace] {
        let clean = username.trimmingCharacters(in: CharacterSet(charactersIn: " @"))
        guard !clean.isEmpty, let url = URL(string: "https://nomads.com/@\(clean).json") else {
            throw FetchError.invalidUser
        }
        Log.network.info("Nomads fetch: @\(clean, privacy: .public)")
        guard let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200 else {
            Log.network.error("Nomads fetch failed for @\(clean, privacy: .public)")
            throw FetchError.unavailable
        }
        do { return try parse(data) }
        catch {
            Log.network.error("Nomads response decode failed for @\(clean, privacy: .public)")
            throw FetchError.unavailable
        }
    }

    /// Decode the nomads.com JSON payload into inferred places. Split out from `fetch` so the
    /// benchmark suite can exercise the decode + mapping offline (no network round trip).
    nonisolated static func parse(_ data: Data) throws -> [InferredPlace] {
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        let places: [InferredPlace] = (decoded.trips ?? []).compactMap { t in
            guard let cc = t.country_code, cc.count == 2 else { return nil }
            let start = t.epoch_start.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
            let end = t.epoch_end.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
            let hasPlace = !(t.place ?? "").isEmpty
            return place(hasPlace ? t.place! : (t.country ?? cc),
                         kind: hasPlace ? .city : .country, iso: cc.uppercased(),
                         lat: t.latitude ?? 0, lon: t.longitude ?? 0, start: start, end: end,
                         days: presenceDays(from: start, to: end))
        }
        Log.imports.info("Nomads: parsed \(places.count) places")
        return places
    }
}

// MARK: - Skratch (share.skratch.world) — shared map JSON

nonisolated enum SkratchParser {
    /// Countries (ISO2) the shared map marks, per lens. Cities/regions use Skratch-internal ids
    /// we can't resolve, so v1 imports countries (the reliable, complete signal).
    struct Result { let name: String; let visited: [String]; let next: [String]; let lived: [String] }

    private struct Response: Decodable {
        let name: String?
        let visited: Lens?
        let wantTo: Lens?
        let wil: Lens?      // Skratch's "lived"
    }
    private struct Lens: Decodable { let territory: [String]? }   // ISO3 country codes

    /// Pull the share code from a pasted link like https://share.skratch.world/EXAMPLE123/ (or
    /// .../visited or .../want-to-visit), or accept a bare code.
    static func code(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let comps = URLComponents(string: trimmed.hasPrefix("http") ? trimmed : "https://\(trimmed)"),
           comps.host?.contains("skratch") == true,
           let first = comps.path.split(separator: "/").first.map(String.init), !first.isEmpty {
            return first
        }
        // Bare code fallback.
        return trimmed.range(of: "^[A-Za-z0-9]{6,}$", options: .regularExpression) != nil ? trimmed : nil
    }

    static func fetch(_ raw: String) async -> Result? {
        guard let code = code(from: raw),
              let url = URL(string: "https://api2.skratch.world/share-api/user/\(code)") else {
            Log.imports.error("Skratch: couldn't parse a share code from the pasted link")
            return nil
        }
        Log.network.info("Skratch fetch: code=\(code, privacy: .public)")
        guard let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let r = try? parse(data) else {
            Log.network.error("Skratch fetch failed for code \(code, privacy: .public)")
            return nil
        }
        return r
    }

    /// Decode the Skratch shared-map JSON payload into per-lens ISO2 country lists. Split out from
    /// `fetch` so the benchmark suite can exercise the decode + mapping offline (no network round trip).
    nonisolated static func parse(_ data: Data) throws -> Result {
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        func iso2s(_ lens: Lens?) -> [String] {
            (lens?.territory ?? []).compactMap { CountryCodes.iso2(fromISO3: $0) }
        }
        let r = Result(name: decoded.name ?? "Skratch", visited: iso2s(decoded.visited),
                       next: iso2s(decoded.wantTo), lived: iso2s(decoded.wil))
        Log.imports.info("Skratch: visited=\(r.visited.count) next=\(r.next.count) lived=\(r.lived.count)")
        return r
    }
}

// MARK: - FlightRadar24 / my.flightradar24 — flight diary CSV (airports → countries)

nonisolated enum FlightRadar24Parser {
    @MainActor
    static func parse(_ url: URL) -> [InferredPlace] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            Log.imports.error("FlightRadar24: couldn't read file")
            return []
        }
        let lines = text.components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        // The export has a blank first line; find the real header row.
        guard let headerIdx = lines.firstIndex(where: { $0.contains("From") && $0.contains("To") }) else {
            Log.imports.error("FlightRadar24: no header row with From/To")
            return []
        }
        let header = CSV.fields(lines[headerIdx])
        func idx(_ name: String) -> Int? { header.firstIndex(of: name) }
        guard let fromI = idx("From"), let toI = idx("To") else { return [] }
        let dateI = idx("Date")
        let gaz = GazetteerService.shared
        let ymd = DateFormatter(); ymd.dateFormat = "yyyy-MM-dd"; ymd.timeZone = .gmt

        var out: [InferredPlace] = []
        for line in lines[(headerIdx + 1)...] {
            let f = CSV.fields(line)
            guard f.count > max(fromI, toI) else { continue }
            var date: Date?
            if let dateI, f.count > dateI {
                date = ymd.date(from: f[dateI].trimmingCharacters(in: .whitespaces))
            }
            for field in [f[fromI], f[toI]] {
                guard let iata = extractIATA(field), let ap = gaz.airport(iata: iata) else { continue }
                out.append(place(ap.name, kind: .airport, iso: ap.countryISO2,
                                 lat: ap.latitude ?? 0, lon: ap.longitude ?? 0, start: date, end: date,
                                 gazetteerID: ap.rawID))
            }
        }
        Log.imports.info("FlightRadar24: parsed \(out.count) airport visits from \(lines.count - headerIdx - 1) flights")
        return out
    }

    /// Pull the IATA code out of "City / Airport (IATA/ICAO)".
    static func extractIATA(_ s: String) -> String? {
        guard let open = s.lastIndex(of: "(") else { return nil }
        let after = s[s.index(after: open)...]
        guard let slash = after.firstIndex(of: "/") else { return nil }
        let code = after[..<slash].trimmingCharacters(in: .whitespaces)
        return code.count == 3 ? code.uppercased() : nil
    }
}

// MARK: - Tripsy — .zip → Core Data SQLite (ZGEOCODEDLOCATION)

nonisolated enum TripsyParser {
    static func parse(_ zipURL: URL) -> [InferredPlace] {
        guard let zip = try? Data(contentsOf: zipURL),
              let sqlite = ZipReader.extract(named: "Tripsy.sqlite", from: zip) else { return [] }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("tripsy-\(UUID().uuidString).sqlite")
        guard (try? sqlite.write(to: tmp)) != nil,
              let db = SQLiteDatabase(path: tmp.path, readonly: false) else { return [] }
        defer { try? FileManager.default.removeItem(at: tmp) }

        let rows = db.query("""
            SELECT ZCOUNTRYCODE, ZCOUNTRYNAME, ZCITYNAME, ZLATITUDE, ZLONGITUDE
            FROM ZGEOCODEDLOCATION WHERE ZCOUNTRYCODE IS NOT NULL
        """) { r in
            (iso: r.text(0) ?? "", name: r.text(1) ?? "", city: r.text(2) ?? "",
             lat: r.double(3) ?? 0, lon: r.double(4) ?? 0)
        }

        var out: [InferredPlace] = []
        var seen = Set<String>()
        for row in rows where row.iso.count == 2 {
            let key = "\(row.iso):\(row.city)"
            if seen.contains(key) { continue }
            seen.insert(key)
            let kind: PlaceKind = row.city.isEmpty ? .country : .city
            out.append(place(row.city.isEmpty ? row.name : row.city, kind: kind,
                             iso: row.iso.uppercased(), lat: row.lat, lon: row.lon))
        }
        Log.imports.info("Tripsy: \(rows.count) rows → \(out.count) places")
        return out
    }
}

// MARK: - Polarsteps — .zip of trip/*/trip.json (each with all_steps[].location)

nonisolated enum PolarstepsParser {
    private struct Trip: Decodable {
        let all_steps: [Step]?
        struct Step: Decodable {
            let start_time: Double?
            let location: Loc?
        }
        struct Loc: Decodable {
            let name: String?
            let detail: String?
            let country_code: String?
            let lat: Double?
            let lon: Double?
        }
    }

    static func parse(_ zipURL: URL) -> [InferredPlace] {
        // Memory-map: a real export bundles photos and can be large.
        guard let zip = try? Data(contentsOf: zipURL, options: .mappedIfSafe) else { return [] }
        // Parse the archive's central directory ONCE; per-trip extraction reuses the index
        // (re-scanning it per trip.json made multi-trip exports quadratic).
        let index = ZipReader.index(of: zip)
        let names = index.names.filter { $0 == "trip.json" || $0.hasSuffix("/trip.json") }
        var out: [InferredPlace] = []
        var seen = Set<String>()
        for name in names {
            guard let data = ZipReader.extract(named: name, from: zip, index: index),
                  let trip = try? JSONDecoder().decode(Trip.self, from: data) else { continue }
            for step in trip.all_steps ?? [] {
                guard let loc = step.location, let iso = loc.country_code, iso.count == 2,
                      let lat = loc.lat, let lon = loc.lon else { continue }
                let cityName = (loc.name?.isEmpty == false ? loc.name : loc.detail) ?? ""
                let key = "\(iso):\(cityName):\(Int(lat * 10)):\(Int(lon * 10))"
                if seen.contains(key) { continue }
                seen.insert(key)
                let date = step.start_time.map { Date(timeIntervalSince1970: $0) }
                let kind: PlaceKind = cityName.isEmpty ? .country : .city
                out.append(place(cityName.isEmpty ? (loc.detail ?? "Trip") : cityName,
                                 kind: kind, iso: iso.uppercased(), lat: lat, lon: lon, start: date, end: date))
            }
        }
        Log.imports.info("Polarsteps: \(names.count) trips → \(out.count) places")
        return out
    }
}
