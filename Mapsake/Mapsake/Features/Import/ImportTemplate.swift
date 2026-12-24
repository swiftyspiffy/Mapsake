//
//  ImportTemplate.swift
//  Mapsake
//
//  Declarative, user-owned mappings for structured travel files. Templates deliberately avoid
//  scripts or expressions: a source field maps to one Mapsake field, with a few format options
//  and sensible defaults. That keeps imports predictable, inspectable, and entirely on-device.
//

import Foundation
import Observation
import OSLog

enum ImportTemplateFileType: String, Codable, CaseIterable, Identifiable, Sendable {
    case csv
    case json
    case excel
    case html
    case gpx

    var id: String { rawValue }

    var title: String {
        switch self {
        case .csv: String(localized: "CSV")
        case .json: String(localized: "JSON")
        case .excel: String(localized: "Excel")
        case .html: String(localized: "HTML")
        case .gpx: String(localized: "GPX")
        }
    }

    nonisolated var fileExtensions: [String] {
        switch self {
        case .csv: ["csv", "txt"]
        case .json: ["json"]
        case .excel: ["xlsx"]
        case .html: ["html", "htm"]
        case .gpx: ["gpx"]
        }
    }
}

enum ImportTemplateField: String, Codable, CaseIterable, Identifiable, Sendable {
    case name
    case countryISO2
    case regionCode
    case continentCode
    case latitude
    case longitude
    case startDate
    case endDate
    case status
    case kind
    case subtitle
    case note

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: String(localized: "Place name")
        case .countryISO2: String(localized: "Country name or code")
        case .regionCode: String(localized: "Region code")
        case .continentCode: String(localized: "Continent code")
        case .latitude: String(localized: "Latitude")
        case .longitude: String(localized: "Longitude")
        case .startDate: String(localized: "Arrival date")
        case .endDate: String(localized: "Departure date")
        case .status: String(localized: "Travel status")
        case .kind: String(localized: "Place type")
        case .subtitle: String(localized: "Subtitle or address")
        case .note: String(localized: "Note")
        }
    }
}

struct ImportTemplateMapping: Codable, Hashable, Identifiable, Sendable {
    var target: ImportTemplateField
    var sourceField: String

    var id: ImportTemplateField { target }
}

struct ImportTemplate: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var fileType: ImportTemplateFileType
    /// One-based row containing column names for CSV, Excel, and HTML tables.
    var headerRow: Int
    /// CSV delimiter. Only the first Character is used after validation.
    var delimiter: String
    /// Restricted dot/bracket path to the JSON records array. Empty means the root array.
    var jsonRootPath: String
    /// Empty means Mapsake's automatic date parser. Otherwise this is a DateFormatter pattern.
    var dateFormat: String
    var defaultStatus: String
    var defaultKind: String
    var mappings: [ImportTemplateMapping]
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        fileType: ImportTemplateFileType,
        headerRow: Int = 1,
        delimiter: String = ",",
        jsonRootPath: String = "",
        dateFormat: String = "",
        defaultStatus: String = TravelStatus.visited.rawValue,
        defaultKind: String = PlaceKind.city.rawValue,
        mappings: [ImportTemplateMapping],
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.fileType = fileType
        self.headerRow = headerRow
        self.delimiter = delimiter
        self.jsonRootPath = jsonRootPath
        self.dateFormat = dateFormat
        self.defaultStatus = defaultStatus
        self.defaultKind = defaultKind
        self.mappings = mappings
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    static func standard(_ type: ImportTemplateFileType) -> ImportTemplate {
        let mappings = ImportTemplateField.allCases.map {
            ImportTemplateMapping(target: $0, sourceField: $0.rawValue)
        }
        let name: String = switch type {
        case .csv: String(localized: "Standard CSV")
        case .json: String(localized: "Standard JSON")
        case .excel: String(localized: "Standard Excel")
        case .html: String(localized: "Standard HTML table")
        case .gpx: String(localized: "Standard GPX")
        }
        return ImportTemplate(
            name: name,
            fileType: type,
            jsonRootPath: type == .json ? "marks" : "",
            mappings: mappings
        )
    }
}

enum ImportTemplateDiagnosticSeverity: String, Codable, Sendable {
    case error
    case warning
    case information
}

enum ImportTemplateDiagnosticCode: String, Codable, Sendable {
    case invalidTemplate
    case missingExpectedField
    case unexpectedSourceField
    case typeMismatch
    case invalidValue
    case skippedRow
    case emptySource
    case sourceReadFailure
}

struct ImportTemplateDiagnostic: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var severity: ImportTemplateDiagnosticSeverity
    var code: ImportTemplateDiagnosticCode
    var title: String
    var field: String?
    var expected: String?
    var actual: String?
    var row: Int?
}

enum ImportTemplateValidation {
    nonisolated static func diagnostics(for template: ImportTemplate) -> [ImportTemplateDiagnostic] {
        var output: [ImportTemplateDiagnostic] = []
        let trimmedName = template.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty {
            output.append(error(
                String(localized: "Give this template a name."),
                field: String(localized: "Template name"), expected: String(localized: "A non-empty name"), actual: ""
            ))
        }
        if template.headerRow < 1 {
            output.append(error(
                String(localized: "The header row must be 1 or greater."),
                field: String(localized: "Header row"), expected: "1+", actual: String(template.headerRow)
            ))
        }
        if template.fileType == .csv, template.delimiter.count != 1 {
            output.append(error(
                String(localized: "Choose exactly one CSV delimiter character."),
                field: String(localized: "Delimiter"), expected: String(localized: "One character"), actual: template.delimiter
            ))
        }
        if template.fileType == .json,
           !template.jsonRootPath.isEmpty,
           !ImportTemplateJSONPath.isValid(template.jsonRootPath) {
            output.append(error(
                String(localized: "The JSON records path is not valid."),
                field: String(localized: "Records path"), expected: String(localized: "A dot path such as data.trips"), actual: template.jsonRootPath
            ))
        }
        if TravelStatus(rawValue: template.defaultStatus) == nil {
            output.append(error(
                String(localized: "The default travel status is not valid."),
                field: String(localized: "Default status"), expected: "visited, lived, next", actual: template.defaultStatus
            ))
        }
        if PlaceKind(rawValue: template.defaultKind) == nil {
            output.append(error(
                String(localized: "The default place type is not valid."),
                field: String(localized: "Default place type"), expected: "country, region, city, airport, custom", actual: template.defaultKind
            ))
        }

        let trimmedMappings = template.mappings.map {
            ImportTemplateMapping(target: $0.target,
                                  sourceField: $0.sourceField.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let targetCounts = Dictionary(grouping: trimmedMappings, by: \.target)
        for (target, mappings) in targetCounts where mappings.count > 1 {
            output.append(error(
                String(localized: "A Mapsake field can only be mapped once."),
                field: target.title, expected: String(localized: "One source field"), actual: String(mappings.count)
            ))
        }
        for mapping in trimmedMappings where mapping.sourceField.isEmpty {
            output.append(error(
                String(localized: "A mapped source field cannot be empty."),
                field: mapping.target.title, expected: String(localized: "A column name or JSON path"), actual: ""
            ))
        }
        guard let name = trimmedMappings.first(where: { $0.target == .name }), !name.sourceField.isEmpty else {
            output.append(error(
                String(localized: "Map a source field to Place name."),
                field: ImportTemplateField.name.title, expected: String(localized: "A column name or JSON path"), actual: String(localized: "Not mapped")
            ))
            return output
        }
        if template.fileType == .json {
            for mapping in trimmedMappings where !ImportTemplateJSONPath.isValid(mapping.sourceField) {
                output.append(error(
                    String(localized: "A JSON field path is not valid."),
                    field: mapping.target.title, expected: String(localized: "A dot path such as location.city"), actual: mapping.sourceField
                ))
            }
        }
        if !trimmedMappings.contains(where: { $0.target == .countryISO2 })
            && !(trimmedMappings.contains(where: { $0.target == .latitude })
                 && trimmedMappings.contains(where: { $0.target == .longitude })) {
            output.append(ImportTemplateDiagnostic(
                severity: .warning,
                code: .invalidTemplate,
                title: String(localized: "Add a country field or both coordinates for more reliable matching."),
                field: String(localized: "Location"),
                expected: String(localized: "Country, or latitude and longitude"),
                actual: String(localized: "Place name only")
            ))
        }
        return output
    }

    nonisolated static func isValid(_ template: ImportTemplate) -> Bool {
        !diagnostics(for: template).contains { $0.severity == .error }
    }

    private nonisolated static func error(
        _ title: String, field: String? = nil, expected: String? = nil, actual: String? = nil
    ) -> ImportTemplateDiagnostic {
        ImportTemplateDiagnostic(severity: .error, code: .invalidTemplate, title: title,
                                 field: field, expected: expected, actual: actual)
    }
}

/// Shared restricted JSON-path syntax used by validation and the parser. Paths allow dictionary
/// keys separated by dots plus zero-based array indexes, for example `data.trips[0].city`.
enum ImportTemplateJSONPath {
    nonisolated static func isValid(_ path: String) -> Bool {
        guard !path.isEmpty else { return true }
        var expectKey = true
        var index = path.startIndex
        while index < path.endIndex {
            let character = path[index]
            if expectKey {
                guard character.isLetter || character.isNumber || character == "_" || character == "-" else {
                    return false
                }
                while index < path.endIndex {
                    let c = path[index]
                    guard c.isLetter || c.isNumber || c == "_" || c == "-" else { break }
                    index = path.index(after: index)
                }
                expectKey = false
                continue
            }
            if character == "." {
                index = path.index(after: index)
                expectKey = true
            } else if character == "[" {
                index = path.index(after: index)
                let start = index
                while index < path.endIndex, path[index].isNumber { index = path.index(after: index) }
                guard start != index, index < path.endIndex, path[index] == "]" else { return false }
                index = path.index(after: index)
            } else {
                return false
            }
        }
        return !expectKey
    }
}

@Observable
@MainActor
final class ImportTemplateStore {
    static let shared = ImportTemplateStore()

    private(set) var templates: [ImportTemplate] = []
    private let defaults: UserDefaults
    private let storageKey: String
    private let seededKey: String
    private let preferredKey: String

    init(defaults: UserDefaults = .standard, storageKey: String = "import.templates.v1") {
        self.defaults = defaults
        self.storageKey = storageKey
        self.seededKey = storageKey + ".seeded"
        self.preferredKey = storageKey + ".preferred"
        load()
        seedIfNeeded()
    }

    func templates(for type: ImportTemplateFileType) -> [ImportTemplate] {
        templates.filter { $0.fileType == type }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The last template the user chose for this format, falling back to Mapsake's standard
    /// template. Preferences are stored by file type so mixed-source imports can make a useful
    /// suggestion for every row without forcing one global template onto unrelated files.
    func preferredTemplate(for type: ImportTemplateFileType) -> ImportTemplate? {
        let preferred = preferredTemplateIDs[type.rawValue]
            .flatMap(UUID.init(uuidString:))
            .flatMap { id in templates.first { $0.id == id && $0.fileType == type } }
        return preferred ?? standardTemplate(for: type)
    }

    func standardTemplate(for type: ImportTemplateFileType) -> ImportTemplate? {
        let standard = ImportTemplate.standard(type)
        return templates(for: type).first { $0.hasStandardDefinition && $0.name == standard.name }
            ?? templates(for: type).first(where: \.hasStandardDefinition)
            ?? templates(for: type).first
    }

    func rememberPreferredTemplate(_ id: UUID, for type: ImportTemplateFileType) {
        guard templates.contains(where: { $0.id == id && $0.fileType == type }) else { return }
        var values = preferredTemplateIDs
        values[type.rawValue] = id.uuidString
        defaults.set(values, forKey: preferredKey)
        Log.imports.debug("Remembered preferred \(type.rawValue, privacy: .public) import template")
    }

    private var preferredTemplateIDs: [String: String] {
        defaults.dictionary(forKey: preferredKey) as? [String: String] ?? [:]
    }

    @discardableResult
    func upsert(_ value: ImportTemplate) -> [ImportTemplateDiagnostic] {
        let diagnostics = ImportTemplateValidation.diagnostics(for: value)
        guard !diagnostics.contains(where: { $0.severity == .error }) else {
            Log.imports.error("Import template rejected: \(value.name, privacy: .public), \(diagnostics.count) diagnostic(s)")
            return diagnostics
        }
        var template = value
        template.name = template.name.trimmingCharacters(in: .whitespacesAndNewlines)
        template.mappings = template.mappings.map {
            ImportTemplateMapping(target: $0.target,
                                  sourceField: $0.sourceField.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        template.updatedAt = .now
        if let index = templates.firstIndex(where: { $0.id == template.id }) {
            template.createdAt = templates[index].createdAt
            templates[index] = template
            Log.imports.info("Updated import template \(template.name, privacy: .public)")
        } else {
            templates.append(template)
            Log.imports.info("Created import template \(template.name, privacy: .public)")
        }
        persist()
        return diagnostics
    }

    func delete(_ id: UUID) {
        guard let template = templates.first(where: { $0.id == id }) else { return }
        templates.removeAll { $0.id == id }
        var values = preferredTemplateIDs
        if values[template.fileType.rawValue] == id.uuidString {
            values.removeValue(forKey: template.fileType.rawValue)
            defaults.set(values, forKey: preferredKey)
        }
        persist()
        Log.imports.info("Deleted import template \(template.name, privacy: .public)")
    }

    private func load() {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([ImportTemplate].self, from: data) else { return }
        templates = decoded
    }

    private func seedIfNeeded() {
        let missing = ImportTemplateFileType.allCases.filter { type in !templates.contains { $0.fileType == type } }
        guard !missing.isEmpty else { return }
        templates.append(contentsOf: missing.map(ImportTemplate.standard))
        defaults.set(true, forKey: seededKey)
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(templates) else {
            Log.imports.error("Could not encode import templates")
            return
        }
        defaults.set(data, forKey: storageKey)
    }
}

extension ImportTemplate {
    /// Ignores identity, timestamps, and localized display name. A structurally standard template
    /// can use the lossless Mapsake backup parser; an edited or custom mapping must use the
    /// declarative template engine.
    var hasStandardDefinition: Bool {
        let standard = ImportTemplate.standard(fileType)
        return headerRow == standard.headerRow
            && delimiter == standard.delimiter
            && jsonRootPath == standard.jsonRootPath
            && dateFormat == standard.dateFormat
            && defaultStatus == standard.defaultStatus
            && defaultKind == standard.defaultKind
            && mappings == standard.mappings
    }
}
