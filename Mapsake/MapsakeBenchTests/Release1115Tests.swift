//
//  Release1115Tests.swift
//  MapsakeBenchTests
//
//  Regressions for repeated-visit Travel History report. All repairs in this file are
//  presentation-only: grouping and reference lookups must leave persisted travel data untouched.
//

import XCTest
@testable import Mapsake

final class Release1115Tests: XCTestCase {
    private let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    @MainActor
    func testLaterPhotoEvidenceDoesNotTurnAnOlderImportedVisitIntoOneLongTrip() {
        let november = date(2025, 11, 18)
        let january = date(2026, 1, 20)
        let march = date(2026, 3, 18)
        let mayStart = date(2026, 5, 9)
        let mayEnd = date(2026, 5, 10)
        let repeatedCity = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            countryISO2: "DE", startDate: november, endDate: mayEnd,
            presenceDays: [mayStart, mayEnd], photoCount: 2, source: .imported)
        let intermediate = [
            PlaceMark(status: .visited, kind: .city, gazetteerID: "2988507", name: "Paris",
                      countryISO2: "FR", startDate: january, endDate: january, source: .imported),
            PlaceMark(status: .visited, kind: .city, gazetteerID: "3169070", name: "Rome",
                      countryISO2: "IT", startDate: march, endDate: march, source: .imported),
        ]
        let marks = [repeatedCity] + intermediate
        let before = marks.map(BackupService.MarkDTO.init)

        let trips = Trip.group(marks).sorted { $0.start < $1.start }

        XCTAssertEqual(trips.count, 4)
        XCTAssertEqual(trips.map(\.start), [november, january, march, mayStart])
        XCTAssertEqual(trips.map { $0.stops.map(\.name) },
                       [["Berlin"], ["Paris"], ["Rome"], ["Berlin"]])
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before,
                       "splitting repeat visits must never repair or rewrite stored marks")
    }

    @MainActor
    func testSavedLaterVisitClaimsTheCorrectOccurrenceOfTheSameStoredPlace() throws {
        let november = date(2025, 11, 18)
        let may = date(2026, 5, 10)
        let berlin = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            countryISO2: "DE", startDate: november, endDate: may,
            presenceDays: [november, may], photoCount: 2, source: .photo)
        let savedMay = SavedTrip(
            stopIDs: [berlin.id], title: "Berlin again", notes: "Keep this note",
            startDate: may, endDate: may)
        let markBefore = BackupService.MarkDTO(berlin)
        let savedBefore = savedMay

        let trips = Trip.assemble(marks: [berlin], savedTrips: [savedMay])
            .sorted { $0.start < $1.start }

        XCTAssertEqual(trips.count, 2)
        XCTAssertEqual(trips.map(\.start), [november, may])
        XCTAssertNil(trips[0].saved)
        XCTAssertEqual(try XCTUnwrap(trips[1].saved).id, savedMay.id)
        XCTAssertEqual(trips[1].saved?.notes, "Keep this note")
        XCTAssertEqual(BackupService.MarkDTO(berlin), markBefore)
        XCTAssertEqual(savedMay, savedBefore)
    }

    func testReportedCapitalAirportsPreferTheMainPassengerAirport() throws {
        let paris = try XCTUnwrap(
            GazetteerService.shared.capitalAreaAirport(
                countryISO2: "FR", capitalCoordinate: (48.8566, 2.3522)))
        let singapore = try XCTUnwrap(
            GazetteerService.shared.capitalAreaAirport(
                countryISO2: "SG", capitalCoordinate: (1.3521, 103.8198)))

        XCTAssertEqual(paris.rawID, "CDG")
        XCTAssertEqual(singapore.rawID, "SIN")
    }
}
