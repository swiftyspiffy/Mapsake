//
//  AppEnergyPolicy.swift
//  Mapsake
//
//  One small, deterministic policy for continuous rendering. Slow ambient motion does not need a
//  60/120Hz render loop, and thermal pressure or Low Power Mode should reduce optional work before
//  the system has to throttle the whole app.
//

import Foundation

enum AppEnergyPolicy {
    /// MapKit camera mutations per second for the Atlas idle drift. Zero means pause optional motion.
    static func atlasSpinFramesPerSecond(
        thermal: ProcessInfo.ThermalState,
        lowPower: Bool,
        timeZones: Bool
    ) -> Int {
        #if BENCH && targetEnvironment(simulator)
        // Focused static-globe control for separating MapKit's idle renderer cost from Mapsake's
        // optional camera motion. Release archives cannot enter this branch.
        if UserDefaults.standard.bool(forKey: "benchDisableAtlasSpin") { return 0 }
        // Focused calibration mode reproduces the former 60Hz camera loop against the exact same
        // source and host. The standard suite never passes this launch argument, and Release does
        // not compile this branch.
        let calibration = UserDefaults.standard.integer(forKey: "benchAtlasSpinFPS")
        if calibration > 0 { return min(calibration, 120) }
        #endif
        switch thermal {
        case .serious, .critical:
            return 0
        case .fair:
            return 1
        case .nominal:
            if lowPower { return 1 }
            // The callback is only a low-frequency opportunity to advance the camera. The cadence
            // policy below spaces the expensive MapKit camera mutations several seconds apart.
            // One callback per second avoids needless ProMotion wakeups between those mutations.
            return 1
        @unknown default:
            return 1
        }
    }

    #if os(iOS)
    // The interactive MapKit Atlas (including Mac Catalyst) is not part of the tvOS viewer.
    /// Seconds between actual MapKit camera mutations for the Atlas ambient drift. A camera change
    /// causes MapKit to restream and rerasterize visible terrain; keeping a display link at 1 Hz is
    /// not enough if every callback still changes the camera. These intervals retain a gentle,
    /// visible opt-in rotation while giving the renderer long idle windows to cool down.
    static func atlasSpinCameraIntervalSeconds(
        thermal: ProcessInfo.ThermalState,
        lowPower: Bool,
        timeZones: Bool,
        resourceMode: AtlasResourceMode
    ) -> TimeInterval {
        #if BENCH && targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "benchDisableAtlasSpin") { return .infinity }
        // Preserve the explicit 60 Hz legacy-control lane used to prove that the sustained-energy
        // benchmark catches the old behavior. Release archives cannot enter this branch.
        let calibration = UserDefaults.standard.integer(forKey: "benchAtlasSpinFPS")
        if calibration > 0 { return 1.0 / Double(min(calibration, 120)) }
        #endif
        let presentationInterval: TimeInterval = timeZones ? 6 : 4
        let pressureInterval: TimeInterval
        switch resourceMode {
        case .normal: pressureInterval = 4
        case .reduced: pressureInterval = 6
        case .critical: pressureInterval = 8
        }
        let energyInterval: TimeInterval
        switch thermal {
        case .serious, .critical: energyInterval = .infinity
        case .fair: energyInterval = 8
        case .nominal: energyInterval = lowPower ? 8 : 4
        @unknown default: energyInterval = lowPower ? 8 : 6
        }
        return max(presentationInterval, pressureInterval, energyInterval)
    }
    #endif

    /// SceneKit globe cards move slowly enough to remain smooth below the display refresh rate.
    static func sceneFramesPerSecond(
        thermal: ProcessInfo.ThermalState,
        lowPower: Bool
    ) -> Int {
        switch thermal {
        case .critical: 10
        case .serious: 15
        case .fair: 20
        case .nominal: lowPower ? 20 : 30
        @unknown default: lowPower ? 20 : 30
        }
    }

    /// The monitor observes frames; it must not create a high-refresh workload of its own.
    static func diagnosticFramesPerSecond(
        thermal: ProcessInfo.ThermalState,
        lowPower: Bool
    ) -> Int {
        switch thermal {
        case .critical: 5
        case .serious: 10
        case .fair: 15
        case .nominal: lowPower ? 15 : 30
        @unknown default: lowPower ? 15 : 30
        }
    }
}
