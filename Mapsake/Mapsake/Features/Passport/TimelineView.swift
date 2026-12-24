//
//  TimelineView.swift
//  Mapsake
//
//  A chronological trip journal. Dated visits are grouped automatically, then become stable,
//  editable trips as soon as the user customizes, splits, or merges one.
//

import SwiftUI

private extension PlaceMark {
    var tripCountryCode: String? {
        guard let countryISO2 else { return nil }
        let normalized = normalizedISO2(countryISO2)
        if normalized.count == 2, GazetteerService.shared.country(iso2: normalized) != nil {
            return normalized
        }
        // Older flat-file imports stored the country name in this field before the generic Manage
        // Data importer was wired through the resolver. Keep those existing visits readable too.
        return GazetteerService.shared.countryISO2(forName: countryISO2)
    }

    func tripCountryName(locale: Locale) -> String? {
        guard let code = tripCountryCode else { return nil }
        let gazetteerName = GazetteerService.shared.countryName(forISO2: code)
        let localizedName = locale.localizedString(forRegionCode: code)
        if locale.language.languageCode?.identifier == "en" {
            return gazetteerName ?? localizedName
        }
        return localizedName ?? gazetteerName
    }

    func tripDisplayName(locale: Locale) -> String {
        guard let country = tripCountryName(locale: locale) else { return localizedName }
        if kind == .country { return country }
        // Trip rows already show a country flag. Repeating the country after every city/airport
        // made dense travel histories difficult to scan.
        return PlaceNameLocalization.name(
            name, kind: kind, countryISO2: tripCountryCode, locale: locale
        )
    }

    var tripFlag: String? {
        tripCountryCode.map(countryFlag(_:))
    }

    func tripFlaggedDisplayName(locale: Locale) -> String {
        let displayName = tripDisplayName(locale: locale)
        guard let flag = tripFlag else { return displayName }
        return "\(flag) \(displayName)"
    }
}

#if os(tvOS)

struct Trip: Identifiable {
    let id = UUID()
    let stops: [PlaceMark]
    let groupedStart: Date?
    let groupedEnd: Date?
    let primaryStopID: UUID?
    var start: Date { groupedStart ?? stops.first?.startDate ?? .distantPast }
    var end: Date { groupedEnd ?? stops.compactMap { $0.endDate ?? $0.startDate }.max() ?? start }
    var year: Int { Calendar.current.component(.year, from: start) }

    init(stops: [PlaceMark], groupedStart: Date? = nil, groupedEnd: Date? = nil,
         primaryStopID: UUID? = nil) {
        self.stops = stops
        self.groupedStart = groupedStart
        self.groupedEnd = groupedEnd
        self.primaryStopID = primaryStopID
    }

    static func group(_ marks: [PlaceMark], gapDays: Int = TripGroupingEngine.defaultGapDays,
                      includeHierarchy: Bool = false) -> [Trip] {
        TripGroupingEngine.group(marks, gapDays: gapDays,
                                 includeHierarchy: includeHierarchy).map {
            Trip(stops: $0.stops, groupedStart: $0.start, groupedEnd: $0.end,
                 primaryStopID: $0.primaryStopID)
        }
    }
}

struct TimelineView: View {
    @Environment(MarkController.self) private var marks
    @Environment(\.locale) private var locale

    var body: some View {
        let trips = Trip.group(marks.marks)
        Group {
            if trips.isEmpty {
                ContentUnavailableView(
                    "No dated visits yet", systemImage: "calendar",
                    description: Text("Add dates to a saved place to build your travel timeline."))
            } else {
                List(trips) { trip in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(trip.start, format: .dateTime.month(.abbreviated).day().year())
                            .font(.headline)
                        Text(verbatim: trip.stops.map { $0.tripFlaggedDisplayName(locale: locale) }
                            .joined(separator: " • "))
                            .foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
        }
        .navigationTitle("Timeline")
    }
}

#else

import PhotosUI
import OSLog
import UIKit

nonisolated enum TripPhotoProjection {
    /// Keep only photos captured during this occurrence, dedupe contributors shared by a city and
    /// airport stop, and preserve newest-first order. This is a read-only projection.
    static func photos(_ candidates: [ContributingPhoto], from start: Date, through end: Date,
                       calendar: Calendar = .current) -> [ContributingPhoto] {
        let lower = calendar.startOfDay(for: min(start, end))
        let upperDay = calendar.startOfDay(for: max(start, end))
        let upper = calendar.date(byAdding: .day, value: 1, to: upperDay) ?? upperDay
        var newestByID: [String: ContributingPhoto] = [:]
        for photo in candidates {
            guard let date = photo.meta.date, date >= lower, date < upper else { continue }
            if let current = newestByID[photo.assetID],
               (current.meta.date ?? .distantPast) >= date { continue }
            newestByID[photo.assetID] = photo
        }
        return newestByID.values.sorted {
            let lhs = $0.meta.date ?? .distantPast
            let rhs = $1.meta.date ?? .distantPast
            return lhs == rhs ? $0.assetID < $1.assetID : lhs > rhs
        }
    }

    /// Keep every geography level that can recover photos for the trip, while removing repeated
    /// hierarchy rows. Country and region fallbacks are important when an imported trip names a
    /// destination differently than the photo gazetteer. This selection never edits a stop.
    static func lookupStops(_ stops: [PlaceMark]) -> [PlaceMark] {
        var seen: Set<String> = []
        return stops.filter { stop in
            guard stop.kind != .continent else { return false }
            let identity = CanonicalPlaceResolver.placeIdentity(stop, includeDates: false)
            return seen.insert("\(stop.kind.rawValue):\(identity)").inserted
        }
    }
}

nonisolated struct TripJourneyLeg: Equatable, Sendable {
    let fromName: String
    let toName: String
    let distanceKilometers: Double
    let estimatedFlightSeconds: TimeInterval?
}

nonisolated enum TripJourneyProjection {
    static func legs(_ stops: [PlaceMark]) -> [TripJourneyLeg] {
        let located = stops.filter { $0.latitude != nil && $0.longitude != nil }
        let airports = located.filter { $0.kind == .airport }
        let destinations = located.filter { $0.kind == .city || $0.kind == .custom }
        // Imported trips commonly contain city and airport rows for the same moment. Prefer the
        // airport sequence when it can describe a flight; otherwise use destination places. This
        // avoids meaningless city→nearby-airport legs and preserves the user's explicit order.
        let route = airports.count > 1 ? airports : (destinations.count > 1 ? destinations : located)
        guard route.count > 1 else { return [] }
        return zip(route, route.dropFirst()).compactMap { origin, destination in
            guard let originLatitude = origin.latitude, let originLongitude = origin.longitude,
                  let destinationLatitude = destination.latitude,
                  let destinationLongitude = destination.longitude else { return nil }
            let distance = ImportEngine.distanceKm(
                originLatitude, originLongitude, destinationLatitude, destinationLongitude)
            guard distance.isFinite, distance > 0.5 else { return nil }
            // Clearly labeled as an estimate in the UI. This is intentionally offline and never
            // claims to be the user's actual itinerary or elapsed travel time.
            let flightSeconds = origin.kind == .airport && destination.kind == .airport
                ? ((distance / 800) + 0.75) * 3_600 : nil
            return TripJourneyLeg(
                fromName: origin.name, toName: destination.name,
                distanceKilometers: distance, estimatedFlightSeconds: flightSeconds)
        }
    }
}

struct Trip: Identifiable {
    let stops: [PlaceMark]
    let saved: SavedTrip?
    private let groupedStart: Date?
    private let groupedEnd: Date?
    private let primaryStopID: UUID?

    init(stops: [PlaceMark], saved: SavedTrip? = nil,
         groupedStart: Date? = nil, groupedEnd: Date? = nil, primaryStopID: UUID? = nil) {
        let visibleStops = saved.map { record in
            stops.filter { !record.excludedStopIDSet.contains($0.id) }
        } ?? stops
        // SavedTrip.stopIDs is an explicit user-controlled order. Automatic groups already carry
        // the engine's deterministic chronological order, so neither path should re-sort here.
        self.stops = saved == nil ? visibleStops : Self.presentationUniqueStops(visibleStops)
        self.saved = saved
        self.groupedStart = groupedStart
        self.groupedEnd = groupedEnd
        self.primaryStopID = primaryStopID
    }

    /// Older imports can leave an undated inventory row beside the dated row for the same logical
    /// place. Suppress that duplicate only in a saved trip's presentation. Clearly separate dated
    /// repeat visits remain visible, and every underlying PlaceMark and sidecar UUID stays intact.
    private static func presentationUniqueStops(_ stops: [PlaceMark]) -> [PlaceMark] {
        var result: [PlaceMark] = []
        var allIndices: [LogicalStopIdentity: [Int]] = [:]
        var importedIndices: [LogicalStopIdentity: [Int]] = [:]
        result.reserveCapacity(stops.count)
        for candidate in stops {
            let identity = logicalStopIdentity(candidate)
            // A manual candidate can only collapse an imported row. Avoid walking thousands of
            // intentional manual revisits that are guaranteed not to match this rule.
            let possibleDuplicates = candidate.source == .manual
                ? importedIndices[identity, default: []]
                : allIndices[identity, default: []]
            let duplicateIndex = possibleDuplicates.first { index in
                let current = result[index]
                // Two manual rows may be intentional visits even when dates are incomplete. Never
                // hide one of the user's directly entered records as a compatibility cleanup.
                guard current.source == .imported || candidate.source == .imported else {
                    return false
                }
                guard let aStart = current.startDate, let bStart = candidate.startDate else {
                    return true
                }
                let aEnd = max(aStart, current.endDate ?? aStart)
                let bEnd = max(bStart, candidate.endDate ?? bStart)
                return intervalsOverlap(aStart, aEnd, bStart, bEnd)
            }
            if let duplicateIndex {
                if presentationRichness(candidate) > presentationRichness(result[duplicateIndex]) {
                    result[duplicateIndex] = candidate
                }
            } else {
                let index = result.count
                result.append(candidate)
                allIndices[identity, default: []].append(index)
                if candidate.source == .imported {
                    importedIndices[identity, default: []].append(index)
                }
            }
        }
        return result
    }

    private static func presentationRichness(_ mark: PlaceMark) -> Int {
        (mark.source == .manual ? 100 : 0)
            + (mark.startDate == nil ? 0 : 20)
            + (mark.endDate == nil ? 0 : 5)
            + (mark.note?.isEmpty == false ? 10 : 0)
            + min(mark.photoCount, 9)
    }

    var id: String {
        if let saved { return saved.id.uuidString }
        let date = String(groupedStart?.timeIntervalSinceReferenceDate ?? 0)
        return date + ":" + stops.map(\.id.uuidString).sorted().joined(separator: ":")
    }
    var start: Date { saved?.startDate ?? groupedStart ?? stops.first?.startDate ?? .distantPast }
    var end: Date { saved?.endDate ?? groupedEnd ?? stops.compactMap { $0.endDate ?? $0.startDate }.max() ?? start }
    var year: Int { Calendar.current.component(.year, from: start) }

    /// Hierarchy ancestors borrowed only for the expanded presentation. Compute this only when an
    /// edit is saved; carrying it through every Travel History projection adds needless work to a
    /// read-only screen.
    var presentationOnlyStopIDs: Set<UUID> {
        Self.presentationHierarchyIDs(in: stops)
    }

    /// One aggregate photo place can represent multiple return visits. Keep the stored earliest
    /// date intact, but show the evidence date that belongs to this trip occurrence.
    func displayDate(for stop: PlaceMark, calendar: Calendar = .current) -> Date? {
        let lower = calendar.startOfDay(for: min(start, end))
        let upper = calendar.startOfDay(for: max(start, end))
        if !stop.hasVisitRange, let evidence = stop.presenceDays
            .filter({ day in
                let normalized = calendar.startOfDay(for: day)
                return normalized >= lower && normalized <= upper
            })
            .min() {
            return evidence
        }
        if let date = stop.startDate {
            let normalized = calendar.startOfDay(for: date)
            if normalized >= lower && normalized <= upper { return date }
        }
        return stop.startDate == nil ? nil : start
    }
    var primaryStop: PlaceMark? {
        primaryStopID.flatMap { id in stops.first { $0.id == id } }
            ?? TripGroupingEngine.primaryStop(in: stops)
    }

    var title: String {
        guard let custom = saved?.title, !custom.isEmpty else { return suggestedTitle }
        return custom
    }

    var suggestedTitle: String {
        guard let primary = primaryStop else { return String(localized: "Untitled trip") }
        if stops.count == 1 { return primary.name }
        if stops.count == 2 {
            let other = stops.first { $0.id != primary.id } ?? stops[0]
            return "\(primary.name) & \(other.name)"
        }
        return String(localized: "\(primary.name) and \(stops.count - 1) more")
    }

    var dateRangeText: String {
        let cal = Calendar.current
        let full = Date.FormatStyle.dateTime.month(.abbreviated).day().year()
        if cal.isDate(start, inSameDayAs: end) { return start.formatted(full) }
        if cal.component(.year, from: start) == cal.component(.year, from: end) {
            let md = Date.FormatStyle.dateTime.month(.abbreviated).day()
            return "\(start.formatted(md)) – \(end.formatted(full))"
        }
        return "\(start.formatted(full)) – \(end.formatted(full))"
    }

    static func group(_ marks: [PlaceMark], gapDays: Int = TripGroupingEngine.defaultGapDays,
                      includeHierarchy: Bool = false) -> [Trip] {
        TripGroupingEngine.group(marks, gapDays: gapDays,
                                 includeHierarchy: includeHierarchy).map {
            Trip(stops: $0.stops, groupedStart: $0.start, groupedEnd: $0.end,
                 primaryStopID: $0.primaryStopID)
        }
    }

    /// Hierarchy is presentation-only when a more-specific stop in the same trip already
    /// represents it. A genuine country-only or region-only visit remains durable and visible.
    private static func presentationHierarchyIDs(in stops: [PlaceMark]) -> Set<UUID> {
        // The overwhelming majority of saved trips contain only city/airport/custom rows. Avoid
        // allocating three indexes for those trips, especially when a large import has thousands
        // of two-stop sidecars.
        guard stops.contains(where: {
            $0.kind == .continent || $0.kind == .country || $0.kind == .region
        }) else { return [] }
        func key(status: String, code: String) -> String { "\(status)\u{0}\(code)" }
        var descendantContinents = Set<String>()
        var descendantCountries = Set<String>()
        var descendantRegions = Set<String>()
        descendantContinents.reserveCapacity(stops.count)
        descendantCountries.reserveCapacity(stops.count)
        descendantRegions.reserveCapacity(stops.count)
        for stop in stops {
            if stop.kind != .continent,
               let continent = stop.continentCode, !continent.isEmpty {
                descendantContinents.insert(key(status: stop.statusRaw, code: continent))
            }
            if stop.kind != .continent, stop.kind != .country,
               let country = stop.countryISO2.map(normalizedISO2), !country.isEmpty {
                descendantCountries.insert(key(status: stop.statusRaw, code: country))
            }
            if stop.kind == .city || stop.kind == .airport || stop.kind == .custom,
               let region = stop.regionCode, !region.isEmpty {
                descendantRegions.insert(key(status: stop.statusRaw, code: region))
            }
        }
        return Set(stops.compactMap { candidate in
            let hasDescendant: Bool
            switch candidate.kind {
            case .continent:
                let code = candidate.gazetteerID ?? candidate.continentCode ?? ""
                hasDescendant = !code.isEmpty && descendantContinents.contains(
                    key(status: candidate.statusRaw, code: code))
            case .country:
                let code = normalizedISO2(
                    candidate.countryISO2 ?? candidate.gazetteerID ?? "")
                hasDescendant = !code.isEmpty && descendantCountries.contains(
                    key(status: candidate.statusRaw, code: code))
            case .region:
                let code = candidate.regionCode ?? candidate.gazetteerID ?? ""
                hasDescendant = !code.isEmpty && descendantRegions.contains(
                    key(status: candidate.statusRaw, code: code))
            case .city, .airport, .custom:
                hasDescendant = false
            }
            return hasDescendant ? candidate.id : nil
        })
    }
}

extension Trip {
    /// Destructive actions never inherit presentation-only photo or hierarchy enrichment.
    var destructiveStopIDs: Set<UUID> {
        guard let saved else { return Set(stops.map(\.id)) }
        return Set(saved.stopIDs).subtracting(saved.excludedStopIDSet)
    }

    func compactStops(limit: Int = 4) -> [PlaceMark] {
        guard stops.count > limit, limit > 0 else { return stops }
        var selected = Array(stops.prefix(limit))
        if let primaryStop, !selected.contains(where: { $0.id == primaryStop.id }) {
            selected[selected.count - 1] = primaryStop
            let positions = Dictionary(stops.enumerated().map { ($0.element.id, $0.offset) },
                                       uniquingKeysWith: { first, _ in first })
            selected.sort { (positions[$0.id] ?? .max) < (positions[$1.id] ?? .max) }
        }
        return selected
    }

    func matchesSearch(_ query: String, locale: Locale) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale)
            .lowercased()
        guard !needle.isEmpty else { return true }
        let stopText = stops.flatMap { stop in
            [stop.name, stop.countryISO2 ?? "", stop.tripCountryName(locale: locale) ?? ""]
        }
        let values = [title, dateRangeText, String(year), saved?.notes ?? ""] + stopText
        return values.contains {
            $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale)
                .lowercased().contains(needle)
        }
    }

    /// Combine user-edited trips with automatic trips. Kept as a pure seam so repeated visits to
    /// the same stored place can be regression-tested without constructing TimelineView.
    static func unresolvedSavedTrips(marks: [PlaceMark], savedTrips: [SavedTrip]) -> [Trip] {
        Log.measure("trips.unresolved") {
            guard !savedTrips.isEmpty else { return [] }
            let knownIDs = Set(marks.map(\.id))
            return presentationSavedTrips(savedTrips).filter {
                !$0.isHiddenFromHistory && !$0.stopIDs.contains(where: knownIDs.contains)
            }.map { Trip(stops: [], saved: $0) }.sorted { $0.start > $1.start }
        }
    }

    static func assemble(marks: [PlaceMark], savedTrips: [SavedTrip],
                         includeHierarchy: Bool = false) -> [Trip] {
        let automaticTrips = Trip.group(marks, includeHierarchy: includeHierarchy)
        // Atlas only needs automatic journey windows when no user-organized trip exists. Building
        // the matching indexes still hashed large concatenated stop IDs on every overlay toggle.
        // Return the same already-sorted projection; never modify stored trip/place identities.
        guard !savedTrips.isEmpty else { return automaticTrips }
        let marksByID = Dictionary(marks.map { ($0.id, $0) }, uniquingKeysWith: { current, candidate in
            candidate.updatedAt > current.updatedAt ? candidate : current
        })
        // An automatic trip's public ID contains every stop UUID. Hashing that long string
        // once per stop makes a large saved journey quadratic. Array indices identify these
        // immutable projection candidates without changing any public or persisted identity.
        let automaticTripIndicesByStopID = automaticTrips.enumerated().reduce(into: [UUID: [Int]]()) { index, entry in
            for stop in entry.element.stops { index[stop.id, default: []].append(entry.offset) }
        }
        let savedPresentation = presentationSavedTrips(savedTrips)
        let explicitlySavedStopIDs = Set(savedPresentation.flatMap(\.stopIDs))
        var consumedAutomaticTripIndices = Set<Int>()
        var result: [Trip] = []

        for saved in savedPresentation {
            let durableStoredStops = saved.stopIDs.compactMap { marksByID[$0] }
            // Pending sidecars are accessible separately in Travel History, not extra completed
            // journeys on the phone, Watch, or widgets while CloudKit is still delivering places.
            guard !durableStoredStops.isEmpty else { continue }
            // Legacy sidecars may already contain ancestors that were frozen by an earlier Save.
            // Honor the current display mode without deleting or rewriting that membership.
            let storedStops: [PlaceMark]
            if includeHierarchy {
                storedStops = durableStoredStops
            } else {
                let legacyPresentationOnly = presentationHierarchyIDs(in: durableStoredStops)
                storedStops = durableStoredStops.filter {
                    !legacyPresentationOnly.contains($0.id)
                }
            }

            let savedStopIDs = Set(saved.stopIDs)
            let overlapCounts = saved.stopIDs.reduce(into: [Int: Int]()) { counts, stopID in
                for tripIndex in automaticTripIndicesByStopID[stopID] ?? [] {
                    counts[tripIndex, default: 0] += 1
                }
            }
            let overlappingTripIndex = overlapCounts
                .filter { !consumedAutomaticTripIndices.contains($0.key) }
                .compactMap { entry -> (index: Int, trip: Trip, overlap: Int, dateDistance: TimeInterval)? in
                    let trip = automaticTrips[entry.key]
                    // Legacy edited trips own a date interval too. A reused place UUID alone
                    // must not consume a later occurrence after a photo rebuild or re-scan.
                    if let start = saved.startDate, let end = saved.endDate,
                       !intervalsOverlap(start, end, trip.start, trip.end) { return nil }
                    let startDistance = saved.startDate.map {
                        abs($0.timeIntervalSince(trip.start))
                    } ?? 0
                    let endDistance = saved.endDate.map {
                        abs($0.timeIntervalSince(trip.end))
                    } ?? 0
                    return (entry.key, trip, entry.value, startDistance + endDistance)
                }
                .sorted {
                    if $0.overlap != $1.overlap { return $0.overlap > $1.overlap }
                    if $0.dateDistance != $1.dateDistance { return $0.dateDistance < $1.dateDistance }
                    return $0.trip.start > $1.trip.start
                }
                .first?.index
            // A Been/manual trip can have durable sidecar membership while its corresponding mark
            // has no local grouping date. In that case a newly indexed photo stop shares no UUID
            // with the import. Join it only when the saved date interval has exactly one automatic
            // candidate and that candidate belongs to exactly one saved interval. Ambiguity stays
            // separate, which is safer than silently attaching a user's photo to the wrong trip.
            let matchingTripIndex = overlappingTripIndex ?? (overlapCounts.isEmpty
                ? uniqueDateMatchIndex(
                    for: saved,
                    automaticTrips: automaticTrips,
                    candidateIndices: automaticTrips.indices.filter {
                        !consumedAutomaticTripIndices.contains($0)
                    },
                    savedTrips: savedPresentation,
                    marksByID: marksByID)
                : nil)
            if let matchingTripIndex {
                consumedAutomaticTripIndices.insert(matchingTripIndex)
            }
            let matchingTrip = matchingTripIndex.map { automaticTrips[$0] }

            // A saved trip claims its matching automatic occurrence, but the sidecar must not
            // freeze the presentation forever. Append newly discovered photo stops and hierarchy
            // ancestors read-only; they become explicit members only if the user taps Save.
            var presentedStops = storedStops
            var presentedIDs = Set(storedStops.map(\.id))
            var presentedLogicalIDs = Set(storedStops.map(logicalStopIdentity(_:)))
            if let matchingTrip {
                for stop in matchingTrip.stops
                where (!explicitlySavedStopIDs.contains(stop.id) || savedStopIDs.contains(stop.id))
                    && presentedIDs.insert(stop.id).inserted
                    && presentedLogicalIDs.insert(logicalStopIdentity(stop)).inserted {
                    presentedStops.append(stop)
                }
            }
            let visible = presentedStops.filter { !saved.excludedStopIDSet.contains($0.id) }
            if !saved.isHiddenFromHistory, !visible.isEmpty {
                result.append(Trip(stops: presentedStops, saved: saved))
            }
        }

        result.append(contentsOf: automaticTrips.enumerated().compactMap {
            consumedAutomaticTripIndices.contains($0.offset) ? nil : $0.element
        })
        return result.sorted { $0.start > $1.start }
    }

    private static func uniqueDateMatchIndex(
        for saved: SavedTrip,
        automaticTrips: [Trip],
        candidateIndices: [Int],
        savedTrips: [SavedTrip],
        marksByID: [UUID: PlaceMark]
    ) -> Int? {
        guard saved.independentDates != true,
              let savedStart = saved.startDate, let savedEnd = saved.endDate else { return nil }
        let candidates = candidateIndices.filter {
            intervalsOverlap(savedStart, savedEnd, automaticTrips[$0].start, automaticTrips[$0].end)
        }
        guard candidates.count == 1, let candidateIndex = candidates.first else { return nil }
        let candidate = automaticTrips[candidateIndex]
        let claimingSavedTrips = savedTrips.filter { other in
            guard other.stopIDs.contains(where: { marksByID[$0] != nil }),
                  let start = other.startDate, let end = other.endDate else { return false }
            return intervalsOverlap(start, end, candidate.start, candidate.end)
        }
        return claimingSavedTrips.count == 1 ? candidateIndex : nil
    }

    private static func intervalsOverlap(
        _ lhsStart: Date, _ lhsEnd: Date, _ rhsStart: Date, _ rhsEnd: Date
    ) -> Bool {
        // Actual overlap implies calendar-day overlap. Most saved journeys take this fast
        // path, avoiding four calendar conversions per candidate in large imported histories.
        if min(lhsStart, lhsEnd) <= max(rhsStart, rhsEnd),
           min(rhsStart, rhsEnd) <= max(lhsStart, lhsEnd) { return true }
        let calendar = Calendar.current
        let a = calendar.startOfDay(for: min(lhsStart, lhsEnd))
        let b = calendar.startOfDay(for: max(lhsStart, lhsEnd))
        let c = calendar.startOfDay(for: min(rhsStart, rhsEnd))
        let d = calendar.startOfDay(for: max(rhsStart, rhsEnd))
        return a <= d && c <= b
    }

    private struct LogicalStopIdentity: Hashable {
        enum Place: Hashable {
            case gazetteer(String)
            case fallback(name: String, countryISO2: String?, regionCode: String?)
        }

        let kindRaw: String
        let statusRaw: String
        let place: Place
    }

    private static func logicalStopIdentity(_ mark: PlaceMark) -> LogicalStopIdentity {
        let place: LogicalStopIdentity.Place
        if let gazetteerID = mark.gazetteerID, !gazetteerID.isEmpty {
            place = .gazetteer(gazetteerID)
        } else {
            place = .fallback(
                name: mark.name.folding(
                    options: [.caseInsensitive, .diacriticInsensitive],
                    locale: Locale(identifier: "en_US_POSIX")
                ).lowercased(),
                countryISO2: mark.countryISO2,
                regionCode: mark.regionCode
            )
        }
        return LogicalStopIdentity(kindRaw: mark.kindRaw, statusRaw: mark.statusRaw, place: place)
    }

    /// Collapse only presentation-equivalent sidecars. All records remain on disk/in CloudKit and
    /// separate occurrences with different dates remain separate trips.
    private static func presentationSavedTrips(_ trips: [SavedTrip]) -> [SavedTrip] {
        guard trips.count > 1 else { return trips }
        func key(_ trip: SavedTrip) -> String {
            // Separate journeys explicitly added by the user can share places and calendar days.
            // Only duplicate physical copies of the same UUID may collapse for those records.
            SavedTripPresentationPolicy.identity(id: trip.id, stopIDs: trip.stopIDs,
                start: trip.startDate, end: trip.endDate, independent: trip.independentDates == true)
        }
        func richness(_ trip: SavedTrip) -> Int {
            (trip.title.isEmpty ? 0 : 8) + (trip.notes.isEmpty ? 0 : 8)
                + (trip.coverAssetCloudID == nil ? 0 : 4) + (trip.coverPosition == nil ? 0 : 2)
                + trip.excludedStopIDSet.count
        }
        return Dictionary(grouping: trips, by: key).values.compactMap { group in
            group.sorted {
                let lhs = richness($0), rhs = richness($1)
                if lhs != rhs { return lhs > rhs }
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
                return $0.id.uuidString < $1.id.uuidString
            }.first
        }.sorted {
            if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
}

private struct TripSelection: Identifiable {
    let trip: Trip
    let newer: Trip?
    let older: Trip?
    let photoCount: Int?
    var id: String { trip.id }
}

struct TimelineView: View {
    @Environment(MarkController.self) private var marks
    @Environment(\.locale) private var locale
    @State private var store = SavedTripStore.shared
    @State private var selection: TripSelection?
    @State private var searchText = ""
    @SceneStorage("trips.scrollAnchor") private var scrollAnchor: String?
    @State private var displayMode = SyncSettings.travelHistoryDisplayMode
    @State private var photoCounts: [String: Int] = [:]
    @State private var showAddTrip = false
    @State private var showUnlinkedTrips = false
    let initialTripID: UUID?

    init(initialTripID: UUID? = nil) {
        self.initialTripID = initialTripID
    }

    private static func byYear(_ trips: [Trip]) -> [(year: Int, trips: [Trip])] {
        let groups = Dictionary(grouping: trips, by: \.year)
        return groups.keys.sorted(by: >).map { (year: $0, trips: groups[$0] ?? []) }
    }

    private var trips: [Trip] {
        Log.measure("trips.build") {
            Trip.assemble(marks: marks.marks, savedTrips: store.trips,
                          includeHierarchy: displayMode == .allPlaceLevels)
        }
    }

    var body: some View {
        let resolvedTrips = trips
        let pendingTrips = Trip.unresolvedSavedTrips(marks: marks.marks, savedTrips: store.trips)
        let allTrips = resolvedTrips + pendingTrips
        let shownTrips = Log.measure("trips.search") {
            resolvedTrips.filter { $0.matchesSearch(searchText, locale: locale) }
        }
        let shownPendingTrips = pendingTrips.filter { $0.matchesSearch(searchText, locale: locale) }
        Group {
            if !store.isReadable {
                ContentUnavailableView("Your saved data could not be opened",
                    systemImage: "externaldrive.badge.exclamationmark",
                    description: Text("Mapsake has paused editing and syncing to protect your data. Close and reopen the app, or restart your device. Do not delete the app or your iCloud data."))
            } else if allTrips.isEmpty {
                ContentUnavailableView(
                    "No dated visits yet",
                    systemImage: "calendar",
                    description: Text("Add a past trip with +, or add dates to a place to build your travel timeline.")
                )
            } else if shownTrips.isEmpty && shownPendingTrips.isEmpty {
                ContentUnavailableView(
                    "No matching trips",
                    systemImage: "magnifyingglass",
                    description: Text("Try a place, trip name, year, or date.")
                )
            } else {
                List {
                    if !shownPendingTrips.isEmpty {
                        Section {
                            Text("Your saved trip details are available, but their linked places are not on this device. Places may still sync, or you can link existing places.")
                                .font(.callout).foregroundStyle(.secondary)
                            DisclosureGroup(isExpanded: $showUnlinkedTrips) {
                                ForEach(shownPendingTrips) { trip in
                                    TripRow(trip: trip, photoCount: nil) { select(trip, in: allTrips) }
                                }
                            } label: {
                                Label("Review \(shownPendingTrips.count) saved trips", systemImage: "link")
                            }
                            .accessibilityIdentifier("trips.reviewUnlinked")
                        } header: {
                            Text("Trips with unlinked places")
                        }
                    }
                    ForEach(Self.byYear(shownTrips), id: \.year) { group in
                        Section(String(group.year)) {
                            ForEach(group.trips) { trip in
                                TripRow(trip: trip, photoCount: photoCounts[trip.id]) {
                                    select(trip, in: allTrips)
                                }.id(trip.id)
                            }
                        }
                    }
                }
            }
        }
        .onAppear {
            guard selection == nil, let initialTripID,
                  let trip = allTrips.first(where: { $0.saved?.id == initialTripID }) else { return }
            select(trip, in: allTrips)
        }
        .scrollPosition(id: $scrollAnchor, anchor: .top)
        .onChange(of: allTrips.map(\.id)) { _, ids in
            if let scrollAnchor, !ids.contains(scrollAnchor) { self.scrollAnchor = ids.first }
        }
        .navigationTitle("Trips")
        .frameContext("trips")
        .searchable(text: $searchText, prompt: "Place, trip, year, or date")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { TripPlansView() } label: { Label("Next trips", systemImage: "calendar.badge.plus") }
                    .accessibilityIdentifier("travelHistory.plans")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showAddTrip = true } label: {
                    Label("Add trip", systemImage: "plus")
                }
                .accessibilityIdentifier("travelHistory.add")
                .disabled(!store.isReadable)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Trip detail", selection: $displayMode) {
                        ForEach(TravelHistoryDisplayMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                } label: {
                    Label("Trip detail", systemImage: "line.3.horizontal.decrease.circle")
                }
                .accessibilityIdentifier("travelHistory.displayMode")
            }
        }
        .onChange(of: displayMode) { _, value in
            SyncSettings.travelHistoryDisplayMode = value
        }
        .sheet(isPresented: $showAddTrip) { AddTripView().environment(marks) }
        #if !os(tvOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(item: $selection) { selected in
            TripDetailView(
                selection: selected,
                onSave: save,
                onSplit: split,
                onMerge: merge,
                onHide: hide,
                onRenameStop: renameStop,
                onDeleteStop: deleteStop,
                onRemoveTripAndPlaces: removeTripAndPlaces
            )
            .environment(marks)
        }
        .task {
            await store.refreshPortablePhotoReferences(reason: "travel-history")
        }
        .task(id: photoCountRefreshSignature) {
            await refreshPhotoCounts(for: resolvedTrips)
        }
    }

    private func select(_ trip: Trip, in trips: [Trip]) {
        guard let index = trips.firstIndex(where: { $0.id == trip.id }) else { return }
        selection = TripSelection(
            trip: trip,
            newer: index > 0 ? trips[index - 1] : nil,
            older: index + 1 < trips.count ? trips[index + 1] : nil,
            photoCount: photoCounts[trip.id]
        )
    }

    private var photoCountRefreshSignature: String {
        let latestTripEdit = store.trips.map(\.updatedAt).max()?.timeIntervalSinceReferenceDate ?? 0
        let photoIndexDate = PhotoMetadataStore.lastIndexedAt?.timeIntervalSinceReferenceDate ?? 0
        return "\(marks.revision)|\(store.trips.count)|\(latestTripEdit)|\(photoIndexDate)"
    }

    private func refreshPhotoCounts(for trips: [Trip]) async {
        let windows = trips.map {
            TripPhotoCountWindow(id: $0.id, startDate: $0.start, endDate: $0.end)
        }
        let spots = await Task.detached(priority: .utility) {
            PhotoMetadataStore.sharedViewableSpots().map {
                TripPhotoAsset(id: $0.id, meta: $0.meta)
            }
        }.value
        guard !Task.isCancelled else { return }
        let counts = await Task.detached(priority: .utility) {
            TripPhotoCountProjection.counts(windows: windows, photoAssets: spots)
        }.value
        guard !Task.isCancelled else { return }
        photoCounts = counts
    }

    private func save(_ trip: Trip, stopIDs: [UUID], title: String, notes: String,
                      startDate: Date, endDate: Date, coverImageData: Data?,
                      coverAssetLocalID: String?, coverAssetCloudID: String?,
                      coverPosition: TripCoverPosition?) throws {
        if trip.stops.isEmpty, let saved = trip.saved,
           title == saved.title, notes == saved.notes,
           startDate == trip.start, endDate == trip.end,
           coverImageData == saved.coverImageData, coverAssetLocalID == saved.coverAssetLocalID,
           coverAssetCloudID == saved.coverAssetCloudID, coverPosition == saved.coverPosition {
            let existing = Set(marks.marks.map(\.id))
            try store.linkExistingPlaces(stopIDs.filter(existing.contains), to: saved.id)
            return
        }
        let membership = SavedTripEditing.membershipUpdate(
            source: trip.saved, presentedIDs: trip.stops.map(\.id), visibleIDs: stopIDs,
            presentationOnlyIDs: trip.presentationOnlyStopIDs)
        _ = try store.save(id: trip.saved?.id, stopIDs: membership.stopIDs,
                       title: title, notes: notes,
                       startDate: startDate, endDate: max(startDate, endDate),
                       coverImageData: coverImageData, coverAssetLocalID: coverAssetLocalID,
                       coverAssetCloudID: coverAssetCloudID, coverPosition: coverPosition,
                       excludedStopIDs: membership.excludedStopIDs)
        Log.app.info("Trips: saved trip with \(trip.stops.count) stop(s)")
    }

    private func split(_ trip: Trip, after index: Int) {
        guard index >= 0, index < trip.stops.count - 1 else { return }
        let first = Array(trip.stops[...index])
        let second = Array(trip.stops[(index + 1)...])
        let records = SavedTripEditing.split(
            source: trip.saved,
            first: datedStops(first, within: trip),
            second: datedStops(second, within: trip))
        store.replace(Set(trip.saved.map { [$0.id] } ?? []), with: records)
        selection = nil
        Log.app.info("Trips: split trip into two metadata-preserving records")
    }

    private func merge(_ trip: Trip, with other: Trip) {
        let stops = (trip.stops + other.stops)
            .reduce(into: [UUID: PlaceMark]()) { $0[$1.id] = $1 }
            .values
            .sorted { ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast) }
        let ids = Set([trip.saved?.id, other.saved?.id].compactMap { $0 })
        let record = SavedTripEditing.merge(
            primary: trip.saved, secondary: other.saved,
            stopIDs: stops.map(\.id),
            start: min(trip.start, other.start), end: max(trip.end, other.end))
        store.replace(ids, with: [record])
        selection = nil
        Log.app.info("Trips: merged two trips with \(stops.count) total stop(s) and preserved metadata")
    }

    private func datedStops(_ stops: [PlaceMark], within trip: Trip)
        -> SavedTripEditing.DatedStops {
        let starts = stops.compactMap { mark -> Date? in
            guard let value = mark.startDate else { return nil }
            return min(max(value, trip.start), trip.end)
        }
        let ends = stops.compactMap { mark -> Date? in
            guard let value = mark.endDate ?? mark.startDate else { return nil }
            return min(max(value, trip.start), trip.end)
        }
        return SavedTripEditing.DatedStops(
            ids: stops.map(\.id),
            start: starts.min() ?? trip.start,
            end: ends.max() ?? trip.end)
    }

    private func hide(_ trip: Trip, stopIDs: [UUID], title: String, notes: String,
                      startDate: Date, endDate: Date, coverImageData: Data?,
                      coverAssetLocalID: String?, coverAssetCloudID: String?,
                      coverPosition: TripCoverPosition?) throws {
        let membership = SavedTripEditing.membershipUpdate(
            source: trip.saved, presentedIDs: trip.stops.map(\.id), visibleIDs: stopIDs,
            presentationOnlyIDs: trip.presentationOnlyStopIDs)
        _ = try store.save(
            id: trip.saved?.id, stopIDs: membership.stopIDs,
            title: title, notes: notes,
            startDate: startDate, endDate: max(startDate, endDate), coverImageData: coverImageData,
            coverAssetLocalID: coverAssetLocalID, coverAssetCloudID: coverAssetCloudID,
            coverPosition: coverPosition, excludedStopIDs: membership.excludedStopIDs,
            hiddenFromHistory: true
        )
        selection = nil
        Log.app.info("Trips: hidden from Travel History")
    }

    private func deleteStop(_ stop: PlaceMark) {
        if let live = marks.marks.first(where: { $0.id == stop.id }) { marks.delete(live) }
        store.removeStops(Set([stop.id]))
        selection = nil
        Log.app.info("Trips: deleted one exact place record after confirmation")
    }

    private func renameStop(_ stop: PlaceMark, to displayName: String) throws {
        try marks.updateDetails(
            markID: stop.id,
            startDate: stop.startDate,
            endDate: stop.endDate,
            note: stop.note,
            dayCountOverride: stop.dayCountOverride,
            displayName: displayName)
        Log.app.info("Trips: renamed one exact Travel History place record")
    }

    private func removeTripAndPlaces(_ trip: Trip) {
        let ids = SavedTripStore.deletableStopIDs(
            removingTripID: trip.saved?.id,
            requested: trip.destructiveStopIDs,
            from: store.trips)
        if let savedID = trip.saved?.id { store.remove(savedID) }
        // Presentation-only photo/hierarchy enrichment is not permission to delete more data.
        // Shared and trip-local excluded places remain intact.
        for id in ids {
            if let live = marks.marks.first(where: { $0.id == id }) { marks.delete(live) }
        }
        store.removeStops(ids)
        selection = nil
        Log.app.info("Trips: permanently removed \(ids.count) exact place record(s) from trip detail")
    }
}

private struct TripRow: View {
    let trip: Trip
    let photoCount: Int?
    let onSelect: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: onSelect) {
                TripCard(trip: trip, expanded: expanded, photoCount: photoCount)
            }
            .buttonStyle(.plain)
            if trip.stops.count > 4 {
                Button {
                    withAnimation(.snappy) { expanded.toggle() }
                } label: {
                    Label(
                        expanded
                            ? String(localized: "Show fewer stops")
                            : String(localized: "Show \(trip.stops.count - 4) more stops"),
                        systemImage: expanded ? "chevron.up" : "chevron.down"
                    )
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .padding(.leading, 18)
                .accessibilityIdentifier("tripRow.stopsDisclosure")
            }
        }
    }
}

private struct TripCard: View {
    let trip: Trip
    let expanded: Bool
    let photoCount: Int?
    @Environment(AppState.self) private var appState
    @Environment(\.locale) private var locale

    private var accent: Color {
        guard let status = trip.primaryStop?.status else { return .gray }
        return appState.accent(for: status)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: trip.stops.count > 1 ? "airplane" : (trip.stops.first?.kind.systemImage ?? "mappin"))
                    .font(.subheadline)
                    .foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(trip.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text(trip.dateRangeText).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                if let photoCount {
                    Label("\(photoCount)", systemImage: "photo.fill")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("\(photoCount) photos")
                }
                if trip.saved != nil { Image(systemName: "pencil.circle.fill").foregroundStyle(accent) }
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            }

            let displayedStops = expanded ? trip.stops : trip.compactStops()
            ForEach(Array(displayedStops.enumerated()), id: \.element.id) { index, stop in
                HStack(spacing: 10) {
                    VStack(spacing: 0) {
                        Circle().fill(appState.accent(for: stop.status)).frame(width: 7, height: 7)
                        if displayedStops.count > 1 && index < displayedStops.count - 1 {
                            Rectangle().fill(Color.secondary.opacity(0.3)).frame(width: 1.5).frame(maxHeight: .infinity)
                        }
                    }
                    .frame(width: 8)
                    if let flag = stop.tripFlag {
                        Text(verbatim: flag).font(.title3).frame(width: 28)
                    }
                    Text(verbatim: stop.tripDisplayName(locale: locale))
                        .font(.callout).foregroundStyle(.primary)
                        .lineLimit(1).minimumScaleFactor(0.75)
                    Spacer(minLength: 0)
                    Image(systemName: stop.kind.systemImage).font(.caption2).foregroundStyle(.tertiary)
                }
                .frame(minHeight: 25)
            }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}

private struct TripDetailView: View {
    let selection: TripSelection
    let onSave: (Trip, [UUID], String, String, Date, Date, Data?, String?, String?, TripCoverPosition?) throws -> Void
    let onSplit: (Trip, Int) -> Void
    let onMerge: (Trip, Trip) -> Void
    let onHide: (Trip, [UUID], String, String, Date, Date, Data?, String?, String?, TripCoverPosition?) throws -> Void
    let onRenameStop: (PlaceMark, String) throws -> Void
    let onDeleteStop: (PlaceMark) -> Void
    let onRemoveTripAndPlaces: (Trip) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.locale) private var locale
    @State private var title: String
    @State private var notes: String
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var coverImageData: Data?
    @State private var coverAssetLocalID: String?
    @State private var coverAssetCloudID: String?
    @State private var coverPosition: TripCoverPosition?
    @State private var pickedCover: PhotosPickerItem?
    @State private var showCoverPicker = false
    @State private var coverIsLoading = false
    @State private var coverLoadFailed = false
    @State private var saveFailed = false
    @State private var coverLoadToken = UUID()
    @State private var showCoverEditor = false
    @State private var activityImage: UIImage?
    @State private var stopToRemove: PlaceMark?
    @State private var stopToDelete: PlaceMark?
    @State private var stopToRename: PlaceMark?
    @State private var showHideConfirmation = false
    @State private var showRemoveTripConfirmation = false
    @State private var showAddPlaces = false
    @State private var stopIDs: [UUID]
    @State private var draftRecovery = PersonalDraftController()
    private var editorValue: Binding<TripEditingDraft> {
        Binding(get: { TripEditingDraft(title: title, notes: notes, start: startDate, end: endDate,
            stops: stopIDs, cover: coverImageData, localID: coverAssetLocalID, cloudID: coverAssetCloudID, position: coverPosition) },
            set: { title = $0.title; notes = $0.notes; startDate = $0.start; endDate = $0.end
                stopIDs = $0.stops; coverImageData = $0.cover; coverAssetLocalID = $0.localID
                coverAssetCloudID = $0.cloudID; coverPosition = $0.position })
    }

    init(selection: TripSelection,
         onSave: @escaping (Trip, [UUID], String, String, Date, Date, Data?, String?, String?, TripCoverPosition?) throws -> Void,
         onSplit: @escaping (Trip, Int) -> Void,
         onMerge: @escaping (Trip, Trip) -> Void,
         onHide: @escaping (Trip, [UUID], String, String, Date, Date, Data?, String?, String?, TripCoverPosition?) throws -> Void,
         onRenameStop: @escaping (PlaceMark, String) throws -> Void,
         onDeleteStop: @escaping (PlaceMark) -> Void,
         onRemoveTripAndPlaces: @escaping (Trip) -> Void) {
        self.selection = selection
        self.onSave = onSave
        self.onSplit = onSplit
        self.onMerge = onMerge
        self.onHide = onHide
        self.onRenameStop = onRenameStop
        self.onDeleteStop = onDeleteStop
        self.onRemoveTripAndPlaces = onRemoveTripAndPlaces
        _title = State(initialValue: selection.trip.saved?.title ?? selection.trip.title)
        _notes = State(initialValue: selection.trip.saved?.notes ?? "")
        _startDate = State(initialValue: selection.trip.start)
        _endDate = State(initialValue: selection.trip.end)
        _coverImageData = State(initialValue: selection.trip.saved?.coverImageData)
        _coverAssetLocalID = State(initialValue: selection.trip.saved?.coverAssetLocalID)
        _coverAssetCloudID = State(initialValue: selection.trip.saved?.coverAssetCloudID)
        _coverPosition = State(initialValue: selection.trip.saved?.coverPosition)
        _stopIDs = State(initialValue: selection.trip.stops.map(\.id))
    }

    var body: some View {
        NavigationStack {
            Form {
                if selection.trip.stops.isEmpty, selection.trip.saved != nil {
                    Section("Link trip places") {
                        Text("This trip's original place links are unavailable on this device. A place can still appear on your map under a different record. Mapsake will not guess which places belong to this trip.")
                        Button("Choose existing places", systemImage: "link") { showAddPlaces = true }
                            .accessibilityIdentifier("trip.relinkPlaces")
                        Text("Choose the correct places, then tap Save. Your original links, trip notes, dates and cover are kept. Cancel leaves the trip unchanged.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section {
                    TripCapsuleCard(trip: draftTrip, coverImageData: visibleCoverImageData,
                                    coverPosition: coverPosition,
                                    accent: capsuleAccent)
                        .frame(maxWidth: .infinity)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)

                    Button { shareCapsule() } label: {
                        Label("Share Trip Capsule", systemImage: "square.and.arrow.up")
                            .font(.headline).frame(maxWidth: .infinity)
                    }
                }

                Section("Trip details") {
                    TextField("Trip name", text: $title)
                    DatePicker("Starts", selection: $startDate, displayedComponents: .date)
                    DatePicker("Ends", selection: $endDate, in: startDate..., displayedComponents: .date)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Notes").font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: $notes).frame(minHeight: 90)
                    }
                }

                coverSection

                Section {
                    ContextualTravelTools(places: orderedStops.compactMap { CanonicalPlaceResolver.place(for: $0) }, date: startDate)
                    if let id = selection.trip.saved?.id { TripPlanHistoryLink(tripID: id) }
                }
                stopsAndJourneySections

                if selection.newer != nil || selection.older != nil {
                    Section {
                        if let newer = selection.newer {
                            Button { onMerge(draftTrip, newer) } label: {
                                Label("Merge with \(newer.title)", systemImage: "arrow.up.and.line.horizontal.and.arrow.down")
                            }
                        }
                        if let older = selection.older {
                            Button { onMerge(draftTrip, older) } label: {
                                Label("Merge with \(older.title)", systemImage: "arrow.down.and.line.horizontal.and.arrow.up")
                            }
                        }
                    } header: {
                        Text("Combine trips")
                    } footer: {
                        Text("Merging keeps all stops. You can edit the combined trip afterward.")
                    }
                }

                Section {
                    Button { showHideConfirmation = true } label: {
                        Label("Hide from Travel History", systemImage: "eye.slash")
                    }
                    Button(role: .destructive) { showRemoveTripConfirmation = true } label: {
                        Label("Remove trip and places", systemImage: "trash")
                    }
                } footer: {
                    Text("Hiding is reversible and keeps every place on your maps. Removing deletes these places and all of their visit history from Mapsake.")
                }
            }
            .navigationTitle("Trip")
            .frameContext("trips.editor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { saveAndDismiss() }.fontWeight(.semibold)
                        .disabled(stopIDs.isEmpty || coverIsLoading || !draftRecovery.canSave)
                }
            }
            .editorDraft(editorValue, key: "editor.trip.\(selection.trip.id)",
                source: EditorDraftSource.data(SavedTripStore.shared.trips.first { $0.id.uuidString == selection.trip.id }), controller: draftRecovery, save: saveAndDismiss) {
                [$0.title.isEmpty ? String(localized: "Trip") : $0.title,
                    $0.start.formatted(date: .abbreviated, time: .omitted), $0.notes]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
            }
            .task(id: pickedCover) {
                let item = pickedCover
                guard let item else { return }
                await loadCover(item)
            }
            // Present from the stable editor, not a recycled Form row. On iPadOS 27 the
            // row-hosted picker can repeatedly recreate its controller during sheet layout.
            .photosPicker(isPresented: $showCoverPicker, selection: $pickedCover, matching: .images)
            .sheet(isPresented: Binding(get: { activityImage != nil },
                                        set: { if !$0 { activityImage = nil } })) {
                if let activityImage {
                    ActivityView(items: ShareAttribution.activityItems(activityImage, campaign: .tripCapsule),
                                 onComplete: { if $0 { ReviewPrompt.reached(.tripCapsuleCreated) } })
                }
            }
            .sheet(isPresented: $showCoverEditor) {
                if let visibleCoverImageData, let image = UIImage(data: visibleCoverImageData) {
                    TripCoverEditor(
                        image: image,
                        initialPosition: coverPosition ?? .centered
                    ) { coverPosition = $0 }
                }
            }
            .sheet(isPresented: $showAddPlaces) {
                TripPlacePicker(
                    candidates: addableStops, selectedIDs: Set(stopIDs), locale: locale
                ) { stop in
                    guard !stopIDs.contains(stop.id) else { return }
                    stopIDs.append(stop.id)
                }
            }
            .sheet(item: $stopToRename) { stop in
                TripPlaceRenameView(stop: stop) { displayName in
                    try onRenameStop(stop, displayName)
                }
            }
            .confirmationDialog("What would you like to remove?", isPresented: Binding(
                get: { stopToRemove != nil }, set: { if !$0 { stopToRemove = nil } }
            ), presenting: stopToRemove) { stop in
                Button("Remove from this trip") {
                    stopIDs.removeAll { $0 == stop.id }
                    stopToRemove = nil
                }
                Button("Delete place from Mapsake…", role: .destructive) {
                    stopToDelete = stop
                    stopToRemove = nil
                }
                Button("Cancel", role: .cancel) { stopToRemove = nil }
            } message: { stop in
                Text("Removing \(stop.tripDisplayName(locale: locale)) from this trip keeps the place, dates, photos, maps, and other trips unchanged.")
            }
            .alert("Delete this place from Mapsake?", isPresented: Binding(
                get: { stopToDelete != nil }, set: { if !$0 { stopToDelete = nil } }
            ), presenting: stopToDelete) { stop in
                Button("Delete place", role: .destructive) {
                    onDeleteStop(stop)
                    dismiss()
                }
                Button("Cancel", role: .cancel) { stopToDelete = nil }
            } message: { stop in
                Text("This deletes only the saved \(stop.tripDisplayName(locale: locale)) record. Countries, regions, cities, and airports beneath it are not deleted. Your photos are not changed.")
            }
            .alert("Hide this trip?", isPresented: $showHideConfirmation) {
                Button("Hide") {
                    do {
                        try onHide(selection.trip, stopIDs, title, notes, startDate, endDate, coverImageData,
                                   coverAssetLocalID, coverAssetCloudID, coverPosition)
                        draftRecovery.complete()
                        dismiss()
                    } catch { saveFailed = true }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The trip will leave Travel History, but its places, dates, and photos stay on your maps. You can restore it from Manage Data.")
            }
            .alert("Trip could not be saved", isPresented: $saveFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Your changes are still in this editor. Check available storage and try saving again.")
            }
            .alert("Could not load cover photo", isPresented: $coverLoadFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Your current cover is unchanged. Try choosing the photo again when it is available on this device.")
            }
            .alert("Remove trip and places?", isPresented: $showRemoveTripConfirmation) {
                Button("Remove trip and places", role: .destructive) {
                    onRemoveTripAndPlaces(selection.trip)
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently removes places used only by this trip and their history. Places used by another saved trip are kept. Your photos are not changed. This cannot be undone.")
            }
        }
    }

    private var draftTrip: Trip {
        let saved = SavedTrip(id: selection.trip.saved?.id ?? UUID(),
                              stopIDs: stopIDs, title: title, notes: notes,
                              startDate: startDate, endDate: max(startDate, endDate),
                              coverImageData: coverImageData,
                              coverAssetLocalID: coverAssetLocalID,
                              coverAssetCloudID: coverAssetCloudID,
                              coverPosition: coverPosition,
                              hiddenFromHistory: selection.trip.saved?.isHiddenFromHistory ?? false,
                              excludedStopIDs: Array(selection.trip.saved?.excludedStopIDSet ?? []),
                              createdAt: selection.trip.saved?.createdAt ?? .now,
                              updatedAt: selection.trip.saved?.updatedAt ?? .now)
        return Trip(stops: orderedStops, saved: saved)
    }

    private var coverSection: some View {
        Section {
            Button {
                coverLoadToken = UUID()
                pickedCover = nil
                coverIsLoading = false
                showCoverPicker = true
                Log.app.info("Trips: opening cover photo picker")
            } label: {
                Label(coverImageData == nil ? "Choose a photo" : "Change photo",
                      systemImage: "photo")
            }
            if coverIsLoading {
                ProgressView("Preparing cover photo…")
                    .accessibilityIdentifier("tripCover.loading")
            }
            if coverImageData != nil {
                Button("Adjust photo", systemImage: "crop") { showCoverEditor = true }
                Button("Remove cover photo", role: .destructive) {
                    coverLoadToken = UUID()
                    pickedCover = nil
                    coverIsLoading = false
                    coverImageData = nil
                    coverAssetLocalID = nil
                    coverAssetCloudID = nil
                    coverPosition = nil
                }
            }
        } header: {
            Text("Cover")
        } footer: {
            Text("The cover's Photos reference and framing sync through iCloud. The resized image stays on this device and can be rebuilt from your photo library.")
        }
    }

    @ViewBuilder
    private var stopsAndJourneySections: some View {
        let stops = orderedStops
        Section("Stops") {
            ForEach(stops.indices, id: \.self) { index in
                stopEditingRow(stops[index], index: index, count: stops.count)
            }
            Button("Add places", systemImage: "plus.circle") { showAddPlaces = true }
                .accessibilityIdentifier("trip.addPlaces")
            NavigationLink {
                TripPhotosView(
                    stops: stops, startDate: startDate, endDate: endDate, title: title)
            } label: {
                HStack {
                    Label("Photos from this trip", systemImage: "photo.stack.fill")
                    Spacer()
                    if let photoCount = selection.photoCount {
                        Text(photoCount, format: .number)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityIdentifier("trip.photos")
        }

        let journeyLegs = TripJourneyProjection.legs(stops)
        if !journeyLegs.isEmpty {
            Section {
                ForEach(Array(journeyLegs.enumerated()), id: \.offset) { _, leg in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(leg.fromName) → \(leg.toName)")
                            .font(.subheadline.weight(.semibold))
                        Text(journeyDetail(leg))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Journey distances")
            } footer: {
                Text("Distances are straight-line estimates. Airport travel time is an approximate non-stop flight time, not a recorded itinerary.")
            }
        }
    }

    private func stopEditingRow(_ stop: PlaceMark, index: Int, count: Int) -> some View {
        TripStopEditingRow(
            stop: stop,
            displayDate: draftTrip.displayDate(for: stop),
            locale: locale,
            accent: capsuleAccent,
            canSplit: index < count - 1,
            canMoveEarlier: index > 0,
            canMoveLater: index < count - 1,
            onSplit: { onSplit(draftTrip, index) },
            onMoveEarlier: { moveStop(at: index, by: -1) },
            onMoveLater: { moveStop(at: index, by: 1) },
            onRename: { stopToRename = stop },
            onRemove: { stopToRemove = stop })
    }

    private var orderedStops: [PlaceMark] {
        let all = Dictionary(
            (marks.marks + selection.trip.stops).map { ($0.id, $0) },
            uniquingKeysWith: { current, candidate in
                candidate.updatedAt > current.updatedAt ? candidate : current
            }
        )
        return stopIDs.compactMap { all[$0] }
    }

    private var addableStops: [PlaceMark] {
        let selected = Set(stopIDs)
        let status = selection.trip.primaryStop?.statusRaw
        return marks.marks.filter {
            !selected.contains($0.id) && $0.kind != .continent
                && (status == nil || $0.statusRaw == status)
        }.sorted {
            let lhs = $0.startDate ?? .distantFuture
            let rhs = $1.startDate ?? .distantFuture
            if lhs != rhs { return lhs < rhs }
            let names = $0.name.localizedCaseInsensitiveCompare($1.name)
            return names == .orderedSame ? $0.id.uuidString < $1.id.uuidString
                : names == .orderedAscending
        }
    }

    private var capsuleAccent: Color {
        selection.trip.primaryStop.map { appState.accent(for: $0.status) } ?? appState.accent
    }

    private var visibleCoverImageData: Data? {
        guard let coverAssetLocalID else { return coverImageData }
        return PhotoAccessSnapshotStore.allows(coverAssetLocalID) ? coverImageData : nil
    }

    private func journeyDetail(_ leg: TripJourneyLeg) -> String {
        let distance = Measurement(value: leg.distanceKilometers, unit: UnitLength.kilometers)
            .formatted(.measurement(width: .abbreviated, usage: .road))
        guard let seconds = leg.estimatedFlightSeconds else { return distance }
        let duration = Duration.seconds(seconds).formatted(
            .units(allowed: [.hours, .minutes], width: .abbreviated,
                   maximumUnitCount: 2, zeroValueUnits: .hide))
        let estimate = String(localized: "Approx. flight \(duration)")
        return "\(distance) • \(estimate)"
    }

    private func saveAndDismiss() {
        draftRecovery.capture(editorValue.wrappedValue)
        let source = EditorDraftSource.data(SavedTripStore.shared.trips.first { $0.id.uuidString == selection.trip.id })
        guard draftRecovery.matchesSource(source), !stopIDs.isEmpty, !coverIsLoading else { return }
        do {
            try onSave(selection.trip, stopIDs, title, notes, startDate, endDate, coverImageData,
                       coverAssetLocalID, coverAssetCloudID, coverPosition)
            draftRecovery.complete()
            dismiss()
        } catch { saveFailed = true }
    }

    @MainActor
    private func shareCapsule() {
        let card = TripCapsuleCard(trip: draftTrip, coverImageData: visibleCoverImageData,
                                   coverPosition: coverPosition,
                                   accent: capsuleAccent).frame(width: 360, height: 640)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        renderer.isOpaque = true
        activityImage = renderer.uiImage
        if activityImage != nil {
            Log.app.info("Trips: rendered share capsule with \(orderedStops.count) stop(s)")
        }
    }

    private func moveStop(at index: Int, by offset: Int) {
        let destination = index + offset
        guard stopIDs.indices.contains(index), stopIDs.indices.contains(destination) else { return }
        stopIDs.swapAt(index, destination)
    }

    @MainActor
    private func loadCover(_ item: PhotosPickerItem) async {
        let token = UUID()
        coverLoadToken = token
        coverIsLoading = true
        defer { if coverLoadToken == token { coverIsLoading = false } }
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            if coverLoadToken == token, !Task.isCancelled {
                coverLoadFailed = true
                Log.app.error("Trips: selected cover could not be loaded")
            }
            return
        }
        guard coverLoadToken == token, !Task.isCancelled else { return }
        let prepared = await Task.detached(priority: .userInitiated) {
            SavedTripCoverSync.thumbnail(from: data)
        }.value
        guard coverLoadToken == token, !Task.isCancelled else { return }
        guard let prepared else {
            coverLoadFailed = true
            Log.app.error("Trips: selected cover could not be prepared")
            return
        }
        coverImageData = prepared
        coverPosition = .centered
        // PhotosPicker grants access to this one image independently of library permission.
        // Keep its private thumbnail, but only attach a live reference we can actually read.
        // Otherwise the access-filtered preview would immediately hide the user's selection.
        let localID = item.itemIdentifier.flatMap { PhotoAccessSnapshotStore.allows($0) ? $0 : nil }
        coverAssetLocalID = localID
        coverAssetCloudID = nil
        Log.app.info("Trips: selected local cover image")
        coverIsLoading = false
        showCoverEditor = true
        // Cloud mapping is optional. It can synchronously block inside Photos when iCloud is
        // disabled/unavailable; show the local cover first and never block the UI or Save on it.
        if let localID {
            let cloudID = await Task.detached(priority: .utility) { () -> String? in
                let mapping = PhotoIdentifierMapping.cloudIdentifiers(for: [localID])
                if case .success(let cloud)? = mapping[localID] { return cloud.stringValue }
                return nil as String?
            }.value
            guard coverLoadToken == token, coverAssetLocalID == localID,
                  !Task.isCancelled else { return }
            coverAssetCloudID = cloudID
        }
    }
}

private struct TripPhotosView: View {
    let stops: [PlaceMark]
    let startDate: Date
    let endDate: Date
    let title: String
    @State private var photos: [ContributingPhoto] = []
    @State private var loading = true

    var body: some View {
        ScrollView {
            if loading {
                ProgressView("Finding trip photos…")
                    .frame(maxWidth: .infinity).padding(.vertical, 48)
            } else if photos.isEmpty {
                ContentUnavailableView(
                    "No photos found", systemImage: "photo.on.rectangle.angled",
                    description: Text("No photos indexed on this device match these trip dates. Mapsake syncs your trip details, while photo dots and galleries are rebuilt privately from each device's Photos library."))
                    .padding(.top, 40)
            } else {
                let shown = Array(photos.prefix(500))
                PhotoGrid(
                    assetIDs: shown.map(\.assetID),
                    metas: Dictionary(uniqueKeysWithValues: shown.map { ($0.assetID, $0.meta) }),
                    placeName: title,
                    thumbSize: 110)
                    .padding(12)
                if photos.count > shown.count {
                    Text("Showing the 500 most recent of \(photos.count).")
                        .font(.caption).foregroundStyle(.secondary).padding(.bottom)
                }
            }
        }
        .navigationTitle("Trip Photos")
        .navigationBarTitleDisplayMode(.inline)
        .background(Theme.background)
        .task(id: "\(startDate.timeIntervalSinceReferenceDate)-\(endDate.timeIntervalSinceReferenceDate)-\(stops.map(\.id.uuidString).joined())") {
            loading = true
            // The trip interval is the source of truth for split trips. Loading the shared photo
            // snapshot once also avoids resolving the same asset separately through its country,
            // region, city, and airport rows, which caused both delays and inflated Watch totals.
            let spots = await Task.detached(priority: .userInitiated) {
                PhotoMetadataStore.sharedViewableSpots()
            }.value
            guard !Task.isCancelled else { return }
            let candidates = spots.map {
                ContributingPhoto(assetID: $0.id, meta: $0.meta)
            }
            photos = TripPhotoProjection.photos(
                candidates, from: startDate, through: endDate)
            loading = false
            Log.imports.info("Trip photos: \(self.photos.count, privacy: .public) matched")
        }
    }
}

private struct TripStopEditingRow: View {
    let stop: PlaceMark
    let displayDate: Date?
    let locale: Locale
    let accent: Color
    let canSplit: Bool
    let canMoveEarlier: Bool
    let canMoveLater: Bool
    let onSplit: () -> Void
    let onMoveEarlier: () -> Void
    let onMoveLater: () -> Void
    let onRename: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack {
            if let flag = stop.tripFlag {
                Text(verbatim: flag).font(.title3).frame(width: 28)
            } else {
                Image(systemName: stop.kind.systemImage)
                    .foregroundStyle(accent).frame(width: 28)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: stop.tripDisplayName(locale: locale))
                if let date = displayDate {
                    Text(date, format: .dateTime.month(.abbreviated).day().year())
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Menu {
                Button("Move earlier", systemImage: "arrow.up", action: onMoveEarlier)
                    .disabled(!canMoveEarlier)
                Button("Move later", systemImage: "arrow.down", action: onMoveLater)
                    .disabled(!canMoveLater)
                if canSplit {
                    Button("Split here", systemImage: "scissors", action: onSplit)
                }
                Divider()
                Button("Rename place", systemImage: "pencil", action: onRename)
                Button("Remove from this trip", systemImage: "minus.circle",
                       role: .destructive, action: onRemove)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Edit \(stop.tripDisplayName(locale: locale))")
        }
    }
}

private struct TripPlaceRenameView: View {
    let stop: PlaceMark
    let onSave: (String) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var displayName: String
    @State private var saveError: String?

    init(stop: PlaceMark, onSave: @escaping (String) throws -> Void) {
        self.stop = stop
        self.onSave = onSave
        _displayName = State(initialValue: stop.name)
    }

    private var normalizedName: String {
        displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Place name", text: $displayName)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("trip.renamePlace.name")
                } footer: {
                    Text("This changes only the saved display name. Dates, photos, coordinates, trip membership, and the original place identifier stay unchanged.")
                }
            }
            .navigationTitle("Rename place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            try onSave(normalizedName)
                            dismiss()
                        } catch {
                            saveError = error.localizedDescription
                            Log.app.error("Trips: rename failed: \(error.localizedDescription, privacy: .public)")
                        }
                    }
                    .disabled(normalizedName.isEmpty || normalizedName == stop.name)
                    .accessibilityIdentifier("trip.renamePlace.save")
                }
            }
            .alert("Could not rename place", isPresented: Binding(
                get: { saveError != nil }, set: { if !$0 { saveError = nil } }
            )) {
                Button("OK") { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
        }
    }
}

private struct TripPlacePicker: View {
    let candidates: [PlaceMark]
    let selectedIDs: Set<UUID>
    let locale: Locale
    let onAdd: (PlaceMark) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var shown: [PlaceMark] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return candidates }
        return candidates.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || ($0.tripCountryName(locale: locale) ?? "")
                    .localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if shown.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                } else {
                    List(shown) { stop in
                        Button { onAdd(stop) } label: {
                            HStack {
                                if let flag = stop.tripFlag { Text(verbatim: flag) }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: stop.tripDisplayName(locale: locale))
                                        .foregroundStyle(.primary)
                                    if let date = stop.startDate {
                                        Text(date, format: .dateTime.month(.abbreviated).day().year())
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: selectedIDs.contains(stop.id)
                                      ? "checkmark.circle.fill" : "plus.circle")
                            }
                        }
                        .disabled(selectedIDs.contains(stop.id))
                    }
                }
            }
            .navigationTitle("Add places")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Place or country")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct PositionedTripCover: View {
    let image: UIImage
    let position: TripCoverPosition?

    var body: some View {
        GeometryReader { proxy in
            let layout = TripCoverLayout.render(
                imageSize: image.size,
                canvasSize: proxy.size,
                position: position
            )
            Image(uiImage: image)
                .resizable()
                .frame(width: layout.renderedSize.width, height: layout.renderedSize.height)
                .rotationEffect(.degrees(layout.rotationDegrees))
                .offset(x: layout.offset.x, y: layout.offset.y)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
        }
    }
}

private struct TripCoverEditor: View {
    let image: UIImage
    let onDone: (TripCoverPosition) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var position: TripCoverPosition
    @GestureState private var drag: CGSize = .zero
    @GestureState private var magnification: CGFloat = 1

    init(image: UIImage, initialPosition: TripCoverPosition,
         onDone: @escaping (TripCoverPosition) -> Void) {
        self.image = image
        self.onDone = onDone
        _position = State(initialValue: initialPosition.normalized)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                GeometryReader { proxy in
                    let zoomed = TripCoverPosition(
                        focalX: position.focalX,
                        focalY: position.focalY,
                        zoom: position.zoom * Double(magnification),
                        quarterTurns: position.quarterTurns,
                        straightenDegrees: position.straightenDegrees
                    ).normalized
                    let preview = TripCoverLayout.moving(
                        zoomed,
                        by: drag,
                        imageSize: image.size,
                        canvasSize: proxy.size
                    )
                    PositionedTripCover(image: image, position: preview)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture()
                                .updating($drag) { value, state, _ in state = value.translation }
                                .onEnded { value in
                                    position = TripCoverLayout.moving(
                                        position,
                                        by: value.translation,
                                        imageSize: image.size,
                                        canvasSize: proxy.size
                                    )
                                }
                                .simultaneously(with:
                                    MagnificationGesture()
                                        .updating($magnification) { value, state, _ in state = value }
                                        .onEnded { value in
                                            position.zoom *= Double(value)
                                            position = position.normalized
                                        }
                                )
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
                .aspectRatio(9.0 / 16.0, contentMode: .fit)
                .padding(.horizontal)

                RotationDial(
                    degrees: Binding(
                        get: { position.straightenDegrees },
                        set: { position.straightenDegrees = $0 }
                    ),
                    tint: .accentColor
                )
                .padding(.horizontal, 24)

                HStack(spacing: 18) {
                    Button {
                        withAnimation(.snappy) {
                            position.quarterTurns -= 1
                            position = position.normalized
                        }
                    } label: {
                        Label("Rotate left", systemImage: "rotate.left")
                    }
                    .accessibilityIdentifier("tripCover.rotateLeft")

                    Button {
                        withAnimation(.snappy) {
                            position.quarterTurns += 1
                            position = position.normalized
                        }
                    } label: {
                        Label("Rotate right", systemImage: "rotate.right")
                    }
                    .accessibilityIdentifier("tripCover.rotateRight")

                    Button("Reset") {
                        withAnimation(.snappy) { position = .centered }
                    }
                    .accessibilityIdentifier("tripCover.reset")
                }
                .buttonStyle(.bordered)

                Text("Drag to reposition. Pinch to zoom. Rotate or straighten to level the horizon.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            .padding(.vertical)
            .background(Theme.background)
            .navigationTitle("Adjust cover")
            .frameContext("trips.cover")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onDone(position.normalized); dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }
}

private struct TripCapsuleCard: View {
    let trip: Trip
    let coverImageData: Data?
    let coverPosition: TripCoverPosition?
    let accent: Color
    @Environment(\.locale) private var locale

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.04, green: 0.06, blue: 0.12), .black],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let coverImageData, let image = UIImage(data: coverImageData) {
                PositionedTripCover(image: image, position: coverPosition)
                    .overlay(LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.92)],
                                            startPoint: .top, endPoint: .bottom))
            } else {
                Circle().fill(accent.opacity(0.22)).frame(width: 330).blur(radius: 25).offset(x: 120, y: -190)
            }

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Label("TRIP CAPSULE", systemImage: "airplane")
                        .font(.caption.weight(.black)).tracking(1.3).foregroundStyle(accent)
                    Spacer()
                    Text(verbatim: "MAPSAKE").font(.caption2.weight(.black)).tracking(1.2).foregroundStyle(.white.opacity(0.8))
                }
                Spacer()
                Text(trip.title)
                    .font(.system(size: 38, weight: .black, design: .rounded))
                    .foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.7)
                Text(trip.dateRangeText)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.72)).padding(.top, 6)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(trip.stops.prefix(5).enumerated()), id: \.element.id) { index, stop in
                        HStack(spacing: 11) {
                            if let flag = stop.tripFlag {
                                Text(verbatim: flag).font(.title3).frame(width: 26)
                            } else {
                                Circle().fill(accent).frame(width: 8, height: 8).frame(width: 26)
                            }
                            Text(verbatim: stop.tripDisplayName(locale: locale))
                                .font(.headline).foregroundStyle(.white).lineLimit(1)
                                .minimumScaleFactor(0.7)
                            Spacer()
                            Text(String(index + 1)).font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.45))
                        }
                    }
                    if trip.stops.count > 5 {
                        Text("+ \(trip.stops.count - 5) more stops")
                            .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.65)).padding(.leading, 19)
                    }
                }
                .padding(.top, 22)
                Divider().overlay(.white.opacity(0.18)).padding(.vertical, 20)
                HStack {
                    Text("Your travels. Your photos. Your map.")
                        .font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.62))
                    Spacer()
                    Text("mapsake.app").font(.caption.weight(.bold)).foregroundStyle(accent)
                }
            }
            .padding(26)
        }
        .frame(width: 360, height: 640)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Trip Capsule for \(trip.title)")
    }
}

#Preview {
    NavigationStack { TimelineView() }
        .environment(MarkController())
        .environment(AppState())
        .preferredColorScheme(.dark)
}

private struct TripEditingDraft: Codable, Equatable {
    var title: String
    var notes: String
    var start: Date
    var end: Date
    var stops: [UUID]
    var cover: Data?
    var localID: String?
    var cloudID: String?
    var position: TripCoverPosition?
}

#endif
