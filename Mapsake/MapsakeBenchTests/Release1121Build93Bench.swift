import XCTest
import SwiftData
@testable import Mapsake

@MainActor
final class Release1121Build93Bench: XCTestCase {
    func testWarmHeatmapPresentationAvoidsRepeatedModelAggregation() throws {
        for (tier, count) in [(BenchFixtures.Tier.small, 1_000), (.medium, 3_015), (.stress, 10_000)]
        where BenchTiers.includes(tier) {
            let container = BenchFixtures.makeInMemoryContainer()
            let context = container.mainContext
            let profile = Profile(displayName: "Synthetic heatmap benchmark")
            context.insert(profile)
            let date = Date(timeIntervalSince1970: 1_750_000_000)
            let marks = (0..<count).map { index in
                PlaceMark(status: .visited, kind: .city, name: "Synthetic \(index)",
                    countryISO2: index % 2 == 0 ? "DE" : "US", startDate: date, endDate: date,
                    note: "Keep \(index)", presenceDays: [date], source: .manual)
            }
            for mark in marks { context.insert(mark) }
            try context.save()
            let controller = MarkController()
            controller.configure(context: context, profile: profile)
            BenchWorld.retain((container, controller))
            let before = marks.map(BackupService.MarkDTO.init)
            let cache = DataMapPresentationCache()
            let expected = cache.presentation(marks: controller, metric: .time).values
            var actual: [String: Double] = [:]
            Bench.measure("datamap.presentationWarm@\(tier.rawValue)", op: "datamap.presentation",
                tier: tier, iterations: 5, warmup: 1) {
                for _ in 0..<1_000 { actual = cache.presentation(marks: controller, metric: .time).values }
            }
            XCTAssertEqual(actual, expected)
            // The cities in each country all share the same calendar day.
            XCTAssertEqual(actual, ["DE": 1, "US": 1])
            XCTAssertEqual(marks.map(BackupService.MarkDTO.init), before)
        }
    }

    func testBoundedLogCollectionRetainsLatestRowsAtLargeSessionSizes() {
        guard BenchTiers.includes(.stress) else { return }
        let entry = LogStore.Entry(date: .distantPast, level: "error", category: "fixture", message: "Keep")
        var buffer = LogStore.EntryBuffer(limit: 600)
        Bench.measure("diagnostics.logBuffer@stress", op: "logs.collect",
            tier: .stress, iterations: 5, warmup: 1) {
            buffer = LogStore.EntryBuffer(limit: 600)
            for _ in 0..<100_000 { buffer.append(entry) }
        }
        XCTAssertEqual(buffer.entries.count, 600)
        XCTAssertTrue(buffer.entries.allSatisfy { $0.message == "Keep" })
    }

    func testDiagnosticDateFormattingPreservesWireBytesAtLargeLibrarySizes() {
        let reference = ISO8601DateFormatter()
        reference.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let examples = [-1_000_000_000.125, -0.001, 0, 1_784_500_000.999, 1_800_000_000.001]
        for seconds in examples {
            let date = Date(timeIntervalSince1970: seconds)
            XCTAssertEqual(ICloudSyncDiagnostics.date(date), reference.string(from: date))
        }
        for (tier, size) in [(BenchFixtures.Tier.small, 1_000), (.medium, 38_411), (.stress, 82_000)]
        where BenchTiers.includes(tier) {
            let dates = (0..<size).map { Date(timeIntervalSince1970: 1_750_000_000 + Double($0) * 86400) }
            var last = ""
            Bench.measure("diagnostics.dateFormatting@\(tier.rawValue)", op: "diagnostics.dateFormatting",
                tier: tier, iterations: 3, warmup: 0) {
                for date in dates { last = ICloudSyncDiagnostics.date(date) }
            }
            XCTAssertEqual(last, reference.string(from: dates.last!))
        }
    }
}
