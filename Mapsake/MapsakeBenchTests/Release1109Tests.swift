import XCTest
import SwiftData
@testable import Mapsake

@MainActor
final class Release1109Tests: XCTestCase {
    private func city(_ name: String, id: String, country: String) -> PlaceMark {
        PlaceMark(status: .visited, kind: .city, gazetteerID: id, name: name,
                  countryISO2: country, source: .manual)
    }

    func testWorldClockResolvesVisitedCitiesAcrossEveryPopulatedContinentWithoutMutation() throws {
        let marks = [
            city("New York City", id: "5128581", country: "US"),
            city("Toronto", id: "6167865", country: "CA"),
            city("Berlin", id: "2950159", country: "DE"),
            city("Tokyo", id: "1850147", country: "JP"),
            city("Cape Town", id: "3369157", country: "ZA"),
            city("Sydney", id: "2147714", country: "AU"),
            city("São Paulo", id: "3448439", country: "BR"),
        ]
        let before = marks.map(BackupService.MarkDTO.init)

        let entries = WorldClockEngine.entries(from: marks)
        let zones = Dictionary(uniqueKeysWithValues: entries.map { ($0.countryISO2, $0.timeZone.identifier) })

        XCTAssertEqual(zones["US"], "America/New_York")
        XCTAssertEqual(zones["CA"], "America/Toronto")
        XCTAssertEqual(zones["DE"], "Europe/Berlin")
        XCTAssertEqual(zones["JP"], "Asia/Tokyo")
        XCTAssertEqual(zones["ZA"], "Africa/Johannesburg")
        XCTAssertEqual(zones["AU"], "Australia/Sydney")
        XCTAssertEqual(zones["BR"], "America/Sao_Paulo")
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before,
                       "building clocks must be a read-only projection of user places")
    }

    func testWorldClockExcludesFutureAndNonCityRowsAndDeduplicatesCities() {
        let berlin = city("Berlin", id: "2950159", country: "DE")
        let duplicate = city("Berlin", id: "2950159", country: "DE")
        duplicate.source = .photo
        let future = city("Tokyo", id: "1850147", country: "JP")
        future.status = .next
        let country = PlaceMark(status: .visited, kind: .country, gazetteerID: "DE",
                                name: "Germany", countryISO2: "DE", source: .manual)

        let entries = WorldClockEngine.entries(from: [berlin, duplicate, future, country])

        XCTAssertEqual(entries.map(\.gazetteerID), ["2950159"])
    }

    func testWorldClockCalculatesRealDSTOffsets() throws {
        let berlin = try XCTUnwrap(WorldClockEngine.entries(
            from: [city("Berlin", id: "2950159", country: "DE")]
        ).first)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let winter = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: 12)))
        let summer = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 7, day: 15, hour: 12)))

        XCTAssertEqual(berlin.timeZone.secondsFromGMT(for: winter), 3_600)
        XCTAssertEqual(berlin.timeZone.secondsFromGMT(for: summer), 7_200)
    }

    func testBenchmarkFixtureIncludesGlobalResolvableClocks() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = BenchFixtures.seed(into: context, tier: .small)
        let controller = MarkController()
        controller.configure(context: context, profile: profile)
        BenchWorld.retain(controller)

        let zones = Dictionary(uniqueKeysWithValues: WorldClockEngine.entries(from: controller.marks)
            .map { ($0.countryISO2, $0.timeZone.identifier) })

        XCTAssertEqual(zones["US"], "America/New_York")
        XCTAssertEqual(zones["CA"], "America/Toronto")
        XCTAssertEqual(zones["DE"], "Europe/Berlin")
        XCTAssertEqual(zones["JP"], "Asia/Tokyo")
        XCTAssertEqual(zones["ZA"], "Africa/Johannesburg")
        XCTAssertEqual(zones["AU"], "Australia/Sydney")
        XCTAssertEqual(zones["BR"], "America/Sao_Paulo")
    }
}
