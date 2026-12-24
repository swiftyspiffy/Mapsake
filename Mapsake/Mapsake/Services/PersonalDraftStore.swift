import Foundation
import CryptoKit
import Observation
import OSLog

struct PersonalDraftEnvelope: Codable, Equatable {
    var version = 1
    var key: String
    var savedAt: Date
    var base: PersonalizationRevision
    var payload: Data
}

/// Temporary user edits never enter SwiftData, exports, or a shared profile.
@MainActor
final class PersonalDraftStore {
    // Match the repository workaround for optimized back-deployed actor deinitializers.
    nonisolated deinit {}
    static let shared = PersonalDraftStore()
    private let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? URL.applicationSupportDirectory
            .appending(path: "Mapsake/editor-drafts", directoryHint: .isDirectory)
    }

    private func url(_ key: String) -> URL {
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(hash + ".json")
    }

    func load(_ key: String) throws -> PersonalDraftEnvelope? {
        let file = url(key)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let value = try JSONDecoder().decode(PersonalDraftEnvelope.self, from: Data(contentsOf: file))
        guard value.version == 1, value.key == key else { throw CocoaError(.coderReadCorrupt) }
        return value
    }

    func save(_ value: PersonalDraftEnvelope) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        StoragePolicy.excludeFromBackup(directory)
        try JSONEncoder().encode(value).write(to: url(value.key), options: .atomic)
    }

    func remove(_ key: String) throws {
        let file = url(key)
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }

    func reset() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }
}

@MainActor
@Observable
final class PersonalDraftController {
    nonisolated deinit {}
    private(set) var revision: PersonalizationRevision?
    private(set) var pending: PersonalDraftEnvelope?
    private(set) var initial: Data?
    private(set) var completed = false
    var recoveryPresented = false
    var error: String?
    private var key: String?
    private let store: PersonalDraftStore
    var canSave: Bool { !completed && revision != nil && pending == nil && error == nil }

    init(store: PersonalDraftStore = .shared) { self.store = store }

    private func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return try encoder.encode(value)
    }

    func prepare<T: Codable & Equatable>(_ value: T, key: String, record: SyncedConfigurationRecord?, sourceRevision: PersonalizationRevision? = nil) {
        guard self.key == nil else { return }
        self.key = key
        revision = sourceRevision ?? PersonalizationRevision(record)
        do {
            initial = try encode(value)
            pending = try store.load(key)
            recoveryPresented = pending != nil
        } catch {
            self.error = String(localized: "Your draft could not be read. Discard it to start from the saved version.")
            recoveryPresented = true
            Log.data.error("Private draft could not be read: \(error.localizedDescription, privacy: .public)")
        }
    }

    func hasChanges<T: Codable & Equatable>(_ value: T) -> Bool {
        guard !completed, let initial, let original = try? JSONDecoder().decode(T.self, from: initial) else { return false }
        return value != original
    }

    func capture<T: Codable & Equatable>(_ value: T) {
        guard let key, let revision, canSave, !completed else { return }
        do {
            try Log.measure("editing.draftCapture") {
                // Set iteration and JSON key order are not user edits. Compare decoded values.
                let unchanged = try initial.map { try JSONDecoder().decode(T.self, from: $0) == value } ?? false
                if unchanged { try store.remove(key) }
                else { try store.save(PersonalDraftEnvelope(key: key, savedAt: .now, base: revision, payload: encode(value))) }
            }
        } catch {
            self.error = String(localized: "Your draft could not be saved on this device. Keep the editor open and try again.")
            Log.data.error("Private draft write failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func recovered<T: Decodable>(_ type: T.Type) -> T? {
        pending.flatMap { try? JSONDecoder().decode(type, from: $0.payload) }
    }

    func resume() {
        pending = nil
        error = nil
        recoveryPresented = false
        Log.data.info("Resumed a device-local private draft after review")
    }

    func discard() {
        guard let key else { return }
        do {
            try store.remove(key)
            pending = nil; error = nil; recoveryPresented = false
        } catch {
            self.error = String(localized: "Your draft could not be discarded. Try again.")
            Log.data.error("Private draft discard failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func matchesSource(_ source: Data?) -> Bool {
        guard canSave else { return false }
        guard revision?.payload == source else {
            error = String(localized: "The saved version changed. Keep this draft and reopen the editor to review both versions.")
            return false
        }
        return true
    }

    func acceptSource(_ source: Data?) { revision?.payload = source }

    func checkpoint<T: Codable & Equatable>(_ value: T) {
        guard let key else { return }
        do { try store.remove(key); initial = try encode(value) }
        catch { self.error = String(localized: "Your draft could not be discarded. Try again.") }
    }

    func complete() {
        completed = true
        guard let key else { return }
        do { try store.remove(key) }
        catch { Log.data.error("Saved edit draft cleanup failed: \(error.localizedDescription, privacy: .public)") }
    }
}
