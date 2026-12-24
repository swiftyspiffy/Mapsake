import XCTest
import SwiftData
@testable import Mapsake

@MainActor final class ComfortImprovementsTests: XCTestCase {
    private func paris() throws -> GazetteerPlace {
        try XCTUnwrap(GazetteerService.shared.search("Paris", limit: 20).first { $0.kind == .city && $0.countryISO2 == "FR" })
    }

    func testProposedFiltersDoNotChangePreferencesAndUseExplicitInputs() throws {
        let original = PhotoFilterConfiguration()
        var proposed = original
        proposed.disabledDevices = ["Other phone"]
        proposed.altitudeEnabled = true; proposed.maxAltitude = 1000
        proposed.excludeScreenshots = true
        let points = [
            "immich:ground": PhotoMeta(lat: 48.85, lon: 2.35, date: .now, device: "My phone", altitude: 100, speed: nil, screenshot: false, edited: false),
            "immich:flight": PhotoMeta(lat: 48.85, lon: 2.35, date: .now, device: "My phone", altitude: 9000, speed: nil, screenshot: false, edited: false),
            "immich:other": PhotoMeta(lat: 48.85, lon: 2.35, date: .now, device: "Other phone", altitude: 100, speed: nil, screenshot: false, edited: false),
        ]
        XCTAssertEqual(PhotoMetadataStore.filteredSpots(points, settings: proposed).map(\.id), ["immich:ground"])
        XCTAssertEqual(PhotoFilterConfiguration(), original)
    }

    func testFilterReviewProtectsManualAndCloudEvidenceButListsExplicitExclusions() {
        let manual = PlaceMark(status: .visited, kind: .country, gazetteerID: "FR", name: "France")
        let photo = PlaceMark(status: .visited, kind: .country, gazetteerID: "DE", name: "Germany", source: .photo)
        let imported = PlaceMark(status: .next, kind: .country, gazetteerID: "JP", name: "Japan", source: .imported)
        var settings = PhotoFilterConfiguration(); settings.blacklist = [:]
        let derivation = ImportEngine.PhotoMarkDerivation(coveredKeys: [], previouslyCoveredKeys: [], filtered: [], cachedAssetCount: 0)
        let local = PhotoFilterReview.build(derivation: derivation, settings: settings, marks: [manual, photo, imported],
            preservesSharedEvidence: false, fingerprint: 0, marksRevision: 0)
        XCTAssertEqual(local.removals.count, 1)
        XCTAssertTrue(local.removals[0].contains("Germany"))
        let cloud = PhotoFilterReview.build(derivation: derivation, settings: settings, marks: [manual, photo, imported],
            preservesSharedEvidence: true, fingerprint: 0, marksRevision: 0)
        XCTAssertTrue(cloud.removals.isEmpty)
        settings.blacklist = ["country:JP": "Japan", "country:FR": "France"]
        let excluded = PhotoFilterReview.build(derivation: derivation, settings: settings, marks: [manual, photo, imported],
            preservesSharedEvidence: true, fingerprint: 0, marksRevision: 0)
        XCTAssertEqual(excluded.removals.count, 1)
        XCTAssertTrue(excluded.removals[0].contains("Japan"))
        XCTAssertNil(manual.startDate); XCTAssertEqual(imported.status, .next)
    }

    func testTripDraftSurvivesRestartAndCompletionClearsOnlyItsFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PersonalDraftStore(directory: directory)
        let initial = TripCreationDraft(title: "", notes: "", start: .distantPast, end: .distantPast, selected: [])
        var edited = initial; edited.title = "Holiday"; edited.selected = [UUID()]
        let controller = PersonalDraftController(store: store)
        controller.prepare(initial, key: "trip", record: nil); controller.capture(edited)
        let restarted = PersonalDraftController(store: PersonalDraftStore(directory: directory))
        restarted.prepare(initial, key: "trip", record: nil)
        XCTAssertFalse(restarted.canSave)
        XCTAssertEqual(restarted.recovered(TripCreationDraft.self), edited)
        restarted.capture(initial)
        XCTAssertEqual(try store.load("trip")?.payload, JSONEncoder.sortedData(edited))
        restarted.resume(); restarted.complete()
        XCTAssertFalse(restarted.canSave)
        XCTAssertNil(try store.load("trip"))
    }

    func testChangedSourceCannotBeOverwrittenByAnOpenEditor() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PersonalDraftStore(directory: directory), controller = PersonalDraftController(store: store)
        let initial = ProfileEditDraft(name: "Saved", avatar: nil, banner: nil)
        var edited = initial; edited.name = "Unfinished"
        var revision = PersonalizationRevision(nil); revision.payload = Data("original".utf8)
        controller.prepare(initial, key: "guarded", record: nil, sourceRevision: revision)
        controller.capture(edited)
        let before = try XCTUnwrap(store.load("guarded"))
        XCTAssertFalse(controller.matchesSource(Data("changed elsewhere".utf8)))
        XCTAssertFalse(controller.canSave)
        XCTAssertEqual(try store.load("guarded"), before)
    }

    func testInlineDraftCheckpointAllowsFurtherEditing() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PersonalDraftStore(directory: directory), controller = PersonalDraftController(store: PersonalDraftStore(directory: directory))
        let initial = ProfileEditDraft(name: "Before", avatar: nil, banner: nil)
        var first = initial; first.name = "After"
        controller.prepare(initial, key: "inline", record: nil); controller.capture(first)
        controller.checkpoint(first)
        XCTAssertNil(try store.load("inline"))
        var second = first; second.name = "Another edit"
        controller.capture(second)
        XCTAssertNotNil(try store.load("inline"))
        XCTAssertTrue(controller.hasChanges(second))
    }

    func testUnifiedHistoryKeepsRepeatVisitsPlansAndTripsDistinctWithoutWrites() throws {
        let place = try paris()
        func mark(_ date: Date, status: TravelStatus = .visited) -> PlaceMark {
            PlaceMark(status: status, kind: place.kind, gazetteerID: place.rawID, name: place.name,
                countryISO2: place.countryISO2, startDate: date)
        }
        let first = mark(Date(timeIntervalSince1970: 100)), second = mark(Date(timeIntervalSince1970: 200))
        let next = mark(Date(timeIntervalSince1970: 300), status: .next)
        let trip = SavedTrip(stopIDs: [second.id], title: "Return", startDate: second.startDate, endDate: second.startDate)
        let entries = PlaceHistoryProjection.entries(place: place, marks: [first, second, next], trips: [trip])
        XCTAssertEqual(entries.count, 4)
        XCTAssertEqual(entries.first?.kind, .planned)
        XCTAssertEqual(Set(entries.compactMap(\.markID)), [first.id, second.id, next.id])
        XCTAssertEqual(first.startDate, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(trip.stopIDs, [second.id]); XCTAssertEqual(next.status, .next)
        let undated = PlaceMark(status: .visited, kind: .city, gazetteerID: place.rawID, name: place.name, source: .photo)
        let undatedEntries = PlaceHistoryProjection.entries(place: place, marks: [undated], trips: [])
        XCTAssertEqual(undatedEntries.count, 1); XCTAssertNil(undatedEntries.first?.start)
    }

    func testToolContextUsesExactCityTimeZoneAndCountryCapitalAndDeduplicates() throws {
        let city = try paris(), country = try XCTUnwrap(GazetteerService.shared.country(iso2: "FR"))
        let context = try XCTUnwrap(TravelToolContext.city(for: city))
        XCTAssertEqual(context.timeZone.identifier, "Europe/Paris")
        XCTAssertEqual(context.country, "FR")
        XCTAssertEqual(TravelToolContext.cities(for: [city, city, country]).count, 1)
        XCTAssertNil(TravelToolContext.city(for: GazetteerPlace(rawID: "missing", kind: .custom, name: "Unknown",
            subtitle: "", countryISO2: nil, regionCode: nil, continentCode: nil, latitude: nil, longitude: nil)))
    }

    func testHistoryAndDestinationContextPerformance() throws {
        let place = try paris()
        let marks = (0..<1000).map { index in PlaceMark(status: .visited, kind: .city,
            gazetteerID: index == 0 ? place.rawID : "fixture-\(index)", name: "City \(index)") }
        try Bench.measure("places.history@small", op: "places.history", tier: .small, iterations: 5) {
            XCTAssertEqual(PlaceHistoryProjection.entries(place: place, marks: marks, trips: []).count, 1)
        }
        try Bench.measure("tools.destinationContext@small", op: "tools.destinationContext", tier: .small, iterations: 5) {
            XCTAssertEqual(TravelToolContext.cities(for: [place, place]).count, 1)
        }
    }
}

private extension JSONEncoder {
    static func sortedData<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return try? encoder.encode(value)
    }
}

// Resolve geometry after the dedicated cold-load benchmark class.
@MainActor final class ZComfortPhotoFilterTests: XCTestCase {
    func testReadOnlyPreviewDerivationUsesProposedFiltersWithoutChangingSourceOrPreferences() throws {
        let original = PhotoFilterConfiguration()
        var settings = original
        settings.altitudeEnabled = true; settings.maxAltitude = 1000
        settings.disabledDevices = []; settings.minCounts = [:]; settings.blacklist = [:]
        let cache = [
            "ground": PhotoMeta(lat: 48.8566, lon: 2.3522, date: .distantPast, device: "Camera", altitude: 100,
                speed: nil, screenshot: false, edited: false),
            "flight": PhotoMeta(lat: 52.52, lon: 13.405, date: .distantPast, device: "Camera", altitude: 9000,
                speed: nil, screenshot: false, edited: false),
        ]
        try Bench.measure("photoFilters.preview@small", op: "photoFilters.preview", tier: .small, iterations: 5) {
            let result = try XCTUnwrap(ImportEngine.derivePhotoMarks(settings: settings, persistCache: false, cachedPhotos: cache))
            XCTAssertEqual(result.cachedAssetCount, 2)
            XCTAssertTrue(result.filtered.contains { $0.kind == .country && $0.gazetteerID == "FR" })
            XCTAssertFalse(result.filtered.contains { $0.kind == .country && $0.gazetteerID == "DE" })
        }
        XCTAssertEqual(PhotoFilterConfiguration(), original)
        XCTAssertEqual(cache["flight"]?.altitude, 9000)
    }
}
