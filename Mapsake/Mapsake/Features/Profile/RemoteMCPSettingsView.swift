//
//  RemoteMCPSettingsView.swift
//  Mapsake
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct RemoteMCPSettingsView: View {
    @State private var service = RemoteMCPService.shared
    @State private var includeNotes = RemoteMCPSettings.includeNotes
    @State private var includePhotoMetadata = RemoteMCPSettings.includePhotoMetadata
    @State private var includeStamps = RemoteMCPSettings.includeStamps
    @State private var allowWrite = RemoteMCPSettings.allowWrite
    @State private var allowImport = RemoteMCPSettings.allowImport
    @State private var allowExport = RemoteMCPSettings.allowExport
    @State private var copied = false
    @State private var confirmDisconnect = false
    @State private var confirmEnable = false

    private let endpoint = "https://mcp.mapsake.app/mcp"

    var body: some View {
        if HostedServices.enabled {
            content
        } else {
            ContentUnavailableView("Unavailable in this build", systemImage: "network.slash")
        }
    }

    private var content: some View {
        List {
            Section {
                Toggle(isOn: Binding(
                    get: { service.isEnabled },
                    set: { enabled in
                        if enabled {
                            confirmEnable = true
                        } else {
                            Task { await service.setEnabled(false) }
                        }
                    }
                )) {
                    Label("Remote AI Access", systemImage: "bubble.left.and.bubble.right.fill")
                }
                .disabled(service.isWorking)
                .accessibilityIdentifier("remoteMCP.enabled")
            } header: {
                Text("ChatGPT and Claude")
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Connect an AI assistant to your Mapsake data through the Model Context Protocol. Mapsake stays authoritative, and the relay stores only encrypted data in your iCloud public database.")
                    Text("Google-derived data and records with unverified sources are excluded from AI responses and exports. Totals cover only eligible records. Home details are not included.")
                        .accessibilityIdentifier("remoteMCP.sourcePolicy")
                    Text("Places added before 26 October 2026 count as verified unless this library has imported photos from Google Drive.")
                        .accessibilityIdentifier("remoteMCP.preTrackingPolicy")
                }
            }

            if service.isEnabled {
                Section {
                    LabeledContent("MCP server") {
                        Text(verbatim: endpoint)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .multilineTextAlignment(.trailing)
                    }

                    Button {
                        Task { await service.createPairingCode() }
                    } label: {
                        Label("Create one-time pairing code", systemImage: "link.badge.plus")
                    }
                    .disabled(service.isWorking)

                    if let pairingCode = service.pairingCode {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Pairing code")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            HStack {
                                Text(verbatim: pairingCode)
                                    .font(.title3.monospaced().bold())
                                    .textSelection(.enabled)
                                Spacer()
                                Button {
                                    copy(pairingCode)
                                } label: {
                                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                                        .font(.callout.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                            }
                            if let expires = service.pairingExpiresAt {
                                Text("Expires \(expires, style: .relative). This code can be used once.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .contain)
                    }
                } header: {
                    Text("Connect")
                } footer: {
                    Text("Add the MCP server URL in ChatGPT or Claude. When your assistant opens Mapsake's sign-in page, enter the one-time code shown here. Your Mapsake password and iCloud credentials are never shared.")
                }

                Section {
                    Toggle("Include notes", isOn: policyBinding($includeNotes) {
                        RemoteMCPSettings.includeNotes = $0
                    })
                    Toggle("Include photo counts and dates", isOn: policyBinding($includePhotoMetadata) {
                        RemoteMCPSettings.includePhotoMetadata = $0
                    })
                    Toggle("Include passport stamps", isOn: policyBinding($includeStamps) {
                        RemoteMCPSettings.includeStamps = $0
                    })
                } header: {
                    Text("Data available to assistants")
                } footer: {
                    Text("Passport chip scans, passport images, and original photos are never included. Turn off any optional category you do not want in the encrypted read model.")
                }

                Section {
                    Toggle("Allow marking and editing places", isOn: policyBinding($allowWrite) {
                        RemoteMCPSettings.allowWrite = $0
                    })
                    Toggle("Allow attachment imports", isOn: policyBinding($allowImport) {
                        RemoteMCPSettings.allowImport = $0
                    })
                    Toggle("Allow data exports", isOn: policyBinding($allowExport) {
                        RemoteMCPSettings.allowExport = $0
                    })
                } header: {
                    Text("Actions")
                } footer: {
                    Text("Changes require an explicit confirmation. Imports are parsed by Mapsake and return a preview before anything is saved. Export PIN protection continues to apply.")
                }

                Section {
                    if let date = service.lastSnapshotDate {
                        LabeledContent("Encrypted data refreshed") {
                            Text(date, style: .relative)
                        }
                    } else {
                        LabeledContent("Encrypted data") {
                            Text("Preparing")
                                .foregroundStyle(.secondary)
                        }
                    }

                    Button {
                        Task { await service.refreshNow() }
                    } label: {
                        Label("Refresh and check for requests", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(service.isWorking)

                    Button(role: .destructive) {
                        confirmDisconnect = true
                    } label: {
                        Label("Disconnect all assistants", systemImage: "link.badge.minus")
                    }
                    .disabled(service.isWorking)
                } header: {
                    Text("Connection")
                } footer: {
                    Text("Mapsake processes queued requests when iOS gives it background time, after a silent iCloud notification, or the next time you open the app. Disconnecting rotates the encryption key and immediately invalidates existing access tokens.")
                }

                if let error = service.lastError {
                    Section("Needs attention") {
                        Label {
                            Text(verbatim: error)
                                .textSelection(.enabled)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }

            Section("Privacy and durability") {
                Label("Your private Mapsake database remains the source of truth.", systemImage: "checkmark.shield.fill")
                Label("Relay snapshots and requests use end-to-end encryption.", systemImage: "lock.doc.fill")
                Label("Failed or partial imports never change your saved places.", systemImage: "externaldrive.badge.checkmark")
                Label("Remote removals require the exact place and a fresh confirmation.", systemImage: "hand.raised.fill")
                Link(destination: URL(string: "https://mapsake.app/privacy")!) {
                    Label("Privacy Policy", systemImage: "hand.raised.square.fill")
                }
            }
        }
        .navigationTitle("Remote AI Access")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if service.isWorking {
                ProgressView()
                    .padding(18)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .accessibilityLabel("Working")
            }
        }
        .alert("Disconnect all assistants?", isPresented: $confirmDisconnect) {
            Button("Cancel", role: .cancel) {}
            Button("Disconnect", role: .destructive) {
                Task { await service.disconnectAll() }
            }
        } message: {
            Text("Every existing ChatGPT, Claude, and MCP connection will stop working. You can create a new connection later.")
        }
        .alert("Share selected data with an AI assistant?", isPresented: $confirmEnable) {
            Button("Cancel", role: .cancel) {}
            Button("Allow and Enable") {
                Task { await service.setEnabled(true) }
            }
        } message: {
            Text("Mapsake will store an encrypted copy of your selected travel data in your iCloud public database. After you pair ChatGPT, Claude, or another MCP client, Mapsake's server decrypts selected data only to answer authenticated requests and sends the answer to that third-party AI provider. That provider's privacy terms apply. You can disconnect access at any time.")
        }
    }

    private func policyBinding(
        _ value: Binding<Bool>, save: @escaping (Bool) -> Void
    ) -> Binding<Bool> {
        Binding(
            get: { value.wrappedValue },
            set: { newValue in
                value.wrappedValue = newValue
                save(newValue)
                Task { await service.refreshAuthorizationAndSnapshot() }
            })
    }

    private func copy(_ value: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = value
        #endif
        copied = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}
