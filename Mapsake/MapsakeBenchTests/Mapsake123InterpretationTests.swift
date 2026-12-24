import XCTest
@testable import Mapsake

@MainActor final class Mapsake123InterpretationTests: XCTestCase {
    private typealias Request = RecordAssistantRequest
    private let empty = RecordAssistantPlanner.Snapshot(rows: [], home: nil, trips: [], blacklist: [:])

    func testReportedCountryPairsReachTheCorrectPreviewDespiteMissingNamesFlag() throws {
        // The device report records two generated actions followed by a missing-names question.
        // Reproduce the complete contradictory response, not just already accepted requests.
        for (names, codes, status) in [
            (["Thailand", "Sri Lanka"], ["TH", "LK"], TravelStatus.visited),
            (["Japan", "Italy"], ["JP", "IT"], .next),
            (["South Africa", "Namibia", "Botswana"], ["ZA", "NA", "BW"], .lived),
            (["Canada", "New Zealand"], ["CA", "NZ"], .next)
        ] {
            let actions = names.map { Request(operation: .add, kind: .country, name: $0, status: status) }
            let response = RecordAssistantModelResponse(actions: actions, issue: .needsPlaceNames)
            let accepted = try RecordAssistantInterpreter.validatedRequests(response)
            XCTAssertEqual(accepted, actions)
            let choices = try RecordAssistantPlanner.resolve(accepted, snapshot: empty)
            XCTAssertFalse(choices.contains(where: \.needsChoice), names.joined(separator: ", "))
            let plan = try RecordAssistantPlanner.preview(choices, snapshot: empty)
            XCTAssertEqual(Set(plan.changes.filter { !$0.automatic }.compactMap { $0.row.countryISO2 }), Set(codes))
            XCTAssertEqual(plan.changes.filter { !$0.automatic }.count, names.count)
            XCTAssertTrue(plan.changes.allSatisfy { $0.row.status == status.rawValue && $0.row.startDate == nil })
            XCTAssertTrue(empty.rows.isEmpty, "Interpretation and preview must not save anything")
        }
    }

    func testValidFollowUpDoesNotRepeatTheQuestionOrDiscardMixedActionsAndDates() throws {
        let actions: [Request] = [
            .init(operation: .remove, kind: .city, name: "Paris", country: "France", status: .next),
            .init(operation: .add, kind: .city, name: "Baku", country: "Azerbaijan", status: .visited,
                  start: .init(year: 2025, month: 10)),
            .init(operation: .setHome, kind: .city, name: "Tbilisi", country: "Georgia", status: .lived)
        ]
        let context: [RecordAssistantTurn] = [
            .init(role: "user", text: "Remove that city from Next, add a visit and set my home"),
            .init(role: "assistant", text: "Which places would you like to change?")
        ]
        XCTAssertEqual(try RecordAssistantInterpreter.validatedRequests(
            .init(actions: actions, issue: .needsPlaceNames), context: context), actions)
        let clear: [Request] = [.init(operation: .clearHome)]
        XCTAssertEqual(try RecordAssistantInterpreter.validatedRequests(
            .init(actions: clear, issue: .needsPlaceNames)), clear)
    }

    func testEmptyOrPartlyUnnamedActionsStillAskOnceWithoutApplyingAPartialRequest() {
        let valid = Request(operation: .add, name: "Japan", status: .next)
        for actions in [[], [.init(operation: .add, name: " \n\t")], [valid, .init(operation: .remove, name: "")]] as [[Request]] {
            for issue in [nil, RecordAssistantModelResponse.Issue.needsPlaceNames] {
                let response = RecordAssistantModelResponse(actions: actions, issue: issue)
                XCTAssertThrowsError(try RecordAssistantInterpreter.validatedRequests(response)) {
                    XCTAssertTrue($0 is RecordAssistantClarification)
                }
                XCTAssertThrowsError(try RecordAssistantInterpreter.validatedRequests(response, context: [
                    .init(role: "assistant", text: "Which places would you like to change?")
                ])) {
                    XCTAssertFalse($0 is RecordAssistantClarification, "A missing reply must not create an endless microphone loop")
                }
            }
        }
    }

    func testUnsupportedAndOversizedResponsesFailClosedEvenWithNamedActions() {
        let action = Request(operation: .add, name: "Japan", status: .next)
        XCTAssertThrowsError(try RecordAssistantInterpreter.validatedRequests(
            .init(actions: [action], issue: .unsupported))) {
            guard case RecordAssistantError.empty = $0 else { return XCTFail("Unsupported requests must remain rejected") }
        }
        XCTAssertThrowsError(try RecordAssistantInterpreter.validatedRequests(
            .init(actions: Array(repeating: action, count: 31), issue: .needsPlaceNames))) {
            guard case RecordAssistantError.tooLarge = $0 else { return XCTFail("The 30-place limit must remain enforced") }
        }
    }

    func testAmbiguousNamesStillRequireAnExplicitCatalogChoice() throws {
        for (name, otherKind) in [("Georgia", PlaceKind.region), ("Italy", .city)] {
            let accepted = try RecordAssistantInterpreter.validatedRequests(.init(actions: [
                .init(operation: .add, name: name, status: .next)
            ], issue: .needsPlaceNames))
            let choices = try RecordAssistantPlanner.resolve(accepted, snapshot: empty)
            XCTAssertTrue(choices[0].needsChoice, name)
            XCTAssertTrue(choices[0].candidates.contains { $0.kind == .country })
            XCTAssertTrue(choices[0].candidates.contains { $0.kind == otherKind })
            XCTAssertThrowsError(try RecordAssistantPlanner.preview(choices, snapshot: empty))
        }
    }

    func testThirtyActionValidationIsBounded() throws {
        let response = RecordAssistantModelResponse(actions: Array(repeating:
            Request(operation: .add, name: "New Zealand", status: .next), count: 30), issue: .needsPlaceNames)
        try Bench.measure("recordAssistant.validate@small", op: "recordAssistant.validate", tier: .small, iterations: 10) {
            XCTAssertEqual(try RecordAssistantInterpreter.validatedRequests(response).count, 30)
        }
    }
}
