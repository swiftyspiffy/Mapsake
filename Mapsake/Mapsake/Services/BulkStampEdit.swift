import Foundation
import SwiftData
import OSLog

/// Only editable metadata and its revision. Source photos, crop, notes and OCR are never rewritten.
struct StampMetadataRevision: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var updatedAt: Date
    var countryISO2: String
    var bookID: UUID?
    var entryDate: Date?
    var gazetteerID: String?
    var placeMarkID: UUID?
    var pointOfEntryName: String?
    var pointOfEntryGazetteerID: String?
    init(_ stamp: PassportStamp) {
        id = stamp.id; updatedAt = stamp.updatedAt; countryISO2 = stamp.countryISO2
        bookID = stamp.bookID; entryDate = stamp.entryDate; gazetteerID = stamp.gazetteerID
        placeMarkID = stamp.placeMarkID; pointOfEntryName = stamp.pointOfEntryName
        pointOfEntryGazetteerID = stamp.pointOfEntryGazetteerID
    }
    func apply(to stamp: PassportStamp) {
        stamp.countryISO2 = countryISO2; stamp.bookID = bookID; stamp.entryDate = entryDate
        stamp.gazetteerID = gazetteerID; stamp.placeMarkID = placeMarkID
        stamp.pointOfEntryName = pointOfEntryName; stamp.pointOfEntryGazetteerID = pointOfEntryGazetteerID
        stamp.updatedAt = max(.now, stamp.updatedAt.addingTimeInterval(0.001))
    }
}
struct StampBulkUndo: Codable, Equatable, Sendable {
    let before: [StampMetadataRevision]
    let after: [StampMetadataRevision]
}

@MainActor enum BulkStampEdit {
    struct Changes: Equatable {
        var countryISO2: String?
        var replacesBook = false
        var bookID: UUID?
        var replacesDate = false
        var entryDate: Date?
    }
    struct BookRevision: Equatable {
        let id: UUID
        let name: String
        let updatedAt: Date
        init(_ book: PassportBook) { id = book.id; name = book.name; updatedAt = book.updatedAt }
    }
    struct Plan: Identifiable {
        let id = UUID()
        let before: [StampMetadataRevision]
        let after: [StampMetadataRevision]
        let targetBook: BookRevision?
        var changedCount: Int { zip(before, after).filter { pair in pair.0 != pair.1 }.count }
    }
    enum Failure: LocalizedError {
        case selection, noChanges, changed, country, book, date
        var errorDescription: String? {
            switch self {
            case .selection: String(localized: "Select between 1 and 1,000 stamps.")
            case .noChanges: String(localized: "Choose a change before reviewing.")
            case .changed: String(localized: "The selected stamps or passport book changed after review. Nothing was changed. Review the edit again.")
            case .country: String(localized: "Choose a country from the country list.")
            case .book: String(localized: "The passport book is unavailable. Choose another book or keep the current assignment.")
            case .date: String(localized: "Choose a valid stamp date.")
            }
        }
    }
    static func plan(ids: Set<UUID>, stamps: [PassportStamp], books: [PassportBook], changes: Changes) throws -> Plan {
        try Log.measure("stamps.bulkPlan") {
            guard (1...1000).contains(ids.count) else { throw Failure.selection }
            let selected = stamps.filter { ids.contains($0.id) }.sorted { $0.id.uuidString < $1.id.uuidString }
            guard selected.count == ids.count, Set(selected.map(\.id)).count == selected.count else { throw Failure.changed }
            let country = changes.countryISO2?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if let country, GazetteerService.shared.country(iso2: country) == nil { throw Failure.country }
            if let date = changes.entryDate, !date.timeIntervalSince1970.isFinite { throw Failure.date }
            let targetBook: BookRevision?
            if changes.replacesBook, let id = changes.bookID {
                let matching = books.filter { $0.id == id }
                guard matching.count == 1 else { throw Failure.book }
                targetBook = BookRevision(matching[0])
            } else { targetBook = nil }
            let before = selected.map(StampMetadataRevision.init)
            let after = before.map { old in
                var value = old
                if let country, country != old.countryISO2.uppercased() {
                    value.countryISO2 = country
                    value.gazetteerID = nil; value.placeMarkID = nil
                    value.pointOfEntryName = nil; value.pointOfEntryGazetteerID = nil
                }
                if changes.replacesBook { value.bookID = changes.bookID }
                if changes.replacesDate { value.entryDate = changes.entryDate }
                return value
            }
            let plan = Plan(before: before, after: after, targetBook: targetBook)
            guard plan.changedCount > 0 else { throw Failure.noChanges }
            return plan
        }
    }
    static func commit(_ plan: Plan, container: ModelContainer) throws {
        let undo = try write(expected: plan.before, replacement: plan.after, targetBook: plan.targetBook, container: container)
        TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(id: UUID(), date: .now,
            title: String(localized: "Edit stamp metadata"), before: [], after: [], tripsBefore: [], tripsAfter: [], stamps: undo))
    }
    static func undo(_ change: StampBulkUndo, container: ModelContainer) throws {
        _ = try write(expected: change.after, replacement: change.before, targetBook: nil, container: container)
    }
    private static func write(expected: [StampMetadataRevision], replacement: [StampMetadataRevision],
                              targetBook: BookRevision?, container: ModelContainer) throws -> StampBulkUndo {
        let context = ModelContext(container); context.autosaveEnabled = false
        let ids = Set(expected.map(\.id))
        guard !ids.isEmpty, ids.count == expected.count, replacement.map(\.id) == expected.map(\.id) else { throw Failure.changed }
        let current = try context.fetch(FetchDescriptor<PassportStamp>()).filter { ids.contains($0.id) }
        guard current.count == expected.count, Set(current.map(\.id)).count == current.count else { throw Failure.changed }
        let byID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        guard expected.allSatisfy({ byID[$0.id].map(StampMetadataRevision.init) == $0 }) else { throw Failure.changed }
        let books = try context.fetch(FetchDescriptor<PassportBook>())
        if let targetBook {
            guard books.filter({ $0.id == targetBook.id }).map(BookRevision.init) == [targetBook] else { throw Failure.changed }
        }
        for (old, value) in zip(expected, replacement) where old.bookID != value.bookID {
            if let id = value.bookID, books.filter({ $0.id == id }).count != 1 { throw Failure.book }
        }
        var before: [StampMetadataRevision] = [], after: [StampMetadataRevision] = []
        for (old, value) in zip(expected, replacement) where old != value {
            guard let stamp = byID[value.id] else { throw Failure.changed }
            before.append(old); value.apply(to: stamp); after.append(StampMetadataRevision(stamp))
        }
        try context.save()
        UserDefaults.standard.removeObject(forKey: "export.lastSignature")
        NotificationCenter.default.post(name: .stampDidChange, object: nil)
        Log.stamps.info("Saved reviewed stamp metadata changes: \(after.count, privacy: .public)")
        return StampBulkUndo(before: before, after: after)
    }
}
