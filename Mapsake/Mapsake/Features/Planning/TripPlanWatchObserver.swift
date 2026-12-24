#if !targetEnvironment(macCatalyst) && !os(tvOS) && !APPCLIP
import SwiftUI
import SwiftData

/// Refresh only the bounded watch projection when private plans arrive or change.
struct TripPlanWatchObserver: View {
    @Environment(MarkController.self) private var marks
    @Environment(AppState.self) private var appState
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key.starts(with: "personal.tripPlan.") })
    private var records: [SyncedConfigurationRecord]
    var body: some View {
        let signature = records.map { "\($0.id)|\($0.updatedAt.timeIntervalSinceReferenceDate)" }.sorted().joined(separator: ";")
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .task(id: signature) {
                let summaries = TripPlanStore.companionSummaries(TripPlanStore.plans(records))
                guard summaries != WatchSync.tripPlans else { return }
                WatchSync.tripPlans = summaries
                WatchSync.shared.update(marks: marks, appState: appState,
                    achievements: Achievements.forUser(marks, appState))
            }
    }
}
#endif
