//
//  PhotoCameraBackfillView.swift
//  Mapsake
//

import SwiftUI

struct PhotoCameraBackfillButton: View {
    let unknownCount: Int
    var onFinished: () -> Void = {}

    @State private var confirm = false
    @State private var presented = false

    var body: some View {
        if unknownCount > 0 {
            Button { confirm = true } label: {
                Label("Find camera details", systemImage: "icloud.and.arrow.down")
            }
            .alert("Find camera details?", isPresented: $confirm) {
                Button("Continue") { presented = true }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Mapsake will check \(unknownCount) photos with unknown cameras. iCloud may download original files, which can take time and use network data.")
            }
            .sheet(isPresented: $presented, onDismiss: onFinished) {
                NavigationStack { PhotoCameraBackfillView() }
            }
        }
    }
}

private struct PhotoCameraBackfillView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var progress = PhotoCameraBackfillResult()
    @State private var finished = false

    private var completed: Int { progress.attempted + progress.inaccessible }

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: finished ? "checkmark.circle.fill" : "camera.metering.center.weighted")
                .font(.system(size: 54, weight: .semibold))
                .foregroundStyle(finished ? .green : .orange)

            VStack(spacing: 8) {
                Text(finished
                     ? String(localized: "Camera details updated")
                     : String(localized: "Finding camera details"))
                    .font(.title2.bold())
                Text(statusText)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            ProgressView(value: Double(completed), total: Double(max(progress.requested, 1)))
                .tint(.orange)
                .padding(.horizontal, 28)

            if finished {
                VStack(spacing: 5) {
                    resultRow("Updated", progress.resolved)
                    resultRow("Still unknown", progress.unresolved)
                    resultRow("Unavailable", progress.inaccessible)
                }
                .font(.callout)
            }
            Spacer()
        }
        .padding()
        .navigationTitle("Camera details")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(!finished)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(finished ? String(localized: "Done") : String(localized: "Cancel")) {
                    dismiss()
                }
            }
        }
        .task {
            let final = await PhotoCameraMetadataBackfill.run { update in
                progress = update
            }
            progress = final
            finished = true
        }
    }

    private var statusText: String {
        if finished {
            return progress.cancelled
                ? String(localized: "The update was cancelled. You can resume it later.")
                : String(localized: "Mapsake saved every camera model it could read.")
        }
        return String(localized: "Checked \(completed) of \(progress.requested) photos")
    }

    private func resultRow(_ label: LocalizedStringKey, _ value: Int) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value.formatted()).foregroundStyle(.secondary)
        }
        .frame(maxWidth: 280)
    }
}
