//
//  AchievementsBench.swift
//  MapsakeBenchTests
//
//  The full 200+ achievement evaluation (continents + ~116 country groups + milestones) over a
//  seeded marked world.
//

import XCTest
@testable import Mapsake

final class AchievementsBench: XCTestCase {

    func test_compute() {
        let appState = BenchWorld.appState
        let sizes: [(BenchFixtures.Tier, Int)] = [(.small, 10), (.medium, 5)]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let world = BenchWorld.seededMarks(tier: tier)
            var achievements: [Achievement] = []
            Bench.measure("achievements.compute@\(tier.rawValue)", op: "achievements.compute",
                          tier: tier, iterations: iterations) {
                achievements = Achievements.all(world.marks, appState)
            }
            XCTAssertGreaterThan(achievements.count, 190, "the catalog should evaluate 200+ achievements")
        }
    }

    func test_explorerCompute() {
        let sizes: [(BenchFixtures.Tier, Int)] = [(.small, 5), (.medium, 3), (.stress, 1)]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let points = BenchFixtures.photoPoints(tier: tier).map {
                AchievementEvidencePoint(
                    latitude: $0.lat, longitude: $0.lon,
                    countryISO2: nil, regionCode: nil, cityID: nil,
                    date: $0.date, altitudeMeters: nil, isPhoto: true)
            }
            let input = AchievementExplorerInput(
                countries: Set(BenchFixtures.countryCodes(tier: tier)),
                countryDates: [:], points: points)
            var snapshot: AchievementExplorerSnapshot?
            Bench.measure("achievements.explorer.compute@\(tier.rawValue)",
                          op: "achievements.explorer.compute",
                          tier: tier, iterations: iterations) {
                snapshot = AchievementExplorerEngine.evaluate(input)
            }
            XCTAssertEqual(snapshot?.metrics.count, 40)
        }
    }
}
