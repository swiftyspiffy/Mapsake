//
//  PhotoImportBatch.swift
//  Mapsake
//
//  Records one bulk photo-import run so it can be reviewed and undone.
//

import Foundation
import SwiftData

@Model
final class PhotoImportBatch {
    var id: UUID = UUID()
    var importedAt: Date = Date.now
    var photoCount: Int = 0
    /// IDs of the PlaceMarks created by this batch (for undo).
    var createdMarkIDs: [UUID] = []
    var note: String?

    init(id: UUID = UUID(), importedAt: Date = .now, photoCount: Int = 0,
         createdMarkIDs: [UUID] = [], note: String? = nil) {
        self.id = id
        self.importedAt = importedAt
        self.photoCount = photoCount
        self.createdMarkIDs = createdMarkIDs
        self.note = note
    }
}
