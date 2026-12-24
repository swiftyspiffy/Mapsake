//
//  MapsakeWatchApp.swift
//  MapsakeWatch
//
//  The watch app: a glanceable summary of your travel stats plus a mini world map,
//  synced from the iPhone over WatchConnectivity.
//

import SwiftUI

@main
struct MapsakeWatchApp: App {
    @Environment(\.scenePhase) private var phase
    @State private var connectivity = WatchConnectivityManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(connectivity)
                .task {
                    if let data = UserDefaults.standard.data(forKey: "movement.preferences"), let prefs = try? JSONDecoder().decode(MovementPreferences.self, from: data) { MovementRecorder.shared.quality = prefs.quality }
                    MovementRecorder.shared.onBatch = { url in connectivity.sendMovement(url); return false }
                    MovementRecorder.shared.configure()
                    MovementRecorder.shared.foreground()
                    connectivity.sendMovementStatus()
                }
                .onChange(of: phase) { _, phase in
                    if phase == .active { MovementRecorder.shared.foreground() } else { MovementRecorder.shared.background() }
                }
        }
    }
}
