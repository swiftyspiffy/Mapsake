import SwiftData
import XCTest
@testable import Mapsake

@MainActor
final class RecordAssistantTests: XCTestCase {
    private var originalBlacklist: [String: String] = [:]
    override func setUp() {
        super.setUp()
        originalBlacklist = RecordSettings.blacklist
        RecordSettings.blacklist = [:]
    }
    override func tearDown() {
        RecordSettings.blacklist = originalBlacklist
        super.tearDown()
    }
    private typealias Request = RecordAssistantRequest
    private typealias Planner = RecordAssistantPlanner

    private func world(_ places: [PlaceMark] = []) throws -> (ModelContainer, MarkController) {
        let container = BenchFixtures.makeInMemoryContainer()
        let profile = Profile(displayName: "Assistant test")
        container.mainContext.insert(profile)
        for place in places { container.mainContext.insert(place); place.profile = profile }
        try container.mainContext.save()
        let controller = MarkController()
        controller.configure(context: container.mainContext, profile: profile)
        BenchWorld.retain(container)
        BenchWorld.retain(controller)
        return (container, controller)
    }

    private func snapshot(_ container: ModelContainer, _ controller: MarkController) throws -> Planner.Snapshot {
        try Planner.snapshot(context: container.mainContext, profileID: controller.profile?.id)
    }

    private func review(_ requests: [Request], _ snapshot: Planner.Snapshot) throws -> Planner.Plan {
        let choices = try Planner.resolve(requests, snapshot: snapshot)
        XCTAssertFalse(choices.contains(where: \.needsChoice), "Test places must resolve unambiguously")
        return try Planner.preview(choices, snapshot: snapshot)
    }

    func testBakuAndTbilisiMonthPrecisionCreatesNotesAndNoInventedDays() throws {
        let (container, controller) = try world()
        let before = try snapshot(container, controller)
        let date = Request.TravelDate(year: 2025, month: 10, day: nil)
        let plan = try review([
            .init(operation: .add, kind: .city, name: "Baku", country: "Azerbaijan", start: date),
            .init(operation: .add, kind: .city, name: "Tbilisi", country: "Georgia", start: date)
        ], before)
        let direct = plan.changes.filter { !$0.automatic }
        XCTAssertEqual(direct.count, 2)
        XCTAssertEqual(Set(direct.compactMap { $0.row.countryISO2 }), ["AZ", "GE"])
        XCTAssertTrue(direct.allSatisfy { $0.row.startDate == nil && $0.row.endDate == nil && $0.row.presenceDays == nil })
        XCTAssertTrue(direct.allSatisfy { $0.row.note?.contains("2025") == true })
        XCTAssertEqual(try snapshot(container, controller).rows, before.rows, "Review must never save")
        let oldBlacklist = RecordSettings.blacklist
        defer { RecordSettings.blacklist = oldBlacklist }
        try Planner.apply(plan, container: container)
        let rows = try ModelContext(container).fetch(FetchDescriptor<PlaceMark>())
        XCTAssertEqual(rows.filter { $0.kind == .city }.count, 2)
        XCTAssertTrue(rows.allSatisfy { $0.startDate == nil && $0.presenceDays.isEmpty })
    }

    func testMixedRemoveCityAddParkChangesOnlyRequestedLens() throws {
        let paris = try XCTUnwrap(GazetteerService.shared.cityNamed("Paris", inCountry: "FR"))
        let visited = PlaceMark(status: .visited, kind: .city, gazetteerID: paris.rawID,
                                name: paris.name, countryISO2: "FR", note: "Original visit", source: .photo)
        let lived = PlaceMark(status: .lived, kind: .city, gazetteerID: paris.rawID,
                              name: paris.name, countryISO2: "FR", note: "Keep my home history", source: .photo)
        let (container, controller) = try world([visited, lived])
        let before = try snapshot(container, controller)
        let plan = try review([
            .init(operation: .remove, kind: .city, name: "Paris", country: "France", status: .visited),
            .init(operation: .add, kind: .park, name: "Yellowstone National Park", status: .next)
        ], before)
        XCTAssertEqual(plan.changes.filter { $0.action == .remove }.map(\.id), [visited.id])
        XCTAssertNil(plan.blacklistAfter[RecordSettings.blacklistKey(.city, paris.rawID)])
        let oldBlacklist = RecordSettings.blacklist
        defer { RecordSettings.blacklist = oldBlacklist }
        try Planner.apply(plan, container: container)
        let after = try ModelContext(container).fetch(FetchDescriptor<PlaceMark>())
        XCTAssertFalse(after.contains { $0.id == visited.id })
        XCTAssertEqual(after.first { $0.id == lived.id }.map(BackupService.MarkDTO.init), before.rows.first { $0.id == lived.id })
        XCTAssertTrue(after.contains { $0.gazetteerID == "destination:us-yellowstone" && $0.status == .next })
    }

    func testCountryRemovalPreviewsAllDescendantsAndKeepsOtherLists() throws {
        let city = PlaceMark(status: .next, kind: .city, gazetteerID: "paris", name: "Paris", countryISO2: "FR")
        let airport = PlaceMark(status: .next, kind: .airport, gazetteerID: "CDG", name: "CDG", countryISO2: "FR")
        let lived = PlaceMark(status: .lived, kind: .country, gazetteerID: "FR", name: "France", countryISO2: "FR")
        let (container, controller) = try world([city, airport, lived])
        let plan = try review([.init(operation: .remove, kind: .country, name: "France", status: .next)], try snapshot(container, controller))
        XCTAssertEqual(Set(plan.changes.map(\.id)), [city.id, airport.id])
        XCTAssertEqual(plan.blacklistAfter, plan.snapshot.blacklist)
    }

    func testStatesAirportsAndCountriesResolveInDifferentLists() throws {
        let (container, controller) = try world()
        let plan = try review([
            .init(operation: .add, kind: .region, name: "California", country: "United States", status: .lived),
            .init(operation: .add, kind: .airport, name: "JFK", country: "United States", status: .visited),
            .init(operation: .add, kind: .country, name: "Japan", status: .next)
        ], try snapshot(container, controller))
        let direct = plan.changes.filter { !$0.automatic }.map(\.row)
        XCTAssertEqual(direct.count, 3)
        XCTAssertTrue(direct.contains { $0.kind == "region" && $0.status == "lived" && $0.countryISO2 == "US" })
        XCTAssertTrue(direct.contains { $0.kind == "airport" && $0.status == "visited" && $0.gazetteerID == "JFK" })
        XCTAssertTrue(direct.contains { $0.kind == "country" && $0.status == "next" && $0.gazetteerID == "JP" })
    }

    func testAmbiguousRegionAndUnknownQualifierCannotBeApproved() throws {
        let (container, controller) = try world()
        let before = try snapshot(container, controller)
        let choices = try Planner.resolve([
            .init(operation: .add, name: "Georgia"),
            .init(operation: .add, kind: .city, name: "Paris", country: "No such country")
        ], snapshot: before)
        XCTAssertTrue(choices[0].needsChoice)
        XCTAssertTrue(choices[0].candidates.contains { $0.kind == .country })
        XCTAssertTrue(choices[0].candidates.contains { $0.kind == .region })
        XCTAssertTrue(choices[1].candidates.isEmpty)
        XCTAssertThrowsError(try Planner.preview(choices, snapshot: before))
        XCTAssertEqual(try snapshot(container, controller).rows, before.rows)
    }

    func testExactRepeatVisitPreservesOriginalMetadataAndDates() throws {
        let city = try XCTUnwrap(GazetteerService.shared.cityNamed("Tbilisi", inCountry: "GE"))
        let old = PlaceMark(status: .visited, kind: .city, gazetteerID: city.rawID, name: city.name,
                            countryISO2: "GE", startDate: BenchFixtures.baseDate,
                            note: "Keep this visit", source: .imported)
        let (container, controller) = try world([old])
        let before = try snapshot(container, controller)
        let plan = try review([.init(operation: .add, kind: .city, name: "Tbilisi", country: "Georgia",
            start: .init(year: 2025, month: 10, day: 10), end: .init(year: 2025, month: 10, day: 12))], before)
        let visit = try XCTUnwrap(plan.changes.first { !$0.automatic })
        XCTAssertNotEqual(visit.id, old.id)
        XCTAssertEqual(visit.row.presenceDays?.count, 3)
        XCTAssertFalse(plan.changes.contains { $0.id == old.id })
        XCTAssertTrue(plan.changes.filter(\.automatic).allSatisfy { $0.row.startDate == nil })
    }

    func testDirectParentAfterChildKeepsItsRequestedDates() throws {
        let (container, controller) = try world()
        let plan = try review([
            .init(operation: .add, kind: .city, name: "Tbilisi", country: "Georgia"),
            .init(operation: .add, kind: .country, name: "Georgia", start: .init(year: 2025, month: 10, day: 12))
        ], try snapshot(container, controller))
        let country = try XCTUnwrap(plan.changes.first { $0.row.kind == "country" && $0.row.gazetteerID == "GE" })
        XCTAssertFalse(country.automatic)
        XCTAssertNotNil(country.row.startDate)
    }

    func testHomeSetAndClearPreserveSharingSecondaryHomesAndHistory() throws {
        let (container, controller) = try world()
        let profile = try XCTUnwrap(controller.profile)
        profile.shareHomeWithFriends = true
        try profile.replaceAdditionalHomes([ProfileHome(name: "Berlin", subtitle: nil,
            countryISO2: "DE", regionCode: nil, latitude: 52.52, longitude: 13.4)])
        try container.mainContext.save()
        let oldBlacklist = RecordSettings.blacklist
        defer { RecordSettings.blacklist = oldBlacklist }
        let plan = try review([.init(operation: .setHome, kind: .city, name: "Seattle", country: "United States")], try snapshot(container, controller))
        XCTAssertTrue(plan.changesHome)
        XCTAssertTrue(plan.changes.allSatisfy { $0.row.status == "lived" })
        try Planner.apply(plan, container: container)
        let fresh = ModelContext(container)
        let currentProfile = try XCTUnwrap(fresh.fetch(FetchDescriptor<Profile>()).first)
        XCTAssertEqual(currentProfile.homeName, "Seattle")
        XCTAssertTrue(currentProfile.shareHomeWithFriends)
        XCTAssertEqual(currentProfile.additionalHomes.first?.name, "Berlin")
        let state = try Planner.snapshot(context: fresh, profileID: profile.id)
        let clear = try review([.init(operation: .clearHome)], state)
        XCTAssertTrue(clear.changes.isEmpty)
        try Planner.apply(clear, container: container)
        let after = ModelContext(container)
        XCTAssertNil(try after.fetch(FetchDescriptor<Profile>()).first?.homeName)
        XCTAssertEqual(try after.fetch(FetchDescriptor<PlaceMark>()).count, state.rows.count)
    }

    func testStalePreviewAndSaveFailureNeverPartiallyCommit() throws {
        let (container, controller) = try world()
        let before = try snapshot(container, controller)
        let plan = try review([.init(operation: .add, kind: .country, name: "Japan", status: .next)], before)
        enum Failure: Error { case simulated }
        XCTAssertThrowsError(try Planner.apply(plan, container: container, save: { _ in throw Failure.simulated }))
        XCTAssertEqual(try snapshot(container, controller).rows, before.rows)
        XCTAssertEqual(RecordSettings.blacklist, before.blacklist)
        let extra = PlaceMark(status: .visited, kind: .custom, name: "Concurrent change")
        container.mainContext.insert(extra); try container.mainContext.save()
        XCTAssertThrowsError(try Planner.apply(plan, container: container))
        XCTAssertEqual(try ModelContext(container).fetch(FetchDescriptor<PlaceMark>()).count, 1)
    }

    func testConflictingParentRemovalAndChildAdditionIsRejected() throws {
        let (container, controller) = try world()
        let before = try snapshot(container, controller)
        let choices = try Planner.resolve([
            .init(operation: .remove, kind: .country, name: "France"),
            .init(operation: .add, kind: .city, name: "Paris", country: "France")
        ], snapshot: before)
        XCTAssertThrowsError(try Planner.preview(choices, snapshot: before))
        XCTAssertEqual(try snapshot(container, controller).rows, before.rows)
    }

    func testInvalidDatesEmptyAndOversizedRequestsFailClosed() throws {
        XCTAssertThrowsError(try Request.TravelDate(year: 2025, month: 2, day: 30).date())
        XCTAssertThrowsError(try Request.TravelDate(year: 2025, month: nil, day: 3).date())
        let (container, controller) = try world()
        let state = try snapshot(container, controller)
        XCTAssertThrowsError(try Planner.resolve([], snapshot: state))
        XCTAssertThrowsError(try Planner.resolve(Array(repeating: .init(operation: .add, name: "Japan"), count: 31), snapshot: state))
    }

    func testReviewPerformance() throws {
        let (container, controller) = try world()
        let state = try snapshot(container, controller)
        let requests: [Request] = [
            .init(operation: .add, kind: .country, name: "Japan", status: .next),
            .init(operation: .add, kind: .city, name: "Tbilisi", country: "Georgia"),
            .init(operation: .add, kind: .park, name: "Yellowstone National Park", status: .next)
        ]
        var choices: [Planner.Resolution] = []
        try Bench.measure("recordAssistant.resolve@small", op: "recordAssistant.resolve", tier: .small, iterations: 10) {
            choices = try Planner.resolve(requests, snapshot: state)
        }
        try Bench.measure("recordAssistant.preview@small", op: "recordAssistant.preview", tier: .small, iterations: 10) {
            XCTAssertTrue(try Planner.preview(choices, snapshot: state).hasChanges)
        }
    }
}
