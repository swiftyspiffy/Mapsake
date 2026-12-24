//
//  TravelClockWidgetProjection.swift
//  Mapsake
//
//  Bounded, read-only data projection for the Travel World Clock widget. The widget extension
//  receives only enough city metadata to render three rotating clocks; no user record is copied
//  back from the App Group or mutated while building the projection.
//

import CoreLocation
import Foundation

enum WidgetClockPlaceOrder: String, CaseIterable, Codable, Identifiable, Sendable {
    case westToEast
    case chosen

    var id: String { rawValue }
    var title: String {
        switch self {
        case .westToEast: String(localized: "West to east")
        case .chosen: String(localized: "Chosen order")
        }
    }
}

struct WidgetClockCity: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let abbreviation: String
    let countryISO2: String
    let timeZoneIdentifier: String
    let latitude: Double
    let longitude: Double
}

/// Deterministic, presentation-only planning for the widget's local-time scrubber. Calendar
/// arithmetic deliberately owns whole-hour generation so midnight and daylight-saving changes do
/// not create invalid wall-clock times. A forgotten manual selection expires without touching any
/// app data or widget preferences.
enum TravelClockReferenceProjection {
    static let choiceCount = 7
    static let maximumFutureInterval: TimeInterval = 25 * 3_600
    static let maximumPastInterval: TimeInterval = 60 * 60

    static func hourChoices(
        after date: Date,
        calendar sourceCalendar: Calendar = .autoupdatingCurrent
    ) -> [Date] {
        let calendar = sourceCalendar
        let nextHour = calendar.nextDate(
            after: date,
            matching: DateComponents(minute: 0, second: 0),
            matchingPolicy: .nextTime,
            repeatedTimePolicy: .first,
            direction: .forward)
            ?? calendar.date(byAdding: .hour, value: 1, to: date)
            ?? date.addingTimeInterval(3_600)
        return (0..<choiceCount).compactMap {
            calendar.date(byAdding: .hour, value: $0, to: nextHour)
        }
    }

    static func effectiveDate(liveDate: Date, selectedDate: Date?) -> Date {
        guard let selectedDate else { return liveDate }
        let delta = selectedDate.timeIntervalSince(liveDate)
        guard delta >= -maximumPastInterval, delta <= maximumFutureInterval else {
            return liveDate
        }
        return selectedDate
    }

    static func localTimeComponents(
        at date: Date,
        timeZoneIdentifier: String,
        calendar sourceCalendar: Calendar = Calendar(identifier: .gregorian)
    ) -> DateComponents? {
        guard let zone = TimeZone(identifier: timeZoneIdentifier) else { return nil }
        var calendar = sourceCalendar
        calendar.timeZone = zone
        return calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    }
}

enum TravelClockWidgetProjection {
    static let maximumCandidates = 48
    static let displayedCityCount = 3
    static let rotationInterval: TimeInterval = 6 * 3_600

    /// Visited/Lived gazetteer cities only. `Next`, undated custom coordinates, and ancestors do
    /// not become clocks. Sampling before the timezone lookup bounds App-Group export cost for a
    /// very large manual atlas while preserving geographic variety.
    static func candidates(from marks: [PlaceMark]) -> [WidgetClockCity] {
        cityCandidates(from: marks, limit: maximumCandidates)
    }

    private static func cityCandidates(
        from marks: [PlaceMark], limit: Int?
    ) -> [WidgetClockCity] {
        var newestByID: [String: PlaceMark] = [:]
        newestByID.reserveCapacity(min(marks.count, (limit ?? marks.count)))
        for mark in marks where mark.kind == .city && mark.status != .next {
            guard let id = mark.gazetteerID, !id.isEmpty,
                  id.allSatisfy(\.isNumber),
                  let latitude = mark.latitude, (-90...90).contains(latitude),
                  let longitude = mark.longitude, (-180...180).contains(longitude),
                  let country = mark.countryISO2.map(normalizedISO2), country.count == 2
            else { continue }
            if let current = newestByID[id] {
                if mark.updatedAt > current.updatedAt
                    || (mark.updatedAt == current.updatedAt
                        && mark.id.uuidString < current.id.uuidString) {
                    newestByID[id] = mark
                }
            } else {
                newestByID[id] = mark
            }
        }

        let geographicallySorted = newestByID.values.sorted {
            if $0.longitude != $1.longitude { return ($0.longitude ?? 0) < ($1.longitude ?? 0) }
            if $0.latitude != $1.latitude { return ($0.latitude ?? 0) < ($1.latitude ?? 0) }
            return ($0.gazetteerID ?? "") < ($1.gazetteerID ?? "")
        }
        let lookupMarks = limit.map {
            evenlySample(geographicallySorted, limit: $0 * 4)
        } ?? geographicallySorted
        let zones = GazetteerService.shared.timeZoneIdentifiers(
            cityIDs: lookupMarks.compactMap(\.gazetteerID))
        let resolved = lookupMarks.compactMap { mark -> WidgetClockCity? in
            guard let id = mark.gazetteerID,
                  let identifier = zones[id], TimeZone(identifier: identifier) != nil,
                  let country = mark.countryISO2.map(normalizedISO2),
                  let latitude = mark.latitude, let longitude = mark.longitude
            else { return nil }
            return WidgetClockCity(
                id: id, name: mark.name, abbreviation: abbreviation(for: mark.name),
                countryISO2: country, timeZoneIdentifier: identifier,
                latitude: latitude, longitude: longitude)
        }
        return limit.map { evenlySample(resolved, limit: $0) } ?? resolved
    }

    /// City choices plus one capital clock for every visited/lived country. Country entries use a
    /// namespaced ID so they cannot collide with GeoNames city IDs. This remains a read-only
    /// projection over the bundled gazetteer and the user's existing country codes.
    static func configurableCandidates(from marks: [PlaceMark]) -> [WidgetClockCity] {
        deduplicated(cityCandidates(from: marks, limit: nil) + countryCandidates(from: marks))
    }

    /// Keep automatic snapshots bounded, but always include every exact user-selected city even
    /// when it falls outside the geographic sample. This prevents saved choices from appearing
    /// in the count while disappearing from the checkmarked settings list or paired Watch.
    static func snapshotCandidates(
        from marks: [PlaceMark], preferredIDs: [String]
    ) -> [WidgetClockCity] {
        var result = candidates(from: marks) + countryCandidates(from: marks)
        let existing = Set(result.map(\.id))
        let missingCityIDs = Set(preferredIDs.filter {
            !$0.hasPrefix("country:") && !existing.contains($0)
        })
        if !missingCityIDs.isEmpty {
            result += cityCandidates(from: marks.filter {
                guard let id = $0.gazetteerID else { return false }
                return missingCityIDs.contains(id)
            }, limit: nil)
            let nowExisting = Set(result.map(\.id))
            let catalogIDs = preferredIDs.filter {
                !$0.hasPrefix("country:") && !nowExisting.contains($0)
            }
            result += GazetteerService.shared.clockCities(cityIDs: catalogIDs).map(
                widgetCity(from:))
        }
        return deduplicated(result)
    }

    static func catalogCandidates(_ cities: [GazetteerClockCity]) -> [WidgetClockCity] {
        cities.map(widgetCity(from:))
    }

    private static func countryCandidates(from marks: [PlaceMark]) -> [WidgetClockCity] {
        var result: [WidgetClockCity] = []
        let countryCodes = Set(marks.compactMap { mark -> String? in
            guard mark.status != .next,
                  let code = mark.countryISO2.map(normalizedISO2), code.count == 2 else { return nil }
            return code
        })
        for code in countryCodes.sorted() {
            guard let facts = GazetteerService.shared.countryTravelFacts(iso2: code),
                  let capital = facts.capital,
                  let clock = GazetteerService.shared.capitalClockCity(
                    countryISO2: code, capital: capital),
                  let latitude = clock.place.latitude,
                  let longitude = clock.place.longitude,
                  TimeZone(identifier: clock.timeZoneIdentifier) != nil else { continue }
            result.append(WidgetClockCity(
                id: "country:\(code)", name: capital,
                abbreviation: abbreviation(for: capital), countryISO2: code,
                timeZoneIdentifier: clock.timeZoneIdentifier,
                latitude: latitude, longitude: longitude))
        }
        return result
    }

    private static func widgetCity(from city: GazetteerClockCity) -> WidgetClockCity {
        WidgetClockCity(
            // Widget preferences historically persist raw GeoNames IDs. Keep catalog-only
            // choices in the same identity domain as visited city choices so old selections and
            // newly added unvisited cities both survive snapshot/export round trips.
            id: city.place.rawID,
            name: city.place.name,
            abbreviation: abbreviation(for: city.place.name),
            countryISO2: normalizedISO2(city.place.countryISO2 ?? ""),
            timeZoneIdentifier: city.timeZoneIdentifier,
            latitude: city.place.latitude ?? 0,
            longitude: city.place.longitude ?? 0)
    }

    private static func deduplicated(_ values: [WidgetClockCity]) -> [WidgetClockCity] {
        var seen = Set<String>()
        return values.filter { seen.insert($0.id).inserted }
    }

    /// Stable inside each six-hour window so widgets do not jump on every timeline refresh. The
    /// candidates are longitude ordered, so the stride naturally spreads labels around the map.
    static func selection(from candidates: [WidgetClockCity], at date: Date,
                          count: Int = displayedCityCount,
                          placeOrder: WidgetClockPlaceOrder = .westToEast) -> [WidgetClockCity] {
        guard !candidates.isEmpty, count > 0 else { return [] }
        let wanted = min(count, candidates.count)
        let slot = Int(floor(date.timeIntervalSince1970 / rotationInterval))
        let start = ((slot % candidates.count) + candidates.count) % candidates.count
        let stride = max(1, candidates.count / wanted)
        var indices = Set<Int>()
        var selected: [WidgetClockCity] = []
        selected.reserveCapacity(wanted)
        var cursor = start
        while selected.count < wanted {
            let index = cursor % candidates.count
            if indices.insert(index).inserted { selected.append(candidates[index]) }
            cursor += stride
            if indices.count == candidates.count && selected.count < wanted {
                cursor = start + selected.count
            }
        }
        return orderedForDisplay(selected, placeOrder: placeOrder)
    }

    /// Honor user order when choices exist. More than three choices are intentionally supported
    /// and rotate in contiguous groups; missing old IDs are ignored safely after data changes.
    static func selection(
        from candidates: [WidgetClockCity], preferredIDs: [String], at date: Date,
        count: Int = displayedCityCount,
        placeOrder: WidgetClockPlaceOrder = .westToEast
    ) -> [WidgetClockCity] {
        guard !preferredIDs.isEmpty else {
            return selection(
                from: candidates, at: date, count: count, placeOrder: placeOrder)
        }
        let byID = Dictionary(candidates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        let preferred = preferredIDs.compactMap { id -> WidgetClockCity? in
            guard seen.insert(id).inserted else { return nil }
            return byID[id]
        }
        return selection(from: preferred, at: date, count: count, placeOrder: placeOrder)
    }

    private static func orderedForDisplay(
        _ cities: [WidgetClockCity], placeOrder: WidgetClockPlaceOrder
    ) -> [WidgetClockCity] {
        guard placeOrder == .westToEast else { return cities }
        return cities.sorted {
            if $0.longitude != $1.longitude { return $0.longitude < $1.longitude }
            if $0.latitude != $1.latitude { return $0.latitude < $1.latitude }
            return $0.id < $1.id
        }
    }

    /// Horizon line used by the widget's day/night shade. One point every two degrees keeps the
    /// curve smooth at widget resolution without shipping timezone or raster assets.
    static func terminator(at date: Date, stepDegrees: Int = 2)
        -> [CLLocationCoordinate2D] {
        let subsolar = SunPosition.subsolar(at: date)
        let declination = subsolar.lat * .pi / 180
        let safeSine: Double = {
            let value = sin(declination)
            if abs(value) >= 0.000_001 { return value }
            return value < 0 ? -0.000_001 : 0.000_001
        }()
        let cosine = cos(declination)
        let step = max(1, min(30, stepDegrees))
        var result: [CLLocationCoordinate2D] = []
        result.reserveCapacity(360 / step + 1)
        for longitude in stride(from: -180, through: 180, by: step) {
            var hourAngle = (Double(longitude) - subsolar.lon) * .pi / 180
            while hourAngle < -.pi { hourAngle += 2 * .pi }
            while hourAngle > .pi { hourAngle -= 2 * .pi }
            let latitude = atan(-cosine * cos(hourAngle) / safeSine) * 180 / .pi
            result.append(CLLocationCoordinate2D(
                latitude: max(-90, min(90, latitude)), longitude: Double(longitude)))
        }
        if result.last?.longitude != 180 {
            let last = result.last?.latitude ?? 0
            result.append(CLLocationCoordinate2D(latitude: last, longitude: 180))
        }
        return result
    }

    private static func abbreviation(for name: String) -> String {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        if words.count >= 2 {
            return words.prefix(3).compactMap(\.first).map(String.init).joined().uppercased()
        }
        return String((words.first ?? Substring(name)).prefix(3)).uppercased()
    }

    private static func evenlySample<T>(_ values: [T], limit: Int) -> [T] {
        guard limit > 0, values.count > limit else { return limit > 0 ? values : [] }
        return (0..<limit).map { index in
            values[Int(Double(index) * Double(values.count) / Double(limit))]
        }
    }
}
