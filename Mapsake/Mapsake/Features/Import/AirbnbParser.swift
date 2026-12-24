import Foundation
import OSLog

/// Reading an export is always local. Keep only the data needed for the location choice,
/// discarding the archive, guest details and unassociated searches before asking for consent.
nonisolated enum AirbnbParser {
    struct Location: Sendable {
        let latitude: Double
        let longitude: Double
        let city: String
        let country: String

        init?(_ lat: Double?, _ lon: Double?, city: String = "", country: String = "") {
            guard let lat, let lon, (-90...90).contains(lat), (-180...180).contains(lon),
                  lat != 0 || lon != 0 else { return nil }
            latitude = lat
            longitude = lon
            self.city = city
            self.country = country
        }

        // The export can repeat a search at slightly different map centers.
        var key: String { "\(city)|\(country)|\(Int(latitude * 100))|\(Int(longitude * 100))" }
    }

    struct Stay: Sendable {
        let listingID: String?
        let start: Date
        let nights: Int
        let search: Location?

        var checkout: Date { Calendar.current.date(byAdding: .day, value: nights, to: start) ?? start }
    }

    struct Archive: Sendable {
        let stays: [Stay]
        let searchHistoryTruncated: Bool
        var searchMatchCount: Int { stays.filter { $0.search != nil }.count }
        var listingIDs: [String] { Array(Set(stays.compactMap(\.listingID))).sorted() }

        /// Listing coordinates take priority. Missing and unavailable listings can still
        /// use the same on-device match as the offline path.
        func places(listings: [String: Location] = [:], manual: [Int: GazetteerPlace] = [:]) -> [InferredPlace] {
            var seen = Set<String>()
            return stays.indices.compactMap { index in
                let stay = stays[index]
                let point = stay.listingID.flatMap { listings[$0] } ?? stay.search
                // Index by reservation since a guest can return to the same listing.
                let choice = point == nil ? manual[index] : nil
                guard let key = point?.key ?? choice?.rawID,
                      seen.insert("\(key)|\(stay.start.timeIntervalSince1970)").inserted else { return nil }
                let lat = point?.latitude ?? choice?.latitude ?? 0
                let lon = point?.longitude ?? choice?.longitude ?? 0
                let city = point?.city ?? ""
                let country = point?.country ?? ""
                let lastNight = Calendar.current.date(byAdding: .day, value: stay.nights - 1, to: stay.start)
                // Empty city names for listings tell ImportEngine to use the offline gazetteer.
                return InferredPlace(name: choice?.name ?? (city.isEmpty ? country : city), subtitle: "",
                                     kind: choice?.kind ?? (city.isEmpty && !country.isEmpty ? .country : .city),
                                     countryISO2: choice?.countryISO2, lat: lat, lon: lon,
                                     geoKey: ImportModel.geoKey(lat, lon), photoCount: 1,
                                     firstDate: stay.start, lastDate: stay.checkout, gazetteerID: choice?.rawID,
                                     days: presenceDays(from: stay.start, to: lastNight))
            }
        }
    }

    /// Keep the lookup results while the guest fills in any gaps. Review never repeats the lookup.
    struct Matches: Sendable {
        let archive: Archive
        let listings: [String: Location]
        let method: AirbnbListingLookup.Method
        let missing: [Int]
        let online: Int
        var offline: Int { archive.stays.count - online - missing.count }

        init(_ archive: Archive, listings: [String: Location], method: AirbnbListingLookup.Method) {
            self.archive = archive
            self.listings = listings
            self.method = method
            online = archive.stays.filter { $0.listingID.flatMap { listings[$0] } != nil }.count
            missing = archive.stays.indices.filter { index in
                let stay = archive.stays[index]
                return stay.search == nil && stay.listingID.flatMap { listings[$0] } == nil
            }.sorted { archive.stays[$0].start < archive.stays[$1].start }
        }
    }

    /// Headless imports never have permission to contact Airbnb.
    static func parse(_ zipURL: URL) -> [InferredPlace] {
        read(zipURL)?.places() ?? []
    }

    private enum DocumentFormat: String, CaseIterable { case json, html }
    private enum Document: String {
        case reservations
        case searchHistory = "search_history"
    }

    static func read(_ zipURL: URL) -> Archive? {
        guard zipURL.isFileURL, let zip = try? Data(contentsOf: zipURL, options: .mappedIfSafe) else { return nil }
        let index = ZipReader.index(of: zip)
        let names = index.names.filter { !$0.hasPrefix("__MACOSX/") }.sorted()
        let limit = 25_000_000  // Per document, not the ZIP containing unrelated media.
        for format in DocumentFormat.allCases {
            let filename = Document.reservations.rawValue + "." + format.rawValue
            guard let name = names.first(where: { $0 == filename || $0.hasSuffix("/" + filename) }),
                  let data = ZipReader.extract(named: name, from: zip, index: index, limit: limit),
                  let bookings = rows(data, for: .reservations, format: format) else { continue }
            let searchName = Document.searchHistory.rawValue + "." + format.rawValue
            let sibling = String(name.dropLast(filename.count)) + searchName
            let candidates = names.filter { $0 == searchName || $0.hasSuffix("/" + searchName) }
            let searchPath = candidates.count == 1 ? candidates[0] : sibling
            let searches = ZipReader.extract(named: searchPath, from: zip, index: index, limit: limit)
                .flatMap { rows($0, for: .searchHistory, format: format) } ?? []
            return prepare(bookings: bookings, searches: searches)
        }
        if let name = names.first(where: { $0 == "user_data.xlsx" || $0.hasSuffix("/user_data.xlsx") }),
           let workbook = ZipReader.extract(named: name, from: zip, index: index, limit: limit),
           let archive = excelArchive(workbook, limit: limit) {
            return archive
        }
        Log.imports.error("Airbnb: missing or unreadable reservations")
        return nil
    }

    private typealias Row = [String: String]

    /// Decode each format into the same fields before matching stays or asking for consent.
    private static func rows(_ data: Data, for document: Document, format: DocumentFormat) -> [Row]? {
        switch format {
        case .json:
            return jsonRows(data, key: document == .reservations ? "reservations" : "servicedata")
        case .html:
            let headers: Set<String> = document == .reservations ? ["start date", "nights", "status"] : ["check in date"]
            guard let grid = try? ImportTemplateEngine.htmlRows(data, requiring: headers) else { return nil }
            return tableRows(grid)
        }
    }

    private static func tableRows(_ grid: [[String]]) -> [Row]? {
        guard let headers = grid.first else { return nil }
        let keys = headers.map { $0.lowercased().replacingOccurrences(of: " ", with: "") }
        return grid.dropFirst().compactMap { cells in
            guard cells.count == keys.count else { return nil }
            return Dictionary(zip(keys, cells), uniquingKeysWith: { first, _ in first })
        }
    }

    private static func jsonRows(_ data: Data, key: String) -> [Row]? {
        guard let groups = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              groups.contains(where: { $0[key] is [Any] }) else { return nil }
        return groups.flatMap { $0[key] as? [Any] ?? [] }.compactMap { raw in
            guard let row = raw as? [String: Any] else { return nil }
            return fields(row)
        }
    }

    private static func fields(_ row: [String: Any]) -> Row {
        var output: Row = [:]
        for (field, value) in row {
            output[field.lowercased()] = (value as? String) ?? (value as? NSNumber)?.stringValue
        }
        return output
    }

    /// Airbnb puts all categories in one workbook. Read only the two named worksheets.
    private static func excelArchive(_ workbook: Data, limit: Int) -> Archive? {
        let index = ZipReader.index(of: workbook)
        func read(_ name: String) -> Data? {
            ZipReader.extract(named: name, from: workbook, index: index, limit: limit)
        }
        guard let manifest = read("xl/workbook.xml"),
              let relationships = read("xl/_rels/workbook.xml.rels") else { return nil }
        let paths = ImportTemplateXLSXParser.sheetPaths(workbook: manifest, relationships: relationships)
        let shared = read("xl/sharedStrings.xml").map(ImportTemplateXLSXParser.sharedStrings) ?? []
        func sheet(_ name: String) -> [[String]] {
            guard let path = paths[name], let data = read(path) else { return [] }
            return ImportTemplateXLSXParser.rows(data, shared: shared, columnLimit: 2)
        }

        // Column A identifies a field and its reservation. Indices may be sparse and
        // rows belonging to other collections can be interleaved.
        var bookings: [Int: Row] = [:]
        let path = #/reservations\[([0-9]+)\]\.(status|startDate|nights|hostingUrl)/#
        for row in sheet("Reservations") where row.count == 2 {
            guard let match = row[0].wholeMatch(of: path), let id = Int(match.1) else { continue }
            bookings[id, default: [:]][match.2.lowercased()] = row[1]
        }
        guard !bookings.isEmpty else { return nil }
        let history = sheet("Search History").first?.first ?? ""
        let truncated = history.hasSuffix("...")
        return prepare(bookings: bookings.keys.sorted().compactMap { bookings[$0] },
                       searches: excelSearches(history, truncated: truncated), searchHistoryTruncated: truncated)
    }

    private static func excelSearches(_ cell: String, truncated: Bool) -> [Row] {
        // Search History!A1 is a JSON document. Airbnb may end it with "..." at Excel's
        // cell limit. Keep only complete records and validate the resulting JSON.
        var json = cell
        if truncated {
            guard let last = cell.range(of: "}},", options: .backwards) else { return [] }
            json = String(cell[..<last.upperBound].dropLast()) + "]}}"
        }
        guard !json.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let service = object["servicedata"] as? [String: Any],
              let rows = service["value"] as? [[String: Any]] else { return [] }
        return rows.map { row in
            fields(row.compactMapValues { ($0 as? [String: Any])?["value"] })
        }
    }

    static func listingID(from value: String?) -> String? {
        guard let value, let url = URL(string: value), url.scheme == "https",
              let host = url.host?.lowercased(), host == "www.airbnb.com" || host == "airbnb.com",
              url.user == nil, url.password == nil, url.port == nil,
              url.pathComponents.count == 3, url.pathComponents[1] == "rooms",
              let id = url.pathComponents.last, AirbnbListingLookup.validID(id) else { return nil }
        return id
    }

    private static func prepare(bookings: [Row], searches: [Row], searchHistoryTruncated: Bool = false) -> Archive {
        var byPair: [String: Location] = [:]
        var byDate: [String: [Location]] = [:]
        for row in searches {
            let city = row["city"] ?? "", country = row["country"] ?? ""
            guard !city.isEmpty || !country.isEmpty, let date = row["checkindate"], !date.isEmpty,
                  let point = Location(row["searchlocationlatitude"].flatMap(Double.init),
                                       row["searchlocationlongitude"].flatMap(Double.init),
                                       city: city, country: country) else { continue }
            if let nights = row["numberofnights"].flatMap(Int.init) { byPair["\(date)|\(nights)"] = point }
            byDate[date, default: []].append(point)
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let stays = bookings.compactMap { row -> Stay? in
            guard row["status"]?.lowercased() == "accepted",
                  let date = row["startdate"], let start = formatter.date(from: date),
                  formatter.string(from: start) == date,
                  let nights = row["nights"].flatMap(Int.init), nights > 0,
                  Calendar.current.date(byAdding: .day, value: nights, to: start) != nil else { return nil }
            var point = byPair["\(date)|\(nights)"]
            if point == nil, let sameDay = byDate[date], Set(sameDay.map(\.key)).count == 1 {
                point = sameDay.first
            }
            return Stay(listingID: listingID(from: row["hostingurl"]), start: start, nights: nights, search: point)
        }
        Log.imports.info("Airbnb: \(stays.count) valid stays from \(bookings.count) reservations")
        return Archive(stays: stays, searchHistoryTruncated: searchHistoryTruncated)
    }
}
