import SwiftData
import XCTest
@testable import Mapsake

@MainActor
final class Release11010Tests: XCTestCase {
    func testRepeatedVisitNavigationResolvesTheExactSelectedRecordWithoutMutation() throws {
        let fixture = try repeatedViennaFixture()
        let before = try UserDataSnapshot.capture(fixture.context)

        let selected = fixture.marks.mark(
            for: fixture.place, status: .visited, preferredID: fixture.second.id
        )

        XCTAssertEqual(selected?.id, fixture.second.id)
        XCTAssertNotEqual(selected?.id, fixture.first.id)
        assertUserDataMutation(
            from: before, to: try UserDataSnapshot.capture(fixture.context)
        )
    }

    func testEditingOneRepeatedVisitChangesOnlyThatVisitDates() throws {
        let fixture = try repeatedViennaFixture()
        let firstBefore = BackupService.MarkDTO(fixture.first)
        let secondID = fixture.second.id
        let before = try UserDataSnapshot.capture(fixture.context)
        let replacement = Date(timeIntervalSince1970: 1_830_384_000)

        try fixture.marks.updateDetails(
            markID: secondID,
            startDate: replacement,
            endDate: replacement.addingTimeInterval(2 * 86_400),
            note: fixture.second.note,
            dayCountOverride: fixture.second.dayCountOverride
        )

        var contract = UserDataMutationContract()
        contract.updatedFields["PlaceMark"] = [
            secondID.uuidString: ["startDate", "endDate", "usesVisitDates", "updatedAt"]
        ]
        assertUserDataMutation(
            from: before, to: try UserDataSnapshot.capture(fixture.context),
            contract: contract
        )
        XCTAssertEqual(BackupService.MarkDTO(fixture.first), firstBefore)
        XCTAssertEqual(fixture.second.usesVisitDates, true)
        XCTAssertEqual(fixture.second.daysSpent, 3)
        XCTAssertEqual(VisitDuration.visits(fixture.marks.visits(to: fixture.first)).total, 4)
        XCTAssertEqual(fixture.second.startDate, replacement)
        XCTAssertEqual(fixture.second.endDate, replacement.addingTimeInterval(2 * 86_400))
    }

    func testMissingPreferredVisitNeverFallsBackToAnotherOccurrence() throws {
        let fixture = try repeatedViennaFixture()

        XCTAssertNil(fixture.marks.mark(
            for: fixture.place, status: .visited, preferredID: UUID()
        ))
    }

    private func repeatedViennaFixture() throws -> (
        context: ModelContext,
        marks: MarkController,
        place: GazetteerPlace,
        first: PlaceMark,
        second: PlaceMark
    ) {
        let container = BenchFixtures.makeInMemoryContainer()
        BenchWorld.retain(container)
        let context = container.mainContext
        let profile = Profile(displayName: "Repeated visit safety")
        let place = try XCTUnwrap(GazetteerService.shared.cityNamed("Vienna", inCountry: "AT"))
        let firstDate = Date(timeIntervalSince1970: 1_681_862_400)
        let secondDate = Date(timeIntervalSince1970: 1_774_483_200)
        let first = PlaceMark(
            status: .visited, kind: place.kind, gazetteerID: place.rawID,
            name: place.name, countryISO2: place.countryISO2, regionCode: place.regionCode,
            startDate: firstDate, endDate: firstDate, note: "First Vienna visit",
            source: .manual
        )
        let second = PlaceMark(
            status: .visited, kind: place.kind, gazetteerID: place.rawID,
            name: place.name, countryISO2: place.countryISO2, regionCode: place.regionCode,
            startDate: secondDate, endDate: secondDate, note: "Second Vienna visit",
            source: .manual
        )
        for mark in [first, second] {
            mark.profile = profile
            context.insert(mark)
        }
        context.insert(profile)
        try context.save()

        let marks = MarkController()
        marks.configure(context: context, profile: profile)
        BenchWorld.retain(marks)
        return (context, marks, place, first, second)
    }
}
