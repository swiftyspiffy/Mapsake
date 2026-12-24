//
//  SavedTripStore.swift
//  Mapsake
//
//  Small, local-first sidecar for user-authored trip organization. PlaceMark stays the source of
//  truth for places and dates; this file only preserves trip membership, presentation, and notes.
//

import Foundation
import Observation
import OSLog
#if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
import ImageIO
import UniformTypeIdentifiers
#endif
#if canImport(Photos)
import Photos
import UIKit
#endif

struct SavedTrip: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var stopIDs: [UUID]
    var title: String
    var notes: String
    var startDate: Date?
    var endDate: Date?
    /// New manually created journeys have their own dates and must not claim an unrelated photo
    /// occurrence just because it uses the same place. Nil preserves older edited-trip behavior.
    var independentDates: Bool?
    var coverImageData: Data?
    /// Device-local fast path plus its portable iCloud Photos identity. Configuration sync carries
    /// a bounded JPEG fallback so a user-selected cover remains available when Photos cannot
    /// provide a cloud identifier on the source device or resolve it on another device.
    var coverAssetLocalID: String?
    var coverAssetCloudID: String?
    /// Additive tombstone for an explicit cover removal. A nil value on an older or never-covered
    /// trip is intentionally different from a user choosing Remove cover.
    var coverRemovedAt: Date?
    var coverPosition: TripCoverPosition?
    /// A reversible timeline-only preference. The underlying places and their dates remain intact.
    /// Optional on disk so backups created before 1.10.2 continue to decode as visible trips.
    var hiddenFromHistory: Bool?
    /// Stops hidden from this one trip only. The PlaceMark remains untouched and can continue to
    /// appear in other trips, maps, statistics, and backups. Optional keeps 1.10.2 JSON decodable.
    var excludedStopIDs: [UUID]?
    var createdAt: Date
    var updatedAt: Date

    init(id: UUID = UUID(), stopIDs: [UUID], title: String = "", notes: String = "",
         startDate: Date? = nil, endDate: Date? = nil, independentDates: Bool? = nil,
         coverImageData: Data? = nil,
         coverAssetLocalID: String? = nil, coverAssetCloudID: String? = nil,
         coverRemovedAt: Date? = nil,
         coverPosition: TripCoverPosition? = nil,
         hiddenFromHistory: Bool = false,
         excludedStopIDs: [UUID] = [],
         createdAt: Date = .now, updatedAt: Date = .now) {
        self.id = id
        self.stopIDs = stopIDs
        self.title = title
        self.notes = notes
        self.startDate = startDate
        self.endDate = endDate
        self.independentDates = independentDates
        self.coverImageData = coverImageData
        self.coverAssetLocalID = coverAssetLocalID
        self.coverAssetCloudID = coverAssetCloudID
        self.coverRemovedAt = coverRemovedAt
        self.coverPosition = coverPosition
        self.hiddenFromHistory = hiddenFromHistory
        self.excludedStopIDs = excludedStopIDs.isEmpty ? nil : Array(Set(excludedStopIDs)).sorted {
            $0.uuidString < $1.uuidString
        }
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var isHiddenFromHistory: Bool { hiddenFromHistory == true }
    var excludedStopIDSet: Set<UUID> { Set(excludedStopIDs ?? []) }
}

/// A configuration-sync envelope. `coverIsPresent` distinguishes a deliberate cover removal from
/// payloads written by older builds, which had no portable image field and must not clear a device's
/// existing cover cache during a backward-compatible merge.
struct SavedTripSyncCandidate: Equatable, Sendable {
    var trip: SavedTrip
    var coverIsPresent: Bool?
}

/// Produces a compact cross-device fallback without changing the local cover or any trip writing.
/// Small covers use a zero-copy value projection; older oversized covers are downsampled until the
/// JSON-encoded configuration record stays within the app's conservative per-entry byte budget.
nonisolated enum SavedTripCoverSync {
    static let maximumBytes = 350_000

    /// Decode directly to a bounded thumbnail, not a full-resolution UIImage backing store.
    /// Both source bytes and decoded dimensions are bounded; orientation is applied by ImageIO.
    static func thumbnail(from source: Data) -> Data? {
        Log.measure("trips.coverThumbnail") { thumbnailImpl(from: source) }
    }

    private static func thumbnailImpl(from source: Data) -> Data? {
        #if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
        guard !source.isEmpty, source.count <= 100_000_000,
              let imageSource = CGImageSourceCreateWithData(source as CFData,
                  [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        for pixels in [900, 720, 512, 256] {
            guard let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary) else { return nil }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, image,
                [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return nil }
            if output.length <= maximumBytes { return output as Data }
        }
        #endif
        return nil
    }

    static func fallback(from source: Data?) -> Data? {
        guard let source, !source.isEmpty else { return nil }
        guard source.count > maximumBytes else { return source }

#if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
        guard let imageSource = CGImageSourceCreateWithData(source as CFData, nil) else {
            return nil
        }
        guard CGImageSourceGetCount(imageSource) > 0,
              CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) != nil else {
            return nil
        }
        let attempts: [(pixels: Int, quality: Double)] = [
            (720, 0.72), (640, 0.64), (512, 0.58), (384, 0.50), (256, 0.42),
        ]
        for attempt in attempts {
            let thumbnailOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: attempt.pixels,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(
                imageSource, 0, thumbnailOptions as CFDictionary
            ) else { continue }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                output, UTType.jpeg.identifier as CFString, 1, nil
            ) else { continue }
            CGImageDestinationAddImage(
                destination, image,
                [kCGImageDestinationLossyCompressionQuality: attempt.quality] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { continue }
            let encoded = output as Data
            if !encoded.isEmpty, encoded.count <= maximumBytes { return encoded }
        }
#endif
        return nil
    }
}

/// Resolves only the cover's device-local cache during a configuration merge. All other fields are
/// accepted from the already timestamp-vetted incoming trip, and neither input is mutated.
enum SavedTripSyncMerge {
    static func resolving(incoming: SavedTripSyncCandidate, local: SavedTrip) -> SavedTrip {
        var result = incoming.trip
        // Older clients cannot express this additive date-ownership field.
        if result.independentDates == nil { result.independentDates = local.independentDates }
        if incoming.coverIsPresent == false {
            result.coverImageData = nil
            result.coverAssetLocalID = nil
            result.coverAssetCloudID = nil
            return result
        }

        let cloudIdentifier = incoming.trip.coverAssetCloudID
        let samePortablePhoto = cloudIdentifier?.isEmpty == false
            && cloudIdentifier == local.coverAssetCloudID
        let legacyEquivalentCover = incoming.coverIsPresent == nil
            && cloudIdentifier == local.coverAssetCloudID
        // Configuration sync commonly echoes a device's own just-written record. Without a Photos
        // cloud identifier there is no portable photo identity to compare, but an equal revision
        // proves the fallback and the local cache describe the same user edit. Keep the better
        // device-local bytes in that exact case; any newer incoming revision still wins normally.
        let sameRevision = incoming.trip.updatedAt == local.updatedAt
        // A source device can occasionally supply neither a Photos cloud identifier nor a
        // decodable fallback (for example, an old/corrupt local thumbnail). `coverIsPresent ==
        // true` still proves this is not a removal, so keep any existing device cache rather than
        // turning a transient transport limitation into visible data loss.
        let presentButNotPortable = incoming.coverIsPresent == true
            && incoming.trip.coverImageData == nil
            && cloudIdentifier?.isEmpty != false
        if samePortablePhoto || legacyEquivalentCover || presentButNotPortable || sameRevision {
            if let localImage = local.coverImageData { result.coverImageData = localImage }
            if let localIdentifier = local.coverAssetLocalID {
                result.coverAssetLocalID = localIdentifier
            }
        }
        return result
    }
}

/// Pure guardrails around rebuilding a trip's device-local cover cache from its portable Photos
/// identity. The resolver may fill an empty cache, but it cannot alter writing, membership, dates,
/// framing, timestamps, an existing image, or a cover the user changed while Photos was loading.
enum SavedTripCoverRecovery {
    struct Candidate: Equatable, Sendable {
        let tripID: UUID
        let cloudIdentifier: String
    }

    static func candidates(from trips: [SavedTrip]) -> [Candidate] {
        trips.compactMap { trip in
            guard trip.coverImageData == nil,
                  let cloudIdentifier = trip.coverAssetCloudID,
                  !cloudIdentifier.isEmpty else { return nil }
            return Candidate(tripID: trip.id, cloudIdentifier: cloudIdentifier)
        }
    }

    static func applying(
        tripID: UUID,
        expectedCloudIdentifier: String,
        localIdentifier: String,
        imageData: Data,
        to trips: [SavedTrip]
    ) -> [SavedTrip] {
        guard !localIdentifier.isEmpty, !imageData.isEmpty,
              let index = trips.firstIndex(where: { $0.id == tripID }),
              trips[index].coverImageData == nil,
              trips[index].coverAssetCloudID == expectedCloudIdentifier
        else { return trips }
        var result = trips
        result[index].coverAssetLocalID = localIdentifier
        result[index].coverImageData = imageData
        return result
    }
}

/// Pure split/merge planning for user-authored trip sidecars. PlaceMark rows are never inputs to a
/// write here: the caller supplies the reviewed membership and date windows, and this engine keeps
/// every piece of writing and cover configuration that can be represented by the merged record.
@MainActor
enum SavedTripEditing {
    struct DatedStops: Sendable {
        let ids: [UUID]
        let start: Date?
        let end: Date?
    }

    /// Converts the user's visible edit back into durable sidecar state without deleting a place.
    /// Removed rows remain members but become trip-local exclusions, so a later automatic rebuild
    /// cannot reattach them and the underlying manual/imported PlaceMark stays recoverable.
    struct MembershipUpdate: Equatable, Sendable {
        let stopIDs: [UUID]
        let excludedStopIDs: [UUID]
    }

    static func membershipUpdate(
        source: SavedTrip?, presentedIDs: [UUID], visibleIDs: [UUID],
        presentationOnlyIDs: Set<UUID> = []
    ) -> MembershipUpdate {
        let selected = unique(visibleIDs)
        let presented = unique(presentedIDs)
        let alreadyDurable = Set(source?.stopIDs ?? [])
        // Undated country/region/continent rows can be borrowed solely for the "All place
        // levels" presentation. Saving a title or cover must not freeze those rows into the
        // sidecar. Existing sidecar membership is never removed here, preserving old data.
        let transient = presentationOnlyIDs.subtracting(alreadyDurable)
        let durableSelected = selected.filter { !transient.contains($0) }
        let durablePresented = presented.filter { !transient.contains($0) }
        let membership = unique(durableSelected + (source?.stopIDs ?? []) + durablePresented)
        let selectedSet = Set(selected)
        let removed = Set(durablePresented).subtracting(selectedSet)
        let excluded = (source?.excludedStopIDSet ?? [])
            .union(removed)
            .subtracting(selectedSet)
            .intersection(membership)
        return MembershipUpdate(
            stopIDs: membership,
            excludedStopIDs: membership.filter(excluded.contains))
    }

    static func split(
        source: SavedTrip?, first: DatedStops, second: DatedStops,
        now: Date = .now
    ) -> [SavedTrip] {
        guard !first.ids.isEmpty, !second.ids.isEmpty else { return [] }
        let template = source ?? SavedTrip(
            stopIDs: first.ids + second.ids,
            startDate: first.start, endDate: second.end,
            createdAt: now, updatedAt: now)
        return [
            copied(template, id: template.id, stops: first, now: now),
            copied(template, id: UUID(), stops: second, now: now),
        ]
    }

    static func merge(
        primary: SavedTrip?, secondary: SavedTrip?, stopIDs: [UUID],
        start: Date?, end: Date?, now: Date = .now
    ) -> SavedTrip {
        let first = primary ?? secondary
        let second = first?.id == primary?.id ? secondary : primary
        // Visible rows can omit unsynced links or collapsed hierarchy. Merging must preserve
        // those durable references too, without guessing at unrelated current places.
        let uniqueStops = unique(stopIDs + (primary?.stopIDs ?? []) + (secondary?.stopIDs ?? []))
        let titles = uniqueText([first?.title, second?.title])
        let notes = uniqueText([first?.notes, second?.notes])
        let coverSource = [first, second].compactMap { $0 }.first {
            $0.coverAssetCloudID != nil || $0.coverAssetLocalID != nil
                || $0.coverImageData != nil || $0.coverPosition != nil
        }
        let created = [first?.createdAt, second?.createdAt].compactMap { $0 }.min() ?? now
        let exclusions = (first?.excludedStopIDSet ?? [])
            .union(second?.excludedStopIDSet ?? [])
            .intersection(uniqueStops)
        return SavedTrip(
            id: first?.id ?? UUID(), stopIDs: uniqueStops,
            title: titles.joined(separator: " + "),
            notes: notes.joined(separator: "\n\n"),
            startDate: start, endDate: end,
            independentDates: first?.independentDates ?? second?.independentDates,
            coverImageData: coverSource?.coverImageData,
            coverAssetLocalID: coverSource?.coverAssetLocalID,
            coverAssetCloudID: coverSource?.coverAssetCloudID,
            coverRemovedAt: coverSource?.coverRemovedAt,
            coverPosition: coverSource?.coverPosition,
            hiddenFromHistory: (first?.isHiddenFromHistory == true)
                || (second?.isHiddenFromHistory == true),
            excludedStopIDs: Array(exclusions),
            createdAt: created, updatedAt: now)
    }

    private static func copied(
        _ source: SavedTrip, id: UUID, stops: DatedStops, now: Date
    ) -> SavedTrip {
        SavedTrip(
            id: id, stopIDs: unique(stops.ids), title: source.title, notes: source.notes,
            startDate: stops.start, endDate: stops.end,
            independentDates: source.independentDates,
            coverImageData: source.coverImageData,
            coverAssetLocalID: source.coverAssetLocalID,
            coverAssetCloudID: source.coverAssetCloudID,
            coverRemovedAt: source.coverRemovedAt,
            coverPosition: source.coverPosition,
            hiddenFromHistory: source.isHiddenFromHistory,
            excludedStopIDs: Array(source.excludedStopIDSet.intersection(stops.ids)),
            createdAt: source.createdAt, updatedAt: now)
    }

    private static func unique(_ ids: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }

    private static func uniqueText(_ values: [String?]) -> [String] {
        values.compactMap { value in
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }.reduce(into: []) { result, value in
            if !result.contains(value) { result.append(value) }
        }
    }
}

@MainActor
@Observable
final class SavedTripStore {
    static let shared = SavedTripStore()

    private(set) var trips: [SavedTrip] = []
    private let fileURL: URL?
    private let recordsCreationHistory: Bool
    private var isResolvingCoverImages = false
    private var loadFailed = false
    private var durableTrips: [SavedTrip] = []
    private(set) var persistenceError: Error?

    var isReadable: Bool { !loadFailed }

    init(fileManager: FileManager = .default) {
        recordsCreationHistory = true
        do {
            let base = try fileManager.url(for: .applicationSupportDirectory,
                                            in: .userDomainMask, appropriateFor: nil, create: true)
            let directory = base.appendingPathComponent("Mapsake", isDirectory: true)
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            fileURL = directory.appendingPathComponent("saved-trips.json")
        } catch {
            // Temporary storage is not a durable substitute for the user's trip store.
            // Keep the failure visible and refuse every mutation until a later clean launch.
            fileURL = nil
            loadFailed = true
            persistenceError = error
            Log.app.error("Saved trips: storage directory unavailable: \(error.localizedDescription, privacy: .public)")
            return
        }
        load()
    }

    /// Isolated stores let regression fixtures exercise the real atomic writer without replacing
    /// the shared store or opening any user's trip data.
    init(fileURL: URL) {
        self.fileURL = fileURL
        recordsCreationHistory = false
        load()
    }

    enum CreationError: Error { case invalidTrip, unreadableStore }

    /// Publish only after the atomic write succeeds. Creating a journey never changes a place's
    /// dates, notes, membership in another journey, or any existing SavedTrip.
    @discardableResult
    func create(stopIDs: [UUID], title: String, notes: String,
                startDate: Date, endDate: Date, id: UUID = UUID()) throws -> SavedTrip {
        guard !stopIDs.isEmpty, endDate >= startDate else { throw CreationError.invalidTrip }
        guard !loadFailed else { throw CreationError.unreadableStore }
        // A completed itinerary has a stable identity. Retrying its history handoff must not
        // duplicate the journey or overwrite a cover, name, membership or dates edited later.
        if let existing = trips.first(where: { $0.id == id }) { return existing }
        var seen = Set<UUID>()
        let record = SavedTrip(id: id, stopIDs: stopIDs.filter { seen.insert($0).inserted },
                               title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                               notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
                               startDate: startDate, endDate: endDate, independentDates: true)
        let before = trips
        let updated = before + [record]
        try write(updated)
        trips = updated
        if recordsCreationHistory {
            RemoteAIProvenance.recordTripChanges(before: before, after: updated, independentNewIDs: [record.id])
        }
        // An isolated file-backed fixture must not publish into the shared app's undo history
        // or trigger configuration sync. The production singleton retains both integrations.
        if recordsCreationHistory {
            ConfigurationSyncSignal.changed(immediately: true)
            TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
                id: UUID(), date: record.createdAt, title: String(localized: "Created a trip"),
                before: [], after: [], tripsBefore: before, tripsAfter: updated))
        }
        Log.app.info("Trips: created a dated journey without changing its places")
        return record
    }

    func trip(containingExactly stopIDs: [UUID]) -> SavedTrip? {
        let wanted = Set(stopIDs)
        return trips.first { Set($0.stopIDs) == wanted }
    }

    /// Retrying a plan's history handoff appends newly completed places in one durable write.
    /// It retains the user's title, notes, cover, exclusions and ordering in an existing journey.
    @discardableResult
    func recordItineraryVisits(id: UUID, stopIDs: [UUID], title: String, notes: String,
                              startDate: Date, endDate: Date) throws -> SavedTrip {
        guard !stopIDs.isEmpty, startDate <= endDate else { throw CreationError.invalidTrip }
        guard !loadFailed else { throw CreationError.unreadableStore }
        guard let index = trips.firstIndex(where: { $0.id == id }) else {
            return try create(stopIDs: stopIDs, title: title, notes: notes, startDate: startDate, endDate: endDate, id: id)
        }
        let before = trips
        var updated = trips, record = updated[index]
        for stop in stopIDs where !record.stopIDs.contains(stop) { record.stopIDs.append(stop) }
        record.startDate = min(record.startDate ?? startDate, startDate)
        record.endDate = max(record.endDate ?? endDate, endDate)
        guard record != trips[index] else { return record }
        record.updatedAt = .now; updated[index] = record
        try write(updated)
        trips = updated
        if recordsCreationHistory {
            RemoteAIProvenance.recordTripChanges(before: before, after: updated, independentNewIDs: [])
            ConfigurationSyncSignal.changed(immediately: true)
            TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
                id: UUID(), date: record.updatedAt, title: String(localized: "Edited a trip"),
                before: [], after: [], tripsBefore: before, tripsAfter: updated))
        }
        Log.app.info("Added completed itinerary visits to an existing journey")
        return record
    }

    /// Explicit recovery appends selected, existing records. It never guesses a match, removes
    /// unresolved UUIDs, or rewrites writing/cover/date fields from an older editor snapshot.
    func linkExistingPlaces(_ stopIDs: [UUID], to tripID: UUID) throws {
        guard !loadFailed else { throw CreationError.unreadableStore }
        guard let index = trips.firstIndex(where: { $0.id == tripID }) else { throw CreationError.invalidTrip }
        let before = trips
        var updated = trips
        for id in stopIDs where !updated[index].stopIDs.contains(id) { updated[index].stopIDs.append(id) }
        guard updated != before else { return }
        updated[index].updatedAt = .now
        try write(updated)
        trips = updated
        if recordsCreationHistory {
            ConfigurationSyncSignal.changed(immediately: true)
            TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
                id: UUID(), date: .now, title: String(localized: "Linked trip places"),
                before: [], after: [], tripsBefore: before, tripsAfter: updated))
        }
        Log.app.info("Trips: explicitly linked existing places, preserving unresolved links and trip details")
    }

    @discardableResult
    func save(id: UUID?, stopIDs: [UUID], title: String, notes: String,
              startDate: Date?, endDate: Date?, coverImageData: Data?,
              coverAssetLocalID: String? = nil, coverAssetCloudID: String? = nil,
              coverPosition: TripCoverPosition? = nil,
              excludedStopIDs: [UUID]? = nil, hiddenFromHistory: Bool? = nil) throws -> SavedTrip {
        let before = trips
        let uniqueStops = stopIDs.reduce(into: [UUID]()) { result, id in
            if !result.contains(id) { result.append(id) }
        }
        let normalizedExclusions = excludedStopIDs.map { ids in
            uniqueStops.filter(Set(ids).contains)
        }
        let now = Date.now
        let record: SavedTrip
        if let id, let index = trips.firstIndex(where: { $0.id == id }) {
            let hadCover = trips[index].coverImageData != nil
                || trips[index].coverAssetLocalID?.isEmpty == false
                || trips[index].coverAssetCloudID?.isEmpty == false
            let hasCover = coverImageData != nil
                || coverAssetLocalID?.isEmpty == false
                || coverAssetCloudID?.isEmpty == false
            trips[index].stopIDs = uniqueStops
            trips[index].title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            trips[index].notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            trips[index].startDate = startDate
            trips[index].endDate = endDate
            trips[index].coverImageData = coverImageData
            trips[index].coverAssetLocalID = coverAssetLocalID
            trips[index].coverAssetCloudID = coverAssetCloudID
            if hasCover {
                trips[index].coverRemovedAt = nil
            } else if hadCover {
                trips[index].coverRemovedAt = now
            }
            trips[index].coverPosition = coverPosition
            let exclusions = normalizedExclusions
                ?? trips[index].excludedStopIDs?.filter(uniqueStops.contains)
                ?? []
            trips[index].excludedStopIDs = exclusions.isEmpty ? nil : exclusions
            if let hiddenFromHistory { trips[index].hiddenFromHistory = hiddenFromHistory }
            trips[index].updatedAt = now
            record = trips[index]
        } else {
            record = SavedTrip(stopIDs: uniqueStops,
                               title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                               notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
                               startDate: startDate, endDate: endDate,
                               coverImageData: coverImageData,
                               coverAssetLocalID: coverAssetLocalID,
                               coverAssetCloudID: coverAssetCloudID,
                               coverPosition: coverPosition,
                               hiddenFromHistory: hiddenFromHistory ?? false,
                               excludedStopIDs: normalizedExclusions ?? [], updatedAt: now)
            trips.append(record)
        }
        guard persist(independentNewIDs: id == nil ? [record.id] : []) else {
            throw persistenceError ?? CreationError.unreadableStore
        }
        if recordsCreationHistory { TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
            id: UUID(), date: now,
            title: id == nil ? String(localized: "Created a trip") : String(localized: "Edited a trip"),
            before: [], after: [], tripsBefore: before, tripsAfter: trips)) }
        return record
    }

    func remove(_ id: UUID) {
        let before = trips
        trips.removeAll { $0.id == id }
        guard persist() else { return }
        if recordsCreationHistory, before != trips {
            TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
                id: UUID(), date: .now, title: String(localized: "Deleted a trip"),
                before: [], after: [], tripsBefore: before, tripsAfter: trips))
        }
    }

    func setHiddenFromHistory(_ hidden: Bool, tripID: UUID) {
        guard let index = trips.firstIndex(where: { $0.id == tripID }) else { return }
        let before = trips
        trips[index].hiddenFromHistory = hidden
        trips[index].updatedAt = .now
        guard persist() else { return }
        Log.feature("trips.visibility", hidden ? "hidden" : "restored")
        if recordsCreationHistory { TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
            id: UUID(), date: .now,
            title: hidden ? String(localized: "Hid a trip") : String(localized: "Restored a trip"),
            before: [], after: [], tripsBefore: before, tripsAfter: trips)) }
    }

    func setStop(_ stopID: UUID, excluded: Bool, tripID: UUID) {
        guard let index = trips.firstIndex(where: { $0.id == tripID }),
              trips[index].stopIDs.contains(stopID) else { return }
        let before = trips
        var ids = trips[index].excludedStopIDSet
        if excluded { ids.insert(stopID) } else { ids.remove(stopID) }
        trips[index].excludedStopIDs = ids.isEmpty ? nil : ids.sorted { $0.uuidString < $1.uuidString }
        trips[index].updatedAt = .now
        guard persist() else { return }
        if recordsCreationHistory { TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
            id: UUID(), date: .now, title: String(localized: "Edited trip membership"),
            before: [], after: [], tripsBefore: before, tripsAfter: trips)) }
    }

    /// Remove deleted places from every trip sidecar so stale stop identifiers are not synced or
    /// restored later. A trip with no remaining places has no useful presentation data, so it goes too.
    func removeStops(_ stopIDs: Set<UUID>) {
        guard !stopIDs.isEmpty else { return }
        trips = Self.removingStops(stopIDs, from: trips)
        persist()
    }

    nonisolated static func removingStops(_ stopIDs: Set<UUID>, from trips: [SavedTrip],
                                          now: Date = .now) -> [SavedTrip] {
        guard !stopIDs.isEmpty else { return trips }
        return trips.compactMap { trip in
            // A legacy or partially restored sidecar may already have no places. An unrelated
            // place deletion must not discard its title, notes, dates, or cover.
            guard trip.stopIDs.contains(where: stopIDs.contains) else { return trip }
            var updated = trip
            updated.stopIDs.removeAll { stopIDs.contains($0) }
            updated.excludedStopIDs = updated.excludedStopIDs?.filter { !stopIDs.contains($0) }
            guard !updated.stopIDs.isEmpty else { return nil }
            if updated.stopIDs.count != trip.stopIDs.count { updated.updatedAt = now }
            return updated
        }
        .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// A place can belong to more than one user-authored trip. Deleting one trip may only remove
    /// records that no sibling sidecar still references.
    nonisolated static func deletableStopIDs(
        removingTripID: UUID?, requested: Set<UUID>, from trips: [SavedTrip]
    ) -> Set<UUID> {
        let protected = Set(trips.lazy
            .filter { $0.id != removingTripID }
            .flatMap(\.stopIDs))
        return requested.subtracting(protected)
    }

    func replace(_ ids: Set<UUID>, with records: [SavedTrip]) {
        Log.feature("trips.replace", "started", count: ids.count)
        let before = trips
        trips.removeAll { ids.contains($0.id) }
        trips.append(contentsOf: records)
        guard normalizeAndPersist() else { Log.feature("trips.replace", "failed", error: persistenceError); return }
        Log.feature("trips.replace", "succeeded", count: records.count)
        if recordsCreationHistory, before != trips {
            TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
                id: UUID(), date: .now, title: String(localized: "Edited a trip"),
                before: [], after: [], tripsBefore: before, tripsAfter: trips))
        }
    }

    /// Repoint trip-local membership before an explicitly reviewed duplicate-place repair. The
    /// replacement file is written atomically before the in-memory value changes, so failure
    /// cannot leave a trip referencing a row that the repair is about to remove.
    @discardableResult
    func replaceStopIDsForDuplicateRepair(_ replacements: [UUID: UUID]) throws -> [SavedTrip] {
        let original = trips
        let updated = Self.replacingStopIDs(replacements, in: original)
        guard updated != original else { return original }
        try write(updated)
        trips = updated
        ConfigurationSyncSignal.changed(immediately: true)
        return original
    }

    func restoreAfterFailedDuplicateRepair(_ original: [SavedTrip]) {
        do {
            try write(original)
            trips = original
            ConfigurationSyncSignal.changed(immediately: true)
        } catch {
            Log.app.error("Saved trips: couldn't restore duplicate-repair snapshot: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Exact, atomic sidecar restoration for a reviewed local undo. Callers must first prove that
    /// the current snapshot still matches the operation's recorded `after` state.
    func replaceAllForChangeHistory(_ snapshot: [SavedTrip]) throws {
        try write(snapshot)
        trips = snapshot
        ConfigurationSyncSignal.changed(immediately: true)
    }

    nonisolated static func replacingStopIDs(
        _ replacements: [UUID: UUID], in values: [SavedTrip], now: Date = .now
    ) -> [SavedTrip] {
        guard !replacements.isEmpty else { return values }
        return values.map { trip in
            var updated = trip
            var seen = Set<UUID>()
            updated.stopIDs = trip.stopIDs.compactMap { old in
                let replacement = replacements[old] ?? old
                return seen.insert(replacement).inserted ? replacement : nil
            }
            var seenExclusions = Set<UUID>()
            let exclusions = (trip.excludedStopIDs ?? []).compactMap { old in
                let replacement = replacements[old] ?? old
                return seenExclusions.insert(replacement).inserted ? replacement : nil
            }
            updated.excludedStopIDs = exclusions.isEmpty ? nil : exclusions
            if updated.stopIDs != trip.stopIDs || updated.excludedStopIDs != trip.excludedStopIDs {
                updated.updatedAt = now
            }
            return updated
        }
    }

    /// Additive restore: newer local edits win; otherwise a backup fills missing trip records.
    func merge(_ restored: [SavedTrip], restoredAt: Date = .now) throws {
        let previous = Dictionary(grouping: trips, by: \.id)
        trips = Self.mergingBackup(restored, into: trips).map { merged in
            guard previous[merged.id]?.contains(merged) != true else { return merged }
            // An explicit restore is a new user action. Retaining an old backup revision lets
            // an earlier cloud tombstone erase the restored trip on the next launch. Keep all
            // trip content/dates intact; unchanged retry imports retain their existing revision.
            var restored = merged
            restored.updatedAt = max(restored.updatedAt, restoredAt)
            return restored
        }
        guard normalizeAndPersist() else { throw persistenceError ?? CreationError.unreadableStore }
    }

    /// Pure, local-preserving backup merge. Stop membership and exclusions are additive, while
    /// non-empty titles, notes, dates, and cover choices already on this device always win. The
    /// array implementation intentionally preserves malformed duplicate IDs instead of trapping or
    /// silently collapsing user records.
    nonisolated static func mergingBackup(_ restored: [SavedTrip],
                                           into local: [SavedTrip]) -> [SavedTrip] {
        var merged = local
        for backup in restored {
            let matching = merged.indices.filter { merged[$0].id == backup.id }
            guard let index = matching.max(by: { merged[$0].updatedAt < merged[$1].updatedAt }) else {
                merged.append(backup)
                continue
            }
            var current = merged[index]
            var changed = false
            func fill<T>(_ value: inout T?, from restored: T?) {
                guard value == nil, let restored else { return }
                value = restored
                changed = true
            }
            for stopID in backup.stopIDs where !current.stopIDs.contains(stopID) {
                current.stopIDs.append(stopID)
                changed = true
            }
            if current.title.isEmpty, !backup.title.isEmpty {
                current.title = backup.title
                changed = true
            }
            if current.notes.isEmpty, !backup.notes.isEmpty {
                current.notes = backup.notes
                changed = true
            }
            fill(&current.startDate, from: backup.startDate)
            fill(&current.endDate, from: backup.endDate)
            fill(&current.independentDates, from: backup.independentDates)
            if !Self.hasDefinedCoverState(current) {
                fill(&current.coverImageData, from: backup.coverImageData)
                fill(&current.coverAssetLocalID, from: backup.coverAssetLocalID)
                fill(&current.coverAssetCloudID, from: backup.coverAssetCloudID)
                fill(&current.coverRemovedAt, from: backup.coverRemovedAt)
                fill(&current.coverPosition, from: backup.coverPosition)
            }
            fill(&current.hiddenFromHistory, from: backup.hiddenFromHistory)
            let exclusions = current.excludedStopIDSet.union(backup.excludedStopIDSet)
            let normalizedExclusions = exclusions.isEmpty ? nil : exclusions.sorted {
                $0.uuidString < $1.uuidString
            }
            if current.excludedStopIDs != normalizedExclusions {
                current.excludedStopIDs = normalizedExclusions
                changed = true
            }
            if changed { current.updatedAt = max(current.updatedAt, backup.updatedAt) }
            current.createdAt = min(current.createdAt, backup.createdAt)
            merged[index] = current
        }
        return merged.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Merge configuration received through CloudKit without replacing a locally regenerated cover.
    func mergeSynced(_ restored: [SavedTripSyncCandidate], deletedAt: [UUID: Date]) {
        var merged = trips
        var portableCoversApplied = 0
        for (id, deletedAt) in deletedAt {
            merged.removeAll { $0.id == id && $0.updatedAt <= deletedAt }
        }
        for candidate in restored {
            var trip = candidate.trip
            if let deletion = deletedAt[trip.id], trip.updatedAt <= deletion { continue }
            let matching = merged.indices.filter { merged[$0].id == trip.id }
            if let index = matching.max(by: { merged[$0].updatedAt < merged[$1].updatedAt }) {
                let local = merged[index]
                guard trip.updatedAt >= local.updatedAt else { continue }
                trip = SavedTripSyncMerge.resolving(incoming: candidate, local: local)
                if local.coverImageData == nil, trip.coverImageData != nil {
                    portableCoversApplied += 1
                }
                merged[index] = trip
            } else {
                if trip.coverImageData != nil { portableCoversApplied += 1 }
                merged.append(trip)
            }
        }
        trips = merged
        guard normalizeAndPersist() else { return }
        if portableCoversApplied > 0 {
            Log.app.info("Saved trips: applied \(portableCoversApplied, privacy: .public) portable cover fallback(s)")
        }
        Task { await refreshPortablePhotoReferences(reason: "configuration-sync") }
    }

    func reset() {
        trips = []
        persist()
    }

    private func load() {
        guard let fileURL else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            trips = try JSONDecoder.mapsake.decode([SavedTrip].self, from: data)
            durableTrips = trips
        } catch CocoaError.fileReadNoSuchFile {
            // Only a confirmed missing file is an empty new store. fileExists also returns false
            // for permission/protection failures, which must never authorize replacement.
            return
        } catch {
            loadFailed = true
            persistenceError = error
            Log.app.error("Saved trips: couldn't decode local store: \(error.localizedDescription, privacy: .public)")
        }
    }

    @discardableResult
    private func normalizeAndPersist() -> Bool {
        trips = Self.coalescingDuplicateIDs(trips)
            .sorted { $0.updatedAt > $1.updatedAt }
        return persist()
    }

    /// A UUID identifies one trip sidecar across local storage and CloudKit. If an interrupted sync
    /// leaves two physical copies with that UUID, the newest membership and dates are authoritative;
    /// older non-empty writing and cover references only fill missing fields. This prevents a stale
    /// pre-split/pre-merge copy from resurfacing after the user edits a cover photo.
    nonisolated static func coalescingDuplicateIDs(_ values: [SavedTrip]) -> [SavedTrip] {
        Dictionary(grouping: values, by: \.id).values.map { group in
            let ordered = group.sorted {
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
                return $0.createdAt > $1.createdAt
            }
            var result = ordered[0]
            var hasAuthoritativeCover = hasDefinedCoverState(result)
            for older in ordered.dropFirst() {
                if result.title.isEmpty { result.title = older.title }
                if result.notes.isEmpty { result.notes = older.notes }
                if result.independentDates == nil { result.independentDates = older.independentDates }
                if !hasAuthoritativeCover, hasDefinedCoverState(older) {
                    result.coverImageData = older.coverImageData
                    result.coverAssetLocalID = older.coverAssetLocalID
                    result.coverAssetCloudID = older.coverAssetCloudID
                    result.coverRemovedAt = older.coverRemovedAt
                    result.coverPosition = older.coverPosition
                    hasAuthoritativeCover = true
                }
                result.createdAt = min(result.createdAt, older.createdAt)
            }
            result.excludedStopIDs = result.excludedStopIDs?.filter(result.stopIDs.contains)
            return result
        }
    }

    private nonisolated static func hasDefinedCoverState(_ trip: SavedTrip) -> Bool {
        trip.coverImageData != nil
            || trip.coverAssetLocalID?.isEmpty == false
            || trip.coverAssetCloudID?.isEmpty == false
            || trip.coverRemovedAt != nil
            || trip.coverPosition != nil
    }

    @discardableResult
    private func persist(independentNewIDs: Set<UUID> = []) -> Bool {
        do {
            let before = durableTrips
            try write(trips)
            if recordsCreationHistory {
                RemoteAIProvenance.recordTripChanges(before: before, after: trips, independentNewIDs: independentNewIDs)
            }
            Log.app.debug("Saved trips: persisted \(self.trips.count) record(s)")
            if recordsCreationHistory { ConfigurationSyncSignal.changed(immediately: true) }
            return true
        } catch {
            trips = durableTrips
            persistenceError = error
            Log.app.error("Saved trips: couldn't persist: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func write(_ values: [SavedTrip]) throws {
        guard !loadFailed, let fileURL else {
            throw persistenceError ?? CreationError.unreadableStore
        }
        try Log.measure("trips.persist") {
            let data = try JSONEncoder.mapsake.encode(values)
            try data.write(to: fileURL, options: .atomic)
        }
        durableTrips = values
        persistenceError = nil
    }

    /// Resolve portable Photos references on this device and rebuild the small local cover cache.
    /// Safe to call after every foreground transition: failed iCloud Photos mappings are retried,
    /// while successfully restored or concurrently edited covers are strict no-ops.
    func refreshPortablePhotoReferences(reason: String = "foreground") async {
        #if canImport(Photos)
        guard !isResolvingCoverImages else {
            Log.app.debug("Saved trips: cover recovery already running")
            return
        }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else {
            Log.app.debug("Saved trips: cover recovery skipped without Photos access")
            return
        }
        let candidates = SavedTripCoverRecovery.candidates(from: trips)
        let pending = candidates
        guard !pending.isEmpty else { return }
        isResolvingCoverImages = true
        defer { isResolvingCoverImages = false }
        Log.app.info(
            "Saved trips: resolving \(pending.count, privacy: .public) portable cover(s), reason \(reason, privacy: .public)")
        let cloudIDs = pending.map(\.cloudIdentifier)
        let mapping = await Task.detached(priority: .utility) {
            let identifiers = cloudIDs.map(PHCloudIdentifier.init(stringValue:))
            return PhotoIdentifierMapping.localIdentifiers(for: identifiers).reduce(into: [String: String]()) {
                if case .success(let localID) = $1.value { $0[$1.key.stringValue] = localID }
            }
        }.value
        var changed = false
        for candidate in pending {
            guard !Task.isCancelled else { break }
            guard let localID = mapping[candidate.cloudIdentifier] else { continue }
            let result = PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: nil)
            guard let asset = result.firstObject else { continue }
            let sourceData: Data? = await withCheckedContinuation { continuation in
                let options = PHImageRequestOptions()
                options.deliveryMode = .highQualityFormat
                options.isNetworkAccessAllowed = true
                PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) {
                    data, _, _, _ in continuation.resume(returning: data)
                }
            }
            guard let sourceData else { continue }
            let thumbnail = await Task.detached(priority: .utility) {
                SavedTripCoverSync.thumbnail(from: sourceData)
            }.value
            guard let data = thumbnail, !Task.isCancelled else { continue }
            let updated = SavedTripCoverRecovery.applying(
                tripID: candidate.tripID,
                expectedCloudIdentifier: candidate.cloudIdentifier,
                localIdentifier: localID,
                imageData: data,
                to: trips)
            if updated != trips {
                trips = updated
                changed = true
            }
        }
        if changed, persist() {
            Log.app.info("Saved trips: rebuilt portable cover cache on this device")
        } else {
            Log.app.debug("Saved trips: no portable covers were currently available")
        }
        #endif
    }
}

private extension JSONEncoder {
    static var mapsake: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var mapsake: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
