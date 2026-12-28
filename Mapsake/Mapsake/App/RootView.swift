//
//  RootView.swift
//  Mapsake
//
//  The app shell: a calm dark tab bar over the atlas. Five role-based tabs
//  (Atlas · Passport · Achievements · Friends · Profile), tinted by the active lens.
//  Record opens as a sheet from Atlas; settings live inside Profile.
//

import SwiftUI
import EventKit
import SwiftData
import StoreKit
import OSLog
import Combine
import CoreSpotlight
import CloudKit
import UniformTypeIdentifiers

enum AppTab: String, Hashable {
    case atlas, passport, achievements, friends, profile

    init(navTab: AppNavTab) {
        switch navTab {
        case .atlas: self = .atlas
        case .passport: self = .passport
        case .achievements: self = .achievements
        case .friends: self = .friends
        case .profile: self = .profile
        }
    }
}

nonisolated enum ExportPipelinePolicy {
    static func shouldRun(signature: String, lastCompletedSignature: String, isActive: Bool) -> Bool {
        isActive && signature != lastCompletedSignature
    }
}

nonisolated enum CloudImportRefreshPolicy {
    /// CloudKit can publish several transaction notifications for one logical sync. Wait for the
    /// burst to settle, then reload and rebuild disposable projections once.
    static let coalescingDelay: Duration = .milliseconds(500)
}

extension Notification.Name {
    /// Opens the app-wide place, trip, settings, and action search from a tab-owned control.
    static let openGlobalSearch = Notification.Name("mapsake.openGlobalSearch")
}

/// User-visible result of opening a Friends invite link, shown as an alert.
struct InviteResult: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// Keep the displayed alert stable when a second result arrives during a transition.
struct RootPrompts {
    enum Prompt {
        case result(InviteResult)
        case checkpoint(ImportCheckpointManifest)

        var title: String {
            switch self {
            case .result(let result): result.title
            case .checkpoint(let checkpoint):
                switch checkpoint.kind {
                case .photos: String(localized: "Continue mapping your photos?")
                case .immich: String(localized: "Continue mapping your Immich library?")
                case .yandex: String(localized: "Continue mapping your Yandex Disk folder?")
                }
            }
        }
    }

    var result: InviteResult?
    var checkpoint: ImportCheckpointManifest?
    var presented: Prompt?
    var resume: (checkpoint: ImportCheckpointManifest, startOver: Bool)?

    var isWaiting: Bool {
        presented == nil && (resume != nil || result != nil || checkpoint != nil)
    }

    mutating func presentNext() {
        guard isWaiting, resume == nil else { return }
        if let result {
            presented = .result(result)
            self.result = nil
        } else if let checkpoint {
            presented = .checkpoint(checkpoint)
            self.checkpoint = nil
        }
    }
}

/// App-wide NotificationCenter observers, bundled into one modifier so RootView's body stays within
/// the SwiftUI type-checker's complexity budget.
private struct AppNotificationObservers: ViewModifier {
    let onDeepLink: () -> Void
    let onProfileChange: () -> Void
    let onPhotoExclusion: () -> Void
    let onPhotoDerivedMarksChange: () -> Void
    let onRemoteMCPDataChange: () -> Void
    let onAchievementDiscovery: () -> Void
    let onCloudKitImport: () -> Void
    let onConfigurationChange: (Bool) -> Void
    let onConfigurationApplied: () -> Void
    let onReviewMilestone: (ReviewMilestone) -> Void
    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .deepLinkReceived)) { _ in onDeepLink() }
            .onReceive(NotificationCenter.default.publisher(for: .profileDidChange)) { _ in onProfileChange() }
            .onReceive(NotificationCenter.default.publisher(for: .photoIndexDidChange)) { _ in onPhotoExclusion() }
            .onReceive(NotificationCenter.default.publisher(for: .photoDerivedMarksDidChange)) { _ in
                onPhotoDerivedMarksChange()
            }
            .onReceive(NotificationCenter.default.publisher(for: .remoteMCPDataDidChange)) { _ in onRemoteMCPDataChange() }
            .onReceive(NotificationCenter.default.publisher(for: .achievementDiscoveryDidChange)) { _ in
                onAchievementDiscovery()
            }
            .onReceive(NotificationCenter.default.publisher(for: .cloudKitImportDidComplete)) { _ in onCloudKitImport() }
            .onReceive(NotificationCenter.default.publisher(for: .configurationSyncLocalDataDidChange)) {
                onConfigurationChange($0.userInfo?["captureImmediately"] as? Bool ?? false)
            }
            .onReceive(NotificationCenter.default.publisher(for: .configurationSyncDidApply)) { _ in onConfigurationApplied() }
            .onReceive(NotificationCenter.default.publisher(for: .photoVisibilityDidChange)) { _ in
                ConfigurationSyncCoordinator.shared.photoAccessDidChange()
            }
            .onReceive(NotificationCenter.default.publisher(for: .reviewMilestoneReached)) { notification in
                guard let raw = notification.object as? String,
                      let milestone = ReviewMilestone(rawValue: raw) else { return }
                onReviewMilestone(milestone)
            }
    }
}

/// Keep maintenance lifecycle separate from the app shell's already large generic view type.
private struct DeferredScratchCleanup: ViewModifier {
    let isActive: Bool
    @State private var completed = false

    func body(content: Content) -> some View {
        content.task(id: isActive) {
            guard isActive, !completed else { return }
            #if DEBUG || BENCH
            guard !BenchMode.suppressBackgroundWork else { return }
            #endif
            // Never compete with first paint or continue filesystem work into suspension.
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            let worker = Task.detached(priority: .background) {
                StorageScratchCleanup.cleanupObsoleteUploads()
            }
            _ = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            if !Task.isCancelled { completed = true }
        }
    }
}

private struct QualityOfLifeSheets: ViewModifier {
    @Binding var navTrip: RootView.NavTrip?
    @Binding var showGlobalSearch: Bool
    let appState: AppState
    let marks: MarkController

    func body(content: Content) -> some View {
        content
            .sheet(item: $navTrip) { trip in
                NavigationStack { TimelineView(initialTripID: trip.id) }
                    .environment(appState).environment(marks)
            }
            .sheet(isPresented: $showGlobalSearch) {
                GlobalSearchView().environment(appState).environment(marks)
            }
    }
}

struct RootView: View {
    @State private var appState = AppState()
    @State private var marks = MarkController()
    @State private var pro = ProManager()
    @State private var importer = ImportCoordinator()
    @State private var browserMapID: String?
    @State private var incomingGPX: URL?
    @State private var preparedGPXPlaces: (URL, ImportTemplate)?
    @State private var preparedBrowserMap: URL?
    @State private var dna = TravelDNAModel()
    @State private var constellations = ConstellationModel()
    @State private var appLock = AppLockController.shared
    @State private var inbox = IncomingShareInbox.shared
    @State private var savedTrips = SavedTripStore.shared
    @State private var selectedTab: AppTab = .atlas
    @AppStorage("continuity.lastTab") private var lastSelectedTabRaw = AppTab.atlas.rawValue
    @State private var restoredLastSelectedTab = false
    // TabView may build inactive tabs during launch. Keep the photo-backed achievement explorer
    // out of the view tree until it is requested, then retain it so its navigation state survives.
    @State private var hasOpenedAchievements = false
    // MapKit's first globe frame briefly monopolizes the main thread and GPU on physical devices.
    // LaunchView enables it only after every visible splash entrance animation has settled.
    @State private var atlasRenderingEnabled = false
    @State private var showLaunch = true
    @AppStorage("hasOnboarded") private var hasOnboarded = false
    @Environment(\.modelContext) private var context
    @Query private var profiles: [Profile]
    @Query private var maplightChunks: [MaplightChunk]
    @AppStorage("passport.insightSource") private var insightSourceRaw = PassportInsightSource.both.rawValue
    @AppStorage("settings.accessibility.highContrast") private var accessibilityHighContrast = false
    @AppStorage("settings.accessibility.largerControls") private var accessibilityLargerControls = false
    @AppStorage("settings.accessibility.textDensity") private var accessibilityCompactText = false
    @AppStorage("settings.accessibility.mapAnimation") private var accessibilityAnimations = true
    @AppStorage("diagnostics.shakePerformanceSnapshot")
    private var shakePerformanceSnapshotEnabled = false
    @State private var performanceSnapshots = PerformanceSnapshotCoordinator.shared
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    // App Store rating: ask only at positive milestones, with a 120-day app-level cooldown.
    // StoreKit applies its own annual display limit as a second guard.
    @Environment(\.scenePhase) private var scenePhase
    @State private var nativeSidebarVisible = false
    @Environment(\.requestReview) private var requestReview
    @AppStorage("review.lastRequestAt") private var reviewLastRequestAt = 0.0
    @AppStorage("review.requestCount") private var reviewRequestCount = 0
    @AppStorage("review.lastRequestedVersion") private var reviewLastRequestedVersion = ""
    @AppStorage("review.lastMeaningfulDay") private var reviewLastMeaningfulDay = ""
    @AppStorage("review.meaningfulDays") private var reviewMeaningfulDays = 0
    @State private var reviewRequestPending = false
    @State private var syncTask: Task<Void, Never>?
    @State private var testPurgeTask: Task<Void, Never>?   // polls to remove expired "Test imports" marks
    private let reviewMarkThreshold = 3   // countries marked before we ask
    private let reviewCooldown: TimeInterval = 120 * 24 * 60 * 60
    // Marked-country count at launch, so an EXISTING user (whose marks load at launch) isn't prompted
    // until they scratch off a NEW one — only a genuine in-session scratch-off triggers the review.
    @State private var reviewBaselineCountries = 0

    // Cancelled projections stay eligible for the next foreground pass.
    @State private var lastExportedSignature = ""
    @State private var exportTask: Task<Void, Never>?
    @State private var cloudImportRefreshTask: Task<Void, Never>?
    @State private var cloudImportPending = false

    // Newly-unlocked-but-unseen achievements: badge the tab + celebrate on first open.
    @State private var newAchievements: [Achievement] = []
    @State private var unreadFriendPlaces = 0
    @State private var showAchievementCelebration = false
    // "What's new" card, shown once after an update (set during bootstrap).
    @State private var whatsNewRelease: WhatsNewRelease?
    @State private var showConstellationsCover = false   // mapsake://constellations (notification tap)
    #if DEBUG || BENCH
    @State private var benchAtlasReady = false   // -benchUI: flips when Atlas content is rendered
    @State private var benchProbe = BenchProbe.shared
    #endif
    #if DEBUG
    @State private var debugShowConstellation = false   // -constellation launch arg (sim verification)
    #endif
    // Import bubble drag: update persistent state on every movement so the disc stays under the
    // user's finger. Keeping a separate origin prevents cumulative translation drift.
    @State private var bubbleOffset: CGSize = .zero
    @State private var bubbleDragOrigin: CGSize?
    @State private var prompts = RootPrompts()
    @State private var acceptingInvite = false

    // New-user guided tour: nil = not running, else the current step index into `tourSteps`.
    @State private var tourStep: Int?
    @State private var tourSteps: [TourStep] = []

    // Deep-link / Spotlight / App Intent navigation targets (opened as sheets from the shell).
    @State private var navPlaceMark: PlaceMark?
    @State private var navCountry: NavCountry?
    @State private var navAchievement: Achievement?
    @State private var navTrip: NavTrip?
    @State private var showGlobalSearch = false
    @State private var showMemories = false
    @AppStorage("firstMap.awaitingSave") private var awaitingFirstSave = false
    @AppStorage("firstMap.savedAt") private var firstSavedAt = 0.0
    @State private var showPassportSuggestion = false
    @State private var showReturnSuggestion = false
    @State private var showFirstMapSync = false
    @State private var showFirstMapReplay = false
    @State private var queuedReview: ReviewMilestone?
    @State private var showPhotoExplorer = false
    @State private var deepLinkImportSource: String?
    #if targetEnvironment(macCatalyst)
    @State private var showingWorkspace = false
    @State private var workspaceImport: ImportSource?
    #endif
    @State private var showPlatformFileImporter = false
    @State private var isFileDropTargeted = false
    @State private var syncStatus = DataSyncStatus.shared
    @State private var showSyncDetails = false
    @State private var syncIssueReadyForPresentation: DataSyncIssue?
    @AppStorage("syncWarning.dismissedFingerprint") private var dismissedSyncIssue = ""
    struct NavCountry: Identifiable { let id = UUID(); let iso: String; let status: TravelStatus }
    struct NavTrip: Identifiable { let id: UUID }

    private var shouldPresentOnboarding: Bool {
        #if DEBUG || BENCH
        if BenchMode.isUIBench { return false }
        #endif
        return !hasOnboarded && !showLaunch
    }

    var body: some View {
        @Bindable var appState = appState
        let content = AnyView(ZStack {
            mainTabs
            .mapsakeSensoryFeedback(.success, trigger: TravelChangeHistoryStore.shared.recentEntry?.id) { _, new in
                guard scenePhase == .active, new != nil,
                      let entry = TravelChangeHistoryStore.shared.recentEntry,
                      entry.personalization != nil || entry.stamps != nil else { return false }
                return TravelChangeHistoryStore.shared.claimFeedback(for: entry.id)
            }
            .overlay(alignment: .bottom) {
                if !showLaunch { RecentChangeUndoBanner().padding(.bottom, 80) }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let error = marks.reloadError, !showLaunch {
                    HStack {
                        Text(error).font(.caption)
                        Button("Try again") { marks.reload() }
                    }.padding(10).frame(maxWidth: .infinity).background(.regularMaterial)
                } else if selectedTab == .atlas, !showLaunch, tourStep == nil, !importer.presented,
                          !marks.marks.isEmpty, showPassportSuggestion || showReturnSuggestion {
                    firstMapSuggestion
                }
            }
            // The splash is modal in practice. VoiceOver and UI automation must
            // not activate controls underneath it before the app is visible.
            .accessibilityHidden(showLaunch)
            .allowsHitTesting(!showLaunch)
            .tint(Theme.controlTint)
            // Buttons stay neutral, while switches keep the familiar high-contrast system-green
            // on state instead of inheriting the white/black control tint into their tracks.
            .toggleStyle(SwitchToggleStyle(tint: .green))
            .preferredColorScheme(appState.themeMode.colorScheme)
            .contrast(accessibilityHighContrast ? 1.15 : 1)
            .controlSize(accessibilityLargerControls ? .large : .regular)
            .environment(\.defaultMinListRowHeight,
                         accessibilityCompactText ? 36 : (accessibilityLargerControls ? 52 : 44))
            .transaction { transaction in
                if systemReduceMotion || !accessibilityAnimations {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
            .task {
                #if DEBUG || BENCH
                if UserDefaults.standard.bool(forKey: "resetSyncWarningDismissal") {
                    dismissedSyncIssue = ""
                }
                #endif
                bootstrap()
                #if DEBUG || BENCH
                // Sync fixtures are local and deterministic. Apply them immediately so their UI
                // tests can observe the requested state without starting a real CloudKit check.
                if BenchMode.isUIBench,
                   UserDefaults.standard.string(forKey: "syncIssueFixture") != nil {
                    await syncStatus.refreshIfStale(force: true)
                }
                #endif
            }
            .onChange(of: profileSelectionSignature) { _, _ in
                reconcilePreferredProfile(createIfMissing: false)
            }
            // Hold onboarding until the launch animation finishes. When onboarding finishes, mark
            // the current What's New as already-seen and clear any pending card: a brand-new user
            // gets the install splash (onboarding), never the changelog meant for updaters.
            .fullScreenCover(isPresented: Binding(get: { shouldPresentOnboarding }, set: {
                if !$0 { hasOnboarded = true; WhatsNew.markLatestSeen(); whatsNewRelease = nil }
            }), onDismiss: routeAfterCover) {
                OnboardingView()
                    .onAppear { awaitingFirstSave = true }
                    .environment(appState)
                    .environment(marks)
                    .environment(importer)
            }
            // The in-flight import lives in `importer` so it survives being minimized; shown as
            // a full-screen cover (not a sheet) so it fully covers whatever presented it.
            .fullScreenCover(isPresented: Binding(
                get: { importer.presented && !importer.returnsToBatch },
                set: { presented in
                    if !presented, !importer.returnsToBatch { importer.presented = false }
                }
            ), onDismiss: routeAfterCover) {
                if let model = importer.model {
                    ImportView(model: model, coordinator: importer)
                        .environment(appState)
                        .environment(marks)
                }
            }
            // Onboarding / deep-link import requests route through the coordinator.
            .onChange(of: appState.pendingImport) { _, source in
                if let source { importer.start(source); appState.pendingImport = nil }
            }
            // "What's new" after an update: only once the launch animation is done and onboarding
            // isn't showing (a fresh install sees onboarding, not old news).
            .fullScreenCover(item: Binding(get: { (!showLaunch && hasOnboarded) ? whatsNewRelease : nil },
                                           set: { if $0 == nil { whatsNewRelease = nil } })) { release in
                WhatsNewView(release: release).environment(appState)
            }
            .fullScreenCover(isPresented: $showConstellationsCover) {
                ConstellationSkyView().environment(constellations)
            }
            #if DEBUG
            .fullScreenCover(isPresented: $debugShowConstellation) {
                ConstellationSkyView().environment(constellations)
            }
            #endif

            // Floating import progress bubble, shown when an import is running but minimized. A
            // small disc in the bottom-trailing corner so it never covers the Atlas lens controls
            // (which sit bottom-center).
            if importer.showsPill, let model = importer.model {
                GeometryReader { geometry in
                    let visibleOffset = ImportBubbleDrag.clamped(bubbleOffset, in: geometry.size)
                    ImportBubble(model: model) { importer.expand() }
                        .offset(x: visibleOffset.width, y: visibleOffset.height)
                        .highPriorityGesture(
                            // Drag to reposition (10pt threshold leaves taps to open the import).
                            DragGesture(minimumDistance: 10)
                                .onChanged { value in
                                    let origin = bubbleDragOrigin ?? visibleOffset
                                    if bubbleDragOrigin == nil { bubbleDragOrigin = origin }
                                    bubbleOffset = ImportBubbleDrag.clamped(
                                        ImportBubbleDrag.offset(from: origin, translation: value.translation),
                                        in: geometry.size)
                                }
                                .onEnded { value in
                                    let origin = bubbleDragOrigin ?? visibleOffset
                                    bubbleOffset = ImportBubbleDrag.clamped(
                                        ImportBubbleDrag.offset(from: origin, translation: value.translation),
                                        in: geometry.size)
                                    bubbleDragOrigin = nil
                                }
                        )
                        .padding(.trailing, ImportBubbleDrag.margin)
                        .padding(.bottom, ImportBubbleDrag.bottomInset(in: geometry.size))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .onChange(of: geometry.size) { _, size in
                            bubbleOffset = ImportBubbleDrag.clamped(bubbleOffset, in: size)
                            bubbleDragOrigin = nil
                            Log.imports.debug("Repositioned import progress for resized window")
                        }
                }
                .transition(.scale(scale: 0.5).combined(with: .opacity))
                .zIndex(50)
            }

            #if os(iOS) && !targetEnvironment(macCatalyst)
            PerformanceSnapshotShakeListener(enabled: shakePerformanceSnapshotEnabled) {
                performanceSnapshots.enqueue(context: selectedTab.rawValue)
            }
            .frame(width: 1, height: 1)
            .opacity(0.001)

            if performanceSnapshots.isVisible {
                VStack {
                    HStack(spacing: 11) {
                        if performanceSnapshots.progress < 1 {
                            ProgressView(value: performanceSnapshots.progress)
                                .frame(width: 44)
                        } else {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                        Text(performanceSnapshots.statusText)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 440)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 5)
                    .padding(.top, 8)
                    .padding(.horizontal, 18)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(performanceSnapshots.statusText)
                .zIndex(95)
            }
            #endif

            #if DEBUG || BENCH
            // UI benchmark lane: a near-invisible marker XCUITest waits on instead of sleeping.
            // Appears once MapKit has presented a fully rendered frame with Atlas content.
            if benchAtlasReady {
                Text(verbatim: "ready")
                    .opacity(0.02)
                    .frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.atlasReady")
                    .zIndex(200)
                Text(verbatim: "\(benchProbe.atlasRenderRevision)")
                    .opacity(0.02)
                    .frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.atlasRenderRevision")
                    .zIndex(200)
                Text(verbatim: "\(benchProbe.atlasOverlayCount)")
                    .opacity(0.02)
                    .frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.atlasOverlayCount")
                    .zIndex(200)
                Text(verbatim: "\(benchProbe.atlasAnnotationCount)")
                    .opacity(0.02)
                    .frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.atlasAnnotationCount")
                    .zIndex(200)
                Text(verbatim: benchProbe.atlasConfigurationKind)
                    .opacity(0.02)
                    .frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.atlasConfigurationKind")
                    .zIndex(200)
                Text(verbatim: benchProbe.atlasSelectedClockCityID)
                    .opacity(0.02)
                    .frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.atlasSelectedClockCityID")
                    .zIndex(200)
                Text(verbatim: "\(benchProbe.atlasPhotoRouteSourceLegs)")
                    .opacity(0.02)
                    .frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.atlasPhotoRouteSourceLegs")
                    .zIndex(200)
                Text(verbatim: "\(benchProbe.atlasPhotoRouteVisibleLegs)")
                    .opacity(0.02)
                    .frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.atlasPhotoRouteVisibleLegs")
                    .zIndex(200)
                Text(verbatim: "\(benchProbe.atlasPhotoRouteCameraMeters)")
                    .opacity(0.02)
                    .frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.atlasPhotoRouteCameraMeters")
                    .zIndex(200)
                Text(verbatim: benchProbe.atlasCameraState)
                    .opacity(0.02)
                    .frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.atlasCameraState")
                    .zIndex(200)
                Text(verbatim: "\(benchProbe.atlasPhotoBubbleSourcePoints)")
                    .opacity(0.02)
                    .frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.atlasPhotoBubbleSourcePoints")
                    .zIndex(200)
                Text(verbatim: "\(benchProbe.atlasPhotoBubbleCount)")
                    .opacity(0.02)
                    .frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.atlasPhotoBubbleCount")
                    .zIndex(200)
                Text(verbatim: "\(benchProbe.atlasSurfaceCreatedCount)")
                    .opacity(0.02)
                    .frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.atlasSurfaceCreatedCount")
                    .zIndex(200)
                Text(verbatim: "\(benchProbe.atlasSurfaceDismantledCount)")
                    .opacity(0.02)
                    .frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.atlasSurfaceDismantledCount")
                    .zIndex(200)
                Text(verbatim: "\(benchProbe.atlasMaximumActiveSurfaceCount)")
                    .opacity(0.02)
                    .frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.atlasMaximumActiveSurfaceCount")
                    .zIndex(200)
                Text(verbatim: "\(benchProbe.snapshotRevision)")
                    .opacity(0.02)
                    .frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.snapshotRevision")
                    .zIndex(200)
                Text(verbatim: "\(benchProbe.passportPreviewRenderCount)")
                    .opacity(0.02).frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.passportPreviewRenderCount").zIndex(200)
                Text(verbatim: "\(benchProbe.achievementRefreshCount)")
                    .opacity(0.02).frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.achievementRefreshCount").zIndex(200)
                Text(verbatim: "\(benchProbe.dataMapPresentationCount)")
                    .opacity(0.02).frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.dataMapPresentationCount").zIndex(200)
                Text(verbatim: "\(benchProbe.passportPresentationCount)")
                    .opacity(0.02).frame(width: 2, height: 2)
                    .accessibilityIdentifier("bench.passportPresentationCount").zIndex(200)
                VStack {
                    HStack {
                        Button {
                            BenchMode.writeUISnapshot()
                            benchProbe.didCaptureSnapshot()
                        } label: {
                            Text(verbatim: "capture")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("bench.captureSettledBaseline")
                        Button {
                            // Repeated Time Zones iterations must begin from the same personal
                            // scope. This happens only after the measured post snapshot, so the
                            // next process does not inherit an extra normalization transition.
                            UserDefaults.standard.set(
                                false, forKey: "atlas.timeZone.showAllPlaces")
                        } label: {
                            Text(verbatim: "reset time zone scope")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("bench.resetTimeZoneScope")
                        #if targetEnvironment(simulator)
                        if BenchMode.uiScenario.hasPrefix("passport.revisits")
                            || BenchMode.uiScenario.hasPrefix("constellations.lifecycle") {
                            Button {
                                BenchMode.seedConstellationPreviewIfRequested()
                                constellations.refreshIfNeeded()
                            } label: {
                                Text(verbatim: "seed sky")
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("bench.seedConstellationPreview")
                        }
                        #endif
                        Spacer()
                    }
                    Spacer()
                }
                // Keep measurement buttons below the Atlas header on compact phones.
                // At 60 points these invisible controls covered the Countries segment.
                .padding(.top, 180)
                .padding(.leading, 8)
                // Keep the benchmark-only control fully interactive. Making the entire button
                // nearly transparent caused iOS accessibility to report it as hittable while
                // occasionally routing its synthesized tap to the Atlas underneath.
                .foregroundStyle(.clear)
                .zIndex(200)
            }
            #endif

            if showLaunch {
                LaunchView(
                    returningUser: hasOnboarded,
                    visited: appState.accent(for: .visited),
                    lived: appState.accent(for: .lived),
                    next: appState.accent(for: .next),
                    onReadyForAtlas: {
                        guard !atlasRenderingEnabled else { return }
                        PerfStore.shared.markLaunch("atlasRenderRequested")
                        atlasRenderingEnabled = true
                        Log.atlas.info("Starting Atlas rendering after splash animation settled")
                    },
                    onFinish: {
                        // Assemble the changelog only after the first live Atlas frame has rendered.
                        // Building localized patch sections is presentation work, not a first-frame
                        // prerequisite, and doing it during bootstrap can contend with MapKit.
                        whatsNewRelease = WhatsNew.releaseToShow(isFreshInstall: !hasOnboarded)
                        // A pending full-screen cover (onboarding / What's New) is keyed on !showLaunch:
                        // cross-fading the splash out would show the raw app underneath while the cover
                        // slides up. Drop the splash without animation instead, so the cover (whose
                        // opening gradient nearly matches the splash) presents in the same frame.
                        if !hasOnboarded || whatsNewRelease != nil {
                            var t = Transaction()
                            t.disablesAnimations = true
                            withTransaction(t) { showLaunch = false }
                        } else {
                            withAnimation(.easeOut(duration: 0.35)) { showLaunch = false }
                        }
                    })
                .transition(.opacity)
                .zIndex(100)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("launch.overlay")
            }

            if isFileDropTargeted, !showLaunch {
                VStack(spacing: 14) {
                    Image(systemName: "tray.and.arrow.down.fill")
                        .font(.system(size: 44, weight: .semibold))
                    Text("Drop travel files to review and import")
                        .font(.title2.weight(.semibold))
                    Text("Mapsake will make a private temporary copy and show every place before anything is saved.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(34)
                .frame(maxWidth: 520)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(appState.accent, lineWidth: 3)
                }
                .shadow(radius: 30)
                .transition(.scale.combined(with: .opacity))
                .zIndex(90)
            }

        })
        let lifecycle = AnyView(content
        .task(id: appLock.isLocked) {
            // UIApplication can become active before SwiftUI installs its first window. Reconcile
            // from the rendered root so a cold-launch shield sits above onboarding, What's New,
            // and every app-owned sheet without creating a duplicate accessibility tree.
            await Task.yield()
            if appLock.isLocked {
                AppLockWindowPresenter.shared.showIfNeeded()
            } else {
                AppLockWindowPresenter.shared.hideAll()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .movementVisitsChanged)) { _ in marks.reload() }
        .onReceive(NotificationCenter.default.publisher(for: .calendarNextDidChange)) { _ in
            marks.reload()
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
            guard scenePhase == .active, !showLaunch else { return }
            Task { await CalendarNextCoordinator.shared.refresh(container: context.container, force: true) }
        }
        .onChange(of: scenePhase) { previous, phase in
            if phase == .active { MovementCoordinator.shared.foreground() }
            else if phase == .background { MovementRecorder.shared.background() }
            appLock.handleScenePhase(phase)
            if phase == .active {
                // UIKit and SwiftUI lifecycle delivery can arrive in either order. Re-presenting
                // is idempotent and guarantees the foreground episode gets its one automatic
                // biometric attempt after the application is genuinely active.
                AppLockWindowPresenter.shared.showIfNeeded()
            }
            PerformanceMonitor.shared.setScenePhase(
                phase == .active ? "active" : (phase == .inactive ? "inactive" : "background"))
            #if DEBUG || BENCH
            // UI benchmark lane: interaction scenarios keep background work out of the hitch
            // numbers; every scenario flushes its PerfStore snapshot when the runner backgrounds
            // the app.
            if BenchMode.isUIBench {
                if phase == .background { BenchMode.writeUISnapshot() }
                if BenchMode.suppressBackgroundWork { return }
            }
            #endif
            if phase == .active {
                ConfigurationSyncCoordinator.shared.retryDeferredFlush()
                if cloudImportPending { scheduleCloudImportRefresh() }
                if let url = PendingDeepLink.take() { handleIncomingURL(url) }   // cold launch from a notification tap
                // Cold-launch refreshes are started by showLaunch's completion handler. Keeping
                // network/SwiftData maintenance out of the splash prevents it from starving the
                // first visible display-link frames.
                if !showLaunch {
                    scheduleExport()
                    Task { await syncStatus.refreshIfStale() }
                    PhotoLibraryAccessMonitor.shared.startAndRefresh()
                    Task {
                        await SavedTripStore.shared.refreshPortablePhotoReferences(
                            reason: "foreground")
                    }
                    syncTask = Task { await BackgroundSyncService.shared.runSync(reason: "foreground") }
                    Task { await FriendUpdateService.shared.refreshAll(reason: "foreground") }
                    Task { await StampStore.reconcile(in: context) }
                }
                republishMyMapIfShared()
                drainShareInbox()
                startTestImportPurge()
                recordMeaningfulReturn()
            } else {
                testPurgeTask?.cancel()
                syncTask?.cancel()
                exportTask?.cancel()
                cloudImportRefreshTask?.cancel()
                BackgroundSyncService.shared.schedule()
                if previous == .active { ConfigurationSyncCoordinator.shared.flushBeforeSuspension() }
            }
        }
        .onChange(of: widgetSignature) { _, _ in
            updateFirstMapSuggestion()
            maybeRequestReviewAfterScratchOff()   // marks.count is part of widgetSignature
            RemoteMCPService.shared.scheduleSnapshotRefresh()
            scheduleExport(after: .seconds(1))
        }
        .onChange(of: appState.syncedSettingsSignature) { _, _ in
            ConfigurationSyncCoordinator.shared.scheduleCapture()
        }
        .onChange(of: appState.maplightRadius) { _, _ in
            guard !showLaunch else { return }
            Task { await refreshMaplightCoverage() }
        }
        .onChange(of: maplightInsightSignature) { _, _ in
            guard !showLaunch else { return }
            Task { await refreshMaplightCoverage() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .maplightDidChange)) { _ in
            guard !showLaunch else { return }
            Task { await refreshMaplightCoverage() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
            Task { await syncStatus.refreshIfStale(force: true) }
        }
        .task(id: "\(syncStatus.warningStateRevision):\(showLaunch)") {
            // The banner is hidden behind the launch screen. Keep this presentation-only work out
            // of the measured first frame, then begin the retry grace as soon as Mapsake is visible.
            guard !showLaunch else { return }
            let issue = syncStatus.activeIssue
            let immediateCandidate = SyncWarningState.issueToPresent(
                issue, automaticRetryGraceElapsed: false
            )
            if syncIssueReadyForPresentation != immediateCandidate {
                syncIssueReadyForPresentation = immediateCandidate
            }
            guard issue?.kind == .mirroringFailure else { return }
            // A retryable export gets two real, configuration-only recovery attempts before the
            // banner appears. The coordinator outlives this presentation task because each probe
            // creates a new mirroring event and therefore a new warning-state revision.
            if ICloudAutomaticRecovery.shared.scheduleIfNeeded(
                context: context, status: syncStatus
            ) {
                return
            }
            guard !syncStatus.automaticRecoveryInProgress else { return }
            do {
                try await Task.sleep(for: SyncWarningState.automaticMirroringRetryGrace)
            } catch {
                return
            }
            guard !Task.isCancelled, syncStatus.activeIssue == issue else { return }
            let delayedCandidate = SyncWarningState.issueToPresent(
                issue, automaticRetryGraceElapsed: true
            )
            if syncIssueReadyForPresentation != delayedCandidate {
                syncIssueReadyForPresentation = delayedCandidate
            }
        }
        .onChange(of: syncStatus.warningStateRevision) { _, _ in
            dismissedSyncIssue = SyncWarningState.reconciledFingerprint(
                issue: syncStatus.activeIssue,
                dismissedFingerprint: dismissedSyncIssue,
                isSettled: syncStatus.modelStoreMode != .initializing
                    && syncStatus.accountState != .checking
            )
        })
        let navigation = AnyView(lifecycle
        .onChange(of: inbox.pending.count) { _, _ in drainIncomingShares() }
        // Friends universal link. Both paths can fire depending on how the link is opened:
        // `.onOpenURL` when the app is already running, `.onContinueUserActivity` for a cold
        // launch from a tapped web link (NSUserActivityTypeBrowsingWeb).
        .sheet(isPresented: Binding(get: { browserMapID != nil }, set: { if !$0 { browserMapID = nil } }), onDismiss: {
            if let url = preparedBrowserMap {
                preparedBrowserMap = nil
                importer.start(.backup(url))
            }
        }) {
            if let id = browserMapID {
                BrowserMapImportView(id: id) { preparedBrowserMap = $0 }
            }
        }
        .sheet(isPresented: Binding(get: { incomingGPX != nil }, set: { if !$0 { incomingGPX = nil } }), onDismiss: {
            if let (url, template) = preparedGPXPlaces {
                preparedGPXPlaces = nil
                importer.start(.templated(url, template))
            }
        }) {
            if let url = incomingGPX { NavigationStack {
                GPXRouteImportView(initialURL: url) { url, template in
                    preparedGPXPlaces = (url, template)
                    incomingGPX = nil
                }
                    .id(url)
                    .environment(appState).environment(marks).environment(importer)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { incomingGPX = nil } } }
            } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .importedRouteShowOnMap)) { message in
            guard let id = message.object as? String else { return }
            incomingGPX = nil
            selectedTab = .atlas
            appState.importedRouteFocusID = id
        }
        .onOpenURL { url in handleIncomingURL(url) }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL { handleIncomingURL(url) }
        }
        // Spotlight result tapped: route to the indexed place / achievement.
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            if let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String {
                SpotlightIndexer.navigate(to: id, appState: appState)
            }
        }
        // Deep links / App Intents / Spotlight set a navigation request; act on it then clear.
        .onChange(of: appState.pendingNavigation) { _, nav in if let nav { handleNavigation(nav) } }
        .onReceive(NotificationCenter.default.publisher(for: .mapsakeSelectTab)) { notification in
            guard let raw = notification.object as? String, let tab = AppNavTab(rawValue: raw) else { return }
            handleNavigation(.tab(tab, lens: nil))
        }
        .onReceive(NotificationCenter.default.publisher(for: .mapsakeOpenRecord)) { _ in
            handleNavigation(.record)
        }
        .background {
            #if !targetEnvironment(macCatalyst)
            if !showLaunch { TripPlanWatchObserver().environment(marks).environment(appState) }
            #endif
            if !showLaunch { TripPlanLifecycleObserver().environment(marks) }
        }
        #if targetEnvironment(macCatalyst)
        .onReceive(NotificationCenter.default.publisher(for: .mapsakeWorkspace)) { _ in
            if !showLaunch, !appLock.isLocked, !importer.presented { showingWorkspace = true }
        }
        .fullScreenCover(isPresented: $showingWorkspace, onDismiss: {
            if let source = workspaceImport {
                workspaceImport = nil
                appState.pendingImport = source
            }
        }) {
            TravelWorkspace { urls in
                workspaceImport = urls.count == 1 ? .backup(urls[0]) : .backupBatch(urls)
            }.environment(marks).environment(appState)
        }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: .mapsakeOpenFiles)) { _ in
            showPlatformFileImporter = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .mapsakeAtlasMode)) { notification in
            switch notification.object as? String {
            case "maplight": handleNavigation(.maplight)
            case "timeZones": handleNavigation(.timeZones)
            case "parks": handleNavigation(.parks)
            default: break
            }
        }
        // A QR scan or Nearby exchange captured an invite token; accept it via the normal flow.
        .onChange(of: appState.pendingInviteToken) { _, token in
            if let token { appState.pendingInviteToken = nil; Task { await acceptInvite(token: token) } }
        }
        .sheet(item: $navPlaceMark) { m in
            NavigationStack { PlaceStoryView(mark: m, status: m.status) }.environment(appState).environment(marks)
        }
        .sheet(item: $navCountry) { c in
            NavigationStack { PlaceStoryView(countryISO2: c.iso, status: c.status) }.environment(appState).environment(marks)
        }
        .sheet(item: $navAchievement) { a in
            AchievementDetailView(achievement: a, accent: appState.accent,
                                  tier: Achievements.medalTiers(Achievements.forUser(marks, appState))[a.id])
                .environment(appState).environment(marks)
        }
        .modifier(QualityOfLifeSheets(
            navTrip: $navTrip, showGlobalSearch: $showGlobalSearch,
            appState: appState, marks: marks))
        .sheet(isPresented: $showFirstMapSync) {
            AutomationSettingsView().environment(appState).environment(marks)
        }
        .sheet(isPresented: $showFirstMapReplay) {
            NavigationStack {
                RewindView().environment(appState).environment(marks)
                    .toolbar { Button("Close") { showFirstMapReplay = false } }
            }
        }
        .sheet(isPresented: $showMemories) {
            MemoriesView().environment(appState).environment(marks)
        }
        .sheet(isPresented: $showPhotoExplorer) {
            PhotoExplorerView().environment(appState)
        }
        .sheet(isPresented: $showSyncDetails) {
            NavigationStack {
                ICloudSyncStatusView(showsDoneButton: true)
            }
            .environment(appState)
            .environment(marks)
            .environment(\.modelContext, context)
        }
        .fullScreenCover(isPresented: deepLinkImportPresented) {
            BuildMapView(initialSource: deepLinkImportSource) { deepLinkImportSource = nil }
                .environment(appState)
                .environment(marks)
                .environment(importer)
        }
        .fileImporter(
            isPresented: $showPlatformFileImporter,
            allowedContentTypes: [.json, .commaSeparatedText, .plainText, .html, .spreadsheet, .archive],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls): stagePlatformImports(urls)
            case .failure(let error):
                Log.imports.error("Platform file picker failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            stagePlatformImports(urls)
            return !urls.isEmpty
        } isTargeted: { targeted in
            withAnimation(.snappy) { isFileDropTargeted = targeted }
        }
        // App-wide notification observers, bundled into one modifier (keeps this body's modifier chain
        // short enough for the type-checker): a tapped notification carrying a mapsake:// link, a name/photo
        // edit (republish my shared map), and a photo exempted from the viewer (recompute photo marks).
        .modifier(AppNotificationObservers(
            onDeepLink: { if let url = PendingDeepLink.take() { handleIncomingURL(url) } },
            onProfileChange: { republishMyMapIfShared() },
            onPhotoExclusion: {
                Task {
                    await marks.rebuildPhotoMap()
                    await constellations.reconcileAfterPhotoIndexChange()
                    await refreshMaplightFromSources()
                    await Achievements.refreshExplorerDiscovery(marks)
                }
            },
            onPhotoDerivedMarksChange: {
                marks.reload()
                Task {
                    await refreshMaplightFromSources()
                    await Achievements.refreshExplorerDiscovery(marks)
                }
            },
            onRemoteMCPDataChange: { marks.reload() },
            onAchievementDiscovery: { scheduleExport() },
            onCloudKitImport: {
                scheduleCloudImportRefresh()
            },
            onConfigurationChange: {
                ConfigurationSyncCoordinator.shared.scheduleCapture(immediately: $0)
                if UserDefaults.standard.string(forKey: "export.lastSignature") == nil {
                    scheduleExport(after: .seconds(1))
                }
            },
            onConfigurationApplied: { scheduleExport() },
            onReviewMilestone: { requestReviewIfEligible($0) })))
        return navigation
        .alert(prompts.presented?.title ?? "", isPresented: Binding(
            get: { prompts.presented != nil },
            set: { if !$0 { prompts.presented = nil } }
        ), presenting: prompts.presented) { prompt in
            switch prompt {
            case .result:
                Button("OK", role: .cancel) {}
            case .checkpoint(let checkpoint):
                Button("Continue") { prompts.resume = (checkpoint, false) }
                Button("Start over", role: .destructive) { prompts.resume = (checkpoint, true) }
                Button("Not now", role: .cancel) {}
            }
        } message: { prompt in
            switch prompt {
            case .result(let result):
                Text(result.message)
            case .checkpoint(let checkpoint):
                Text("Mapsake saved progress at \(checkpoint.processed.formatted()) of \(checkpoint.total.formatted()) items. Continue where you left off?")
            }
        }
        .task(id: canPresentPrompt) { await presentNextPrompt() }
        .mapsakeSensoryFeedback(.success, trigger: prompts.result?.id)
        // Start the new-user tour at the right moment (launch finished, import done, armed, or requested).
        .onChange(of: showLaunch) { _, showing in
            startTourIfReady()
            if !showing {
                scheduleExport(after: .seconds(2))
                recordMeaningfulReturn()
                PhotoLibraryAccessMonitor.shared.startAndRefresh()
                // Checkpoint discovery touches Application Support. Keep that filesystem work out
                // of bootstrap and the splash animation, then return to the main actor only to
                // present the recovery prompt.
                Task {
                    let checkpoint = await Task.detached(priority: .utility) {
                        ImportCheckpointRepository.shared.pending
                    }.value
                    guard importer.model == nil else { return }
                    prompts.checkpoint = checkpoint
                }
                #if DEBUG || BENCH
                let benchQuietInteraction = BenchMode.suppressBackgroundWork
                #else
                let benchQuietInteraction = false
                #endif
                if !benchQuietInteraction {
                    Task { @MainActor in
                        // Leave the first live Atlas frames uncontended too. These services are
                        // maintenance, not prerequisites for interaction.
                        try? await Task.sleep(for: .milliseconds(750))
                        guard scenePhase == .active else { return }
                        // Account status is user guidance, not a first-paint prerequisite. Starting
                        // its CloudKit request here keeps launch animation and initial Atlas frames
                        // free from otherwise unrelated network/account work.
                        Task { await syncStatus.refreshIfStale(force: true) }
                        Self.warmPhotoCacheCount()
                        Task {
                            await SavedTripStore.shared.refreshPortablePhotoReferences(
                                reason: "launch")
                        }
                        syncTask = Task { await BackgroundSyncService.shared.runSync(reason: "launch") }
                        Task { await FriendUpdateService.shared.refreshAll(reason: "launch") }
                        Task { await StampStore.reconcile(in: context) }
                    }
                }
                // Maplight builds a year-by-year equal-area timeline. Even off-main, that burst of
                // CPU work can starve the splash's display link and was measured causing 190-215ms
                // entrance-animation stalls. It is not needed for first paint; wait until the splash
                // and its removal transition are fully clear before refreshing it.
                Task {
                    try? await Task.sleep(for: .milliseconds(750))
                    guard scenePhase == .active else { return }
                    await refreshMaplightFromSources()
                }
            }
        }
        // After an import (which fills in the map) finishes, ask for a review. Direct marking is
        // covered by the widgetSignature onChange (it changes when marks.count does).
        .modifier(DeferredScratchCleanup(isActive: !showLaunch && scenePhase == .active))
        .onChange(of: importer.presented) { _, presented in
            if !presented { startTourIfReady(); updateFirstMapSuggestion(); maybeRequestReviewAfterScratchOff() }
        }
        .onChange(of: appState.tourPending) { _, _ in startTourIfReady() }
        .onChange(of: appState.startTourRequested) { _, req in if req { startTourIfReady() } }
        .onChange(of: selectedTab) { _, tab in selectedTabDidChange(tab) }
        .fullScreenCover(
            isPresented: $showAchievementCelebration,
            onDismiss: achievementCelebrationDismissed
        ) {
            AchievementsCelebrationView(newAchievements: newAchievements)
                .environment(appState).environment(marks)
        }
        // Sheets and their navigation destinations need the same models as the tabs.
        .environment(appState)
        .environment(marks)
        .environment(pro)
        .environment(importer)
        .environment(dna)
        .environment(constellations)
    }

    private var deepLinkImportPresented: Binding<Bool> {
        Binding(
            get: { deepLinkImportSource != nil },
            set: { presented in
                if !presented { deepLinkImportSource = nil }
            })
    }

    private func achievementCelebrationDismissed() {
        if !newAchievements.isEmpty { ReviewPrompt.reached(.achievementUnlocked) }
        var achievementIDs: [String] = []
        achievementIDs.reserveCapacity(newAchievements.count)
        for achievement in newAchievements { achievementIDs.append(achievement.id) }
        AchievementSeen.markSeen(achievementIDs)
        newAchievements = []
    }

    private func selectedTabDidChange(_ tab: AppTab) {
        guard tab == .achievements else { return }
        hasOpenedAchievements = true
        if tourStep == nil, !newAchievements.isEmpty { showAchievementCelebration = true }
    }

    /// Own the debounce and both projections as one cancellable foreground operation.
    private func scheduleExport(after delay: Duration = .zero) {
        exportTask?.cancel()
        guard !showLaunch, scenePhase == .active else { return }
        // Local and synced widget preferences invalidate the persisted receipt.
        let defaults = UserDefaults.standard
        if defaults.string(forKey: "export.lastSignature") == nil { lastExportedSignature = "" }
        let signature = widgetSignature
        guard ExportPipelinePolicy.shouldRun(
            signature: signature, lastCompletedSignature: lastExportedSignature,
            isActive: UIApplication.shared.applicationState == .active
        ) else { return }

        exportTask = Task { @MainActor in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard canExport(signature) else { return }
            let achievements = Achievements.forUser(marks, appState)
            refreshAchievementBadge(precomputed: achievements)
            PerfStore.shared.updateDataCounts(Self.dataCounts(marks: marks))
            if defaults.string(forKey: "export.lastSignature") == signature {
                lastExportedSignature = signature
                return
            }
            let savedJourneys = savedTrips.trips
            let photoRevision = PhotoMetadataStore.projectionFingerprint
            await Log.measure("snapshot.exportPipeline") {
                let photoAssets = await CancellableImportWork.run { () -> [TripPhotoAsset] in
                    guard !Task.isCancelled else { return [] }
                    return PhotoMetadataStore.sharedViewableSpots().map {
                        TripPhotoAsset(id: $0.id, date: $0.meta.date)
                    }
                }
                guard canExport(signature) else { return }
                let projected = CrossPlatformExperienceProjection.phoneSnapshot(
                    from: marks.marks, savedTrips: savedJourneys)
                let companion = await CancellableImportWork.run {
                    projected.countingPhotos(photoAssets)
                }
                guard canExport(signature) else { return }
                guard savedJourneys == savedTrips.trips,
                      photoRevision == PhotoMetadataStore.projectionFingerprint else {
                    scheduleExport(after: .seconds(1))
                    return
                }
                let written = WidgetExport.update(
                    marks: marks, appState: appState, achievements: achievements,
                    companion: companion)
                WatchSync.shared.update(
                    marks: marks, appState: appState, achievements: achievements)
                SpotlightIndexer.reindex(
                    marks: marks, appState: appState, achievements: achievements)
                guard written else { return }
                defaults.set(signature, forKey: "export.lastSignature")
                lastExportedSignature = signature
            }
        }
    }

    private func canExport(_ signature: String) -> Bool {
        !Task.isCancelled && UIApplication.shared.applicationState == .active && widgetSignature == signature
    }

    private func scheduleCloudImportRefresh() {
        cloudImportPending = true
        cloudImportRefreshTask?.cancel()
        guard scenePhase == .active else { return }
        ConfigurationSyncCoordinator.shared.cloudImportDidComplete()
        MovementCoordinator.shared.cloudImport()
        cloudImportRefreshTask = Task { @MainActor in
            try? await Task.sleep(for: CloudImportRefreshPolicy.coalescingDelay)
            guard !Task.isCancelled, UIApplication.shared.applicationState == .active else { return }
            cloudImportPending = false
            marks.reload()
            reconcilePreferredProfile(createIfMissing: false)
            if let profileID = marks.profile?.id {
                MaplightRepository.reconcile(
                    context: context, profileID: profileID,
                    generationID: appState.maplightGenerationID)
                await refreshMaplightCoverage()
            }
            republishMyMapIfShared()
            Log.sync.info("Refreshed the map after a coalesced iCloud import")
        }
    }

    /// Recompute the "newly unlocked, unseen" achievements that badge the Achievements tab.
    private func refreshAchievementBadge(precomputed: [Achievement]? = nil) {
        let unlocked = (precomputed ?? Achievements.forUser(marks, appState)).filter(\.isUnlocked)
        AchievementSeen.baselineIfNeeded(unlockedIDs: unlocked.map(\.id))
        let unread = Set(AchievementSeen.unread(unlockedIDs: unlocked.map(\.id)))
        newAchievements = unlocked.filter { unread.contains($0.id) }
    }

    /// Persist any friend snapshots that arrived via the legacy CKShare accept path. The current
    /// flow uses universal links (see `handleIncomingURL`); this stays as a harmless drain in case
    /// any older in-flight CKShare still lands in the inbox.
    private func drainIncomingShares() {
        let incoming = inbox.drain()
        guard !incoming.isEmpty else { return }
        var lastFriendID: UUID?
        for profile in incoming {
            lastFriendID = upsertIncomingFriend(profile, code: nil)
        }
        context.saveLogging()
        Log.app.info("Drained \(incoming.count) incoming share(s) into Friends")
        if let lastFriendID { openFriend(lastFriendID) }
    }

    /// Create or update the cached `Friend` for an incoming snapshot, matching first by share
    /// code (stable) and falling back to display name (legacy). Returns the friend's id. Does NOT
    /// save (the caller batches the save).
    private func upsertIncomingFriend(_ profile: SharedProfile, code: String?) -> UUID {
        let existing = (try? context.fetch(FetchDescriptor<Friend>())) ?? []
        let json = String(data: profile.encoded(), encoding: .utf8)
        // Prefer a code match (stable identity). Fall back to a name match only for a legacy
        // friend that has no code yet (upgrading it), so a same-named but differently-coded
        // friend is never hijacked.
        let match = existing.first { f in
            guard f.isIncoming else { return false }
            if let code, f.shareCode == code { return true }
            return f.shareCode == nil && f.displayName == profile.displayName
        }
        if let match {
            match.cachedStatsJSON = json
            match.displayName = profile.displayName
            if let code { match.shareCode = code }
            return match.id
        }
        let hue = Double(abs((code ?? profile.displayName).hashValue) % 1000) / 1000.0
        let friend = Friend(displayName: profile.displayName, colorHue: hue,
                            isIncoming: true, cachedStatsJSON: json, shareCode: code)
        context.insert(friend)
        return friend.id
    }

    /// Jump to the Friends tab and open a specific friend's map.
    private func openFriend(_ id: UUID) {
        appState.pendingFriendOpen = id
        selectedTab = .friends
    }

    // MARK: Friends universal link

    /// If the user has already shared (has a share code), re-publish their current map snapshot so
    /// their friends see fresh marks on their next refresh. No-op for users who've never shared, so
    /// it costs nothing until Friends is actually used. Runs on foreground (not on every mark edit).
    private func republishMyMapIfShared() {
        guard marks.profile?.shareCode != nil else { return }
        // Skip the full snapshot build + CloudKit upload when nothing shareable changed since the
        // last successful publish: this runs on EVERY foreground activation. The signature is only
        // persisted after a publish succeeds, so a failed upload retries next time.
        let signature = publishSignature
        guard signature != UserDefaults.standard.string(forKey: "friends.lastPublishedSignature") else {
            Log.sync.debug("Republish skipped (map unchanged since last publish)")
            return
        }
        Task {
            do {
                try await FriendSharing.publishMyMap(marks: marks, profile: marks.profile, context: context)
                UserDefaults.standard.set(signature, forKey: "friends.lastPublishedSignature")
            } catch {
                Log.sync.error("Foreground republish of my map failed")
            }
        }
    }

    /// Cheap change detector for the shared snapshot (mirrors `widgetSignature`): marks, name,
    /// avatar, and the shared-home fields are what `SharedProfile.build` serializes.
    private var publishSignature: String {
        let latest = marks.marks.map(\.updatedAt).max()?.timeIntervalSince1970 ?? 0
        let p = marks.profile
        return "\(marks.marks.count)|\(latest)|\(p?.displayName ?? "")|\(p?.avatarData?.count ?? 0)"
            + "|\(p?.shareHomeWithFriends ?? false)|\(p?.homeLatitude ?? 0),\(p?.homeLongitude ?? 0)"
    }

    /// Entry point for incoming URLs: a friend invite link, a `mapsake://` deep link, or a backup file.
    private func handleIncomingURL(_ url: URL) {
        if let id = BrowserMapImportView.mapID(from: url) {
            browserMapID = id
            return
        }
        #if !os(tvOS) && !APPCLIP
        if YandexDiskAuth.shared.handleCallback(url) { return }
        #endif
        // A backup file opened from Files / another app ("Open with").
        if url.isFileURL, url.pathExtension.lowercased() == "gpx" {
            incomingGPX = url
            return
        }
        if url.isFileURL {
            Log.imports.info("Opening file: \(url.lastPathComponent, privacy: .public)")
            openBackupFile(url)
            return
        }
        // Internal deep link: mapsake://tab/passport?lens=visited, mapsake://place/country/US?status=visited, mapsake://achievement/c50
        if DeepLink.isAppURL(url) {
            if url.host?.lowercased() == "mark" { handleMarkURL(url); return }
        }
        if let nav = DeepLink.navigation(from: url) { appState.pendingNavigation = nav; return }
        // Friend invite universal link (https://<host>/f/<token>).
        guard let token = FriendLink.code(from: url) else {
            Log.sync.debug("Ignoring non-invite URL")
            return
        }
        Log.sync.info("Opening Friends invite link")
        Task { await acceptInvite(token: token) }
    }

    /// Act on a navigation request (deep link / App Intent / Spotlight), then clear it.
    private func handleNavigation(_ nav: AppNavigation) {
        switch nav {
        case .tab(let t, let lens):
            if let lens { appState.currentStatus = lens }
            selectedTab = AppTab(navTab: t)
            Log.app.info("Navigate to tab \(t.rawValue, privacy: .public)")
        case .maplight:
            selectedTab = .atlas
            appState.maplightRequestToken += 1
            Log.app.info("Navigate to Maplight")
        case .timeZones:
            selectedTab = .atlas
            appState.timeZoneRequestToken += 1
            Log.app.info("Navigate to Time Zones")
        case .parks:
            selectedTab = .atlas
            appState.parksRequestToken += 1
            Log.app.info("Navigate to Parks & Heritage")
        case .record:
            selectedTab = .atlas
            appState.recordRequestToken += 1
            Log.app.info("Navigate to Add a place")
        case .place(let kind, let id, let status):
            if let m = marks.marks.first(where: {
                $0.statusRaw == status.rawValue && ($0.gazetteerID == id || (kind == "country" && $0.countryISO2 == id))
            }) {
                navPlaceMark = m
            } else if kind == "country" {
                navCountry = NavCountry(iso: id, status: status)
            }
        case .placeRecord(let id):
            // Global search indexes exact stored rows. Preserve that identity so repeat visits
            // never open a sibling occurrence of the same logical place.
            navPlaceMark = marks.marks.first { $0.id == id }
        case .trip(let id):
            selectedTab = .passport
            navTrip = NavTrip(id: id)
        case .achievement(let id):
            navAchievement = Achievements.forUser(marks, appState).first { $0.id == id }
        case .memories:
            showMemories = true
        case .constellations:
            showConstellationsCover = true
        case .photoExplorer:
            selectedTab = .atlas
            showPhotoExplorer = true
        case .importSource(let source):
            deepLinkImportSource = source
        case .tool(let launch):
            selectedTab = .profile
            appState.pendingToolLaunch = launch
            Log.app.info("Navigate to tool \(launch.tool.rawValue, privacy: .public)")
        }
        appState.pendingNavigation = nil
    }

    /// Start the animated import for a backup file opened from outside the app.
    private func openBackupFile(_ url: URL) {
        appState.pendingImport = .backup(url)
    }

    /// Finder/iPad drag-and-drop and the File menu both stage security-scoped documents before the
    /// normal review flow. A failed copy cannot create, replace, or delete a user record.
    private func stagePlatformImports(_ urls: [URL]) {
        isFileDropTargeted = false
        let staged = urls.compactMap(TemporaryFileStore.importCopy(of:))
        guard !staged.isEmpty else { return }
        if staged.count == 1, staged[0].pathExtension.lowercased() == "gpx" {
            incomingGPX = staged[0]; return
        }
        appState.pendingImport = staged.count == 1 ? .backup(staged[0]) : .backupBatch(staged)
        Log.imports.info("Reviewing \(staged.count, privacy: .public) staged platform file(s)")
    }

    /// Process anything captured by the Share Extension: import the first shared backup/export file,
    /// and mark any shared Maps locations (a coordinate parsed from the URL/text → nearest place).
    private func drainShareInbox() {
        let items = ShareInbox.drain()
        guard !items.isEmpty else { return }
        Log.imports.info("Draining \(items.count) shared item(s)")
        let file = items.first(where: { $0.kind == "file" && appState.pendingImport == nil })
        if let file {
            let url = URL(fileURLWithPath: file.value)
            if url.pathExtension.lowercased() == "gpx" { incomingGPX = url }
            else { appState.pendingImport = .backup(url) }
        }
        ShareInbox.removeDiscardedFiles(from: items, keeping: file?.value)
        // Resolve everything first, then mark as ONE batch (one save + one reload, instead of a
        // full save/refetch per shared item).
        var toMark: [GazetteerPlace] = []
        for item in items where item.kind == "url" || item.kind == "text" {
            guard let coord = ShareInbox.coordinate(in: item.value),
                  let place = GazetteerService.shared.nearestCity(lat: coord.lat, lon: coord.lon) else { continue }
            if !marks.isMarked(place, .visited) { toMark.append(place) }
        }
        if !toMark.isEmpty {
            marks.ensureMarked(all: toMark, .visited)
            prompts.result = InviteResult(title: "Added \(toMark.count) place\(toMark.count == 1 ? "" : "s")", message: "From what you shared.")
        }
    }

    /// Handle a "Mark a place" App Intent: resolve the searched name to a gazetteer place and mark
    /// it in the chosen lens (idempotent, so re-running won't unmark). Surfaces a small confirmation.
    private func handleMarkURL(_ url: URL) {
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        guard let q = comps?.queryItems?.first(where: { $0.name == "q" })?.value, !q.isEmpty else { return }
        let status = TravelStatus(rawValue: comps?.queryItems?.first { $0.name == "status" }?.value ?? "visited") ?? .visited
        guard let place = GazetteerService.shared.search(q, limit: 1).first else {
            prompts.result = InviteResult(title: "Couldn't find that place", message: "No match for \"\(q)\".")
            Log.imports.error("Mark intent: no gazetteer match for \(q, privacy: .public)")
            return
        }
        if !marks.isMarked(place, status) { marks.toggle(place, status) }
        prompts.result = InviteResult(title: "Marked \(place.localizedName)", message: "Added to \(status.title).")
        Log.imports.info("Mark intent: \(place.name, privacy: .public) as \(status.rawValue, privacy: .public)")
    }

    /// Accept a ONE-TIME invite: resolve the token to its owner, refuse a spent link, fetch the
    /// owner's map, cache + open them, then publish my own map and leave a back-link (carrying the
    /// token) so we become mutual friends and the owner can consume the link. Surfaces a clear
    /// success or error alert (no silent failures).
    @MainActor
    private func acceptInvite(token: String) async {
        guard !acceptingInvite else { return }
        acceptingInvite = true
        defer { acceptingInvite = false }

        // 0. Resolve the token to the owner's share code. A missing Invite means the link was deleted
        // or was never valid.
        guard let owner = await FriendShareService.shared.fetchInvite(token: token) else {
            prompts.result = InviteResult(title: String(localized: "Link not found"),
                                        message: String(localized: "This invite link is no longer valid. Ask your friend to send you a new one."))
            return
        }
        // Invites are time-limited (legacy invites have no expiry → always valid).
        if let expires = owner.expiresAt, expires < Date() {
            prompts.result = InviteResult(title: String(localized: "Link expired"),
                                        message: String(localized: "This invite link has expired. Ask your friend to send you a new one."))
            return
        }
        let ownerCode = owner.ownerCode

        // Opening your own link shouldn't add yourself.
        if let mine = marks.profile?.shareCode, mine == ownerCode {
            prompts.result = InviteResult(
                title: String(localized: "This is your link. Take it back."),
                message: String(localized: "Send this link to anyone. When they open it, you'll both become friends: they'll see your map and you'll see theirs."))
            return
        }

        // 1. Fetch the owner's map and cache + open them (upsert handles a re-tap of a still-valid link).
        let sender: SharedProfile
        do {
            sender = try await FriendShareService.shared.fetchSharedMap(code: ownerCode)
        } catch {
            Log.sync.error("Accept invite fetch failed")
            prompts.result = InviteResult(
                title: String(localized: "Couldn't reach iCloud"),
                message: (error as? FriendShareError)?.errorDescription
                    ?? String(localized: "That invite link's map couldn't be found. Ask your friend to share again."))
            return
        }
        let friendID = upsertIncomingFriend(sender, code: ownerCode)
        context.saveLogging()
        Friend.dedupe(in: context)   // collapse any duplicate the mutual poll may have just raced in
        // A fresh invite is the user's explicit choice to add this person again.
        FriendRemovalRegistry.allow(ownerCode)
        // Back up the roster now so a just-added friend survives even before the next refresh.
        FriendRoster.save(((try? context.fetch(FetchDescriptor<Friend>())) ?? []).filter(\.isIncoming))
        Log.sync.info("Added friend from invite:")
        prompts.result = InviteResult(
            title: String(localized: "Added. Find them in your Friends list."),
            message: String(localized: "Friends share their maps with you over iCloud. Tap one to explore their globe, passport, and achievements."))
        openFriend(friendID)

        // 2 + 3. Publish my own map and leave a back-link (with the token) so the owner sees me too
        // (mutual) and consumes the one-time Invite. Best-effort: the friend is already saved above.
        do {
            let myCode = try await FriendSharing.publishMyMap(marks: marks, profile: marks.profile, context: context)
            let myName = marks.profile?.displayName ?? String(localized: "Me")
            await FriendShareService.shared.sendFriendRequest(target: ownerCode, fromCode: myCode, fromName: myName, viaToken: token)
        } catch {
            Log.sync.error("Mutual back-link publish failed")
        }
    }

    /// Once the user has scratched off a few countries, report the same positive milestone used by
    /// imports. RootView's review coordinator decides whether enough time has passed to ask.
    private func maybeRequestReviewAfterScratchOff() {
        guard scenePhase == .active, !importer.presented else { return }
        let count = markedCountryCount
        guard count >= reviewMarkThreshold, count > reviewBaselineCountries else { return }
        ReviewPrompt.reached(.mapExpanded)
    }

    private func routeAfterCover() {
        guard let action = appState.afterCover else { return }
        appState.afterCover = nil
        selectedTab = .atlas
        switch action {
        case .addPlace: appState.showPlaceSearch = true
        case .otherSources: appState.recordRequestToken += 1
        }
    }

    private func updateFirstMapSuggestion() {
        guard hasOnboarded, !importer.presented, importer.model == nil, !marks.marks.isEmpty else { return }
        if awaitingFirstSave {
            awaitingFirstSave = false
            firstSavedAt = Date.now.timeIntervalSince1970
            showPassportSuggestion = true
        } else if firstSavedAt > 0, !Calendar.current.isDateInToday(Date(timeIntervalSince1970: firstSavedAt)),
                  !marks.countryCodes(status: .visited).union(marks.countryCodes(status: .lived)).isEmpty {
            showPassportSuggestion = false
            showReturnSuggestion = true
        }
    }

    private func dismissSuggestion() {
        if showReturnSuggestion { firstSavedAt = 0 }
        showPassportSuggestion = false
        showReturnSuggestion = false
    }

    private var firstMapSuggestion: some View {
        HStack(spacing: 14) {
            if showReturnSuggestion {
                Button { dismissSuggestion(); showFirstMapReplay = true } label: {
                    Label("See your travel memories", systemImage: "memories")
                }
            } else {
                Button { dismissSuggestion(); selectedTab = .passport } label: {
                    Label("View my Passport", systemImage: "book.closed")
                }
            }
            Spacer(minLength: 0)
            Menu {
                Button("Take the tour") { dismissSuggestion(); appState.startTourRequested = true }
                Button("Automatic updates") { dismissSuggestion(); showFirstMapSync = true }
            } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44) }
            .accessibilityIdentifier("firstMap.more")
            Button { dismissSuggestion() } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }.accessibilityLabel("Close")
        }
        .font(.subheadline.weight(.semibold)).padding(.leading, 16).background(.regularMaterial)
    }

    private var reviewWindowClear: Bool {
        guard scenePhase == .active, !importer.presented, importer.model == nil, !showLaunch,
              hasOnboarded, tourStep == nil, !appState.tourPending, !appState.startTourRequested,
              !appLock.isLocked, !showAchievementCelebration, whatsNewRelease == nil,
              !awaitingFirstSave, !showPassportSuggestion, !showReturnSuggestion else { return false }
        return !prompts.isWaiting && prompts.presented == nil && presenterAvailable
    }

    private var presenterAvailable: Bool {
        let windows = UIApplication.shared.connectedScenes
            .filter { $0.activationState == .foregroundActive }
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
        return !windows.isEmpty && windows.allSatisfy { window in
            guard let root = window.rootViewController else { return false }
            return root.presentedViewController == nil && root.transitionCoordinator == nil
        }
    }

    private func requestReviewIfEligible(_ milestone: ReviewMilestone) {
        guard hasOnboarded else { return }
        if queuedReview != .keepsakeShared { queuedReview = milestone }
        guard !reviewRequestPending else { return }
        let now = Date().timeIntervalSince1970
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        guard reviewLastRequestedVersion != version else {
            Log.app.debug("Review milestone \(milestone.rawValue, privacy: .public) skipped, this version already asked")
            return
        }
        guard reviewLastRequestAt == 0 || now - reviewLastRequestAt >= reviewCooldown else {
            Log.app.debug("Review milestone \(milestone.rawValue, privacy: .public) skipped during cooldown")
            return
        }
        reviewRequestPending = true
        Task { @MainActor in
            defer { reviewRequestPending = false }
            // Keep the event through sheet dismissals. A busy session can retry on return.
            for _ in 0..<60 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard scenePhase == .active else { return }
                guard let event = queuedReview,
                      ReviewPrompt.ready(event, meaningfulDays: reviewMeaningfulDays) else { return }
                if reviewWindowClear { break }
            }
            guard reviewWindowClear, let milestone = queuedReview else { return }
            queuedReview = nil
            reviewLastRequestAt = Date().timeIntervalSince1970
            reviewRequestCount += 1
            reviewLastRequestedVersion = version
            Log.app.info("Requesting App Store review after \(milestone.rawValue, privacy: .public) (attempt \(reviewRequestCount))")
            requestReview()
        }
    }

    /// A return on a different calendar day, after the user has a useful map, is a strong signal
    /// that Mapsake delivered lasting value. Count locally and ask only after three such days.
    private func recordMeaningfulReturn() {
        updateFirstMapSuggestion()
        if let queuedReview { requestReviewIfEligible(queuedReview) }
        guard hasOnboarded, markedCountryCount >= reviewMarkThreshold else { return }
        let day = Date.now.formatted(.iso8601.year().month().day())
        if day != reviewLastMeaningfulDay {
            reviewLastMeaningfulDay = day
            reviewMeaningfulDays += 1
            Log.app.info("Meaningful return day \(reviewMeaningfulDays)")
        }
        if reviewMeaningfulDays >= 3, !showLaunch { ReviewPrompt.reached(.returningExplorer) }
    }

    /// Remove any expired "Test imports" marks now, then poll every minute (while active) so they
    /// vanish at the 10-minute mark even if the app stays open the whole time.
    private func startTestImportPurge() {
        marks.purgeExpiredTestImports()
        testPurgeTask?.cancel()
        testPurgeTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if Task.isCancelled { break }
                marks.purgeExpiredTestImports()
            }
        }
    }

    /// Distinct countries the user has scratched off (across visited / lived / next).
    private var markedCountryCount: Int {
        marks.countryCodes(status: .visited)
            .union(marks.countryCodes(status: .lived))
            .union(marks.countryCodes(status: .next)).count
    }

    private var mainTabs: some View {
        withSyncWarning { nativeTabs }
    }

    // The globe puts black sky under the floating tab strip on both iPhone and iPad.
    // Match its selected glyph to the bar instead of inheriting the light-mode label.
    private var darkAtlasBar: Bool {
        #if targetEnvironment(macCatalyst)
        false
        #else
        // UIKit can report a non-hidden sidebar on compact phones even though
        // only the bottom tab strip is on screen.
        selectedTab == .atlas && (UIDevice.current.userInterfaceIdiom == .phone || !nativeSidebarVisible)
        #endif
    }

    private var nativeTabs: some View {
        TabView(selection: $selectedTab) {
            Tab("Atlas", systemImage: "globe.americas.fill", value: AppTab.atlas) {
                AtlasView(
                    liveMapEnabled: atlasRenderingEnabled,
                    isSelected: selectedTab == .atlas,
                    insightSource: PassportInsightSource(rawValue: insightSourceRaw) ?? .both)
                    .toolbarColorScheme(darkAtlasBar ? .dark : nil, for: .tabBar)
                    .toolbarBackground(darkAtlasBar ? .visible : .automatic, for: .tabBar)
                    .tint(Theme.controlTint)
                    .background(TabSidebarVisibilityReader(isVisible: $nativeSidebarVisible))
            }
            Tab("Passport", systemImage: "book.pages.fill", value: AppTab.passport) {
                PassportView(isActive: selectedTab == .passport && scenePhase == .active)
                    .tint(Theme.controlTint)
                    .background(TabSidebarVisibilityReader(isVisible: $nativeSidebarVisible))
            }
            Tab("Achievements", systemImage: "rosette", value: AppTab.achievements) {
                if hasOpenedAchievements || selectedTab == .achievements {
                    NavigationStack { AchievementsView() }
                        .tint(Theme.controlTint)
                        .background(TabSidebarVisibilityReader(isVisible: $nativeSidebarVisible))
                } else {
                    Color.clear
                }
            }
            .badge(newAchievements.count)
            Tab("Friends", systemImage: "person.2.fill", value: AppTab.friends) {
                FriendsView()
                    .tint(Theme.controlTint)
                    .background(TabSidebarVisibilityReader(isVisible: $nativeSidebarVisible))
            }
            .badge(unreadFriendPlaces)
            Tab("Profile", systemImage: "person.crop.circle.fill", value: AppTab.profile) {
                ProfileView()
                    .tint(Theme.controlTint)
                    .background(TabSidebarVisibilityReader(isVisible: $nativeSidebarVisible))
            }
            .badge(syncIssueReadyForPresentation != nil ? 1 : 0)
        }
        // Keep a single tab/navigation tree while display size and native bar placement change.
        .tabViewStyle(.sidebarAdaptable)
        .tint(darkAtlasBar ? .white : (nativeSidebarVisible ? Theme.sidebarSelectionTint : Theme.controlTint))
        .mapsakeSensoryFeedback(.selection, trigger: selectedTab)
        .onAppear {
            if !restoredLastSelectedTab {
                restoredLastSelectedTab = true
                selectedTab = AppTab(rawValue: lastSelectedTabRaw) ?? .atlas
            }
            refreshFriendBadge()
        }
        .onReceive(NotificationCenter.default.publisher(for: .friendFeedDidUpdate)) { _ in
            refreshFriendBadge()
        }
        .onReceive(NotificationCenter.default.publisher(for: .openGlobalSearch)) { _ in
            showGlobalSearch = true
        }
        .onChange(of: selectedTab) { _, tab in
            lastSelectedTabRaw = tab.rawValue
            refreshFriendBadge()
        }
        .overlayPreferenceValue(TourAnchorKey.self) { anchors in
            tourOverlay(anchors: anchors)
        }
    }

    /// Reserve layout space above the entire native tab/navigation container. Insets
    /// outside NavigationStack can overlap its toolbar; wrapping individual tab pages
    /// instead overlaps iPad's floating top tab strip. Keep the warning outside both.
    private func withSyncWarning<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            if let issue = syncBannerIssue {
                SyncWarningBanner(
                    issue: issue,
                    openDetails: { showSyncDetails = true },
                    dismiss: { dismissedSyncIssue = issue.fingerprint }
                )
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(.snappy, value: syncBannerIssue?.fingerprint)
    }

    private func refreshFriendBadge() {
        if selectedTab == .friends {
            FriendFeedStore.markAllSeen()
            unreadFriendPlaces = 0
        } else {
            unreadFriendPlaces = FriendFeedStore.unreadPlaceCount()
        }
    }

    private var syncBannerIssue: DataSyncIssue? {
        #if DEBUG || BENCH
        if BenchMode.isUIBench {
            // Onboarding is suppressed rather than completed in UI benchmarks. Permit the banner
            // only when a test explicitly requested a sync fixture; every performance scenario
            // remains unchanged and warning-free.
            guard UserDefaults.standard.string(forKey: "syncIssueFixture") != nil,
                  !showLaunch, whatsNewRelease == nil else { return nil }
        } else {
            guard !showLaunch, hasOnboarded, whatsNewRelease == nil else { return nil }
        }
        #else
        guard !showLaunch, hasOnboarded, whatsNewRelease == nil else { return nil }
        #endif
        guard SyncWarningState.shouldPresent(
            issue: syncIssueReadyForPresentation,
            dismissedFingerprint: dismissedSyncIssue
        ) else { return nil }
        return syncIssueReadyForPresentation
    }

    // MARK: New-user feature tour

    @ViewBuilder
    private func tourOverlay(anchors: [TourAnchorID: Anchor<CGRect>]) -> some View {
        if let step = tourStep, !tourSteps.isEmpty {
            GeometryReader { proxy in
                TourOverlayView(steps: tourSteps, index: step, anchors: anchors, proxy: proxy,
                                accent: appState.accent(for: .visited),
                                onAdvance: { advanceTour() }, onFinish: { finishTour() })
            }
            .transition(.opacity)
        }
    }

    /// Start the tour if a new user is ready (onboarded, launch finished, no import in the way) or
    /// the Settings "Take the tour" row asked for it explicitly.
    private func startTourIfReady() {
        guard tourStep == nil, hasOnboarded, !showLaunch, !importer.presented, !importer.showsPill else { return }
        let explicit = appState.startTourRequested
        guard explicit || (appState.tourPending && !appState.tourSeen) else { return }
        appState.startTourRequested = false
        appState.tourPending = false
        tourSteps = FeatureTour.steps(hasPlaces: !marks.marks.isEmpty, movementEnabled: appState.movementEnabled)
        selectedTab = tourSteps[0].tab
        withAnimation(.easeInOut(duration: 0.3)) { tourStep = 0 }
        Log.app.info("Feature tour started (\(self.tourSteps.count) steps)")
    }

    private func advanceTour() {
        guard let s = tourStep else { return }
        guard s + 1 < tourSteps.count else { finishTour(); return }
        let next = s + 1
        withAnimation(.snappy) { selectedTab = tourSteps[next].tab }
        tourStep = next
        Log.app.debug("Feature tour → step \(next)")
    }

    private func finishTour() {
        appState.tourSeen = true
        appState.tourPending = false
        appState.startTourRequested = false
        withAnimation(.easeInOut(duration: 0.3)) { tourStep = nil }
        withAnimation(.snappy) { selectedTab = .atlas }
        Log.app.info("Feature tour finished")
    }

    /// Ensure a single local profile exists, then configure the mark controller.
    private func bootstrap() {
        PerfStore.shared.markLaunch("bootstrapStart")
        #if DEBUG
        // These deterministic checks are developer tools, not launch work. The Constellations
        // planner deliberately exercises the gazetteer and can take close to a second on a warm,
        // debug-attached phone. Run them only when explicitly requested with -runFixtureChecks.
        if ProcessInfo.processInfo.arguments.contains("-runFixtureChecks") {
            TravelDNA.runFixtureChecks()
            ConstellationFixtures.runSelfCheck()
        }
        // Headless sky verification: seed fixture stores, optionally open the sky / replay charting.
        ConstellationFixtures.seedStoresIfRequested()
        if UserDefaults.standard.bool(forKey: "constellation") {
            debugShowConstellation = true
            if UserDefaults.standard.bool(forKey: "constellationReplay") {
                constellations.runFixtureReplay()
            }
        }
        #endif
        #if DEBUG || BENCH
        // UI benchmark lane: seed the deterministic fixture world before marks configure, so the
        // first launch after install measures a realistic populated app.
        BenchMode.seedForUIBenchIfNeeded(context: context)
        #endif
        reconcilePreferredProfile(createIfMissing: true)
        ConfigurationSyncCoordinator.shared.configure(context: context, appState: appState)
        MovementCoordinator.shared.foreground()
        #if DEBUG || BENCH
        // The retained stress store includes a synced configuration snapshot, which is applied
        // after launch arguments and can legitimately restore Photo Pins to off. This journey is
        // specifically the reported "visible photo dots over an excluded region" state, so pin
        // the runtime value after configuration has loaded. Simulator fixtures never run in a
        // release archive or against a physical device's data.
        #if targetEnvironment(simulator)
        if BenchMode.isUIBench,
           BenchMode.uiScenario.hasPrefix("atlas.photoExclusion") {
            appState.showPhotoPins = true
        }
        #endif
        #endif
        if ICloudSyncRepair.reannounceManualPlacesIfNeeded(in: context) > 0 {
            marks.reload(deduplicating: false)
            republishMyMapIfShared()
        }
        PerfStore.shared.markLaunch("marksConfigured")
        startTestImportPurge()   // drop expired test imports now + poll (scenePhase doesn't fire on cold launch)
        reviewBaselineCountries = markedCountryCount   // existing marks at launch don't count as a scratch-off
        recordMeaningfulReturn()
        Friend.dedupe(in: context)   // clean up any duplicate friend rows from an add/poll race
        CountryGeometryStore.shared.loadIfNeeded()
        PerfStore.shared.markLaunch("geometryLoaded")
        // The splash completion schedules the first companion export.
        drainShareInbox()
        MetricsService.shared.start()
        PerformanceMonitor.shared.start()
        BackgroundSyncService.shared.schedule()
        drainIncomingShares()
        // Background sync, friend polling, and stamp reconciliation begin when the splash leaves.
        // `onChange(of: scenePhase)` does not fire for the initial active phase, so showLaunch's
        // completion handler owns this cold-launch path.
        // New-user tour baseline: don't surprise an existing (already-onboarded) user with the tour on
        // the first launch that has this feature; mark it seen for them. Genuinely new users stay unseen.
        if UserDefaults.standard.object(forKey: "tour.seen") == nil { appState.tourSeen = hasOnboarded }
        startTourIfReady()
        PerfStore.shared.markLaunch("firstInteractive")
        #if DEBUG || BENCH
        if BenchMode.isUIBench {
            // Surface the bench.atlasReady marker once MapKit has presented the Atlas content, so
            // populated UI benchmarks wait on real readiness instead of a fixed sleep. The empty
            // Atlas fixture has no overlays for MapKit to render, so bootstrap completion itself
            // is its truthful readiness boundary.
            Task { @MainActor in
                if BenchMode.uiDataProfile == .empty {
                    benchAtlasReady = true
                    return
                }
                while !PerfStore.shared.hasLaunchMilestone("atlasContentRendered") {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                benchAtlasReady = true
            }
        }
        #endif
        Log.app.info("Bootstrap complete: \(marks.marks.count) marks loaded")
    }

    private var canPresentPrompt: Bool {
        prompts.isWaiting && scenePhase == .active && !showLaunch && hasOnboarded
            && !appLock.isLocked && whatsNewRelease == nil && !showAchievementCelebration
            && tourStep == nil && !importer.presented
    }

    private func presentNextPrompt() async {
        guard canPresentPrompt else { return }
        // SwiftUI resets the alert binding before UIKit finishes dismissing it.
        // Wait for the presenter before opening another alert or the import cover.
        repeat {
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            guard !Task.isCancelled, canPresentPrompt else { return }
        } while !presenterAvailable

        if let request = prompts.resume {
            prompts.resume = nil
            if importer.model == nil, resumeCheckpoint(request.checkpoint, startOver: request.startOver) { return }
        }
        if importer.model != nil { prompts.checkpoint = nil }
        prompts.presentNext()
    }

    private func resumeCheckpoint(_ checkpoint: ImportCheckpointManifest, startOver: Bool) -> Bool {
        let kind = checkpoint.kind
        let source: ImportSource
        switch kind {
        case .photos: source = .photos
        case .immich: source = .immich
        case .yandex:
            guard let selection = try? JSONDecoder().decode(YandexDiskSelection.self, from: Data(checkpoint.sourceIdentity.utf8)) else { return false }
            source = .yandexDisk(selection)
        }
        let repository = ImportCheckpointRepository.shared
        if startOver {
            guard repository.clear(ifMatching: checkpoint) else { return false }
        } else {
            guard repository.pending == checkpoint else { return false }
        }
        importer.start(source)
        Log.imports.info("Import checkpoint prompt: \(startOver ? "start over" : "continue", privacy: .public) \(kind.rawValue, privacy: .public)")
        return true
    }

    /// Snapshot of data-scale counts for the performance dataset (the inputs that drive render +
    /// import cost). Refreshed at bootstrap and whenever marks change.
    private static func dataCounts(marks: MarkController) -> [String: Int] {
        // NB: deliberately does NOT load the photo-metadata cache here — that decode is heavy and this
        // runs on the main thread (bootstrap + every widgetSignature change). The photo count is warmed
        // off the main thread once at bootstrap (see `warmPhotoCacheCount`).
        [
            "placeMarks": marks.marks.count,
            "countries": marks.marks.filter { $0.kind == .country }.count,
            "regions": marks.marks.filter { $0.kind == .region }.count,
            "cities": marks.marks.filter { $0.kind == .city }.count,
            "airports": marks.marks.filter { $0.kind == .airport }.count,
        ]
    }

    /// Warm the photo-metadata cache OFF the main thread (a tens-of-thousands-asset decode) and record
    /// its size, so neither this nor any later `PhotoMetadataStore.load()` blocks the main thread.
    /// Also pre-decode the 8MP Earth daymap off-main so the first SceneKit globe / satellite canvas
    /// doesn't decode it on the main thread.
    private static func warmPhotoCacheCount() {
        Task.detached(priority: .utility) {
            let n = PhotoMetadataStore.load().count
            PerfStore.shared.updateDataCounts(["photoCacheAssets": n])
            _ = GlobeTextureRenderer.earthDaymap   // force the daymap decode off the main thread
        }
    }

    /// Union newly eligible source metadata into the active generation, then recompute the derived
    /// equal-area snapshot off the main actor. Deletions never subtract existing origins.
    private func refreshMaplightFromSources() async {
        guard let profileID = marks.profile?.id else { return }
        _ = await MaplightRepository.discoverFromPhotoCache(
            context: context, profileID: profileID, generationID: appState.maplightGenerationID)
        await refreshMaplightCoverage()
    }

    private func refreshMaplightCoverage() async {
        guard let profileID = marks.profile?.id else { return }
        let generation = appState.maplightGenerationID
        let radius = appState.maplightRadius
        let photoOrigins = MaplightRepository.origins(
            chunks: maplightChunks, profileID: profileID, generationID: generation)
        let source = PassportInsightSource(rawValue: insightSourceRaw) ?? .both
        let origins = MaplightInsightOrigins.selected(
            photoOrigins: photoOrigins, marks: marks.marks, source: source)
        let snapshot = await Task.detached(priority: .utility) {
            MaplightCoverageEngine.calculate(
                origins: origins, generationID: generation, radius: radius)
        }.value
        MaplightSnapshotStore.save(snapshot)
        scheduleExport()
    }

    /// Resolve the user's one established identity after CloudKit imports profiles created on
    /// other devices. The synced Friends recovery code anchors the choice; a stable fallback keeps
    /// devices aligned even before iCloud Keychain is available.
    private func reconcilePreferredProfile(createIfMissing: Bool) {
        var candidates = profiles
        var selected = Profile.preferred(
            in: candidates,
            recoveredShareCode: FriendSharing.recoveredShareCode
        )
        if selected == nil, createIfMissing {
            let profile = Profile()
            context.insert(profile)
            candidates.append(profile)
            selected = profile
        }
        guard let selected else { return }

        if Profile.normalizeActive(selected, among: candidates) {
            context.saveLogging()
            Log.profile.info("Normalized active profile after cross-device merge")
        }
        guard marks.profile?.id != selected.id else { return }
        marks.configure(context: context, profile: selected)
        Log.profile.info("Selected synced profile")
    }

    /// `@Query` has no guaranteed order. Include every identity-bearing field so a late CloudKit
    /// import re-runs selection without reacting to unrelated mark relationship changes.
    private var profileSelectionSignature: String {
        profiles.map { profile in
            [
                profile.id.uuidString,
                profile.shareCode ?? "",
                profile.publicShareId ?? "",
                profile.isPublicShareOn ? "1" : "0",
                profile.isActive ? "1" : "0",
                profile.displayName,
                String(profile.avatarData?.count ?? 0),
                profile.homeName ?? "",
            ].joined(separator: "|")
        }.sorted().joined(separator: "\n")
    }

    /// Changes when marks, colors, or count settings change — drives widget refresh.
    private var widgetSignature: String {
        let newestChunk = maplightChunks
            .filter { $0.generationID == appState.maplightGenerationID }
            .map(\.updatedAt).max()?.timeIntervalSince1970 ?? 0
        let explorerCalculatedAt =
            AchievementExplorerSnapshotStore.load()?.calculatedAt.timeIntervalSince1970 ?? 0
        return "\(CrossPlatformExperienceProjection.presentationVersion)|\(marks.revision)|\(marks.marks.count)|\(appState.colorSignature)|\(appState.countSignature)"
            + "|\(appState.maplightRadius.rawValue)|\(appState.maplightGenerationID)|\(newestChunk)"
            + "|\(maplightInsightSignature)|\(explorerCalculatedAt)|\(savedTripSignature)"
    }

    /// Watch and widget journeys include user-authored split/title/date sidecars. Observe a stable
    /// presentation signature so editing a trip refreshes companions even when no PlaceMark changed.
    private var savedTripSignature: String {
        savedTrips.trips.map { trip in
            [
                trip.id.uuidString,
                String(trip.updatedAt.timeIntervalSinceReferenceDate),
                trip.title,
                String(trip.startDate?.timeIntervalSinceReferenceDate ?? 0),
                String(trip.endDate?.timeIntervalSinceReferenceDate ?? 0),
                trip.isHiddenFromHistory ? "hidden" : "visible",
                trip.independentDates == true ? "independent" : "derived",
                trip.stopIDs.map(\.uuidString).joined(separator: ","),
                (trip.excludedStopIDs ?? []).map(\.uuidString).joined(separator: ","),
            ].joined(separator: "|")
        }.sorted().joined(separator: "\n")
    }

    private var maplightInsightSignature: Int {
        var hash = Hasher()
        hash.combine(insightSourceRaw)
        hash.combine(marks.revision)
        return hash.finalize()
    }
}

#Preview {
    RootView()
}
