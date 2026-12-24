//
//  ConstellationBench.swift
//  MapsakeBenchTests
//
//  Constellation planner benchmark: deterministic representative selection over the photo
//  fixture (the ~3s-at-82k operation from the field report; medium tier here, stress in
//  the stress run).
//

import XCTest
@testable import Mapsake

final class ConstellationBench: XCTestCase {

    func test_plan() {
        let sizes: [(BenchFixtures.Tier, Int)] = [(.medium, 5), (.stress, 3)]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let spots = BenchFixtures.constellationSpots(tier: tier)
            var planned = 0
            Bench.measure("constellation.plan@\(tier.rawValue)", op: "constellation.plan",
                          tier: tier, iterations: iterations, warmup: 1) {
                let plan = ConstellationPlanner.plan(spots: spots, alreadyIndexed: [])
                planned = plan.firstPass.count + plan.longTail.count
            }
            XCTAssertGreaterThan(planned, 0, "the planner should select representatives")
        }
    }
}
