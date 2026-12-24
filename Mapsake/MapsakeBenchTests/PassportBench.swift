//
//  PassportBench.swift
//  MapsakeBenchTests
//
//  PassportData aggregation: the stat computation every passport card variant reads.
//

import XCTest
@testable import Mapsake

final class PassportBench: XCTestCase {

    func test_data_build() {
        let appState = BenchWorld.appState
        let sizes: [(BenchFixtures.Tier, Int)] = [(.small, 15), (.medium, 10)]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let world = BenchWorld.seededMarks(tier: tier)
            var data: PassportData?
            Bench.measure("passport.data.build@\(tier.rawValue)", tier: tier,
                          iterations: iterations) {
                data = PassportData.visitedWorld(world.marks, appState)
            }
            XCTAssertNotNil(data)
        }
    }
}
