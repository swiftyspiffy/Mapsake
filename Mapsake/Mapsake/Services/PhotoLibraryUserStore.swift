//
//  PhotoLibraryUserStore.swift
//  Mapsake
//
//  User-authored organization for indexed photos. This is deliberately separate from
//  PhotoMetadataStore: EXIF/location metadata is derived and can be rebuilt, while photo
//  organization and saved searches are irreplaceable user data eligible for backup and export.
//

import Foundation
import Observation
import OSLog
#if canImport(Photos)
import Photos
#endif

@MainActor
@Observable
final class PhotoLibraryUserStore {
    static let shared = PhotoLibraryUserStore()

    private(set) var value: PhotoLibraryBackup
    private(set) var revision = 0
    /// Changes only when per-photo/location search text changes. Saving or replaying a search must
    /// not rebuild smart collections for an 82k-photo library.
    private(set) var indexRevision = 0

    private struct FileEnvelope: Codable {
        var schemaVersion: Int
        var value: PhotoLibraryBackup
    }

    private static let schemaVersion = 2
    private static var fileURL: URL? {
        guard let dir = try? FileManager.default.url(for: .applicationSupportDirectory,
                                                     in: .userDomainMask,
                                                     appropriateFor: nil, create: true) else { return nil }
        return dir.appendingPathComponent("photo-library-user-data.json")
    }

    private init() {
        guard let url = Self.fileURL,
              let data = try? Data(contentsOf: url),
              let envelope = try? JSONDecoder().decode(FileEnvelope.self, from: data),
              envelope.schemaVersion <= Self.schemaVersion else {
            value = PhotoLibraryBackup()
            return
        }
        value = envelope.value
    }

    var backupSnapshot: PhotoLibraryBackup { value }
    var annotationCount: Int { value.photos.count }
    var favoriteCount: Int { value.photos.values.filter(Self.isFavorite).count }
    var noteCount: Int { value.photos.values.filter { !Self.trimmed($0.note).isEmpty }.count }
    var availableTags: [String] {
        Set(value.photos.values.flatMap(\.tags))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    func annotation(for assetID: String) -> PhotoUserAnnotation? { value.photos[assetID] }
    func note(for assetID: String) -> String? {
        let text = Self.trimmed(value.photos[assetID]?.note)
        return text.isEmpty ? nil : text
    }

    func setNote(_ note: String, for assetID: String) {
        let clean = note.trimmingCharacters(in: .whitespacesAndNewlines)
        var annotation = value.photos[assetID] ?? PhotoUserAnnotation()
        annotation.note = clean.isEmpty ? nil : clean
        fillCloudIdentifierIfNeeded(&annotation, assetID: assetID)
        annotation.updatedAt = .now
        setAnnotation(annotation, for: assetID)
    }

    func setOrganization(tags: [String], rating: Int, colorLabel: PhotoColorLabel?,
                         for assetID: String) {
        var annotation = value.photos[assetID] ?? PhotoUserAnnotation()
        annotation.tags = Self.normalizedTags(tags)
        annotation.rating = min(max(rating, 0), 5)
        annotation.colorLabel = colorLabel
        fillCloudIdentifierIfNeeded(&annotation, assetID: assetID)
        annotation.updatedAt = .now
        setAnnotation(annotation, for: assetID)
    }

    func saveSearch(name: String, query: String, filters: PhotoSearchFilters) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        value.savedSearches.insert(PhotoSavedSearch(name: clean, query: query, filters: filters), at: 0)
        persist()
        Log.atlas.info("Saved a private Photo Explorer search")
    }

    func deleteSavedSearch(id: UUID) {
        value.savedSearches.removeAll { $0.id == id }
        persist()
    }

    func recordSearch(query: String, filters: PhotoSearchFilters) {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty || filters.activeCount > 0 else { return }
        value.searchHistory.removeAll { $0.query.caseInsensitiveCompare(clean) == .orderedSame
            && $0.filters == filters }
        value.searchHistory.insert(PhotoSearchHistoryEntry(query: clean, filters: filters), at: 0)
        if value.searchHistory.count > 25 { value.searchHistory.removeLast(value.searchHistory.count - 25) }
        persist()
    }

    func clearSearchHistory() {
        value.searchHistory = []
        persist()
        Log.atlas.info("Cleared Photo Explorer search history")
    }

    func isFavorite(_ assetID: String, at location: PhotoLocationContext? = nil) -> Bool {
        guard let annotation = value.photos[assetID] else { return false }
        if let location { return annotation.favoriteLocations[location.key] != nil }
        return Self.isFavorite(annotation)
    }

    func favoriteLocationNames(for assetID: String) -> [String] {
        value.photos[assetID]?.favoriteLocations.values
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending } ?? []
    }

    /// With a location, toggle only that location's featured state. Without one (Photo Explorer),
    /// the star represents the photo globally: clearing it removes every favorite association.
    func toggleFavorite(_ assetID: String, at location: PhotoLocationContext? = nil) {
        var annotation = value.photos[assetID] ?? PhotoUserAnnotation()
        fillCloudIdentifierIfNeeded(&annotation, assetID: assetID)
        if let location {
            if annotation.favoriteLocations.removeValue(forKey: location.key) == nil {
                annotation.favoriteLocations[location.key] = location.name
            }
        } else if Self.isFavorite(annotation) {
            annotation.generalFavorite = false
            annotation.favoriteLocations = [:]
        } else {
            annotation.generalFavorite = true
        }
        annotation.updatedAt = .now
        setAnnotation(annotation, for: assetID)
    }

    func locationNote(for context: PhotoLocationContext) -> String? {
        let text = Self.trimmed(value.locationNotes[context.key])
        return text.isEmpty ? nil : text
    }

    func setLocationNote(_ note: String, for context: PhotoLocationContext) {
        let clean = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { value.locationNotes.removeValue(forKey: context.key) }
        else { value.locationNotes[context.key] = clean }
        persist(indexChanged: true)
    }

    func merge(_ backup: PhotoLibraryBackup) {
        var restoredPhotos = backup.photos
        #if canImport(Photos)
        let cloudPairs = restoredPhotos.compactMap { assetID, annotation -> (PHCloudIdentifier, String)? in
            guard !PhotoMetadataStore.isImmich(assetID), let cloud = annotation.cloudIdentifier else { return nil }
            return (PHCloudIdentifier(stringValue: cloud), assetID)
        }
        if !cloudPairs.isEmpty {
            let mapping = PhotoIdentifierMapping.localIdentifiers(for: cloudPairs.map(\.0))
            for (cloud, oldAssetID) in cloudPairs {
                guard case .success(let localAssetID)? = mapping[cloud], localAssetID != oldAssetID,
                      let annotation = restoredPhotos.removeValue(forKey: oldAssetID) else { continue }
                restoredPhotos[localAssetID] = annotation
            }
        }
        #endif
        var portableBackup = backup
        portableBackup.photos = restoredPhotos
        value = Self.mergingBackup(portableBackup, into: value)
        persist(indexChanged: true)
    }

    /// Additive backup merge for irreplaceable photo organization. A restore can fill empty local
    /// fields and add tags/favorites, but it never replaces an existing note, rating, label, place
    /// note, or saved search with a different value.
    static func mergingBackup(_ backup: PhotoLibraryBackup,
                              into current: PhotoLibraryBackup) -> PhotoLibraryBackup {
        var merged = current
        for (assetID, restored) in backup.photos {
            guard var local = merged.photos[assetID] else {
                merged.photos[assetID] = restored
                continue
            }
            if local.note?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                local.note = restored.note
            }
            local.generalFavorite = local.generalFavorite || restored.generalFavorite
            local.tags = (local.tags + restored.tags).reduce(into: []) { tags, tag in
                if !tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
                    tags.append(tag)
                }
            }
            if local.rating == 0 { local.rating = restored.rating }
            if local.colorLabel == nil { local.colorLabel = restored.colorLabel }
            local.favoriteLocations.merge(restored.favoriteLocations) { current, _ in current }
            if local.cloudIdentifier == nil { local.cloudIdentifier = restored.cloudIdentifier }
            local.updatedAt = max(local.updatedAt, restored.updatedAt)
            merged.photos[assetID] = local
        }
        merged.locationNotes.merge(backup.locationNotes) { current, _ in current }

        var knownSearchContent = Set(merged.savedSearches.map(PhotoSavedSearchContent.init))
        var claimedSearchIDs = Set(merged.savedSearches.map(\.id))
        for var restored in backup.savedSearches {
            let content = PhotoSavedSearchContent(restored)
            guard !knownSearchContent.contains(content) else { continue }
            if claimedSearchIDs.contains(restored.id) { restored.id = UUID() }
            merged.savedSearches.append(restored)
            claimedSearchIDs.insert(restored.id)
            knownSearchContent.insert(content)
        }
        merged.savedSearches.sort { $0.createdAt > $1.createdAt }
        merged.searchHistory = (merged.searchHistory + backup.searchHistory)
            .sorted { $0.searchedAt > $1.searchedAt }
            .reduce(into: []) { merged, entry in
                guard !merged.contains(where: {
                    $0.query.caseInsensitiveCompare(entry.query) == .orderedSame
                        && $0.filters == entry.filters
                }) else { return }
                merged.append(entry)
            }
        if merged.searchHistory.count > 25 {
            merged.searchHistory.removeLast(merged.searchHistory.count - 25)
        }
        return merged
    }

    private struct PhotoSavedSearchContent: Hashable {
        var name: String
        var query: String
        var filters: String
        var createdAt: Date

        init(_ search: PhotoSavedSearch) {
            name = search.name
            query = search.query
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            filters = (try? String(decoding: encoder.encode(search.filters), as: UTF8.self)) ?? ""
            createdAt = search.createdAt
        }
    }

    /// Apply item-level CloudKit configuration. Asset images and derived metadata remain local;
    /// only annotations, place notes, and search configuration arrive here.
    func applySynced(
        annotations: [String: PhotoUserAnnotation],
        deletedAnnotationPortableIDs: [String: Date],
        locationNotes: [String: String],
        deletedLocationNoteKeys: Set<String>,
        savedSearches: [PhotoSavedSearch],
        deletedSavedSearchIDs: Set<UUID>,
        searchHistory: [PhotoSearchHistoryEntry],
        deletedSearchHistoryIDs: Set<UUID>
    ) {
        let previous = value
        value.photos = value.photos.filter { assetID, annotation in
            let portable: String
            if assetID.contains(":"), !assetID.hasPrefix("photos:") { portable = assetID }
            else if let cloud = annotation.cloudIdentifier { portable = "photos:\(cloud)" }
            else { return true }
            guard let deletedAt = deletedAnnotationPortableIDs[portable] else { return true }
            return annotation.updatedAt > deletedAt
        }
        value.photos.merge(annotations) { current, synced in
            synced.updatedAt >= current.updatedAt ? synced : current
        }
        for key in deletedLocationNoteKeys { value.locationNotes[key] = nil }
        value.locationNotes.merge(locationNotes) { _, synced in synced }

        value.savedSearches.removeAll { deletedSavedSearchIDs.contains($0.id) }
        for item in savedSearches {
            if let index = value.savedSearches.firstIndex(where: { $0.id == item.id }) {
                value.savedSearches[index] = item
            } else {
                value.savedSearches.append(item)
            }
        }
        value.savedSearches.sort { $0.createdAt > $1.createdAt }

        value.searchHistory.removeAll { deletedSearchHistoryIDs.contains($0.id) }
        for item in searchHistory {
            if let index = value.searchHistory.firstIndex(where: { $0.id == item.id }) {
                value.searchHistory[index] = item
            } else {
                value.searchHistory.append(item)
            }
        }
        value.searchHistory.sort { $0.searchedAt > $1.searchedAt }
        if value.searchHistory.count > 25 { value.searchHistory.removeLast(value.searchHistory.count - 25) }
        // CloudKit may deliver unrelated/repeated imports. Do not rewrite identical user data
        // or invalidate the derived photo index unless the merged organization actually changed.
        guard value != previous else { return }
        persist(indexChanged: true)
    }

    func reset() {
        value = PhotoLibraryBackup()
        revision &+= 1
        indexRevision &+= 1
        if let url = Self.fileURL { try? FileManager.default.removeItem(at: url) }
        ConfigurationSyncSignal.changed()
        Log.data.info("Cleared photo favorites, notes, organization, and searches")
    }

    private func setAnnotation(_ annotation: PhotoUserAnnotation, for assetID: String) {
        if Self.trimmed(annotation.note).isEmpty && !Self.isFavorite(annotation)
            && annotation.tags.isEmpty && annotation.rating == 0 && annotation.colorLabel == nil {
            value.photos.removeValue(forKey: assetID)
        } else {
            value.photos[assetID] = annotation
        }
        persist(indexChanged: true)
    }

    private func fillCloudIdentifierIfNeeded(_ annotation: inout PhotoUserAnnotation, assetID: String) {
        guard annotation.cloudIdentifier == nil, !PhotoMetadataStore.isImmich(assetID) else { return }
        #if canImport(Photos)
        let mapping = PhotoIdentifierMapping.cloudIdentifiers(for: [assetID])
        if case .success(let cloud)? = mapping[assetID] { annotation.cloudIdentifier = cloud.stringValue }
        #endif
    }

    private func persist(indexChanged: Bool = false) {
        revision &+= 1
        if indexChanged { indexRevision &+= 1 }
        guard let url = Self.fileURL,
              let data = try? JSONEncoder().encode(FileEnvelope(
                schemaVersion: Self.schemaVersion, value: value)) else { return }
        do {
            try data.write(to: url, options: .atomic)
            // Intentionally do not call StoragePolicy.excludeFromBackup: this is user-authored data.
            ConfigurationSyncSignal.changed()
        } catch {
            Log.data.error("Could not save photo favorites and notes: \(error.localizedDescription, privacy: .public)")
        }
    }

    nonisolated private static func isFavorite(_ annotation: PhotoUserAnnotation) -> Bool {
        annotation.generalFavorite || !annotation.favoriteLocations.isEmpty
    }

    nonisolated private static func trimmed(_ text: String?) -> String {
        text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    nonisolated private static func normalizedTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags.compactMap { raw in
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return nil }
            let folded = clean.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            guard seen.insert(folded).inserted else { return nil }
            return clean
        }.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}
