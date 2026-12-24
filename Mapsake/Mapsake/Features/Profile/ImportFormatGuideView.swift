//
//  ImportFormatGuideView.swift
//  Mapsake
//
//  A concrete example generated from the selected import template. Unlike the former global
//  guide, this reflects the template's real fields, delimiter, header row, JSON paths, date
//  format, defaults, and source structure.
//

import Foundation
import SwiftUI

struct ImportTemplateExampleDocument {
    let template: ImportTemplate

    var mappings: [ImportTemplateMapping] { template.mappings }
    var headers: [String] { mappings.map(\.sourceField) }

    var tableRows: [[String]] {
        var rows: [[String]] = []
        if template.headerRow > 1 {
            for row in 1..<template.headerRow {
                rows.append([String(localized: "Example metadata row \(row)")]
                    + Array(repeating: "", count: max(0, headers.count - 1)))
            }
        }
        rows.append(headers)
        rows.append(mappings.map { sampleValue(for: $0.target, row: 0) })
        rows.append(mappings.map { sampleValue(for: $0.target, row: 1) })
        return rows
    }

    var text: String {
        switch template.fileType {
        case .csv: csvText
        case .json: jsonText
        case .html: htmlText
        case .gpx: "<?xml version=\"1.0\"?><gpx version=\"1.1\" creator=\"Mapsake\"><wpt lat=\"48.8566\" lon=\"2.3522\"><name>Paris</name></wpt></gpx>"
        case .excel: tableRows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
        }
    }

    private var csvText: String {
        let delimiter = template.delimiter.first ?? ","
        return tableRows.map { row in
            row.map { csvEscaped($0, delimiter: delimiter) }.joined(separator: String(delimiter))
        }.joined(separator: "\n")
    }

    private var jsonText: String {
        let records: [Any] = (0..<2).map { row in
            var record: Any = [String: Any]()
            for mapping in mappings {
                record = Self.inserting(
                    sampleValue(for: mapping.target, row: row),
                    into: record,
                    path: Self.pathComponents(mapping.sourceField)
                )
            }
            return record
        }
        let root: Any
        if template.jsonRootPath.isEmpty {
            root = records
        } else {
            root = Self.inserting(
                records,
                into: [String: Any](),
                path: Self.pathComponents(template.jsonRootPath)
            )
        }
        guard JSONSerialization.isValidJSONObject(root),
              let data = try? JSONSerialization.data(
                withJSONObject: root,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
              ) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    private var htmlText: String {
        var lines = ["<table>"]
        if template.headerRow > 1 {
            for row in 1..<template.headerRow {
                lines.append("  <tr><td>\(htmlEscaped(String(localized: "Example metadata row \(row)")))</td></tr>")
            }
        }
        lines.append("  <tr>" + headers.map { "<th>\(htmlEscaped($0))</th>" }.joined() + "</tr>")
        for row in 0..<2 {
            let cells = mappings.map { "<td>\(htmlEscaped(sampleValue(for: $0.target, row: row)))</td>" }
            lines.append("  <tr>" + cells.joined() + "</tr>")
        }
        lines.append("</table>")
        return lines.joined(separator: "\n")
    }

    private func sampleValue(for field: ImportTemplateField, row: Int) -> String {
        switch field {
        case .name: row == 0 ? "Salzburg" : "Ljubljana"
        case .countryISO2: row == 0 ? "AT" : "SI"
        case .regionCode: row == 0 ? "AT-5" : "SI-061"
        case .continentCode: "EU"
        case .latitude: row == 0 ? "47.8095" : "46.0569"
        case .longitude: row == 0 ? "13.0550" : "14.5058"
        case .startDate: sampleDate(day: row == 0 ? 1 : 16)
        case .endDate: sampleDate(day: row == 0 ? 15 : 18)
        case .status: template.defaultStatus
        case .kind: template.defaultKind
        case .subtitle: row == 0 ? "Salzburg, Austria" : "Ljubljana, Slovenia"
        case .note: row == 0 ? "Summer trip" : "Old town"
        }
    }

    private func sampleDate(day: Int) -> String {
        let format = template.dateFormat.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !format.isEmpty else { return String(format: "1983-07-%02d", day) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let date = calendar.date(from: DateComponents(year: 1983, month: 7, day: day)) else {
            return String(format: "1983-07-%02d", day)
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    private func csvEscaped(_ value: String, delimiter: Character) -> String {
        guard value.contains(delimiter) || value.contains("\"") || value.contains(where: \.isNewline) else {
            return value
        }
        return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    private func htmlEscaped(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private enum PathComponent {
        case key(String)
        case index(Int)
    }

    private static func pathComponents(_ path: String) -> [PathComponent] {
        var components: [PathComponent] = []
        var key = ""
        var index = path.startIndex
        func appendKey() {
            if !key.isEmpty { components.append(.key(key)); key = "" }
        }
        while index < path.endIndex {
            let character = path[index]
            if character == "." {
                appendKey()
            } else if character == "[", let close = path[index...].firstIndex(of: "]") {
                appendKey()
                if let value = Int(path[path.index(after: index)..<close]) {
                    components.append(.index(value))
                }
                index = close
            } else {
                key.append(character)
            }
            index = path.index(after: index)
        }
        appendKey()
        return components
    }

    private static func inserting(_ value: Any, into existing: Any, path: [PathComponent]) -> Any {
        guard let first = path.first else { return value }
        let remainder = Array(path.dropFirst())
        switch first {
        case .key(let key):
            var dictionary = existing as? [String: Any] ?? [:]
            dictionary[key] = inserting(value, into: dictionary[key] ?? [String: Any](), path: remainder)
            return dictionary
        case .index(let index):
            var array = existing as? [Any] ?? []
            while array.count <= index { array.append(NSNull()) }
            array[index] = inserting(value, into: array[index], path: remainder)
            return array
        }
    }
}

struct ImportFormatGuideView: View {
    let template: ImportTemplate

    private var example: ImportTemplateExampleDocument { ImportTemplateExampleDocument(template: template) }

    var body: some View {
        List {
            Section {
                LabeledContent("Template", value: template.name)
                LabeledContent("File type", value: template.fileType.title)
                if template.fileType != .json {
                    LabeledContent("Header row", value: String(template.headerRow))
                }
                if template.fileType == .csv {
                    LabeledContent("Delimiter", value: template.delimiter)
                }
                if template.fileType == .json {
                    LabeledContent(
                        "Records path",
                        value: template.jsonRootPath.isEmpty ? String(localized: "Root array") : template.jsonRootPath
                    )
                }
                LabeledContent(
                    "Date format",
                    value: template.dateFormat.isEmpty ? String(localized: "Automatic") : template.dateFormat
                )
            } header: {
                Text("Selected template")
            } footer: {
                Text("This example updates automatically whenever you edit this template.")
            }

            Section {
                if template.fileType == .excel {
                    spreadsheet
                } else {
                    ScrollView([.horizontal, .vertical]) {
                        Text(verbatim: example.text)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: true, vertical: true)
                            .padding(12)
                            .accessibilityIdentifier("templateExample.content")
                    }
                    .frame(maxHeight: 340)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                }
            } header: {
                Text("Generated \(template.fileType.title) example")
            } footer: {
                Text("The source field names and sample structure exactly follow the selected template.")
            }

            Section("Expected fields") {
                ForEach(template.mappings) { mapping in
                    LabeledContent {
                        Text(mapping.sourceField).font(.caption.monospaced())
                    } label: {
                        Text(mapping.target.title)
                    }
                }
            }

            Section {
                LabeledContent("Default status", value: template.defaultStatus.capitalized)
                LabeledContent("Default place type", value: template.defaultKind.capitalized)
            } header: {
                Text("Missing optional values")
            } footer: {
                Text("Place name is required. Country or coordinates are recommended for reliable map matching. Fields not mapped by this template are ignored.")
            }
        }
        .navigationTitle("File format example")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("templateExample.\(template.fileType.rawValue)")
    }

    private var spreadsheet: some View {
        ScrollView([.horizontal, .vertical]) {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                ForEach(Array(example.tableRows.enumerated()), id: \.offset) { rowIndex, row in
                    GridRow {
                        Text(String(rowIndex + 1))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                        ForEach(Array(row.enumerated()), id: \.offset) { _, value in
                            Text(verbatim: value)
                                .font(.system(.caption, design: .monospaced,
                                              weight: rowIndex == template.headerRow - 1 ? .bold : .regular))
                                .fixedSize()
                        }
                    }
                    if rowIndex == template.headerRow - 1 {
                        Divider().gridCellUnsizedAxes(.horizontal)
                    }
                }
            }
            .padding(12)
        }
        .frame(maxHeight: 340)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
    }
}

#Preview {
    NavigationStack { ImportFormatGuideView(template: .standard(.csv)) }
}
