//
//  PerformanceInfrastructureTests.swift
//  MapsakeBenchTests
//
//  Contract tests for the structured performance data consumed by bench/compare.py.
//

import Foundation
import XCTest
@testable import Mapsake

final class PerformanceInfrastructureTests: XCTestCase {
    func test_snapshotRetainsIndividualOperationTimings() throws {
        PerfStore.shared.recordOp("bench.contract.op", ms: 12.5)
        let json = PerfStore.shared.snapshotJSON(device: [:], live: [:])
        let root = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(root["schema"] as? Int, 3)
        let recent = try XCTUnwrap(root["recentOps"] as? [[String: Any]])
        XCTAssertTrue(recent.contains {
            $0["name"] as? String == "bench.contract.op" && $0["ms"] as? Double == 12.5
        })
    }

    func test_launchMilestonesAreFirstWriterWins() throws {
        let name = "bench.contract.launch.\(UUID().uuidString)"
        PerfStore.shared.markLaunch(name)
        PerfStore.shared.markLaunch(name)
        let json = PerfStore.shared.snapshotJSON(device: [:], live: [:])
        let root = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let launch = try XCTUnwrap(root["launch"] as? [[String: Any]])
        XCTAssertEqual(launch.count { $0["name"] as? String == name }, 1)
    }
}
