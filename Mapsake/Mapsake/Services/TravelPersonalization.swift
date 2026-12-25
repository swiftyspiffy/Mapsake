import Foundation
import SwiftData
import OSLog

/// A missing record is a real revision, distinct from an editor that has not loaded yet.
struct PersonalizationRevision: Codable, Equatable, Sendable {
    var id: UUID?
    var updatedAt: Date?
    var payload: Data?
    var isTombstone: Bool

    init(_ record: SyncedConfigurationRecord?) {
        id = record?.id
        updatedAt = record?.updatedAt
        payload = record?.payload
        isTombstone = record?.isTombstone ?? true
    }
}

struct PersonalizationUndo: Codable, Equatable, Sendable {
    var key: String
    var before: Data?
    var after: PersonalizationRevision
}

struct TravelGoal: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var title: String
    var kind: String
    var target: Int
    var startDate: Date
    var endDate: Date
    var baseline: Set<String>
    var archivedAt: Date? = nil

    func state(progress: Int, now: Date = .now) -> TravelGoalState {
        if archivedAt != nil { return .archived }
        if progress >= max(1, target) { return .completed }
        return endDate < now ? .expired : .active
    }

    func repeated(marks: [PlaceMark], now: Date = .now, calendar: Calendar = .current) throws -> Self {
        guard let type = PlaceKind(rawValue: kind), [.country, .region, .city, .airport].contains(type),
              endDate > startDate, target > 0 else { throw TravelGoalRepeatError.invalidGoal }
        let duration = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: startDate, to: endDate)
        guard let end = calendar.date(byAdding: duration, to: now), end > now else { throw TravelGoalRepeatError.invalidGoal }
        var result = self
        result.id = UUID(); result.startDate = now; result.endDate = end; result.archivedAt = nil
        result.baseline = Self.identities(marks, kind: type)
        return result
    }

    static func identities(_ marks: [PlaceMark], kind: PlaceKind) -> Set<String> {
        Set(marks.filter { $0.kind == kind && $0.status != .next }.compactMap {
            $0.gazetteerID.map { $0.uppercased() }
        })
    }

    func progress(_ marks: [PlaceMark]) -> Int {
        Log.measure("goals.progress") { progressValue(marks) }
    }

    private func progressValue(_ marks: [PlaceMark]) -> Int {
        contributingIdentities(marks).count
    }

    func contributingIdentities(_ marks: [PlaceMark], now: Date = .now) -> Set<String> {
        guard let type = PlaceKind(rawValue: kind) else { return [] }
        let dated = marks.filter {
            let date = $0.startDate ?? $0.createdAt
            return date >= startDate && date <= endDate && date <= now
        }
        return Self.identities(dated, kind: type).subtracting(baseline)
    }
}

enum TravelGoalState: String, Codable, Sendable {
    case active, completed, expired, archived
    var title: String {
        switch self {
        case .active: String(localized: "Active")
        case .completed: String(localized: "Completed")
        case .expired: String(localized: "Expired")
        case .archived: String(localized: "Archived")
        }
    }
}

enum TravelGoalRepeatError: LocalizedError {
    case invalidGoal
    var errorDescription: String? { String(localized: "This goal has an unsupported place type or date range. Review its settings before repeating it.") }
}

enum PassportSectionID: String, Codable, CaseIterable, Identifiable, Sendable {
    case map, goals, ratings, maplight, dna, constellations, bodyClock, dataMap, stats, rarity
    case stamps, landmarks, continents, timeSpent, achievements, rewind
    var id: String { rawValue }
    var title: String {
        switch self {
        case .map: String(localized: "Map")
        case .goals: String(localized: "Goals")
        case .ratings: String(localized: "Ratings")
        case .maplight: String(localized: "Maplight")
        case .dna: String(localized: "Travel DNA")
        case .constellations: String(localized: "Constellations")
        case .bodyClock: String(localized: "Body Clock")
        case .dataMap: String(localized: "Data maps")
        case .stats: String(localized: "By the Numbers")
        case .rarity: String(localized: "Rarity")
        case .stamps: String(localized: "Stamps")
        case .landmarks: String(localized: "Landmarks")
        case .continents: String(localized: "Continents")
        case .timeSpent: String(localized: "Time Spent")
        case .achievements: String(localized: "Achievements")
        case .rewind: String(localized: "Rewind")
        }
    }
}

struct PassportLayout: Codable, Equatable, Sendable {
    static let key = TravelPersonalization.prefix + "passportLayout"
    var version = 1
    var order = PassportSectionID.allCases.map(\.rawValue)
    var hidden: Set<String> = []
    var pinned: Set<String> = []
    init() {}
    private enum CodingKeys: String, CodingKey { case version, order, hidden, pinned }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decodeIfPresent(Int.self, forKey: .version) ?? 1
        order = try values.decodeIfPresent([String].self, forKey: .order) ?? PassportSectionID.allCases.map(\.rawValue)
        hidden = try values.decodeIfPresent(Set<String>.self, forKey: .hidden) ?? []
        pinned = try values.decodeIfPresent(Set<String>.self, forKey: .pinned) ?? []
    }
    var arranged: [PassportSectionID] {
        var seen = Set<PassportSectionID>()
        let known = (order.compactMap(PassportSectionID.init(rawValue:)) + PassportSectionID.allCases)
            .filter { seen.insert($0).inserted }
        return known.filter { pinned.contains($0.rawValue) } + known.filter { !pinned.contains($0.rawValue) }
    }
    var visible: [PassportSectionID] { arranged.filter { !hidden.contains($0.rawValue) } }
    mutating func reorder(_ sections: [PassportSectionID]) {
        let known = Set(PassportSectionID.allCases.map(\.rawValue))
        order = sections.map(\.rawValue) + order.filter { !known.contains($0) }
    }
    mutating func restoreDefaults() {
        let known = Set(PassportSectionID.allCases.map(\.rawValue))
        order = PassportSectionID.allCases.map(\.rawValue) + order.filter { !known.contains($0) }
        hidden.subtract(known); pinned.subtract(known)
    }
}

struct PlaceRating: Codable, Equatable, Sendable {
    var scores: [String: Int] = [:]
    var note = ""
    var versionedScores: [String: Int]? = nil
    var placeName: String? = nil

    func score(for criterion: RatingCriterion) -> Int? {
        let value = criterion.scoreKey == criterion.id ? scores[criterion.id] : versionedScores?[criterion.scoreKey]
        return value.flatMap { (1...criterion.scale).contains($0) ? $0 : nil }
    }
    mutating func setScore(_ value: Int?, for criterion: RatingCriterion) {
        if criterion.scoreKey == criterion.id { scores[criterion.id] = value }
        else {
            if versionedScores == nil { versionedScores = [:] }
            versionedScores?[criterion.scoreKey] = value
        }
    }
    func normalizedScore(criteria: [RatingCriterion]) -> Double? {
        let values = criteria.compactMap { c in score(for: c).map { Double($0) / Double(c.scale) } }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
    var average: Double? {
        let values = scores.values.filter { (1...5).contains($0) }
        return values.isEmpty ? nil : Double(values.reduce(0, +)) / Double(values.count)
    }
}

/// Uses the established private SwiftData configuration schema. These records never enter friend,
/// public-map, widget or MCP projections. All saves use an isolated context and an explicit action.
enum TravelPersonalization {
    static let prefix = "personal."
    static func goalKey(_ id: UUID) -> String { prefix + "goal." + id.uuidString }
    static func ratingKey(kind: PlaceKind, id: String) -> String {
        prefix + "rating." + kind.rawValue + "." + id.uppercased()
    }

    static func winners(_ records: [SyncedConfigurationRecord]) -> [String: SyncedConfigurationRecord] {
        var result: [String: SyncedConfigurationRecord] = [:]
        for record in records where record.key.hasPrefix(prefix) {
            if let old = result[record.key], old.updatedAt > record.updatedAt ||
                (old.updatedAt == record.updatedAt && old.id.uuidString > record.id.uuidString) { continue }
            result[record.key] = record
        }
        return result
    }

    static func decode<T: Decodable>(_ type: T.Type, record: SyncedConfigurationRecord?) -> T? {
        guard let record, !record.isTombstone, let data = record.payload else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func save<T: Encodable>(
        _ value: T, key: String, container: ModelContainer,
        expected: PersonalizationRevision? = nil, historyTitle: String? = nil
    ) throws {
        try write(try JSONEncoder().encode(value), key: key, container: container,
                  expected: expected, historyTitle: historyTitle)
    }

    static func write(
        _ payload: Data?, key: String, container: ModelContainer,
        expected: PersonalizationRevision? = nil, recordHistory: Bool = true, historyTitle: String? = nil,
        beforeSave: ((ModelContext) throws -> Void)? = nil
    ) throws {
        let context = ModelContext(container)
        let records = try context.fetch(FetchDescriptor<SyncedConfigurationRecord>(predicate: #Predicate { $0.key == key }))
        let previous = winners(records)[key]
        let revision = PersonalizationRevision(previous)
        guard expected == nil || expected == revision else {
            Log.data.notice("Private edit refused because its source changed")
            throw PersonalizationError.changedSinceEditing
        }
        let record = previous ?? SyncedConfigurationRecord(key: key, payload: payload)
        let before = previous?.isTombstone == false ? previous?.payload : nil
        if record.modelContext == nil { context.insert(record) }
        record.payload = payload
        record.isDeleted = false
        record.updatedAt = max(.now, (previous?.updatedAt ?? .distantPast).addingTimeInterval(0.001))
        try beforeSave?(context)
        try context.save()
        #if !os(tvOS)
        if recordHistory, before != payload {
            let title: String
            if let historyTitle { title = historyTitle }
            else if key == RatingPreferences.key { title = String(localized: "Change rating criteria") }
            else if key.hasPrefix(prefix + "goal.") {
                title = payload == nil ? String(localized: "Delete goal") : String(localized: "Save goal")
            } else if key.hasPrefix(prefix + "rating.") { title = String(localized: "Save rating") }
            else { title = String(localized: "Change Passport layout") }
            TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
                id: UUID(), date: .now, title: title, before: [], after: [], tripsBefore: [], tripsAfter: [],
                personalization: PersonalizationUndo(key: key, before: before, after: PersonalizationRevision(record))))
        }
        #endif
        UserDefaults.standard.removeObject(forKey: "export.lastSignature")
        Log.data.info("Saved private travel personalization")
    }
}

enum PersonalizationError: LocalizedError {
    case changedSinceEditing
    var errorDescription: String? {
        String(localized: "This saved item changed while you were editing. Your draft is kept. Reopen the editor to compare the saved version and your draft.")
    }
}
