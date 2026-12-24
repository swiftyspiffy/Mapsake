import XCTest
import SwiftData
import MapKit
@testable import Mapsake

@MainActor final class ZAtlasPolishTests: XCTestCase {
    func testCityAirportAndCountryFocusUseExactCoordinatesWithoutHighlightingTheParentRegion() throws {
        let gaz = GazetteerService.shared
        for (query, kind, country) in [("ANC", PlaceKind.airport, "US"), ("Anchorage", .city, "US"),
                                       ("Paris", .city, "FR"), ("HND", .airport, "JP")] {
            let place = try XCTUnwrap(gaz.search(query, limit: 30).first { $0.kind == kind && $0.countryISO2 == country })
            let focus = PlaceStoryMapFocus(place: place)
            XCTAssertNil(focus.regionCode)
            XCTAssertEqual(focus.coordinate?.latitude, place.latitude)
            XCTAssertEqual(focus.coordinate?.longitude, place.longitude)
        }
        let country = try XCTUnwrap(gaz.country(iso2: "FR"))
        XCTAssertNil(PlaceStoryMapFocus(place: country).coordinate)
        XCTAssertNil(PlaceStoryMapFocus(place: country).regionCode)
    }

    func testRegionFocusUsesBundledBoundariesAndMissingCoordinatesUseTheRegionAnchor() throws {
        let gaz = GazetteerService.shared
        for code in ["US.AK", "US.CA", "CA.08", "DE.16"] {
            let place = try XCTUnwrap(gaz.region(code: code))
            let focus = PlaceStoryMapFocus(place: place)
            XCTAssertEqual(focus.regionCode, code)
            XCTAssertNotNil(focus.coordinate)
        }
        let place = GazetteerPlace(rawID: "US.AK", kind: .region, name: "Alaska", subtitle: "",
            countryISO2: "US", regionCode: "US.AK", continentCode: "NA", latitude: nil, longitude: nil)
        XCTAssertNotNil(PlaceStoryMapFocus(place: place).coordinate)
        let invalid = GazetteerPlace(rawID: "missing", kind: .city, name: "Missing", subtitle: "",
            countryISO2: nil, regionCode: nil, continentCode: nil, latitude: .infinity, longitude: 181)
        XCTAssertNil(PlaceStoryMapFocus(place: invalid).coordinate)
    }

    func testCountryContextBoundsKeepDatelineIslandsTogetherAndOrdinaryCountriesUnchanged() throws {
        for iso in ["US", "RU", "FJ", "NZ"] {
            let bounds = try XCTUnwrap(PlaceStoryMapFocus.bounds(countryISO2: iso))
            XCTAssertLessThan(bounds.maxLon - bounds.minLon, 300, iso)
            XCTAssertGreaterThan(bounds.maxLat, bounds.minLat)
        }
        let france = try XCTUnwrap(PlaceStoryMapFocus.bounds(countryISO2: "FR"))
        XCTAssertLessThan(france.minLon, 2.35); XCTAssertGreaterThan(france.maxLon, 2.35)
        let antarctica = try XCTUnwrap(PlaceStoryMapFocus.bounds(countryISO2: "AQ"))
        XCTAssertLessThanOrEqual(antarctica.maxLon - antarctica.minLon, 360)
        XCTAssertNil(PlaceStoryMapFocus.bounds(countryISO2: "missing"))
    }

    func testCountryContextMapBoundsPerformance() throws {
        for iso in ["US", "FR", "JP", "NZ"] { _ = PlaceStoryMapFocus.bounds(countryISO2: iso) }
        try Bench.measure("places.contextMap@small", op: "places.contextMap", tier: .small, iterations: 7) {
            for iso in ["US", "FR", "JP", "NZ"] {
                XCTAssertNotNil(PlaceStoryMapFocus.bounds(countryISO2: iso))
            }
        }
    }

    func testProfileAndStampDraftsSurviveRestartAndDiscardWithoutWritingCanonicalData() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PersonalDraftStore(directory: directory)
        let profile = ProfileEditDraft(name: "Saved", avatar: nil, banner: nil)
        let edited = ProfileEditDraft(name: "Draft", avatar: Data([1, 2]), banner: Data([3]))
        let controller = PersonalDraftController(store: store)
        controller.prepare(profile, key: "profile", record: nil); controller.capture(edited)
        let reopened = PersonalDraftController(store: PersonalDraftStore(directory: directory))
        reopened.prepare(profile, key: "profile", record: nil)
        XCTAssertEqual(reopened.recovered(ProfileEditDraft.self), edited)
        reopened.discard()
        XCTAssertNil(try store.load("profile")); XCTAssertEqual(profile.name, "Saved")

        let stamp = StampReviewDraft(image: Data([0, 1, 2]),
            match: StampMatch(candidates: [], date: nil, rawText: "ANC"), source: .photos,
            localID: "synthetic", cloudID: nil, iso: "US", place: nil, lens: .visited,
            date: .distantPast, hasDate: false, departing: false, method: .plane)
        var stampEdit = stamp; stampEdit.hasDate = true; stampEdit.departing = true
        let first = PersonalDraftController(store: store)
        first.prepare(stamp, key: "stamp", record: nil); first.capture(stampEdit)
        let second = PersonalDraftController(store: PersonalDraftStore(directory: directory))
        second.prepare(stamp, key: "stamp", record: nil)
        XCTAssertEqual(second.recovered(StampReviewDraft.self), stampEdit)
        XCTAssertFalse(second.canSave)
        second.resume(); second.complete()
        XCTAssertNil(try store.load("stamp"))
        XCTAssertFalse(stamp.hasDate); XCTAssertFalse(stamp.departing)
    }

    func testTripCreationAndInlineAdditionPreserveExistingDatesAndOtherTrips() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = MapsakeApp.makeInMemoryContainer()
        let context = ModelContext(container)
        let place = try XCTUnwrap(GazetteerService.shared.search("Paris", limit: 20).first { $0.kind == .city && $0.countryISO2 == "FR" })
        let first = PlaceMark(status: .visited, kind: .city, gazetteerID: place.rawID, name: place.name,
            countryISO2: "FR", startDate: Date(timeIntervalSince1970: 100), endDate: Date(timeIntervalSince1970: 200), note: "Original")
        context.insert(first); try context.save()
        let marks = MarkController(); marks.configure(context: context, profile: nil)
        try marks.ensureMarkedAtomically(all: [place], .visited, completionDate: nil)
        XCTAssertEqual(first.startDate, Date(timeIntervalSince1970: 100))
        let missing = try XCTUnwrap(GazetteerService.shared.search("ANC", limit: 20).first { $0.kind == .airport })
        try marks.ensureMarkedAtomically(all: [missing], .visited, completionDate: nil)
        let added = try XCTUnwrap(marks.mark(for: missing, status: .visited))
        let store = SavedTripStore(fileURL: directory.appendingPathComponent("trips.json"))
        let original = try store.create(stopIDs: [first.id], title: "Old", notes: "", startDate: .distantPast, endDate: .distantPast)
        _ = try store.create(stopIDs: [first.id, added.id], title: "New", notes: "", startDate: .now, endDate: .now)
        XCTAssertEqual(store.trips.first, original)
        XCTAssertEqual(first.startDate, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(first.endDate, Date(timeIntervalSince1970: 200)); XCTAssertEqual(first.note, "Original")
        XCTAssertTrue(marks.isMarked(missing, .visited))
        XCTAssertEqual(SavedTripStore(fileURL: directory.appendingPathComponent("trips.json")).trips.count, 2)
    }

    func testSavedAtlasViewRoundTripsEveryLayerFilterCameraAndRadius() throws {
        let camera = AtlasCameraState(camera: MKMapCamera(
            lookingAtCenter: CLLocationCoordinate2D(latitude: 48.85, longitude: 2.35),
            fromDistance: 500_000, pitch: 20, heading: 45))
        let view = AtlasSavedView(name: "Custom", lens: "lived", page: 2, metric: "time", baseMap: "standard",
            granularity: "cities", timeZones: false, parks: false, allParks: true,
            allClockCities: true, clockQuery: "Paris", photoPins: true, photoBubbles: true,
            photoRoutes: true, movementRoutes: true, labels: "names", regionFlags: true,
            fill: "outline", politicalBoundaries: true, camera: try JSONEncoder().encode(camera),
            radius: AtlasRadiusRequest(centerName: "Paris", latitude: 48.85, longitude: 2.35, radiusMeters: 100_000),
            showsRadiusPlaces: false, clockOffset: 60)
        XCTAssertEqual(try JSONDecoder().decode(AtlasSavedView.self, from: JSONEncoder().encode(view)), view)
    }
}
