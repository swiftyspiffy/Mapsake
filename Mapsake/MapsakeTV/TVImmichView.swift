import SwiftUI

/// Uses the existing read-only photo API. Credentials stay in this Apple TV's Keychain.
struct TVImmichView: View {
    @Environment(TVPhotoLibrary.self) private var media
    @State private var server = ""
    @State private var key = ""
    @State private var failure: String?
    @State private var connected = false
    var body: some View {
        TVPage(title: "Immich") {
            Text("Connect your photo server on this Apple TV to browse its images. Travel records and server photos are never changed.")
                .font(.title3).foregroundStyle(.secondary)
            TextField("Server URL", text: $server).textContentType(.URL).autocorrectionDisabled()
            SecureField("API key", text: $key).autocorrectionDisabled()
            HStack(spacing: 30) {
                Button("Connect") {
                    guard let url = URL(string: server), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                          url.host != nil, url.user == nil, url.password == nil,
                          ImmichClient(urlString: server, apiKey: key) != nil else {
                        failure = ImmichError.badConfig.localizedDescription; return
                    }
                    guard Keychain.set(key, for: "immich.apikey") else {
                        failure = String(localized: "Couldn't save the connection securely."); return
                    }
                    ImmichConfig.urlString = server
                    connected = true; key = ""; failure = nil
                    media.clear()
                    Task { await media.refreshIfAuthorized(forceRemote: true) }
                }.disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || media.loading)
                if connected {
                    Button("Disconnect") {
                        guard Keychain.set(nil, for: "immich.apikey") else {
                            failure = String(localized: "Couldn't save the connection securely."); return
                        }
                        ImmichConfig.urlString = ""; connected = false; key = ""; server = ""
                        media.clear()
                        Task { await media.refreshIfAuthorized() }
                    }
                }
            }
            if media.loading { ProgressView("Loading photos") }
            if let failure = failure ?? media.failure { Text(verbatim: failure).foregroundStyle(.secondary) }
            if connected { NavigationLink { TVPhotosView() } label: { Label("Photos", systemImage: "photo.on.rectangle") } }
        }
        .onAppear { server = ImmichConfig.urlString; connected = ImmichConfig.isConfigured }
        .onDisappear { key = "" }
    }
}
