import CoreLocation
import SwiftData
import XCTest
@testable import Mapsake

@MainActor
final class Release1111Tests: XCTestCase {
    func testWhatsNewAdds1111AboveTheComplete1110History() throws {
        let latest = try XCTUnwrap(WhatsNew.latest)

        XCTAssertEqual(latest.id, "1.24")
        let release1111 = try XCTUnwrap(
            WhatsNew.releases.first { $0.patchVersion == "1.11.1" })
        XCTAssertEqual(release1111.items.count, 5)
        XCTAssertTrue(release1111.items.contains {
            $0.title == String(localized: "Time Zones comes to Atlas")
        } == true)
        XCTAssertTrue(release1111.items.contains {
            $0.title == String(localized: "Your places or the whole world")
        } == true)
        XCTAssertTrue(release1111.items.contains {
            $0.title == String(localized: "Live time on every zone")
        } == true)
        XCTAssertTrue(release1111.items.contains {
            $0.title == String(localized: "Remove friends safely")
        } == true)
        XCTAssertTrue(release1111.items.contains {
            $0.title == String(localized: "Your travels, around the clock")
        } == true)
        XCTAssertTrue(WhatsNew.releases.flatMap(\.items).contains {
            $0.title == String(localized: "Repeat-visit edits stay separate")
        })
    }

    func testAtlasTimeZoneCatalogKeepsTheFullOfflineCitySetReachable() throws {
        let gazetteer = GazetteerService.shared
        let total = gazetteer.clockCityCount()
        let mapCities = gazetteer.significantClockCities(
            limit: AtlasTimeZoneEngine.maximumMapCityPins)
        let berlin = gazetteer.searchClockCities("Berlin", limit: 100)
        let germany = gazetteer.searchClockCities("Germany", limit: 100)
        let deutschland = AtlasTimeZoneEngine.searchCatalog(
            "Deutschland", localeIdentifier: "de-DE")

        XCTAssertGreaterThanOrEqual(total, 200_000)
        XCTAssertEqual(mapCities.count, AtlasTimeZoneEngine.maximumMapCityPins)
        XCTAssertEqual(Set(mapCities.map(\.id)).count, mapCities.count)
        XCTAssertTrue(zip(mapCities, mapCities.dropFirst()).allSatisfy {
            $0.0.population >= $0.1.population
        })
        XCTAssertTrue(mapCities.allSatisfy {
            $0.place.latitude != nil && $0.place.longitude != nil
                && TimeZone(identifier: $0.timeZoneIdentifier) != nil
        })
        XCTAssertTrue(berlin.contains { $0.place.name == "Berlin" && $0.place.countryISO2 == "DE" })
        XCTAssertTrue(germany.allSatisfy { $0.place.countryISO2 == "DE" })
        XCTAssertFalse(deutschland.isEmpty)
        XCTAssertTrue(deutschland.allSatisfy { $0.place.countryISO2 == "DE" })
    }

    func testClockCatalogSearchKeepsLiteralSubstringsAndCountryScope() {
        let gazetteer = GazetteerService.shared
        let berlin = gazetteer.searchClockCities("ERL", inCountry: "de")
        XCTAssertTrue(berlin.contains { $0.place.name == "Berlin" })
        XCTAssertTrue(berlin.allSatisfy { $0.place.countryISO2 == "DE" })
        let germany = gazetteer.searchClockCities("GeRmAnY", limit: 10)
        XCTAssertEqual(germany.count, 10)
        XCTAssertTrue(germany.allSatisfy { $0.place.countryISO2 == "DE" })
        XCTAssertTrue(gazetteer.searchClockCities("Pa", inCountry: "FR").contains { $0.place.name == "Paris" })
        for literal in ["Pa_is", "Pa%is", "Pa\"is", "Pa\\is"] {
            XCTAssertFalse(gazetteer.searchClockCities(literal).contains { $0.place.name == "Paris" })
        }
    }

    func testAtlasTimeZoneCountryPagesAreStableCompleteAndNonOverlapping() {
        let gazetteer = GazetteerService.shared
        let total = gazetteer.clockCityCount(inCountry: "US")
        let first = gazetteer.clockCities(inCountry: "us", limit: 250)
        let second = gazetteer.clockCities(inCountry: "US", limit: 250, offset: 250)

        XCTAssertGreaterThan(total, 500)
        XCTAssertEqual(first.count, 250)
        XCTAssertEqual(second.count, 250)
        XCTAssertTrue(Set(first.map(\.id)).isDisjoint(with: Set(second.map(\.id))))
        XCTAssertTrue((first + second).allSatisfy { $0.place.countryISO2 == "US" })
        XCTAssertTrue(zip(first, first.dropFirst()).allSatisfy {
            $0.0.population >= $0.1.population
        })

        let worldFirst = gazetteer.clockCities(limit: 250)
        let worldSecond = gazetteer.clockCities(limit: 250, offset: 250)
        XCTAssertEqual(worldFirst.count, 250)
        XCTAssertEqual(worldSecond.count, 250)
        XCTAssertTrue(Set(worldFirst.map(\.id)).isDisjoint(with: Set(worldSecond.map(\.id))))
        XCTAssertTrue(zip(worldFirst, worldFirst.dropFirst()).allSatisfy {
            $0.0.population >= $0.1.population
        })
    }

    func testAtlasTimeZoneUserScopeIncludesVisitedAndLivedButNeverNext() {
        let visited = manualCity("Toronto", id: "6167865", status: .visited, country: "ca")
        let lived = manualCity("Berlin", id: "2950159", status: .lived, country: "DE")
        let future = manualCity("Tokyo", id: "1850147", status: .next, country: "JP")
        let duplicate = manualCity("Toronto older", id: "6167865", status: .visited, country: "CA")
        duplicate.updatedAt = Date(timeIntervalSince1970: 100)
        visited.updatedAt = Date(timeIntervalSince1970: 200)

        let entries = WorldClockEngine.entries(from: [future, duplicate, lived, visited])
        let codes = AtlasTimeZoneEngine.visitedCountryCodes(
            from: [visited, lived, future, duplicate])

        XCTAssertEqual(entries.map(\.id), ["2950159", "6167865"])
        XCTAssertEqual(entries.first(where: { $0.id == "6167865" })?.name, "Toronto")
        XCTAssertEqual(codes, Set(["CA", "DE"]))
        XCTAssertFalse(entries.contains { $0.countryISO2 == "JP" })
    }

    func testAtlasTimeZonePinProjectionCapsAllCitiesAndMarksSelection() {
        let timeZone = TimeZone(identifier: "Europe/Berlin")!
        let entries = (0..<50_000).map { index in
            WorldClockEntry(
                markID: nil, gazetteerID: "city-\(index)", name: "City \(index)",
                countryISO2: "DE", timeZone: timeZone,
                latitude: Double(index % 160) - 80,
                longitude: Double(index % 340) - 170)
        }

        let pins = AtlasTimeZoneEngine.mapPins(from: entries, selectedCityID: "city-7")

        XCTAssertEqual(pins.count, AtlasTimeZoneEngine.maximumMapCityPins)
        XCTAssertEqual(pins.filter(\.selected).map(\.id), ["city-7"])
        XCTAssertEqual(Set(pins.map(\.id)).count, pins.count)
    }

    func testAtlasTimeZoneMapSelectionIsPrioritizedWithoutDroppingOrDuplicatingCities() {
        let timeZone = TimeZone(identifier: "Europe/Berlin")!
        let entries = (0..<100).map { index in
            WorldClockEntry(
                markID: nil, gazetteerID: "city-\(index)", name: "City \(index)",
                countryISO2: "DE", timeZone: timeZone, latitude: nil, longitude: nil)
        }

        let prioritized = AtlasTimeZoneEngine.prioritizing("city-87", in: entries)

        XCTAssertEqual(prioritized.first?.id, "city-87")
        XCTAssertEqual(prioritized.count, entries.count)
        XCTAssertEqual(Set(prioritized.map(\.id)), Set(entries.map(\.id)))
        XCTAssertEqual(
            AtlasTimeZoneEngine.prioritizing("missing", in: entries).map(\.id),
            entries.map(\.id))
    }

    func testAtlasTimeZoneSliceLabelsCoverCurrentWholeAndFractionalOffsets() {
        TimeZoneGeometryStore.shared.loadIfNeeded()
        let date = Date(timeIntervalSince1970: 1_786_795_200)
        let labels = AtlasTimeZoneEngine.sliceLabels(
            zones: TimeZoneGeometryStore.shared.zones,
            at: date,
            locale: Locale(identifier: "en_US"))
        let offsets = Set(labels.map(\.offsetMinutes))

        XCTAssertGreaterThanOrEqual(labels.count, 25)
        XCTAssertEqual(offsets.count, labels.count)
        XCTAssertTrue(offsets.contains(0))
        XCTAssertTrue(offsets.contains(330), "India's UTC+5:30 slice must be labeled")
        XCTAssertTrue(offsets.contains(345), "Nepal's UTC+5:45 slice must be labeled")
        XCTAssertTrue(offsets.contains(-150), "Newfoundland's daylight offset must be labeled")
        XCTAssertEqual(labels.first(where: { $0.offsetMinutes == 0 })?.offsetText, "UTC")
        XCTAssertEqual(labels.first(where: { $0.offsetMinutes == 330 })?.offsetText, "UTC+5:30")
        XCTAssertEqual(labels.first(where: { $0.offsetMinutes == 345 })?.offsetText, "UTC+5:45")
        XCTAssertTrue(labels.allSatisfy {
            !$0.timeText.isEmpty && (-90...90).contains($0.coordinate.latitude)
                && (-180...180).contains($0.coordinate.longitude)
        })
    }

    func testAtlasTimeZoneOverlayBatchesPreserveEveryZoneWithinBoundedPalette() {
        TimeZoneGeometryStore.shared.loadIfNeeded()
        let zones = TimeZoneGeometryStore.shared.zones
        let colors = AtlasTimeZoneEngine.colors(
            zones: zones, at: Date(timeIntervalSince1970: 1_786_795_200))
        let groups = AtlasTimeZoneEngine.overlayGroups(zones: zones, colors: colors)
        let represented = groups.flatMap(\.zones).map(\.id)

        XCTAssertGreaterThanOrEqual(colors.count, 300)
        XCTAssertGreaterThanOrEqual(groups.count, 10)
        XCTAssertLessThanOrEqual(groups.count, 12)
        XCTAssertEqual(Set(represented), Set(colors.keys))
        XCTAssertEqual(represented.count, Set(represented).count)
        XCTAssertEqual(Set(groups.map(\.id)).count, groups.count)
    }

    func testAtlasTimeZonePoliticalBoundaryToggleIsAnIndependentOverlayInput() {
        let colors = ["Europe/Berlin": UIColor.systemYellow]
        let without = MapKitAtlasView(
            baseMapStyle: .standard, politicalBoundaries: false, timeZoneColors: colors)
        let with = MapKitAtlasView(
            baseMapStyle: .standard, politicalBoundaries: true, timeZoneColors: colors)

        XCTAssertFalse(without.politicalBoundaries)
        XCTAssertTrue(with.politicalBoundaries)
        XCTAssertFalse(with.timeZoneColors.isEmpty)
        XCTAssertNotEqual(without.overlaySignature, with.overlaySignature)
    }

    func testAtlasTimeZoneManualOnlyProfileAndFullCatalogRemainExactlyReadOnly() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Manual Atlas time zones")
        let marks = [
            manualCity("Toronto", id: "6167865", status: .visited, country: "CA"),
            manualCity("Berlin", id: "2950159", status: .lived, country: "DE"),
        ]
        marks.forEach { $0.profile = profile; context.insert($0) }
        context.insert(profile)
        try context.save()
        let controller = MarkController()
        controller.configure(context: context, profile: profile)
        BenchWorld.retain(controller)
        let before = try UserDataSnapshot.capture(context)

        TimeZoneGeometryStore.shared.loadIfNeeded()
        let userEntries = WorldClockEngine.entries(from: controller.marks)
        let catalog = GazetteerService.shared.significantClockCities(
            limit: AtlasTimeZoneEngine.maximumMapCityPins)
        let catalogEntries = WorldClockEngine.entries(from: catalog)
        let pins = AtlasTimeZoneEngine.mapPins(from: catalogEntries, selectedCityID: nil)
        let colors = AtlasTimeZoneEngine.colors(
            zones: TimeZoneGeometryStore.shared.zones,
            at: Date(timeIntervalSince1970: 1_786_795_200))
        let labels = AtlasTimeZoneEngine.sliceLabels(
            zones: TimeZoneGeometryStore.shared.zones,
            at: Date(timeIntervalSince1970: 1_786_795_200),
            locale: Locale(identifier: "en_US"))

        XCTAssertEqual(userEntries.count, 2)
        XCTAssertEqual(pins.count, AtlasTimeZoneEngine.maximumMapCityPins)
        XCTAssertGreaterThanOrEqual(colors.count, 300)
        XCTAssertGreaterThanOrEqual(labels.count, 25)
        XCTAssertTrue(marks.allSatisfy { $0.source == .manual && $0.photoCount == 0 })
        assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context))
    }

    func testAtlasTimeZoneModeGracefullyHandlesAnEmptyProfile() {
        TimeZoneGeometryStore.shared.loadIfNeeded()

        XCTAssertTrue(WorldClockEngine.entries(from: [PlaceMark]()).isEmpty)
        XCTAssertTrue(AtlasTimeZoneEngine.mapPins(from: [], selectedCityID: nil).isEmpty)
        XCTAssertTrue(AtlasTimeZoneEngine.visitedCountryCodes(from: []).isEmpty)
        XCTAssertGreaterThanOrEqual(AtlasTimeZoneEngine.colors(
            zones: TimeZoneGeometryStore.shared.zones, at: .now).count, 300)
    }

    func testFriendRemovalRegistryBlocksOldRequestsUntilAFreshInviteIsAccepted() throws {
        let recorded = FriendRemovalRegistry.recording(
            "  FRIEND-CODE  ", in: ["OTHER-CODE"])
        let encoded = try XCTUnwrap(FriendRemovalRegistry.encode(recorded))
        let restored = FriendRemovalRegistry.decode(encoded)

        XCTAssertEqual(restored, Set(["FRIEND-CODE", "OTHER-CODE"]))
        XCTAssertFalse(FriendRemovalRegistry.allowsIncoming(
            "FRIEND-CODE", removedCodes: restored))
        XCTAssertTrue(FriendRemovalRegistry.allowsIncoming(
            "NEW-CODE", removedCodes: restored))

        let allowedAgain = FriendRemovalRegistry.allowing("FRIEND-CODE", in: restored)
        XCTAssertTrue(FriendRemovalRegistry.allowsIncoming(
            "FRIEND-CODE", removedCodes: allowedAgain))
        XCTAssertEqual(allowedAgain, Set(["OTHER-CODE"]))
    }

    func testFriendRemovalDeletesOnlyThatFriendAndPreservesEveryTravelField() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Manual-only traveler")
        profile.homeName = "Home entered by user"
        let place = manualCity(
            "Irreplaceable manual city", id: "manual-custom-city", status: .lived,
            country: "DE")
        place.subtitle = "User subtitle"
        place.latitude = 52.52
        place.longitude = 13.405
        place.startDate = Date(timeIntervalSince1970: 1_700_000_000)
        place.endDate = Date(timeIntervalSince1970: 1_710_000_000)
        place.presenceDays = [Date(timeIntervalSince1970: 1_700_000_100)]
        place.dayCountOverride = 42
        place.profile = profile
        let removed = Friend(displayName: "Removed", colorHue: 0.2,
                             isIncoming: true, cachedStatsJSON: "{\"map\":1}",
                             shareCode: "FRIEND-CODE")
        removed.notifyVisited = true
        let duplicate = Friend(displayName: "Removed duplicate", colorHue: 0.3,
                               isIncoming: true, shareCode: "FRIEND-CODE")
        let retained = Friend(displayName: "Retained", colorHue: 0.7,
                              isIncoming: true, cachedStatsJSON: "{\"map\":2}",
                              shareCode: "OTHER-CODE")
        context.insert(profile)
        context.insert(place)
        context.insert(removed)
        context.insert(duplicate)
        context.insert(retained)
        try context.save()
        let removedIDs = Set([removed.id.uuidString, duplicate.id.uuidString])
        let before = try UserDataSnapshot.capture(context)

        let remaining = try FriendRemovalService.deleteRecords(for: removed, in: context)
        let after = try UserDataSnapshot.capture(context)

        XCTAssertEqual(remaining.map(\.id), [retained.id])
        XCTAssertEqual(try context.fetch(FetchDescriptor<PlaceMark>()).map(\.id), [place.id])
        XCTAssertEqual(try context.fetch(FetchDescriptor<Profile>()).map(\.id), [profile.id])
        assertUserDataMutation(
            from: before,
            to: after,
            contract: UserDataMutationContract(deleted: [
                "Friend": removedIDs
            ]))
    }

    func testKeychainUpdatesRecoveryValuesWithoutDeleteThenRecreate() throws {
        let key = "tests.release1111.keychain.\(UUID().uuidString)"
        defer { XCTAssertTrue(Keychain.set(nil, for: key)) }

        XCTAssertTrue(Keychain.set("first", for: key))
        XCTAssertEqual(Keychain.get(key), "first")
        XCTAssertTrue(Keychain.set("replacement", for: key))
        XCTAssertEqual(Keychain.get(key), "replacement")
    }

    private func manualCity(_ name: String, id: String, status: TravelStatus,
                            country: String) -> PlaceMark {
        PlaceMark(
            status: status, kind: .city, gazetteerID: id, name: name,
            countryISO2: country, note: "User-authored note", photoCount: 0, source: .manual)
    }
}
