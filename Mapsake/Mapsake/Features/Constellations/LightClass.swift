//
//  LightClass.swift
//  Mapsake
//
//  The quality of light a photo was taken in, derived EXACTLY (no image analysis) from the
//  photo's GPS coordinate + timestamp via solar elevation. "Blue evenings" threads come from
//  this: two places repeatedly photographed in the same light connect, even oceans apart.
//

import Foundation
import SwiftUI

/// `nonisolated`: classified inside the extractor's detached batch loop.
nonisolated enum LightClass: String, Codable, CaseIterable, Sendable {
    case day
    case goldenHour
    case blueHour
    case night
    case unknown        // no timestamp: excluded from light threads

    /// Classify from solar elevation in degrees. Bands follow the photographic definitions:
    /// golden hour spans low sun through very early twilight, blue hour the deeper twilight.
    static func classify(elevation: Double) -> LightClass {
        switch elevation {
        case 6...: .day
        case -4 ..< 6: .goldenHour
        case -8 ..< -4: .blueHour
        default: .night
        }
    }

    /// Classify a photo from its cached metadata (nil date = unknown).
    static func classify(lat: Double, lon: Double, date: Date?) -> LightClass {
        guard let date else { return .unknown }
        return classify(elevation: SunPosition.elevation(lat: lat, lon: lon, at: date))
    }

    /// User-facing name (M-C surfaces: why-chips, motif filters).
    var displayName: String {
        switch self {
        case .day: String(localized: "Daylight")
        case .goldenHour: String(localized: "Golden hour")
        case .blueHour: String(localized: "Blue evenings")
        case .night: String(localized: "Night")
        case .unknown: ""
        }
    }

    var systemImage: String {
        switch self {
        case .day: "sun.max"
        case .goldenHour: "sun.horizon"
        case .blueHour: "moon.haze"
        case .night: "moon.stars"
        case .unknown: "questionmark"
        }
    }

    var tint: Color {
        switch self {
        case .day: .yellow
        case .goldenHour: .orange
        case .blueHour: .indigo
        case .night: .purple
        case .unknown: .gray
        }
    }
}
