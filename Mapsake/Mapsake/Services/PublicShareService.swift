//
//  PublicShareService.swift
//  Mapsake
//
//  Public, browser-viewable map sharing (share.mapsake.app/m/<id>). Two halves:
//
//   1. CloudKit: publish/delete a dedicated `PublicSnapshot` public-DB record (separate from the
//      Friends `SharedMap`, so public sharing is independent of friends). The record holds the JSON
//      payload + a preview image, both as CKAssets. Mirrors FriendShareService's publish path.
//
//   2. The mapsake.app management API: the website (not CloudKit) owns the mutable link state
//      (on/off, password hash, expiry, enabled surfaces) in its Postgres. The app creates/updates
//      that state over HTTPS, proving ownership with an opaque capability secret (`manageKey`).
//
//  The /m/<id> slug IS the CloudKit record name (a random, unguessable base62 string the app mints).
//  Everything is iOS-only (CloudKit); kept out of the read-only tvOS viewer + the App Clip.
//

import Foundation
import SwiftUI
import CloudKit
import CryptoKit
import OSLog

// MARK: - Surfaces + expiry (used by the control screen, persisted on Profile)

/// Which surfaces the public web viewer is allowed to show. Separately gated payloads are included
/// only while their surface is enabled, and the website independently filters them as defense in depth.
enum PublicShareSurface: String, CaseIterable, Identifiable, Sendable {
    case atlas, map, passport, achievements, parks, maplight
    static let defaultCases: Set<PublicShareSurface> = [.atlas, .map, .passport, .achievements, .parks]
    var id: String { rawValue }
    var label: LocalizedStringKey {
        switch self {
        case .atlas: "Atlas globe"
        case .map: "2D map"
        case .passport: "Passport"
        case .achievements: "Achievements"
        case .parks: "Parks & Heritage"
        case .maplight: "Maplight"
        }
    }
    var icon: String {
        switch self {
        case .atlas: "globe.americas.fill"
        case .map: "map.fill"
        case .passport: "book.pages.fill"
        case .achievements: "rosette"
        case .parks: "leaf.fill"
        case .maplight: "light.beacon.max.fill"
        }
    }

    var requiresPayloadRepublish: Bool { true }
    static var allRawCSV: String { csv(defaultCases) }
    static func set(fromCSV csv: String?) -> Set<PublicShareSurface> {
        guard let csv, !csv.isEmpty else { return defaultCases }
        let parsed = csv.split(separator: ",").compactMap { PublicShareSurface(rawValue: String($0)) }
        return parsed.isEmpty ? defaultCases : Set(parsed)
    }
    static func csv(_ set: Set<PublicShareSurface>) -> String {
        allCases.filter(set.contains).map(\.rawValue).joined(separator: ",")   // stable order
    }
}

/// How long a public link stays live. The website enforces it; `nil` means never.
enum PublicShareExpiry: String, CaseIterable, Identifiable, Sendable {
    case never, day, week, month
    var id: String { rawValue }
    var label: LocalizedStringKey {
        switch self {
        case .never: "Never"
        case .day: "24 hours"
        case .week: "7 days"
        case .month: "30 days"
        }
    }
    /// The expiry date measured from `now`, or nil for `.never`.
    func date(from now: Date) -> Date? {
        switch self {
        case .never: nil
        case .day: now.addingTimeInterval(24 * 3600)
        case .week: now.addingTimeInterval(7 * 24 * 3600)
        case .month: now.addingTimeInterval(30 * 24 * 3600)
        }
    }
}

// MARK: - Errors

enum PublicShareError: LocalizedError {
    case server(Int, String)
    case badResponse
    case idConflict

    var errorDescription: String? {
        switch self {
        case .server(_, let msg): msg.isEmpty ? String(localized: "The server couldn't update your public link.") : msg
        case .badResponse: String(localized: "Couldn't reach mapsake.app. Check your connection and try again.")
        case .idConflict: String(localized: "Couldn't create the link. Please try again.")
        }
    }
}

// MARK: - Service

nonisolated final class PublicShareService: @unchecked Sendable {
    static let shared = PublicShareService()

    static let recoveryManageKey = "public.share.manageKey"
    static let recoveryShareIDKey = "public.share.id"

    static func passwordKey(for id: String) -> String { "public.share.password.\(id)" }

    @MainActor
    static func clearRecoveryCredentials(for id: String?) {
        if let id { Keychain.set(nil, for: passwordKey(for: id)) }
        Keychain.set(nil, for: recoveryShareIDKey, synced: true)
        Keychain.set(nil, for: recoveryManageKey, synced: true)
    }

    private let containerID = "iCloud.org.example.Mapsake"
    private let recordType = "PublicSnapshot"
    /// The mapsake.app management API origin (the established site that holds the CloudKit token + DB).
    private let apiBase = URL(string: "https://mapsake.app")!

    private var publicDB: CKDatabase { CKContainer(identifier: containerID).publicCloudDatabase }

    // A fresh secret is kept in the private profile and synced Keychain. Only authenticated
    // ciphertext goes to the public CloudKit database, including the social preview.
    static func newManagementKey() -> String {
        "v2." + SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
    }

    static func seal(_ data: Data, id: String, part: String, key: String) throws -> Data {
        let assetKey = SymmetricKey(data: SHA256.hash(data: Data("mapsake.asset.v2:\(key)".utf8)))
        return try ChaChaPoly.seal(data, using: assetKey,
                                   authenticating: Data("mapsake:\(id):\(part)".utf8)).combined
    }

    /// A fresh, unguessable link slug / CloudKit record name (base62, ~95 bits).
    static func newShareId() -> String {
        let alphabet = Array("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
        var out = ""
        for _ in 0..<16 {
            // SystemRandomNumberGenerator is cryptographically secure on Apple platforms.
            out.append(alphabet[Int.random(in: 0..<alphabet.count)])
        }
        return out
    }

    // MARK: CloudKit publish / delete

    /// Publish (create or update) the public snapshot record under `recordName` (= the /m/<id> slug),
    /// with the JSON payload + the preview image. Idempotent: re-publishing reuses the same record.
    func publishPublicSnapshot(_ payload: PublicMapPayload, previewJPEG: Data, recordName: String, key: String, surfaces: Set<PublicShareSurface>) async throws {
        guard HostedServices.enabled else { throw PublicShareError.badResponse }
        try await Log.measure("cloudkit.publishPublic") {
            let recordID = CKRecord.ID(recordName: recordName)
            let record: CKRecord
            if let existing = try? await publicDB.record(for: recordID) {
                record = existing
            } else {
                record = CKRecord(recordType: recordType, recordID: recordID)
            }
            record["displayName"] = "Mapsake" as CKRecordValue
            record["lenses"] = "" as CKRecordValue
            record["updatedAt"] = Date.now as CKRecordValue
            try await UploadScratchFiles.withDirectory { directory in
                // A failed second write/save also removes the first source. Concurrent saves never
                // share filenames; CloudKit does not delete CKAsset source files for us.
                let assets = try await Task.detached(priority: .userInitiated) {
                    (payload: try Self.jsonAsset(payload, id: recordName, key: key, surfaces: surfaces, directory: directory),
                     preview: try Self.imageAsset(previewJPEG, id: recordName, key: key, directory: directory))
                }.value
                record["payload"] = assets.payload
                record["previewImage"] = assets.preview
                _ = try await publicDB.save(record)
                Log.sync.info("Published PublicSnapshot (\(payload.marks.count) marks)")
            }
        }
    }

    /// Delete the public snapshot record. A missing record is already deleted; callers keep their
    /// recovery credentials when any other failure prevents confirmation.
    @discardableResult
    func deletePublicSnapshot(recordName: String) async -> Bool {
        do {
            _ = try await publicDB.deleteRecord(withID: CKRecord.ID(recordName: recordName))
            Log.sync.info("Deleted PublicSnapshot")
            return true
        } catch let error as CKError where error.code == .unknownItem {
            Log.sync.info("PublicSnapshot was already absent")
            return true
        } catch {
            Log.sync.error("deletePublicSnapshot failed")
            return false
        }
    }

    private static func jsonAsset(_ payload: PublicMapPayload, id: String, key: String, surfaces: Set<PublicShareSurface>, directory: URL) throws -> CKAsset {
        let url = directory.appendingPathComponent("payload.json")
        guard var fields = try JSONSerialization.jsonObject(with: payload.encoded()) as? [String: Any] else {
            throw PublicShareError.badResponse
        }
        if !surfaces.contains(.passport) { fields.removeValue(forKey: "passport") }
        if !surfaces.contains(.achievements) { fields.removeValue(forKey: "achievements") }
        if surfaces.isDisjoint(with: [.atlas, .map]) { fields.removeValue(forKey: "marks") }
        try seal(JSONSerialization.data(withJSONObject: fields), id: id, part: "payload", key: key).write(to: url, options: .atomic)
        return CKAsset(fileURL: url)
    }

    private static func imageAsset(_ jpeg: Data, id: String, key: String, directory: URL) throws -> CKAsset {
        let url = directory.appendingPathComponent("preview.jpg")
        try seal(jpeg, id: id, part: "preview", key: key).write(to: url, options: .atomic)
        return CKAsset(fileURL: url)
    }

    // MARK: mapsake.app management API

    /// Create the link state row on mapsake.app. The app already minted `id` (= the CloudKit record
    /// name); the server returns the capability `manageKey` for later edits. Throws on conflict / error.
    @discardableResult
    func createShare(id: String, surfaces: Set<PublicShareSurface>, enabled: Bool,
                     expiresAt: Date?, password: String?, key: String) async throws -> String {
        var body: [String: Any] = [
            "id": id,
            "surfaces": PublicShareSurface.csv(surfaces),
            "enabled": enabled,
        ]
        if let expiresAt { body["expiresAt"] = Self.iso.string(from: expiresAt) }
        if let password, !password.isEmpty { body["password"] = password }
        body["snapshotKey"] = key
        let json = try await post("/api/m", body: body, bearer: nil)
        guard json["manageKey"] as? String == key else { throw PublicShareError.badResponse }
        Log.sync.info("Created/reclaimed public link state (reclaimed=\(json["reclaimed"] as? Bool ?? false))")
        return key
    }

    /// Update the link state. Always sends the full desired non-secret state; the password uses an
    /// explicit action so a settings change never needs the password re-entered.
    func updateShare(id: String, manageKey: String, enabled: Bool, surfaces: Set<PublicShareSurface>,
                     expiresAt: Date?, passwordAction: PasswordAction, password: String?) async throws {
        var body: [String: Any] = [
            "enabled": enabled,
            "surfaces": PublicShareSurface.csv(surfaces),
            "expiresAt": expiresAt.map { Self.iso.string(from: $0) } as Any,   // NSNull when nil ⇒ clear
            "passwordAction": passwordAction.rawValue,
            "sealed": true,
        ]
        if passwordAction == .set, let password { body["password"] = password }
        _ = try await put("/api/m/\(id)", body: body, bearer: manageKey)
        Log.sync.info("Updated public link state")
    }

    /// Hard-disable and delete the website link-state row. The CloudKit snapshot is deleted
    /// separately so callers can confirm both operations before discarding recovery credentials.
    @discardableResult
    func deleteShare(id: String, manageKey: String) async -> Bool {
        do {
            _ = try await send("DELETE", path: "/api/m/\(id)", body: nil, bearer: manageKey)
            Log.sync.info("Deleted public link state")
            return true
        } catch PublicShareError.server(404, _) {
            Log.sync.info("Public link state already absent")
            return true
        } catch {
            Log.sync.error("deleteShare failed")
            return false
        }
    }

    enum PasswordAction: String { case keep, set, clear }

    struct SlugCheck: Sendable { let valid: Bool; let available: Bool; let reclaimable: Bool; let reason: String? }

    /// Availability is advisory. Only the server can verify a newly sealed snapshot.
    func checkSlug(_ slug: String) async -> SlugCheck {
        let q = slug.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        let path = "/api/m/check?id=\(q)"
        guard HostedServices.enabled, let url = URL(string: path, relativeTo: apiBase) else {
            return SlugCheck(valid: false, available: false, reclaimable: false, reason: nil)
        }
        do {
            let (data, resp) = try await URLSession.sameOriginHTTPS.data(from: url)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return SlugCheck(valid: false, available: false, reclaimable: false, reason: nil)
            }
            var mine = false
            if j["valid"] as? Bool == true, j["available"] as? Bool == false,
               let record = try? await publicDB.record(for: CKRecord.ID(recordName: slug)),
               record.recordType == recordType, let creator = record.creatorUserRecordID,
               let me = try? await CKContainer(identifier: containerID).userRecordID() {
                mine = creator == me
            }
            return SlugCheck(valid: j["valid"] as? Bool ?? false, available: j["available"] as? Bool ?? false,
                             reclaimable: mine, reason: j["reason"] as? String)
        } catch {
            return SlugCheck(valid: false, available: false, reclaimable: false, reason: nil)
        }
    }

    // MARK: HTTP helpers

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    @discardableResult
    private func post(_ path: String, body: [String: Any], bearer: String?) async throws -> [String: Any] {
        try await send("POST", path: path, body: body, bearer: bearer)
    }

    @discardableResult
    private func put(_ path: String, body: [String: Any], bearer: String?) async throws -> [String: Any] {
        try await send("PUT", path: path, body: body, bearer: bearer)
    }

    @discardableResult
    private func send(_ method: String, path: String, body: [String: Any]?, bearer: String?) async throws -> [String: Any] {
        guard HostedServices.enabled, let url = URL(string: path, relativeTo: apiBase) else { throw PublicShareError.badResponse }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        if let bearer { req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.sameOriginHTTPS.data(for: req)
        } catch {
            Log.sync.error("Public share API \(method, privacy: .public) failed")
            throw PublicShareError.badResponse
        }
        guard let http = response as? HTTPURLResponse else { throw PublicShareError.badResponse }
        guard (200...299).contains(http.statusCode) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String ?? ""
            Log.sync.error("Public share API -> HTTP \(http.statusCode)")
            if http.statusCode == 409 { throw PublicShareError.idConflict }
            throw PublicShareError.server(http.statusCode, msg)
        }
        guard !data.isEmpty else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
}
