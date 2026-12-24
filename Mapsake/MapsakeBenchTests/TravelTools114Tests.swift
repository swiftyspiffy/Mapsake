import XCTest
import CoreLocation
@testable import Mapsake

@MainActor final class TravelTools114Tests: XCTestCase {
    private func instant(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private func zone(_ id: String) -> TimeZone { TimeZone(identifier: id)! }

    func testSunMoonRemembersItsOwnCityWithoutChangingClockFavorites() throws {
        let name = "Mapsake.SunMoon146.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        func city(_ name: String, country: String) throws -> TravelToolCity {
            let row = try XCTUnwrap(GazetteerService.shared.searchClockCities(name, limit: 60)
                .first { $0.place.countryISO2 == country })
            return try XCTUnwrap(TravelToolCity(row: row))
        }
        let la = try city("Los Angeles", country: "US"), berlin = try city("Berlin", country: "DE")
        let sydney = try city("Sydney", country: "AU"), kathmandu = try city("Kathmandu", country: "NP")
        XCTAssertNil(SunMoonCitySelection.initial(defaults: defaults))
        defaults.set([la.id], forKey: "worldClock.pinnedCityIDs")
        XCTAssertEqual(SunMoonCitySelection.initial(defaults: defaults), la)
        for chosen in [berlin, sydney, kathmandu] {
            SunMoonCitySelection.remember(chosen, defaults: defaults)
            XCTAssertEqual(SunMoonCitySelection.initial(defaults: defaults), chosen)
            XCTAssertEqual(SunMoonCitySelection.initial(explicit: la, defaults: defaults), la,
                           "An explicit trip/clock destination takes priority over the remembered selection")
            XCTAssertEqual(defaults.stringArray(forKey: "worldClock.pinnedCityIDs"), [la.id])
            XCTAssertNil(defaults.object(forKey: "tools.clock.cityIDs"))
        }
        defaults.set("missing-city", forKey: SunMoonCitySelection.key)
        XCTAssertEqual(SunMoonCitySelection.initial(defaults: defaults), la)
        defaults.set([berlin.id], forKey: "tools.clock.cityIDs")
        XCTAssertEqual(SunMoonCitySelection.initial(defaults: defaults), berlin)
    }

    func testSunMoonLosAngelesAndOtherCitiesHaveIndependentLocalEvents() throws {
        let date = instant("2026-11-07T12:00:00Z")
        let entries: [(Double, Double, String)] = [(34.0522, -118.2437, "America/Los_Angeles"),
            (52.52, 13.405, "Europe/Berlin"), (-33.8688, 151.2093, "Australia/Sydney"),
            (27.7172, 85.324, "Asia/Kathmandu"), (1.87, -157.42, "Pacific/Kiritimati")]
        let days = try entries.map { lat, lon, name in
            try XCTUnwrap(TravelAstronomy.day(at: date, latitude: lat, longitude: lon, timeZone: zone(name)))
        }
        let rises = try days.map { try XCTUnwrap($0.sunrise) }
        XCTAssertEqual(Set(rises).count, entries.count)
        XCTAssertTrue(zip(days, rises).allSatisfy { $0.interval.contains($1) })
        let phase = try XCTUnwrap(TravelAstronomy.nextPhase(0.5, after: date))
        let age = try XCTUnwrap(TravelAstronomy.moonAgeDays(at: date))
        let la = TravelToolFormat.date(phase, zone: zone(entries[0].2), time: true)
        let berlin = TravelToolFormat.date(phase, zone: zone(entries[1].2), time: true)
        XCTAssertNotEqual(la, berlin, "The same lunar phase instant must be displayed in the active time zone")
        XCTAssertGreaterThan(try XCTUnwrap(TravelAstronomy.moonAgeDays(at: date.addingTimeInterval(86400))), age)
    }

    func testSunMoonRejectsInvalidOrStaleLocationFixes() throws {
        let now = instant("2026-11-07T12:00:00Z")
        func fix(_ lat: Double = 34.05, _ lon: Double = -118.24, age: Double = 0, accuracy: Double = 1000) -> CLLocation {
            CLLocation(coordinate: .init(latitude: lat, longitude: lon), altitude: 0,
                horizontalAccuracy: accuracy, verticalAccuracy: -1, timestamp: now.addingTimeInterval(-age))
        }
        for bad in [fix(age: 301), fix(age: -301), fix(91), fix(34, 181), fix(accuracy: -1), fix(accuracy: .infinity)] {
            XCTAssertNil(SunMoonLocation.usableFix([bad], now: now))
        }
        let first = fix(), latest = fix(52.52, 13.405, age: 5, accuracy: 5000)
        XCTAssertEqual(SunMoonLocation.usableFix([first, latest, fix(age: 301)], now: now), latest)
        XCTAssertNil(SunMoonLocation.usableFix([], now: now))
    }
    private var tripEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
    private var feed: Data {
        Data(#"[{"date":"2026-10-09","base":"EUR","quote":"EUR","rate":1},{"date":"2026-10-09","base":"EUR","quote":"USD","rate":1.16},{"date":"2026-10-08","base":"EUR","quote":"JPY","rate":172.5},{"date":"2026-10-09","base":"EUR","quote":"GBP","rate":0.87}]"#.utf8)
    }

    // Independent published reference: US Naval Observatory one-day data, fetched 2026-10-12.
    // api/rstt/oneday?date=2026-10-11&coords=38.72,-9.14&tz=1&dst=false
    // SunCalc's compact lunar model is approximate; allow 15 min for moon events, 3 min for sun.
    func testLisbonAndSouthernHemisphereAgainstUSNO() throws {
        let cases: [(String, Double, Double, String, String, String, String, String)] = [
            ("2026-10-11T12:00:00Z", 38.72, -9.14, "Europe/Lisbon", "2026-10-11T06:42:00Z", "2026-10-11T18:04:00Z", "2026-10-11T07:33:00Z", "2026-10-11T18:11:00Z"),
            ("2026-06-21T02:00:00Z", -33.87, 151.21, "Australia/Sydney", "2026-06-20T21:00:00Z", "2026-06-21T06:54:00Z", "2026-06-21T01:25:00Z", "2026-06-21T13:39:00Z"),
            ("2026-03-20T06:00:00Z", 27.7172, 85.324, "Asia/Kathmandu", "2026-03-20T00:23:00Z", "2026-03-20T12:30:00Z", "2026-03-20T00:54:00Z", "2026-03-20T13:58:00Z"),
        ]
        for (date, lat, lon, name, rise, set, moonrise, moonset) in cases {
            let day = try XCTUnwrap(TravelAstronomy.day(at: instant(date), latitude: lat, longitude: lon, timeZone: zone(name)))
            XCTAssertEqual(try XCTUnwrap(day.sunrise).timeIntervalSince(instant(rise)), 0, accuracy: 180, name)
            XCTAssertEqual(try XCTUnwrap(day.sunset).timeIntervalSince(instant(set)), 0, accuracy: 180, name)
            XCTAssertEqual(try XCTUnwrap(day.moonrise).timeIntervalSince(instant(moonrise)), 0, accuracy: 900, name)
            XCTAssertEqual(try XCTUnwrap(day.moonset).timeIntervalSince(instant(moonset)), 0, accuracy: 900, name)
            XCTAssertGreaterThan(day.daylight, 0)
            XCTAssertEqual(day.golden.count, 2)
            XCTAssertEqual(day.blue.count, 2)
            for window in day.golden + day.blue {
                XCTAssertGreaterThan(window.duration, 0)
                XCTAssertGreaterThanOrEqual(window.start, day.interval.start)
                XCTAssertLessThanOrEqual(window.end, day.interval.end)
            }
        }
    }
    func testPolarDaysAndCivilDaysAcrossDSTAndDateline() throws {
        for (date, hours) in [("2026-03-08T12:00:00Z", 23), ("2026-11-01T12:00:00Z", 25)] {
            let day = try XCTUnwrap(TravelAstronomy.day(at: instant(date), latitude: 40.71, longitude: -74, timeZone: zone("America/New_York")))
            XCTAssertEqual(day.interval.duration, Double(hours) * 3600)
            XCTAssertTrue(day.interval.contains(try XCTUnwrap(day.sunrise)))
            XCTAssertTrue(day.interval.contains(try XCTUnwrap(day.sunset)))
        }
        let summer = try XCTUnwrap(TravelAstronomy.day(at: instant("2026-06-21T12:00:00Z"), latitude: 69.65, longitude: 18.96, timeZone: zone("Europe/Oslo")))
        XCTAssertNil(summer.sunrise); XCTAssertNil(summer.sunset); XCTAssertTrue(summer.sunAlwaysUp)
        XCTAssertEqual(summer.daylight, 86400, accuracy: 1)
        let winter = try XCTUnwrap(TravelAstronomy.day(at: instant("2026-12-21T12:00:00Z"), latitude: 69.65, longitude: 18.96, timeZone: zone("Europe/Oslo")))
        XCTAssertNil(winter.sunrise); XCTAssertNil(winter.sunset); XCTAssertFalse(winter.sunAlwaysUp)
        XCTAssertEqual(winter.daylight, 0)
        for (lat, lon, name) in [(1.87, -157.42, "Pacific/Kiritimati"), (-43.95, -176.55, "Pacific/Chatham"), (-90.0, 0.0, "GMT")] {
            let day = try XCTUnwrap(TravelAstronomy.day(at: instant("2026-10-11T20:00:00Z"), latitude: lat, longitude: lon, timeZone: zone(name)))
            XCTAssertTrue(day.samples.allSatisfy { $0.elevation.isFinite })
            XCTAssertLessThanOrEqual(day.daylight, day.interval.duration)
            XCTAssertTrue([day.sunrise, day.sunset, day.moonrise, day.moonset].compactMap { $0 }.allSatisfy(day.interval.contains))
        }
        XCTAssertNil(TravelAstronomy.day(at: .now, latitude: .nan, longitude: 0, timeZone: .gmt))
        XCTAssertNil(TravelAstronomy.day(at: .now, latitude: 91, longitude: 0, timeZone: .gmt))
    }
    func testMoonIlluminationAndNextPhaseAreConsistent() throws {
        let newMoon = TravelAstronomy.illumination(at: instant("2026-10-10T15:50:00Z"))
        XCTAssertLessThan(newMoon.fraction, 0.02)
        let fullMoon = try XCTUnwrap(TravelAstronomy.nextPhase(0.5, after: instant("2026-10-11T12:00:00Z")))
        XCTAssertEqual(fullMoon.timeIntervalSince(instant("2026-10-26T04:00:00Z")), 0, accuracy: 86400)
        XCTAssertGreaterThan(TravelAstronomy.illumination(at: fullMoon).fraction, 0.99)
        for phase in [0.0, 0.25, 0.5, 0.75] {
            let next = try XCTUnwrap(TravelAstronomy.nextPhase(phase, after: fullMoon.addingTimeInterval(60)))
            XCTAssertGreaterThan(next, fullMoon)
            XCTAssertLessThan(next.timeIntervalSince(fullMoon), 36 * 86400)
        }
    }
    func testMeetingWindowsUseLocalDatesFractionalOffsetsAndWholeSlots() throws {
        let day = DateInterval(start: instant("2026-07-01T00:00:00Z"), duration: 86400)
        let slots = TravelMeetingPlanner.slots(in: day,
            zones: [zone("America/Los_Angeles"), zone("Europe/London"), zone("America/New_York")],
            hours: [.init(), .init(), .init()])
        let windows = TravelMeetingPlanner.windows(slots, end: day.end)
        XCTAssertEqual(windows, [DateInterval(start: instant("2026-07-01T16:00:00Z"), end: instant("2026-07-01T17:00:00Z"))])
        let nepal = TravelMeetingPlanner.windows(TravelMeetingPlanner.slots(in: day,
            zones: [zone("Asia/Kathmandu")], hours: [.init()]), end: day.end)
        XCTAssertEqual(nepal.first?.start, instant("2026-07-01T03:15:00Z"))
        XCTAssertEqual(nepal.first?.end, instant("2026-07-01T12:15:00Z"))
        XCTAssertTrue(TravelMeetingPlanner.slots(in: day, zones: [], hours: []).isEmpty)
        XCTAssertTrue(TravelMeetingPlanner.slots(in: day, zones: [.gmt], hours: []).isEmpty)
        let overnight = TravelMeetingPlanner.Availability(startHour: 22, endHour: 7)
        XCTAssertTrue(overnight.contains(hour: 23)); XCTAssertTrue(overnight.contains(hour: 3)); XCTAssertFalse(overnight.contains(hour: 12))
        let fall = zone("America/New_York")
        let early = TravelMeetingPlanner.Availability(startHour: 1, endHour: 2)
        XCTAssertTrue(TravelMeetingPlanner.available(at: instant("2026-11-01T05:30:00Z"), in: fall, hours: early))
        XCTAssertTrue(TravelMeetingPlanner.available(at: instant("2026-11-01T06:30:00Z"), in: fall, hours: early))
    }
    func testCurrencyCrossRatesAndMalformedFeeds() throws {
        let rates = try TravelCurrencyRates.parse(feed)
        XCTAssertEqual(try XCTUnwrap(rates.convert(100, from: "USD", to: "GBP")), 75, accuracy: 0.000001)
        XCTAssertEqual(rates.convert(100, from: "JPY", to: "JPY"), 100)
        XCTAssertNil(rates.convert(.infinity, from: "EUR", to: "USD"))
        XCTAssertNil(rates.convert(1, from: "XXX", to: "USD"))
        XCTAssertEqual(rates.date(from: "USD", to: "JPY"), instant("2026-10-08T00:00:00Z"))
        XCTAssertEqual(rates.date(from: "EUR", to: "USD"), instant("2026-10-09T00:00:00Z"))
        for invalid in ["[]", "{}", "<Cube>",
                        #"[{"date":"2026-10-09","base":"EUR","quote":"EUR","rate":1}]"#,
                        #"[{"date":"2026-10-09","base":"EUR","quote":"EUR","rate":2},{"date":"2026-10-09","base":"EUR","quote":"USD","rate":1.16}]"#,
                        #"[{"date":"bad","base":"EUR","quote":"USD","rate":1}]"#,
                        #"[{"date":"2026-10-09","base":"USD","quote":"GBP","rate":1}]"#,
                        #"[{"date":"2026-10-09","base":"EUR","quote":"USD","rate":0}]"#,
                        #"[{"date":"2026-10-09","base":"EUR","quote":"USD","rate":1},{"date":"2026-10-09","base":"EUR","quote":"USD","rate":2}]"#,
                        #"[{"date":"2099-10-09","base":"EUR","quote":"USD","rate":1}]"#] {
            XCTAssertThrowsError(try TravelCurrencyRates.parse(Data(invalid.utf8)))
        }
        XCTAssertThrowsError(try TravelCurrencyRates.parse(Data(repeating: 32, count: 100_001)))
    }
    @MainActor
    func testCurrencyUpgradePreservesOfflineCacheWithoutGrantingNewConnection() async throws {
        let name = "Mapsake.Currency115.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let old = TravelCurrencySnapshot(date: instant("2026-10-09T00:00:00Z"), rates: ["EUR": 1, "USD": 1.16])
        defaults.set(try JSONEncoder().encode(old), forKey: "tools.currency.ecbSnapshot.v1")
        let model = TravelCurrencyModel(defaults: defaults)
        XCTAssertEqual(model.snapshot, old)
        XCTAssertFalse(defaults.bool(forKey: TravelCurrencyRates.permissionKey))
        await model.refresh()
        XCTAssertEqual(model.snapshot, old)
        XCTAssertFalse(model.loading)
        XCTAssertFalse(model.failed)
        XCTAssertNil(defaults.data(forKey: "tools.currency.snapshot.v2"))
        defaults.set(Data("corrupt".utf8), forKey: "tools.currency.snapshot.v2")
        XCTAssertEqual(TravelCurrencyModel(defaults: defaults).snapshot, old)
    }

    func testLegacyPublicAchievementsRemainReadable() throws {
        let legacy = Data(#"{"id":"group-nato","title":"Full NATO","detail":"Visit every NATO member","icon":"shield","tier":null,"unlockedAt":null}"#.utf8)
        let decoded = try JSONDecoder().decode(PublicAchievement.self, from: legacy)
        XCTAssertEqual(decoded.id, "group-nato")
        XCTAssertNil(decoded.category)
        XCTAssertNil(decoded.members)
        var updated = decoded
        updated.category = "politics"
        updated.members = ["CA", "US"]
        let roundTrip = try JSONDecoder().decode(PublicAchievement.self, from: JSONEncoder().encode(updated))
        XCTAssertEqual(roundTrip.category, "politics")
        XCTAssertEqual(roundTrip.members, ["CA", "US"])
    }

    func testCurrencyInputNeverSilentlyAcceptsAPartialNumber() {
        for (locale, text, expected) in [("en_US", "1,234.56", 1234.56), ("de_DE", "1.234,56", 1234.56),
                                          ("fr_FR", "1\u{202f}234,56", 1234.56), ("en_US", "−12.5", -12.5)] {
            XCTAssertEqual(TravelCurrencyRates.amount(text, locale: Locale(identifier: locale)), expected)
        }
        for text in ["12oops", "1.2.3", "--12", "NaN", "1e99", "", "∞"] {
            XCTAssertNil(TravelCurrencyRates.amount(text, locale: Locale(identifier: "en_US")), text)
        }
    }
    func testBearingsCrossDatelineAndRejectAmbiguousOrInvalidCoordinates() throws {
        XCTAssertEqual(TravelToolBearing.degrees(fromLatitude: 0, fromLongitude: 0, toLatitude: 0, toLongitude: 90), 90)
        XCTAssertEqual(TravelToolBearing.degrees(fromLatitude: 0, fromLongitude: 179, toLatitude: 0, toLongitude: -179), 90)
        XCTAssertEqual(TravelToolBearing.degrees(fromLatitude: 0, fromLongitude: -179, toLatitude: 0, toLongitude: 179), 270)
        XCTAssertNil(TravelToolBearing.degrees(fromLatitude: 0, fromLongitude: 0, toLatitude: 0, toLongitude: 0))
        XCTAssertNil(TravelToolBearing.degrees(fromLatitude: 0, fromLongitude: 0, toLatitude: 0, toLongitude: 180))
        XCTAssertNil(TravelToolBearing.degrees(fromLatitude: .nan, fromLongitude: 0, toLatitude: 0, toLongitude: 1))
    }
    func testExplicitTripLinkPreservesWritingOriginalLinksAndOtherTrips() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("saved-trips.json")
        let oldID = UUID(), selectedID = UUID()
        let original = SavedTrip(stopIDs: [oldID], title: "  Rome & Vatican  ", notes: "\nExact writing\n",
            startDate: instant("2026-06-08T00:00:00Z"), endDate: instant("2026-06-14T00:00:00Z"),
            coverImageData: Data([1, 2, 3]), coverAssetLocalID: "private-photo", coverAssetCloudID: "cloud-photo",
            createdAt: instant("2026-01-01T00:00:00Z"), updatedAt: instant("2026-01-02T00:00:00Z"))
        let other = SavedTrip(stopIDs: [UUID()], title: "Schulenberg im Oberharz", createdAt: original.createdAt, updatedAt: original.updatedAt)
        try tripEncoder.encode([original, other]).write(to: url)
        let store = SavedTripStore(fileURL: url)
        // Match the existing BenchWorld lifetime workaround for the isolated-deinit shim.
        BenchWorld.retain(store)
        try store.linkExistingPlaces([selectedID, selectedID], to: original.id)
        let reopened = SavedTripStore(fileURL: url)
        BenchWorld.retain(reopened)
        var recovered = try XCTUnwrap(reopened.trips.first { $0.id == original.id })
        XCTAssertEqual(recovered.stopIDs, [oldID, selectedID])
        recovered.stopIDs = original.stopIDs; recovered.updatedAt = original.updatedAt
        XCTAssertEqual(recovered, original, "Only membership and its revision may change")
        XCTAssertEqual(reopened.trips.first { $0.id == other.id }, other)
        let bytes = try Data(contentsOf: url)
        try store.linkExistingPlaces([selectedID], to: original.id)
        XCTAssertEqual(try Data(contentsOf: url), bytes, "A repeat link must be a no-op")
        let mark = PlaceMark(id: selectedID, status: .visited, kind: .city, gazetteerID: "3169070", name: "Rome", countryISO2: "IT", source: .manual)
        let before = BackupService.MarkDTO(mark)
        XCTAssertFalse(Trip.unresolvedSavedTrips(marks: [mark], savedTrips: reopened.trips).contains { $0.saved?.id == original.id })
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
    }
    func testTripLinkFailsClosedOnUnreadableStoreAndFailedAtomicWrite() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("saved-trips.json")
        let corrupt = Data("unreadable original".utf8); try corrupt.write(to: url)
        let blocked = SavedTripStore(fileURL: url)
        BenchWorld.retain(blocked)
        XCTAssertThrowsError(try blocked.linkExistingPlaces([UUID()], to: UUID()))
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
        let trip = SavedTrip(stopIDs: [UUID()], title: "Parione")
        try tripEncoder.encode([trip]).write(to: url)
        let store = SavedTripStore(fileURL: url), before = store.trips
        BenchWorld.retain(store)
        try FileManager.default.moveItem(at: url, to: directory.appendingPathComponent("original.json"))
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        XCTAssertThrowsError(try store.linkExistingPlaces([UUID()], to: trip.id))
        XCTAssertEqual(store.trips, before)
    }
    func testNewToolEnginesAreBoundedAndReadOnly() throws {
        guard BenchTiers.includes(.small) else { return }
        let mark = PlaceMark(status: .visited, kind: .city, name: "Private", note: "Keep", source: .manual)
        let before = BackupService.MarkDTO(mark)
        let date = instant("2026-10-11T12:00:00Z")
        Bench.measure("tools.astronomyDay@small", op: "tools.astronomyDay", tier: .small, iterations: 8) {
            XCTAssertNotNil(TravelAstronomy.day(at: date, latitude: 38.72, longitude: -9.14, timeZone: zone("Europe/Lisbon")))
        }
        Bench.measure("tools.meetingSlots@small", op: "tools.meetingSlots", tier: .small, iterations: 8) {
            XCTAssertEqual(TravelMeetingPlanner.slots(in: DateInterval(start: date, duration: 86400),
                zones: Array(repeating: zone("Asia/Kathmandu"), count: 12), hours: Array(repeating: .init(), count: 12)).count, 96)
        }
        Bench.measure("tools.currencyRates@small", op: "tools.currencyRates", tier: .small, iterations: 8) {
            XCTAssertNotNil(try? TravelCurrencyRates.parse(feed))
        }
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
    }
}
