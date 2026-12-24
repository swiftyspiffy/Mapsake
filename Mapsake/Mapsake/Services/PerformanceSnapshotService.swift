//
//  PerformanceSnapshotService.swift
//  Mapsake
//
//  Opt-in, shake-triggered performance captures. Packages are intentionally diagnostic-only:
//  machine-readable process/thread/memory state, Mapsake's bounded performance timeline, MetricKit
//  payloads already delivered by iOS, and recent app logs. Travel records, photo bytes, passport
//  data, exports, friends, and credentials are never read by this path.
//

import Foundation
import Darwin
import OSLog
import SwiftUI
#if canImport(ZIPFoundation)
import ZIPFoundation
#endif

nonisolated struct PerformanceSnapshotFile: Equatable, Sendable {
    let path: String
    let data: Data
}

nonisolated struct PerformanceSnapshotEnvelope: Equatable, Sendable {
    let captureID: String
    let capturedAt: Date
    let context: String
    let appVersion: String
    let performanceJSON: String
    let threadsJSON: String
    let memoryJSON: String
    let recentLogs: String

    func replacingLogs(_ logs: String) -> Self {
        Self(
            captureID: captureID, capturedAt: capturedAt, context: context,
            appVersion: appVersion, performanceJSON: performanceJSON,
            threadsJSON: threadsJSON, memoryJSON: memoryJSON, recentLogs: logs)
    }

    #if DEBUG || BENCH
    static func fixture(
        captureID: String, context: String, performanceJSON: String,
        logs: String = "[fixture]"
    ) -> Self {
        Self(
            captureID: captureID,
            capturedAt: Date(timeIntervalSince1970: 1_788_400_000),
            context: context, appVersion: "1.12.0 (test)",
            performanceJSON: performanceJSON,
            threadsJSON: "{\"schema\":1,\"threads\":[]}",
            memoryJSON: "{\"schema\":1,\"footprintMB\":42}",
            recentLogs: logs)
    }
    #endif
}

nonisolated enum PerformanceSnapshotQueuePolicy {
    /// Enough for a short before/during/after burst while bounding disk, network, and admin noise.
    static let maximumPendingCaptures = 8
}

nonisolated enum PerformanceSnapshotWire {
    static let category = "Performance Snapshot"
}

nonisolated enum PerformanceSnapshotLogPolicy {
    static let reuseInterval: TimeInterval = 30
    static let maximumEntries = 400
    static let lookbackMinutes = 10.0

    static func shouldReuse(collectedAt: Date, now: Date = .now) -> Bool {
        let age = now.timeIntervalSince(collectedAt)
        return age >= 0 && age <= reuseInterval
    }
}

nonisolated enum PerformanceSnapshotDiagnostics {
    private static func jsonData(_ value: Any) -> Data {
        (try? JSONSerialization.data(
            withJSONObject: value, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
    }

    static func threadJSON() -> String {
        var list: thread_act_array_t?
        var count = mach_msg_type_number_t(0)
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS,
              let list else {
            return String(data: jsonData([
                "schema": 1, "error": "task_threads failed", "threads": [],
            ]), encoding: .utf8) ?? "{}"
        }
        defer {
            for index in 0..<Int(count) {
                mach_port_deallocate(mach_task_self_, list[index])
            }
            vm_deallocate(
                mach_task_self_, vm_address_t(UInt(bitPattern: list)),
                vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
        }
        let infoCount = mach_msg_type_number_t(
            MemoryLayout<thread_basic_info_data_t>.size / MemoryLayout<natural_t>.size)
        var rows = [[String: Any]]()
        rows.reserveCapacity(Int(count))
        for index in 0..<Int(count) {
            var info = thread_basic_info()
            var size = infoCount
            let result = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                    thread_info(
                        list[index], thread_flavor_t(THREAD_BASIC_INFO), $0, &size)
                }
            }
            guard result == KERN_SUCCESS else { continue }
            rows.append([
                "index": index,
                "cpuPercent": round1(
                    Double(info.cpu_usage) / Double(TH_USAGE_SCALE) * 100),
                "runState": runStateName(info.run_state),
                "idle": info.flags & TH_FLAGS_IDLE != 0,
                "suspendCount": Int(info.suspend_count),
                "sleepSeconds": Int(info.sleep_time),
                "userTimeSeconds": timeInterval(info.user_time),
                "systemTimeSeconds": timeInterval(info.system_time),
            ])
        }
        rows.sort {
            ($0["cpuPercent"] as? Double ?? 0) > ($1["cpuPercent"] as? Double ?? 0)
        }
        let root: [String: Any] = [
            "schema": 1,
            "threadCount": rows.count,
            "threadsByCPU": rows,
            // iOS exposes a safe current-thread stack. Cross-thread stack unwinding requires
            // suspending arbitrary runtime threads and is deliberately not attempted in production.
            "captureThreadStack": Array(Thread.callStackSymbols.prefix(80)),
            "stackCoverage": "capture thread plus MetricKit call trees in performance.json",
        ]
        return String(data: jsonData(root), encoding: .utf8) ?? "{}"
    }

    static func memoryJSON() -> String {
        var vm = task_vm_info_data_t()
        var vmCount = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let vmResult = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &vmCount)
            }
        }
        var mallocStats = malloc_statistics_t()
        malloc_zone_statistics(nil, &mallocStats)
        let availableBytes = Int64(os_proc_available_memory())
        let root: [String: Any] = [
            "schema": 1,
            "taskInfoAvailable": vmResult == KERN_SUCCESS,
            "physicalFootprintBytes": vmResult == KERN_SUCCESS ? Int64(vm.phys_footprint) : 0,
            "residentBytes": vmResult == KERN_SUCCESS ? Int64(vm.resident_size) : 0,
            "virtualBytes": vmResult == KERN_SUCCESS ? Int64(vm.virtual_size) : 0,
            "internalBytes": vmResult == KERN_SUCCESS ? Int64(vm.internal) : 0,
            "compressedBytes": vmResult == KERN_SUCCESS ? Int64(vm.compressed) : 0,
            "mallocAllocatedBytes": Int64(mallocStats.size_allocated),
            "mallocInUseBytes": Int64(mallocStats.size_in_use),
            "mallocPeakInUseBytes": Int64(mallocStats.max_size_in_use),
            "availableMemoryBytes": availableBytes,
            "physicalMemoryBytes": Int64(ProcessInfo.processInfo.physicalMemory),
        ]
        return String(data: jsonData(root), encoding: .utf8) ?? "{}"
    }

    private static func runStateName(_ value: Int32) -> String {
        switch value {
        case TH_STATE_RUNNING: "running"
        case TH_STATE_STOPPED: "stopped"
        case TH_STATE_WAITING: "waiting"
        case TH_STATE_UNINTERRUPTIBLE: "uninterruptible"
        case TH_STATE_HALTED: "halted"
        default: "unknown-\(value)"
        }
    }

    private static func timeInterval(_ value: time_value_t) -> Double {
        round3(Double(value.seconds) + Double(value.microseconds) / 1_000_000)
    }

    private static func round1(_ value: Double) -> Double { (value * 10).rounded() / 10 }
    private static func round3(_ value: Double) -> Double { (value * 1_000).rounded() / 1_000 }
}

nonisolated enum PerformanceSnapshotPackageBuilder {
    static func files(for envelope: PerformanceSnapshotEnvelope) -> [PerformanceSnapshotFile] {
        let paths = [
            "performance.json", "threads.json", "memory.json", "analysis.json",
            "recent-logs.txt",
        ]
        let manifest: [String: Any] = [
            "schema": 1,
            "captureID": envelope.captureID,
            "capturedAt": ISO8601DateFormatter().string(from: envelope.capturedAt),
            "context": envelope.context,
            "appVersion": envelope.appVersion,
            "trigger": "deviceShake",
            "files": paths,
            "containsPhotoBytes": false,
            "containsTravelRecords": false,
            "containsCredentials": false,
            "formatIntent": "machine-readable Mapsake performance diagnosis",
        ]
        let values: [(String, Data)] = [
            ("manifest.json", jsonData(manifest)),
            ("performance.json", normalizedJSONData(envelope.performanceJSON)),
            ("threads.json", normalizedJSONData(envelope.threadsJSON)),
            ("memory.json", normalizedJSONData(envelope.memoryJSON)),
            ("analysis.json", analysisData(envelope)),
            ("recent-logs.txt", Data(envelope.recentLogs.utf8)),
        ]
        return values.map(PerformanceSnapshotFile.init)
    }

    static func zipData(for envelope: PerformanceSnapshotEnvelope) -> Data? {
        #if canImport(ZIPFoundation)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(
            "mapsake-performance-\(envelope.captureID).zip")
        try? FileManager.default.removeItem(at: output)
        defer { try? FileManager.default.removeItem(at: output) }
        guard let archive = Archive(url: output, accessMode: .create) else { return nil }
        do {
            for file in files(for: envelope) {
                try archive.addEntry(
                    with: file.path, type: .file,
                    uncompressedSize: Int64(file.data.count), compressionMethod: .deflate,
                    provider: { position, size in
                        file.data.subdata(in: Int(position)..<Int(position) + size)
                    })
            }
            return try Data(contentsOf: output, options: .mappedIfSafe)
        } catch {
            Log.perf.error(
                "Performance snapshot package failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        #else
        return nil
        #endif
    }

    private static func analysisData(_ envelope: PerformanceSnapshotEnvelope) -> Data {
        let performance = jsonObject(envelope.performanceJSON)
        let live = performance?["live"] as? [String: Any] ?? [:]
        let samples = performance?["samples"] as? [[String: Any]] ?? []
        let frames = performance?["frames"] as? [String: Any] ?? [:]
        let ops = performance?["ops"] as? [String: [String: Any]] ?? [:]
        let hottestCPU = samples.compactMap { $0["cpuPct"] as? Double }.max() ?? 0
        let peakMemory = samples.compactMap { $0["residentMB"] as? Double }.max() ?? 0
        let slowestOps = ops.map { name, values in
            ["name": name, "maxMS": values["maxMS"] as? Double ?? 0] as [String: Any]
        }.sorted {
            ($0["maxMS"] as? Double ?? 0) > ($1["maxMS"] as? Double ?? 0)
        }.prefix(15)
        let root: [String: Any] = [
            "schema": 1,
            "captureID": envelope.captureID,
            "context": envelope.context,
            "thermal": live["thermal"] as? String ?? "unknown",
            "instantCPUPercent": live["cpuPercent"] as? Double ?? 0,
            "peakRecentCPUPercent": hottestCPU,
            "residentMB": live["residentMB"] as? Double ?? 0,
            "peakRecentResidentMB": peakMemory,
            "availableMB": live["availableMB"] as? Double ?? 0,
            "totalHitches": frames["totalHitches"] as? Int ?? 0,
            "slowestOperations": Array(slowestOps),
            "diagnosticNotes": [
                "Threads are ordered by instantaneous CPU usage in threads.json.",
                "MetricKit call trees, hangs, crashes, CPU exceptions, and disk-write diagnostics are embedded in performance.json when iOS has delivered them.",
                "Recent operation directions are represented by timestamped recentOps and recent app logs.",
            ],
        ]
        return jsonData(root)
    }

    private static func normalizedJSONData(_ source: String) -> Data {
        guard let value = try? JSONSerialization.jsonObject(with: Data(source.utf8)) else {
            return jsonData(["schema": 1, "raw": source])
        }
        return jsonData(value)
    }

    private static func jsonObject(_ source: String) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: Data(source.utf8)) as? [String: Any]
    }

    private static func jsonData(_ value: Any) -> Data {
        (try? JSONSerialization.data(
            withJSONObject: value, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
    }
}

@MainActor
@Observable
final class PerformanceSnapshotCoordinator {
    static let shared = PerformanceSnapshotCoordinator()

    private(set) var statusText = ""
    private(set) var progress = 0.0
    private(set) var isVisible = false
    private(set) var queuedCount = 0
    private var queue: [PerformanceSnapshotEnvelope] = []
    private var drainTask: Task<Void, Never>?
    private var dismissalTask: Task<Void, Never>?
    private var cachedLogs: (collectedAt: Date, text: String)?

    private init() {}

    func enqueue(context: String) {
        guard queue.count + (drainTask == nil ? 0 : 1)
                < PerformanceSnapshotQueuePolicy.maximumPendingCaptures else {
            showTransient(String(localized: "Performance snapshot queue is full"))
            Log.perf.error("Performance snapshot queue full")
            return
        }
        let id = UUID().uuidString.lowercased()
        PerfStore.shared.markEvent("performanceSnapshotShake")
        let envelope = PerformanceSnapshotEnvelope(
            captureID: id, capturedAt: .now, context: context,
            appVersion: FeedbackService.appVersion,
            performanceJSON: PerformanceMonitor.shared.snapshotJSON(),
            threadsJSON: PerformanceSnapshotDiagnostics.threadJSON(),
            memoryJSON: PerformanceSnapshotDiagnostics.memoryJSON(),
            recentLogs: "")
        queue.append(envelope)
        queuedCount = queue.count
        isVisible = true
        statusText = String(localized: "Performance snapshot queued")
        Log.perf.info("Queued shake performance snapshot \(id, privacy: .public)")
        startDrainIfNeeded()
    }

    private func startDrainIfNeeded() {
        guard drainTask == nil else { return }
        drainTask = Task { [weak self] in
            guard let self else { return }
            while !self.queue.isEmpty, !Task.isCancelled {
                let envelope = self.queue.removeFirst()
                self.queuedCount = self.queue.count
                self.statusText = String(localized: "Preparing performance snapshot")
                self.progress = 0.05
                let now = Date()
                let logs: String
                if let cachedLogs = self.cachedLogs,
                   PerformanceSnapshotLogPolicy.shouldReuse(
                    collectedAt: cachedLogs.collectedAt, now: now
                   ) {
                    logs = cachedLogs.text
                    Log.perf.debug("Reused bounded logs for adjacent performance snapshot")
                } else {
                    logs = await Task.detached(priority: .utility) {
                        SupportPrivacy.logs(LogStore.text(
                            limit: PerformanceSnapshotLogPolicy.maximumEntries,
                            sinceMinutes: PerformanceSnapshotLogPolicy.lookbackMinutes))
                    }.value
                    self.cachedLogs = (now, logs)
                }
                let complete = envelope.replacingLogs(logs)
                self.statusText = String(localized: "Sending performance snapshot")
                self.progress = 0.15
                let zip = await Task.detached(priority: .utility) {
                    Log.measure("diagnostics.performanceSnapshotPackage") {
                        PerformanceSnapshotPackageBuilder.zipData(for: complete)
                    }
                }.value
                guard let zip else {
                    self.statusText = String(localized: "Performance snapshot could not be prepared")
                    Log.perf.error("Could not package shake performance snapshot")
                    continue
                }
                let outcome = await FeedbackService.submit(
                    category: PerformanceSnapshotWire.category,
                    message: "Shake capture \(envelope.captureID)", contact: "",
                    attachments: [FeedbackService.Attachment(
                        data: zip,
                        filename: "mapsake-performance-\(envelope.captureID).zip",
                        mime: "application/zip")],
                    logs: logs, performance: envelope.performanceJSON
                ) { [weak self] value in
                    self?.progress = 0.15 + value * 0.85
                }
                if outcome.ok {
                    self.statusText = String(localized: "Performance snapshot sent")
                    self.progress = 1
                    Log.perf.info(
                        "Sent shake performance snapshot \(envelope.captureID, privacy: .public)")
                } else {
                    self.statusText = String(localized: "Performance snapshot saved for retry")
                    Log.perf.error(
                        "Shake performance snapshot upload failed; resumable draft retained")
                }
            }
            self.drainTask = nil
            self.queuedCount = 0
            self.dismissalTask?.cancel()
            self.dismissalTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                self?.isVisible = false
            }
        }
    }

    private func showTransient(_ text: String) {
        statusText = text
        isVisible = true
        dismissalTask?.cancel()
        dismissalTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.isVisible = false
        }
    }
}

#if os(iOS) && !targetEnvironment(macCatalyst)
/// A tiny first-responder bridge keeps shake detection local to Mapsake and fully disabled until
/// the user turns the Advanced setting on.
struct PerformanceSnapshotShakeListener: UIViewControllerRepresentable {
    let enabled: Bool
    let onShake: @MainActor () -> Void

    func makeUIViewController(context: Context) -> Controller {
        Controller(enabled: enabled, onShake: onShake)
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.enabled = enabled
        controller.onShake = onShake
        controller.refreshFirstResponderIfAvailable()
    }

    final class Controller: UIViewController {
        var enabled: Bool
        var onShake: @MainActor () -> Void
        override var canBecomeFirstResponder: Bool { enabled }

        init(enabled: Bool, onShake: @escaping @MainActor () -> Void) {
            self.enabled = enabled
            self.onShake = onShake
            super.init(nibName: nil, bundle: nil)
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func viewDidLoad() {
            super.viewDidLoad()
            for name in [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification,
                         UIApplication.didBecomeActiveNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(resumeAfterEditing),
                                                       name: name, object: nil)
            }
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            refreshFirstResponderIfAvailable()
        }

        /// SwiftUI updates this bridge while searches and forms are being edited. Claiming first
        /// responder on every update dismisses their keyboards. Only listen when no view owns input.
        func refreshFirstResponderIfAvailable() {
            guard enabled else {
                if isFirstResponder { resignFirstResponder() }
                return
            }
            guard !isFirstResponder, let window = viewIfLoaded?.window, window.isKeyWindow,
                  !Self.containsFirstResponder(window) else { return }
            becomeFirstResponder()
        }

        private static func containsFirstResponder(_ view: UIView) -> Bool {
            view.isFirstResponder || view.subviews.contains(where: containsFirstResponder)
        }

        @objc private func resumeAfterEditing() {
            guard enabled else { return }
            // A switch between two fields emits an end notification before the next begins.
            // Recheck on the next main-queue turn, never take focus in that transition.
            DispatchQueue.main.async { [weak self] in self?.refreshFirstResponderIfAvailable() }
        }

        override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
            if enabled, motion == .motionShake {
                Log.perf.info("Shake performance snapshot requested")
                onShake()
            }
            super.motionEnded(motion, with: event)
        }
    }
}
#endif
