import XCTest
@testable import Mapsake

@MainActor
final class Release1121TripTests: XCTestCase {
    private let first = Date(timeIntervalSince1970: 1_750_000_000)

    func testExplicitJourneyWithMissingPlaceNeverAdoptsAnUnrelatedVisit() {
        let place = PlaceMark(status: .visited, kind: .city, gazetteerID: "fixture:unrelated",
                              name: "Unrelated visit", countryISO2: "DE",
                              startDate: first, endDate: first, source: .photo)
        let saved = SavedTrip(stopIDs: [UUID()], title: "My own journey", notes: "Preserve",
                              startDate: first, endDate: first, independentDates: true)
        let before = BackupService.MarkDTO(place)
        let result = CrossPlatformExperienceProjection.recentTrips(
            from: [place], savedTrips: [CrossPlatformSavedTripInput(saved)])
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result.first { $0.id == saved.id.uuidString }?.stopNames, [])
        XCTAssertEqual(result.first { $0.id == saved.id.uuidString }?.countryISO2, [])
        XCTAssertEqual(BackupService.MarkDTO(place), before)

        let undated = PlaceMark(status: .visited, kind: .city, gazetteerID: "fixture:undated",
                                name: "My manual place", countryISO2: "IT", note: "Keep", source: .manual)
        var linked = saved
        linked.stopIDs = [undated.id]
        let timeline = Trip.assemble(marks: [place, undated], savedTrips: [linked])
        XCTAssertEqual(timeline.count, 2)
        XCTAssertEqual(timeline.first { $0.saved?.id == linked.id }?.stops.map(\.id), [undated.id])
        let companion = CrossPlatformExperienceProjection.recentTrips(
            from: [place, undated], savedTrips: [CrossPlatformSavedTripInput(linked)])
        XCTAssertEqual(companion.count, 2)
        XCTAssertEqual(companion.first { $0.id == linked.id.uuidString }?.stopNames, [undated.name])
        XCTAssertNil(undated.startDate)
        XCTAssertEqual(undated.note, "Keep")
    }

    func testAmbiguousLegacyJourneysRemainVisibleInsteadOfGuessingMembership() {
        let place = PlaceMark(status: .visited, kind: .city, gazetteerID: "fixture:ambiguous",
                              name: "Ambiguous destination", countryISO2: "DE",
                              startDate: first, endDate: first, source: .manual)
        let saved = [savedTrip(stopIDs: [UUID()], title: "Keep first"),
                     savedTrip(stopIDs: [UUID()], title: "Keep second")]
        let result = CrossPlatformExperienceProjection.recentTrips(from: [place], savedTrips: saved)
        XCTAssertEqual(result.count, 3, "An ambiguous date match must not hide any existing journey")
        XCTAssertEqual(Set(result.map(\.title)), ["Keep first", "Keep second", place.name])
    }

    func testExplicitSameDayJourneysDoNotHideEachOthersWriting() {
        let city = PlaceMark(status: .visited, kind: .city, gazetteerID: "fixture:same-day",
                             name: "Same day destination", countryISO2: "DE", startDate: first,
                             endDate: first, source: .manual)
        let saved = ["Morning", "Evening"].map {
            SavedTrip(stopIDs: [city.id], title: $0, notes: "Keep \($0)",
                      startDate: first, endDate: first, independentDates: true)
        }
        XCTAssertEqual(Trip.assemble(marks: [city], savedTrips: saved).count, 2)
        let companion = CrossPlatformExperienceProjection.recentTrips(
            from: [city], savedTrips: saved.map(CrossPlatformSavedTripInput.init))
        XCTAssertEqual(Set(companion.map(\.title)), ["Morning", "Evening"])
        XCTAssertEqual(saved.map(\.notes), ["Keep Morning", "Keep Evening"])
    }

    func testLegacyTripPayloadsPreserveDatesNotesAndIndependentJourneyOwnership() throws {
        let saved = SavedTrip(stopIDs: [UUID()], title: "Historical visit", notes: "Handwritten note",
                              startDate: first, endDate: first, independentDates: true)
        var legacy = saved
        legacy.independentDates = nil
        let bytes = try JSONEncoder().encode(legacy)
        XCTAssertEqual(try JSONDecoder().decode(SavedTrip.self, from: bytes), legacy)
        let merged = SavedTripSyncMerge.resolving(
            incoming: SavedTripSyncCandidate(trip: legacy, coverIsPresent: nil), local: saved)
        XCTAssertEqual(merged.independentDates, true)
        XCTAssertEqual(merged.notes, saved.notes)
        XCTAssertEqual(merged.stopIDs, saved.stopIDs)
        XCTAssertEqual(merged.startDate, saved.startDate)
        XCTAssertEqual(SavedTripStore.mergingBackup([saved], into: [legacy]).first?.independentDates, true)
        let split = SavedTripEditing.split(source: saved,
            first: .init(ids: saved.stopIDs, start: first, end: first),
            second: .init(ids: saved.stopIDs, start: first, end: first))
        XCTAssertEqual(split.count, 2)
        XCTAssertTrue(split.allSatisfy { $0.independentDates == true })
    }

    func testAddingAnOlderVisitDoesNotHideAnExistingPhotoJourneyAtTheSamePlace() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Change-history fixtures are Simulator-only")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mapsake-trip-date-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SavedTripStore(fileURL: root.appendingPathComponent("trips.json"))
        BenchWorld.retain(store)
        let city = PlaceMark(status: .visited, kind: .city, gazetteerID: "fixture:repeat",
                             name: "Repeat destination", countryISO2: "DE", startDate: first,
                             endDate: first, photoCount: 10, source: .photo)
        let before = BackupService.MarkDTO(city)
        let old = first.addingTimeInterval(-365 * 86_400)
        let saved = try store.create(stopIDs: [city.id], title: "Old holiday", notes: "Keep",
                                     startDate: old, endDate: old)
        XCTAssertEqual(Trip.assemble(marks: [city], savedTrips: [saved]).count, 2)
        let portable = CrossPlatformSavedTripInput(saved)
        XCTAssertEqual(CrossPlatformExperienceProjection.recentTrips(from: [city], savedTrips: [portable]).count, 2)
        XCTAssertEqual(BackupService.MarkDTO(city), before)
        let payload = try JSONDecoder().decode(SyncedTripPayload.self,
            from: JSONEncoder().encode(SyncedTripPayload(saved)))
        XCTAssertEqual(payload.trip.independentDates, true)
    }

    func testCreationCannotOverwriteAnUnreadableExistingTripFile() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Change-history fixtures are Simulator-only")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mapsake-trip-invalid-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("trips.json")
        let bytes = Data("unreadable but irreplaceable existing data".utf8)
        try bytes.write(to: file)
        let store = SavedTripStore(fileURL: file)
        BenchWorld.retain(store)
        XCTAssertThrowsError(try store.create(stopIDs: [UUID()], title: "New", notes: "",
                                               startDate: first, endDate: first))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertTrue(store.trips.isEmpty)
    }

    func testCreatingDatedTripIsAdditiveDurableAndDoesNotRedateItsPlaces() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Change-history fixtures are Simulator-only")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mapsake-trip-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("saved-trips.json")
        let city = PlaceMark(status: .visited, kind: .city, gazetteerID: "fixture:rome",
                             name: "Rome", countryISO2: "IT", note: "Keep this handwritten note", source: .manual)
        let before = BackupService.MarkDTO(city)
        let store = SavedTripStore(fileURL: file)
        BenchWorld.retain(store)
        let sharedHistoryBefore = TravelChangeHistoryStore.shared.entries
        let initial = try store.create(stopIDs: [city.id], title: "First holiday", notes: "My notes",
                                       startDate: first, endDate: first)
        let created = try store.create(stopIDs: [city.id, city.id], title: "Old holiday", notes: "",
            startDate: first.addingTimeInterval(-365 * 86_400), endDate: first.addingTimeInterval(-360 * 86_400))
        XCTAssertEqual(store.trips.first, initial)
        XCTAssertEqual(created.stopIDs, [city.id])
        // The existing sidecar codec uses whole-second ISO 8601 timestamps. Compare every field
        // at that established precision; do not change the on-disk format for this UI addition.
        let expected = store.trips.map { trip in
            var value = trip
            value.createdAt = Date(timeIntervalSince1970: floor(trip.createdAt.timeIntervalSince1970))
            value.updatedAt = Date(timeIntervalSince1970: floor(trip.updatedAt.timeIntervalSince1970))
            return value
        }
        let reloaded = SavedTripStore(fileURL: file)
        BenchWorld.retain(reloaded)
        XCTAssertEqual(reloaded.trips, expected)
        XCTAssertEqual(Trip.assemble(marks: [city], savedTrips: store.trips).count, 2)
        XCTAssertEqual(BackupService.MarkDTO(city), before)
        let persisted = try Data(contentsOf: file)
        XCTAssertThrowsError(try store.create(stopIDs: [], title: "Invalid", notes: "",
                                               startDate: first, endDate: first))
        XCTAssertThrowsError(try store.create(stopIDs: [city.id], title: "Invalid", notes: "",
                                               startDate: first, endDate: first.addingTimeInterval(-1)))
        XCTAssertEqual(try Data(contentsOf: file), persisted)
        XCTAssertEqual(store.trips.count, 2)
        XCTAssertEqual(TravelChangeHistoryStore.shared.entries, sharedHistoryBefore,
                       "Isolated file tests must not add undo records to the shared store")
    }

    func testTripCreationWriteFailureDoesNotPublishOrReplaceExistingTrips() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores, "Change-history fixtures are Simulator-only")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mapsake-trip-failure-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SavedTripStore(fileURL: root.appendingPathComponent("absent-parent/trips.json"))
        BenchWorld.retain(store)
        XCTAssertThrowsError(try store.create(stopIDs: [UUID()], title: "Do not lose", notes: "",
                                               startDate: first, endDate: first))
        XCTAssertTrue(store.trips.isEmpty)
    }

    func testRecoveredCompanionJourneyKeepsFlagsAndStopsWithoutEditingStoredMembership() {
        for (name, country) in [("Dresden", "DE"), ("Semperoper", "DE"), ("Rome", "IT"), ("Kyoto", "JP")] {
            let stop = PlaceMark(status: .visited, kind: .city, gazetteerID: "fixture:\(name)",
                                 name: name, countryISO2: country, startDate: first,
                                 endDate: first, photoCount: 10, source: .photo)
            let saved = savedTrip(stopIDs: [UUID()], title: name)
            let before = BackupService.MarkDTO(stop)
            let result = CrossPlatformExperienceProjection.recentTrips(from: [stop], savedTrips: [saved])
            XCTAssertEqual(result.count, 1, name)
            XCTAssertEqual(result.first?.stopNames, [name])
            XCTAssertEqual(result.first?.countryISO2, [country])
            XCTAssertEqual(result.first?.photoCount, 10)
            XCTAssertEqual(BackupService.MarkDTO(stop), before)
            XCTAssertNotEqual(saved.stopIDs, [stop.id], "Projection must not repair durable IDs")
        }
    }

    func testSavingOneVisitDoesNotRemoveOtherWatchJourneysAtSamePlace() {
        let later = first.addingTimeInterval(60 * 86_400)
        let city = PlaceMark(status: .visited, kind: .city, gazetteerID: "fixture:dresden",
                             name: "Dresden", countryISO2: "DE", startDate: first,
                             endDate: later, presenceDays: [first, later], source: .photo)
        let original = BackupService.MarkDTO(city)
        let result = CrossPlatformExperienceProjection.recentTrips(
            from: [city], savedTrips: [savedTrip(stopIDs: [city.id], title: "First visit")])
        XCTAssertEqual(result.count, 2)
        XCTAssertTrue(result.contains { $0.startDate == later })
        XCTAssertEqual(BackupService.MarkDTO(city), original)
    }

    func testEquivalentCompanionSidecarsDoNotCreateDuplicateRows() {
        let city = PlaceMark(status: .visited, kind: .city, gazetteerID: "fixture:vienna",
                             name: "Vienna", countryISO2: "AT", startDate: first,
                             endDate: first, source: .photo)
        let saved = [savedTrip(stopIDs: [city.id], title: "Vienna"),
                     savedTrip(stopIDs: [city.id], title: "Vienna")]
        let result = CrossPlatformExperienceProjection.recentTrips(from: [city], savedTrips: saved)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(saved.count, 2, "Deduplication is presentation-only")
    }

    private func savedTrip(stopIDs: [UUID], title: String) -> CrossPlatformSavedTripInput {
        CrossPlatformSavedTripInput(id: UUID(), stopIDs: stopIDs, title: title,
            startDate: first, endDate: first, isHiddenFromHistory: false,
            excludedStopIDs: [], createdAt: first, updatedAt: first)
    }
}
