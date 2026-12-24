import CoreLocation
import SwiftData
import XCTest
@testable import Mapsake

@MainActor
final class Release1110Tests: XCTestCase {
    func testTimeZoneGeometryCoversTheWorldWithExplicitNorthAmericanAndEuropeanChecks() throws {
        let store = TimeZoneGeometryStore.shared
        store.loadIfNeeded()

        XCTAssertGreaterThanOrEqual(store.zones.count, 300)
        XCTAssertGreaterThanOrEqual(store.ringCount, 1_000)
        XCTAssertGreaterThanOrEqual(store.pointCount, 50_000)
        XCTAssertEqual(Set(store.zones.map(\.id)).count, store.zones.count)
        XCTAssertTrue(store.zones.allSatisfy { TimeZone(identifier: $0.id) != nil })
        XCTAssertEqual(store.timeZoneIdentifier(latitude: 40.7128, longitude: -74.0060),
                       "America/New_York")
        XCTAssertEqual(store.timeZoneIdentifier(latitude: 43.6532, longitude: -79.3832),
                       "America/Toronto")
        XCTAssertEqual(store.timeZoneIdentifier(latitude: 49.2827, longitude: -123.1207),
                       "America/Vancouver")
        XCTAssertEqual(store.timeZoneIdentifier(latitude: 52.5200, longitude: 13.4050),
                       "Europe/Berlin")
        XCTAssertEqual(store.timeZoneIdentifier(latitude: 38.7223, longitude: -9.1393),
                       "Europe/Lisbon")
        XCTAssertEqual(store.timeZoneIdentifier(latitude: 0, longitude: -150),
                       "Pacific/Honolulu")
        XCTAssertEqual(store.timeZoneIdentifier(latitude: 0, longitude: -30),
                       "Atlantic/South_Georgia")
    }

    func testTimeZoneGeometryCoordinatesStayValidAcrossTheDateLine() {
        let store = TimeZoneGeometryStore.shared
        store.loadIfNeeded()

        for zone in store.zones {
            for ring in zone.rings {
                XCTAssertGreaterThanOrEqual(ring.count, 3, zone.id)
                XCTAssertTrue(ring.allSatisfy {
                    $0.latitude.isFinite && (-90...90).contains($0.latitude)
                        && $0.longitude.isFinite && (-180...180).contains($0.longitude)
                }, zone.id)
                for (first, second) in zip(ring, ring.dropFirst())
                    where min(first.latitude, second.latitude) > -85 {
                    XCTAssertLessThanOrEqual(abs(first.longitude - second.longitude), 180,
                                             "date-line jump in \(zone.id)")
                }
            }
        }
    }

    func testTimeZoneGeometryRepresentsEveryPopulatedContinentAndFractionalOffsets() throws {
        let store = TimeZoneGeometryStore.shared
        store.loadIfNeeded()
        let anchors: [(Double, Double, String)] = [
            (-33.9249, 18.4241, "Africa/Johannesburg"),
            (35.6762, 139.6503, "Asia/Tokyo"),
            (27.7172, 85.3240, "Asia/Kathmandu"),
            (-33.8688, 151.2093, "Australia/Sydney"),
            (-23.5505, -46.6333, "America/Sao_Paulo"),
        ]
        for (latitude, longitude, expected) in anchors {
            XCTAssertEqual(store.timeZoneIdentifier(latitude: latitude, longitude: longitude),
                           expected)
        }

        let date = try utcDate(year: 2026, month: 8, day: 15, hour: 12)
        XCTAssertEqual(WorldTimeZoneMapEngine.offsetMinutes(
            at: date, in: try XCTUnwrap(TimeZone(identifier: "Asia/Kathmandu"))), 345)
        XCTAssertEqual(WorldTimeZoneMapEngine.localHour(
            at: date, in: try XCTUnwrap(TimeZone(identifier: "Asia/Kathmandu"))), 17)
        XCTAssertEqual(WorldTimeZoneMapEngine.offsetMinutes(
            at: date, in: try XCTUnwrap(TimeZone(identifier: "America/St_Johns"))), -150)
    }

    func testTimeZoneMapUsesRealDSTAndLocalDayPhases() throws {
        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let winter = try utcDate(year: 2026, month: 1, day: 15, hour: 12)
        let summer = try utcDate(year: 2026, month: 7, day: 15, hour: 12)

        XCTAssertEqual(WorldTimeZoneMapEngine.offsetMinutes(at: winter, in: berlin), 60)
        XCTAssertEqual(WorldTimeZoneMapEngine.offsetMinutes(at: summer, in: berlin), 120)
        XCTAssertEqual(WorldTimeZoneMapEngine.phase(at: winter, in: berlin), .day)
        XCTAssertEqual(WorldTimeZoneMapEngine.phase(
            at: try utcDate(year: 2026, month: 1, day: 15, hour: 2), in: berlin), .night)
    }

    func testManualOnlyClockMapProjectionPreservesEveryUserField() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Manual world-time map")
        let places = [
            manualCity("Toronto", id: "6167865", country: "CA", latitude: 43.6532,
                       longitude: -79.3832, note: "Family visit"),
            manualCity("Berlin", id: "2950159", country: "DE", latitude: 52.5200,
                       longitude: 13.4050, note: "Sample recommendation"),
            manualCity("Tokyo", id: "1850147", country: "JP", latitude: 35.6762,
                       longitude: 139.6503, note: "Added without photos"),
        ]
        for place in places { place.profile = profile; context.insert(place) }
        context.insert(profile)
        try context.save()
        let controller = MarkController()
        controller.configure(context: context, profile: profile)
        BenchWorld.retain(controller)
        let before = try UserDataSnapshot.capture(context)

        TimeZoneGeometryStore.shared.loadIfNeeded()
        let entries = WorldClockEngine.entries(from: controller.marks)
        let presentation = WorldTimeZoneMapEngine.presentation(
            entries: entries, zones: TimeZoneGeometryStore.shared.zones,
            at: try utcDate(year: 2026, month: 8, day: 15, hour: 12)
        )

        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(presentation.cityPins.count, 3)
        XCTAssertGreaterThanOrEqual(presentation.zonePhases.count, 300)
        XCTAssertEqual(presentation.zoneLocalHours.count, presentation.zonePhases.count)
        XCTAssertTrue(places.allSatisfy { $0.photoCount == 0 && $0.source == .manual })
        assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context))
    }

    func testWorldTimeMapGracefullyHandlesNoPhotosAndNoLocations() {
        TimeZoneGeometryStore.shared.loadIfNeeded()
        let presentation = WorldTimeZoneMapEngine.presentation(
            entries: [], zones: TimeZoneGeometryStore.shared.zones, at: .now
        )

        XCTAssertTrue(presentation.cityPins.isEmpty)
        XCTAssertGreaterThanOrEqual(presentation.zonePhases.count, 300)
    }

    func testWhatsNewKeepsTheFreshMinorCardAndCarriesTheUnreleasedFix() throws {
        // Historical content stays covered without pinning the current release to an old patch.
        let initialMinor = try XCTUnwrap(WhatsNew.releases.first { $0.patchVersion == "1.11.0" })
        XCTAssertEqual(initialMinor.patches.compactMap(\.version), ["1.11.0"])
        let release111 = WhatsNew.releases.filter {
            $0.patchVersion?.hasPrefix("1.11.") == true
        }
        XCTAssertTrue(release111.flatMap(\.items).contains {
            $0.title == String(localized: "A world-time map for your travels")
        })
        XCTAssertTrue(release111.flatMap(\.items).contains {
            $0.title == String(localized: "Repeat-visit edits stay separate")
        })
        XCTAssertFalse(WhatsNew.releases.contains { $0.patchVersion == "1.10.10" })
        XCTAssertTrue(WhatsNew.releases.contains { $0.patchVersion == "1.10.9" })
    }

    private func manualCity(_ name: String, id: String, country: String, latitude: Double,
                            longitude: Double, note: String) -> PlaceMark {
        PlaceMark(
            status: .visited, kind: .city, gazetteerID: id, name: name,
            latitude: latitude, longitude: longitude, countryISO2: country,
            startDate: Date(timeIntervalSince1970: 1_735_689_600), note: note,
            photoCount: 0, source: .manual
        )
    }

    private func utcDate(year: Int, month: Int, day: Int, hour: Int) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        return try XCTUnwrap(calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour
        )))
    }
}
