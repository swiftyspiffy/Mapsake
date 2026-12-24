import Foundation

/// Read only itinerary fields. Never use account, traveler, email, confirmation or payment data.
/// TripIt dates describe local calendar days, even for flights crossing the date line.
nonisolated enum TripItParser {
    private typealias Row = [String: Any]
    static let maxBytes = 64 * 1024 * 1024

    struct Location: Sendable {
        var airport: String?
        var city: String?
        var region: String?
        var country: String?
        var latitude: Double?
        var longitude: Double?
        var isEmpty: Bool { airport == nil && city == nil && country == nil && latitude == nil }
    }

    struct Stop: Sendable {
        let location: Location
        let start: Date
        let end: Date
        let detail: String?
        var transport = false
        var lodging = false
        var minute: Int?
    }

    struct Journey: Sendable {
        let key: String?
        let title: String
        let start: Date
        let end: Date
        let stops: [Stop]
    }

    struct Export: Sendable {
        var journeys: [Journey] = []
        var skipped = 0
    }

    static func looksLikeExport(_ data: Data) -> Bool {
        guard data.count <= maxBytes, data.first(where: { ![9, 10, 13, 32, 0xef, 0xbb, 0xbf].contains($0) }) == 123
        else { return false }
        return data.range(of: Data("\"Trips\"".utf8)) != nil &&
            (data.range(of: Data("\"TripData\"".utf8)) != nil || data.range(of: Data("\"Objects\"".utf8)) != nil)
    }

    static func parse(_ data: Data) -> Export? {
        guard looksLikeExport(data), let root = (try? JSONSerialization.jsonObject(with: data)) as? Row,
              root["marks"] == nil, let trips = root["Trips"] as? [Any], trips.count <= 50_000 else { return nil }
        var result = Export()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        var remaining = 100_000
        var recognized = false
        for value in trips {
            guard !Task.isCancelled else { return nil }
            guard let trip = value as? Row, trip["TripData"] is Row || trip["Objects"] is [Any] else {
                result.skipped += 1
                continue
            }
            recognized = true
            let info = trip["TripData"] as? Row ?? [:]
            guard !excluded(info), !excluded(trip) else { result.skipped += 1; continue }
            let first = date(info["start_date"], calendar)
            let last = date(info["end_date"], calendar)
            let primary = text(info, "primary_location")
            var stops: [Stop] = []
            let destination = location(info["PrimaryLocationAddress"] as? Row ?? [:], name: primary)
            if !destination.isEmpty, let start = first ?? last {
                stops.append(Stop(location: destination, start: start, end: max(start, last ?? start), detail: nil))
            }
            for object in rows(trip["Objects"]) {
                guard !excluded(object) else { result.skipped += 1; continue }
                let parts = rows(object["Segment"])
                for item in parts.isEmpty ? [object] : parts {
                    remaining -= 1
                    guard remaining >= 0, !Task.isCancelled else { return nil }
                    guard !excluded(item) else { result.skipped += 1; continue }
                    let start = date(item["StartDateTime"] ?? item["start_date"], calendar)
                        ?? date(object["StartDateTime"], calendar)
                    let end = date(item["EndDateTime"] ?? item["end_date"], calendar)
                        ?? date(object["EndDateTime"], calendar)
                    guard let day = start ?? end ?? first ?? last else { result.skipped += 1; continue }
                    let departure = minute(item["StartDateTime"])
                    let arrival = minute(item["EndDateTime"])
                    let from = endpoint(item, start: true)
                    let to = endpoint(item, start: false)
                    let name = text(item, "display_name", "supplier_name") ?? text(object, "display_name", "supplier_name")
                    if !from.isEmpty || !to.isEmpty {
                        let airline = text(item, "marketing_airline_code", "operating_airline_code", "marketing_airline")
                        let flight = text(item, "marketing_flight_number", "operating_flight_number")
                        let number = [airline, flight].compactMap { $0 }.joined(separator: " ")
                        let route = [from.airport ?? from.city, to.airport ?? to.city].compactMap { $0 }.joined(separator: " → ")
                        let label = [number.isEmpty ? name : number, route].compactMap { $0 }.filter { !$0.isEmpty }
                            .joined(separator: " · ")
                        if !from.isEmpty { stops.append(Stop(location: from, start: day, end: day, detail: label, transport: true, minute: departure)) }
                        if !to.isEmpty { stops.append(Stop(location: to, start: end ?? day, end: end ?? day, detail: label, transport: true, minute: arrival)) }
                    } else {
                        let address = location(item["Address"] as? Row ?? item, name: text(item, "location_name"))
                        // A dated lodging without an address can appear in the itinerary, never as a guessed pin.
                        guard !address.isEmpty || name != nil else { result.skipped += 1; continue }
                        let type = text(item, "type", "object_type")?.lowercased()
                        let lodging = item["room_type"] != nil || type == "lodging" || type == "hotel"
                            || name?.localizedCaseInsensitiveContains("hotel") == true
                        stops.append(Stop(location: address, start: day, end: max(day, end ?? day), detail: name,
                                          lodging: lodging, minute: departure))
                    }
                }
            }
            guard let start = stops.map(\.start).min(), let end = stops.map(\.end).max() else {
                result.skipped += 1
                continue
            }
            result.journeys.append(Journey(key: text(info, "id"), title: text(info, "display_name", "displayName") ?? primary ?? "",
                                            start: min(first ?? start, start), end: max(last ?? end, end), stops: stops))
        }
        return recognized ? result : nil
    }

    private static func rows(_ value: Any?) -> [Row] {
        if let row = value as? Row { return [row] }
        return (value as? [Any] ?? []).compactMap { $0 as? Row }
    }

    private static func text(_ row: Row, _ keys: String...) -> String? {
        for key in keys {
            guard let raw = (row[key] as? String) ?? (row[key] as? NSNumber)?.stringValue else { continue }
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, value.utf8.count <= 512 else { continue }
            // Some exports contain UTF-8 that has already been interpreted as Latin-1.
            if (value.contains("Ã") || value.contains("Â")), let bytes = value.data(using: .isoLatin1),
               let repaired = String(data: bytes, encoding: .utf8) { return repaired }
            return value
        }
        return nil
    }

    private static func excluded(_ row: Row) -> Bool {
        for key in ["is_hidden", "is_deleted", "is_canceled", "is_cancelled"] {
            if let value = text(row, key), ["1", "true", "yes"].contains(value.lowercased()) { return true }
        }
        return ["cancelled", "canceled", "deleted", "void"].contains((text(row, "status", "booking_status") ?? "").lowercased())
    }

    private static func minute(_ raw: Any?) -> Int? {
        guard let value = (raw as? Row)?["time"] as? String else { return nil }
        let parts = value.split(separator: ":")
        guard parts.count >= 2, let h = Int(parts[0]), let m = Int(parts[1]),
              (0..<24).contains(h), (0..<60).contains(m) else { return nil }
        return h * 60 + m
    }

    private static func date(_ raw: Any?, _ calendar: Calendar) -> Date? {
        guard let string = (raw as? String) ?? (raw as? Row)?["date"] as? String,
              string.count == 10 || string.dropFirst(10).first == "T" else { return nil }
        let parts = string.prefix(10).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map(\.count) == [4, 2, 2], let year = Int(parts[0]), (1900...2200).contains(year),
              let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        let components = DateComponents(year: year, month: month, day: day)
        guard components.isValidDate(in: calendar) else { return nil }
        return calendar.date(from: components)
    }

    private static func endpoint(_ row: Row, start: Bool) -> Location {
        let prefix = start ? "start" : "end"
        let address = (row[start ? "StartAddress" : "EndAddress"] ?? row[start ? "StartLocationAddress" : "EndLocationAddress"]
                       ?? row[start ? "PickupAddress" : "DropoffAddress"] ?? row[start ? "PickUpAddress" : "DropOffAddress"]) as? Row ?? [:]
        var result = location(address, name: text(row, prefix + "_city_name", prefix + "_city", prefix + "_location_name"))
        result.airport = text(row, prefix + "_airport_code")?.uppercased()
        result.country = result.country ?? text(row, prefix + "_country_code", prefix + "_country")
        return result
    }

    private static func location(_ address: Row, name: String?) -> Location {
        let fields = name?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? []
        var result = Location(city: text(address, "city", "city_name") ?? fields.first,
                              region: text(address, "state", "region", "state_code"),
                              country: text(address, "country", "country_code") ?? (fields.count > 1 ? fields.last : nil))
        if let a = text(address, "latitude", "lat"), let b = text(address, "longitude", "lng", "lon"),
           let lat = Double(a), let lon = Double(b), (-90...90).contains(lat), (-180...180).contains(lon),
           lat != 0 || lon != 0 {
            result.latitude = lat
            result.longitude = lon
        }
        return result
    }
}
