//
//  ImportCheckpointRepository.swift
//  Mapsake
//
//  Crash-safe, device-local checkpoints for the two imports that can scan tens of thousands of
//  media items. Small immutable batch files avoid rewriting one giant JSON document after every
//  page, while an atomically replaced manifest is the commit point for each batch.
//

import Foundation
import OSLog

nonisolated enum ResumableImportKind: String, Codable, Equatable, Sendable {
    case photos
    case immich
    case yandex
}

nonisolated struct ImportCheckpointManifest: Codable, Equatable, Sendable {
    var kind: ResumableImportKind
    var sourceIdentity: String
    var processed: Int
    var total: Int
    var nextPage: Int
    var downloadComplete: Bool
    var batchFiles: [String]
    var updatedAt: Date
}

nonisolated struct RecoveredPhotoCheckpoint: Sendable {
    var metas: [String: PhotoMeta]
    var processedAssetIDs: Set<String>
}

private nonisolated struct PhotoCheckpointBatch: Codable, Sendable {
    var metas: [String: PhotoMeta]
    var processedAssetIDs: [String]
}

nonisolated final class ImportCheckpointRepository: @unchecked Sendable {
    static let shared = ImportCheckpointRepository()

    private let directory: URL
    private let manifestURL: URL
    private let lock = NSLock()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(directory: URL? = nil, fileManager: FileManager = .default) {
        if let directory {
            self.directory = directory
        } else {
            let base = (try? fileManager.url(for: .applicationSupportDirectory,
                                             in: .userDomainMask,
                                             appropriateFor: nil,
                                             create: true)) ?? fileManager.temporaryDirectory
            self.directory = base.appendingPathComponent("Mapsake/import-checkpoint", isDirectory: true)
        }
        manifestURL = self.directory.appendingPathComponent("manifest.json")
        try? fileManager.createDirectory(at: self.directory, withIntermediateDirectories: true)
        StoragePolicy.excludeFromBackup(self.directory)
    }

    var pending: ImportCheckpointManifest? {
        lock.withLock { readManifest() }
    }

    func begin(kind: ResumableImportKind, sourceIdentity: String) {
        lock.withLock {
            if let current = readManifest(), current.kind == kind,
               current.sourceIdentity == sourceIdentity { return }
            clearLocked()
            writeManifest(ImportCheckpointManifest(
                kind: kind, sourceIdentity: sourceIdentity, processed: 0, total: 0,
                nextPage: 1, downloadComplete: false, batchFiles: [], updatedAt: .now
            ))
            Log.imports.info("Import checkpoint started for \(kind.rawValue, privacy: .public)")
        }
    }

    func update(processed: Int, total: Int, nextPage: Int? = nil,
                downloadComplete: Bool? = nil, sourceIdentity: String? = nil) {
        lock.withLock {
            guard var manifest = readManifest(), sourceIdentity == nil || manifest.sourceIdentity == sourceIdentity else { return }
            manifest.processed = max(0, processed)
            manifest.total = max(0, total)
            if let nextPage { manifest.nextPage = max(1, nextPage) }
            if let downloadComplete { manifest.downloadComplete = downloadComplete }
            manifest.updatedAt = .now
            writeManifest(manifest)
        }
    }

    func appendPhotoMetas(_ metas: [String: PhotoMeta],
                          processedAssetIDs: [String]? = nil,
                          processed: Int, total: Int) {
        // Successful IDs already exist as dictionary keys. Persist only the IDs whose metadata
        // could not be read, avoiding a duplicate 40k-element array for typical large libraries.
        let missingMetadataIDs = (processedAssetIDs ?? Array(metas.keys)).filter { metas[$0] == nil }
        let batch = PhotoCheckpointBatch(
            metas: metas,
            processedAssetIDs: missingMetadataIDs
        )
        append(batch, prefix: "photos", processed: processed, total: total,
               nextPage: nil, downloadComplete: nil)
    }

    func appendImmichAssets(_ assets: [ImmichLocatedAsset], nextPage: Int,
                            processed: Int, total: Int, downloadComplete: Bool) {
        append(assets, prefix: "immich", processed: processed, total: total,
               nextPage: nextPage, downloadComplete: downloadComplete)
    }

    func photoCheckpoint() -> RecoveredPhotoCheckpoint {
        Log.measure("importCheckpoint.photoMetas") {
            lock.withLock {
                guard let manifest = readManifest(), manifest.kind == .photos else {
                    return RecoveredPhotoCheckpoint(metas: [:], processedAssetIDs: [])
                }
                var metas: [String: PhotoMeta] = [:]
                var processedAssetIDs = Set<String>()
                for file in manifest.batchFiles {
                    guard let data = try? Data(contentsOf: directory.appendingPathComponent(file)) else { continue }
                    if let batch = try? decoder.decode(PhotoCheckpointBatch.self, from: data) {
                        metas.merge(batch.metas) { _, newest in newest }
                        processedAssetIDs.formUnion(batch.metas.keys)
                        processedAssetIDs.formUnion(batch.processedAssetIDs)
                    } else if let legacy = try? decoder.decode([String: PhotoMeta].self, from: data) {
                        metas.merge(legacy) { _, newest in newest }
                        processedAssetIDs.formUnion(legacy.keys)
                    }
                }
                return RecoveredPhotoCheckpoint(metas: metas, processedAssetIDs: processedAssetIDs)
            }
        }
    }

    func photoMetas() -> [String: PhotoMeta] {
        photoCheckpoint().metas
    }

    func immichAssets() -> [ImmichLocatedAsset] {
        Log.measure("importCheckpoint.immichAssets") {
            lock.withLock {
                guard let manifest = readManifest(), manifest.kind == .immich else { return [] }
                var byID: [String: ImmichLocatedAsset] = [:]
                for file in manifest.batchFiles {
                    guard let data = try? Data(contentsOf: directory.appendingPathComponent(file)),
                          let batch = try? decoder.decode([ImmichLocatedAsset].self, from: data) else { continue }
                    for asset in batch { byID[asset.id] = asset }
                }
                return byID.values.sorted { $0.id < $1.id }
            }
        }
    }

    func appendYandexPhotos(_ photos: [YandexDiskPhoto], processed: Int, total: Int, sourceIdentity: String) {
        append(photos, prefix: "yandex", processed: processed, total: total, nextPage: nil, downloadComplete: nil, sourceIdentity: sourceIdentity)
    }

    func yandexPhotos(sourceIdentity: String? = nil) -> [String: YandexDiskPhoto] {
        Log.measure("importCheckpoint.yandexPhotos") {
            lock.withLock {
                guard let manifest = readManifest(), manifest.kind == .yandex,
                      sourceIdentity == nil || manifest.sourceIdentity == sourceIdentity else { return [:] }
                var result: [String: YandexDiskPhoto] = [:]
                for file in manifest.batchFiles {
                    guard let data = try? Data(contentsOf: directory.appendingPathComponent(file)),
                          let rows = try? decoder.decode([YandexDiskPhoto].self, from: data) else { continue }
                    for photo in rows { result[photo.id] = photo }
                }
                return result
            }
        }
    }

    func clear() {
        lock.withLock { clearLocked() }
    }

    /// A recovery alert can outlive the import it describes.
    func clear(ifMatching checkpoint: ImportCheckpointManifest) -> Bool {
        lock.withLock {
            guard readManifest() == checkpoint else { return false }
            clearLocked()
            return true
        }
    }

    private func append<T: Encodable>(_ value: T, prefix: String, processed: Int, total: Int,
                                      nextPage: Int?, downloadComplete: Bool?, sourceIdentity: String? = nil) {
        lock.withLock {
            guard var manifest = readManifest(), sourceIdentity == nil || manifest.sourceIdentity == sourceIdentity,
                  let data = try? encoder.encode(value) else { return }
            let file = "\(prefix)-\(UUID().uuidString).json"
            let url = directory.appendingPathComponent(file)
            do {
                try data.write(to: url, options: .atomic)
                manifest.batchFiles.append(file)
                manifest.processed = max(0, processed)
                manifest.total = max(0, total)
                if let nextPage { manifest.nextPage = max(1, nextPage) }
                if let downloadComplete { manifest.downloadComplete = downloadComplete }
                manifest.updatedAt = .now
                writeManifest(manifest)
            } catch {
                Log.imports.error("Import checkpoint batch write failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func readManifest() -> ImportCheckpointManifest? {
        guard let data = try? Data(contentsOf: manifestURL) else { return nil }
        return try? decoder.decode(ImportCheckpointManifest.self, from: data)
    }

    private func writeManifest(_ manifest: ImportCheckpointManifest) {
        guard let data = try? encoder.encode(manifest) else { return }
        do {
            try data.write(to: manifestURL, options: .atomic)
        } catch {
            Log.imports.error("Import checkpoint manifest write failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func clearLocked(fileManager: FileManager = .default) {
        if let files = try? fileManager.contentsOfDirectory(at: directory,
                                                            includingPropertiesForKeys: nil) {
            for file in files where file.lastPathComponent == "manifest.json"
                || file.lastPathComponent.hasPrefix("photos-")
                || file.lastPathComponent.hasPrefix("immich-") {
                try? fileManager.removeItem(at: file)
            }
        }
    }
}

private extension NSLock {
    nonisolated func withLock<T>(_ operation: () -> T) -> T {
        lock(); defer { unlock() }
        return operation()
    }
}
