//
//  WidgetShared.swift
//  MapsakeWidgetsExtension
//
//  Reads the snapshot the app writes into the shared App Group container. The app
//  computes everything (counts honor the user's count settings; colors honor any
//  customization; state/province fills honor the user's states scope); the widget just
//  renders it. Keep this in sync with the app's WidgetExport (Services/WidgetExport.swift).
//

import Foundation
import SwiftUI
import WidgetKit

let appGroupID = "group.org.example.Mapsake"

struct WStat: Codable { var count: Int; var total: Int; var percent: Int }

struct WidgetSnapshot: Codable {
    /// "visited" / "lived" / "next" -> RRGGBBAA hex.
    var colors: [String: String]
    /// "visited" / "lived" / "next" -> ISO2 codes to fill on the map.
    var fillISO: [String: [String]]
    /// "visited" / "lived" / "next" -> ISO2 codes that carry state/province detail. Retained for
    /// old snapshot compatibility; current widgets preserve the full country fill beneath outlines.
    var statedISO: [String: [String]]?
    /// "visited" / "lived" / "next" -> region codes ("US.CA") to fill in that status's color.
    var stateISO: [String: [String]]?
    /// lens ("visited"/"lived"/"next"/"combined"/"visitedLived"/"livedNext") -> region -> stat.
    var stats: [String: [String: WStat]]
    /// Achievements summary for the Achievements widget.
    var achievements: AchievementsSummary?
    var maplight: WidgetMaplight?
    /// Bounded Visited/Lived city projection for the Travel World Clock widget. Optional so a
    /// widget shown during an app update can still decode the previous app build's snapshot.
    var clockCities: [WidgetClockCity]?
    /// Countries on the user's Next list plus bounded, offline travel essentials.
    var nextDestinations: [WidgetNextDestination]?
    var widgetCustomization: WidgetCustomizationPreferences?

    static let empty = WidgetSnapshot(
        colors: [:], fillISO: [:], statedISO: nil, stateISO: nil, stats: [:],
        achievements: nil, maplight: nil, clockCities: nil, nextDestinations: nil,
        widgetCustomization: nil)
}

enum WidgetPresentationLayout: String, Codable {
    case balanced
    case visual
    case details
}

struct WidgetStylePreference: Codable {
    var backgroundTop: String
    var backgroundBottom: String
    var unvisitedLand: String
    var accent: String
    var text: String
    var layout: WidgetPresentationLayout
    var showsRegionalDetail: Bool
    var showsProgressBadge: Bool
    var showsTimeControls: Bool

    init(backgroundTop: String, backgroundBottom: String,
         unvisitedLand: String = "687386FF", accent: String, text: String,
         layout: WidgetPresentationLayout, showsRegionalDetail: Bool = false,
         showsProgressBadge: Bool = true, showsTimeControls: Bool = true) {
        self.backgroundTop = backgroundTop
        self.backgroundBottom = backgroundBottom
        self.unvisitedLand = unvisitedLand
        self.accent = accent
        self.text = text
        self.layout = layout
        self.showsRegionalDetail = showsRegionalDetail
        self.showsProgressBadge = showsProgressBadge
        self.showsTimeControls = showsTimeControls
    }

    private enum CodingKeys: String, CodingKey {
        case backgroundTop, backgroundBottom, unvisitedLand, accent, text, layout
        case showsRegionalDetail, showsProgressBadge, showsTimeControls
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        backgroundTop = try values.decode(String.self, forKey: .backgroundTop)
        backgroundBottom = try values.decode(String.self, forKey: .backgroundBottom)
        unvisitedLand = try values.decodeIfPresent(String.self, forKey: .unvisitedLand)
            ?? "687386FF"
        accent = try values.decode(String.self, forKey: .accent)
        text = try values.decode(String.self, forKey: .text)
        layout = try values.decode(WidgetPresentationLayout.self, forKey: .layout)
        showsRegionalDetail = try values.decodeIfPresent(
            Bool.self, forKey: .showsRegionalDetail) ?? false
        showsProgressBadge = try values.decodeIfPresent(
            Bool.self, forKey: .showsProgressBadge) ?? true
        showsTimeControls = try values.decodeIfPresent(
            Bool.self, forKey: .showsTimeControls) ?? true
    }

    static let mapStats = WidgetStylePreference(
        backgroundTop: "080A10FF", backgroundBottom: "171B25FF",
        accent: "F59E33FF", text: "FFFFFFFF", layout: .balanced)
    static let travelClock = WidgetStylePreference(
        backgroundTop: "4E6FA6FF", backgroundBottom: "131D38FF",
        accent: "FFD479FF", text: "FFFFFFFF", layout: .balanced)
    static let achievements = WidgetStylePreference(
        backgroundTop: "17121FFF", backgroundBottom: "08070CFF",
        accent: "F59E33FF", text: "FFFFFFFF", layout: .balanced)
    static let travelStats = WidgetStylePreference(
        backgroundTop: "10131AFF", backgroundBottom: "050609FF",
        accent: "F59E33FF", text: "FFFFFFFF", layout: .balanced)
    static let nextDestination = WidgetStylePreference(
        backgroundTop: "163A31FF", backgroundBottom: "071A19FF",
        accent: "65D6A6FF", text: "FFFFFFFF", layout: .balanced)
}

struct WidgetCustomizationPreferences: Codable {
    var mapStats: WidgetStylePreference
    var travelClock: WidgetStylePreference
    var achievements: WidgetStylePreference
    var travelStats: WidgetStylePreference
    var nextDestination: WidgetStylePreference
    var travelClockPlaceIDs: [String]
    var travelClockPlaceOrder: WidgetClockPlaceOrder

    private enum CodingKeys: String, CodingKey {
        case mapStats, travelClock, achievements, travelStats, nextDestination
        case travelClockPlaceIDs, travelClockPlaceOrder
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        mapStats = try values.decodeIfPresent(
            WidgetStylePreference.self, forKey: .mapStats) ?? .mapStats
        travelClock = try values.decodeIfPresent(
            WidgetStylePreference.self, forKey: .travelClock) ?? .travelClock
        achievements = try values.decodeIfPresent(
            WidgetStylePreference.self, forKey: .achievements) ?? .achievements
        travelStats = try values.decodeIfPresent(
            WidgetStylePreference.self, forKey: .travelStats) ?? .travelStats
        nextDestination = try values.decodeIfPresent(
            WidgetStylePreference.self, forKey: .nextDestination) ?? .nextDestination
        travelClockPlaceIDs = try values.decodeIfPresent(
            [String].self, forKey: .travelClockPlaceIDs) ?? []
        travelClockPlaceOrder = try values.decodeIfPresent(
            WidgetClockPlaceOrder.self, forKey: .travelClockPlaceOrder) ?? .westToEast
    }
}

enum WidgetClockPlaceOrder: String, Codable {
    case westToEast
    case chosen
}

struct WidgetNextDestination: Codable, Equatable, Identifiable {
    var id: String
    var countryISO2: String
    var countryName: String
    var startDate: Date?
    var endDate: Date?
    var population: Int?
    var areaSquareKilometers: Double?
    var capital: String?
    var capitalTimeZoneIdentifier: String?
    var capitalAirportCode: String?
    var capitalAirportName: String?
    var currency: String?
    var languages: String?
    var callingCode: String?
    var internetDomain: String?
    var drivingSide: String?
    var emergencyNumbers: String?
    var electricity: String?
    var plugTypes: String?
}

struct WidgetClockCity: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var abbreviation: String
    var countryISO2: String
    var timeZoneIdentifier: String
    var latitude: Double
    var longitude: Double
}

struct WidgetMaplight: Codable {
    var radiusKilometers: Int
    var landSquareKilometers: Double
    var landPercent: Double
    var countries: Int
    var origins: Int
    var cells: [String]
}

/// Compact achievements info for the widget (the app computes it; the widget renders).
struct AchievementsSummary: Codable {
    var unlocked: Int
    var total: Int
    /// Most-recently-unlocked, newest first: SF Symbol name + title.
    var recent: [Recent]
    struct Recent: Codable { var icon: String; var title: String }
}

enum WidgetStore {
    static func load() -> WidgetSnapshot {
        guard let data = UserDefaults(suiteName: appGroupID)?.data(forKey: "snapshot"),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else {
            return .empty
        }
        return snapshot
    }
}

extension Color {
    init(widgetHex hex: String) {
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

// MARK: Home Screen appearance

extension View {
    /// Keeps the widget's content in the view and puts only its gradient in the container
    /// background. Clear and Tinted Home Screens (accented rendering) and StandBy remove the
    /// container background, so content placed inside it vanished.
    /// Pair with `.contentMarginsDisabled()` so full-color layouts stay edge to edge.
    func mapsakeWidgetBackground(_ style: WidgetStylePreference) -> some View {
        containerBackground(for: .widget) {
            WidgetGradient(style: style)
        }
    }

    /// A chip or panel behind text. Accented rendering draws every non-accent pixel in one tint and
    /// keeps only opacity, so a dark chip would become a same-color block behind its own text.
    func widgetChip<S: Shape>(_ color: Color, in shape: S) -> some View {
        modifier(WidgetChipBackground(color: color, shape: shape))
    }
}

/// The user's widget gradient. Inner panels that repeat it disappear in accented rendering, where
/// it could only render as a solid tinted block over the content.
struct WidgetGradient: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    let style: WidgetStylePreference

    var body: some View {
        if renderingMode == .accented {
            Color.clear
        } else {
            LinearGradient(
                colors: [Color(widgetHex: style.backgroundTop), Color(widgetHex: style.backgroundBottom)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

private struct WidgetChipBackground<S: Shape>: ViewModifier {
    @Environment(\.widgetRenderingMode) private var renderingMode
    let color: Color
    let shape: S

    func body(content: Content) -> some View {
        let accentedColor = color == .clear ? Color.clear : Color.white.opacity(0.12)
        content.background(renderingMode == .accented ? accentedColor : color, in: shape)
    }
}
