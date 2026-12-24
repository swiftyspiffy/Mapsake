//
//  CrossPlatformExperienceProjection.swift
//  Mapsake
//
//  Bounded, read-only summaries for companion experiences. Apple Watch, Apple TV, iMessage,
//  widgets, App Intents, iPad, and Mac consume value copies from here instead of reimplementing
//  travel grouping or touching SwiftData records in another process.
//

import Foundation

nonisolated struct CrossPlatformTripSummary: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let startDate: Date
    let endDate: Date
    let stopNames: [String]
    let countryISO2: [String]
    let photoCount: Int
    /// Exact projected membership for read-only drill-downs. Optional for older companion payloads.
    var stopIDs: [UUID]? = nil
}

nonisolated struct CrossPlatformFeaturedPlaceSummary: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let countryISO2: String?
    let status: String
    let startDate: Date?
    let endDate: Date?
}

nonisolated struct CrossPlatformExperienceSnapshot: Codable, Equatable, Sendable {
    let recentTrips: [CrossPlatformTripSummary]
    let featuredPlaces: [CrossPlatformFeaturedPlaceSummary]

    /// Pure value enrichment can run on a utility executor. No SwiftData model crosses actors.
    func countingPhotos(_ assets: [TripPhotoAsset]) -> Self {
        Log.measure("platform.photoCounts") { countingPhotosImpl(assets) }
    }

    private func countingPhotosImpl(_ assets: [TripPhotoAsset]) -> Self {
        let windows = recentTrips.map {
            TripPhotoCountWindow(id: $0.id, startDate: $0.startDate, endDate: $0.endDate)
        }
        let counts = TripPhotoCountProjection.counts(windows: windows, photoAssets: assets)
        return Self(recentTrips: recentTrips.map {
            CrossPlatformTripSummary(id: $0.id, title: $0.title, startDate: $0.startDate,
                endDate: $0.endDate, stopNames: $0.stopNames, countryISO2: $0.countryISO2,
                photoCount: counts[$0.id, default: 0], stopIDs: $0.stopIDs)
        }, featuredPlaces: featuredPlaces)
    }
}

/// One trip interval used to count distinct cached photo assets. It deliberately carries no
/// `PlaceMark` or `SavedTrip` reference, so companion exports cannot mutate either source.
nonisolated struct TripPhotoCountWindow: Equatable, Sendable {
    let id: String
    let startDate: Date
    let endDate: Date
}

nonisolated struct TripPhotoAsset: Equatable, Sendable {
    let id: String
    let date: Date?
}

/// Immutable trip presentation copied by the iPhone app before companion export. Keeping this
/// value type here lets tvOS and watchOS share the projection without linking the iOS-only trip
/// store, SwiftData, PhotoKit, or photo-cache implementation.
nonisolated struct CrossPlatformSavedTripInput: Equatable, Sendable {
    let id: UUID
    let stopIDs: [UUID]
    let title: String
    let startDate: Date?
    let endDate: Date?
    let isHiddenFromHistory: Bool
    let excludedStopIDs: [UUID]
    let createdAt: Date
    let updatedAt: Date
    var independentDates: Bool = false
    /// Non-title richness lets companion presentation select the same retained legacy copy as
    /// the phone, without sending handwritten notes or image bytes to companion renderers.
    var additionalPresentationRichness: Int = 0

    var excludedStopIDSet: Set<UUID> { Set(excludedStopIDs) }
}

#if os(iOS)
extension TripPhotoAsset {
    init(id: String, meta: PhotoMeta) {
        self.init(id: id, date: meta.date)
    }
}

extension CrossPlatformSavedTripInput {
    init(_ trip: SavedTrip) {
        self.init(
            id: trip.id, stopIDs: trip.stopIDs, title: trip.title,
            startDate: trip.startDate, endDate: trip.endDate,
            isHiddenFromHistory: trip.isHiddenFromHistory,
            excludedStopIDs: trip.excludedStopIDs ?? [],
            createdAt: trip.createdAt, updatedAt: trip.updatedAt,
            independentDates: trip.independentDates == true,
            additionalPresentationRichness: (trip.notes.isEmpty ? 0 : 8)
                + (trip.coverAssetCloudID == nil ? 0 : 4) + (trip.coverPosition == nil ? 0 : 2))
    }
}
#endif

nonisolated enum SavedTripPresentationPolicy {
    static func identity(id: UUID, stopIDs: [UUID], start: Date?, end: Date?, independent: Bool) -> String {
        if independent || stopIDs.isEmpty { return "explicit:\(id.uuidString)" }
        func day(_ date: Date?) -> String {
            date.map { String(Int($0.timeIntervalSinceReferenceDate / 86_400)) } ?? "nil"
        }
        return "\(Set(stopIDs).map(\.uuidString).sorted().joined(separator: ","))|\(day(start))|\(day(end))"
    }
}

/// Counts each asset identifier once per matching trip interval. Binary range counts avoid
/// multiplying every photo by every overlapping trip, including long-lived legacy intervals.
nonisolated enum TripPhotoCountProjection {
    static func counts(
        windows: [TripPhotoCountWindow],
        photoAssets: [TripPhotoAsset],
        calendar: Calendar = .current
    ) -> [String: Int] {
        struct Interval {
            let id: String
            let lower: Date
            let upper: Date
        }
        var intervalByID: [String: Interval] = [:]
        for window in windows {
            let lower = calendar.startOfDay(for: min(window.startDate, window.endDate))
            let lastDay = calendar.startOfDay(for: max(window.startDate, window.endDate))
            let upper = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay
            let candidate = Interval(id: window.id, lower: lower, upper: upper)
            if let current = intervalByID[window.id],
               (current.lower < candidate.lower
                || (current.lower == candidate.lower && current.upper <= candidate.upper)) {
                continue
            }
            intervalByID[window.id] = candidate
        }
        // Duplicate sidecar identifiers have existed in old CloudKit snapshots. Treat them as one
        // presentation window instead of using Dictionary(uniqueKeysWithValues:), which traps.
        var result: [String: Int] = [:]
        for window in windows { result[window.id] = 0 }
        guard !intervalByID.isEmpty, !photoAssets.isEmpty else { return result }

        // PhotoMetadataStore is already unique by asset id. Keep this defensive dedupe for older
        // snapshots and tests assembled from multiple sources, choosing the newest valid metadata.
        var dateByAsset: [String: Date] = [:]
        dateByAsset.reserveCapacity(photoAssets.count)
        for asset in photoAssets {
            guard let date = asset.date else { continue }
            if let current = dateByAsset[asset.id], current >= date { continue }
            dateByAsset[asset.id] = date
        }
        let dates = dateByAsset.values.sorted()
        func lowerBound(_ date: Date) -> Int {
            var lower = 0
            var upper = dates.count
            while lower < upper {
                let middle = lower + (upper - lower) / 2
                if dates[middle] < date { lower = middle + 1 }
                else { upper = middle }
            }
            return lower
        }
        for interval in intervalByID.values {
            result[interval.id] = max(0, lowerBound(interval.upper) - lowerBound(interval.lower))
        }
        return result
    }
}

@MainActor
enum CrossPlatformExperienceProjection {
    static let presentationVersion = 3
    static let maximumFeaturedPlaces = 64

    #if os(iOS)
    /// Export the actual Travel History presentation instead of rebuilding trips independently.
    /// This is read-only: partially synced sidecars, excluded stops and overlapping legacy visits
    /// follow the phone's rules without merging or deleting any user's saved trips.
    static func phoneSnapshot(from marks: [PlaceMark], savedTrips: [SavedTrip]) -> CrossPlatformExperienceSnapshot {
        Log.measure("platform.snapshotProjection") {
            let trips = Trip.assemble(marks: marks.filter { $0.status != .next }, savedTrips: savedTrips)
            return CrossPlatformExperienceSnapshot(recentTrips: trips.map { trip in
                CrossPlatformTripSummary(id: trip.id, title: trip.title,
                    startDate: trip.start, endDate: trip.end,
                    stopNames: stableUnique(trip.stops.map(\.name), limit: 5),
                    countryISO2: stableUnique(trip.stops.compactMap(\.countryISO2).map(normalizedISO2)),
                    photoCount: trip.stops.map(\.photoCount).max() ?? 0,
                    stopIDs: trip.stops.map(\.id))
            }, featuredPlaces: featuredPlaces(from: marks))
        }
    }
    #endif

    static func snapshot(
        from marks: [PlaceMark], savedTrips: [CrossPlatformSavedTripInput] = [],
        photoAssets: [TripPhotoAsset]? = nil
    ) -> CrossPlatformExperienceSnapshot {
        Log.measure("platform.snapshotProjection") {
            CrossPlatformExperienceSnapshot(
                recentTrips: recentTrips(
                    from: marks, savedTrips: savedTrips, photoAssets: photoAssets),
                featuredPlaces: featuredPlaces(from: marks)
            )
        }
    }

    /// Recent automatic trip groups. The projection intentionally copies only presentation data,
    /// and never saves, merges, repairs, or normalizes the underlying marks.
    static func recentTrips(
        from marks: [PlaceMark], savedTrips: [CrossPlatformSavedTripInput] = [],
        photoAssets: [TripPhotoAsset]? = nil,
        limit: Int? = nil
    ) -> [CrossPlatformTripSummary] {
        if let limit, limit <= 0 { return [] }
        // A future Next destination is planning data, not travel history. Keep it available in the
        // dedicated Next projection without allowing it to become a misleading "recent journey".
        let journeyMarks = marks.filter { $0.status != .next }
        let marksByID = Dictionary(
            journeyMarks.map { ($0.id, $0) }, uniquingKeysWith: { current, candidate in
                candidate.updatedAt > current.updatedAt ? candidate : current
            })
        let portableSaved = coalescingEquivalentTrips(coalescingDuplicateTripIDs(savedTrips))
        let automaticGroups = TripGroupingEngine.group(journeyMarks)
        // Claim an occurrence, not every journey containing a durable place UUID. One city can
        // contain presence days from many years, and saving its spring trip must not hide summer.
        let claimedStopIDs = Set(portableSaved.flatMap(\.stopIDs))
        let matches = matchingGroups(
            groups: automaticGroups, savedTrips: portableSaved)
        let claimedGroupIndices = Set(matches.values)
        var projected: [CrossPlatformTripSummary] = portableSaved.compactMap { saved in
            guard !saved.isHiddenFromHistory else { return nil }
            let excluded = saved.excludedStopIDSet
            var stops = saved.stopIDs.compactMap { marksByID[$0] }
                .filter { !excluded.contains($0.id) }
            if let index = matches[saved.id] {
                var included = Set(stops.map(\.id))
                for stop in automaticGroups[index].stops
                where !excluded.contains(stop.id)
                    && (!claimedStopIDs.contains(stop.id) || saved.stopIDs.contains(stop.id))
                    && included.insert(stop.id).inserted {
                    stops.append(stop)
                }
            }
            let start = saved.startDate
                ?? stops.compactMap(\.startDate).min()
            let end = saved.endDate
                ?? stops.compactMap { $0.endDate ?? $0.startDate }.max()
            guard let start, let end else { return nil }
            let primary = TripGroupingEngine.primaryStop(in: stops)
            return CrossPlatformTripSummary(
                id: saved.id.uuidString,
                title: saved.title.isEmpty
                    ? suggestedTitle(stops: stops, primary: primary) : saved.title,
                startDate: start,
                endDate: end,
                stopNames: stableUnique(stops.map(\.name), limit: 5),
                countryISO2: stableUnique(stops.compactMap(\.countryISO2).map(normalizedISO2)),
                photoCount: stops.map(\.photoCount).max() ?? 0, stopIDs: stops.map(\.id))
        }

        projected.append(contentsOf: automaticGroups.enumerated()
            .filter { !claimedGroupIndices.contains($0.offset) }
            .compactMap { _, group in
                guard let primary = group.primaryStopID.flatMap({ id in
                    group.stops.first(where: { $0.id == id })
                }) ?? TripGroupingEngine.primaryStop(in: group.stops) else { return nil }
                let names = stableUnique(group.stops.map(\.name), limit: 5)
                let countries = stableUnique(group.stops.compactMap(\.countryISO2).map(normalizedISO2))
                let timestamp = Int(group.start.timeIntervalSinceReferenceDate)
                return CrossPlatformTripSummary(
                    id: "\(primary.id.uuidString):\(timestamp)",
                    title: primary.name,
                    startDate: group.start,
                    endDate: group.end,
                    stopNames: names,
                    countryISO2: countries,
                    // Country, region, city, and airport rows can all represent the same photos.
                    // One hierarchy level is a safe fallback when the per-asset cache is absent.
                    photoCount: group.stops.map(\.photoCount).max() ?? 0,
                    stopIDs: group.stops.map(\.id)
                )
            })
        projected.sort {
            if $0.startDate != $1.startDate { return $0.startDate > $1.startDate }
            return $0.id < $1.id
        }
        var selected = limit.map { Array(projected.prefix($0)) } ?? projected
        if let photoAssets {
            let windows = selected.map {
                TripPhotoCountWindow(
                    id: $0.id, startDate: $0.startDate, endDate: $0.endDate)
            }
            let exact = TripPhotoCountProjection.counts(
                windows: windows, photoAssets: photoAssets)
            selected = selected.map { trip in
                CrossPlatformTripSummary(
                    id: trip.id, title: trip.title,
                    startDate: trip.startDate, endDate: trip.endDate,
                    stopNames: trip.stopNames, countryISO2: trip.countryISO2,
                    photoCount: exact[trip.id] ?? 0, stopIDs: trip.stopIDs)
            }
        }
        return selected
    }

    /// A legacy saved sidecar can refer to a manual/import row while a later photo rebuild creates
    /// a second presentation row with a different UUID for the same journey. Claim that automatic
    /// row only for a one-to-one interval match. Any ambiguity remains visible rather than risking
    /// the loss of a distinct journey from Watch, TV, widgets, or Spotlight.
    private static func matchingGroups(
        groups: [TripVisitGroup], savedTrips: [CrossPlatformSavedTripInput]
    ) -> [UUID: Int] {
        guard !savedTrips.isEmpty else { return [:] }
        var matches: [UUID: Int] = [:]
        var consumedGroups = Set<Int>()
        var groupsByStop: [UUID: [Int]] = [:]
        for (index, group) in groups.enumerated() {
            for stop in group.stops { groupsByStop[stop.id, default: []].append(index) }
        }
        for saved in savedTrips {
            var overlap: [Int: Int] = [:]
            for id in Set(saved.stopIDs) {
                for index in groupsByStop[id] ?? [] {
                    guard !consumedGroups.contains(index) else { continue }
                    if let start = saved.startDate, let end = saved.endDate {
                        let calendar = Calendar.current
                        let group = groups[index]
                        guard calendar.startOfDay(for: start) <= calendar.startOfDay(for: group.end),
                              calendar.startOfDay(for: group.start) <= calendar.startOfDay(for: end)
                        else { continue }
                    }
                    overlap[index, default: 0] += 1
                }
            }
            func distance(_ index: Int) -> TimeInterval {
                let group = groups[index]
                return (saved.startDate.map { abs($0.timeIntervalSince(group.start)) } ?? 0)
                    + (saved.endDate.map { abs($0.timeIntervalSince(group.end)) } ?? 0)
            }
            matches[saved.id] = overlap.keys.sorted {
                if overlap[$0] != overlap[$1] { return overlap[$0, default: 0] > overlap[$1, default: 0] }
                let a = distance($0), b = distance($1)
                return a == b ? groups[$0].start > groups[$1].start : a < b
            }.first
            if let index = matches[saved.id] { consumedGroups.insert(index) }
        }
        let stronglyClaimed = Set(matches.values)
        let unmatched = savedTrips.filter {
            matches[$0.id] == nil && !$0.independentDates && $0.excludedStopIDs.isEmpty
                && $0.startDate != nil && $0.endDate != nil
        }
        guard !unmatched.isEmpty else { return matches }
        struct IntervalKey: Hashable { let start: Date; let end: Date }
        let calendar = Calendar.current
        func key(_ start: Date, _ end: Date) -> IntervalKey {
            IntervalKey(start: calendar.startOfDay(for: min(start, end)),
                        end: calendar.startOfDay(for: max(start, end)))
        }
        // Normalize each interval once. Comparing every orphan against every automatic trip
        // multiplies calendar/time-zone work for users with decades of saved travel history.
        let groupsByInterval = Dictionary(grouping: groups.indices.filter {
            !stronglyClaimed.contains($0)
        }) { key(groups[$0].start, groups[$0].end) }
        var candidatesBySaved: [UUID: [Int]] = [:]
        var claimersByGroup: [Int: [UUID]] = [:]
        for saved in unmatched {
            guard let start = saved.startDate, let end = saved.endDate else { continue }
            let candidates = groupsByInterval[key(start, end)] ?? []
            candidatesBySaved[saved.id] = candidates
            for candidate in candidates { claimersByGroup[candidate, default: []].append(saved.id) }
        }
        for (savedID, candidates) in candidatesBySaved where candidates.count == 1 {
            let index = candidates[0]
            if claimersByGroup[index]?.count == 1 { matches[savedID] = index }
        }
        return matches
    }

    private static func coalescingEquivalentTrips(
        _ values: [CrossPlatformSavedTripInput]
    ) -> [CrossPlatformSavedTripInput] {
        func richness(_ trip: CrossPlatformSavedTripInput) -> Int {
            (trip.title.isEmpty ? 0 : 8) + trip.additionalPresentationRichness + trip.excludedStopIDSet.count
        }
        return Dictionary(grouping: values) {
            SavedTripPresentationPolicy.identity(id: $0.id, stopIDs: $0.stopIDs,
                start: $0.startDate, end: $0.endDate, independent: $0.independentDates)
        }.values.compactMap { group in
            group.sorted {
                if richness($0) != richness($1) { return richness($0) > richness($1) }
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
                return $0.id.uuidString < $1.id.uuidString
            }.first
        }.sorted {
            if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private static func coalescingDuplicateTripIDs(
        _ values: [CrossPlatformSavedTripInput]
    ) -> [CrossPlatformSavedTripInput] {
        Dictionary(grouping: values, by: \.id).values.map { group in
            let ordered = group.sorted {
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
                return $0.createdAt > $1.createdAt
            }
            let newest = ordered[0]
            let title = ordered.first(where: { !$0.title.isEmpty })?.title ?? ""
            return CrossPlatformSavedTripInput(
                id: newest.id, stopIDs: newest.stopIDs, title: title,
                startDate: newest.startDate, endDate: newest.endDate,
                isHiddenFromHistory: newest.isHiddenFromHistory,
                excludedStopIDs: newest.excludedStopIDs.filter(newest.stopIDs.contains),
                createdAt: ordered.map(\.createdAt).min() ?? newest.createdAt,
                updatedAt: newest.updatedAt, independentDates: newest.independentDates,
                additionalPresentationRichness: newest.additionalPresentationRichness)
        }
    }

    /// Marks created from the bundled Parks & Heritage catalog carry a stable `destination:` id.
    /// Keep separate lenses, but collapse duplicate CloudKit rows deterministically for display.
    static func featuredPlaces(
        from marks: [PlaceMark], limit: Int = 64
    ) -> [CrossPlatformFeaturedPlaceSummary] {
        guard limit > 0 else { return [] }
        var newestByKey: [String: PlaceMark] = [:]
        for mark in marks {
            guard let rawID = mark.gazetteerID, rawID.hasPrefix("destination:") else { continue }
            let key = "\(rawID)|\(mark.statusRaw)"
            guard let current = newestByKey[key] else {
                newestByKey[key] = mark
                continue
            }
            if mark.updatedAt > current.updatedAt
                || (mark.updatedAt == current.updatedAt && mark.id.uuidString < current.id.uuidString) {
                newestByKey[key] = mark
            }
        }
        return newestByKey.values
            .sorted {
                let lhs = $0.startDate ?? $0.updatedAt
                let rhs = $1.startDate ?? $1.updatedAt
                if lhs != rhs { return lhs > rhs }
                if $0.name != $1.name {
                    return $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }
                return $0.id.uuidString < $1.id.uuidString
            }
            .prefix(min(limit, maximumFeaturedPlaces))
            .map {
                CrossPlatformFeaturedPlaceSummary(
                    id: "\($0.gazetteerID ?? $0.id.uuidString)|\($0.statusRaw)",
                    name: $0.name,
                    countryISO2: $0.countryISO2.map(normalizedISO2),
                    status: $0.statusRaw,
                    startDate: $0.startDate,
                    endDate: $0.endDate
                )
            }
    }

    private static func stableUnique(_ values: [String], limit: Int = .max) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(min(values.count, limit))
        for value in values where !value.isEmpty && result.count < limit {
            if seen.insert(value).inserted { result.append(value) }
        }
        return result
    }

    private static func suggestedTitle(stops: [PlaceMark], primary: PlaceMark?) -> String {
        guard let primary else { return String(localized: "Untitled trip") }
        if stops.count == 1 { return primary.name }
        if stops.count == 2 {
            let other = stops.first { $0.id != primary.id } ?? stops[0]
            return "\(primary.name) & \(other.name)"
        }
        return String(localized: "\(primary.name) and \(stops.count - 1) more")
    }
}
