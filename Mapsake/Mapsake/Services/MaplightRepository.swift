//
//  MaplightRepository.swift
//  Mapsake
//
//  Incremental, permanent Maplight discovery over the SwiftData / CloudKit chunk model.
//

import Foundation
import OSLog
import SwiftData

extension Notification.Name {
    nonisolated static let maplightDidChange = Notification.Name("mapsake.maplightDidChange")
}

@MainActor
enum MaplightRepository {
    static let tilePrefixLength = 3

    /// Add the currently eligible photo metadata to Maplight. This is intentionally a UNION:
    /// photo deletion and filter changes never remove an origin that was already discovered.
    @discardableResult
    static func discoverFromPhotoCache(context: ModelContext, profileID: UUID,
                                       generationID: UUID) async -> Int {
        let origins = await Task.detached(priority: .utility) {
            MaplightOriginMerge.union(PhotoMetadataStore.sharedFilteredSpots().map { item in
                let source: MaplightSource
                if PhotoMetadataStore.isImmich(item.id) {
                    source = .immich
                } else if PhotoMetadataStore.isDrive(item.id) {
                    source = .drive
                } else {
                    source = .photos
                }
                return MaplightOrigin(latitude: item.meta.lat, longitude: item.meta.lon,
                                      source: source, date: item.meta.date)
            })
        }.value
        return discover(origins, context: context, profileID: profileID, generationID: generationID)
    }

    /// Add already-quantized origins, merge concurrent duplicate chunks, and keep the smallest UUID.
    @discardableResult
    static func discover(_ incoming: [MaplightOrigin], context: ModelContext,
                         profileID: UUID, generationID: UUID) -> Int {
        let incoming = MaplightOriginMerge.union(incoming)
        guard !incoming.isEmpty else {
            reconcile(context: context, profileID: profileID, generationID: generationID)
            return 0
        }
        return Log.measure("maplight.index") {
            let all = (try? context.fetch(FetchDescriptor<MaplightChunk>())) ?? []
            let active = all.filter { $0.profileID == profileID && $0.generationID == generationID }
            let existingHashes = Set(active.flatMap(\.origins).map(\.geohash))
            let incomingByTile = Dictionary(grouping: incoming) {
                String($0.geohash.prefix(tilePrefixLength))
            }
            let existingByTile = Dictionary(grouping: active, by: \.tileKey)

            var changedChunks = 0
            for (tile, additions) in incomingByTile {
                let current = existingByTile[tile] ?? []
                let values = current.map {
                    (id: $0.id, origins: $0.origins, createdAt: $0.createdAt, updatedAt: $0.updatedAt)
                }
                let merged = MaplightChunkMerge.merged(values + [(
                    id: UUID(), origins: additions, createdAt: .now, updatedAt: .now
                )])!

                let keep: MaplightChunk
                if let winner = current.min(by: { $0.id.uuidString < $1.id.uuidString }) {
                    keep = winner
                } else {
                    keep = MaplightChunk(id: merged.id, profileID: profileID,
                                         generationID: generationID, tileKey: tile,
                                         origins: merged.origins, createdAt: merged.createdAt,
                                         updatedAt: merged.updatedAt)
                    context.insert(keep)
                }
                let oldPayload = keep.encodedOrigins
                if merged.id.uuidString < keep.id.uuidString { keep.id = merged.id }
                keep.createdAt = merged.createdAt
                keep.origins = merged.origins
                if keep.encodedOrigins != oldPayload { changedChunks += 1 }
                for duplicate in current where duplicate !== keep { context.delete(duplicate) }
            }

            do {
                try context.save()
                let added = incoming.filter { !existingHashes.contains($0.geohash) }.count
                Log.maplight.info("Maplight indexed \(incoming.count, privacy: .public) origin candidate(s), \(added, privacy: .public) new, \(changedChunks, privacy: .public) chunk(s) changed")
                NotificationCenter.default.post(name: .maplightDidChange, object: nil)
                return added
            } catch {
                Log.maplight.error("Maplight chunk save failed: \(error.localizedDescription, privacy: .public)")
                return 0
            }
        }
    }

    /// Reconcile duplicate CloudKit rows without adding or removing discoveries.
    static func reconcile(context: ModelContext, profileID: UUID, generationID: UUID) {
        let all = (try? context.fetch(FetchDescriptor<MaplightChunk>())) ?? []
        let active = all.filter { $0.profileID == profileID && $0.generationID == generationID }
        var removed = 0
        for (_, chunks) in Dictionary(grouping: active, by: \.tileKey) where chunks.count > 1 {
            let values = chunks.map {
                (id: $0.id, origins: $0.origins, createdAt: $0.createdAt, updatedAt: $0.updatedAt)
            }
            guard let merged = MaplightChunkMerge.merged(values),
                  let keep = chunks.min(by: { $0.id.uuidString < $1.id.uuidString }) else { continue }
            keep.id = merged.id
            keep.createdAt = merged.createdAt
            keep.updatedAt = merged.updatedAt
            keep.encodedOrigins = MaplightChunkCodec.encode(merged.origins)
            for chunk in chunks where chunk !== keep { context.delete(chunk); removed += 1 }
        }
        guard removed > 0 else { return }
        do {
            try context.save()
            Log.maplight.info("Maplight reconciled \(removed, privacy: .public) duplicate CloudKit chunk(s)")
            NotificationCenter.default.post(name: .maplightDidChange, object: nil)
        } catch {
            Log.maplight.error("Maplight duplicate reconciliation failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func origins(context: ModelContext, profileID: UUID, generationID: UUID) -> [MaplightOrigin] {
        let all = (try? context.fetch(FetchDescriptor<MaplightChunk>())) ?? []
        return origins(chunks: all, profileID: profileID, generationID: generationID)
    }

    static func origins(chunks: [MaplightChunk], profileID: UUID,
                        generationID: UUID) -> [MaplightOrigin] {
        MaplightOriginMerge.union(chunks
            .filter { $0.profileID == profileID && $0.generationID == generationID }
            .flatMap(\.origins))
    }

    static func portableSnapshot(context: ModelContext, profileID: UUID,
                                 generationID: UUID, radius: MaplightRadius) -> MaplightPortableSnapshot {
        MaplightPortableSnapshot(generationID: generationID, radius: radius,
                                 origins: origins(context: context, profileID: profileID,
                                                  generationID: generationID))
    }

    /// Restore a portable generation losslessly. Existing origins are unioned, so importing the same
    /// backup twice is harmless.
    static func restore(_ snapshot: MaplightPortableSnapshot, context: ModelContext, profileID: UUID) {
        guard snapshot.version <= MaplightPortableSnapshot.currentVersion else {
            Log.maplight.error("Maplight backup version \(snapshot.version, privacy: .public) is newer than supported")
            return
        }
        discover(snapshot.origins, context: context, profileID: profileID,
                 generationID: snapshot.generationID)
    }

    /// Remove inactive generations once an explicit clear/rebuild is established. This is safe only
    /// after the active generation preference has been persisted; stale CloudKit rows can no longer
    /// resurface because readers always filter by generation.
    static func pruneInactiveGenerations(context: ModelContext, profileID: UUID, keeping generationID: UUID) {
        let all = (try? context.fetch(FetchDescriptor<MaplightChunk>())) ?? []
        let stale = all.filter { $0.profileID == profileID && $0.generationID != generationID }
        for chunk in stale { context.delete(chunk) }
        guard !stale.isEmpty else { return }
        do {
            try context.save()
            Log.maplight.info("Maplight pruned \(stale.count, privacy: .public) inactive chunk(s)")
        } catch {
            Log.maplight.error("Maplight inactive-generation prune failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
