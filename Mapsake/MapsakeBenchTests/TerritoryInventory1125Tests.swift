import XCTest
@testable import Mapsake

@MainActor
final class TerritoryInventory1125Tests: XCTestCase {
    private let reported = ["VG", "GL", "SJ", "HK", "MO"]
    private let siblings = ["FO", "GG", "JE", "IM", "PR", "GU", "RE", "PF", "AW", "AX", "CK", "NU"]

    private func mark(_ code: String, status: TravelStatus = .visited,
                      source: EntrySource = .manual, kind: PlaceKind = .country) -> PlaceMark {
        PlaceMark(status: status, kind: kind, gazetteerID: code, name: code,
                  countryISO2: code, startDate: Date(timeIntervalSince1970: 1_000_000),
                  note: "Keep my handwritten note: Україна / 日本",
                  presenceDays: [Date(timeIntervalSince1970: 1_000_000)],
                  photoCount: source == .photo ? 7 : 0, source: source)
    }

    func testReportedAndSiblingTerritoriesStayVisibleWhenNotCounted() {
        let selected = Set(reported + siblings + ["DE", "US", "CA"])
        let records = selected.map { mark($0) }
        let before = records.map(BackupService.MarkDTO.init)
        for mode in CountMode.allCases {
            let overrides = Dictionary(uniqueKeysWithValues: (reported + siblings).map { ($0, false) })
            let entries = CountryInventoryProjection.entries(marks: records, selected: selected)
            XCTAssertEqual(Set(entries.map(\.iso2)), selected)
            let counted = ProfileCountryListProjection.countryCodes(selected: selected, mode: mode, overrides: overrides)
            XCTAssertEqual(counted, ["DE", "US", "CA"])
            XCTAssertTrue(entries.allSatisfy { !$0.name.isEmpty })
        }
        XCTAssertEqual(records.map(BackupService.MarkDTO.init), before)
    }

    func testAllCatalogEntitiesHaveIndependentVisibilityAndCounting() {
        let selected = Set(WorldCount.optionalEntities.map(\.id))
        let records = selected.map { mark($0) }
        XCTAssertEqual(Set(CountryInventoryProjection.entries(marks: records, selected: selected).map(\.iso2)), selected)
        let excluded = Dictionary(uniqueKeysWithValues: selected.map { ($0, false) })
        XCTAssertTrue(ProfileCountryListProjection.countryCodes(selected: selected, mode: .all, overrides: excluded).isEmpty)
        let included = Dictionary(uniqueKeysWithValues: selected.map { ($0, true) })
        XCTAssertEqual(ProfileCountryListProjection.countryCodes(selected: selected, mode: .un, overrides: included), selected)
    }

    func testLensesSourcesAliasesAndRegionsDoNotRewriteOrDuplicateCountries() throws {
        for status in TravelStatus.allCases {
            for source in [EntrySource.manual, .photo, .imported] {
                let records = reported.map { mark($0, status: status, source: source) }
                    + [mark("gl", status: status, source: source),
                       mark("GREENLAND", status: status, source: source),
                       mark("DE", status: status, source: source, kind: .region),
                       mark("US", status: status, source: source, kind: .city)]
                let before = records.map(BackupService.MarkDTO.init)
                let selected = Set(records.compactMap(\.countryISO2))
                let entries = CountryInventoryProjection.entries(marks: records, selected: selected)
                XCTAssertEqual(Set(entries.map(\.iso2)), Set(reported + ["DE", "US"]))
                XCTAssertEqual(entries.first { $0.iso2 == "GL" }?.days, 1)
                XCTAssertEqual(entries.first { $0.iso2 == "DE" }?.placeCount, 1)
                XCTAssertEqual(records.map(BackupService.MarkDTO.init), before)
                let restored = try JSONDecoder().decode([BackupService.MarkDTO].self, from: JSONEncoder().encode(before))
                XCTAssertEqual(restored, before, "Legacy aliases, manual notes and sources stay lossless")
            }
        }
        let allLenses = TravelStatus.allCases.flatMap { status in reported.map { mark($0, status: status) } }
        XCTAssertEqual(CountryInventoryProjection.entries(marks: allLenses, selected: Set(reported)).count, reported.count)
        XCTAssertTrue(CountryInventoryProjection.entries(marks: [], selected: []).isEmpty)
    }

    func testPresetChangesOnlyDependencyPreferencesAndKeepsDefaultsUntouched() throws {
        let original: [String: Bool] = ["GL": false, "SJ": true, "XT": true, "TW": false,
                                      "PS": false, "XR": true, "AQ": false, "future.preference": true]
        let defaults = WorldCount.defaultOverrides
        XCTAssertEqual(WorldCount.optionalEntityByID["AQ"]?.category, .specialStatus)
        for included in [true, false] {
            let result = WorldCount.territoryOverrides(included: included, preserving: original)
            for entity in WorldCount.optionalEntities {
                if entity.category == .dependency {
                    XCTAssertEqual(result[entity.id], included)
                } else {
                    XCTAssertEqual(result[entity.id], original[entity.id])
                }
            }
            XCTAssertEqual(result["future.preference"], true)
            XCTAssertEqual(result, WorldCount.territoryOverrides(included: included, preserving: result))
            XCTAssertEqual(try JSONDecoder().decode([String: Bool].self, from: JSONEncoder().encode(result)), result)
        }
        XCTAssertEqual(WorldCount.defaultOverrides, defaults)
        for code in reported { XCTAssertEqual(defaults[code], false) }
    }

    func testPresetPersistsAndUsesExistingSettingsSyncWithoutChangingTravelRecords() throws {
        guard Bench.allowsPersistentStores else { return }
        let state = BenchWorld.appState
        let previous = SyncedDisplaySettings(state)
        defer { previous.apply(to: state) }
        let records = reported.map { mark($0) }
        let before = records.map(BackupService.MarkDTO.init)
        state.countMode = .un
        state.countryCountOverrides = ["GL": false, "XT": true, "TW": false]
        state.transcontinentalChoices = ["GL": "NA"]
        state.setTerritoriesCounted(true)
        let expected = state.countryCountOverrides
        XCTAssertTrue(reported.allSatisfy { expected[$0] == true })
        XCTAssertEqual(state.transChoice("GL"), "NA")
        let persisted = try XCTUnwrap(UserDefaults.standard.data(forKey: "count.entities"))
        XCTAssertEqual(try JSONDecoder().decode([String: Bool].self, from: persisted), expected)
        let encoded = try JSONEncoder().encode(SyncedDisplaySettings(state))
        let decoded = try JSONDecoder().decode(SyncedDisplaySettings.self, from: encoded)
        state.countryCountOverrides = [:]
        decoded.apply(to: state)
        XCTAssertEqual(state.countryCountOverrides, expected)
        XCTAssertEqual(state.countedCount(Set(reported)), reported.count)
        XCTAssertEqual(records.map(BackupService.MarkDTO.init), before)
        // Opening the inventory and decoding old count modes must never migrate user choices.
        for mode in CountMode.allCases {
            let legacy = WorldCount.legacyOverrides(mode: mode)
            _ = CountryInventoryProjection.entries(marks: records, selected: Set(reported))
            XCTAssertEqual(legacy, WorldCount.legacyOverrides(mode: mode))
        }
    }

    func testRecordedAndCountedSummariesRemainDistinctAndMatchPDFPolicy() {
        let selected = Set(reported + ["DE"])
        let entries = CountryInventoryProjection.entries(marks: selected.map { mark($0) }, selected: selected)
        for included in [false, true] {
            let overrides = WorldCount.territoryOverrides(included: included, preserving: [:])
            let counted = ProfileCountryListProjection.countryCodes(selected: selected, mode: .un, overrides: overrides)
            XCTAssertEqual(Set(entries.filter { WorldCount.counts($0.iso2, mode: .un, overrides: overrides) }.map(\.iso2)), counted)
            XCTAssertEqual(counted.count, included ? 6 : 1)
            let snapshot = PDFTravelReportSnapshot(profileName: "Fixture", generatedAt: .now,
                                                   marks: [], indexedPhotoCount: 0, countedCountryCodes: counted)
            XCTAssertEqual(PDFTravelReportRenderer.summaryCountryCount(snapshot), counted.count)
            XCTAssertEqual(entries.count, 6)
        }
    }

    func testCountrySummaryKeepsTripContextDistinctFromOriginalVisitDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let start = Date(timeIntervalSince1970: 1_704_067_200)
        let firstID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        let secondID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
        let first = SavedTripVisitProjection.Visit(tripID: firstID, title: "Original trip",
                                                  start: start, end: start.addingTimeInterval(3 * 86_400))
        let second = SavedTripVisitProjection.Visit(tripID: secondID, title: "Another trip",
                                                   start: start, end: start.addingTimeInterval(4 * 86_400))
        for code in ["GL", "DE"] {
            let country = mark(code)
            let city = mark(code.lowercased(), source: .photo, kind: .city)
            let region = mark(code, source: .photo, kind: .region)
            let records = [country, city, region]
            for record in records {
                record.startDate = start
                record.endDate = start.addingTimeInterval(2 * 86_400)
                record.presenceDays = [start.addingTimeInterval(3_600)]
            }
            city.presenceDays.append(start.addingTimeInterval(86_400))
            city.photoCount = 7
            region.photoCount = 5
            let before = records.map(BackupService.MarkDTO.init)
            let context = [city.id: [second, first], region.id: [first]]
            let entry = try XCTUnwrap(CountryInventoryProjection.entries(
                marks: records, selected: [code], tripVisits: context, calendar: calendar).first)
            XCTAssertEqual(entry.photoCount, 12)
            XCTAssertEqual(entry.days, 2, "Trip ranges must not fabricate presence days")
            XCTAssertEqual(entry.placeCount, 2)
            XCTAssertEqual(entry.tripVisits, [first, second], "Shared trips deduplicate and tied dates sort stably")
            XCTAssertEqual(entry.lastDate, second.end)
            let withoutTrips = CountryInventoryProjection.entries(marks: records, selected: [code], calendar: calendar)
            XCTAssertEqual(withoutTrips.first?.lastDate, start.addingTimeInterval(2 * 86_400))
            XCTAssertEqual(records.map(BackupService.MarkDTO.init), before)
            XCTAssertEqual(context[city.id], [second, first], "Presentation must not reorder saved input")
        }
    }

    func testCountryInventoryLargePhotoHistoriesAndWarmPreferenceChanges() {
        for (tier, photos) in [(BenchFixtures.Tier.small, 1_000), (.medium, 61_157), (.stress, 100_000)] where BenchTiers.includes(tier) {
            let codes = reported + siblings + ["US", "DE", "CA"]
            let records = codes.map { mark($0, source: .photo) }
            var dates = Array(repeating: [Date](), count: records.count)
            for i in 0..<photos {
                dates[i % records.count].append(Date(timeIntervalSince1970: Double(i) * 3_600))
            }
            for i in records.indices {
                records[i].presenceDays = dates[i]
                records[i].photoCount = dates[i].count
            }
            let before = records.map(BackupService.MarkDTO.init)
            let selected = Set(codes)
            Bench.measure("places.countryInventory@\(tier.rawValue)", op: "places.countryInventory", tier: tier, iterations: 5, warmup: 1) {
                let entries = CountryInventoryProjection.entries(marks: records, selected: selected)
                XCTAssertEqual(entries.count, selected.count)
                XCTAssertEqual(entries.reduce(0) { $0 + $1.photoCount }, photos)
            }
            let cached = CountryInventoryProjection.entries(marks: records, selected: selected)
            Bench.measure("places.countryInventoryCounting@\(tier.rawValue)", op: "places.countryInventoryCounting", tier: tier, iterations: 5, warmup: 1) {
                for i in 0..<100 {
                    let overrides = WorldCount.territoryOverrides(included: i.isMultiple(of: 2), preserving: [:])
                    let counted = CountryInventoryProjection.countedEntries(cached, mode: .un, overrides: overrides)
                    XCTAssertEqual(counted.count, i.isMultiple(of: 2) ? selected.count : 3)
                }
            }
            XCTAssertEqual(records.map(BackupService.MarkDTO.init), before)
        }
    }
}
