import XCTest
import SwiftData
@testable import Mapsake

@MainActor
final class SettingsRestore1122Tests: XCTestCase {
    func testLateCloudSettingsSurviveRepeatedImportsAndExplicitResetPreservesTravelData() throws {
        guard Bench.allowsPersistentStores else { throw XCTSkip("Uses disposable simulator preferences") }
        let defaults = UserDefaults.standard
        let domain = try XCTUnwrap(Bundle.main.bundleIdentifier)
        let originalDefaults = defaults.persistentDomain(forName: domain) ?? [:]
        let state = BenchWorld.appState
        let originalDisplay = SyncedDisplaySettings(state)
        let originalMode = DataSyncStatus.shared.modelStoreMode
        defer {
            originalDisplay.apply(to: state)
            defaults.setPersistentDomain(originalDefaults, forName: domain)
            DataSyncStatus.shared.setModelStoreMode(originalMode)
        }
        for key in ["sync.configuration.seeded.v1", "sync.configuration.capturedKeys.v1",
                    "sync.configuration.preferenceBaseline.v1"] { defaults.removeObject(forKey: key) }
        state.themeMode = .system
        DataSyncStatus.shared.setModelStoreMode(.cloud)
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let mark = PlaceMark(status: .lived, kind: .city, gazetteerID: "restore-fixture",
            name: "Personal place", countryISO2: "DE", startDate: Date(timeIntervalSince1970: 100),
            endDate: Date(timeIntervalSince1970: 200), note: "Exact manual notes", source: .manual)
        context.insert(mark)
        try context.save()
        let before = BackupService.MarkDTO(mark)
        let originalTrips = SavedTripStore.shared.trips
        let coordinator = ConfigurationSyncCoordinator()
        BenchWorld.retain(coordinator)
        coordinator.configure(context: context, appState: state)

        // Build 93 and older tombstone every previously captured key absent from their own
        // localEntries. Additive preference records must not enter that legacy deletion ledger,
        // or installing an older TestFlight build could delete them from the other devices.
        let portableKeys = Set(ConfigurationSyncCoordinator.portablePreferenceKeys.map { "settings:preference:" + $0 })
        let storedKeys = Set(try context.fetch(FetchDescriptor<SyncedConfigurationRecord>()).map(\.key))
        XCTAssertTrue(portableKeys.isSubset(of: storedKeys), "Portable settings must still be saved and synced")
        let deletionLedger = Set(defaults.stringArray(forKey: "sync.configuration.capturedKeys.v1") ?? [])
        XCTAssertTrue(deletionLedger.isDisjoint(with: portableKeys), "A downgrade must not tombstone unfamiliar settings")

        // CloudKit delivers the established device's settings after the fresh device seeded
        // its defaults. An unrelated subsequent cloud import must not promote those defaults.
        state.themeMode = .dark
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let remote = SyncedConfigurationRecord(key: "settings:display",
            payload: try encoder.encode(SyncedDisplaySettings(state)),
            updatedAt: Date(timeIntervalSince1970: 1_000), isInitialSeed: false)
        state.themeMode = .system
        context.insert(remote)
        try context.save()
        coordinator.cloudImportDidComplete()
        XCTAssertEqual(state.themeMode, .dark)
        let count = try context.fetchCount(FetchDescriptor<SyncedConfigurationRecord>())
        defaults.set("current-companion-snapshot", forKey: "export.lastSignature")
        coordinator.cloudImportDidComplete()
        XCTAssertEqual(state.themeMode, .dark)
        XCTAssertEqual(defaults.string(forKey: "export.lastSignature"), "current-companion-snapshot",
                       "Repeated cloud imports must not invalidate unchanged companion snapshots")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SyncedConfigurationRecord>()), count,
                       "Unchanged imports must not append fresh settings edits")

        // Deliberately returning to the default IS a local edit and must win over old cloud data.
        state.themeMode = .system
        coordinator.flushBeforeSuspension {
            BackgroundFileAccessLease(name: "test.settings", begin: { _, _ in .invalid },
                                      end: { _ in XCTFail("Denied assertion should not be ended") })
        }
        XCTAssertTrue(coordinator.needsForegroundFlush)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SyncedConfigurationRecord>()), count)
        coordinator.retryDeferredFlush()
        XCTAssertFalse(coordinator.needsForegroundFlush)
        coordinator.cloudImportDidComplete()
        XCTAssertEqual(state.themeMode, .system)
        let records = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>())
        XCTAssertTrue(records.contains { $0.id == remote.id }, "Keep history for other devices")
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
        XCTAssertEqual(SavedTripStore.shared.trips, originalTrips)
    }

    private func document(_ feature: String, _ settings: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["feature": feature, "settings": settings])
    }

    func testHistoricalSettingsExportsRoundTripWithoutTouchingOtherPreferences() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "settings-restore-\(UUID())"))
        let protected = Data("manual notes, exact dates and trips".utf8)
        defaults.set(protected, forKey: "trips")
        defaults.set("dark", forKey: "theme.mode")
        let widgets = try JSONEncoder().encode(WidgetCustomizationPreferences.default)
        for (feature, values) in [
            ("mapGlobe", ["states.countries": try JSONEncoder().encode(["DE", "GB", "JP"]) as Any]),
            ("widgets", [WidgetCustomizationStore.defaultsKey: widgets as Any]),
            ("features", ["weather.temperatureUnit": "celsius" as Any]),
        ] {
            let exported = try SettingsSafetyCatalog.exportPayload(featureID: feature, values: values)
            let plan = try SettingsPreferenceImport.review(document(feature, exported), featureID: feature)
            plan.apply(to: defaults)
            for (key, value) in values {
                XCTAssertEqual(defaults.object(forKey: key) as? NSObject, value as? NSObject)
            }
            XCTAssertEqual(defaults.data(forKey: "trips"), protected)
            XCTAssertEqual(defaults.string(forKey: "theme.mode"), "dark")
        }
    }

    func testImportRejectsWholeDocumentForWrongFeatureUnknownKeysAndInvalidTypes() throws {
        let invalid: [(String, [String: Any])] = [
            ("appearance", ["theme.mode": "dark", "trips": []]),
            ("mapGlobe", ["map.photoPins": "true"]),
            ("mapGlobe", ["map.photoPins": 1]),
            ("mapGlobe", ["map.photoPinZoom": -1]),
            ("mapGlobe", ["count.trans": ["encoding": "base64", "value": "bad"]]),
            ("appearance", ["theme.mode": "unknown"]),
            ("appearance", ["accent.visited": "not a color"]),
            ("widgets", [WidgetCustomizationStore.defaultsKey: ["encoding": "base64", "value": ""]]),
            ("features", ["security.pin": "1234"]),
        ]
        for (feature, values) in invalid {
            XCTAssertThrowsError(try SettingsPreferenceImport.review(
                document(feature, values), featureID: feature), "\(feature): \(values.keys)")
        }
        XCTAssertThrowsError(try SettingsPreferenceImport.review(
            document("appearance", ["theme.mode": "dark"]), featureID: "widgets"))
        XCTAssertThrowsError(try SettingsPreferenceImport.review(
            Data(repeating: 32, count: SettingsPreferenceImport.maximumBytes + 1), featureID: "appearance"))
    }

    func testUnchangedFreshInstallDefaultsCannotBecomeAnExplicitSyncEdit() {
        let payload = Data("factory defaults".utf8)
        let baseline = ["settings:display": payload]
        XCTAssertFalse(ConfigurationSyncCoordinator.shouldCapturePreference(
            key: "settings:display", payload: payload, baseline: baseline))
        // An explicit user change, including resetting previously customized settings, is retained.
        XCTAssertTrue(ConfigurationSyncCoordinator.shouldCapturePreference(
            key: "settings:display", payload: payload,
            baseline: ["settings:display": Data("custom appearance".utf8)]))
        XCTAssertTrue(ConfigurationSyncCoordinator.shouldCapturePreference(
            key: "settings:preference:worldClock.pinnedCityIDs", payload: payload, baseline: [:]))
    }

    func testEveryWhitelistedSettingHasAValidatedRoundTrip() throws {
        var values: [String: Any] = [
            "theme.mode": "system", "accent.visited": "112233FF", "accent.lived": "556677FF", "accent.next": "8899AAFF",
            "map.labelMode": MapLabelMode.flags.rawValue, "map.flagPresentation": MapFlagPresentation.emoji.rawValue,
            "atlas.fillStyle": AtlasFillStyle.fill.rawValue, "count.mode": CountMode.un.rawValue,
            "map.photoPinZoom": 3_500_000.0, "map.countryFlagMaximumDistance": 20_000_000.0,
            "map.regionFlagMaximumDistance": 2_000_000.0,
            "states.continents": try JSONEncoder().encode(["Europe"]), "states.countries": try JSONEncoder().encode(["DE", "JP"]),
            "count.trans": try JSONEncoder().encode(["RU": "Europe"]), "count.entities": try JSONEncoder().encode(["GL": true]),
            "map.photoRoutes.grouping": PhotoRouteGroupingMode.timeGaps.rawValue,
            "map.photoRoutes.line": PhotoRouteStyle.default.lineStyle.rawValue,
            "map.photoRoutes.arrow": PhotoRouteStyle.default.arrowStyle.rawValue,
            "map.photoRoutes.label": PhotoRouteStyle.default.labelStyle.rawValue,
            "map.photoRoutes.gap": PhotoRouteStyle.default.maximumGap.rawValue,
            "map.photoRoutes.maxDistanceMeters": 100_000.0, "map.photoRoutes.color": "112233FF", "map.photoRoutes.width": 2.0,
            "weather.temperatureUnit": WeatherTemperatureUnit.celsius.rawValue,
            BelowHorizonStyle.defaultsKey: BelowHorizonStyle.hidden.rawValue,
            WorldClockFavorites.defaultsKey: ["2950159", "1850147"],
            WorldClockFavorites.orderDefaultsKey: WorldClockFavoriteOrder.westToEast.rawValue,
            WidgetCustomizationStore.defaultsKey: try JSONEncoder().encode(WidgetCustomizationPreferences.default),
        ]
        for key in SettingsSafetyCatalog.allPreferenceKeys where values[key] == nil { values[key] = true }
        for feature in SettingsSafetyCatalog.features {
            let exported = try SettingsSafetyCatalog.exportPayload(featureID: feature.id, values: values)
            let review = try SettingsPreferenceImport.review(document(feature.id, exported), featureID: feature.id)
            XCTAssertEqual(Set(review.values.keys), feature.preferenceKeys)
            for key in feature.preferenceKeys {
                XCTAssertEqual(review.values[key] as? NSObject, values[key] as? NSObject, key)
            }
        }
    }

    func testSettingsReviewBenchmarksLargeWidgetSelectionsWithoutDataStoreAccess() throws {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            var widgets = WidgetCustomizationPreferences.default
            let count = tier == .small ? 100 : tier == .medium ? 1_000 : 10_000
            widgets.travelClockPlaceIDs = (0..<count).map { "city:\($0)" }
            let exported = try SettingsSafetyCatalog.exportPayload(featureID: "widgets",
                values: [WidgetCustomizationStore.defaultsKey: try JSONEncoder().encode(widgets)])
            let data = try document("widgets", exported)
            var review: SettingsPreferenceImport.Review?
            try Bench.measure("settings.restoreReview@\(tier.rawValue)", tier: tier, iterations: 10) {
                review = try SettingsPreferenceImport.review(data, featureID: "widgets")
            }
            let restored = try JSONDecoder().decode(WidgetCustomizationPreferences.self,
                from: XCTUnwrap(review?.values[WidgetCustomizationStore.defaultsKey] as? Data))
            XCTAssertEqual(restored, widgets)
        }
    }
}
