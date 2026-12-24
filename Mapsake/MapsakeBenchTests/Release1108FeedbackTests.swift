//
//  Release1108FeedbackTests.swift
//  MapsakeBenchTests
//
//  Regression coverage.
//

import XCTest
@testable import Mapsake

@MainActor
final class Release1108FeedbackTests: XCTestCase {
    func testOnThisDayExcludesVisitedPhotoRowForSameManualLivedPlace() throws {
        let day = try XCTUnwrap(Calendar.current.date(from: DateComponents(
            year: 2025, month: 8, day: 15
        )))
        let livedSeattle = PlaceMark(
            status: .lived, kind: .city, gazetteerID: "5809844", name: "Seattle",
            countryISO2: "US", regionCode: "US.WA", source: .manual
        )
        let photoSeattle = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "5809844", name: "Seattle",
            countryISO2: "US", regionCode: "US.WA", presenceDays: [day],
            photoCount: 3, source: .photo
        )
        let photoSeaTac = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "5809805", name: "SeaTac",
            countryISO2: "US", regionCode: "US.WA", presenceDays: [day],
            photoCount: 2, source: .photo
        )

        let livedKeys = Memories.livedLocationKeys(in: [livedSeattle, photoSeattle, photoSeaTac])
        XCTAssertEqual(
            Memories.placesExcludingLived(
                [photoSeattle, photoSeaTac], livedLocationKeys: livedKeys
            ).map(\.name),
            ["SeaTac"],
            "the same Seattle place must not survive through its photo-derived Visited row"
        )

        let livedOnlyStatuses = Memories.statusesAfterExcludingLived(
            [photoSeattle], livedLocationKeys: livedKeys
        )
        XCTAssertEqual(livedOnlyStatuses, [.lived])
        XCTAssertEqual(
            Memories.includedDayKeys(
                photoDays: [day], placeStatuses: [day: livedOnlyStatuses], excludeLived: true
            ),
            [],
            "photos must not turn an otherwise Lived-only date back into a notification"
        )

        let mixedStatuses = Memories.statusesAfterExcludingLived(
            [photoSeattle, photoSeaTac], livedLocationKeys: livedKeys
        )
        XCTAssertEqual(mixedStatuses, [.visited])
        XCTAssertEqual(
            Memories.includedDayKeys(
                photoDays: [day], placeStatuses: [day: mixedStatuses], excludeLived: true
            ),
            [day],
            "a different Visited place on the same day must remain visible"
        )
    }

    func testLocationIdentityIgnoresLensWithoutChangingStoredMarks() {
        let lived = PlaceMark(
            status: .lived, kind: .city, gazetteerID: "5809844", name: "Seattle",
            source: .manual
        )
        let visited = PlaceMark(
            status: .visited, kind: .city, gazetteerID: "5809844", name: "Seattle",
            source: .photo
        )

        XCTAssertEqual(
            CanonicalPlaceResolver.locationIdentity(lived),
            CanonicalPlaceResolver.locationIdentity(visited)
        )
        XCTAssertNotEqual(
            CanonicalPlaceResolver.placeIdentity(lived, includeDates: false),
            CanonicalPlaceResolver.placeIdentity(visited, includeDates: false),
            "existing status-aware identities and stored rows must remain independent"
        )
        XCTAssertEqual(lived.status, .lived)
        XCTAssertEqual(visited.status, .visited)
    }
}
