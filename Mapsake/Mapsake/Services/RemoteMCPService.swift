//
//  RemoteMCPService.swift
//  Mapsake
//
//  End-to-end encrypted CloudKit relay for ChatGPT, Claude, and other MCP clients. The app remains
//  authoritative: snapshots are disposable read projections, and every write is validated and
//  committed here against the current local/CloudKit-backed store. The Mapsake website retains no
//  plaintext travel records and the feature remains useful while this app is not in the foreground.
//

import Foundation
import CloudKit
import SwiftData
import CryptoKit
import Security
import OSLog
#if canImport(UIKit)
import UIKit
#endif

@MainActor
@Observable
final class RemoteMCPService {
    static let shared = RemoteMCPService()

    static let containerID = "iCloud.org.example.Mapsake"
    static let relayMetaType = "MCPRelayMeta"
    static let snapshotChunkType = "MCPSnapshotChunk"
    static let pairingType = "MCPPairing"
    static let grantType = "MCPGrant"
    static let commandType = "MCPCommand"
    static let commandChunkType = "MCPCommandChunk"
    static let resultType = "MCPResult"
    static let resultChunkType = "MCPResultChunk"
    static let uploadChunkType = "MCPUploadChunk"
    static let commandSubscriptionPrefix = "mapsake.remoteMCP.commands.v1"

    private var container: ModelContainer?
    private var refreshTask: Task<Void, Never>?
    private var processing = false
    private var publishing = false

    private(set) var isEnabled = HostedServices.enabled && RemoteMCPSettings.isEnabled
    private(set) var isWorking = false
    private(set) var pairingCode: String?
    private(set) var pairingExpiresAt: Date?
    private(set) var lastSnapshotDate = RemoteMCPSettings.lastSnapshotDate
    private(set) var lastError = RemoteMCPSettings.lastError

    // Accessing the disabled relay must also work in builds without CloudKit entitlements.
    @ObservationIgnored private lazy var cloudContainer = CKContainer(identifier: Self.containerID)
    private var database: CKDatabase { cloudContainer.publicCloudDatabase }

    private init() {}

    func configure(container: ModelContainer) {
        self.container = container
        RemoteAIProvenance.configure(container: container)
        isEnabled = HostedServices.enabled && RemoteMCPSettings.isEnabled
        guard isEnabled else { return }
        BackgroundSyncService.shared.schedule()
        Task {
            await registerForNotificationsAndSubscription()
            await refreshIfNeeded(reason: "configure", force: false)
            await processPendingCommands(reason: "configure")
            await cleanupExpiredRelayRecordsIfNeeded()
        }
    }

    func setEnabled(_ enabled: Bool) async {
        guard HostedServices.enabled, enabled != isEnabled else { return }
        isWorking = true
        defer { isWorking = false }
        if enabled {
            guard RemoteMCPSettings.credentials(createIfMissing: true) != nil else {
                record(error: RemoteMCPError.invalidRelayKey)
                return
            }
            do {
                _ = try await cloudContainer.accountStatus()
                RemoteMCPSettings.isEnabled = true
                isEnabled = true
                try await ensureRelayMeta()
                await registerForNotificationsAndSubscription()
                try await publishSnapshot(force: true)
                BackgroundSyncService.shared.schedule()
                clearError()
            } catch {
                RemoteMCPSettings.isEnabled = false
                isEnabled = false
                record(error: error)
            }
        } else {
            do {
                try await revokeRelay()
                RemoteMCPSettings.isEnabled = false
                isEnabled = false
                pairingCode = nil
                pairingExpiresAt = nil
                await deleteRelayRecords()
                clearError()
            } catch {
                // Never show this feature as off while an old OAuth token could still pass the
                // server's authoritative CloudKit check. The user can retry after iCloud returns.
                RemoteMCPSettings.isEnabled = true
                isEnabled = true
                record(error: error)
            }
        }
    }

    /// Disable the current relay, remove its CloudKit records, and mint a new identity/key. This is
    /// the hard "disconnect every AI client" path; old OAuth tokens cannot name or decrypt the new
    /// relay even if an old CloudKit chunk is still being garbage-collected.
    func disconnectAll() async {
        isWorking = true
        defer { isWorking = false }
        let oldCredentials = RemoteMCPSettings.credentials(createIfMissing: false)
        do {
            try await revokeRelay(relayID: oldCredentials?.relayID)
        } catch {
            record(error: error)
            return
        }
        RemoteMCPSettings.isEnabled = false
        isEnabled = false
        if let oldCredentials { await deleteRelayRecords(relayID: oldCredentials.relayID) }
        guard RemoteMCPSettings.rotateCredentials() != nil else {
            record(error: RemoteMCPError.invalidRelayKey)
            return
        }
        RemoteMCPSettings.isEnabled = true
        isEnabled = true
        do {
            try await ensureRelayMeta()
            try await publishSnapshot(force: true)
            await registerForNotificationsAndSubscription()
            BackgroundSyncService.shared.schedule()
            clearError()
        } catch { record(error: error) }
    }

    func createPairingCode() async {
        guard isEnabled,
              let credentials = RemoteMCPSettings.credentials(createIfMissing: false) else {
            record(error: RemoteMCPError.disabled)
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            try await ensureRelayMeta()
            try await publishSnapshot(force: false)
            let code = Self.randomPairingCode()
            let expires = Date().addingTimeInterval(10 * 60)
            let envelope = try RemoteMCPProtocol.pairingEnvelope(RemoteMCPPairEnvelope(
                relayID: credentials.relayID,
                relayKey: credentials.relayKey.base64EncodedString(),
                tokenVersion: credentials.tokenVersion,
                scopes: RemoteMCPSettings.scopes))
            let record = CKRecord(
                recordType: Self.pairingType,
                recordID: CKRecord.ID(recordName: RemoteMCPProtocol.pairingRecordName(code: code)))
            record["envelope"] = envelope as CKRecordValue
            record["expiresAt"] = Self.iso.string(from: expires) as CKRecordValue
            record["relayID"] = credentials.relayID as CKRecordValue
            record["protocolVersion"] = RemoteMCPProtocol.version as CKRecordValue
            _ = try await database.save(record)
            pairingCode = Self.displayPairingCode(code)
            pairingExpiresAt = expires
            clearError()
            Log.sync.info("Created a one-time Remote MCP pairing record")
        } catch { record(error: error) }
    }

    func refreshNow() async {
        guard isEnabled else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await publishSnapshot(force: true)
            await processPendingCommands(reason: "manual")
            clearError()
        } catch { record(error: error) }
    }

    func refreshAuthorizationAndSnapshot() async {
        guard isEnabled else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await ensureRelayMeta()
            try await publishSnapshot(force: true)
            clearError()
        } catch { record(error: error) }
    }

    func scheduleSnapshotRefresh() {
        guard isEnabled else { return }
        refreshTask?.cancel()
        refreshTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await refreshIfNeeded(reason: "data-change", force: false)
        }
    }

    func refreshIfNeeded(reason: String, force: Bool) async {
        guard isEnabled else { return }
        do {
            try await publishSnapshot(force: force)
            Log.sync.debug("Remote MCP snapshot check completed (\(reason, privacy: .public))")
        } catch { record(error: error) }
    }

    // MARK: Snapshot projection

    func publishSnapshot(force: Bool) async throws {
        guard !publishing, isEnabled, let container,
              let credentials = RemoteMCPSettings.credentials(createIfMissing: false) else { return }
        guard SavedTripStore.shared.isReadable else { throw SavedTripStore.CreationError.unreadableStore }
        publishing = true
        defer { publishing = false }
        let context = ModelContext(container)
        let marks = try context.fetch(FetchDescriptor<PlaceMark>())
        let profiles = try context.fetch(FetchDescriptor<Profile>())
        let profile = Profile.preferred(in: profiles, recoveredShareCode: FriendSharing.recoveredShareCode)
        let stamps = RemoteMCPSettings.includeStamps
            ? try context.fetch(FetchDescriptor<PassportStamp>()) : []
        let trips = SavedTripStore.shared.trips
        let provenance = try RemoteAIProvenance.load(context: context)
        let signature = Self.snapshotSignature(marks: marks, profile: profile, trips: trips, stamps: stamps, provenance: provenance)
        if !force, signature == UserDefaults.standard.string(forKey: RemoteMCPSettings.lastSnapshotSignatureKey),
           let date = RemoteMCPSettings.lastSnapshotDate,
           Date().timeIntervalSince(date) < 6 * 3600 { return }

        let snapshot = Self.snapshot(marks: marks, profile: profile, trips: trips, stamps: stamps, provenance: provenance)
        let (ciphertext, chunks) = try await Task.detached(priority: .utility) {
            let plaintext = try RemoteMCPProtocol.encode(snapshot)
            let ciphertext = try RemoteMCPProtocol.seal(
                plaintext, relayKey: credentials.relayKey)
            return (ciphertext, RemoteMCPProtocol.chunk(ciphertext))
        }.value
        guard !chunks.isEmpty, chunks.count <= 400 else { throw RemoteMCPError.importTooLarge }
        let generation = Self.randomHex(bytes: 8)
        let expiration = Date().addingTimeInterval(45 * 24 * 3600)
        let records = chunks.enumerated().map { index, data -> CKRecord in
            let name = String(format: "mcp-snapshot-%@-%@-%04d", credentials.relayID, generation, index)
            let record = CKRecord(recordType: Self.snapshotChunkType, recordID: CKRecord.ID(recordName: name))
            record["relayID"] = credentials.relayID as CKRecordValue
            record["generation"] = generation as CKRecordValue
            record["index"] = index as CKRecordValue
            record["payload"] = data as CKRecordValue
            record["expiresAt"] = expiration as CKRecordValue
            return record
        }
        // Every chunk becomes durable before the metadata pointer changes. A partial upload can
        // leave only disposable orphan ciphertext; readers keep using the complete prior snapshot.
        try await saveInBatches(records)

        let metaID = CKRecord.ID(recordName: "mcp-relay-\(credentials.relayID)")
        let oldMeta = try? await database.record(for: metaID)
        let oldGeneration = oldMeta?["snapshotGeneration"] as? String
        let oldCount = (oldMeta?["snapshotChunkCount"] as? String).flatMap(Int.init) ?? 0
        let meta = oldMeta ?? CKRecord(recordType: Self.relayMetaType, recordID: metaID)
        meta["enabled"] = true as CKRecordValue
        meta["relayID"] = credentials.relayID as CKRecordValue
        meta["tokenVersion"] = credentials.tokenVersion as CKRecordValue
        meta["protocolVersion"] = RemoteMCPProtocol.version as CKRecordValue
        meta["snapshotGeneration"] = generation as CKRecordValue
        meta["snapshotChunkCount"] = String(chunks.count) as CKRecordValue
        meta["snapshotHash"] = RemoteMCPProtocol.sha256Hex(ciphertext) as CKRecordValue
        meta["snapshotUpdatedAt"] = Self.iso.string(from: snapshot.generatedAt) as CKRecordValue
        _ = try await database.save(meta)

        UserDefaults.standard.set(signature, forKey: RemoteMCPSettings.lastSnapshotSignatureKey)
        RemoteMCPSettings.lastSnapshotDate = snapshot.generatedAt
        lastSnapshotDate = snapshot.generatedAt
        clearError()
        Log.sync.info("Published encrypted Remote MCP snapshot (\(marks.count, privacy: .public) marks, \(chunks.count, privacy: .public) chunks)")
        if let oldGeneration, oldGeneration != generation, oldCount > 0 {
            let ids = (0..<oldCount).map { index in
                CKRecord.ID(recordName: String(format: "mcp-snapshot-%@-%@-%04d", credentials.relayID, oldGeneration, index))
            }
            try? await deleteInBatches(ids)
        }
    }

    static func snapshot(
        marks: [PlaceMark], profile: Profile?, trips: [SavedTrip], stamps: [PassportStamp],
        provenance: RemoteAIProvenance.Index,
        generatedAt: Date = .now
    ) -> RemoteMCPSnapshot {
        let includeNotes = RemoteMCPSettings.includeNotes
        let includePhotos = RemoteMCPSettings.includePhotoMetadata
        let marks = marks.filter { provenance.allows($0) }
        let markIDs = Set(marks.map(\.id))
        let trips = trips.filter { provenance.allows($0, markIDs: markIDs) }
        let stamps = stamps.filter {
            (StampSource(rawValue: $0.sourceRaw) == .photos || StampSource(rawValue: $0.sourceRaw) == .immich)
                && $0.assetLocalID?.hasPrefix("gdrive:") != true
                && $0.assetLocalID?.hasPrefix("drive:") != true
                && ($0.placeMarkID.map { markIDs.contains($0) } ?? true)
        }
        let projectedMarks = marks.sorted { $0.id.uuidString < $1.id.uuidString }.map { mark in
            RemoteMCPSnapshot.Mark(
                id: mark.id, status: mark.statusRaw, kind: mark.kindRaw,
                gazetteerID: mark.gazetteerID, name: mark.name, subtitle: mark.subtitle,
                latitude: mark.latitude, longitude: mark.longitude,
                countryISO2: mark.countryISO2, regionCode: mark.regionCode,
                continentCode: mark.continentCode,
                startDate: mark.startDate, endDate: mark.endDate,
                note: includeNotes ? mark.note : nil, source: mark.sourceRaw,
                createdAt: mark.createdAt, updatedAt: mark.updatedAt,
                presenceDays: includePhotos && !mark.presenceDays.isEmpty ? mark.presenceDays : nil,
                photoCount: includePhotos && mark.photoCount > 0 ? mark.photoCount : nil,
                daysSpent: mark.daysSpent > 0 ? mark.daysSpent : nil)
        }
        let projectedTrips = trips.sorted { $0.id.uuidString < $1.id.uuidString }.map { trip in
            RemoteMCPSnapshot.Trip(
                id: trip.id, stopIDs: trip.stopIDs,
                title: trip.title.isEmpty ? nil : trip.title,
                notes: includeNotes && !trip.notes.isEmpty ? trip.notes : nil,
                startDate: trip.startDate, endDate: trip.endDate,
                hidden: trip.isHiddenFromHistory ? true : nil,
                excludedStopIDs: trip.excludedStopIDs,
                createdAt: trip.createdAt, updatedAt: trip.updatedAt)
        }
        let projectedStamps = stamps.sorted { $0.id.uuidString < $1.id.uuidString }.map { stamp in
            RemoteMCPSnapshot.Stamp(
                id: stamp.id, countryISO2: stamp.countryISO2,
                gazetteerID: stamp.gazetteerID, placeMarkID: stamp.placeMarkID,
                pointOfEntryName: stamp.pointOfEntryName,
                method: stamp.methodRaw, type: stamp.directionRaw,
                entryDate: stamp.entryDate, note: includeNotes ? stamp.note : nil,
                pageNumber: stamp.pageNumber, favorite: stamp.isFavorite ? true : nil)
        }
        var statistics: [String: Int] = [
            "places": projectedMarks.count,
            "trips": projectedTrips.count,
            "passportStamps": projectedStamps.count,
            "photos": includePhotos ? marks.reduce(0) { $0 + $1.photoCount } : 0,
            "days": VisitDuration.travelDays(marks),
        ]
        for status in TravelStatus.allCases {
            statistics[status.rawValue] = marks.filter { $0.statusRaw == status.rawValue }.count
            statistics["\(status.rawValue)Countries"] = Set(marks.filter {
                $0.statusRaw == status.rawValue
            }.compactMap(CanonicalPlaceResolver.effectiveCountryISO2)).count
        }
        return RemoteMCPSnapshot(
            schemaVersion: RemoteMCPProtocol.snapshotSchemaVersion,
            generatedAt: generatedAt,
            locale: Bundle.main.preferredLocalizations.first ?? "en",
            profile: .init(
                displayName: profile?.displayName, homeName: nil,
                homeCountryISO2: nil, homeRegionCode: nil,
                homeLatitude: nil, homeLongitude: nil),
            marks: projectedMarks, trips: projectedTrips, stamps: projectedStamps,
            statistics: statistics)
    }

    static func snapshotSignature(
        marks: [PlaceMark], profile: Profile?, trips: [SavedTrip], stamps: [PassportStamp],
        provenance: RemoteAIProvenance.Index
    ) -> String {
        var lines = marks.map { "m:\($0.id.uuidString):\($0.updatedAt.timeIntervalSince1970)" }
        lines += trips.map { "t:\($0.id.uuidString):\($0.updatedAt.timeIntervalSince1970)" }
        lines += stamps.map { "s:\($0.id.uuidString):\($0.updatedAt.timeIntervalSince1970)" }
        lines.append([
            "p", profile?.id.uuidString ?? "-", profile?.displayName ?? "",
            profile?.homeName ?? "", profile?.homeCountryISO2 ?? "",
            profile?.homeRegionCode ?? "", profile?.homeLatitude.map { String($0) } ?? "",
            profile?.homeLongitude.map { String($0) } ?? "",
        ].joined(separator: ":"))
        lines.append("policy:\(RemoteMCPSettings.includeNotes):\(RemoteMCPSettings.includePhotoMetadata):\(RemoteMCPSettings.includeStamps)")
        lines.append("data-policy:\(RemoteAIProvenance.dataPolicyVersion):\(RemoteAIProvenance.ruleRevision):\(provenance.signature)")
        return RemoteMCPProtocol.sha256Hex(Data(lines.sorted().joined(separator: "\n").utf8))
    }

    // MARK: Command inbox

    func processPendingCommands(reason: String) async {
        guard isEnabled, !processing, let container,
              let credentials = RemoteMCPSettings.credentials(createIfMissing: false) else { return }
        processing = true
        defer { processing = false }
        do {
            let predicate = NSPredicate(format: "relayID == %@", credentials.relayID)
            let query = CKQuery(recordType: Self.commandType, predicate: predicate)
            let response = try await database.records(
                matching: query, desiredKeys: ["relayID", "operationID", "kind", "protocolVersion", "expiresAt", "chunkCount", "payload"],
                resultsLimit: 100)
            var handled = 0
            for (_, result) in response.matchResults {
                guard case .success(let record) = result,
                      let operationID = record["operationID"] as? String,
                      !operationID.isEmpty else { continue }
                if RemoteMCPSettings.processedOperations.contains(operationID) {
                    await deleteCommandRecords(record, operationID: operationID)
                    continue
                }
                if await process(commandRecord: record, credentials: credentials, container: container) {
                    handled += 1
                }
            }
            if handled > 0 {
                try await publishSnapshot(force: true)
                NotificationCenter.default.post(name: .remoteMCPDataDidChange, object: nil)
            }
            Log.sync.debug("Remote MCP inbox completed (\(reason, privacy: .public), \(handled, privacy: .public) handled)")
        } catch { record(error: error) }
    }

    private func process(
        commandRecord: CKRecord,
        credentials: (relayID: String, relayKey: Data, tokenVersion: String),
        container: ModelContainer
    ) async -> Bool {
        guard let operationID = commandRecord["operationID"] as? String,
              commandRecord["relayID"] as? String == credentials.relayID,
              let commandKind = commandRecord["kind"] as? String else { return false }
        // CloudKit metadata is the cross-device authorization source. Re-check it immediately
        // before claiming a command so a permission revoked on another Mapsake device also blocks
        // work already queued for this device. A transient metadata read failure leaves the command
        // unclaimed and retryable instead of converting it into a permanent failed operation.
        do {
            guard try await relayAllows(commandKind: commandKind, credentials: credentials) else {
                await rejectRevokedCommand(
                    commandRecord, operationID: operationID, credentials: credentials)
                return false
            }
        } catch {
            record(error: error)
            return false
        }
        let resultID = CKRecord.ID(recordName: "mcp-result-\(operationID)")
        let lease = CKRecord(recordType: Self.resultType, recordID: resultID)
        lease["relayID"] = credentials.relayID as CKRecordValue
        lease["operationID"] = operationID as CKRecordValue
        lease["status"] = "processing" as CKRecordValue
        lease["createdAt"] = Date.now as CKRecordValue
        lease["chunkCount"] = "0" as CKRecordValue
        let claimedResult: CKRecord
        do {
            lease["payload"] = try encryptedResult(
                ["status": "processing", "message": "Mapsake is processing this request."],
                relayKey: credentials.relayKey) as CKRecordValue
            claimedResult = try await database.save(lease)
        } catch let error as CKError where error.code == .serverRecordChanged {
            // A device can be suspended after claiming a command. Recover only an old processing
            // lease, using its current change tag so two devices still cannot both take it.
            guard let existing = try? await database.record(for: resultID),
                  existing["status"] as? String == "processing",
                  let createdAt = existing["createdAt"] as? Date,
                  Date().timeIntervalSince(createdAt) > 15 * 60 else { return false }
            existing["createdAt"] = Date.now as CKRecordValue
            do { claimedResult = try await database.save(existing) }
            catch { return false }
        } catch {
            record(error: error)
            return false
        }

        do {
            let ciphertext = try await commandCiphertext(record: commandRecord, operationID: operationID)
            let plaintext = try RemoteMCPProtocol.open(ciphertext, relayKey: credentials.relayKey)
            let command = try RemoteMCPProtocol.decoder.decode(RemoteMCPCommand.self, from: plaintext)
            guard command.schemaVersion == 1, command.operationID == operationID,
                  command.kind == commandRecord["kind"] as? String else {
                throw RemoteMCPError.incompatibleCommand
            }
            guard command.createdAt <= Date().addingTimeInterval(5 * 60),
                  command.createdAt >= Date().addingTimeInterval(-8 * 24 * 3600) else {
                throw RemoteMCPError.expiredCommand
            }
            let result = try await execute(command, container: container, relayKey: credentials.relayKey)
            try await finishResult(claimedResult, status: result.status, payload: result.payload,
                                   relayID: credentials.relayID, relayKey: credentials.relayKey)
            RemoteMCPSettings.recordProcessed(operationID)
            await deleteCommandRecords(commandRecord, operationID: operationID)
            clearError()
            return result.changedData
        } catch {
            let payload: [String: Any] = [
                "status": "failed",
                "error": error.localizedDescription,
                "retryable": !(error is RemoteMCPError),
            ]
            try? await finishResult(claimedResult, status: "failed", payload: payload,
                                    relayID: credentials.relayID, relayKey: credentials.relayKey)
            RemoteMCPSettings.recordProcessed(operationID)
            await deleteCommandRecords(commandRecord, operationID: operationID)
            record(error: error)
            return false
        }
    }

    /// A command queued before the user disabled its action must become a terminal failure. Leaving
    /// it pending would allow a later re-enable to execute an action the user had already revoked.
    /// The create-only result record is also the cross-device claim, so only one device can reject
    /// and remove the command.
    private func rejectRevokedCommand(
        _ commandRecord: CKRecord, operationID: String,
        credentials: (relayID: String, relayKey: Data, tokenVersion: String)
    ) async {
        let resultID = CKRecord.ID(recordName: "mcp-result-\(operationID)")
        let lease = CKRecord(recordType: Self.resultType, recordID: resultID)
        lease["relayID"] = credentials.relayID as CKRecordValue
        lease["operationID"] = operationID as CKRecordValue
        lease["status"] = "processing" as CKRecordValue
        lease["createdAt"] = Date.now as CKRecordValue
        lease["chunkCount"] = "0" as CKRecordValue
        do {
            lease["payload"] = try encryptedResult(
                ["status": "processing", "message": "Mapsake is checking current permission."],
                relayKey: credentials.relayKey) as CKRecordValue
            let claimed = try await database.save(lease)
            try await finishResult(
                claimed, status: "failed",
                payload: [
                    "status": "failed",
                    "error": "This Mapsake action was disabled before the queued request ran.",
                    "retryable": false,
                ],
                relayID: credentials.relayID, relayKey: credentials.relayKey)
            RemoteMCPSettings.recordProcessed(operationID)
            await deleteCommandRecords(commandRecord, operationID: operationID)
        } catch let error as CKError where error.code == .serverRecordChanged {
            // Another Mapsake device already claimed or completed this exact operation.
        } catch {
            record(error: error)
        }
    }

    struct ExecutionResult {
        var status: String
        var payload: Any
        var changedData: Bool
    }

    nonisolated static func requiredScope(forCommandKind kind: String) -> String? {
        switch kind {
        case "markPlace", "updatePlace", "removePlace": "mapsake.write"
        case "prepareImport", "commitImport": "mapsake.import"
        case "export": "mapsake.export"
        default: nil
        }
    }

    private func relayAllows(
        commandKind: String,
        credentials: (relayID: String, relayKey: Data, tokenVersion: String)
    ) async throws -> Bool {
        guard let requiredScope = Self.requiredScope(forCommandKind: commandKind) else { return false }
        let id = CKRecord.ID(recordName: "mcp-relay-\(credentials.relayID)")
        let meta = try await database.record(for: id)
        let enabled = (meta["enabled"] as? Bool)
            ?? (meta["enabled"] as? NSNumber)?.boolValue
            ?? false
        let scopes = Set((meta["authorizedScopes"] as? String ?? "")
            .split(separator: " ").map(String.init))
        return enabled
            && meta["relayID"] as? String == credentials.relayID
            && meta["tokenVersion"] as? String == credentials.tokenVersion
            && meta["protocolVersion"] as? String == RemoteMCPProtocol.version
            && scopes.contains(requiredScope)
    }

    private func execute(
        _ command: RemoteMCPCommand, container: ModelContainer, relayKey: Data
    ) async throws -> ExecutionResult {
        guard let arguments = command.arguments.objectValue else { throw RemoteMCPError.malformedCommand }
        switch command.kind {
        case "markPlace", "updatePlace", "removePlace":
            guard RemoteMCPSettings.allowWrite else { throw RemoteMCPError.disabled }
            if command.kind == "markPlace" { return try executeMark(arguments, container: container) }
            if command.kind == "updatePlace" { return try executeUpdate(arguments, container: container) }
            return try executeRemove(arguments, container: container)
        case "prepareImport":
            guard RemoteMCPSettings.allowImport else { throw RemoteMCPError.disabled }
            return try await executePrepareImport(
                arguments, previewOperationID: command.operationID,
                container: container, relayKey: relayKey)
        case "commitImport":
            guard RemoteMCPSettings.allowImport else { throw RemoteMCPError.disabled }
            return try await executeCommitImportAcrossDevices(
                arguments, container: container, relayKey: relayKey)
        case "export":
            guard RemoteMCPSettings.allowExport else { throw RemoteMCPError.disabled }
            return try executeExport(arguments, container: container)
        default: throw RemoteMCPError.incompatibleCommand
        }
    }

    func executeMark(_ values: [String: JSONValue], container: ModelContainer) throws -> ExecutionResult {
        guard values["confirmed"]?.boolValue == true,
              let name = values["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, name.count <= 200,
              let rawStatus = values["status"]?.stringValue?.lowercased(),
              let status = TravelStatus(rawValue: rawStatus) else { throw RemoteMCPError.invalidConfirmation }
        let requestedKind = values["kind"]?.stringValue.flatMap(PlaceKind.init(rawValue:))
        let iso = values["country_iso2"]?.stringValue?.uppercased()
            ?? values["countryISO2"]?.stringValue?.uppercased()
        let region = values["region_code"]?.stringValue ?? values["regionCode"]?.stringValue
        let requestedNote = values["note"]?.stringValue
        guard (requestedNote?.count ?? 0) <= 10_000 else { throw RemoteMCPError.malformedCommand }
        let results = Self.resolvePlace(name: name, kind: requestedKind, countryISO2: iso, regionCode: region)
        guard results.count == 1, let place = results.first else {
            if results.isEmpty { throw RemoteMCPError.noMatchingPlace }
            throw RemoteMCPError.ambiguousPlace(results.prefix(8).map(RemoteMCPPlaceCandidate.init))
        }
        // Remote writes run on the main actor. Reuse the app's authoritative context so the
        // controller and fetched models share one SwiftData lifetime, matching an in-app edit.
        let context = container.mainContext
        let existingMarks = try context.fetch(FetchDescriptor<PlaceMark>())
        let requestedKey = MarkController.key(place, status)
        // Reject before constructing a mutation controller. Besides keeping this path strictly
        // read-only, using the controller's canonical compatibility keys protects legacy
        // coordinate-less rows just as the normal Atlas UI does.
        if existingMarks.contains(where: { MarkController.membershipKeys($0).contains(requestedKey) }) {
            throw RemoteMCPError.existingPlaceRequiresExactUpdate
        }
        let start = values["start_date"]?.stringValue.flatMap(Self.parseDate)
            ?? values["startDate"]?.stringValue.flatMap(Self.parseDate)
        let end = values["end_date"]?.stringValue.flatMap(Self.parseDate)
            ?? values["endDate"]?.stringValue.flatMap(Self.parseDate)
        if (values["start_date"]?.stringValue != nil || values["startDate"]?.stringValue != nil),
           start == nil { throw RemoteMCPError.malformedCommand }
        if (values["end_date"]?.stringValue != nil || values["endDate"]?.stringValue != nil),
           end == nil { throw RemoteMCPError.malformedCommand }
        let range = start.map { MarkDateRange(start: $0, end: end ?? $0) }
        let profiles = try context.fetch(FetchDescriptor<Profile>())
        let profile = Profile.preferred(in: profiles, recoveredShareCode: FriendSharing.recoveredShareCode)
        let inserted = try MarkController.insertNewPlacesAtomically(
            [place], status: status, dateRange: range, note: requestedNote,
            existing: existingMarks, profile: profile, context: context)
        guard !inserted.isEmpty else { throw RemoteMCPError.existingPlaceRequiresExactUpdate }
        return ExecutionResult(status: "complete", payload: [
            "status": "complete", "message": "Mapsake marked \(place.name) as \(status.rawValue).",
            "place": ["name": place.name, "kind": place.kind.rawValue,
                      "gazetteerID": place.rawID, "countryISO2": place.countryISO2 ?? ""],
        ], changedData: true)
    }

    func executeUpdate(_ values: [String: JSONValue], container: ModelContainer) throws -> ExecutionResult {
        guard values["confirmed"]?.boolValue == true,
              let idText = values["id"]?.stringValue,
              let id = UUID(uuidString: idText),
              let expected = values["expected_updated_at"]?.stringValue.flatMap(Self.parseDate)
                ?? values["expectedUpdatedAt"]?.stringValue.flatMap(Self.parseDate) else {
            throw RemoteMCPError.invalidConfirmation
        }
        // Remote writes run on the main actor. Reuse the app's authoritative context so the
        // controller and fetched models share one SwiftData lifetime, matching an in-app edit.
        let context = container.mainContext
        let marks = try context.fetch(FetchDescriptor<PlaceMark>())
        guard let mark = marks.first(where: { $0.id == id }) else { throw RemoteMCPError.noMatchingPlace }
        guard try RemoteAIProvenance.load(context: context).allows(mark) else { throw RemoteMCPError.noMatchingPlace }
        guard abs(mark.updatedAt.timeIntervalSince(expected)) < 1 else { throw RemoteMCPError.staleRecord }
        let start = try Self.optionalDate(values, snake: "start_date", camel: "startDate", fallback: mark.startDate)
        let end = try Self.optionalDate(values, snake: "end_date", camel: "endDate", fallback: mark.endDate)
        let note = Self.optionalString(values, snake: "note", camel: "note", fallback: mark.note)
        let displayName = Self.optionalString(values, snake: "display_name", camel: "displayName", fallback: mark.name)
        guard (note?.count ?? 0) <= 10_000, (displayName?.count ?? 0) <= 200 else {
            throw RemoteMCPError.malformedCommand
        }
        let hasDays = values.keys.contains("days_spent") || values.keys.contains("daysSpent")
        let days = values.keys.contains("days_spent")
            ? values["days_spent"]?.intValue : (values.keys.contains("daysSpent") ? values["daysSpent"]?.intValue : mark.dayCountOverride)
        if hasDays, values["days_spent"] != .null, values["daysSpent"] != .null,
           (days == nil || !(0...365_000).contains(days!)) {
            throw RemoteMCPError.malformedCommand
        }
        // Parse and bound every proposed field before touching the resolved SwiftData row.
        try MarkController.updateExactDetails(
            mark, context: context, startDate: start, endDate: end, note: note,
            dayCountOverride: days, displayName: displayName)
        return ExecutionResult(status: "complete", payload: [
            "status": "complete", "message": "Mapsake updated one exact place record.",
            "placeID": id.uuidString,
        ], changedData: true)
    }

    func executeRemove(_ values: [String: JSONValue], container: ModelContainer) throws -> ExecutionResult {
        guard let idText = values["id"]?.stringValue, let id = UUID(uuidString: idText),
              let expected = values["expected_updated_at"]?.stringValue.flatMap(Self.parseDate)
                ?? values["expectedUpdatedAt"]?.stringValue.flatMap(Self.parseDate),
              let confirmation = values["confirmation"]?.stringValue else {
            throw RemoteMCPError.invalidConfirmation
        }
        let context = ModelContext(container)
        let descriptor = FetchDescriptor<PlaceMark>(predicate: #Predicate { $0.id == id })
        guard let mark = try context.fetch(descriptor).first else { throw RemoteMCPError.noMatchingPlace }
        guard try RemoteAIProvenance.load(context: context).allows(mark) else { throw RemoteMCPError.noMatchingPlace }
        guard abs(mark.updatedAt.timeIntervalSince(expected)) < 1 else { throw RemoteMCPError.staleRecord }
        guard confirmation == "REMOVE \(mark.name)" else { throw RemoteMCPError.invalidConfirmation }
        let name = mark.name
        context.delete(mark)
        do { try context.save() }
        catch { context.rollback(); throw error }
        return ExecutionResult(status: "complete", payload: [
            "status": "complete", "message": "Mapsake removed \(name).",
            "placeID": id.uuidString,
        ], changedData: true)
    }

    // MARK: Native attachment import

    private func executePrepareImport(
        _ values: [String: JSONValue], previewOperationID: String,
        container: ModelContainer, relayKey: Data
    ) async throws -> ExecutionResult {
        guard let uploadID = values["upload_id"]?.stringValue ?? values["uploadID"]?.stringValue,
              let filename = values["filename"]?.stringValue,
              let chunkCount = values["chunk_count"]?.intValue ?? values["chunkCount"]?.intValue,
              chunkCount > 0, chunkCount <= 400,
              let expectedHash = values["sha256"]?.stringValue?.lowercased(), expectedHash.count == 64 else {
            throw RemoteMCPError.malformedCommand
        }
        let requestedSource = values["source"]?.stringValue?.lowercased() ?? "auto"
        let fullRestore = values["full_restore"]?.boolValue
            ?? values["fullRestore"]?.boolValue ?? false
        let data = try await importUpload(
            uploadID: uploadID, chunkCount: chunkCount, relayKey: relayKey)
        guard data.count <= RemoteMCPProtocol.maxImportBytes else { throw RemoteMCPError.importTooLarge }
        guard RemoteMCPProtocol.sha256Hex(data) == expectedHash else {
            throw RemoteMCPError.importInvalid("The attachment failed its whole-file integrity check.")
        }
        let url = try Self.writeRemoteImport(data, filename: filename, operationID: previewOperationID)
        defer { try? FileManager.default.removeItem(at: url) }
        let source = await CancellableImportWork.run {
            Self.remoteImportSource(url: url, requested: requestedSource)
        }
        let parsed = try await Self.parseRemoteImport(url: url, source: source)
        guard !parsed.marks.isEmpty else {
            throw RemoteMCPError.importInvalid("That attachment did not contain any supported travel places.")
        }
        if fullRestore, parsed.backups.isEmpty {
            throw RemoteMCPError.importInvalid(
                "Full restore is available only for a Mapsake JSON or HTML backup.")
        }
        let context = ModelContext(container)
        let existing = try context.fetch(FetchDescriptor<PlaceMark>())
        try RemoteAIProvenance.requireRemoteInput(parsed.marks, backups: parsed.backups, existing: existing, context: context)
        let summary = BackupService.mergePlan(
            parsed.marks, existing: existing,
            matchingCanonicalDatedRows: source == "been").summary
        let token = Self.randomHex(bytes: 18)
        let plan = RemoteMCPImportPlan(
            previewOperationID: previewOperationID, confirmationToken: token,
            filename: filename, source: source, createdAt: .now,
            marks: parsed.marks, backups: parsed.backups,
            restoreBackupSidecars: fullRestore, inputSHA256: expectedHash,
            uploadID: uploadID, uploadChunkCount: chunkCount)
        try Self.saveImportPlan(plan)
        let countries = Dictionary(grouping: parsed.marks, by: { $0.countryISO2 ?? "" })
            .map { code, marks in ["countryISO2": code, "places": String(marks.count)] }
            .sorted { ($0["countryISO2"] ?? "") < ($1["countryISO2"] ?? "") }
        let sample = parsed.marks.prefix(100).map { mark in
            ["name": mark.name, "kind": mark.kind, "status": mark.status,
             "countryISO2": mark.countryISO2 ?? "",
             "startDate": mark.startDate.map { Self.iso.string(from: $0) } ?? ""]
        }
        return ExecutionResult(status: "preview", payload: [
            "status": "preview",
            "filename": filename,
            "source": source,
            "rows": parsed.marks.count,
            "countries": countries,
            "sample": sample,
            "sampleTruncated": parsed.marks.count > sample.count,
            "merge": [
                "inserted": summary.inserted,
                "additiveUpdates": summary.additiveUpdates,
                "recoveredConflicts": summary.recoveredConflicts,
                "unchanged": summary.unchanged,
            ],
            "fullRestore": fullRestore,
            "uploadID": uploadID,
            "uploadChunkCount": chunkCount,
            "inputSHA256": expectedHash,
            "backupSidecars": Self.backupSidecarPreview(parsed.backups),
            "confirmationToken": token,
            "message": fullRestore
                ? "No data changed. Review the places and every backup sidecar, then call commit_import with the exact confirmation token."
                : "No travel data changed. This preview imports places only. Review it, then call commit_import with the exact confirmation token.",
        ], changedData: false)
    }

    struct ParsedRemoteImport {
        var marks: [BackupService.MarkDTO]
        var backups: [BackupService.BackupFile]
    }

    /// MCP clients should label known attachments, but auto-detection keeps the simple flow safe:
    /// attaching a Flighty file and asking Mapsake to import it uses the same native parser even if
    /// the AI client omits the optional source field.
    nonisolated static func remoteImportSource(url: URL, requested: String) -> String {
        let requested = requested.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if requested.isEmpty || requested == "auto" || requested == "json",
           url.isFileURL, let data = try? Data(contentsOf: url, options: .mappedIfSafe),
           TripItParser.looksLikeExport(data), TripItParser.parse(data) != nil { return "tripit" }
        guard requested.isEmpty || requested == "auto" else { return requested }
        let filename = url.lastPathComponent.lowercased()
        for source in ["flighty", "flightradar24", "foreflight", "tripsy", "polarsteps", "airbnb", "visited", "been"]
        where filename.contains(source) {
            return source
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "auto" }
        defer { try? handle.close() }
        let prefix = (try? handle.read(upToCount: 256 * 1_024)) ?? Data()
        guard let text = String(data: prefix, encoding: .utf8) else { return "auto" }
        let normalized = text.lowercased()
        if normalized.contains("flights table") { return "foreflight" }
        if let header = text.components(separatedBy: .newlines).first {
            let fields = Set(CSV.fields(header).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            })
            if fields.contains("from"), fields.contains("to"), fields.contains("date") {
                return "flighty"
            }
        }
        return "auto"
    }

    static func parseRemoteImport(url: URL, source: String, now: Date = .now) async throws -> ParsedRemoteImport {
        let inferred: [InferredPlace]?
        switch source {
        case "visited": inferred = VisitedCSVParser.parse(url)
        case "flighty": inferred = FlightyCSVParser.parse(url)
        case "flightradar24", "flightradar": inferred = FlightRadar24Parser.parse(url)
        case "foreflight": inferred = ForeFlightParser.parse(url)
        case "tripit":
            // MCP's confirmation contract covers places only. Never attach a trip or a backup sidecar.
            guard let document = await CancellableImportWork.run(operation: { TripItImport.read(url, now: now) }) else {
                throw RemoteMCPError.importInvalid("Choose a complete TripIt JSON export.")
            }
            return ParsedRemoteImport(marks: document.marks, backups: [])
        case "tripsy": inferred = await Task.detached { TripsyParser.parse(url) }.value
        case "polarsteps": inferred = await Task.detached { PolarstepsParser.parse(url) }.value
        case "airbnb": inferred = await Task.detached { AirbnbParser.parse(url) }.value
        default: inferred = nil
        }
        if let inferred {
            let locales = await Task.detached(priority: .userInitiated) {
                ImportEngine.resolve(inferred)
            }.value
            return ParsedRemoteImport(marks: locales.map(Self.dto), backups: [])
        }
        guard let document = await Task.detached(priority: .userInitiated, operation: {
            BackupService.parseImportDocument(url)
        }).value else { throw RemoteMCPError.importInvalid("Mapsake could not parse that attachment.") }
        if document.tripIt != nil { return ParsedRemoteImport(marks: document.marks, backups: []) }
        if let backup = document.backup {
            return ParsedRemoteImport(marks: document.marks, backups: [backup])
        }
        let resolution = await Task.detached(priority: .userInitiated) {
            BackupService.resolveImportedLocations(document.marks)
        }.value
        return ParsedRemoteImport(marks: resolution.marks, backups: [])
    }

    private static func dto(_ locale: ResolvedLocale) -> BackupService.MarkDTO {
        var value = BackupService.MarkDTO(
            row: TravelStatus.visited.rawValue, kind: locale.kind.rawValue,
            name: locale.name, subtitle: nil, countryISO2: locale.airportOnly ? nil : locale.countryISO2,
            regionCode: locale.regionCode, continentCode: locale.continentCode,
            latitude: locale.lat, longitude: locale.lon,
            startDate: locale.firstDate, endDate: locale.lastDate, note: nil)
        value.gazetteerID = locale.gazetteerID
        value.presenceDays = locale.days.isEmpty ? nil : locale.days.sorted()
        value.photoCount = nil // a third-party travel row is not evidence of an Apple/Immich photo
        return value
    }

    func executeCommitImport(
        _ values: [String: JSONValue], container: ModelContainer
    ) throws -> ExecutionResult {
        guard values["confirmed"]?.boolValue == true,
              let previewID = values["preview_operation_id"]?.stringValue
                ?? values["previewOperationID"]?.stringValue,
              let token = values["confirmation_token"]?.stringValue
                ?? values["confirmationToken"]?.stringValue,
              let plan = try Self.loadImportPlan(operationID: previewID),
              plan.confirmationToken == token,
              Date().timeIntervalSince(plan.createdAt) < 24 * 3600 else {
            throw RemoteMCPError.invalidConfirmation
        }
        return try Self.applyImportPlan(plan, container: container)
    }

    private func executeCommitImportAcrossDevices(
        _ values: [String: JSONValue], container: ModelContainer, relayKey: Data
    ) async throws -> ExecutionResult {
        guard values["confirmed"]?.boolValue == true,
              let previewID = values["preview_operation_id"]?.stringValue
                ?? values["previewOperationID"]?.stringValue,
              let token = values["confirmation_token"]?.stringValue
                ?? values["confirmationToken"]?.stringValue else {
            throw RemoteMCPError.invalidConfirmation
        }
        let plan: RemoteMCPImportPlan
        if let local = try Self.loadImportPlan(operationID: previewID) {
            plan = local
        } else {
            plan = try await recoverImportPlan(
                previewOperationID: previewID, confirmationToken: token,
                relayKey: relayKey)
            try Self.saveImportPlan(plan)
        }
        guard plan.confirmationToken == token,
              Date().timeIntervalSince(plan.createdAt) < 24 * 3600 else {
            throw RemoteMCPError.invalidConfirmation
        }
        let result = try Self.applyImportPlan(plan, container: container)
        try? FileManager.default.removeItem(at: Self.importPlanURL(operationID: previewID))
        if let uploadID = plan.uploadID, let count = plan.uploadChunkCount {
            await deleteUpload(uploadID: uploadID, chunkCount: count)
        }
        return result
    }

    private static func applyImportPlan(
        _ plan: RemoteMCPImportPlan, container: ModelContainer
    ) throws -> ExecutionResult {
        let context = ModelContext(container)
        let profiles = try context.fetch(FetchDescriptor<Profile>())
        let profile = Profile.preferred(in: profiles, recoveredShareCode: FriendSharing.recoveredShareCode)
        let existing = try context.fetch(FetchDescriptor<PlaceMark>())
        try RemoteAIProvenance.requireRemoteInput(plan.marks, backups: plan.backups, existing: existing, context: context)
        let merge = BackupService.mergePlan(plan.marks, existing: existing,
            matchingCanonicalDatedRows: plan.source == "been")
        let affected = Set(merge.updatedIDs + merge.insertedIDs)
        let before = existing.filter { affected.contains($0.id) }.map(BackupService.MarkDTO.init)
        let summary = try merge.apply(context: context, profile: profile)
        let after = try context.fetch(FetchDescriptor<PlaceMark>()).filter { affected.contains($0.id) }
        RemoteAIProvenance.record(before: before, after: after, contribution: .independent, context: context)
        if context.hasChanges { try context.save() }
        if plan.restoreBackupSidecars, !plan.backups.isEmpty {
            let appState = AppState()
            for backup in plan.backups {
                try BackupService.apply(backup, appState: appState, profile: profile, context: context)
            }
        }
        return ExecutionResult(status: "complete", payload: [
            "status": "complete",
            "message": "Mapsake imported the reviewed attachment.",
            "inserted": summary.inserted,
            "additiveUpdates": summary.additiveUpdates,
            "recoveredConflicts": summary.recoveredConflicts,
            "unchanged": summary.unchanged,
            "fullRestore": plan.restoreBackupSidecars,
        ], changedData: summary.changed > 0
            || (plan.restoreBackupSidecars && !plan.backups.isEmpty))
    }

    private func recoverImportPlan(
        previewOperationID: String, confirmationToken: String, relayKey: Data
    ) async throws -> RemoteMCPImportPlan {
        let id = CKRecord.ID(recordName: "mcp-result-\(previewOperationID)")
        let record = try await database.record(for: id)
        guard record.recordType == Self.resultType,
              record["status"] as? String == "preview",
              let previewCreatedAt = record["completedAt"] as? Date
                ?? record["createdAt"] as? Date,
              Date().timeIntervalSince(previewCreatedAt) < 24 * 3600,
              let credentials = RemoteMCPSettings.credentials(createIfMissing: false),
              record["relayID"] as? String == credentials.relayID else {
            throw RemoteMCPError.invalidConfirmation
        }
        let ciphertext = try await resultCiphertext(record: record, operationID: previewOperationID)
        let plaintext = try RemoteMCPProtocol.open(ciphertext, relayKey: relayKey)
        guard let values = try RemoteMCPProtocol.decoder.decode(JSONValue.self, from: plaintext).objectValue,
              values["confirmationToken"]?.stringValue == confirmationToken,
              let uploadID = values["uploadID"]?.stringValue,
              let chunkCount = values["uploadChunkCount"]?.intValue,
              (1...400).contains(chunkCount),
              let filename = values["filename"]?.stringValue,
              let source = values["source"]?.stringValue,
              let expectedHash = values["inputSHA256"]?.stringValue,
              expectedHash.count == 64 else {
            throw RemoteMCPError.invalidConfirmation
        }
        let fullRestore = values["fullRestore"]?.boolValue ?? false
        let data = try await importUpload(
            uploadID: uploadID, chunkCount: chunkCount, relayKey: relayKey)
        guard RemoteMCPProtocol.sha256Hex(data) == expectedHash else {
            throw RemoteMCPError.importInvalid("The reviewed attachment failed its whole-file integrity check.")
        }
        let url = try Self.writeRemoteImport(
            data, filename: filename, operationID: previewOperationID)
        defer { try? FileManager.default.removeItem(at: url) }
        // Rebuilding a preview on another device must not move a TripIt stop out of Next overnight.
        let parsed = try await Self.parseRemoteImport(url: url, source: source, now: previewCreatedAt)
        guard !parsed.marks.isEmpty, !fullRestore || !parsed.backups.isEmpty else {
            throw RemoteMCPError.importInvalid("The reviewed attachment can no longer produce the same safe import plan.")
        }
        return RemoteMCPImportPlan(
            previewOperationID: previewOperationID,
            confirmationToken: confirmationToken,
            filename: filename, source: source, createdAt: previewCreatedAt,
            marks: parsed.marks, backups: parsed.backups,
            restoreBackupSidecars: fullRestore, inputSHA256: expectedHash,
            uploadID: uploadID, uploadChunkCount: chunkCount)
    }

    // MARK: Native export

    func executeExport(
        _ values: [String: JSONValue], container: ModelContainer
    ) throws -> ExecutionResult {
        guard values["confirmed"]?.boolValue == true,
              let format = values["format"]?.stringValue?.lowercased() else {
            throw RemoteMCPError.invalidConfirmation
        }
        guard !AppLockController.shared.shouldProtectExports else { throw RemoteMCPError.exportProtected }
        let context = ModelContext(container)
        let provenance = try RemoteAIProvenance.load(context: context)
        let eligible = try context.fetch(FetchDescriptor<PlaceMark>()).filter { provenance.allows($0) }
        let ids = Set(eligible.map(\.id))
        // Export copies, never the authoritative models or the unrestricted backup sidecars.
        let marks = eligible.map { mark in
            var dto = BackupService.MarkDTO(mark)
            if !RemoteMCPSettings.includeNotes { dto.note = nil }
            if !RemoteMCPSettings.includePhotoMetadata { dto.photoCount = nil; dto.presenceDays = nil }
            return dto.makeMark()
        }
        let trips = SavedTripStore.shared.trips.filter { provenance.allows($0, markIDs: ids) }
            .map { RemoteAIProvenance.portableTrip($0, includeNotes: RemoteMCPSettings.includeNotes) }
        let receipts = marks.map { mark in
            let dto = BackupService.MarkDTO(mark)
            return SyncedConfigurationRecord(key: RemoteAIProvenance.markKey(mark.id),
                payload: try? JSONEncoder().encode(RemoteAIProvenance.Receipt(origin: .independent,
                    fingerprint: RemoteAIProvenance.fingerprint(dto), placeHash: RemoteAIProvenance.placeHash(dto))))
        } + trips.map { trip in
            SyncedConfigurationRecord(key: RemoteAIProvenance.tripKey(trip.id),
                payload: try? JSONEncoder().encode(RemoteAIProvenance.Receipt(origin: .independent,
                    fingerprint: RemoteAIProvenance.fingerprint(trip))))
        }
        let portableOrigins = receipts.map(BackupService.PersonalRecordDTO.init)
        let profiles = try context.fetch(FetchDescriptor<Profile>())
        let profile = Profile.preferred(in: profiles, recoveredShareCode: FriendSharing.recoveredShareCode)
        let name = profile?.displayName ?? String(localized: "Me")
        let data: Data
        let filename: String
        let mime: String
        switch format {
        case "json":
            data = BackupService.exportJSON(marks: marks, profileName: name, profile: nil, settings: nil,
                trips: trips, personalRecords: portableOrigins)
            filename = "mapsake-ai-export.json"; mime = "application/json"
        case "csv":
            data = BackupService.exportCSV(marks: marks)
            filename = "mapsake-ai-export.csv"; mime = "text/csv"
        case "html":
            data = BackupService.exportHTML(marks: marks, profileName: name, profile: nil, settings: nil,
                trips: trips, personalRecords: portableOrigins)
            filename = "mapsake-ai-export.html"; mime = "text/html"
        case "xlsx":
            #if canImport(ZIPFoundation)
            data = BackupService.exportXLSX(marks: marks)
            filename = "mapsake-ai-export.xlsx"
            mime = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
            #else
            throw RemoteMCPError.importInvalid("Excel export is unavailable in this build.")
            #endif
        default: throw RemoteMCPError.importInvalid("That export format is not supported.")
        }
        return ExecutionResult(status: "complete", payload: [
            "status": "complete", "filename": filename, "mimeType": mime,
            "sha256": RemoteMCPProtocol.sha256Hex(data), "bytes": data.count,
            "contentBase64": data.base64EncodedString(),
            "dataPolicyVersion": RemoteAIProvenance.dataPolicyVersion,
            "message": String(localized: "Google-derived data and records with unverified sources are excluded from AI responses and exports. Totals cover only eligible records. Home details are not included."),
        ], changedData: false)
    }

    // MARK: CloudKit records and notifications

    private func ensureRelayMeta() async throws {
        guard let credentials = RemoteMCPSettings.credentials(createIfMissing: false) else {
            throw RemoteMCPError.invalidRelayKey
        }
        let id = CKRecord.ID(recordName: "mcp-relay-\(credentials.relayID)")
        let record = (try? await database.record(for: id))
            ?? CKRecord(recordType: Self.relayMetaType, recordID: id)
        record["enabled"] = true as CKRecordValue
        record["relayID"] = credentials.relayID as CKRecordValue
        record["tokenVersion"] = credentials.tokenVersion as CKRecordValue
        record["protocolVersion"] = RemoteMCPProtocol.version as CKRecordValue
        record["authorizedScopes"] = RemoteMCPSettings.scopes.joined(separator: " ") as CKRecordValue
        if record["snapshotChunkCount"] == nil {
            record["snapshotChunkCount"] = "0" as CKRecordValue
        }
        _ = try await database.save(record)
    }

    private func registerForNotificationsAndSubscription() async {
        #if canImport(UIKit) && !targetEnvironment(macCatalyst)
        UIApplication.shared.registerForRemoteNotifications()
        #endif
        guard let credentials = RemoteMCPSettings.credentials(createIfMissing: false) else { return }
        do {
            let subscriptionID = Self.commandSubscriptionID(relayID: credentials.relayID)
            if (try? await database.subscription(for: subscriptionID)) != nil { return }
            let predicate = NSPredicate(format: "relayID == %@", credentials.relayID)
            let subscription = CKQuerySubscription(
                recordType: Self.commandType, predicate: predicate,
                subscriptionID: subscriptionID,
                options: [.firesOnRecordCreation])
            let info = CKSubscription.NotificationInfo()
            info.shouldSendContentAvailable = true
            info.desiredKeys = ["relayID", "operationID"]
            subscription.notificationInfo = info
            _ = try await database.save(subscription)
        } catch { record(error: error) }
    }

    func handleRemoteNotification(userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        guard isEnabled,
              let notification = CKNotification(fromRemoteNotificationDictionary: userInfo),
              let relayID = RemoteMCPSettings.credentials(createIfMissing: false)?.relayID,
              notification.subscriptionID == Self.commandSubscriptionID(relayID: relayID)
        else { return .noData }
        let before = RemoteMCPSettings.processedOperations.count
        await processPendingCommands(reason: "cloudkit-push")
        return RemoteMCPSettings.processedOperations.count > before ? .newData : .noData
    }

    private func commandCiphertext(record: CKRecord, operationID: String) async throws -> Data {
        if let payload = record["payload"] as? Data { return payload }
        let count = Int(record["chunkCount"] as? String ?? "0") ?? 0
        guard count > 0, count <= 400 else { throw RemoteMCPError.malformedCommand }
        let ids = (0..<count).map {
            CKRecord.ID(recordName: String(format: "mcp-command-chunk-%@-%04d", operationID, $0))
        }
        let records = try await database.records(for: ids)
        var ciphertext = Data()
        for id in ids {
            guard case .success(let record) = records[id],
                  record.recordType == Self.commandChunkType,
                  let payload = record["payload"] as? Data else { throw RemoteMCPError.malformedCommand }
            ciphertext.append(payload)
        }
        return ciphertext
    }

    private func resultCiphertext(record: CKRecord, operationID: String) async throws -> Data {
        if let payload = record["payload"] as? Data { return payload }
        let count = Int(record["chunkCount"] as? String ?? "0") ?? 0
        guard count > 0, count <= 400 else { throw RemoteMCPError.malformedCommand }
        let ids = (0..<count).map {
            CKRecord.ID(recordName: String(format: "mcp-result-chunk-%@-%04d", operationID, $0))
        }
        let records = try await database.records(for: ids)
        var ciphertext = Data()
        for id in ids {
            guard case .success(let record) = records[id],
                  record.recordType == Self.resultChunkType,
                  let payload = record["payload"] as? Data else {
                throw RemoteMCPError.malformedCommand
            }
            ciphertext.append(payload)
        }
        return ciphertext
    }

    private func finishResult(
        _ record: CKRecord, status: String, payload: Any,
        relayID: String, relayKey: Data
    ) async throws {
        guard var filteredPayload = payload as? [String: Any] else { throw RemoteMCPError.malformedCommand }
        filteredPayload["dataPolicyVersion"] = RemoteAIProvenance.dataPolicyVersion
        let encrypted = try encryptedResult(filteredPayload, relayKey: relayKey)
        let chunks = RemoteMCPProtocol.chunk(encrypted)
        guard !chunks.isEmpty, chunks.count <= 400 else { throw RemoteMCPError.importTooLarge }
        if chunks.count <= 1 {
            record["payload"] = encrypted as CKRecordValue
            record["chunkCount"] = "0" as CKRecordValue
        } else {
            let expiration = Date().addingTimeInterval(7 * 24 * 3600)
            let chunkRecords = chunks.enumerated().map { index, data -> CKRecord in
                let name = String(format: "mcp-result-chunk-%@-%04d", record["operationID"] as? String ?? "", index)
                let chunk = CKRecord(recordType: Self.resultChunkType, recordID: CKRecord.ID(recordName: name))
                chunk["relayID"] = relayID as CKRecordValue
                if let operationID = record["operationID"] as? String {
                    chunk["operationID"] = operationID as CKRecordValue
                }
                chunk["index"] = index as CKRecordValue
                chunk["payload"] = data as CKRecordValue
                chunk["expiresAt"] = expiration as CKRecordValue
                return chunk
            }
            try await saveInBatches(chunkRecords)
            record["payload"] = nil
            record["chunkCount"] = String(chunks.count) as CKRecordValue
        }
        record["status"] = status as CKRecordValue
        record["completedAt"] = Date.now as CKRecordValue
        _ = try await database.save(record)
    }

    private func encryptedResult(_ payload: Any, relayKey: Data) throws -> Data {
        guard var object = payload as? [String: Any] else { throw RemoteMCPError.malformedCommand }
        object["dataPolicyVersion"] = RemoteAIProvenance.dataPolicyVersion
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return try RemoteMCPProtocol.seal(data, relayKey: relayKey)
    }

    private func importUpload(uploadID: String, chunkCount: Int, relayKey: Data) async throws -> Data {
        guard let credentials = RemoteMCPSettings.credentials(createIfMissing: false) else {
            throw RemoteMCPError.invalidRelayKey
        }
        let ids = (0..<chunkCount).map { index in
            CKRecord.ID(recordName: String(
                format: "mcp-upload-%@-%@-%04d", credentials.relayID, uploadID, index))
        }
        let records = try await database.records(for: ids)
        var file = Data()
        for id in ids {
            guard case .success(let record) = records[id],
                  record.recordType == Self.uploadChunkType,
                  record["relayID"] as? String == credentials.relayID,
                  let encrypted = record["payload"] as? Data else { throw RemoteMCPError.malformedCommand }
            file.append(try RemoteMCPProtocol.open(encrypted, relayKey: relayKey))
            guard file.count <= RemoteMCPProtocol.maxImportBytes else { throw RemoteMCPError.importTooLarge }
        }
        return file
    }

    private func deleteUpload(uploadID: String, chunkCount: Int) async {
        guard let relayID = RemoteMCPSettings.credentials(createIfMissing: false)?.relayID,
              (1...400).contains(chunkCount) else { return }
        let ids = (0..<chunkCount).map { index in
            CKRecord.ID(recordName: String(
                format: "mcp-upload-%@-%@-%04d", relayID, uploadID, index))
        }
        try? await deleteInBatches(ids)
    }

    private func deleteCommandRecords(_ record: CKRecord, operationID: String) async {
        let count = Int(record["chunkCount"] as? String ?? "0") ?? 0
        var ids = [record.recordID]
        if count > 0, count <= 400 {
            ids += (0..<count).map {
                CKRecord.ID(recordName: String(
                    format: "mcp-command-chunk-%@-%04d", operationID, $0))
            }
        }
        try? await deleteInBatches(ids)
    }

    private func saveInBatches(_ records: [CKRecord]) async throws {
        for start in stride(from: 0, to: records.count, by: 100) {
            let batch = Array(records[start..<min(start + 100, records.count)])
            let result = try await database.modifyRecords(
                saving: batch, deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: false)
            for (_, item) in result.saveResults { _ = try item.get() }
        }
    }

    private func deleteInBatches(_ ids: [CKRecord.ID]) async throws {
        for start in stride(from: 0, to: ids.count, by: 100) {
            let batch = Array(ids[start..<min(start + 100, ids.count)])
            _ = try await database.modifyRecords(
                saving: [], deleting: batch, savePolicy: .ifServerRecordUnchanged, atomically: false)
        }
    }

    private func deleteRelayRecords(relayID: String? = nil) async {
        guard let relayID = relayID
            ?? RemoteMCPSettings.credentials(createIfMissing: false)?.relayID else { return }
        let types = [Self.relayMetaType, Self.snapshotChunkType, Self.pairingType, Self.grantType, Self.commandType,
                     Self.commandChunkType, Self.resultType, Self.resultChunkType, Self.uploadChunkType]
        for type in types {
            do {
                let query = CKQuery(recordType: type, predicate: NSPredicate(format: "relayID == %@", relayID))
                // Large abandoned imports can contain 400 chunks. Drain several bounded pages so
                // disconnect does not leave an old encrypted identity behind.
                for _ in 0..<10 {
                    let response = try await database.records(matching: query, resultsLimit: 200)
                    let ids = response.matchResults.map(\.0)
                    guard !ids.isEmpty else { break }
                    try await deleteInBatches(ids)
                    if ids.count < 200 { break }
                }
            } catch { Log.sync.error("Remote MCP cleanup for \(type, privacy: .public) failed: \(error.localizedDescription, privacy: .public)") }
        }
        try? await database.deleteSubscription(
            withID: Self.commandSubscriptionID(relayID: relayID))
    }

    /// CloudKit does not automatically delete records merely because they contain an expiresAt
    /// field. Sweep only this user's opaque relay once per day so abandoned attachment chunks,
    /// partial snapshots, pairing envelopes, and completed results do not become server storage.
    private func cleanupExpiredRelayRecordsIfNeeded() async {
        let defaults = UserDefaults.standard
        let last = defaults.double(forKey: RemoteMCPSettings.lastCleanupDateKey)
        guard last == 0 || Date().timeIntervalSince1970 - last >= 24 * 3600,
              let relayID = RemoteMCPSettings.credentials(createIfMissing: false)?.relayID else { return }
        let now = Date()
        var succeeded = true
        let types = [Self.snapshotChunkType, Self.pairingType, Self.commandType,
                     Self.commandChunkType, Self.resultType, Self.resultChunkType,
                     Self.uploadChunkType]
        for type in types {
            do {
                let query = CKQuery(
                    recordType: type,
                    predicate: NSPredicate(format: "relayID == %@", relayID))
                var response = try await database.records(
                    matching: query,
                    desiredKeys: ["expiresAt", "completedAt", "createdAt"],
                    resultsLimit: 200)
                var exhausted = false
                for _ in 0..<10 {
                    let expired = response.matchResults.compactMap { id, value -> CKRecord.ID? in
                        guard case .success(let record) = value else { return nil }
                        if let expiration = record["expiresAt"] as? Date { return expiration <= now ? id : nil }
                        if let raw = record["expiresAt"] as? String,
                           let expiration = Self.iso.date(from: raw) { return expiration <= now ? id : nil }
                        if type == Self.resultType {
                            let completed = record["completedAt"] as? Date
                                ?? record["createdAt"] as? Date
                            return completed.map { now.timeIntervalSince($0) >= 7 * 24 * 3600 } == true
                                ? id : nil
                        }
                        return nil
                    }
                    try await deleteInBatches(expired)
                    guard let cursor = response.queryCursor else {
                        exhausted = true
                        break
                    }
                    response = try await database.records(
                        continuingMatchFrom: cursor,
                        desiredKeys: ["expiresAt", "completedAt", "createdAt"],
                        resultsLimit: 200)
                }
                if !exhausted {
                    succeeded = false
                    Log.sync.error("Remote MCP expiry cleanup for \(type, privacy: .public) reached its bounded page limit")
                }
            } catch {
                succeeded = false
                Log.sync.error("Remote MCP expiry cleanup for \(type, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        Self.cleanupExpiredImportPlans(now: now)
        if succeeded {
            defaults.set(now.timeIntervalSince1970, forKey: RemoteMCPSettings.lastCleanupDateKey)
        }
    }

    private func revokeRelay(relayID: String? = nil) async throws {
        guard let relayID = relayID
            ?? RemoteMCPSettings.credentials(createIfMissing: false)?.relayID else {
            throw RemoteMCPError.invalidRelayKey
        }
        let id = CKRecord.ID(recordName: "mcp-relay-\(relayID)")
        do {
            let record = try await database.record(for: id)
            record["enabled"] = false as CKRecordValue
            record["authorizedScopes"] = "" as CKRecordValue
            _ = try await database.save(record)
        } catch let error as CKError where error.code == .unknownItem {
            // No metadata record means no token can authenticate, which is already revoked.
        }
    }

    // MARK: Import-plan local durability

    private static var importPlanDirectory: URL {
        let base = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent("Mapsake/RemoteMCPImports", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        StoragePolicy.excludeFromBackup(directory)
        return directory
    }

    private static func cleanupExpiredImportPlans(now: Date) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: importPlanDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]) else { return }
        for file in files {
            let date = try? file.resourceValues(
                forKeys: [.contentModificationDateKey]).contentModificationDate
            if date.map({ now.timeIntervalSince($0) >= 24 * 3600 }) == true {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private static func importPlanURL(operationID: String) -> URL {
        importPlanDirectory.appendingPathComponent("\(safeFilename(operationID)).json")
    }

    static func saveImportPlan(_ plan: RemoteMCPImportPlan) throws {
        let data = try RemoteMCPProtocol.encoder.encode(plan)
        let target = importPlanURL(operationID: plan.previewOperationID)
        try data.write(to: target, options: [.atomic, .completeFileProtectionUnlessOpen])
        StoragePolicy.excludeFromBackup(target)
    }

    private static func loadImportPlan(operationID: String) throws -> RemoteMCPImportPlan? {
        let target = importPlanURL(operationID: operationID)
        guard let data = try? Data(contentsOf: target) else { return nil }
        return try RemoteMCPProtocol.decoder.decode(RemoteMCPImportPlan.self, from: data)
    }

    private static func writeRemoteImport(_ data: Data, filename: String, operationID: String) throws -> URL {
        let extensionPart = URL(fileURLWithPath: filename).pathExtension
        let name = "mcp-import-\(safeFilename(operationID))" + (extensionPart.isEmpty ? "" : ".\(safeFilename(extensionPart))")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        StoragePolicy.excludeFromBackup(url)
        return url
    }

    private static func safeFilename(_ value: String) -> String {
        let safe = value.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        return String(safe.prefix(96))
    }

    private static func commandSubscriptionID(relayID: String) -> String {
        "\(commandSubscriptionPrefix).\(relayID.prefix(12))"
    }

    private static func backupSidecarPreview(_ backups: [BackupService.BackupFile]) -> [String: Any] {
        guard let backup = backups.first else {
            return ["available": false]
        }
        return [
            "available": true,
            "profile": backup.profile != nil,
            "settings": backup.settings != nil,
            "savedTrips": backup.trips?.count ?? 0,
            "photoOrganization": backup.photoLibrary != nil,
            "maplightOrigins": backup.maplight?.origins.count ?? 0,
        ]
    }

    // MARK: Helpers

    private static func resolvePlace(
        name: String, kind: PlaceKind?, countryISO2: String?, regionCode: String?
    ) -> [GazetteerPlace] {
        if kind == .country, let countryISO2,
           let country = GazetteerService.shared.country(iso2: countryISO2) { return [country] }
        var results = GazetteerService.shared.search(name, limit: 40)
        if let kind { results = results.filter { $0.kind == kind } }
        if let countryISO2 { results = results.filter { $0.countryISO2?.caseInsensitiveCompare(countryISO2) == .orderedSame } }
        if let regionCode { results = results.filter { $0.regionCode?.caseInsensitiveCompare(regionCode) == .orderedSame } }
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let exact = results.filter {
            $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) == folded
                || $0.rawID.caseInsensitiveCompare(name) == .orderedSame
        }
        return exact.isEmpty ? Array(results.prefix(8)) : exact
    }

    private static func optionalDate(
        _ values: [String: JSONValue], snake: String, camel: String, fallback: Date?
    ) throws -> Date? {
        let key = values.keys.contains(snake) ? snake : (values.keys.contains(camel) ? camel : nil)
        guard let key else { return fallback }
        if values[key] == .null { return nil }
        guard let value = values[key]?.stringValue, let date = parseDate(value) else {
            throw RemoteMCPError.malformedCommand
        }
        return date
    }

    private static func optionalString(
        _ values: [String: JSONValue], snake: String, camel: String, fallback: String?
    ) -> String? {
        let key = values.keys.contains(snake) ? snake : (values.keys.contains(camel) ? camel : nil)
        guard let key else { return fallback }
        if values[key] == .null { return nil }
        return values[key]?.stringValue
    }

    private static func parseDate(_ value: String) -> Date? {
        if let date = iso.date(from: value) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .gmt
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: value)
    }

    private static func randomPairingCode() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0..<10).map { _ in alphabet.randomElement()! })
    }

    private static func displayPairingCode(_ code: String) -> String {
        let normalized = RemoteMCPProtocol.normalizePairingCode(code)
        return "\(normalized.prefix(5))-\(normalized.dropFirst(5))"
    }

    private static func randomHex(bytes: Int) -> String {
        var data = Data(count: bytes)
        _ = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, bytes, $0.baseAddress!) }
        return data.map { String(format: "%02x", $0) }.joined()
    }

    private func record(error: Error) {
        let message = error.localizedDescription
        lastError = message
        RemoteMCPSettings.lastError = message
        Log.sync.error("Remote MCP: \(message, privacy: .public)")
    }

    private func clearError() {
        lastError = nil
        RemoteMCPSettings.lastError = nil
    }

    private static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}

extension Notification.Name {
    static let remoteMCPDataDidChange = Notification.Name("mapsake.remoteMCP.dataDidChange")
}

private extension RemoteMCPPlaceCandidate {
    init(_ place: GazetteerPlace) {
        self.init(
            gazetteerID: place.rawID, kind: place.kind.rawValue,
            name: place.name, subtitle: place.subtitle,
            countryISO2: place.countryISO2, regionCode: place.regionCode)
    }
}
