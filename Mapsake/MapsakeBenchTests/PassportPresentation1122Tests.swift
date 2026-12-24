import XCTest
import SwiftUI
import SwiftData
@testable import Mapsake

@MainActor
final class PassportPresentation1122Tests: XCTestCase {
    private func fixture(_ count: Int) throws -> (MarkController, AppState) {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Synthetic history is Simulator-only")
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Manual history")
        context.insert(profile)
        let countries = ["DE", "CA", "JP", "GL", "US", "FR", "AU", "BR"]
        let statuses: [TravelStatus] = [.visited, .lived, .next]
        let kinds: [PlaceKind] = [.country, .region, .city, .airport]
        for i in 0..<count {
            let date = BenchFixtures.baseDate.addingTimeInterval(Double(i % 800) * 86_400)
            let mark = PlaceMark(status: statuses[i % 3], kind: kinds[i % 4],
                gazetteerID: "passport-fixture-\(i)", name: "Place \(i)", countryISO2: countries[i % 8],
                startDate: date, endDate: date.addingTimeInterval(86_400),
                note: "Keep manual note \(i)", source: .manual)
            mark.presenceDays = [date, date.addingTimeInterval(86_400)]
            mark.dayCountOverride = i + 1
            context.insert(mark)
        }
        try context.save()
        let controller = MarkController()
        controller.configure(context: context, profile: profile)
        BenchWorld.retain(controller)
        let state = AppState()
        BenchWorld.retain(state) // AppState has process-lifetime ownership in production.
        return (controller, state)
    }

    private func assertEqual(_ actual: PassportPresentation, _ expected: PassportPresentation,
                             file: StaticString = #filePath, line: UInt = #line) {
        let a = actual.data, e = expected.data
        XCTAssertEqual([a.countries, a.percent, a.total, a.continents, a.continentsTotal,
            a.regions, a.cities, a.airports, a.visitedCount, a.livedCount, a.nextCount],
            [e.countries, e.percent, e.total, e.continents, e.continentsTotal,
             e.regions, e.cities, e.airports, e.visitedCount, e.livedCount, e.nextCount], file: file, line: line)
        XCTAssertEqual([a.lensTitle, a.regionTitle, a.profileName, a.verb],
                       [e.lensTitle, e.regionTitle, e.profileName, e.verb], file: file, line: line)
        XCTAssertEqual(a.iso, e.iso, file: file, line: line)
        XCTAssertEqual(a.flags, e.flags, file: file, line: line)
        XCTAssertEqual(a.accent, e.accent, file: file, line: line)
        XCTAssertEqual(a.brandColors, e.brandColors, file: file, line: line)
        XCTAssertEqual(a.colors, e.colors, file: file, line: line)
        XCTAssertEqual(a.cropBounds, e.cropBounds, file: file, line: line)
        XCTAssertEqual(a.region, e.region, file: file, line: line)
        XCTAssertEqual(a.passportHeaderTitle, e.passportHeaderTitle, file: file, line: line)
        XCTAssertEqual(a.rarity?.overallScore, e.rarity?.overallScore, file: file, line: line)
        XCTAssertEqual(a.rarity?.totalPoints, e.rarity?.totalPoints, file: file, line: line)
        XCTAssertEqual(a.rarity?.tierCounts, e.rarity?.tierCounts, file: file, line: line)
        XCTAssertEqual(a.rarity?.allItems.map { "\($0.iso)|\($0.name)|\($0.score)" },
                       e.rarity?.allItems.map { "\($0.iso)|\($0.name)|\($0.score)" }, file: file, line: line)
        XCTAssertEqual(actual.years, expected.years, file: file, line: line)
        XCTAssertEqual(actual.locales.map { "\($0.id)|\($0.name)|\($0.days)|\($0.iso ?? "")" }.sorted(),
                       expected.locales.map { "\($0.id)|\($0.name)|\($0.days)|\($0.iso ?? "")" }.sorted(), file: file, line: line)
        XCTAssertEqual(actual.locales.map(\.days), expected.locales.map(\.days), file: file, line: line)
        XCTAssertEqual(actual.breakdown.map { "\($0.code)|\($0.visited)|\($0.total)" },
                       expected.breakdown.map { "\($0.code)|\($0.visited)|\($0.total)" }, file: file, line: line)
        XCTAssertEqual(actual.subregions.map { "\($0.name)|\($0.visited)|\($0.total)" },
                       expected.subregions.map { "\($0.name)|\($0.visited)|\($0.total)" }, file: file, line: line)
        XCTAssertEqual(actual.landmarks.map(\.id), expected.landmarks.map(\.id), file: file, line: line)
    }

    func testWarmProjectionDoesNotRebuildForUnrelatedUIUpdates() throws {
        let (marks, state) = try fixture(3_015)
        let before = marks.marks.map(BackupService.MarkDTO.init)
        let preferences = UserDefaults.standard.dictionaryRepresentation() as NSDictionary
        let cache = PassportPresentationCache()
        let expected = PassportPresentationBuilder(marks: marks, appState: state,
            lens: .visited, region: .world, year: nil, granularity: .country).build()
        for _ in 0..<93 {
            assertEqual(cache.value(marks: marks, appState: state, lens: .visited,
                region: .world, year: nil, granularity: .country), expected)
        }
        XCTAssertEqual(cache.buildCount, 1, "The reported 93 UI evaluations must reuse unchanged display data")
        XCTAssertEqual(marks.marks.map(BackupService.MarkDTO.init), before)
        XCTAssertEqual(UserDefaults.standard.dictionaryRepresentation() as NSDictionary, preferences)
    }

    func testKnownManualHistoryKeepsStatusCountsColorsYearsAndNotes() throws {
        let (marks, state) = try fixture(0)
        let context = try XCTUnwrap(marks.profile?.modelContext)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 8, day: 15)))
        let rows = [
            PlaceMark(status: .visited, kind: .city, name: "Manual city", countryISO2: "DE",
                      startDate: day, endDate: day, note: "Do not replace", source: .manual),
            PlaceMark(status: .lived, kind: .region, name: "Manual region", countryISO2: "CA",
                      startDate: day, endDate: day, note: "Keep home", source: .manual),
            PlaceMark(status: .next, kind: .airport, name: "Manual airport", countryISO2: "JP",
                      startDate: day, endDate: day, note: "Future plan", source: .manual),
        ]
        for row in rows { row.presenceDays = [day]; context.insert(row) }
        try context.save()
        marks.reload()
        let before = rows.map(BackupService.MarkDTO.init)
        let cache = PassportPresentationCache()
        let value = cache.value(marks: marks, appState: state, lens: .combined,
            region: .world, year: 2025, granularity: .city, calendar: calendar)
        // 1.19.4: Combined shows Next on the map and flags but counts only places reached.
        XCTAssertEqual(value.data.countries, 2)
        XCTAssertEqual(value.data.iso, ["CA", "DE", "JP"])
        XCTAssertEqual([value.data.visitedCount, value.data.livedCount, value.data.nextCount], [1, 1, 1])
        XCTAssertEqual([value.data.regions, value.data.cities, value.data.airports], [1, 1, 0])
        XCTAssertEqual(value.years, [2025])
        XCTAssertEqual(value.locales.map(\.name), ["Manual city"])
        XCTAssertEqual(value.data.colors?["CA"], state.livedColor)
        let empty = cache.value(marks: marks, appState: state, lens: .combined,
            region: .world, year: 2024, granularity: .city, calendar: calendar)
        XCTAssertEqual(empty.data.countries, 0)
        _ = cache.value(marks: marks, appState: state, lens: .combined,
            region: .world, year: 2025, granularity: .city, calendar: calendar)
        XCTAssertEqual(cache.buildCount, 3, "Only the current projection is retained, not every visited filter")
        XCTAssertEqual(rows.map(BackupService.MarkDTO.init), before)
    }

    func testEveryLensRegionYearAndGranularityMatchesTheUncachedProjection() throws {
        let (marks, state) = try fixture(32)
        let before = marks.marks.map(BackupService.MarkDTO.init)
        let cache = PassportPresentationCache()
        for lens in PassportLens.allCases {
            for region in PassportRegion.allCases {
                for year in [nil, 2024, 2025] as [Int?] {
                    for granularity in LocaleGranularity.allCases {
                        let expected = PassportPresentationBuilder(marks: marks, appState: state,
                            lens: lens, region: region, year: year, granularity: granularity).build()
                        XCTAssertEqual(expected.data.region, region,
                            "The caption must use the selected geographic region")
                        for _ in 0..<2 {
                            assertEqual(cache.value(marks: marks, appState: state, lens: lens,
                                region: region, year: year, granularity: granularity), expected)
                        }
                    }
                }
            }
        }
        XCTAssertEqual(marks.marks.map(BackupService.MarkDTO.init), before)
    }

    func testShareCardRecoloringDoesNotMutateTheCachedSummary() throws {
        let (marks, state) = try fixture(24)
        let cache = PassportPresentationCache()
        let original = cache.value(marks: marks, appState: state, lens: .combined,
            region: .world, year: nil, granularity: .country)
        var card = original.data
        card.accent = .purple
        card.brandColors = [.yellow, .black, .white]
        XCTAssertEqual(card.accent, .purple)
        assertEqual(cache.value(marks: marks, appState: state, lens: .combined,
            region: .world, year: nil, granularity: .country), original)
        XCTAssertEqual(cache.buildCount, 1)
    }

    func testCalendarChangeReclassifiesYearBoundaryWithoutChangingStoredDate() throws {
        let (marks, state) = try fixture(0)
        let context = try XCTUnwrap(marks.profile?.modelContext)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = try XCTUnwrap(calendar.date(from:
            DateComponents(year: 2024, month: 12, day: 31, hour: 23, minute: 30)))
        let row = PlaceMark(status: .visited, kind: .city, name: "Year boundary", countryISO2: "JP",
                            startDate: date, endDate: date, source: .manual)
        row.presenceDays = [date]
        context.insert(row)
        try context.save()
        marks.reload()
        let before = BackupService.MarkDTO(row)
        let cache = PassportPresentationCache()
        let utc = cache.value(marks: marks, appState: state, lens: .visited,
            region: .world, year: 2025, granularity: .city, calendar: calendar)
        XCTAssertEqual(utc.data.countries, 0)
        XCTAssertEqual(utc.years, [2024])
        calendar.timeZone = TimeZone(secondsFromGMT: 3_600)!
        let shifted = cache.value(marks: marks, appState: state, lens: .visited,
            region: .world, year: 2025, granularity: .city, calendar: calendar)
        XCTAssertEqual(shifted.data.countries, 1)
        XCTAssertEqual(shifted.years, [2025])
        XCTAssertEqual(cache.buildCount, 2)
        XCTAssertEqual(BackupService.MarkDTO(row), before)
    }

    func testYearsFollowConfirmedDatesAndRestoreSparsePhotoYears() throws {
        let (marks, state) = try fixture(0)
        let context = try XCTUnwrap(marks.profile?.modelContext)
        let calendar = Calendar.current
        func date(_ year: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: 5, day: 10))!
        }
        let row = PlaceMark(status: .visited, kind: .city, name: "Berlin", countryISO2: "DE",
                            startDate: date(2022), endDate: date(2024),
                            presenceDays: [date(2019), date(2026)], source: .photo)
        row.usesVisitDates = true
        context.insert(row)
        try context.save()
        marks.reload()
        let builder = PassportPresentationBuilder(marks: marks, appState: state, lens: .visited,
            region: .world, year: nil, granularity: .city)
        XCTAssertEqual(builder.build().years, [2024, 2023, 2022])
        row.usesVisitDates = false
        row.startDate = date(2019)
        row.endDate = date(2026)
        XCTAssertEqual(builder.build().years, [2026, 2019])
    }

    func testCacheInvalidatesForEditsPreferencesProfileCalendarAndExplicitDiscard() throws {
        let (marks, state) = try fixture(24)
        let domain = try XCTUnwrap(Bundle.main.bundleIdentifier)
        let original = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
        defer { UserDefaults.standard.setPersistentDomain(original, forName: domain) }
        let cache = PassportPresentationCache()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var locale = "en_US"
        func checkFresh() {
            let previous = cache.buildCount
            let expected = PassportPresentationBuilder(marks: marks, appState: state,
                lens: .combined, region: .world, year: nil, granularity: .city, calendar: calendar).build()
            for _ in 0..<2 {
                assertEqual(cache.value(marks: marks, appState: state, lens: .combined, region: .world,
                    year: nil, granularity: .city, calendar: calendar, localization: locale), expected)
            }
            XCTAssertEqual(cache.buildCount, previous + 1)
        }
        checkFresh()
        marks.profile?.displayName = "Changed profile"
        checkFresh()
        state.visitedColor = state.visitedColor == .pink ? .orange : .pink
        checkFresh()
        state.livedColor = state.livedColor == .cyan ? .orange : .cyan
        checkFresh()
        state.nextColor = state.nextColor == .mint ? .orange : .mint
        checkFresh()
        state.countryCountOverrides["GL"] = !(state.countryCountOverrides["GL"] ?? false)
        checkFresh()
        state.setTransChoice("GL", state.transChoice("GL") == "NA" ? "EU" : "NA")
        checkFresh()
        state.countMode = state.countMode == .all ? .un : .all
        checkFresh()
        let mark = try XCTUnwrap(marks.marks.first)
        mark.countryISO2 = "NZ"
        mark.name = "Same-count edit"
        mark.presenceDays = [BenchFixtures.baseDate.addingTimeInterval(1_000_000)]
        try mark.modelContext?.save()
        marks.reload()
        checkFresh()
        calendar.timeZone = TimeZone(secondsFromGMT: 36_000)!
        checkFresh()
        locale = "de_DE"
        checkFresh()
        cache.invalidate()
        checkFresh()
        let (other, _) = try fixture(24)
        other.profile?.displayName = marks.profile?.displayName ?? "Manual history"
        while other.revision < marks.revision { other.reload() }
        XCTAssertEqual(other.revision, marks.revision)
        let previous = cache.buildCount
        let otherValue = cache.value(marks: other, appState: state, lens: .combined, region: .world,
            year: nil, granularity: .city, calendar: calendar, localization: locale)
        XCTAssertEqual(cache.buildCount, previous + 1, "Equal revisions on different stores must not collide")
        assertEqual(otherValue, PassportPresentationBuilder(marks: other, appState: state,
            lens: .combined, region: .world, year: nil, granularity: .city, calendar: calendar).build())
    }

    func testEmptyHistoryAndColdWarmBenchmarksRemainReadOnly() throws {
        let (empty, state) = try fixture(0)
        let cache = PassportPresentationCache()
        XCTAssertEqual(cache.value(marks: empty, appState: state, lens: .combined,
            region: .world, year: nil, granularity: .country).data.countries, 0)
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let count = tier == .small ? 120 : tier == .medium ? 3_015 : 10_000
            let (marks, state) = try fixture(count)
            let before = marks.marks.map(BackupService.MarkDTO.init)
            let preferences = UserDefaults.standard.dictionaryRepresentation() as NSDictionary
            let cache = PassportPresentationCache()
            var output: PassportPresentation?
            Bench.measure("passport.presentationCold@\(tier.rawValue)", op: "passport.presentation",
                          tier: tier, iterations: 5, warmup: 1) {
                cache.invalidate()
                output = cache.value(marks: marks, appState: state, lens: .combined,
                    region: .world, year: nil, granularity: .city)
            }
            Bench.measure("passport.presentationWarm@\(tier.rawValue)", op: "passport.presentation",
                          tier: tier, iterations: 5, warmup: 1) {
                for _ in 0..<100 {
                    output = cache.value(marks: marks, appState: state, lens: .combined,
                        region: .world, year: nil, granularity: .city)
                }
            }
            XCTAssertNotNil(output)
            XCTAssertEqual(marks.marks.map(BackupService.MarkDTO.init), before)
            XCTAssertEqual(UserDefaults.standard.dictionaryRepresentation() as NSDictionary, preferences)
        }
    }
}
