//
//  ICloudSyncRepair.swift
//  Mapsake
//
//  One-time repair for manual places that survived locally after an older device deleted their
//  CloudKit records. Those rows are no longer dirty, so a healthy export does not re-send them.
//

import Foundation
import OSLog
import SwiftData

@MainActor
enum ICloudSyncRepair {
    static let manualPlaceReannounceKey = "sync.reannounceManualPlaces.2026-07"

    /// Make every existing manual place participate in one fresh CloudKit export. Moving the stored
    /// timestamp by one millisecond preserves the user's relative "recent" ordering while creating
    /// a real SwiftData transaction for records that CloudKit otherwise considers already exported.
    @discardableResult
    static func reannounceManualPlacesIfNeeded(
        in context: ModelContext,
        defaults: UserDefaults = .standard
    ) -> Int {
        guard DataSyncStatus.shared.modelStoreMode == .cloud,
              !defaults.bool(forKey: manualPlaceReannounceKey) else { return 0 }

        do {
            let all = try context.fetch(FetchDescriptor<PlaceMark>())
            let count = reannounceManualPlaces(in: all)
            if count > 0 { try context.save() }
            defaults.set(true, forKey: manualPlaceReannounceKey)
            Log.sync.info("Re-announced \(count, privacy: .public) manual place(s) for iCloud repair")
            return count
        } catch {
            Log.sync.error("Could not re-announce manual places: \(error.localizedDescription, privacy: .public)")
            return 0
        }
    }

    /// Kept separate from the one-time gate so the mutation can be verified with an in-memory store.
    @discardableResult
    static func reannounceManualPlaces(in marks: [PlaceMark]) -> Int {
        let manual = marks.filter { $0.source == .manual }
        for mark in manual {
            mark.updatedAt = mark.updatedAt.addingTimeInterval(0.001)
        }
        return manual.count
    }

    /// Requeue only the durable local additions that an explicit CloudKit inventory proved are
    /// missing. A user can import or add places after the one-time legacy repair has run, so Check
    /// Again needs this targeted path as well. No dates, notes, status, source, presence days, or
    /// identifiers change. The one-millisecond timestamp nudge is the smallest SwiftData
    /// transaction that asks CloudKit to export an otherwise clean row again.
    @discardableResult
    static func reannounceMissingAddedPlaces(
        in marks: [PlaceMark], missingIDs: Set<UUID>
    ) -> Int {
        guard !missingIDs.isEmpty else { return 0 }
        var count = 0
        for mark in marks where missingIDs.contains(mark.id)
            && (mark.source == .manual || mark.source == .imported) {
            mark.updatedAt = mark.updatedAt.addingTimeInterval(0.001)
            count += 1
        }
        return count
    }
}
