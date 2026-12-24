//
//  TripRegressionTests.swift
//  MapsakeBenchTests
//
//  Regression fixtures: a photo-backed journey must not become
//  duplicate country/region stops or one multi-year trip when the same place is revisited.
//

import XCTest
@testable import Mapsake

@MainActor
final class TripRegressionTests: XCTestCase {
    private let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    private func mark(
        _ name: String,
        kind: PlaceKind,
        id: String,
        country: String,
        region: String? = nil,
        start: Date,
        end: Date? = nil,
        days: [Date] = [],
        source: EntrySource = .photo
    ) -> PlaceMark {
        PlaceMark(
            status: .visited,
            kind: kind,
            gazetteerID: id,
            name: name,
            countryISO2: country,
            regionCode: region,
            startDate: start,
            endDate: end ?? start,
            presenceDays: days,
            photoCount: max(days.count, 1),
            source: source
        )
    }

    func testGermanStatesLocalizeForDisplayWithoutChangingStoredNames() {
        let german = Locale(identifier: "de")
        let expected = [
            "Baden-Württemberg": "Baden-Württemberg",
            "Bavaria": "Bayern",
            "Berlin": "Berlin",
            "Brandenburg": "Brandenburg",
            "Bremen": "Bremen",
            "Hamburg": "Hamburg",
            "Hesse": "Hessen",
            "Lower Saxony": "Niedersachsen",
            "Mecklenburg-Vorpommern": "Mecklenburg-Vorpommern",
            "North Rhine-Westphalia": "Nordrhein-Westfalen",
            "Rhineland-Palatinate": "Rheinland-Pfalz",
            "Saarland": "Saarland",
            "Saxony": "Sachsen",
            "Saxony-Anhalt": "Sachsen-Anhalt",
            "Schleswig-Holstein": "Schleswig-Holstein",
            "Thuringia": "Thüringen",
        ]

        for (storedName, displayedName) in expected {
            XCTAssertEqual(
                PlaceNameLocalization.name(
                    storedName, kind: .region, countryISO2: "DE", locale: german
                ),
                displayedName
            )
        }
        XCTAssertEqual(
            PlaceNameLocalization.name("Saxony", kind: .region, countryISO2: "US", locale: german),
            "Saxony"
        )
        XCTAssertEqual(
            PlaceNameLocalization.name("Leipzig", kind: .city, countryISO2: "DE", locale: german),
            "Leipzig"
        )
    }

    func testPhotoHierarchyProducesOnlyTheMostSpecificTripStop() {
        let visited = date(1983, 7, 1)
        let marks = [
            mark("Austria", kind: .country, id: "AT", country: "AT", start: visited, days: [visited]),
            mark("Salzburg", kind: .region, id: "AT.05", country: "AT", region: "AT.05",
                 start: visited, days: [visited]),
            mark("Salzburg", kind: .city, id: "2766824", country: "AT", region: "AT.05",
                 start: visited, days: [visited]),
        ]

        let trips = Trip.group(marks)

        XCTAssertEqual(trips.count, 1)
        XCTAssertEqual(trips[0].stops.map(\.kind), [.city])
        XCTAssertEqual(trips[0].stops.map(\.name), ["Salzburg"])
    }

    func testPhotoHierarchyRetainsDistinctCitiesButNotTheirAncestors() {
        let first = date(1983, 7, 1)
        let second = date(1983, 7, 4)
        let marks = [
            mark("Austria", kind: .country, id: "AT", country: "AT", start: first,
                 end: second, days: [first, second]),
            mark("Salzburg", kind: .region, id: "AT.05", country: "AT", region: "AT.05",
                 start: first, days: [first]),
            mark("Salzburg", kind: .city, id: "2766824", country: "AT", region: "AT.05",
                 start: first, days: [first]),
            mark("Vienna", kind: .region, id: "AT.09", country: "AT", region: "AT.09",
                 start: second, days: [second]),
            mark("Vienna", kind: .city, id: "2761369", country: "AT", region: "AT.09",
                 start: second, days: [second]),
        ]

        let trips = Trip.group(marks)

        XCTAssertEqual(trips.count, 1)
        XCTAssertEqual(Set(trips[0].stops.map(\.name)), ["Salzburg", "Vienna"])
        XCTAssertTrue(trips[0].stops.allSatisfy { $0.kind == .city })
    }

    func testSeparatedPresenceDayWindowsBecomeSeparateTrips() {
        let aprilStart = date(2023, 4, 23)
        let aprilEnd = date(2023, 4, 25)
        let julyStart = date(2026, 7, 24)
        let julyEnd = date(2026, 7, 26)
        let vienna = mark(
            "Vienna", kind: .city, id: "2761369", country: "AT", region: "AT.09",
            start: aprilStart, end: julyEnd,
            days: [aprilStart, aprilEnd, julyStart, julyEnd]
        )

        let trips = Trip.group([vienna]).sorted { $0.start < $1.start }

        XCTAssertEqual(trips.count, 2)
        XCTAssertEqual(trips.map { calendar.component(.year, from: $0.start) }, [2023, 2026])
        XCTAssertEqual(trips[0].end, aprilEnd)
        XCTAssertEqual(trips[1].end, julyEnd)
        XCTAssertNotEqual(trips[0].id, trips[1].id)
    }

    func testOverlappingLongVisitKeepsCurrentTripWindowOpen() {
        // The first visit overlaps the third. Grouping against only the immediately preceding
        // short visit incorrectly splits the third stop away from the active trip window.
        let longStart = date(2025, 4, 1)
        let longEnd = date(2025, 4, 20)
        let shortVisit = date(2025, 4, 5)
        // This stop is within the current three-day grouping window of the long visit, but far
        // outside that window when measured from the intervening one-day stop.
        let finalVisit = date(2025, 4, 23)
        let marks = [
            mark("Paris", kind: .city, id: "2988507", country: "FR",
                 start: longStart, end: longEnd, source: .imported),
            mark("Brussels", kind: .city, id: "2800866", country: "BE",
                 start: shortVisit, source: .imported),
            mark("Amsterdam", kind: .city, id: "2759794", country: "NL",
                 start: finalVisit, source: .imported),
        ]

        let trips = Trip.group(marks)

        XCTAssertEqual(trips.count, 1)
        XCTAssertEqual(trips[0].end, finalVisit)
    }

    func testImportedDateRangeWithoutPhotoDaysRemainsOneTrip() {
        let start = date(2024, 6, 1)
        let end = date(2024, 6, 12)
        let imported = mark("Tokyo", kind: .city, id: "1850147", country: "JP",
                            start: start, end: end, source: .imported)

        let trips = Trip.group([imported])

        XCTAssertEqual(trips.count, 1)
        XCTAssertEqual(trips[0].start, start)
        XCTAssertEqual(trips[0].end, end)
        XCTAssertEqual(trips[0].stops.map(\.name), ["Tokyo"])
    }

    func testSavingOneOccurrenceDoesNotHideALaterVisitToTheSamePlace() throws {
        let april = date(2023, 4, 23)
        let july = date(2026, 7, 24)
        let vienna = mark(
            "Vienna", kind: .city, id: "2761369", country: "AT", region: "AT.09",
            start: april, end: july, days: [april, july]
        )
        let automatic = Trip.group([vienna]).sorted { $0.start < $1.start }
        XCTAssertEqual(automatic.count, 2)
        let saved = SavedTrip(
            stopIDs: [vienna.id], title: "Spring in Vienna", notes: "",
            startDate: automatic[0].start, endDate: automatic[0].end
        )

        let assembled = Trip.assemble(marks: [vienna], savedTrips: [saved])

        XCTAssertEqual(assembled.count, 2)
        XCTAssertEqual(assembled.filter { $0.saved != nil }.count, 1)
        XCTAssertTrue(assembled.contains { calendar.component(.year, from: $0.start) == 2026 })
    }

    func testHiddenTripSuppressesOnlyItsMatchingVisit() throws {
        let april = date(2023, 4, 23)
        let july = date(2026, 7, 24)
        let vienna = mark(
            "Vienna", kind: .city, id: "2761369", country: "AT", region: "AT.09",
            start: april, end: july, days: [april, july]
        )
        let automatic = Trip.group([vienna]).sorted { $0.start < $1.start }
        XCTAssertEqual(automatic.count, 2)
        let hidden = SavedTrip(
            stopIDs: [vienna.id], startDate: automatic[0].start, endDate: automatic[0].end,
            hiddenFromHistory: true
        )

        let assembled = Trip.assemble(marks: [vienna], savedTrips: [hidden])

        XCTAssertEqual(assembled.count, 1)
        XCTAssertEqual(calendar.component(.year, from: assembled[0].start), 2026)
    }

    func testRestoredHiddenTripReturnsToHistory() throws {
        let day = date(2025, 8, 4)
        let paris = mark("Paris", kind: .city, id: "2988507", country: "FR", start: day)
        let restored = SavedTrip(
            stopIDs: [paris.id], startDate: day, endDate: day, hiddenFromHistory: false
        )

        let assembled = Trip.assemble(marks: [paris], savedTrips: [restored])

        XCTAssertEqual(assembled.count, 1)
        XCTAssertNotNil(assembled[0].saved)
    }

    func testEquivalentSavedTripSidecarsDisplayOnceWithoutDeletingEitherRecord() {
        let day = date(2025, 8, 4)
        let paris = mark("Paris", kind: .city, id: "2988507", country: "FR", start: day)
        let older = SavedTrip(
            stopIDs: [paris.id], title: "Paris", startDate: day, endDate: day,
            createdAt: date(2025, 8, 5), updatedAt: date(2025, 8, 5))
        let richer = SavedTrip(
            stopIDs: [paris.id], title: "Summer in Paris", notes: "Keep this writing",
            startDate: day, endDate: day,
            createdAt: date(2025, 8, 6), updatedAt: date(2025, 8, 6))
        let sourceSidecars = [older, richer]

        let assembled = Trip.assemble(marks: [paris], savedTrips: sourceSidecars)

        XCTAssertEqual(assembled.count, 1)
        XCTAssertEqual(assembled.first?.title, "Summer in Paris")
        XCTAssertEqual(sourceSidecars.count, 2, "presentation dedupe must not delete persisted sidecars")
    }

    func testRemovingOneStopFromTripLeavesPlaceAndOtherStopsVisible() {
        let day = date(2025, 8, 4)
        let paris = mark("Paris", kind: .city, id: "2988507", country: "FR", start: day)
        let lyon = mark("Lyon", kind: .city, id: "2996944", country: "FR", start: day)
        let saved = SavedTrip(
            stopIDs: [paris.id, lyon.id], title: "France", startDate: day, endDate: day,
            excludedStopIDs: [paris.id])

        let assembled = Trip.assemble(marks: [paris, lyon], savedTrips: [saved])

        XCTAssertEqual(assembled.count, 1)
        XCTAssertEqual(assembled[0].stops.map(\.id), [lyon.id])
        XCTAssertEqual(Set([paris, lyon].map(\.id)), [paris.id, lyon.id],
                       "trip-only removal must not mutate the source marks")
    }

    func testVaticanCountryOnlyVisitAppearsInTravelHistory() {
        let day = date(2025, 4, 20)
        let vatican = mark(
            "Vatican City", kind: .country, id: "VA", country: "VA",
            start: day, days: [day], source: .photo)

        let trips = Trip.group([vatican])

        XCTAssertEqual(trips.count, 1)
        XCTAssertEqual(trips[0].stops.map(\.gazetteerID), ["VA"])
    }

    func testManualHierarchyUsesCityByDefaultAndCanShowEveryLevel() {
        let day = date(2025, 4, 20)
        let marks = [
            mark("France", kind: .country, id: "FR", country: "FR", start: day, source: .manual),
            mark("Île-de-France", kind: .region, id: "FR.11", country: "FR", region: "FR.11",
                 start: day, source: .manual),
            mark("Paris", kind: .city, id: "2988507", country: "FR", region: "FR.11",
                 start: day, source: .manual)
        ]

        XCTAssertEqual(Trip.group(marks).first?.stops.map(\.kind), [.city])
        XCTAssertEqual(Set(Trip.group(marks, includeHierarchy: true).first?.stops.map(\.kind) ?? []),
                       [.country, .region, .city])
    }

    func testManualHierarchyBorrowsCityDatesForPresentationWithoutMutatingAncestors() {
        let day = date(1983, 7, 1)
        let continent = PlaceMark(
            status: .visited, kind: .continent, gazetteerID: "EU", name: "Europe",
            continentCode: "EU", source: .manual
        )
        let country = PlaceMark(
            status: .visited, kind: .country, gazetteerID: "AT", name: "Austria",
            countryISO2: "AT", continentCode: "EU", source: .manual
        )
        let region = PlaceMark(
            status: .visited, kind: .region, gazetteerID: "AT.05", name: "Salzburg",
            countryISO2: "AT", regionCode: "AT.05", continentCode: "EU", source: .manual
        )
        let city = mark(
            "Salzburg", kind: .city, id: "2766824", country: "AT", region: "AT.05",
            start: day, source: .manual
        )
        city.continentCode = "EU"
        let marks = [continent, country, region, city]

        XCTAssertEqual(Trip.group(marks).first?.stops.map(\.kind), [.city])
        XCTAssertEqual(
            Set(Trip.group(marks, includeHierarchy: true).first?.stops.map(\.kind) ?? []),
            [.continent, .country, .region, .city]
        )
        XCTAssertNil(continent.startDate)
        XCTAssertNil(country.startDate)
        XCTAssertNil(region.startDate)
        XCTAssertEqual(city.startDate, day)
    }

    func testManualHierarchyMatchesOnlyTheDestinationStatus() {
        let day = date(1983, 7, 1)
        let livedCountry = PlaceMark(
            status: .lived, kind: .country, gazetteerID: "AT", name: "Austria",
            countryISO2: "AT", source: .manual
        )
        let visitedCity = mark(
            "Salzburg", kind: .city, id: "2766824", country: "AT",
            start: day, source: .manual
        )

        XCTAssertEqual(Trip.group([livedCountry, visitedCity], includeHierarchy: true)
            .first?.stops.map(\.kind), [.city])
        XCTAssertNil(livedCountry.startDate)
    }

    func testSuppressedCountryAncestorStillDefinesTheFullTripRange() {
        let start = date(2025, 5, 1)
        let end = date(2025, 5, 10)
        let marks = [
            mark("Singapore", kind: .country, id: "SG", country: "SG",
                 start: start, end: end, source: .photo),
            mark("Singapore", kind: .city, id: "1880252", country: "SG",
                 start: start, source: .photo)
        ]

        let trip = Trip.group(marks).first

        XCTAssertEqual(trip?.start, start)
        XCTAssertEqual(trip?.end, end)
        XCTAssertEqual(trip?.stops.map(\.kind), [.city])
    }

    func testLongestSpecificStopBecomesPrimaryInsteadOfFirstAirport() {
        let first = date(2025, 5, 1)
        let singaporeEnd = date(2025, 5, 10)
        let helsinki = mark("Helsinki Airport", kind: .airport, id: "HEL", country: "FI",
                            start: first, source: .photo)
        let singapore = mark("Singapore", kind: .city, id: "1880252", country: "SG",
                             start: first, end: singaporeEnd, source: .photo)

        let trip = Trip.group([helsinki, singapore]).first

        XCTAssertEqual(trip?.primaryStop?.name, "Singapore")
        XCTAssertEqual(trip?.suggestedTitle, "Singapore & Helsinki Airport")
    }

    func testCompactTripCardAlwaysIncludesPrimaryDestination() throws {
        let start = date(2025, 5, 1)
        let marks = [
            mark("Helsinki Airport", kind: .airport, id: "HEL", country: "FI", start: start),
            mark("Helsinki", kind: .city, id: "658225", country: "FI", start: start),
            mark("Stockholm", kind: .city, id: "2673730", country: "SE", start: start),
            mark("Copenhagen", kind: .city, id: "2618425", country: "DK", start: start),
            mark("Singapore", kind: .city, id: "1880252", country: "SG",
                 start: start, end: date(2025, 5, 10))
        ]
        let trip = try XCTUnwrap(Trip.group(marks).first)

        XCTAssertEqual(trip.compactStops().count, 4)
        XCTAssertTrue(trip.compactStops().contains { $0.name == "Singapore" })
    }

    func testSavedTripKeepsExplicitSameDayStopOrder() throws {
        let day = date(2026, 7, 4)
        let berlin = mark("Berlin", kind: .city, id: "2950159", country: "DE",
                          start: day, source: .imported)
        let potsdam = mark("Potsdam", kind: .city, id: "2852458", country: "DE",
                           start: day, source: .imported)
        let saved = SavedTrip(
            stopIDs: [potsdam.id, berlin.id], title: "Brandenburg",
            startDate: day, endDate: day
        )
        let before = [berlin, potsdam].map(BackupService.MarkDTO.init)

        let assembled = Trip.assemble(marks: [berlin, potsdam], savedTrips: [saved])

        XCTAssertEqual(try XCTUnwrap(assembled.first).stops.map(\.id), [potsdam.id, berlin.id])
        XCTAssertEqual([berlin, potsdam].map(BackupService.MarkDTO.init), before)
        XCTAssertEqual(saved.stopIDs, [potsdam.id, berlin.id])
    }

    func testSavedImportedTripPresentsNewPhotoStopWithoutWritingMembership() throws {
        let first = date(2026, 5, 1)
        let second = date(2026, 5, 3)
        let berlin = mark("Berlin", kind: .city, id: "2950159", country: "DE",
                          start: first, source: .imported)
        let potsdam = mark("Potsdam", kind: .city, id: "2852458", country: "DE",
                           start: second, source: .photo)
        let saved = SavedTrip(
            stopIDs: [berlin.id], title: "Berlin trip", notes: "Keep my note",
            startDate: first, endDate: second
        )
        let before = [berlin, potsdam].map(BackupService.MarkDTO.init)
        let savedIDsBefore = saved.stopIDs

        let assembled = Trip.assemble(marks: [berlin, potsdam], savedTrips: [saved])

        let trip = try XCTUnwrap(assembled.first { $0.saved?.id == saved.id })
        XCTAssertEqual(trip.stops.map(\.id), [berlin.id, potsdam.id])
        XCTAssertEqual(trip.saved?.notes, "Keep my note")
        XCTAssertEqual(trip.destructiveStopIDs, [berlin.id],
                       "read-only enrichment must never expand destructive scope")
        XCTAssertEqual(saved.stopIDs, savedIDsBefore,
                       "automatic photo enrichment must stay read-only until the user saves")
        XCTAssertEqual([berlin, potsdam].map(BackupService.MarkDTO.init), before,
                       "assembling Travel History must never alter imported or photo records")
    }

    func testBonnPhotoAppearsWhenLegacyMarkOnlyHasPresenceDay() throws {
        // A legacy mark may store the day of a photo without a date range.
        let romeStart = date(2021, 6, 8)
        let romeEnd = date(2021, 6, 14)
        let bonnDay = date(2021, 8, 16)
        let rome = mark(
            "Rome", kind: .city, id: "3169070", country: "IT", region: "IT.07",
            start: romeStart, end: romeEnd, source: .imported
        )
        let bonn = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2946447", name: "Bonn",
            latitude: 50.73, longitude: 7.10, countryISO2: "DE", regionCode: "DE.07",
            presenceDays: [bonnDay], photoCount: 1, source: .photo
        )
        let savedRome = SavedTrip(
            stopIDs: [rome.id], title: "Rome", notes: "Keep imported writing",
            startDate: romeStart, endDate: romeEnd
        )
        let marks = [rome, bonn]
        let marksBefore = marks.map(BackupService.MarkDTO.init)
        let sidecarBefore = savedRome

        let assembled = Trip.assemble(marks: marks, savedTrips: [savedRome])

        let newest = try XCTUnwrap(assembled.first)
        XCTAssertEqual(newest.stops.map(\.gazetteerID), ["2946447"])
        XCTAssertEqual(newest.start, bonnDay)
        XCTAssertEqual(assembled.map(\.title), ["Bonn", "Rome"])
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), marksBefore,
                       "Travel History date recovery must be a read-only projection")
        XCTAssertEqual(savedRome, sidecarBefore,
                       "displaying new photo evidence must not rewrite an imported trip")
        XCTAssertNil(bonn.startDate)
        XCTAssertNil(bonn.endDate)
    }

    func testPhotoManualAndFutureTripsAlwaysAppearWithoutMutation() {
        // Follow-up report: two photo dates, a manually dated July place, and an October Next
        // place appeared inconsistently in build 51. Exercise that mixed library repeatedly so
        // ordering, status, and the read-only evidence-day fallback cannot depend on hash order.
        let romeStart = date(2021, 6, 8)
        let romeEnd = date(2021, 6, 14)
        let julyStart = date(2021, 7, 4)
        let julyEnd = date(2021, 7, 11)
        let firstPhoto = date(2021, 8, 16)
        let secondPhoto = date(2021, 8, 17)
        let octoberStart = date(2021, 10, 3)
        let octoberEnd = date(2021, 10, 14)

        let rome = mark(
            "Rome", kind: .city, id: "3169070", country: "IT", region: "IT.07",
            start: romeStart, end: romeEnd, source: .imported
        )
        let julyManual = mark(
            "Aachen", kind: .city, id: "3247449", country: "DE", region: "DE.07",
            start: julyStart, end: julyEnd, source: .manual
        )
        let photoOnly = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2946447", name: "Bonn",
            latitude: 50.73, longitude: 7.10, countryISO2: "DE", regionCode: "DE.07",
            presenceDays: [firstPhoto, secondPhoto], photoCount: 2, source: .photo
        )
        let future = PlaceMark(
            status: .next, kind: .city, gazetteerID: "2267057", name: "Lisbon",
            latitude: 38.72, longitude: -9.14, countryISO2: "PT", regionCode: "PT.14",
            startDate: octoberStart, endDate: octoberEnd, source: .manual
        )
        let savedRome = SavedTrip(
            stopIDs: [rome.id], title: "Rome", notes: "Imported and kept",
            startDate: romeStart, endDate: romeEnd
        )
        let marks = [rome, julyManual, photoOnly, future]
        let marksBefore = marks.map(BackupService.MarkDTO.init)
        let sidecarBefore = savedRome
        let expectedTitles = ["Lisbon", "Bonn", "Aachen", "Rome"]

        for _ in 0..<25 {
            let trips = Trip.assemble(marks: marks, savedTrips: [savedRome])
            XCTAssertEqual(trips.map(\.title), expectedTitles)
            XCTAssertEqual(trips.map(\.start), [octoberStart, firstPhoto, julyStart, romeStart])
            XCTAssertEqual(trips.first?.primaryStop?.status, .next)
            XCTAssertEqual(trips[1].end, secondPhoto)
        }

        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), marksBefore)
        XCTAssertEqual(savedRome, sidecarBefore)
        XCTAssertNil(photoOnly.startDate)
        XCTAssertNil(photoOnly.endDate)
    }

    func testPhotoOnlyStopJoinsSavedImportedTripByDatesWithoutWritingMembership() throws {
        // A photo may resolve to a newly discovered city that was not part of the original Been
        // import. There is then no UUID overlap, so strict date overlap is the only safe join.
        let start = date(2021, 5, 1)
        let photoDay = date(2021, 5, 3)
        let end = date(2021, 5, 5)
        let berlin = mark(
            "Berlin", kind: .city, id: "2950159", country: "DE", region: "DE.16",
            start: start, end: end, source: .imported
        )
        let potsdam = mark(
            "Potsdam", kind: .city, id: "2852458", country: "DE", region: "DE.11",
            start: photoDay, source: .photo
        )
        let saved = SavedTrip(
            stopIDs: [berlin.id], title: "Berlin trip", notes: "Do not rewrite",
            startDate: start, endDate: end
        )
        // Simulate an imported stop whose grouping date is unavailable locally. The saved sidecar
        // retains the user's explicit dates and membership.
        berlin.startDate = nil
        berlin.endDate = nil
        berlin.presenceDays = []
        let marks = [berlin, potsdam]
        let before = marks.map(BackupService.MarkDTO.init)

        let assembled = Trip.assemble(marks: marks, savedTrips: [saved])

        let trip = try XCTUnwrap(assembled.first { $0.saved?.id == saved.id })
        XCTAssertEqual(trip.stops.map(\.id), [berlin.id, potsdam.id])
        XCTAssertEqual(trip.destructiveStopIDs, [berlin.id])
        XCTAssertEqual(saved.stopIDs, [berlin.id])
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
    }

    func testDateOnlySavedTripJoinRejectsUnrelatedPhotoTrip() throws {
        let savedStart = date(2021, 5, 1)
        let savedEnd = date(2021, 5, 5)
        let later = date(2021, 8, 16)
        let berlin = mark(
            "Berlin", kind: .city, id: "2950159", country: "DE", region: "DE.16",
            start: savedStart, end: savedEnd, source: .imported
        )
        let bonn = mark(
            "Bonn", kind: .city, id: "2946447", country: "DE", region: "DE.07",
            start: later, source: .photo
        )
        let saved = SavedTrip(
            stopIDs: [berlin.id], title: "Spring", startDate: savedStart, endDate: savedEnd
        )
        berlin.startDate = nil
        berlin.endDate = nil

        let assembled = Trip.assemble(marks: [berlin, bonn], savedTrips: [saved])

        XCTAssertEqual(assembled.count, 2)
        XCTAssertEqual(assembled.first?.stops.map(\.id), [bonn.id])
        XCTAssertEqual(assembled.last?.stops.map(\.id), [berlin.id])
    }

    func testAllPlaceLevelsChangesPhotoEnrichedImportedTripWithoutMutation() throws {
        let start = date(2026, 6, 8)
        let photoDay = date(2026, 6, 10)
        let end = date(2026, 6, 14)
        let importedRome = mark(
            "Rome", kind: .city, id: "3169070", country: "IT", region: "IT.07",
            start: start, end: end, source: .imported
        )
        importedRome.startDate = nil
        importedRome.endDate = nil
        importedRome.presenceDays = []
        let italy = mark(
            "Italy", kind: .country, id: "IT", country: "IT",
            start: photoDay, days: [photoDay], source: .photo
        )
        let lazio = mark(
            "Lazio", kind: .region, id: "IT.07", country: "IT", region: "IT.07",
            start: photoDay, days: [photoDay], source: .photo
        )
        let photoRome = mark(
            "Rome", kind: .city, id: "3169070", country: "IT", region: "IT.07",
            start: photoDay, days: [photoDay], source: .photo
        )
        let vatican = mark(
            "Vatican City", kind: .country, id: "VA", country: "VA",
            start: photoDay, days: [photoDay], source: .photo
        )
        let saved = SavedTrip(
            stopIDs: [importedRome.id], title: "Rome", startDate: start, endDate: end
        )
        let marks = [importedRome, italy, lazio, photoRome, vatican]
        let before = marks.map(BackupService.MarkDTO.init)

        let destinations = try XCTUnwrap(
            Trip.assemble(marks: marks, savedTrips: [saved], includeHierarchy: false)
                .first { $0.saved?.id == saved.id }
        )
        let everyLevel = try XCTUnwrap(
            Trip.assemble(marks: marks, savedTrips: [saved], includeHierarchy: true)
                .first { $0.saved?.id == saved.id }
        )

        XCTAssertEqual(destinations.stops.map(\.kind), [.city, .country])
        XCTAssertEqual(Set(everyLevel.stops.map(\.kind)), [.city, .country, .region])
        XCTAssertGreaterThan(everyLevel.stops.count, destinations.stops.count)
        XCTAssertEqual(saved.stopIDs, [importedRome.id])
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
    }

    func testAllPlaceLevelsAlsoExpandsSavedTripsWithoutMutatingAncestors() throws {
        let day = date(2026, 6, 7)
        let country = PlaceMark(
            status: .visited, kind: .country, gazetteerID: "DE", name: "Germany",
            countryISO2: "DE", continentCode: "EU", source: .manual
        )
        let region = PlaceMark(
            status: .visited, kind: .region, gazetteerID: "DE.16", name: "Berlin",
            countryISO2: "DE", regionCode: "DE.16", continentCode: "EU", source: .manual
        )
        let city = mark("Berlin", kind: .city, id: "2950159", country: "DE",
                        region: "DE.16", start: day, source: .imported)
        city.continentCode = "EU"
        let saved = SavedTrip(stopIDs: [city.id], title: "Berlin", startDate: day, endDate: day)
        let marks = [country, region, city]
        let before = marks.map(BackupService.MarkDTO.init)

        let destinations = try XCTUnwrap(
            Trip.assemble(marks: marks, savedTrips: [saved], includeHierarchy: false).first
        )
        let everyLevel = try XCTUnwrap(
            Trip.assemble(marks: marks, savedTrips: [saved], includeHierarchy: true).first
        )

        XCTAssertEqual(destinations.stops.map(\.kind), [.city])
        XCTAssertEqual(Set(everyLevel.stops.map(\.kind)), [.country, .region, .city])
        XCTAssertEqual(saved.stopIDs, [city.id])
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
        XCTAssertNil(country.startDate)
        XCTAssertNil(region.startDate)
    }

    func testAutomaticSameDayOrderingIsStableAcrossInputOrder() throws {
        let day = date(2026, 8, 15)
        let berlin = mark("Berlin", kind: .city, id: "2950159", country: "DE", start: day)
        let potsdam = mark("Potsdam", kind: .city, id: "2852458", country: "DE", start: day)
        let leipzig = mark("Leipzig", kind: .city, id: "2879139", country: "DE", start: day)
        let expected = try XCTUnwrap(Trip.group([berlin, potsdam, leipzig]).first).stops.map(\.id)

        XCTAssertEqual(try XCTUnwrap(Trip.group([leipzig, berlin, potsdam]).first).stops.map(\.id), expected)
        XCTAssertEqual(try XCTUnwrap(Trip.group([potsdam, leipzig, berlin]).first).stops.map(\.id), expected)
    }
}
