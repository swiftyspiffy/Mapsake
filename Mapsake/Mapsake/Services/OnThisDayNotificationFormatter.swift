//
//  OnThisDayNotificationFormatter.swift
//  Mapsake
//
//  Pure, read-only formatting for configurable On This Day notification copy. The formatter
//  accepts value snapshots so notification wording can never mutate a saved PlaceMark.
//

import Foundation

enum OnThisDayLocationStyle: String, CaseIterable, Identifiable, Sendable {
    case place
    case cityAndCountry
    case countryOnly

    var id: String { rawValue }
    var label: String {
        switch self {
        case .place: String(localized: "Place name")
        case .cityAndCountry: String(localized: "City and country")
        case .countryOnly: String(localized: "Country only")
        }
    }
}

enum OnThisDayCountryStyle: String, CaseIterable, Identifiable, Sendable {
    case fullName
    case twoLetterCode

    var id: String { rawValue }
    var label: String {
        switch self {
        case .fullName: String(localized: "Full name")
        case .twoLetterCode: String(localized: "Two-letter code")
        }
    }
}

enum OnThisDayYearPlacement: String, CaseIterable, Identifiable, Sendable {
    case summary
    case afterEachPlace

    var id: String { rawValue }
    var label: String {
        switch self {
        case .summary: String(localized: "At the end")
        case .afterEachPlace: String(localized: "After each place")
        }
    }
}

enum OnThisDayYearOrder: String, CaseIterable, Identifiable, Sendable {
    case newestFirst
    case oldestFirst

    var id: String { rawValue }
    var label: String {
        switch self {
        case .newestFirst: String(localized: "Newest year first")
        case .oldestFirst: String(localized: "Oldest year first")
        }
    }
}

nonisolated struct OnThisDayNotificationConfiguration: Equatable, Sendable {
    static let defaultMaximumPlaces = 3

    var locationStyle: OnThisDayLocationStyle = .place
    var countryStyle: OnThisDayCountryStyle = .fullName
    var includeRegion = false
    var yearPlacement: OnThisDayYearPlacement = .summary
    var yearOrder: OnThisDayYearOrder = .newestFirst
    var includeMonthAndDay = false
    /// Zero means every available memory. A missing preference remains the historical limit of 3.
    var maximumPlaces = defaultMaximumPlaces

    static let `default` = Self()

    var normalizedMaximumPlaces: Int {
        maximumPlaces == 0 ? .max : min(20, max(1, maximumPlaces))
    }
}

/// Everything notification copy needs from a memory year, detached from SwiftData.
nonisolated struct OnThisDayNotificationSnapshot: Equatable, Sendable {
    let date: Date
    let placeName: String?
    let cityName: String?
    let regionName: String?
    let countryISO2: String?
}

nonisolated enum OnThisDayNotificationFormatter {
    static func body(
        snapshots: [OnThisDayNotificationSnapshot],
        configuration: OnThisDayNotificationConfiguration = .default,
        locale: Locale = .current,
        calendar: Calendar = .current
    ) -> String {
        let ordered = snapshots.sorted {
            switch configuration.yearOrder {
            case .newestFirst: $0.date > $1.date
            case .oldestFirst: $0.date < $1.date
            }
        }
        let limited = Array(ordered.prefix(configuration.normalizedMaximumPlaces))

        if configuration.yearPlacement == .afterEachPlace {
            let fullDateFormatter = configuration.includeMonthAndDay
                ? dateFormatter(template: "yMMMMd", locale: locale, calendar: calendar)
                : nil
            let datedPlaces = limited.compactMap { snapshot -> String? in
                guard let location = location(snapshot, configuration: configuration, locale: locale) else {
                    return nil
                }
                let date = fullDateFormatter?.string(from: snapshot.date)
                    ?? String(calendar.component(.year, from: snapshot.date))
                return String(localized: "\(location) (\(date))", bundle: .main, locale: locale)
            }
            guard !datedPlaces.isEmpty else { return fallback(locale: locale) }
            return String(
                localized: "You were in \(localizedList(datedPlaces, locale: locale)).",
                bundle: .main, locale: locale
            )
        }

        var locations: [String] = []
        for snapshot in ordered {
            guard let location = location(snapshot, configuration: configuration, locale: locale),
                  !locations.contains(location) else { continue }
            locations.append(location)
            if locations.count >= configuration.normalizedMaximumPlaces { break }
        }
        guard !locations.isEmpty else { return fallback(locale: locale) }

        let placeList = localizedList(locations, locale: locale)
        let years = limited.map {
            String(calendar.component(.year, from: $0.date))
        }
        let yearList = localizedList(years, locale: locale)
        if configuration.includeMonthAndDay, let date = ordered.first?.date {
            let monthAndDay = formattedMonthAndDay(date, locale: locale, calendar: calendar)
            return String(
                localized: "You were in \(placeList) on \(monthAndDay) in \(yearList).",
                bundle: .main, locale: locale
            )
        }
        // This is intentionally the exact sentence used before 1.11.10. The all-default path
        // therefore produces the same notification wording for every existing user.
        return String(
            localized: "You were in \(placeList) on this day in \(yearList).",
            bundle: .main, locale: locale
        )
    }

    static func preview(
        configuration: OnThisDayNotificationConfiguration,
        locale: Locale = .current
    ) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let first = calendar.date(from: DateComponents(year: 2026, month: 8, day: 24)) ?? .now
        let second = calendar.date(from: DateComponents(year: 2025, month: 8, day: 24)) ?? .now
        return body(snapshots: [
            OnThisDayNotificationSnapshot(
                date: first, placeName: "Vancouver", cityName: "Vancouver",
                regionName: "British Columbia", countryISO2: "CA"
            ),
            OnThisDayNotificationSnapshot(
                date: second, placeName: "Seattle", cityName: "Seattle",
                regionName: "Washington", countryISO2: "US"
            )
        ], configuration: configuration, locale: locale, calendar: calendar)
    }

    private static func location(
        _ snapshot: OnThisDayNotificationSnapshot,
        configuration: OnThisDayNotificationConfiguration,
        locale: Locale
    ) -> String? {
        let country = snapshot.countryISO2.map {
            switch configuration.countryStyle {
            case .fullName: PlaceNameLocalization.countryName(iso2: $0, locale: locale)
            case .twoLetterCode: normalizedISO2($0)
            }
        }
        let components: [String?]
        switch configuration.locationStyle {
        case .place:
            components = [snapshot.placeName, configuration.includeRegion ? snapshot.regionName : nil]
        case .cityAndCountry:
            components = [snapshot.cityName ?? snapshot.placeName,
                          configuration.includeRegion ? snapshot.regionName : nil,
                          country]
        case .countryOnly:
            components = [country ?? snapshot.placeName]
        }
        var unique: [String] = []
        for value in components.compactMap({ $0?.trimmingCharacters(in: .whitespacesAndNewlines) })
            where !value.isEmpty {
            if !unique.contains(where: { $0.localizedCaseInsensitiveCompare(value) == .orderedSame }) {
                unique.append(value)
            }
        }
        return unique.isEmpty ? nil : unique.joined(separator: ", ")
    }

    private static func localizedList(_ values: [String], locale: Locale) -> String {
        let formatter = ListFormatter()
        formatter.locale = locale
        return formatter.string(from: values) ?? values.joined(separator: ", ")
    }

    private static func formattedMonthAndDay(
        _ date: Date, locale: Locale, calendar: Calendar
    ) -> String {
        dateFormatter(template: "MMMMd", locale: locale, calendar: calendar).string(from: date)
    }

    private static func dateFormatter(
        template: String, locale: Locale, calendar: Calendar
    ) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }

    private static func fallback(locale: Locale) -> String {
        String(localized: "Look back at where you were on this day.", bundle: .main, locale: locale)
    }
}
