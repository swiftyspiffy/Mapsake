//
//  TimeZoneGeometryStore.swift
//  Mapsake
//
//  Display-only time-zone boundaries. The simplified geometry is never used to resolve, edit, or
//  migrate a user's places. City clocks continue to use their bundled IANA identifier directly.
//

import CoreLocation
import Foundation
import MapKit
import OSLog

struct TimeZoneGeometry: Identifiable, Sendable {
    struct Bounds: Sendable {
        let minLatitude: Double
        let maxLatitude: Double
        let minLongitude: Double
        let maxLongitude: Double

        nonisolated func contains(latitude: Double, longitude: Double) -> Bool {
            latitude >= minLatitude && latitude <= maxLatitude
                && longitude >= minLongitude && longitude <= maxLongitude
        }
    }

    let id: String
    let rings: [[CLLocationCoordinate2D]]
    let bounds: [Bounds]
}

nonisolated final class TimeZoneGeometryStore: @unchecked Sendable {
    static let shared = TimeZoneGeometryStore()

    private let lock = NSLock()
    private var loaded = false
    private var storedZones: [TimeZoneGeometry] = []

    var zones: [TimeZoneGeometry] {
        lock.lock(); defer { lock.unlock() }
        return storedZones
    }

    var ringCount: Int {
        lock.lock(); defer { lock.unlock() }
        return storedZones.reduce(0) { $0 + $1.rings.count }
    }

    var pointCount: Int {
        lock.lock(); defer { lock.unlock() }
        return storedZones.reduce(0) { total, zone in
            total + zone.rings.reduce(0) { $0 + $1.count }
        }
    }

    func loadIfNeeded() {
        lock.lock(); defer { lock.unlock() }
        guard !loaded else { return }
        Log.measure("worldClock.timeZoneGeometry.load") {
            storedZones = Self.decodeBundledGeometry()
        }
        loaded = true
        Log.app.info("Loaded display geometry for \(self.storedZones.count, privacy: .public) time zones")
    }

    func timeZoneIdentifier(latitude: Double, longitude: Double) -> String? {
        loadIfNeeded()
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        for zone in zones {
            for (index, bounds) in zone.bounds.enumerated()
                where bounds.contains(latitude: latitude, longitude: longitude)
                    && Self.contains(coordinate, in: zone.rings[index]) {
                return zone.id
            }
        }
        return nil
    }

    private static func decodeBundledGeometry() -> [TimeZoneGeometry] {
        guard
            let data = try? BundledMapData.load("timezones-1970-2026c.geojson"),
            let objects = try? MKGeoJSONDecoder().decode(data)
        else {
            Log.app.error("Time-zone geometry is missing or undecodable")
            return []
        }

        var result: [TimeZoneGeometry] = []
        result.reserveCapacity(objects.count)
        for case let feature as MKGeoJSONFeature in objects {
            let id = feature.identifier
                ?? feature.properties.flatMap(timeZoneID(from:))
            guard let id, !id.isEmpty else { continue }
            var featureRings: [[CLLocationCoordinate2D]] = []
            var ringBounds: [TimeZoneGeometry.Bounds] = []
            for ring in rings(from: feature) where ring.count > 2 {
                featureRings.append(ring)
                ringBounds.append(bounds(for: ring))
            }
            guard !featureRings.isEmpty else { continue }
            result.append(TimeZoneGeometry(
                id: id, rings: featureRings, bounds: ringBounds
            ))
        }
        return result.sorted { $0.id < $1.id }
    }

    /// Every bundled feature has the generated shape `{ "tzid": "Area/Location" }`. Avoid
    /// constructing 304 keyed decoding containers on the map's first presentation while still
    /// validating the exact quoted field and UTF-8 value.
    private static func timeZoneID(from data: Data) -> String? {
        let bytes = [UInt8](data)
        guard
            let openingKeyQuote = bytes.firstIndex(of: 0x22),
            let closingKeyQuote = bytes[bytes.index(after: openingKeyQuote)...].firstIndex(of: 0x22),
            bytes[bytes.index(after: openingKeyQuote)..<closingKeyQuote]
                .elementsEqual([0x74, 0x7A, 0x69, 0x64]),
            let colon = bytes[bytes.index(after: closingKeyQuote)...].firstIndex(of: 0x3A)
        else { return nil }
        var start = bytes.index(after: colon)
        while start < bytes.endIndex, bytes[start] == 0x20 || bytes[start] == 0x09 {
            start = bytes.index(after: start)
        }
        guard start < bytes.endIndex, bytes[start] == 0x22 else { return nil }
        start = bytes.index(after: start)
        guard let end = bytes[start...].firstIndex(of: 0x22), end > start else { return nil }
        let encoded = bytes[start..<end]
        guard encoded.contains(0x5C) else {
            return String(bytes: encoded, encoding: .utf8)
        }
        var decoded: [UInt8] = []
        decoded.reserveCapacity(encoded.count)
        var index = encoded.startIndex
        while index < encoded.endIndex {
            let byte = encoded[index]
            if byte == 0x5C {
                let escaped = encoded.index(after: index)
                guard escaped < encoded.endIndex, encoded[escaped] == 0x2F else { return nil }
                decoded.append(0x2F)
                index = encoded.index(after: escaped)
            } else {
                decoded.append(byte)
                index = encoded.index(after: index)
            }
        }
        return String(bytes: decoded, encoding: .utf8)
    }

    private static func rings(from feature: MKGeoJSONFeature) -> [[CLLocationCoordinate2D]] {
        var result: [[CLLocationCoordinate2D]] = []
        for geometry in feature.geometry {
            switch geometry {
            case let polygon as MKPolygon:
                result.append(coordinates(of: polygon))
            case let multiPolygon as MKMultiPolygon:
                result.append(contentsOf: multiPolygon.polygons.map { coordinates(of: $0) })
            default:
                continue
            }
        }
        return result
    }

    private static func coordinates(of polygon: MKPolygon) -> [CLLocationCoordinate2D] {
        var result = [CLLocationCoordinate2D](
            repeating: CLLocationCoordinate2D(), count: polygon.pointCount
        )
        polygon.getCoordinates(
            &result, range: NSRange(location: 0, length: polygon.pointCount)
        )
        return result
    }

    private static func bounds(for ring: [CLLocationCoordinate2D]) -> TimeZoneGeometry.Bounds {
        guard let first = ring.first else {
            return TimeZoneGeometry.Bounds(
                minLatitude: -90, maxLatitude: 90,
                minLongitude: -180, maxLongitude: 180)
        }
        var minLatitude = first.latitude
        var maxLatitude = first.latitude
        var minLongitude = first.longitude
        var maxLongitude = first.longitude
        for coordinate in ring.dropFirst() {
            minLatitude = min(minLatitude, coordinate.latitude)
            maxLatitude = max(maxLatitude, coordinate.latitude)
            minLongitude = min(minLongitude, coordinate.longitude)
            maxLongitude = max(maxLongitude, coordinate.longitude)
        }
        return TimeZoneGeometry.Bounds(
            minLatitude: minLatitude, maxLatitude: maxLatitude,
            minLongitude: minLongitude, maxLongitude: maxLongitude
        )
    }

    private static func contains(_ point: CLLocationCoordinate2D,
                                 in ring: [CLLocationCoordinate2D]) -> Bool {
        var inside = false
        var previous = ring[ring.count - 1]
        for current in ring {
            let crosses = (current.latitude > point.latitude) != (previous.latitude > point.latitude)
            if crosses {
                let longitude = (previous.longitude - current.longitude)
                    * (point.latitude - current.latitude)
                    / (previous.latitude - current.latitude) + current.longitude
                if point.longitude < longitude { inside.toggle() }
            }
            previous = current
        }
        return inside
    }
}

enum WorldTimeZonePhase: String, Sendable {
    case night
    case dawn
    case day
    case dusk
}

enum WorldTimeZonePalette {
    static func uiColor(for phase: WorldTimeZonePhase) -> UIColor {
        switch phase {
        case .night: UIColor(red: 0.17, green: 0.22, blue: 0.45, alpha: 1)
        case .dawn: UIColor(red: 0.78, green: 0.39, blue: 0.40, alpha: 1)
        case .day: UIColor(red: 0.94, green: 0.70, blue: 0.30, alpha: 1)
        case .dusk: UIColor(red: 0.49, green: 0.31, blue: 0.63, alpha: 1)
        }
    }

    /// Muted offset bands. The clock labels convey
    /// local day and night, so color remains stable while the map is open and rendering stays cheap.
    static func uiColor(
        forLocalHour _: Int, offsetMinutes: Int, phase _: WorldTimeZonePhase
    ) -> UIColor {
        let colors: [UIColor] = [
            UIColor(red: 0.71, green: 0.82, blue: 0.86, alpha: 1),
            UIColor(red: 0.87, green: 0.76, blue: 0.67, alpha: 1),
            UIColor(red: 0.79, green: 0.86, blue: 0.72, alpha: 1),
            UIColor(red: 0.78, green: 0.73, blue: 0.84, alpha: 1),
            UIColor(red: 0.91, green: 0.84, blue: 0.64, alpha: 1),
            UIColor(red: 0.70, green: 0.84, blue: 0.78, alpha: 1),
            UIColor(red: 0.87, green: 0.70, blue: 0.73, alpha: 1),
            UIColor(red: 0.73, green: 0.77, blue: 0.88, alpha: 1),
            UIColor(red: 0.84, green: 0.82, blue: 0.68, alpha: 1),
            UIColor(red: 0.78, green: 0.87, blue: 0.85, alpha: 1),
            UIColor(red: 0.88, green: 0.74, blue: 0.82, alpha: 1),
            UIColor(red: 0.75, green: 0.84, blue: 0.68, alpha: 1),
        ]
        let halfHourBand = Int(floor(Double(offsetMinutes) / 30))
        let index = ((halfHourBand % colors.count) + colors.count) % colors.count
        return colors[index]
    }
}

struct WorldTimeZoneMapPresentation {
    let zonePhases: [String: WorldTimeZonePhase]
    let zoneLocalHours: [String: Int]
    let cityPins: [WorldClockEntry]
}

enum WorldTimeZoneMapEngine {
    static let maximumCityPins = 1_000

    static func presentation(entries: [WorldClockEntry], zones: [TimeZoneGeometry],
                             at date: Date) -> WorldTimeZoneMapPresentation {
        var phases: [String: WorldTimeZonePhase] = [:]
        var hours: [String: Int] = [:]
        phases.reserveCapacity(zones.count)
        hours.reserveCapacity(zones.count)
        for zone in zones {
            let timeZone = TimeZone(identifier: zone.id) ?? .gmt
            let hour = localHour(at: date, in: timeZone)
            hours[zone.id] = hour
            phases[zone.id] = phase(forLocalHour: hour)
        }
        let pins = entries.lazy.filter { $0.latitude != nil && $0.longitude != nil }
            .prefix(maximumCityPins)
        return WorldTimeZoneMapPresentation(
            zonePhases: phases, zoneLocalHours: hours, cityPins: Array(pins)
        )
    }

    static func offsetMinutes(at date: Date, in timeZone: TimeZone) -> Int {
        timeZone.secondsFromGMT(for: date) / 60
    }

    static func phase(at date: Date, in timeZone: TimeZone) -> WorldTimeZonePhase {
        phase(forLocalHour: localHour(at: date, in: timeZone))
    }

    static func localHour(at date: Date, in timeZone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.component(.hour, from: date)
    }

    private static func phase(forLocalHour hour: Int) -> WorldTimeZonePhase {
        switch hour {
        case 5..<8: return .dawn
        case 8..<18: return .day
        case 18..<21: return .dusk
        default: return .night
        }
    }
}
