#if !os(tvOS) && !APPCLIP
import Foundation
import SwiftData
import OSLog

extension Notification.Name {
    static let calendarNextDidChange = Notification.Name("mapsake.calendarNext.didChange")
}

/// Source receipts use the existing private configuration model, so this feature requires no
/// new CloudKit schema. They contain only hashed identities and exact owned-mark snapshots.
/// They never contain event titles, locations, descriptions, calendar IDs or credentials.
@MainActor
enum CalendarNextStore {
    struct Receipt: Codable, Equatable {
        enum Outcome: String, Codable { case added, dismissed, detached }
        var outcome: Outcome
        var marks: [BackupService.MarkDTO]
    }
    static func prefix(profileID: UUID) -> String { "calendar-next:v1:\(profileID.uuidString):" }

    static func receipts(context: ModelContext, profileID: UUID) throws -> [String: Receipt] {
        let prefix = prefix(profileID: profileID)
        let descriptor = FetchDescriptor<SyncedConfigurationRecord>(predicate: #Predicate { $0.key.starts(with: prefix) })
        let records = try context.fetch(descriptor)
        var winners: [String: SyncedConfigurationRecord] = [:]
        for record in records {
            if let current = winners[record.key], current.updatedAt > record.updatedAt { continue }
            winners[record.key] = record
        }
        var result: [String: Receipt] = [:]
        for (key, record) in winners where !record.isTombstone {
            guard let data = record.payload else { continue }
            // A corrupt receipt must not turn into permission to recreate a removed place.
            result[String(key.dropFirst(prefix.count))] = try JSONDecoder().decode(Receipt.self, from: data)
        }
        return result
    }

    static func apply(_ selected: [(CalendarNextSuggestion, GazetteerPlace)], dismissing: [String] = [],
                      container: ModelContainer, profileID: UUID) throws -> Int {
        try Log.measure("calendarNext.apply") {
            try Task.checkCancellation()
            let context = ModelContext(container); context.autosaveEnabled = false
            let profiles = try context.fetch(FetchDescriptor<Profile>())
            guard let profile = profiles.first(where: { $0.id == profileID }) else { throw CalendarNextError.changed }
            let existing = try context.fetch(FetchDescriptor<PlaceMark>()).filter { $0.profile?.id == profileID || $0.profile == nil }
            let records = try receipts(context: context, profileID: profileID)
            var working = existing, changed = 0, written = Set<String>()
            @MainActor func record(_ id: String, _ receipt: Receipt) throws {
                guard written.insert(id).inserted else { return }
                context.insert(SyncedConfigurationRecord(key: prefix(profileID: profileID) + id,
                    payload: try JSONEncoder().encode(receipt)))
            }
            for id in dismissing { try record(id, Receipt(outcome: .dismissed, marks: [])) }
            for (suggestion, place) in selected where !written.contains(suggestion.id) {
                let event = suggestion.event
                guard event.end > .now, !event.cancelled, !event.declined else { throw CalendarNextError.changed }
                if let receipt = records[suggestion.id] {
                    guard receipt.outcome == .added else { continue }
                    // Removing a generated Next or completing it with real visit evidence is an
                    // enduring decision. User edits detach the entire source receipt from automation.
                    let owned = receipt.marks.compactMap { old in working.first { $0.id == old.id } }
                    if owned.count != receipt.marks.count {
                        try record(suggestion.id, Receipt(outcome: .dismissed, marks: [])); continue
                    }
                    guard zip(receipt.marks, owned).allSatisfy({ $0.0 == BackupService.MarkDTO($0.1) }),
                          !SavedTripStore.shared.trips.contains(where: { trip in owned.contains { trip.stopIDs.contains($0.id) } }) else {
                        try record(suggestion.id, Receipt(outcome: .detached, marks: [])); continue
                    }
                    // An ambiguity correction/location change needs a new explicit decision. Do
                    // not rewrite a different place merely because its event ID stayed the same.
                    guard owned.contains(where: { $0.kind == place.kind && $0.gazetteerID == place.rawID }) || owned.isEmpty else { continue }
                    var updated = false
                    for mark in owned where mark.startDate != suggestion.startDate || mark.endDate != suggestion.endDate {
                        mark.startDate = suggestion.startDate; mark.endDate = suggestion.endDate; mark.updatedAt = .now
                        changed += 1; updated = true
                    }
                    if updated { try record(suggestion.id, Receipt(outcome: .added, marks: owned.map(BackupService.MarkDTO.init))) }
                    if updated {
                        RemoteAIProvenance.record(before: receipt.marks, after: owned,
                            contribution: event.source == .google ? .google : .unknown, context: context)
                    }
                    continue
                }
                // Preserve existing Next, Visited and Lived records exactly. Repeat future visits
                // have independent dates; an undated manual Next already expresses this intention.
                var places = [place] + MarkController.resolvedAncestors(of: place)
                if place.kind == .airport {
                    if let region = place.regionCode.flatMap({ GazetteerService.shared.region(code: $0) }) { places.append(region) }
                    if let country = place.countryISO2.flatMap({ GazetteerService.shared.country(iso2: $0) }) { places.append(country) }
                }
                guard !places.contains(where: { RecordSettings.isBlacklisted($0.kind, $0.rawID) }) else { continue }
                var created: [PlaceMark] = [], seen = Set<String>()
                for value in places where seen.insert(value.id).inserted {
                    let alreadyPlanned = working.contains {
                        $0.status == .next && $0.kind == value.kind && $0.gazetteerID == value.rawID
                            && ($0.startDate == nil || ($0.startDate == suggestion.startDate && $0.endDate == suggestion.endDate))
                    }
                    if alreadyPlanned { continue }
                    let id = CalendarNextIdentity.uuid(prefix(profileID: profileID) + suggestion.id + value.id)
                    // Reject stale/duplicate restored identities instead of overwriting them.
                    guard !working.contains(where: { $0.id == id }) else { continue }
                    let mark = PlaceMark(id: id, status: .next, kind: value.kind, gazetteerID: value.rawID,
                        name: value.name, subtitle: value.subtitle, latitude: value.latitude, longitude: value.longitude,
                        countryISO2: value.countryISO2, regionCode: value.regionCode, continentCode: value.continentCode,
                        startDate: suggestion.startDate, endDate: suggestion.endDate, source: .calendar)
                    mark.profile = profile; context.insert(mark); created.append(mark); working.append(mark)
                    changed += 1
                }
                try record(suggestion.id, Receipt(outcome: .added, marks: created.map(BackupService.MarkDTO.init)))
                RemoteAIProvenance.record(before: [], after: created,
                    contribution: event.source == .google ? .google : .unknown, context: context)
            }
            try Task.checkCancellation()
            do { if context.hasChanges { try context.save() } }
            catch { context.rollback(); throw CalendarNextError.storage }
            if changed > 0 { NotificationCenter.default.post(name: .calendarNextDidChange, object: nil) }
            Log.feature("calendarNext.apply", "succeeded", count: changed)
            return changed
        }
    }
}
#endif
