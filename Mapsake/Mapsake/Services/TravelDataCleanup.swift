//
//  TravelDataCleanup.swift
//  Mapsake
//
//  The single local-artifact cleanup used by Delete all data and factory reset. External source
//  libraries are never touched; only Mapsake's derived indexes, source watermarks, and preferences
//  that could immediately recreate deleted travel data are removed.
//

import Foundation
import OSLog

@MainActor
enum TravelDataCleanup {
    static func clearLocalArtifacts() {
        do { try PersonalDraftStore.shared.reset() }
        catch { Log.data.error("Private drafts could not be cleared: \(error.localizedDescription, privacy: .public)") }
        TravelChangeHistoryStore.shared.reset()
        ImportOutcomeStore.shared.reset()
        ScannedAssetsStore.reset()
        PhotoLibraryScopeStore.reset()
        PhotoMetadataStore.reset()
        PhotoAccessSnapshotStore.reset()
        PhotoSearchIndexStore.reset()
        PhotoMetadataStore.resetExclusions()
        PhotoExclusionAcknowledgementStore.reset()
        PhotoLibraryUserStore.shared.reset()
        PhotoDerivedPlaceStore.reset()
        GeoCellCache.reset()
        ConstellationIndex.reset()
        ConstellationThreadStore.reset()
        SavedTripStore.shared.reset()
        ImportedSourceSnapshotStore.reset()
        TestImportStore.reset()
        RecordSettings.reset()
        SyncSettings.reset()
        UserDefaults.standard.removeObject(forKey: CalendarNextOptions.defaultsKey)
        StampEditSettings.defaultAction = nil
        RecentDestinationStore.shared.clear()
        FriendCheckReceipt.reset()
        FriendRoster.reset()
        FriendRemovalRegistry.reset()
        AchievementUnlocks.reset()
        AchievementSeen.reset()
        TravelGameScoreStore.reset()
        MaplightSnapshotStore.reset()
        MaplightCoverageEngine.releaseMemoryCache()
        UserDefaults.standard.removeObject(forKey: "constellation.seen")
        UserDefaults.standard.removeObject(forKey: "friends.handledRequests")
        ShareInbox.reset()
        TemporaryFileStore.reset()
        Log.data.info("Cleared local travel indexes, source snapshots, and derived preferences")
    }
}
