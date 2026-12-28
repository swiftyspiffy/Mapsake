//
//  CloudSyncEventRecorder.swift
//  Mapsake
//
//  Records SwiftData/Core Data's CloudKit mirroring events so an explicit iCloud Sync feedback
//  report can show the actual setup/import/export history and errors across launches. A green
//  account/store indicator cannot answer whether any transfer completed; these events can.
//

import CloudKit
import CoreData
import Foundation
import OSLog

extension Notification.Name {
    /// Posted on the main actor after SwiftData finishes a successful private-database import.
    static let cloudKitImportDidComplete = Notification.Name("mapsake.cloudKitImportDidComplete")
}

nonisolated final class CloudSyncEventRecorder: @unchecked Sendable {
    static let shared = CloudSyncEventRecorder()

    struct RecordedEvent: Codable, Sendable {
        let capturedAt: Date
        let identifier: String
        let storeIdentifier: String
        let type: String
        let startDate: Date
        let endDate: Date?
        let succeeded: Bool
        let error: ErrorRecord?
    }

    final class ErrorRecord: Codable, @unchecked Sendable {
        let domain: String
        let code: Int
        let description: String
        let failureReason: String?
        let recoverySuggestion: String?
        let debugDescription: String
        let userInfo: [String: String]
        let partialErrors: [String: ErrorRecord]
        let underlying: ErrorRecord?

        init(domain: String, code: Int, description: String, failureReason: String?,
             recoverySuggestion: String?, debugDescription: String, userInfo: [String: String],
             partialErrors: [String: ErrorRecord], underlying: ErrorRecord?) {
            self.domain = domain
            self.code = code
            self.description = description
            self.failureReason = failureReason
            self.recoverySuggestion = recoverySuggestion
            self.debugDescription = debugDescription
            self.userInfo = userInfo
            self.partialErrors = partialErrors
            self.underlying = underlying
        }
    }

    private let lock = NSLock()
    private var observer: NSObjectProtocol?
    private var cached: [RecordedEvent]?
    private let maximumEvents = 500

    private init() {}

    /// Call before the SwiftData container is created so setup and the first import/export event are
    /// not missed. The observer is process-global and idempotent.
    func start() {
        lock.lock()
        guard observer == nil else {
            lock.unlock()
            return
        }
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            self?.capture(notification)
        }
        let existing = loadLocked()
        lock.unlock()

        // Restore the latest completed status across launches before new events arrive. Oldest-first
        // ordering lets DataSyncStatus retain the newest result for each setup/import/export type.
        for item in existing.sorted(by: { $0.startDate < $1.startDate }) {
            publishStatus(item)
        }
    }

    func events() -> [RecordedEvent] {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    private func capture(_ notification: Notification) {
        guard let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                as? NSPersistentCloudKitContainer.Event else { return }
        let id = event.identifier
        let item = RecordedEvent(
            capturedAt: .now,
            identifier: id.uuidString,
            storeIdentifier: event.storeIdentifier,
            type: typeName(event.type),
            startDate: event.startDate,
            endDate: event.endDate,
            succeeded: event.succeeded,
            error: event.error.map { Self.errorRecord($0) }
        )

        lock.lock()
        #if os(iOS)
        // Preserve notification order without blocking a Core Data queue on the main thread.
        // Only live events own background time, never history replayed at launch.
        DispatchQueue.main.async {
            CloudMirroringActivity.shared.update(id: id, completed: item.endDate != nil)
        }
        #endif
        var all = loadLocked()
        if let index = all.firstIndex(where: { $0.identifier == item.identifier }) {
            all[index] = item
        } else {
            all.append(item)
        }
        if all.count > maximumEvents { all.removeFirst(all.count - maximumEvents) }
        cached = all
        persistLocked(all)
        lock.unlock()

        Log.sync.info("CloudKit mirror event: \(item.type, privacy: .public) succeeded=\(item.succeeded, privacy: .public) id=\(item.identifier, privacy: .public)")
        if let error = item.error {
            Log.sync.error("CloudKit mirror error: \(error.domain, privacy: .public) \(error.code, privacy: .public) \(error.description, privacy: .public)")
        }
        publishStatus(item, notifyImport: true)
    }

    private func publishStatus(_ item: RecordedEvent, notifyImport: Bool = false) {
        guard let completedAt = item.endDate else { return }
        let summary = item.error.map(Self.summary)
        Task { @MainActor in
            DataSyncStatus.shared.recordMirroringEvent(
                type: item.type,
                completedAt: completedAt,
                succeeded: item.succeeded,
                errorSummary: summary,
                errorDomain: item.error?.domain,
                errorCode: item.error?.code,
                retryable: item.error.map(Self.isRetryable),
                supersededByLaterTransfer: item.error.map(Self.isSupersededByLaterTransfer)
            )
            if notifyImport, item.type == "import", item.succeeded {
                NotificationCenter.default.post(name: .cloudKitImportDidComplete, object: nil)
            }
        }
    }

    static func summary(_ error: ErrorRecord) -> String {
        let classification = error.domain == CKErrorDomain && error.code == CKError.partialFailure.rawValue
            ? "CloudKit partial failure"
            : "\(error.domain) \(error.code)"
        var details: [String] = ["\(classification): \(error.description)"]
        if !error.partialErrors.isEmpty {
            details.append("\(error.partialErrors.count) item error(s)")
            details.append(contentsOf: error.partialErrors.sorted(by: { $0.key < $1.key }).prefix(3).map {
                "\($0.key): \($0.value.domain) \($0.value.code) \($0.value.description)"
            })
        }
        if let underlying = error.underlying {
            details.append("underlying \(underlying.domain) \(underlying.code): \(underlying.description)")
        }
        return details.joined(separator: " • ")
    }

    /// CKError 2 is only a wrapper. Its per-record failures decide whether an automatic retry is
    /// safe and useful; a permission, account, schema, or validation failure must remain visible.
    static func isRetryable(_ error: ErrorRecord) -> Bool {
        if !error.partialErrors.isEmpty {
            return error.partialErrors.values.allSatisfy { isRetryable($0) }
        }
        if ICloudRetryPolicy.isRetryable(domain: error.domain, code: error.code) {
            return true
        }
        return error.underlying.map { isRetryable($0) } ?? false
    }

    /// A later cross-direction transfer proves only Core Data's 134419 interruption recovered.
    /// For partial failures, every reported item must carry that same transient condition.
    static func isSupersededByLaterTransfer(_ error: ErrorRecord) -> Bool {
        if !error.partialErrors.isEmpty {
            return error.partialErrors.values.allSatisfy {
                isSupersededByLaterTransfer($0)
            }
        }
        if ICloudRetryPolicy.isSupersededByLaterTransfer(
            domain: error.domain, code: error.code
        ) {
            return true
        }
        return error.underlying.map { isSupersededByLaterTransfer($0) } ?? false
    }

    private func typeName(_ type: NSPersistentCloudKitContainer.EventType) -> String {
        switch type {
        case .setup: "setup"
        case .import: "import"
        case .export: "export"
        @unknown default: "unknown(\(String(describing: type)))"
        }
    }

    private func loadLocked() -> [RecordedEvent] {
        if let cached { return cached }
        guard let data = try? Data(contentsOf: Self.fileURL),
              let decoded = try? JSONDecoder().decode([RecordedEvent].self, from: data) else {
            cached = []
            return []
        }
        cached = decoded
        return decoded
    }

    private func persistLocked(_ events: [RecordedEvent]) {
        do {
            let directory = Self.fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(events)
            try data.write(to: Self.fileURL, options: .atomic)
        } catch {
            Log.sync.error("Could not persist CloudKit event history: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static var fileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Diagnostics", isDirectory: true)
            .appendingPathComponent("cloudkit-mirroring-events.json")
    }

    static func errorRecord(_ error: Error, depth: Int = 0) -> ErrorRecord {
        let ns = error as NSError
        let userInfo = ns.userInfo.reduce(into: [String: String]()) { result, pair in
            let key = String(describing: pair.key)
            if key == NSUnderlyingErrorKey || key == CKPartialErrorsByItemIDKey { return }
            result[key] = limitedDescription(pair.value)
        }

        var partial: [String: ErrorRecord] = [:]
        if depth < 4, let errors = ns.userInfo[CKPartialErrorsByItemIDKey] as? [AnyHashable: Error] {
            for (key, value) in errors {
                partial[String(describing: key)] = errorRecord(value, depth: depth + 1)
            }
        }
        let underlying = depth < 4
            ? (ns.userInfo[NSUnderlyingErrorKey] as? Error).map { errorRecord($0, depth: depth + 1) }
            : nil
        return ErrorRecord(
            domain: ns.domain,
            code: ns.code,
            description: ns.localizedDescription,
            failureReason: ns.localizedFailureReason,
            recoverySuggestion: ns.localizedRecoverySuggestion,
            debugDescription: String(reflecting: error),
            userInfo: userInfo,
            partialErrors: partial,
            underlying: underlying
        )
    }

    private static func limitedDescription(_ value: Any) -> String {
        let raw: String
        if let data = value as? Data {
            raw = "Data(\(data.count) bytes, base64Prefix=\(data.prefix(96).base64EncodedString()))"
        } else {
            raw = String(reflecting: value)
        }
        return raw.count <= 4_000 ? raw : String(raw.prefix(4_000)) + "… [truncated]"
    }
}
