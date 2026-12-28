//
//  ImportTemplateEngine.swift
//  Mapsake
//
//  On-device schema probing, template inference, validation, and dry-run conversion for CSV,
//  JSON, Excel, and HTML. A dry run never writes user data. It returns the exact DTOs that the
//  existing reviewed import pipeline may later commit, plus a compact expected/actual schema diff.
//

import Foundation
import OSLog

struct ImportTemplateSampleRow: Identifiable, Hashable, Sendable {
    var id: Int { rowNumber }
    var rowNumber: Int
    var values: [String: String]
    var importable: Bool
    var issueCount: Int
}

struct ImportTemplateDryRun: Sendable {
    var template: ImportTemplate
    var sourceFields: [String]
    var marks: [BackupService.MarkDTO]
    var diagnostics: [ImportTemplateDiagnostic]
    var samples: [ImportTemplateSampleRow]
    var totalRows: Int
    var skippedRows: Int
    var resolvedCoordinates: Int
    var unresolvedCoordinates: Int

    var errorCount: Int { diagnostics.count { $0.severity == .error } }
    var warningCount: Int { diagnostics.count { $0.severity == .warning } }
    var canImport: Bool { errorCount == 0 && !marks.isEmpty }
}

enum ImportTemplateEngineError: LocalizedError, Sendable, Equatable {
    case fileTooLarge
    case unreadableFile
    case unsupportedFormat
    case invalidJSON
    case noTable
    case unsupportedURLScheme
    case invalidURL
    case serverStatus(Int)
    case emptyDownload

    var errorDescription: String? {
        switch self {
        case .fileTooLarge: String(localized: "That file is larger than the 25 MB import limit.")
        case .unreadableFile: String(localized: "Mapsake couldn't read that file.")
        case .unsupportedFormat: String(localized: "That file does not match the selected format.")
        case .invalidJSON: String(localized: "The file is not valid JSON.")
        case .noTable: String(localized: "Mapsake couldn't find a table in that file.")
        case .unsupportedURLScheme: String(localized: "Remote imports require an HTTP or HTTPS URL.")
        case .invalidURL: String(localized: "Enter a valid file URL.")
        case .serverStatus(let status): String(localized: "The server returned HTTP \(status).")
        case .emptyDownload: String(localized: "The downloaded file was empty.")
        }
    }
}

enum ImportTemplateEngine {
    static let maximumFileBytes = 25_000_000
    static let maximumDiagnostics = 80
    static let sampleLimit = 8

    private struct SourceSnapshot: Sendable {
        var fields: [String]
        var rows: [[String: String]]
        var rowOffset: Int
    }

    nonisolated static func dryRun(url: URL, template: ImportTemplate) throws -> ImportTemplateDryRun {
        try Log.measure("import.template.dryRun") {
            let templateDiagnostics = ImportTemplateValidation.diagnostics(for: template)
            guard !templateDiagnostics.contains(where: { $0.severity == .error }) else {
                return ImportTemplateDryRun(
                    template: template, sourceFields: [], marks: [], diagnostics: templateDiagnostics,
                    samples: [], totalRows: 0, skippedRows: 0,
                    resolvedCoordinates: 0, unresolvedCoordinates: 0
                )
            }

            let snapshot = try sourceSnapshot(url: url, template: template)
            var diagnostics = templateDiagnostics
            let normalizedFields = Dictionary(snapshot.fields.map { (normalize($0), $0) },
                                              uniquingKeysWith: { first, _ in first })

            var mappingFields: [ImportTemplateField: String] = [:]
            for mapping in template.mappings {
                let requested = mapping.sourceField.trimmingCharacters(in: .whitespacesAndNewlines)
                let actual: String?
                if template.fileType == .json {
                    actual = snapshot.fields.contains(requested) ? requested : nil
                } else {
                    actual = snapshot.fields.contains(requested) ? requested : normalizedFields[normalize(requested)]
                }
                if let actual {
                    mappingFields[mapping.target] = actual
                } else {
                    diagnostics.append(ImportTemplateDiagnostic(
                        severity: .error,
                        code: .missingExpectedField,
                        title: String(localized: "An expected source field is missing."),
                        field: mapping.target.title,
                        expected: requested,
                        actual: String(localized: "Not found")
                    ))
                }
            }

            let used = Set(mappingFields.values)
            let extras = snapshot.fields.filter { !used.contains($0) }
            for field in extras.prefix(20) {
                diagnostics.append(ImportTemplateDiagnostic(
                    severity: .warning,
                    code: .unexpectedSourceField,
                    title: String(localized: "This source field is not mapped and will be ignored."),
                    field: field,
                    expected: String(localized: "Mapped field"),
                    actual: String(localized: "Ignored")
                ))
            }
            if extras.count > 20 {
                diagnostics.append(ImportTemplateDiagnostic(
                    severity: .information,
                    code: .unexpectedSourceField,
                    title: String(localized: "\(extras.count - 20) more unmapped fields will be ignored."),
                    field: nil,
                    expected: nil,
                    actual: nil
                ))
            }

            guard !diagnostics.contains(where: { $0.severity == .error }) else {
                return ImportTemplateDryRun(
                    template: template, sourceFields: snapshot.fields, marks: [], diagnostics: diagnostics,
                    samples: [], totalRows: snapshot.rows.count, skippedRows: snapshot.rows.count,
                    resolvedCoordinates: 0, unresolvedCoordinates: 0
                )
            }

            var parsed: [BackupService.MarkDTO] = []
            var rawSamples: [ImportTemplateSampleRow] = []
            var skipped = 0
            let dateSources = [ImportTemplateField.startDate, .endDate].compactMap { mappingFields[$0] }
            let dateSamples = sampleValues(from: snapshot.rows, fields: dateSources)
            let dateParser = ImportTemplateDateParser(format: template.dateFormat, sampleValues: dateSamples)
            parsed.reserveCapacity(snapshot.rows.count)

            for (index, row) in snapshot.rows.enumerated() {
                let rowNumber = index + snapshot.rowOffset
                let before = diagnostics.count
                func value(_ field: ImportTemplateField) -> String? {
                    guard let source = mappingFields[field], let raw = row[source] else { return nil }
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed.isEmpty ? nil : trimmed
                }

                guard let name = value(.name) else {
                    skipped += 1
                    appendDiagnostic(&diagnostics, ImportTemplateDiagnostic(
                        severity: .warning,
                        code: .skippedRow,
                        title: String(localized: "This row has no place name and will be skipped."),
                        field: ImportTemplateField.name.title,
                        expected: mappingFields[.name],
                        actual: String(localized: "Empty"),
                        row: rowNumber
                    ))
                    if rawSamples.count < sampleLimit {
                        rawSamples.append(ImportTemplateSampleRow(
                            rowNumber: rowNumber,
                            values: previewValues(row, mappingFields: mappingFields),
                            importable: false,
                            issueCount: diagnostics.count - before
                        ))
                    }
                    continue
                }

                let latitude = number(value(.latitude), field: .latitude, row: rowNumber,
                                      diagnostics: &diagnostics)
                let longitude = number(value(.longitude), field: .longitude, row: rowNumber,
                                       diagnostics: &diagnostics)
                let startDate = date(value(.startDate), format: template.dateFormat, parser: dateParser,
                                     field: .startDate, row: rowNumber, diagnostics: &diagnostics)
                let endDate = date(value(.endDate), format: template.dateFormat, parser: dateParser,
                                   field: .endDate, row: rowNumber, diagnostics: &diagnostics)
                let status = normalizedStatus(value(.status), fallback: template.defaultStatus,
                                              row: rowNumber, diagnostics: &diagnostics)
                let kind = normalizedKind(value(.kind), fallback: template.defaultKind,
                                          row: rowNumber, diagnostics: &diagnostics)
                parsed.append(BackupService.MarkDTO(
                    row: status,
                    kind: kind,
                    name: name,
                    subtitle: value(.subtitle),
                    countryISO2: value(.countryISO2),
                    regionCode: value(.regionCode),
                    continentCode: value(.continentCode),
                    latitude: latitude,
                    longitude: longitude,
                    startDate: startDate,
                    endDate: endDate,
                    note: value(.note)
                ))
                if rawSamples.count < sampleLimit {
                    rawSamples.append(ImportTemplateSampleRow(
                        rowNumber: rowNumber,
                        values: previewValues(row, mappingFields: mappingFields),
                        importable: true,
                        issueCount: diagnostics.count - before
                    ))
                }
            }

            if parsed.isEmpty {
                diagnostics.append(ImportTemplateDiagnostic(
                    severity: .error,
                    code: .emptySource,
                    title: String(localized: "No importable place rows were found."),
                    field: ImportTemplateField.name.title,
                    expected: String(localized: "At least one non-empty place name"),
                    actual: String(localized: "No matching rows")
                ))
            }
            let resolution = template.fileType == .gpx
                ? GPXPlaceParser.resolve(parsed, status: template.defaultStatus)
                : BackupService.resolveImportedLocations(parsed)
            Log.imports.info("Template dry run: \(snapshot.rows.count) row(s), \(resolution.marks.count) importable, \(skipped) skipped, \(diagnostics.count) diagnostic(s)")
            return ImportTemplateDryRun(
                template: template,
                sourceFields: snapshot.fields,
                marks: resolution.marks,
                diagnostics: diagnostics,
                samples: rawSamples,
                totalRows: snapshot.rows.count,
                skippedRows: skipped,
                resolvedCoordinates: resolution.resolvedCoordinates,
                unresolvedCoordinates: resolution.unresolvedCoordinates
            )
        }
    }

    nonisolated static func inferTemplate(
        url: URL, fileType: ImportTemplateFileType, suggestedName: String? = nil
    ) throws -> ImportTemplate {
        try Log.measure("import.template.infer") {
            var probe = ImportTemplate.standard(fileType)
            probe.id = UUID()
            probe.name = suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
                ?? String(localized: "Imported \(fileType.title) template")

            if fileType == .csv {
                let data = try readData(url)
                probe.delimiter = inferredDelimiter(data)
            } else if fileType == .json {
                let data = try readData(url)
                probe.jsonRootPath = try inferredJSONRoot(data)
            }

            let snapshot = try sourceSnapshot(url: url, template: probe)
            let fields = snapshot.fields
            var used = Set<String>()
            var mappings: [ImportTemplateMapping] = []
            for target in ImportTemplateField.allCases {
                guard let source = bestSourceField(for: target, fields: fields, used: used) else { continue }
                used.insert(source)
                mappings.append(ImportTemplateMapping(target: target, sourceField: source))
            }
            if !mappings.contains(where: { $0.target == .name }), let first = fields.first {
                mappings.insert(ImportTemplateMapping(target: .name, sourceField: first), at: 0)
            }
            probe.mappings = mappings
            let dateSources = mappings
                .filter { $0.target == .startDate || $0.target == .endDate }
                .map(\.sourceField)
            let dateSamples = sampleValues(from: snapshot.rows, fields: dateSources)
            probe.dateFormat = ImportTemplateDateParser.inferredFormat(for: dateSamples) ?? ""
            probe.updatedAt = .now
            if !probe.dateFormat.isEmpty {
                Log.imports.debug("Detected import date/time format: \(probe.dateFormat, privacy: .public)")
            }
            Log.imports.info("Inferred \(fileType.rawValue, privacy: .public) template with \(mappings.count) mapping(s)")
            return probe
        }
    }

    // MARK: Source parsing

    private nonisolated static func sourceSnapshot(url: URL, template: ImportTemplate) throws -> SourceSnapshot {
        switch template.fileType {
        case .csv:
            let data = try readData(url)
            let delimiter = template.delimiter.first ?? ","
            return try tableSnapshot(csvRows(data, delimiter: delimiter), headerRow: template.headerRow)
        case .json:
            return try jsonSnapshot(readData(url), rootPath: template.jsonRootPath)
        case .excel:
            #if canImport(ZIPFoundation)
            return try tableSnapshot(xlsxRows(url), headerRow: template.headerRow)
            #else
            throw ImportTemplateEngineError.unsupportedFormat
            #endif
        case .gpx:
            return SourceSnapshot(fields: ImportTemplateField.allCases.map(\.rawValue),
                                  rows: try GPXPlaceParser.rows(readData(url)), rowOffset: 1)
        case .html:
            return try tableSnapshot(htmlRows(readData(url)), headerRow: template.headerRow)
        }
    }

    private nonisolated static func readData(_ url: URL) throws -> Data {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        if let size = values?.fileSize, size > maximumFileBytes { throw ImportTemplateEngineError.fileTooLarge }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            throw ImportTemplateEngineError.unreadableFile
        }
        guard data.count <= maximumFileBytes else { throw ImportTemplateEngineError.fileTooLarge }
        return data
    }

    private nonisolated static func tableSnapshot(_ grid: [[String]], headerRow: Int) throws -> SourceSnapshot {
        guard headerRow >= 1, grid.indices.contains(headerRow - 1) else {
            throw ImportTemplateEngineError.noTable
        }
        let rawHeaders = grid[headerRow - 1]
        let bases = rawHeaders.enumerated().map { index, raw in
            raw.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
                ?? String(localized: "Column \(index + 1)")
        }
        // Reserve literal column names before assigning suffixes to duplicate columns.
        var reserved = Set(bases)
        var nextSuffix: [String: Int] = [:]
        let headers = bases.map { base -> String in
            guard var suffix = nextSuffix[base] else {
                nextSuffix[base] = 2
                return base
            }
            while !reserved.insert("\(base) (\(suffix))").inserted { suffix += 1 }
            nextSuffix[base] = suffix + 1
            return "\(base) (\(suffix))"
        }
        guard !headers.isEmpty else { throw ImportTemplateEngineError.noTable }
        let rows = grid.dropFirst(headerRow).filter { row in
            row.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }.map { row in
            Dictionary(uniqueKeysWithValues: headers.enumerated().map { index, header in
                (header, index < row.count ? row[index] : "")
            })
        }
        return SourceSnapshot(fields: headers, rows: rows, rowOffset: headerRow + 1)
    }

    private nonisolated static func csvRows(_ data: Data, delimiter: Character) -> [[String]] {
        guard var text = String(data: data, encoding: .utf8) else { return [] }
        if text.first == "\u{feff}" { text.removeFirst() }
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character == "\"" {
                let next = text.index(after: index)
                if quoted, next < text.endIndex, text[next] == "\"" {
                    field.append("\"")
                    index = next
                } else {
                    quoted.toggle()
                }
            } else if character == delimiter, !quoted {
                row.append(field)
                field = ""
            } else if character.isNewline, !quoted {
                row.append(field)
                if !row.allSatisfy({ $0.isEmpty }) { rows.append(row) }
                row = []
                field = ""
            } else {
                field.append(character)
            }
            index = text.index(after: index)
        }
        row.append(field)
        if !row.allSatisfy({ $0.isEmpty }) { rows.append(row) }
        return rows
    }

    private nonisolated static func inferredDelimiter(_ data: Data) -> String {
        guard let line = String(data: data, encoding: .utf8)?.split(whereSeparator: \.isNewline).first else {
            return ","
        }
        let candidates: [Character] = [",", ";", "\t", "|"]
        return String(candidates.max { a, b in line.count { $0 == a } < line.count { $0 == b } } ?? ",")
    }

    private nonisolated static func jsonSnapshot(_ data: Data, rootPath: String) throws -> SourceSnapshot {
        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            throw ImportTemplateEngineError.invalidJSON
        }
        guard let selected = jsonValue(root, path: rootPath) else {
            return SourceSnapshot(fields: [], rows: [], rowOffset: 1)
        }
        let objects: [[String: Any]]
        if let array = selected as? [[String: Any]] {
            objects = array
        } else if let object = selected as? [String: Any] {
            objects = [object]
        } else {
            throw ImportTemplateEngineError.invalidJSON
        }
        var fieldSet = Set<String>()
        var rows: [[String: String]] = []
        rows.reserveCapacity(objects.count)
        for object in objects {
            var flattened: [String: String] = [:]
            flattenJSON(object, prefix: "", depth: 0, output: &flattened)
            fieldSet.formUnion(flattened.keys)
            rows.append(flattened)
        }
        return SourceSnapshot(fields: fieldSet.sorted(), rows: rows, rowOffset: 1)
    }

    private nonisolated static func inferredJSONRoot(_ data: Data) throws -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            throw ImportTemplateEngineError.invalidJSON
        }
        if root is [[String: Any]] { return "" }
        guard let dictionary = root as? [String: Any] else { throw ImportTemplateEngineError.invalidJSON }
        var candidates: [(path: String, count: Int)] = []
        func inspect(_ value: Any, path: String, depth: Int) {
            guard depth <= 2 else { return }
            if let array = value as? [[String: Any]] {
                candidates.append((path, array.count))
            } else if let object = value as? [String: Any] {
                for (key, child) in object {
                    inspect(child, path: path.isEmpty ? key : "\(path).\(key)", depth: depth + 1)
                }
            }
        }
        inspect(dictionary, path: "", depth: 0)
        return candidates.max { $0.count < $1.count }?.path ?? ""
    }

    private nonisolated static func jsonValue(_ root: Any, path: String) -> Any? {
        guard !path.isEmpty else { return root }
        var current: Any? = root
        var token = ""
        var index = path.startIndex
        func applyKey(_ key: String, to value: Any?) -> Any? {
            guard let dictionary = value as? [String: Any] else { return nil }
            return dictionary[key]
        }
        while index < path.endIndex {
            let character = path[index]
            if character == "." {
                if !token.isEmpty { current = applyKey(token, to: current) }
                token = ""
            } else if character == "[" {
                current = applyKey(token, to: current)
                token = ""
                let close = path[index...].firstIndex(of: "]")
                guard let close,
                      let arrayIndex = Int(path[path.index(after: index)..<close]),
                      let array = current as? [Any], array.indices.contains(arrayIndex) else { return nil }
                current = array[arrayIndex]
                index = close
            } else {
                token.append(character)
            }
            index = path.index(after: index)
        }
        if !token.isEmpty { current = applyKey(token, to: current) }
        return current
    }

    private nonisolated static func flattenJSON(
        _ value: Any, prefix: String, depth: Int, output: inout [String: String]
    ) {
        guard depth <= 5 else { return }
        if let object = value as? [String: Any] {
            for (key, child) in object {
                flattenJSON(child, prefix: prefix.isEmpty ? key : "\(prefix).\(key)",
                            depth: depth + 1, output: &output)
            }
        } else if let array = value as? [Any] {
            for (index, child) in array.prefix(5).enumerated() {
                flattenJSON(child, prefix: "\(prefix)[\(index)]", depth: depth + 1, output: &output)
            }
        } else if !(value is NSNull), !prefix.isEmpty {
            if let number = value as? NSNumber {
                output[prefix] = number.stringValue
            } else {
                output[prefix] = String(describing: value)
            }
        }
    }

    /// Airbnb includes a booking-sessions table before the actual reservations. Generic
    /// templates continue to read only the first table.
    nonisolated static func htmlRows(_ data: Data, requiring headers: Set<String> = []) throws -> [[String]] {
        guard let html = String(data: data, encoding: .utf8) else {
            throw ImportTemplateEngineError.unreadableFile
        }
        let tablePattern = #"(?is)<table\b[^>]*>(.*?)</table>"#
        let rowPattern = #"(?is)<tr\b[^>]*>(.*?)</tr>"#
        let cellPattern = #"(?is)<t[hd]\b[^>]*>(.*?)</t[hd]>"#
        guard let regex = try? NSRegularExpression(pattern: tablePattern) else { throw ImportTemplateEngineError.noTable }
        var range = NSRange(html.startIndex..., in: html)
        while let match = regex.firstMatch(in: html, range: range),
              let body = Range(match.range(at: 1), in: html) {
            let rows = allCaptures(rowPattern, in: String(html[body])).map { row in
                allCaptures(cellPattern, in: row).map(cleanHTMLCell)
            }.filter { !$0.isEmpty }
            if let first = rows.first, headers.isSubset(of: first.map { $0.lowercased() }) { return rows }
            if headers.isEmpty { break }
            range = NSRange(location: NSMaxRange(match.range), length: NSMaxRange(range) - NSMaxRange(match.range))
        }
        throw ImportTemplateEngineError.noTable
    }

    private nonisolated static func allCaptures(_ pattern: String, in value: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: value, range: NSRange(value.startIndex..., in: value)).compactMap { match in
            guard match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: value) else { return nil }
            return String(value[range])
        }
    }

    private nonisolated static func cleanHTMLCell(_ value: String) -> String {
        let withoutTags = value.replacingOccurrences(of: #"(?is)<[^>]+>"#, with: " ", options: .regularExpression)
        return withoutTags
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Row conversion

    private nonisolated static func number(
        _ value: String?, field: ImportTemplateField, row: Int,
        diagnostics: inout [ImportTemplateDiagnostic]
    ) -> Double? {
        guard let value else { return nil }
        let normalized = value.replacingOccurrences(of: ",", with: ".")
        guard let number = Double(normalized) else {
            appendDiagnostic(&diagnostics, ImportTemplateDiagnostic(
                severity: .warning, code: .typeMismatch,
                title: String(localized: "A coordinate is not a number and will be ignored."),
                field: field.title, expected: String(localized: "Decimal number"), actual: value, row: row
            ))
            return nil
        }
        let valid = field == .latitude ? (-90...90).contains(number) : (-180...180).contains(number)
        guard valid else {
            appendDiagnostic(&diagnostics, ImportTemplateDiagnostic(
                severity: .warning, code: .invalidValue,
                title: String(localized: "A coordinate is outside its valid range and will be ignored."),
                field: field.title,
                expected: field == .latitude ? "-90...90" : "-180...180",
                actual: value, row: row
            ))
            return nil
        }
        return number
    }

    private nonisolated static func date(
        _ value: String?, format: String, parser: ImportTemplateDateParser,
        field: ImportTemplateField, row: Int,
        diagnostics: inout [ImportTemplateDiagnostic]
    ) -> Date? {
        guard let value else { return nil }
        if let parsed = parser.parse(value) { return parsed }
        appendDiagnostic(&diagnostics, ImportTemplateDiagnostic(
            severity: .warning, code: .typeMismatch,
            title: String(localized: "A date does not match the template and will be ignored."),
            field: field.title,
            expected: format.isEmpty ? String(localized: "A supported date") : format,
            actual: value, row: row
        ))
        return nil
    }

    private nonisolated static func normalizedStatus(
        _ value: String?, fallback: String, row: Int,
        diagnostics: inout [ImportTemplateDiagnostic]
    ) -> String {
        let candidate = (value ?? fallback).lowercased()
        guard TravelStatus(rawValue: candidate) != nil else {
            appendDiagnostic(&diagnostics, ImportTemplateDiagnostic(
                severity: .warning, code: .invalidValue,
                title: String(localized: "An unknown travel status was replaced by the template default."),
                field: ImportTemplateField.status.title,
                expected: "visited, lived, next", actual: candidate, row: row
            ))
            return fallback
        }
        return candidate
    }

    private nonisolated static func normalizedKind(
        _ value: String?, fallback: String, row: Int,
        diagnostics: inout [ImportTemplateDiagnostic]
    ) -> String {
        let candidate = (value ?? fallback).lowercased()
        guard PlaceKind(rawValue: candidate) != nil else {
            appendDiagnostic(&diagnostics, ImportTemplateDiagnostic(
                severity: .warning, code: .invalidValue,
                title: String(localized: "An unknown place type was replaced by the template default."),
                field: ImportTemplateField.kind.title,
                expected: "country, region, city, airport, custom", actual: candidate, row: row
            ))
            return fallback
        }
        return candidate
    }

    private nonisolated static func appendDiagnostic(
        _ output: inout [ImportTemplateDiagnostic], _ diagnostic: ImportTemplateDiagnostic
    ) {
        if output.count < maximumDiagnostics { output.append(diagnostic) }
    }

    private nonisolated static func previewValues(
        _ row: [String: String], mappingFields: [ImportTemplateField: String]
    ) -> [String: String] {
        Dictionary(uniqueKeysWithValues: ImportTemplateField.allCases.compactMap { field in
            guard let source = mappingFields[field], let value = row[source], !value.isEmpty else { return nil }
            return (field.rawValue, value)
        })
    }

    // MARK: Inference

    private nonisolated static func bestSourceField(
        for target: ImportTemplateField, fields: [String], used: Set<String>
    ) -> String? {
        let aliases: [ImportTemplateField: [String]] = [
            .name: ["name", "city", "cityname", "place", "placename", "location", "town", "destination"],
            .countryISO2: ["countryiso2", "countrycode", "iso2", "country", "nation"],
            .regionCode: ["regioncode", "statecode", "region", "state", "province"],
            .continentCode: ["continentcode", "continent"],
            .latitude: ["latitude", "lat"],
            .longitude: ["longitude", "lon", "lng", "long"],
            .startDate: ["startdate", "arrival", "arrivaldate", "arrived", "from", "checkin"],
            .endDate: ["enddate", "departure", "departuredate", "departed", "to", "checkout"],
            .status: ["status", "lens", "travelstatus"],
            .kind: ["kind", "type", "placetype"],
            .subtitle: ["subtitle", "address", "description"],
            .note: ["note", "notes", "comment", "comments"]
        ]
        let wanted = aliases[target] ?? [normalize(target.rawValue)]
        return fields.filter { !used.contains($0) }.min { lhs, rhs in
            score(lhs, aliases: wanted) < score(rhs, aliases: wanted)
        }.flatMap { score($0, aliases: wanted) < 100 ? $0 : nil }
    }

    private nonisolated static func score(_ field: String, aliases: [String]) -> Int {
        let components = field.split(separator: ".").map(String.init)
        let leaf = normalize(components.last ?? field)
        let whole = normalize(field)
        if let index = aliases.firstIndex(of: leaf) { return index }
        if let index = aliases.firstIndex(of: whole) { return index + 10 }
        if let index = aliases.firstIndex(where: { leaf.contains($0) || $0.contains(leaf) }) { return index + 30 }
        return 100
    }

    private nonisolated static func sampleValues(
        from rows: [[String: String]], fields: [String], limit: Int = 200
    ) -> [String] {
        guard !fields.isEmpty else { return [] }
        var output: [String] = []
        output.reserveCapacity(min(limit, rows.count * fields.count))
        for row in rows {
            for field in fields {
                guard let value = row[field]?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !value.isEmpty else { continue }
                output.append(value)
                if output.count == limit { return output }
            }
        }
        return output
    }

    private nonisolated static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
            .lowercased()
    }
}

/// Date formatters are expensive to construct. A dry run owns one parser and reuses it for every
/// row, keeping large spreadsheet previews off the multi-second formatter-allocation path.
nonisolated private final class ImportTemplateDateParser {
    private struct Candidate {
        var format: String
        var expression: NSRegularExpression
        var formatter: DateFormatter

        func parse(_ value: String) -> Date? {
            let range = NSRange(value.startIndex..<value.endIndex, in: value)
            guard expression.firstMatch(in: value, range: range)?.range == range else { return nil }
            return formatter.date(from: value)
        }
    }

    private let custom: DateFormatter?
    private let iso: ISO8601DateFormatter
    private let fractionalISO: ISO8601DateFormatter
    private let automatic: [Candidate]
    private let inferred: Candidate?
    private let calendar: Calendar
    private let excelEpoch: Date?
    private var parsedDates: [String: Date] = [:]

    init(format: String, sampleValues: [String] = []) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        self.calendar = calendar
        self.excelEpoch = calendar.date(from: DateComponents(year: 1899, month: 12, day: 30))
        self.iso = ISO8601DateFormatter()
        let fractionalISO = ISO8601DateFormatter()
        fractionalISO.formatOptions.insert(.withFractionalSeconds)
        self.fractionalISO = fractionalISO

        if format.isEmpty {
            self.custom = nil
            let values = sampleValues.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if let inferred = Self.inferredCandidate(for: values, calendar: calendar) {
                self.automatic = [inferred]
                self.inferred = inferred
            } else {
                self.automatic = Self.makeAutomaticCandidates(calendar: calendar)
                self.inferred = nil
            }
        } else {
            self.custom = Self.formatter(format: format, calendar: calendar)
            self.automatic = []
            self.inferred = nil
        }
    }

    func parse(_ value: String) -> Date? {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cached = parsedDates[value] { return cached }
        let result = parseUncached(value)
        // Dates commonly repeat across rows and arrival/departure fields. Keep this cache local
        // to one preview and bounded so large files with unique timestamps cannot grow it.
        if let result, parsedDates.count < 256 { parsedDates[value] = result }
        return result
    }

    private func parseUncached(_ value: String) -> Date? {
        if let custom { return custom.date(from: value) }
        if let date = inferred?.parse(value) { return date }
        if let date = fractionalISO.date(from: value) ?? iso.date(from: value) { return date }
        for candidate in automatic where candidate.format != inferred?.format {
            if let date = candidate.parse(value) { return date }
        }
        if let date = unixTimestamp(value) { return date }
        guard let serial = Double(value), serial >= 1, serial < 2_958_466, let excelEpoch else {
            return nil
        }
        let days = Int(serial.rounded(.down))
        return calendar.date(byAdding: .day, value: days, to: excelEpoch)?
            .addingTimeInterval((serial - Double(days)) * 86_400)
    }

    static func inferredFormat(for values: [String]) -> String? {
        let values = values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !values.isEmpty else { return nil }

        // Mapsake's own exports and the most common travel spreadsheets use ISO date-only
        // values. Validate that shape directly so generating a template does not pay the cost of
        // regular-expression compilation and DateFormatter construction for every source.
        if values.allSatisfy(isValidISODateOnly) {
            return "yyyy-MM-dd"
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return inferredCandidate(for: values, calendar: calendar)?.format
    }

    private static func isValidISODateOnly(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45 else { return false }
        for index in [0, 1, 2, 3, 5, 6, 8, 9] where !(48...57).contains(bytes[index]) {
            return false
        }

        let year = Int(bytes[0] - 48) * 1_000 + Int(bytes[1] - 48) * 100
            + Int(bytes[2] - 48) * 10 + Int(bytes[3] - 48)
        let month = Int(bytes[5] - 48) * 10 + Int(bytes[6] - 48)
        let day = Int(bytes[8] - 48) * 10 + Int(bytes[9] - 48)
        guard year > 0, (1...12).contains(month) else { return false }

        let leapYear = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
        let daysInMonth = [31, leapYear ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return (1...daysInMonth[month - 1]).contains(day)
    }

    private func unixTimestamp(_ value: String) -> Date? {
        let divisor: Double
        if value.range(of: #"^-?\d{9,10}(?:\.\d+)?$"#, options: .regularExpression) != nil {
            divisor = 1
        } else if value.range(of: #"^-?\d{13}$"#, options: .regularExpression) != nil {
            divisor = 1_000
        } else if value.range(of: #"^-?\d{16}$"#, options: .regularExpression) != nil {
            divisor = 1_000_000
        } else if value.range(of: #"^-?\d{19}$"#, options: .regularExpression) != nil {
            divisor = 1_000_000_000
        } else {
            return nil
        }
        guard let raw = Double(value) else { return nil }
        let date = Date(timeIntervalSince1970: raw / divisor)
        let year = calendar.component(.year, from: date)
        return (1970...3000).contains(year) ? date : nil
    }

    private static func makeAutomaticCandidates(calendar: Calendar) -> [Candidate] {
        automaticDefinitions().compactMap { definition in
            candidate(definition, calendar: calendar)
        }
    }

    /// Template inference normally needs one formatter, not every supported formatter. Filter by
    /// the cheap shape expression first and construct a DateFormatter only for a plausible match.
    private static func inferredCandidate(for values: [String], calendar: Calendar) -> Candidate? {
        guard !values.isEmpty else { return nil }
        for definition in automaticDefinitions() {
            guard let expression = try? NSRegularExpression(pattern: "^(?:\(definition.pattern))$") else {
                continue
            }
            let matchesShape = values.allSatisfy { value in
                let range = NSRange(value.startIndex..<value.endIndex, in: value)
                return expression.firstMatch(in: value, range: range)?.range == range
            }
            guard matchesShape else { continue }
            let candidate = Candidate(
                format: definition.format,
                expression: expression,
                formatter: formatter(format: definition.format, calendar: calendar)
            )
            if values.allSatisfy({ candidate.parse($0) != nil }) { return candidate }
        }
        return nil
    }

    private static func candidate(
        _ definition: (format: String, pattern: String), calendar: Calendar
    ) -> Candidate? {
        guard let expression = try? NSRegularExpression(pattern: "^(?:\(definition.pattern))$") else {
            return nil
        }
        return Candidate(
            format: definition.format,
            expression: expression,
            formatter: formatter(format: definition.format, calendar: calendar)
        )
    }

    private static func automaticDefinitions() -> [(format: String, pattern: String)] {
        let monthFirst = localeUsesMonthFirst
        let monthFirstSlash = [
            definition("MM/dd/yyyy", #"\d{2}/\d{2}/\d{4}"#),
            definition("M/d/yyyy", #"\d{1,2}/\d{1,2}/\d{4}"#),
            definition("MM/dd/yyyy h:mm a", #"\d{2}/\d{2}/\d{4} \d{1,2}:\d{2} [APap][Mm]"#),
            definition("M/d/yyyy h:mm:ss a", #"\d{1,2}/\d{1,2}/\d{4} \d{1,2}:\d{2}:\d{2} [APap][Mm]"#)
        ]
        let dayFirstSlash = [
            definition("dd/MM/yyyy", #"\d{2}/\d{2}/\d{4}"#),
            definition("d/M/yyyy", #"\d{1,2}/\d{1,2}/\d{4}"#),
            definition("dd/MM/yyyy HH:mm:ss", #"\d{2}/\d{2}/\d{4} \d{2}:\d{2}:\d{2}"#),
            definition("d/M/yyyy H:mm", #"\d{1,2}/\d{1,2}/\d{4} \d{1,2}:\d{2}"#)
        ]
        let slash = monthFirst ? monthFirstSlash + dayFirstSlash : dayFirstSlash + monthFirstSlash
        let definitions = [
            definition("yyyy-MM-dd", #"\d{4}-\d{2}-\d{2}"#),
            definition("yyyy/MM/dd", #"\d{4}/\d{2}/\d{2}"#),
            definition("yyyy.MM.dd", #"\d{4}\.\d{2}\.\d{2}"#),
            definition("yyyyMMdd", #"\d{8}"#),
            definition("yyyy-MM", #"\d{4}-\d{2}"#),
            definition("yyyyMM", #"\d{6}"#),
            definition("yyyy-MM-dd'T'HH:mm:ssXXXXX", #"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:Z|[+-]\d{2}:?\d{2})"#),
            definition("yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX", #"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{1,9}(?:Z|[+-]\d{2}:?\d{2})"#),
            definition("yyyy-MM-dd'T'HH:mm:ss", #"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}"#),
            definition("yyyy-MM-dd'T'HH:mm:ss.SSS", #"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{1,9}"#),
            definition("yyyy-MM-dd HH:mm:ss", #"\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}"#),
            definition("yyyy-MM-dd HH:mm:ss.SSS", #"\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{1,9}"#),
            definition("yyyy-MM-dd HH:mm:ssXXXXX", #"\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}(?:Z|[+-]\d{2}:?\d{2})"#),
            definition("yyyy/MM/dd HH:mm:ss", #"\d{4}/\d{2}/\d{2} \d{2}:\d{2}:\d{2}"#),
            definition("yyyy/MM/dd HH:mm", #"\d{4}/\d{2}/\d{2} \d{2}:\d{2}"#),
            definition("yyyyMMddHHmmss", #"\d{14}"#),
            definition("EEE, dd MMM yyyy HH:mm:ss zzz", #"[A-Za-z]{3}, \d{2} [A-Za-z]{3} \d{4} \d{2}:\d{2}:\d{2} [A-Za-z]{2,5}"#),
            definition("EEE, d MMM yyyy HH:mm:ss Z", #"[A-Za-z]{3}, \d{1,2} [A-Za-z]{3} \d{4} \d{2}:\d{2}:\d{2} [+-]\d{4}"#),
            definition("MMM d, yyyy", #"[A-Za-z]{3} \d{1,2}, \d{4}"#),
            definition("MMMM d, yyyy", #"[A-Za-z]+ \d{1,2}, \d{4}"#),
            definition("d MMM yyyy", #"\d{1,2} [A-Za-z]{3} \d{4}"#),
            definition("dd-MMM-yyyy", #"\d{2}-[A-Za-z]{3}-\d{4}"#),
            definition("MMM d, yyyy h:mm a", #"[A-Za-z]{3} \d{1,2}, \d{4} \d{1,2}:\d{2} [APap][Mm]"#),
            definition("d MMM yyyy HH:mm:ss", #"\d{1,2} [A-Za-z]{3} \d{4} \d{2}:\d{2}:\d{2}"#),
            definition("dd.MM.yyyy", #"\d{2}\.\d{2}\.\d{4}"#),
            definition("d.M.yyyy", #"\d{1,2}\.\d{1,2}\.\d{4}"#),
            definition("dd.MM.yyyy HH:mm:ss", #"\d{2}\.\d{2}\.\d{4} \d{2}:\d{2}:\d{2}"#),
            definition("MM-dd-yyyy", #"\d{2}-\d{2}-\d{4}"#),
            definition("dd-MM-yyyy", #"\d{2}-\d{2}-\d{4}"#),
            definition("HH:mm:ss", #"\d{2}:\d{2}:\d{2}"#),
            definition("HH:mm", #"\d{2}:\d{2}"#),
            definition("h:mm:ss a", #"\d{1,2}:\d{2}:\d{2} [APap][Mm]"#),
            definition("h:mm a", #"\d{1,2}:\d{2} [APap][Mm]"#)
        ] + slash

        return definitions
    }

    private static func formatter(format: String, calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = .current
        formatter.defaultDate = calendar.date(from: DateComponents(year: 2000, month: 1, day: 1))
        formatter.dateFormat = format
        formatter.isLenient = false
        return formatter
    }

    private static func definition(_ format: String, _ pattern: String) -> (String, String) {
        (format, pattern)
    }

    private static let localeUsesMonthFirst: Bool = {
        guard let format = DateFormatter.dateFormat(fromTemplate: "MdY", options: 0, locale: .current),
              let month = format.firstIndex(of: "M"), let day = format.firstIndex(of: "d") else {
            return true
        }
        return month < day
    }()
}

enum ImportRemoteFileLoader {
    /// Resolve a user-entered address. Explicit HTTP/HTTPS is preserved. With no scheme Mapsake
    /// tries HTTPS first, then HTTP so ordinary domains, LAN hosts, and internal names all work.
    nonisolated static func candidateURLs(_ value: String) throws -> [URL] {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ImportTemplateEngineError.invalidURL }

        if let separator = trimmed.range(of: "://") {
            let scheme = trimmed[..<separator.lowerBound].lowercased()
            guard !scheme.isEmpty else { throw ImportTemplateEngineError.invalidURL }
            guard scheme == "http" || scheme == "https" else {
                throw ImportTemplateEngineError.unsupportedURLScheme
            }
            guard let url = usableURL(trimmed) else { throw ImportTemplateEngineError.invalidURL }
            return [url]
        }
        guard let https = usableURL("https://\(trimmed)"),
              let http = usableURL("http://\(trimmed)") else {
            throw ImportTemplateEngineError.invalidURL
        }
        return [https, http]
    }

    nonisolated static func fetch(
        _ value: String, fileType: ImportTemplateFileType? = nil
    ) async throws -> URL {
        let candidates = try candidateURLs(value)
        var lastError: Error = ImportTemplateEngineError.unreadableFile
        for (index, url) in candidates.enumerated() {
            do {
                return try await fetch(url, fileType: fileType)
            } catch {
                lastError = error
                guard index + 1 < candidates.count else { break }
                Log.imports.info("HTTPS import attempt failed; trying HTTP for the scheme-free address")
            }
        }
        throw lastError
    }

    private nonisolated static func usableURL(_ value: String) -> URL? {
        guard let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              !host.contains(where: { $0.isWhitespace }),
              let url = components.url else { return nil }
        return url
    }

    private nonisolated static func fetch(
        _ url: URL, fileType: ImportTemplateFileType?
    ) async throws -> URL {

        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw ImportTemplateEngineError.unreadableFile }
        guard (200...299).contains(http.statusCode) else { throw ImportTemplateEngineError.serverStatus(http.statusCode) }
        guard let finalScheme = response.url?.scheme?.lowercased(),
              finalScheme == "http" || finalScheme == "https" else {
            throw ImportTemplateEngineError.unsupportedURLScheme
        }
        if http.expectedContentLength > Int64(ImportTemplateEngine.maximumFileBytes) {
            throw ImportTemplateEngineError.fileTooLarge
        }
        var data = Data()
        let capacity = http.expectedContentLength > 0 ? Int(http.expectedContentLength) : 64_000
        data.reserveCapacity(min(capacity, ImportTemplateEngine.maximumFileBytes))
        for try await byte in bytes {
            data.append(byte)
            if data.count > ImportTemplateEngine.maximumFileBytes { throw ImportTemplateEngineError.fileTooLarge }
        }
        guard !data.isEmpty else { throw ImportTemplateEngineError.emptyDownload }
        let rawSuggested = response.suggestedFilename?.nonEmpty ?? url.lastPathComponent.nonEmpty ?? "remote-import"
        let suggested = URL(fileURLWithPath: rawSuggested).lastPathComponent
        let fileName: String
        if !URL(fileURLWithPath: suggested).pathExtension.isEmpty {
            fileName = suggested
        } else {
            let ext = fileType?.fileExtensions.first
                ?? inferredExtension(mimeType: response.mimeType, data: data)
            fileName = ext.map { "\(suggested).\($0)" } ?? suggested
        }
        let destination = TemporaryFileStore.makeURL(fileName: fileName)
        try data.write(to: destination, options: .atomic)
        Log.imports.info("Downloaded remote import file: \(data.count) byte(s), name=\(fileName, privacy: .public)")
        return destination
    }

    private nonisolated static func inferredExtension(mimeType: String?, data: Data) -> String? {
        switch mimeType?.lowercased() {
        case "application/json", "text/json": return "json"
        case "text/csv", "application/csv": return "csv"
        case "text/html", "application/xhtml+xml": return "html"
        case "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet": return "xlsx"
        default: break
        }
        if data.starts(with: [0x50, 0x4b, 0x03, 0x04]) { return "xlsx" }
        let prefix = String(decoding: data.prefix(512), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if prefix.hasPrefix("{") || prefix.hasPrefix("[") { return "json" }
        if prefix.hasPrefix("<!doctype html") || prefix.hasPrefix("<html") || prefix.contains("<table") {
            return "html"
        }
        return "csv"
    }
}

private extension String {
    nonisolated var nonEmpty: String? { isEmpty ? nil : self }
}

#if canImport(ZIPFoundation)
import ZIPFoundation

private extension ImportTemplateEngine {
    nonisolated static func xlsxRows(_ url: URL) throws -> [[String]] {
        guard let archive = Archive(url: url, accessMode: .read) else {
            throw ImportTemplateEngineError.unsupportedFormat
        }
        func read(_ name: String) -> Data? {
            guard let entry = archive[name] else { return nil }
            var output = Data()
            _ = try? archive.extract(entry) { output.append($0) }
            return output
        }
        let shared = read("xl/sharedStrings.xml").map(ImportTemplateXLSXParser.sharedStrings) ?? []
        guard let sheet = read("xl/worksheets/sheet1.xml") else {
            throw ImportTemplateEngineError.noTable
        }
        return ImportTemplateXLSXParser.rows(sheet, shared: shared)
    }
}
#endif

nonisolated final class ImportTemplateXLSXParser: NSObject, XMLParserDelegate {
    /// Worksheet numbers are independent of both display order and relationship IDs.
    static func sheetPaths(workbook: Data, relationships: Data) -> [String: String] {
        let sheets = ImportTemplateXLSXParser(mode: .workbook)
        let paths = ImportTemplateXLSXParser(mode: .relationships)
        guard sheets.parse(workbook), paths.parse(relationships) else { return [:] }
        return sheets.links.compactMapValues { paths.links[$0] }
    }

    static func sharedStrings(_ data: Data) -> [String] {
        let parserDelegate = ImportTemplateXLSXParser(mode: .shared)
        return parserDelegate.parse(data) ? parserDelegate.shared : []
    }

    static func rows(_ data: Data, shared: [String], columnLimit: Int = 16_384) -> [[String]] {
        let parserDelegate = ImportTemplateXLSXParser(mode: .sheet)
        parserDelegate.shared = shared
        parserDelegate.columnLimit = columnLimit
        return parserDelegate.parse(data) ? parserDelegate.grid : []
    }

    private func parse(_ data: Data) -> Bool {
        let parser = XMLParser(data: data)
        parser.delegate = self
        // Some Foundation versions return true for a truncated document while setting an error.
        return parser.parse() && parser.parserError == nil
    }

    private enum Mode { case workbook, relationships, shared, sheet }
    private let mode: Mode
    private init(mode: Mode) { self.mode = mode }

    private var links: [String: String] = [:]
    private var shared: [String] = []
    private var grid: [[String]] = []
    private var columnLimit = 16_384
    private var inSharedItem = false
    private var sharedText = ""
    private var cells: [(column: Int, value: String)] = []
    private var cellType = ""
    private var cellReference = ""
    private var capturing = false
    private var cellText = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        switch mode {
        case .workbook:
            if elementName == "sheet", let name = attributeDict["name"], let id = attributeDict["r:id"] {
                links[name] = id
            }
        case .relationships:
            if elementName == "Relationship", attributeDict["TargetMode"] != "External",
               let id = attributeDict["Id"], let target = attributeDict["Target"] {
                let path = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
                if path.hasPrefix("xl/worksheets/"), path.hasSuffix(".xml") { links[id] = path }
            }
        case .shared:
            if elementName == "si" { inSharedItem = true; sharedText = "" }
            if elementName == "t" { capturing = true; cellText = "" }
        case .sheet:
            if elementName == "row" { cells = [] }
            if elementName == "c" {
                cellType = attributeDict["t"] ?? ""
                cellReference = attributeDict["r"] ?? ""
                cellText = ""
            }
            if elementName == "v" || elementName == "t" { capturing = true }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capturing { cellText += string }
        if mode == .shared, inSharedItem, capturing { sharedText += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        switch mode {
        case .workbook, .relationships:
            break
        case .shared:
            if elementName == "t" { capturing = false }
            if elementName == "si" { shared.append(sharedText); inSharedItem = false }
        case .sheet:
            if elementName == "v" || elementName == "t" { capturing = false }
            if elementName == "c" {
                let value: String
                if cellType == "s", let index = Int(cellText.trimmingCharacters(in: .whitespacesAndNewlines)),
                   shared.indices.contains(index) {
                    value = shared[index]
                } else {
                    value = cellText
                }
                if let index = column(cellReference) { cells.append((index, value)) }
            }
            if elementName == "row" {
                guard let maxColumn = cells.map(\.column).max() else { grid.append([]); return }
                var row = Array(repeating: "", count: maxColumn + 1)
                for cell in cells { row[cell.column] = cell.value }
                grid.append(row)
            }
        }
    }

    private func column(_ reference: String) -> Int? {
        var value = 0
        for letter in reference.prefix(while: { $0.isLetter }).uppercased().utf8 {
            guard (65...90).contains(letter) else { return nil }
            value = value * 26 + Int(letter) - 64
            guard value <= columnLimit else { return nil }
        }
        return value > 0 ? value - 1 : nil
    }
}
