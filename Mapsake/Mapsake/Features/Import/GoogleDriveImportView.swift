import SwiftUI
import OSLog

#if !os(tvOS) && canImport(UIKit)
/// Google's system-browser Picker grants individual photos. Only their metadata reaches import.
struct GoogleDriveImportView: View {
    @Environment(\.dismiss) private var dismiss
    /// The parent closes its source sheet before presenting the app-level import flow.
    let onSelectPhotos: ([String]) -> Void
    @State private var connecting = false
    @State private var signedIn = GoogleAuth.shared.isSignedIn
    @State private var error: String?
    @State private var work: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Spacer()
                GoogleDriveLogo(size: 64)
                Text("Import photos from Google Drive")
                    .font(.title2.bold()).multilineTextAlignment(.center)
                Text("Choose photos in Google's secure picker. Mapsake reads their location, capture time and camera metadata without downloading the images. Previously imported photos are kept.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 28)
                Spacer()
                Button {
                    work = Task { await choosePhotos() }
                } label: {
                    HStack {
                        if connecting { ProgressView().tint(Theme.controlForeground) }
                        Text("Choose photos from Google Drive").fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(Theme.controlTint, in: Capsule()).foregroundStyle(Theme.controlForeground)
                }
                .disabled(connecting)
                .accessibilityIdentifier("drive.choosePhotos")
                .padding(.horizontal, 28)
                if signedIn {
                    Button("Sign out of Google") { GoogleAuth.shared.signOut(); signedIn = false }
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding()
            .navigationTitle("Google Drive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
            .onDisappear { work?.cancel(); GoogleAuth.shared.cancelSelection() }
            .alert("Google Drive", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") {}
            } message: { Text(error ?? "") }
        }
    }

    private func choosePhotos() async {
        connecting = true; defer { connecting = false }
        do {
            let ids = try await GoogleAuth.shared.selectPhotos()
            try Task.checkCancellation()
            signedIn = GoogleAuth.shared.isSignedIn
            guard !ids.isEmpty else { return }
            Log.feature("drive.importHandoff", "selected", count: ids.count)
            onSelectPhotos(ids)
        } catch is CancellationError { }
        catch GoogleAuth.AuthError.cancelled { }
        catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? String(localized: "Something went wrong.")
            Log.feature("drive.photoSelection", "failed")
        }
    }
}
#endif
