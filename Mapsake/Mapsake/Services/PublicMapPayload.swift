//
//  PublicMapPayload.swift
//  Mapsake
//
//  The JSON snapshot published to CloudKit for a PUBLIC, browser-viewable map
//  (share.mapsake.app/m/<id>). It is richer than the Friends `SharedProfile` on purpose:
//  the website has NO gazetteer and NO achievement catalog, so the app bakes in everything
//  the web viewer needs to render the Atlas globe, the 2D map, the Passport, and the
//  Achievements without re-deriving any gazetteer-dependent math (world %, continents,
//  de-facto counting) or owning the achievement definitions. That keeps the web thin and
//  guarantees the numbers match the app exactly.
//
//  Privacy: reuses the already-sanitized `SharedMark` (no notes, no actual photos) and
//  deliberately omits the home location (a public link never reveals where you live).
//

import Foundation
import OSLog

/// Per-lens passport numbers, precomputed so the web doesn't need the gazetteer.
nonisolated struct PublicLensStats: Codable {
    var lens: String            // TravelStatus raw (visited / lived / next)
    var countries: Int          // counted countries (honors the user's UN / de-facto count mode)
    var percent: Int            // % of the world
    var continents: Int
    var regions: Int
    var cities: Int
    var airports: Int
    var continentCodes: [String]   // continent codes reached in this lens, for labels/highlighting
}

/// One earned achievement, resolved against the in-app catalog so the web needs no catalog.
nonisolated struct PublicAchievement: Codable {
    var id: String
    var title: String
    var detail: String
    var icon: String            // SF Symbol name (the web maps tiers to a medal glyph; icon is forward-compat)
    var tier: Int?              // MedalTier rawValue (0 bronze ... 3 platinum), nil for solo families
    var unlockedAt: Date?
    // Optional for existing snapshots. New shares carry the app's current catalog metadata.
    var category: String? = nil
    var members: [String]? = nil
}

/// Everything the web Passport surface renders, precomputed.
nonisolated struct PublicPassport: Codable {
    var worldDenominator: Int   // country denominator for "% of the world" under the user's count mode
    var continentsTotal: Int    // 7
    var totalPhotos: Int
    var longestStayDays: Int
    var lenses: [PublicLensStats]
}

/// Separately enabled public Maplight surface. Cells are generalized to geohash-4 and carry no
/// source/date metadata; exact origins never leave the private Maplight store.
nonisolated struct PublicMaplight: Codable {
    var radiusKilometers: Int
    var landSquareKilometers: Double
    var earthLandPercent: Double
    var countries: Int
    var origins: Int
    var generalizedCells: [String]
}

/// One explicitly marked item from the bundled Parks & Heritage catalog. Public links receive no
/// notes or photos; the website joins this small list to its display-only boundary resource.
nonisolated struct PublicFeaturedDestination: Codable, Hashable {
    var id: String
    var name: String
    var countryISO2: String
    var kind: String
    var status: String
    var latitude: Double
    var longitude: Double
}

nonisolated enum PublicFeaturedDestinationEngine {
    static func project(_ shared: [SharedMark]) -> [PublicFeaturedDestination] {
        let destinations = Dictionary(uniqueKeysWithValues:
            FeaturedDestinationCatalog.destinations.map { ($0.id, $0) })
        let statuses = FeaturedDestinationVisitEngine.statuses(in: shared)
        return statuses.compactMap { id, values in
            guard let destination = destinations[id],
                  let status = FeaturedDestinationVisitEngine.preferredStatus(in: values) else { return nil }
            return PublicFeaturedDestination(
                id: destination.id, name: destination.name,
                countryISO2: destination.countryISO2, kind: destination.kind.rawValue,
                status: status.rawValue, latitude: destination.latitude,
                longitude: destination.longitude)
        }.sorted { $0.id < $1.id }
    }
}

/// The full public snapshot. Encoded to a CloudKit `PublicSnapshot` record's `payload` asset; the
/// website proxies it to the browser as `/m/<id>/data`.
nonisolated struct PublicMapPayload: Codable, Identifiable {
    var id: UUID
    var displayName: String
    var exportedAt: Date
    var lenses: [String]            // TravelStatus raw values included
    var avatar: Data?              // downscaled JPEG (initials fallback on the web if nil)
    var marks: [SharedMark]        // reused from SharedProfile; already sanitized
    var passport: PublicPassport
    var achievements: [PublicAchievement]
    /// Optional keeps every snapshot published before Maplight decodable.
    var maplight: PublicMaplight? = nil
    /// Optional keeps every public snapshot from before 1.11.6 decodable.
    var featuredDestinations: [PublicFeaturedDestination]? = nil

    func encoded() -> Data {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        return (try? enc.encode(self)) ?? Data()
    }

    static func decode(_ data: Data) -> PublicMapPayload? {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(PublicMapPayload.self, from: data)
    }

    // Building reuses the live MarkController + AppState + achievement catalog, so it's iOS-only
    // (out of the read-only tvOS viewer + the App Clip, which never publish).
    #if !os(tvOS) && !APPCLIP
    @MainActor
    static func build(from marks: MarkController, appState: AppState, profile: Profile?,
                      avatar: Data?, lenses: Set<TravelStatus>,
                      includeMaplight: Bool = false,
                      includeFeaturedDestinations: Bool = false) -> PublicMapPayload {
        Log.measure("public.payloadBuild") {
            buildImpl(from: marks, appState: appState, profile: profile, avatar: avatar,
                      lenses: lenses, includeMaplight: includeMaplight,
                      includeFeaturedDestinations: includeFeaturedDestinations)
        }
    }

    @MainActor
    private static func buildImpl(from marks: MarkController, appState: AppState, profile: Profile?,
                                  avatar: Data?, lenses: Set<TravelStatus>,
                                  includeMaplight: Bool,
                                  includeFeaturedDestinations: Bool) -> PublicMapPayload {
        let chosen = lenses.isEmpty ? Set(TravelStatus.allCases) : lenses
        let allowed = Set(chosen.map(\.rawValue))

        let shared = marks.marks
            .filter { allowed.contains($0.statusRaw) }
            .map { m in
                SharedMark(kind: m.kindRaw, status: m.statusRaw, gazetteerID: m.gazetteerID, name: m.name,
                           countryISO2: m.countryISO2, regionCode: m.regionCode,
                           latitude: m.latitude, longitude: m.longitude,
                           daysSpent: m.daysSpent, photoCount: m.photoCount,
                           startDate: m.startDate, endDate: m.endDate)
            }

        let perLens = chosen.sorted { $0.rawValue < $1.rawValue }.map { lensStats($0, marks: marks, appState: appState) }
        let passport = PublicPassport(
            worldDenominator: appState.worldDenominator,
            continentsTotal: 7,
            totalPhotos: marks.totalPhotos,
            longestStayDays: marks.maxDaysAtLocale,
            lenses: perLens)

        let catalog = Achievements.forUser(marks, appState)
        let tiers = Achievements.medalTiers(catalog)
        let achievements = catalog.filter {
            $0.isUnlocked && (includeMaplight || !$0.id.hasPrefix("maplight-"))
        }.map { a in
            PublicAchievement(id: a.id, title: a.title, detail: a.detail, icon: a.icon,
                              tier: tiers[a.id]?.rawValue, unlockedAt: a.unlockedAt,
                              category: a.category.rawValue,
                              members: Achievements.requiredCountries(for: a.id).sorted())
        }
        let snapshot = includeMaplight ? MaplightSnapshotStore.load() : nil
        let maplight = snapshot.map {
            PublicMaplight(
                radiusKilometers: $0.radius.rawValue,
                landSquareKilometers: $0.landSquareKilometers,
                earthLandPercent: $0.earthLandPercent,
                countries: $0.countriesLit, origins: $0.originCount,
                generalizedCells: $0.generalizedCells)
        }
        let featuredDestinations = includeFeaturedDestinations
            ? PublicFeaturedDestinationEngine.project(shared)
            : nil

        Log.app.info("Built public payload: \(shared.count) marks, \(achievements.count) achievements, \(featuredDestinations?.count ?? 0) featured destinations, \(allowed.count) lens(es), maplight=\(maplight != nil)")
        return PublicMapPayload(
            id: UUID(), displayName: profile?.displayName ?? marks.profile?.displayName ?? String(localized: "Me"),
            exportedAt: .now, lenses: chosen.map(\.rawValue).sorted(), avatar: avatar,
            marks: shared, passport: passport, achievements: achievements, maplight: maplight,
            featuredDestinations: featuredDestinations)
    }

    @MainActor
    private static func lensStats(_ lens: TravelStatus, marks: MarkController, appState: AppState) -> PublicLensStats {
        let countrySet = marks.countryCodes(status: lens)
        let continents = appState.continentSet(countrySet)
        return PublicLensStats(
            lens: lens.rawValue,
            countries: appState.countedCount(countrySet),
            percent: appState.worldPercent(countrySet),
            continents: continents.count,
            regions: marks.count(kind: .region, status: lens),
            cities: marks.count(kind: .city, status: lens),
            airports: marks.count(kind: .airport, status: lens),
            continentCodes: continents.sorted())
    }
    #endif
}
