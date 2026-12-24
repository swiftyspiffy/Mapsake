//
//  AdvancedView.swift
//  Mapsake
//
//  Advanced / diagnostics, reached from Settings → About → Advanced. For now it's
//  a single entry point into the app's recent logs (handy when reporting a bug).
//

import SwiftUI
import SwiftData
import OSLog

struct AdvancedView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @AppStorage("hasOnboarded") private var hasOnboarded = false
    @AppStorage("review.lastRequestAt") private var reviewLastRequestAt = 0.0
    @AppStorage("review.requestCount") private var reviewRequestCount = 0
    @AppStorage("diagnostics.shakePerformanceSnapshot")
    private var shakePerformanceSnapshotEnabled = false
    @State private var showResetConfirm = false
    @State private var isResetting = false
    @State private var showResetFailure = false
    @State private var showMovementResetFailure = false
    @State private var showRouteResetFailure = false
    @State private var showPreviewConfirm = false
    @State private var rederiving = false
    @State private var rederiveResult: RederiveResult?

    var body: some View {
        @Bindable var appState = appState
        return List {
            Section {
                Toggle(isOn: $appState.movementEnabled) {
                    Label("Movement", systemImage: "figure.walk")
                }
                .accessibilityIdentifier("advanced.labs.movement")
            } header: {
                Text("Labs")
            } footer: {
                Text("Try experimental Movement features on this device. Recording requires a separate opt-in. Turning this off hides Movement and pauses recording without deleting saved history.")
            }

            Section {
                NavigationLink {
                    LocaleDebugView()
                } label: {
                    Label("Inspect a place", systemImage: "mappin.and.ellipse")
                }
            } header: {
                Text("Places")
            } footer: {
                Text("Search any place on your map and see exactly which photos put it there, then exclude it or stop counting a device. Use this to track down places that shouldn't be there.")
            }

            Section {
                Button {
                    Task { await rederivePhotoPlaces() }
                } label: {
                    HStack {
                        Label("Re-scan places from photos", systemImage: "arrow.triangle.2.circlepath")
                        if rederiving { Spacer(); ProgressView() }
                    }
                }
                .disabled(rederiving)
            } header: {
                Text("Map accuracy")
            } footer: {
                Text("Re-checks every photo's location against the latest maps and rebuilds the countries, regions, and cities they put on your map, then shows you what changed. Useful after a maps accuracy update if a region you visited isn't highlighted. Your manually added places are never changed.")
            }

            Section {
                NavigationLink {
                    LogViewer()
                } label: {
                    Label("View app logs", systemImage: "doc.text.magnifyingglass")
                }
                NavigationLink {
                    PerformanceView()
                } label: {
                    Label("Performance", systemImage: "speedometer")
                }
                NavigationLink {
                    StorageInspectorView()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Storage inspector", systemImage: "internaldrive")
                        Text("Inspect disk usage and safely remove old temporary copies.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("advanced.storageInspector")
                NavigationLink { FeedbackView(origin: .advanced) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Send feedback", systemImage: "envelope")
                        Text("Includes detailed storage metadata and original filenames, with confirmation before sending.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("advanced.feedback")
                #if os(iOS) && !targetEnvironment(macCatalyst)
                Toggle(isOn: $shakePerformanceSnapshotEnabled) {
                    Label("Shake to send performance snapshot", systemImage: "waveform.path.ecg.rectangle")
                }
                .accessibilityIdentifier("advanced.performanceShake")
                .onChange(of: shakePerformanceSnapshotEnabled) { _, enabled in
                    Log.perf.info(
                        "Shake performance snapshots \(enabled ? "enabled" : "disabled", privacy: .public)")
                }
                #endif
            } header: {
                Text("Diagnostics")
            } footer: {
                #if os(iOS) && !targetEnvironment(macCatalyst)
                Text("When enabled, shake your phone to send a private diagnostic ZIP with current CPU, memory, thermal, thread, operation, frame, MetricKit, and recent app-log data. It never includes photo bytes, saved travel records, passport data, exports, friends, or credentials.")
                #else
                Text("Recent diagnostic logs and live performance metrics from this app, useful when reporting a bug.")
                #endif
            }

            Section {
                NavigationLink {
                    ImageDatabaseView()
                } label: {
                    Label("Database stats", systemImage: "photo.stack")
                }
            } header: {
                Text("Image Database")
            } footer: {
                Text("Deep stats on the on-device photo index that powers photo import and the Record photo filters. Open this if the developer asks for details about a photo-import issue.")
            }

            #if DEBUG
            Section {
                NavigationLink {
                    ConstellationIndexInspector()
                } label: {
                    Label {
                        Text("Constellation index")
                    } icon: {
                        Image(systemName: "sparkles.rectangle.stack")
                    }
                }
            } header: {
                Text("Constellations (debug)")
            }
            #endif

            Section {
                Toggle(isOn: $appState.atlasScreenshotMode) {
                    Label("Screenshot mode", systemImage: "camera.viewfinder")
                }
                .onChange(of: appState.atlasScreenshotMode) { _, on in
                    Log.app.info("Screenshot mode \(on ? "on" : "off", privacy: .public)")
                }
            } header: {
                Text("Screenshots")
            } footer: {
                Text("Hides every Atlas control so only the heatmap key (when a heatmap is on) and the app name show, for taking clean screenshots. Open the Atlas to take your shot, then turn this off here.")
            }

            Section {
                Toggle(isOn: $appState.testImportsEnabled) {
                    Label("Test imports", systemImage: "testtube.2")
                }
                .onChange(of: appState.testImportsEnabled) { _, on in
                    Log.imports.info("Test imports \(on ? "on" : "off", privacy: .public)")
                }
            } header: {
                Text("Imports")
            } footer: {
                Text("While on, any places added by an import are automatically removed after 10 minutes, so you can try a new import source without changing your real map. Imports made while it was on are still removed even if you turn this off.")
            }

            Section {
                Button { showPreviewConfirm = true } label: {
                    Label("Preview as a new user", systemImage: "sparkles")
                }
            } header: {
                Text("New user flow")
            } footer: {
                Text("Replays the welcome, build-your-map, and feature tour exactly as a brand-new user would see them. Your places and profile are kept; only the first-run flags reset.")
            }

            Section {
                Button(role: .destructive) { showResetConfirm = true } label: {
                    HStack {
                        Label("Reset app to factory state", systemImage: "trash.fill")
                        if isResetting { Spacer(); ProgressView() }
                    }
                }
                .disabled(isResetting)
            } header: {
                Text("Danger zone")
            } footer: {
                Text("Erases every place, setting, connection, and local Mapsake file on this device, then quits the app. Data stored in iCloud is removed from your other devices too. This cannot be undone.")
            }
        }
        .navigationTitle("Advanced")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Reset app to factory state?", isPresented: $showResetConfirm) {
            Button("Erase everything", role: .destructive) { Task { await resetApp() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently erases Mapsake data on this device. Places, profile, friends, stamps, books, and Movement history are also removed from iCloud and your other devices. Device-specific data is erased here. There is no undo.")
        }
        .alert("Couldn't reset Mapsake", isPresented: $showResetFailure) {
            Button("OK") {}
        } message: {
            Text("Mapsake couldn't remove your public sharing data. Check your internet connection, then try again. Your local data has not been erased.")
        }
        .alert("Preview as a new user?", isPresented: $showPreviewConfirm) {
            Button("Preview") { previewAsNewUser() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Shows the onboarding and feature tour again. Your places and profile are kept; only the first-run flags reset.")
        }
        .alert("Movement needs attention", isPresented: $showMovementResetFailure) {
            Button("OK") {}
        } message: { Text("Try again after closing other storage-heavy apps.") }
        .alert("Couldn't reset Mapsake", isPresented: $showRouteResetFailure) {
            Button("OK") {}
        } message: { Text("Try again after closing other storage-heavy apps.") }
        .sheet(item: $rederiveResult) { RederiveResultView(result: $0) }
        .onAppear { Log.app.info("Opened Advanced") }
    }

    /// Re-derive every photo-sourced mark from the cached photo metadata using the current maps +
    /// gazetteer, snapshotting the marks before and after so we can show the user exactly what
    /// changed. Manual marks are untouched (rebuildPhotoMap only rewrites photo-sourced places).
    private func rederivePhotoPlaces() async {
        guard !rederiving else { return }
        rederiving = true
        defer { rederiving = false }
        let before = snapshotMarks()
        Log.marks.info("Manual photo re-scan started (\(before.count, privacy: .public) marks before)")
        // A manual re-scan is the user asking for a true clean rebuild: drop the persisted
        // cell cache first so changed geometry attribution is actually recomputed.
        GeoCellCache.reset()
        await marks.rebuildPhotoMap()
        let after = snapshotMarks()
        rederiveResult = RederiveResult(before: before, after: after)
        Log.marks.info("Manual photo re-scan complete (\(after.count, privacy: .public) marks after)")
    }

    /// A snapshot of the current marks keyed by their stable identity, so a before/after diff finds
    /// exactly which places appeared or disappeared.
    private func snapshotMarks() -> [String: RederiveResult.Item] {
        var d: [String: RederiveResult.Item] = [:]
        for m in marks.marks {
            d[MarkController.key(m)] = RederiveResult.Item(kindRaw: m.kindRaw, name: m.name, statusRaw: m.statusRaw)
        }
        return d
    }

    /// Wipe all data, reset every preference to its default, and quit, so the next launch
    /// is a clean first run.
    private func resetApp() async {
        guard !isResetting else { return }
        isResetting = true
        defer { isResetting = false }

        // Revoke browser and Friends snapshots before deleting the only recovery credentials that
        // can manage them. If the network operation fails, keep local data intact so the user can
        // retry instead of being left with an unreachable public copy.
        let profile = marks.profile
        let publicID = profile?.publicShareId ?? Keychain.get(PublicShareService.recoveryShareIDKey, synced: true)
        if let id = publicID, !id.isEmpty {
            let profileKey = profile?.publicManageKey.flatMap { $0.isEmpty ? nil : $0 }
            let manageKey = profileKey ?? Keychain.get(PublicShareService.recoveryManageKey, synced: true)
            guard let manageKey, !manageKey.isEmpty,
                  await PublicShareService.shared.deleteShare(id: id, manageKey: manageKey) else {
                showResetFailure = true
                return
            }
            guard await PublicShareService.shared.deletePublicSnapshot(recordName: id) else {
                showResetFailure = true
                return
            }
            PublicShareService.clearRecoveryCredentials(for: id)
            profile?.publicShareId = nil
            profile?.publicManageKey = nil
            profile?.isPublicShareOn = false
            profile?.publicShareHasPassword = false
            profile?.publicShareExpiresAt = nil
            context.saveLogging()
        }

        let friendCode = profile?.shareCode ?? FriendSharing.recoveredShareCode
        if let code = friendCode, !code.isEmpty {
            guard await FriendShareService.shared.deleteMyMap(code: code) else {
                showResetFailure = true
                return
            }
            profile?.shareCode = nil
            FriendSharing.clearRecoveryIdentity()
            context.saveLogging()
        }

        do { try await MovementCoordinator.shared.deleteHistory() }
        catch { showMovementResetFailure = true; return }
        do { try ImportedRouteStore.deleteAll(context: context) }
        catch { Log.data.error("Factory reset route cleanup failed"); showRouteResetFailure = true; return }
        UserDefaults.standard.set(false, forKey: "movement.discovered")
        UserDefaults.standard.removeObject(forKey: MovementDashboardPreferences.defaultsKey)
        Log.app.error("RESET: erasing all data and preferences, quitting")
        // SwiftData deletes persist immediately on save (and propagate to iCloud).
        try? context.delete(model: PlaceMark.self)
        try? context.delete(model: Profile.self)
        try? context.delete(model: Friend.self)
        try? context.delete(model: PhotoImportBatch.self)
        try? context.delete(model: PassportStamp.self)
        try? context.delete(model: PassportBook.self)
        try? context.delete(model: MaplightChunk.self)
        context.saveLogging()
        StampThumbnailCache.removeAll()   // forget cached stamp thumbnails
        StampEditStore.removeAll()        // and any on-device-only stamp edits
        // Write every preference back to its default. Writing is reliable; *clearing* within
        // a running launch is not (the prefs daemon serves stale values), so we set defaults
        // explicitly via the live state, which both updates memory and persists.
        hasOnboarded = false
        reviewLastRequestAt = 0
        reviewRequestCount = 0
        appState.themeMode = .system
        UserDefaults.standard.set(BelowHorizonStyle.dim.rawValue, forKey: BelowHorizonStyle.defaultsKey)
        appState.language = .systemDefault
        appState.mapLabelMode = .flags
        appState.mapDetailLabels = true
        appState.globeAutoRotate = false
            appState.showAtlasLensSelector = false
        appState.globeTheme = .satellite
        appState.globeThemeOverride = .default
        appState.atmosphereColor = Color(red: 0.35, green: 0.55, blue: 0.95)
        appState.globeGlowIntensity = 0.9
        appState.atlasFillStyle = .fill
        appState.atlasGranularity = .countries
        appState.showStateFlags = false
        appState.showPhotoPins = true
        appState.photoPinZoom = 3_500_000
        appState.wikiInfoEnabled = false
        appState.wikiInfoAsked = false
        appState.oecInfoEnabled = false
        appState.oecInfoAsked = false
        appState.weatherInfoEnabled = false
        appState.weatherInfoAsked = false
        appState.weatherAutoPromptVersion = 0
        UserDefaults.standard.removeObject(forKey: "travelGames.wikipediaTriviaEnabled")
        appState.atlasScreenshotMode = false
        shakePerformanceSnapshotEnabled = false
        appState.maplightRadius = .ten
        appState.maplightGenerationID = MaplightDefaults.initialGeneration
        appState.shareMaplightTotalsWithFriends = false
        appState.testImportsEnabled = false
        appState.cardOverrides = [:]
        SyncSettings.memoryExcludeLived = false
        DrawPreferences.reset()
        appState.resetStatesScope()
        appState.countMode = .un
        appState.transcontinentalChoices = [:]
        appState.resetColors()
        ImmichConfig.apiKey = ""
        ImmichConfig.urlString = ""
        TravelDataCleanup.clearLocalArtifacts()
        // The process exits immediately below, so persist configuration tombstones and factory
        // defaults now instead of waiting for the normal debounced scene-background flush.
        ConfigurationSyncCoordinator.shared.flush()
        FriendFeedStore.reset()      // clear the friends activity feed
        WhatsNew.reset()             // show the what's-new card again on a fresh run
        // Quit so the next launch is first-run. Short delay lets the writes flush. Apple
        // discourages exit() generally, but there's no in-app relaunch and this is a
        // deliberate, confirmed factory reset.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { exit(0) }
    }

    /// Replay the full new-user flow (onboarding + feature tour) WITHOUT deleting any data. The
    /// reactive `hasOnboarded` binding re-shows onboarding live; finishing it re-arms the tour.
    private func previewAsNewUser() {
        Log.app.info("PREVIEW: replaying the new-user flow (data kept)")
        reviewLastRequestAt = 0
        reviewRequestCount = 0
        appState.tourSeen = false
        appState.tourPending = false
        WhatsNew.reset()
        hasOnboarded = false   // last: flipping this re-presents onboarding immediately
    }
}

struct LogViewer: View {
    @State private var entries: [LogStore.Entry] = []
    @State private var loading = true
    @State private var shareItem: ShareableFile?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if entries.isEmpty, !loading {
                    Text("No recent log entries.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 40)
                }
                ForEach(entries) { e in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(e.date.formatted(.dateTime.hour().minute().second()))
                                .foregroundStyle(.secondary)
                            Text(e.level).foregroundStyle(levelColor(e.level))
                            Text(e.category).foregroundStyle(.tertiary)
                        }
                        .font(.caption2.monospaced())
                        Text(e.message)
                            .font(.caption.monospaced())
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Divider().opacity(0.12)
                }
            }
            .padding()
        }
        .background(Theme.background)
        .overlay {
            if loading {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Reading recent logs…").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.background)
            }
        }
        .navigationTitle("App logs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await reload() } } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Refresh")
                    .disabled(loading)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { share() } label: { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("Share logs")
                    .disabled(loading || entries.isEmpty)
            }
        }
        .sheet(item: $shareItem) { ActivityView(items: [$0.url]) }
        .task { await reload() }
    }

    /// Reads the unified log off the main actor: the `OSLogStore` enumeration can take many
    /// seconds (minutes on a busy device with a large log), so doing it on the main thread froze
    /// the whole UI. Now it runs detached behind a spinner and never blocks navigation.
    private func reload() async {
        loading = true
        Log.app.info("LogViewer: reading recent log entries")
        let result = await Task.detached(priority: .userInitiated) { LogStore.recent() }.value
        entries = result
        loading = false
        Log.app.info("LogViewer: showing \(result.count, privacy: .public) entries")
    }

    private func share() {
        // Build from the already-loaded entries so sharing doesn't re-run the slow log query.
        let text = entries.map {
            "[\($0.date.formatted(.dateTime.hour().minute().second()))] \($0.level) \($0.category): \($0.message)"
        }.joined(separator: "\n")
        let url = BackupService.writeTemp(Data((text.isEmpty ? "(no recent log entries)" : text).utf8), fileName: "mapsake-logs.txt")
        shareItem = ShareableFile(url: url)
    }

    private func levelColor(_ level: String) -> Color {
        switch level {
        case "ERROR", "FAULT": .red
        case "DEBUG": .secondary
        default: .orange
        }
    }
}

/// The before/after diff of a manual photo re-scan, shown in `RederiveResultView`.
struct RederiveResult: Identifiable {
    let id = UUID()
    let beforeCount: Int
    let afterCount: Int
    let added: [Item]
    let removed: [Item]
    var hasChanges: Bool { !added.isEmpty || !removed.isEmpty }

    struct Item: Identifiable {
        let id = UUID()
        let kindRaw: String
        let name: String
        let statusRaw: String
        var kind: PlaceKind { PlaceKind(rawValue: kindRaw) ?? .custom }
        var status: TravelStatus { TravelStatus(rawValue: statusRaw) ?? .visited }
    }

    init(before: [String: Item], after: [String: Item]) {
        beforeCount = before.count
        afterCount = after.count
        let addedKeys = Set(after.keys).subtracting(before.keys)
        let removedKeys = Set(before.keys).subtracting(after.keys)
        func rank(_ i: Item) -> Int {
            switch i.kind { case .country: 0; case .region: 1; case .city: 2; case .airport: 3; default: 4 }
        }
        func ordered(_ items: [Item]) -> [Item] {
            items.sorted { rank($0) != rank($1) ? rank($0) < rank($1) : $0.name < $1.name }
        }
        added = ordered(addedKeys.compactMap { after[$0] })
        removed = ordered(removedKeys.compactMap { before[$0] })
    }
}

/// Shows what a manual photo re-scan changed: a count summary plus the places added / removed.
struct RederiveResultView: View {
    let result: RederiveResult
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Places before") { Text(verbatim: "\(result.beforeCount)") }
                    LabeledContent("Places after") { Text(verbatim: "\(result.afterCount)") }
                }
                if !result.hasChanges {
                    Section {
                        Label("No changes. Your map already matches the latest maps.", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
                if !result.added.isEmpty {
                    Section("Added (\(result.added.count))") {
                        ForEach(result.added) { row($0, added: true) }
                    }
                }
                if !result.removed.isEmpty {
                    Section("Removed (\(result.removed.count))") {
                        ForEach(result.removed) { row($0, added: false) }
                    }
                }
            }
            .navigationTitle("Re-scan complete")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func row(_ item: RederiveResult.Item, added: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: added ? "plus.circle.fill" : "minus.circle.fill")
                .foregroundStyle(added ? Color.green : Color.red)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name.isEmpty ? String(localized: "Unnamed place") : item.name)
                (Text(kindLabel(item.kind)) + Text(verbatim: " · ") + Text(item.status.localizedTitle))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func kindLabel(_ kind: PlaceKind) -> LocalizedStringKey {
        switch kind {
        case .continent: "Continent"
        case .country: "Country"
        case .region: "Region"
        case .city: "City"
        case .airport: "Airport"
        case .custom: "Custom place"
        }
    }
}

#Preview {
    NavigationStack { AdvancedView() }
        .preferredColorScheme(.dark)
}
