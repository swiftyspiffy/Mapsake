//
//  ImmichSettingsView.swift
//  Mapsake
//
//  Connect a self-hosted Immich server (URL + API key), test it, and import.
//  The URL lives in UserDefaults; the API key is stored in the Keychain.
//

import SwiftUI
import OSLog

struct ImmichSettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(ImportCoordinator.self) private var importer
    @State private var url = ImmichConfig.urlString
    @State private var apiKey = ImmichConfig.apiKey
    @State private var hasSavedServer = !ImmichConfig.urlString.isEmpty
    @State private var testing = false
    @State private var result: String?
    @State private var ok = false
    @State private var configured = ImmichConfig.isConfigured

    var body: some View {
        List {
            Section {
                TextField("https://immich.example.com", text: $url)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("API key", text: $apiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Server")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Use HTTPS whenever possible. HTTP sends your API key and photo data unencrypted. Use it only on a trusted local network.")
                    Text("Create an API key in Immich → Account Settings → API Keys. Mapsake stores the key in Keychain and uses it to read photo locations, dates, and thumbnails.")
                }
            }
            .disabled(testing)

            Section {
                Button(action: test) {
                    HStack {
                        Text("Test & save connection")
                        if testing { Spacer(); ProgressView() }
                    }
                }
                .disabled(testing)
                if let result {
                    Label(result, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(ok ? Color.green : Color.orange)
                }
            } footer: {
                if configured {
                    Label("Connection saved on this device.", systemImage: "checkmark.seal.fill")
                        .font(.footnote).foregroundStyle(.green)
                }
            }

            if hasSavedServer {
                Section {
                    if configured {
                        Button { importer.start(.immich) } label: {
                            Label("Import from Immich", systemImage: "square.and.arrow.down")
                        }
                    }
                    Button(role: .destructive) { forget() } label: {
                        Label("Forget this server", systemImage: "trash")
                    }
                }
                .disabled(testing)
            }
        }
        .navigationTitle("Immich")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func test() {
        guard let client = ImmichClient(urlString: url, apiKey: apiKey) else {
            result = ImmichError.badConfig.localizedDescription
            ok = false
            return
        }
        testing = true
        result = nil
        Task {
            do {
                let markers = try await client.mapMarkers()
                ok = ImmichConfig.save(client)
                configured = ImmichConfig.isConfigured
                hasSavedServer = !ImmichConfig.urlString.isEmpty
                result = ok
                    ? String(localized: "Connected and saved. \(markers.count) located assets.")
                    : String(localized: "Connected, but couldn't save the credentials on this device.")
            } catch {
                result = (error as? LocalizedError)?.errorDescription
                    ?? String(localized: "Couldn't read the response from Immich.")
                ok = false
                Log.immich.error("Immich connection test failed")
            }
            testing = false
        }
    }

    private func forget() {
        ImmichConfig.urlString = ""
        ImmichConfig.apiKey = ""
        url = ""; apiKey = ""; configured = false; hasSavedServer = false; result = nil
        Log.immich.info("Immich server forgotten")
    }
}
