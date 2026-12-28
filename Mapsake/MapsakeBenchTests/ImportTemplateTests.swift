//
//  ImportTemplateTests.swift
//  MapsakeBenchTests
//
//  Correctness coverage for reusable import templates and the no-write dry-run pipeline.
//

import Foundation
import SwiftData
import UniformTypeIdentifiers
import XCTest
@testable import Mapsake
#if canImport(ZIPFoundation)
import ZIPFoundation
#endif

final class ImportTemplateTests: XCTestCase {
    /// MainActor-isolated observable teardown still uses the Swift 6 back-deploy deinit shim on the
    /// iOS 18 deployment target. Retain test stores for the process, matching BenchWorld's policy.
    @MainActor private static var retainedStores: [ImportTemplateStore] = []
    @MainActor private static var retainedCoordinators: [ImportCoordinator] = []
    @MainActor private static var retainedModels: [ImportModel] = []

    private var sampleBeenExportURL: URL {
        Bundle(for: Self.self).url(
            forResource: "been-synthetic", withExtension: "txt"
        )!
    }

    func test_validationRejectsMalformedTemplates() {
        let template = ImportTemplate(
            name: "   ", fileType: .csv, headerRow: 0, delimiter: "::",
            defaultStatus: "unknown", defaultKind: "planet",
            mappings: [
                ImportTemplateMapping(target: .name, sourceField: ""),
                ImportTemplateMapping(target: .name, sourceField: "City")
            ]
        )

        let diagnostics = ImportTemplateValidation.diagnostics(for: template)
        XCTAssertGreaterThanOrEqual(diagnostics.filter { $0.severity == .error }.count, 7)
        XCTAssertFalse(ImportTemplateValidation.isValid(template))
    }

    func test_validationRequiresNameMappingAndValidJSONPaths() {
        var template = ImportTemplate.standard(.json)
        template.jsonRootPath = "payload..visits"
        template.mappings.removeAll { $0.target == .name }
        template.mappings.append(ImportTemplateMapping(target: .note, sourceField: "bad[path"))

        let diagnostics = ImportTemplateValidation.diagnostics(for: template)
        XCTAssertTrue(diagnostics.contains { $0.field == ImportTemplateField.name.title })
        XCTAssertTrue(diagnostics.contains { $0.field == String(localized: "Records path") })
        XCTAssertFalse(ImportTemplateValidation.isValid(template))
    }

    func test_validationAllowsNameOnlyWithMatchingWarning() {
        let template = ImportTemplate(
            name: "Names", fileType: .csv,
            mappings: [ImportTemplateMapping(target: .name, sourceField: "City")]
        )
        let diagnostics = ImportTemplateValidation.diagnostics(for: template)

        XCTAssertFalse(diagnostics.contains { $0.severity == .error })
        XCTAssertTrue(diagnostics.contains { $0.severity == .warning })
        XCTAssertTrue(ImportTemplateValidation.isValid(template))
    }

    @MainActor
    func test_storeSeedsPersistsUpdatesAndDeletes() throws {
        let suite = "ImportTemplateTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "templates"

        let store = ImportTemplateStore(defaults: defaults, storageKey: key)
        XCTAssertEqual(store.templates.count, ImportTemplateFileType.allCases.count)

        var custom = ImportTemplate(
            name: "  My cities  ", fileType: .csv,
            mappings: [
                ImportTemplateMapping(target: .name, sourceField: "  City  "),
                ImportTemplateMapping(target: .countryISO2, sourceField: "Country")
            ]
        )
        XCTAssertFalse(store.upsert(custom).contains { $0.severity == .error })
        custom.name = "Updated cities"
        XCTAssertFalse(store.upsert(custom).contains { $0.severity == .error })
        XCTAssertEqual(store.templates.filter { $0.id == custom.id }.count, 1)
        XCTAssertEqual(store.templates.first { $0.id == custom.id }?.name, "Updated cities")
        XCTAssertEqual(store.templates.first { $0.id == custom.id }?.mappings.first?.sourceField, "City")

        let reloaded = ImportTemplateStore(defaults: defaults, storageKey: key)
        XCTAssertNotNil(reloaded.templates.first { $0.id == custom.id })
        reloaded.delete(custom.id)
        let afterDelete = ImportTemplateStore(defaults: defaults, storageKey: key)
        XCTAssertNil(afterDelete.templates.first { $0.id == custom.id })
        XCTAssertEqual(afterDelete.templates.count, ImportTemplateFileType.allCases.count)
        Self.retainedStores.append(contentsOf: [store, reloaded, afterDelete])
    }

    @MainActor
    func test_storeRemembersLastTemplateForEachFileTypeAndFallsBackAfterDeletion() throws {
        let suite = "ImportTemplatePreferences.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "templates"
        let store = ImportTemplateStore(defaults: defaults, storageKey: key)
        let standardCSV = try XCTUnwrap(store.preferredTemplate(for: .csv))
        XCTAssertTrue(standardCSV.hasStandardDefinition)

        let customCSV = ImportTemplate(
            name: "Previous CSV", fileType: .csv,
            mappings: [
                ImportTemplateMapping(target: .name, sourceField: "City"),
                ImportTemplateMapping(target: .countryISO2, sourceField: "Country")
            ]
        )
        _ = store.upsert(customCSV)
        store.rememberPreferredTemplate(customCSV.id, for: .csv)

        let reloaded = ImportTemplateStore(defaults: defaults, storageKey: key)
        XCTAssertEqual(reloaded.preferredTemplate(for: .csv)?.id, customCSV.id)
        XCTAssertTrue(reloaded.preferredTemplate(for: .json)?.hasStandardDefinition == true)

        reloaded.delete(customCSV.id)
        XCTAssertNotEqual(reloaded.preferredTemplate(for: .csv)?.id, customCSV.id)
        XCTAssertTrue(reloaded.preferredTemplate(for: .csv)?.hasStandardDefinition == true)
        Self.retainedStores.append(contentsOf: [store, reloaded])
    }

    func test_csvInferenceAndDryRunHandleDelimiterQuotesDatesAndValues() throws {
        let csv = "\u{feff}City;Country;Arrived;Departed;Latitude;Longitude;Status;Type;Notes\r\n"
            + "\"Paris\";France;2024-04-01;2024-04-03;48.8566;2.3522;visited;city;\"Museum, cafe\"\r\n"
            + "\"New\nYork\";US;04/10/2024;04/12/2024;40.7128;-74.0060;next;city;\"Two lines\"\r\n"
            + "\"\";DE;2024-05-01;2024-05-02;52.52;13.405;visited;city;Skipped\r\n"
        let url = try temporaryFile(name: "custom.csv", data: Data(csv.utf8))
        defer { remove(url) }

        let template = try ImportTemplateEngine.inferTemplate(url: url, fileType: .csv, suggestedName: "Semicolon")
        XCTAssertEqual(template.delimiter, ";")
        XCTAssertEqual(template.name, "Semicolon")
        XCTAssertEqual(template.mappings.first { $0.target == .name }?.sourceField, "City")
        XCTAssertEqual(template.mappings.first { $0.target == .countryISO2 }?.sourceField, "Country")

        let result = try ImportTemplateEngine.dryRun(url: url, template: template)
        XCTAssertTrue(result.canImport, "fields=\(result.sourceFields), diagnostics=\(result.diagnostics)")
        XCTAssertEqual(result.totalRows, 3)
        XCTAssertEqual(result.marks.count, 2)
        XCTAssertEqual(result.skippedRows, 1)
        XCTAssertEqual(result.marks.first?.name, "Paris")
        XCTAssertEqual(result.marks.first?.countryISO2, "FR")
        XCTAssertNotNil(result.marks.first?.startDate)
        if result.marks.count > 1 {
            XCTAssertEqual(result.marks[1].status, TravelStatus.next.rawValue)
        }
        XCTAssertTrue(result.diagnostics.contains { $0.code == .skippedRow && $0.row == 4 })
    }

    func test_templateInferenceDetectsCommonDateTimeFormats() throws {
        let formats: [(value: String, format: String)] = [
            ("2024-01-31", "yyyy-MM-dd"),
            ("2024/01/31", "yyyy/MM/dd"),
            ("2024.01.31", "yyyy.MM.dd"),
            ("20240131", "yyyyMMdd"),
            ("2024-01", "yyyy-MM"),
            ("202401", "yyyyMM"),
            ("2024-01-31T13:45:12Z", "yyyy-MM-dd'T'HH:mm:ssXXXXX"),
            ("2024-01-31T13:45:12.123Z", "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX"),
            ("2024-01-31T13:45:12", "yyyy-MM-dd'T'HH:mm:ss"),
            ("2024-01-31T13:45:12.123", "yyyy-MM-dd'T'HH:mm:ss.SSS"),
            ("2024-01-31 13:45:12", "yyyy-MM-dd HH:mm:ss"),
            ("2024-01-31 13:45:12.123", "yyyy-MM-dd HH:mm:ss.SSS"),
            ("2024-01-31 13:45:12+00:00", "yyyy-MM-dd HH:mm:ssXXXXX"),
            ("2024/01/31 13:45:12", "yyyy/MM/dd HH:mm:ss"),
            ("20240131134512", "yyyyMMddHHmmss"),
            ("Wed, 31 Jan 2024 13:45:12 GMT", "EEE, dd MMM yyyy HH:mm:ss zzz"),
            ("Wed, 31 Jan 2024 13:45:12 +0000", "EEE, d MMM yyyy HH:mm:ss Z"),
            ("Jan 31, 2024", "MMM d, yyyy"),
            ("January 31, 2024", "MMMM d, yyyy"),
            ("31 Jan 2024", "d MMM yyyy"),
            ("31-Jan-2024", "dd-MMM-yyyy"),
            ("Jan 31, 2024 1:45 PM", "MMM d, yyyy h:mm a"),
            ("31 Jan 2024 13:45:12", "d MMM yyyy HH:mm:ss"),
            ("12/31/2024", "MM/dd/yyyy"),
            ("1/31/2024", "M/d/yyyy"),
            ("12/31/2024 1:45 PM", "MM/dd/yyyy h:mm a"),
            ("31/12/2024", "dd/MM/yyyy"),
            ("31/12/2024 13:45:12", "dd/MM/yyyy HH:mm:ss"),
            ("31.12.2024", "dd.MM.yyyy"),
            ("31.12.2024 13:45:12", "dd.MM.yyyy HH:mm:ss"),
            ("12-31-2024", "MM-dd-yyyy"),
            ("31-12-2024", "dd-MM-yyyy"),
            ("13:45:12", "HH:mm:ss"),
            ("13:45", "HH:mm"),
            ("1:45:12 PM", "h:mm:ss a"),
            ("1:45 PM", "h:mm a")
        ]

        for (index, item) in formats.enumerated() {
            let escaped = item.value.contains(",") ? "\"\(item.value)\"" : item.value
            let url = try temporaryFile(
                name: "date-format-\(index).csv",
                text: "City,Arrival\nReykjavik,\(escaped)\n"
            )
            defer { remove(url) }

            let template = try ImportTemplateEngine.inferTemplate(url: url, fileType: .csv)
            XCTAssertEqual(template.dateFormat, item.format, "Failed to detect \(item.value)")
            let result = try ImportTemplateEngine.dryRun(url: url, template: template)
            XCTAssertNotNil(result.marks.first?.startDate, "Failed to parse \(item.value)")
        }
    }

    func test_automaticDateParsingHandlesAmbiguousColumnsAndNumericExports() throws {
        let monthFirst = try temporaryFile(
            name: "month-first.csv",
            text: "City,Arrival\nBoston,1/2/2024\nSeattle,12/31/2024\n"
        )
        let dayFirst = try temporaryFile(
            name: "day-first.csv",
            text: "City,Arrival\nLondon,1/2/2024\nParis,31/12/2024\n"
        )
        defer {
            remove(monthFirst)
            remove(dayFirst)
        }

        let monthTemplate = try ImportTemplateEngine.inferTemplate(url: monthFirst, fileType: .csv)
        let dayTemplate = try ImportTemplateEngine.inferTemplate(url: dayFirst, fileType: .csv)
        XCTAssertEqual(monthTemplate.dateFormat, "M/d/yyyy")
        XCTAssertEqual(dayTemplate.dateFormat, "d/M/yyyy")
        XCTAssertEqual(try ImportTemplateEngine.dryRun(url: monthFirst, template: monthTemplate).marks.count, 2)
        XCTAssertEqual(try ImportTemplateEngine.dryRun(url: dayFirst, template: dayTemplate).marks.count, 2)

        for (index, value) in ["1706651112", "1706651112000", "1706651112000000", "45322.5"].enumerated() {
            let url = try temporaryFile(
                name: "numeric-date-\(index).csv",
                text: "City,Arrival\nReykjavik,\(value)\n"
            )
            defer { remove(url) }
            let template = try ImportTemplateEngine.inferTemplate(url: url, fileType: .csv)
            XCTAssertTrue(template.dateFormat.isEmpty)
            let result = try ImportTemplateEngine.dryRun(url: url, template: template)
            XCTAssertNotNil(result.marks.first?.startDate, "Failed to parse numeric date \(value)")
        }
    }

    func test_repeatedPreviewDatesKeepEveryRowCorrectBeyondTheCacheLimit() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let first = try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 1, day: 1)))
        var csv = "City,Country,Latitude,Longitude,Arrival\n"
        var expected: [Date] = []
        for day in 0..<320 {
            let date = try XCTUnwrap(calendar.date(byAdding: .day, value: day, to: first))
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let text = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
            for _ in 0..<2 {
                csv += "Paris,FR,48.8566,2.3522,\(text)\n"
                expected.append(date)
            }
        }
        csv += "Paris,FR,48.8566,2.3522,not-a-date\nParis,FR,48.8566,2.3522,not-a-date\n"
        let url = try temporaryFile(name: "repeated-dates.csv", text: csv)
        defer { remove(url) }
        let template = ImportTemplate(name: "Dates", fileType: .csv, dateFormat: "yyyy-MM-dd", mappings: [
            ImportTemplateMapping(target: .name, sourceField: "City"),
            ImportTemplateMapping(target: .countryISO2, sourceField: "Country"),
            ImportTemplateMapping(target: .latitude, sourceField: "Latitude"),
            ImportTemplateMapping(target: .longitude, sourceField: "Longitude"),
            ImportTemplateMapping(target: .startDate, sourceField: "Arrival"),
        ])
        let result = try ImportTemplateEngine.dryRun(url: url, template: template)
        XCTAssertEqual(result.marks.count, 642)
        for (index, date) in expected.enumerated() {
            XCTAssertEqual(result.marks[index].startDate, date, "Row \(index) reused another date")
        }
        XCTAssertNil(result.marks[640].startDate)
        XCTAssertNil(result.marks[641].startDate)
        XCTAssertEqual(result.diagnostics.filter { $0.code == .typeMismatch }.compactMap(\.row), [642, 643])
    }

    func test_previewDateReuseDoesNotCrossTemplateFormats() throws {
        let url = try temporaryFile(name: "separate-date-formats.csv", text:
            "City,Arrival\n" + String(repeating: "Paris,01/02/2024\n", count: 40))
        defer { remove(url) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        for (format, month, day) in [("MM/dd/yyyy", 1, 2), ("dd/MM/yyyy", 2, 1)] {
            let template = ImportTemplate(name: "Dates", fileType: .csv, dateFormat: format, mappings: [
                ImportTemplateMapping(target: .name, sourceField: "City"),
                ImportTemplateMapping(target: .startDate, sourceField: "Arrival"),
            ])
            let expected = calendar.date(from: DateComponents(year: 2024, month: month, day: day))
            let result = try ImportTemplateEngine.dryRun(url: url, template: template)
            XCTAssertEqual(result.marks.count, 40)
            XCTAssertTrue(result.marks.allSatisfy { $0.startDate == expected }, format)
        }
    }

    func test_duplicateCSVHeadersPreserveLiteralSuffixes() throws {
        let url = try temporaryFile(name: "columns.csv", text: "City,City3, City ,City (2),City\nA,X,B,C,D\n")
        defer { remove(url) }
        let template = ImportTemplate(name: "Headers", fileType: .csv, mappings: [
            ImportTemplateMapping(target: .name, sourceField: "City (3)"),
            ImportTemplateMapping(target: .subtitle, sourceField: "City (2)"),
            ImportTemplateMapping(target: .note, sourceField: "City (4)")
        ])
        let result = try ImportTemplateEngine.dryRun(url: url, template: template)
        XCTAssertEqual(result.sourceFields, ["City", "City3", "City (3)", "City (2)", "City (4)"])
        let mark = try XCTUnwrap(result.marks.first)
        XCTAssertEqual(mark.name, "B")
        XCTAssertEqual(mark.subtitle, "C")
        XCTAssertEqual(mark.note, "D")
    }

    func test_schemaDiffBlocksMismatchedCSVWithoutProducingMarks() throws {
        let url = try temporaryFile(name: "wrong.csv", text: "City,Country\nKyoto,JP\n")
        defer { remove(url) }
        let template = ImportTemplate(
            name: "Expected fields", fileType: .csv,
            mappings: [
                ImportTemplateMapping(target: .name, sourceField: "Town"),
                ImportTemplateMapping(target: .countryISO2, sourceField: "Nation")
            ]
        )

        let result = try ImportTemplateEngine.dryRun(url: url, template: template)
        XCTAssertFalse(result.canImport)
        XCTAssertTrue(result.marks.isEmpty)
        XCTAssertEqual(result.diagnostics.filter { $0.code == .missingExpectedField }.count, 2)
        XCTAssertTrue(result.diagnostics.contains { $0.expected == "Town" && $0.actual == String(localized: "Not found") })
    }

    func test_rowWarningsPreserveImportableDataAndAreBounded() throws {
        var csv = "City,Country,Latitude,Longitude,Arrival,Status,Type\n"
        for index in 0..<120 {
            csv += "Place \(index),US,999,nope,not-a-date,unknown,planet\n"
        }
        let url = try temporaryFile(name: "warnings.csv", text: csv)
        defer { remove(url) }
        let template = try ImportTemplateEngine.inferTemplate(url: url, fileType: .csv)

        let result = try ImportTemplateEngine.dryRun(url: url, template: template)
        XCTAssertTrue(result.canImport)
        XCTAssertEqual(result.marks.count, 120)
        XCTAssertEqual(result.samples.count, ImportTemplateEngine.sampleLimit)
        XCTAssertLessThanOrEqual(result.diagnostics.count, ImportTemplateEngine.maximumDiagnostics)
        XCTAssertTrue(result.diagnostics.contains { $0.code == .typeMismatch })
        XCTAssertTrue(result.diagnostics.contains { $0.code == .invalidValue })
        XCTAssertEqual(result.marks.first?.status, TravelStatus.visited.rawValue)
        XCTAssertEqual(result.marks.first?.kind, PlaceKind.city.rawValue)
    }

    func test_nestedJSONInferenceAndDryRun() throws {
        let object: [String: Any] = [
            "metadata": ["version": 2],
            "payload": ["visits": [
                ["location": ["city": "Kyoto", "country": "JP"],
                 "dates": ["arrival": "2023-03-28", "departure": "2023-04-02"],
                 "travelStatus": "lived", "placeType": "city"],
                ["location": ["city": "Osaka", "country": "Japan"],
                 "dates": ["arrival": "2023-04-03"]]
            ]]
        ]
        let url = try temporaryFile(name: "nested.json", data: try JSONSerialization.data(withJSONObject: object))
        defer { remove(url) }

        let template = try ImportTemplateEngine.inferTemplate(url: url, fileType: .json)
        XCTAssertEqual(template.jsonRootPath, "payload.visits")
        XCTAssertEqual(template.mappings.first { $0.target == .name }?.sourceField, "location.city")
        XCTAssertEqual(template.mappings.first { $0.target == .startDate }?.sourceField, "dates.arrival")

        let result = try ImportTemplateEngine.dryRun(url: url, template: template)
        XCTAssertTrue(result.canImport)
        XCTAssertEqual(result.marks.map(\.name), ["Kyoto", "Osaka"])
        XCTAssertEqual(result.marks.map(\.countryISO2), ["JP", "JP"])
        XCTAssertEqual(result.marks.first?.status, TravelStatus.lived.rawValue)
    }

    func test_jsonPathsCanContinueAfterArrayIndexes() throws {
        let object: [String: Any] = [
            "payload": [[
                "groups": [["visits": [
                    ["city": "Tallinn", "country": "EE"]
                ]]]
            ]]
        ]
        let url = try temporaryFile(
            name: "indexed.json",
            data: try JSONSerialization.data(withJSONObject: object)
        )
        defer { remove(url) }
        let template = ImportTemplate(
            name: "Indexed JSON", fileType: .json, jsonRootPath: "payload[0].groups[0].visits",
            mappings: [
                ImportTemplateMapping(target: .name, sourceField: "city"),
                ImportTemplateMapping(target: .countryISO2, sourceField: "country")
            ]
        )

        let result = try ImportTemplateEngine.dryRun(url: url, template: template)
        XCTAssertTrue(result.canImport, "\(result.diagnostics)")
        XCTAssertEqual(result.marks.first?.name, "Tallinn")
        XCTAssertEqual(result.marks.first?.countryISO2, "EE")
    }

    func test_nameOnlyRowsRemainAvailableForReviewedImport() throws {
        let url = try temporaryFile(name: "names.csv", text: "City,Arrival\nNuuk,2024-01-03\n")
        defer { remove(url) }
        let template = ImportTemplate(
            name: "Name only", fileType: .csv,
            mappings: [
                ImportTemplateMapping(target: .name, sourceField: "City"),
                ImportTemplateMapping(target: .startDate, sourceField: "Arrival")
            ]
        )

        let result = try ImportTemplateEngine.dryRun(url: url, template: template)
        XCTAssertTrue(result.canImport)
        XCTAssertEqual(result.marks.count, 1)
        XCTAssertNil(result.marks[0].countryISO2)
        XCTAssertEqual(result.marks[0].name, "Nuuk")
        XCTAssertNotNil(result.marks[0].startDate)
        XCTAssertEqual(CountryVisit(
            iso2: CountryVisit.unmatchedISO2, name: "Other",
            startDate: nil, endDate: nil, placeCount: 1
        ).flag, "📍")
    }

    func test_generatedCSVExampleMatchesSelectedTemplate() throws {
        let template = ImportTemplate(
            name: "European trips", fileType: .csv, headerRow: 2, delimiter: ";",
            dateFormat: "dd.MM.yyyy",
            mappings: [
                ImportTemplateMapping(target: .name, sourceField: "Ort"),
                ImportTemplateMapping(target: .countryISO2, sourceField: "Land"),
                ImportTemplateMapping(target: .startDate, sourceField: "Ankunft")
            ]
        )
        let example = ImportTemplateExampleDocument(template: template)
        let url = try temporaryFile(name: "example.csv", text: example.text)
        defer { remove(url) }

        XCTAssertTrue(example.text.contains("Ort;Land;Ankunft"))
        XCTAssertTrue(example.text.contains("01.07.1983"))
        let result = try ImportTemplateEngine.dryRun(url: url, template: template)
        XCTAssertTrue(result.canImport, "\(result.diagnostics)")
        XCTAssertEqual(result.marks.map(\.name), ["Salzburg", "Ljubljana"])
        XCTAssertNotNil(result.marks.first?.startDate)
    }

    func test_generatedJSONExampleSupportsNestedAndIndexedPaths() throws {
        let template = ImportTemplate(
            name: "Nested JSON", fileType: .json, jsonRootPath: "payload[0].visits",
            mappings: [
                ImportTemplateMapping(target: .name, sourceField: "location.city"),
                ImportTemplateMapping(target: .countryISO2, sourceField: "location.country"),
                ImportTemplateMapping(target: .latitude, sourceField: "coordinates[0].latitude"),
                ImportTemplateMapping(target: .longitude, sourceField: "coordinates[0].longitude")
            ]
        )
        let example = ImportTemplateExampleDocument(template: template)
        let url = try temporaryFile(name: "example.json", text: example.text)
        defer { remove(url) }

        let result = try ImportTemplateEngine.dryRun(url: url, template: template)
        XCTAssertTrue(result.canImport, "\(result.diagnostics)")
        XCTAssertEqual(result.marks.first?.countryISO2, "AT")
        XCTAssertEqual(result.marks.first?.latitude, 47.8095)
    }

    func test_generatedHTMLExampleMatchesSelectedTemplate() throws {
        let template = ImportTemplate(
            name: "Travel table", fileType: .html,
            mappings: [
                ImportTemplateMapping(target: .name, sourceField: "Destination"),
                ImportTemplateMapping(target: .countryISO2, sourceField: "Nation"),
                ImportTemplateMapping(target: .note, sourceField: "Memory")
            ]
        )
        let example = ImportTemplateExampleDocument(template: template)
        let url = try temporaryFile(name: "example.html", text: example.text)
        defer { remove(url) }

        XCTAssertTrue(example.text.contains("<th>Destination</th>"))
        let result = try ImportTemplateEngine.dryRun(url: url, template: template)
        XCTAssertTrue(result.canImport, "\(result.diagnostics)")
        XCTAssertEqual(result.marks.last?.note, "Old town")
    }

    func test_generatedExcelGridUsesConfiguredHeaderRow() {
        var template = ImportTemplate.standard(.excel)
        template.headerRow = 3
        template.mappings = [
            ImportTemplateMapping(target: .name, sourceField: "Town"),
            ImportTemplateMapping(target: .countryISO2, sourceField: "ISO")
        ]
        let rows = ImportTemplateExampleDocument(template: template).tableRows

        XCTAssertEqual(rows.count, 5)
        XCTAssertEqual(rows[2], ["Town", "ISO"])
        XCTAssertEqual(rows[3], ["Salzburg", "AT"])
    }

    func test_htmlInferenceUsesFirstTableAndDecodesCells() throws {
        let html = """
        <html><body>
        <table><tr><th>City</th><th>Country</th><th>Arrival</th><th>Notes</th></tr>
        <tr><td><strong>Port of Spain</strong></td><td>TT</td><td>12.07.2024</td><td>Food &amp; music&nbsp;trip</td></tr></table>
        <table><tr><th>Ignore</th></tr><tr><td>Second table</td></tr></table>
        </body></html>
        """
        let url = try temporaryFile(name: "travels.html", text: html)
        defer { remove(url) }

        let template = try ImportTemplateEngine.inferTemplate(url: url, fileType: .html)
        let result = try ImportTemplateEngine.dryRun(url: url, template: template)
        XCTAssertTrue(result.canImport)
        XCTAssertEqual(result.marks.count, 1)
        XCTAssertEqual(result.marks.first?.name, "Port of Spain")
        XCTAssertEqual(result.marks.first?.countryISO2, "TT")
        XCTAssertEqual(result.marks.first?.note, "Food & music trip")
        XCTAssertNotNil(result.marks.first?.startDate)
    }

    func test_invalidAndEmptySourcesFailExplicitly() throws {
        let invalidJSON = try temporaryFile(name: "invalid.json", text: "{not-json")
        let empty = try temporaryFile(name: "empty.csv", data: Data())
        let noTable = try temporaryFile(name: "none.html", text: "<html>No table</html>")
        defer { [invalidJSON, empty, noTable].forEach(remove) }

        XCTAssertThrowsError(try ImportTemplateEngine.inferTemplate(url: invalidJSON, fileType: .json)) {
            XCTAssertEqual($0 as? ImportTemplateEngineError, .invalidJSON)
        }
        XCTAssertThrowsError(try ImportTemplateEngine.inferTemplate(url: empty, fileType: .csv))
        XCTAssertThrowsError(try ImportTemplateEngine.inferTemplate(url: noTable, fileType: .html)) {
            XCTAssertEqual($0 as? ImportTemplateEngineError, .noTable)
        }
    }

    func test_appTransportSecurityExceptionsAreLimitedToLocalAddresses() throws {
        let ats = try XCTUnwrap(Bundle.main.infoDictionary?["NSAppTransportSecurity"] as? [String: Any])
        XCTAssertEqual(Set(ats.keys), ["NSExceptionDomains"])
        let domains = try XCTUnwrap(ats["NSExceptionDomains"] as? [String: [String: Bool]])
        XCTAssertEqual(Set(domains.keys), ["10.0.0.0/8", "127.0.0.0/8", "172.16.0.0/12",
                                           "192.168.0.0/16", "::1", "fc00::/7"])
        for (address, rules) in domains {
            XCTAssertEqual(rules, ["NSExceptionAllowsInsecureHTTPLoads": true], address)
        }
    }

    func test_remoteLoaderResolvesOnlyHTTPS() throws {
        for (input, expected) in [
            (" https://files.test/travels.csv ", "https://files.test/travels.csv"),
            ("files.test/travels.json", "https://files.test/travels.json"),
            ("localhost:8080/travels.xlsx", "https://localhost:8080/travels.xlsx"),
            ("[::1]:8443/visits.csv?q=1", "https://[::1]:8443/visits.csv?q=1")
        ] {
            XCTAssertEqual(try ImportRemoteFileLoader.resolvedURL(input).absoluteString, expected)
        }
        XCTAssertEqual(try ImportRemoteFileLoader.resolvedURL("HTTPS://files.test/a").host, "files.test")
    }

    func test_remoteLoaderRejectsUnsupportedAndMalformedAddresses() {
        for value in ["http://localhost:8080/a", " HTTP://192.0.2.1/b ", "http://files.test/c",
                      "http://192.168.1.5/trips.csv", "http://immich.local/a", "http://[fd01::2]/b",
                      "ftp://files.test/d", "file:///tmp/example.csv"] {
            XCTAssertThrowsError(try ImportRemoteFileLoader.resolvedURL(value)) {
                XCTAssertEqual($0 as? ImportTemplateEngineError, .unsupportedURLScheme, value)
            }
        }
        for value in ["", "not a URL", "://broken", "http:/files.test", "https:///a",
                      "https://user:pass@files.test/a", "files.test:65536/a"] {
            XCTAssertThrowsError(try ImportRemoteFileLoader.resolvedURL(value)) {
                XCTAssertEqual($0 as? ImportTemplateEngineError, .invalidURL, value)
            }
        }
    }

    func test_immichAllowsExplicitLocalHTTP() throws {
        for host in ["localhost", "IMMICH.local", "photos.home.local.", "127.0.0.1", "127.0.0.2",
                     "10.1.2.3", "172.16.0.1", "172.31.255.254", "192.168.1.2",
                     "[::1]", "[fc00::1234]", "[FDff::1]"] {
            let client = try XCTUnwrap(ImmichClient(urlString: " hTtP://\(host):2283/photos/// ", apiKey: " fixture "), host)
            XCTAssertEqual(client.baseURL.port, 2283)
            XCTAssertEqual(client.baseURL.path, "/photos")
            XCTAssertEqual(client.apiKey, "fixture")
        }
        XCTAssertNil(ImmichClient(urlString: "http://localhost", apiKey: " "))
    }

    func test_immichRejectsPublicAndAmbiguousHTTPDestinations() {
        for address in ["photos.test", "192.0.2.1", "172.15.255.255", "172.32.0.1", "192.169.0.1",
                        "100.64.0.1", "169.254.1.1", "0.0.0.0", "[::]", "[2001:db8::1]", "[fe80::1]",
                        "[::ffff:192.0.2.1]", "[::ffff:127.0.0.1]", "localhost.example", "notlocalhost",
                        "immich.local.example", "192.168.1.2.example", "immich..local", "immich", ".local",
                        "127.1", "2130706433", "0177.0.0.1", "0x7f000001", "10.0.0.256", "10.0.1",
                        "%31%32%37.0.0.1", "[127.0.0.1]", "user:pass@localhost", "localhost@photos.test",
                        "localhost:0", "localhost:", "localhost:65536", "localhost/?key=x", "localhost/#x"] {
            XCTAssertNil(ImmichClient(urlString: "http://\(address)", apiKey: "fixture"), address)
        }
    }

    func test_immichPinsLocalNamesToPrivateAddressesBeforeSending() async throws {
        let url = try XCTUnwrap(URL(string: "http://photos.local:2283/api/assets/id/thumbnail?size=preview"))
        let local = try XCTUnwrap(ImmichLocalHTTP(url))
        let pinned = try await local.destination { name in
            XCTAssertEqual(name, "photos.local.")
            return ["192.0.2.5", "192.168.0.3"]
        }
        XCTAssertEqual(pinned.absoluteString, "http://192.168.0.3:2283/api/assets/id/thumbnail?size=preview")
        let v6 = try await local.destination { _ in ["fd00::2"] }
        XCTAssertEqual(v6.absoluteString, "http://[fd00::2]:2283/api/assets/id/thumbnail?size=preview")
        for addresses in [[], ["192.0.2.5", "2001:db8::2"], ["public.test"]] {
            do {
                _ = try await local.destination { _ in addresses }
                XCTFail("No local address was returned")
            } catch let error as URLError {
                XCTAssertEqual(error.code, .cannotFindHost)
            }
        }
        let localhost = try XCTUnwrap(URL(string: "http://localhost:2283"))
        let loopback = try XCTUnwrap(ImmichLocalHTTP(localhost))
        let destination = try await loopback.destination { _ in
            XCTFail("Unexpected DNS lookup")
            return []
        }
        XCTAssertEqual(destination.absoluteString, "http://127.0.0.1:2283")
    }

    func test_immichRequiresAValidBaseURLAndKey() throws {
        for value in ["", "photos.test", "file:///tmp/photos", "https:///api",
                      "https://user:pass@photos.test", "https://photos.test/?key=example",
                      "https://photos.test/#fragment", "https://photos.test:0"] {
            XCTAssertNil(ImmichClient(urlString: value, apiKey: "fixture"), value)
        }
        XCTAssertNil(ImmichClient(urlString: "https://photos.test", apiKey: "  "))
        let client = try XCTUnwrap(ImmichClient(urlString: " HTTPS://immich.local:2283/photos/// ", apiKey: " fixture "))
        XCTAssertEqual(client.baseURL.host, "immich.local")
        XCTAssertEqual(client.baseURL.port, 2283)
        XCTAssertEqual(client.baseURL.path, "/photos")
        XCTAssertEqual(client.apiKey, "fixture")
    }

    func test_networkSessionsEnforceTheirRedirectPolicies() {
        XCTAssertTrue(URLSession.sameOriginHTTPS.delegate === HTTPSRedirectPolicy.sameOrigin)
        XCTAssertTrue(URLSession.httpsDownloads.delegate === HTTPSRedirectPolicy.download)
        XCTAssertTrue(ImmichLocalHTTP.session.delegate === HTTPSRedirectPolicy.sameOrigin)
        XCTAssertNil(ImmichLocalHTTP.session.configuration.urlCache)
        XCTAssertNil(ImmichLocalHTTP.session.configuration.httpCookieStorage)
        XCTAssertNil(ImmichLocalHTTP.session.configuration.urlCredentialStorage)
    }

    func test_skratchLinksRequireHTTPSButBareCodesStillWork() {
        XCTAssertNil(SkratchParser.code(from: "http://share.skratch.world/SAMPLE123"))
        XCTAssertEqual(SkratchParser.code(from: "https://share.skratch.world/SAMPLE123"), "SAMPLE123")
        XCTAssertEqual(SkratchParser.code(from: "SAMPLE123"), "SAMPLE123")
    }

    func test_redirectsRejectDowngradesAndKeepCredentialsOnOrigin() throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        func accepted(_ policy: HTTPSRedirectPolicy, _ destination: String,
                      from source: String = "https://photos.test/api") throws -> Bool {
            let origin = try XCTUnwrap(URL(string: source))
            let response = try XCTUnwrap(HTTPURLResponse(url: origin, statusCode: 307, httpVersion: nil, headerFields: nil))
            var original = URLRequest(url: origin)
            if policy === HTTPSRedirectPolicy.sameOrigin {
                original.setValue("fixture", forHTTPHeaderField: "x-api-key")
            }
            let task = session.dataTask(with: original)
            let request = URLRequest(url: try XCTUnwrap(URL(string: destination)))
            var called = false
            var accepted = false
            policy.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: request) {
                called = true
                accepted = $0 != nil
            }
            XCTAssertTrue(called)
            return accepted
        }
        for policy in [HTTPSRedirectPolicy.sameOrigin, .download] {
            XCTAssertFalse(try accepted(policy, "http://photos.test/next"))
            XCTAssertFalse(try accepted(policy, "http://127.0.0.1/next"))
            XCTAssertFalse(try accepted(policy, "file:///tmp/next"))
            XCTAssertFalse(try accepted(policy, "https://user@photos.test/next"))
            XCTAssertTrue(try accepted(policy, "https://PHOTOS.test:443/next"))
        }
        for target in ["http://10.0.0.1/next", "http://10.0.0.2/next", "http://photos.test/next", "https://10.0.0.1/next"] {
            XCTAssertFalse(try accepted(.sameOrigin, target, from: "http://10.0.0.1/api"))
        }
        XCTAssertFalse(try accepted(.sameOrigin, "http://10.0.0.1/next", from: "https://10.0.0.1/api"))
        XCTAssertFalse(try accepted(.sameOrigin, "https://photos.test:8443/next"))
        XCTAssertFalse(try accepted(.sameOrigin, "https://files.test/next"))
        XCTAssertTrue(try accepted(.download, "https://files.test/next"))
    }

    func test_batchInputAcceptsMultipleLinesAndMixedOrigins() throws {
        XCTAssertEqual(
            BatchImportInput.URLs(in: " example.com/a.csv\n\nhttps://localhost/b.json\r\nhttps://host/c.xlsx "),
            ["example.com/a.csv", "https://localhost/b.json", "https://host/c.xlsx"]
        )
        XCTAssertEqual(BatchImportInput.maximumSources, 25)

        let localURL = try temporaryFile(name: "local.csv", text: "City,Country\nKyoto,JP\n")
        defer { remove(localURL) }
        let local = BatchImportItem.local(localURL)
        let remote = BatchImportItem.remote("example.com/remote.json")
        XCTAssertEqual(local.preparation, .ready)
        XCTAssertEqual(local.preparedURL, localURL)
        XCTAssertEqual(remote.preparation, .waiting)
        XCTAssertNil(remote.preparedURL)
        XCTAssertEqual(remote.displayName, "remote.json")
        XCTAssertEqual(local.fileType, .csv)
        XCTAssertEqual(remote.fileType, .json)
        XCTAssertNil(local.templateID)
        XCTAssertNil(remote.templateID)
    }

    func test_batchFileTypeDetectionUsesExtensionsAndContentForMixedSources() throws {
        XCTAssertEqual(BatchImportInput.detectedFileType(fileName: "visits.csv"), .csv)
        XCTAssertEqual(BatchImportInput.detectedFileType(fileName: "backup.JSON"), .json)
        XCTAssertEqual(BatchImportInput.detectedFileType(fileName: "sheet.xlsx"), .excel)
        XCTAssertEqual(BatchImportInput.detectedFileType(fileName: "map.htm"), .html)

        let json = try temporaryFile(name: "download", text: "{\"marks\":[]}")
        let html = try temporaryFile(name: "download", text: "<!doctype html><table></table>")
        let csv = try temporaryFile(name: "download", text: "City,Country\nKyoto,JP")
        defer { [json, html, csv].forEach(remove) }
        XCTAssertEqual(BatchImportInput.detectedFileType(fileName: "download", url: json), .json)
        XCTAssertEqual(BatchImportInput.detectedFileType(fileName: "download", url: html), .html)
        XCTAssertEqual(BatchImportInput.detectedFileType(fileName: "download", url: csv), .csv)
    }

    func test_standardSpreadsheetAliasesImportCitiesCountriesAndDates() throws {
        let marks = BackupService.rowsToMarkDTOs([
            ["city", "country", "arrival", "departure"],
            ["Belgrade", "Serbia", "1983-07-23", "1983-07-25"],
            ["Skopje", "North Macedonia", "1983-07-26", "1983-07-28"]
        ])

        XCTAssertEqual(marks.map(\.name), ["Belgrade", "Skopje"])
        XCTAssertEqual(marks.map(\.countryISO2), ["Serbia", "North Macedonia"])
        XCTAssertNotNil(marks[0].startDate)
        XCTAssertNotNil(marks[0].endDate)
        XCTAssertNotNil(marks[1].startDate)
        XCTAssertNotNil(marks[1].endDate)
    }

    func test_sampleExactBeenTextExportImportsEverySectionAndMalformedHeader() throws {
        let data = try Data(contentsOf: sampleBeenExportURL)
        let marks = try XCTUnwrap(BackupService.parseBeenExport(data))

        XCTAssertEqual(marks.count, 21)
        XCTAssertEqual(marks.filter { $0.kind == PlaceKind.country.rawValue }.count, 8)
        XCTAssertEqual(marks.filter { $0.kind == PlaceKind.region.rawValue }.count, 4)
        XCTAssertEqual(marks.filter { $0.kind == PlaceKind.city.rawValue }.count, 9)
        XCTAssertEqual(marks.filter { $0.status == TravelStatus.next.rawValue }.map(\.name), ["Norwegen"])
        XCTAssertTrue(marks.filter { $0.kind == PlaceKind.city.rawValue }
            .allSatisfy { $0.startDate != nil && $0.endDate != nil })
        XCTAssertEqual(marks.first { $0.name == "Madrid" && $0.kind == "city" }?.note, "plane")
        XCTAssertEqual(marks.first { $0.name == "Barcelona" }?.note, "bus")
        XCTAssertEqual(marks.filter { $0.name == "Berlin" }.count, 1,
                       "the city list and TRIPS must not create duplicate undated visits")
    }

    func test_sampleBeenTextResolvesGermanCountryNamesWithoutDroppingRows() throws {
        let data = try Data(contentsOf: sampleBeenExportURL)
        let parsed = try XCTUnwrap(BackupService.parseBeenExport(data))

        let resolution = BackupService.resolveImportedLocations(parsed)

        XCTAssertEqual(resolution.marks.count, parsed.count)
        XCTAssertEqual(
            Set(resolution.marks.compactMap(\.countryISO2)),
            Set(["CA", "DE", "ES", "GB", "IT", "JP", "NO", "PT"])
        )
        XCTAssertEqual(resolution.marks.first { $0.name == "Toronto" && $0.kind == "city" }?.countryISO2,
                       "CA")
        XCTAssertNotNil(resolution.marks.first { $0.name == "Toronto" && $0.kind == "city" }?.gazetteerID)
        for name in ["Berlin", "Hamburg", "Madrid", "Barcelona", "Toronto", "Osaka", "Milan", "London", "Lisbon"] {
            let city = resolution.marks.first { $0.name == name && $0.kind == "city" }
            XCTAssertNotNil(city?.gazetteerID,
                            "\(name) should retain its Been spelling but resolve to a canonical city")
            XCTAssertNotNil(city?.regionCode,
                            "\(name) should retain a canonical parent region for Record and maps")
        }
        for name in ["Madrid", "Ontario", "Osaka", "Lisbon"] {
            XCTAssertNotNil(resolution.marks.first { $0.name == name && $0.kind == "region" }?.gazetteerID,
                            "\(name) should resolve to a unique canonical region")
        }
    }

    func test_genericDocumentParserDetectsBeenTextWithAndWithoutFileExtension() throws {
        let direct = try XCTUnwrap(BackupService.parseImportDocument(sampleBeenExportURL))
        let extensionless = try temporaryFile(
            name: "sample-been", data: Data(contentsOf: sampleBeenExportURL)
        )
        defer { remove(extensionless) }

        XCTAssertEqual(direct.marks.count, 21)
        XCTAssertEqual(BackupService.parseImportDocument(extensionless)?.marks.count, 21)
    }

    @MainActor
    func test_dedicatedBeenSourceUsesItsOwnStrictReviewedImportPath() async throws {
        XCTAssertEqual(HelpApp.been.name, "Been")
        XCTAssertEqual(HelpApp.been.fileTarget, .been)
        XCTAssertTrue(FileTarget.been.types.contains(.plainText))

        let source = FileTarget.been.source(sampleBeenExportURL)
        guard case .been(let mappedURL) = source else {
            return XCTFail("Been's file target must create a dedicated Been import source")
        }
        XCTAssertEqual(mappedURL, sampleBeenExportURL)
        XCTAssertEqual(source.title, "Been")
        XCTAssertEqual(source.sourceNoun, "Been export")

        let valid = ImportModel(source: source)
        Self.retainedModels.append(valid)
        await valid.start()
        XCTAssertEqual(valid.phase, .review, valid.errorText ?? "Unexpected import phase")
        XCTAssertEqual(valid.totalItems, 21)
        XCTAssertEqual(valid.reviewActionTitle, "Add 21 Been places")

        let unrelatedText = try temporaryFile(
            name: "not-been.txt", text: "City,Country\nKyoto,JP\n"
        )
        defer { remove(unrelatedText) }
        let invalid = ImportModel(source: .been(unrelatedText))
        Self.retainedModels.append(invalid)
        await invalid.start()
        XCTAssertEqual(invalid.phase, .error)
        XCTAssertEqual(invalid.errorText, "That isn't a Been plain-text data export.")
    }

    @MainActor
    func test_dedicatedBeenCommitPersistsAndReimportIsIdempotent() async throws {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Been import")
        context.insert(profile)
        try context.save()
        let marks = MarkController()
        marks.configure(context: context, profile: profile)
        BenchWorld.retain(marks)

        let first = ImportModel(source: .been(sampleBeenExportURL))
        Self.retainedModels.append(first)
        await first.start()
        first.prepareBackupMergePreview(existing: marks.marks)
        XCTAssertEqual(first.backupMergeSummary?.inserted, 21)
        first.commit(into: marks, context: context, appState: BenchWorld.appState)
        XCTAssertEqual(first.importedCount, 21)
        XCTAssertEqual(marks.marks.count, 21)
        XCTAssertEqual(Set(marks.marks.compactMap(\.countryISO2)),
                       Set(["CA", "DE", "ES", "GB", "IT", "JP", "NO", "PT"]))

        let snapshot = try UserDataSnapshot.capture(context)
        let second = ImportModel(source: .been(sampleBeenExportURL))
        Self.retainedModels.append(second)
        await second.start()
        second.prepareBackupMergePreview(existing: marks.marks)
        XCTAssertEqual(second.backupMergeSummary?.unchanged, 21)
        XCTAssertEqual(second.backupMergeSummary?.changed, 0)
        second.commit(into: marks, context: context, appState: BenchWorld.appState)
        XCTAssertEqual(second.importedCount, 0)
        XCTAssertEqual(marks.marks.count, 21)
        assertUserDataMutation(from: snapshot, to: try UserDataSnapshot.capture(context))
    }

    @MainActor
    func test_beenReimportInAnotherLanguageMatchesCanonicalVisitsWithoutRewriting() throws {
        let firstDate = Date(timeIntervalSince1970: 1_700_000_000)
        let secondDate = Date(timeIntervalSince1970: 1_800_000_000)
        let existing = [
            PlaceMark(
                status: .visited, kind: .city, gazetteerID: "792680",
                name: "Belgrad", countryISO2: "RS", regionCode: "RS.00",
                startDate: firstDate, endDate: firstDate, note: "car", source: .imported
            ),
            PlaceMark(
                status: .visited, kind: .city, gazetteerID: "792680",
                name: "Belgrad", countryISO2: "RS", regionCode: "RS.00",
                startDate: secondDate, endDate: secondDate, note: "plane", source: .imported
            ),
        ]
        var translated = existing.map(BackupService.MarkDTO.init)
        for index in translated.indices {
            translated[index].id = UUID()
            translated[index].name = "Belgrade"
            translated[index].subtitle = "Belgrade, Serbia"
        }
        var newVisit = translated[1]
        newVisit.id = UUID()
        newVisit.startDate = secondDate.addingTimeInterval(86_400)
        newVisit.endDate = newVisit.startDate
        translated.append(newVisit)

        let plan = BackupService.mergePlan(
            translated, existing: existing, matchingCanonicalDatedRows: true
        )

        XCTAssertEqual(plan.summary.unchanged, 2)
        XCTAssertEqual(plan.summary.inserted, 1)
        XCTAssertEqual(plan.summary.changed, 1)
        XCTAssertEqual(existing.map(\.name), ["Belgrad", "Belgrad"],
                       "review planning must never rewrite existing localized names")

        let losslessBackupPlan = BackupService.mergePlan(translated, existing: existing)
        XCTAssertEqual(losslessBackupPlan.summary.inserted, 3,
                       "canonical matching must stay scoped to Been, not lossless backups")
    }

    @MainActor
    func test_dedicatedBeenLanguageSwitchIsIdempotentEndToEnd() async throws {
        let german = try temporaryFile(name: "been-de.txt", text: """
        BEEN - Data export
        Generated: 2026-08-13

        COUNTRIES VISITED (1)
        Serbien

        CITIES VISITED (1)
        Belgrad, Serbien

        TRIPS (1)
        2025-04-10 to 2025-04-12  Belgrad, Serbien  (train)
        """)
        let english = try temporaryFile(name: "been-en.txt", text: """
        BEEN - Data export
        Generated: 2026-08-13

        COUNTRIES VISITED (1)
        Serbia

        CITIES VISITED (1)
        Belgrade, Serbia

        TRIPS (1)
        2025-04-10 to 2025-04-12  Belgrade, Serbia  (train)
        """)
        defer { remove(german); remove(english) }

        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Localized Been")
        context.insert(profile)
        try context.save()
        let marks = MarkController()
        marks.configure(context: context, profile: profile)
        BenchWorld.retain(marks)

        let first = ImportModel(source: .been(german))
        Self.retainedModels.append(first)
        await first.start()
        first.commit(into: marks, context: context, appState: BenchWorld.appState)
        XCTAssertEqual(marks.marks.count, 2)
        let before = try UserDataSnapshot.capture(context)

        let translated = ImportModel(source: .been(english))
        Self.retainedModels.append(translated)
        await translated.start()
        translated.prepareBackupMergePreview(existing: marks.marks)
        XCTAssertEqual(translated.backupMergeSummary?.unchanged, 2)
        XCTAssertEqual(translated.backupMergeSummary?.changed, 0)
        translated.commit(into: marks, context: context, appState: BenchWorld.appState)

        XCTAssertEqual(translated.importedCount, 0)
        XCTAssertEqual(marks.marks.count, 2)
        assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context))
    }

    @MainActor
    func test_dedicatedBeenSourceTracksOnlyMapsakeManagedTemporaryFiles() {
        let managed = TemporaryFileStore.makeURL(fileName: "been-export.txt")
        let external = URL(fileURLWithPath: "/tmp/user-owned-been-export.txt")
        defer { TemporaryFileStore.remove(managed) }

        XCTAssertEqual(ImportSource.been(managed).managedTemporaryURLs, [managed])
        XCTAssertEqual(ImportSource.been(external).managedTemporaryURLs, [])
    }

    @MainActor
    func test_batchDocumentParserCombinesSupportedFormatsAndSniffsMissingExtension() throws {
        let csv = try temporaryFile(name: "places.csv", text: "City,Country\nKyoto,JP\n")
        let extensionless = try temporaryFile(name: "download", text: "City,Country\nLisbon,PT\n")
        let jsonData = BackupService.exportJSON(
            marks: [PlaceMark(status: .visited, kind: .city, name: "Paris", countryISO2: "FR")],
            profileName: "Tester", profile: nil, settings: nil
        )
        let json = try temporaryFile(name: "backup.json", data: jsonData)
        defer { [csv, extensionless, json].forEach(remove) }

        let documents = [csv, extensionless, json].compactMap {
            BackupService.parseImportDocument($0)
        }
        XCTAssertEqual(documents.count, 3)
        XCTAssertEqual(documents.flatMap(\.marks).map(\.name), ["Kyoto", "Lisbon", "Paris"])
        XCTAssertNil(documents[0].backup)
        XCTAssertNil(documents[1].backup)
        XCTAssertNotNil(documents[2].backup)
    }

    @MainActor
    func test_batchSourceTracksOnlyManagedTemporaryFiles() {
        let managedA = TemporaryFileStore.makeURL(fileName: "a.csv")
        let managedB = TemporaryFileStore.makeURL(fileName: "b.json")
        let external = URL(fileURLWithPath: "/tmp/user-owned.csv")
        defer {
            TemporaryFileStore.remove(managedA)
            TemporaryFileStore.remove(managedB)
        }

        XCTAssertEqual(
            ImportSource.backupBatch([managedA, external, managedB]).managedTemporaryURLs,
            [managedA, managedB]
        )
        XCTAssertEqual(
            ImportSource.templatedBatch([
                TemplatedImportSource(url: managedA, template: .standard(.csv)),
                TemplatedImportSource(url: external, template: .standard(.csv)),
                TemplatedImportSource(url: managedB, template: .standard(.json))
            ]).managedTemporaryURLs,
            [managedA, managedB]
        )
    }

    @MainActor
    func test_batchReviewCloseReturnsPreparedSourcesWithoutDeletingThem() throws {
        let defaults = UserDefaults.standard
        let key = AppState.testImportsDefaultsKey
        let previous = defaults.object(forKey: key)
        defaults.set(true, forKey: key)
        defer {
            if let previous { defaults.set(previous, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }

        let url = TemporaryFileStore.makeURL(fileName: "return-to-batch.csv")
        try Data("city,country\nBelgrade,Serbia\n".utf8).write(to: url)
        defer { TemporaryFileStore.remove(url) }

        let template = ImportTemplate.standard(.csv)
        let item = BatchImportItem.local(url)
        let coordinator = ImportCoordinator()
        coordinator.start(
            .templatedBatch([TemplatedImportSource(url: url, template: template)]),
            returningToBatch: [item]
        )
        XCTAssertTrue(coordinator.returnsToBatch)
        Self.retainedModels.append(try XCTUnwrap(coordinator.model))
        coordinator.returnToBatch()

        XCTAssertFalse(coordinator.presented)
        XCTAssertNil(coordinator.model)
        XCTAssertTrue(coordinator.returnsToBatch)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let restored = try XCTUnwrap(coordinator.takeBatchReturnItems())
        XCTAssertEqual(restored.map(\.id), [item.id])
        XCTAssertEqual(restored.map(\.preparedURL), [url])
        XCTAssertFalse(coordinator.returnsToBatch)
        XCTAssertNil(coordinator.takeBatchReturnItems())
        Self.retainedCoordinators.append(coordinator)
    }

    @MainActor
    func test_standardJSONBatchFallsBackFromBackupParserToSelectedTemplate() async throws {
        let json = """
        {"marks":[{"name":"McMurdo Station","countryISO2":"AQ","regionCode":"","continentCode":"AN","latitude":-77.8419,"longitude":166.6863,"startDate":"2026-07-01","endDate":"2026-07-02","status":"visited","kind":"city","subtitle":"Ross Island","note":"Device regression fixture"}]}
        """
        let url = try temporaryFile(name: "standard-template.json", text: json)
        defer { remove(url) }

        let model = ImportModel(source: .templatedBatch([
            TemplatedImportSource(url: url, template: .standard(.json))
        ]))
        Self.retainedModels.append(model)
        await model.start()

        XCTAssertEqual(model.phase, .review, model.errorText ?? "Unexpected import phase")
        XCTAssertEqual(model.totalItems, 1)
        XCTAssertEqual(model.countryVisits.map(\.iso2), ["AQ"])
    }

    @MainActor
    func test_completedBatchImportCleansPreparedSources() throws {
        let defaults = UserDefaults.standard
        let key = AppState.testImportsDefaultsKey
        let previous = defaults.object(forKey: key)
        defaults.set(true, forKey: key)
        defer {
            if let previous { defaults.set(previous, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }

        let url = TemporaryFileStore.makeURL(fileName: "finished-batch.csv")
        try Data("city,country\nSkopje,North Macedonia\n".utf8).write(to: url)
        let template = ImportTemplate.standard(.csv)
        let coordinator = ImportCoordinator()
        coordinator.start(
            .templatedBatch([TemplatedImportSource(url: url, template: template)]),
            returningToBatch: [BatchImportItem.local(url)]
        )
        Self.retainedModels.append(try XCTUnwrap(coordinator.model))
        coordinator.finish()

        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNil(coordinator.takeBatchReturnItems())
        Self.retainedCoordinators.append(coordinator)
    }

    #if canImport(ZIPFoundation)
    @MainActor
    func test_excelInferenceAndDryRunRoundTrip() throws {
        let marks = [
            PlaceMark(status: .visited, kind: .city, name: "Lisbon", latitude: 38.7223,
                      longitude: -9.1393, countryISO2: "PT", startDate: Date(timeIntervalSince1970: 1_700_000_000)),
            PlaceMark(status: .next, kind: .city, name: "Porto", latitude: 41.1579,
                      longitude: -8.6291, countryISO2: "PT", note: "Return")
        ]
        let url = try temporaryFile(name: "travels.xlsx", data: BackupService.exportXLSX(marks: marks))
        defer { remove(url) }

        let template = try ImportTemplateEngine.inferTemplate(url: url, fileType: .excel)
        let result = try ImportTemplateEngine.dryRun(url: url, template: template)
        XCTAssertTrue(result.canImport)
        XCTAssertEqual(result.marks.map(\.name), ["Lisbon", "Porto"])
        XCTAssertEqual(result.marks.map(\.status), [TravelStatus.visited.rawValue, TravelStatus.next.rawValue])
        XCTAssertEqual(result.marks.last?.note, "Return")
    }

    @MainActor
    func test_extensionlessExcelImportHonorsSelectedFormat() throws {
        let data = try spreadsheetData(rows: [
            ["city", "country", "arrival", "departure"],
            ["Belgrade", "Serbia", "1983-07-23", "1983-07-25"],
            ["Skopje", "North Macedonia", "1983-07-26", "1983-07-28"]
        ])
        let url = try temporaryFile(name: "Untitled spreadsheet", data: data)
        defer { remove(url) }

        XCTAssertEqual(BatchImportInput.detectedFileType(fileName: url.lastPathComponent, url: url), .excel)
        XCTAssertTrue(BackupService.parseImportDocument(url)?.marks.isEmpty == true)
        let parsed = try XCTUnwrap(BackupService.parseImportDocument(url, preferredExtension: "xlsx"))
        XCTAssertEqual(parsed.marks.map(\.name), ["Belgrade", "Skopje"])
        XCTAssertNotNil(parsed.marks.first?.startDate)
        XCTAssertNotNil(parsed.marks.first?.endDate)

        let generated = try ImportTemplateEngine.inferTemplate(
            url: url, fileType: .excel, suggestedName: "Balkan trip"
        )
        XCTAssertEqual(generated.name, "Balkan trip")
        XCTAssertEqual(generated.mappings.first { $0.target == .name }?.sourceField, "city")
        XCTAssertEqual(generated.mappings.first { $0.target == .countryISO2 }?.sourceField, "country")
        XCTAssertEqual(generated.mappings.first { $0.target == .startDate }?.sourceField, "arrival")
        XCTAssertEqual(generated.mappings.first { $0.target == .endDate }?.sourceField, "departure")
        XCTAssertTrue(ImportTemplateValidation.isValid(generated))

        let dryRun = try ImportTemplateEngine.dryRun(url: url, template: generated)
        XCTAssertTrue(dryRun.canImport, "\(dryRun.diagnostics)")
        XCTAssertEqual(dryRun.marks.map(\.name), ["Belgrade", "Skopje"])
    }
    #endif

    func test_dryRunDoesNotMutateTheSourceFile() throws {
        let original = Data("City,Country\nReykjavik,IS\n".utf8)
        let url = try temporaryFile(name: "immutable.csv", data: original)
        defer { remove(url) }
        let template = try ImportTemplateEngine.inferTemplate(url: url, fileType: .csv)

        _ = try ImportTemplateEngine.dryRun(url: url, template: template)
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    private func temporaryFile(name: String, text: String) throws -> URL {
        try temporaryFile(name: name, data: Data(text.utf8))
    }

    private func temporaryFile(name: String, data: Data) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImportTemplateTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    #if canImport(ZIPFoundation)
    private func spreadsheetData(rows: [[String]]) throws -> Data {
        func escape(_ value: String) -> String {
            value.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
        func column(_ index: Int) -> String {
            var value = index
            var output = ""
            repeat {
                output = String(UnicodeScalar(65 + value % 26)!) + output
                value = value / 26 - 1
            } while value >= 0
            return output
        }

        var sheet = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
        sheet += #"<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>"#
        for (rowIndex, row) in rows.enumerated() {
            sheet += "<row r=\"\(rowIndex + 1)\">"
            for (columnIndex, value) in row.enumerated() {
                let reference = "\(column(columnIndex))\(rowIndex + 1)"
                sheet += "<c r=\"\(reference)\" t=\"inlineStr\"><is><t>\(escape(value))</t></is></c>"
            }
            sheet += "</row>"
        }
        sheet += "</sheetData></worksheet>"

        let files: [(String, String)] = [
            ("[Content_Types].xml", #"<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>"#),
            ("_rels/.rels", #"<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>"#),
            ("xl/workbook.xml", #"<?xml version="1.0" encoding="UTF-8"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>"#),
            ("xl/_rels/workbook.xml.rels", #"<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>"#),
            ("xl/worksheets/sheet1.xml", sheet)
        ]
        let archiveURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImportTemplateFixture-\(UUID().uuidString).xlsx")
        let archive = try Archive(url: archiveURL, accessMode: .create)
        for (name, xml) in files {
            let data = Data(xml.utf8)
            try archive.addEntry(with: name, type: .file, uncompressedSize: Int64(data.count)) { position, size in
                let start = Int(position)
                return data.subdata(in: start ..< min(start + size, data.count))
            }
        }
        let data = try Data(contentsOf: archiveURL)
        try? FileManager.default.removeItem(at: archiveURL)
        return data
    }
    #endif

    private func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}
