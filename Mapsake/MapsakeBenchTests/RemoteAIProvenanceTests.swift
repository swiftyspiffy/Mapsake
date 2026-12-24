import Foundation
import SwiftData
import XCTest
@testable import Mapsake

@MainActor
final class RemoteAIProvenanceTests: XCTestCase {
    private func mark(_ name: String = "Independent garden", id: String = "independent") -> PlaceMark {
        PlaceMark(status: .visited, kind: .custom, gazetteerID: id, name: name,
            countryISO2: "DE", startDate: BenchFixtures.baseDate, note: "Independent note", source: .manual)
    }

    private func prove(_ marks: [PlaceMark], origin: RemoteAIProvenance.Origin = .independent,
                       context: ModelContext) throws {
        RemoteAIProvenance.record(before: [], after: marks, contribution: origin, context: context)
        try context.save()
    }

    func testBulkEditsAndUndoKeepVerifiedOriginsWithoutGrantingUnknownOrGoogleRows() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let safe = mark(), google = mark("Google", id: "google"), legacy = mark("Legacy", id: "legacy")
        let rows = [safe, google, legacy]
        for row in rows { context.insert(row) }
        try prove([safe], context: context)
        try prove([google], origin: .google, context: context)
        let before = rows.map(BackupService.MarkDTO.init)
        let plan = try BulkPlaceEdit.preview(rows: before, selectedIDs: Set(rows.map(\.id)),
            changes: .init(status: .lived), trips: SavedTripStore.shared.trips)
        try BulkPlaceEdit.apply(plan, marks: rows, context: context)
        var index = try RemoteAIProvenance.load(context: context)
        XCTAssertTrue(index.allows(safe))
        XCTAssertFalse(index.allows(google)); XCTAssertFalse(index.allows(legacy))
        let entry = TravelChangeHistory.Entry(id: plan.id, date: .now, title: "Fixture",
            before: plan.before, after: plan.after, tripsBefore: plan.tripsBefore, tripsAfter: plan.tripsAfter)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        try TravelChangeHistoryStore(fileURL: file).undo(entry, marks: rows, context: context)
        XCTAssertEqual(rows.map(BackupService.MarkDTO.init), before)
        index = try RemoteAIProvenance.load(context: context)
        XCTAssertTrue(index.allows(safe))
        XCTAssertFalse(index.allows(google)); XCTAssertFalse(index.allows(legacy))
    }

    func testUndoOfTrackedManualDetailsRetainsOriginAndOriginalValues() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let row = mark(); context.insert(row); try prove([row], context: context)
        let before = BackupService.MarkDTO(row)
        let controller = MarkController(); controller.configure(context: context, profile: nil)
        BenchWorld.retain(controller)
        try controller.updateDetails(markID: row.id, startDate: row.startDate, endDate: row.endDate,
            note: "Edited note", dayCountOverride: nil)
        XCTAssertTrue(try RemoteAIProvenance.load(context: context).allows(row))
        let trips = SavedTripStore.shared.trips
        let entry = TravelChangeHistory.Entry(id: UUID(), date: .now, title: "Fixture",
            before: [before], after: [BackupService.MarkDTO(row)], tripsBefore: trips, tripsAfter: trips)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        try TravelChangeHistoryStore(fileURL: file).undo(entry, marks: [row], context: context)
        XCTAssertEqual(BackupService.MarkDTO(row), before)
        XCTAssertTrue(try RemoteAIProvenance.load(context: context).allows(row))
    }

    func testManualToggleAndLaterEditsKeepNewRowsEligibleWithoutTrustingLegacyRows() throws {
        let container = BenchFixtures.makeInMemoryContainer(); let context = container.mainContext
        let profile = Profile(displayName: "Origin fixture")
        let legacy = mark("Legacy", id: "legacy")
        context.insert(profile); context.insert(legacy); try context.save()
        let controller = MarkController(); controller.configure(context: context, profile: profile)
        BenchWorld.retain(controller)
        let place = GazetteerPlace(rawID: "manual-toggle", kind: .custom, name: "New manual place", subtitle: "",
            countryISO2: nil, regionCode: nil, continentCode: nil, latitude: 1, longitude: 2)
        controller.toggle(place, .visited)
        let created = try XCTUnwrap(controller.mark(for: place, status: .visited))
        XCTAssertTrue(try RemoteAIProvenance.load(context: context).allows(created))
        XCTAssertFalse(try RemoteAIProvenance.load(context: context).allows(legacy))
        try controller.updateDetails(markID: created.id, startDate: BenchFixtures.baseDate,
            endDate: BenchFixtures.baseDate, note: "A later manual note", dayCountOverride: 3)
        XCTAssertTrue(try RemoteAIProvenance.load(context: context).allows(created))
        XCTAssertFalse(try RemoteAIProvenance.load(context: context).allows(legacy))
    }

    func testMissingStaleAndCorruptProofFailsClosedWhileTrackedManualEditsRemainEligible() throws {
        let container = BenchFixtures.makeInMemoryContainer(); let context = container.mainContext
        let row = mark(); context.insert(row)
        XCTAssertFalse(try RemoteAIProvenance.load(context: context).allows(row))
        try prove([row], context: context)
        XCTAssertTrue(try RemoteAIProvenance.load(context: context).allows(row))
        let before = BackupService.MarkDTO(row)
        row.note = "Local edit"
        RemoteAIProvenance.record(before: [before], after: [row], contribution: nil, context: context)
        try context.save()
        XCTAssertTrue(try RemoteAIProvenance.load(context: context).allows(row))
        row.photoCount = 999 // An old client or untracked merge must invalidate the proof.
        XCTAssertFalse(try RemoteAIProvenance.load(context: context).allows(row))
        context.insert(SyncedConfigurationRecord(key: RemoteAIProvenance.prefix + "mark.corrupt", payload: Data([0xff])))
        XCTAssertThrowsError(try RemoteAIProvenance.load(context: context))
    }

    func testGoogleMergeCannotBeClearedByEditingOrCloningTheSamePlace() throws {
        let container = BenchFixtures.makeInMemoryContainer(); let context = container.mainContext
        let row = mark(); context.insert(row); try prove([row], context: context)
        let before = BackupService.MarkDTO(row)
        row.presenceDays = [BenchFixtures.baseDate]; row.photoCount = 47
        RemoteAIProvenance.record(before: [before], after: [row], contribution: .google, context: context)
        try context.save()
        XCTAssertEqual(try RemoteAIProvenance.load(context: context).origin(of: BackupService.MarkDTO(row)), .google)
        let tainted = BackupService.MarkDTO(row)
        row.note = "Edited by hand"; row.source = .manual; row.photoCount = 0
        RemoteAIProvenance.record(before: [tainted], after: [row], contribution: .independent, context: context)
        let clone = mark(); clone.status = .next; context.insert(clone)
        try prove([clone], context: context)
        let index = try RemoteAIProvenance.load(context: context)
        XCTAssertFalse(index.allows(row)); XCTAssertFalse(index.allows(clone))
        context.delete(row); try context.save()
        XCTAssertFalse(try RemoteAIProvenance.load(context: context).allows(clone))
    }

    func testRealGoogleImportMergeWithholdsEveryContributionToAnExistingManualRow() throws {
        let container = BenchFixtures.makeInMemoryContainer(); let context = container.mainContext
        let row = mark(); context.insert(row); try prove([row], context: context)
        let day = BenchFixtures.baseDate.addingTimeInterval(86_400 * 10)
        let locale = ResolvedLocale(kind: .custom, gazetteerID: "independent", name: row.name,
            countryISO2: "DE", regionCode: nil, continentCode: nil, lat: nil, lon: nil,
            firstDate: day, lastDate: day, photoCount: 47, days: [day])
        ImportEngine.merge([locale], into: context, existing: [row], profile: nil, dataOrigin: .google)
        try context.save()
        XCTAssertEqual(row.source, .manual, "The normal source enum hides merged Google ancestry")
        XCTAssertEqual(row.photoCount, 47); XCTAssertTrue(row.presenceDays.contains(day))
        let index = try RemoteAIProvenance.load(context: context)
        XCTAssertEqual(index.origin(of: BackupService.MarkDTO(row)), .google)
        XCTAssertFalse(index.allows(row))
    }

    func testRepeatedRestrictedImportsReuseRestrictionsAndOnlyExactVerifiedContentOutranksUnknown() throws {
        let container = BenchFixtures.makeInMemoryContainer(); let context = container.mainContext
        let legacy = mark("Legacy", id: "legacy")
        context.insert(legacy)
        for _ in 0..<10 {
            RemoteAIProvenance.record(before: [], after: [legacy], contribution: .unknown, context: context)
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SyncedConfigurationRecord>()), 0)
        XCTAssertFalse(try RemoteAIProvenance.load(context: context).allows(legacy))
        let google = mark("Google", id: "google"); context.insert(google)
        for _ in 0..<10 {
            google.photoCount += 1
            RemoteAIProvenance.record(before: [], after: [google], contribution: .google, context: context)
        }
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SyncedConfigurationRecord>()), 1)
        XCTAssertEqual(try RemoteAIProvenance.load(context: context).origin(of: BackupService.MarkDTO(google)), .google)
        let safe = mark(); context.insert(safe); try prove([safe], context: context)
        let original = safe.photoCount
        let originalUpdatedAt = safe.updatedAt
        let locale = ResolvedLocale(kind: .custom, gazetteerID: "independent", name: safe.name,
            countryISO2: "DE", regionCode: nil, continentCode: nil, lat: nil, lon: nil,
            firstDate: nil, lastDate: nil, photoCount: 10)
        for _ in 0..<10 {
            ImportEngine.merge([locale], into: context, existing: [safe], profile: nil, source: .imported)
        }
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SyncedConfigurationRecord>()), 3)
        XCTAssertFalse(try RemoteAIProvenance.load(context: context).allows(safe), "Unknown data reached this row")
        // Restoring exactly the verified content (for example an undo) exposes only verified data.
        // The unknown restriction keeps withholding any other content; Google restrictions never yield.
        safe.photoCount = original
        safe.updatedAt = originalUpdatedAt
        XCTAssertTrue(try RemoteAIProvenance.load(context: context).allows(safe))
        let sibling = mark(); sibling.status = .next; context.insert(sibling)
        RemoteAIProvenance.record(before: [], after: [sibling], contribution: .independent, context: context)
        XCTAssertFalse(try RemoteAIProvenance.load(context: context).allows(sibling),
                       "A new row at an unknown-restricted place stays unverified")
        XCTAssertFalse(try RemoteAIProvenance.load(context: context).allows(google))
    }

    func testUnchangedRowsKeepProofUnlessGoogleDataTouchesThem() throws {
        let container = BenchFixtures.makeInMemoryContainer(); let context = container.mainContext
        let row = mark(); context.insert(row); try prove([row], context: context)
        let records = try context.fetchCount(FetchDescriptor<SyncedConfigurationRecord>())
        for contribution: RemoteAIProvenance.Origin? in [.unknown, nil, .independent] {
            RemoteAIProvenance.record(before: [BackupService.MarkDTO(row)], after: [row],
                                      contribution: contribution, context: context)
        }
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SyncedConfigurationRecord>()), records)
        XCTAssertTrue(try RemoteAIProvenance.load(context: context).allows(row))
        RemoteAIProvenance.record(before: [BackupService.MarkDTO(row)], after: [row], contribution: .google, context: context)
        try context.save()
        XCTAssertEqual(try RemoteAIProvenance.load(context: context).origin(of: BackupService.MarkDTO(row)), .google)
    }

    /// Regression: the reconciliation after a photo import merged with an unknown
    /// origin and restricted 565 of 571 verified photo places, so Remote AI saw 6 places.
    func testPhotoReconciliationKeepsImportedPhotoPlacesVerifiedAndRepairsNoOpRestrictions() throws {
        let container = BenchFixtures.makeInMemoryContainer(); let context = container.mainContext
        let day = BenchFixtures.baseDate, later = BenchFixtures.baseDate.addingTimeInterval(86_400 * 3)
        func photo(_ id: String, _ count: Int, _ days: Set<Date>) -> ResolvedLocale {
            ResolvedLocale(kind: .city, gazetteerID: id, name: "Photo place \(id)", countryISO2: "MT",
                regionCode: nil, continentCode: nil, lat: 35.9, lon: 14.4,
                firstDate: days.min(), lastDate: days.max(), photoCount: count, days: days)
        }
        ImportEngine.merge([photo("mdina", 4, [day]), photo("birgu", 2, [day])], into: context,
                           existing: [], profile: nil, dataOrigin: .independent)
        try context.save()
        var marks = try context.fetch(FetchDescriptor<PlaceMark>())
        XCTAssertEqual(marks.count, 2)
        XCTAssertTrue(marks.allSatisfy { (try? RemoteAIProvenance.load(context: context).allows($0)) == true })
        let derived = ImportEngine.PhotoMarkDerivation(
            coveredKeys: ["city:mdina", "city:birgu", "city:valletta"], previouslyCoveredKeys: [],
            filtered: [photo("mdina", 4, [day]), photo("birgu", 5, [day, later]), photo("valletta", 1, [later])],
            cachedAssetCount: 10)
        ImportEngine.applyPhotoMarks(derived, into: context, existing: marks, profile: nil)
        ImportEngine.addMissingPhotoMarks([photo("mosta", 1, [later])], into: context,
                                          existing: try context.fetch(FetchDescriptor<PlaceMark>()), profile: nil)
        try context.save()
        marks = try context.fetch(FetchDescriptor<PlaceMark>())
        XCTAssertEqual(Set(marks.compactMap(\.gazetteerID)), ["mdina", "birgu", "valletta", "mosta"])
        let restrictions = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>())
            .filter { $0.key.hasPrefix(RemoteAIProvenance.prefix + "blocked.") }
        XCTAssertTrue(restrictions.isEmpty, "Photo reconciliation must not restrict the user's own photo places")
        var index = try RemoteAIProvenance.load(context: context)
        for row in marks { XCTAssertTrue(index.allows(row), "\(row.name) lost its photo-library proof") }
        // Stores already damaged by 1.19.0 carry an unknown restriction for unchanged places.
        let mdina = try XCTUnwrap(marks.first { $0.gazetteerID == "mdina" })
        let birgu = try XCTUnwrap(marks.first { $0.gazetteerID == "birgu" })
        for (row, origin) in [(mdina, RemoteAIProvenance.Origin.unknown), (birgu, .google)] {
            let receipt = RemoteAIProvenance.Receipt(origin: origin, fingerprint: "", placeHash: RemoteAIProvenance.placeHash(row))
            context.insert(SyncedConfigurationRecord(key: RemoteAIProvenance.prefix + "blocked." + receipt.placeHash!,
                                                     payload: try JSONEncoder().encode(receipt)))
        }
        try context.save()
        index = try RemoteAIProvenance.load(context: context)
        XCTAssertTrue(index.allows(mdina)); XCTAssertFalse(index.allows(birgu))
        XCTAssertNoThrow(try RemoteAIProvenance.requireRemoteInput([BackupService.MarkDTO(mdina)], backups: [],
                                                                   existing: marks, context: context))
        mdina.photoCount += 1 // Unproven content at the restricted place is still withheld.
        XCTAssertFalse(try RemoteAIProvenance.load(context: context).allows(mdina))
    }

    func testDuplicateRestrictionsAndConflictingConcurrentReceiptsNeverGrantAccess() throws {
        let row = mark(); let dto = BackupService.MarkDTO(row)
        let date = BenchFixtures.baseDate
        let safe = RemoteAIProvenance.Receipt(origin: .independent, fingerprint: RemoteAIProvenance.fingerprint(dto))
        let unknown = RemoteAIProvenance.Receipt(origin: .unknown, fingerprint: safe.fingerprint)
        let a = SyncedConfigurationRecord(key: RemoteAIProvenance.markKey(row.id), payload: try JSONEncoder().encode(safe), updatedAt: date)
        let b = SyncedConfigurationRecord(key: a.key, payload: try JSONEncoder().encode(unknown), updatedAt: date)
        XCTAssertFalse(try RemoteAIProvenance.Index(records: [a, b]).allows(row))
        XCTAssertFalse(try RemoteAIProvenance.Index(records: [b, a]).allows(row))
        let key = RemoteAIProvenance.prefix + "blocked." + RemoteAIProvenance.placeHash(row)
        let oldGoogle = SyncedConfigurationRecord(key: key, payload: try JSONEncoder().encode(
            RemoteAIProvenance.Receipt(origin: .google, fingerprint: safe.fingerprint)), updatedAt: date)
        let newerDeletion = SyncedConfigurationRecord(key: key, payload: nil, updatedAt: date.addingTimeInterval(1))
        for records in [[a, oldGoogle, newerDeletion], [newerDeletion, a, oldGoogle]] {
            let index = try RemoteAIProvenance.Index(records: records)
            XCTAssertEqual(index.origin(of: dto), .google); XCTAssertFalse(index.allows(row))
        }
    }

    func testProjectionRemovesProtectedRowsDependentTripsStampsHomesAndTheirTotals() throws {
        let container = BenchFixtures.makeInMemoryContainer(); let context = container.mainContext
        let safe = mark(), google = mark("Google secret destination", id: "google"), legacy = mark("Unverified secret destination", id: "old")
        for row in [safe, google, legacy] { context.insert(row) }
        try prove([safe], context: context); try prove([google], origin: .google, context: context)
        google.photoCount = 400; google.dayCountOverride = 400
        let trip = SavedTrip(stopIDs: [safe.id, google.id], title: "Google trip secret")
        let receipt = RemoteAIProvenance.Receipt(origin: .independent, fingerprint: RemoteAIProvenance.fingerprint(trip))
        context.insert(SyncedConfigurationRecord(key: RemoteAIProvenance.tripKey(trip.id), payload: try JSONEncoder().encode(receipt)))
        try context.save()
        let profile = Profile(displayName: "Me"); profile.homeName = "Google home secret"
        let stamp = PassportStamp(countryISO2: "DE", source: .gdrive, pointOfEntryName: "Google stamp secret")
        let linked = PassportStamp(countryISO2: "DE", placeMarkID: google.id, source: .photos, pointOfEntryName: "Linked stamp secret")
        let snapshot = RemoteMCPService.snapshot(marks: [safe, google, legacy], profile: profile, trips: [trip],
            stamps: [stamp, linked], provenance: try RemoteAIProvenance.load(context: context))
        XCTAssertEqual(snapshot.marks.map(\.id), [safe.id]); XCTAssertTrue(snapshot.trips.isEmpty); XCTAssertTrue(snapshot.stamps.isEmpty)
        XCTAssertNil(snapshot.profile.homeName); XCTAssertEqual(snapshot.statistics["places"], 1)
        XCTAssertEqual(snapshot.statistics["photos"], 0); XCTAssertEqual(snapshot.statistics["trips"], 0)
        let text = String(decoding: try RemoteMCPProtocol.encoder.encode(snapshot), as: UTF8.self)
        for secret in ["Google secret", "Unverified secret", "Google trip", "Google home", "Google stamp", "Linked stamp", "400"] {
            XCTAssertFalse(text.contains(secret), "Protected contribution escaped projection: \(secret)")
        }
    }

    func testProtectedRemoteEditsRemovalsAndImportCollisionsDoNotMutateLocalData() throws {
        let container = BenchFixtures.makeInMemoryContainer(); let context = container.mainContext
        let row = mark("Google secret", id: "protected"); context.insert(row); try prove([row], origin: .google, context: context)
        let before = try UserDataSnapshot.capture(context)
        let values: [String: JSONValue] = ["confirmed": .bool(true), "id": .string(row.id.uuidString),
            "expected_updated_at": .string(ISO8601DateFormatter().string(from: row.updatedAt)),
            "note": .string("AI edit"), "confirmation": .string("REMOVE \(row.name)")]
        XCTAssertThrowsError(try RemoteMCPService.shared.executeUpdate(values, container: container))
        XCTAssertThrowsError(try RemoteMCPService.shared.executeRemove(values, container: container))
        assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context))
        // 1.19.1: an import may add to a protected place. It never overwrites existing values,
        // and the place stays private afterward.
        let collision = mark("Another name", id: "protected"); collision.note = nil
        collision.endDate = BenchFixtures.baseDate.addingTimeInterval(86_400)
        let incoming = BackupService.MarkDTO(collision)
        XCTAssertNoThrow(try RemoteAIProvenance.requireRemoteInput([incoming], backups: [], existing: [row], context: context))
        let original = BackupService.MarkDTO(row)
        _ = try BackupService.mergePlan([incoming], existing: [row]).apply(context: context, profile: nil)
        let after = try context.fetch(FetchDescriptor<PlaceMark>())
        RemoteAIProvenance.record(before: [original], after: after, contribution: .independent, context: context)
        try context.save()
        XCTAssertEqual(row.name, "Google secret"); XCTAssertEqual(row.note, original.note)
        let index = try RemoteAIProvenance.load(context: context)
        for place in after { XCTAssertFalse(index.allows(place), "\(place.name) must stay private") }
    }

    /// 1.19.1: places imported from the user's own files are eligible unless Google data reached
    /// them. Photo and Calendar rows without proof stay withheld.
    func testUserImportedFileRowsAreEligibleUnlessGoogleDataReachedThem() throws {
        let container = BenchFixtures.makeInMemoryContainer(); let context = container.mainContext
        let imported = mark("Imported city", id: "imported"); imported.source = .imported
        let googleTouched = mark("Google city", id: "google-touched"); googleTouched.source = .imported
        let legacyPhoto = mark("Legacy photo", id: "legacy-photo"); legacyPhoto.source = .photo
        let calendar = mark("Calendar city", id: "calendar"); calendar.source = .calendar
        for row in [imported, googleTouched, legacyPhoto, calendar] { context.insert(row) }
        try context.save()
        let before = BackupService.MarkDTO(googleTouched)
        googleTouched.photoCount = 12
        RemoteAIProvenance.record(before: [before], after: [googleTouched], contribution: .google, context: context)
        try context.save()
        let index = try RemoteAIProvenance.load(context: context)
        XCTAssertTrue(index.allows(imported))
        XCTAssertFalse(index.allows(googleTouched)); XCTAssertFalse(index.allows(legacyPhoto)); XCTAssertFalse(index.allows(calendar))
        let snapshot = RemoteMCPService.snapshot(marks: [imported, googleTouched, legacyPhoto, calendar], profile: nil,
            trips: [], stamps: [], provenance: index)
        XCTAssertEqual(snapshot.marks.map(\.id), [imported.id])
    }

    func testRemoteExportsFilterAllFormatsAndPortableJSONRetainsMatchingProof() throws {
        let oldNotes = RemoteMCPSettings.includeNotes, oldPhotos = RemoteMCPSettings.includePhotoMetadata
        defer { RemoteMCPSettings.includeNotes = oldNotes; RemoteMCPSettings.includePhotoMetadata = oldPhotos }
        RemoteMCPSettings.includeNotes = false; RemoteMCPSettings.includePhotoMetadata = false
        let container = BenchFixtures.makeInMemoryContainer(); let context = container.mainContext
        let safe = mark(), google = mark("Google export secret", id: "google")
        safe.note = "Private note hidden by policy"; safe.photoCount = 29
        context.insert(safe); context.insert(google)
        try prove([safe], context: context); try prove([google], origin: .google, context: context)
        let before = try UserDataSnapshot.capture(context)
        for format in ["json", "csv", "html", "xlsx"] {
            let result = try RemoteMCPService.shared.executeExport(["confirmed": .bool(true), "format": .string(format)], container: container)
            let payload = try XCTUnwrap(result.payload as? [String: Any])
            let data = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(payload["contentBase64"] as? String)))
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + format)
            try data.write(to: url); defer { try? FileManager.default.removeItem(at: url) }
            let parsed = try XCTUnwrap(BackupService.parseImportDocument(url))
            XCTAssertEqual(parsed.marks.map(\.name), [safe.name], "\(format) leaked or dropped a row")
            XCTAssertTrue(parsed.marks.allSatisfy { ($0.note ?? "").isEmpty && ($0.photoCount ?? 0) == 0 })
            if let backup = parsed.backup {
                XCTAssertNil(backup.profile); XCTAssertNil(backup.settings); XCTAssertNil(backup.photoLibrary); XCTAssertNil(backup.maplight)
                XCTAssertNoThrow(try RemoteAIProvenance.requireRemoteInput(backup.marks, backups: [backup], existing: [], context: context))
                var unproven = backup; unproven.personalRecords = nil
                XCTAssertThrowsError(try RemoteAIProvenance.requireRemoteInput(backup.marks, backups: [unproven], existing: [], context: context))
            }
        }
        let local = BackupService.exportJSON(marks: [safe, google], profileName: "Me", profile: nil, settings: nil)
        XCTAssertEqual(BackupService.decodeJSON(local)?.marks.count, 2)
        assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context))
    }

    func testProvenanceOnlyChangesInvalidateSnapshotEvenWhenMarkTimestampIsUnchanged() throws {
        let container = BenchFixtures.makeInMemoryContainer(); let context = container.mainContext
        let row = mark(); context.insert(row); try prove([row], context: context)
        let original = RemoteMCPService.snapshotSignature(marks: [row], profile: nil, trips: [], stamps: [], provenance: try RemoteAIProvenance.load(context: context))
        RemoteAIProvenance.record(before: [BackupService.MarkDTO(row)], after: [row], contribution: .google, context: context)
        try context.save()
        let changed = RemoteMCPService.snapshotSignature(marks: [row], profile: nil, trips: [], stamps: [], provenance: try RemoteAIProvenance.load(context: context))
        XCTAssertNotEqual(original, changed)
    }
}
