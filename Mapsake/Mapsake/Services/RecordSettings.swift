//
//  RecordSettings.swift
//  Mapsake
//
//  User controls for WHICH imported photos contribute to the map. Mirrors the
//  `SyncSettings` idiom: a plain enum of UserDefaults-backed static properties (no
//  @Observable; views bind through small helpers and a `revision` counter that bumps on
//  every change so the Record Settings page can trigger a debounced photo-map rebuild).
//
//  Distances are stored in BASE METRIC units (meters, meters/second); the UI converts to
//  the user's measurement system for display. Collections (disabled devices, per-kind
//  minimum counts, excluded places) are JSON-encoded.
//

import Foundation

/// Whether altitude/speed are shown in metric (m, km/h) or imperial (ft, mph).
nonisolated enum MeasurementSystem: String, CaseIterable, Identifiable, Sendable {
    case metric, imperial
    var id: String { rawValue }
    var label: String {
        switch self {
        case .metric: String(localized: "Metric (m, km/h)")
        case .imperial: String(localized: "Imperial (ft, mph)")
        }
    }
    /// Best guess from the device region (UK and US road units → imperial).
    static var systemDefault: MeasurementSystem {
        Locale.current.measurementSystem == .metric ? .metric : .imperial
    }
}

/// `nonisolated`: everything here is UserDefaults + JSON (thread-safe), and the photo filter path
/// (`PhotoMetadataStore.filteredSpots`) reads these from background tasks. Under the project's
/// MainActor default isolation, leaving this implicit forced every background read to hop through
/// the main actor, serializing "off-main" photo work behind the UI.
nonisolated enum RecordSettings {
    nonisolated(unsafe) private static let d = UserDefaults.standard

    // MARK: Units

    static var measurementSystem: MeasurementSystem {
        get { MeasurementSystem(rawValue: d.string(forKey: "rec.units") ?? "") ?? .systemDefault }
        set { d.set(newValue.rawValue, forKey: "rec.units"); bump() }
    }

    // MARK: Altitude (meters) — drop photos taken above this (e.g. on a plane).

    static var altitudeEnabled: Bool {
        get { d.object(forKey: "rec.altOn") as? Bool ?? true }
        set { d.set(newValue, forKey: "rec.altOn"); bump() }
    }
    /// Default 6,000 m (≈20,000 ft): above any inhabited place / mountain pass, below jet cruise.
    static var maxAltitudeMeters: Double {
        get { d.object(forKey: "rec.maxAlt") as? Double ?? 6000 }
        set { d.set(newValue, forKey: "rec.maxAlt"); bump() }
    }

    // MARK: Speed (meters/second) — drop photos taken faster than this (e.g. in flight).

    static var speedEnabled: Bool {
        get { d.object(forKey: "rec.spdOn") as? Bool ?? true }
        set { d.set(newValue, forKey: "rec.spdOn"); bump() }
    }
    /// Default ≈300 km/h (83.33 m/s): faster than any car or high-speed train, slower than a plane.
    static var maxSpeedMetersPerSec: Double {
        get { d.object(forKey: "rec.maxSpd") as? Double ?? (300.0 / 3.6) }
        set { d.set(newValue, forKey: "rec.maxSpd"); bump() }
    }

    // MARK: Screenshot / edited

    static var excludeScreenshots: Bool {
        get { d.object(forKey: "rec.exScreens") as? Bool ?? true }
        set { d.set(newValue, forKey: "rec.exScreens"); bump() }
    }
    static var excludeEdited: Bool {
        get { d.object(forKey: "rec.exEdited") as? Bool ?? false }
        set { d.set(newValue, forKey: "rec.exEdited"); bump() }
    }

    // MARK: Device whitelist (we persist the DISABLED set; unknown → enabled by default)

    static var disabledDevices: Set<String> {
        get { Set(decode([String].self, "rec.disabledDevices") ?? []) }
        set { encode(Array(newValue), "rec.disabledDevices"); bump() }
    }
    static func deviceEnabled(_ device: String) -> Bool { !disabledDevices.contains(device) }
    static func setDevice(_ device: String, enabled: Bool) {
        var set = disabledDevices
        if enabled { set.remove(device) } else { set.insert(device) }
        disabledDevices = set
    }

    // MARK: Minimum photos to count a place, per kind (kind.rawValue → minimum)

    static var minCounts: [String: Int] {
        get { decode([String: Int].self, "rec.minCounts") ?? [:] }
        set { encode(newValue, "rec.minCounts"); bump() }
    }
    static func minCount(_ kind: PlaceKind) -> Int { minCounts[kind.rawValue] ?? 0 }
    static func setMinCount(_ kind: PlaceKind, _ value: Int) {
        var m = minCounts; m[kind.rawValue] = max(0, value); minCounts = m
    }
    /// The five geographic levels the threshold applies to (custom places are user-made).
    static let countableKinds: [PlaceKind] = [.continent, .country, .region, .city, .airport]

    // MARK: Excluded places (a blacklist; "kind:gazetteerID" → display name)

    static var blacklist: [String: String] {
        get { decode([String: String].self, "rec.blacklist") ?? [:] }
        set { encode(newValue, "rec.blacklist"); bump() }
    }
    static func blacklistKey(_ kind: PlaceKind, _ id: String) -> String { "\(kind.rawValue):\(id)" }
    static func isBlacklisted(_ kind: PlaceKind, _ id: String) -> Bool {
        blacklist[blacklistKey(kind, id)] != nil
    }
    static func addToBlacklist(_ kind: PlaceKind, id: String, name: String) {
        var b = blacklist; b[blacklistKey(kind, id)] = name; blacklist = b
    }
    static func removeFromBlacklist(_ key: String) {
        var b = blacklist; b[key] = nil; blacklist = b
    }
    /// Drop a place's exclude entry by kind + id (convenience over the raw key form). No-op if absent.
    static func clearFromBlacklist(_ kind: PlaceKind, id: String) {
        let key = blacklistKey(kind, id)
        guard blacklist[key] != nil else { return }
        removeFromBlacklist(key)
    }
    /// The ISO2 country codes currently excluded (so a single pass can prune every mark in them).
    static var blacklistedCountryISOs: Set<String> {
        let prefix = "\(PlaceKind.country.rawValue):"
        return Set(blacklist.keys.compactMap { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : nil })
    }
    /// The continent codes currently excluded (excludes a whole continent + everything under it).
    static var blacklistedContinents: Set<String> {
        let prefix = "\(PlaceKind.continent.rawValue):"
        return Set(blacklist.keys.compactMap { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : nil })
    }

    // MARK: Change tracking — any setter bumps this so the page can debounce a rebuild.

    static var revision: Int { d.integer(forKey: "rec.revision") }
    private static func bump() {
        d.set(revision + 1, forKey: "rec.revision")
        ConfigurationSyncSignal.changed()
    }

    // MARK: JSON helpers

    private static func encode<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { d.set(data, forKey: key) }
    }
    private static func decode<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = d.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func reset() {
        for key in ["rec.units", "rec.altOn", "rec.maxAlt", "rec.spdOn", "rec.maxSpd",
                    "rec.exScreens", "rec.exEdited", "rec.disabledDevices", "rec.minCounts",
                    "rec.blacklist", "rec.revision"] {
            d.removeObject(forKey: key)
        }
        ConfigurationSyncSignal.changed()
    }
}

/// Explicit immutable inputs shared by production derivation and read-only filter review.
nonisolated struct PhotoFilterConfiguration: Codable, Equatable, Sendable {
    var units: String = RecordSettings.measurementSystem.rawValue
    var altitudeEnabled = RecordSettings.altitudeEnabled
    var maxAltitude = RecordSettings.maxAltitudeMeters
    var speedEnabled = RecordSettings.speedEnabled
    var maxSpeed = RecordSettings.maxSpeedMetersPerSec
    var excludeScreenshots = RecordSettings.excludeScreenshots
    var excludeEdited = RecordSettings.excludeEdited
    var disabledDevices = RecordSettings.disabledDevices
    var minCounts = RecordSettings.minCounts
    var blacklist = RecordSettings.blacklist

    func apply() {
        RecordSettings.measurementSystem = MeasurementSystem(rawValue: units) ?? .systemDefault
        RecordSettings.altitudeEnabled = altitudeEnabled
        RecordSettings.maxAltitudeMeters = maxAltitude
        RecordSettings.speedEnabled = speedEnabled
        RecordSettings.maxSpeedMetersPerSec = maxSpeed
        RecordSettings.excludeScreenshots = excludeScreenshots
        RecordSettings.excludeEdited = excludeEdited
        RecordSettings.disabledDevices = disabledDevices
        RecordSettings.minCounts = minCounts
        RecordSettings.blacklist = blacklist
    }
}
