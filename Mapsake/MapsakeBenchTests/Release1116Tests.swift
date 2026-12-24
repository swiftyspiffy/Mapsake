//
//  Release1116Tests.swift
//  MapsakeBenchTests
//
//  Security-scope, Parks & Heritage boundary, friend/share, and user-data durability gates.
//

import CoreLocation
import XCTest
@testable import Mapsake

final class Release1116Tests: XCTestCase {
    func testWhatsNewAdds1116ToTheExistingMinorReleaseCard() throws {
        let release1116 = try XCTUnwrap(
            WhatsNew.releases.first { $0.patchVersion == "1.11.6" })
        XCTAssertEqual(release1116.patches.compactMap(\.version), ["1.11.6"])
        XCTAssertTrue(release1116.items.contains {
            $0.title == String(localized: "Protect every export")
        })
        XCTAssertTrue(release1116.items.contains {
            $0.title == String(localized: "Park boundaries on your Atlas")
        })
        XCTAssertTrue(release1116.items.contains {
            $0.title == String(localized: "Your private Passport Era")
        })
        XCTAssertTrue(release1116.items.contains {
            $0.title == String(localized: "Add every return visit")
        })
        XCTAssertTrue(release1116.items.contains {
            $0.title == String(localized: "Clearer facts and widgets")
        })
    }

    func testFeaturedBoundaryBundleOnlyReferencesStableCatalogIDs() {
        let catalog = Set(FeaturedDestinationCatalog.destinations.map(\.id))
        XCTAssertFalse(FeaturedDestinationBoundaryStore.boundaryIDs.isEmpty)
        XCTAssertTrue(FeaturedDestinationBoundaryStore.boundaryIDs.isSubset(of: catalog))
        XCTAssertGreaterThan(FeaturedDestinationBoundaryStore.featureCount, 50)
        XCTAssertLessThan(FeaturedDestinationBoundaryStore.ringCount, 900)
        XCTAssertLessThan(FeaturedDestinationBoundaryStore.pointCount, 80_000)
        XCTAssertEqual(FeaturedDestinationBoundaryStore.attribution, "© OpenStreetMap contributors")
    }

    func testEveryFeaturedBoundaryIsFiniteClosedAndDisplayBounded() {
        for id in FeaturedDestinationBoundaryStore.boundaryIDs {
            for ring in FeaturedDestinationBoundaryStore.rings(for: id) {
                XCTAssertGreaterThanOrEqual(ring.count, 4, id)
                XCTAssertLessThanOrEqual(ring.count, 300, id)
                XCTAssertEqual(ring.first?.latitude, ring.last?.latitude, id)
                XCTAssertEqual(ring.first?.longitude, ring.last?.longitude, id)
                XCTAssertTrue(ring.allSatisfy {
                    $0.latitude.isFinite && $0.longitude.isFinite
                        && (-90...90).contains($0.latitude)
                        && (-180...180).contains($0.longitude)
                }, id)
            }
        }
    }

    @MainActor
    func testBoundaryAndFriendProjectionCannotRewriteManualParkMarks() {
        let date = Date(timeIntervalSince1970: 1_750_000_000)
        let park = PlaceMark(
            status: .visited, kind: .custom, gazetteerID: "destination:us-yellowstone",
            name: "Yellowstone National Park", countryISO2: "US", startDate: date,
            endDate: date, presenceDays: [date], source: .manual)
        park.note = "A manual memory with no photo fallback"
        let before = BackupService.MarkDTO(park)

        let statuses = FeaturedDestinationVisitEngine.statuses(in: [park])
        _ = FeaturedDestinationBoundaryStore.rings(for: "us-yellowstone")
        let shared = SharedMark(
            kind: park.kindRaw, status: park.statusRaw, gazetteerID: park.gazetteerID,
            name: park.name, countryISO2: park.countryISO2, regionCode: park.regionCode,
            latitude: park.latitude, longitude: park.longitude, daysSpent: park.daysSpent,
            photoCount: park.photoCount, startDate: park.startDate, endDate: park.endDate)
        let friendStatuses = FeaturedDestinationVisitEngine.statuses(in: [shared])

        XCTAssertEqual(statuses["us-yellowstone"], [.visited])
        XCTAssertEqual(friendStatuses["us-yellowstone"], [.visited])
        XCTAssertEqual(BackupService.MarkDTO(park), before)
        XCTAssertEqual(park.note, "A manual memory with no photo fallback")
    }

    func testLegacyFriendMarksStillIdentifyParksWithoutANewSnapshotSchema() {
        let marks = [
            SharedMark(kind: PlaceKind.custom.rawValue, status: TravelStatus.lived.rawValue,
                       gazetteerID: "destination:ca-banff", name: "Banff National Park",
                       countryISO2: "CA", daysSpent: 2, photoCount: 0),
            SharedMark(kind: PlaceKind.city.rawValue, status: TravelStatus.visited.rawValue,
                       gazetteerID: "2950159", name: "Berlin", countryISO2: "DE",
                       daysSpent: 3, photoCount: 12),
        ]
        XCTAssertEqual(FeaturedDestinationVisitEngine.statuses(in: marks), ["ca-banff": [.lived]])
    }

    func testPublicParkProjectionIsSanitizedDeduplicatedAndBackwardCompatible() throws {
        let shared = [
            SharedMark(kind: PlaceKind.custom.rawValue, status: TravelStatus.visited.rawValue,
                       gazetteerID: "destination:us-yellowstone", name: "Private custom name",
                       countryISO2: "US", daysSpent: 3, photoCount: 50),
            SharedMark(kind: PlaceKind.custom.rawValue, status: TravelStatus.lived.rawValue,
                       gazetteerID: "destination:us-yellowstone", name: "Another private name",
                       countryISO2: "US", daysSpent: 40, photoCount: 500),
        ]
        let projected = PublicFeaturedDestinationEngine.project(shared)
        XCTAssertEqual(projected.count, 1)
        XCTAssertEqual(projected.first?.id, "us-yellowstone")
        XCTAssertEqual(projected.first?.status, TravelStatus.lived.rawValue)

        let payload = PublicMapPayload(
            id: UUID(), displayName: "Traveler", exportedAt: Date(timeIntervalSince1970: 1_800_000_000),
            lenses: [TravelStatus.visited.rawValue], avatar: nil, marks: [],
            passport: PublicPassport(
                worldDenominator: 195, continentsTotal: 7, totalPhotos: 0,
                longestStayDays: 0, lenses: []),
            achievements: [], maplight: nil, featuredDestinations: projected)
        let encoded = payload.encoded()
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("note"))

        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacy.removeValue(forKey: "featuredDestinations")
        let decoded = try XCTUnwrap(PublicMapPayload.decode(JSONSerialization.data(withJSONObject: legacy)))
        XCTAssertNil(decoded.featuredDestinations)
    }

    func testParksPublicSurfaceIsExplicitAndRepublishesItsSanitizedPayload() {
        XCTAssertTrue(PublicShareSurface.defaultCases.contains(.parks))
        XCTAssertEqual(
            PublicShareSurface.set(fromCSV: "atlas,map,passport,achievements"),
            [.atlas, .map, .passport, .achievements],
            "an existing explicit link must not gain Parks & Heritage without its owner enabling it")
        XCTAssertTrue(PublicShareSurface.parks.requiresPayloadRepublish)
        XCTAssertTrue(PublicShareSurface.maplight.requiresPayloadRepublish)
        XCTAssertTrue(PublicShareSurface.allCases.allSatisfy(\.requiresPayloadRepublish))
    }

    func testParksBoundaryProjectionBenchmark() throws {
        try XCTSkipUnless(BenchTiers.includes(.small), "small tier disabled for this run")
        var points = 0
        Bench.measure(
            "parks.boundaryProjection@small", op: "parks.boundaryProjection",
            tier: .small, iterations: 30, warmup: 2
        ) {
            points = FeaturedDestinationBoundaryStore.boundaryIDs.reduce(0) {
                $0 + FeaturedDestinationBoundaryStore.rings(for: $1).reduce(0) { $0 + $1.count }
            }
        }
        XCTAssertEqual(points, FeaturedDestinationBoundaryStore.pointCount)
    }

    func testFriendParksComparisonBenchmark() throws {
        try XCTSkipUnless(BenchTiers.includes(.small), "small tier disabled for this run")
        let destinations = Array(FeaturedDestinationCatalog.destinations.prefix(120))
        let you = destinations.enumerated().compactMap { index, destination -> SharedMark? in
            guard index.isMultiple(of: 2) else { return nil }
            return SharedMark(kind: PlaceKind.custom.rawValue, status: TravelStatus.visited.rawValue,
                              gazetteerID: "destination:\(destination.id)", name: destination.name,
                              countryISO2: destination.countryISO2, daysSpent: 1, photoCount: 0)
        }
        let them = destinations.enumerated().compactMap { index, destination -> SharedMark? in
            guard index.isMultiple(of: 3) else { return nil }
            return SharedMark(kind: PlaceKind.custom.rawValue, status: TravelStatus.visited.rawValue,
                              gazetteerID: "destination:\(destination.id)", name: destination.name,
                              countryISO2: destination.countryISO2, daysSpent: 1, photoCount: 0)
        }
        var common = Set<String>()
        Bench.measure(
            "friends.parksCompare@small", op: "friends.parksCompare",
            tier: .small, iterations: 100, batch: 20
        ) {
            let lhs = Set(FeaturedDestinationVisitEngine.statuses(in: you).keys)
            let rhs = Set(FeaturedDestinationVisitEngine.statuses(in: them).keys)
            common = lhs.intersection(rhs)
        }
        XCTAssertFalse(common.isEmpty)
    }
}
