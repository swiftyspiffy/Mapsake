//
//  RemoteMCPTests.swift
//  MapsakeBenchTests
//
//  Remote AI Access is a projection and command boundary, never another source of truth. These
//  gates protect manually entered rows, validate encrypted wire data, exercise native attachment
//  import/export paths, and keep large-library projection cost visible before every release.

import CryptoKit
import SwiftData
import XCTest
@testable import Mapsake

@MainActor
final class RemoteMCPTests: XCTestCase {
    func testDisabledRelayIgnoresPushWithoutOpeningCloudKit() async throws {
        try XCTSkipIf(HostedServices.enabled, "Requires a source build with hosted services disabled")
        let service = RemoteMCPService.shared
        XCTAssertFalse(service.isEnabled)
        let result = await service.handleRemoteNotification(userInfo: [:])
        XCTAssertEqual(result, .noData)
    }

    private func trustedIndex(marks: [PlaceMark], trips: [SavedTrip]) -> RemoteAIProvenance.Index {
        let markRecords = marks.map { mark in
            let dto = BackupService.MarkDTO(mark)
            let value = RemoteAIProvenance.Receipt(origin: .independent,
                fingerprint: RemoteAIProvenance.fingerprint(dto), placeHash: RemoteAIProvenance.placeHash(dto))
            return SyncedConfigurationRecord(key: RemoteAIProvenance.markKey(mark.id),
                payload: try! JSONEncoder().encode(value))
        }
        let tripRecords = trips.map { trip in
            SyncedConfigurationRecord(key: RemoteAIProvenance.tripKey(trip.id),
                payload: try! JSONEncoder().encode(RemoteAIProvenance.Receipt(origin: .independent,
                    fingerprint: RemoteAIProvenance.fingerprint(trip))))
        }
        return try! RemoteAIProvenance.Index(records: markRecords + tripRecords)
    }

    private func verifiedSnapshot(marks: [PlaceMark], profile: Profile?, trips: [SavedTrip],
                                  stamps: [PassportStamp], generatedAt: Date = .now) -> RemoteMCPSnapshot {
        RemoteMCPService.snapshot(marks: marks, profile: profile, trips: trips, stamps: stamps,
            provenance: trustedIndex(marks: marks, trips: trips), generatedAt: generatedAt)
    }

    private func verifiedSignature(marks: [PlaceMark], profile: Profile?, trips: [SavedTrip],
                                   stamps: [PassportStamp]) -> String {
        RemoteMCPService.snapshotSignature(marks: marks, profile: profile, trips: trips, stamps: stamps,
            provenance: trustedIndex(marks: marks, trips: trips))
    }

    private struct Policy {
        var notes = RemoteMCPSettings.includeNotes
        var photos = RemoteMCPSettings.includePhotoMetadata
        var stamps = RemoteMCPSettings.includeStamps
        var write = RemoteMCPSettings.allowWrite
        var imports = RemoteMCPSettings.allowImport
        var exports = RemoteMCPSettings.allowExport

        func restore() {
            RemoteMCPSettings.includeNotes = notes
            RemoteMCPSettings.includePhotoMetadata = photos
            RemoteMCPSettings.includeStamps = stamps
            RemoteMCPSettings.allowWrite = write
            RemoteMCPSettings.allowImport = imports
            RemoteMCPSettings.allowExport = exports
        }
    }

    func testRelayCiphertextRoundTripsAndRejectsWrongKeyAndTampering() throws {
        let key = Data(repeating: 0x42, count: 32)
        let otherKey = Data(repeating: 0x43, count: 32)
        let plaintext = Data("hand-entered travel history".utf8)
        let ciphertext = try RemoteMCPProtocol.seal(plaintext, relayKey: key)

        XCTAssertNotEqual(ciphertext, plaintext)
        XCTAssertFalse(String(decoding: ciphertext, as: UTF8.self).contains("travel history"))
        XCTAssertEqual(try RemoteMCPProtocol.open(ciphertext, relayKey: key), plaintext)
        XCTAssertThrowsError(try RemoteMCPProtocol.open(ciphertext, relayKey: otherKey))

        var tampered = ciphertext
        tampered[tampered.index(before: tampered.endIndex)] ^= 1
        XCTAssertThrowsError(try RemoteMCPProtocol.open(tampered, relayKey: key))
    }

    func testPairingWireIdentifiersMatchTheServerContract() throws {
        XCTAssertEqual(
            RemoteMCPProtocol.pairingRecordName(code: "abcde-23456"),
            "mcp-pair-82a15347a056ccbf451fbd1c865eed21"
        )
        XCTAssertEqual(
            RemoteMCPProtocol.pairingRecordName(code: " ABCDE 23456 "),
            RemoteMCPProtocol.pairingRecordName(code: "abcde-23456")
        )
        let value = RemoteMCPPairEnvelope(
            relayID: String(repeating: "a", count: 32),
            relayKey: Data(repeating: 0x31, count: 32).base64EncodedString(),
            tokenVersion: "7", scopes: ["mapsake.read", "mapsake.import"])
        let envelope = try RemoteMCPProtocol.pairingEnvelope(value)
        XCTAssertGreaterThan(envelope.count, 32 + 12 + 16)
        XCTAssertFalse(String(decoding: envelope, as: UTF8.self).contains(value.relayID))
        XCTAssertFalse(String(decoding: envelope, as: UTF8.self).contains(value.relayKey))
    }

    func testEveryRemoteWriteKindRequiresItsCurrentCloudKitScope() {
        XCTAssertEqual(RemoteMCPService.requiredScope(forCommandKind: "markPlace"), "mapsake.write")
        XCTAssertEqual(RemoteMCPService.requiredScope(forCommandKind: "updatePlace"), "mapsake.write")
        XCTAssertEqual(RemoteMCPService.requiredScope(forCommandKind: "removePlace"), "mapsake.write")
        XCTAssertEqual(RemoteMCPService.requiredScope(forCommandKind: "prepareImport"), "mapsake.import")
        XCTAssertEqual(RemoteMCPService.requiredScope(forCommandKind: "commitImport"), "mapsake.import")
        XCTAssertEqual(RemoteMCPService.requiredScope(forCommandKind: "export"), "mapsake.export")
        XCTAssertNil(RemoteMCPService.requiredScope(forCommandKind: "unknown"))
    }

    func testRemotePolicyNarrowingRoundTripsAndRemovesServerScopes() {
        let old = Policy()
        defer { old.restore() }

        RemoteMCPSettings.allowWrite = false
        RemoteMCPSettings.allowImport = false
        RemoteMCPSettings.allowExport = false
        XCTAssertFalse(RemoteMCPSettings.allowWrite)
        XCTAssertFalse(RemoteMCPSettings.allowImport)
        XCTAssertFalse(RemoteMCPSettings.allowExport)
        XCTAssertEqual(RemoteMCPSettings.scopes, ["mapsake.read"])

        RemoteMCPSettings.allowImport = true
        XCTAssertEqual(RemoteMCPSettings.scopes, ["mapsake.read", "mapsake.import"])
    }

    func testProjectionPreservesEveryManualFieldAndNeverMutatesTheStore() throws {
        let old = Policy()
        defer { old.restore() }
        RemoteMCPSettings.includeNotes = true
        RemoteMCPSettings.includePhotoMetadata = true
        RemoteMCPSettings.includeStamps = false

        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let day = BenchFixtures.baseDate
        let manual = PlaceMark(
            id: UUID(uuidString: "a39e1273-8eab-454a-83e3-2752c9335635")!,
            status: .visited, kind: .custom, gazetteerID: nil,
            name: "Sample garden", subtitle: "Private place",
            latitude: 51.234567, longitude: 7.123456, countryISO2: "DE",
            regionCode: "DE.07", continentCode: "EU", startDate: day,
            endDate: day.addingTimeInterval(86_400), note: "Entered by hand, keep exactly",
            presenceDays: [day], photoCount: 0, source: .manual,
            createdAt: day.addingTimeInterval(-100), updatedAt: day.addingTimeInterval(100))
        manual.dayCountOverride = 4
        context.insert(manual)
        RemoteAIProvenance.record(before: [], after: try context.fetch(FetchDescriptor<PlaceMark>()),
            contribution: .independent, context: context)
        try context.save()
        let before = try UserDataSnapshot.capture(context)

        let snapshot = verifiedSnapshot(
            marks: [manual], profile: nil, trips: [], stamps: [], generatedAt: day)
        let encoded = try RemoteMCPProtocol.encoder.encode(snapshot)
        let decoded = try RemoteMCPProtocol.decoder.decode(RemoteMCPSnapshot.self, from: encoded)

        let projected = try XCTUnwrap(decoded.marks.first)
        XCTAssertEqual(projected.id, manual.id)
        XCTAssertEqual(projected.status, manual.statusRaw)
        XCTAssertEqual(projected.kind, manual.kindRaw)
        XCTAssertEqual(projected.name, manual.name)
        XCTAssertEqual(projected.subtitle, manual.subtitle)
        XCTAssertEqual(projected.latitude, manual.latitude)
        XCTAssertEqual(projected.longitude, manual.longitude)
        XCTAssertEqual(projected.countryISO2, manual.countryISO2)
        XCTAssertEqual(projected.regionCode, manual.regionCode)
        XCTAssertEqual(projected.continentCode, manual.continentCode)
        XCTAssertEqual(projected.startDate, manual.startDate)
        XCTAssertEqual(projected.endDate, manual.endDate)
        XCTAssertEqual(projected.note, manual.note)
        XCTAssertEqual(projected.source, EntrySource.manual.rawValue)
        XCTAssertEqual(projected.daysSpent, 4)
        XCTAssertEqual(projected.photoCount, nil)
        assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context))
    }

    func testProjectionPoliciesOnlyRemoveDisposableFieldsNotSourceData() throws {
        let old = Policy()
        defer { old.restore() }
        let day = BenchFixtures.baseDate
        let mark = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "2950159", name: "Berlin",
            countryISO2: "DE", startDate: day, endDate: day,
            note: "private note", presenceDays: [day], photoCount: 12, source: .manual)
        let container = BenchFixtures.makeInMemoryContainer()
        container.mainContext.insert(mark)
        try container.mainContext.save()
        let before = try UserDataSnapshot.capture(container.mainContext)

        RemoteMCPSettings.includeNotes = false
        RemoteMCPSettings.includePhotoMetadata = false
        let hidden = verifiedSnapshot(
            marks: [mark], profile: nil, trips: [], stamps: [], generatedAt: day)
        XCTAssertNil(hidden.marks[0].note)
        XCTAssertNil(hidden.marks[0].presenceDays)
        XCTAssertNil(hidden.marks[0].photoCount)

        RemoteMCPSettings.includeNotes = true
        RemoteMCPSettings.includePhotoMetadata = true
        let included = verifiedSnapshot(
            marks: [mark], profile: nil, trips: [], stamps: [], generatedAt: day)
        XCTAssertEqual(included.marks[0].note, "private note")
        XCTAssertEqual(included.marks[0].presenceDays, [day])
        XCTAssertEqual(included.marks[0].photoCount, 12)
        assertUserDataMutation(
            from: before, to: try UserDataSnapshot.capture(container.mainContext))
    }

    func testEveryProjectedProfileFieldInvalidatesTheDisposableSnapshotSignature() {
        let profile = Profile(displayName: "Sample")
        var signature = verifiedSignature(
            marks: [], profile: profile, trips: [], stamps: [])
        let changes: [() -> Void] = [
            { profile.homeName = "Berlin" },
            { profile.homeCountryISO2 = "DE" },
            { profile.homeRegionCode = "DE-BE" },
            { profile.homeLatitude = 52.52 },
            { profile.homeLongitude = 13.405 },
        ]
        for change in changes {
            change()
            let next = verifiedSignature(
                marks: [], profile: profile, trips: [], stamps: [])
            XCTAssertNotEqual(next, signature)
            signature = next
        }
    }

    func testPassportImagesOCRAndChipFieldsNeverEnterTheProjection() throws {
        let old = Policy()
        defer { old.restore() }
        RemoteMCPSettings.includeNotes = true
        RemoteMCPSettings.includeStamps = true
        let stamp = PassportStamp(
            countryISO2: "DE", gazetteerID: "FRA", source: .photos,
            assetLocalID: "secret-photo-local-id", assetCloudID: "secret-photo-cloud-id",
            pointOfEntryName: "Frankfurt", method: .plane, type: .entry,
            entryDate: BenchFixtures.baseDate, note: "Safe note", pageNumber: 3,
            ocrText: "SECRET RAW OCR", cropRect: "0.1,0.2,0.3,0.4")
        let snapshot = verifiedSnapshot(
            marks: [], profile: nil, trips: [], stamps: [stamp],
            generatedAt: BenchFixtures.baseDate)
        let json = String(decoding: try RemoteMCPProtocol.encoder.encode(snapshot), as: UTF8.self)

        XCTAssertEqual(snapshot.stamps.count, 1)
        XCTAssertEqual(snapshot.stamps[0].pointOfEntryName, "Frankfurt")
        XCTAssertEqual(snapshot.stamps[0].note, "Safe note")
        for secret in ["secret-photo-local-id", "secret-photo-cloud-id", "SECRET RAW OCR", "0.1,0.2,0.3,0.4", "passportNumber", "dateOfBirth"] {
            XCTAssertFalse(json.contains(secret), "projection leaked \(secret)")
        }
    }

    func testEveryManualOnlyFixtureRowSurvivesProjectionAndEncryptionAtEveryTier() throws {
        let old = Policy()
        defer { old.restore() }
        RemoteMCPSettings.includeNotes = true
        RemoteMCPSettings.includePhotoMetadata = false
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let container = BenchFixtures.makeInMemoryContainer()
            let context = container.mainContext
            BenchFixtures.seed(into: context, tier: tier, dataProfile: .manualOnly)
            let marks = try context.fetch(FetchDescriptor<PlaceMark>())
            let before = try UserDataSnapshot.capture(context)
            let expected = Dictionary(uniqueKeysWithValues: marks.map { ($0.id, BackupService.MarkDTO($0)) })

            let snapshot = verifiedSnapshot(
                marks: marks, profile: nil, trips: [], stamps: [], generatedAt: BenchFixtures.baseDate)
            let plain = try RemoteMCPProtocol.encoder.encode(snapshot)
            let key = Data(repeating: UInt8(10 + expected.count % 200), count: 32)
            let decoded = try RemoteMCPProtocol.decoder.decode(
                RemoteMCPSnapshot.self,
                from: RemoteMCPProtocol.open(
                    RemoteMCPProtocol.seal(plain, relayKey: key), relayKey: key))

            XCTAssertEqual(Set(decoded.marks.map(\.id)), Set(expected.keys), "lost rows at \(tier.rawValue)")
            XCTAssertTrue(decoded.marks.allSatisfy { $0.source == EntrySource.manual.rawValue })
            XCTAssertTrue(decoded.marks.allSatisfy { $0.photoCount == nil })
            for projected in decoded.marks {
                let source = try XCTUnwrap(expected[projected.id])
                XCTAssertEqual(projected.name, source.name)
                XCTAssertEqual(projected.note, source.note)
                XCTAssertEqual(projected.startDate, source.startDate)
                XCTAssertEqual(projected.gazetteerID, source.gazetteerID)
            }
            assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context))
            BenchWorld.retain(container)
        }
    }

    func testFlightyAttachmentUsesTheNativeParserWithoutWritingData() async throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let manual = PlaceMark(
            status: .visited, kind: .custom, name: "Family cabin",
            note: "Do not touch", source: .manual)
        context.insert(manual)
        RemoteAIProvenance.record(before: [], after: try context.fetch(FetchDescriptor<PlaceMark>()),
            contribution: .independent, context: context)
        try context.save()
        let before = try UserDataSnapshot.capture(context)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapsake-mcp-flighty-\(UUID().uuidString).csv")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("Date,From,To\n2026-08-20,SFO,YVR\n".utf8).write(to: url, options: .atomic)

        XCTAssertEqual(RemoteMCPService.remoteImportSource(url: url, requested: "auto"), "flighty")
        let parsed = try await RemoteMCPService.parseRemoteImport(url: url, source: "flighty")

        XCTAssertGreaterThanOrEqual(parsed.marks.count, 2)
        let airports = parsed.marks.filter { $0.kind == PlaceKind.airport.rawValue }
        XCTAssertTrue(Set(airports.compactMap(\.gazetteerID)).isSuperset(of: ["SFO", "YVR"]))
        assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context))
    }

    func testRemoteImportCommitRecoversConflictAndReimportIsIdempotent() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let id = UUID(uuidString: "a72eeebf-ff88-4fbb-aa5c-009ec0fa757a")!
        let local = PlaceMark(
            id: id, status: .visited, kind: .custom, name: "My spelling",
            note: "Irreplaceable manual detail", source: .manual,
            createdAt: BenchFixtures.baseDate, updatedAt: BenchFixtures.baseDate)
        context.insert(local)
        RemoteAIProvenance.record(before: [], after: try context.fetch(FetchDescriptor<PlaceMark>()),
            contribution: .independent, context: context)
        try context.save()
        let incoming = PlaceMark(
            id: id, status: .visited, kind: .custom, name: "Import spelling",
            note: "Different imported detail", source: .imported,
            createdAt: BenchFixtures.baseDate, updatedAt: BenchFixtures.baseDate)
        let previewID = "test-\(UUID().uuidString)"
        let plan = RemoteMCPImportPlan(
            previewOperationID: previewID, confirmationToken: "exact-token",
            filename: "history.json", source: "mapsake", createdAt: .now,
            marks: [BackupService.MarkDTO(incoming)], backups: [],
            restoreBackupSidecars: false,
            inputSHA256: String(repeating: "a", count: 64))
        try RemoteMCPService.saveImportPlan(plan)
        let values: [String: JSONValue] = [
            "preview_operation_id": .string(previewID),
            "confirmation_token": .string("exact-token"),
            "confirmed": .bool(true),
        ]

        XCTAssertThrowsError(try RemoteMCPService.shared.executeCommitImport([
            "preview_operation_id": .string(previewID),
            "confirmation_token": .string("exact-token"),
        ], container: container))
        XCTAssertEqual(try context.fetch(FetchDescriptor<PlaceMark>()).count, 1,
                       "a reviewed import must still wait for explicit user approval")

        let first = try RemoteMCPService.shared.executeCommitImport(values, container: container)
        var marks = try context.fetch(FetchDescriptor<PlaceMark>())
        XCTAssertTrue(first.changedData)
        XCTAssertEqual(marks.count, 2)
        XCTAssertEqual(marks.first(where: { $0.id == id })?.name, "My spelling")
        XCTAssertEqual(marks.first(where: { $0.id == id })?.note, "Irreplaceable manual detail")
        XCTAssertEqual(marks.first(where: { $0.id == id })?.source, .manual)
        XCTAssertTrue(marks.contains { $0.id != id && $0.name == "Import spelling" })

        let secondID = "test-\(UUID().uuidString)"
        var repeated = plan
        repeated.previewOperationID = secondID
        repeated.confirmationToken = "repeat-token"
        try RemoteMCPService.saveImportPlan(repeated)
        let second = try RemoteMCPService.shared.executeCommitImport([
            "preview_operation_id": .string(secondID),
            "confirmation_token": .string("repeat-token"),
            "confirmed": .bool(true),
        ], container: container)
        marks = try context.fetch(FetchDescriptor<PlaceMark>())
        XCTAssertFalse(second.changedData)
        XCTAssertEqual(marks.count, 2)
        XCTAssertEqual(marks.first(where: { $0.id == id })?.note, "Irreplaceable manual detail")
        BenchWorld.retain(container)
    }

    func testReviewedImportPlanRetainsEncryptedUploadForAnotherDevice() throws {
        let plan = RemoteMCPImportPlan(
            previewOperationID: "preview-cross-device", confirmationToken: "reviewed-token",
            filename: "Flighty.csv", source: "flighty", createdAt: BenchFixtures.baseDate,
            marks: [], backups: [], restoreBackupSidecars: false,
            inputSHA256: String(repeating: "a", count: 64),
            uploadID: "encrypted-upload", uploadChunkCount: 17)
        let decoded = try RemoteMCPProtocol.decoder.decode(
            RemoteMCPImportPlan.self,
            from: RemoteMCPProtocol.encoder.encode(plan))
        XCTAssertEqual(decoded.previewOperationID, "preview-cross-device")
        XCTAssertEqual(decoded.confirmationToken, "reviewed-token")
        XCTAssertEqual(decoded.inputSHA256, String(repeating: "a", count: 64))
        XCTAssertEqual(decoded.uploadID, "encrypted-upload")
        XCTAssertEqual(decoded.uploadChunkCount, 17)
    }

    func testStaleRemoteUpdateCannotOverwriteANewerManualEdit() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let current = Date(timeIntervalSince1970: 1_777_777_777)
        let mark = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "3169070", name: "Rome",
            countryISO2: "IT", note: "new local note", source: .manual,
            createdAt: current.addingTimeInterval(-100), updatedAt: current)
        context.insert(mark)
        RemoteAIProvenance.record(before: [], after: try context.fetch(FetchDescriptor<PlaceMark>()),
            contribution: .independent, context: context)
        try context.save()
        let before = try UserDataSnapshot.capture(context)
        let oldDate = ISO8601DateFormatter().string(from: current.addingTimeInterval(-60))

        XCTAssertThrowsError(try RemoteMCPService.shared.executeUpdate([
            "confirmed": .bool(true), "id": .string(mark.id.uuidString),
            "expected_updated_at": .string(oldDate), "note": .string("stale overwrite"),
        ], container: container)) { error in
            guard let remoteError = error as? RemoteMCPError,
                  case .staleRecord = remoteError else {
                return XCTFail("unexpected error: \(error)")
            }
        }
        assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context))
        XCTAssertEqual(mark.note, "new local note")
    }

    func testAdditiveRemoteMarkCannotOverwriteAnExistingManualRecord() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let mark = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "3169070", name: "My Rome",
            countryISO2: "IT", startDate: BenchFixtures.baseDate,
            endDate: BenchFixtures.baseDate, note: "Irreplaceable manual note", source: .manual)
        context.insert(mark)
        RemoteAIProvenance.record(before: [], after: try context.fetch(FetchDescriptor<PlaceMark>()),
            contribution: .independent, context: context)
        try context.save()
        let before = try UserDataSnapshot.capture(context)

        XCTAssertThrowsError(try RemoteMCPService.shared.executeMark([
            "confirmed": .bool(true), "name": .string("Rome"),
            "kind": .string("city"), "country_iso2": .string("IT"),
            "status": .string("visited"), "start_date": .string("2030-01-01"),
            "note": .string("remote replacement"),
        ], container: container)) { error in
            guard case .existingPlaceRequiresExactUpdate = error as? RemoteMCPError else {
                return XCTFail("unexpected error: \(error)")
            }
        }
        assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context))
        XCTAssertEqual(mark.name, "My Rome")
        XCTAssertEqual(mark.note, "Irreplaceable manual note")
        XCTAssertEqual(mark.startDate, BenchFixtures.baseDate)
    }

    func testConfirmedRemoteMarkAddsOnlyTheRequestedPlaceAndMissingAncestors() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let manual = PlaceMark(
            status: .visited, kind: .custom, name: "Family garden",
            note: "Keep this exactly", source: .manual)
        context.insert(manual)
        RemoteAIProvenance.record(before: [], after: try context.fetch(FetchDescriptor<PlaceMark>()),
            contribution: .independent, context: context)
        try context.save()
        let manualBefore = BackupService.MarkDTO(manual)

        let result = try RemoteMCPService.shared.executeMark([
            "confirmed": .bool(true), "name": .string("Rome"),
            "kind": .string("city"), "country_iso2": .string("IT"),
            "status": .string("visited"), "start_date": .string("2030-01-01"),
        ], container: container)

        XCTAssertTrue(result.changedData)
        let marks = try context.fetch(FetchDescriptor<PlaceMark>())
        XCTAssertTrue(marks.contains {
            $0.kind == .city && $0.gazetteerID == "3169070" && $0.status == .visited
        })
        XCTAssertEqual(BackupService.MarkDTO(manual), manualBefore,
                       "an additive remote mark must not rewrite an unrelated manual row")
        BenchWorld.retain(container)
    }

    func testMalformedRemoteDateCannotClearAValidManualDate() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let mark = PlaceMark(
            status: .visited, kind: .custom, name: "Family place",
            startDate: BenchFixtures.baseDate, endDate: BenchFixtures.baseDate,
            note: "Manual", source: .manual)
        context.insert(mark)
        RemoteAIProvenance.record(before: [], after: try context.fetch(FetchDescriptor<PlaceMark>()),
            contribution: .independent, context: context)
        try context.save()
        let before = try UserDataSnapshot.capture(context)
        let expected = ISO8601DateFormatter().string(from: mark.updatedAt)

        XCTAssertThrowsError(try RemoteMCPService.shared.executeUpdate([
            "confirmed": .bool(true), "id": .string(mark.id.uuidString),
            "expected_updated_at": .string(expected),
            "start_date": .string("not-a-date"),
        ], container: container))
        assertUserDataMutation(from: before, to: try UserDataSnapshot.capture(context))
        XCTAssertEqual(mark.startDate, BenchFixtures.baseDate)
    }

    func testConfirmedRemoteUpdateChangesOnlyTheExactManualRow() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let target = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "3169070", name: "Rome",
            countryISO2: "IT", note: "Old exact note", source: .manual)
        let unrelated = PlaceMark(
            status: .visited, kind: .custom, name: "Family garden",
            note: "Never rewrite this", source: .manual)
        context.insert(target)
        context.insert(unrelated)
        RemoteAIProvenance.record(before: [], after: try context.fetch(FetchDescriptor<PlaceMark>()),
            contribution: .independent, context: context)
        try context.save()
        let unrelatedBefore = BackupService.MarkDTO(unrelated)
        let expected = ISO8601DateFormatter().string(from: target.updatedAt)

        let result = try RemoteMCPService.shared.executeUpdate([
            "confirmed": .bool(true), "id": .string(target.id.uuidString),
            "expected_updated_at": .string(expected), "note": .string("Reviewed remote note"),
            "days_spent": .number(7),
        ], container: container)

        XCTAssertTrue(result.changedData)
        XCTAssertEqual(target.note, "Reviewed remote note")
        XCTAssertEqual(target.dayCountOverride, 7)
        XCTAssertEqual(BackupService.MarkDTO(unrelated), unrelatedBefore,
                       "an exact remote update must not rewrite another manual row")
        BenchWorld.retain(container)
    }

    func testRemoteRemoveRequiresFreshExactConfirmationAndDeletesOnlyTarget() throws {
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let target = PlaceMark(
            status: .visited, kind: .custom, name: "Old temporary place", source: .manual)
        let retained = PlaceMark(
            status: .lived, kind: .custom, name: "Family home",
            note: "Keep forever", source: .manual)
        context.insert(target)
        context.insert(retained)
        RemoteAIProvenance.record(before: [], after: try context.fetch(FetchDescriptor<PlaceMark>()),
            contribution: .independent, context: context)
        try context.save()
        let retainedBefore = BackupService.MarkDTO(retained)
        let expected = ISO8601DateFormatter().string(from: target.updatedAt)

        XCTAssertThrowsError(try RemoteMCPService.shared.executeRemove([
            "id": .string(target.id.uuidString), "expected_updated_at": .string(expected),
            "confirmation": .string("REMOVE something else"),
        ], container: container))
        XCTAssertEqual(try context.fetch(FetchDescriptor<PlaceMark>()).count, 2)

        let result = try RemoteMCPService.shared.executeRemove([
            "id": .string(target.id.uuidString), "expected_updated_at": .string(expected),
            "confirmation": .string("REMOVE Old temporary place"),
        ], container: container)

        XCTAssertTrue(result.changedData)
        let verificationContext = ModelContext(container)
        let remaining = try verificationContext.fetch(FetchDescriptor<PlaceMark>())
        XCTAssertFalse(remaining.contains { $0.id == target.id })
        let preserved = try XCTUnwrap(remaining.first { $0.id == retained.id })
        XCTAssertEqual(BackupService.MarkDTO(preserved), retainedBefore,
                       "an exact remote removal must preserve every unrelated manual field")
        BenchWorld.retain(container)
    }

    func testSnapshotChunkingReassemblesLargeCiphertextExactly() throws {
        let data = Data((0..<(RemoteMCPProtocol.maxCipherChunkBytes * 3 + 17)).map {
            UInt8(truncatingIfNeeded: $0)
        })
        let chunks = RemoteMCPProtocol.chunk(data)
        XCTAssertEqual(chunks.count, 4)
        XCTAssertTrue(chunks.dropLast().allSatisfy {
            $0.count == RemoteMCPProtocol.maxCipherChunkBytes
        })
        XCTAssertEqual(chunks.reduce(into: Data()) { $0.append($1) }, data)
        XCTAssertEqual(RemoteMCPProtocol.sha256Hex(data),
                       SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }

    func testEncryptedProjectionPerformanceAcrossEveryTier() throws {
        let old = Policy()
        defer { old.restore() }
        RemoteMCPSettings.includeNotes = true
        RemoteMCPSettings.includePhotoMetadata = true
        for tier in BenchFixtures.Tier.allCases where BenchTiers.includes(tier) {
            let world = BenchWorld.seededMarks(tier: tier)
            let marks = try world.container.mainContext.fetch(FetchDescriptor<PlaceMark>())
            let key = Data(repeating: 0x52, count: 32)
            var ciphertext = Data()
            let provenance = trustedIndex(marks: marks, trips: [])
            try Bench.measure(
                "remoteMCP.projectEncrypt@\(tier.rawValue)",
                op: "remoteMCP.projectEncrypt", tier: tier,
                iterations: tier == .stress ? 3 : 8, warmup: 1
            ) {
                let snapshot = RemoteMCPService.snapshot(
                    marks: marks, profile: world.profile, trips: [], stamps: [], provenance: provenance)
                let plaintext = try RemoteMCPProtocol.encoder.encode(snapshot)
                ciphertext = try RemoteMCPProtocol.seal(plaintext, relayKey: key)
                _ = RemoteMCPProtocol.chunk(ciphertext)
            }
            XCTAssertFalse(ciphertext.isEmpty)
        }
    }
}
