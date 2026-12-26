import SwiftData
import XCTest
@testable import Mapsake

@MainActor
final class FlightLogTests: XCTestCase {
    private func log(_ rows: String, radar: Bool = false, detect: Bool = true) throws -> FlightLog {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try rows.write(to: url, atomically: true, encoding: .utf8)
        return FlightLog(url, radar: radar, detect: detect)
    }

    private let roundTrip = """
        Date,Flight,From,To
        2026-04-08,4,DOH,LHR
        2026-04-08,3,SIN,DOH
        2026-04-01,2,DOH,SIN
        2026-04-01,1,LHR,DOH
        2026-04-01,1,LHR,DOH
        """

    func testReturnJourneyAndRepeatImport() throws {
        var flights = try log(roundTrip)
        XCTAssertEqual(flights.legs.count, 4)
        XCTAssertEqual(flights.stops.map(\.route), ["LHR → DOH → SIN", "SIN → DOH → LHR"])
        let resolved = ImportEngine.resolve(flights.places, respectExclusions: false)
        let hub = try XCTUnwrap(resolved.first(where: { $0.gazetteerID == "DOH" }))
        XCTAssertTrue(hub.airportOnly)
        XCTAssertEqual(hub.days.count, 2)
        XCTAssertFalse(resolved.contains { $0.countryISO2 == "QA" })
        let plan = PlaceMark(status: .next, kind: .country, gazetteerID: "QA", name: "Qatar", countryISO2: "QA")
        XCTAssertTrue(ImportEngine.completedPlans(resolved, existing: [plan]).isEmpty)
        let db = BenchFixtures.makeInMemoryContainer()
        let context = db.mainContext
        let created = ImportEngine.merge(resolved, into: context, existing: [], profile: nil, source: .imported)
        let airport = try XCTUnwrap(created.first { $0.gazetteerID == "DOH" })
        XCTAssertNil(CanonicalPlaceResolver.effectiveCountryISO2(airport))
        flights.stops[1].choice = .visit
        try flights.stage(in: context)
        try context.save()
        var repeatLog = try log(roundTrip)
        try repeatLog.restore(in: context)
        XCTAssertEqual(repeatLog.stops.map(\.choice), [.connection, .visit])
        let visits = ImportEngine.resolve(repeatLog.places, respectExclusions: false)
        XCTAssertEqual(visits.first { $0.gazetteerID == "QA" }?.days.count, 1)
        ImportEngine.merge(visits, into: context, existing: created, profile: nil, source: .imported)
        XCTAssertEqual(airport.countryISO2, "QA")
        XCTAssertEqual(airport.presenceDays.count, 1)
        let manual = PlaceMark(status: .visited, kind: .airport, gazetteerID: "DOH", name: "Doha",
                               countryISO2: "QA", startDate: .distantPast, endDate: .distantPast)
        ImportEngine.merge([hub], into: context, existing: [manual], profile: nil, source: .imported)
        XCTAssertEqual(manual.endDate, .distantPast)
        XCTAssertTrue(manual.presenceDays.isEmpty)
    }

    func testDisabledAndUncertainFlights() throws {
        let ordinary = try log(roundTrip, detect: false)
        XCTAssertTrue(ordinary.stops.isEmpty)
        XCTAssertFalse(ordinary.places.contains(where: \.airportOnly))
        let uncertain = try log("""
            Date,From,To,Canceled
            2026-03-01,SFO,LHR,false
            2026-03-01,LGW,CDG,false
            ,CDG,FRA,false
            2026-03-01,LHR,SIN,true
            2026-03-02,LHR,SIN,false
            """)
        XCTAssertTrue(uncertain.stops.isEmpty)
        XCTAssertEqual(uncertain.places.count, 8)
    }

    func testTimedOvernightTransferAndLongStop() throws {
        let flights = try log("""
            Date,From,To,Dep time,Arr time
            2026-03-01,A (SFO/KSFO),B (LHR/EGLL),18:00,09:10
            2026-03-02,B (LHR/EGLL),C (CDG/LFPG),11:05,13:20
            2026-03-03,C (CDG/LFPG),D (FRA/EDDF),15:10,17:20
            """, radar: true)
        XCTAssertEqual(flights.stops.map(\.times), ["09:10 – 11:05"])
    }

    func testTimestampedGateTimesAndAmbiguousLoop() throws {
        let loop = try log("""
            Date,From,To
            2026-04-01,SFO,LHR
            2026-04-01,LHR,CDG
            2026-04-01,CDG,SFO
            """)
        XCTAssertTrue(loop.stops.isEmpty)
        let timed = try log("""
            Date,From,To,Gate Departure (Scheduled),Gate Arrival (Scheduled)
            2026-04-01,SFO,LHR,2026-04-01 16:00,2026-04-02 10:30
            2026-04-02,LHR,CDG,2026-04-02 12:00,2026-04-02 14:00
            """)
        XCTAssertEqual(timed.stops.first?.times, "10:30 – 12:00")
        XCTAssertEqual(timed.stops.first?.outbound.dateKey, "2026-04-02")
    }
}
