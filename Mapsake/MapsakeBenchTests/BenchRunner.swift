//
//  BenchRunner.swift
//  MapsakeBenchTests
//
//  The measurement core of the logic benchmark lane.
//  Scenarios call `Bench.measure(...)`; results accumulate crash-safely into the host app's
//  Documents/bench/logic.json, which ci/bench.sh pulls out of the simulator app container.
//  We deliberately do NOT use XCTest's measure/baseline machinery: baselines live in the repo
//  (bench/baselines/) and are compared by bench/compare.py, not by Xcode.
//

import Foundation
import OSLog
import SwiftData
import UIKit
import XCTest
@testable import Mapsake

/// Which fixture tiers this run measures. Passed by ci/bench.sh as
/// `TEST_RUNNER_MAPSAKE_BENCH_TIERS=small,medium,stress` (xcodebuild strips the prefix).
enum BenchTiers {
    static let enabled: Set<String> = {
        let raw = ProcessInfo.processInfo.environment["MAPSAKE_BENCH_TIERS"] ?? "small,medium"
        return Set(raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
    }()

    static func includes(_ tier: BenchFixtures.Tier) -> Bool { enabled.contains(tier.rawValue) }
}

/// One measured scenario, as it lands in logic.json.
struct BenchScenarioResult: Codable {
    let id: String            // "<feature>.<operation>@<tier>"
    let op: String?           // matching Log.measure name, when one exists
    let tier: String?
    let iterations: Int
    let warmup: Int
    let unit: String          // always "ms"
    let median: Double
    let p95: Double
    let min: Double
    let max: Double
    let mean: Double
    let stddev: Double
    let memDeltaMB: Double
}

/// Environment fingerprint written into every results file. Git/Xcode/host fields are injected
/// later by `bench/compare.py stamp` (the test process can't know them).
struct BenchEnv: Codable {
    let kind: String          // "sim" | "device"
    let envKey: String        // e.g. "sim-iphone17promax-ios26"
    let deviceModel: String
    let deviceName: String
    let runtime: String
    let thermal: String
    let lowPowerMode: Bool

    static func current() -> BenchEnv {
        #if targetEnvironment(simulator)
        let kind = "sim"
        let name = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]
            ?? UIDevice.current.name
        #else
        // On real hardware UIDevice.name is privacy-generic ("iPhone"); the model identifier
        // (e.g. iPhone18,2) gives a stable, unambiguous envKey slug per device model.
        let kind = "device"
        let name = PerformanceMonitor.hardwareModel()
        #endif
        let version = UIDevice.current.systemVersion
        let major = version.split(separator: ".").first.map(String.init) ?? version
        let slug = name.lowercased().filter { $0.isLetter || $0.isNumber }
        let thermal: String = switch ProcessInfo.processInfo.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
        return BenchEnv(kind: kind,
                        envKey: "\(kind)-\(slug)-ios\(major)",
                        deviceModel: PerformanceMonitor.hardwareModel(),
                        deviceName: name,
                        runtime: version,
                        thermal: thermal,
                        lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled)
    }
}

/// The whole results file.
struct BenchRunFile: Codable {
    var schema: Int
    var suite: String
    var suiteVersion: String
    var runID: String?
    var tiers: [String]?
    var date: String
    var env: BenchEnv
    var scenarios: [BenchScenarioResult]
}

/// Accumulates results and rewrites logic.json after every scenario (crash-safe: a wedged
/// scenario loses only itself). Merges with an existing file by scenario id, so running
/// `-only-testing:` slices in separate processes composes into one file.
final class BenchCollector: NSObject, XCTestObservation {
    static let shared = BenchCollector()

    static let suiteVersion = "2026.08.4"
    static let runID = ProcessInfo.processInfo.environment["MAPSAKE_BENCH_RUN_ID"] ?? UUID().uuidString
    private var results: [String: BenchScenarioResult] = [:]
    private let startDate = Date()

    private override init() {
        super.init()
        if ProcessInfo.processInfo.environment["MAPSAKE_BENCH_EXPORT_LOG"] == "1" {
            XCTestObservationCenter.shared.addTestObserver(self)
        }
        if let data = try? Data(contentsOf: Self.outputURL),
           let existing = try? JSONDecoder().decode(BenchRunFile.self, from: data),
           existing.runID == Self.runID {
            for r in existing.scenarios { results[r.id] = r }
        }
    }

    // SSH may not have access to a simulator on removable storage. Export the same
    // file after all measurements, in short lines that survive xcodebuild logging.
    func testBundleDidFinish(_ testBundle: Bundle) {
        guard let data = try? Data(contentsOf: Self.outputURL) else { return }
        for start in stride(from: 0, to: data.count, by: 600) {
            let chunk = data[start..<min(start + 600, data.count)]
            print("MAPSAKE_RESULT \(start) \(chunk.base64EncodedString())")
        }
        print("MAPSAKE_RESULT_END \(data.count)")
    }

    static var outputURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("bench", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("logic.json")
    }

    func record(_ result: BenchScenarioResult) {
        results[result.id] = result
        flush()
    }

    private func flush() {
        let file = BenchRunFile(
            schema: 1,
            suite: "logic",
            suiteVersion: Self.suiteVersion,
            runID: Self.runID,
            tiers: BenchTiers.enabled.sorted(),
            date: ISO8601DateFormatter().string(from: startDate),
            env: BenchEnv.current(),
            scenarios: results.values.sorted { $0.id < $1.id })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(file)
            try data.write(to: Self.outputURL, options: .atomic)
        } catch {
            Log.perf.error("BenchCollector flush failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// The measurement entry point scenarios call.
enum Bench {
    /// Whether scenarios may seed/reset the app's persistent container stores
    /// (PhotoMetadataStore, FriendFeedStore, ConstellationIndex). Always true on the
    /// Simulator (its container is disposable). On a REAL device the container holds the
    /// user's actual data (photo cache watermark, friend feed history, Vision prints), so
    /// store-touching scenarios must skip unless explicitly allowed via
    /// TEST_RUNNER_MAPSAKE_BENCH_ALLOW_STORE_MUTATION=1 (a dedicated test phone).
    static var allowsPersistentStores: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return ProcessInfo.processInfo.environment["MAPSAKE_BENCH_ALLOW_STORE_MUTATION"] == "1"
        #endif
    }

    /// Run `body` `warmup` times unmeasured, then `iterations` times measured, and record the
    /// distribution. Returns the result so tests can sanity-assert on it.
    /// `batch`: for sub-millisecond operations, run the body `batch` times per measured iteration
    /// and store the per-op time (elapsed / batch), so stored medians sit comfortably above the
    /// clock and storage resolution instead of quantizing to noise.
    @discardableResult
    static func measure(_ id: String, op: String? = nil, tier: BenchFixtures.Tier? = nil,
                        iterations: Int = 15, warmup: Int? = nil, batch: Int = 1,
                        _ body: () throws -> Void) rethrows -> BenchScenarioResult {
        let warm = warmup ?? Swift.max(1, iterations / 5)
        for _ in 0..<warm { try body() }

        let memBefore = PerformanceMonitor.memoryFootprintMB()
        let clock = ContinuousClock()
        var times: [Double] = []
        times.reserveCapacity(iterations)
        for _ in 0..<iterations {
            let start = clock.now
            for _ in 0..<batch { try body() }
            let d = clock.now - start
            let totalMS = Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
            times.append(totalMS / Double(batch))
        }
        let memAfter = PerformanceMonitor.memoryFootprintMB()

        let sorted = times.sorted()
        let mean = times.reduce(0, +) / Double(times.count)
        let variance = times.count > 1
            ? times.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(times.count - 1)
            : 0
        let result = BenchScenarioResult(
            id: id,
            op: op,
            tier: tier?.rawValue,
            iterations: iterations,
            warmup: warm,
            unit: "ms",
            median: round1(percentile(sorted, 0.5)),
            p95: round1(percentile(sorted, 0.95)),
            min: round1(sorted.first ?? 0),
            max: round1(sorted.last ?? 0),
            mean: round1(mean),
            stddev: round1(variance.squareRoot()),
            memDeltaMB: round1(memAfter - memBefore))
        BenchCollector.shared.record(result)
        Log.perf.info("bench \(id, privacy: .public): median \(result.median, privacy: .public) ms, p95 \(result.p95, privacy: .public) ms (\(iterations) iterations)")
        return result
    }

    /// A one-shot cold measurement (first-touch loads that can only happen once per process).
    @discardableResult
    static func measureCold(_ id: String, op: String? = nil,
                            _ body: () throws -> Void) rethrows -> BenchScenarioResult {
        try measure(id, op: op, iterations: 1, warmup: 0, body)
    }

    private static func percentile(_ sorted: [Double], _ q: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let pos = q * Double(sorted.count - 1)
        let lo = Int(pos.rounded(.down)), hi = Int(pos.rounded(.up))
        if lo == hi { return sorted[lo] }
        let frac = pos - Double(lo)
        return sorted[lo] * (1 - frac) + sorted[hi] * frac
    }

    /// Microsecond storage resolution: several scenarios are sub-millisecond, and 0.1ms
    /// quantization would reduce them to noise.
    private static func round1(_ v: Double) -> Double { (v * 10_000).rounded() / 10_000 }
}

/// Shared helpers for scenarios that need a seeded SwiftData world.
///
/// Worlds are cached per tier and kept alive for the whole process. That is deliberate, twice
/// over: scenario classes share the same seeded world (less setup churn), and deallocating a
/// MainActor-isolated MarkController mid-test trips a malloc abort in the isolated-deinit
/// back-deploy shim (swift_task_deinitOnExecutorMainActorBackDeploy) on the iOS 18 target.
/// Read-only scenarios use `seededMarks`; scenarios that mutate the world must build their own
/// container and keep it alive via `retain(_:)`.
enum BenchWorld {
    struct World {
        let marks: MarkController
        let container: ModelContainer
        let profile: Profile
    }

    private static var cache: [BenchFixtures.Tier: World] = [:]
    private static var retained: [Any] = []

    /// One shared AppState for every scenario (mirrors production, and deallocating a
    /// MainActor-isolated @Observable mid-test trips the same isolated-deinit malloc abort
    /// that motivated the world cache; never create a throwaway AppState in a test).
    static let appState = AppState()

    /// Match the app's long-lived view state. A throwaway MainActor-isolated @Observable can
    /// abort in the isolated-deinit back-deploy shim on the oldest supported simulator runtime.
    static let atlasVoiceSearch = AtlasVoiceSearchController()

    /// The shared seeded world for `tier` (built on first use, then reused).
    static func seededMarks(tier: BenchFixtures.Tier) -> World {
        if let world = cache[tier] { return world }
        let container = BenchFixtures.makeInMemoryContainer()
        let context = container.mainContext
        let profile = BenchFixtures.seed(into: context, tier: tier)
        let marks = MarkController()
        marks.configure(context: context, profile: profile)
        let world = World(marks: marks, container: container, profile: profile)
        cache[tier] = world
        return world
    }

    /// Keep `object` alive for the rest of the process (isolated-deinit crash workaround).
    static func retain(_ object: Any) { retained.append(object) }
}
