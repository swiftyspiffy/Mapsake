//
//  MapsakeTVApp.swift
//  MapsakeTV
//
//  The tvOS entry point: a read-only viewer for the same atlas. It opens the SAME
//  CloudKit-backed SwiftData store as the iPhone/iPad/Mac apps (container
//  iCloud.org.example.Mapsake), so the marks you record on your phone appear
//  on the big screen with no extra sync code. The TV never imports or edits, it only shows.
//

import SwiftUI
import SwiftData
import OSLog

@main
struct MapsakeTVApp: App {
    let container: ModelContainer
    @State private var appState = AppState()
    @State private var marks = MarkController()

    init() {
        CloudSyncEventRecorder.shared.start()
        container = Self.makeContainer()
        // Decode the country GeoJSON off-main from the start; the TV bootstrap then consumes the
        // pre-decoded map instead of blocking Apple TV's slower main thread on a 6.5MB parse.
        Task.detached(priority: .userInitiated) { CountryGeometryStore.prewarm() }
    }

    /// Same schema + CloudKit private DB as the phone, so the store syncs across devices.
    /// Falls back to local-only then in-memory so the TV app always launches.
    private static func makeContainer() -> ModelContainer {
        let schema = Schema([Profile.self, PlaceMark.self, PhotoImportBatch.self, Friend.self,
                             PassportStamp.self, PassportBook.self,
                             SyncedConfigurationRecord.self, MaplightChunk.self, MovementChunk.self, MovementChange.self])
        let cloud = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false,
                                       cloudKitDatabase: .private("iCloud.org.example.Mapsake"))
        if let c = try? ModelContainer(for: schema, configurations: cloud) {
            DataSyncStatus.shared.setModelStoreMode(.cloud)
            Log.data.info("tvOS model container ready (CloudKit private DB)")
            return c
        }
        Log.data.error("tvOS CloudKit container unavailable; trying local-only")
        if let c = try? ModelContainer(for: schema, configurations:
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: false, cloudKitDatabase: .none)) {
            DataSyncStatus.shared.setModelStoreMode(.local)
            Log.data.info("tvOS model container ready (local-only)")
            return c
        }
        Log.data.error("tvOS on-disk container failed; using in-memory")
        DataSyncStatus.shared.setModelStoreMode(.memory)
        return try! ModelContainer(for: schema, configurations:
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    var body: some Scene {
        WindowGroup {
            TVRootView()
                .environment(appState)
                .environment(marks)
        }
        .modelContainer(container)
    }
}
