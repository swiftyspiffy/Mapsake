//
//  CountryTravelFactsTests.swift
//  MapsakeBenchTests
//
//  1.11.2 country-preparation coverage and read-only safety gates.
//

import XCTest
@testable import Mapsake

final class CountryTravelFactsTests: XCTestCase {
    func testCapitalWeatherPromptAppearsOnceAtTheRelevantMoment() {
        XCTAssertTrue(CapitalWeatherPromptPolicy.shouldPrompt(
            isCountryDetail: true, weatherEnabled: false, shownVersion: 0))
        XCTAssertFalse(CapitalWeatherPromptPolicy.shouldPrompt(
            isCountryDetail: false, weatherEnabled: false, shownVersion: 0),
            "City, region, and airport stories must not interrupt the user with a capital prompt")
        XCTAssertFalse(CapitalWeatherPromptPolicy.shouldPrompt(
            isCountryDetail: true, weatherEnabled: true, shownVersion: 0),
            "A user who already enabled weather has already made the choice")
        XCTAssertFalse(CapitalWeatherPromptPolicy.shouldPrompt(
            isCountryDetail: true, weatherEnabled: false,
            shownVersion: CapitalWeatherPromptPolicy.currentVersion),
            "Declining the current prompt must not cause repeated prompting")
    }

    @MainActor
    func testCapitalWeatherPromptEvaluationDoesNotMutateTravelData() {
        let date = Date(timeIntervalSince1970: 1_710_000_000)
        let manual = PlaceMark(
            status: .visited, kind: .country, gazetteerID: "DE", name: "Germany",
            countryISO2: "DE", startDate: date, endDate: date,
            presenceDays: [date], source: .manual)
        manual.note = "Keep this exact note"
        let imported = PlaceMark(
            status: .next, kind: .city, gazetteerID: "3117735", name: "Madrid",
            countryISO2: "ES", startDate: date, endDate: date, source: .imported)
        let marks = [manual, imported]
        let before = marks.map(BackupService.MarkDTO.init)

        for shownVersion in 0...CapitalWeatherPromptPolicy.currentVersion {
            _ = CapitalWeatherPromptPolicy.shouldPrompt(
                isCountryDetail: true, weatherEnabled: false, shownVersion: shownVersion)
        }

        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
        XCTAssertEqual(manual.note, "Keep this exact note")
    }

    func testGermanyTravelFactsUseBundledReferenceData() throws {
        let facts = try XCTUnwrap(GazetteerService.shared.countryTravelFacts(iso2: "DE"))

        XCTAssertEqual(facts.capital, "Berlin")
        XCTAssertGreaterThan(try XCTUnwrap(facts.population), 80_000_000)
        XCTAssertEqual(facts.currencyCode, "EUR")
        XCTAssertEqual(facts.callingCode, "49")
        XCTAssertEqual(facts.internetDomain, ".de")
        XCTAssertTrue(facts.languageCodes.contains("de"))
        XCTAssertEqual(facts.drivingSide, "right")
        XCTAssertTrue(facts.emergencyNumbers.contains { $0.number == "112" })
        XCTAssertEqual(facts.voltages, [230])
        XCTAssertEqual(facts.frequencies, [50])
        XCTAssertEqual(Set(facts.plugTypes), [.c, .f])
    }

    func testUSAndCanadaReferenceCoverageIsComplete() throws {
        let expectations: [String: (capital: String, currency: String, calling: String,
                                    voltage: Int, frequency: Int,
                                    plugs: Set<ElectricalPlugType>)] = [
            "US": ("Washington", "USD", "1", 120, 60, [.a, .b]),
            "CA": ("Ottawa", "CAD", "1", 120, 60, [.a, .b])
        ]
        for (iso, expected) in expectations {
            let facts = try XCTUnwrap(GazetteerService.shared.countryTravelFacts(iso2: iso))
            XCTAssertEqual(facts.capital, expected.capital)
            XCTAssertEqual(facts.currencyCode, expected.currency)
            XCTAssertEqual(facts.callingCode, expected.calling)
            XCTAssertTrue(facts.voltages.contains(expected.voltage))
            XCTAssertTrue(facts.frequencies.contains(expected.frequency))
            XCTAssertTrue(Set(facts.plugTypes).isSuperset(of: expected.plugs))
            XCTAssertFalse(facts.languageCodes.isEmpty)
            XCTAssertFalse(facts.emergencyNumbers.isEmpty)
        }
    }

    func testHistoricalDrivingSideStatementsAreExcluded() throws {
        let argentina = try XCTUnwrap(
            GazetteerService.shared.countryTravelFacts(iso2: "AR"))
        XCTAssertEqual(
            argentina.drivingSide, "right",
            "Argentina's ended pre-1945 left-driving statement must not ship as current guidance")
    }

    func testEveryBundledCountryHasAReadOnlyFactsRecord() {
        let countries = GazetteerService.shared.countries()
        XCTAssertGreaterThanOrEqual(countries.count, 250)
        XCTAssertTrue(countries.allSatisfy {
            GazetteerService.shared.countryTravelFacts(iso2: $0.rawID)?.iso2 == $0.rawID
        })
        XCTAssertGreaterThanOrEqual(countries.filter {
            (GazetteerService.shared.countryTravelFacts(iso2: $0.rawID)?.population ?? 0) > 0
        }.count, 245)
    }

    func testEveryNamedCapitalUsesAStableCityAndReviewedPassengerGateway() throws {
        let gazetteer = GazetteerService.shared
        let countries = gazetteer.countries()
        let facts = countries.compactMap { gazetteer.countryTravelFacts(iso2: $0.rawID) }

        XCTAssertEqual(facts.count, 252)
        XCTAssertEqual(facts.filter { $0.capitalCityID != nil }.count, 246)
        XCTAssertEqual(facts.filter { $0.capitalAirportIATA != nil }.count, 241)
        XCTAssertGreaterThanOrEqual(
            facts.filter { $0.capitalAirportAnnualPassengers != nil }.count, 195)

        for fact in facts {
            guard let capital = fact.capital else {
                XCTAssertNil(fact.capitalCityID)
                XCTAssertNil(fact.capitalAirportIATA)
                continue
            }
            let clock = try XCTUnwrap(
                gazetteer.capitalClockCity(countryISO2: fact.iso2, capital: capital),
                "\(fact.iso2) must resolve its reviewed capital by stable GeoNames ID")
            XCTAssertEqual(clock.place.rawID, fact.capitalCityID)
            let capitalCoordinate = (
                try XCTUnwrap(clock.place.latitude),
                try XCTUnwrap(clock.place.longitude))

            let airport = gazetteer.capitalAreaAirport(
                countryISO2: fact.iso2,
                capitalCoordinate: capitalCoordinate)
            XCTAssertEqual(
                airport?.rawID, fact.capitalAirportIATA,
                "\(fact.iso2) must return exactly its reviewed passenger gateway")
        }
    }

    func testCapitalPassengerGatewayRegressionsCoverMajorMultiAirportCities() throws {
        let expected: [String: String] = [
            "AD": "BCN", "AE": "AUH", "AO": "NBJ", "CA": "YOW",
            "CH": "ZRH", "CN": "PEK", "DE": "BER", "ES": "MAD",
            "FJ": "NAN", "FR": "CDG", "GB": "LHR", "HN": "XPL",
            "IT": "FCO", "JP": "HND", "KR": "ICN", "LI": "ZRH",
            "MC": "NCE", "SG": "SIN", "SM": "BLQ", "SN": "DSS",
            "UA": "KBP", "US": "IAD", "VA": "FCO",
        ]
        for (iso2, iata) in expected {
            let facts = try XCTUnwrap(GazetteerService.shared.countryTravelFacts(iso2: iso2))
            XCTAssertEqual(facts.capitalAirportIATA, iata)
            XCTAssertNotNil(facts.capitalAirportSelectionBasis)
            XCTAssertGreaterThan(try XCTUnwrap(facts.capitalAirportDistanceKM), 0)
        }
    }

    func testReviewedAdministrativeCapitalsDoNotRegressToLegacyNames() throws {
        let expected: [String: (name: String, cityID: String)] = [
            "GS": ("King Edward Point", "3426414"),
            "LK": ("Sri Jayewardenepura Kotte", "1238992"),
        ]
        for (iso2, expectedCapital) in expected {
            let facts = try XCTUnwrap(GazetteerService.shared.countryTravelFacts(iso2: iso2))
            XCTAssertEqual(facts.capital, expectedCapital.name)
            XCTAssertEqual(facts.capitalCityID, expectedCapital.cityID)
            let clock = try XCTUnwrap(
                GazetteerService.shared.capitalClockCity(
                    countryISO2: iso2, capital: expectedCapital.name))
            XCTAssertEqual(clock.place.rawID, expectedCapital.cityID)
        }
    }

    func testPlacesWithoutPublicPassengerAirportsDoNotFallBackToMisleadingFields() throws {
        for iso2 in ["GS", "IO", "PN", "PS", "TF"] {
            let facts = try XCTUnwrap(GazetteerService.shared.countryTravelFacts(iso2: iso2))
            let capital = try XCTUnwrap(facts.capital)
            let clock = try XCTUnwrap(
                GazetteerService.shared.capitalClockCity(countryISO2: iso2, capital: capital))
            let capitalCoordinate = (
                try XCTUnwrap(clock.place.latitude),
                try XCTUnwrap(clock.place.longitude))
            XCTAssertNil(facts.capitalAirportIATA)
            XCTAssertEqual(facts.capitalAirportSelectionBasis, "no-public-passenger-airport")
            XCTAssertNil(GazetteerService.shared.capitalAreaAirport(
                countryISO2: iso2,
                capitalCoordinate: capitalCoordinate))
        }
    }

    func testEuropeanCorePreparationCoverageStaysHigh() {
        let europe = GazetteerService.shared.countries(inContinent: "EU")
        let complete = europe.filter { country in
            guard let facts = GazetteerService.shared.countryTravelFacts(iso2: country.rawID) else {
                return false
            }
            return facts.capital?.isEmpty == false
                && facts.currencyCode?.isEmpty == false
                && facts.callingCode?.isEmpty == false
                && !facts.languageCodes.isEmpty
        }
        XCTAssertGreaterThanOrEqual(Double(complete.count) / Double(europe.count), 0.95)
    }

    func testPlugDiagramCatalogCoversTypesAThroughO() {
        XCTAssertEqual(ElectricalPlugType.allCases.map(\.rawValue),
                       ["A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O"])
        XCTAssertTrue(
            ElectricalPlugType.normalized(from: [], countryISO2: "TH").contains(.o),
            "Thailand's Type O supplement must remain available even while upstream data omits it")
    }

    func testUnmarkedCountrySelectionStaysReadOnlyAndUsesPreferredLens() {
        let selection = AtlasCountrySelection.resolve(
            iso: "de",
            preferredStatus: .next,
            markedCountries: [.visited: ["FR"], .lived: ["US"], .next: []]
        )

        XCTAssertEqual(selection.iso, "DE")
        XCTAssertEqual(selection.status, .next)
        XCTAssertFalse(selection.isMarked)
    }

    func testMarkedCountrySelectionFindsExistingLens() {
        let selection = AtlasCountrySelection.resolve(
            iso: "DE",
            preferredStatus: .visited,
            markedCountries: [.visited: [], .lived: ["DE"], .next: []]
        )

        XCTAssertEqual(selection.status, .lived)
        XCTAssertTrue(selection.isMarked)
    }

    @MainActor
    func testBrowsingFactsDoesNotMutateManualOrImportedData() throws {
        let day = Date(timeIntervalSince1970: 1_700_000_000)
        let manual = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            countryISO2: "DE", startDate: day, endDate: day,
            presenceDays: [day], source: .manual)
        manual.note = "Irreplaceable note"
        let imported = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "6094817", name: "Ottawa",
            countryISO2: "CA", startDate: day, endDate: day, source: .imported)
        let marks = [manual, imported]
        let before = marks.map(BackupService.MarkDTO.init)

        for iso in ["DE", "CA", "US", "FR", "JP"] {
            _ = GazetteerService.shared.countryTravelFacts(iso2: iso)
            _ = GazetteerService.shared.countryTimeZoneIdentifiers(iso2: iso)
        }

        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
        XCTAssertEqual(manual.note, "Irreplaceable note")
    }

    @MainActor
    func testFullCapitalAirportAuditCannotMutateAnyUserPlaceField() throws {
        let day = Date(timeIntervalSince1970: 1_700_000_000)
        let manual = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            countryISO2: "DE", startDate: day, endDate: day,
            presenceDays: [day], source: .manual)
        manual.note = "Hand-entered and irreplaceable"
        manual.subtitle = "Custom subtitle"
        let imported = PlaceMark(
            status: .next, kind: .airport, gazetteerID: "FCO", name: "Rome Fiumicino",
            countryISO2: "IT", startDate: day, endDate: day, source: .imported)
        let marks = [manual, imported]
        let before = marks.map(BackupService.MarkDTO.init)

        for country in GazetteerService.shared.countries() {
            guard let facts = GazetteerService.shared.countryTravelFacts(iso2: country.rawID),
                  let capital = facts.capital,
                  let clock = GazetteerService.shared.capitalClockCity(
                    countryISO2: country.rawID, capital: capital),
                  let latitude = clock.place.latitude,
                  let longitude = clock.place.longitude else { continue }
            _ = GazetteerService.shared.capitalAreaAirport(
                countryISO2: country.rawID,
                capitalCoordinate: (latitude, longitude))
        }

        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
        XCTAssertEqual(manual.note, "Hand-entered and irreplaceable")
        XCTAssertEqual(manual.subtitle, "Custom subtitle")
    }

    func testCapitalWeatherRequestContainsOnlyReferenceCoordinateAndWeatherFields() throws {
        let url = try XCTUnwrap(CapitalWeatherService.requestURL(
            latitude: 52.52, longitude: 13.405))
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, "api.open-meteo.com")
        XCTAssertEqual(Set(components.queryItems?.map(\.name) ?? []),
                       ["latitude", "longitude", "current", "timezone"])
        XCTAssertFalse(url.absoluteString.localizedCaseInsensitiveContains("place"))
        XCTAssertFalse(url.absoluteString.localizedCaseInsensitiveContains("photo"))
        XCTAssertFalse(url.absoluteString.localizedCaseInsensitiveContains("user"))
    }

    func testCapitalWeatherResponseDecodes() throws {
        let data = try XCTUnwrap("""
            {"current":{"time":"2026-08-17T12:00","temperature_2m":21.4,"weather_code":2}}
            """.data(using: .utf8))
        let snapshot = try CapitalWeatherService.decode(data)
        XCTAssertEqual(snapshot.temperatureCelsius, 21.4, accuracy: 0.001)
        XCTAssertEqual(snapshot.weatherCode, 2)
    }

    func testSolarEventsAreDeterministicAndOrdered() throws {
        var calendar = Calendar(identifier: .gregorian)
        let berlin = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        calendar.timeZone = berlin
        let day = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 6, day: 21, hour: 12)))

        let first = SolarDayEngine.events(
            on: day, latitude: 52.52, longitude: 13.405, timeZone: berlin)
        let second = SolarDayEngine.events(
            on: day, latitude: 52.52, longitude: 13.405, timeZone: berlin)

        XCTAssertEqual(first, second)
        XCTAssertLessThan(try XCTUnwrap(first.sunrise), try XCTUnwrap(first.sunset))
        XCTAssertFalse(first.isPolarDay)
        XCTAssertFalse(first.isPolarNight)
    }

    func testCountryFactsLookupBenchmark() {
        let countries = GazetteerService.shared.countries()
        measure {
            for _ in 0..<10 {
                for country in countries {
                    _ = GazetteerService.shared.countryTravelFacts(iso2: country.rawID)
                }
            }
        }
    }
}
