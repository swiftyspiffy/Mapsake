//
//  ImportTemplateBench.swift
//  MapsakeBenchTests
//
//  Regression scenarios for template validation, inference, and the four dry-run parsers.
//

import Foundation
import XCTest
@testable import Mapsake

final class ImportTemplateBench: XCTestCase {
    private let tier = BenchFixtures.Tier.medium

    private var sampleBeenExportURL: URL {
        Bundle(for: Self.self).url(
            forResource: "been-synthetic", withExtension: "txt"
        )!
    }

    func test_templateValidation() throws {
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let template = ImportTemplate.standard(.csv)
        var valid = false
        Bench.measure("import.template.validate@medium", op: "import.template.validate", tier: tier,
                      iterations: 15, batch: 100) {
            valid = ImportTemplateValidation.isValid(template)
        }
        XCTAssertTrue(valid)
    }

    func test_csvInferenceAndDryRun() throws {
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let url = try temporaryFile(name: "bench.csv", data: csvData(rows: 2_500))
        defer { remove(url) }
        var template = ImportTemplate.standard(.csv)
        try Bench.measure("import.template.infer.csv@medium", op: "import.template.infer.csv", tier: tier,
                          iterations: 10, warmup: 2) {
            template = try ImportTemplateEngine.inferTemplate(url: url, fileType: .csv)
        }
        var count = 0
        try Bench.measure("import.template.dryRun.csv@medium", op: "import.template.dryRun.csv", tier: tier,
                          iterations: 8, warmup: 1) {
            count = try ImportTemplateEngine.dryRun(url: url, template: template).marks.count
        }
        XCTAssertEqual(count, 2_500)
    }

    func test_jsonInferenceAndDryRun() throws {
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        var rows: [[String: Any]] = []
        rows.reserveCapacity(2_500)
        for index in 0..<2_500 {
            let anchor = BenchFixtures.anchors[index % BenchFixtures.anchors.count]
            let location: [String: Any] = ["city": anchor.city, "country": anchor.iso2]
            let coordinates: [String: Any] = [
                "latitude": anchor.lat,
                "longitude": anchor.lon
            ]
            rows.append([
                "location": location, "coordinates": coordinates,
                "arrival": "2025-01-01", "status": "visited", "type": "city"
            ])
        }
        let data = try JSONSerialization.data(withJSONObject: ["payload": ["visits": rows]])
        let url = try temporaryFile(name: "bench.json", data: data)
        defer { remove(url) }
        var template = ImportTemplate.standard(.json)
        try Bench.measure("import.template.infer.json@medium", op: "import.template.infer.json", tier: tier,
                          iterations: 8, warmup: 1) {
            template = try ImportTemplateEngine.inferTemplate(url: url, fileType: .json)
        }
        var count = 0
        try Bench.measure("import.template.dryRun.json@medium", op: "import.template.dryRun.json", tier: tier,
                          iterations: 6, warmup: 1) {
            count = try ImportTemplateEngine.dryRun(url: url, template: template).marks.count
        }
        XCTAssertEqual(count, rows.count)
    }

    func test_htmlInferenceAndDryRun() throws {
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        var html = "<table><tr><th>City</th><th>Country</th><th>Latitude</th><th>Longitude</th><th>Arrival</th></tr>"
        for index in 0..<1_500 {
            let anchor = BenchFixtures.anchors[index % BenchFixtures.anchors.count]
            html += "<tr><td>\(anchor.city)</td><td>\(anchor.iso2)</td><td>\(anchor.lat)</td><td>\(anchor.lon)</td><td>2025-01-01</td></tr>"
        }
        html += "</table>"
        let url = try temporaryFile(name: "bench.html", data: Data(html.utf8))
        defer { remove(url) }
        var template = ImportTemplate.standard(.html)
        try Bench.measure("import.template.infer.html@medium", op: "import.template.infer.html", tier: tier,
                          iterations: 5, warmup: 1) {
            template = try ImportTemplateEngine.inferTemplate(url: url, fileType: .html)
        }
        var count = 0
        try Bench.measure("import.template.dryRun.html@medium", op: "import.template.dryRun.html", tier: tier,
                          iterations: 5, warmup: 1) {
            count = try ImportTemplateEngine.dryRun(url: url, template: template).marks.count
        }
        XCTAssertEqual(count, 1_500)
    }

    func test_batchDocumentParsing() throws {
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let urls = try (0..<10).map { index in
            try temporaryFile(name: "batch-\(index).csv", data: backupCSVData(rows: 250))
        }
        defer { urls.forEach(remove) }
        var count = 0
        Bench.measure("import.batch.parse@medium", op: "import.batch.parse", tier: tier,
                      iterations: 8, warmup: 1) {
            count = BackupService.parseImportDocuments(urls).compactMap { $0 }.flatMap(\.marks).count
        }
        XCTAssertEqual(count, 2_500)
    }

    func test_beenTextParsingAtLargeScale() throws {
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let sample = try String(contentsOf: sampleBeenExportURL, encoding: .utf8)
        let data = Data(String(repeating: sample + "\n", count: 100).utf8)
        var count = 0

        Bench.measure("import.been.parse@medium", op: "import.been.parse", tier: tier,
                      iterations: 6, warmup: 1) {
            count = BackupService.parseBeenExport(data)?.count ?? 0
        }

        XCTAssertEqual(count, 2_100)
    }

    func test_beenCanonicalReimportPlanningAtLargeScale() throws {
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let existing = (0..<5_000).map { index in
            let date = base.addingTimeInterval(TimeInterval(index) * 86_400)
            return PlaceMark(
                status: .visited, kind: .city,
                gazetteerID: String(1_000_000 + index % 1_000), name: "Localized \(index)",
                countryISO2: "DE", startDate: date, endDate: date,
                note: index.isMultiple(of: 2) ? "car" : "train", source: .imported
            )
        }
        let incoming = existing.map { mark -> BackupService.MarkDTO in
            var dto = BackupService.MarkDTO(mark)
            dto.id = UUID()
            dto.name = "Translated \(mark.name)"
            return dto
        }
        var unchanged = 0

        Bench.measure(
            "import.been.canonicalReimport@medium", op: "import.been.canonicalReimport",
            tier: tier, iterations: 8, warmup: 1
        ) {
            unchanged = BackupService.mergePlan(
                incoming, existing: existing, matchingCanonicalDatedRows: true
            ).summary.unchanged
        }

        XCTAssertEqual(unchanged, 5_000)
    }

    func test_mixedTemplateBatchDryRun() throws {
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let csvURLs = try (0..<5).map { index in
            try temporaryFile(name: "custom-\(index).csv", data: csvData(rows: 250))
        }
        let jsonURLs = try (0..<5).map { index in
            try temporaryFile(name: "custom-\(index).json", data: jsonData(rows: 250))
        }
        let urls = csvURLs + jsonURLs
        defer { urls.forEach(remove) }

        var csvTemplate = ImportTemplate.standard(.csv)
        csvTemplate.delimiter = ";"
        csvTemplate.mappings = [
            ImportTemplateMapping(target: .name, sourceField: "City"),
            ImportTemplateMapping(target: .countryISO2, sourceField: "Country"),
            ImportTemplateMapping(target: .latitude, sourceField: "Latitude"),
            ImportTemplateMapping(target: .longitude, sourceField: "Longitude"),
            ImportTemplateMapping(target: .startDate, sourceField: "Arrival"),
            ImportTemplateMapping(target: .endDate, sourceField: "Departure"),
            ImportTemplateMapping(target: .status, sourceField: "Status"),
            ImportTemplateMapping(target: .kind, sourceField: "Type")
        ]
        var jsonTemplate = ImportTemplate.standard(.json)
        jsonTemplate.jsonRootPath = "payload.visits"
        jsonTemplate.mappings = [
            ImportTemplateMapping(target: .name, sourceField: "city"),
            ImportTemplateMapping(target: .countryISO2, sourceField: "country"),
            ImportTemplateMapping(target: .latitude, sourceField: "latitude"),
            ImportTemplateMapping(target: .longitude, sourceField: "longitude")
        ]

        var count = 0
        try Bench.measure("import.template.dryRun.batchMixed@medium",
                          op: "import.template.dryRun.batchMixed", tier: tier,
                          iterations: 5, warmup: 1) {
            count = 0
            for source in csvURLs {
                count += try ImportTemplateEngine.dryRun(url: source, template: csvTemplate).marks.count
            }
            for source in jsonURLs {
                count += try ImportTemplateEngine.dryRun(url: source, template: jsonTemplate).marks.count
            }
        }
        XCTAssertEqual(count, 2_500)
    }

    #if canImport(ZIPFoundation)
    @MainActor
    func test_excelInferenceAndDryRun() throws {
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let marks = (0..<1_000).map { index in
            let anchor = BenchFixtures.anchors[index % BenchFixtures.anchors.count]
            return PlaceMark(status: index.isMultiple(of: 4) ? .next : .visited, kind: .city,
                             name: anchor.city, latitude: anchor.lat,
                             longitude: anchor.lon, countryISO2: anchor.iso2)
        }
        let url = try temporaryFile(name: "bench.xlsx", data: BackupService.exportXLSX(marks: marks))
        defer { remove(url) }
        var template = ImportTemplate.standard(.excel)
        try Bench.measure("import.template.infer.xlsx@medium", op: "import.template.infer.xlsx", tier: tier,
                          iterations: 5, warmup: 1) {
            template = try ImportTemplateEngine.inferTemplate(url: url, fileType: .excel)
        }
        var count = 0
        try Bench.measure("import.template.dryRun.xlsx@medium", op: "import.template.dryRun.xlsx", tier: tier,
                          iterations: 5, warmup: 1) {
            count = try ImportTemplateEngine.dryRun(url: url, template: template).marks.count
        }
        XCTAssertEqual(count, marks.count)
    }
    #endif

    private func csvData(rows: Int) -> Data {
        var csv = "City;Country;Latitude;Longitude;Arrival;Departure;Status;Type;Notes\n"
        csv.reserveCapacity(rows * 100)
        for index in 0..<rows {
            let anchor = BenchFixtures.anchors[index % BenchFixtures.anchors.count]
            csv += "\(anchor.city);\(anchor.iso2);\(anchor.lat);\(anchor.lon);2025-01-01;2025-01-02;visited;city;Note \(index)\n"
        }
        return Data(csv.utf8)
    }

    private func backupCSVData(rows: Int) -> Data {
        var csv = "name,countryISO2,latitude,longitude,startDate,status,kind\n"
        csv.reserveCapacity(rows * 75)
        for index in 0..<rows {
            let anchor = BenchFixtures.anchors[index % BenchFixtures.anchors.count]
            csv += "\(anchor.city),\(anchor.iso2),\(anchor.lat),\(anchor.lon),2025-01-01,visited,city\n"
        }
        return Data(csv.utf8)
    }

    private func jsonData(rows: Int) throws -> Data {
        let values: [[String: Any]] = (0..<rows).map { index in
            let anchor = BenchFixtures.anchors[index % BenchFixtures.anchors.count]
            return [
                "city": anchor.city,
                "country": anchor.iso2,
                "latitude": anchor.lat,
                "longitude": anchor.lon
            ]
        }
        return try JSONSerialization.data(withJSONObject: ["payload": ["visits": values]])
    }

    private func temporaryFile(name: String, data: Data) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImportTemplateBench-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    private func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}
