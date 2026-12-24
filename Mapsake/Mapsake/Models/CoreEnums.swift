//
//  CoreEnums.swift
//  Mapsake
//
//  Core domain enums shared across the app. These are intentionally lightweight
//  and Codable so they survive export/import and SwiftData persistence.
//

import SwiftUI

/// The three enduring lenses the whole product is built around: visited / lived / next.
/// A status is a global *lens*, not just a filter — switching it recolors and reframes the app.
enum TravelStatus: String, CaseIterable, Codable, Identifiable, Sendable {
    case visited
    case lived
    case next

    var id: String { rawValue }

    /// Lowercase lens display title (visited / lived / next).
    var title: String {
        switch self {
        case .visited: String(localized: "visited")
        case .lived: String(localized: "lived")
        case .next: String(localized: "next")
        }
    }
    /// Localized, capitalized label for lens chips / "Mark as" rows / settings.
    var localizedTitle: LocalizedStringKey {
        switch self {
        case .visited: "Visited"
        case .lived: "Lived"
        case .next: "Next"
        }
    }

    var systemImage: String {
        switch self {
        case .visited: "checkmark.seal.fill"
        case .lived: "house.fill"
        case .next: "sparkles"
        }
    }

    /// The built-in accent for this lens (one color per mode).
    /// User customization lives in `AppState`; use `AppState.accent(for:)` in views that
    /// should honor it. This stays the source of truth for the defaults / reset.
    var defaultAccent: Color {
        switch self {
        case .visited: Color(red: 0.96, green: 0.62, blue: 0.20) // warm amber
        case .lived:   Color(red: 0.26, green: 0.80, blue: 0.55) // calm green
        case .next:    Color(red: 0.36, green: 0.62, blue: 0.99) // cool blue
        }
    }

    /// Back-compat alias for the default accent (prefer `AppState.accent(for:)` in views).
    var accent: Color { defaultAccent }
}

/// The kinds of places a user can track. `custom` is a user-created place not in the gazetteer.
enum PlaceKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case continent
    case country
    case region
    case city
    case airport
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .continent: String(localized: "Continent")
        case .country: String(localized: "Country")
        case .region: String(localized: "Region")
        case .city: String(localized: "City")
        case .airport: String(localized: "Airport")
        case .custom: String(localized: "Custom place")
        }
    }

    var pluralTitle: String {
        switch self {
        case .continent: String(localized: "Continents")
        case .country: String(localized: "Countries")
        case .region: String(localized: "Regions")
        case .city: String(localized: "Cities")
        case .airport: String(localized: "Airports")
        case .custom: String(localized: "Custom places")
        }
    }

    var systemImage: String {
        switch self {
        case .continent: "globe"
        case .country: "flag.fill"
        case .region: "map.fill"
        case .city: "building.2.fill"
        case .airport: "airplane"
        case .custom: "mappin.and.ellipse"
        }
    }

    /// Whether browsing this kind can drill into child places (continent→country→region→city).
    var hasChildren: Bool {
        self == .continent || self == .country || self == .region
    }
}

/// The explicit unit used by optional country weather. Keeping this as a small persisted enum
/// avoids locale changes silently flipping every country between units after an app restart.
enum WeatherTemperatureUnit: String, CaseIterable, Codable, Identifiable, Sendable {
    case celsius
    case fahrenheit

    var id: String { rawValue }
    var symbol: String { self == .celsius ? "°C" : "°F" }

    func value(celsius: Double) -> Double {
        self == .celsius ? celsius : celsius * 9 / 5 + 32
    }
}

/// Where a travel record came from — used for provenance and import undo.
enum EntrySource: String, Codable, Hashable, Sendable {
    case manual
    case photo
    case imported
    case tracked
    case calendar
}

/// Which local evidence powers Passport's Maplight and Body Clock cards. Photo-derived sources
/// include Apple Photos, Immich, and Google Drive; added places include manual and file imports.
nonisolated enum PassportInsightSource: String, CaseIterable, Identifiable, Sendable {
    case photos
    case addedPlaces
    case both

    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .photos: "Photos"
        case .addedPlaces: "Added places"
        case .both: "Both"
        }
    }
    var includesPhotos: Bool { self != .addedPlaces }
    var includesAddedPlaces: Bool { self != .photos }
}
