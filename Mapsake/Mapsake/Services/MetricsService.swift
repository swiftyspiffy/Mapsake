//
//  MetricsService.swift
//  Mapsake
//
//  Subscribes to MetricKit and logs the daily performance + diagnostic payloads the
//  system delivers (launch time, hang rate, memory, disk writes, crashes/hangs) via
//  os.Logger, so app performance shows up in the Advanced log + feedback reports.
//  Entirely on-device: nothing is uploaded, no account or API key.
//

import Foundation
import OSLog

#if canImport(MetricKit)
import MetricKit

final class MetricsService: NSObject, MXMetricManagerSubscriber {
    static let shared = MetricsService()

    /// Register for MetricKit payloads. Call once at launch.
    func start() {
        MXMetricManager.shared.add(self)
        Log.perf.info("MetricKit subscriber registered")
    }

    /// Daily aggregated performance metrics (delivered ~once a day by the system).
    func didReceive(_ payloads: [MXMetricPayload]) {
        for payload in payloads {
            guard let json = String(data: payload.jsonRepresentation(), encoding: .utf8) else { continue }
            Log.perf.info("MetricKit daily metrics received (\(json.count, privacy: .public) bytes)")
            Log.perf.debug("MetricKit metrics: \(json, privacy: .public)")
            // Ride along in the structured performance dataset (launch/hang/memory histograms).
            PerfStore.shared.addMetricKit(json)
        }
    }

    /// Diagnostics: crashes, hangs, disk-write exceptions, CPU exceptions.
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            guard let json = String(data: payload.jsonRepresentation(), encoding: .utf8) else { continue }
            Log.perf.error("MetricKit diagnostics received (\(json.count, privacy: .public) bytes)")
            Log.perf.debug("MetricKit diagnostics: \(json, privacy: .public)")
            PerfStore.shared.addMetricKit(json)
        }
    }
}

#else
/// MetricKit isn't available on this platform; no-op so call sites stay simple.
final class MetricsService {
    static let shared = MetricsService()
    func start() {}
}
#endif
