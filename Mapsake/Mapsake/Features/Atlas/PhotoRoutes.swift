//
//  PhotoRoutes.swift
//  Mapsake
//
//  Read-only chronological routes derived from Mapsake's existing filtered photo metadata. The
//  projection never writes to PhotoKit, SwiftData, or the metadata cache. Rendering is separately
//  viewport- and zoom-bounded by MapKitAtlasView so large libraries stay responsive.
//

import Foundation
import CryptoKit
import CoreLocation
import SwiftUI

enum PhotoRouteLineStyle: String, CaseIterable, Identifiable {
    case solid, dashed, dotted
    var id: String { rawValue }
    var label: String {
        switch self {
        case .solid: String(localized: "Solid")
        case .dashed: String(localized: "Dashed")
        case .dotted: String(localized: "Dotted")
        }
    }
}

enum PhotoRouteArrowStyle: String, CaseIterable, Identifiable {
    case arrowhead, chevron, none
    var id: String { rawValue }
    var label: String {
        switch self {
        case .arrowhead: String(localized: "Arrowhead")
        case .chevron: String(localized: "Chevron")
        case .none: String(localized: "No arrows")
        }
    }
}

enum PhotoRouteLabelStyle: String, CaseIterable, Identifiable {
    case none, distance, date, elapsed, distanceAndElapsed
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: String(localized: "No labels")
        case .distance: String(localized: "Distance")
        case .date: String(localized: "Dates")
        case .elapsed: String(localized: "Travel time")
        case .distanceAndElapsed: String(localized: "Distance and travel time")
        }
    }
}

enum PhotoRouteMaximumGap: String, CaseIterable, Identifiable {
    case oneDay, threeDays, oneWeek, twoWeeks, oneMonth
    var id: String { rawValue }
    var seconds: TimeInterval {
        switch self {
        case .oneDay: 86_400
        case .threeDays: 3 * 86_400
        case .oneWeek: 7 * 86_400
        case .twoWeeks: 14 * 86_400
        case .oneMonth: 31 * 86_400
        }
    }
    var label: String {
        switch self {
        case .oneDay: String(localized: "1 day")
        case .threeDays: String(localized: "3 days")
        case .oneWeek: String(localized: "1 week")
        case .twoWeeks: String(localized: "2 weeks")
        case .oneMonth: String(localized: "1 month")
        }
    }
}

enum PhotoRouteGroupingMode: String, CaseIterable, Identifiable {
    case timeGaps, trips

    var id: String { rawValue }
    var label: String {
        switch self {
        case .timeGaps: String(localized: "Time gaps")
        case .trips: String(localized: "Trips")
        }
    }
}

nonisolated enum PhotoRouteDistanceUnitSystem: String, Sendable {
    case metric, imperial

    static var systemDefault: PhotoRouteDistanceUnitSystem {
        Locale.current.measurementSystem == .metric ? .metric : .imperial
    }

    static func preferred(from defaults: UserDefaults = .standard) -> PhotoRouteDistanceUnitSystem {
        PhotoRouteDistanceUnitSystem(rawValue: defaults.string(forKey: "rec.units") ?? "")
            ?? .systemDefault
    }
}

enum PhotoRouteDistancePolicy {
    nonisolated static let defaultsKey = "map.photoRoutes.maxDistanceMeters"
    nonisolated static let minimumMeters = 1_000.0
    nonisolated static let maximumMeters = 20_000_000.0

    nonisolated static func defaultMaximumMeters(
        measurementSystem: PhotoRouteDistanceUnitSystem = .systemDefault
    ) -> Double {
        meters(fromDisplayValue: 100, measurementSystem: measurementSystem)
    }

    nonisolated static func meters(
        fromDisplayValue value: Double, measurementSystem: PhotoRouteDistanceUnitSystem
    ) -> Double {
        let raw = measurementSystem == .imperial
            ? Measurement(value: value, unit: UnitLength.miles).converted(to: .meters).value
            : value * 1_000
        return min(maximumMeters, max(minimumMeters, raw))
    }

    nonisolated static func displayValue(
        meters: Double, measurementSystem: PhotoRouteDistanceUnitSystem
    ) -> Double {
        let safe = min(maximumMeters, max(minimumMeters, meters))
        return measurementSystem == .imperial
            ? Measurement(value: safe, unit: UnitLength.meters).converted(to: .miles).value
            : safe / 1_000
    }

    nonisolated static func sanitizedMeters(
        _ meters: Double, fallback: Double? = nil
    ) -> Double {
        guard meters.isFinite else {
            return fallback ?? defaultMaximumMeters()
        }
        return min(maximumMeters, max(minimumMeters, meters))
    }

    nonisolated static func unitSymbol(
        for measurementSystem: PhotoRouteDistanceUnitSystem
    ) -> String {
        measurementSystem == .imperial ? UnitLength.miles.symbol : UnitLength.kilometers.symbol
    }

    nonisolated static func load(
        from defaults: UserDefaults,
        measurementSystem: PhotoRouteDistanceUnitSystem = .systemDefault
    ) -> Double {
        let fallback = defaultMaximumMeters(measurementSystem: measurementSystem)
        let stored: Double?
        if let number = defaults.object(forKey: defaultsKey) as? NSNumber {
            stored = number.doubleValue
        } else if let string = defaults.string(forKey: defaultsKey) {
            stored = Double(string)
        } else {
            stored = nil
        }
        return sanitizedMeters(
            stored ?? fallback,
            fallback: fallback)
    }

    nonisolated static func save(_ meters: Double, to defaults: UserDefaults) {
        defaults.set(sanitizedMeters(meters), forKey: defaultsKey)
    }
}

struct PhotoRouteStyle: Equatable {
    var lineStyle: PhotoRouteLineStyle
    var arrowStyle: PhotoRouteArrowStyle
    var labelStyle: PhotoRouteLabelStyle
    var maximumGap: PhotoRouteMaximumGap
    var maximumLegDistanceMeters: Double
    var colorHex: String
    var directionShading: Bool
    var lineWidth: Double

    static var `default`: PhotoRouteStyle {
        PhotoRouteStyle(
            lineStyle: .solid,
            arrowStyle: .arrowhead,
            labelStyle: .distanceAndElapsed,
            maximumGap: .oneWeek,
            maximumLegDistanceMeters: PhotoRouteDistancePolicy.defaultMaximumMeters(),
            colorHex: "#2477E8FF",
            directionShading: true,
            lineWidth: 3)
    }
}

struct PhotoRoutePoint: Equatable, Sendable {
    let id: String
    let latitude: Double
    let longitude: Double
    let date: Date?
}

struct PhotoRouteCoordinate: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
}

nonisolated struct MovementAtlasPath: Identifiable, Sendable, Equatable {
    let id: String
    let coordinates: [PhotoRouteCoordinate]
    let boundingCoordinates: [PhotoRouteCoordinate]
    init(id: String, coordinates: [PhotoRouteCoordinate]) {
        self.id = id; self.coordinates = coordinates
        var minLat = 90.0, maxLat = -90.0, minLon = 180.0, maxLon = -180.0
        for point in coordinates {
            minLat = min(minLat, point.latitude); maxLat = max(maxLat, point.latitude)
            minLon = min(minLon, point.longitude); maxLon = max(maxLon, point.longitude)
        }
        boundingCoordinates = coordinates.isEmpty ? [] : [
            .init(latitude: minLat, longitude: minLon), .init(latitude: maxLat, longitude: maxLon)
        ]
    }
}

struct PhotoRouteSegment: Identifiable, Equatable, Sendable {
    let id: String
    let start: PhotoRouteCoordinate
    let end: PhotoRouteCoordinate
    let startDate: Date
    let endDate: Date
    let distanceMeters: Double

    var elapsed: TimeInterval { endDate.timeIntervalSince(startDate) }
}

/// Immutable display geometry prepared alongside route projection. Keeping the dateline split and
/// midpoint out of MapKit's camera callback prevents thousands of identical calculations after
/// every settled pan or zoom.
struct PreparedPhotoRouteSegment: Equatable, Sendable {
    let segment: PhotoRouteSegment
    let paths: [[PhotoRouteCoordinate]]
    let midpoint: PhotoRouteCoordinate
}

struct PhotoRouteJourneyWindow: Identifiable, Equatable, Sendable {
    let id: String
    let start: Date
    let end: Date
}

/// One read-only projection, never model objects or saved-trip cover images. Display switches do
/// not change journey grouping; source revisions and the user's calendar do.
struct AtlasPhotoJourneyWindowCache {
    struct Key: Equatable {
        let marksRevision: UInt
        let savedTripsRevision: UInt
        let calendar: Calendar
    }

    private var key: Key?
    private var cachedWindows: [PhotoRouteJourneyWindow] = []

    mutating func windows(for requestedKey: Key,
                          build: () -> [PhotoRouteJourneyWindow]) -> [PhotoRouteJourneyWindow] {
        if key != requestedKey {
            cachedWindows = build()
            key = requestedKey
        }
        return cachedWindows
    }

    mutating func clear() {
        key = nil
        cachedWindows = []
    }
}

enum PhotoRouteSurface: Equatable, Sendable {
    case standardMap, globe, specialMode, maplight
}

enum PhotoRouteVisibility {
    /// Routes are supported by MapKit on both Atlas surfaces. Special-purpose overlays keep them
    /// hidden so time zones, parks, and Maplight remain legible.
    nonisolated static func isEnabled(_ enabled: Bool, on surface: PhotoRouteSurface) -> Bool {
        guard enabled else { return false }
        return switch surface {
        case .standardMap, .globe: true
        case .specialMode, .maplight: false
        }
    }
}

enum PhotoRouteProjection {
    static let minimumLegMeters = 35.0
    static let maximumProjectedSegments = 12_000

    /// Stable, chronological, read-only projection. Undated or invalid points cannot invent an
    /// ordering, nearby consecutive photos do not create visual noise, and long gaps break a route
    /// instead of drawing a misleading journey across unrelated trips.
    nonisolated static func segments(
        points: [PhotoRoutePoint],
        maximumGap: TimeInterval,
        minimumLegMeters: Double = 35.0,
        maximumLegMeters: Double = .infinity,
        maximumSegments: Int = 12_000
    ) -> [PhotoRouteSegment] {
        let ordered = points.filter {
            $0.date != nil && $0.latitude.isFinite && $0.longitude.isFinite
                && (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude)
        }.sorted {
            guard $0.date == $1.date else { return $0.date! < $1.date! }
            return $0.id < $1.id
        }
        guard ordered.count > 1, maximumGap > 0, maximumLegMeters > 0,
              maximumSegments > 0 else { return [] }

        var output: [PhotoRouteSegment] = []
        output.reserveCapacity(min(ordered.count - 1, maximumSegments))
        var previous = ordered[0]
        for current in ordered.dropFirst() {
            guard let startDate = previous.date, let endDate = current.date else {
                previous = current
                continue
            }
            let elapsed = endDate.timeIntervalSince(startDate)
            let distance = distanceMeters(
                latitude1: previous.latitude, longitude1: previous.longitude,
                latitude2: current.latitude, longitude2: current.longitude)
            if elapsed <= maximumGap, distance >= minimumLegMeters,
               distance <= maximumLegMeters {
                output.append(PhotoRouteSegment(
                    id: "\(previous.id)->\(current.id)",
                    start: PhotoRouteCoordinate(
                        latitude: previous.latitude, longitude: previous.longitude),
                    end: PhotoRouteCoordinate(
                        latitude: current.latitude, longitude: current.longitude),
                    startDate: startDate, endDate: endDate, distanceMeters: distance))
            }
            // Advance even when the leg is hidden. This prevents stationary photo bursts from
            // turning into one fabricated jump from the first photo to a much later destination.
            previous = current
        }
        guard output.count > maximumSegments else { return output }
        let stride = Double(output.count) / Double(maximumSegments)
        return (0..<maximumSegments).map { output[Int(Double($0) * stride)] }
    }

    /// Connect photos only inside the user's existing trip windows. Overlapping trip windows are
    /// resolved deterministically to the narrowest matching trip, then by stable ID. The input
    /// arrays are never edited and photos outside a trip stay unconnected.
    nonisolated static func segments(
        points: [PhotoRoutePoint],
        journeyWindows: [PhotoRouteJourneyWindow],
        calendar: Calendar = Calendar(identifier: .gregorian),
        minimumLegMeters: Double = 35.0,
        maximumLegMeters: Double = .infinity,
        maximumSegments: Int = 12_000
    ) -> [PhotoRouteSegment] {
        let ordered = validOrderedPoints(points)
        guard ordered.count > 1, !journeyWindows.isEmpty, maximumLegMeters > 0,
              maximumSegments > 0 else { return [] }

        let windows = journeyWindows.map { window -> NormalizedJourneyWindow in
            let lower = calendar.startOfDay(for: min(window.start, window.end))
            let upperDay = calendar.startOfDay(for: max(window.start, window.end))
            let upper = calendar.date(byAdding: .day, value: 1, to: upperDay)
                ?? upperDay.addingTimeInterval(86_400)
            return NormalizedJourneyWindow(
                id: window.id,
                renderID: Data(SHA256.hash(data: Data(window.id.utf8))).base64EncodedString(),
                start: lower, endExclusive: upper)
        }.sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            if $0.duration != $1.duration { return $0.duration < $1.duration }
            return $0.id < $1.id
        }

        var active: [NormalizedJourneyWindow] = []
        var nextWindowIndex = 0
        var previous: (point: PhotoRoutePoint, windowID: String)?
        var output: [PhotoRouteSegment] = []
        output.reserveCapacity(min(ordered.count - 1, maximumSegments))

        for point in ordered {
            guard let date = point.date else { continue }
            while nextWindowIndex < windows.count, windows[nextWindowIndex].start <= date {
                active.append(windows[nextWindowIndex])
                nextWindowIndex += 1
            }
            active.removeAll { $0.endExclusive <= date }
            var window: NormalizedJourneyWindow?
            for candidate in active where date >= candidate.start && date < candidate.endExclusive {
                guard let current = window else {
                    window = candidate
                    continue
                }
                if candidate.duration < current.duration
                    || (candidate.duration == current.duration && candidate.id < current.id) {
                    window = candidate
                }
            }
            guard let window else {
                previous = nil
                continue
            }
            if let previous, previous.windowID == window.id,
               let startDate = previous.point.date {
                let distance = distanceMeters(
                    latitude1: previous.point.latitude, longitude1: previous.point.longitude,
                    latitude2: point.latitude, longitude2: point.longitude)
                if distance >= minimumLegMeters, distance <= maximumLegMeters {
                    output.append(PhotoRouteSegment(
                        id: "\(window.renderID):\(previous.point.id)->\(point.id)",
                        start: PhotoRouteCoordinate(
                            latitude: previous.point.latitude,
                            longitude: previous.point.longitude),
                        end: PhotoRouteCoordinate(
                            latitude: point.latitude, longitude: point.longitude),
                        startDate: startDate, endDate: date, distanceMeters: distance))
                }
            }
            // As with gap grouping, stationary bursts advance chronology without inventing a jump.
            previous = (point, window.id)
        }
        return bounded(output, maximumSegments: maximumSegments)
    }

    private struct NormalizedJourneyWindow {
        // Keep the original identity for overlap ordering and grouping. Automatic trip IDs can
        // contain thousands of stop UUIDs, so hash once per window, never once per arrow. Only
        // transient rendering IDs use this namespace; saved trips and photo data are untouched.
        let id: String
        let renderID: String
        let start: Date
        let endExclusive: Date
        var duration: TimeInterval { endExclusive.timeIntervalSince(start) }
    }

    private nonisolated static func validOrderedPoints(_ points: [PhotoRoutePoint])
        -> [PhotoRoutePoint] {
        points.filter {
            $0.date != nil && $0.latitude.isFinite && $0.longitude.isFinite
                && (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude)
        }.sorted {
            guard $0.date == $1.date else { return $0.date! < $1.date! }
            return $0.id < $1.id
        }
    }

    private nonisolated static func bounded(
        _ output: [PhotoRouteSegment], maximumSegments: Int
    ) -> [PhotoRouteSegment] {
        guard output.count > maximumSegments else { return output }
        let stride = Double(output.count) / Double(maximumSegments)
        return (0..<maximumSegments).map { output[Int(Double($0) * stride)] }
    }

    /// Split a dateline-crossing leg at ±180° so a short Pacific route never draws the long way
    /// across the entire map. Ordinary legs remain one two-point path.
    nonisolated static func renderPaths(for segment: PhotoRouteSegment)
        -> [[PhotoRouteCoordinate]] {
        let start = segment.start
        let end = segment.end
        let delta = end.longitude - start.longitude
        guard abs(delta) > 180 else { return [[start, end]] }

        let unwrappedEnd = end.longitude + (delta > 180 ? -360 : 360)
        let boundary = unwrappedEnd > start.longitude ? 180.0 : -180.0
        let fraction = (boundary - start.longitude) / (unwrappedEnd - start.longitude)
        let latitude = start.latitude + (end.latitude - start.latitude) * fraction
        let oppositeBoundary = boundary == 180 ? -180.0 : 180.0
        return [
            [start, PhotoRouteCoordinate(latitude: latitude, longitude: boundary)],
            [PhotoRouteCoordinate(latitude: latitude, longitude: oppositeBoundary), end],
        ]
    }

    nonisolated static func prepareForDisplay(
        _ segments: [PhotoRouteSegment]
    ) -> [PreparedPhotoRouteSegment] {
        segments.map {
            PreparedPhotoRouteSegment(
                segment: $0,
                paths: renderPaths(for: $0),
                midpoint: midpoint(of: $0))
        }
    }

    nonisolated static func midpoint(of segment: PhotoRouteSegment) -> PhotoRouteCoordinate {
        var endLongitude = segment.end.longitude
        let delta = endLongitude - segment.start.longitude
        if delta > 180 { endLongitude -= 360 }
        if delta < -180 { endLongitude += 360 }
        var longitude = (segment.start.longitude + endLongitude) / 2
        if longitude > 180 { longitude -= 360 }
        if longitude < -180 { longitude += 360 }
        return PhotoRouteCoordinate(
            latitude: (segment.start.latitude + segment.end.latitude) / 2,
            longitude: longitude)
    }

    nonisolated static func distanceMeters(
        latitude1: Double, longitude1: Double, latitude2: Double, longitude2: Double
    ) -> Double {
        let radius = 6_371_008.8
        let lat1 = latitude1 * .pi / 180
        let lat2 = latitude2 * .pi / 180
        let dLat = (latitude2 - latitude1) * .pi / 180
        let dLon = (longitude2 - longitude1) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return radius * 2 * atan2(sqrt(a), sqrt(max(0, 1 - a)))
    }
}

enum PhotoRouteLabelFormatter {
    static func label(
        for segment: PhotoRouteSegment,
        style: PhotoRouteLabelStyle,
        locale: Locale
    ) -> String? {
        switch style {
        case .none:
            return nil
        case .distance:
            return distance(segment.distanceMeters, locale: locale)
        case .date:
            return dates(segment.startDate, segment.endDate, locale: locale)
        case .elapsed:
            return elapsed(segment.elapsed, locale: locale)
        case .distanceAndElapsed:
            return "\(distance(segment.distanceMeters, locale: locale)) · \(elapsed(segment.elapsed, locale: locale))"
        }
    }

    private static func distance(_ meters: Double, locale: Locale) -> String {
        let formatter = MeasurementFormatter()
        formatter.locale = locale
        formatter.unitOptions = .providedUnit
        formatter.unitStyle = .short
        formatter.numberFormatter.maximumFractionDigits = meters < 10_000 ? 1 : 0
        let milesRegions: Set<String> = ["US", "LR", "MM"]
        if let region = locale.region?.identifier, milesRegions.contains(region) {
            return formatter.string(from: Measurement(value: meters, unit: UnitLength.meters)
                .converted(to: .miles))
        }
        return formatter.string(from: Measurement(value: meters, unit: UnitLength.meters)
            .converted(to: .kilometers))
    }

    private static func elapsed(_ seconds: TimeInterval, locale: Locale) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        formatter.allowedUnits = seconds >= 86_400 ? [.day, .hour] : [.hour, .minute]
        formatter.zeroFormattingBehavior = .dropAll
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        formatter.calendar = calendar
        return formatter.string(from: max(60, seconds)) ?? String(localized: "Under a minute")
    }

    private static func dates(_ start: Date, _ end: Date, locale: Locale) -> String {
        let formatter = DateIntervalFormatter()
        formatter.locale = locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: start, to: end)
    }
}
