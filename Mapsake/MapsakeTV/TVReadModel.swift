import Foundation
import Observation
import OSLog

/// Decodes existing configuration records into disposable presentation values. No saves or repair.
struct TVSavedTrip: Decodable, Identifiable {
    let id: UUID
    let stopIDs: [UUID]
    let title: String
    let notes: String
    let startDate: Date?
    let endDate: Date?
    let independentDates: Bool?
    let coverImageData: Data?
    let coverIsPresent: Bool?
    let coverAssetCloudID: String?
    let hiddenFromHistory: Bool?
    let excludedStopIDs: [UUID]?
    let createdAt: Date
    let updatedAt: Date

    var input: CrossPlatformSavedTripInput {
        CrossPlatformSavedTripInput(id: id, stopIDs: stopIDs, title: title,
            startDate: startDate, endDate: endDate, isHiddenFromHistory: hiddenFromHistory == true,
            excludedStopIDs: excludedStopIDs ?? [], createdAt: createdAt, updatedAt: updatedAt,
            independentDates: independentDates == true,
            additionalPresentationRichness: (notes.isEmpty ? 0 : 8) + (coverAssetCloudID == nil ? 0 : 4))
    }
}

@MainActor @Observable
final class TVReadModel {
    private(set) var savedTrips: [UUID: TVSavedTrip] = [:]
    private(set) var trips: [CrossPlatformTripSummary] = []
    private(set) var lastLoaded: Date?
    private(set) var unreadableRecords = 0
    private(set) var achievementItems: [Achievement] = []
    private(set) var maplight = MaplightCoverageSnapshot.empty
    private(set) var excludeLivedMemories = false

    func refresh(marks: [PlaceMark], records: [SyncedConfigurationRecord]) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var saved: [UUID: TVSavedTrip] = [:]
        var failures = 0
        let grouped = Dictionary(grouping: records.filter { $0.key.hasPrefix("trip:") }, by: \.key)
        for candidates in grouped.values {
            guard let record = candidates.sorted(by: Self.preferred).first, !record.isDeleted else { continue }
            guard let payload = record.payload, let trip = try? decoder.decode(TVSavedTrip.self, from: payload) else {
                failures += 1
                // Keep the last readable value while a partial CloudKit payload arrives.
                // Tombstones above still remove a deleted trip immediately.
                if let id = UUID(uuidString: String(record.key.dropFirst("trip:".count))),
                   let previous = savedTrips[id] { saved[id] = previous }
                continue
            }
            saved[trip.id] = trip
        }
        savedTrips = saved
        trips = CrossPlatformExperienceProjection.recentTrips(from: marks, savedTrips: saved.values.map(\.input))
        unreadableRecords = failures
        excludeLivedMemories = false
        if let record = records.filter({ $0.key == "settings:features" }).sorted(by: Self.preferred).first,
           !record.isDeleted, let payload = record.payload,
           let value = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] {
            excludeLivedMemories = value["memoryExcludeLived"] as? Bool ?? false
        }
        lastLoaded = .now
        Log.app.info("tvOS read projection: \(marks.count) places, \(self.trips.count) trips, \(failures) unreadable records")
        if failures > 0 { Log.app.error("tvOS could not decode \(failures) saved trip records") }
    }

    func refreshAchievements(marks: MarkController, appState: AppState,
                             photos: [PhotoSearchRecord], origins: [MaplightOrigin]) async {
        let input = marks.achievementExplorerInput(status: .visited)
        let evidence = photos.map { (id: $0.id, meta: $0.meta) }
        let radius = appState.maplightRadius, generation = appState.maplightGenerationID
        let worker = Task.detached(priority: .utility) {
            let discovery = AchievementExplorerEngine.evaluate(
                AchievementExplorerEngine.addingPhotos(evidence, to: input))
            let coverage = MaplightCoverageEngine.calculate(origins: origins, generationID: generation, radius: radius)
            return (discovery, coverage)
        }
        let (discovery, coverage) = await withTaskCancellationHandler {
            await worker.value
        } onCancel: { worker.cancel() }
        guard !Task.isCancelled else { return }
        maplight = coverage
        let items = Achievements.all(source: marks, appState: appState, trips: Trip.group(marks.marks),
                                     maplight: coverage, explorer: discovery)
        let dates = Dictionary(uniqueKeysWithValues: items.compactMap { achievement -> (String, Date)? in
            guard achievement.isUnlocked, let date = discovery.metrics[achievement.id]?.reachedAt else { return nil }
            return (achievement.id, date)
        })
        // Display evidence dates without stamping new unlock records on a read-only device.
        achievementItems = Achievements.withUnlockDates(items, dates)
    }

    static func years(_ marks: [PlaceMark]) -> [Int] {
        let calendar = Calendar.current
        var years = Set(marks.flatMap(\.presenceDays).map { calendar.component(.year, from: $0) })
        for mark in marks {
            guard let start = mark.startDate else { continue }
            let first = calendar.component(.year, from: min(start, mark.endDate ?? start))
            let last = calendar.component(.year, from: max(start, mark.endDate ?? start))
            guard last - first < 1_000 else { continue }
            years.formUnion(first...last)
        }
        return years.sorted(by: >)
    }

    static func overlaps(_ mark: PlaceMark, year: Int) -> Bool {
        let calendar = Calendar.current
        if mark.presenceDays.contains(where: { calendar.component(.year, from: $0) == year }) { return true }
        guard let start = mark.startDate else { return false }
        let end = mark.endDate ?? start
        return calendar.component(.year, from: min(start, end)) <= year
            && calendar.component(.year, from: max(start, end)) >= year
    }

    static func preferred(_ a: SyncedConfigurationRecord, _ b: SyncedConfigurationRecord) -> Bool {
        if a.isInitialSeed != b.isInitialSeed { return !a.isInitialSeed }
        if a.isInitialSeed, a.isDefaultValue != b.isDefaultValue { return !a.isDefaultValue }
        if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
        if a.isDeleted != b.isDeleted { return a.isDeleted }
        return a.id.uuidString > b.id.uuidString
    }

    func saved(_ trip: CrossPlatformTripSummary) -> TVSavedTrip? {
        UUID(uuidString: trip.id).flatMap { savedTrips[$0] }
    }

    func stops(_ trip: CrossPlatformTripSummary, marks: [PlaceMark]) -> [PlaceMark] {
        let byID = Dictionary(marks.map { ($0.id, $0) }, uniquingKeysWith: { a, b in
            a.updatedAt > b.updatedAt ? a : b
        })
        if let ids = trip.stopIDs { return ids.compactMap { byID[$0] } }
        return []
    }
}
