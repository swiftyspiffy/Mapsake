//
//  MaplightTests.swift
//  MapsakeBenchTests
//
//  Correctness and performance coverage for Maplight's privacy model, permanent origin store,
//  equal-area coverage calculation, and portable payload.
//

import SwiftData
import UIKit
import MapKit
import XCTest
@testable import Mapsake

@MainActor
final class MaplightTests: XCTestCase {
    private let generation = UUID(uuidString: "00000000-0000-4000-8000-00000000A110")!

    func testGeohashQuantizesAndNormalizesCoordinates() {
        let a = MaplightOrigin(
            latitude: 37.77490, longitude: -122.41940,
            source: .photos, date: Date(timeIntervalSince1970: 1_700_000_000))
        let b = MaplightOrigin(
            latitude: 37.77505, longitude: -122.41955,
            source: .immich, date: nil)

        XCTAssertEqual(a.geohash.count, 6)
        XCTAssertEqual(a.geohash, b.geohash)
        XCTAssertEqual(
            MaplightGeohash.encode(latitude: 0, longitude: 181, precision: 6),
            MaplightGeohash.encode(latitude: 0, longitude: -179, precision: 6))
        XCTAssertEqual(MaplightGeohash.center(of: a.geohash).latitude, 37.7737, accuracy: 0.01)
    }

    func testChunkCodecMergesSourcesAndKeepsEarliestDay() {
        let late = MaplightOrigin(
            latitude: 48.8566, longitude: 2.3522, source: .photos,
            date: Date(timeIntervalSince1970: 1_700_000_000))
        let early = MaplightOrigin(
            latitude: 48.8566, longitude: 2.3522, source: .immich,
            date: Date(timeIntervalSince1970: 1_500_000_000))
        let decoded = MaplightChunkCodec.decode(MaplightChunkCodec.encode([late, early]))

        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].sourceMask, MaplightSource.photos.rawValue | MaplightSource.immich.rawValue)
        XCTAssertEqual(decoded[0].earliestDay, early.earliestDay)
        XCTAssertEqual(MaplightChunkCodec.encode(decoded), MaplightChunkCodec.encode([early, late]))
    }

    func testAddedPlacesCanPowerMaplightAndBodyClockWithoutPhotos() async {
        let firstDate = ISO8601DateFormatter().date(from: "2024-01-02T12:00:00Z")!
        let secondDate = ISO8601DateFormatter().date(from: "2024-01-05T12:00:00Z")!
        let places = [
            BodyClockPlace(name: "San Francisco", latitude: 37.7749,
                           longitude: -122.4194, dates: [firstDate]),
            BodyClockPlace(name: "Tokyo", latitude: 35.6762,
                           longitude: 139.6503, dates: [secondDate]),
        ]
        let origins = places.map {
            MaplightOrigin(latitude: $0.latitude, longitude: $0.longitude,
                           source: .addedPlaces, date: $0.dates.first)
        }
        let snapshot = coverage(origins, .ten)
        let clock = await BodyClock.stats(
            homeLongitude: -122.4194, source: .addedPlaces, addedPlaces: places)

        XCTAssertEqual(snapshot.originCount, 2)
        XCTAssertEqual(snapshot.sourceBreakdown.first { $0.source == .addedPlaces }?.origins, 2)
        XCTAssertEqual(clock.daysTracked, 2)
        XCTAssertGreaterThan(clock.zonesCrossed, 0)
        XCTAssertEqual(clock.bandsVisited.count, 2)
    }

    func testBothSourceFeedsAtlasAndWidgetSnapshotWithAddedPlacesWhenThereAreNoPhotos() {
        let firstDate = ISO8601DateFormatter().date(from: "2024-01-02T12:00:00Z")!
        let manual = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "5391959",
            name: "San Francisco", latitude: 37.7749, longitude: -122.4194,
            countryISO2: "US", startDate: firstDate, endDate: firstDate,
            source: .manual)
        let imported = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "1850147",
            name: "Tokyo", latitude: 35.6762, longitude: 139.6503,
            countryISO2: "JP", startDate: firstDate, endDate: firstDate,
            source: .imported)

        let origins = MaplightInsightOrigins.selected(
            photoOrigins: [], marks: [manual, imported], source: .both)
        let snapshot = coverage(origins, .ten)

        XCTAssertEqual(origins.count, 2)
        XCTAssertEqual(Set(origins.flatMap(\.sources)), [.addedPlaces])
        XCTAssertEqual(snapshot.originCount, 2)
        XCTAssertGreaterThan(snapshot.generalizedCells.count, 0)
        XCTAssertEqual(Set(snapshot.countries.map(\.iso2)), ["JP", "US"])
    }

    func testHistoricalTimelineSnapshotsDoNotRetainDuplicateGeneralizedCellPayloads() {
        var origins: [MaplightOrigin] = []
        origins.reserveCapacity(2_000)
        for index in 0..<2_000 {
            let timestamp = TimeInterval(946_684_800) + TimeInterval(index * 86_400)
            origins.append(MaplightOrigin(
                latitude: -60 + Double(index % 120),
                longitude: -179 + Double((index * 17) % 358),
                source: .photos,
                date: Date(timeIntervalSince1970: timestamp)))
        }
        MaplightCoverageEngine.releaseMemoryCache()
        let current = MaplightCoverageEngine.calculate(
            origins: origins, generationID: generation, radius: .ten,
            includeTimeline: true)
        let historical = MaplightCoverageEngine.calculate(
            origins: origins, generationID: generation, radius: .ten,
            cutoffDay: MaplightDay.number(Date(timeIntervalSince1970: 1_104_537_600)),
            includeTimeline: false)

        XCTAssertFalse(current.generalizedCells.isEmpty,
                       "the current portable/widget snapshot still needs generalized cells")
        XCTAssertTrue(historical.generalizedCells.isEmpty,
                      "timeline-only cache entries must not duplicate the map payload per year")
        XCTAssertTrue(historical.timeline.isEmpty)
    }

    func testSourceSelectionDoesNotMutateOrPromoteUserMarks() {
        let id = UUID()
        let updatedAt = Date(timeIntervalSince1970: 1_700_000_123)
        let mark = PlaceMark(
            id: id, status: .lived, kind: .custom, name: "My place",
            subtitle: "hand entered", latitude: 48.8566, longitude: 2.3522,
            countryISO2: "FR", startDate: .distantPast, endDate: .distantFuture,
            note: "never rewrite", source: .manual, updatedAt: updatedAt)
        let before = BackupService.MarkDTO(mark)

        XCTAssertTrue(MaplightInsightOrigins.selected(
            photoOrigins: [], marks: [mark], source: .photos).isEmpty)
        XCTAssertEqual(MaplightInsightOrigins.selected(
            photoOrigins: [], marks: [mark], source: .addedPlaces).count, 1)

        XCTAssertEqual(BackupService.MarkDTO(mark), before)
        XCTAssertEqual(mark.id, id)
        XCTAssertEqual(mark.updatedAt, updatedAt)
    }

    func testCountryOnlyManualUserStillPowersMaplightWithoutInventingDuplicateOrigins() {
        let france = PlaceMark(
            status: .visited, kind: .country, gazetteerID: "FR", name: "France",
            latitude: 46.2276, longitude: 2.2137, countryISO2: "FR", source: .manual)
        let paris = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2988507", name: "Paris",
            latitude: 48.8566, longitude: 2.3522, countryISO2: "FR", source: .imported)

        XCTAssertEqual(MaplightInsightOrigins.selected(
            photoOrigins: [], marks: [france], source: .addedPlaces).count, 1)
        let hierarchy = MaplightInsightOrigins.selected(
            photoOrigins: [], marks: [france, paris], source: .addedPlaces)
        XCTAssertEqual(hierarchy.count, 1, "a country centroid must not duplicate its specific city")
        XCTAssertEqual(hierarchy.first?.geohash, MaplightOrigin(
            latitude: 48.8566, longitude: 2.3522, source: .addedPlaces, date: nil).geohash)
    }

    func testAddedPlacesBodyClockPerformance() throws {
        try XCTSkipUnless(BenchTiers.includes(.medium), "medium tier disabled for this run")
        let day: TimeInterval = 86_400
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let anchors = [
            ("San Francisco", 37.7749, -122.4194),
            ("Tokyo", 35.6762, 139.6503),
            ("London", 51.5072, -0.1276),
            ("Sydney", -33.8688, 151.2093),
        ]
        let places = (0..<400).map { index in
            let anchor = anchors[index % anchors.count]
            return BodyClockPlace(
                name: anchor.0, latitude: anchor.1, longitude: anchor.2,
                dates: [base.addingTimeInterval(Double(index) * day)])
        }
        var stats = BodyClockStats()
        Bench.measure("passport.bodyClock.addedPlaces@medium",
                      op: "passport.bodyClock.addedPlaces",
                      tier: .medium, iterations: 10, warmup: 1) {
            stats = BodyClock.uncachedStatsForBenchmark(
                homeLongitude: -122.4194, source: .addedPlaces, addedPlaces: places)
        }
        XCTAssertEqual(stats.daysTracked, 400)
        XCTAssertGreaterThan(stats.zonesCrossed, 0)
    }

    func testChunkMergeConvergesOnSmallestUUID() {
        let low = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
        let high = UUID(uuidString: "FFFFFFFF-FFFF-4FFF-8FFF-FFFFFFFFFFFF")!
        let first = MaplightOrigin(latitude: 35.6762, longitude: 139.6503,
                                   source: .photos, date: nil)
        let second = MaplightOrigin(latitude: 35.6762, longitude: 139.6503,
                                    source: .drive, date: Date(timeIntervalSince1970: 900_000_000))
        let merged = MaplightChunkMerge.merged([
            (id: high, origins: [first], createdAt: .now, updatedAt: .now),
            (id: low, origins: [second], createdAt: .distantPast, updatedAt: .now),
        ])

        XCTAssertEqual(merged?.id, low)
        XCTAssertEqual(merged?.origins.first?.sourceMask,
                       MaplightSource.photos.rawValue | MaplightSource.drive.rawValue)
        XCTAssertEqual(merged?.origins.first?.earliestDay, second.earliestDay)
    }

    func testDiscoveriesArePermanentUntilGenerationChanges() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profileID = UUID()
        let origin = MaplightOrigin(latitude: 51.5074, longitude: -0.1278,
                                    source: .photos, date: .now)

        XCTAssertEqual(MaplightRepository.discover(
            [origin], context: context, profileID: profileID, generationID: generation), 1)
        XCTAssertEqual(MaplightRepository.discover(
            [], context: context, profileID: profileID, generationID: generation), 0)
        XCTAssertEqual(MaplightRepository.origins(
            context: context, profileID: profileID, generationID: generation), [origin])

        let replacement = UUID()
        XCTAssertTrue(MaplightRepository.origins(
            context: context, profileID: profileID, generationID: replacement).isEmpty)
        MaplightRepository.pruneInactiveGenerations(
            context: context, profileID: profileID, keeping: replacement)
        XCTAssertTrue(try context.fetch(FetchDescriptor<MaplightChunk>()).isEmpty)
    }

    func testRevealIntervalsWrapAcrossAntimeridian() {
        var intervals: [MaplightCoverageEngine.ColumnInterval] = []
        MaplightCoverageEngine.forEachColumnInterval(
            longitudeRadians: 179.9 * .pi / 180, delta: 1 * .pi / 180, columns: 360) { intervals.append($0) }

        XCTAssertEqual(intervals.count, 2)
        XCTAssertTrue(intervals.contains { $0.start == 0 })
        XCTAssertTrue(intervals.contains { $0.end == 359 })
    }

    func testCoverageIsMonotonicDeduplicatedAndExcludesOcean() {
        let paris = MaplightOrigin(latitude: 48.8566, longitude: 2.3522,
                                   source: .photos, date: .now)
        let duplicate = MaplightOrigin(latitude: 48.8566, longitude: 2.3522,
                                       source: .immich, date: .now)
        let ocean = MaplightOrigin(latitude: 0, longitude: 0, source: .photos, date: .now)

        let five = coverage([paris], .five)
        let ten = coverage([paris], .ten)
        let fifteen = coverage([paris], .fifteen)
        let overlapped = coverage([paris, duplicate], .ten)
        let water = coverage([ocean], .fifteen)

        XCTAssertLessThanOrEqual(five.landSquareKilometers, ten.landSquareKilometers)
        XCTAssertLessThanOrEqual(ten.landSquareKilometers, fifteen.landSquareKilometers)
        XCTAssertEqual(overlapped.landSquareKilometers, ten.landSquareKilometers)
        XCTAssertEqual(water.landSquareKilometers, 0)
        XCTAssertTrue(ten.countries.contains { $0.iso2 == "FR" })
        XCTAssertGreaterThan(ten.continents["EU"] ?? 0, 0)
        XCTAssertLessThan(ten.landSquareKilometers, .pi * 10 * 10 + 20)
    }

    func testTimelineUsesEarliestDatesAndLeavesUndatedForAllTime() {
        let old = MaplightOrigin(
            latitude: 40.7128, longitude: -74.0060, source: .photos,
            date: ISO8601DateFormatter().date(from: "2018-03-01T12:00:00Z"))
        let recent = MaplightOrigin(
            latitude: 34.0522, longitude: -118.2437, source: .immich,
            date: ISO8601DateFormatter().date(from: "2024-06-01T12:00:00Z"))
        let undated = MaplightOrigin(latitude: 35.6762, longitude: 139.6503,
                                     source: .drive, date: nil)
        let snapshot = coverage([old, recent, undated], .ten)

        XCTAssertEqual(snapshot.timeline.map(\.year), [2018, 2024])
        XCTAssertEqual(snapshot.timeline.first?.origins, 1)
        XCTAssertEqual(snapshot.timeline.last?.origins, 2)
        XCTAssertEqual(snapshot.originCount, 3)
    }

    /// Independent check of the one-pass engine: every 2 km cell is tested directly against every
    /// reveal circle, and remembers the first year that lit it.
    func testCoverageAndTimelineMatchABruteForceCellCount() throws {
        struct Grid: Decodable {
            var cellKilometers: Double, columns: Int, rows: Int, earthLandSquareKilometers: Double
            var countries: [String], rowOffsets: [Int], spans: [Int]
        }
        let grid = try JSONDecoder().decode(
            Grid.self, from: BundledMapData.load("maplight-land-grid-v1.json"))
        let calendar = Calendar(identifier: .gregorian)
        let origins = MaplightOriginMerge.union(timelineOrigins(160, years: 6))
        let years = Set(origins.compactMap(\.earliestDate).map { calendar.component(.year, from: $0) }).sorted()
        XCTAssertEqual(years.count, 6)
        XCTAssertTrue(origins.contains { $0.earliestDay == nil })

        for radius in [MaplightRadius.five, .fifteen] {
            let earthRadius = 6371.0088
            let cosDelta = cos(radius.kilometers / earthRadius)
            var litBy: [Int: [Int]] = [:]   // row -> first year index per column, Int.max when dark
            for origin in origins {
                let year = origin.earliestDate.flatMap {
                    years.firstIndex(of: calendar.component(.year, from: $0))
                } ?? years.count
                let lat0 = origin.coordinate.latitude * .pi / 180
                let lon0 = origin.coordinate.longitude * .pi / 180
                let sinLat0 = sin(lat0), cosLat0 = cos(lat0)
                let middle = Int((sinLat0 + 1) * earthRadius / grid.cellKilometers)
                let reach = Int(radius.kilometers / grid.cellKilometers) + 2
                for row in max(0, middle - reach)...min(grid.rows - 1, middle + reach) {
                    let sinLat = max(-1, min(1, (Double(row) + 0.5) * grid.cellKilometers / earthRadius - 1))
                    let cosLat = (1 - sinLat * sinLat).squareRoot()
                    var cells = litBy[row] ?? [Int](repeating: .max, count: grid.columns)
                    for column in 0..<grid.columns where cells[column] > year {
                        let lon = (Double(column) + 0.5) / Double(grid.columns) * 2 * .pi - .pi
                        if sinLat * sinLat0 + cosLat * cosLat0 * cos(lon - lon0) >= cosDelta {
                            cells[column] = year
                        }
                    }
                    litBy[row] = cells
                }
            }
            // [year][country]; the last entry is the undated origins.
            var firstLit = [[Int]](repeating: [Int](repeating: 0, count: grid.countries.count),
                                   count: years.count + 1)
            for (row, cells) in litBy {
                for span in grid.rowOffsets[row]..<grid.rowOffsets[row + 1] {
                    for column in grid.spans[span * 3 + 1]...grid.spans[span * 3 + 2] where cells[column] != .max {
                        firstLit[cells[column]][grid.spans[span * 3]] += 1
                    }
                }
            }

            let snapshot = coverage(origins, radius)
            let cellArea = grid.cellKilometers * grid.cellKilometers
            var total = [Int](repeating: 0, count: grid.countries.count)
            XCTAssertEqual(snapshot.timeline.map(\.year), years)
            for (index, row) in snapshot.timeline.enumerated() {
                for country in total.indices { total[country] += firstLit[index][country] }
                XCTAssertGreaterThan(firstLit[index].reduce(0, +), 0)
                XCTAssertEqual(row.squareKilometers, Double(total.reduce(0, +)) * cellArea, "\(row.year)")
                XCTAssertEqual(row.countries, total.filter { $0 > 0 }.count, "\(row.year)")
                XCTAssertEqual(row.landPercent, row.squareKilometers / grid.earthLandSquareKilometers * 100)
            }
            for country in total.indices { total[country] += firstLit[years.count][country] }
            let expected = Dictionary(uniqueKeysWithValues: total.enumerated().filter { $0.element > 0 }
                .map { (grid.countries[$0.offset], Double($0.element) * cellArea) })
            XCTAssertEqual(Dictionary(uniqueKeysWithValues: snapshot.countries.map { ($0.iso2, $0.squareKilometers) }),
                           expected)
            XCTAssertEqual(snapshot.landSquareKilometers, expected.values.reduce(0, +))
        }
    }

    func testEveryTimelineYearMatchesCoverageCutOffAtThatYear() throws {
        let origins = timelineOrigins(5_000, years: 20)
        for radius in MaplightRadius.allCases {
            let timeline = coverage(origins, radius).timeline
            XCTAssertEqual(timeline.count, 20)
            for row in timeline {
                let snapshot = MaplightCoverageEngine.calculate(
                    origins: origins, generationID: generation, radius: radius,
                    cutoffDay: try XCTUnwrap(MaplightDay.endOfYear(row.year)), includeTimeline: false)
                XCTAssertEqual(row, MaplightYearSnapshot(
                    year: row.year, squareKilometers: snapshot.landSquareKilometers,
                    landPercent: snapshot.earthLandPercent, countries: snapshot.countriesLit,
                    origins: snapshot.originCount))
            }
        }
    }

    func testPortableAndLegacyPayloadsDecode() throws {
        let origin = MaplightOrigin(latitude: -33.8688, longitude: 151.2093,
                                    source: .photos, date: .now)
        let portable = MaplightPortableSnapshot(
            generationID: generation, radius: .fifteen, origins: [origin, origin])
        let roundTrip = try JSONDecoder().decode(
            MaplightPortableSnapshot.self, from: JSONEncoder().encode(portable))
        XCTAssertEqual(roundTrip.origins, [origin])
        XCTAssertEqual(roundTrip.radius, .fifteen)

        let legacyPublic = """
        {"id":"00000000-0000-4000-8000-000000000001","displayName":"Legacy","exportedAt":0,
        "lenses":[],"marks":[],"passport":{"worldDenominator":195,"continentsTotal":7,
        "totalPhotos":0,"longestStayDays":0,"lenses":[]},"achievements":[]}
        """.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        XCTAssertNil(try decoder.decode(PublicMapPayload.self, from: legacyPublic).maplight)
    }

    func testMaplightAchievementsRelockAtSmallerCoverage() {
        let world = BenchWorld.seededMarks(tier: .small)
        let unlocked = achievementSnapshot(area: 1_100)
        let relocked = achievementSnapshot(area: 900)

        let high = Achievements.all(
            source: world.marks, appState: BenchWorld.appState, trips: [], maplight: unlocked)
        let low = Achievements.all(
            source: world.marks, appState: BenchWorld.appState, trips: [], maplight: relocked)

        XCTAssertTrue(high.first { $0.id == "maplight-spark" }?.isUnlocked == true)
        XCTAssertTrue(low.first { $0.id == "maplight-spark" }?.isUnlocked == false)
    }

    func testMaplightPerformanceScalesToOneHundredThousandOrigins() throws {
        let cases: [(BenchFixtures.Tier, Int, Int)] = [
            (.small, 1_000, 5),
            (.medium, 10_000, 3),
            (.stress, 100_000, 1),
        ]
        for (tier, count, iterations) in cases where BenchTiers.includes(tier) {
            let input = fixtureOrigins(count)
            var encoded = Data()
            Bench.measure(
                "maplight.index@\(tier.rawValue)", op: "maplight.index",
                tier: tier, iterations: iterations
            ) {
                encoded = MaplightChunkCodec.encode(input)
            }
            XCTAssertEqual(encoded.count, 8 + count * 11)

            var snapshot = MaplightCoverageSnapshot.empty
            MaplightCoverageEngine.releaseMemoryCache()
            Bench.measure(
                "maplight.coverage@\(tier.rawValue)", op: "maplight.coverage",
                tier: tier, iterations: iterations
            ) {
                snapshot = MaplightCoverageEngine.calculate(
                    origins: input, generationID: generation, radius: .ten,
                    includeTimeline: false)
            }
            XCTAssertEqual(snapshot.originCount, count)

            // What the app runs after every refresh: the full calculation with a 20-year timeline.
            // A new generation per run misses the snapshot cache, which the scenario above hits.
            let dated = timelineOrigins(count, years: 20)
            Bench.measure(
                "maplight.timeline@\(tier.rawValue)", op: "maplight.coverage",
                tier: tier, iterations: max(3, iterations)
            ) {
                snapshot = MaplightCoverageEngine.calculate(
                    origins: dated, generationID: UUID(), radius: .ten)
            }
            XCTAssertEqual(snapshot.timeline.count, 20)

            let textureSize = tier == .stress
                ? CGSize(width: 256, height: 128)
                : CGSize(width: 512, height: 256)
            var texture: UIImage?
            Bench.measure(
                "maplight.texture@\(tier.rawValue)", op: "maplight.texture",
                tier: tier, iterations: 1, warmup: 0
            ) {
                texture = GlobeTextureRenderer.maplightTextures(
                    origins: input, radius: .ten, size: textureSize).emission
            }
            XCTAssertNotNil(texture)

            var renderedOverlay = false
            Bench.measure(
                "maplight.overlay@\(tier.rawValue)", op: "maplight.overlay",
                tier: tier, iterations: iterations, warmup: 0
            ) {
                autoreleasepool {
                    let overlay = MaplightFogOverlay(
                        origins: input, radius: .ten,
                        fogColor: UIColor(white: 0.025, alpha: 0.76),
                        increasedContrast: false)
                    let renderer = MaplightFogRenderer(overlay: overlay)
                    let side = 256
                    guard let context = CGContext(
                        data: nil, width: side, height: side,
                        bitsPerComponent: 8, bytesPerRow: side * 4,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    ) else { return }
                    let zoomScale = MKZoomScale(
                        CGFloat(side) / MKMapRect.world.size.width)
                    context.scaleBy(x: zoomScale, y: zoomScale)
                    renderer.draw(MKMapRect.world, zoomScale: zoomScale, in: context)
                    renderedOverlay = context.makeImage() != nil
                }
            }
            XCTAssertTrue(renderedOverlay)
        }
    }

    private func coverage(_ origins: [MaplightOrigin],
                          _ radius: MaplightRadius) -> MaplightCoverageSnapshot {
        MaplightCoverageEngine.calculate(
            origins: origins, generationID: generation, radius: radius)
    }

    private func achievementSnapshot(area: Double) -> MaplightCoverageSnapshot {
        MaplightCoverageSnapshot(
            generationID: generation, radius: .ten, cutoffDay: nil,
            landSquareKilometers: area, earthLandPercent: area / 1_489_400,
            countries: [], continents: [:], originCount: 1,
            sourceBreakdown: [], timeline: [], generalizedCells: [], calculatedAt: .now)
    }

    /// Overlapping clusters like a real library: home regions and trips, some revisited in several
    /// years, across the antimeridian and in the far north, with one origin in fifty undated.
    private func timelineOrigins(_ count: Int, years: Int) -> [MaplightOrigin] {
        let centers = [
            (40.71, -74.01), (37.77, -122.42), (51.51, -0.13), (48.86, 2.35), (52.52, 13.40),
            (35.68, 139.65), (-33.87, 151.21), (1.35, 103.82), (-16.80, 179.95), (78.22, 15.65),
            (50.45, 30.52), (64.15, -21.94), (-22.91, -43.17), (30.04, 31.24), (28.61, 77.21),
            (45.46, 9.19), (47.38, 8.54), (43.73, 7.42), (-1.29, 36.82), (19.43, -99.13),
        ]
        var state: UInt64 = 20
        func random() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(UInt64(1) << 53)
        }
        return (0..<count).map { index in
            // Squaring favors the first centers, so home regions overlap most.
            let choice = random() * random()
            let center = centers[Int(choice * Double(centers.count))]
            let spread = 0.1 + 0.9 * min(1, Double(count) / 20_000)
            let day = 30 + Int(random() * 300)
            let year = index % years
            return MaplightOrigin(
                latitude: center.0 + (random() - 0.5) * spread,
                longitude: center.1 + (random() - 0.5) * spread * 1.5,
                source: MaplightSource.allCases[index % MaplightSource.allCases.count],
                date: index % 50 == 49 ? nil : Date(timeIntervalSince1970:
                    1_136_073_600 + Double(year) * 365.25 * 86_400 + Double(day) * 86_400))
        }
    }

    private func fixtureOrigins(_ count: Int) -> [MaplightOrigin] {
        (0..<count).map { index in
            let column = index % 1_000
            let row = index / 1_000
            let latitude = -59.5 + Double(row) * 1.19
            let longitude = -179.8 + Double(column) * 0.3596
            return MaplightOrigin(
                latitude: latitude, longitude: longitude,
                source: MaplightSource.allCases[index % MaplightSource.allCases.count],
                date: Date(timeIntervalSince1970: TimeInterval(700_000_000 + index * 86_400)))
        }
    }
}
