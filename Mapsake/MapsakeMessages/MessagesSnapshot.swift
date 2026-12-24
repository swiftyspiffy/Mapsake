//
//  MessagesSnapshot.swift
//  MapsakeMessages
//
//  Reads the same App-Group snapshot the app writes for the widgets (Services/WidgetExport.swift),
//  so the iMessage extension can render the user's travel map/stats without the full app. Kept a
//  self-contained copy (the extension is its own bundle) of just the fields it needs.
//

import Foundation
import SwiftUI

let messagesAppGroupID = "group.org.example.Mapsake"

struct MStat: Codable { var count: Int; var total: Int; var percent: Int }

struct MClockCity: Codable, Identifiable {
    var id: String
    var name: String
    var countryISO2: String
    var timeZoneIdentifier: String
}

struct MNextDestination: Codable, Identifiable {
    var id: String
    var countryISO2: String
    var countryName: String
    var startDate: Date?
    var capital: String?
    var capitalTimeZoneIdentifier: String?
    var currency: String?
    var plugTypes: String?
}

struct MTripSummary: Codable, Identifiable {
    var id: String
    var title: String
    var startDate: Date
    var endDate: Date
    var stopNames: [String]
    var countryISO2: [String]
    var photoCount: Int
}

struct MFeaturedPlace: Codable, Identifiable {
    var id: String
    var name: String
    var countryISO2: String?
    var status: String
}

struct MMaplight: Codable {
    var landSquareKilometers: Double
    var landPercent: Double
    var countries: Int
    var origins: Int
}

struct MAchievements: Codable {
    struct Recent: Codable, Identifiable {
        var icon: String
        var title: String
        var id: String { "\(icon)|\(title)" }
    }
    var unlocked: Int
    var total: Int
    var recent: [Recent]
}

/// A subset of the app's widget snapshot. Decoding ignores fields we don't use.
struct MessagesSnapshot: Codable {
    var colors: [String: String]                 // lens -> RRGGBBAA hex
    var fillISO: [String: [String]]              // lens -> [ISO2]
    var stats: [String: [String: MStat]]         // lens -> region -> stat
    var achievements: MAchievements?
    var maplight: MMaplight?
    var clockCities: [MClockCity]?
    var nextDestinations: [MNextDestination]?
    var recentTrips: [MTripSummary]?
    var featuredPlaces: [MFeaturedPlace]?

    static let empty = MessagesSnapshot(
        colors: [:], fillISO: [:], stats: [:], achievements: nil, maplight: nil,
        clockCities: nil, nextDestinations: nil, recentTrips: nil, featuredPlaces: nil)

    /// ISO2 codes for a lens (default visited).
    func countries(_ lens: String = "visited") -> [String] { fillISO[lens] ?? [] }
    /// The world stat for a lens, if present. The app writes this region under the key "World"
    /// (see Services/WidgetExport.swift); reading "world" here returned nil, which dropped the
    /// percent to its 0 fallback even though the count was right.
    func worldStat(_ lens: String = "visited") -> MStat? { stats[lens]?["World"] }
    func color(_ lens: String = "visited") -> Color { Color(msHex: colors[lens] ?? "F59E33FF") }
}

enum MessagesStore {
    static func load() -> MessagesSnapshot {
        guard let data = UserDefaults(suiteName: messagesAppGroupID)?.data(forKey: "snapshot"),
              let snap = try? JSONDecoder().decode(MessagesSnapshot.self, from: data) else {
            return .empty
        }
        return snap
    }
}

/// ISO2 -> flag emoji (regional indicator symbols). Renders correctly on device (tofu in the Simulator).
func flagEmoji(_ iso2: String) -> String {
    let base: UInt32 = 0x1F1E6
    var out = ""
    for u in iso2.uppercased().unicodeScalars where (65...90).contains(u.value) {
        if let scalar = UnicodeScalar(base + (u.value - 65)) { out.unicodeScalars.append(scalar) }
    }
    return out.isEmpty ? "🏳️" : out
}

extension Color {
    init(msHex hex: String) {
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
