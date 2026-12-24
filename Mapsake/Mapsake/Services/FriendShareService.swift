//
//  FriendShareService.swift
//  Mapsake
//
//  Friends over the CloudKit PUBLIC database, using opaque "share codes" instead of CKShare.
//
//  Each user publishes ONE `SharedMap` record (named by their stable `shareCode`) holding the
//  marks for the lenses they chose to share. The invite is a universal link carrying that code
//  (see FriendLink). The recipient fetches `SharedMap[code]` and caches the sender as a Friend.
//  To make friending MUTUAL, the recipient also publishes their own `SharedMap` and writes a
//  `FriendRequest{ targetCode, fromCode, fromName }` so the sender can fetch them back.
//
//  Why public DB (not CKShare): CKShare's per-zone accept flow proved unreliable across two real
//  iCloud accounts and failed opaquely. The public DB is simpler to reason about and debug: a
//  plain record keyed by a code, readable by anyone who holds the (opaque) code, plus a queryable
//  back-link record. Privacy is the same as the old `publicPermission = .readOnly` (anyone with
//  the link can read the snapshot). CloudKit is device-only; the Simulator has no iCloud account,
//  so calls fail fast and are logged.
//
//  Invite links are TIME-LIMITED (not single-use): the link carries a random, opaque `Invite` token
//  (not the stable shareCode), which maps to the owner's code via a public `Invite` record. The
//  invite is valid until its `expiresAt`; anyone who opens it before then becomes a mutual friend.
//
//  CloudKit schema (deploy to Production):
//   - SharedMap:     recordName = shareCode. Fields: payload (Asset), displayName (String),
//                    lenses (String, comma-joined), updatedAt (Date/Timestamp).
//   - FriendRequest: recordName random. Fields: targetCode (String, QUERYABLE),
//                    fromCode (String), fromName (String), createdAt (Date, SORTABLE),
//                    viaToken (String, QUERYABLE).
//   - Invite:        recordName = the token. Fields: ownerCode (String), ownerName (String),
//                    createdAt (Date), expiresAt (Date). Fetched by recordName (no index).
//

import Foundation
import CloudKit
import OSLog

enum FriendShareError: LocalizedError {
    case noPayload
    case mapNotFound
    case linkBuildFailed

    var errorDescription: String? {
        switch self {
        case .noPayload: String(localized: "Couldn't read the shared map.")
        case .mapNotFound: String(localized: "That invite link's map couldn't be found. Ask your friend to share again.")
        case .linkBuildFailed: String(localized: "Couldn't build your invite link. Please try again.")
        }
    }
}

/// A pending mutual-friend back-link, decoded from a `FriendRequest` public record.
struct IncomingFriendRequest {
    let recordName: String
    let fromCode: String
    let fromName: String
    /// The one-time invite token the requester accepted through, so the owner can delete that
    /// `Invite` (consuming the link). Nil for legacy requests written before one-time links.
    let viaToken: String?
}

nonisolated final class FriendShareService: @unchecked Sendable {
    static let shared = FriendShareService()

    private let containerID = "iCloud.org.example.Mapsake"

    // Record types + field keys (must match the deployed Production schema).
    private let mapType = "SharedMap"
    private let requestType = "FriendRequest"
    private let inviteType = "Invite"
    private let payloadKey = "payload"
    private let nameKey = "displayName"
    private let lensesKey = "lenses"
    private let updatedKey = "updatedAt"
    private let targetCodeKey = "targetCode"
    private let fromCodeKey = "fromCode"
    private let fromNameKey = "fromName"
    private let createdKey = "createdAt"
    private let viaTokenKey = "viaToken"
    private let ownerCodeKey = "ownerCode"
    private let ownerNameKey = "ownerName"
    private let expiresKey = "expiresAt"

    private var container: CKContainer { CKContainer(identifier: containerID) }
    private var publicDB: CKDatabase { container.publicCloudDatabase }

    /// The CloudKit container identifier, exposed for the Friends diagnostics report.
    var containerIdentifier: String { containerID }

    /// The user's iCloud account status as a short string (for the Friends diagnostics report). Most
    /// Friends issues come down to "no iCloud account" or "couldn't determine", so surface it plainly.
    func accountStatusString() async -> String {
        do {
            switch try await container.accountStatus() {
            case .available: return "available"
            case .noAccount: return "noAccount"
            case .restricted: return "restricted"
            case .couldNotDetermine: return "couldNotDetermine"
            case .temporarilyUnavailable: return "temporarilyUnavailable"
            @unknown default: return "unknown"
            }
        } catch {
            return "error: \(error.localizedDescription)"
        }
    }

    // MARK: Publish my map

    /// Publish (create or update) MY shared snapshot to the public DB under my share code.
    /// Idempotent: re-publishing reuses the same record name so my invite link stays stable.
    func publishMyMap(_ profile: SharedProfile, code: String) async throws {
        try await Log.measure("cloudkit.publishMap") { try await publishMyMapImpl(profile, code: code) }
    }

    private func publishMyMapImpl(_ profile: SharedProfile, code: String) async throws {
        Log.sync.info("Publishing my SharedMap")
        let recordID = CKRecord.ID(recordName: code)
        let record: CKRecord
        do {
            let existing = try await publicDB.record(for: recordID)
            guard !Self.isRetired(existing) else { throw FriendShareError.mapNotFound }
            record = existing
            Log.sync.debug("Updating existing SharedMap record")
        } catch let error as CKError where error.code == .unknownItem {
            record = CKRecord(recordType: mapType, recordID: recordID)
            Log.sync.debug("Creating new SharedMap record")
        } catch {
            // A transport/account failure is not evidence that the record is absent. Propagating it
            // avoids racing a blind create against an existing public record.
            throw error
        }
        try await UploadScratchFiles.withDirectory { directory in
            // Keep the owned source through BOTH attempts, then remove it on success or failure.
            let payload = try await Task.detached(priority: .userInitiated) {
                try Self.asset(for: profile, directory: directory)
            }.value

            func populate(_ target: CKRecord) {
                target[nameKey] = profile.displayName as CKRecordValue
                target[lensesKey] = profile.lenses.joined(separator: ",") as CKRecordValue
                target[updatedKey] = Date.now as CKRecordValue
                target[payloadKey] = payload
            }
            populate(record)

            do {
                _ = try await publicDB.save(record)
            } catch {
                // Fetch/create can still race another foreground/device publish. Refetch the server
                // record and retry once with its current change tag; never loop or blind-overwrite.
                do {
                    let current = try await publicDB.record(for: recordID)
                    guard !Self.isRetired(current) else { throw FriendShareError.mapNotFound }
                    populate(current)
                    _ = try await publicDB.save(current)
                    Log.sync.info("Retried SharedMap publish after a create/update race")
                } catch {
                    throw error
                }
            }
            Log.sync.info("Published my SharedMap (\(profile.marks.count) marks)")
        }
    }

    // Leave an empty marker so a second device with a stale profile cannot republish
    // into a revoked record. No CloudKit schema change or local trip deletion is needed.
    static func isRetired(_ record: CKRecord) -> Bool {
        record["lenses"] as? String == "revoked"
    }

    static func retire(_ record: CKRecord) {
        record["payload"] = nil
        record["displayName"] = nil
        record["lenses"] = "revoked" as CKRecordValue
        record["updatedAt"] = Date.now as CKRecordValue
    }

    func retireMyMap(code: String) async throws {
        let id = CKRecord.ID(recordName: code)
        let record: CKRecord
        do {
            record = try await publicDB.record(for: id)
        } catch let error as CKError where error.code == .unknownItem {
            record = CKRecord(recordType: mapType, recordID: id)
        }
        guard record.recordType == mapType else { throw FriendShareError.mapNotFound }
        Self.retire(record)
        _ = try await publicDB.save(record)
    }

    /// Remove the user's public friend snapshot during factory reset. A missing record is already
    /// reset; other failures are returned so the app does not discard the recovery code and leave
    /// a public snapshot behind that the user can no longer manage.
    @discardableResult
    func deleteMyMap(code: String) async -> Bool {
        do {
            _ = try await publicDB.deleteRecord(withID: CKRecord.ID(recordName: code))
            Log.sync.info("Deleted my SharedMap during factory reset")
            return true
        } catch let error as CKError where error.code == .unknownItem {
            Log.sync.info("My SharedMap was already absent during factory reset")
            return true
        } catch {
            Log.sync.error("deleteMyMap failed")
            return false
        }
    }

    // MARK: Fetch a friend's map

    /// Fetch a friend's published snapshot from the public DB by their share code.
    func fetchSharedMap(code: String) async throws -> SharedProfile {
        try await Log.measure("cloudkit.fetchMap") { try await fetchSharedMapImpl(code: code) }
    }

    private func fetchSharedMapImpl(code: String) async throws -> SharedProfile {
        Log.sync.info("Fetching SharedMap")
        let recordID = CKRecord.ID(recordName: code)
        let record: CKRecord
        do {
            record = try await publicDB.record(for: recordID)
        } catch let ck as CKError where ck.code == .unknownItem {
            Log.sync.error("SharedMap not found")
            throw FriendShareError.mapNotFound
        }
        guard !Self.isRetired(record) else { throw FriendShareError.mapNotFound }
        // Read + decode the payload off-main (a friend's snapshot is multi-hundred-KB JSON).
        let decoded = await Task.detached(priority: .userInitiated) { Self.decode(record) }.value
        guard let profile = decoded else {
            Log.sync.error("SharedMap had no decodable payload")
            throw FriendShareError.noPayload
        }
        Log.sync.info("Fetched SharedMap: \(profile.marks.count) marks")
        return profile
    }

    // MARK: Mutual back-link (FriendRequest)

    /// Leave a back-link so the friend I just added can fetch ME and complete the mutual link.
    /// Best-effort: a failure here still leaves the one-directional friend in place.
    func sendFriendRequest(target: String, fromCode: String, fromName: String, viaToken: String?) async {
        let record = CKRecord(recordType: requestType)
        record[targetCodeKey] = target as CKRecordValue
        record[fromCodeKey] = fromCode as CKRecordValue
        record[fromNameKey] = fromName as CKRecordValue
        record[createdKey] = Date.now as CKRecordValue
        if let viaToken { record[viaTokenKey] = viaToken as CKRecordValue }
        do {
            _ = try await publicDB.save(record)
            Log.sync.info("Sent FriendRequest")
        } catch {
            Log.sync.error("FriendRequest save failed")
        }
    }

    /// Query the public DB for everyone who added ME (FriendRequests targeting my code), oldest
    /// first. The caller dedupes against an already-handled set (we can't delete others' records).
    func incomingRequests(forMyCode code: String) async -> [IncomingFriendRequest] {
        await Log.measure("cloudkit.pollRequests") { await incomingRequestsImpl(forMyCode: code) }
    }

    private func incomingRequestsImpl(forMyCode code: String) async -> [IncomingFriendRequest] {
        let predicate = NSPredicate(format: "%K == %@", targetCodeKey, code)
        let query = CKQuery(recordType: requestType, predicate: predicate)
        // Newest FIRST with a bounded page: public FriendRequest records can never be deleted, so
        // an oldest-first unbounded query re-downloaded every historical request on every poll and
        // (past one CloudKit page) would MISS new requests entirely. The handled-set dedupe makes
        // processing order irrelevant.
        query.sortDescriptors = [NSSortDescriptor(key: createdKey, ascending: false)]
        do {
            let (matches, _) = try await publicDB.records(matching: query, resultsLimit: 50)
            let requests: [IncomingFriendRequest] = matches.compactMap { recordID, result in
                guard let record = try? result.get(),
                      let from = record[fromCodeKey] as? String, !from.isEmpty else { return nil }
                let name = (record[fromNameKey] as? String) ?? String(localized: "a friend")
                let token = record[viaTokenKey] as? String
                return IncomingFriendRequest(recordName: recordID.recordName, fromCode: from, fromName: name, viaToken: token)
            }
            Log.sync.debug("incomingRequests: \(requests.count) found")
            return requests
        } catch {
            Log.sync.error("incomingRequests query failed")
            return []
        }
    }

    // MARK: Time-limited invites

    /// Create a fresh invite token (a new `Invite` record) pointing at my map, valid until `expiresAt`.
    /// The token is the record name; the link carries it instead of the stable share code, so each
    /// shared link is independent. Anyone who opens it before it expires becomes a mutual friend
    /// (no longer single-use).
    func createInvite(ownerCode: String, ownerName: String, expiresAt: Date) async throws -> String {
        let token = UUID().uuidString
        let record = CKRecord(recordType: inviteType, recordID: CKRecord.ID(recordName: token))
        record[ownerCodeKey] = ownerCode as CKRecordValue
        record[ownerNameKey] = ownerName as CKRecordValue
        record[createdKey] = Date.now as CKRecordValue
        record[expiresKey] = expiresAt as CKRecordValue
        _ = try await publicDB.save(record)
        Log.sync.info("Created Invite")
        return token
    }

    /// Resolve an invite token to its owner + expiry. Returns nil if the `Invite` no longer exists
    /// (deleted or never valid). `expiresAt` is nil for legacy invites minted before expiries existed
    /// (treated as no expiry by the caller).
    func fetchInvite(token: String) async -> (ownerCode: String, ownerName: String, expiresAt: Date?)? {
        do {
            let record = try await publicDB.record(for: CKRecord.ID(recordName: token))
            guard let owner = record[ownerCodeKey] as? String, !owner.isEmpty else {
                Log.sync.error("Invite had no ownerCode")
                return nil
            }
            let name = (record[ownerNameKey] as? String) ?? String(localized: "a friend")
            let expires = record[expiresKey] as? Date
            return (owner, name, expires)
        } catch let ck as CKError where ck.code == .unknownItem {
            Log.sync.info("Invite not found (deleted or never valid)")
            return nil
        } catch {
            Log.sync.error("fetchInvite failed")
            return nil
        }
    }

    /// Delete a consumed invite token (best-effort), permanently killing that link. Only the owner
    /// of the `Invite` (its creator) can delete it, which is exactly who calls this on refresh.
    func deleteInvite(token: String) async {
        do {
            _ = try await publicDB.deleteRecord(withID: CKRecord.ID(recordName: token))
            Log.sync.info("Deleted consumed Invite")
        } catch {
            Log.sync.error("deleteInvite failed")
        }
    }

    /// Whether anyone has already accepted through this token (a FriendRequest carrying it). Enforces
    /// single-use even before the owner is online to delete the Invite. Returns the first such request
    /// so the caller can detect "it was me" for an idempotent re-open.
    func requestExists(viaToken token: String) async -> IncomingFriendRequest? {
        let predicate = NSPredicate(format: "%K == %@", viaTokenKey, token)
        let query = CKQuery(recordType: requestType, predicate: predicate)
        do {
            let (matches, _) = try await publicDB.records(matching: query, resultsLimit: 1)
            for (recordID, result) in matches {
                guard let record = try? result.get(),
                      let from = record[fromCodeKey] as? String, !from.isEmpty else { continue }
                let name = (record[fromNameKey] as? String) ?? String(localized: "a friend")
                return IncomingFriendRequest(recordName: recordID.recordName, fromCode: from, fromName: name, viaToken: token)
            }
            return nil
        } catch {
            Log.sync.error("requestExists query failed")
            return nil
        }
    }

    // MARK: Payload <-> CKAsset

    private static func asset(for profile: SharedProfile, directory: URL) throws -> CKAsset {
        let url = directory.appendingPathComponent("payload.json")
        try profile.encoded().write(to: url, options: .atomic)
        return CKAsset(fileURL: url)
    }

    private static func decode(_ record: CKRecord) -> SharedProfile? {
        guard let asset = record["payload"] as? CKAsset, let url = asset.fileURL,
              let data = try? Data(contentsOf: url) else { return nil }
        return SharedProfile.decode(data)
    }
}
