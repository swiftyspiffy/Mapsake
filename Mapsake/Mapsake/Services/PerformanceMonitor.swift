//
//  PerformanceMonitor.swift
//  Mapsake
//
//  Collects an extensive on-device PERFORMANCE dataset and serializes it to JSON for inclusion in a
//  feedback submission. This is a SEPARATE dataset from the os.Logger text logs (Log.swift): it is
//  structured + machine-readable, uploaded as its own `performance` multipart field, and only when
//  the user opts to include logs with feedback. Collection is lightweight and always-on; the data
//  never leaves the device except via that user-initiated feedback.
//
//  What it captures (everything useful for diagnosing iPhone slowness):
//   • device/hardware: model id, RAM, cores, OS, screen scale + max refresh (ProMotion), disk, battery
//   • launch: process-start → milestones (container ready, first frame, first interactive, ...)
//   • resource samples (~2s): resident memory, available memory, CPU %, thermal state, low-power
//   • frames: per-context FPS + HITCH events (long frames) from a CADisplayLink while a tracked
//     surface (Atlas map, import) is on screen
//   • operations: aggregates (count/min/median/p95/max ms) from every Log.measure call
//   • MetricKit: the latest daily metric + diagnostic payloads (launch histograms, hang rate, ...)
//   • data scale: marks, photo-cache size, overlay counts (the inputs that drive cost)
//
//  Two layers:
//   • PerfStore   — thread-safe data sink (a lock). Safe to call from ANY thread/actor (Log.measure
//                   runs anywhere). Owns the ring buffers + snapshotJSON().
//   • PerformanceMonitor — @MainActor @Observable live driver for the in-app readout: owns the
//                   CADisplayLink + sampling timer, republishes live values for SwiftUI, and forwards
//                   into PerfStore.
//
//  iOS / iPadOS / Mac Catalyst only (UIKit + mach). Not added to tvOS / watch / clip / widget targets.
//

import Foundation
import OSLog
import Darwin
#if canImport(QuartzCore)
import QuartzCore
#endif
#if canImport(UIKit)
import UIKit
#endif

extension Notification.Name {
    /// Main-actor resource sample used by reloadable presentation surfaces to shed optional work
    /// before iOS has to issue a memory warning. The notification carries only process-local
    /// measurements and never leaves the device.
    static let mapsakePerformanceSample = Notification.Name("mapsake.performance.sample")
}

// MARK: - PerfStore (thread-safe data sink)

/// Bounded, thread-safe storage for the performance dataset. Every mutator takes a lock, so it is
/// safe to call from background threads (e.g. `Log.measure` on whatever queue ran the operation).
/// `nonisolated`: opts out of the project's MainActor default isolation, so background callers
/// (Log.measure's opSink, detached warm-ups) record directly instead of hopping to the main actor.
nonisolated final class PerfStore: @unchecked Sendable {
    static let shared = PerfStore()

    private let lock = NSLock()

    // Caps (bounded memory).
    private let maxSamples = 240        // ~8 min at one sample / 2s
    private let maxHitches = 200
    private let maxSlowOps = 120
    private let maxMetricKit = 4
    private let maxOpTimes = 60         // recent durations kept per op for percentiles
    private let maxTimedOps = 300       // individual timings for benchmark-window attribution
    private let maxEvents = 120          // discrete events (memory warnings, ...)

    /// Approximate process start (true cold-start reference via sysctl, falling back to first access).
    let processStart: Date

    private struct Sample {
        let t: Double            // seconds since processStart
        let residentMB: Double
        let availableMB: Double
        let cpuPercent: Double
        let thermal: String
        let lowPower: Bool
        let battery: Double
        let diskFreeMB: Double
        let context: String
        let phase: String        // scene phase ("active"/"inactive"/"background") at sample time
    }
    /// A discrete, timestamped event (e.g. a memory warning), so the 2s samples around it explain it.
    private struct Event {
        let t: Double
        let name: String
        let value: Double
    }
    private struct Hitch {
        let t: Double
        let ms: Double
        let context: String
    }
    private struct OpAgg {
        var count = 0
        var minMS = Double.greatestFiniteMagnitude
        var maxMS = 0.0
        var sumMS = 0.0
        var recent: [Double] = []   // capped, for median/p95
    }
    private struct SlowOp {
        let t: Double
        let name: String
        let ms: Double
    }
    private struct TimedOp {
        let t: Double
        let name: String
        let ms: Double
    }

    private var samples: [Sample] = []
    private var hitches: [Hitch] = []
    /// Cumulative hitch totals per frame context (not capped like the `hitches` ring).
    private var hitchTotals: [String: (count: Int, worstMS: Double, totalMS: Double)] = [:]
    private var hitchTotalCount = 0
    private var ops: [String: OpAgg] = [:]
    private var slowOps: [SlowOp] = []
    private var timedOps: [TimedOp] = []
    private var metricKit: [String] = []
    private var launchMilestones: [(name: String, ms: Double)] = []
    private var dataCounts: [String: Int] = [:]
    private var events: [Event] = []

    private init() {
        processStart = PerfStore.processStartDate()
    }

    private func elapsed() -> Double { Date().timeIntervalSince(processStart) }

    // MARK: Ingest (any thread)

    /// Record one operation timing (called from Log.measure). `slowMS` flags it into the recent-slow
    /// list so a one-off jank shows up even if its average is fine.
    func recordOp(_ name: String, ms: Double, slowMS: Double = 16) {
        lock.lock(); defer { lock.unlock() }
        var agg = ops[name] ?? OpAgg()
        agg.count += 1
        agg.minMS = Swift.min(agg.minMS, ms)
        agg.maxMS = Swift.max(agg.maxMS, ms)
        agg.sumMS += ms
        agg.recent.append(ms)
        if agg.recent.count > maxOpTimes { agg.recent.removeFirst(agg.recent.count - maxOpTimes) }
        ops[name] = agg
        timedOps.append(TimedOp(t: elapsed(), name: name, ms: ms))
        if timedOps.count > maxTimedOps { timedOps.removeFirst(timedOps.count - maxTimedOps) }
        if ms >= slowMS {
            slowOps.append(SlowOp(t: elapsed(), name: name, ms: ms))
            if slowOps.count > maxSlowOps { slowOps.removeFirst(slowOps.count - maxSlowOps) }
        }
    }

    func addSample(residentMB: Double, availableMB: Double, cpuPercent: Double, thermal: String,
                   lowPower: Bool, battery: Double, diskFreeMB: Double, context: String,
                   phase: String = "active") {
        lock.lock(); defer { lock.unlock() }
        samples.append(Sample(t: elapsed(), residentMB: residentMB, availableMB: availableMB,
                              cpuPercent: cpuPercent, thermal: thermal, lowPower: lowPower,
                              battery: battery, diskFreeMB: diskFreeMB, context: context, phase: phase))
        if samples.count > maxSamples { samples.removeFirst(samples.count - maxSamples) }
    }

    /// Record a discrete event (e.g. "memoryWarning" with the resident MB at that moment).
    func markEvent(_ name: String, value: Double = 0) {
        lock.lock(); defer { lock.unlock() }
        events.append(Event(t: elapsed(), name: name, value: value))
        if events.count > maxEvents { events.removeFirst(events.count - maxEvents) }
    }

    /// How many events with this name have been recorded (drives the in-app readout row).
    func eventCount(_ name: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return events.filter { $0.name == name }.count
    }

    func addHitch(ms: Double, context: String) {
        lock.lock(); defer { lock.unlock() }
        hitches.append(Hitch(t: elapsed(), ms: ms, context: context))
        if hitches.count > maxHitches { hitches.removeFirst(hitches.count - maxHitches) }
        // Cumulative per-context totals (unlike the capped ring above): the snapshot's byContext
        // must survive past maxHitches so two snapshots subtract cleanly (the UI benchmark lane
        // separates gesture hitches from launch hitches that way), and the field dataset stops
        // under-counting long sessions. Contexts are a small fixed set, so this stays tiny.
        var totals = hitchTotals[context] ?? (count: 0, worstMS: 0, totalMS: 0)
        totals.count += 1
        totals.worstMS = Swift.max(totals.worstMS, ms)
        totals.totalMS += ms
        hitchTotals[context] = totals
        hitchTotalCount += 1
    }

    func addMetricKit(_ json: String) {
        lock.lock(); defer { lock.unlock() }
        metricKit.append(json)
        if metricKit.count > maxMetricKit { metricKit.removeFirst(metricKit.count - maxMetricKit) }
    }

    /// Stamp a launch milestone (ms since process start). Idempotent per name (first wins).
    func markLaunch(_ name: String) {
        lock.lock(); defer { lock.unlock() }
        guard !launchMilestones.contains(where: { $0.name == name }) else { return }
        launchMilestones.append((name, elapsed() * 1000))
    }

    /// Whether a launch milestone has been stamped (the UI benchmark lane polls this to know
    /// when the Atlas is genuinely ready instead of sleeping).
    func hasLaunchMilestone(_ name: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return launchMilestones.contains { $0.name == name }
    }

    func updateDataCounts(_ counts: [String: Int]) {
        lock.lock(); defer { lock.unlock() }
        for (k, v) in counts { dataCounts[k] = v }
    }

    // MARK: Read

    /// A small, value-typed snapshot of op aggregates for the in-app readout (sorted by max desc).
    struct OpRow: Identifiable { let id: String; let count: Int; let median: Double; let p95: Double; let max: Double }
    func opRows() -> [OpRow] {
        lock.lock(); defer { lock.unlock() }
        return ops.map { name, a in
            OpRow(id: name, count: a.count, median: PerfStore.percentile(a.recent, 0.5),
                  p95: PerfStore.percentile(a.recent, 0.95), max: a.maxMS)
        }.sorted { $0.max > $1.max }
    }

    struct HitchRow: Identifiable { let id = UUID(); let t: Double; let ms: Double; let context: String }
    func recentHitches(limit: Int = 12) -> [HitchRow] {
        lock.lock(); defer { lock.unlock() }
        return hitches.suffix(limit).reversed().map { HitchRow(t: $0.t, ms: $0.ms, context: $0.context) }
    }

    var totalHitches: Int { lock.lock(); defer { lock.unlock() }; return hitchTotalCount }

    func dataCountsSnapshot() -> [String: Int] { lock.lock(); defer { lock.unlock() }; return dataCounts }

    // MARK: Snapshot JSON (the uploaded performance dataset)

    /// Build the full performance dataset as pretty-printed JSON. `device`/`live` are filled by the
    /// caller (PerformanceMonitor, which owns the UIKit/main-actor system reads) and merged in.
    func snapshotJSON(device: [String: Any], live: [String: Any]) -> String {
        lock.lock()
        // Copy out under the lock, then release before serializing.
        let samplesCopy = samples
        let hitchesCopy = hitches
        let hitchTotalsCopy = hitchTotals
        let hitchTotalCopy = hitchTotalCount
        let opsCopy = ops
        let slowCopy = slowOps
        let timedOpsCopy = timedOps
        let mkCopy = metricKit
        let launchCopy = launchMilestones
        let counts = dataCounts
        let eventsCopy = events
        lock.unlock()

        var frameByContext: [String: [String: Any]] = [:]
        for (context, totals) in hitchTotalsCopy {
            frameByContext[context] = [
                "count": totals.count,
                "worstMS": round1(totals.worstMS),
                "totalMS": round1(totals.totalMS),
            ]
        }

        var opsJSON: [String: Any] = [:]
        for (name, a) in opsCopy {
            opsJSON[name] = [
                "count": a.count,
                "minMS": round1(a.minMS == .greatestFiniteMagnitude ? 0 : a.minMS),
                "medianMS": round1(PerfStore.percentile(a.recent, 0.5)),
                "p95MS": round1(PerfStore.percentile(a.recent, 0.95)),
                "maxMS": round1(a.maxMS),
                "avgMS": round1(a.count > 0 ? a.sumMS / Double(a.count) : 0),
            ]
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let root: [String: Any] = [
            // Schema 3 adds bounded individual operation timings. Aggregate `ops` remains the
            // long-session view; `recentOps` lets benchmarks attribute work to an exact UI window.
            "schema": 3,
            "generatedAt": iso.string(from: Date()),
            "processStart": iso.string(from: processStart),
            "device": device,
            "live": live,
            "launch": launchCopy.map { ["name": $0.name, "ms": round1($0.ms)] },
            "data": counts,
            "events": eventsCopy.map { ["t": round3($0.t), "name": $0.name, "value": round1($0.value)] },
            "samples": samplesCopy.map { s in
                [
                    "t": round3(s.t), "residentMB": round1(s.residentMB), "availableMB": round1(s.availableMB),
                    "cpuPct": round1(s.cpuPercent), "thermal": s.thermal, "lowPower": s.lowPower,
                    "battery": round2(s.battery), "diskFreeMB": round1(s.diskFreeMB), "context": s.context,
                    "phase": s.phase,
                ]
            },
            "frames": [
                "totalHitches": hitchTotalCopy,
                "byContext": frameByContext,
                // The bounded store already caps this at 200. Keep the whole ring so a benchmark
                // window can recover its actual worst hitch, not just the last 60 frames.
                "recent": hitchesCopy.map { ["t": round3($0.t), "ms": round1($0.ms), "context": $0.context] },
            ],
            "ops": opsJSON,
            "recentOps": timedOpsCopy.map {
                ["t": round3($0.t), "name": $0.name, "ms": round1($0.ms)]
            },
            "recentSlowOps": slowCopy.suffix(60).map { ["t": round3($0.t), "name": $0.name, "ms": round1($0.ms)] },
            "metricKit": mkCopy,
        ]

        guard JSONSerialization.isValidJSONObject(root),
              let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            Log.perf.error("Performance snapshot serialization failed")
            return "{\"schema\":1,\"error\":\"serialization failed\"}"
        }
        Log.perf.info("Performance snapshot built: \(data.count, privacy: .public) bytes, \(samplesCopy.count, privacy: .public) samples, \(hitchesCopy.count, privacy: .public) hitches, \(opsCopy.count, privacy: .public) ops")
        return str
    }

    // MARK: Helpers

    private func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }
    private func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
    private func round3(_ v: Double) -> Double { (v * 1_000).rounded() / 1_000 }

    static func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let idx = Swift.max(0, Swift.min(sorted.count - 1, Int((p * Double(sorted.count - 1)).rounded())))
        return sorted[idx]
    }

    /// True cold-start time of this process (so launch milestones are measured from the real start,
    /// not from when the monitor was first touched).
    private static func processStartDate() -> Date {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        let rc = sysctl(&mib, u_int(mib.count), &info, &size, nil, 0)
        if rc == 0 {
            let t = info.kp_proc.p_starttime
            return Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000)
        }
        return Date()
    }
}

// MARK: - Frame-context view helper

import SwiftUI

extension View {
    /// Track frame rate / hitches while this surface is on screen, attributed to `name` in the
    /// performance dataset (the PerformanceView "diagnostics" pattern). Contexts stack, so nesting
    /// (e.g. a sheet over the atlas) attributes hitches to the topmost surface.
    func frameContext(_ name: String) -> some View {
        self
            .onAppear { PerformanceMonitor.shared.beginFrameContext(name) }
            .onDisappear { PerformanceMonitor.shared.endFrameContext(name) }
    }
}

// MARK: - PerformanceMonitor (main-actor live driver)

enum PerformanceSceneTransitionPolicy {
    // A long unobserved interval may include OS suspension. Preserve it separately
    // without billing the entire interval to whichever screen was last visible.
    static func isSamplingGap(_ seconds: Double) -> Bool { seconds >= 30 }


    static func pausesFrameObservation(scenePhaseName: String) -> Bool {
        scenePhaseName != "active"
    }
}

/// Converts display-link spacing into genuine overrun time. Keep the configured observer cadence
/// as the source of truth: newer OS versions may clamp or rewrite CADisplayLink's reported range,
/// which previously turned an intentional 8 Hz thermal cadence into a false 120.9 ms hitch on
/// every callback.
nonisolated enum PerformanceFrameTiming {
    static func overrunMilliseconds(
        elapsedSeconds: Double, expectedFramesPerSecond: Int
    ) -> Double {
        guard elapsedSeconds > 0, expectedFramesPerSecond > 0 else { return 0 }
        return max(0, (elapsedSeconds - 1.0 / Double(expectedFramesPerSecond)) * 1_000)
    }
}

#if canImport(QuartzCore)
/// Forwards CADisplayLink ticks to a closure. CADisplayLink needs an `@objc` selector target, which a
/// plain `@Observable` (non-NSObject) class can't provide — so this tiny NSObject proxy bridges it.
private final class DisplayLinkProxy: NSObject {
    var onTick: ((CADisplayLink) -> Void)?
    @objc func tick(_ link: CADisplayLink) { onTick?(link) }
}
#endif

@MainActor
@Observable
final class PerformanceMonitor {
    static let shared = PerformanceMonitor()

    // Live values observed by the in-app readout.
    private(set) var fps: Double = 0
    private(set) var displayMaxFPS: Int = 60
    private(set) var residentMB: Double = 0
    private(set) var availableMB: Double = 0
    private(set) var cpuPercent: Double = 0
    private(set) var thermal: String = "nominal"
    private(set) var lowPower: Bool = false
    private(set) var battery: Double = -1
    private(set) var diskFreeMB: Double = 0
    private(set) var context: String = "other"
    private(set) var totalHitches: Int = 0

    private var started = false
    private var sampleTask: Task<Void, Never>?
    /// Scene phase as reported by RootView ("active" / "inactive" / "background"): stamps each
    /// resource sample (so background CPU reads aren't mistaken for UI-time load) and gates the
    /// stall watchdog (a suspension gap is not a main-thread hang).
    private(set) var scenePhaseName = "active"
    private var lastPhaseChange = Date.distantPast
    #if canImport(QuartzCore)
    private var link: CADisplayLink?
    private let linkProxy = DisplayLinkProxy()
    #endif
    private var lastTick: CFTimeInterval = 0
    private var frameObservationFPS = 60
    /// Stack of active frame-tracking contexts (last = current); the display link runs while non-empty.
    private var frameContexts: [String] = []

    /// A hitch = a frame that overran its expected duration by at least this much. 16ms (roughly a
    /// frame > 24ms on 120Hz / > 33ms on 60Hz) keeps perceptible stutter while ignoring the benign
    /// single-frame drops of, say, a 60fps animation presenting on a 120Hz display (which otherwise
    /// flooded the buffer with 8ms entries and hid the real hitches).
    private let hitchThresholdMS = 16.0

    private init() {}

    /// Start sampling. Idempotent; call once at launch (next to MetricsService.start()).
    func start() {
        guard !started else { return }
        started = true
        #if canImport(UIKit)
        UIDevice.current.isBatteryMonitoringEnabled = true
        displayMaxFPS = UIScreen.main.maximumFramesPerSecond
        #endif
        PerfStore.shared.markLaunch("monitorStart")
        // Memory warnings: bounded event + log line, so "the app just closed itself" reports show
        // whether jetsam pressure preceded the kill (the 2s samples bracket the spike).
        #if canImport(UIKit) && !targetEnvironment(macCatalyst)
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                               object: nil, queue: .main) { _ in
            let mb = PerformanceMonitor.memoryFootprintMB()
            PerfStore.shared.markEvent("memoryWarning", value: mb)
            Log.perf.error("Memory warning at \(Int(mb), privacy: .public) MB resident")
            // Shed the big reloadable caches: the decoded 8MP daymap (~33MB) and the photo
            // metadata memo (tens of MB at 50k assets). Both re-load lazily on next use.
            GlobeTextureRenderer.releaseEarthDaymapCache()
            PhotoMetadataStore.releaseMemoryCaches()   // also drops the shared spots snapshot
            PhotoSearchIndexStore.releaseMemoryCache()
            ConstellationIndex.releaseMemoryCaches()
            ConstellationThreadStore.releaseMemoryCaches()
            RealisticGlobeView.releaseTextureMemo()
            MapKitAtlasView.releaseFlagCaches()
        }
        #endif
        sample()   // immediate first sample
        // Periodic resource sampling (every ~2s) for the whole app lifetime. A Task loop (not a Timer)
        // keeps this clean under Swift 6 concurrency: it inherits the main actor, no @Sendable capture.
        // The loop doubles as a MAIN-THREAD STALL WATCHDOG: it resumes on the main actor, so waking
        // far past the 2s target means main was busy that whole time. That catches hangs on surfaces
        // with no frame context (sheets, settings, share flows) app-wide, with zero extra threads.
        sampleTask = Task { [weak self] in
            var lastWake = ContinuousClock().now
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                let now = ContinuousClock().now
                let over = (now - lastWake) - .seconds(2)
                let overMS = Double(over.components.seconds) * 1000 + Double(over.components.attoseconds) / 1e15
                lastWake = now
                if PerformanceSceneTransitionPolicy.isSamplingGap(overMS / 1000 + 2) {
                    PerfStore.shared.markEvent("samplingGapMS", value: overMS + 2000)
                } else if let self, overMS > 500,
                   self.scenePhaseName == "active",
                   // A scene-phase change inside the window means suspension, not a hang.
                   Date().timeIntervalSince(self.lastPhaseChange) > 4 {
                    PerfStore.shared.addHitch(ms: overMS, context: "mainThreadStall")
                    self.totalHitches = PerfStore.shared.totalHitches
                    Log.perf.error("Main thread stalled ~\(Int(overMS), privacy: .public) ms (watchdog)")
                }
                self?.sample()
            }
        }
        Log.perf.info("PerformanceMonitor started (displayMaxFPS \(self.displayMaxFPS, privacy: .public))")
    }

    /// Record a launch milestone (ms from process start). Thin wrapper so call sites read clearly.
    nonisolated func markLaunch(_ name: String) { PerfStore.shared.markLaunch(name) }

    /// RootView reports scene-phase changes here (stamps samples + gates the stall watchdog).
    func setScenePhase(_ name: String) {
        guard name != scenePhaseName else { return }
        scenePhaseName = name
        lastPhaseChange = Date()
        #if canImport(QuartzCore)
        // A retained tab can keep its frame context while iOS backgrounds the scene. Reset the
        // display-link clock around that suspension so the first foreground tick is not reported
        // as a many-second UI hitch, and stop the observer from requesting background frames.
        lastTick = 0
        link?.isPaused = PerformanceSceneTransitionPolicy.pausesFrameObservation(
            scenePhaseName: name)
        #endif
        Log.perf.debug("Scene phase: \(name, privacy: .public)")
    }

    // MARK: Frame tracking

    /// Begin tracking frame rate / hitches, attributed to `context` (e.g. "atlas", "import"). Balanced
    /// by endFrameContext. The display link runs only while at least one context is active.
    func beginFrameContext(_ name: String) {
        frameContexts.append(name)
        context = name
        #if canImport(QuartzCore)
        if link == nil {
            lastTick = 0
            linkProxy.onTick = { [weak self] l in MainActor.assumeIsolated { self?.tick(l) } }
            let l = CADisplayLink(target: linkProxy, selector: #selector(DisplayLinkProxy.tick(_:)))
            // This link only observes. Production uses a low, thermal-aware cadence so diagnostics
            // never create the battery problem they are measuring. Bench builds keep 60Hz hitch
            // semantics stable for the regression suite.
            applyDiagnosticCadence(to: l)
            l.add(to: .main, forMode: .common)
            link = l
            Log.perf.debug("Frame tracking on (\(name, privacy: .public))")
        }
        #endif
    }

    func endFrameContext(_ name: String) {
        if let i = frameContexts.lastIndex(of: name) { frameContexts.remove(at: i) }
        context = frameContexts.last ?? "other"
        #if canImport(QuartzCore)
        if frameContexts.isEmpty {
            link?.invalidate()
            link = nil
            fps = 0
            Log.perf.debug("Frame tracking off")
        }
        #endif
    }

    #if canImport(QuartzCore)
    private func applyDiagnosticCadence(to link: CADisplayLink) {
        #if BENCH
        let diagnosticFPS = 60
        #else
        let diagnosticFPS = AppEnergyPolicy.diagnosticFramesPerSecond(
            thermal: ProcessInfo.processInfo.thermalState,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        #endif
        let rate = Float(diagnosticFPS)
        frameObservationFPS = diagnosticFPS
        link.preferredFrameRateRange = CAFrameRateRange(
            minimum: rate, maximum: rate, preferred: rate)
    }

    private func tick(_ l: CADisplayLink) {
        defer { lastTick = l.timestamp }
        guard lastTick != 0 else { return }
        let delta = l.timestamp - lastTick
        guard delta > 0, !PerformanceSceneTransitionPolicy.isSamplingGap(delta) else { return }
        let inst = 1.0 / delta
        fps = fps == 0 ? inst : fps * 0.85 + inst * 0.15   // smoothed for the readout
        let overMS = PerformanceFrameTiming.overrunMilliseconds(
            elapsedSeconds: delta, expectedFramesPerSecond: frameObservationFPS)
        if overMS > hitchThresholdMS {
            let ctx = frameContexts.last ?? "other"
            PerfStore.shared.addHitch(ms: overMS, context: ctx)
            totalHitches = PerfStore.shared.totalHitches
        }
    }
    #endif

    // MARK: Sampling

    private var sampleCount = 0

    private func sample() {
        let res = PerformanceMonitor.memoryFootprintMB()
        let avail = PerformanceMonitor.availableMemoryMB()
        let cpu = PerformanceMonitor.cpuUsagePercent()
        let therm = PerformanceMonitor.thermalName()
        let low = ProcessInfo.processInfo.isLowPowerModeEnabled
        let batt = PerformanceMonitor.batteryLevel()
        // The "important usage" disk query is comparatively expensive; refresh it every ~30s
        // (15th sample) and reuse the last reading otherwise.
        sampleCount += 1
        let disk = (sampleCount % 15 == 1 || diskFreeMB == 0) ? PerformanceMonitor.diskFreeMB() : diskFreeMB
        residentMB = res; availableMB = avail; cpuPercent = cpu
        thermal = therm; lowPower = low; battery = batt; diskFreeMB = disk
        NotificationCenter.default.post(
            name: .mapsakePerformanceSample, object: self,
            userInfo: ["residentMB": res, "availableMB": avail])
        #if canImport(QuartzCore)
        if let link { applyDiagnosticCadence(to: link) }
        #endif
        PerfStore.shared.addSample(residentMB: res, availableMB: avail, cpuPercent: cpu, thermal: therm,
                                   lowPower: low, battery: batt, diskFreeMB: disk, context: context,
                                   phase: scenePhaseName)
    }

    // MARK: Snapshot

    /// The full performance dataset as JSON (device + live filled here, buffers from PerfStore).
    func snapshotJSON() -> String {
        sample()   // refresh live values so the snapshot reflects "now"
        return PerfStore.shared.snapshotJSON(device: deviceInfo(), live: liveInfo())
    }

    private func liveInfo() -> [String: Any] {
        [
            "fps": (fps * 10).rounded() / 10,
            "displayMaxFPS": displayMaxFPS,
            "residentMB": (residentMB * 10).rounded() / 10,
            "availableMB": (availableMB * 10).rounded() / 10,
            "cpuPercent": (cpuPercent * 10).rounded() / 10,
            "thermal": thermal,
            "lowPower": lowPower,
            "battery": battery,
            "context": context,
            "totalHitches": totalHitches,
        ]
    }

    func deviceInfo() -> [String: Any] {
        let p = ProcessInfo.processInfo
        var d: [String: Any] = [
            "model": PerformanceMonitor.hardwareModel(),
            "physicalMemoryMB": (Double(p.physicalMemory) / 1_048_576.0).rounded(),
            "processorCount": p.processorCount,
            "activeProcessorCount": p.activeProcessorCount,
            "osVersion": p.operatingSystemVersionString,
            "appVersion": FeedbackService.appVersion,
            "displayMaxFPS": displayMaxFPS,
            "lowPowerMode": p.isLowPowerModeEnabled,
            "thermal": PerformanceMonitor.thermalName(),
            "uptimeS": Int(p.systemUptime),
            "locale": Locale.current.identifier,
            "preferredLanguages": Array(Locale.preferredLanguages.prefix(3)),
            "diskFreeMB": (diskFreeMB > 0 ? diskFreeMB : PerformanceMonitor.diskFreeMB()).rounded(),
            "diskTotalMB": PerformanceMonitor.diskTotalMB().rounded(),
        ]
        #if DEBUG
        d["isDebug"] = true
        #endif
        #if canImport(UIKit)
        d["screenScale"] = UIScreen.main.scale
        d["systemName"] = UIDevice.current.systemName
        d["batteryLevel"] = (battery * 100).rounded() / 100
        d["reduceMotion"] = UIAccessibility.isReduceMotionEnabled
        #if targetEnvironment(macCatalyst)
        d["catalyst"] = true
        #endif
        #endif
        return d
    }

    // MARK: System reads

    static func hardwareModel() -> String {
        // On a device, hw.machine is the model id (e.g. iPhone17,2). On the Simulator it's the host
        // arch, so prefer the simulated model identifier the Simulator exports.
        if let sim = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return sim }
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        guard size > 0 else { return "unknown" }
        var machine = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.machine", &machine, &size, nil, 0)
        return String(cString: machine)
    }

    static func memoryFootprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / 1_048_576.0
    }

    static func availableMemoryMB() -> Double {
        #if os(iOS)
        return Double(os_proc_available_memory()) / 1_048_576.0
        #else
        return 0
        #endif
    }

    /// Instantaneous process CPU usage across all cores (can exceed 100% on multicore).
    static func cpuUsagePercent() -> Double {
        var threadsList: thread_act_array_t?
        var threadsCount = mach_msg_type_number_t(0)
        guard task_threads(mach_task_self_, &threadsList, &threadsCount) == KERN_SUCCESS,
              let threads = threadsList else { return 0 }
        defer {
            // task_threads transfers a send right for each entry as well as the array allocation.
            for index in 0..<Int(threadsCount) {
                mach_port_deallocate(mach_task_self_, threads[index])
            }
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: threads)),
                          vm_size_t(Int(threadsCount) * MemoryLayout<thread_t>.stride))
        }
        var total = 0.0
        // THREAD_BASIC_INFO_COUNT isn't imported into Swift; compute it from the struct size.
        let basicInfoCount = mach_msg_type_number_t(MemoryLayout<thread_basic_info_data_t>.size / MemoryLayout<natural_t>.size)
        for i in 0..<Int(threadsCount) {
            var info = thread_basic_info()
            var count = basicInfoCount
            let kr = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    thread_info(threads[i], thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
                }
            }
            if kr == KERN_SUCCESS, info.flags & TH_FLAGS_IDLE == 0 {
                total += Double(info.cpu_usage) / Double(TH_USAGE_SCALE) * 100.0
            }
        }
        return total
    }

    static func thermalName() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    static func batteryLevel() -> Double {
        #if canImport(UIKit)
        return Double(UIDevice.current.batteryLevel)   // -1 when monitoring is off / unknown
        #else
        return -1
        #endif
    }

    static func diskFreeMB() -> Double { volumeMB(.volumeAvailableCapacityForImportantUsageKey) }
    static func diskTotalMB() -> Double { volumeMB(.volumeTotalCapacityKey) }

    private static func volumeMB(_ key: URLResourceKey) -> Double {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? url.resourceValues(forKeys: [key]) else { return 0 }
        let bytes: Int64?
        switch key {
        case .volumeAvailableCapacityForImportantUsageKey: bytes = values.volumeAvailableCapacityForImportantUsage
        case .volumeTotalCapacityKey: bytes = values.volumeTotalCapacity.map(Int64.init)
        default: bytes = nil
        }
        return Double(bytes ?? 0) / 1_048_576.0
    }
}
