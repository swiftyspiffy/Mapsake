//
//  Release1116TravelTests.swift
//  MapsakeBenchTests
//
//  Exact regressions for Travel History, photo attribution, country-fact, widget,
//  trip-photo, journey-distance, and iCloud durability reports.
//

import SwiftData
import XCTest
@testable import Mapsake

final class Release1116TravelTests: XCTestCase {
    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func testCrossPlatformPresenceDaysRemainInclusiveAndBounded() {
        let start = date(2026, 5, 14)
        let end = date(2026, 5, 16)

        XCTAssertEqual(presenceDays(from: start, to: end), [
            date(2026, 5, 14), date(2026, 5, 15), date(2026, 5, 16)
        ])
        XCTAssertEqual(presenceDays(from: start, to: end, cap: 2), [
            date(2026, 5, 14), date(2026, 5, 15)
        ])
        XCTAssertEqual(presenceDays(from: start, to: date(2026, 5, 13)), [start])
        XCTAssertEqual(presenceDays(from: nil, to: end), [])
    }

    func testHarzPhotoClustersResolveToTheTwoPhotographedTownsNotAltenau() throws {
        let gazetteer = GazetteerService.shared
        let braunlage = try XCTUnwrap(gazetteer.cityNamed("Braunlage", inCountry: "DE"))
        let clausthal = try XCTUnwrap(
            gazetteer.cityNamed("Clausthal-Zellerfeld", inCountry: "DE"))
        let day = date(2026, 5, 14)
        var points: [LocatedPoint] = []
        for city in [braunlage, clausthal] {
            let latitude = city.latitude ?? 0
            let longitude = city.longitude ?? 0
            for index in 0..<3 {
                points.append(LocatedPoint(
                    lat: latitude + Double(index) * 0.0001,
                    lon: longitude + Double(index) * 0.0001,
                    date: day, city: nil, state: nil, country: nil))
            }
        }

        let clusters = ImportEngine.photoCityClusters(points)
        let inferred = ImportEngine.clustersToPlaces(clusters)
        let resolved: [ResolvedLocale] = ImportEngine.resolve(inferred)
        let cityLocales = resolved.filter { $0.kind == PlaceKind.city }
        let cities = Set<String>(cityLocales.map { $0.name })

        XCTAssertEqual(cities, ["Braunlage", "Clausthal-Zellerfeld"])
        XCTAssertFalse(cities.contains("Altenau"))
        XCTAssertEqual(cityLocales.reduce(0) { total, locale in total + locale.photoCount }, 6)
    }

    func testCityRefinementIsPointOrderIndependent() {
        let day = date(2026, 5, 14)
        // The first point is deliberately in the middle. The endpoints are more than 15 km apart,
        // so an anchor-based detector must still refine the bucket by the triangle inequality.
        let points = [10.39, 10.28, 10.50].map {
            LocatedPoint(lat: 51.5, lon: $0, date: day,
                         city: nil, state: nil, country: nil)
        }
        let clusters = ImportEngine.photoCityClusters(points)
        XCTAssertGreaterThan(clusters.count, 1)
        XCTAssertEqual(clusters.reduce(0) { $0 + $1.count }, points.count)
    }

    @MainActor
    func testAddingRepeatAachenVisitPreservesOriginalAndCloudIdentity() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Repeat visit tester")
        let original = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "3247449", name: "Aachen",
            countryISO2: "DE", regionCode: "DE.07",
            startDate: date(2025, 11, 21), endDate: date(2025, 11, 23),
            note: "Irreplaceable original note",
            presenceDays: presenceDays(from: date(2025, 11, 21), to: date(2025, 11, 23)),
            photoCount: 17, source: .manual)
        original.profile = profile
        context.insert(profile)
        context.insert(original)
        try context.save()
        let before = BackupService.MarkDTO(original)

        let controller = MarkController()
        controller.configure(context: context, profile: profile)
        BenchWorld.retain(controller)
        let newID = try controller.addVisit(
            to: original.id, startDate: date(2026, 5, 14), endDate: date(2026, 5, 14))
        let rows = try context.fetch(FetchDescriptor<PlaceMark>())
        let newVisit = try XCTUnwrap(rows.first { $0.id == newID })

        XCTAssertEqual(BackupService.MarkDTO(original), before)
        XCTAssertEqual(newVisit.gazetteerID, original.gazetteerID)
        XCTAssertEqual(newVisit.source, EntrySource.manual)
        XCTAssertEqual(newVisit.photoCount, 0)
        XCTAssertEqual(newVisit.startDate, date(2026, 5, 14))
        XCTAssertEqual(newVisit.presenceDays, [date(2026, 5, 14)])
        let pending = ICloudSyncRecovery.pendingAddedIDs(
            local: Set(rows.map(\.id)), cloud: Set([original.id]))
        XCTAssertEqual(pending, Set([newID]))

        let trips = Trip.group(rows)
        XCTAssertEqual(trips.count, 2)
        XCTAssertEqual(trips.sorted { $0.start < $1.start }.map(\.start),
                       [date(2025, 11, 21), date(2026, 5, 14)])
    }

    func testTripPhotoProjectionUsesExactOccurrenceDatesAndDoesNotMutateCandidates() {
        let inside = date(2026, 5, 14)
        let outside = date(2025, 11, 22)
        func photo(_ id: String, _ date: Date) -> ContributingPhoto {
            ContributingPhoto(
                assetID: id,
                meta: PhotoMeta(lat: 50.77, lon: 6.08, date: date, device: "iPhone",
                                altitude: nil, speed: nil, screenshot: false, edited: false))
        }
        let candidates = [photo("old", outside), photo("new", inside), photo("new", inside)]
        let before = candidates.map(\.assetID)

        let result = TripPhotoProjection.photos(
            candidates, from: inside, through: inside)

        XCTAssertEqual(result.map(\.assetID), ["new"])
        XCTAssertEqual(candidates.map(\.assetID), before)
    }

    func testJourneyProjectionShowsAirportDistanceAndClearlyEstimatedTime() {
        let berlin = PlaceMark(
            status: .visited, kind: .airport, gazetteerID: "BER", name: "Berlin Brandenburg",
            latitude: 52.3667, longitude: 13.5033, countryISO2: "DE", source: .manual)
        let rome = PlaceMark(
            status: .visited, kind: .airport, gazetteerID: "FCO", name: "Rome Fiumicino",
            latitude: 41.8003, longitude: 12.2389, countryISO2: "IT", source: .manual)

        let leg = try! XCTUnwrap(TripJourneyProjection.legs([berlin, rome]).first)
        XCTAssertEqual(leg.distanceKilometers, 1_177, accuracy: 25)
        XCTAssertNotNil(leg.estimatedFlightSeconds)
        XCTAssertNil(TripJourneyProjection.legs([berlin]).first)
    }

    func testJourneyProjectionPrefersAirportSequenceOverDuplicateCityRows() throws {
        let berlin = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            latitude: 52.52, longitude: 13.405, countryISO2: "DE", source: .manual)
        let berlinAirport = PlaceMark(
            status: .visited, kind: .airport, gazetteerID: "BER", name: "Berlin Brandenburg",
            latitude: 52.3667, longitude: 13.5033, countryISO2: "DE", source: .manual)
        let rome = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "3169070", name: "Rome",
            latitude: 41.9028, longitude: 12.4964, countryISO2: "IT", source: .manual)
        let romeAirport = PlaceMark(
            status: .visited, kind: .airport, gazetteerID: "FCO", name: "Rome Fiumicino",
            latitude: 41.8003, longitude: 12.2389, countryISO2: "IT", source: .manual)

        let legs = TripJourneyProjection.legs([berlin, berlinAirport, rome, romeAirport])

        let leg = try XCTUnwrap(legs.first)
        XCTAssertEqual(legs.count, 1)
        XCTAssertEqual(leg.fromName, "Berlin Brandenburg")
        XCTAssertEqual(leg.toName, "Rome Fiumicino")
        XCTAssertNotNil(leg.estimatedFlightSeconds)
    }

    func testCountryAreaIsBundledAndPopulationAndCapitalRemainCorrect() throws {
        let facts = try XCTUnwrap(GazetteerService.shared.countryTravelFacts(iso2: "DE"))
        XCTAssertEqual(try XCTUnwrap(facts.areaSquareKilometers), 357_021, accuracy: 1)
        XCTAssertGreaterThan(try XCTUnwrap(facts.population), 80_000_000)
        XCTAssertEqual(facts.capital, "Berlin")
    }

    private struct LegacyStyle: Codable {
        var backgroundTop: String
        var backgroundBottom: String
        var accent: String
        var text: String
        var layout: WidgetPresentationLayout
    }

    private struct LegacyPreferences: Codable {
        var mapStats: LegacyStyle
        var travelClock: LegacyStyle
        var achievements: LegacyStyle
        var travelStats: LegacyStyle
        var nextDestination: LegacyStyle
        var travelClockPlaceIDs: [String]
    }

    func testLegacyWidgetColorsGainIndependentVisibleLandWithoutReset() throws {
        let style = LegacyStyle(
            backgroundTop: "111111FF", backgroundBottom: "222222FF",
            accent: "ABCDEFff".uppercased(), text: "EEEEEEFF", layout: .visual)
        let legacy = LegacyPreferences(
            mapStats: style, travelClock: style, achievements: style,
            travelStats: style, nextDestination: style,
            travelClockPlaceIDs: ["one", "two"])

        let decoded = try JSONDecoder().decode(
            WidgetCustomizationPreferences.self, from: JSONEncoder().encode(legacy))

        XCTAssertEqual(decoded.mapStats.backgroundBottom, "222222FF")
        XCTAssertEqual(decoded.mapStats.accent, "ABCDEFFF")
        XCTAssertEqual(decoded.mapStats.layout, .visual)
        XCTAssertEqual(decoded.mapStats.unvisitedLand, "687386FF")
        XCTAssertNotEqual(decoded.mapStats.unvisitedLand, decoded.mapStats.backgroundBottom)
        XCTAssertEqual(decoded.travelClockPlaceIDs, ["one", "two"])
    }

    func testLargeClockSelectionSupportsSixWithoutChangingMediumLimit() {
        let candidates = (0..<8).map { index in
            WidgetClockCity(
                id: "city-\(index)", name: "City \(index)", abbreviation: "C\(index)",
                countryISO2: "DE", timeZoneIdentifier: "Europe/Berlin",
                latitude: Double(index), longitude: Double(index))
        }
        let instant = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(TravelClockWidgetProjection.selection(
            from: candidates, at: instant).count, 3)
        XCTAssertEqual(TravelClockWidgetProjection.selection(
            from: candidates, at: instant, count: 6).count, 6)
    }

    func test_feedbackPhotoAndWidgetProjectionPerformance() {
        let tiers: [(BenchFixtures.Tier, Int, Int)] = [
            (.small, 5_000, 8), (.medium, 50_000, 4), (.stress, 180_000, 2)
        ]
        for (tier, count, iterations) in tiers where BenchTiers.includes(tier) {
            let base = date(2026, 5, 14)
            var anchors: [(lat: Double, lon: Double)] = []
            for index in 0..<120 {
                anchors.append((
                    lat: -50.0 + Double(index % 50) * 2.0,
                    lon: -170.0 + Double(index % 100) * 3.4))
            }
            var points: [LocatedPoint] = []
            points.reserveCapacity(count)
            for index in 0..<count {
                let anchor = anchors[index % anchors.count]
                points.append(LocatedPoint(
                    lat: anchor.lat + Double(index % 7) * 0.001,
                    lon: anchor.lon + Double(index % 5) * 0.001,
                    date: base.addingTimeInterval(Double(index % 30) * 86_400),
                    city: nil, state: nil, country: nil))
            }
            var clusters: [PhotoCluster] = []
            Bench.measure(
                "feedback.finePhotoClustering@\(tier.rawValue)",
                op: "feedback.finePhotoClustering", tier: tier,
                iterations: iterations
            ) {
                clusters = ImportEngine.photoCityClusters(points)
            }
            XCTAssertGreaterThanOrEqual(clusters.count, 50)
            XCTAssertLessThan(clusters.count, count)
            XCTAssertEqual(clusters.reduce(0) { $0 + $1.count }, count)

            let meta = PhotoMeta(
                lat: 50.77, lon: 6.08, date: base, device: nil,
                altitude: nil, speed: nil, screenshot: false, edited: false)
            let photos = (0..<count).map {
                ContributingPhoto(assetID: "asset-\($0)", meta: meta)
            }
            var filtered: [ContributingPhoto] = []
            Bench.measure(
                "feedback.tripPhotoProjection@\(tier.rawValue)",
                op: "feedback.tripPhotoProjection", tier: tier,
                iterations: iterations
            ) {
                filtered = TripPhotoProjection.photos(photos, from: base, through: base)
            }
            XCTAssertEqual(filtered.count, count)
        }
    }
}
