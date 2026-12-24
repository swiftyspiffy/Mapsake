//
//  SyncedConfigurationRecord.swift
//  Mapsake
//
//  Small CloudKit-backed records for user-authored configuration. Values are JSON payloads keyed
//  by a stable logical name. Source photos, caches, thumbnails, and other files never live here.
//

import Foundation
import SwiftData

@Model
final class SyncedConfigurationRecord {
    var id: UUID = UUID()
    var key: String = ""
    var payload: Data?
    var updatedAt: Date = Date.now
    // Retained for the existing CloudKit schema and older clients. SwiftData also uses
    // PersistentModel.isDeleted and may reset this name on insert/save. Logical deletion
    // therefore uses the existing nil-payload tombstone representation below.
    var isDeleted: Bool = false
    /// Initial migrations can happen independently on several existing devices. Keeping that fact
    /// lets reconciliation prefer an established non-default preference over a newly seeded default.
    var isInitialSeed: Bool = false
    var isDefaultValue: Bool = false

    /// Active configuration always has encoded payload data, including JSON null where
    /// appropriate. Deletion records have always used nil payloads, so this also recovers
    /// older tombstones whose legacy flag was cleared, without a schema migration.
    var isTombstone: Bool { isDeleted || payload == nil }

    init(id: UUID = UUID(), key: String, payload: Data?, updatedAt: Date = .now,
         isDeleted: Bool = false, isInitialSeed: Bool = false, isDefaultValue: Bool = false) {
        self.id = id
        self.key = key
        self.payload = isDeleted ? nil : payload
        self.updatedAt = updatedAt
        self.isDeleted = isDeleted
        self.isInitialSeed = isInitialSeed
        self.isDefaultValue = isDefaultValue
    }
}
