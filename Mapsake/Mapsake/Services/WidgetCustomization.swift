//
//  WidgetCustomization.swift
//  Mapsake
//
//  Local presentation preferences for Mapsake widgets. These settings never contain or mutate
//  travel records. WidgetExport copies the bounded preferences beside its read-only snapshot.
//

import Foundation

enum WidgetPresentationLayout: String, CaseIterable, Codable, Identifiable, Sendable {
    case balanced
    case visual
    case details

    var id: String { rawValue }
    var title: String {
        switch self {
        case .balanced: String(localized: "Balanced")
        case .visual: String(localized: "Visual")
        case .details: String(localized: "Details")
        }
    }
}

struct WidgetStylePreference: Codable, Equatable, Sendable {
    var backgroundTop: String
    var backgroundBottom: String
    var unvisitedLand: String
    var accent: String
    var text: String
    var layout: WidgetPresentationLayout
    /// Compact maps are clearer without admin-1 outlines. Kept in the shared style so Map and
    /// Stats can offer the aesthetic as an explicit, reversible preference.
    var showsRegionalDetail: Bool
    /// Travel World Clock can hide its percentage/country capsule when the map is the priority.
    /// Other widget families ignore this additive presentation preference.
    var showsProgressBadge: Bool
    /// Interactive local-time buttons are useful context, but remain an additive, reversible
    /// aesthetic choice for people who prefer the original map-forward clock layout.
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

    /// Adding a presentation-only field must not reset colors or layouts saved by older builds.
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

struct WidgetCustomizationPreferences: Codable, Equatable, Sendable {
    var mapStats: WidgetStylePreference
    var travelClock: WidgetStylePreference
    var achievements: WidgetStylePreference
    var travelStats: WidgetStylePreference
    var nextDestination: WidgetStylePreference
    /// Stable IDs from the bounded clock projection. Empty preserves rotating automatic choices.
    var travelClockPlaceIDs: [String]
    /// Defaults to a map-reading order. Chosen order remains available as a reversible aesthetic.
    var travelClockPlaceOrder: WidgetClockPlaceOrder

    static let `default` = WidgetCustomizationPreferences(
        mapStats: .mapStats,
        travelClock: .travelClock,
        achievements: .achievements,
        travelStats: .travelStats,
        nextDestination: .nextDestination,
        travelClockPlaceIDs: [],
        travelClockPlaceOrder: .westToEast)

    private enum CodingKeys: String, CodingKey {
        case mapStats, travelClock, achievements, travelStats, nextDestination
        case travelClockPlaceIDs, travelClockPlaceOrder
    }

    init(
        mapStats: WidgetStylePreference,
        travelClock: WidgetStylePreference,
        achievements: WidgetStylePreference,
        travelStats: WidgetStylePreference,
        nextDestination: WidgetStylePreference,
        travelClockPlaceIDs: [String],
        travelClockPlaceOrder: WidgetClockPlaceOrder = .westToEast
    ) {
        self.mapStats = mapStats
        self.travelClock = travelClock
        self.achievements = achievements
        self.travelStats = travelStats
        self.nextDestination = nextDestination
        self.travelClockPlaceIDs = travelClockPlaceIDs
        self.travelClockPlaceOrder = travelClockPlaceOrder
    }

    /// Additive decoding keeps preferences saved by 1.11.2 and earlier valid. A new widget family
    /// receives its default style without resetting any colors the user already customized.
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

    /// Preserve order, discard duplicates, and allow any number of choices. Widgets display three
    /// at a time and rotate additional choices rather than silently throwing them away.
    mutating func normalize() {
        var seen = Set<String>()
        travelClockPlaceIDs = travelClockPlaceIDs.filter {
            !$0.isEmpty && seen.insert($0).inserted
        }
    }
}

enum WidgetCustomizationStore {
    static let defaultsKey = "widget.customization.v1"

    static func load(defaults: UserDefaults = .standard) -> WidgetCustomizationPreferences {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(
                WidgetCustomizationPreferences.self, from: data)
        else { return .default }
        var normalized = decoded
        normalized.normalize()
        return normalized
    }

    static func save(
        _ preferences: WidgetCustomizationPreferences,
        defaults: UserDefaults = .standard
    ) {
        var normalized = preferences
        normalized.normalize()
        guard let data = try? JSONEncoder().encode(normalized) else { return }
        defaults.set(data, forKey: defaultsKey)
    }
}
