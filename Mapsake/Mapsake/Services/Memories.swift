//
//  Memories.swift
//  Mapsake
//
//  "On This Day": the places you were and the photos you took on a given calendar day across past
//  years. Built entirely from data already on device, no network: each mark's presence days say
//  WHICH places you were on a day (so it works for manual + flight marks too, not just photos), and
//  the cached photo metadata (PhotoMetadataStore) supplies the photos. The photo scan runs off the
//  main actor since a large library is O(n).
//

import Foundation
import OSLog

/// One past year's worth of "on this day": where you were and the photos from that exact day.
@MainActor
struct MemoryYear: Identifiable {
    let date: Date                 // the concrete day, e.g. 2023-06-13
    let places: [PlaceMark]        // finest-first (city / airport, then region, then country)
    let photos: [ContributingPhoto]  // id + metadata, newest-first (reused by the strip + viewer)
    var id: Date { date }
    var year: Int { Calendar.current.component(.year, from: date) }
    var photoAssetIDs: [String] { photos.map(\.assetID) }
    var photoMetas: [String: PhotoMeta] { Dictionary(photos.map { ($0.assetID, $0.meta) }, uniquingKeysWith: { a, _ in a }) }
    /// The most specific place, to headline the card.
    var headline: PlaceMark? { places.first }

    /// A presentation-only value snapshot for local notification formatting. Reading this never
    /// changes the denormalized mark fields that protect manual and imported user data.
    func notificationSnapshot(locale: Locale = .current) -> OnThisDayNotificationSnapshot {
        let primary = headline
        let countryISO2 = primary?.countryISO2
            ?? places.compactMap(\.countryISO2).first
            ?? places.first(where: { $0.kind == .country })?.gazetteerID
        let city = places.first(where: { $0.kind == .city })
        let primaryRegionCode = primary?.regionCode?.uppercased()
        let matchingRegions = places.filter {
            $0.kind == .region
                && (countryISO2 == nil || normalizedISO2($0.countryISO2 ?? "") == normalizedISO2(countryISO2 ?? ""))
        }
        let region = matchingRegions.first(where: {
            guard let primaryRegionCode else { return false }
            return $0.regionCode?.uppercased() == primaryRegionCode
                || $0.gazetteerID?.uppercased() == primaryRegionCode
        }) ?? matchingRegions.first
        return OnThisDayNotificationSnapshot(
            date: date,
            placeName: primary.map {
                PlaceNameLocalization.name(
                    $0.name, kind: $0.kind, countryISO2: $0.countryISO2, locale: locale
                )
            },
            cityName: city.map {
                PlaceNameLocalization.name(
                    $0.name, kind: $0.kind, countryISO2: $0.countryISO2, locale: locale
                )
            },
            regionName: region.map {
                PlaceNameLocalization.name(
                    $0.name, kind: $0.kind, countryISO2: $0.countryISO2, locale: locale
                )
            },
            countryISO2: countryISO2
        )
    }
}

enum Memories {
    /// Order places most-specific first so the card headline is the finest place you were.
    private static func kindRank(_ k: PlaceKind) -> Int {
        switch k {
        case .city: return 0
        case .airport: return 1
        case .region: return 2
        case .country: return 3
        case .continent: return 4
        case .custom: return 5
        }
    }

    /// Photos taken on (month, day), grouped by the exact day (newest-first). Off-main (huge cache).
    private static func photosByDay(month: Int, day: Int) async -> [Date: [ContributingPhoto]] {
        await Task.detached(priority: .userInitiated) {
            let cal = Calendar.current
            var out: [Date: [ContributingPhoto]] = [:]
            for (id, m) in PhotoMetadataStore.sharedViewableSpots() {
                guard let d = m.date else { continue }
                let c = cal.dateComponents([.month, .day], from: d)
                if c.month == month, c.day == day {
                    out[cal.startOfDay(for: d), default: []].append(ContributingPhoto(assetID: id, meta: m))
                }
            }
            for k in out.keys { out[k]?.sort { ($0.meta.date ?? .distantPast) > ($1.meta.date ?? .distantPast) } }
            return out
        }.value
    }

    /// Marks present on (month, day), grouped by the exact day (a mark counts once per matching day).
    private static func placesByDay(month: Int, day: Int, marks: [PlaceMark]) -> [Date: [PlaceMark]] {
        let cal = Calendar.current
        var out: [Date: [PlaceMark]] = [:]
        for mark in marks {
            var added = Set<Date>()
            for pd in mark.presenceDays {
                let c = cal.dateComponents([.month, .day], from: pd)
                guard c.month == month, c.day == day else { continue }
                let key = cal.startOfDay(for: pd)
                if added.insert(key).inserted { out[key, default: []].append(mark) }
            }
        }
        return out
    }

    nonisolated static func includedDayKeys(photoDays: Set<Date>, placeStatuses: [Date: Set<TravelStatus>], excludeLived: Bool) -> Set<Date> {
        MemoryPlaceFilter.includedDayKeys(photoDays: photoDays, placeStatuses: placeStatuses, excludeLived: excludeLived)
    }
    static func livedLocationKeys(in marks: [PlaceMark]) -> Set<String> {
        MemoryPlaceFilter.livedLocationKeys(in: marks)
    }
    static func placesExcludingLived(_ places: [PlaceMark], livedLocationKeys: Set<String>) -> [PlaceMark] {
        MemoryPlaceFilter.placesExcludingLived(places, livedLocationKeys: livedLocationKeys)
    }
    static func statusesAfterExcludingLived(_ places: [PlaceMark], livedLocationKeys: Set<String>) -> Set<TravelStatus> {
        MemoryPlaceFilter.statusesAfterExcludingLived(places, livedLocationKeys: livedLocationKeys)
    }

    /// Every year that has a memory on (month, day), newest first.
    @MainActor
    static func onThisDay(month: Int, day: Int, marks: [PlaceMark], excludeLived: Bool = false) async -> [MemoryYear] {
        let photos = await photosByDay(month: month, day: day)
        let allPlaces = placesByDay(month: month, day: day, marks: marks)
        let excludedLocationKeys = excludeLived ? livedLocationKeys(in: marks) : []
        let places = excludeLived
            ? allPlaces.mapValues {
                placesExcludingLived($0, livedLocationKeys: excludedLocationKeys)
            }
            : allPlaces
        let statuses = allPlaces.mapValues { dayPlaces -> Set<TravelStatus> in
            guard excludeLived else { return Set(dayPlaces.map(\.status)) }
            return statusesAfterExcludingLived(dayPlaces, livedLocationKeys: excludedLocationKeys)
        }
        let days = includedDayKeys(photoDays: Set(photos.keys), placeStatuses: statuses,
                                   excludeLived: excludeLived)
        let years = days.map { date in
            MemoryYear(date: date,
                       places: (places[date] ?? []).sorted { kindRank($0.kind) < kindRank($1.kind) },
                       photos: photos[date] ?? [])
        }.sorted { $0.date > $1.date }
        Log.atlas.info("On this day \(month, privacy: .public)/\(day, privacy: .public): \(years.count, privacy: .public) year(s)")
        return years
    }

    // MARK: "Seen today" tracking (drives the Profile button's unread dot)

    private static let seenKey = "memories.seenDay"
    /// A stable key for today (y-m-d), so the unread state resets each new day.
    static var todayKey: String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }
    /// Whether the user has already opened today's memories.
    static var isTodaySeen: Bool { UserDefaults.standard.string(forKey: seenKey) == todayKey }
    /// Mark today's memories as seen (clears the unread dot until tomorrow).
    static func markTodaySeen() { UserDefaults.standard.set(todayKey, forKey: seenKey) }

    /// The closest day (by day-of-year, either direction) that has any memory, for the empty-state
    /// "your closest memory is …" hint so the screen is never a dead end. nil if there are none at all.
    @MainActor
    static func nearestMemoryDay(toMonth month: Int, day: Int, marks: [PlaceMark], excludeLived: Bool = false) async -> Date? {
        // Snapshot SwiftData models into Sendable values before leaving the main actor.
        let presence = marks.map { (status: $0.status, dates: $0.presenceDays) }
        return await Task.detached(priority: .utility) { () -> Date? in
            let cal = Calendar.current
            var placeStatuses: [Date: Set<TravelStatus>] = [:]
            for item in presence {
                for date in item.dates {
                    placeStatuses[cal.startOfDay(for: date), default: []].insert(item.status)
                }
            }
            var photoDates = Set<Date>()
            for (_, m) in PhotoMetadataStore.sharedViewableSpots() {
                if let d = m.date { photoDates.insert(cal.startOfDay(for: d)) }
            }
            let dates = includedDayKeys(photoDays: photoDates, placeStatuses: placeStatuses,
                                        excludeLived: excludeLived)
            guard !dates.isEmpty else { return nil }
            func doy(_ m: Int, _ d: Int) -> Int { m * 31 + d }
            let target = doy(month, day)
            func distance(_ date: Date) -> Int {
                let c = cal.dateComponents([.month, .day], from: date)
                let v = abs(doy(c.month ?? 1, c.day ?? 1) - target)
                return min(v, 372 - v)   // wrap around the year
            }
            return dates.min { distance($0) < distance($1) }
        }.value
    }
}
