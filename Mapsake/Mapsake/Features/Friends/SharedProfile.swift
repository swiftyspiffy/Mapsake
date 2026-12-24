//
//  SharedProfile.swift
//  Mapsake
//
//  The payload one friend publishes to another over CloudKit: their display name plus
//  the marks for ONLY the lenses they chose to share (per-friend privacy). It is rich
//  enough to render the friend's globe/map, passport, and achievements on the receiving
//  device, and decodes into a `FriendData` that mirrors the read queries the live
//  `MarkController` exposes, so the same views render either dataset.
//

import Foundation
import OSLog
import CoreLocation

/// One shared mark, flattened to value types (no SwiftData, no gazetteer dependency).
nonisolated struct SharedMark: Codable, Hashable, Sendable {
    var kind: String          // PlaceKind raw
    var status: String        // TravelStatus raw
    var gazetteerID: String?
    var name: String
    var countryISO2: String?
    var regionCode: String?
    var latitude: Double?
    var longitude: Double?
    var daysSpent: Int
    var photoCount: Int
    /// Visit date range, so a friend's passport can offer the same year/timeframe filter and a
    /// friend's achievement detail can show date ranges. Additive + optional, so older snapshots
    /// (published before this) still decode (the year menu just shows "All time" until they re-share).
    var startDate: Date? = nil
    var endDate: Date? = nil
}

/// Stable Parks & Heritage mark projection shared by the main app, Friends, public sharing, and
/// tvOS. Keep this beside the flattened friend mark instead of the Atlas boundary renderer so
/// non-Atlas targets never need to link MapKit boundary code just to decode a friend snapshot.
enum FeaturedDestinationVisitEngine {
    static let prefix = "destination:"
    static let displayPrecedence: [TravelStatus] = [.lived, .visited, .next]

    static func destinationID(gazetteerID: String?) -> String? {
        guard let gazetteerID, gazetteerID.hasPrefix(prefix) else { return nil }
        let id = String(gazetteerID.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
    }

    #if !APPCLIP
    static func statuses(in marks: [PlaceMark]) -> [String: Set<TravelStatus>] {
        var result: [String: Set<TravelStatus>] = [:]
        for mark in marks {
            guard let id = destinationID(gazetteerID: mark.gazetteerID) else { continue }
            result[id, default: []].insert(mark.status)
        }
        return result
    }
    #endif

    static func statuses(in marks: [SharedMark]) -> [String: Set<TravelStatus>] {
        var result: [String: Set<TravelStatus>] = [:]
        for mark in marks {
            guard let id = destinationID(gazetteerID: mark.gazetteerID),
                  let status = TravelStatus(rawValue: mark.status) else { continue }
            result[id, default: []].insert(status)
        }
        return result
    }

    static func preferredStatus(in statuses: Set<TravelStatus>) -> TravelStatus? {
        displayPrecedence.first { statuses.contains($0) }
    }
}

/// Friends receive progress totals only. There is deliberately no footprint, cell, date, or source
/// field in this payload.
nonisolated struct SharedMaplightTotals: Codable, Hashable, Sendable {
    var radiusKilometers: Int
    var landSquareKilometers: Double
    var earthLandPercent: Double
    var countries: Int
    var origins: Int
}

/// A friend's shareable snapshot. `lenses` records which statuses are included so the
/// receiver can show "shares: visited, lived" chips without scanning every mark.
nonisolated struct SharedProfile: Codable, Identifiable, Sendable {
    var id: UUID
    var displayName: String
    var exportedAt: Date
    var lenses: [String]      // TravelStatus raw values included
    var marks: [SharedMark]
    /// When the sharer earned each achievement (id → date), so a friend's badges show dates.
    var achievementUnlocks: [String: Date]? = nil
    /// The sharer's profile photo (downscaled JPEG), so a friend sees their face on the row and
    /// detail, not just initials. Optional, so older snapshots without it still decode.
    var avatar: Data? = nil

    /// The sharer's home location, included ONLY when they opted in (`Profile.shareHomeWithFriends`)
    /// and have a home set, so a friend's Atlas can show a pin where they live. Optional + nil by
    /// default, so older snapshots (and people who haven't opted in) decode and carry no home.
    var homeLatitude: Double? = nil
    var homeLongitude: Double? = nil
    var homeName: String? = nil
    /// Optional and off by default; additive for older Friends snapshot compatibility.
    var maplight: SharedMaplightTotals? = nil

    /// The shared home as a coordinate, or nil if not shared.
    var homeCoordinate: CLLocationCoordinate2D? {
        guard let lat = homeLatitude, let lon = homeLongitude else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    /// Build a snapshot from the user's live marks, keeping only the enabled lenses. Not needed by
    /// the read-only App Clip (which only decodes), so it's compiled out there to drop the
    /// MarkController / AchievementUnlocks dependency.
    #if !APPCLIP
    @MainActor
    static func build(from marks: MarkController, displayName: String, avatar: Data? = nil, lenses: Set<TravelStatus>) -> SharedProfile {
        Log.measure("friends.snapshotBuild") {
            buildImpl(from: marks, displayName: displayName, avatar: avatar, lenses: lenses)
        }
    }

    @MainActor
    private static func buildImpl(from marks: MarkController, displayName: String, avatar: Data?, lenses: Set<TravelStatus>) -> SharedProfile {
        let allowed = Set(lenses.map(\.rawValue))
        let shared = marks.marks
            .filter { allowed.contains($0.statusRaw) }
            .map { m in
                SharedMark(kind: m.kindRaw, status: m.statusRaw, gazetteerID: m.gazetteerID, name: m.name,
                           countryISO2: m.countryISO2, regionCode: m.regionCode,
                           latitude: m.latitude, longitude: m.longitude,
                           daysSpent: m.daysSpent, photoCount: m.photoCount,
                           startDate: m.startDate, endDate: m.endDate)
            }
        // Home is opt-in: only included when the user enabled sharing it AND has a home with a coordinate.
        let profile = marks.profile
        let shareHome = profile?.shareHomeWithFriends == true
        let homeLat = shareHome ? profile?.homeLatitude : nil
        let homeLon = shareHome ? profile?.homeLongitude : nil
        let homeName = (shareHome && homeLat != nil) ? profile?.homeName : nil
        let shareMaplight = UserDefaults.standard.bool(forKey: "maplight.shareFriends")
        let snapshot = shareMaplight ? MaplightSnapshotStore.load() : nil
        let maplight = snapshot.map {
            SharedMaplightTotals(
                radiusKilometers: $0.radius.rawValue,
                landSquareKilometers: $0.landSquareKilometers,
                earthLandPercent: $0.earthLandPercent,
                countries: $0.countriesLit, origins: $0.originCount)
        }
        let unlocks = AchievementUnlocks.dates().filter {
            shareMaplight || !$0.key.hasPrefix("maplight-")
        }
        Log.app.info("Built shared profile: \(shared.count) marks across \(allowed.count) lens(es), avatar=\(avatar != nil), home=\(homeLat != nil), maplight=\(maplight != nil)")
        return SharedProfile(id: UUID(), displayName: displayName, exportedAt: .now,
                             lenses: lenses.map(\.rawValue).sorted(), marks: shared,
                             achievementUnlocks: unlocks, avatar: avatar,
                             homeLatitude: homeLat, homeLongitude: homeLon, homeName: homeName,
                             maplight: maplight)
    }
    #endif

    func encoded() -> Data {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        return (try? enc.encode(self)) ?? Data()
    }

    static func decode(_ data: Data) -> SharedProfile? {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(SharedProfile.self, from: data)
    }

    /// Decoded-snapshot memo keyed by the JSON content itself. A friend snapshot is a
    /// multi-hundred-KB blob that views re-read per render (Atlas home pins, feed rows, the friend
    /// detail page), and re-decoding it every time stuttered scrolling. Content keying makes
    /// staleness impossible: when FriendUpdateService rewrites cachedStatsJSON, the new string is a
    /// new key (the O(n) string hash is microseconds against tens of ms to decode).
    private final class ProfileBox {
        let profile: SharedProfile
        init(_ profile: SharedProfile) { self.profile = profile }
    }
    nonisolated(unsafe) private static let decodeCache: NSCache<NSString, ProfileBox> = {
        let cache = NSCache<NSString, ProfileBox>()
        cache.countLimit = 16
        return cache
    }()

    static func decode(json: String?) -> SharedProfile? {
        guard let json else { return nil }
        let key = json as NSString
        if let hit = decodeCache.object(forKey: key) { return hit.profile }
        guard let data = json.data(using: .utf8), let profile = decode(data) else { return nil }
        decodeCache.setObject(ProfileBox(profile), forKey: key)
        return profile
    }
}

/// A decoded friend snapshot exposing the same read queries the live `MarkController`
/// offers, so the Globe / 2D map / Passport / Achievements can render a friend's data.
/// (P5 refactors those surfaces onto the shared `TravelDataSource` protocol below.)
struct FriendData {
    let profile: SharedProfile
    private var marks: [SharedMark] { profile.marks }

    var displayName: String { profile.displayName }
    var avatar: Data? { profile.avatar }
    var sharedLenses: [TravelStatus] { profile.lenses.compactMap { TravelStatus(rawValue: $0) } }
    var achievementUnlocks: [String: Date] { profile.achievementUnlocks ?? [:] }
    /// The friend's home, if they opted into sharing it (else nil).
    var homeCoordinate: CLLocationCoordinate2D? { profile.homeCoordinate }
    var homeName: String? { profile.homeName }
    var maplight: SharedMaplightTotals? { profile.maplight }
    var featuredDestinationStatuses: [String: Set<TravelStatus>] {
        FeaturedDestinationVisitEngine.statuses(in: profile.marks)
    }

    /// Distinct visit years across the friend's marks (fills the passport year menu). Empty for
    /// snapshots shared before dates were included; those just show "All time".
    var availableYears: [Int] {
        let cal = Calendar.current
        var set = Set<Int>()
        for m in profile.marks {
            if let s = m.startDate { set.insert(cal.component(.year, from: s)) }
            if let e = m.endDate { set.insert(cal.component(.year, from: e)) }
        }
        return set.sorted(by: >)
    }

    /// A copy scoped to one year (nil = all). A mark is kept if its [start, end] range covers the year.
    func scoped(toYear year: Int?) -> FriendData {
        guard let y = year else { return self }
        let cal = Calendar.current
        var p = profile
        p.marks = profile.marks.filter { m in
            guard let s = m.startDate else { return false }
            let e = m.endDate ?? s
            return y >= cal.component(.year, from: s) && y <= cal.component(.year, from: e)
        }
        return FriendData(profile: p)
    }
}

extension FriendData: TravelDataSource {
    func countryCodes(status: TravelStatus) -> Set<String> {
        var set = Set<String>()
        for m in marks where m.status == status.rawValue {
            if let iso = m.countryISO2, !iso.isEmpty { set.insert(iso) }
        }
        return set
    }

    func regionCodes(status: TravelStatus) -> Set<String> {
        var set = Set<String>()
        for m in marks where m.status == status.rawValue && m.kind == PlaceKind.region.rawValue {
            if let id = m.gazetteerID, !id.isEmpty { set.insert(id) }
        }
        return set
    }

    func count(kind: PlaceKind, status: TravelStatus) -> Int {
        var seen = Set<String>()
        for m in marks where m.kind == kind.rawValue && m.status == status.rawValue {
            seen.insert(m.gazetteerID ?? m.name)
        }
        return seen.count
    }

    func count(kind: PlaceKind, statuses: Set<String>, continent cc: String?) -> Int {
        var seen = Set<String>()
        for m in marks where m.kind == kind.rawValue && statuses.contains(m.status) {
            if let cc, GazetteerService.shared.continentByISO2[m.countryISO2 ?? ""] != cc { continue }
            seen.insert(m.gazetteerID ?? m.name)
        }
        return seen.count
    }

    func total(status: TravelStatus) -> Int {
        marks.reduce(0) { $0 + ($1.status == status.rawValue ? 1 : 0) }
    }

    /// Distinct leaf places in a lens (see MarkController.leafPlaceCount): drop the country /
    /// continent ancestors that marking cascades up into, so "lived in N places" is accurate.
    func leafPlaceCount(status: TravelStatus) -> Int {
        let lens = marks.filter { $0.status == status.rawValue }
        let countriesWithFiner = Set(lens
            .filter { $0.kind == PlaceKind.region.rawValue || $0.kind == PlaceKind.city.rawValue }
            .compactMap { $0.countryISO2.map(normalizedISO2(_:)) })
        let regionsWithFiner = Set(lens
            .filter { $0.kind == PlaceKind.city.rawValue }
            .compactMap(\.regionCode))
        var count = 0
        for m in lens {
            switch PlaceKind(rawValue: m.kind) ?? .custom {
            case .continent: continue
            case .country:
                if let iso = m.countryISO2.map(normalizedISO2(_:)), countriesWithFiner.contains(iso) { continue }
                count += 1
            case .region:
                if let id = m.gazetteerID, regionsWithFiner.contains(id) { continue }
                count += 1
            default:
                count += 1
            }
        }
        return count
    }

    var markCount: Int { marks.count }

    var totalPhotos: Int {
        marks.filter { $0.kind == PlaceKind.country.rawValue }.reduce(0) { $0 + $1.photoCount }
    }

    var maxDaysAtLocale: Int { marks.map(\.daysSpent).max() ?? 0 }

    func coordinates(status: TravelStatus) -> [(Double, Double)] {
        marks.compactMap { m in
            guard m.status == status.rawValue, let lat = m.latitude, let lon = m.longitude else { return nil }
            return (lat, lon)
        }
    }

    func countryDateRange(iso2: String, status: TravelStatus) -> (start: Date, end: Date)? {
        let target = normalizedISO2(iso2)
        let ms = marks.filter { $0.status == status.rawValue && normalizedISO2($0.countryISO2 ?? "") == target }
        let starts = ms.compactMap(\.startDate)
        let ends = ms.compactMap { $0.endDate ?? $0.startDate }
        guard let lo = starts.min(), let hi = ends.max() else { return nil }
        return (lo, hi)
    }

    /// Precise leaf-place evidence for coordinate achievements. Country and region centroids are
    /// deliberately excluded because they can claim a coast, biome, or hemisphere the friend
    /// never actually reached.
    func achievementEvidence(status: TravelStatus) -> [AchievementEvidencePoint] {
        marks.compactMap { mark in
            guard mark.status == status.rawValue,
                  let kind = PlaceKind(rawValue: mark.kind),
                  kind == .city || kind == .airport || kind == .custom,
                  let latitude = mark.latitude, let longitude = mark.longitude else { return nil }
            return AchievementEvidencePoint(
                latitude: latitude, longitude: longitude,
                countryISO2: mark.countryISO2, regionCode: mark.regionCode,
                cityID: kind == .city ? (mark.gazetteerID ?? mark.name) : nil,
                date: mark.startDate, altitudeMeters: nil, isPhoto: false)
        }
    }

    func achievementExplorerInput(status: TravelStatus) -> AchievementExplorerInput {
        let countries = countryCodes(status: status)
        var dates: [String: AchievementEvidenceDateRange] = [:]
        var points: [AchievementEvidencePoint] = []
        points.reserveCapacity(marks.count)

        for mark in marks where mark.status == status.rawValue {
            if let rawISO = mark.countryISO2 {
                let iso = normalizedISO2(rawISO)
                if !iso.isEmpty {
                    dates[iso, default: .init()].include(mark.startDate)
                    dates[iso, default: .init()].include(mark.endDate ?? mark.startDate)
                }
            }
            guard let kind = PlaceKind(rawValue: mark.kind),
                  kind == .city || kind == .airport || kind == .custom,
                  let latitude = mark.latitude, let longitude = mark.longitude else { continue }
            points.append(AchievementEvidencePoint(
                latitude: latitude, longitude: longitude,
                countryISO2: mark.countryISO2, regionCode: mark.regionCode,
                cityID: kind == .city ? (mark.gazetteerID ?? mark.name) : nil,
                date: mark.startDate, altitudeMeters: nil, isPhoto: false))
        }
        return AchievementExplorerInput(
            countries: countries, countryDates: dates, points: points)
    }
}

/// The read-only travel data a rendering surface needs. Implemented by the live
/// `MarkController` (the user) and by `FriendData` (a decoded friend snapshot), so
/// the Globe / Passport / Achievements render either dataset.
@MainActor
protocol TravelDataSource {
    func countryCodes(status: TravelStatus) -> Set<String>
    func regionCodes(status: TravelStatus) -> Set<String>
    func count(kind: PlaceKind, status: TravelStatus) -> Int
    /// Distinct places of a kind across statuses, optionally filtered to a continent.
    func count(kind: PlaceKind, statuses: Set<String>, continent: String?) -> Int
    func total(status: TravelStatus) -> Int
    /// Distinct leaf places in a lens (excludes cascaded country/continent ancestors).
    func leafPlaceCount(status: TravelStatus) -> Int
    /// Total number of marks of any kind/status (collection size).
    var markCount: Int { get }
    var totalPhotos: Int { get }
    var maxDaysAtLocale: Int { get }
    /// The visit date range for a country in a lens (min start ... max end), or nil if undated.
    func countryDateRange(iso2: String, status: TravelStatus) -> (start: Date, end: Date)?
    /// Exact leaf-place coordinates and dates used by geography achievements.
    func achievementEvidence(status: TravelStatus) -> [AchievementEvidencePoint]
    /// Country dates and exact leaf-place evidence, collected in one pass for background analysis.
    func achievementExplorerInput(status: TravelStatus) -> AchievementExplorerInput
}
