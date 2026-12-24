import XCTest
import MapKit
@testable import Mapsake

@MainActor
final class FlightTimeZoneTests: XCTestCase {
    private func date(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value)!
    }

    func testArrivalUsesElapsedTimeAcrossDSTAndTheDateLine() throws {
        for (departure, hours, origin, destination, expectedOffset) in [
            ("2026-03-29T00:30:00Z", 2.0, "Europe/Berlin", "Europe/Berlin", 120),
            ("2026-10-25T00:30:00Z", 2.0, "Europe/Berlin", "Europe/Berlin", 60),
            ("2026-09-26T18:00:00Z", 10.0, "America/Los_Angeles", "Asia/Tokyo", 540),
            ("2026-09-26T18:00:00Z", 8.0, "Pacific/Auckland", "Pacific/Honolulu", -600),
            ("2026-09-26T18:00:00Z", 3.0, "Asia/Kolkata", "Asia/Kathmandu", 345),
        ] {
            let result = try XCTUnwrap(FlightTimeZoneEngine.arrival(
                departure: date(departure), durationMinutes: hours * 60,
                origin: TimeZone(identifier: origin), destination: TimeZone(identifier: destination)))
            XCTAssertEqual(result.arrival.timeIntervalSince(result.departure), hours * 3600, accuracy: 0.001)
            XCTAssertEqual(result.arrivalOffsetMinutes, expectedOffset)
            XCTAssertEqual(result.departureOffsetMinutes,
                           TimeZone(identifier: origin)!.secondsFromGMT(for: date(departure)) / 60)
        }
    }

    func testArrivalRejectsUnknownZonesAndInvalidDurationsRatherThanGuessingUTC() {
        let now = date("2026-09-26T18:00:00Z")
        for minutes in [-1.0, .nan, .infinity, 100_000] {
            XCTAssertNil(FlightTimeZoneEngine.arrival(departure: now, durationMinutes: minutes,
                                                     origin: .gmt, destination: .gmt))
        }
        XCTAssertNil(FlightTimeZoneEngine.arrival(departure: now, durationMinutes: 60,
                                                 origin: nil, destination: .gmt))
        XCTAssertNil(FlightTimeZoneEngine.arrival(departure: now, durationMinutes: 60,
                                                 origin: .gmt, destination: nil))
    }

    func testClockStringsUseAirportZonesRatherThanTheDeviceZone() throws {
        let instant = date("2026-09-26T18:00:00Z")
        let locale = Locale(identifier: "en_GB")
        let seattle = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let tokyo = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let origin = FlightTimeZoneEngine.clock(instant, in: seattle, locale: locale)
        let destination = FlightTimeZoneEngine.clock(instant, in: tokyo, locale: locale)
        XCTAssertTrue(origin.contains("11:00"), origin)
        XCTAssertTrue(origin.contains("26"), origin)
        XCTAssertTrue(destination.hasSuffix(" 3:00") || destination.hasSuffix(" 03:00"), destination)
        XCTAssertTrue(destination.contains("27"), destination)
        XCTAssertNotEqual(origin, destination)
    }

    func testOffshoreApproximationCannotPretendToBeAnAirportCivilTimeZone() {
        let unknown = FlightToolAirport(iata: "ZZZ", name: "Offshore fixture", city: "",
                                       countryISO2: nil, latitude: 0, longitude: -150)
        XCTAssertTrue(FlightTimeZoneEngine.airportZones([unknown]).isEmpty)
        XCTAssertTrue(FlightTimeZoneEngine.airportZones([]).isEmpty)
    }

    func testCrossingDateLineCanArriveOnADifferentLocalDayWithoutNegativeDuration() throws {
        let origin = try XCTUnwrap(TimeZone(identifier: "Pacific/Auckland"))
        let destination = try XCTUnwrap(TimeZone(identifier: "Pacific/Honolulu"))
        let result = try XCTUnwrap(FlightTimeZoneEngine.arrival(
            departure: date("2026-09-26T18:00:00Z"), durationMinutes: 480,
            origin: origin, destination: destination))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = origin
        XCTAssertEqual(calendar.component(.day, from: result.departure), 27)
        calendar.timeZone = destination
        XCTAssertEqual(calendar.component(.day, from: result.arrival), 26)
        XCTAssertEqual(calendar.component(.hour, from: result.arrival), 16)
        XCTAssertEqual(result.arrival.timeIntervalSince(result.departure), 28_800)
    }

    func testAirportZonesCoverContinentsFractionalOffsetsAndNeverChangeUserData() throws {
        let manual = PlaceMark(status: .visited, kind: .airport, gazetteerID: "FRA",
                              name: "My airport", note: "Keep this note", source: .manual)
        let before = BackupService.MarkDTO(manual)
        let codes = ["FRA", "FCO", "LHR", "SEA", "JFK", "NRT", "KTM", "SYD", "AKL"]
        let airports = try codes.map { try XCTUnwrap(FlightDistanceProjection.airport(iata: $0)) }
        let zones = FlightTimeZoneEngine.airportZones(airports)
        XCTAssertEqual(zones.count, airports.count)
        let winter = date("2026-01-15T12:00:00Z")
        let expected = [60, 60, 0, -480, -300, 540, 345, 660, 780]
        for (airport, offset) in zip(airports, expected) {
            XCTAssertEqual(zones[airport.id]?.secondsFromGMT(for: winter), offset * 60, airport.id)
        }
        XCTAssertEqual(BackupService.MarkDTO(manual), before)
        XCTAssertEqual(airports.map(\.iata), codes)
    }

    func testRendererBatchesZonesAndDoesNotRebuildUnchangedGeometry() throws {
        let airports = try ["SEA", "NRT"].map { try XCTUnwrap(FlightDistanceProjection.airport(iata: $0)) }
        let route = FlightDistanceProjection.route(airports: airports, roundTrip: false)
        let now = date("2026-09-26T18:00:00Z")
        TimeZoneGeometryStore.shared.loadIfNeeded()
        let zones = TimeZoneGeometryStore.shared.zones
        let colors = AtlasTimeZoneEngine.colors(zones: zones, at: now)
        let renderer = FlightTimeZoneMap.Coordinator()
        let map = MKMapView()
        renderer.update(map, route: route, colors: colors)
        let original = map.overlays.map(ObjectIdentifier.init)
        XCTAssertEqual(map.annotations.count, 2)
        XCTAssertTrue(map.overlays.contains { $0 is MKGeodesicPolyline })
        XCTAssertLessThanOrEqual(map.overlays.count, 25)
        renderer.update(map, route: route, colors: colors)
        XCTAssertEqual(map.overlays.map(ObjectIdentifier.init), original)
        renderer.update(map, route: route, colors: [:])
        XCTAssertEqual(map.overlays.count, 1, "Turning zones off must retain the route")
        renderer.update(map, route: route, colors: colors)
        XCTAssertLessThanOrEqual(map.overlays.count, 25)
        XCTAssertEqual(map.annotations.count, 2)
        Bench.measure("tools.flightMapStable@small", op: "tools.flightMapStable",
                      tier: .small, iterations: 10, batch: 100) {
            renderer.update(map, route: route, colors: colors)
        }
    }

    func testFlightTimeZoneProjectionBenchmark() throws {
        let airports = try ["SEA", "NRT", "FRA", "FCO", "LHR", "JFK", "KTM", "SYD", "AKL", "HNL", "YYZ", "SIN"]
            .map { try XCTUnwrap(FlightDistanceProjection.airport(iata: $0)) }
        TimeZoneGeometryStore.shared.loadIfNeeded()
        Bench.measure("tools.flightTimeZones@small", op: "tools.flightTimeZones", tier: .small, iterations: 10) {
            XCTAssertEqual(FlightTimeZoneEngine.airportZones(airports).count, airports.count)
        }
    }
}
