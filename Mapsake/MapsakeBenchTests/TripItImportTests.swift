import XCTest
import SwiftData
@testable import Mapsake

@MainActor
final class TripItImportTests: XCTestCase {
    private func fixture() throws -> URL {
        let bundle = Bundle(for: TripItImportTests.self)
        return try XCTUnwrap(bundle.url(forResource: "tripit-synthetic", withExtension: "json", subdirectory: "Fixtures")
            ?? bundle.url(forResource: "tripit-synthetic", withExtension: "json"))
    }

    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 10))!

    func testItinerariesAirportsDatedStaysAndPlans() throws {
        let document = try XCTUnwrap(TripItImport.read(fixture(), now: now))
        XCTAssertNil(document.backup)
        let groups = try XCTUnwrap(document.tripIt?.groups)
        XCTAssertEqual(groups.map(\.title), ["Across the Bay", "Two islands"])
        let notes = groups.map(\.notes).joined()
        for label in ["XX 17", "LHR → JFK", "Quay Hotel", "Train", "Car rental"] {
            XCTAssertTrue(notes.contains(label), label)
        }
        for privateText in ["secret-confirmation", "Private Traveler", "CDG", "Toronto"] {
            XCTAssertFalse(notes.contains(privateText))
        }
        let airports = document.marks.filter { $0.kind == "airport" }
        XCTAssertEqual(Set(airports.compactMap(\.gazetteerID)), ["LHR", "JFK", "SFO", "HND", "CTS"])
        let visited = document.marks.filter { $0.status == "visited" }
        XCTAssertEqual(Set(visited.compactMap(\.countryISO2)), ["US", "GB"])
        let city = try XCTUnwrap(visited.first { $0.kind == "city" && $0.name == "San Francisco" })
        XCTAssertEqual(city.presenceDays?.count, 4)
        XCTAssertTrue(visited.contains { $0.name == "Oakland" })
        XCTAssertTrue(visited.allSatisfy { $0.photoCount == nil })
        let planned = document.marks.filter { $0.status == "next" }
        XCTAssertTrue(planned.contains { $0.name == "Tokyo" })
        XCTAssertTrue(planned.allSatisfy { $0.countryISO2 == "JP" && $0.presenceDays == nil })
        XCTAssertEqual(Set(groups.flatMap(\.stopIDs)), Set(document.marks.map(\.id)))
        let indexed = Dictionary(uniqueKeysWithValues: document.marks.map { ($0.id, $0) })
        XCTAssertNil(groups[0].itinerary(including: indexed))
        let plan = try XCTUnwrap(groups[1].itinerary(including: indexed))
        XCTAssertEqual(plan.days.count, 6)
        XCTAssertEqual(plan.days[1].stops.filter { $0.kind == .transport }.count, 3)
        XCTAssertEqual(plan.days[5].stops.map(\.kind), [.transport])
        XCTAssertEqual(plan.days[5].stops.first?.place?.name, "Chitose")
        XCTAssertTrue(plan.isValid)
        XCTAssertNil(groups[1].itinerary(including: [:]))
    }

    func testContentDetectionAndPlacesOnlyMCP() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try FileManager.default.copyItem(at: fixture(), to: url)
        let document = try XCTUnwrap(BackupService.parseImportDocument(url))
        XCTAssertEqual(document.tripIt?.groups.count, 2)
        XCTAssertEqual(RemoteMCPService.remoteImportSource(url: url, requested: "auto"), "tripit")
        let earlier = try await RemoteMCPService.parseRemoteImport(url: url, source: "tripit", now: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(earlier.marks.allSatisfy { $0.status == "next" })
        for name in ["tripit", "auto", "json"] {
            let parsed = try await RemoteMCPService.parseRemoteImport(url: url, source: name)
            XCTAssertEqual(parsed.marks.count, document.marks.count)
            XCTAssertTrue(parsed.backups.isEmpty)
            XCTAssertTrue(parsed.marks.contains { $0.status == "next" })
        }
    }

    func testReviewSelectionIsRespectedAndReimportPreservesTripEdits() async throws {
        let url = try fixture()
        let before = SavedTripStore.shared.trips
        let model = ImportModel(source: .tripIt(url))
        await model.start()
        XCTAssertEqual(model.phase, .review)
        XCTAssertEqual(model.reviewedTripItGroups.count, 2)
        XCTAssertEqual(SavedTripStore.shared.trips, before)
        model.countryVisits.removeAll { $0.iso2 != "US" }
        let group = try XCTUnwrap(model.reviewedTripItGroups.first)
        XCTAssertEqual(model.reviewedTripItGroups.count, 1)
        XCTAssertFalse(group.notes.contains("LHR"))
        let original = try XCTUnwrap(TripItImport.read(url))
        let duplicate = try XCTUnwrap(TripItImport.read(url))
        let existing = original.marks.map { $0.makeMark() }
        let plan = BackupService.mergePlan(duplicate.marks, existing: existing)
        XCTAssertEqual(plan.summary.changed, 0)
        let allIDs = Set(duplicate.marks.map(\.id))
        let trips = try XCTUnwrap(duplicate.tripIt).groups.compactMap { $0.saved(including: allIDs) }
        let mapped = BackupService.resolvedTripMembership(trips, source: duplicate.marks, existing: existing)
        XCTAssertEqual(Set(mapped.flatMap(\.stopIDs)), Set(existing.map(\.id)))
        var edited = try XCTUnwrap(mapped.first)
        XCTAssertEqual(edited.id, group.id)
        edited.title = "My own trip"
        let merged = SavedTripStore.mergingBackup(mapped, into: [edited])
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged.first { $0.id == edited.id }?.title, "My own trip")
    }

    func testConfirmedGroupsSaveOnceWithoutTurningPlansIntoHistory() throws {
        let container = MapsakeApp.makeInMemoryContainer()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SavedTripStore(fileURL: url)
        for pass in 1...2 {
            let document = try XCTUnwrap(TripItImport.read(fixture(), now: now))
            let context = ModelContext(container)
            let existing = try context.fetch(FetchDescriptor<PlaceMark>())
            let merge = BackupService.mergePlan(document.marks, existing: existing)
            if pass == 2 { XCTAssertEqual(merge.summary.changed, 0) }
            _ = try merge.apply(context: context, profile: nil)
            try TripItImport.saveGroups(try XCTUnwrap(document.tripIt).groups, rows: document.marks,
                                        context: context, store: store)
            let verify = ModelContext(container)
            let plans = TripPlanStore.plans(try verify.fetch(FetchDescriptor<SyncedConfigurationRecord>()))
            XCTAssertEqual(plans.map(\.title), ["Two islands"])
            XCTAssertEqual(store.trips.map(\.title), ["Across the Bay"])
            let saved = try verify.fetch(FetchDescriptor<PlaceMark>())
            XCTAssertEqual(saved.count, document.marks.count)
            XCTAssertEqual(Set(store.trips.flatMap(\.stopIDs)), Set(saved.filter { $0.status == .visited }.map(\.id)))
        }
    }

    func testStandardJSONBatchAndHelp() async throws {
        let source = TemplatedImportSource(url: try fixture(), template: .standard(.json))
        let model = ImportModel(source: .templatedBatch([source]))
        await model.start()
        XCTAssertEqual(model.phase, .review)
        XCTAssertEqual(model.reviewedTripItGroups.count, 2)
        XCTAssertEqual(HelpApp.tripIt.fileTarget.source(source.url), .tripIt(source.url))
        let mail = try XCTUnwrap(HelpApp.tripIt.requestURL)
        XCTAssertEqual(mail.scheme, "mailto")
        XCTAssertEqual(mail.path, "support@tripit.com")
        XCTAssertTrue(mail.absoluteString.contains("JSON"))
        XCTAssertNil(HelpApp.airbnb.requestURL)
    }

    func testMalformedOrUnrelatedJSONCannotRestoreAnything() async throws {
        for raw in ["{", "[]", "{}", #"{"Trips":["x"]}"#, #"{"Trips":[{"TripData":{}}],"marks":[]}"#] {
            XCTAssertNil(TripItImport.document(Data(raw.utf8)))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{"Trips":[{"TripData":{"start_date":"2025-02-29","primary_location":"Berlin, DE"}}]}"#.utf8).write(to: url)
        let model = ImportModel(source: .tripIt(url))
        await model.start()
        XCTAssertEqual(model.phase, .error)
        XCTAssertTrue(model.countryVisits.isEmpty)
    }

    func testRepeatBookingsMissingDatesAndTimeZones() throws {
        let data = Data(#"""
        {"Trips":[
          {"TripData":{"id":"A","display_name":"ZÃ¼rich","primary_location":"Zurich, CH","start_date":"2024-05-10"}},
          {"TripData":{"id":"A","primary_location":"Zurich, CH","start_date":"2024-05-10"}},
          {"TripData":{"id":"B","primary_location":"Zurich, CH","start_date":"2025-05-10"}},
          {"TripData":{"id":"C","primary_location":"Rome, IT"},"Objects":[{"booking_date":"2020-01-01","display_name":"Flight"}]},
          {"TripData":{"id":"D"},"Objects":[{"Segment":{"start_airport_code":"NRT","end_airport_code":"HNL",
            "StartDateTime":{"date":"2090-04-10","time":"19:20:00","utc_offset":"+09:00"},
            "EndDateTime":{"date":"2090-04-10","time":"07:45:00","utc_offset":"-10:00"}}}]}
        ]}
        """#.utf8)
        let doc = try XCTUnwrap(TripItImport.document(data, now: now))
        let report = try XCTUnwrap(doc.tripIt)
        XCTAssertEqual(report.groups.count, 3)
        XCTAssertEqual(report.groups[0].title, "Zürich")
        XCTAssertEqual(doc.marks.filter { $0.kind == "city" && $0.countryISO2 == "CH" }.count, 2)
        XCTAssertFalse(doc.marks.contains { $0.countryISO2 == "IT" })
        let plan = try XCTUnwrap(report.groups.last?.itinerary(including: Dictionary(uniqueKeysWithValues: doc.marks.map { ($0.id, $0) })))
        XCTAssertEqual(plan.stops.compactMap(\.minuteOfDay), [1160, 465])
        XCTAssertEqual(plan.days.count, 1)
    }

    func testPartialRecordsHiddenSegmentsAndCrossingToday() throws {
        let data = Data(#"""
        {"Trips":[null,{"TripData":{"id":1,"start_date":"2026-06-09","end_date":"2026-06-12","primary_location":"Paris, FR"},
        "Objects":[{"Segment":{"start_airport_code":"CDG","end_airport_code":"HND","StartDateTime":{"date":"2026-06-10"},"EndDateTime":{"date":"2026-06-11"}}},
        {"display_name":"Unlocated inn"},{"Segment":[{"end_airport_code":"ZZZ"},{"is_hidden":true,"end_airport_code":"LHR"}]},
        {"Address":{"latitude":"NaN","longitude":"320"}},{"Address":{"latitude":"48.8566","longitude":"2.3522"}}]},
        {"TripData":{"is_cancelled":true,"primary_location":"London, UK","start_date":"2024-01-01"}}]}
        """#.utf8)
        let doc = try XCTUnwrap(TripItImport.document(data, now: now))
        let report = try XCTUnwrap(doc.tripIt)
        XCTAssertGreaterThan(report.skipped, 0)
        XCTAssertGreaterThan(report.unmatched, 0)
        XCTAssertEqual(report.groups.count, 1)
        XCTAssertTrue(report.groups[0].notes.contains("Unlocated inn"))
        XCTAssertTrue(doc.marks.contains { $0.gazetteerID == "HND" && $0.status == "next" })
        XCTAssertFalse(doc.marks.contains { $0.countryISO2 == "GB" || $0.gazetteerID == "ZZZ" })
        XCTAssertTrue(doc.marks.filter { $0.status == "visited" }.allSatisfy { ($0.endDate ?? .distantFuture) <= now })
    }
}
