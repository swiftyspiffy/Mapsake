//
//  PlaceDateRangeEditingTests.swift
//  MapsakeBenchTests
//

import XCTest
@testable import Mapsake

final class PlaceDateRangeEditingTests: XCTestCase {
    func testFreshEndDateFollowsHistoricalStartMonthAndYear() {
        let currentEnd = Date(timeIntervalSince1970: 1_786_320_000)
        let historicalStart = Date(timeIntervalSince1970: 425_779_200)

        XCTAssertEqual(
            PlaceDateRangeEditing.endAfterStartChange(
                currentEnd: currentEnd, newStart: historicalStart, userEditedEnd: false
            ),
            historicalStart
        )
    }

    func testExplicitEndDateSurvivesEarlierStartChange() {
        let start = Date(timeIntervalSince1970: 425_779_200)
        let end = start.addingTimeInterval(7 * 86_400)

        XCTAssertEqual(
            PlaceDateRangeEditing.endAfterStartChange(
                currentEnd: end, newStart: start, userEditedEnd: true
            ),
            end
        )
    }

    func testEndDateClampsWhenStartMovesPastIt() {
        let end = Date(timeIntervalSince1970: 425_779_200)
        let laterStart = end.addingTimeInterval(7 * 86_400)

        XCTAssertEqual(
            PlaceDateRangeEditing.endAfterStartChange(
                currentEnd: end, newStart: laterStart, userEditedEnd: true
            ),
            laterStart
        )
    }
}
