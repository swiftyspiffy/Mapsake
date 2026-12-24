import SwiftUI

struct MovementPauseControls: View {
    @State private var recorder = MovementRecorder.shared
    var body: some View {
        if recorder.enabled {
            VStack(alignment: .leading, spacing: 8) {
                if let deadline = recorder.pauseUntil {
                    Text("Paused until \(deadline.formatted(date: .abbreviated, time: .shortened))")
                    Button("Resume now") { recorder.resumeNow() }.accessibilityIdentifier("movement.pause.resume")
                }
                Menu {
                    Button("Pause for one hour") { recorder.pause(until: .now.addingTimeInterval(3600)) }
                    Button("Pause until tomorrow at 9 a.m.") {
                        if let date = MovementPauseSchedule.tomorrowMorning() { recorder.pause(until: date) }
                    }
                } label: { Label("Pause on this device", systemImage: "pause.circle") }
                .accessibilityIdentifier("movement.pause.menu")
                Text("Resumes when this device can run Mapsake with location access. Other devices keep their own recording settings. Turn off recording to cancel resuming.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
