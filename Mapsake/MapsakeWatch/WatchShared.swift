//
//  WatchShared.swift
//  MapsakeWatch
//
//  The snapshot the phone sends over WatchConnectivity, persisted to the watch's
//  App Group so the complication can read it too. Keep the Codable shape identical
//  to the phone's WatchSync.Snapshot.
//

import SwiftUI

let watchAppGroupID = "group.org.example.Mapsake"

struct WatchClockCity: Codable, Identifiable {
    var id: String
    var name: String
    var abbreviation: String
    var countryISO2: String
    var timeZoneIdentifier: String
}

struct WatchNextDestination: Codable, Identifiable {
    var id: String
    var countryISO2: String
    var countryName: String
    var startDate: Date?
    var endDate: Date?
    var capital: String?
    var capitalTimeZoneIdentifier: String?
    var currency: String?
    var languages: String?
    var drivingSide: String?
    var emergencyNumbers: String?
    var electricity: String?
    var plugTypes: String?
}

struct WatchTripSummary: Codable, Identifiable {
    var id: String
    var title: String
    var startDate: Date
    var endDate: Date
    var stopNames: [String]
    var countryISO2: [String]
    var photoCount: Int
}

struct WatchPlannedDay: Codable, Identifiable {
    var id: String
    var title: String
    var year: Int?
    var month: Int?
    var day: Int?
    var stops: [String]
    var date: Date? {
        guard let year, let month, let day else { return nil }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .autoupdatingCurrent
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
    }
}
struct WatchPlannedTrip: Codable, Identifiable {
    var id: String
    var title: String
    var days: [WatchPlannedDay]
}

struct WatchFeaturedPlace: Codable, Identifiable {
    var id: String
    var name: String
    var countryISO2: String?
    var status: String
    var startDate: Date?
    var endDate: Date?
}

struct WatchAchievement: Codable, Identifiable {
    var icon: String
    var title: String
    var id: String { "\(icon)|\(title)" }
}

struct WatchSnapshot: Codable {
    var visitedCount: Int
    var worldPercent: Int
    var continents: Int
    var livedCount: Int
    var nextCount: Int
    var visitedISO: [String]
    var livedISO: [String]?
    var nextISO: [String]?
    var visitedHex: String
    var livedHex: String
    var nextHex: String
    var maplightLandPercent: Double?
    var maplightSquareKilometers: Double?
    var maplightCountries: Int?
    var maplightOrigins: Int?
    var maplightCells: [String]?
    var clockCities: [WatchClockCity]?
    var nextDestinations: [WatchNextDestination]?
    var recentTrips: [WatchTripSummary]?
    var plannedTrips: [WatchPlannedTrip]? = nil
    var featuredPlaces: [WatchFeaturedPlace]?
    var achievements: [WatchAchievement]?

    static let empty = WatchSnapshot(
        visitedCount: 0, worldPercent: 0, continents: 0, livedCount: 0, nextCount: 0,
        visitedISO: [], livedISO: nil, nextISO: nil,
        visitedHex: "F59E33FF", livedHex: "34C759FF", nextHex: "3B82F6FF",
        maplightLandPercent: nil, maplightSquareKilometers: nil, maplightCountries: nil,
        maplightOrigins: nil, maplightCells: nil, clockCities: nil, nextDestinations: nil,
        recentTrips: nil, featuredPlaces: nil, achievements: nil)
}

enum WatchStore {
    static func load() -> WatchSnapshot {
        guard let data = UserDefaults(suiteName: watchAppGroupID)?.data(forKey: "watchSnapshot"),
              let s = try? JSONDecoder().decode(WatchSnapshot.self, from: data) else { return .empty }
        return s
    }
    static func save(_ data: Data) {
        UserDefaults(suiteName: watchAppGroupID)?.set(data, forKey: "watchSnapshot")
    }
}

extension Color {
    /// Parse an RRGGBBAA hex string (as the phone serializes lens colors).
    init(hexRGBA hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0xF59E33FF
        self = Color(.sRGB,
                     red: Double((v >> 24) & 0xff) / 255,
                     green: Double((v >> 16) & 0xff) / 255,
                     blue: Double((v >> 8) & 0xff) / 255,
                     opacity: Double(v & 0xff) / 255)
    }
}
