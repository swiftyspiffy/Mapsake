//
//  Release1114Tests.swift
//  MapsakeBenchTests
//
//  Regression coverage for imported-trip split and deletion report. Trip organization
//  is a sidecar projection: these operations must never rewrite or delete the underlying places.
//

import XCTest
@testable import Mapsake

final class Release1114Tests: XCTestCase {
    @MainActor
    func testSplitImportedTripDoesNotReattachTheOtherHalf() {
        let marks = fourCityImportedTrip()
        let original = SavedTrip(
            stopIDs: marks.map(\.id), title: "Test route",
            startDate: marks[0].startDate, endDate: marks[3].endDate)
        let split = SavedTripEditing.split(
            source: original,
            first: .init(ids: Array(marks[0...1]).map(\.id),
                         start: marks[0].startDate, end: marks[1].endDate),
            second: .init(ids: Array(marks[2...3]).map(\.id),
                          start: marks[2].startDate, end: marks[3].endDate))

        // Reverse the sidecars to prove correctness does not depend on equal-timestamp ordering.
        let assembled = Trip.assemble(marks: marks, savedTrips: split.reversed())

        XCTAssertEqual(assembled.count, 2)
        XCTAssertEqual(
            Set(assembled.map { Set($0.stops.map(\.id)) }),
            Set([Set(marks[0...1].map(\.id)), Set(marks[2...3].map(\.id))]))
        XCTAssertFalse(assembled.contains { $0.stops.count == 4 },
                       "automatic enrichment must not undo the user's split")
    }

    @MainActor
    func testRemoveFromTripPersistsAsExclusionWithoutChangingPlaceData() throws {
        let marks = fourCityImportedTrip()
        let source = SavedTrip(
            stopIDs: marks.map(\.id), title: "Keep writing", notes: "Trip notes",
            startDate: marks.first?.startDate, endDate: marks.last?.endDate)
        let placeDataBefore = marks.map(BackupService.MarkDTO.init)

        let update = SavedTripEditing.membershipUpdate(
            source: source,
            presentedIDs: marks.map(\.id),
            visibleIDs: marks.dropLast().map(\.id))
        let persisted = SavedTrip(
            id: source.id, stopIDs: update.stopIDs, title: source.title, notes: source.notes,
            startDate: source.startDate, endDate: source.endDate,
            excludedStopIDs: update.excludedStopIDs,
            createdAt: source.createdAt, updatedAt: source.updatedAt)
        let restored = try JSONDecoder().decode(
            SavedTrip.self, from: JSONEncoder().encode(persisted))
        let presentation = Trip(stops: marks, saved: restored)

        XCTAssertEqual(restored.stopIDs, marks.map(\.id),
                       "trip-local removal must retain durable place identity")
        XCTAssertEqual(restored.excludedStopIDSet, [marks[3].id])
        XCTAssertEqual(presentation.stops.map(\.id), marks.dropLast().map { $0.id })
        XCTAssertEqual(marks.map(BackupService.MarkDTO.init), placeDataBefore,
                       "editing trip membership must never rewrite imported/manual places")
    }

    func testDeletingTripKeepsPlacesReferencedBySiblingTrip() {
        let a = UUID(), shared = UUID(), c = UUID()
        let first = SavedTrip(stopIDs: [a, shared], excludedStopIDs: [shared])
        let sibling = SavedTrip(stopIDs: [shared, c])
        let trip = Trip(
            stops: [PlaceMark(status: .visited, kind: .city, name: "Only here"),
                    PlaceMark(status: .visited, kind: .city, name: "Shared")],
            saved: first)

        XCTAssertFalse(trip.destructiveStopIDs.contains(shared),
                       "a trip-local exclusion is never permission to delete a place")
        let deletable = SavedTripStore.deletableStopIDs(
            removingTripID: first.id,
            requested: [a, shared],
            from: [first, sibling])

        XCTAssertEqual(deletable, [a])
    }

    func testUnownedNewPhotoStopStillEnrichesSavedTripReadOnly() throws {
        let marks = fourCityImportedTrip()
        let saved = SavedTrip(
            stopIDs: [marks[0].id], title: "Original",
            startDate: marks[0].startDate, endDate: marks[1].endDate)
        marks[1].source = .photo

        let assembled = Trip.assemble(marks: Array(marks[0...1]), savedTrips: [saved])
        let trip = try XCTUnwrap(assembled.first { $0.saved?.id == saved.id })

        XCTAssertEqual(trip.stops.map(\.id), Array(marks[0...1]).map(\.id))
        XCTAssertEqual(saved.stopIDs, [marks[0].id],
                       "automatic enrichment must remain a read-only projection")
    }

    private func fourCityImportedTrip() -> [PlaceMark] {
        (0..<4).map { index in
            let day = Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 86_400))
            return PlaceMark(
                status: .visited, kind: .city, gazetteerID: "city-\(index)",
                name: "City \(index)", countryISO2: "DE",
                startDate: day, endDate: day, source: .imported)
        }
    }
}
