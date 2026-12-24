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
                Text("Create an API key in Immich → Account Settings → API Keys. Your URL and key stay on this device (the key is kept in the Keychain). Nothing about your travels is sent to Immich. We only read your photos' locations.")
            }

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

            if configured {
                Section {
                    Button { importer.start(.immich) } label: {
                        Label("Import from Immich", systemImage: "square.and.arrow.down")
                    }
                    Button(role: .destructive) { forget() } label: {
                        Label("Forget this server", systemImage: "trash")
                    }
                }
            }
        }
        .navigationTitle("Immich")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func test() {
        // Save first (so it persists even before a successful test), then verify.
        ImmichConfig.urlString = url
        ImmichConfig.apiKey = apiKey
        guard let client = ImmichConfig.client() else {
            result = "Enter a valid server URL and API key."; ok = false
            Log.immich.error("Test aborted: invalid URL/key after save")
            return
        }
        testing = true
        result = nil
        Log.immich.info("Testing Immich connection to \(url, privacy: .public)")
        Task {
            do {
                let markers = try await client.mapMarkers()
                // Confirm the values actually round-tripped through storage.
                configured = ImmichConfig.isConfigured
                ok = configured
                result = configured
                    ? "Connected and saved. \(markers.count) located assets."
                    : "Connected, but couldn't save the credentials on this device."
                Log.immich.info("Immich connected: \(markers.count) markers, saved=\(self.configured)")
            } catch {
                result = (error as? LocalizedError)?.errorDescription
                    ?? String(localized: "Couldn't read the response from Immich.")
                ok = false
                Log.immich.error("Immich test failed: \(self.result ?? "", privacy: .public)")
            }
            testing = false
        }
    }

    private func forget() {
        ImmichConfig.urlString = ""
        ImmichConfig.apiKey = ""
        url = ""; apiKey = ""; configured = false; result = nil
        Log.immich.info("Immich server forgotten")
    }
}
