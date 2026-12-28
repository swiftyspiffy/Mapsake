//
//  FeedbackService.swift
//  Mapsake
//
//  Submits user feedback to the app's website (mapsake.app) as multipart/form-data,
//  optionally bundling recent app logs (read from the unified log for THIS process)
//  to help diagnose issues. Network call is always user-confirmed in the UI.
//

import Foundation
import CryptoKit
import OSLog
import UIKit

// Private distribution enables hosted services in its staging copy.
nonisolated enum HostedServices {
    static let enabled = false
}

nonisolated enum SupportPrivacy {
    static func logs(_ value: String) -> String {
        // Cover logs retained from earlier releases, including CloudKit error text.
        value.replacingOccurrences(
            of: #"(?i)https?://[^\s]+|[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}|_?[0-9a-f]{32,}|(?:sharecode|ownercode|fromcode|token|invite|bearer|publicsnapshot|sharedmap|public link state for|public sharing enabled for|public share api (?:post |put |delete )?/api/m/|/api/m/)[ :=]+[a-z0-9._-]+"#,
            with: "[redacted]", options: .regularExpression)
    }

    private static let sensitive = ["sharecode", "shareid", "managekey", "shareurl", "sharerecordname",
                                     "sharezonename", "invitelink", "userrecordid", "ownername",
                                     "creatorrecordname", "modifierrecordname", "token", "fromcode",
                                     "queriedcode", "friendsroster", "lastpublishedsignature"]

    static func diagnostic(_ value: Any, friends: Bool = false) -> Any {
        if let object = value as? [String: Any] {
            return object.reduce(into: [String: Any]()) { result, pair in
                let key = pair.key.lowercased()
                if sensitive.contains(where: key.contains)
                    || (key == "code" && pair.value is String)
                    || (friends && ["recordname", "recordnames", "error"].contains(key)) {
                    return
                }
                result[pair.key] = diagnostic(pair.value, friends: friends)
            }
        }
        if let items = value as? [Any] { return items.map { diagnostic($0, friends: friends) } }
        return value
    }
}

enum FeedbackService {
    static let endpoint = URL(string: "https://\(FriendLink.host)/api/feedback")!
    static let sessionsEndpoint = endpoint.appendingPathComponent("sessions")
    static var testSession: URLSession?
    private static var transportSession: URLSession { testSession ?? .sameOriginHTTPS }
    static var retryDelay: @Sendable (Int) async throws -> Void = { attempt in
        try await Task.sleep(for: .seconds(1 << attempt))
    }

    /// The app's App Store listing (Mapsake, ID 6775122085). `writeReviewURL` opens the review
    /// composer directly: use it for the explicit "Rate" button, since `requestReview()` is throttled
    /// and a no-op for an explicit tap (and in TestFlight), which is why the button appeared dead.
    /// Mac Catalyst needs the Mac App Store scheme (`macappstore://`); `itms-apps://` is iOS-only.
    static let appStoreID = "6775122085"
    static let writeReviewURL: URL = {
        #if targetEnvironment(macCatalyst)
        return URL(string: "macappstore://apps.apple.com/app/id\(appStoreID)?action=write-review")!
        #else
        return URL(string: "itms-apps://apps.apple.com/app/id\(appStoreID)?action=write-review")!
        #endif
    }()

    struct Attachment {
        let data: Data
        let filename: String
        let mime: String
    }

    struct PendingUploadSummary: Identifiable {
        let id: UUID
        let category: String
        let message: String
        let createdAt: Date
        let requiresDetailedStorageConsent: Bool
        var requiresMovementDataConsent = false
    }

    private struct StoredPart: Codable {
        let key: String
        let filename: String
        let mime: String
        let relativePath: String
        var contentSHA256: String?
    }

    private struct PendingUpload: Codable {
        let localID: UUID
        let createdAt: Date
        let category: String
        let message: String
        let contact: String
        let appVersion: String
        var serverID: String?
        var token: String?
        var expiresAt: Date?
        var uploadedParts: Set<String>
        let parts: [StoredPart]
        var requiresDetailedStorageConsent: Bool?
        var requiresMovementDataConsent: Bool?
        var redacted: Bool? = true
    }

    private struct SessionManifest: Encodable {
        let category: String
        let message: String
        let contact: String
        let app: String
        let appVersion: String
        let expectedParts: [String]
    }

    private struct SessionResponse: Decodable {
        let id: String
        let token: String?
        let status: String
        let uploadedParts: [String]
        let expectedParts: [String]
        let expiresAt: Date
    }

    /// The outcome of a submit, so the UI can show a precise message (and only "unreachable" reads
    /// as a network problem).
    enum Outcome {
        case sent
        case tooLarge      // server rejected the body (over its size cap, or a malformed upload)
        case serverError   // reached the server but it failed to save
        case unreachable   // never got a response (offline, timed out, TLS, ...)
        var ok: Bool { if case .sent = self { return true }; return false }
    }

    /// Interrupted uploads remain in Application Support and are excluded from backup. Nothing is
    /// deleted until the server confirms completion, so a relaunch or a failed component can resume
    /// without re-uploading components already accepted by mapsake.app.
    static var pendingUploads: [PendingUploadSummary] {
        pendingUploads(origin: .standard)
    }

    static func pendingUploads(origin: FeedbackDiagnosticOrigin) -> [PendingUploadSummary] {
        loadPendingUploads().filter {
            $0.upload.requiresDetailedStorageConsent != true || origin.includesDetailedStorage
        }.map {
            PendingUploadSummary(id: $0.upload.localID, category: $0.upload.category,
                                 message: $0.upload.message, createdAt: $0.upload.createdAt,
                                 requiresDetailedStorageConsent: $0.upload.requiresDetailedStorageConsent == true,
                                 requiresMovementDataConsent: $0.upload.parts.contains { $0.key == "movementDiagnostics" })
        }
    }

    static func discardPendingUploadsForTesting() {
        guard let root = pendingRoot else { return }
        for item in (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil
        )) ?? [] {
            try? FileManager.default.removeItem(at: item)
        }
    }

    static func resumePending(
        id: UUID, origin: FeedbackDiagnosticOrigin = .standard, allowMovementData: Bool = false,
        onProgress: @escaping @MainActor (Double) -> Void = { _ in }
    ) async -> Outcome {
        guard HostedServices.enabled || testSession != nil else { return .serverError }
        guard let stored = loadPendingUploads().first(where: { $0.upload.localID == id }) else {
            return .serverError
        }
        guard stored.upload.requiresDetailedStorageConsent != true || origin.includesDetailedStorage else {
            Log.network.error("Detailed storage feedback resume refused outside diagnostic entry points")
            return .serverError
        }
        guard allowMovementData || !stored.upload.parts.contains(where: { $0.key == "movementDiagnostics" }) else {
            Log.network.error("Detailed Movement feedback resume refused without fresh consent")
            return .serverError
        }
        return await uploadPending(stored.upload, directory: stored.directory, onProgress: onProgress)
    }

    /// Assemble the diagnostic logs blob (device info + Image Database summary + recent unified-log
    /// lines). The unified-log read can take seconds, so the caller runs this OFF the main thread (and
    /// can show a "Preparing logs" stage while it runs). `device` is captured on the main actor first.
    nonisolated static func assembleLogs(device: String, imageDBText: String) -> String {
        var s = device
        if !imageDBText.isEmpty { s += "\n\n" + imageDBText }
        s += "\n\n--- feature events (this app launch) ---\n" + Log.featureText()
        s += "\n\n--- recent logs ---\n" + LogStore.text(limit: 600)
        return SupportPrivacy.logs(s)
    }

    /// Submit feedback. The caller prepares each dataset (so it can show per-file "Preparing …" stages):
    /// `logs` (assembled via `assembleLogs`), `performance`, `countryDiagnostics`, and
    /// `friendsDiagnostics`, `iCloudDiagnostics`, and `passportTripsDiagnostics` each go in their
    /// OWN multipart field, included only when non-empty.
    /// `onProgress` reports the upload fraction.
    static func submit(category: String, message: String, contact: String,
                       attachments: [Attachment], logs: String = "", performance: String = "",
                       countryDiagnostics: String = "", friendsDiagnostics: String = "",
                       iCloudDiagnostics: String = "", passportTripsDiagnostics: String = "",
                       storageDiagnostics: Data? = nil, movementDiagnostics: URL? = nil,
                       allowMovementData: Bool = false,
                       origin: FeedbackDiagnosticOrigin = .standard,
                       onProgress: @escaping @MainActor (Double) -> Void = { _ in }) async -> Outcome {
        guard HostedServices.enabled || testSession != nil else { return .serverError }
        guard movementDiagnostics == nil || allowMovementData else {
            Log.network.error("Detailed Movement feedback refused without explicit consent")
            return .serverError
        }
        var movementDigest: String?
        if let url = movementDiagnostics {
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return .serverError }
            guard size <= 50 * 1024 * 1024 else { return .tooLarge }
            movementDigest = await Task.detached(priority: .utility) { fileDigest(url) }.value
            guard movementDigest != nil else { return .serverError }
        }
        let detailedStorage = await Task.detached(priority: .utility) {
            storageDiagnostics.map { data in
                struct Header: Decodable { let detailLevel: StorageDiagnostics.DetailLevel? }
                return (try? JSONDecoder().decode(Header.self, from: data).detailLevel) == .detailed
            } ?? false
        }.value
        guard !detailedStorage || origin.includesDetailedStorage else {
            Log.network.error("Detailed storage feedback refused outside diagnostic entry points")
            return .serverError
        }
        let normalizedContact = contact.trimmingCharacters(in: .whitespacesAndNewlines)
        if let matching = loadPendingUploads().first(where: {
            $0.upload.category == category && $0.upload.message == message
                && $0.upload.contact == normalizedContact
                && ($0.upload.requiresDetailedStorageConsent != true || origin.includesDetailedStorage)
                && matchesStorageDiagnostics(storageDiagnostics, upload: $0.upload, directory: $0.directory)
                && matchesMovementDiagnostics(movementDigest, upload: $0.upload)
        }) {
            return await uploadPending(matching.upload, directory: matching.directory,
                                       onProgress: onProgress)
        }

        guard let stored = makePendingUpload(
            category: category, message: message, contact: normalizedContact,
            attachments: attachments, logs: logs, performance: performance,
            countryDiagnostics: countryDiagnostics, friendsDiagnostics: friendsDiagnostics,
            iCloudDiagnostics: iCloudDiagnostics,
            passportTripsDiagnostics: passportTripsDiagnostics, storageDiagnostics: storageDiagnostics,
            requiresDetailedStorageConsent: detailedStorage, movementDiagnostics: movementDiagnostics, movementDigest: movementDigest
        ) else {
            return .serverError
        }
        return await uploadPending(stored.upload, directory: stored.directory, onProgress: onProgress)
    }

    private static func matchesMovementDiagnostics(_ digest: String?, upload: PendingUpload) -> Bool {
        let part = upload.parts.first { $0.key == "movementDiagnostics" }
        // Opting out or preparing another capture must never resurrect an older raw-route part.
        guard let digest else { return part == nil }
        return part?.contentSHA256 == digest
    }
    nonisolated private static func fileDigest(_ url: URL) -> String? {
        do {
            let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
            var hash = SHA256()
            while let data = try handle.read(upToCount: 64 * 1024), !data.isEmpty { hash.update(data: data) }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        } catch { return nil }
    }

    private static func matchesStorageDiagnostics(_ incoming: Data?, upload: PendingUpload, directory: URL) -> Bool {
        let part = upload.parts.first { $0.key == "storageDiagnostics" }
        guard let incoming else { return part == nil }
        guard let part, let url = safePartURL(part, in: directory) else { return false }
        // Retry the exact displayed capture without duplicating local media. A newly captured
        // report or opting out must never silently reuse an older storage attachment.
        guard (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == incoming.count else { return false }
        return (try? Data(contentsOf: url)) == incoming
    }

    private static func uploadPending(
        _ initial: PendingUpload, directory: URL,
        onProgress: @escaping @MainActor (Double) -> Void
    ) async -> Outcome {
        var upload = initial
        do {
            if let expiresAt = upload.expiresAt, expiresAt <= Date() {
                upload.serverID = nil
                upload.token = nil
                upload.expiresAt = nil
                upload.uploadedParts = []
                try save(upload, in: directory)
            }

            if upload.serverID == nil || upload.token == nil {
                let manifest = SessionManifest(
                    category: upload.category, message: upload.message, contact: upload.contact,
                    app: "visited.lived.next", appVersion: upload.appVersion,
                    expectedParts: upload.parts.map(\.key)
                )
                var request = URLRequest(url: sessionsEndpoint)
                request.httpMethod = "POST"
                request.timeoutInterval = 60
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONEncoder().encode(manifest)
                let (data, response) = try await requestWithRetries(request)
                guard response.statusCode == 201 else {
                    return outcome(for: response.statusCode)
                }
                let session = try sessionDecoder.decode(SessionResponse.self, from: data)
                guard let token = session.token else { return .serverError }
                upload.serverID = session.id
                upload.token = token
                upload.expiresAt = session.expiresAt
                upload.uploadedParts = Set(session.uploadedParts)
                try save(upload, in: directory)
            } else {
                let status = try await fetchStatus(upload)
                upload.uploadedParts.formUnion(status.uploadedParts)
                upload.expiresAt = status.expiresAt
                try save(upload, in: directory)
                if status.status == "complete" {
                    try? FileManager.default.removeItem(at: directory)
                    await onProgress(1)
                    return .sent
                }
            }

            guard let serverID = upload.serverID, let token = upload.token else { return .serverError }
            let total = max(1, upload.parts.count)
            for part in upload.parts where !upload.uploadedParts.contains(part.key) {
                guard let partURL = safePartURL(part, in: directory) else { return .serverError }
                let completed = upload.uploadedParts.count
                var request = URLRequest(url: sessionsEndpoint
                    .appendingPathComponent(serverID)
                    .appendingPathComponent("parts")
                    .appendingPathComponent(part.key))
                request.httpMethod = "PUT"
                request.timeoutInterval = 180
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                request.setValue(part.mime, forHTTPHeaderField: "Content-Type")
                request.setValue(safeHeaderFilename(part.filename), forHTTPHeaderField: "X-Mapsake-Filename")
                let response = try await uploadWithRetries(request, file: partURL) { componentProgress in
                    Task { @MainActor in
                        onProgress((Double(completed) + componentProgress) / Double(total + 1))
                    }
                }
                guard (200...299).contains(response.statusCode) else {
                    return outcome(for: response.statusCode)
                }
                upload.uploadedParts.insert(part.key)
                try save(upload, in: directory)
                await onProgress(Double(upload.uploadedParts.count) / Double(total + 1))
            }

            var complete = URLRequest(url: sessionsEndpoint
                .appendingPathComponent(serverID).appendingPathComponent("complete"))
            complete.httpMethod = "POST"
            complete.timeoutInterval = 60
            complete.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (_, response) = try await requestWithRetries(complete)
            guard (200...299).contains(response.statusCode) else {
                return outcome(for: response.statusCode)
            }
            await onProgress(1)
            try? FileManager.default.removeItem(at: directory)
            return .sent
        } catch {
            Log.network.error("Resumable feedback failed: \(error.localizedDescription, privacy: .public)")
            return isNetworkError(error) ? .unreachable : .serverError
        }
    }

    private static func fetchStatus(_ upload: PendingUpload) async throws -> SessionResponse {
        guard let serverID = upload.serverID, let token = upload.token else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: sessionsEndpoint.appendingPathComponent(serverID))
        request.timeoutInterval = 60
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await requestWithRetries(request)
        guard (200...299).contains(response.statusCode) else {
            throw HTTPFailure(statusCode: response.statusCode)
        }
        return try sessionDecoder.decode(SessionResponse.self, from: data)
    }

    private static func makePendingUpload(
        category: String, message: String, contact: String, attachments: [Attachment],
        logs: String, performance: String, countryDiagnostics: String,
        friendsDiagnostics: String, iCloudDiagnostics: String,
        passportTripsDiagnostics: String, storageDiagnostics: Data?, requiresDetailedStorageConsent: Bool,
        movementDiagnostics: URL?, movementDigest: String?
    ) -> (upload: PendingUpload, directory: URL)? {
        guard let root = pendingRoot else { return nil }
        let localID = UUID()
        // Older app builds enumerate only direct children of PendingFeedback. A nested namespace
        // prevents a downgrade from offering a filename-bearing report through its ordinary UI.
        let namespace = movementDiagnostics != nil ? root.appendingPathComponent("Movement", isDirectory: true)
            : requiresDetailedStorageConsent ? root.appendingPathComponent("Detailed", isDirectory: true) : root
        let directory = namespace.appendingPathComponent(localID.uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var parts: [StoredPart] = []
            let textParts = [
                ("logs", SupportPrivacy.logs(logs)), ("performance", performance),
                ("countryDiagnostics", countryDiagnostics),
                ("friendsDiagnostics", friendsDiagnostics),
                ("iCloudDiagnostics", iCloudDiagnostics),
                ("passportTripsDiagnostics", passportTripsDiagnostics),
            ]
            for (key, value) in textParts where !value.isEmpty {
                let name = "\(key).txt"
                try Data(value.utf8).write(to: directory.appendingPathComponent(name), options: .atomic)
                parts.append(.init(key: key, filename: name, mime: "text/plain; charset=utf-8",
                                   relativePath: name))
            }
            if let storageDiagnostics {
                let name = "storage-diagnostics.json"
                try storageDiagnostics.write(to: directory.appendingPathComponent(name), options: .atomic)
                parts.append(.init(key: "storageDiagnostics", filename: name, mime: "application/json",
                                   relativePath: name))
            }
            if let movementDiagnostics {
                let name = "movement-diagnostics.zip"
                try FileManager.default.copyItem(at: movementDiagnostics, to: directory.appendingPathComponent(name))
                parts.append(.init(key: "movementDiagnostics", filename: name, mime: "application/zip",
                                   relativePath: name, contentSHA256: movementDigest))
            }
            for (index, attachment) in attachments.prefix(5).enumerated() {
                let ext = URL(fileURLWithPath: attachment.filename).pathExtension
                let name = "attachment-\(index)\(ext.isEmpty ? "" : ".\(ext)")"
                try attachment.data.write(to: directory.appendingPathComponent(name), options: .atomic)
                parts.append(.init(key: "attachment.\(index)", filename: attachment.filename,
                                   mime: attachment.mime, relativePath: name))
            }
            let upload = PendingUpload(
                localID: localID, createdAt: Date(), category: category, message: message,
                contact: contact, appVersion: appVersion, serverID: nil, token: nil,
                expiresAt: nil, uploadedParts: [], parts: parts,
                requiresDetailedStorageConsent: requiresDetailedStorageConsent,
                requiresMovementDataConsent: movementDiagnostics != nil
            )
            try save(upload, in: directory)
            return (upload, directory)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            Log.network.error("Feedback draft write failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private static var pendingRoot: URL? {
        guard let appSupport = try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        ) else { return nil }
        let root = appSupport.appendingPathComponent("PendingFeedback", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutableRoot = root
            try? mutableRoot.setResourceValues(values)
            #if os(iOS)
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: root.path
            )
            #endif
            return root
        } catch {
            return nil
        }
    }

    private static func loadPendingUploads() -> [(upload: PendingUpload, directory: URL)] {
        guard let root = pendingRoot else { return [] }
        let directories = [root, root.appendingPathComponent("Detailed", isDirectory: true),
                           root.appendingPathComponent("Movement", isDirectory: true)].flatMap {
            (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil,
                                                         options: [.skipsHiddenFiles])) ?? []
        }
        return directories.compactMap { directory in
            guard let data = try? Data(contentsOf: directory.appendingPathComponent("manifest.json")),
                  let upload = try? pendingDecoder.decode(PendingUpload.self, from: data),
                  upload.redacted == true || !upload.parts.contains(where: {
                      ["logs", "friendsDiagnostics", "iCloudDiagnostics"].contains($0.key)
                  }) else { return nil }
            return (upload, directory)
        }.sorted { $0.upload.createdAt > $1.upload.createdAt }
    }

    private static func save(_ upload: PendingUpload, in directory: URL) throws {
        let data = try pendingEncoder.encode(upload)
        try data.write(to: directory.appendingPathComponent("manifest.json"), options: .atomic)
    }

    private static func safePartURL(_ part: StoredPart, in directory: URL) -> URL? {
        let url = directory.appendingPathComponent(part.relativePath).standardizedFileURL
        guard url.path.hasPrefix(directory.standardizedFileURL.path + "/"),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private static func safeHeaderFilename(_ value: String) -> String {
        value.replacingOccurrences(of: "\r", with: "_")
            .replacingOccurrences(of: "\n", with: "_")
    }

    private struct HTTPFailure: Error { let statusCode: Int }

    private static func requestWithRetries(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var lastError: Error = URLError(.unknown)
        for attempt in 0..<4 {
            do {
                let (data, response) = try await transportSession.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                if http.statusCode < 500 && http.statusCode != 429 { return (data, http) }
                lastError = HTTPFailure(statusCode: http.statusCode)
            } catch {
                lastError = error
            }
            if attempt < 3 { try await retryDelay(attempt) }
        }
        throw lastError
    }

    private static func uploadWithRetries(
        _ request: URLRequest, file: URL, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> HTTPURLResponse {
        var lastError: Error = URLError(.unknown)
        for attempt in 0..<4 {
            do {
                let delegate = UploadProgressDelegate(progress)
                let (_, response) = try await transportSession.upload(for: request, fromFile: file, delegate: delegate)
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                if http.statusCode < 500 && http.statusCode != 429 { return http }
                lastError = HTTPFailure(statusCode: http.statusCode)
            } catch {
                lastError = error
            }
            if attempt < 3 { try await retryDelay(attempt) }
        }
        throw lastError
    }

    private static func outcome(for statusCode: Int) -> Outcome {
        if statusCode == 400 || statusCode == 413 { return .tooLarge }
        return .serverError
    }

    private static func isNetworkError(_ error: Error) -> Bool {
        if error is URLError { return true }
        if let failure = error as? HTTPFailure { return failure.statusCode == 0 }
        return false
    }

    private static var sessionDecoder: JSONDecoder {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601; return decoder
    }
    private static var pendingDecoder: JSONDecoder {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601; return decoder
    }
    private static var pendingEncoder: JSONEncoder {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; return encoder
    }

    /// Legacy one-shot uploader retained only as a compatibility fallback for older tests/tools.
    private static func submitLegacy(category: String, message: String, contact: String,
                       attachments: [Attachment], logs: String = "", performance: String = "",
                       countryDiagnostics: String = "", friendsDiagnostics: String = "",
                       iCloudDiagnostics: String = "", passportTripsDiagnostics: String = "",
                       onProgress: @escaping @MainActor (Double) -> Void = { _ in }) async -> Outcome {
        let boundary = "mapsake-\(UUID().uuidString)"
        let version = appVersion

        // Spool target: the body is uploaded from disk so a large multipart payload (several
        // videos) isn't duplicated in memory by URLSession.
        let spool = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapsake-feedback-\(UUID().uuidString).multipart")

        // Assemble the body and write the spool OFF the main actor: the unified-log read alone can
        // take seconds, and concatenating video attachments built a tens-of-MB Data on the main
        // thread, freezing the Send button.
        let bodySize: Int? = await Task.detached(priority: .userInitiated) { () -> Int? in
            var body = Data()
            func field(_ name: String, _ value: String) {
                body.append("--\(boundary)\r\n")
                body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
                body.append("\(value)\r\n")
            }
            field("category", category)
            field("message", message)
            if !contact.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                field("contact", contact.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            field("app", "visited.lived.next")
            field("appVersion", version)
            if !logs.isEmpty {
                field("logs", SupportPrivacy.logs(logs))
            }
            // Performance dataset: a SEPARATE field (not folded into `logs`), included only when set.
            if !performance.isEmpty {
                field("performance", performance)
            }
            // Per-country "why is this marked?" dataset: its OWN field too.
            if !countryDiagnostics.isEmpty {
                field("countryDiagnostics", countryDiagnostics)
            }
            // "Everything about my Friends" dataset: its OWN field too.
            if !friendsDiagnostics.isEmpty {
                field("friendsDiagnostics", friendsDiagnostics)
            }
            // The full, explicit opt-in iCloud mirroring dataset is kept separate so the admin and
            // diagnostic API can hand it directly to an AI model without parsing human-readable logs.
            if !iCloudDiagnostics.isEmpty {
                field("iCloudDiagnostics", iCloudDiagnostics)
            }
            // Place/date/import provenance and trip grouping are isolated behind their own opt-in.
            if !passportTripsDiagnostics.isEmpty {
                field("passportTripsDiagnostics", passportTripsDiagnostics)
            }
            for (i, a) in attachments.enumerated() {
                body.append("--\(boundary)\r\n")
                body.append("Content-Disposition: form-data; name=\"attachment\(i)\"; filename=\"\(a.filename)\"\r\n")
                body.append("Content-Type: \(a.mime)\r\n\r\n")
                body.append(a.data)
                body.append("\r\n")
            }
            body.append("--\(boundary)--\r\n")
            do { try body.write(to: spool) } catch { return nil }
            return body.count
        }.value
        guard let bodySize else {
            Log.network.error("Feedback spool write failed")
            return .serverError
        }
        defer { try? FileManager.default.removeItem(at: spool) }

        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        // Generous: a video attachment over a phone connection can take a while; don't bail at 30s.
        req.timeoutInterval = 180

        Log.network.info("Feedback submit: category=\(category, privacy: .public), attachments=\(attachments.count), logs=\(logs.isEmpty ? 0 : logs.count, privacy: .public)B, perf=\(performance.isEmpty ? 0 : performance.count, privacy: .public)B, countryDiag=\(countryDiagnostics.isEmpty ? 0 : countryDiagnostics.count, privacy: .public)B, friendsDiag=\(friendsDiagnostics.isEmpty ? 0 : friendsDiagnostics.count, privacy: .public)B, iCloudDiag=\(iCloudDiagnostics.isEmpty ? 0 : iCloudDiagnostics.count, privacy: .public)B, passportTripsDiag=\(passportTripsDiagnostics.isEmpty ? 0 : passportTripsDiagnostics.count, privacy: .public)B, \(bodySize) bytes")
        do {
            let delegate = UploadProgressDelegate { p in Task { @MainActor in onProgress(p) } }
            let (_, resp) = try await transportSession.upload(for: req, fromFile: spool, delegate: delegate)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            Log.network.info("Feedback submit response: HTTP \(code)")
            if (200...299).contains(code) { return .sent }
            if code == 400 || code == 413 { return .tooLarge }   // body over the server's cap / unreadable
            return .serverError
        } catch {
            Log.network.error("Feedback submit failed: \(error.localizedDescription, privacy: .public)")
            return .unreachable
        }
    }

    /// Forwards URLSession's upload progress (called on a background queue) out to the UI.
    private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let report: @Sendable (Double) -> Void
        init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            // Never replay feedback bodies or attachments to a redirect target.
            completionHandler(nil)
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                        totalBytesSent: Int64, totalBytesExpectedToSend total: Int64) {
            guard total > 0 else { return }
            report(min(1, Double(totalBytesSent) / Double(total)))
        }
    }

    // MARK: Diagnostics

    static var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    static func deviceInfo() -> String {
        let d = UIDevice.current
        return "device: \(d.model) · iOS \(d.systemVersion) · app \(appVersion)"
    }

    /// Recent log lines from this process's unified log (delegated to LogStore).
    static func collectLogs(maxEntries: Int = 600) -> String {
        LogStore.text(limit: maxEntries)
    }
}

nonisolated private extension Data {
    mutating func append(_ string: String) {
        if let d = string.data(using: .utf8) { append(d) }
    }
}
