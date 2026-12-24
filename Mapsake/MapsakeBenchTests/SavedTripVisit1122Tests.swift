import XCTest
@testable import Mapsake

@MainActor
final class SavedTripVisit1122Tests: XCTestCase {
    func testPastTripsAppearWithoutRewritingExistingPlaceDatesOrNotes() {
        for country in ["DE", "IT", "JP", "NZ"] {
            let recent = Date(timeIntervalSince1970: 1_780_000_000)
            let old = recent.addingTimeInterval(-365 * 86_400)
            let city = PlaceMark(status: .visited, kind: .city, name: "Repeat visit", countryISO2: country,
                                 startDate: recent, endDate: recent, note: "Handwritten", source: .manual)
            let past = SavedTrip(stopIDs: [city.id], title: "Earlier holiday", notes: "Keep", startDate: old,
                                 endDate: old.addingTimeInterval(86_400), independentDates: true)
            let before = BackupService.MarkDTO(city)
            let visits = SavedTripVisitProjection.byMarkID(marks: [city], savedTrips: [past])
            XCTAssertEqual(visits[city.id]?.map(\.start), [old])
            XCTAssertEqual(visits[city.id]?.map(\.tripID), [past.id])
            XCTAssertEqual(BackupService.MarkDTO(city), before)
            XCTAssertEqual(past.notes, "Keep")
        }
    }

    func testHiddenExcludedInvalidAndAlreadyRepresentedWindowsStayOutOfAdditionalDates() {
        let date = Date(timeIntervalSince1970: 1_780_000_000)
        let city = PlaceMark(status: .visited, kind: .city, name: "Visit", countryISO2: "DE",
                             startDate: date, endDate: date, source: .manual)
        let next = PlaceMark(status: .next, kind: .city, name: "Next", countryISO2: "JP", source: .manual)
        let earlier = date.addingTimeInterval(-86_400)
        let trips = [
            SavedTrip(stopIDs: [city.id], title: "Already shown", notes: "", startDate: date, endDate: date),
            SavedTrip(stopIDs: [city.id], title: "Hidden", notes: "", startDate: earlier, endDate: earlier, hiddenFromHistory: true),
            SavedTrip(stopIDs: [city.id], title: "Excluded", notes: "", startDate: earlier, endDate: earlier, excludedStopIDs: [city.id]),
            SavedTrip(stopIDs: [next.id], title: "Not visited", notes: "", startDate: earlier, endDate: earlier),
            SavedTrip(stopIDs: [city.id], title: "Undated", notes: ""),
        ]
        XCTAssertTrue(SavedTripVisitProjection.byMarkID(marks: [city, next], savedTrips: trips).isEmpty)
    }

    func testSavedVisitProjectionScalesWithoutMutationOrRepeatedLinearSearches() {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let count = tier == .small ? 100 : tier == .medium ? 1_000 : 10_000
            let date = Date(timeIntervalSince1970: 1_780_000_000)
            let marks = (0..<count).map {
                PlaceMark(status: .visited, kind: .city, name: "Stop \($0)", countryISO2: "DE", source: .manual)
            }
            let trips = marks.map { SavedTrip(stopIDs: [$0.id], title: "Past", notes: "Keep", startDate: date, endDate: date, independentDates: true) }
            var result: [UUID: [SavedTripVisitProjection.Visit]] = [:]
            Bench.measure("places.savedTripVisits@\(tier.rawValue)", op: "places.savedTripVisits", tier: tier, iterations: 5) {
                result = SavedTripVisitProjection.byMarkID(marks: marks, savedTrips: trips)
            }
            XCTAssertEqual(result.count, count)
            XCTAssertTrue(marks.allSatisfy { $0.startDate == nil && $0.note == nil })
        }
    }
}
