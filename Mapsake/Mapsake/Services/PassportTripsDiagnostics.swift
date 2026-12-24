//
//  PassportTripsDiagnostics.swift
//  Mapsake
//
//  Explicitly opt-in, structured diagnostics for Passport and Trips. The report is intentionally
//  limited to travel records and trip grouping: no photos, image bytes, trip notes, or credentials.
//

import Foundation
import OSLog

@MainActor
enum PassportTripsDiagnostics {
    private struct Report: Codable {
        let schemaVersion: Int
        let generatedAt: Date
        let insightSource: String
        let summary: Summary
        let marks: [Mark]
        let automaticTrips: [AutomaticTrip]
        let savedTrips: [SavedTripInfo]
    }

    private struct Summary: Codable {
        let marks: Int
        let datedMarks: Int
        let undatedMarks: Int
        let missingCountry: Int
        let missingCoordinates: Int
        let byStatus: [String: Int]
        let byKind: [String: Int]
        let bySource: [String: Int]
        let automaticTrips: Int
        let savedTrips: Int
        let savedTripMissingStops: Int
    }

    private struct Mark: Codable {
        let id: UUID
        let name: String
        let kind: String
        let status: String
        let source: String
        let gazetteerID: String?
        let countryISO2: String?
        let regionCode: String?
        let continentCode: String?
        let latitude: Double?
        let longitude: Double?
        let startDate: Date?
        let endDate: Date?
        let presenceDays: Int
        let dayCountOverride: Int?
        let photoCount: Int
    }

    private struct AutomaticTrip: Codable {
        let startDate: Date
        let endDate: Date
        let stopIDs: [UUID]
        let stopNames: [String]
        let countries: [String]
    }

    private struct SavedTripInfo: Codable {
        let id: UUID
        let startDate: Date?
        let endDate: Date?
        let stopIDs: [UUID]
        let resolvedStopNames: [String]
        let missingStopIDs: [UUID]
        let hasCover: Bool
        let createdAt: Date
        let updatedAt: Date
    }

    static func snapshotJSON(marks: MarkController) -> String {
        Log.measure("diagnostics.passportTrips") {
            let allMarks = marks.marks
            let markIDs = Set(allMarks.map(\.id))
            let marksByID = Dictionary(allMarks.map { ($0.id, $0) }, uniquingKeysWith: {
                current, candidate in candidate.updatedAt > current.updatedAt ? candidate : current
            })
            let automaticTrips = group(allMarks)
            let savedTrips = SavedTripStore.shared.trips

            let report = Report(
                schemaVersion: 1,
                generatedAt: .now,
                insightSource: UserDefaults.standard.string(forKey: "passport.insightSource")
                    ?? PassportInsightSource.both.rawValue,
                summary: Summary(
                    marks: allMarks.count,
                    datedMarks: allMarks.count { $0.startDate != nil },
                    undatedMarks: allMarks.count { $0.startDate == nil },
                    missingCountry: allMarks.count {
                        ($0.countryISO2?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                    },
                    missingCoordinates: allMarks.count { $0.latitude == nil || $0.longitude == nil },
                    byStatus: counts(allMarks.map(\.statusRaw)),
                    byKind: counts(allMarks.map(\.kindRaw)),
                    bySource: counts(allMarks.map(\.sourceRaw)),
                    automaticTrips: automaticTrips.count,
                    savedTrips: savedTrips.count,
                    savedTripMissingStops: savedTrips.reduce(0) { partial, trip in
                        partial + trip.stopIDs.count { !markIDs.contains($0) }
                    }
                ),
                marks: allMarks.map {
                    Mark(id: $0.id, name: $0.name, kind: $0.kindRaw, status: $0.statusRaw,
                         source: $0.sourceRaw, gazetteerID: $0.gazetteerID,
                         countryISO2: $0.countryISO2, regionCode: $0.regionCode,
                         continentCode: $0.continentCode, latitude: $0.latitude,
                         longitude: $0.longitude, startDate: $0.startDate, endDate: $0.endDate,
                         presenceDays: $0.presenceDays.count, dayCountOverride: $0.dayCountOverride,
                         photoCount: $0.photoCount)
                },
                automaticTrips: automaticTrips,
                savedTrips: savedTrips.map { trip in
                    SavedTripInfo(
                        id: trip.id,
                        startDate: trip.startDate,
                        endDate: trip.endDate,
                        stopIDs: trip.stopIDs,
                        resolvedStopNames: trip.stopIDs.compactMap { marksByID[$0]?.name },
                        missingStopIDs: trip.stopIDs.filter { !markIDs.contains($0) },
                        hasCover: trip.coverImageData != nil || trip.coverAssetCloudID != nil,
                        createdAt: trip.createdAt,
                        updatedAt: trip.updatedAt
                    )
                }
            )

            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(report), let json = String(data: data, encoding: .utf8) else {
                Log.data.error("Passport/Trips diagnostics: couldn't encode report")
                return ""
            }
            Log.data.info("Passport/Trips diagnostics: prepared \(allMarks.count) marks, \(automaticTrips.count) automatic trips, and \(savedTrips.count) saved trips")
            return json
        }
    }

    private static func counts(_ values: [String]) -> [String: Int] {
        values.reduce(into: [:]) { $0[$1, default: 0] += 1 }
    }

    /// Mirrors Trips' automatic grouping while remaining independent from its SwiftUI view.
    private static func group(
        _ marks: [PlaceMark], gapDays: Int = TripGroupingEngine.defaultGapDays
    ) -> [AutomaticTrip] {
        TripGroupingEngine.group(marks, gapDays: gapDays).map { group in
            AutomaticTrip(
                startDate: group.start,
                endDate: group.end,
                stopIDs: group.stops.map(\.id),
                stopNames: group.stops.map(\.name),
                countries: group.stops.compactMap(\.countryISO2)
            )
        }
    }
}
