import XCTest
@testable import Mapsake

@MainActor
final class TVReadOnlyProjectionTests: XCTestCase {
    func testSavedTripDrillDownPreservesExplicitMembershipAndExclusions() throws {
        let day = Date(timeIntervalSince1970: 1_750_000_000)
        let included = PlaceMark(status: .visited, kind: .city, gazetteerID: "fixture:included",
                                 name: "Included", countryISO2: "DE", startDate: day, endDate: day)
        let excluded = PlaceMark(status: .visited, kind: .city, gazetteerID: "fixture:excluded",
                                 name: "Excluded", countryISO2: "DE", startDate: day, endDate: day)
        let before = [included, excluded].map(BackupService.MarkDTO.init)
        let saved = CrossPlatformSavedTripInput(id: UUID(), stopIDs: [included.id, excluded.id], title: "Saved",
            startDate: day, endDate: day, isHiddenFromHistory: false, excludedStopIDs: [excluded.id],
            createdAt: day, updatedAt: day, independentDates: true)
        let result = CrossPlatformExperienceProjection.recentTrips(from: [included, excluded], savedTrips: [saved])
        let trip = try XCTUnwrap(result.first { $0.id == saved.id.uuidString })
        XCTAssertEqual(trip.stopIDs, [included.id])
        let enriched = CrossPlatformExperienceSnapshot(recentTrips: [trip], featuredPlaces: [])
            .countingPhotos([TripPhotoAsset(id: "photo", date: day)])
        XCTAssertEqual(enriched.recentTrips.first?.stopIDs, [included.id])
        XCTAssertEqual(enriched.recentTrips.first?.photoCount, 1)
        XCTAssertEqual([included, excluded].map(BackupService.MarkDTO.init), before)
    }

    func testOlderCompanionPayloadWithoutMembershipStillDecodes() throws {
        let original = CrossPlatformTripSummary(id: "legacy", title: "Journey", startDate: .distantPast,
            endDate: .distantPast, stopNames: ["Berlin"], countryISO2: ["DE"], photoCount: 4)
        let encoded = try JSONEncoder().encode(original)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json.removeValue(forKey: "stopIDs")
        let decoded = try JSONDecoder().decode(CrossPlatformTripSummary.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.stopIDs)
        XCTAssertEqual(decoded.title, "Journey")
        XCTAssertEqual(decoded.countryISO2, ["DE"])
    }

    func testBodyClockSeparatesCalendarOnlyEvidenceFromPhotoTimestamps() {
        let day = Date(timeIntervalSince1970: 1_750_000_000)
        let manual = [BodyClockProjection.Sample(date: day, lat: 0, lon: -120, name: "West", hasExactTime: false),
                      BodyClockProjection.Sample(date: day.addingTimeInterval(86_400), lat: 0, lon: 30, name: "East", hasExactTime: false)]
        let stats = BodyClockProjection.evaluate(homeLongitude: -120, samples: manual)
        XCTAssertEqual(stats.daysTracked, 2)
        XCTAssertEqual(stats.zonesCrossed, 10)
        XCTAssertEqual(stats.longestDayHours, 24, "Date-only marks cannot establish hours within a day")
        XCTAssertEqual(stats.shortestDayHours, 24)
    }

    func testExplicitPhotoExclusionIsHonoredWithoutChangingAnnotations() {
        let meta = PhotoMeta(lat: 52.52, lon: 13.405, date: .now, device: nil, altitude: nil,
                             speed: nil, screenshot: false, edited: false)
        let data = PhotoLibraryBackup(photos: ["excluded": PhotoUserAnnotation(note: "Private", generalFavorite: true)])
        let original = data
        let records = PhotoSearchEngine.build(metadata: ["excluded": meta], userData: data, excludedAssetIDs: ["excluded"])
        XCTAssertTrue(records.isEmpty)
        XCTAssertEqual(data, original)
    }

    func testPhotoHeatmapUsesAvailableAssetsInsteadOfAccumulatedMarkCounts() {
        let mark = PlaceMark(status: .visited, kind: .country, gazetteerID: "DE", name: "Germany",
                             countryISO2: "DE", photoCount: 999)
        XCTAssertEqual(DataMapMetric.values([mark], .photos, photoCounts: ["DE": 3]), ["DE": 3])
        XCTAssertTrue(DataMapMetric.values([mark], .photos, photoCounts: [:]).isEmpty,
                      "Revoked or unavailable images must not survive in the photo layer")
        XCTAssertEqual(mark.photoCount, 999, "Presentation must not repair or rewrite the synced mark")
    }

    func testTimeHeatmapCountsCoarsestLevelWithoutMultiplyingHierarchy() {
        let date = Date(timeIntervalSince1970: 1_750_000_000)
        let country = PlaceMark(status: .visited, kind: .country, name: "Germany", countryISO2: "DE",
                                presenceDays: [date])
        let city = PlaceMark(status: .visited, kind: .city, name: "Berlin", countryISO2: "DE",
                             presenceDays: [date])
        XCTAssertEqual(DataMapMetric.values([country, city], .time), ["DE": 1])
    }

    func testThenAndNowUsesPassedPhotoEvidenceAndDropsExcludedPair() {
        let first = Date(timeIntervalSince1970: 1_500_000_000)
        let last = first.addingTimeInterval(4 * 31_557_600)
        func meta(_ date: Date) -> PhotoMeta {
            PhotoMeta(lat: 52.52, lon: 13.405, date: date, device: nil, altitude: nil,
                      speed: nil, screenshot: false, edited: false)
        }
        let pairs = ThenAndNow.build(spots: [("then", meta(first)), ("now", meta(last))])
        XCTAssertEqual(pairs.count, 1)
        XCTAssertEqual(pairs.first?.thenID, "then")
        XCTAssertEqual(pairs.first?.nowID, "now")
        XCTAssertTrue(ThenAndNow.build(spots: [("now", meta(last))]).isEmpty,
                      "Removing one authorized source photo must remove the comparison")
    }

    func testSharedPhotoEvidenceAddsPolarProgressWithoutMutatingMarkEvidence() {
        let original = AchievementExplorerInput(countries: [], countryDates: [:], points: [])
        let meta = PhotoMeta(lat: 78.2, lon: 15.6, date: Date(timeIntervalSince1970: 1_750_000_000),
                             device: nil, altitude: 10, speed: nil, screenshot: false, edited: false)
        let evidence = AchievementExplorerEngine.addingPhotos([("polar", meta)], to: original)
        XCTAssertTrue(original.points.isEmpty)
        XCTAssertEqual(evidence.points.count, 1)
        XCTAssertTrue(evidence.points[0].isPhoto)
        let snapshot = AchievementExplorerEngine.evaluate(evidence)
        XCTAssertEqual(snapshot.metrics["explorer-polar"]?.progress, 1)
        XCTAssertEqual(snapshot.metrics["explorer-line-crosser"]?.progress, 1,
                       "One northern photo cannot establish travel in both hemispheres")
    }
}
