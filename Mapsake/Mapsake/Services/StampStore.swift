//
//  StampStore.swift
//  Mapsake
//
//  CRUD for passport stamps + books, a small on-disk thumbnail cache, and the reconcile pass that
//  enforces the "delete the source photo and the stamp goes away here too" contract. We never store
//  image bytes in the model (those would sync to CloudKit); the stamp only references an asset in the
//  user's own library (Photos / Immich / Drive). The thumbnail cache is a regenerable display cache
//  (tied to the stamp's lifecycle), NOT a durability fallback.
//

import Foundation
import SwiftData
import OSLog
#if canImport(UIKit)
import UIKit
#endif
#if canImport(Photos)
import Photos
#endif

extension Notification.Name {
    /// Posted (object = the stamp's `id` UUID) when a stamp's image or data changed, so any preview on
    /// screen (country story, gallery) refreshes live instead of after a close/reopen.
    static let stampDidChange = Notification.Name("mapsake.stampDidChange")
}

// MARK: - Thumbnail cache (regenerable, on-disk, not synced)

/// A tiny per-stamp JPEG thumbnail on disk (Application Support/stamp-thumbs/<id>.jpg), for fast and
/// offline rendering of the wall + story sections. Regenerable from the source image; deleted with the
/// stamp. `nonisolated`: file-based and read from background tasks, like PhotoMetadataStore.
nonisolated enum StampThumbnailCache {
    static let maxDimension: CGFloat = 256

    nonisolated private static var directory: URL? {
        guard let base = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: true) else { return nil }
        let dir = base.appendingPathComponent("stamp-thumbs", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        StoragePolicy.excludeFromBackup(dir)
        return dir
    }

    nonisolated static func url(for id: UUID) -> URL? {
        directory?.appendingPathComponent("\(id.uuidString).jpg")
    }

    #if canImport(UIKit)
    /// Downscale + JPEG-encode an image and cache it for this stamp. Cheap (~20KB).
    static func write(_ image: UIImage, for id: UUID) {
        guard let url = url(for: id) else { return }
        let maxSide = max(image.size.width, image.size.height)
        let scale = maxSide > maxDimension ? maxDimension / maxSide : 1
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let data = resized.jpegData(compressionQuality: 0.8) else { return }
        try? data.write(to: url, options: .atomic)
        StoragePolicy.excludeFromBackup(url)
        Log.stamps.debug("Cached stamp thumbnail (\(data.count / 1024) KB)")
    }

    static func image(for id: UUID) -> UIImage? {
        guard let url = url(for: id), let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }
    #endif

    static func remove(_ id: UUID) {
        guard let url = url(for: id) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Clear the whole thumbnail cache directory (factory reset / delete-all).
    static func removeAll() {
        guard let dir = directory else { return }
        try? FileManager.default.removeItem(at: dir)
    }
}

// MARK: - On-device edit store (full-res, NOT synced)

/// A full-resolution local copy of an edited stamp image, for the "show the edit on this device only"
/// option (the original photo is left untouched and the stamp keeps referencing it; this overlay is
/// preferred by the loader). Local-only by design, so it does NOT carry to other devices. Cleared with
/// the stamp. Lives beside the thumbnail cache under Application Support.
nonisolated enum StampEditStore {
    nonisolated private static var directory: URL? {
        guard let base = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: true) else { return nil }
        let dir = base.appendingPathComponent("stamp-edits", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }
    nonisolated static func url(for id: UUID) -> URL? { directory?.appendingPathComponent("\(id.uuidString).jpg") }

    #if canImport(UIKit)
    static func write(_ image: UIImage, for id: UUID) {
        guard let url = url(for: id), let data = image.jpegData(compressionQuality: 0.92) else { return }
        try? data.write(to: url, options: .atomic)
    }
    static func image(for id: UUID) -> UIImage? {
        guard let url = url(for: id), let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }
    #endif

    static func remove(_ id: UUID) {
        guard let url = url(for: id) else { return }
        try? FileManager.default.removeItem(at: url)
    }
    static func removeAll() {
        guard let dir = directory else { return }
        try? FileManager.default.removeItem(at: dir)
    }
}

// MARK: - Store

@MainActor
enum StampStore {

    /// The last page number a stamp was filed under, so back-to-back stamps (often on the same passport
    /// page) prefill it. `nonisolated`: it is just a UserDefaults int, read from a View initializer.
    nonisolated static var lastUsedPage: Int? {
        get { let v = UserDefaults.standard.integer(forKey: "stamp.lastUsedPage"); return v > 0 ? v : nil }
        set { UserDefaults.standard.set(newValue ?? 0, forKey: "stamp.lastUsedPage") }
    }

    // MARK: Reads

    static func books(in context: ModelContext) -> [PassportBook] {
        let descriptor = FetchDescriptor<PassportBook>(sortBy: [SortDescriptor(\.createdAt, order: .forward)])
        return (try? context.fetch(descriptor)) ?? []
    }

    static func stamps(in context: ModelContext) -> [PassportStamp] {
        let descriptor = FetchDescriptor<PassportStamp>(sortBy: [SortDescriptor(\.entryDate, order: .reverse),
                                                                  SortDescriptor(\.createdAt, order: .reverse)])
        return (try? context.fetch(descriptor)) ?? []
    }

    static func stamps(forCountry iso2: String, in context: ModelContext) -> [PassportStamp] {
        let target = iso2.uppercased()
        return stamps(in: context).filter { $0.countryISO2.uppercased() == target }
    }

    static func stampCount(in context: ModelContext) -> Int {
        (try? context.fetchCount(FetchDescriptor<PassportStamp>())) ?? 0
    }

    /// The book whose validity contains `date`, preferring the one marked current. Used to auto-suggest
    /// a book when filing a stamp. nil when no book fits (or no date).
    static func suggestedBook(for date: Date?, in context: ModelContext) -> PassportBook? {
        let all = books(in: context)
        guard !all.isEmpty else { return nil }
        if let date {
            let covering = all.filter { $0.covers(date) }
            if let current = covering.first(where: \.isCurrent) { return current }
            if let first = covering.first { return first }
        }
        return all.first(where: \.isCurrent)
    }

    // MARK: Writes

    /// Create + persist a stamp. Optionally caches a thumbnail right away (e.g. the captured image);
    /// otherwise the display layer caches lazily on first load.
    @discardableResult
    static func create(countryISO2: String, gazetteerID: String?, placeMarkID: UUID?,
                       source: StampSource, assetLocalID: String?, assetCloudID: String?,
                       pointOfEntryName: String? = nil, pointOfEntryGazetteerID: String? = nil,
                       method: EntryMethod? = nil, type: StampType? = nil, entryDate: Date? = nil,
                       note: String? = nil, pageNumber: Int? = nil, bookID: UUID? = nil,
                       ocrText: String? = nil, in context: ModelContext,
                       thumbnail: ThumbnailImage? = nil) -> PassportStamp {
        let stamp = PassportStamp(countryISO2: countryISO2.uppercased(), gazetteerID: gazetteerID,
                                  placeMarkID: placeMarkID, source: source, assetLocalID: assetLocalID,
                                  assetCloudID: assetCloudID, pointOfEntryName: pointOfEntryName,
                                  pointOfEntryGazetteerID: pointOfEntryGazetteerID, method: method,
                                  type: type, entryDate: entryDate, note: note, pageNumber: pageNumber,
                                  bookID: bookID, ocrText: ocrText)
        context.insert(stamp)
        context.saveLogging()
        #if canImport(UIKit)
        if let thumbnail { StampThumbnailCache.write(thumbnail, for: stamp.id) }
        #endif
        Log.stamps.info("Created stamp for \(countryISO2.uppercased(), privacy: .public) (source \(source.rawValue, privacy: .public))")
        return stamp
    }

    static func save(_ stamp: PassportStamp, in context: ModelContext) {
        stamp.updatedAt = .now
        context.saveLogging()
    }

    static func delete(_ stamp: PassportStamp, in context: ModelContext) {
        let id = stamp.id
        context.delete(stamp)
        context.saveLogging()
        StampThumbnailCache.remove(id)
        StampEditStore.remove(id)
        Log.stamps.info("Deleted stamp \(id.uuidString, privacy: .public)")
    }

    /// Wipe every stamp + book and the thumbnail cache. Stamps aren't tied to the Profile relationship,
    /// so the full data-reset / delete-all paths call this explicitly.
    static func deleteAll(in context: ModelContext) {
        let all = stamps(in: context)
        for s in all { context.delete(s) }
        for b in books(in: context) { context.delete(b) }
        context.saveLogging()
        StampThumbnailCache.removeAll()
        StampEditStore.removeAll()
        Log.stamps.info("Deleted all stamps + books (\(all.count, privacy: .public))")
    }

    @discardableResult
    static func createBook(name: String, issuingCountryISO2: String?, validFrom: Date?, validTo: Date?,
                           isCurrent: Bool, cover: BookCover, in context: ModelContext) -> PassportBook {
        // Only one book is "current": clear the flag elsewhere first.
        if isCurrent { for b in books(in: context) where b.isCurrent { b.isCurrent = false } }
        let book = PassportBook(name: name, issuingCountryISO2: issuingCountryISO2, validFrom: validFrom,
                                validTo: validTo, isCurrent: isCurrent, cover: cover)
        context.insert(book)
        context.saveLogging()
        Log.stamps.info("Created passport book \(name, privacy: .public)")
        return book
    }

    static func setCurrent(_ book: PassportBook, in context: ModelContext) {
        for b in books(in: context) { b.isCurrent = (b.id == book.id) }
        context.saveLogging()
    }

    /// Delete a book; its stamps are kept but unfiled (bookID cleared). Its cached identity-page
    /// thumbnail is removed too (the source photo in the user's library is untouched).
    static func deleteBook(_ book: PassportBook, in context: ModelContext) {
        let id = book.id
        for s in stamps(in: context) where s.bookID == id { s.bookID = nil }
        context.delete(book)
        context.saveLogging()
        StampThumbnailCache.remove(id)
        Log.stamps.info("Deleted passport book \(id.uuidString, privacy: .public)")
    }

    // MARK: Reconcile (enforce "delete the source -> the stamp disappears")

    /// Remove stamps whose source image is DEFINITIVELY gone, never on a transient/unreachable error.
    /// Photos: only when read access stays fully authorized AND the resolved asset is absent.
    /// Unresolved cloud IDs and a `.limited` library can't prove deletion, so we keep. Immich/Drive are kept for now
    /// (a nil thumbnail is ambiguous between deleted and offline); a positive 404 check can prune them
    /// later. Runs on foreground/launch and when opening the wall.
    static func reconcile(in context: ModelContext) async {
        #if !os(tvOS) && !APPCLIP && canImport(Photos)
        let all = stamps(in: context)
        guard !all.isEmpty else { return }
        let photoStamps = all.filter { $0.source == .photos }
        guard !photoStamps.isEmpty else { return }
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else {
            Log.stamps.debug("Stamp reconcile skipped: Photos not fully authorized (can't prove deletion)")
            return
        }
        var removed = 0
        for stamp in photoStamps where photosAssetIsDefinitelyMissing(stamp) {
            delete(stamp, in: context)
            removed += 1
        }
        if removed > 0 { Log.stamps.info("Stamp reconcile: removed \(removed, privacy: .public) stamp(s) whose source photo was deleted") }
        #endif
    }

    #if !os(tvOS) && !APPCLIP && canImport(Photos)
    private static func photosAssetIsDefinitelyMissing(_ stamp: PassportStamp) -> Bool {
        PhotoIdentifierMapping.confirmsMissingAsset(
            localIdentifier: stamp.assetLocalID, cloudIdentifier: stamp.assetCloudID,
            authorization: { PHPhotoLibrary.authorizationStatus(for: .readWrite) },
            localAssetExists: { PHAsset.fetchAssets(withLocalIdentifiers: [$0], options: nil).firstObject != nil },
            resolveCloudIdentifier: { cloud in
                let cid = PHCloudIdentifier(stringValue: cloud)
                if case .success(let local)? = PhotoIdentifierMapping.localIdentifiers(for: [cid])[cid] {
                    return local
                }
                return nil
            }
        )
    }

    /// Resolve a Photos local identifier to its stable cloud identifier (for cross-device resolution),
    /// best-effort. Call when saving a Photos-sourced stamp.
    static func cloudIdentifier(forLocalID localID: String) -> String? {
        let mapping = PhotoIdentifierMapping.cloudIdentifiers(for: [localID])
        if case .success(let cid)? = mapping[localID] { return cid.stringValue }
        return nil
    }
    #endif
}

#if canImport(UIKit)
typealias ThumbnailImage = UIImage
#else
typealias ThumbnailImage = Never
#endif
