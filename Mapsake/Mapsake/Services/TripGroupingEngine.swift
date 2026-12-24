//
//  TripGroupingEngine.swift
//  Mapsake
//
//  Turns aggregate PlaceMarks into visit occurrences before grouping them into trips. Photo
//  imports intentionally keep one PlaceMark per place, so presence-day gaps and hierarchy
//  ancestors must be resolved here instead of treating each stored row as one literal stop.
//

import Foundation

struct TripVisitGroup {
    let stops: [PlaceMark]
    let start: Date
    let end: Date
    let primaryStopID: UUID?
}

enum TripGroupingEngine {
    /// Three or fewer calendar days between evidence belongs to one journey. Four calendar days
    /// means at least three complete days away and starts a new trip. This is presentation-only;
    /// the aggregate photo PlaceMark and all of its evidence days remain untouched.
    static let defaultGapDays = 3

    private struct Occurrence {
        let mark: PlaceMark
        let start: Date
        let end: Date
        let stableIDHigh: UInt64
        let stableIDLow: UInt64

        init(mark: PlaceMark, start: Date, end: Date) {
            self.mark = mark
            self.start = start
            self.end = end
            var bytes = mark.id.uuid
            (stableIDHigh, stableIDLow) = withUnsafeBytes(of: &bytes) { raw in
                (raw.loadUnaligned(fromByteOffset: 0, as: UInt64.self),
                 raw.loadUnaligned(fromByteOffset: 8, as: UInt64.self))
            }
        }
    }

    /// Manual marking stores one dated destination plus undated hierarchy ancestors. Keep those
    /// ancestors immutable and borrow the destination's occurrence only for All place levels UI.
    private struct UndatedHierarchy {
        var continents: [String: PlaceMark] = [:]
        var countries: [String: PlaceMark] = [:]
        var regions: [String: PlaceMark] = [:]

        init(_ marks: [PlaceMark]) {
            for mark in marks where mark.startDate == nil {
                switch mark.kind {
                case .continent:
                    if let code = mark.gazetteerID ?? mark.continentCode {
                        Self.insert(mark, key: Self.key(mark.statusRaw, code), into: &continents)
                    }
                case .country:
                    if let code = mark.countryISO2 ?? mark.gazetteerID {
                        Self.insert(mark, key: Self.key(mark.statusRaw, normalizedISO2(code)), into: &countries)
                    }
                case .region:
                    if let code = mark.regionCode ?? mark.gazetteerID {
                        Self.insert(mark, key: Self.key(mark.statusRaw, code), into: &regions)
                    }
                case .city, .airport, .custom:
                    continue
                }
            }
        }

        func expanding(_ occurrences: [Occurrence]) -> [Occurrence] {
            var result: [Occurrence] = []
            result.reserveCapacity(occurrences.count * 3)
            for occurrence in occurrences {
                let mark = occurrence.mark
                if mark.kind != .continent,
                   let code = mark.continentCode,
                   let ancestor = continents[Self.key(mark.statusRaw, code)] {
                    result.append(Occurrence(mark: ancestor, start: occurrence.start, end: occurrence.end))
                }
                if mark.kind != .continent, mark.kind != .country,
                   let code = mark.countryISO2,
                   let ancestor = countries[Self.key(mark.statusRaw, normalizedISO2(code))] {
                    result.append(Occurrence(mark: ancestor, start: occurrence.start, end: occurrence.end))
                }
                if (mark.kind == .city || mark.kind == .airport || mark.kind == .custom),
                   let code = mark.regionCode,
                   let ancestor = regions[Self.key(mark.statusRaw, code)] {
                    result.append(Occurrence(mark: ancestor, start: occurrence.start, end: occurrence.end))
                }
                result.append(occurrence)
            }
            return result
        }

        private static func key(_ status: String, _ code: String) -> String {
            "\(status)|\(code.uppercased())"
        }

        private static func insert(_ mark: PlaceMark, key: String,
                                   into values: inout [String: PlaceMark]) {
            guard let current = values[key] else {
                values[key] = mark
                return
            }
            // Stable selection prevents duplicate CloudKit rows from changing the displayed trip.
            if mark.id.uuidString < current.id.uuidString { values[key] = mark }
        }
    }

    static func group(_ marks: [PlaceMark], gapDays: Int = defaultGapDays,
                      includeHierarchy: Bool = false) -> [TripVisitGroup] {
        let undatedHierarchy = includeHierarchy ? UndatedHierarchy(marks) : nil
        var occurrences: [Occurrence] = []
        occurrences.reserveCapacity(marks.count)
        for mark in marks {
            appendOccurrences(for: mark, gapDays: gapDays, to: &occurrences)
        }
        // Keep the hot chronological sort identical to the original path, then stabilize only
        // equal-start runs. This avoids paying UUID comparisons across every 50k-row sort while
        // ensuring identical imported dates cannot jump between launches or devices.
        occurrences.sort { $0.start < $1.start }
        stabilizeEqualStarts(&occurrences)
        guard let first = occurrences.first else { return [] }

        var rawGroups: [[Occurrence]] = []
        var current = [first]
        var currentEnd = first.end
        let calendar = Calendar.current
        for occurrence in occurrences.dropFirst() {
            // Overlapping stops are already in the same trip. Only a positive gap
            // needs a calendar calculation for normal, nonnegative gap thresholds.
            let gap = occurrence.start <= currentEnd && gapDays >= 0 ? 0 :
                (calendar.dateComponents([.day], from: currentEnd, to: occurrence.start).day ?? .max)
            if gap <= gapDays {
                current.append(occurrence)
                currentEnd = max(currentEnd, occurrence.end)
            } else {
                rawGroups.append(current)
                current = [occurrence]
                currentEnd = occurrence.end
            }
        }
        rawGroups.append(current)

        var groups: [TripVisitGroup] = []
        groups.reserveCapacity(rawGroups.count)
        for rawGroup in rawGroups {
            let presented = undatedHierarchy?.expanding(rawGroup) ?? rawGroup
            if let group = makeGroup(presented, includeHierarchy: includeHierarchy) {
                groups.append(group)
            }
        }
        return groups.sorted { $0.start > $1.start }
    }

    /// Stable ordering for equal timestamps keeps imported same-day stops from jumping between
    /// launches or devices. This changes presentation only and never rewrites a PlaceMark.
    private static func stabilizeEqualStarts(_ occurrences: inout [Occurrence]) {
        var lower = 0
        while lower < occurrences.count {
            var upper = lower + 1
            while upper < occurrences.count,
                  occurrences[upper].start == occurrences[lower].start {
                upper += 1
            }
            if upper - lower > 1 {
                occurrences[lower..<upper].sort {
                    if $0.end != $1.end { return $0.end < $1.end }
                    if $0.stableIDHigh != $1.stableIDHigh {
                        return $0.stableIDHigh < $1.stableIDHigh
                    }
                    return $0.stableIDLow < $1.stableIDLow
                }
            }
            lower = upper
        }
    }

    /// One stored photo place may represent years of repeat visits. Split only when its presence
    /// days contain a real gap; otherwise retain the explicit date range supplied by manual/file
    /// imports, including long ranges whose presence-day expansion was intentionally capped.
    private static func appendOccurrences(for mark: PlaceMark, gapDays: Int,
                                          to output: inout [Occurrence]) {
        // Older photo/import rows can retain their exact evidence days even when a prior sync did
        // not populate the denormalized start/end fields. Travel History is a read-only projection,
        // so recover the occurrence from those days without repairing or rewriting the PlaceMark.
        guard let explicitStart = mark.startDate ?? mark.presenceDays.min() else { return }
        let explicitEnd = max(
            explicitStart,
            mark.endDate ?? mark.presenceDays.max() ?? explicitStart
        )
        // Reading a SwiftData transformable array for every normal one-day stop dominates timeline
        // cost. Only a long aggregate can contain visit windows that need splitting.
        let splitThreshold = Double(gapDays) * 86_400
        guard explicitEnd.timeIntervalSince(explicitStart) > splitThreshold, !mark.hasVisitRange else {
            output.append(Occurrence(mark: mark, start: explicitStart, end: explicitEnd))
            return
        }
        // Transformable arrays are decoded on access. Cache the result once for long aggregates,
        // and avoid Set/sort allocation for the common one-photo repeat visit.
        let recordedDays = mark.presenceDays
        guard !recordedDays.isEmpty else {
            output.append(Occurrence(mark: mark, start: explicitStart, end: explicitEnd))
            return
        }
        let days = recordedDays.count == 1 ? recordedDays : Array(Set(recordedDays)).sorted()
        guard let firstDay = days.first else { return }

        var windows: [(start: Date, end: Date)] = []
        var start = firstDay
        var end = firstDay
        for day in days.dropFirst() {
            let gap = Calendar.current.dateComponents([.day], from: end, to: day).day ?? .max
            if gap <= gapDays {
                end = max(end, day)
            } else {
                windows.append((start, end))
                start = day
                end = day
            }
        }
        windows.append((start, end))

        // A legacy/imported mark may predate exact presence-day tracking. If a later photo import
        // adds evidence for the same city, merge correctly keeps the one durable PlaceMark and
        // widens its denormalized range. Treating that sparse evidence as one literal range makes
        // every journey between the two visits appear inside the older trip. Preserve the original
        // endpoint as a read-only occurrence, then present the newer evidence separately.
        let leadingGap = Calendar.current.dateComponents(
            [.day], from: explicitStart, to: firstDay
        ).day ?? 0
        if leadingGap > gapDays {
            output.append(Occurrence(mark: mark, start: explicitStart, end: explicitStart))
        } else if windows.count == 1 {
            // Long manual/file-import ranges intentionally cap expanded presence days. When the
            // evidence begins with the explicit start, retain the user's complete supplied range.
            output.append(Occurrence(mark: mark, start: explicitStart, end: explicitEnd))
            return
        }
        for window in windows {
            output.append(Occurrence(mark: mark, start: window.start, end: window.end))
        }
    }

    private static func makeGroup(_ occurrences: [Occurrence],
                                  includeHierarchy: Bool) -> TripVisitGroup? {
        // Ancestor rows may be hidden from the card, but their photo/import date range still
        // describes the journey. Capture the complete window before suppressing redundant rows.
        guard let firstOccurrence = occurrences.first else { return nil }
        var groupStart = firstOccurrence.start
        var groupEnd = firstOccurrence.end
        var unmatchedContinents = Set<String>()
        var unmatchedCountries = Set<String>()
        var unmatchedRegions = Set<String>()
        for occurrence in occurrences {
            switch occurrence.mark.kind {
            case .continent:
                if let key = occurrence.mark.gazetteerID?.uppercased() {
                    unmatchedContinents.insert(key)
                }
            case .country:
                if let key = occurrence.mark.countryISO2 ?? occurrence.mark.gazetteerID {
                    unmatchedCountries.insert(normalizedISO2(key))
                }
            case .region:
                if let key = occurrence.mark.regionCode ?? occurrence.mark.gazetteerID {
                    unmatchedRegions.insert(key.uppercased())
                }
            case .city, .airport, .custom:
                break
            }
        }

        let ancestorContinents = unmatchedContinents
        let ancestorCountries = unmatchedCountries
        let ancestorRegions = unmatchedRegions
        for occurrence in occurrences {
            if !unmatchedContinents.isEmpty, occurrence.mark.kind != .continent,
               let key = occurrence.mark.continentCode?.uppercased() {
                unmatchedContinents.remove(key)
            }
            if !unmatchedCountries.isEmpty,
               occurrence.mark.kind != .continent && occurrence.mark.kind != .country,
               let key = occurrence.mark.countryISO2.map(normalizedISO2) {
                unmatchedCountries.remove(key)
            }
            if !unmatchedRegions.isEmpty,
               (occurrence.mark.kind == .city || occurrence.mark.kind == .airport),
               let key = occurrence.mark.regionCode?.uppercased() {
                unmatchedRegions.remove(key)
            }
        }
        let matchedContinents = ancestorContinents.subtracting(unmatchedContinents)
        let matchedCountries = ancestorCountries.subtracting(unmatchedCountries)
        let matchedRegions = ancestorRegions.subtracting(unmatchedRegions)

        var seen = Set<UUID>()
        var seenLogicalOccurrences = Set<String>()
        var stops: [PlaceMark] = []
        var primary: Occurrence?
        var primaryRank = Int.max
        var primaryDuration = -Double.infinity
        var primaryPhotoCount = Int.min
        var primaryStart = Date.distantFuture
        var primaryGazetteerID = ""
        var primaryName = ""
        var primaryID = ""
        for candidate in occurrences {
            groupStart = min(groupStart, candidate.start)
            groupEnd = max(groupEnd, candidate.end)
            let mark = candidate.mark
            let kind = mark.kind
            let redundant: Bool
            if !includeHierarchy {
                switch kind {
                case .continent:
                    redundant = mark.gazetteerID
                        .map { matchedContinents.contains($0.uppercased()) } ?? false
                case .country:
                    redundant = (mark.countryISO2 ?? mark.gazetteerID)
                        .map { matchedCountries.contains(normalizedISO2($0)) } ?? false
                case .region:
                    redundant = (mark.regionCode ?? mark.gazetteerID)
                        .map { matchedRegions.contains($0.uppercased()) } ?? false
                case .city, .airport, .custom:
                    redundant = false
                }
            } else {
                redundant = false
            }
            guard !redundant else { continue }
            let logicalID = mark.gazetteerID ?? "\(mark.name.lowercased())|\(mark.countryISO2 ?? "")|\(mark.regionCode ?? "")"
            let logicalOccurrence = "\(mark.kindRaw)|\(mark.statusRaw)|\(logicalID)|\(candidate.start.timeIntervalSinceReferenceDate)|\(candidate.end.timeIntervalSinceReferenceDate)"
            if seen.insert(mark.id).inserted, seenLogicalOccurrences.insert(logicalOccurrence).inserted {
                stops.append(mark)
                let rank = specificityRank(kind)
                let duration = candidate.end.timeIntervalSince(candidate.start)
                let photoCount = mark.photoCount
                var better = primary == nil
                    || rank < primaryRank
                    || (rank == primaryRank && duration > primaryDuration)
                    || (rank == primaryRank && duration == primaryDuration
                        && photoCount > primaryPhotoCount)
                    || (rank == primaryRank && duration == primaryDuration
                        && photoCount == primaryPhotoCount && candidate.start < primaryStart)
                if !better, rank == primaryRank, duration == primaryDuration,
                   photoCount == primaryPhotoCount, candidate.start == primaryStart {
                    let gazetteerID = mark.gazetteerID ?? ""
                    better = gazetteerID < primaryGazetteerID
                        || (gazetteerID == primaryGazetteerID && mark.name < primaryName)
                        || (gazetteerID == primaryGazetteerID && mark.name == primaryName
                            && mark.id.uuidString < primaryID)
                }
                if better {
                    primary = candidate
                    primaryRank = rank
                    primaryDuration = duration
                    primaryPhotoCount = photoCount
                    primaryStart = candidate.start
                    primaryGazetteerID = mark.gazetteerID ?? ""
                    primaryName = mark.name
                    primaryID = mark.id.uuidString
                }
            }
        }
        guard !stops.isEmpty else { return nil }
        return TripVisitGroup(
            stops: stops,
            start: groupStart,
            end: groupEnd,
            primaryStopID: primary?.mark.id
        )
    }

    /// Prefer a meaningful destination over a transit/ancestor row, then the longest and richest
    /// visit. Final stable keys make the same imported data choose the same title on every device.
    static func primaryStop(in stops: [PlaceMark]) -> PlaceMark? {
        guard let first = stops.first else { return nil }
        var best = first
        for candidate in stops.dropFirst() where isPreferred(candidate, over: best) {
            best = candidate
        }
        return best
    }

    private static func isPreferred(_ lhs: PlaceMark, over rhs: PlaceMark) -> Bool {
        let lhsStart = lhs.startDate ?? .distantFuture
        let rhsStart = rhs.startDate ?? .distantFuture
        return isPreferred(
            lhs, start: lhsStart, end: max(lhsStart, lhs.endDate ?? lhsStart),
            over: rhs, start: rhsStart, end: max(rhsStart, rhs.endDate ?? rhsStart)
        )
    }

    private static func isPreferred(
        _ lhs: PlaceMark, start lhsStart: Date, end lhsEnd: Date,
        over rhs: PlaceMark, start rhsStart: Date, end rhsEnd: Date
    ) -> Bool {
        let lhsRank = specificityRank(lhs.kind)
        let rhsRank = specificityRank(rhs.kind)
        if lhsRank != rhsRank { return lhsRank < rhsRank }
        let lhsDuration = lhsEnd.timeIntervalSince(lhsStart)
        let rhsDuration = rhsEnd.timeIntervalSince(rhsStart)
        if lhsDuration != rhsDuration { return lhsDuration > rhsDuration }
        if lhs.photoCount != rhs.photoCount { return lhs.photoCount > rhs.photoCount }
        if lhsStart != rhsStart { return lhsStart < rhsStart }
        let lhsGazetteerID = lhs.gazetteerID ?? ""
        let rhsGazetteerID = rhs.gazetteerID ?? ""
        if lhsGazetteerID != rhsGazetteerID { return lhsGazetteerID < rhsGazetteerID }
        if lhs.name != rhs.name { return lhs.name < rhs.name }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func specificityRank(_ kind: PlaceKind) -> Int {
        switch kind {
        case .city, .custom: 0
        case .airport: 1
        case .region: 2
        case .country: 3
        case .continent: 4
        }
    }
}
