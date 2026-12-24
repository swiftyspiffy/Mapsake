//
//  AppIntent.swift
//  MapsakeWidgetsExtension
//
//  Widget configuration: which Region (world or a continent) and which Lens
//  (visited / lived / next / combinations) the Map & Stats widget shows.
//

import WidgetKit
import AppIntents

enum WidgetRegion: String, AppEnum {
    case world, africa, asia, europe, northAmerica, oceania, southAmerica

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Region" }
    static var caseDisplayRepresentations: [WidgetRegion: DisplayRepresentation] {
        [.world: "World", .africa: "Africa", .asia: "Asia", .europe: "Europe",
         .northAmerica: "North America", .oceania: "Oceania", .southAmerica: "South America"]
    }

    var continentCode: String? {
        switch self {
        case .world: nil
        case .africa: "AF"
        case .asia: "AS"
        case .europe: "EU"
        case .northAmerica: "NA"
        case .oceania: "OC"
        case .southAmerica: "SA"
        }
    }
    /// Full continent name matching the geojson's `continent` field, for map filtering.
    /// nil for World (draw every country).
    var continentName: String? {
        switch self {
        case .world: nil
        case .africa: "Africa"
        case .asia: "Asia"
        case .europe: "Europe"
        case .northAmerica: "North America"
        case .oceania: "Oceania"
        case .southAmerica: "South America"
        }
    }
    /// Key into the snapshot's per-region stats.
    var statsKey: String { continentCode ?? "World" }
    var label: String { self == .world ? "World" : (continentCode ?? "World") }

    /// Map crop (minLon, minLat, maxLon, maxLat).
    var bbox: (Double, Double, Double, Double) {
        switch self {
        case .world: (-180, -58, 180, 84)
        case .africa: (-20, -36, 52, 38)
        case .asia: (25, -11, 150, 78)
        case .europe: (-26, 34, 45, 72)
        case .northAmerica: (-168, 7, -52, 75)
        case .oceania: (110, -48, 180, 0)
        case .southAmerica: (-82, -56, -34, 13)
        }
    }
}

/// Which lens the widget shows. Raw values are stable (persisted in the widget config); the two
/// combinations are additive. `combined` overlays all three. (Renamed from "Variant".)
enum WidgetLens: String, AppEnum {
    case visited, lived, next, combined, visitedLived, livedNext, maplight

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Lens" }
    static var caseDisplayRepresentations: [WidgetLens: DisplayRepresentation] {
        [.visited: "Visited", .lived: "Lived", .next: "Next", .combined: "Combined",
         .visitedLived: "Visited + Lived", .livedNext: "Lived + Next",
         .maplight: "Maplight"]
    }

    /// The statuses this lens overlays, in draw order (later ones win overlaps), matching the
    /// app's lived > visited > next precedence.
    var statuses: [String] {
        switch self {
        case .visited: ["visited"]
        case .lived: ["lived"]
        case .next: ["next"]
        case .combined: ["next", "visited", "lived"]
        case .visitedLived: ["visited", "lived"]
        case .livedNext: ["next", "lived"]
        case .maplight: []
        }
    }

    /// The accent color key for headline numbers.
    var accentKey: String {
        switch self {
        case .next, .livedNext: "next"
        case .lived: "lived"
        case .maplight: "maplight"
        default: "visited"
        }
    }
}

struct ConfigurationAppIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Map and Stats" }
    static var description: IntentDescription { "Shows where you have been on a map." }

    @Parameter(title: "Region", default: .world)
    var region: WidgetRegion

    // Property name kept as `variant` so existing configured widgets don't reset; shown as "Lens".
    @Parameter(title: "Lens", default: .visited)
    var variant: WidgetLens
}
