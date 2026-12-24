//
//  NextDestinationWidgetProjection.swift
//  Mapsake
//
//  Bounded, read-only projection for the Next Destination widget. It combines existing Next
//  marks by country and copies only display facts into the App Group snapshot. It never writes
//  to SwiftData or changes the user's marks.
//

import Foundation

struct WidgetNextDestination: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let countryISO2: String
    let countryName: String
    let startDate: Date?
    let endDate: Date?
    let population: Int?
    let areaSquareKilometers: Double?
    let capital: String?
    let capitalTimeZoneIdentifier: String?
    let capitalAirportCode: String?
    let capitalAirportName: String?
    let currency: String?
    let languages: String?
    let callingCode: String?
    let internetDomain: String?
    let drivingSide: String?
    let emergencyNumbers: String?
    let electricity: String?
    let plugTypes: String?
}

enum NextDestinationWidgetProjection {
    static let maximumDestinations = 64
    static let rotationInterval: TimeInterval = 4 * 3_600

    /// One row per country represented by a Next mark. Country, region, city, airport, and custom
    /// marks all participate through their existing country code. The projection is deliberately
    /// value-only so widget rendering cannot feed any changes back into the user's atlas.
    static func destinations(
        from marks: [PlaceMark],
        referenceDate: Date = .now,
        locale: Locale = .autoupdatingCurrent
    ) -> [WidgetNextDestination] {
        var grouped: [String: [PlaceMark]] = [:]
        for mark in marks where mark.status == .next {
            guard let code = countryCode(for: mark) else { continue }
            grouped[code, default: []].append(mark)
        }

        return grouped.compactMap { code, countryMarks in
            destination(
                countryISO2: code, marks: countryMarks,
                referenceDate: referenceDate, locale: locale)
        }
        .sorted(by: destinationOrder(referenceDate: referenceDate))
        .prefix(maximumDestinations)
        .map { $0 }
    }

    /// The index advances automatically every four hours. A user arrow changes the persisted
    /// offset, while modulo arithmetic makes deletions and old offsets safe.
    static func index(count: Int, at date: Date, manualOffset: Int = 0) -> Int? {
        guard count > 0 else { return nil }
        let slot = Int(floor(date.timeIntervalSince1970 / rotationInterval))
        let value = (slot + manualOffset) % count
        return value >= 0 ? value : value + count
    }

    private static func countryCode(for mark: PlaceMark) -> String? {
        let candidate: String?
        if let countryISO2 = mark.countryISO2, !countryISO2.isEmpty {
            candidate = countryISO2
        } else if mark.kind == .country {
            candidate = mark.gazetteerID
        } else {
            candidate = nil
        }
        guard let candidate else { return nil }
        let code = normalizedISO2(candidate)
        return code.count == 2 ? code : nil
    }

    private static func destination(
        countryISO2: String,
        marks: [PlaceMark],
        referenceDate: Date,
        locale: Locale
    ) -> WidgetNextDestination? {
        guard let facts = GazetteerService.shared.countryTravelFacts(iso2: countryISO2) else {
            return nil
        }
        let datedMark = representativeDatedMark(in: marks, referenceDate: referenceDate)
        let capitalClock = facts.capital.flatMap {
            GazetteerService.shared.capitalClockCity(countryISO2: countryISO2, capital: $0)
        }
        let airport = capitalClock.flatMap { clock -> GazetteerPlace? in
            guard let latitude = clock.place.latitude, let longitude = clock.place.longitude else {
                return nil
            }
            return GazetteerService.shared.capitalAreaAirport(
                countryISO2: countryISO2, capitalCoordinate: (latitude, longitude))
        }
        let countryName = locale.localizedString(forRegionCode: countryISO2)
            ?? GazetteerService.shared.countryName(forISO2: countryISO2)
            ?? countryISO2

        return WidgetNextDestination(
            id: countryISO2,
            countryISO2: countryISO2,
            countryName: countryName,
            startDate: datedMark?.startDate,
            endDate: datedMark?.endDate,
            population: facts.population,
            areaSquareKilometers: facts.areaSquareKilometers,
            capital: facts.capital,
            capitalTimeZoneIdentifier: capitalClock?.timeZoneIdentifier,
            capitalAirportCode: airport?.rawID,
            capitalAirportName: airport?.name,
            currency: currencyText(facts),
            languages: languageText(facts.languageCodes, locale: locale),
            callingCode: callingCode(facts.callingCode),
            internetDomain: facts.internetDomain,
            drivingSide: facts.drivingSide,
            emergencyNumbers: joinedEmergencyNumbers(facts.emergencyNumbers),
            electricity: electricityText(voltages: facts.voltages,
                                         frequencies: facts.frequencies),
            plugTypes: nonempty(facts.plugTypes.map(\.rawValue).joined(separator: ", "))
        )
    }

    private static func representativeDatedMark(
        in marks: [PlaceMark], referenceDate: Date
    ) -> PlaceMark? {
        let dated = marks.filter { $0.startDate != nil || $0.endDate != nil }
        guard !dated.isEmpty else { return nil }
        let directCountry = dated.filter { $0.kind == .country }
        let candidates = directCountry.isEmpty ? dated : directCountry
        return candidates.sorted {
            let lhsDate = $0.startDate ?? $0.endDate ?? .distantFuture
            let rhsDate = $1.startDate ?? $1.endDate ?? .distantFuture
            let lhsFuture = ($0.endDate ?? lhsDate) >= referenceDate
            let rhsFuture = ($1.endDate ?? rhsDate) >= referenceDate
            if lhsFuture != rhsFuture { return lhsFuture }
            if lhsFuture, lhsDate != rhsDate { return lhsDate < rhsDate }
            if !lhsFuture, lhsDate != rhsDate { return lhsDate > rhsDate }
            return $0.id.uuidString < $1.id.uuidString
        }.first
    }

    private static func destinationOrder(referenceDate: Date)
        -> (WidgetNextDestination, WidgetNextDestination) -> Bool {
        { lhs, rhs in
            let lhsDate = lhs.startDate ?? lhs.endDate
            let rhsDate = rhs.startDate ?? rhs.endDate
            let lhsFuture = lhsDate.map { (lhs.endDate ?? $0) >= referenceDate } ?? false
            let rhsFuture = rhsDate.map { (rhs.endDate ?? $0) >= referenceDate } ?? false
            if lhsFuture != rhsFuture { return lhsFuture }
            if lhsFuture, lhsDate != rhsDate { return (lhsDate ?? .distantFuture) < (rhsDate ?? .distantFuture) }
            if lhsDate != nil, rhsDate == nil { return true }
            if lhsDate == nil, rhsDate != nil { return false }
            return lhs.countryName.localizedStandardCompare(rhs.countryName) == .orderedAscending
        }
    }

    private static func currencyText(_ facts: CountryTravelFacts) -> String? {
        if let code = facts.currencyCode, let name = facts.currencyName { return "\(code) · \(name)" }
        return facts.currencyCode ?? facts.currencyName
    }

    private static func languageText(_ codes: [String], locale: Locale) -> String? {
        let values = codes.compactMap { raw -> String? in
            let code = raw.split(separator: "-").first.map(String.init) ?? raw
            return locale.localizedString(forLanguageCode: code) ?? nonempty(raw)
        }
        return nonempty(values.joined(separator: ", "))
    }

    private static func callingCode(_ value: String?) -> String? {
        guard let value = nonempty(value) else { return nil }
        return value.hasPrefix("+") ? value : "+\(value)"
    }

    private static func joinedEmergencyNumbers(_ values: [CountryEmergencyNumber]) -> String? {
        var seen = Set<String>()
        let numbers = values.compactMap { item -> String? in
            let value = item.number.trimmingCharacters(in: .whitespacesAndNewlines)
            return !value.isEmpty && seen.insert(value).inserted ? value : nil
        }
        return nonempty(numbers.joined(separator: ", "))
    }

    private static func electricityText(voltages: [Int], frequencies: [Int]) -> String? {
        let voltage = voltages.isEmpty ? nil : voltages.map(String.init).joined(separator: "/") + " V"
        let frequency = frequencies.isEmpty ? nil : frequencies.map(String.init).joined(separator: "/") + " Hz"
        return nonempty([voltage, frequency].compactMap { $0 }.joined(separator: " · "))
    }

    private static func nonempty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
