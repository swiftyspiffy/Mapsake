import XCTest
@testable import Mapsake

@MainActor
final class Release1121Build91Tests: XCTestCase {
    func testWidgetNavigationDoesNotSynchronouslyProjectThePhotoLibrary() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repository.appendingPathComponent("Mapsake/Features/Profile/WidgetSettingsView.swift")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "Simulator source contract")
        let source = try String(contentsOf: url, encoding: .utf8)
        let callback = try XCTUnwrap(source.components(separatedBy: ".onDisappear {").last)
            .components(separatedBy: "private func")[0]
        XCTAssertTrue(callback.contains("guard preferences != WidgetCustomizationStore.load() else { return }"),
                      "Browsing without edits must not regenerate widget exports")
        XCTAssertFalse(callback.contains("PhotoMetadataStore.sharedViewableSpots()"))
        XCTAssertFalse(callback.contains("CrossPlatformExperienceProjection.snapshot("))
        XCTAssertTrue(callback.contains("removeObject(forKey: \"export.lastSignature\")"),
                      "A terminated background refresh must be retried on the next launch")
        XCTAssertTrue(callback.contains("ConfigurationSyncSignal.changed()"))
        XCTAssertFalse(source.contains("WidgetExport.update("), "Use the app's single foreground exporter")
        let root = try String(contentsOf: repository.appendingPathComponent("Mapsake/App/RootView.swift"), encoding: .utf8)
        XCTAssertTrue(root.contains("exportTask?.cancel()"))
        XCTAssertTrue(root.contains("CancellableImportWork.run"))
        XCTAssertTrue(root.contains("projected.countingPhotos(photoAssets)"))
        XCTAssertTrue(root.contains("widgetSignature == signature"))
        XCTAssertTrue(root.contains("savedJourneys == savedTrips.trips"))
        XCTAssertTrue(root.contains("photoRevision == PhotoMetadataStore.projectionFingerprint"))
    }

    func testAcknowledgementOnlyAlertsForNewExcludedIdentities() {
        let original = PhotoExclusionAcknowledgement()
        XCTAssertFalse(original.shouldShow(excludedIDs: []))
        XCTAssertTrue(original.shouldShow(excludedIDs: ["sicily-old"]))
        let acknowledged = original.acknowledging(libraryIDs: [
            "sicily-old", "berlin-old", "tokyo-filtered", "immich:existing", "drive:existing"
        ])
        // Changing a date, region preference, filter or ordering is not a new photo.
        for id in ["sicily-old", "berlin-old", "tokyo-filtered", "immich:existing", "drive:existing"] {
            XCTAssertFalse(acknowledged.shouldShow(excludedIDs: [id]))
        }
        XCTAssertFalse(acknowledged.shouldShow(excludedIDs: ["sicily-old"]),
                       "A newly imported photo outside excluded areas must not revive the warning")
        XCTAssertTrue(acknowledged.shouldShow(excludedIDs: ["historic-photo-imported-today"]),
                      "Capture dates and unchanged total counts cannot identify new imports")
        XCTAssertTrue(acknowledged.shouldShow(excludedIDs: ["immich:new"]))
        XCTAssertTrue(acknowledged.shouldShow(excludedIDs: ["drive:new"]))
        let again = acknowledged.acknowledging(libraryIDs: ["historic-photo-imported-today"])
        XCTAssertFalse(again.shouldShow(excludedIDs: ["sicily-old", "historic-photo-imported-today"]),
                       "Rescanning a previously acknowledged identity must stay quiet")
        XCTAssertTrue(original.shouldShow(excludedIDs: ["sicily-old"]), "Value inputs stay immutable")
    }

    func testAcknowledgementSurvivesRelaunchAndNeverOverwritesUnreadableState() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("acknowledgement.json")
        XCTAssertTrue(try PhotoExclusionAcknowledgement.load(from: url).shouldShow(excludedIDs: ["old"]))
        try PhotoExclusionAcknowledgementStore.acknowledge(libraryIDs: ["old", "existing-filtered"], at: url)
        let reopened = try PhotoExclusionAcknowledgement.load(from: url)
        XCTAssertFalse(reopened.shouldShow(excludedIDs: ["old", "existing-filtered"]))
        XCTAssertTrue(reopened.shouldShow(excludedIDs: ["new"]))
        let invalid = Data("unreadable state must be preserved".utf8)
        try invalid.write(to: url, options: .atomic)
        XCTAssertThrowsError(try PhotoExclusionAcknowledgementStore.acknowledge(libraryIDs: ["new"], at: url))
        XCTAssertEqual(try Data(contentsOf: url), invalid)
        let future = Data(#"{"version":2,"acknowledgedIDs":["old"],"futureField":"preserve"}"#.utf8)
        try future.write(to: url, options: .atomic)
        XCTAssertThrowsError(try PhotoExclusionAcknowledgementStore.acknowledge(libraryIDs: ["new"], at: url))
        XCTAssertEqual(try Data(contentsOf: url), future, "Do not downgrade a newer notice format")
        // A failed atomic write must propagate rather than dismiss the warning as if saved.
        XCTAssertThrowsError(try reopened.write(to: directory))
    }

    func testAcknowledgementAndProjectionSchedulingDoNotTouchTravelRecordsOrPreferences() throws {
        let mark = PlaceMark(status: .lived, kind: .city, gazetteerID: "manual-home",
                             name: "My home", countryISO2: "DE", note: "Keep my note", source: .manual)
        let before = BackupService.MarkDTO(mark)
        let settings = UserDefaults.standard.dictionaryRepresentation()
        var gate = AtlasPhotoProjectionRequestGate()
        let first = try XCTUnwrap(gate.begin(key: 10))
        XCTAssertNil(gate.begin(key: 10), "Repeated lifecycle notifications must share pending work")
        XCTAssertTrue(gate.accepts(first))
        let replacement = try XCTUnwrap(gate.begin(key: 11))
        XCTAssertFalse(gate.accepts(first), "Obsolete background results must not publish")
        XCTAssertTrue(gate.accepts(replacement))
        gate.invalidate()
        XCTAssertFalse(gate.accepts(replacement))
        XCTAssertNotNil(gate.begin(key: 11), "Returning to Atlas must rebuild released projections")
        _ = PhotoExclusionAcknowledgement().acknowledging(libraryIDs: ["asset"])
        XCTAssertEqual(BackupService.MarkDTO(mark), before)
        XCTAssertEqual(UserDefaults.standard.dictionaryRepresentation() as NSDictionary, settings as NSDictionary)
    }

    func testRescanAndDisposableMemoryCleanupPreserveAcknowledgementHistory() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Synthetic local files are Simulator-only")
        let url = PhotoExclusionAcknowledgementStore.fileURL
        let original = try? Data(contentsOf: url)
        defer {
            if let original { try? original.write(to: url, options: .atomic) }
            else { try? FileManager.default.removeItem(at: url) }
        }
        try PhotoExclusionAcknowledgementStore.acknowledge(libraryIDs: ["known-before-rescan"])
        let before = try Data(contentsOf: url)
        PhotoMetadataStore.reset()
        PhotoMetadataStore.releaseMemoryCaches()
        XCTAssertEqual(try Data(contentsOf: url), before,
                       "Rescanning metadata must not clear the user's acknowledged notice")
        XCTAssertFalse(try PhotoExclusionAcknowledgement.load(from: url)
            .shouldShow(excludedIDs: ["known-before-rescan"]))
        PhotoExclusionAcknowledgementStore.reset()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path),
                       "The explicit full-reset helper must clear its local notice history")
    }

    func testAcknowledgementAtLargeLibraryScale() throws {
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let count = tier == .stress ? 82_000 : tier == .medium ? 44_060 : 1_000
            let ids = Set((0..<count).map { "photo-\($0)-stable-identity" })
            let state = PhotoExclusionAcknowledgement().acknowledging(libraryIDs: ids)
            var show = true
            Bench.measure("atlas.exclusionAcknowledgement@\(tier.rawValue)",
                          op: "atlas.exclusionAcknowledgement", tier: tier, iterations: 8, warmup: 1) {
                show = state.shouldShow(excludedIDs: ids)
            }
            XCTAssertFalse(show)
            XCTAssertTrue(state.shouldShow(excludedIDs: ids.union(["new-historical-photo"])))
            var data = Data()
            Bench.measure("atlas.exclusionAcknowledgementEncoding@\(tier.rawValue)",
                          op: "atlas.exclusionAcknowledgementEncoding", tier: tier, iterations: 5, warmup: 1) {
                do {
                    data = try JSONEncoder().encode(state)
                    XCTAssertEqual(try JSONDecoder().decode(PhotoExclusionAcknowledgement.self, from: data), state)
                } catch { XCTFail("Acknowledgement round trip failed: \(error)") }
            }
            XCTAssertLessThan(data.count, 8_000_000)
            XCTAssertEqual(try JSONDecoder().decode(PhotoExclusionAcknowledgement.self, from: data), state)
        }
    }

    func testRepeatedProjectionRequestsStayBoundedWithoutRebuilding() {
        guard BenchTiers.includes(.medium) else { return }
        Bench.measure("atlas.photoProjectionRequests@medium", op: "atlas.photoProjectionRequests",
                      tier: .medium, iterations: 8, warmup: 1) {
            var gate = AtlasPhotoProjectionRequestGate()
            var started = 0
            for index in 0..<100_000 {
                if gate.begin(key: index / 10_000) != nil { started += 1 }
            }
            XCTAssertEqual(started, 10)
        }
    }

    func testPhotoProjectionIdentityChangesForSourcesButNotMemoryEviction() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Synthetic photo store changes are Simulator-only")
        PhotoMetadataStore.reset()
        let savedFilters = RecordSettings.disabledDevices
        defer {
            PhotoMetadataStore.reset()
            RecordSettings.disabledDevices = savedFilters
        }
        let empty = PhotoMetadataStore.projectionFingerprint
        _ = PhotoMetadataStore.merge(["fixture": PhotoMeta(
            lat: 38.1157, lon: 13.3615, date: .distantPast,
            device: "fixture-camera", screenshot: false, edited: false)])
        let imported = PhotoMetadataStore.projectionFingerprint
        XCTAssertNotEqual(imported, empty)
        PhotoMetadataStore.releaseMemoryCaches()
        XCTAssertEqual(PhotoMetadataStore.projectionFingerprint, imported)
        RecordSettings.disabledDevices = savedFilters.union(["fixture-camera"])
        XCTAssertNotEqual(PhotoMetadataStore.projectionFingerprint, imported)
    }

    func testProjectionIdentityCannotWaitForMetadataDecodeLock() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repository.appendingPathComponent("Mapsake/Services/PhotoMetadataStore.swift")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path),
                          "Source contracts run on the Simulator build host")
        let source = try String(contentsOf: url, encoding: .utf8)
        let fingerprint = try XCTUnwrap(source.components(separatedBy: "static var projectionFingerprint: Int {").last)
            .components(separatedBy: "return hash.finalize()")[0]
        XCTAssertFalse(fingerprint.contains("memoLock"))
        XCTAssertFalse(fingerprint.contains("load("))
        XCTAssertFalse(fingerprint.contains("loadCache("))
        XCTAssertFalse(fingerprint.contains("filterFingerprint()"))
        XCTAssertFalse(fingerprint.contains("excludedAssetIDs"))
        XCTAssertTrue(fingerprint.contains("RecordSettings.revision"))
        XCTAssertTrue(source.contains("generationLock.withLock { storedGeneration }"),
                      "The UI source revision must use a separate, constant-time lock")
        XCTAssertEqual(source.components(separatedBy: "advanceCacheGeneration()").count - 1, 5,
                       "Save, reset, and both exclusion edits must advance the revision")
        let atlas = try String(contentsOf: repository.appendingPathComponent(
            "Mapsake/Features/Atlas/AtlasView.swift"), encoding: .utf8)
        let key = try XCTUnwrap(atlas.components(separatedBy: "key.combine(PhotoMetadataStore.projectionFingerprint)").last)
            .components(separatedBy: "photoProjectionGate.begin")[0]
        XCTAssertFalse(key.contains("RecordSettings.blacklist"))
        XCTAssertFalse(key.contains("RecordSettings.minCount("))
    }

    func testProjectionIdentityCostDoesNotGrowWithExcludedLibrarySize() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Synthetic preferences are Simulator-only")
        let defaults = UserDefaults.standard
        let savedIDs = PhotoMetadataStore.excludedAssetIDs
        let savedBlacklist = RecordSettings.blacklist
        let savedRevision = defaults.object(forKey: "rec.revision")
        defer {
            PhotoMetadataStore.excludedAssetIDs = savedIDs
            RecordSettings.blacklist = savedBlacklist
            if let savedRevision { defaults.set(savedRevision, forKey: "rec.revision") }
            else { defaults.removeObject(forKey: "rec.revision") }
        }
        let sourceURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("photo-metadata.json")
        let originalBytes = try? Data(contentsOf: sourceURL)
        let manual = PlaceMark(status: .lived, kind: .city, gazetteerID: "manual-home",
                               name: "My home", countryISO2: "DE", note: "Preserve this", source: .manual)
        let before = BackupService.MarkDTO(manual)
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let count = tier == .stress ? 82_000 : tier == .medium ? 44_060 : 1_000
            let ids = Set((0..<count).map { "excluded-photo-\($0)-stable-local-identity" })
            let blacklist = Dictionary(uniqueKeysWithValues: (0..<count / 4).map {
                ("region:fixture-\($0)", "Excluded fixture region \($0)")
            })
            PhotoMetadataStore.excludedAssetIDs = ids
            RecordSettings.blacklist = blacklist
            var fingerprint = PhotoMetadataStore.projectionFingerprint
            Bench.measure("atlas.photoProjectionIdentity@\(tier.rawValue)",
                          op: "atlas.photoProjectionIdentity", tier: tier, iterations: 8, warmup: 1) {
                fingerprint = PhotoMetadataStore.projectionFingerprint
            }
            XCTAssertEqual(fingerprint, PhotoMetadataStore.projectionFingerprint)
            XCTAssertEqual(PhotoMetadataStore.excludedAssetIDs, ids)
            XCTAssertEqual(RecordSettings.blacklist, blacklist)
            XCTAssertEqual(BackupService.MarkDTO(manual), before)
            XCTAssertEqual(try? Data(contentsOf: sourceURL), originalBytes,
                           "UI change detection must never rewrite the metadata file")
        }
    }

    func testProjectionIdentityTracksPlaceAndPhotoExclusionsWithoutRewritingSources() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Synthetic preferences are Simulator-only")
        let defaults = UserDefaults.standard
        let keys = ["photo.excludedAssetIDs", "photo.syncedExcludedAssetIDs", "rec.blacklist", "rec.minCounts", "rec.revision"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
        }
        let original = PhotoMetadataStore.projectionFingerprint
        var blacklist = RecordSettings.blacklist
        blacklist["region:synthetic-identity-test"] = "Synthetic region"
        RecordSettings.blacklist = blacklist
        let placeChanged = PhotoMetadataStore.projectionFingerprint
        XCTAssertNotEqual(placeChanged, original)
        PhotoMetadataStore.excludedAssetIDs = PhotoMetadataStore.excludedAssetIDs.union(["synthetic-identity-test"])
        let photoChanged = PhotoMetadataStore.projectionFingerprint
        XCTAssertNotEqual(photoChanged, placeChanged)
        PhotoMetadataStore.resetExclusions()
        XCTAssertNotEqual(PhotoMetadataStore.projectionFingerprint, photoChanged)
        XCTAssertEqual(RecordSettings.blacklist, blacklist, "Photo exclusion reset must preserve place preferences")
        for kind in [PlaceKind.country, .region, .continent] {
            let previous = PhotoMetadataStore.projectionFingerprint
            RecordSettings.setMinCount(kind, RecordSettings.minCount(kind) + 1)
            XCTAssertNotEqual(PhotoMetadataStore.projectionFingerprint, previous,
                              "Changing a place threshold must invalidate its display projection")
        }
    }
}
