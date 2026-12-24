//
//  TVRootView.swift
//  MapsakeTV
//
//  Focus-driven navigation over the shared, read-only travel library.
//

import SwiftUI
import SwiftData
import OSLog
import CloudKit
import CoreData

struct TVRootView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context
    @Query private var chunks: [MaplightChunk]
    @Query private var placeRecords: [PlaceMark]
    @Query private var profiles: [Profile]
    @Query private var configurationRecords: [SyncedConfigurationRecord]
    @State private var syncStatus = DataSyncStatus.shared
    @State private var library = TVReadModel()
    @State private var media = TVPhotoLibrary()
    @State private var constellations = TVConstellationModel()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("tv.selectedTab") private var selection = "home"

    @AppStorage("tv.theme") private var tvTheme = "synced"
    private var colorScheme: ColorScheme? {
        switch tvTheme {
        case "light": .light
        case "dark": .dark
        case "system": nil
        default: appState.themeMode.colorScheme
        }
    }
    private var configurationSignature: [String] {
        configurationRecords.map { "\($0.id)|\($0.updatedAt.timeIntervalSince1970)|\($0.isDeleted)" }.sorted()
    }

    private var origins: [MaplightOrigin] {
        guard let id = marks.profile?.id else { return [] }
        return MaplightOriginMerge.union(chunks.filter {
            $0.profileID == id && $0.generationID == appState.maplightGenerationID
        }.flatMap(\.origins))
    }
    private var evidenceSignature: String {
        let sources = origins.map { "\($0.geohash):\($0.sourceMask):\($0.earliestDay ?? -1)" }.sorted().joined(separator: ",")
        return "\(marks.revision)|\(media.revision)|\(appState.countSignature)|\(appState.maplightRadius)|\(appState.maplightGenerationID)|\(sources)"
    }

    private var navigation: some View {
        TabView(selection: $selection) {
            Tab("Home", systemImage: "house.fill", value: "home") {
                NavigationStack { TVHomeView() }.modifier(TVContentStyle())
            }
            Tab("Atlas", systemImage: "globe.americas.fill", value: "atlas") { NavigationStack { TVAtlasView() }.modifier(TVContentStyle()) }
            if appState.movementEnabled {
                Tab("Movement", systemImage: "figure.walk", value: "movement") { NavigationStack { TVMovementView() }.modifier(TVContentStyle()) }
            }
            Tab("Passport", systemImage: "book.pages.fill", value: "passport") { NavigationStack { TVPassportView() }.modifier(TVContentStyle()) }
            Tab("Journeys", systemImage: "point.topleft.down.to.point.bottomright.curvepath", value: "journeys") {
                NavigationStack { TVJourneysView() }.modifier(TVContentStyle())
            }
            Tab("Explore", systemImage: "sparkles", value: "explore") { NavigationStack { TVExploreView() }.modifier(TVContentStyle()) }
            Tab("Friends", systemImage: "person.2.fill", value: "friends") { TVFriendsView().modifier(TVContentStyle()) }
            Tab("Ambient", systemImage: "sparkles.tv", value: "ambient") { TVAmbientView().modifier(TVContentStyle()) }
            Tab(
                "Profile",
                systemImage: syncStatus.needsAttention
                    ? "person.crop.circle.badge.exclamationmark"
                    : "person.crop.circle", value: "profile"
            ) { NavigationStack { TVProfileView() }.modifier(TVContentStyle()) }
        }
    }

    var body: some View {
        navigation
        .environment(library).environment(media).environment(constellations)
        .preferredColorScheme(colorScheme)
        .tabViewStyle(.sidebarAdaptable)
        .pickerStyle(.menu)
        .background(Theme.background)
        .task {
            if !appState.movementEnabled && selection == "movement" { selection = "home" }
            bootstrap()
            TVConfigurationSync.apply(configurationRecords, to: appState)
            await syncStatus.refreshIfStale(force: true)
            await media.refreshIfAuthorized()
        }
        .task(id: evidenceSignature) {
            await library.refreshAchievements(marks: marks, appState: appState, photos: media.records, origins: origins)
        }
        .onChange(of: configurationSignature) {
            TVConfigurationSync.apply(configurationRecords, to: appState)
            library.refresh(marks: marks.marks, records: configurationRecords)
            media.apply(configurationRecords)
        }
        .onChange(of: media.revision) { constellations.clear() }
        .onChange(of: appState.movementEnabled) { _, enabled in
            if !enabled && selection == "movement" { selection = "home" }
        }
        .onChange(of: marks.revision) { library.refresh(marks: marks.marks, records: configurationRecords) }
        .onChange(of: placeRecords.map { "\($0.id)|\($0.updatedAt.timeIntervalSince1970)" }.sorted()) { bootstrap() }
        .onChange(of: profiles.map { "\($0.id)|\($0.isActive)" }) { bootstrap() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                bootstrap()
                Task { await syncStatus.refreshIfStale(force: true); await media.refreshIfAuthorized() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSPersistentCloudKitContainer.eventChangedNotification)) { note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                as? NSPersistentCloudKitContainer.Event, event.endDate != nil else { return }
            bootstrap()
        }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
            media.clear()
            Task { await syncStatus.refreshIfStale(force: true) }
        }
    }

    /// Point the mark controller at the synced store. The TV never creates a profile
    /// (it is read-only); it reflects whatever iCloud has synced from the user's devices.
    private func bootstrap() {
        marks.configure(context: context, profile: profiles.first(where: \.isActive) ?? profiles.first)
        library.refresh(marks: marks.marks, records: configurationRecords)
        media.apply(configurationRecords)
        CountryGeometryStore.shared.loadIfNeeded()
        if marks.marks.isEmpty {
            // Almost always means the TV hasn't synced from iCloud yet (different/no account, or
            // CloudKit lag). TVAtlasView shows an on-screen hint; this records it for diagnostics.
            Log.app.info("tvOS bootstrap: 0 marks loaded (check same iCloud account; CloudKit sync can lag)")
        } else {
            Log.app.info("tvOS bootstrap complete: \(marks.marks.count) marks loaded")
        }
    }
}
