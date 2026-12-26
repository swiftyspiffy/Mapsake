import SwiftData
import XCTest
@testable import Mapsake

@MainActor
final class DestinationListTests: XCTestCase {
    func testAtomicAddSharedMembershipRenameAndDelete() throws {
        let db = BenchFixtures.makeInMemoryContainer()
        let context = db.mainContext
        let marks = MarkController()
        marks.configure(context: context, profile: nil)
        let place = try XCTUnwrap(GazetteerService.shared.cityNamed("Paris", inCountry: "FR"))
        let list = DestinationList(name: "Spring")
        try list.save(marks: marks, additions: [place, place], revision: PersonalizationRevision(nil))
        func record() throws -> SyncedConfigurationRecord {
            try XCTUnwrap(TravelPersonalization.winners(context.fetch(FetchDescriptor<SyncedConfigurationRecord>()))[list.key])
        }
        var saved = try XCTUnwrap(TravelPersonalization.decode(DestinationList.self, record: record()))
        XCTAssertEqual(saved.members.count, 1)
        XCTAssertEqual(saved.entries(marks.marks).count, 1)
        let other = DestinationList(name: "Weekend", members: saved.members)
        try other.save(marks: marks, additions: [], revision: PersonalizationRevision(nil))
        XCTAssertEqual(other.entries(marks.marks).first?.id, saved.entries(marks.marks).first?.id)
        let stale = try PersonalizationRevision(record())
        saved.name = "Autumn"
        try saved.save(marks: marks, additions: [], revision: stale)
        XCTAssertThrowsError(try saved.save(marks: marks, additions: [], revision: stale))
        let count = marks.marks.count
        try saved.delete(container: db, revision: PersonalizationRevision(record()))
        XCTAssertEqual(marks.marks.count, count)
        XCTAssertEqual(other.entries(marks.marks).count, 1)
    }

    func testGroupingAndDraftIgnoreDuplicateParentsAndCompletedPlaces() throws {
        let city = PlaceMark(status: .next, kind: .city, gazetteerID: "a", name: "A", countryISO2: "FR", regionCode: "FR.1")
        let other = PlaceMark(status: .next, kind: .city, gazetteerID: "b", name: "B", countryISO2: "FR")
        let region = PlaceMark(status: .next, kind: .region, gazetteerID: "FR.1", name: "R", countryISO2: "FR")
        let country = PlaceMark(status: .next, kind: .country, gazetteerID: "FR", name: "France", countryISO2: "FR")
        let wish = PlaceMark(status: .next, kind: .country, gazetteerID: "JP", name: "Japan", countryISO2: "JP")
        let rows = [city, city, country, region, other, wish]
        XCTAssertEqual(DestinationList.groups(rows).map { $0.places.count }, [2, 1])
        let list = DestinationList(name: "Ideas", members: Set([city, other].map(DestinationList.identity)))
        city.status = .visited
        XCTAssertEqual(list.entries(rows).map(\.status), [.next, .visited])
        XCTAssertEqual(DestinationList.draft(list.name, from: list.entries(rows)).stops.map(\.title), ["B"])
    }
}
