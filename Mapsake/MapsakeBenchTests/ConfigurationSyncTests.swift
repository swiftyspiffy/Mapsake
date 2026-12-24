//
//  ConfigurationSyncTests.swift
//  MapsakeBenchTests
//

import XCTest
@testable import Mapsake

@MainActor
final class ConfigurationSyncTests: XCTestCase {
    func testFlagVisibilityPreferenceRoundTripsWithoutChangingLegacyInstalls() throws {
        let defaults = UserDefaults.standard
        let priorStored = defaults.object(forKey: "map.hideUnmarkedFlags")
        let state = BenchWorld.appState
        let priorValue = state.hideUnmarkedFlags
        defer {
            state.hideUnmarkedFlags = priorValue
            if let priorStored { defaults.set(priorStored, forKey: "map.hideUnmarkedFlags") }
            else { defaults.removeObject(forKey: "map.hideUnmarkedFlags") }
        }

        state.hideUnmarkedFlags = true
        let encoded = try JSONEncoder().encode(SyncedDisplaySettings(state))
        let current = try JSONDecoder().decode(SyncedDisplaySettings.self, from: encoded)
        XCTAssertEqual(current.hideUnmarkedFlags, true)

        state.hideUnmarkedFlags = false
        current.apply(to: state)
        XCTAssertTrue(state.hideUnmarkedFlags)

        let json = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        let legacyJSON = json
            .replacingOccurrences(of: #""hideUnmarkedFlags":true,"#, with: "")
            .replacingOccurrences(of: #", "hideUnmarkedFlags":true"#, with: "")
            .replacingOccurrences(of: #","hideUnmarkedFlags":true"#, with: "")
        let legacy = try JSONDecoder().decode(
            SyncedDisplaySettings.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(legacy.hideUnmarkedFlags)
        state.hideUnmarkedFlags = true
        legacy.apply(to: state)
        XCTAssertTrue(state.hideUnmarkedFlags,
                      "an old synced payload must not erase the new display preference")
    }

    func testLegacyDisplayPayloadDoesNotOverwriteNewOECChoice() throws {
        let defaults = UserDefaults.standard
        let priorEnabled = defaults.object(forKey: "oec.enabled")

        // The benchmark host owns this process-lifetime AppState. Constructing a temporary
        // @MainActor @Observable AppState under optimized XCTest currently trips a Swift runtime
        // deinit bug; using the host state also better matches production configuration apply.
        let state = BenchWorld.appState
        let priorStateEnabled = state.oecInfoEnabled
        defer {
            state.oecInfoEnabled = priorStateEnabled
            if let priorEnabled { defaults.set(priorEnabled, forKey: "oec.enabled") }
            else { defaults.removeObject(forKey: "oec.enabled") }
        }
        state.oecInfoEnabled = true
        let currentData = try JSONEncoder().encode(SyncedDisplaySettings(state))
        let currentJSON = try XCTUnwrap(String(data: currentData, encoding: .utf8))
        let legacyJSON = currentJSON
            .replacingOccurrences(of: #""oecInfoEnabled":true,"#, with: "")
            .replacingOccurrences(of: #","oecInfoEnabled":true"#, with: "")
        XCTAssertFalse(legacyJSON.contains("oecInfoEnabled"))
        let legacyData = Data(legacyJSON.utf8)
        let decoded = try JSONDecoder().decode(SyncedDisplaySettings.self, from: legacyData)
        XCTAssertNil(decoded.oecInfoEnabled)

        state.oecInfoEnabled = true
        decoded.apply(to: state)

        XCTAssertTrue(state.oecInfoEnabled)
    }

    func testLegacyDisplayPayloadDoesNotOverwriteNewWeatherChoice() throws {
        let defaults = UserDefaults.standard
        let priorEnabled = defaults.object(forKey: "weather.enabled")
        let state = BenchWorld.appState
        let priorStateEnabled = state.weatherInfoEnabled
        defer {
            state.weatherInfoEnabled = priorStateEnabled
            if let priorEnabled { defaults.set(priorEnabled, forKey: "weather.enabled") }
            else { defaults.removeObject(forKey: "weather.enabled") }
        }
        state.weatherInfoEnabled = true
        let currentData = try JSONEncoder().encode(SyncedDisplaySettings(state))
        let currentJSON = try XCTUnwrap(String(data: currentData, encoding: .utf8))
        let legacyJSON = currentJSON
            .replacingOccurrences(of: #""weatherInfoEnabled":true,"#, with: "")
            .replacingOccurrences(of: #","weatherInfoEnabled":true"#, with: "")
        XCTAssertFalse(legacyJSON.contains("weatherInfoEnabled"))
        let decoded = try JSONDecoder().decode(
            SyncedDisplaySettings.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(decoded.weatherInfoEnabled)

        state.weatherInfoEnabled = true
        decoded.apply(to: state)

        XCTAssertTrue(state.weatherInfoEnabled)
    }

    func testFeatureSettingsPayloadDoesNotExportDeviceLocalImportAutomation() throws {
        let oldPhotos = SyncSettings.photosEnabled
        let oldImmich = SyncSettings.immichEnabled
        let oldNomads = SyncSettings.nomadsEnabled
        defer {
            SyncSettings.photosEnabled = oldPhotos
            SyncSettings.immichEnabled = oldImmich
            SyncSettings.nomadsEnabled = oldNomads
        }
        SyncSettings.photosEnabled = true
        SyncSettings.immichEnabled = true
        SyncSettings.nomadsEnabled = true

        let data = try JSONEncoder().encode(SyncedFeatureSettings())
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertNil(payload["photosEnabled"])
        XCTAssertNil(payload["immichEnabled"])
        XCTAssertNil(payload["nomadsEnabled"])
    }

    func testLegacyRemoteFeaturePayloadDoesNotEnableDeviceLocalImportAutomation() throws {
        let oldPhotos = SyncSettings.photosEnabled
        let oldImmich = SyncSettings.immichEnabled
        let oldNomads = SyncSettings.nomadsEnabled
        let oldExcludeLived = SyncSettings.memoryExcludeLived
        defer {
            SyncSettings.photosEnabled = oldPhotos
            SyncSettings.immichEnabled = oldImmich
            SyncSettings.nomadsEnabled = oldNomads
            SyncSettings.memoryExcludeLived = oldExcludeLived
        }
        SyncSettings.photosEnabled = false
        SyncSettings.immichEnabled = false
        SyncSettings.nomadsEnabled = false
        SyncSettings.memoryExcludeLived = true

        let legacyPayload = Data(#"""
        {
            "photosEnabled": true,
            "immichEnabled": true,
            "nomadsEnabled": true,
            "newPlaceLevel": 1,
            "constellationIndexEnabled": true,
            "atlasDigestFrequency": 0,
            "memoryNotifyHour": 9,
            "stampEditDefault": null
        }
        """#.utf8)
        let decoded = try JSONDecoder().decode(SyncedFeatureSettings.self, from: legacyPayload)
        XCTAssertNil(decoded.memoryExcludeLived)
        decoded.apply()

        XCTAssertFalse(SyncSettings.photosEnabled)
        XCTAssertFalse(SyncSettings.immichEnabled)
        XCTAssertFalse(SyncSettings.nomadsEnabled)
        XCTAssertTrue(SyncSettings.memoryExcludeLived,
                      "an old synced payload must not erase the new local preference")
    }

    func testLegacyFeaturePayloadPreservesOnThisDayWordingPreferences() throws {
        let oldConfiguration = SyncSettings.memoryNotificationConfiguration
        defer {
            SyncSettings.memoryLocationStyle = oldConfiguration.locationStyle
            SyncSettings.memoryCountryStyle = oldConfiguration.countryStyle
            SyncSettings.memoryIncludeRegion = oldConfiguration.includeRegion
            SyncSettings.memoryYearPlacement = oldConfiguration.yearPlacement
            SyncSettings.memoryYearOrder = oldConfiguration.yearOrder
            SyncSettings.memoryIncludeMonthAndDay = oldConfiguration.includeMonthAndDay
            SyncSettings.memoryMaximumPlaces = oldConfiguration.maximumPlaces
        }
        let expected = OnThisDayNotificationConfiguration(
            locationStyle: .cityAndCountry,
            countryStyle: .twoLetterCode,
            includeRegion: true,
            yearPlacement: .afterEachPlace,
            yearOrder: .oldestFirst,
            includeMonthAndDay: true,
            maximumPlaces: 10
        )
        SyncSettings.memoryLocationStyle = expected.locationStyle
        SyncSettings.memoryCountryStyle = expected.countryStyle
        SyncSettings.memoryIncludeRegion = expected.includeRegion
        SyncSettings.memoryYearPlacement = expected.yearPlacement
        SyncSettings.memoryYearOrder = expected.yearOrder
        SyncSettings.memoryIncludeMonthAndDay = expected.includeMonthAndDay
        SyncSettings.memoryMaximumPlaces = expected.maximumPlaces

        var legacyObject = try XCTUnwrap(
            JSONSerialization.jsonObject(
                with: JSONEncoder().encode(SyncedFeatureSettings())
            ) as? [String: Any]
        )
        for key in [
            "memoryLocationStyle", "memoryCountryStyle", "memoryIncludeRegion",
            "memoryYearPlacement", "memoryYearOrder", "memoryIncludeMonthAndDay",
            "memoryMaximumPlaces"
        ] {
            legacyObject.removeValue(forKey: key)
        }
        let legacyPayload = try JSONSerialization.data(withJSONObject: legacyObject)
        let decoded = try JSONDecoder().decode(SyncedFeatureSettings.self, from: legacyPayload)
        XCTAssertNil(decoded.memoryLocationStyle)
        XCTAssertNil(decoded.memoryCountryStyle)
        XCTAssertNil(decoded.memoryIncludeRegion)
        XCTAssertNil(decoded.memoryYearPlacement)
        XCTAssertNil(decoded.memoryYearOrder)
        XCTAssertNil(decoded.memoryIncludeMonthAndDay)
        XCTAssertNil(decoded.memoryMaximumPlaces)

        decoded.apply()

        XCTAssertEqual(SyncSettings.memoryNotificationConfiguration, expected,
                       "an older device must not erase newer notification wording choices")
    }

    func testRealEditWinsInitialMigrationEvenWhenOlder() throws {
        let initial = SyncedConfigurationRecord(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
            key: "settings:display", payload: Data("initial".utf8),
            updatedAt: Date(timeIntervalSince1970: 200), isInitialSeed: true)
        let edit = SyncedConfigurationRecord(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!,
            key: "settings:display", payload: Data("edit".utf8),
            updatedAt: Date(timeIntervalSince1970: 100), isInitialSeed: false)

        XCTAssertEqual(ConfigurationSyncCoordinator.preferredRecord([initial, edit])?.id, edit.id)
    }

    func testNonDefaultInitialMigrationWinsFreshDeviceDefaults() throws {
        let customized = SyncedConfigurationRecord(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
            key: "settings:display", payload: Data("custom".utf8),
            updatedAt: Date(timeIntervalSince1970: 100), isInitialSeed: true,
            isDefaultValue: false)
        let defaults = SyncedConfigurationRecord(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!,
            key: "settings:display", payload: Data("default".utf8),
            updatedAt: Date(timeIntervalSince1970: 200), isInitialSeed: true,
            isDefaultValue: true)

        XCTAssertEqual(ConfigurationSyncCoordinator.preferredRecord([customized, defaults])?.id,
                       customized.id)
    }

    func testConfigurationMerge() throws {
        guard BenchTiers.includes(.small) else { throw XCTSkip("small tier disabled") }
        let epoch = Date(timeIntervalSince1970: 1_700_000_000)
        var records: [SyncedConfigurationRecord] = []
        records.reserveCapacity(2_000)
        for index in 0..<1_000 {
            let key = "photo-annotation:\(index)"
            records.append(SyncedConfigurationRecord(
                key: key, payload: Data("old-\(index)".utf8), updatedAt: epoch))
            records.append(SyncedConfigurationRecord(
                key: key, payload: Data("new-\(index)".utf8),
                updatedAt: epoch.addingTimeInterval(1)))
        }

        var winners: [String: SyncedConfigurationRecord] = [:]
        let result = Bench.measure(
            "configurationSync.merge@small", op: "configurationSync.merge", tier: .small,
            iterations: 15
        ) {
            winners = ConfigurationSyncCoordinator.resolvedWinners(records)
        }

        XCTAssertEqual(winners.count, 1_000)
        XCTAssertTrue(winners.values.allSatisfy {
            String(data: $0.payload ?? Data(), encoding: .utf8)?.hasPrefix("new-") == true
        })
        XCTAssertGreaterThanOrEqual(result.median, 0)
    }

    func testSavedTripDecodesBackupFromBeforePhotoIdentifiers() throws {
        struct LegacyTrip: Encodable {
            var id: UUID
            var stopIDs: [UUID]
            var title: String
            var notes: String
            var startDate: Date?
            var endDate: Date?
            var coverImageData: Data?
            var createdAt: Date
            var updatedAt: Date
        }
        let legacy = LegacyTrip(
            id: UUID(), stopIDs: [UUID()], title: "Legacy", notes: "Before cover references",
            startDate: nil, endDate: nil, coverImageData: Data([1, 2, 3]),
            createdAt: Date(timeIntervalSince1970: 100), updatedAt: Date(timeIntervalSince1970: 200))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let decoded = try decoder.decode(SavedTrip.self, from: encoder.encode(legacy))

        XCTAssertEqual(decoded.title, legacy.title)
        XCTAssertEqual(decoded.coverImageData, legacy.coverImageData)
        XCTAssertNil(decoded.coverAssetLocalID)
        XCTAssertNil(decoded.coverAssetCloudID)
        XCTAssertFalse(decoded.isHiddenFromHistory)
    }

    func testTripCoverFramingRoundTripsThroughCloudPayload() throws {
        let position = TripCoverPosition(
            focalX: 0.18, focalY: 0.73, zoom: 2.4,
            quarterTurns: 1, straightenDegrees: 14.25
        )
        let original = SavedTrip(
            stopIDs: [UUID()],
            coverAssetCloudID: "cloud-cover",
            coverPosition: position
        )

        let decoded = try JSONDecoder().decode(
            SyncedTripPayload.self,
            from: JSONEncoder().encode(SyncedTripPayload(original))
        ).trip

        XCTAssertEqual(decoded.coverAssetCloudID, "cloud-cover")
        XCTAssertEqual(decoded.coverPosition, position)
        XCTAssertNil(decoded.coverImageData)
    }

    func testTripCoverFallbackRoundTripsWhenPhotosCloudIdentifierIsUnavailable() throws {
        let stopIDs = [UUID(), UUID()]
        let cover = Data([0xFF, 0xD8, 0xFF, 0xD9])
        let original = SavedTrip(
            stopIDs: stopIDs,
            title: "Sample iPad trip",
            notes: "Keep every user-authored field",
            startDate: Date(timeIntervalSince1970: 1_700_000_000),
            endDate: Date(timeIntervalSince1970: 1_700_086_400),
            coverImageData: cover,
            coverAssetLocalID: "device-only-photo-id",
            coverAssetCloudID: nil,
            coverPosition: TripCoverPosition(focalX: 0.2, focalY: 0.8, zoom: 1.7),
            excludedStopIDs: [stopIDs[1]])

        let payload = SyncedTripPayload(original)
        let decoded = try JSONDecoder().decode(
            SyncedTripPayload.self, from: JSONEncoder().encode(payload))
        let restored = decoded.syncCandidate.trip

        XCTAssertTrue(decoded.syncCandidate.coverIsPresent == true)
        XCTAssertEqual(restored.coverImageData, cover)
        XCTAssertNil(restored.coverAssetLocalID, "Photos local identifiers never cross devices")
        XCTAssertNil(restored.coverAssetCloudID)
        XCTAssertEqual(restored.stopIDs, original.stopIDs)
        XCTAssertEqual(restored.title, original.title)
        XCTAssertEqual(restored.notes, original.notes)
        XCTAssertEqual(restored.startDate, original.startDate)
        XCTAssertEqual(restored.endDate, original.endDate)
        XCTAssertEqual(restored.coverPosition, original.coverPosition)
        XCTAssertEqual(restored.excludedStopIDs, original.excludedStopIDs)
    }

    func testTripCoverSyncPayloadRemainsBackwardCompatibleBeforeFallbackField() throws {
        struct LegacyPayload: Encodable {
            var id: UUID
            var stopIDs: [UUID]
            var title: String
            var notes: String
            var startDate: Date?
            var endDate: Date?
            var coverAssetCloudID: String?
            var coverPosition: TripCoverPosition?
            var hiddenFromHistory: Bool?
            var excludedStopIDs: [UUID]?
            var createdAt: Date
            var updatedAt: Date
        }
        let legacy = LegacyPayload(
            id: UUID(), stopIDs: [UUID()], title: "Legacy", notes: "Preserve",
            startDate: nil, endDate: nil, coverAssetCloudID: "cloud-legacy",
            coverPosition: .centered, hiddenFromHistory: false, excludedStopIDs: nil,
            createdAt: Date(timeIntervalSince1970: 10),
            updatedAt: Date(timeIntervalSince1970: 20))

        let decoded = try JSONDecoder().decode(
            SyncedTripPayload.self, from: JSONEncoder().encode(legacy))

        XCTAssertNil(decoded.syncCandidate.coverIsPresent)
        XCTAssertNil(decoded.syncCandidate.trip.coverImageData)
        XCTAssertEqual(decoded.syncCandidate.trip.coverAssetCloudID, "cloud-legacy")
    }

    func testNeverCoveredLegacyTripDoesNotPublishAFalseRemovalDuringMigration() throws {
        let untouched = SavedTrip(stopIDs: [UUID()], title: "No cover was ever selected")

        let payload = SyncedTripPayload(untouched)
        let encoded = try JSONEncoder().encode(payload)
        let json = try XCTUnwrap(String(data: encoded, encoding: .utf8))

        XCTAssertNil(payload.syncCandidate.coverIsPresent)
        XCTAssertNil(payload.syncCandidate.trip.coverRemovedAt)
        XCTAssertFalse(json.contains("coverIsPresent"))
        XCTAssertFalse(json.contains("coverRemovedAt"))
    }

    func testExplicitCoverRemovalRoundTripsAsATombstone() throws {
        let removedAt = Date(timeIntervalSince1970: 1_788_000_000)
        let removed = SavedTrip(
            stopIDs: [UUID()], title: "Cover removed", coverRemovedAt: removedAt)

        let decoded = try JSONDecoder().decode(
            SyncedTripPayload.self,
            from: JSONEncoder().encode(SyncedTripPayload(removed)))

        XCTAssertTrue(decoded.syncCandidate.coverIsPresent == false)
        XCTAssertEqual(decoded.syncCandidate.trip.coverRemovedAt, removedAt)
        XCTAssertNil(decoded.syncCandidate.trip.coverImageData)
    }

    func testHiddenTripRoundTripsThroughCloudPayload() throws {
        let original = SavedTrip(stopIDs: [UUID()], hiddenFromHistory: true)

        let decoded = try JSONDecoder().decode(
            SyncedTripPayload.self,
            from: JSONEncoder().encode(SyncedTripPayload(original))
        ).trip

        XCTAssertTrue(decoded.isHiddenFromHistory)
    }

    func testMemoryReminderScheduleRoundTripsThroughCloudPayload() throws {
        let oldFrequency = SyncSettings.atlasDigestFrequency
        let oldHour = SyncSettings.memoryNotifyHour
        let oldMinute = SyncSettings.memoryNotifyMinute
        let oldWeekdays = SyncSettings.memoryNotifyWeekdays
        let oldExcludeLived = SyncSettings.memoryExcludeLived
        let oldWording = SyncSettings.memoryNotificationConfiguration
        defer {
            SyncSettings.atlasDigestFrequency = oldFrequency
            SyncSettings.memoryNotifyHour = oldHour
            SyncSettings.memoryNotifyMinute = oldMinute
            SyncSettings.memoryNotifyWeekdays = oldWeekdays
            SyncSettings.memoryExcludeLived = oldExcludeLived
            SyncSettings.memoryLocationStyle = oldWording.locationStyle
            SyncSettings.memoryCountryStyle = oldWording.countryStyle
            SyncSettings.memoryIncludeRegion = oldWording.includeRegion
            SyncSettings.memoryYearPlacement = oldWording.yearPlacement
            SyncSettings.memoryYearOrder = oldWording.yearOrder
            SyncSettings.memoryIncludeMonthAndDay = oldWording.includeMonthAndDay
            SyncSettings.memoryMaximumPlaces = oldWording.maximumPlaces
        }
        SyncSettings.atlasDigestFrequency = .daily
        SyncSettings.memoryNotifyHour = 17
        SyncSettings.memoryNotifyMinute = 45
        SyncSettings.memoryNotifyWeekdays = [2, 4, 6]
        SyncSettings.memoryExcludeLived = true
        SyncSettings.memoryLocationStyle = .cityAndCountry
        SyncSettings.memoryCountryStyle = .twoLetterCode
        SyncSettings.memoryIncludeRegion = true
        SyncSettings.memoryYearPlacement = .afterEachPlace
        SyncSettings.memoryYearOrder = .oldestFirst
        SyncSettings.memoryIncludeMonthAndDay = true
        SyncSettings.memoryMaximumPlaces = 10
        let data = try JSONEncoder().encode(SyncedFeatureSettings())

        SyncSettings.atlasDigestFrequency = .off
        SyncSettings.memoryNotifyHour = 9
        SyncSettings.memoryNotifyMinute = 0
        SyncSettings.memoryNotifyWeekdays = Set(1...7)
        SyncSettings.memoryExcludeLived = false
        SyncSettings.memoryLocationStyle = .place
        SyncSettings.memoryCountryStyle = .fullName
        SyncSettings.memoryIncludeRegion = false
        SyncSettings.memoryYearPlacement = .summary
        SyncSettings.memoryYearOrder = .newestFirst
        SyncSettings.memoryIncludeMonthAndDay = false
        SyncSettings.memoryMaximumPlaces = 3
        try JSONDecoder().decode(SyncedFeatureSettings.self, from: data).apply()

        XCTAssertEqual(SyncSettings.atlasDigestFrequency, .daily)
        XCTAssertEqual(SyncSettings.memoryNotifyHour, 17)
        XCTAssertEqual(SyncSettings.memoryNotifyMinute, 45)
        XCTAssertEqual(SyncSettings.memoryNotifyWeekdays, [2, 4, 6])
        XCTAssertTrue(SyncSettings.memoryExcludeLived)
        XCTAssertEqual(
            SyncSettings.memoryNotificationConfiguration,
            OnThisDayNotificationConfiguration(
                locationStyle: .cityAndCountry,
                countryStyle: .twoLetterCode,
                includeRegion: true,
                yearPlacement: .afterEachPlace,
                yearOrder: .oldestFirst,
                includeMonthAndDay: true,
                maximumPlaces: 10
            )
        )
    }
}
