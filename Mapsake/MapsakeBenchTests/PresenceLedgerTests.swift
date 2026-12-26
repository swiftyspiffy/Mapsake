import XCTest
@testable import Mapsake

@MainActor
final class PresenceLedgerTests: XCTestCase {
    func testSparseEvidenceOverlapsAndUndatedTotals() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        func date(_ d: Int) -> Date { TripPlanDate(year: 2026, month: 3, day: d).date(calendar: cal)! }
        func mark(_ status: TravelStatus, _ iso: String) -> PlaceMark {
            PlaceMark(status: status, kind: .city, name: "Test", countryISO2: iso, startDate: date(7), endDate: date(9))
        }
        let sparse = mark(.visited, "US")
        sparse.source = .photo
        sparse.presenceDays = [date(1), date(23)]
        let home = mark(.lived, "US")
        let value = mark(.visited, "US")
        value.dayCountOverride = 20
        let planned = mark(.next, "US")
        planned.endDate = date(11)
        let ledger = PresenceLedger(iso: "US", marks: [sparse, home, mark(.visited, "CA"), value, planned],
            plans: [], end: date(30), length: 30, preview: date(10)...date(12), calendar: cal)
        XCTAssertEqual(ledger.undated, [20])
        XCTAssertEqual(ledger.recorded, 5)
        XCTAssertEqual(ledger.projected, 8)
        XCTAssertEqual(ledger.days[cal.startOfDay(for: date(8))], .lived)
        XCTAssertEqual(ledger.days[cal.startOfDay(for: date(11))], .next)
        XCTAssertNil(ledger.days[cal.startOfDay(for: date(13))])
        let csv = String(decoding: ledger.csv, as: UTF8.self)
        XCTAssertTrue(csv.contains("US,2026-03-12,preview"))
        XCTAssertTrue(csv.contains("US,2026-03-14,unknown"))
        XCTAssertEqual(csv.components(separatedBy: "\r\n").count, 32)
    }

    func testItineraryOnlyAddsTheDayInThisCountry() throws {
        var plan = TripPlan()
        plan.firstDay = TripPlanDate(year: 2026, month: 11, day: 1)
        let place = try XCTUnwrap(GazetteerService.shared.country(iso2: "JP"))
        plan.days = [TripPlanDay(), TripPlanDay(stops: [TripPlanStop(title: place.name, place: place)])]
        let first = try XCTUnwrap(plan.firstDay?.date())
        let last = try XCTUnwrap(plan.lastDay?.date())
        let next = PlaceMark(status: .next, kind: .country, gazetteerID: "JP", name: "Japan",
                             countryISO2: "JP", startDate: first, endDate: last)
        plan.nextDates = .init(start: first, end: last, markIDs: [next.id])
        let ledger = PresenceLedger(iso: "JP", marks: [next], plans: [plan], end: last, length: 30)
        XCTAssertEqual(ledger.projected, 1)
        XCTAssertEqual(ledger.recorded, 0)
    }

    func testLocalDatesAgreeWithPassportNearMidnightAndDST() throws {
        for zone in ["America/Los_Angeles", "Europe/London", "Pacific/Kiritimati"] {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            let start = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 3, day: 28)))
            let end = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 3, day: 30, hour: 23)))
            let stay = PlaceMark(status: .lived, kind: .country, name: "Test", countryISO2: "GB",
                                  startDate: start, endDate: end)
            let ledger = PresenceLedger(iso: "GB", marks: [stay], plans: [], end: end, length: 30, calendar: cal)
            XCTAssertEqual(VisitDuration.country([stay], calendar: cal).total, ledger.recorded, zone)
            XCTAssertEqual(ledger.recorded, 3)
        }
    }
}
