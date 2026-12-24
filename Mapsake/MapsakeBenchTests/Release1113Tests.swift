//
//  Release1113Tests.swift
//  MapsakeBenchTests
//
//  Regression coverage for country tabs, weather consent/units, widget customization, stronger
//  timezone contrast, destination suggestions, and split/merge trip durability report.
//

import SwiftData
import UIKit
import XCTest
@testable import Mapsake

final class Release1113Tests: XCTestCase {
    func testFlagPopulationDefersUnmarkedCountriesUntilAfterInitialRender() {
        let all: Set<String> = ["CA", "DE", "FR", "JP", "US"]
        let marked: Set<String> = ["DE", "US", "ZZ"]

        XCTAssertEqual(
            AtlasFlagPopulationPolicy.countryCodes(
                all: all, marked: marked, awaitingInitialContentRender: true),
            ["DE", "US"])
        XCTAssertEqual(
            AtlasFlagPopulationPolicy.countryCodes(
                all: all, marked: marked, awaitingInitialContentRender: false),
            all)
    }

    private struct LegacyWidgetPreferences: Codable {
        var mapStats: WidgetStylePreference
        var travelClock: WidgetStylePreference
        var achievements: WidgetStylePreference
        var travelStats: WidgetStylePreference
        var travelClockPlaceIDs: [String]
    }

    func testCountryTabsHideLoggedAndInfoOnlyWhenTheirDataIsUnavailable() {
        XCTAssertEqual(
            CountryStoryTabPolicy.available(
                isMarked: false, wikipediaEnabled: false, oecEnabled: false,
                stampsSupported: true),
            [.stamps, .travel]
        )
        XCTAssertEqual(
            CountryStoryTabPolicy.available(
                isMarked: true, wikipediaEnabled: true, oecEnabled: false,
                stampsSupported: true),
            [.logged, .stamps, .travel, .info]
        )
        XCTAssertEqual(
            CountryStoryTabPolicy.available(
                isMarked: true, wikipediaEnabled: false, oecEnabled: true,
                stampsSupported: false),
            [.logged, .travel, .info]
        )
    }

    func testTemperatureUnitsAreExactAndCodable() throws {
        XCTAssertEqual(WeatherTemperatureUnit.celsius.value(celsius: 20), 20)
        XCTAssertEqual(WeatherTemperatureUnit.fahrenheit.value(celsius: 20), 68)
        XCTAssertEqual(WeatherTemperatureUnit.celsius.symbol, "°C")
        XCTAssertEqual(WeatherTemperatureUnit.fahrenheit.symbol, "°F")
        let encoded = try JSONEncoder().encode(WeatherTemperatureUnit.fahrenheit)
        XCTAssertEqual(try JSONDecoder().decode(WeatherTemperatureUnit.self, from: encoded), .fahrenheit)
    }

    func testWidgetPreferencesRoundTripDeduplicatesWithoutLimitingChoices() throws {
        let suite = "mapsake.tests.widget.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var preferences = WidgetCustomizationPreferences.default
        preferences.travelClock.layout = .details
        preferences.travelClockPlaceIDs = ["1", "2", "2", "3", "4", "5"]

        WidgetCustomizationStore.save(preferences, defaults: defaults)
        let restored = WidgetCustomizationStore.load(defaults: defaults)

        XCTAssertEqual(restored.travelClock.layout, .details)
        XCTAssertEqual(restored.travelClockPlaceIDs, ["1", "2", "3", "4", "5"])
        XCTAssertEqual(restored.mapStats, .mapStats)
    }

    func testPreferredWidgetPlacesRotateThreeAtATimeAndSkipMissingIDs() {
        let candidates = (0..<7).map { index in
            WidgetClockCity(
                id: "city-\(index)", name: "City \(index)", abbreviation: "C\(index)",
                countryISO2: "DE", timeZoneIdentifier: "Europe/Berlin",
                latitude: Double(index), longitude: Double(index))
        }
        let preferred = ["missing", "city-6", "city-4", "city-2", "city-0"]
        let first = TravelClockWidgetProjection.selection(
            from: candidates, preferredIDs: preferred,
            at: Date(timeIntervalSince1970: 0), placeOrder: .chosen)
        let next = TravelClockWidgetProjection.selection(
            from: candidates, preferredIDs: preferred,
            at: Date(timeIntervalSince1970: TravelClockWidgetProjection.rotationInterval),
            placeOrder: .chosen)

        XCTAssertEqual(first.map(\.id), ["city-6", "city-4", "city-2"])
        XCTAssertEqual(next.map(\.id), ["city-4", "city-2", "city-0"])
        XCTAssertEqual(Set(first.map(\.id)).count, 3)
    }

    func testLegacyWidgetPreferencesGainNextStyleWithoutResettingExistingChoices() throws {
        var customClock = WidgetStylePreference.travelClock
        customClock.accent = "112233FF"
        let legacy = LegacyWidgetPreferences(
            mapStats: .mapStats, travelClock: customClock,
            achievements: .achievements, travelStats: .travelStats,
            travelClockPlaceIDs: ["country:DE", "2643743"])

        let decoded = try JSONDecoder().decode(
            WidgetCustomizationPreferences.self, from: JSONEncoder().encode(legacy))

        XCTAssertEqual(decoded.travelClock.accent, "112233FF")
        XCTAssertEqual(decoded.travelClockPlaceIDs, ["country:DE", "2643743"])
        XCTAssertEqual(decoded.nextDestination, .nextDestination)
    }

    @MainActor
    func testNextDestinationProjectionDeduplicatesCountriesAndNeverMutatesManualData() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let profile = Profile(displayName: "Next widget tester")
        context.insert(profile)
        let future = Date(timeIntervalSince1970: 1_900_000_000)
        let country = PlaceMark(
            status: .next, kind: .country, gazetteerID: "DE", name: "Germany",
            countryISO2: "DE", startDate: future, note: "Keep this note", source: .manual)
        let city = PlaceMark(
            status: .next, kind: .city, gazetteerID: "2950159", name: "Berlin",
            latitude: 52.52, longitude: 13.405, countryISO2: "DE", source: .manual)
        let undated = PlaceMark(
            status: .next, kind: .custom, gazetteerID: "custom-banff", name: "Banff",
            latitude: 51.1784, longitude: -115.5708, countryISO2: "CA", source: .manual)
        let excluded = PlaceMark(
            status: .visited, kind: .country, gazetteerID: "US", name: "United States",
            countryISO2: "US", source: .manual)
        for mark in [country, city, undated, excluded] {
            mark.profile = profile
            context.insert(mark)
        }
        try context.save()
        BenchWorld.retain(container)
        let before = try UserDataSnapshot.capture(context)

        let values = NextDestinationWidgetProjection.destinations(
            from: [country, city, undated, excluded],
            referenceDate: Date(timeIntervalSince1970: 1_800_000_000),
            locale: Locale(identifier: "en_US"))

        XCTAssertEqual(values.map(\.countryISO2), ["DE", "CA"])
        XCTAssertEqual(values.first?.startDate, future)
        XCTAssertNotNil(values.first?.capital)
        XCTAssertNotNil(values.first?.currency)
        XCTAssertEqual(Set(values.map(\.countryISO2)).count, values.count)
        XCTAssertEqual(country.note, "Keep this note")
        assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context))
    }

    func testNextDestinationPagingWrapsInBothDirections() {
        let date = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(NextDestinationWidgetProjection.index(count: 3, at: date), 0)
        XCTAssertEqual(
            NextDestinationWidgetProjection.index(count: 3, at: date, manualOffset: 1), 1)
        XCTAssertEqual(
            NextDestinationWidgetProjection.index(count: 3, at: date, manualOffset: -1), 2)
        XCTAssertNil(NextDestinationWidgetProjection.index(count: 0, at: date))
    }

    func testAdjacentTimezoneOffsetsHaveClearlyDifferentColors() throws {
        let utc = WorldTimeZonePalette.uiColor(
            forLocalHour: 12, offsetMinutes: 0, phase: .day)
        let plusOne = WorldTimeZonePalette.uiColor(
            forLocalHour: 13, offsetMinutes: 60, phase: .day)
        let a = try rgba(utc), b = try rgba(plusOne)
        let distance = sqrt(pow(a.0 - b.0, 2) + pow(a.1 - b.1, 2) + pow(a.2 - b.2, 2))
        XCTAssertGreaterThan(distance, 0.12, "neighboring muted offset bands need visible contrast")
        let night = WorldTimeZonePalette.uiColor(
            forLocalHour: 1, offsetMinutes: 0, phase: .night)
        XCTAssertEqual(try rgba(night).0, a.0, accuracy: 0.001,
                       "offset colors must not flicker when the local phase changes")
    }

    func testNewestDuplicateTripMembershipWinsWithoutLosingWritingOrCover() {
        let tripID = UUID(), oldStop = UUID(), newStop = UUID()
        let old = SavedTrip(
            id: tripID, stopIDs: [oldStop], title: "Rome", notes: "Family notes",
            coverAssetCloudID: "cloud-cover",
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 10))
        let edited = SavedTrip(
            id: tripID, stopIDs: [newStop], title: "", notes: "",
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 20))

        let result = SavedTripStore.coalescingDuplicateIDs([old, edited])

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].stopIDs, [newStop], "old grouping must not return")
        XCTAssertEqual(result[0].title, "Rome")
        XCTAssertEqual(result[0].notes, "Family notes")
        XCTAssertEqual(result[0].coverAssetCloudID, "cloud-cover")
    }

    @MainActor
    func testSplitAndMergePreserveTripWritingCoverAndExactMembership() throws {
        let a = UUID(), b = UUID(), c = UUID()
        let cover = Data([1, 2, 3])
        let original = SavedTrip(
            stopIDs: [a, b, c], title: "Test route", notes: "Keep every note",
            startDate: Date(timeIntervalSince1970: 100),
            endDate: Date(timeIntervalSince1970: 300),
            coverImageData: cover, coverAssetLocalID: "local", coverAssetCloudID: "cloud",
            coverPosition: .centered,
            createdAt: Date(timeIntervalSince1970: 50),
            updatedAt: Date(timeIntervalSince1970: 400))
        let split = SavedTripEditing.split(
            source: original,
            first: .init(ids: [a], start: Date(timeIntervalSince1970: 100),
                         end: Date(timeIntervalSince1970: 100)),
            second: .init(ids: [b, c], start: Date(timeIntervalSince1970: 200),
                          end: Date(timeIntervalSince1970: 300)),
            now: Date(timeIntervalSince1970: 500))

        XCTAssertEqual(split.count, 2)
        XCTAssertEqual(split[0].id, original.id)
        XCTAssertEqual(split.map(\.title), ["Test route", "Test route"])
        XCTAssertEqual(split.map(\.notes), ["Keep every note", "Keep every note"])
        XCTAssertEqual(split.map(\.coverAssetCloudID), ["cloud", "cloud"])
        XCTAssertEqual(split.map(\.stopIDs), [[a], [b, c]])

        var second = split[1]
        second.title = "Portugal"
        second.notes = "Second note"
        let merged = SavedTripEditing.merge(
            primary: split[0], secondary: second, stopIDs: [a, b, b, c],
            start: Date(timeIntervalSince1970: 100),
            end: Date(timeIntervalSince1970: 300),
            now: Date(timeIntervalSince1970: 600))
        XCTAssertEqual(merged.id, original.id)
        XCTAssertEqual(merged.stopIDs, [a, b, c])
        XCTAssertEqual(merged.title, "Test route + Portugal")
        XCTAssertEqual(merged.notes, "Keep every note\n\nSecond note")
        XCTAssertEqual(merged.coverImageData, cover)
        XCTAssertEqual(merged.coverAssetCloudID, "cloud")
        XCTAssertEqual(merged.createdAt, original.createdAt)
    }

    func testSavedTripPresentationSuppressesOnlyUndatedLogicalDuplicate() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let undated = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "3169070", name: "Rome",
            countryISO2: "IT", source: .imported)
        let dated = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "3169070", name: "Rome",
            countryISO2: "IT", startDate: date, endDate: date, source: .imported)
        let revisit = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "3169070", name: "Rome",
            countryISO2: "IT", startDate: date.addingTimeInterval(90 * 86_400),
            endDate: date.addingTimeInterval(90 * 86_400), source: .manual)
        let saved = SavedTrip(stopIDs: [undated.id, dated.id, revisit.id],
                              startDate: date, endDate: revisit.endDate)

        let trip = Trip(stops: [undated, dated, revisit], saved: saved)

        XCTAssertEqual(trip.stops.map(\.id), [dated.id, revisit.id])
        XCTAssertEqual(saved.stopIDs.count, 3, "presentation dedupe must not rewrite membership")

        let manualA = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            countryISO2: "DE", note: "First manual record", source: .manual)
        let manualB = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            countryISO2: "DE", note: "Second manual record", source: .manual)
        let manualTrip = Trip(
            stops: [manualA, manualB], saved: SavedTrip(stopIDs: [manualA.id, manualB.id]))
        XCTAssertEqual(manualTrip.stops.map(\.id), [manualA.id, manualB.id],
                       "manual duplicates can be intentional and must remain visible")
    }

    @MainActor
    func testDestinationCatalogProjectionIsReadOnlyAndManualMarkUsesExistingSchema() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let profile = Profile(displayName: "Destination tester")
        context.insert(profile)
        let controller = MarkController()
        controller.configure(context: context, profile: profile)
        // Match BenchWorld's lifetime contract for actor-isolated controllers under the iOS 18
        // isolated-deinit back-deploy shim used by the optimized benchmark configuration.
        BenchWorld.retain(container)
        BenchWorld.retain(controller)
        let before = try UserDataSnapshot.capture(context)

        let destinations = FeaturedDestinationCatalog.destinations
        XCTAssertGreaterThanOrEqual(destinations.count, 170)
        XCTAssertEqual(Set(destinations.map(\.id)).count, destinations.count)
        XCTAssertTrue(destinations.allSatisfy {
            (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude)
        })
        assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context))

        let banff = try XCTUnwrap(destinations.first { $0.id == "ca-banff" })
        controller.toggle(banff.place, .next)
        let saved = try XCTUnwrap(controller.marks.first {
            $0.gazetteerID == "destination:ca-banff" && $0.status == .next
        })
        XCTAssertEqual(saved.kind, .custom)
        XCTAssertEqual(saved.source, .manual)
        XCTAssertEqual(saved.countryISO2, "CA")
        XCTAssertTrue(controller.countryCodes(status: .next).contains("CA"))
    }

    func testDestinationCatalogPrioritizesNorthAmericaAndStillCoversEveryRegion() {
        let values = FeaturedDestinationCatalog.destinations
        let counts = Dictionary(grouping: values, by: { $0.continentCode ?? "" }).mapValues(\.count)
        XCTAssertGreaterThanOrEqual(counts["NA", default: 0], 45)
        XCTAssertGreaterThanOrEqual(counts["EU", default: 0], 40)
        XCTAssertGreaterThanOrEqual(counts["AS", default: 0], 35)
        XCTAssertGreaterThanOrEqual(counts["OC", default: 0], 20)
        let eastAsia: Set<String> = ["CN", "JP", "KR", "MN", "TW"]
        XCTAssertGreaterThanOrEqual(values.filter { eastAsia.contains($0.countryISO2) }.count, 20)
        let continents = Set(values.compactMap(\.continentCode))
        XCTAssertTrue(Set(["AF", "AS", "EU", "NA", "OC", "SA"]).isSubset(of: continents))
        XCTAssertTrue(values.allSatisfy { $0.websiteURL?.scheme == "https" })
        XCTAssertGreaterThanOrEqual(values.compactMap(\.establishedYear).count, 140)
        XCTAssertGreaterThanOrEqual(values.compactMap(\.areaSquareKilometers).count, 160)
    }

    func testExistingDestinationIDsRemainStableForStoredManualMarks() {
        let existing = Set([
            "us-yellowstone", "us-yosemite", "ca-banff", "ca-jasper", "hr-plitvice",
            "ch-jungfrau", "de-museum-island", "pe-machu-picchu", "au-uluru",
            "jp-itsukushima",
        ])
        let catalog = Set(FeaturedDestinationCatalog.destinations.map(\.id))
        XCTAssertTrue(existing.isSubset(of: catalog))
        XCTAssertTrue(existing.allSatisfy { id in
            FeaturedDestinationCatalog.destinations.contains { $0.place.rawID == "destination:\(id)" }
        })
    }

    private func rgba(_ color: UIColor) throws -> (Double, Double, Double, Double) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        XCTAssertTrue(color.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        return (Double(red), Double(green), Double(blue), Double(alpha))
    }
}
