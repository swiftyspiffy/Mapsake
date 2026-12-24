//
//  Release11110ClockTests.swift
//  MapsakeBenchTests
//
//  Broad regressions for clock, widget, and Watch feedback. Every projection snapshots
//  its manual source records so presentation changes cannot become one-way data mutations.
//

import XCTest
@testable import Mapsake

@MainActor
final class Release11110ClockTests: XCTestCase {
    private let fixedDate = Date(timeIntervalSince1970: 1_788_739_200)

    func testFavoriteClocksCanSortWestToEastOrKeepPinnedOrder() {
        let values = [
            clock("tokyo", "Tokyo", "JP", "Asia/Tokyo", 139.69),
            clock("los-angeles", "Los Angeles", "US", "America/Los_Angeles", -118.24),
            clock("berlin", "Berlin", "DE", "Europe/Berlin", 13.41),
            clock("sydney", "Sydney", "AU", "Australia/Sydney", 151.21),
        ]
        let favorites = ["tokyo", "berlin", "los-angeles"]

        let geographic = WorldClockFavorites.ordered(
            values, favoriteIDs: favorites, query: "", locale: Locale(identifier: "de_DE"),
            favoriteOrder: .westToEast, at: fixedDate)
        let pinned = WorldClockFavorites.ordered(
            values, favoriteIDs: favorites, query: "", locale: Locale(identifier: "de_DE"),
            favoriteOrder: .pinned, at: fixedDate)

        XCTAssertEqual(Array(geographic.prefix(3)).map(\.id),
                       ["los-angeles", "berlin", "tokyo"])
        XCTAssertEqual(Array(pinned.prefix(3)).map(\.id), favorites)
        XCTAssertEqual(geographic.last?.id, "sydney")
    }

    func testClockWidgetProgressPreferenceIsReversibleAndLegacySafe() throws {
        let legacy = Data("""
        {"backgroundTop":"4E6FA6FF","backgroundBottom":"131D38FF",
        "unvisitedLand":"687386FF","accent":"FFD479FF","text":"FFFFFFFF",
        "layout":"balanced","showsRegionalDetail":false}
        """.utf8)

        let decoded = try JSONDecoder().decode(WidgetStylePreference.self, from: legacy)
        XCTAssertTrue(decoded.showsProgressBadge)
        var customized = decoded
        customized.showsProgressBadge = false
        let restored = try JSONDecoder().decode(
            WidgetStylePreference.self, from: JSONEncoder().encode(customized))
        XCTAssertFalse(restored.showsProgressBadge)
        XCTAssertEqual(restored.backgroundTop, decoded.backgroundTop)
        XCTAssertEqual(restored.layout, decoded.layout)
    }

    func testEverySavedClockChoiceRemainsVisibleAndReachesTheSnapshot() throws {
        let rows = GazetteerService.shared.clockCities(limit: 96)
        XCTAssertGreaterThan(rows.count, TravelClockWidgetProjection.maximumCandidates)
        let marks = rows.compactMap(mark(from:))
        let before = marks.map(BackupService.MarkDTO.init)
        let boundedIDs = Set(TravelClockWidgetProjection.candidates(from: marks).map(\.id))
        let all = TravelClockWidgetProjection.configurableCandidates(from: marks)
        let choice = try XCTUnwrap(all.first { !boundedIDs.contains($0.id) })

        let snapshot = TravelClockWidgetProjection.snapshotCandidates(
            from: marks, preferredIDs: [choice.id])
        let watch = TravelClockWidgetProjection.selection(
            from: snapshot, preferredIDs: [choice.id], at: fixedDate, count: 6)

        XCTAssertTrue(all.contains { $0.id == choice.id })
        XCTAssertTrue(snapshot.contains { $0.id == choice.id })
        XCTAssertEqual(watch.map(\.id), [choice.id])
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
    }

    func testWatchTripProjectionDoesNotStopAtEightAndNeverMutatesManualHistory() {
        let calendar = Calendar(identifier: .gregorian)
        let marks = (0..<14).map { index in
            let day = calendar.date(
                byAdding: .day, value: index * 20,
                to: Date(timeIntervalSince1970: 1_735_689_600))!
            return PlaceMark(
                status: .visited, kind: .city, gazetteerID: "watch-trip-\(index)",
                name: "Manual stop \(index)", latitude: Double(index),
                longitude: Double(index), countryISO2: index.isMultiple(of: 2) ? "DE" : "US",
                startDate: day, endDate: day, note: "Keep note \(index)", source: .manual)
        }
        let before = marks.map(BackupService.MarkDTO.init)

        let allTrips = CrossPlatformExperienceProjection.recentTrips(from: marks)
        let explicitlyBounded = CrossPlatformExperienceProjection.recentTrips(from: marks, limit: 8)

        XCTAssertEqual(allTrips.count, marks.count)
        XCTAssertEqual(explicitlyBounded.count, 8)
        XCTAssertGreaterThan(allTrips.count, 8)
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
        XCTAssertEqual(marks.last?.note, "Keep note 13")
    }

    private func clock(
        _ id: String, _ name: String, _ country: String, _ zone: String, _ longitude: Double
    ) -> WorldClockEntry {
        WorldClockEntry(
            markID: nil, gazetteerID: id, name: name, countryISO2: country,
            timeZone: TimeZone(identifier: zone)!, latitude: 0, longitude: longitude)
    }

    private func mark(from row: GazetteerClockCity) -> PlaceMark? {
        guard let latitude = row.place.latitude, let longitude = row.place.longitude,
              let country = row.place.countryISO2 else { return nil }
        return PlaceMark(
            status: .visited, kind: .city, gazetteerID: row.place.rawID,
            name: row.place.name, latitude: latitude, longitude: longitude,
            countryISO2: country, note: "Manual data must survive", source: .manual)
    }
}
