//
//  SyncSettings.swift
//  Mapsake
//
//  Persisted opt-in settings for background sync (Photos / Immich / Nomads) and the
//  new-place notification granularity. All default OFF, in keeping with the app's privacy
//  ethos. Failure counters disable a flaky source after repeated errors.
//

import Foundation

/// How granular a "new place was added in the background" notification should be. Each level
/// also includes the coarser ones (cities also notifies for new countries + regions).
enum PlaceNotifyLevel: Int, CaseIterable, Identifiable {
    case off = 0, countries = 1, regions = 2, cities = 3, airports = 4
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .off: String(localized: "Off")
        case .countries: String(localized: "New countries only")
        case .regions: String(localized: "Countries + regions")
        case .cities: String(localized: "Down to cities")
        case .airports: String(localized: "Any new place")
        }
    }
    /// Whether a newly-added mark of this kind should fire a notification at this level.
    func notifies(_ kind: PlaceKind) -> Bool {
        guard rawValue > 0 else { return false }
        let lvl: Int
        switch kind {
        case .country: lvl = 1
        case .region: lvl = 2
        case .city: lvl = 3
        case .airport: lvl = 4
        default: lvl = 99
        }
        return lvl <= rawValue
    }
}

enum AtlasDigestFrequency: Int, CaseIterable, Identifiable {
    case off = 0, important = 1, weekly = 2, daily = 3
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .off: String(localized: "Off")
        case .important: String(localized: "Important discoveries")
        case .weekly: String(localized: "Weekly atlas digest")
        case .daily: String(localized: "Daily On This Day")
        }
    }
}

enum TravelHistoryDisplayMode: String, CaseIterable, Identifiable {
    case destinations
    case allPlaceLevels

    var id: String { rawValue }
    var label: String {
        switch self {
        case .destinations: String(localized: "Destinations")
        case .allPlaceLevels: String(localized: "All place levels")
        }
    }
}

enum SyncSettings {
    private static let d = UserDefaults.standard
    static let defaultMemoryNotifyHour = 9
    static let defaultMemoryNotifyMinute = 0
    static let defaultMemoryNotifyWeekdays = Set(1...7)
    static let memoryExcludeLivedKey = "memories.excludeLived"

    static var photosEnabled: Bool {
        get { d.bool(forKey: "sync.photos") }
        set { d.set(newValue, forKey: "sync.photos"); ConfigurationSyncSignal.changed() }
    }
    static var immichEnabled: Bool {
        get { d.bool(forKey: "sync.immich") }
        set { d.set(newValue, forKey: "sync.immich"); ConfigurationSyncSignal.changed() }
    }
    static var nomadsEnabled: Bool {
        get { d.bool(forKey: "sync.nomads") }
        set { d.set(newValue, forKey: "sync.nomads"); ConfigurationSyncSignal.changed() }
    }
    static var anyEnabled: Bool { photosEnabled || immichEnabled || nomadsEnabled }

    static var newPlaceLevel: PlaceNotifyLevel {
        get { PlaceNotifyLevel(rawValue: d.object(forKey: "sync.notifyLevel") as? Int ?? 1) ?? .countries }
        set { d.set(newValue.rawValue, forKey: "sync.notifyLevel"); ConfigurationSyncSignal.changed() }
    }

    /// Whether the Constellations visual index builds in the background. ON by default (the
    /// sky should have something the first time it opens); the batch never runs without photo
    /// permission already granted, so it can never prompt. Stored inverted so the UserDefaults
    /// false-default means enabled.
    static var constellationIndexEnabled: Bool {
        get { !d.bool(forKey: "constellation.indexingOff") }
        set { d.set(!newValue, forKey: "constellation.indexingOff"); ConfigurationSyncSignal.changed() }
    }

    /// Opt-in daily "On this day" memory reminder (independent of background sync). Default off.
    static var memoryNotificationsEnabled: Bool {
        get { atlasDigestFrequency == .daily }
        set { atlasDigestFrequency = newValue ? .daily : .off }
    }
    /// Frequency for local memory resurfacing. Migrate the old daily Boolean on first read.
    static var atlasDigestFrequency: AtlasDigestFrequency {
        get {
            if let raw = d.object(forKey: "atlas.digestFrequency") as? Int {
                return AtlasDigestFrequency(rawValue: raw) ?? .off
            }
            return d.bool(forKey: "memories.notif") ? .daily : .off
        }
        set {
            d.set(newValue.rawValue, forKey: "atlas.digestFrequency")
            d.set(newValue == .daily, forKey: "memories.notif")
            ConfigurationSyncSignal.changed()
        }
    }
    /// Local hour of day (0...23) to deliver the memory reminder. Default 9am.
    static var memoryNotifyHour: Int {
        get { d.object(forKey: "memories.notifHour") as? Int ?? defaultMemoryNotifyHour }
        set { d.set(min(23, max(0, newValue)), forKey: "memories.notifHour"); ConfigurationSyncSignal.changed() }
    }
    static var memoryNotifyMinute: Int {
        get { d.object(forKey: "memories.notifMinute") as? Int ?? defaultMemoryNotifyMinute }
        set { d.set(min(59, max(0, newValue)), forKey: "memories.notifMinute"); ConfigurationSyncSignal.changed() }
    }
    /// Calendar weekday values (Sunday = 1 ... Saturday = 7). Empty is normalized to the default
    /// so a corrupt preference can never silently leave an enabled reminder with no delivery day.
    static var memoryNotifyWeekdays: Set<Int> {
        get {
            guard let values = d.array(forKey: "memories.notifWeekdays") as? [Int] else {
                return defaultMemoryNotifyWeekdays
            }
            let valid = Set(values.filter { (1...7).contains($0) })
            return valid.isEmpty ? defaultMemoryNotifyWeekdays : valid
        }
        set {
            let valid = Set(newValue.filter { (1...7).contains($0) })
            d.set(Array(valid.isEmpty ? defaultMemoryNotifyWeekdays : valid).sorted(),
                  forKey: "memories.notifWeekdays")
            ConfigurationSyncSignal.changed()
        }
    }

    /// Hide dates whose only known places are marked Lived from On This Day. Default off so an
    /// upgrade preserves every memory that was visible in earlier versions.
    static var memoryExcludeLived: Bool {
        get { d.bool(forKey: memoryExcludeLivedKey) }
        set { d.set(newValue, forKey: memoryExcludeLivedKey); ConfigurationSyncSignal.changed() }
    }

    static var memoryLocationStyle: OnThisDayLocationStyle {
        get {
            d.string(forKey: "memories.wording.locationStyle")
                .flatMap(OnThisDayLocationStyle.init(rawValue:)) ?? .place
        }
        set {
            d.set(newValue.rawValue, forKey: "memories.wording.locationStyle")
            ConfigurationSyncSignal.changed()
        }
    }

    static var memoryCountryStyle: OnThisDayCountryStyle {
        get {
            d.string(forKey: "memories.wording.countryStyle")
                .flatMap(OnThisDayCountryStyle.init(rawValue:)) ?? .fullName
        }
        set {
            d.set(newValue.rawValue, forKey: "memories.wording.countryStyle")
            ConfigurationSyncSignal.changed()
        }
    }

    static var memoryIncludeRegion: Bool {
        get { d.bool(forKey: "memories.wording.includeRegion") }
        set { d.set(newValue, forKey: "memories.wording.includeRegion"); ConfigurationSyncSignal.changed() }
    }

    static var memoryYearPlacement: OnThisDayYearPlacement {
        get {
            d.string(forKey: "memories.wording.yearPlacement")
                .flatMap(OnThisDayYearPlacement.init(rawValue:)) ?? .summary
        }
        set {
            d.set(newValue.rawValue, forKey: "memories.wording.yearPlacement")
            ConfigurationSyncSignal.changed()
        }
    }

    static var memoryYearOrder: OnThisDayYearOrder {
        get {
            d.string(forKey: "memories.wording.yearOrder")
                .flatMap(OnThisDayYearOrder.init(rawValue:)) ?? .newestFirst
        }
        set {
            d.set(newValue.rawValue, forKey: "memories.wording.yearOrder")
            ConfigurationSyncSignal.changed()
        }
    }

    static var memoryIncludeMonthAndDay: Bool {
        get { d.bool(forKey: "memories.wording.includeMonthAndDay") }
        set { d.set(newValue, forKey: "memories.wording.includeMonthAndDay"); ConfigurationSyncSignal.changed() }
    }

    static var memoryMaximumPlaces: Int {
        get {
            guard d.object(forKey: "memories.wording.maximumPlaces") != nil else {
                return OnThisDayNotificationConfiguration.defaultMaximumPlaces
            }
            let value = d.integer(forKey: "memories.wording.maximumPlaces")
            return value == 0 ? 0 : min(20, max(1, value))
        }
        set {
            d.set(newValue == 0 ? 0 : min(20, max(1, newValue)),
                  forKey: "memories.wording.maximumPlaces")
            ConfigurationSyncSignal.changed()
        }
    }

    static var memoryNotificationConfiguration: OnThisDayNotificationConfiguration {
        OnThisDayNotificationConfiguration(
            locationStyle: memoryLocationStyle,
            countryStyle: memoryCountryStyle,
            includeRegion: memoryIncludeRegion,
            yearPlacement: memoryYearPlacement,
            yearOrder: memoryYearOrder,
            includeMonthAndDay: memoryIncludeMonthAndDay,
            maximumPlaces: memoryMaximumPlaces
        )
    }

    /// Destinations hides redundant country/region/continent ancestors while retaining their
    /// dates in the trip window. Stored in the synced feature payload as an optional field.
    static var travelHistoryDisplayMode: TravelHistoryDisplayMode {
        get {
            let raw = d.string(forKey: "travelHistory.displayMode")
            return raw.flatMap(TravelHistoryDisplayMode.init(rawValue:)) ?? .destinations
        }
        set {
            d.set(newValue.rawValue, forKey: "travelHistory.displayMode")
            ConfigurationSyncSignal.changed()
        }
    }

    // Consecutive-failure counters; 3 strikes disables the source (see BackgroundSyncService).
    static var immichFailures: Int {
        get { d.integer(forKey: "sync.immichFailures") }
        set { d.set(newValue, forKey: "sync.immichFailures") }
    }
    static var nomadsFailures: Int {
        get { d.integer(forKey: "sync.nomadsFailures") }
        set { d.set(newValue, forKey: "sync.nomadsFailures") }
    }

    static func pausedAfterErrors(_ source: String) -> Bool { d.bool(forKey: "sync.pausedErrors.\(source)") }
    static func setPausedAfterErrors(_ source: String, _ paused: Bool) { d.set(paused, forKey: "sync.pausedErrors.\(source)") }

    static func lastSync(_ source: String) -> Date? {
        d.object(forKey: "sync.last.\(source)") as? Date
    }
    static func setLastSync(_ source: String, _ date: Date) {
        d.set(date, forKey: "sync.last.\(source)")
        setPausedAfterErrors(source, false)
    }

    /// Last app build that reconciled the durable photo cache back into photo-derived place rows.
    /// This is a local derivation checkpoint, not user-authored travel data and not a sync setting.
    static var photoMapReconciledBuild: String? {
        get { d.string(forKey: "sync.photoMapReconciledBuild") }
        set { d.set(newValue, forKey: "sync.photoMapReconciledBuild") }
    }

    static func reset() {
        for k in ["sync.photos", "sync.immich", "sync.nomads", "sync.notifyLevel",
                  "sync.immichFailures", "sync.nomadsFailures", "sync.pausedErrors.immich", "sync.pausedErrors.nomads",
                  "sync.last.photos", "sync.last.immich", "sync.last.nomads",
                  "sync.last.constellation", "sync.photoMapReconciledBuild", "constellation.indexingOff",
                  "memories.notif", "memories.notifHour", "memories.notifMinute",
                  "memories.notifWeekdays", "memories.promptedNotif",
                  "memories.wording.locationStyle", "memories.wording.countryStyle",
                  "memories.wording.includeRegion", "memories.wording.yearPlacement",
                  "memories.wording.yearOrder", "memories.wording.includeMonthAndDay",
                  "memories.wording.maximumPlaces",
                  "atlas.digestFrequency", "travelHistory.displayMode"] {
            d.removeObject(forKey: k)
        }
        ConfigurationSyncSignal.changed()
    }
}
