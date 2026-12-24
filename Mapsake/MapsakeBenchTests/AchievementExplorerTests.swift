//
//  AchievementExplorerTests.swift
//  MapsakeBenchTests
//
//  Deterministic coverage for the 40 coordinate, photo, time, and regional achievements.
//

import XCTest
@testable import Mapsake

final class AchievementExplorerTests: XCTestCase {
    private let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(
            timeZone: TimeZone(secondsFromGMT: 0),
            year: year, month: month, day: day, hour: hour))!
    }

    private func point(
        _ latitude: Double, _ longitude: Double, _ country: String? = nil,
        region: String? = nil, city: String? = nil, date: Date? = nil,
        altitude: Double? = nil, photo: Bool = false
    ) -> AchievementEvidencePoint {
        AchievementEvidencePoint(
            latitude: latitude, longitude: longitude, countryISO2: country,
            regionCode: region, cityID: city, date: date,
            altitudeMeters: altitude, isPhoto: photo)
    }

    func testExpandedCatalogEvaluatesAllFortyAchievements() {
        var countries: Set<String> = [
            "GY", "SR", "GF",
            "CU", "JM", "DO", "PR", "BB",
            "MA", "GH", "CM", "KE", "ZA",
            "CV", "ST", "MG",
            "BH", "KW", "OM", "QA", "SA", "AE", "YE",
            "AU", "NZ", "FJ", "PG", "SB", "FM", "KI", "PW",
        ]
        countries.formUnion(["US", "MX", "CL", "BR", "PE", "EC", "AR", "EG", "IQ", "IL"])

        var ranges: [String: AchievementEvidenceDateRange] = [:]
        for (index, country) in countries.sorted().enumerated() {
            let first = date(2000 + index % 10, 1, 1)
            ranges[country] = AchievementEvidenceDateRange(first: first, last: first)
        }
        ranges["US"] = AchievementEvidenceDateRange(
            first: date(2000, 1, 1), last: date(2020, 1, 2))

        var points: [AchievementEvidencePoint] = [
            // A dated near-antipodal route also clears the world-circumference threshold.
            point(0, 0, "GH", date: date(2000, 1, 1)),
            point(0, 179, "KI", date: date(2001, 1, 1)),
            point(0, 0, "GH", date: date(2002, 1, 1)),
            point(0, 179, "KI", date: date(2003, 1, 1)),
            point(70, 20, "NO", date: date(2004, 1, 1)),
            point(20, -20, "CV", date: date(2005, 1, 1)),
            point(-20, 20, "ZA", date: date(2006, 1, 1)),
            point(-20, -20, "BR", date: date(2007, 1, 1)),
            point(23.4366, 10, "DZ", date: date(2008, 1, 1)),
            point(-23.4366, 20, "NA", date: date(2009, 1, 1)),

            // South America.
            point(0.5, -79, "EC", date: date(2010, 1, 1)),
            point(-50, -70, "AR", date: date(2010, 2, 1)),
            point(-12, -77.1, "PE", date: date(2010, 3, 1), altitude: 3_500, photo: true),
            point(-23.5, -46.6, "BR", date: date(2010, 4, 1)),
            point(-3, -60, "BR", date: date(2010, 5, 1)),

            // Gulf and Caribbean.
            point(29, -90, "US", date: date(2011, 1, 1)),
            point(22, -90, "MX", date: date(2011, 2, 1)),
            point(22, -80, "CU", date: date(2011, 3, 1)),
            point(25, 55, "AE", date: date(2011, 4, 1)),

            // Africa and the Middle East.
            point(5, -1, "GH", date: date(2012, 1, 1)),
            point(-4, 40, "KE", date: date(2012, 2, 1)),
            point(25, 35, "EG", date: date(2012, 3, 1)),
            point(0, 36, "KE", date: date(2012, 4, 1)),
            point(22, 40, "SA", date: date(2012, 5, 1)),
            point(30, 31.2, "EG", date: date(2012, 6, 1)),
            point(33.3, 44.3, "IQ", date: date(2012, 7, 1)),
            point(32, 34.8, "IL", date: date(2012, 8, 1)),

            // Oceania's triangle corners.
            point(20, -157, "US", region: "US.HI", date: date(2013, 1, 1)),
            point(-27, -109, "CL", date: date(2013, 2, 1)),

            // Five megacities.
            point(35.68, 139.69, "JP", date: date(2014, 1, 1)),
            point(28.61, 77.21, "IN", date: date(2014, 2, 1)),
            point(31.23, 121.47, "CN", date: date(2014, 3, 1)),
            point(30.04, 31.24, "EG", date: date(2014, 4, 1)),
            point(-23.55, -46.63, "BR", date: date(2014, 5, 1)),
        ]

        // Cover 12 longitudinal bands.
        for index in 0..<12 {
            points.append(point(
                5, -172.5 + Double(index) * 15, ["EC", "CO", "BR"][index % 3],
                date: date(2015, 1, index + 1)))
        }

        // One locality across all seasons and more than ten years.
        points.append(contentsOf: [
            point(40, -74, "US", city: "new-york", date: date(2010, 3, 1), altitude: 10, photo: true),
            point(40, -74, "US", city: "new-york", date: date(2014, 6, 1), altitude: 20, photo: true),
            point(40, -74, "US", city: "new-york", date: date(2018, 9, 1), altitude: 30, photo: true),
            point(40, -74, "US", city: "new-york", date: date(2024, 12, 1), altitude: 3_200, photo: true),
            point(10, 10, "NG", date: date(2024, 2, 29), photo: true),
        ])

        // Solar-elevation controlled photos: 0°, -6°, and deep night at the Equator.
        let equinox = date(2024, 3, 20)
        for (index, country) in ["US", "MX", "BR", "ZA", "AU"].enumerated() {
            points.append(point(
                0, 90, country, city: "gold-\(index)", date: equinox,
                altitude: 5, photo: true))
            points.append(point(
                0, 96, country, city: "blue-\(index)", date: equinox,
                altitude: 5, photo: true))
        }
        for index in 0..<10 {
            points.append(point(
                0, 180, "KI", city: "night-\(index)",
                date: equinox.addingTimeInterval(Double(index)),
                altitude: 5, photo: true))
        }

        let snapshot = AchievementExplorerEngine.evaluate(AchievementExplorerInput(
            countries: countries, countryDates: ranges, points: points))

        let targets: [String: Int] = [
            "explorer-line-crosser": 2, "explorer-prime-time": 2,
            "explorer-four-hemispheres": 4, "explorer-polar": 1,
            "explorer-long-way": 10_000, "explorer-antipodes": 18_000,
            "explorer-around-world": 40_030, "explorer-around-clock": 12,
            "explorer-equator-collector": 3, "explorer-tropic-to-tropic": 2,
            "explorer-return-ticket": 5, "explorer-decade": 10,
            "explorer-four-seasons": 4, "explorer-then-now": 10,
            "explorer-sea-summit": 2, "explorer-golden": 5,
            "explorer-blue-hour": 5, "explorer-night-owl": 10,
            "explorer-megacity": 5, "explorer-leap-day": 1,
            "explorer-guianas": 3, "explorer-equator-patagonia": 2,
            "explorer-south-two-oceans": 2, "explorer-amazon-andes": 2,
            "explorer-gulf-trifecta": 3, "explorer-greater-antilles": 4,
            "explorer-caribbean-constellation": 5, "explorer-two-gulfs": 2,
            "explorer-african-compass": 5, "explorer-africa-two-oceans": 2,
            "explorer-sahara-savanna": 2, "explorer-island-africa": 3,
            "explorer-arabian-seven": 7, "explorer-red-sea-shores": 2,
            "explorer-nile-euphrates": 2, "explorer-three-seas": 3,
            "explorer-tasman": 2, "explorer-melanesia": 3,
            "explorer-micronesia": 3, "explorer-polynesian-triangle": 3,
        ]

        XCTAssertEqual(targets.count, 40)
        XCTAssertEqual(snapshot.metrics.count, 40)
        for (id, target) in targets {
            XCTAssertGreaterThanOrEqual(
                snapshot.metrics[id]?.progress ?? -1, target,
                "\(id) did not reach its target")
        }
    }

    func testUndatedEvidenceStillAdvancesComponentProgress() {
        let snapshot = AchievementExplorerEngine.evaluate(AchievementExplorerInput(
            countries: ["AU", "NZ"],
            countryDates: [:],
            points: [
                point(10, 10, "GH"),
                point(-10, -10, "BR"),
            ]))

        XCTAssertEqual(snapshot.metrics["explorer-line-crosser"]?.progress, 2)
        XCTAssertEqual(snapshot.metrics["explorer-prime-time"]?.progress, 2)
        XCTAssertEqual(snapshot.metrics["explorer-tasman"]?.progress, 2)
        XCTAssertNil(snapshot.metrics["explorer-line-crosser"]?.reachedAt)
    }

    func testSnapshotRoundTripContainsNoRawEvidence() throws {
        let snapshot = AchievementExplorerEngine.evaluate(AchievementExplorerInput(
            countries: ["GY", "SR", "GF"], countryDates: [:],
            points: [point(6.8, -58.1, "GY")]))
        let data = try JSONEncoder().encode(snapshot)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("latitude"))
        XCTAssertFalse(text.contains("longitude"))
        XCTAssertFalse(text.contains("countryISO2"))
        XCTAssertEqual(
            try JSONDecoder().decode(AchievementExplorerSnapshot.self, from: data).metrics.count,
            40)
    }

    func testEveryFixedGeographyAchievementHasARestrictedMapScope() {
        let fixedGeographyIDs = Set(AchievementExplorerEngine.continentsByID.keys).union([
            "explorer-polar", "explorer-equator-collector",
            "explorer-tropic-to-tropic", "explorer-megacity",
        ])
        for id in fixedGeographyIDs {
            let scope = AchievementExplorerEngine.requiredCountries[id]
                ?? AchievementExplorerEngine.mapCountries[id]
                ?? []
            XCTAssertFalse(scope.isEmpty, "\(id) should not fall back to the full visited world")
        }
    }
}
