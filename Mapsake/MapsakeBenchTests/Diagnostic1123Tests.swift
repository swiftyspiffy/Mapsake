import XCTest
import Darwin
import SceneKit
import SwiftUI
@testable import Mapsake

@MainActor
final class Diagnostic1123Tests: XCTestCase {
    func testConstellationDismantleStopsAnimationAndReleasesItsScene() {
        let view = SCNView(frame: .zero)
        let coordinator = ConstellationSceneView.Coordinator()
        coordinator.attach(to: view, reduceMotion: false)
        view.isPlaying = true
        XCTAssertNotNil(view.scene)
        ConstellationSceneView.dismantleUIView(view, coordinator: coordinator)
        XCTAssertFalse(view.isPlaying)
        XCTAssertNil(view.scene)
    }

    func testConstellationPausesWhenCoveredInactiveAndBackgroundedThenResumes() {
        let view = SCNView(frame: .zero)
        let coordinator = ConstellationSceneView.Coordinator()
        coordinator.attach(to: view, reduceMotion: false)
        defer { coordinator.detach() }
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        coordinator.setActivity(true, reduceMotion: false)
        XCTAssertTrue(view.isPlaying)
        XCTAssertEqual(view.scene?.isPaused, false)
        coordinator.setActivity(false, reduceMotion: false)
        XCTAssertFalse(view.isPlaying)
        XCTAssertEqual(view.scene?.isPaused, true)
        coordinator.setActivity(true, reduceMotion: true)
        XCTAssertTrue(view.isPlaying, "Reduced motion must still allow interactive gestures")
        var hasDrift = false
        view.scene?.rootNode.enumerateChildNodes { node, _ in
            hasDrift = hasDrift || node.action(forKey: "drift") != nil
        }
        XCTAssertFalse(hasDrift)
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        XCTAssertFalse(view.isPlaying)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertTrue(view.isPlaying)
        coordinator.setActivity(false, reduceMotion: false)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertFalse(view.isPlaying, "An offscreen scene must not restart on app activation")
    }

    func testDiagnosticSamplingAndSceneActivityRemainBounded() {
        guard BenchTiers.includes(.small) else { return }
        Bench.measure("diagnostics.threadSampling@small", op: "diagnostics.threadSampling", tier: .small,
            iterations: 8, warmup: 1) {
            for _ in 0..<20 { _ = PerformanceMonitor.cpuUsagePercent() }
        }
        let view = SCNView(frame: .zero)
        let coordinator = ConstellationSceneView.Coordinator()
        coordinator.attach(to: view, reduceMotion: true)
        defer { coordinator.detach() }
        Bench.measure("constellation.activity@small", op: "constellation.activity", tier: .small,
            iterations: 8, warmup: 1) {
            for _ in 0..<100 {
                coordinator.setActivity(true, reduceMotion: true)
                coordinator.setActivity(false, reduceMotion: true)
            }
        }
        XCTAssertFalse(view.isPlaying)
    }

    func testEnergyNotificationsFromWorkerThreadsAreDeliveredSafelyToScene() async {
        let view = SCNView(frame: .zero)
        let coordinator = ConstellationSceneView.Coordinator()
        coordinator.attach(to: view, reduceMotion: true)
        defer { coordinator.detach() }
        coordinator.setActivity(false, reduceMotion: true)
        await Task.detached {
            NotificationCenter.default.post(name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
            NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        }.value
        let drained = expectation(description: "Main-queue energy updates drained")
        DispatchQueue.main.async { drained.fulfill() }
        await fulfillment(of: [drained], timeout: 5)
        XCTAssertFalse(view.isPlaying)
        XCTAssertEqual(view.scene?.isPaused, true)
    }

    func testRepeatedDiagnosticsReleaseEveryAcquiredThreadRight() throws {
        let thread = mach_thread_self()
        defer { mach_port_deallocate(mach_task_self_, thread) }
        func references() throws -> mach_port_urefs_t {
            var count: mach_port_urefs_t = 0
            XCTAssertEqual(mach_port_get_refs(mach_task_self_, thread,
                mach_port_right_t(MACH_PORT_RIGHT_SEND), &count), KERN_SUCCESS)
            return count
        }
        _ = PerformanceMonitor.cpuUsagePercent()
        _ = PerformanceSnapshotDiagnostics.threadJSON()
        let before = try references()
        for _ in 0..<20 {
            XCTAssertGreaterThanOrEqual(PerformanceMonitor.cpuUsagePercent(), 0)
            let data = Data(PerformanceSnapshotDiagnostics.threadJSON().utf8)
            XCTAssertNotNil(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        XCTAssertLessThanOrEqual(try references(), before + 2,
            "Sampling must release thread send rights, not just the returned array")
    }

    func testOverlappingTripPhotoCountsMatchIndependentReferenceAcrossDSTAndDuplicateIDs() throws {
        for zone in ["Europe/Berlin", "America/Vancouver", "Australia/Lord_Howe"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 28)))
            let dates = (-60..<160).map { start.addingTimeInterval(Double($0) * 3_600) }
            let assets = dates.enumerated().map { TripPhotoAsset(id: "photo-\($0)", date: $1) }
                + [TripPhotoAsset(id: "photo-60", date: dates[80]),
                   TripPhotoAsset(id: "photo-60", date: nil), TripPhotoAsset(id: "undated", date: nil)]
            let windows = (0..<30).map { index in
                TripPhotoCountWindow(id: "trip-\(index)", startDate: dates[index * 3], endDate: dates[100 - index])
            }
            let result = TripPhotoCountProjection.counts(windows: windows, photoAssets: assets, calendar: calendar)
            var unique: [String: Date] = [:]
            for asset in assets {
                if let date = asset.date { unique[asset.id] = max(date, unique[asset.id] ?? date) }
            }
            for window in windows {
                let lower = calendar.startOfDay(for: min(window.startDate, window.endDate))
                let upper = try XCTUnwrap(calendar.date(byAdding: .day, value: 1,
                    to: calendar.startOfDay(for: max(window.startDate, window.endDate))))
                XCTAssertEqual(result[window.id], unique.values.filter { $0 >= lower && $0 < upper }.count)
            }
            XCTAssertEqual(result, TripPhotoCountProjection.counts(windows: windows.reversed(),
                photoAssets: assets.reversed(), calendar: calendar))
            let duplicate = TripPhotoCountWindow(id: windows[0].id, startDate: dates[10], endDate: dates[120])
            XCTAssertEqual(result, TripPhotoCountProjection.counts(windows: windows + [duplicate],
                photoAssets: assets, calendar: calendar))
        }
    }

    func testOverlappingPhotoWindowsStayBoundedWithoutChangingSourceRecords() {
        guard BenchTiers.includes(.medium) else { return }
        let start = Date(timeIntervalSince1970: 1_750_000_000)
        let photos = (0..<44_060).map {
            TripPhotoAsset(id: "photo-\($0)", date: start.addingTimeInterval(Double($0)))
        }
        let windows = (0..<1_000).map {
            TripPhotoCountWindow(id: "trip-\($0)", startDate: start, endDate: start.addingTimeInterval(86_400))
        }
        let before = photos
        var result: [String: Int] = [:]
        let measurement = Bench.measure("platform.overlappingPhotoCounts44k@medium",
            op: "platform.overlappingPhotoCounts", tier: .medium, iterations: 3, warmup: 1) {
            result = TripPhotoCountProjection.counts(windows: windows, photoAssets: photos)
        }
        XCTAssertEqual(result.count, 1_000)
        XCTAssertTrue(result.values.allSatisfy { $0 == 44_060 })
        XCTAssertEqual(photos, before)
        XCTAssertLessThan(measurement.p95, 150)
    }
}
