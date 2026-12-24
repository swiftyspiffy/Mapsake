//
//  Release11110Tests.swift
//  MapsakeBenchTests
//
//  Backward compatibility, wording coverage, durability, and performance for configurable
//  On This Day notifications.
//

import XCTest
import SwiftData
@testable import Mapsake

@MainActor
final class Release11110Tests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func date(_ year: Int, month: Int = 8, day: Int = 24) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day)))
    }

    private func snapshot(
        _ year: Int, place: String, city: String? = nil,
        region: String? = nil, country: String? = nil
    ) throws -> OnThisDayNotificationSnapshot {
        OnThisDayNotificationSnapshot(
            date: try date(year), placeName: place, cityName: city,
            regionName: region, countryISO2: country
        )
    }

    func testDefaultWordingIsExactlyBackwardCompatible() throws {
        let values = [
            try snapshot(2024, place: "Tokyo", city: "Tokyo", country: "JP"),
            try snapshot(2026, place: "Vancouver", city: "Vancouver", country: "CA"),
            try snapshot(2023, place: "Paris", city: "Paris", country: "FR"),
            try snapshot(2025, place: "Seattle", city: "Seattle", country: "US")
        ]

        XCTAssertEqual(OnThisDayNotificationConfiguration.default.maximumPlaces, 3)
        XCTAssertEqual(
            OnThisDayNotificationFormatter.body(
                snapshots: values, configuration: .default,
                locale: Locale(identifier: "en_US")
            ),
            "You were in Vancouver, Seattle, and Tokyo on this day in 2026, 2025, and 2024."
        )
    }

    func testCityRegionCountryCodesAndDatesCanBeCombined() throws {
        let values = [
            try snapshot(
                2026, place: "Vancouver", city: "Vancouver",
                region: "British Columbia", country: "CA"
            ),
            try snapshot(
                2025, place: "Seattle", city: "Seattle",
                region: "Washington", country: "US"
            )
        ]
        let configuration = OnThisDayNotificationConfiguration(
            locationStyle: .cityAndCountry,
            countryStyle: .twoLetterCode,
            includeRegion: true,
            yearPlacement: .afterEachPlace,
            yearOrder: .oldestFirst,
            includeMonthAndDay: true,
            maximumPlaces: 2
        )

        let body = OnThisDayNotificationFormatter.body(
            snapshots: values, configuration: configuration,
            locale: Locale(identifier: "en_US"), calendar: calendar
        )

        XCTAssertTrue(body.hasPrefix("You were in Seattle, Washington, US ("))
        XCTAssertTrue(body.contains("August 24, 2025"), body)
        XCTAssertTrue(body.contains("Vancouver, British Columbia, CA (August 24, 2026)"), body)
        XCTAssertLessThan(try XCTUnwrap(body.range(of: "Seattle")?.lowerBound),
                          try XCTUnwrap(body.range(of: "Vancouver")?.lowerBound))
    }

    func testCountryOnlyFullNamesAndMaximumAreRespected() throws {
        let values = [
            try snapshot(2026, place: "Vancouver", city: "Vancouver", country: "CA"),
            try snapshot(2025, place: "Seattle", city: "Seattle", country: "US")
        ]
        let configuration = OnThisDayNotificationConfiguration(
            locationStyle: .countryOnly, countryStyle: .fullName,
            maximumPlaces: 1
        )

        let body = OnThisDayNotificationFormatter.body(
            snapshots: values, configuration: configuration,
            locale: Locale(identifier: "en_US")
        )
        XCTAssertEqual(body, "You were in Canada on this day in 2026.")
        XCTAssertFalse(body.contains("Vancouver"))
        XCTAssertFalse(body.contains("United States"))
    }

    func testMonthAndDayCanBeIncludedWithSummaryYears() throws {
        let body = OnThisDayNotificationFormatter.body(
            snapshots: [
                try snapshot(2026, place: "Vancouver", country: "CA"),
                try snapshot(2025, place: "Seattle", country: "US")
            ],
            configuration: OnThisDayNotificationConfiguration(includeMonthAndDay: true),
            locale: Locale(identifier: "en_US"),
            calendar: calendar
        )

        XCTAssertEqual(
            body,
            "You were in Vancouver and Seattle on August 24 in 2026 and 2025."
        )
    }

    func testDuplicateComponentsAndMissingHierarchyDegradeGracefully() throws {
        let berlin = try snapshot(
            2025, place: "Berlin", city: "Berlin", region: "Berlin", country: "DE"
        )
        let configuration = OnThisDayNotificationConfiguration(
            locationStyle: .cityAndCountry, includeRegion: true,
            yearPlacement: .afterEachPlace
        )
        let body = OnThisDayNotificationFormatter.body(
            snapshots: [berlin], configuration: configuration,
            locale: Locale(identifier: "en_US")
        )
        XCTAssertEqual(body, "You were in Berlin, Germany (2025).")

        let custom = OnThisDayNotificationSnapshot(
            date: try date(2024), placeName: "Family cabin", cityName: nil,
            regionName: nil, countryISO2: nil
        )
        XCTAssertEqual(
            OnThisDayNotificationFormatter.body(
                snapshots: [custom], configuration: configuration,
                locale: Locale(identifier: "en_US"), calendar: calendar
            ),
            "You were in Family cabin (2024)."
        )

        let missing = OnThisDayNotificationSnapshot(
            date: try date(2025), placeName: nil, cityName: nil,
            regionName: nil, countryISO2: nil
        )
        XCTAssertEqual(
            OnThisDayNotificationFormatter.body(
                snapshots: [missing], configuration: .default,
                locale: Locale(identifier: "en_US")
            ),
            "Look back at where you were on this day."
        )
    }

    func testRegionProjectionMatchesTheHeadlineOnAMultiStopDay() throws {
        let day = try date(2025)
        let seattle = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "5809844", name: "Seattle",
            countryISO2: "US", regionCode: "US.WA", presenceDays: [day]
        )
        let newYork = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "5128581", name: "New York City",
            countryISO2: "US", regionCode: "US.NY", presenceDays: [day]
        )
        let wrongFirstRegion = PlaceMark(
            status: .visited, kind: .region, gazetteerID: "US.NY", name: "New York",
            countryISO2: "US", regionCode: "US.NY", presenceDays: [day]
        )
        let matchingRegion = PlaceMark(
            status: .visited, kind: .region, gazetteerID: "US.WA", name: "Washington",
            countryISO2: "US", regionCode: "US.WA", presenceDays: [day]
        )
        let snapshot = MemoryYear(
            date: day,
            places: [seattle, newYork, wrongFirstRegion, matchingRegion],
            photos: []
        ).notificationSnapshot(locale: Locale(identifier: "en_US"))
        let body = OnThisDayNotificationFormatter.body(
            snapshots: [snapshot],
            configuration: OnThisDayNotificationConfiguration(
                locationStyle: .cityAndCountry,
                includeRegion: true,
                yearPlacement: .afterEachPlace
            ),
            locale: Locale(identifier: "en_US"),
            calendar: calendar
        )

        XCTAssertEqual(body, "You were in Seattle, Washington, United States (2025).")
        XCTAssertFalse(body.contains("New York"))
    }

    func testEverySupportedLocaleFormatsEveryWordingShape() throws {
        let values = [
            try snapshot(
                2026, place: "Vancouver", city: "Vancouver",
                region: "British Columbia", country: "CA"
            ),
            try snapshot(
                2025, place: "Seattle", city: "Seattle",
                region: "Washington", country: "US"
            )
        ]
        let configurations = [
            OnThisDayNotificationConfiguration.default,
            OnThisDayNotificationConfiguration(
                locationStyle: .countryOnly,
                countryStyle: .twoLetterCode,
                maximumPlaces: 1
            ),
            OnThisDayNotificationConfiguration(
                locationStyle: .cityAndCountry,
                includeRegion: true,
                yearPlacement: .afterEachPlace,
                yearOrder: .oldestFirst,
                includeMonthAndDay: true,
                maximumPlaces: 0
            )
        ]
        for identifier in [
            "en", "de", "es", "fr", "it", "ja", "ko", "pt", "ru", "uk", "zh-Hans", "fi", "bg"
        ] {
            for configuration in configurations {
                let body = OnThisDayNotificationFormatter.body(
                    snapshots: values,
                    configuration: configuration,
                    locale: Locale(identifier: identifier),
                    calendar: calendar
                )
                XCTAssertFalse(body.isEmpty, "\(identifier) produced empty notification copy")
                XCTAssertFalse(body.contains("%@"), "\(identifier) exposed a placeholder: \(body)")
            }
        }
    }

    func testNotificationProjectionAndEveryWordingOptionLeaveUserDataUntouched() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let day = try date(2025)
        let city = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "5809844", name: "Seattle",
            subtitle: "Washington, United States", latitude: 47.6062, longitude: -122.3321,
            countryISO2: "US", regionCode: "US.WA", continentCode: "NA",
            startDate: day, endDate: day, note: "Manual note", presenceDays: [day],
            source: .manual
        )
        let region = PlaceMark(
            status: .visited, kind: .region, gazetteerID: "US.WA", name: "Washington",
            countryISO2: "US", regionCode: "US.WA", continentCode: "NA",
            presenceDays: [day], source: .manual
        )
        let country = PlaceMark(
            status: .visited, kind: .country, gazetteerID: "US", name: "United States",
            countryISO2: "US", continentCode: "NA", presenceDays: [day], source: .manual
        )
        [city, region, country].forEach(context.insert)
        try context.save()
        let before = try UserDataSnapshot.capture(context)
        let memory = MemoryYear(date: day, places: [city, region, country], photos: [])
        let projected = memory.notificationSnapshot(locale: Locale(identifier: "de_DE"))

        for location in OnThisDayLocationStyle.allCases {
            for countryStyle in OnThisDayCountryStyle.allCases {
                for placement in OnThisDayYearPlacement.allCases {
                    for order in OnThisDayYearOrder.allCases {
                        _ = OnThisDayNotificationFormatter.body(
                            snapshots: [projected],
                            configuration: OnThisDayNotificationConfiguration(
                                locationStyle: location,
                                countryStyle: countryStyle,
                                includeRegion: true,
                                yearPlacement: placement,
                                yearOrder: order,
                                includeMonthAndDay: true,
                                maximumPlaces: 0
                            ),
                            locale: Locale(identifier: "de_DE")
                        )
                    }
                }
            }
        }

        let after = try UserDataSnapshot.capture(context)
        assertUserDataMutation(from: before, to: after)
        XCTAssertEqual(city.note, "Manual note")
        XCTAssertEqual(city.source, .manual)
        XCTAssertEqual(city.presenceDays, [day])
    }

    func testNotificationFormattingPerformanceAcrossEveryTier() throws {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let count: Int = switch tier {
            case .small: 25
            case .medium: 100
            case .stress: 250
            }
            let base = try date(2026)
            let values = (0..<count).map { index in
                OnThisDayNotificationSnapshot(
                    date: calendar.date(byAdding: .year, value: -index, to: base) ?? base,
                    placeName: "City \(index)", cityName: "City \(index)",
                    regionName: "Region \(index % 20)",
                    countryISO2: index.isMultiple(of: 2) ? "CA" : "US"
                )
            }
            let configurations = [
                OnThisDayNotificationConfiguration.default,
                OnThisDayNotificationConfiguration(locationStyle: .countryOnly, maximumPlaces: 10),
                OnThisDayNotificationConfiguration(
                    locationStyle: .cityAndCountry, countryStyle: .twoLetterCode,
                    includeRegion: true, yearPlacement: .afterEachPlace,
                    yearOrder: .oldestFirst, includeMonthAndDay: true, maximumPlaces: 0
                )
            ]
            var output = ""
            Bench.measure(
                "memories.notificationFormatting@\(tier.rawValue)",
                op: "memories.notificationFormatting", tier: tier,
                iterations: tier == .stress ? 5 : 12, warmup: 1
            ) {
                for configuration in configurations {
                    output = OnThisDayNotificationFormatter.body(
                        snapshots: values, configuration: configuration,
                        locale: Locale(identifier: "en_US")
                    )
                }
            }
            XCTAssertFalse(output.isEmpty)
        }
    }

    func testEveryProminentButtonAndOpaqueNeutralControlHasReadableForeground() throws {
        let testFile = URL(fileURLWithPath: #filePath)
        let sourceRoot = testFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Mapsake", isDirectory: true)
        let files = try XCTUnwrap(FileManager.default.enumerator(
            at: sourceRoot,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )?.allObjects as? [URL]).filter { $0.pathExtension == "swift" }

        var prominentButtons = 0
        var opaqueNeutralFills = 0
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            prominentButtons += try assertReadableForeground(
                afterEvery: ".buttonStyle(.borderedProminent)",
                in: source,
                file: file,
                lookAhead: 320
            )
            opaqueNeutralFills += try assertReadableForeground(
                aroundEvery: ".background(Theme.controlTint,",
                in: source,
                file: file,
                radius: 360
            )
        }

        XCTAssertEqual(prominentButtons, 19,
                       "Review the global contrast audit whenever a prominent button is added.")
        XCTAssertEqual(opaqueNeutralFills, 16,
                       "Review the global contrast audit whenever an opaque neutral control is added.")
    }

    private func assertReadableForeground(
        afterEvery needle: String, in source: String, file: URL, lookAhead: Int
    ) throws -> Int {
        var search = source.startIndex..<source.endIndex
        var count = 0
        while let match = source.range(of: needle, range: search) {
            count += 1
            let end = source.index(match.upperBound, offsetBy: lookAhead,
                                   limitedBy: source.endIndex) ?? source.endIndex
            let modifiers = source[match.upperBound..<end]
            XCTAssertTrue(
                modifiers.contains("Theme.controlForeground")
                    || modifiers.contains(".readableForeground"),
                "Prominent button can render white-on-white in \(file.lastPathComponent):\(source.lineNumber(at: match.lowerBound))"
            )
            search = match.upperBound..<source.endIndex
        }
        return count
    }

    private func assertReadableForeground(
        aroundEvery needle: String, in source: String, file: URL, radius: Int
    ) throws -> Int {
        var search = source.startIndex..<source.endIndex
        var count = 0
        while let match = source.range(of: needle, range: search) {
            count += 1
            let start = source.index(match.lowerBound, offsetBy: -radius,
                                     limitedBy: source.startIndex) ?? source.startIndex
            let end = source.index(match.upperBound, offsetBy: radius,
                                   limitedBy: source.endIndex) ?? source.endIndex
            let modifiers = source[start..<end]
            XCTAssertTrue(
                modifiers.contains("Theme.controlForeground")
                    || modifiers.contains(".readableForeground"),
                "Opaque neutral button can render white-on-white in \(file.lastPathComponent):\(source.lineNumber(at: match.lowerBound))"
            )
            search = match.upperBound..<source.endIndex
        }
        return count
    }
}

private extension String {
    func lineNumber(at index: Index) -> Int {
        self[..<index].reduce(into: 1) { line, character in
            if character == "\n" { line += 1 }
        }
    }
}
