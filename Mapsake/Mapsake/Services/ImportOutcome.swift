import Foundation
import OSLog
import Observation

struct ImportOutcome: Codable, Identifiable, Equatable {
    var id = UUID()
    var date = Date.now
    var source: String
    var added: Int
    var updated: Int
    var unchanged: Int?
    var skippedSourceItems: Int?
    var needsAttention: Int?
    var addedIDs: [UUID]
    var updatedIDs: [UUID]
    var completedPlans = 0

    static func reviewed(source: String, before: [BackupService.MarkDTO], after: [BackupService.MarkDTO],
                         skipped: Int?, attention: Int?) -> Self {
        Log.measure("import.outcome") {
            // Group first: malformed historical duplicate IDs must never trap a completion view.
            let old = Dictionary(grouping: before, by: \.id)
            let new = Dictionary(grouping: after, by: \.id)
            let added = Set(new.keys).subtracting(old.keys)
            var updated = Set<UUID>(), unchanged = 0
            for id in Set(old.keys).intersection(new.keys) {
                guard let a = old[id], let b = new[id], a.count == 1, b.count == 1 else { continue }
                if a[0].isStorageEquivalent(to: b[0]) { unchanged += 1 } else { updated.insert(id) }
            }
            return Self(source: source, added: added.count, updated: updated.count, unchanged: unchanged,
                skippedSourceItems: skipped, needsAttention: attention,
                addedIDs: added.sorted { $0.uuidString < $1.uuidString },
                updatedIDs: updated.sorted { $0.uuidString < $1.uuidString },
                completedPlans: before.filter { $0.status == TravelStatus.next.rawValue && new[$0.id] == nil }.count)
        }
    }
}

@MainActor @Observable
final class ImportOutcomeStore {
    nonisolated deinit {}
    static let shared = ImportOutcomeStore()
    private(set) var outcomes: [ImportOutcome] = []
    private let file: URL
    init(file: URL? = nil) {
        self.file = file ?? URL.applicationSupportDirectory.appendingPathComponent("Mapsake/import-outcomes.json")
        if let data = try? Data(contentsOf: self.file), let values = try? JSONDecoder().decode([ImportOutcome].self, from: data) {
            outcomes = Array(values.prefix(10))
        }
    }
    func record(_ value: ImportOutcome) {
        var value = value
        // Keep exact counts for large imports while bounding this local convenience history.
        value.addedIDs = Array(value.addedIDs.prefix(5000))
        value.updatedIDs = Array(value.updatedIDs.prefix(5000))
        let candidate = Array(([value] + outcomes.filter { $0.id != value.id }).prefix(10))
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(candidate).write(to: file, options: .atomic)
            StoragePolicy.excludeFromBackup(file)
            outcomes = candidate
            Log.imports.info("Recorded committed import outcome: added=\(value.added), updated=\(value.updated)")
        } catch { Log.imports.error("Could not retain import outcome: \(error.localizedDescription, privacy: .public)") }
    }
    func reset() {
        do {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            outcomes = []
        } catch { Log.imports.error("Could not clear import outcomes: \(error.localizedDescription, privacy: .public)") }
    }
}
