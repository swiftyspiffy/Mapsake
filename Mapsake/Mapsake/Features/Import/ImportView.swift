//
//  ImportView.swift
//  Mapsake
//
//  Drives the import celebration flow: importing → review → reveal → celebrate.
//

import SwiftUI
import SwiftData
import UIKit
import OSLog

struct ImportView: View {
    @Environment(\.modelContext) private var context
    @Environment(MarkController.self) private var marks
    @Environment(AppState.self) private var appState
    @Bindable var model: ImportModel
    /// Owns the model's lifetime so the run survives minimizing; nil only in legacy/preview use.
    var coordinator: ImportCoordinator? = nil

    @State private var standaloneAirbnbMethod: AirbnbListingLookup.Method?
    @State private var standaloneAirbnbPlaces: [Int: GazetteerPlace]?
    @State private var showSyncPrompt = false
    @AppStorage("firstMap.awaitingSave") private var awaitingFirstSave = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            content
                .animation(.easeInOut(duration: 0.35), value: model.phase)
                .animation(.easeInOut(duration: 0.35), value: model.awaitingTestConfirm)
        }
        // The model is started by the coordinator (so it keeps running when minimized); only a
        // standalone (no-coordinator) use needs to kick it off here.
        .task { if coordinator == nil, model.phase == .idle { await model.start() } }
        .task(id: standaloneAirbnbMethod) {
            if coordinator == nil, let standaloneAirbnbMethod {
                await model.locateAirbnbStays(using: standaloneAirbnbMethod)
            }
        }
        .task(id: standaloneAirbnbPlaces) {
            if coordinator == nil, let standaloneAirbnbPlaces {
                await model.reviewAirbnbStays(manual: standaloneAirbnbPlaces)
            }
        }
        // After a successful import from a background-syncable source whose sync is off, offer to
        // turn on automatic background updates (the same toggle as Record's automation button).
        .alert("Keep your map up to date?", isPresented: $showSyncPrompt) {
            Button("Turn on automatic sync") { enableBackgroundSync(); finish() }
            Button("Not now", role: .cancel) { finish() }
        } message: {
            Text("Automatically add new places from \(syncPromptLabel ?? String(localized: "this source")) in the background, so your map stays current without importing again. You can change this any time in Record.")
        }
        // The whole cover is a deliberate black cinematic design; force dark so system pieces
        // (ContentUnavailableView, sheets, secondary text) never render light-on-black.
        .preferredColorScheme(.dark)
    }

    /// Close = tear down the import (cancel if still running). Finish = end normally.
    private func close() {
        if case .templatedBatch = model.source {
            coordinator?.returnToBatch()
        } else {
            coordinator?.cancel()
        }
    }
    private func finish() { coordinator?.finish() }

    /// The source name to offer background sync for, or nil if this source can't background-sync or
    /// already has it on. Only Photos, Immich, and Nomads run in the background.
    private var syncPromptLabel: String? {
        switch model.source {
        case .photos: SyncSettings.photosEnabled ? nil : "Photos"
        case .immich: SyncSettings.immichEnabled ? nil : "Immich"
        case .nomadList: SyncSettings.nomadsEnabled ? nil : "Nomads"
        default: nil
        }
    }

    /// End the import, but first offer to enable background sync when it makes sense.
    private func finishOrPromptSync() {
        if !awaitingFirstSave, syncPromptLabel != nil {
            Log.imports.info("Offering background sync after import from \(model.source.title, privacy: .public)")
            showSyncPrompt = true
        } else {
            finish()
        }
    }

    private func enableBackgroundSync() {
        switch model.source {
        case .photos: SyncSettings.photosEnabled = true
        case .immich: SyncSettings.immichEnabled = true
        case .nomadList: SyncSettings.nomadsEnabled = true
        default: break
        }
        Log.imports.info("Background sync enabled for \(model.source.title, privacy: .public) from post-import prompt")
    }

    @ViewBuilder
    private var content: some View {
        if model.awaitingTestConfirm {
            // "Test imports" (Advanced) is on: confirm before scanning, since these marks auto-remove
            // after 10 minutes. Shown inside the cover so it works from every import entry point.
            testConfirmCard
        } else {
            phaseContent
        }
    }

    /// A confirmation shown when the Advanced "Test imports" toggle is on, before the scan begins.
    private var testConfirmCard: some View {
        VStack(spacing: 20) {
            Image(systemName: "testtube.2")
                .font(.system(size: 44)).foregroundStyle(.orange)
            Text("Test imports is on").font(.title2.bold()).foregroundStyle(.white)
            Text("Test imports is on, so anything added from \(model.source.title) will be removed automatically after 10 minutes. Import anyway?")
                .font(.callout).foregroundStyle(.white.opacity(0.8))
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button { close() } label: {
                    Text("Cancel").frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.bordered).tint(.white)
                Button { coordinator?.confirmTestImport() } label: {
                    Text("Import").frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent).tint(Theme.controlTint)
                .foregroundStyle(Theme.controlForeground)
            }
            .padding(.top, 4)
        }
        .padding(28)
        .frame(maxWidth: 360)
        .padding()
    }

    private var phaseContent: some View {
        Group {
            switch model.phase {
            case .idle, .requesting:
                ImportProgressView(model: model, onClose: { close() }, onMinimize: minimizeAction)

            case .importing:
                ImportProgressView(model: model, onClose: { close() }, onMinimize: minimizeAction)

            case .airbnbChoice:
                if let archive = model.airbnbArchive {
                    AirbnbLocationChoice(archive: archive, choose: { method in
                        if let coordinator { coordinator.locateAirbnbStays(for: model, using: method) }
                        else { standaloneAirbnbMethod = method }
                    }, cancel: close)
                }

            case .airbnbMissing:
                if let matches = model.airbnbMatches {
                    AirbnbMissingLocations(matches: matches, review: { manual in
                        if let coordinator { coordinator.reviewAirbnbStays(for: model, manual: manual) }
                        else { standaloneAirbnbPlaces = manual }
                    }, cancel: close)
                }

            case .review:
                ImportReviewView(model: model, onReveal: {
                    model.commit(into: marks, context: context, appState: appState)
                    if model.phase == .review {
                        if model.routesOnlyBackupReview { finishOrPromptSync() }
                        else { withAnimation { model.phase = .reveal } }
                    }
                }, onClose: { close() })
                    .task { model.prepareBackupMergePreview(existing: marks.marks) }

            case .reveal:
                ScratchRevealView(
                    visitedCountries: marks.countryCodes(status: .visited),
                    onComplete: { withAnimation { model.phase = .celebrate } },
                    onClose: { finishOrPromptSync() }
                )

            case .celebrate:
                CelebrateView(model: model, onClose: { finishOrPromptSync() })

            case .denied:
                unavailable("Photos access needed", "lock.fill",
                            "Allow photo access in Settings to build your map.", showSettings: true, alternatives: true)
            case .empty:
                if model.photosAllCaughtUp {
                    // Not broken: the whole library is already on the map and the incremental scan
                    // found nothing new. Say so, and offer a full re-scan as an escape hatch.
                    caughtUp()
                } else {
                    unavailable("No located places", "mappin.slash",
                                "We couldn't find any media with location data to import.", alternatives: model.source == .photos)
                        .task { model.reconcileEmptySnapshot(into: marks, context: context) }
                }
            case .error:
                unavailable("Couldn't import", "exclamationmark.triangle",
                            model.errorText ?? String(localized: "Something went wrong."))
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.98)))
    }

    /// Minimize only while the long scan is running (other phases are interactive).
    private var minimizeAction: (() -> Void)? {
        guard let coordinator, model.phase == .importing || model.phase == .requesting else { return nil }
        if case .airbnb = model.source, model.progress == 0 { return nil }
        return { coordinator.minimize() }
    }

    /// Shown when a Photos import finds nothing new because the whole library is already on the
    /// map (distinct from the true "no geotagged media" empty state). Offers a forced full re-scan.
    private func caughtUp() -> some View {
        VStack(spacing: 8) {
            ContentUnavailableView(
                "You're all caught up",
                systemImage: "checkmark.circle",
                description: Text("Every located photo is already on your map. New photos are added automatically.")
            )
            Button("Re-scan all photos") { coordinator?.rescanPhotos() }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Theme.controlForeground)
            Button("Close") { finish() }.padding(.bottom)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func unavailable(_ title: String, _ icon: String, _ message: String,
                             showSettings: Bool = false, alternatives: Bool = false) -> some View {
        VStack(spacing: 8) {
            ContentUnavailableView(title, systemImage: icon, description: Text(message))
            if showSettings {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Theme.controlForeground)
            }
            if alternatives {
                Button("Add a place") {
                    appState.afterCover = .addPlace
                    finish()
                }.buttonStyle(.bordered)
                Button("Try another import") {
                    appState.afterCover = .otherSources
                    finish()
                }.buttonStyle(.bordered)
            }
            Button("Close") { finish() }.padding(.bottom)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Appears once per ZIP, only after its local reservations have been validated.
/// Both buttons are explicit choices. Nothing is preselected or saved for later imports.
private struct AirbnbLocationChoice: View {
    let archive: AirbnbParser.Archive
    let choose: (AirbnbListingLookup.Method) -> Void
    let cancel: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                ServiceIcon("logo_airbnb").frame(width: 50, height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(spacing: 8) {
                    Text("How should Mapsake locate your stays?")
                        .font(.title2.bold())
                    Text("Confirmed stays \(archive.stays.count) · Search matches \(archive.searchMatchCount)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.orange)
                    if archive.searchHistoryTruncated {
                        Text("Your Excel file contains only part of your search history. A JSON or HTML export may match more stays offline.")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
                .multilineTextAlignment(.center)
                .padding(.bottom, 4)

                option(.online, icon: "globe", title: String(localized: "Look up listings on Airbnb"),
                       detail: String(localized: "Send listing IDs to Airbnb for approximate locations. Your ZIP and dates stay on this device. If a lookup fails, Mapsake uses your search history."))
                option(.offline, icon: "lock.shield", title: String(localized: "Use search history only"),
                       detail: String(localized: "Match stay dates to searches in your ZIP without contacting Airbnb. Some stays may be missed or placed incorrectly."))
                Button("Cancel", role: .cancel, action: cancel)
                    .foregroundStyle(.white)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("import.airbnb.cancel")
            }
            .foregroundStyle(.white)
            .frame(maxWidth: 500)
            .padding(22)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .background(RadialGradient(colors: [.orange.opacity(0.16), .black],
                                   center: .top, startRadius: 0, endRadius: 400).ignoresSafeArea())
    }

    private func option(_ method: AirbnbListingLookup.Method, icon: String,
                        title: String, detail: String) -> some View {
        Button { choose(method) } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    Image(systemName: icon).foregroundStyle(.orange).accessibilityHidden(true)
                    Text(title).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.caption.bold())
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                }
                Text(detail).font(.subheadline).foregroundStyle(.white.opacity(0.8))
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(18)
            .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 18))
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressableSoft)
        .accessibilityIdentifier(method == .online ? "import.airbnb.online" : "import.airbnb.offline")
    }
}
