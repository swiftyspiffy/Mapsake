import SwiftUI

struct WatchMovementView: View {
    @State private var recorder = MovementRecorder.shared
    @State private var showSetup = false
    @State private var automaticVisits = true
    @Environment(WatchConnectivityManager.self) private var connectivity
    @AppStorage(MovementFeature.defaultsKey) private var movementEnabled = MovementFeature.defaultEnabled
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "figure.walk").font(.largeTitle).foregroundStyle(.orange)
                Text(recorder.status).font(.headline)
                if let date = recorder.lastObservation { Text(date, style: .relative).font(.caption) }
                Button(recorder.enabled ? String(localized: "Turn off recording") : String(localized: "Enable recording")) {
                    if recorder.enabled { recorder.setEnabled(false) } else { showSetup = true }
                }.accessibilityIdentifier("movement.enable")
                if recorder.enabled {
                    if let deadline = recorder.pauseUntil {
                        Text("Paused until \(deadline.formatted(date: .abbreviated, time: .shortened))").font(.caption)
                        Button("Resume now") { recorder.resumeNow() }
                    }
                    NavigationLink {
                        VStack(spacing: 12) {
                        Button("Pause for one hour") { recorder.pause(until: .now.addingTimeInterval(3600)) }
                        Button("Pause until tomorrow at 9 a.m.") {
                            if let deadline = MovementPauseSchedule.tomorrowMorning() { recorder.pause(until: deadline) }
                        }
                        }.padding().navigationTitle("Pause on this device")
                    } label: { Label("Pause on this device", systemImage: "pause.circle") }
                    Text("Resumes when this device can run Mapsake with location access. Other devices keep their own recording settings. Turn off recording to cancel resuming.").font(.caption)
                }
                if recorder.pendingBatches > 0 {
                    LabeledContent("Awaiting phone sync", value: recorder.pendingBatches.formatted())
                }
                Text("Watch records independently. Keep Mapsake installed on your paired iPhone to save and explore history.").font(.caption)
                Text("If recording is interrupted, reopen Movement to resume. Background recording uses battery.").font(.caption)
            }.padding()
        }.navigationTitle("Movement")
            .onChange(of: movementEnabled) { _, enabled in if !enabled { showSetup = false; dismiss() } }
            .sheet(isPresented: $showSetup) {
                ScrollView {
                    VStack(spacing: 12) {
                        Text("Movement records routes and stops in the background. History transfers privately to your iPhone and follows its iCloud sync.")
                        Text("Choose location access when asked. Recording uses battery and storage. You can pause at any time.")
                        Text("Automatic visits adds meaningful stops and return visits to Atlas. Those place records follow your existing sharing settings. You can turn this off below.")
                        Toggle("Add meaningful stops to Atlas", isOn: $automaticVisits)
                        Button("Enable recording") { connectivity.setMovementVisitConsent(automaticVisits); recorder.setEnabled(true); showSetup = false }
                        Button("Cancel") { showSetup = false }
                    }.padding()
                }
                .onAppear {
                    if let data = UserDefaults.standard.data(forKey: "movement.preferences"), let prefs = try? JSONDecoder().decode(MovementPreferences.self, from: data) { automaticVisits = prefs.automaticVisits }
                }
            }
    }
}
