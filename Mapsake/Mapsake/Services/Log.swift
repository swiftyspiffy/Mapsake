//
//  Log.swift
//  Mapsake
//
//  App-wide logging. Use the category loggers (`Log.imports`, `Log.marks`, …) for
//  every meaningful action, branch, and error — they're cheap, privacy-aware, and
//  surface in the Advanced → app logs screen and in feedback reports.
//
//  GUIDANCE (keep going forward): any new code path should log its key steps:
//  start/finish of an operation (.info), notable branches/counts (.debug), and
//  every failure (.error). Prefer the matching category; add one if none fits.
//

import Foundation
import OSLog
import SwiftData

/// `nonisolated`: loggers/signposters are thread-safe and `measure` runs on whatever thread ran
/// the operation; without this, targets that default declarations to the main actor would treat
/// every background log/measure call as a cross-actor reference.
nonisolated enum Log {
    static let subsystem = Bundle.main.bundleIdentifier ?? "Mapsake"

    static let app      = Logger(subsystem: subsystem, category: "app")
    static let atlas    = Logger(subsystem: subsystem, category: "atlas")
    static let movement = Logger(subsystem: subsystem, category: "movement")
    static let maplight = Logger(subsystem: subsystem, category: "maplight")
    static let marks    = Logger(subsystem: subsystem, category: "marks")
    static let imports  = Logger(subsystem: subsystem, category: "import")
    /// Passport stamp scanning + storage.
    static let stamps   = Logger(subsystem: subsystem, category: "stamps")
    /// Travel DNA (travel personality) computation + surfaces.
    static let dna      = Logger(subsystem: subsystem, category: "dna")
    /// Constellations: the visual index, thread engine, and sky surfaces.
    static let constellations = Logger(subsystem: subsystem, category: "constellations")
    static let immich   = Logger(subsystem: subsystem, category: "immich")
    static let network  = Logger(subsystem: subsystem, category: "network")
    static let profile  = Logger(subsystem: subsystem, category: "profile")
    static let data     = Logger(subsystem: subsystem, category: "data")
    static let ui       = Logger(subsystem: subsystem, category: "ui")
    static let features = Logger(subsystem: subsystem, category: "features")
    private static let featureHistory = FeatureLogBuffer()

    /// Only static, app-owned labels and numeric metadata enter the feedback breadcrumb trail.
    /// Never pass a request, transcript, URL, filename, location, or an error description here.
    static func feature(_ operation: StaticString, _ outcome: StaticString, count: Int? = nil,
                        status: Int? = nil, detail: StaticString? = nil, error: Error? = nil) {
        var message = "\(operation) \(outcome)"
        if let count { message += " count=\(count)" }
        if let status { message += " status=\(status)" }
        if let detail { message += " code=\(detail)" }
        if let error {
            // The concrete type and integer code survive privacy redaction. Associated values,
            // NSError.userInfo, debugDescription and localizedDescription can contain user text.
            message += " errorType=\(String(reflecting: type(of: error))) errorCode=\((error as NSError).code)"
        }
        let failed = String(describing: outcome) == "failed"
        featureHistory.append(.init(date: .now, level: failed ? "ERROR" : "NOTICE",
                                    category: "features", message: message))
        if failed { features.error("\(message, privacy: .public)") }
        else { features.notice("\(message, privacy: .public)") }
    }

    static func featureText() -> String {
        Log.measure("diagnostics.featureTrail") {
            let cutoff = Date.now.addingTimeInterval(-7_200)
            let lines = featureHistory.entries.filter { $0.date >= cutoff }.map {
                "[\($0.date.ISO8601Format())] \($0.level) \($0.message)"
            }
            return lines.isEmpty ? "(no feature events in this app launch)" : lines.joined(separator: "\n")
        }
    }
    /// CloudKit / cross-device data sync.
    static let sync     = Logger(subsystem: subsystem, category: "sync")
    /// App performance timings (paired with the signposter for Instruments).
    static let perf     = Logger(subsystem: subsystem, category: "performance")

    // MARK: Performance instrumentation

    /// Emits os_signpost intervals so hot paths show up in Instruments' os_signpost track.
    static let signposter = OSSignposter(subsystem: subsystem, category: "performance")

    /// Optional sink for operation timings (name, milliseconds), set by the main app at launch to
    /// feed the structured performance dataset. A closure so Log.swift carries NO dependency on the
    /// performance monitor, which keeps it compiling in the App Clip / tvOS / Watch / widget / Messages
    /// targets that don't include `PerfStore`.
    nonisolated(unsafe) static var opSink: (@Sendable (String, Double) -> Void)?

    /// Time a synchronous operation: an Instruments signpost interval plus a duration log line.
    @discardableResult
    static func measure<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
        let state = signposter.beginInterval(name)
        let start = ContinuousClock().now
        defer {
            signposter.endInterval(name, state)
            let ms = (elapsedMS(since: start) * 10).rounded() / 10
            perf.info("\("\(name)", privacy: .public): \(ms, privacy: .public) ms")
            // Also feed the structured performance dataset (separate from these text logs).
            opSink?("\(name)", ms)
        }
        return try body()
    }

    /// Time an async operation (see `measure`).
    @discardableResult
    static func measure<T>(_ name: StaticString, _ body: () async throws -> T) async rethrows -> T {
        let state = signposter.beginInterval(name)
        let start = ContinuousClock().now
        defer {
            signposter.endInterval(name, state)
            let ms = (elapsedMS(since: start) * 10).rounded() / 10
            perf.info("\("\(name)", privacy: .public): \(ms, privacy: .public) ms")
            opSink?("\(name)", ms)
        }
        return try await body()
    }

    private static func elapsedMS(since start: ContinuousClock.Instant) -> Double {
        let d = ContinuousClock().now - start
        return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }
}

/// A bounded, process-local fallback: OSLog info/debug entries can disappear before feedback is
/// prepared. This retains meaningful feature transitions without disk writes on capture hot paths.
nonisolated final class FeatureLogBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: LogStore.EntryBuffer
    init(limit: Int = 200) { buffer = .init(limit: min(200, max(0, limit))) }
    func append(_ entry: LogStore.Entry) { lock.lock(); defer { lock.unlock() }; buffer.append(entry) }
    var entries: [LogStore.Entry] { lock.lock(); defer { lock.unlock() }; return buffer.entries }
}

/// Reads this process's recent unified-log entries (for the Advanced screen + feedback).
nonisolated enum LogStore {
    struct Entry: Identifiable {
        let id = UUID()
        let date: Date
        let level: String
        let category: String
        let message: String
    }

    static var predicate: NSPredicate { NSPredicate(format: "subsystem == %@", Log.subsystem) }

    /// Bounded FIFO: long sessions retain only the requested tail, not every composed log line.
    struct EntryBuffer {
        let limit: Int
        private var storage: [Entry] = []
        private var next = 0
        init(limit: Int) { self.limit = max(0, limit) }
        mutating func append(_ entry: Entry) {
            guard limit > 0 else { return }
            if storage.count < limit { storage.append(entry) }
            else { storage[next] = entry; next = (next + 1) % limit }
        }
        var entries: [Entry] {
            guard next > 0 else { return storage }
            return Array(storage[next...]) + storage[..<next]
        }
    }

    /// Recent entries from the last `sinceMinutes`, newest last, capped at `limit`.
    /// `nonisolated`: OSLogStore reads are slow (seconds over a long window) and thread-safe; the
    /// app logs screen and the feedback flow run this off the main actor.
    nonisolated static func recent(limit: Int = 600, sinceMinutes: Double = 120) -> [Entry] {
        // Measured: OSLogStore.getEntries can take seconds over a long window, and this runs
        // inside the feedback flow itself (the irony of the report hanging is not lost).
        Log.measure("logs.collect") { recentImpl(limit: limit, sinceMinutes: sinceMinutes) }
    }

    nonisolated private static func recentImpl(limit: Int, sinceMinutes: Double) -> [Entry] {
        guard limit > 0 else { return [] }
        do {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            let start = store.position(date: Date(timeIntervalSinceNow: -sinceMinutes * 60))
            var out = EntryBuffer(limit: limit)
            // Apply the same subsystem filter inside OSLogStore, before enumerating/decompressing
            // unrelated framework messages. Keep the guard for OS versions that ignore predicates.
            for entry in try store.getEntries(at: start, matching: predicate) {
                guard let log = entry as? OSLogEntryLog, log.subsystem == Log.subsystem else { continue }
                out.append(Entry(date: log.date, level: levelName(log.level),
                                 category: log.category, message: log.composedMessage))
            }
            return out.entries
        } catch {
            Log.app.error("LogStore read failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    /// A plain-text dump (used by feedback attachments).
    nonisolated static func text(limit: Int = 600, sinceMinutes: Double = 120) -> String {
        let lines = recent(limit: limit, sinceMinutes: sinceMinutes).map {
            "[\($0.date.formatted(.dateTime.hour().minute().second()))] \($0.level) \($0.category): \($0.message)"
        }
        return lines.isEmpty ? "(no recent log entries)" : lines.joined(separator: "\n")
    }

    private static func levelName(_ level: OSLogEntryLog.Level) -> String {
        switch level {
        case .debug: "DEBUG"
        case .info: "INFO"
        case .notice: "NOTICE"
        case .error: "ERROR"
        case .fault: "FAULT"
        default: "LOG"
        }
    }
}

extension ModelContext {
    /// Save, logging any failure instead of silently swallowing it. Drop-in replacement for
    /// `try? save()`: a failed write is the usual cause of "my data vanished / didn't stick"
    /// reports, and `try?` made those invisible. The call site (file + function) is captured
    /// automatically, so the log line says exactly where the save came from.
    @discardableResult
    func saveLogging(_ note: String = "", file: String = #fileID, function: String = #function,
                     logger: Logger = Log.data) -> Bool {
        do {
            try save()
            return true
        } catch {
            let origin = note.isEmpty ? "\(file) \(function)" : "\(note), \(file) \(function)"
            logger.error("SwiftData save failed [\(origin, privacy: .public)]: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
