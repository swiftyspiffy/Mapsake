import Foundation
import OSLog

/// GPX is input evidence only. The normal offline resolver and reviewed import own all writes.
nonisolated enum GPXPlaceParser {
    static let maximumPoints = GPXParser.maximumPoints

    static func rows(_ data: Data) throws -> [[String: String]] {
        try Log.measure("import.gpx") { try parse(data) }
    }

    private static func parse(_ data: Data) throws -> [[String: String]] {
        let emptyRow = Dictionary(uniqueKeysWithValues: ImportTemplateField.allCases.map { ($0.rawValue, "") })
        let unnamed = String(localized: "GPX location")
        return try GPXParser.parse(data).points.map { point in
            var row = emptyRow
            row["latitude"] = String(point.latitude); row["longitude"] = String(point.longitude)
            row["name"] = point.name.isEmpty ? unnamed : point.name
            row["note"] = point.note
            row["startDate"] = point.time ?? ""; row["endDate"] = point.time ?? ""
            return row
        }
    }

    /// A GPX track usually has no place names. Reuse the established coordinate resolver,
    /// including its general border/enclave rules, rather than relying on a waypoint's label.
    /// This is an explicit reviewed file import, so photo-derived import exclusions do not hide
    /// a place the user is deliberately adding to Visited or Next.
    static func resolve(_ input: [BackupService.MarkDTO], status: String) -> BackupService.LocationResolution {
        let points = input.compactMap { row -> InferredPlace? in
            guard let latitude = row.latitude, let longitude = row.longitude else { return nil }
            return InferredPlace(name: "", subtitle: "", kind: .city, countryISO2: nil,
                lat: latitude, lon: longitude, geoKey: ImportModel.geoKey(latitude, longitude),
                photoCount: 0, firstDate: row.startDate, lastDate: row.endDate,
                days: presenceDays(from: row.startDate, to: row.endDate))
        }
        let locales = ImportEngine.resolve(points, memo: ImportEngine.ResolveMemo(), respectExclusions: false)
        let marks = locales.map { place -> BackupService.MarkDTO in
            var row = BackupService.MarkDTO(row: status, kind: place.kind.rawValue, name: place.name,
                subtitle: nil, countryISO2: place.countryISO2, regionCode: place.regionCode,
                continentCode: place.continentCode, latitude: place.lat, longitude: place.lon,
                startDate: place.firstDate, endDate: place.lastDate, note: nil)
            row.gazetteerID = place.gazetteerID
            row.presenceDays = place.days.isEmpty ? nil : place.days.sorted()
            return row
        }
        Log.imports.info("GPX resolved: \(points.count, privacy: .public) points, \(marks.count, privacy: .public) canonical places")
        return BackupService.LocationResolution(marks: marks,
            resolvedCoordinates: marks.isEmpty ? 0 : points.count,
            unresolvedCoordinates: marks.isEmpty ? points.count : 0)
    }

    typealias Failure = GPXParser.Failure
}
