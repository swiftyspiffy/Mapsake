import Foundation
import OSLog

/// Device-local notice history, separate from exclusion preferences and all travel records.
/// Remember the whole known library: changing filters on an existing photo is not a new import.
nonisolated struct PhotoExclusionAcknowledgement: Codable, Equatable, Sendable {
    private var version = 1
    private var acknowledgedIDs: Set<String> = []

    func shouldShow(excludedIDs: Set<String>) -> Bool {
        !excludedIDs.isSubset(of: acknowledgedIDs)
    }

    func acknowledging(libraryIDs: Set<String>) -> Self {
        var result = self
        result.acknowledgedIDs.formUnion(libraryIDs)
        return result
    }

    static func load(from url: URL) throws -> Self {
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch CocoaError.fileReadNoSuchFile { return Self() }
        let state = try JSONDecoder().decode(Self.self, from: data)
        guard state.version == 1 else { throw CocoaError(.coderReadCorrupt) }
        return state
    }

    func write(to url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

nonisolated enum PhotoExclusionAcknowledgementStore {
    private static let lock = NSLock()
    static var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("photo-exclusion-acknowledgement.json")
    }

    /// Failure is surfaced to the caller; never replace unreadable history or hide an unsaved notice.
    @discardableResult
    static func acknowledge(libraryIDs: Set<String>, at url: URL = fileURL) throws -> PhotoExclusionAcknowledgement {
        lock.lock(); defer { lock.unlock() }
        let updated = try Log.measure("atlas.exclusionAcknowledgement") {
            let previous = try PhotoExclusionAcknowledgement.load(from: url)
            let updated = previous.acknowledging(libraryIDs: libraryIDs)
            try updated.write(to: url)
            return updated
        }
        Log.atlas.info("Acknowledged excluded-photo notice for \(libraryIDs.count, privacy: .public) known photos")
        return updated
    }

    /// Only explicit Delete all data clears notice history. Rescans and cache cleanup do not.
    static func reset() {
        lock.lock(); defer { lock.unlock() }
        do { try FileManager.default.removeItem(at: fileURL) }
        catch CocoaError.fileNoSuchFile { return }
        catch { Log.atlas.error("Could not clear excluded-photo notice history: \(error.localizedDescription, privacy: .public)") }
    }
}

/// Coalesce identical lifecycle requests, including valid empty results, while rejecting obsolete
/// results after a tab switch or input change. No model data is stored or changed here.
struct AtlasPhotoProjectionRequestGate {
    private var key: Int?
    private var generation: UInt64 = 0

    mutating func begin(key: Int) -> UInt64? {
        guard self.key != key else { return nil }
        self.key = key
        generation &+= 1
        return generation
    }

    func accepts(_ value: UInt64) -> Bool { key != nil && generation == value }

    mutating func invalidate() {
        key = nil
        generation &+= 1
    }
}
