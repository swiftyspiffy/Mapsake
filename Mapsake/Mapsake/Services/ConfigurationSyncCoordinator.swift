//
//  ConfigurationSyncCoordinator.swift
//  Mapsake
//
//  Two-way sync for user-authored configuration. A generic SwiftData record keeps the CloudKit
//  schema small while item-level keys avoid one large blob and preserve independent edits.
//

import Foundation
import OSLog
import SwiftData
import SwiftUI
#if canImport(Photos)
import Photos
#endif

extension Notification.Name {
    nonisolated static let configurationSyncLocalDataDidChange = Notification.Name("mapsake.configurationSyncLocalDataDidChange")
    nonisolated static let configurationSyncDidApply = Notification.Name("mapsake.configurationSyncDidApply")
}

nonisolated enum ConfigurationSyncSignal {
    static func changed(immediately: Bool = false) {
        NotificationCenter.default.post(name: .configurationSyncLocalDataDidChange, object: nil,
                                        userInfo: ["captureImmediately": immediately])
    }
}

struct SyncedDisplaySettings: Codable, Equatable {
    var visitedColor: String
    var livedColor: String
    var nextColor: String
    var countMode: String
    var transcontinentalChoices: [String: String]
    var countryCountOverrides: [String: Bool]? = nil
    var themeMode: String
    var mapLabelMode: String
    var mapFlagPresentation: String? = nil
    var hideUnmarkedFlags: Bool? = nil
    var hideStatusOnBoundaryFlags: Bool? = nil
    var timeZoneStandardColors: Bool? = nil
    var mapDetailLabels: Bool
    var showAtlasLensSelector: Bool? = nil
    var globeAutoRotate: Bool
    var globeTheme: String
    var globeThemeOverride: GlobeThemeOverride
    var atmosphereColor: String
    var globeGlowIntensity: Double
    var atlasFillStyle: String
    /// Legacy field retained so display payloads written by older builds remain decodable.
    /// Atlas granularity is now session UI state and is intentionally neither captured nor applied.
    var atlasGranularity: String? = nil
    var showStateFlags: Bool
    var showPhotoPins: Bool
    var photoPinZoom: Double
    var countryFlagMaximumDistance: Double? = nil
    var regionFlagMaximumDistance: Double? = nil
    var wikiInfoEnabled: Bool
    /// Optional so display payloads written by 1.10.3 build 34 and earlier remain decodable.
    var oecInfoEnabled: Bool? = nil
    /// Additive and optional so older configuration payloads remain decodable.
    var weatherInfoEnabled: Bool? = nil
    /// Additive Maplight settings. Optional keeps configuration payloads from older builds valid.
    var maplightRadius: Int? = nil
    var maplightGenerationID: String? = nil
    var shareMaplightTotalsWithFriends: Bool? = nil
    var statesWorldwide: Bool
    var statesContinents: [String]
    var statesCountries: [String]
    var cardOverrides: [String: CardColorOverride]

    @MainActor init(_ state: AppState) {
        visitedColor = state.visitedColor.hexRGBA
        livedColor = state.livedColor.hexRGBA
        nextColor = state.nextColor.hexRGBA
        countMode = state.countMode.rawValue
        transcontinentalChoices = state.transcontinentalChoices
        countryCountOverrides = state.countryCountOverrides
        themeMode = state.themeMode.rawValue
        mapLabelMode = state.mapLabelMode.rawValue
        mapFlagPresentation = state.mapFlagPresentation.rawValue
        hideUnmarkedFlags = state.hideUnmarkedFlags
        hideStatusOnBoundaryFlags = state.hideStatusOnBoundaryFlags
        timeZoneStandardColors = state.timeZoneStandardColors
        mapDetailLabels = state.mapDetailLabels
        showAtlasLensSelector = state.showAtlasLensSelector
        globeAutoRotate = false
        globeTheme = state.globeTheme.rawValue
        globeThemeOverride = state.globeThemeOverride
        atmosphereColor = state.atmosphereColor.hexRGBA
        globeGlowIntensity = state.globeGlowIntensity
        atlasFillStyle = state.atlasFillStyle.rawValue
        atlasGranularity = nil
        showStateFlags = state.showStateFlags
        showPhotoPins = state.showPhotoPins
        photoPinZoom = state.photoPinZoom
        countryFlagMaximumDistance = state.countryFlagMaximumDistance
        regionFlagMaximumDistance = state.regionFlagMaximumDistance
        wikiInfoEnabled = state.wikiInfoEnabled
        oecInfoEnabled = state.oecInfoEnabled
        weatherInfoEnabled = state.weatherInfoEnabled
        maplightRadius = state.maplightRadius.rawValue
        maplightGenerationID = state.maplightGenerationID.uuidString
        shareMaplightTotalsWithFriends = state.shareMaplightTotalsWithFriends
        statesWorldwide = state.statesWorldwide
        statesContinents = state.statesContinents.sorted()
        statesCountries = state.statesCountries.sorted()
        cardOverrides = state.cardOverrides
    }

    @MainActor func apply(to state: AppState) {
        if let value = Color(hexRGBA: visitedColor) { state.visitedColor = value }
        if let value = Color(hexRGBA: livedColor) { state.livedColor = value }
        if let value = Color(hexRGBA: nextColor) { state.nextColor = value }
        if let value = CountMode(rawValue: countMode) {
            state.countMode = value
            if countryCountOverrides == nil {
                state.countryCountOverrides = WorldCount.legacyOverrides(mode: value)
            }
        }
        state.transcontinentalChoices = transcontinentalChoices
        if let countryCountOverrides {
            state.countryCountOverrides = countryCountOverrides.filter {
                WorldCount.optionalEntityByID[$0.key] != nil
            }
        }
        if let value = ThemeMode(rawValue: themeMode) { state.themeMode = value }
        if let value = MapLabelMode(rawValue: mapLabelMode) { state.mapLabelMode = value }
        if let mapFlagPresentation, let value = MapFlagPresentation(rawValue: mapFlagPresentation) {
            state.mapFlagPresentation = value
        }
        if let hideUnmarkedFlags { state.hideUnmarkedFlags = hideUnmarkedFlags }
        if let hideStatusOnBoundaryFlags { state.hideStatusOnBoundaryFlags = hideStatusOnBoundaryFlags }
        if let timeZoneStandardColors { state.timeZoneStandardColors = timeZoneStandardColors }
        state.mapDetailLabels = mapDetailLabels
        if let showAtlasLensSelector { state.showAtlasLensSelector = showAtlasLensSelector }
        state.globeAutoRotate = false
        if let value = GlobeTheme(rawValue: globeTheme) { state.globeTheme = value }
        state.globeThemeOverride = globeThemeOverride
        if let value = Color(hexRGBA: atmosphereColor) { state.atmosphereColor = value }
        state.globeGlowIntensity = globeGlowIntensity
        if let value = AtlasFillStyle(rawValue: atlasFillStyle) { state.atlasFillStyle = value }
        state.showStateFlags = showStateFlags
        state.showPhotoPins = showPhotoPins
        state.photoPinZoom = photoPinZoom
        if let countryFlagMaximumDistance {
            state.countryFlagMaximumDistance = AtlasFlagVisibilityPolicy.clamped(
                countryFlagMaximumDistance)
        }
        if let regionFlagMaximumDistance {
            state.regionFlagMaximumDistance = AtlasFlagVisibilityPolicy.clamped(
                regionFlagMaximumDistance)
        }
        state.wikiInfoEnabled = wikiInfoEnabled
        if let oecInfoEnabled { state.oecInfoEnabled = oecInfoEnabled }
        if let weatherInfoEnabled { state.weatherInfoEnabled = weatherInfoEnabled }
        if let maplightRadius, let value = MaplightRadius(rawValue: maplightRadius) {
            state.maplightRadius = value
        }
        if let maplightGenerationID, let value = UUID(uuidString: maplightGenerationID) {
            state.maplightGenerationID = value
        }
        if let shareMaplightTotalsWithFriends {
            state.shareMaplightTotalsWithFriends = shareMaplightTotalsWithFriends
        }
        state.statesWorldwide = statesWorldwide
        state.statesContinents = Set(statesContinents)
        state.statesCountries = Set(statesCountries)
        state.cardOverrides = cardOverrides
    }

    @MainActor var isFactoryDefault: Bool {
        visitedColor == TravelStatus.visited.defaultAccent.hexRGBA
            && livedColor == TravelStatus.lived.defaultAccent.hexRGBA
            && nextColor == TravelStatus.next.defaultAccent.hexRGBA
            && showAtlasLensSelector != true
            && countMode == CountMode.un.rawValue && transcontinentalChoices.isEmpty
            && (countryCountOverrides == nil
                || countryCountOverrides == WorldCount.defaultOverrides)
            && themeMode == ThemeMode.system.rawValue && mapLabelMode == MapLabelMode.flags.rawValue
            && (mapFlagPresentation ?? MapFlagPresentation.emoji.rawValue)
                == MapFlagPresentation.emoji.rawValue
            && !(hideUnmarkedFlags ?? false)
            && !(hideStatusOnBoundaryFlags ?? false) && !(timeZoneStandardColors ?? false)
            && mapDetailLabels && !globeAutoRotate && globeTheme == GlobeTheme.satellite.rawValue
            && globeThemeOverride == .default
            && atmosphereColor == Color(red: 0.35, green: 0.55, blue: 0.95).hexRGBA
            && globeGlowIntensity == 0.9
            && atlasFillStyle == AtlasFillStyle.fill.rawValue
            && (atlasGranularity ?? AtlasGranularity.countries.rawValue) == AtlasGranularity.countries.rawValue
            && !showStateFlags && showPhotoPins
            && photoPinZoom == 3_500_000 && !wikiInfoEnabled && !(oecInfoEnabled ?? false)
            && (countryFlagMaximumDistance
                ?? AtlasFlagVisibilityPolicy.countryDefaultMaximumDistance)
                == AtlasFlagVisibilityPolicy.countryDefaultMaximumDistance
            && (regionFlagMaximumDistance
                ?? AtlasFlagVisibilityPolicy.regionDefaultMaximumDistance)
                == AtlasFlagVisibilityPolicy.regionDefaultMaximumDistance
            && !(weatherInfoEnabled ?? false) && !statesWorldwide
            && maplightRadius == MaplightRadius.ten.rawValue
            && maplightGenerationID == MaplightDefaults.initialGeneration.uuidString
            && shareMaplightTotalsWithFriends == false
            && statesContinents.isEmpty && Set(statesCountries) == ["US", "CA"] && cardOverrides.isEmpty
    }
}

private struct SyncedRecordSettings: Codable, Equatable {
    var measurementSystem: String
    var altitudeEnabled: Bool
    var maxAltitudeMeters: Double
    var speedEnabled: Bool
    var maxSpeedMetersPerSec: Double
    var excludeScreenshots: Bool
    var excludeEdited: Bool
    var disabledDevices: [String]
    var minCounts: [String: Int]

    init() {
        measurementSystem = RecordSettings.measurementSystem.rawValue
        altitudeEnabled = RecordSettings.altitudeEnabled
        maxAltitudeMeters = RecordSettings.maxAltitudeMeters
        speedEnabled = RecordSettings.speedEnabled
        maxSpeedMetersPerSec = RecordSettings.maxSpeedMetersPerSec
        excludeScreenshots = RecordSettings.excludeScreenshots
        excludeEdited = RecordSettings.excludeEdited
        disabledDevices = RecordSettings.disabledDevices.sorted()
        minCounts = RecordSettings.minCounts
    }

    func apply() {
        if let value = MeasurementSystem(rawValue: measurementSystem) { RecordSettings.measurementSystem = value }
        RecordSettings.altitudeEnabled = altitudeEnabled
        RecordSettings.maxAltitudeMeters = maxAltitudeMeters
        RecordSettings.speedEnabled = speedEnabled
        RecordSettings.maxSpeedMetersPerSec = maxSpeedMetersPerSec
        RecordSettings.excludeScreenshots = excludeScreenshots
        RecordSettings.excludeEdited = excludeEdited
        RecordSettings.disabledDevices = Set(disabledDevices)
        RecordSettings.minCounts = minCounts
    }

    var isFactoryDefault: Bool {
        altitudeEnabled && maxAltitudeMeters == 6000 && speedEnabled
            && maxSpeedMetersPerSec == (300.0 / 3.6) && excludeScreenshots && !excludeEdited
            && disabledDevices.isEmpty && minCounts.isEmpty
    }
}

struct SyncedFeatureSettings: Codable, Equatable {
    var newPlaceLevel: Int
    var constellationIndexEnabled: Bool
    var atlasDigestFrequency: Int
    var memoryNotifyHour: Int
    var memoryNotifyMinute: Int?
    var memoryNotifyWeekdays: [Int]?
    /// Additive in 1.10.3. nil means an older device did not send this preference.
    var memoryExcludeLived: Bool? = nil
    /// Additive in 1.11.10. nil preserves the exact pre-1.11.10 notification wording.
    var memoryLocationStyle: String? = nil
    var memoryCountryStyle: String? = nil
    var memoryIncludeRegion: Bool? = nil
    var memoryYearPlacement: String? = nil
    var memoryYearOrder: String? = nil
    var memoryIncludeMonthAndDay: Bool? = nil
    var memoryMaximumPlaces: Int? = nil
    var stampEditDefault: String?
    /// Additive in 1.10.3. Older payloads default to destination-only presentation.
    var travelHistoryDisplayMode: String? = nil

    init() {
        newPlaceLevel = SyncSettings.newPlaceLevel.rawValue
        constellationIndexEnabled = SyncSettings.constellationIndexEnabled
        atlasDigestFrequency = SyncSettings.atlasDigestFrequency.rawValue
        memoryNotifyHour = SyncSettings.memoryNotifyHour
        memoryNotifyMinute = SyncSettings.memoryNotifyMinute
        memoryNotifyWeekdays = SyncSettings.memoryNotifyWeekdays.sorted()
        memoryExcludeLived = SyncSettings.memoryExcludeLived
        memoryLocationStyle = SyncSettings.memoryLocationStyle.rawValue
        memoryCountryStyle = SyncSettings.memoryCountryStyle.rawValue
        memoryIncludeRegion = SyncSettings.memoryIncludeRegion
        memoryYearPlacement = SyncSettings.memoryYearPlacement.rawValue
        memoryYearOrder = SyncSettings.memoryYearOrder.rawValue
        memoryIncludeMonthAndDay = SyncSettings.memoryIncludeMonthAndDay
        memoryMaximumPlaces = SyncSettings.memoryMaximumPlaces
        stampEditDefault = StampEditSettings.defaultAction?.rawValue
        travelHistoryDisplayMode = SyncSettings.travelHistoryDisplayMode.rawValue
    }

    func apply() {
        if let value = PlaceNotifyLevel(rawValue: newPlaceLevel) { SyncSettings.newPlaceLevel = value }
        SyncSettings.constellationIndexEnabled = constellationIndexEnabled
        if let value = AtlasDigestFrequency(rawValue: atlasDigestFrequency) {
            SyncSettings.atlasDigestFrequency = value
        }
        SyncSettings.memoryNotifyHour = memoryNotifyHour
        if let memoryNotifyMinute { SyncSettings.memoryNotifyMinute = memoryNotifyMinute }
        if let memoryNotifyWeekdays { SyncSettings.memoryNotifyWeekdays = Set(memoryNotifyWeekdays) }
        if let memoryExcludeLived { SyncSettings.memoryExcludeLived = memoryExcludeLived }
        if let memoryLocationStyle,
           let value = OnThisDayLocationStyle(rawValue: memoryLocationStyle) {
            SyncSettings.memoryLocationStyle = value
        }
        if let memoryCountryStyle,
           let value = OnThisDayCountryStyle(rawValue: memoryCountryStyle) {
            SyncSettings.memoryCountryStyle = value
        }
        if let memoryIncludeRegion { SyncSettings.memoryIncludeRegion = memoryIncludeRegion }
        if let memoryYearPlacement,
           let value = OnThisDayYearPlacement(rawValue: memoryYearPlacement) {
            SyncSettings.memoryYearPlacement = value
        }
        if let memoryYearOrder,
           let value = OnThisDayYearOrder(rawValue: memoryYearOrder) {
            SyncSettings.memoryYearOrder = value
        }
        if let memoryIncludeMonthAndDay {
            SyncSettings.memoryIncludeMonthAndDay = memoryIncludeMonthAndDay
        }
        if let memoryMaximumPlaces { SyncSettings.memoryMaximumPlaces = memoryMaximumPlaces }
        StampEditSettings.defaultAction = stampEditDefault.flatMap(StampEditAction.init(rawValue:))
        if let travelHistoryDisplayMode,
           let value = TravelHistoryDisplayMode(rawValue: travelHistoryDisplayMode) {
            SyncSettings.travelHistoryDisplayMode = value
        }
    }

    var isFactoryDefault: Bool {
        newPlaceLevel == PlaceNotifyLevel.countries.rawValue && constellationIndexEnabled
            && atlasDigestFrequency == AtlasDigestFrequency.off.rawValue
            && memoryNotifyHour == SyncSettings.defaultMemoryNotifyHour
            && (memoryNotifyMinute ?? SyncSettings.defaultMemoryNotifyMinute) == SyncSettings.defaultMemoryNotifyMinute
            && Set(memoryNotifyWeekdays ?? Array(SyncSettings.defaultMemoryNotifyWeekdays)) == SyncSettings.defaultMemoryNotifyWeekdays
            && !(memoryExcludeLived ?? false)
            && (memoryLocationStyle ?? OnThisDayLocationStyle.place.rawValue)
                == OnThisDayLocationStyle.place.rawValue
            && (memoryCountryStyle ?? OnThisDayCountryStyle.fullName.rawValue)
                == OnThisDayCountryStyle.fullName.rawValue
            && !(memoryIncludeRegion ?? false)
            && (memoryYearPlacement ?? OnThisDayYearPlacement.summary.rawValue)
                == OnThisDayYearPlacement.summary.rawValue
            && (memoryYearOrder ?? OnThisDayYearOrder.newestFirst.rawValue)
                == OnThisDayYearOrder.newestFirst.rawValue
            && !(memoryIncludeMonthAndDay ?? false)
            && (memoryMaximumPlaces ?? OnThisDayNotificationConfiguration.defaultMaximumPlaces)
                == OnThisDayNotificationConfiguration.defaultMaximumPlaces
            && stampEditDefault == nil
            && (travelHistoryDisplayMode ?? TravelHistoryDisplayMode.destinations.rawValue)
                == TravelHistoryDisplayMode.destinations.rawValue
    }
}

struct SyncedTripPayload: Codable, Equatable {
    var id: UUID
    var stopIDs: [UUID]
    var title: String
    var notes: String
    var startDate: Date?
    var endDate: Date?
    var independentDates: Bool?
    /// Compact cross-device fallback. Optional keeps payloads written before 1.11.16 decodable.
    var coverImageData: Data?
    /// Distinguishes an intentional removal from a legacy payload with no fallback field.
    var coverIsPresent: Bool?
    var coverAssetCloudID: String?
    var coverRemovedAt: Date?
    var coverPosition: TripCoverPosition?
    var hiddenFromHistory: Bool?
    var excludedStopIDs: [UUID]? = nil
    var createdAt: Date
    var updatedAt: Date

    init(_ trip: SavedTrip) {
        id = trip.id; stopIDs = trip.stopIDs; title = trip.title; notes = trip.notes
        startDate = trip.startDate; endDate = trip.endDate
        independentDates = trip.independentDates
        coverImageData = SavedTripCoverSync.fallback(from: trip.coverImageData)
        if trip.coverImageData != nil {
            coverIsPresent = true
        } else if trip.coverRemovedAt != nil {
            coverIsPresent = false
        } else {
            coverIsPresent = nil
        }
        coverAssetCloudID = trip.coverAssetCloudID
        coverRemovedAt = trip.coverRemovedAt
        coverPosition = trip.coverPosition
        hiddenFromHistory = trip.isHiddenFromHistory
        excludedStopIDs = trip.excludedStopIDs
        createdAt = trip.createdAt; updatedAt = trip.updatedAt
    }

    var syncCandidate: SavedTripSyncCandidate {
        SavedTripSyncCandidate(
            trip: SavedTrip(id: id, stopIDs: stopIDs, title: title, notes: notes,
                            startDate: startDate, endDate: endDate,
                            independentDates: independentDates,
                            coverImageData: coverImageData,
                            coverAssetCloudID: coverAssetCloudID,
                            coverRemovedAt: coverRemovedAt,
                            coverPosition: coverPosition,
                            hiddenFromHistory: hiddenFromHistory ?? false,
                            excludedStopIDs: excludedStopIDs ?? [],
                            createdAt: createdAt, updatedAt: updatedAt),
            coverIsPresent: coverIsPresent)
    }

    var trip: SavedTrip { syncCandidate.trip }
}

@MainActor
final class ConfigurationSyncCoordinator {
    static let shared = ConfigurationSyncCoordinator()

    private struct Entry {
        var payload: Data
        var updatedAt: Date
        var isDefault: Bool = false
    }

    private static let seededKey = "sync.configuration.seeded.v1"
    private static let capturedKeysKey = "sync.configuration.capturedKeys.v1"
    private static let preferenceBaselineKey = "sync.configuration.preferenceBaseline.v1"
    private static let preferencePrefix = "settings:preference:"
    private static let displayKey = "settings:display"
    private static let recordKey = "settings:record"
    private static let featureKey = "settings:features"
    private static let placePrefix = "exclude-place:"
    private static let photoExclusionPrefix = "exclude-photo:"
    private static let tripPrefix = "trip:"
    private static let annotationPrefix = "photo-annotation:"
    private static let locationNotePrefix = "photo-location-note:"
    private static let savedSearchPrefix = "photo-saved-search:"
    private static let searchHistoryPrefix = "photo-search-history:"

    private weak var appState: AppState?
    private var context: ModelContext?
    private var captureTask: Task<Void, Never>?
    private(set) var needsForegroundFlush = false
    private(set) var isApplyingRemote = false
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init() {
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    func configure(context: ModelContext, appState: AppState) {
        self.context = context
        self.appState = appState
        guard DataSyncStatus.shared.modelStoreMode == .cloud else { return }
        let needsInitialSeed = !UserDefaults.standard.bool(forKey: Self.seededKey)
        // Existing installations can already hold different local organization on each device.
        // Seed that state before applying imports so each device contributes a candidate to the
        // deterministic resolver instead of silently losing its pre-sync customizations.
        guard captureLocalState(initialSeed: needsInitialSeed, preferencesOnly: !needsInitialSeed) else { return }
        guard reconcileImportedRecords() else { return }
        guard captureLocalState(initialSeed: false) else { return }
        UserDefaults.standard.set(true, forKey: Self.seededKey)
    }

    func scheduleCapture(immediately: Bool = false) {
        guard !isApplyingRemote, DataSyncStatus.shared.modelStoreMode == .cloud else { return }
        captureTask?.cancel()
        if immediately {
            // Persist trip edits/deletion tombstones before an incoming cloud snapshot or
            // termination can restore the previous organization during the debounce window.
            captureLocalState(initialSeed: false)
            return
        }
        captureTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self?.captureLocalState(initialSeed: false)
        }
    }

    func flush() {
        guard !isApplyingRemote else { return }
        captureTask?.cancel()
        needsForegroundFlush = !captureLocalState(initialSeed: false)
    }

    func flushBeforeSuspension(
        begin: () -> BackgroundFileAccessLease = { BackgroundFileAccessLease(name: "mapsake.settings.flush") }
    ) {
        guard DataSyncStatus.shared.modelStoreMode == .cloud, !isApplyingRemote else { return }
        captureTask?.cancel()
        let lease = begin()
        defer { lease.finish() }
        guard lease.isActive else {
            needsForegroundFlush = true
            return
        }
        flush()
    }

    func retryDeferredFlush() {
        if needsForegroundFlush { flush() }
    }

    func cloudImportDidComplete() {
        guard DataSyncStatus.shared.modelStoreMode == .cloud else { return }
        captureTask?.cancel()
        // Preserve an actual local edit before applying a cloud import. An unchanged local
        // snapshot is not an edit, even when the remote winner differs from factory defaults.
        guard captureLocalState(initialSeed: false, preferencesOnly: true) else { return }
        guard reconcileImportedRecords() else { return }
        captureLocalState(initialSeed: false)
    }

    func photoAccessDidChange() {
        #if !os(tvOS) && canImport(Photos)
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return }
        // A grant may arrive long after configuration sync. Retry pending portable
        // references through the same merge path, without manufacturing deletions.
        cloudImportDidComplete()
        #endif
    }

    @discardableResult
    private func captureLocalState(initialSeed: Bool, preferencesOnly: Bool = false) -> Bool {
        guard let context, let appState else { return false }
        // A failed sidecar read is not a user deletion. In particular, never generate trip
        // tombstones from the empty placeholder of an unreadable file during cold launch.
        guard preferencesOnly || SavedTripStore.shared.isReadable else {
            Log.sync.error("Configuration capture paused: saved trips could not be read")
            return false
        }
        let entries = preferencesOnly ? localSettingsEntries(appState: appState) : localEntries(appState: appState)
        guard let records = try? context.fetch(FetchDescriptor<SyncedConfigurationRecord>()) else {
            Log.sync.error("Could not read configuration records; leaving sync state untouched")
            return false
        }
        let winners = winnerMap(records)
        let baseline = UserDefaults.standard.dictionary(forKey: Self.preferenceBaselineKey) as? [String: Data] ?? [:]
        let captured = Set(UserDefaults.standard.stringArray(forKey: Self.capturedKeysKey) ?? [])
        var changed = 0

        for (key, entry) in entries {
            if let record = winners[key], !record.isTombstone,
               Self.payloadsEquivalent(key: key, record.payload, entry.payload) { continue }
            if !initialSeed, !Self.shouldCapturePreference(key: key, payload: entry.payload, baseline: baseline) { continue }
            let isSeed = initialSeed || (key.hasPrefix("settings:") && baseline[key] == nil)
            // Keep edits as separate candidates. Concurrent offline changes can then be resolved
            // by our timestamps and migration flags instead of Core Data's row conflict policy.
            let record = SyncedConfigurationRecord(
                key: key, payload: entry.payload,
                updatedAt: isSeed ? entry.updatedAt : .now,
                isInitialSeed: isSeed, isDefaultValue: entry.isDefault)
            context.insert(record)
            changed += 1
        }

        if !initialSeed && !preferencesOnly {
            for key in captured.subtracting(entries.keys) where !key.hasPrefix(Self.preferencePrefix) {
                if winners[key]?.isTombstone == true { continue }
                let record = SyncedConfigurationRecord(
                    key: key, payload: nil, isDeleted: true,
                    isInitialSeed: false, isDefaultValue: false)
                context.insert(record)
                changed += 1
            }
        }

        do {
            if changed > 0 || context.hasChanges {
                try context.save()
                Log.sync.info("Configuration sync queued \(changed, privacy: .public) local change(s)")
                Log.feature("configuration.capture", "queued", count: changed)
            }
            // Never advance the baseline after a failed save; the pending edit must be retried.
            if !preferencesOnly {
                // Older builds use this ledger to tombstone keys absent from their localEntries.
                // Portable preferences always carry an explicit value/default, so they need no
                // deletion ledger. Excluding them keeps downgrade/upgrade cycles non-destructive.
                let keys = entries.keys.filter { !$0.hasPrefix(Self.preferencePrefix) }.sorted()
                if UserDefaults.standard.stringArray(forKey: Self.capturedKeysKey) != keys {
                    UserDefaults.standard.set(keys, forKey: Self.capturedKeysKey)
                }
            }
            rememberPreferenceBaseline(entries)
            return true
        } catch {
            Log.sync.error("Configuration sync save failed: \(error.localizedDescription, privacy: .public)")
            Log.feature("configuration.capture", "failed", error: error)
            return false
        }
    }

    private func reconcileImportedRecords() -> Bool {
        guard let context, let appState else { return false }
        guard let records = try? context.fetch(FetchDescriptor<SyncedConfigurationRecord>()) else { return false }
        guard !records.isEmpty else { return true }
        let winners = Self.resolvedWinners(records)
        // Reconcile even when the record IDs are unchanged. A photo's local identifier can
        // become available after its configuration arrives; caching only winner IDs would
        // permanently skip those annotations on a newly restored device.
        isApplyingRemote = true
        defer { isApplyingRemote = false }

        let oldRecordSettings = SyncedRecordSettings()
        let oldBlacklist = RecordSettings.blacklist

        if let record = winners[Self.displayKey], !record.isTombstone,
           let value = decode(SyncedDisplaySettings.self, record.payload) { value.apply(to: appState) }
        if let record = winners[Self.recordKey], !record.isTombstone,
           let value = decode(SyncedRecordSettings.self, record.payload) { value.apply() }
        if let record = winners[Self.featureKey], !record.isTombstone,
           let value = decode(SyncedFeatureSettings.self, record.payload) { value.apply() }
        applyPortablePreferences(winners, appState: appState)

        applyPlaceExclusions(winners)
        applyPhotoExclusions(winners)
        applyTrips(winners)
        applyPhotoLibrary(winners)

        do {
            if context.hasChanges { try context.save() }
            rememberPreferenceBaseline(localSettingsEntries(appState: appState))
            Log.sync.info("Applied \(winners.count, privacy: .public) synced configuration value(s) without deleting historical candidates")
            Log.feature("configuration.reconcile", "applied", count: winners.count)
        } catch {
            Log.sync.error("Configuration reconciliation save failed: \(error.localizedDescription, privacy: .public)")
            Log.feature("configuration.reconcile", "failed", error: error)
            return false
        }

        NotificationCenter.default.post(name: .configurationSyncDidApply, object: nil)
        if SyncedRecordSettings() != oldRecordSettings || RecordSettings.blacklist != oldBlacklist {
            PhotoIndexCoordinator.filtersDidChange(reason: "iCloud configuration import")
        }
        BackgroundSyncService.shared.schedule()
        BackgroundSyncService.shared.scheduleMemoryNotification()
        return true
    }

    private func localEntries(appState: AppState) -> [String: Entry] {
        var out = localSettingsEntries(appState: appState)
        let now = Date.now

        for (key, name) in RecordSettings.blacklist {
            if let data = encode(name) { out[Self.placePrefix + key] = Entry(payload: data, updatedAt: now) }
        }
        for id in PhotoMetadataStore.portableExcludedAssetIDs() {
            if let data = encode(id) { out[Self.photoExclusionPrefix + id] = Entry(payload: data, updatedAt: now) }
        }
        for trip in SavedTripStore.shared.trips {
            let value = SyncedTripPayload(trip)
            if let data = encode(value) { out[Self.tripPrefix + trip.id.uuidString] = Entry(payload: data, updatedAt: trip.updatedAt) }
        }

        let library = PhotoLibraryUserStore.shared.backupSnapshot
        for (assetID, annotation) in library.photos {
            guard let portable = Self.portablePhotoID(assetID: assetID, cloudIdentifier: annotation.cloudIdentifier),
                  let data = encode(annotation) else { continue }
            out[Self.annotationPrefix + portable] = Entry(payload: data, updatedAt: annotation.updatedAt)
        }
        for (key, note) in library.locationNotes {
            if let data = encode(note) { out[Self.locationNotePrefix + key] = Entry(payload: data, updatedAt: now) }
        }
        for search in library.savedSearches {
            if let data = encode(search) { out[Self.savedSearchPrefix + search.id.uuidString] = Entry(payload: data, updatedAt: search.createdAt) }
        }
        for history in library.searchHistory {
            if let data = encode(history) { out[Self.searchHistoryPrefix + history.id.uuidString] = Entry(payload: data, updatedAt: history.searchedAt) }
        }
        return out
    }

    /// Additive preference-only records reuse the existing CloudKit schema. Do not include
    /// security secrets, device photo automation, permission prompts, or private travel content.
    static var portablePreferenceKeys: Set<String> {
        let groups = SettingsSafetyCatalog.features.filter { ["photoRoutes", "widgets", "accessibility"].contains($0.id) }
        return Set(groups.flatMap(\.preferenceKeys)).union([
            WorldClockFavorites.defaultsKey, WorldClockFavorites.orderDefaultsKey,
            "worldClock.atlasFavoritesFirst", "weather.temperatureUnit", BelowHorizonStyle.defaultsKey,
        ])
    }

    static func shouldCapturePreference(key: String, payload: Data, baseline: [String: Data]) -> Bool {
        !key.hasPrefix("settings:") || baseline[key] != payload
    }

    /// Old clients encoded unordered search-filter sets in arbitrary array order. Compare only
    /// those known sets semantically. Retain unknown fields and EVERY other array's order; never
    /// decode/re-encode a typed model here, which could discard future-version fields.
    static func payloadsEquivalent(key: String, _ lhs: Data?, _ rhs: Data?) -> Bool {
        if lhs == rhs { return true }
        guard key.hasPrefix(savedSearchPrefix) || key.hasPrefix(searchHistoryPrefix),
              let lhs, let rhs,
              let left = canonicalSearchPayload(lhs), let right = canonicalSearchPayload(rhs) else { return false }
        return left == right
    }

    private static func canonicalSearchPayload(_ data: Data) -> Data? {
        guard var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              var filters = object["filters"] as? [String: Any] else { return nil }
        for key in ["cameras", "tags", "colorLabels"] where filters[key] != nil {
            guard let values = filters[key] as? [String] else { return nil }
            filters[key] = values.sorted()
        }
        object["filters"] = filters
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    private func rememberPreferenceBaseline(_ entries: [String: Entry]) {
        let baseline = entries.filter { $0.key.hasPrefix("settings:") }.mapValues(\.payload)
        guard UserDefaults.standard.dictionary(forKey: Self.preferenceBaselineKey) as? [String: Data] != baseline else { return }
        UserDefaults.standard.set(baseline, forKey: Self.preferenceBaselineKey)
    }

    private func localSettingsEntries(appState: AppState) -> [String: Entry] {
        var out: [String: Entry] = [:]
        let now = Date.now
        let display = SyncedDisplaySettings(appState)
        let record = SyncedRecordSettings()
        let features = SyncedFeatureSettings()
        if let data = encode(display) { out[Self.displayKey] = Entry(payload: data, updatedAt: now, isDefault: display.isFactoryDefault) }
        if let data = encode(record) { out[Self.recordKey] = Entry(payload: data, updatedAt: now, isDefault: record.isFactoryDefault) }
        if let data = encode(features) { out[Self.featureKey] = Entry(payload: data, updatedAt: now, isDefault: features.isFactoryDefault) }
        let effective: [String: Any] = [
            BelowHorizonStyle.defaultsKey: UserDefaults.standard.string(forKey: BelowHorizonStyle.defaultsKey) ?? BelowHorizonStyle.dim.rawValue,
            "map.photoRoutes": appState.showPhotoRoutes,
            "map.photoRoutes.grouping": appState.photoRouteGroupingMode.rawValue,
            "map.photoRoutes.line": appState.photoRouteLineStyle.rawValue,
            "map.photoRoutes.arrow": appState.photoRouteArrowStyle.rawValue,
            "map.photoRoutes.label": appState.photoRouteLabelStyle.rawValue,
            "map.photoRoutes.gap": appState.photoRouteMaximumGap.rawValue,
            "map.photoRoutes.maxDistanceMeters": appState.photoRouteMaximumDistanceMeters,
            "map.photoRoutes.color": appState.photoRouteColor.hexRGBA,
            "map.photoRoutes.shading": appState.photoRouteDirectionShading,
            "map.photoRoutes.width": appState.photoRouteLineWidth,
            "weather.temperatureUnit": appState.weatherTemperatureUnit.rawValue,
            WorldClockFavorites.defaultsKey: UserDefaults.standard.stringArray(forKey: WorldClockFavorites.defaultsKey) ?? [],
            WorldClockFavorites.orderDefaultsKey: UserDefaults.standard.string(forKey: WorldClockFavorites.orderDefaultsKey) ?? WorldClockFavoriteOrder.westToEast.rawValue,
            "worldClock.atlasFavoritesFirst": UserDefaults.standard.object(forKey: "worldClock.atlasFavoritesFirst") as? Bool ?? true,
            WidgetCustomizationStore.defaultsKey: UserDefaults.standard.data(forKey: WidgetCustomizationStore.defaultsKey)
                ?? encode(WidgetCustomizationPreferences.default) ?? Data(),
        ]
        for feature in SettingsSafetyCatalog.features {
            for key in feature.preferenceKeys.intersection(Self.portablePreferenceKeys) {
                let value = effective[key] ?? UserDefaults.standard.object(forKey: key)
                    ?? Self.accessibilityDefault(key)
                let exported = try? SettingsSafetyCatalog.exportPayload(
                    featureID: feature.id, values: [key: value])
                guard let data = try? JSONSerialization.data(withJSONObject:
                    ["value": exported?[key] ?? NSNull()], options: [.sortedKeys]) else { continue }
                out[Self.preferencePrefix + key] = Entry(payload: data, updatedAt: now,
                    isDefault: !SettingsSafetyCatalog.differsFromDefault(key))
            }
        }
        return out
    }

    private static func accessibilityDefault(_ key: String) -> Bool {
        ["settings.accessibility.mapAnimation", "settings.accessibility.confetti",
         "settings.accessibility.haptics", "settings.accessibility.autoRotation",
         "settings.accessibility.routeMotion"].contains(key)
    }

    private func applyPortablePreferences(_ winners: [String: SyncedConfigurationRecord], appState: AppState) {
        var restored: [String: Any] = [:]
        for key in Self.portablePreferenceKeys {
            guard let record = winners[Self.preferencePrefix + key], !record.isTombstone,
                  let payload = record.payload,
                  let envelope = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
                  let raw = envelope["value"] else { continue }
            if raw is NSNull {
                if UserDefaults.standard.object(forKey: key) != nil {
                    UserDefaults.standard.removeObject(forKey: key)
                    UserDefaults.standard.removeObject(forKey: "export.lastSignature")
                }
            } else if let value = try? SettingsPreferenceImport.validatedValue(raw, for: key) {
                guard UserDefaults.standard.object(forKey: key) as? NSObject != value as? NSObject else { continue }
                UserDefaults.standard.set(value, forKey: key)
                restored[key] = value
            }
        }
        appState.applyRestoredPreferences(restored)
        if !restored.isEmpty { UserDefaults.standard.removeObject(forKey: "export.lastSignature") }
    }

    private func applyPlaceExclusions(_ winners: [String: SyncedConfigurationRecord]) {
        var blacklist = RecordSettings.blacklist
        for (key, record) in winners where key.hasPrefix(Self.placePrefix) {
            let logical = String(key.dropFirst(Self.placePrefix.count))
            if record.isTombstone { blacklist[logical] = nil }
            else if let name = decode(String.self, record.payload) { blacklist[logical] = name }
        }
        RecordSettings.blacklist = blacklist
    }

    private func applyPhotoExclusions(_ winners: [String: SyncedConfigurationRecord]) {
        var active = Set<String>(), removed = Set<String>()
        for (key, record) in winners where key.hasPrefix(Self.photoExclusionPrefix) {
            let id = String(key.dropFirst(Self.photoExclusionPrefix.count))
            if record.isTombstone { removed.insert(id) } else { active.insert(id) }
        }
        PhotoMetadataStore.applySyncedExcludedAssetIDs(active: active, removed: removed)
    }

    private func applyTrips(_ winners: [String: SyncedConfigurationRecord]) {
        var active: [SavedTripSyncCandidate] = [], deletedAt: [UUID: Date] = [:]
        for (key, record) in winners where key.hasPrefix(Self.tripPrefix) {
            let raw = String(key.dropFirst(Self.tripPrefix.count))
            guard let id = UUID(uuidString: raw) else { continue }
            if record.isTombstone { deletedAt[id] = record.updatedAt }
            else if let value = decode(SyncedTripPayload.self, record.payload) {
                active.append(value.syncCandidate)
            }
        }
        SavedTripStore.shared.mergeSynced(active, deletedAt: deletedAt)
    }

    private func applyPhotoLibrary(_ winners: [String: SyncedConfigurationRecord]) {
        var annotations: [String: PhotoUserAnnotation] = [:]
        var deletedAnnotations: [String: Date] = [:]
        var locationNotes: [String: String] = [:]
        var deletedLocationNotes = Set<String>()
        var savedSearches: [PhotoSavedSearch] = []
        var deletedSavedSearches = Set<UUID>()
        var history: [PhotoSearchHistoryEntry] = []
        var deletedHistory = Set<UUID>()

        let annotationRecords = winners.filter { $0.key.hasPrefix(Self.annotationPrefix) }
        let photoIDs = annotationRecords.keys.map { String($0.dropFirst(Self.annotationPrefix.count)) }
        let resolved = Self.resolvePortablePhotoIDs(photoIDs)
        for (key, record) in annotationRecords {
            let portable = String(key.dropFirst(Self.annotationPrefix.count))
            if record.isTombstone { deletedAnnotations[portable] = record.updatedAt; continue }
            guard let localID = resolved[portable], var value = decode(PhotoUserAnnotation.self, record.payload) else { continue }
            if value.cloudIdentifier == nil, portable.hasPrefix("photos:") {
                value.cloudIdentifier = String(portable.dropFirst("photos:".count))
            }
            annotations[localID] = value
        }
        for (key, record) in winners where key.hasPrefix(Self.locationNotePrefix) {
            let logical = String(key.dropFirst(Self.locationNotePrefix.count))
            if record.isTombstone { deletedLocationNotes.insert(logical) }
            else if let note = decode(String.self, record.payload) { locationNotes[logical] = note }
        }
        for (key, record) in winners where key.hasPrefix(Self.savedSearchPrefix) {
            let raw = String(key.dropFirst(Self.savedSearchPrefix.count))
            guard let id = UUID(uuidString: raw) else { continue }
            if record.isTombstone { deletedSavedSearches.insert(id) }
            else if let value = decode(PhotoSavedSearch.self, record.payload) { savedSearches.append(value) }
        }
        for (key, record) in winners where key.hasPrefix(Self.searchHistoryPrefix) {
            let raw = String(key.dropFirst(Self.searchHistoryPrefix.count))
            guard let id = UUID(uuidString: raw) else { continue }
            if record.isTombstone { deletedHistory.insert(id) }
            else if let value = decode(PhotoSearchHistoryEntry.self, record.payload) { history.append(value) }
        }
        PhotoLibraryUserStore.shared.applySynced(
            annotations: annotations, deletedAnnotationPortableIDs: deletedAnnotations,
            locationNotes: locationNotes, deletedLocationNoteKeys: deletedLocationNotes,
            savedSearches: savedSearches, deletedSavedSearchIDs: deletedSavedSearches,
            searchHistory: history, deletedSearchHistoryIDs: deletedHistory)
    }

    private func winnerMap(_ records: [SyncedConfigurationRecord]) -> [String: SyncedConfigurationRecord] {
        Self.resolvedWinners(records)
    }

    static func resolvedWinners(
        _ records: [SyncedConfigurationRecord]
    ) -> [String: SyncedConfigurationRecord] {
        Log.measure("configuration.resolveWinners") {
            var winners: [String: SyncedConfigurationRecord] = [:]
            for record in records {
                let key = record.key
                if let best = winners[key], !prefers(record, over: best) { continue }
                winners[key] = record
            }
            return winners
        }
    }

    static func preferredRecord(_ records: [SyncedConfigurationRecord]) -> SyncedConfigurationRecord? {
        guard let first = records.first else { return nil }
        return records.dropFirst().reduce(first) { best, candidate in
            prefers(candidate, over: best) ? candidate : best
        }
    }

    private static func prefers(_ lhs: SyncedConfigurationRecord, over rhs: SyncedConfigurationRecord) -> Bool {
        if lhs.isInitialSeed != rhs.isInitialSeed { return !lhs.isInitialSeed }
        if lhs.isInitialSeed, lhs.isDefaultValue != rhs.isDefaultValue { return !lhs.isDefaultValue }
        if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
        return lhs.id.uuidString > rhs.id.uuidString
    }

    private func encode<T: Encodable>(_ value: T) -> Data? { try? encoder.encode(value) }
    private func decode<T: Decodable>(_ type: T.Type, _ data: Data?) -> T? {
        guard let data else { return nil }
        return try? decoder.decode(type, from: data)
    }

    private static func portablePhotoID(assetID: String, cloudIdentifier: String?) -> String? {
        if assetID.contains(":"), !assetID.hasPrefix("photos:") { return assetID }
        guard let cloudIdentifier, !cloudIdentifier.isEmpty else { return nil }
        return "photos:\(cloudIdentifier)"
    }

    private static func resolvePortablePhotoIDs(_ ids: [String]) -> [String: String] {
        var result: [String: String] = [:]
        for id in ids where !id.hasPrefix("photos:") { result[id] = id }
        #if canImport(Photos)
        let pairs = ids.compactMap { id -> (String, PHCloudIdentifier)? in
            guard id.hasPrefix("photos:") else { return nil }
            return (id, PHCloudIdentifier(stringValue: String(id.dropFirst("photos:".count))))
        }
        let mapping = PhotoIdentifierMapping.localIdentifiers(for: pairs.map(\.1))
        for (portable, cloud) in pairs {
            if case .success(let localID)? = mapping[cloud] { result[portable] = localID }
        }
        #endif
        return result
    }
}
