//
//  BuildMapView.swift
//  Mapsake
//
//  The friendly first-run "Build visited travel map" screen, opened from onboarding. It
//  walks a brand-new (likely non-technical) user through the ways to populate their map:
//  this device's photos, an Immich media server, or an export from another travel app.
//  Reuses the shared import flows (ImportView / ImportHelpView / HelpApp / FileTarget).
//

import SwiftUI
import UniformTypeIdentifiers
import OSLog

struct BuildMapView: View {
    var initialSource: String? = nil
    /// Called when the user is done here, to finish onboarding.
    var onFinish: () -> Void

    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(ImportCoordinator.self) private var importer

    @State private var sheet: BuildSheet?
    @State private var fileTarget: FileTarget?
    @State private var showFileImporter = false
    @State private var pendingPick: FileTarget?
    @State private var pendingDriveFiles: [String]?
    @State private var nomadPrompt = false
    @State private var skratchPrompt = false
    @State private var skratchLink = ""
    @State private var handledInitialSource = false
    @AppStorage("nomad.username") private var nomadUser = ""

    private enum BuildSheet: Identifiable {
        case help(HelpApp)
        case immich
        case googleDrive
        case yandexDisk
        var id: String {
            switch self {
            case .help(let a): "help:\(a.rawValue)"
            case .immich: "immich"
            case .googleDrive: "googleDrive"
            case .yandexDisk: "yandexDisk"
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Choose how to start. You can add more sources from Record on the Atlas at any time.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }

                Section {
                    Button { presentImport(.photos) } label: {
                        sourceRow("logo_photos", "Use my device photos",
                                  "We read only the date and place tags on your photos to map where you've been.")
                    }
                } header: {
                    Text("From this device")
                } footer: {
                    Label("Your photos never leave this device. They are processed entirely here, and only the results are kept.",
                          systemImage: "lock.fill")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section {
                    Button { sheet = .immich } label: {
                        sourceRow("logo_immich", "Use my Immich media server",
                                  "Connect your own Immich server to map its located photos.")
                    }
                    if GoogleDriveConfig.isConfigured {
                        Button { sheet = .googleDrive } label: {
                            sourceRow(title: "Use my Google Drive photos",
                                      subtitle: "Choose photos and read location tags") { GoogleDriveLogo() }
                        }
                    }
                } header: {
                    Text("From a photo service")
                } footer: {
                    Text("Connect a service you already use. We read only the location and date tags from its photos, never the images themselves.")
                }

                Section {
                    appRow("Yandex Disk", logo: "logo_yandex_disk") { sheet = .yandexDisk }
                    appRow("Nomads (NomadList)", logo: "logo_nomadlist") { nomadPrompt = true }
                    appRow("Visited: Travel Tracker & Map", logo: "logo_visited") { sheet = .help(.visited) }
                    appRow("Been", systemImage: "map.fill") { sheet = .help(.been) }
                    appRow("Skratch", logo: "logo_skratch") { skratchLink = ""; skratchPrompt = true }
                    appRow("Flighty", logo: "logo_flighty") { sheet = .help(.flighty) }
                    appRow("FlightRadar24", logo: "logo_flightradar24") { sheet = .help(.flightradar24) }
                    appRow("ForeFlight", logo: "logo_foreflight") { sheet = .help(.foreflight) }
                    appRow("TripIt", logo: "logo_tripit") { sheet = .help(.tripIt) }
                    appRow("Tripsy", logo: "logo_tripsy") { sheet = .help(.tripsy) }
                    appRow("Polarsteps", logo: "logo_polarsteps") { openFile(.polarsteps) }
                    appRow("Airbnb", logo: "logo_airbnb") { sheet = .help(.airbnb) }
                } header: {
                    Text("Import from another travel app")
                } footer: {
                    Text("Already track your travels somewhere else? We'll show you how to export your data, then bring it in. Your countries, places, and dates come across.")
                }

                Section {
                    Button { onFinish() } label: {
                        Text("I'll do this later").frame(maxWidth: .infinity)
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("Build visited travel map")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { onFinish() }
                }
            }
            .sheet(item: $sheet, onDismiss: handleSheetDismiss) { which in
                switch which {
                case .help(let app):
                    ImportHelpView(appName: app.name, intro: app.intro, steps: app.steps, requestURL: app.requestURL,
                                   onChooseFile: { pendingPick = app.fileTarget; sheet = nil })
                case .immich:
                    ImmichSettingsView()
                        .environment(appState).environment(marks).environment(importer)
                case .yandexDisk:
                    YandexDiskImportView().environment(importer)
                case .googleDrive:
                    GoogleDriveImportView { ids in
                        pendingDriveFiles = ids
                        sheet = nil
                    }
                }
            }
            .fileImporter(isPresented: $showFileImporter,
                          allowedContentTypes: fileTarget?.types ?? [.data]) { handleFile($0) }
            .alert("Import from Nomads", isPresented: $nomadPrompt) {
                TextField("nomads.com username", text: $nomadUser)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Import") {
                    let u = nomadUser.trimmingCharacters(in: .whitespaces)
                    if !u.isEmpty { nomadUser = u; presentImport(.nomadList(u)) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Enter your nomads.com (NomadList) username to pull your trips. We'll remember it for next time.")
            }
            .alert("Import from Skratch", isPresented: $skratchPrompt) {
                TextField("Paste your Skratch share link", text: $skratchLink)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Import") {
                    let link = skratchLink.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !link.isEmpty { presentImport(.skratch(link)) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("On Skratch, open your Passport, tap Share, then Copy. Paste the copied link here and we'll import your countries (visited, want to visit, and lived).")
            }
            .task {
                guard !handledInitialSource, let initialSource else { return }
                handledInitialSource = true
                try? await Task.sleep(for: .milliseconds(350))
                openInitialSource(initialSource)
            }
        }
    }

    // MARK: Rows

    private func sourceRow(
        _ logo: String, _ title: LocalizedStringKey, _ subtitle: LocalizedStringKey
    ) -> some View {
        HStack(spacing: 12) {
            ServiceIcon(logo).frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(appState.accent)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// sourceRow variant drawing a vector logo (for brands we don't bundle a PNG for).
    private func sourceRow<L: View>(
        title: LocalizedStringKey, subtitle: LocalizedStringKey, @ViewBuilder logo: () -> L
    ) -> some View {
        HStack(spacing: 12) {
            logo().frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(appState.accent)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func appRow(_ name: String, logo: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ServiceIcon(logo).frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(name).foregroundStyle(appState.accent)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }.contentShape(Rectangle())
        }
    }

    private func appRow(_ name: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .foregroundStyle(.white)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.blue))
                Text(name).foregroundStyle(appState.accent)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }.contentShape(Rectangle())
        }
    }

    // MARK: Import plumbing (mirrors RecordView)

    private func openFile(_ target: FileTarget) {
        fileTarget = target
        showFileImporter = true
    }

    private func handleFile(_ result: Result<URL, Error>) {
        guard let target = fileTarget, case let .success(url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let tmp = TemporaryFileStore.makeURL(fileName: url.lastPathComponent)
        try? FileManager.default.removeItem(at: tmp)
        guard (try? FileManager.default.copyItem(at: url, to: tmp)) != nil else { return }
        fileTarget = nil
        presentImport(target.source(tmp))
    }

    private func handleSheetDismiss() {
        if let ids = pendingDriveFiles {
            pendingDriveFiles = nil
            presentImport(.googleDrive(ids))
            return
        }
        guard let target = pendingPick else { return }
        pendingPick = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            openFile(target)
        }
    }

    private func presentImport(_ source: ImportSource) {
        // Close the build screen first, then start the import: its own full-screen flow takes over,
        // and two full-screen covers can't present at the same time. The short delay lets this
        // screen finish dismissing before the import cover appears.
        Log.imports.info("BuildMap: starting import, closing build screen")
        onFinish()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            importer.start(source)
        }
    }

    private func openInitialSource(_ source: String) {
        switch source.lowercased() {
        case "photos": presentImport(.photos)
        case "immich": sheet = .immich
        case "google-drive": sheet = .googleDrive
        case "yandex-disk": sheet = .yandexDisk
        case "visited": sheet = .help(.visited)
        case "skratch": skratchLink = ""; skratchPrompt = true
        case "flighty": sheet = .help(.flighty)
        case "flightradar24": sheet = .help(.flightradar24)
        case "foreflight": sheet = .help(.foreflight)
        case "tripit": sheet = .help(.tripIt)
        case "tripsy": sheet = .help(.tripsy)
        case "polarsteps": openFile(.polarsteps)
        case "airbnb": sheet = .help(.airbnb)
        case "nomads": nomadPrompt = true
        default: Log.imports.debug("Unknown import deep link source: \(source, privacy: .public)")
        }
    }
}
