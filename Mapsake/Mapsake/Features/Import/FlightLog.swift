import Foundation
import SwiftData

/// A stop belongs to a pair of legs, never to an airport for all time.
struct FlightLog {
    static let setting = "imports.reviewConnections"
    static var enabled: Bool { UserDefaults.standard.object(forKey: setting) as? Bool ?? true }

    struct Leg: Codable, Hashable {
        let from: String
        let to: String
        let number: String
        let dateKey: String
        let departure: Date?
        let arrival: Date?
        let departureTime: String
        let arrivalTime: String

        var key: String {
            [from, to, number, dateKey, departureTime]
                .joined(separator: "|")
        }
    }

    enum Choice: String, Codable, CaseIterable {
        case connection, visit, skip
        var label: String {
            switch self {
            case .connection: String(localized: "Connection")
            case .visit: String(localized: "Visit")
            case .skip: String(localized: "Skip")
            }
        }
    }

    struct Stop: Identifiable, Codable {
        let inbound: Leg
        let outbound: Leg
        var choice: Choice = .connection
        var id: String { inbound.key + ">" + outbound.key }
        var route: String { "\(inbound.from) → \(inbound.to) → \(outbound.to)" }
        var times: String? {
            guard !inbound.arrivalTime.isEmpty, !outbound.departureTime.isEmpty else { return nil }
            return "\(inbound.arrivalTime) – \(outbound.departureTime)"
        }
    }

    private(set) var legs: [Leg] = []
    var stops: [Stop] = []
    private var endpoints: [(leg: Leg, departure: Bool, place: InferredPlace)] = []

    init(_ url: URL, radar: Bool, detect: Bool = enabled) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let lines = text.components(separatedBy: .newlines)
        guard let start = lines.firstIndex(where: { $0.contains("From") && $0.contains("To") }) else { return }
        let header = CSV.fields(lines[start]).map { $0.trimmingCharacters(in: .whitespaces) }
        let ymd = DateFormatter()
        ymd.locale = Locale(identifier: "en_US_POSIX")
        ymd.calendar = Calendar(identifier: .gregorian)
        ymd.timeZone = .current
        ymd.dateFormat = "yyyy-MM-dd"
        func time(_ raw: String) -> String {
            let parts = raw.split(separator: ":")
            guard parts.count >= 2, let hour = Int(parts[0]), (0..<24).contains(hour),
                  let minute = Int(parts[1]), (0..<60).contains(minute) else { return "" }
            return String(format: "%02d:%02d", hour, minute)
        }
        var seen = Set<String>()
        for line in lines.dropFirst(start + 1) {
            let fields = CSV.fields(line)
            func field(_ name: String) -> String {
                guard let index = header.firstIndex(of: name), index < fields.count else { return "" }
                return fields[index].trimmingCharacters(in: .whitespaces)
            }
            guard !["yes", "true", "1"].contains(field("Canceled").lowercased()) else { continue }
            func code(_ name: String) -> String {
                let raw = field(name)
                return (radar ? FlightRadar24Parser.extractIATA(raw) ?? field(name == "From" ? "Dep_id" : "Arr_id") : raw).uppercased()
            }
            func timestamp(_ keys: [String]) -> (Date?, String) {
                for key in keys {
                    let raw = field(key)
                    guard !raw.isEmpty else { continue }
                    let stamp = ymd.date(from: String(raw.prefix(10)))
                    let clock = stamp == nil ? raw : String(raw.dropFirst(11))
                    let value = time(String(clock.prefix(8)))
                    if stamp != nil || !value.isEmpty { return (stamp, value) }
                }
                return (nil, "")
            }
            let (depDay, dep) = timestamp(["Gate Departure (Actual)", "Gate Departure (Scheduled)", "Departure Time", "Dep time"])
            let (arrDay, arr) = timestamp(["Gate Arrival (Actual)", "Gate Arrival (Scheduled)", "Arrival Time", "Arr time"])
            let departure = depDay ?? ymd.date(from: String(field("Date").prefix(10)))
            var arrival = arrDay ?? ymd.date(from: String(field("Arrival Date").prefix(10)))
            if arrival == nil, let departure {
                arrival = !arr.isEmpty && arr < dep
                    ? Calendar.current.date(byAdding: .day, value: 1, to: departure) : departure
            }
            let leg = Leg(from: code("From"), to: code("To"), number: field(radar ? "Flight number" : "Flight"),
                          dateKey: departure.map { ymd.string(from: $0) } ?? "",
                          departure: departure, arrival: arrival, departureTime: dep, arrivalTime: arr)
            guard seen.insert(leg.key).inserted else { continue }
            var known = 0
            for isDeparture in [true, false] {
                let iata = isDeparture ? leg.from : leg.to
                guard iata.count == 3, let airport = GazetteerService.shared.airport(iata: iata) else { continue }
                let date = isDeparture ? departure : arrival
                let place = InferredPlace(name: airport.name, subtitle: "", kind: .airport,
                    countryISO2: airport.countryISO2, lat: airport.latitude ?? 0, lon: airport.longitude ?? 0,
                    geoKey: ImportModel.geoKey(airport.latitude ?? 0, airport.longitude ?? 0),
                    photoCount: 0, firstDate: date, lastDate: date, gazetteerID: airport.rawID,
                    days: date.map { [$0] } ?? [])
                endpoints.append((leg, isDeparture, place))
                known += 1
            }
            if known == 2, leg.from != leg.to, departure != nil { legs.append(leg) }
        }
        guard detect else { return }
        // Date-only exports may be newest first. Match unambiguous onward legs in either order.
        let departures = Dictionary(grouping: legs, by: \.from)
        var candidates = [Stop]()
        for leg in legs {
            guard let arrival = leg.arrival else { continue }
            let matches = (departures[leg.to] ?? []).filter { next in
                guard let date = next.departure, date >= arrival else { return false }
                if leg.arrivalTime.isEmpty || next.departureTime.isEmpty {
                    return date == arrival && next.to != leg.from
                }
                func minutes(_ t: String) -> Int { (Int(t.prefix(2)) ?? 0) * 60 + (Int(t.suffix(2)) ?? 0) }
                let days = Calendar.current.dateComponents([.day], from: arrival, to: date).day ?? 0
                let gap = days * 1440 + minutes(next.departureTime) - minutes(leg.arrivalTime)
                return (0...720).contains(gap)
            }
            if matches.count == 1 { candidates.append(Stop(inbound: leg, outbound: matches[0])) }
        }
        let counts = Dictionary(grouping: candidates, by: \.outbound)
        let unique = candidates.filter { counts[$0.outbound]?.count == 1 }
        // A day-only loop has no identifiable origin. Do not turn every airport into a transfer.
        let onward = Dictionary(uniqueKeysWithValues: unique.map { ($0.inbound, $0) })
        let continuations = Set(unique.map(\.outbound))
        var chains: [Stop] = []
        for first in unique where !continuations.contains(first.inbound) {
            var stop: Stop? = first
            while let current = stop {
                chains.append(current)
                stop = onward[current.outbound]
            }
        }
        stops = chains.sorted {
            ($0.inbound.arrival ?? .distantPast) < ($1.inbound.arrival ?? .distantPast)
        }
    }

    var places: [InferredPlace] {
        let arrivals = Dictionary(uniqueKeysWithValues: stops.map { ($0.inbound, $0.choice) })
        let departures = Dictionary(uniqueKeysWithValues: stops.map { ($0.outbound, $0.choice) })
        return endpoints.compactMap { endpoint in
            let choice = endpoint.departure ? departures[endpoint.leg] : arrivals[endpoint.leg]
            guard choice != .skip else { return nil }
            var place = endpoint.place
            place.airportOnly = choice == .connection
            return place
        }
    }

    // Save only reviewed pairs, in the same transaction as the import. Reuse the private
    // configuration store so a repeat import can restore the decision on another device.
    private func records(in context: ModelContext) throws -> [String: SyncedConfigurationRecord] {
        try TravelPersonalization.winners(context.fetch(FetchDescriptor<SyncedConfigurationRecord>(
            predicate: #Predicate { $0.key.starts(with: "personal.flightStop.") })))
    }

    mutating func restore(in context: ModelContext) throws {
        let records = try records(in: context)
        for i in stops.indices {
            if let prior = TravelPersonalization.decode(Stop.self, record: records["personal.flightStop." + stops[i].id]) {
                stops[i].choice = prior.choice
            }
        }
    }

    func stage(in context: ModelContext) throws {
        guard !stops.isEmpty else { return }
        let records = try records(in: context)
        for stop in stops {
            let key = "personal.flightStop." + stop.id
            let data = try JSONEncoder().encode(stop)
            if let record = records[key] {
                record.payload = data
                record.isDeleted = false
                record.updatedAt = .now
            } else {
                context.insert(SyncedConfigurationRecord(key: key, payload: data))
            }
        }
    }
}
