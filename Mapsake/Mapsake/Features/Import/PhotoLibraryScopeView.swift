//
//  PhotoLibraryScopeView.swift
//  Mapsake
//
//  Select the whole Apple Photos library or one or more albums before importing. Album
//  identifiers stay on this device because PhotoKit does not provide portable album identities.
//

import SwiftUI
import Photos
import PhotosUI
import UIKit
import OSLog

enum PhotoLibraryScopePurpose: Equatable {
    case importPhotos
    case automationSettings
}

struct PhotoLibraryScopeView: View {
    @Environment(AppState.self) private var appState
    @Environment(ImportCoordinator.self) private var importer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    let purpose: PhotoLibraryScopePurpose
    @State private var baseline = PhotoLibraryScopeStore.configuration()
    @State private var draft = PhotoLibraryScopeStore.configuration()
    @State private var pendingAction: PendingAction?
    @State private var permission: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var validationMessage: String?
    @State private var showsLimitedPicker = false

    private enum PendingAction: Equatable { case save, importPhotos }

    private var selectedAlbumBinding: Binding<[PhotoAlbumReference]> {
        Binding(get: { draft.albums }, set: { draft.albums = $0 })
    }

    private var hasIndexedApplePhotos: Bool {
        PhotoMetadataStore.load().keys.contains {
            !PhotoMetadataStore.isImmich($0) && !PhotoMetadataStore.isDrive($0)
        }
    }

    private var selectionIsValid: Bool {
        draft.mode == .entireLibrary || !draft.albums.isEmpty
    }

    var body: some View {
        List {
            Section {
                Picker("Photos to include", selection: $draft.mode) {
                    Text("Entire Library").tag(PhotoLibraryScopeMode.entireLibrary)
                    Text("Selected Albums").tag(PhotoLibraryScopeMode.selectedAlbums)
                }
                .pickerStyle(.segmented)

                if draft.mode == .selectedAlbums {
                    NavigationLink {
                        PhotoAlbumPickerView(selection: selectedAlbumBinding)
                    } label: {
                        LabeledContent("Albums", value: PhotoLibraryScopeStore.summary(draft))
                    }
                    .accessibilityIdentifier("photos.scope.albums")
                }
            } header: {
                Text("Photos to include")
            } footer: {
                Text("Entire Library includes every photo you can access. Selected Albums limits both manual imports and automatic updates to the albums you choose.")
            }

            Section {
                Label("This selection is stored only on this device.", systemImage: "iphone")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                LabeledContent("Photos access", value: accessDescription)
                    .accessibilityIdentifier("photos.scope.access")
                if permission == .limited {
                    Label("Photos access is limited. Mapsake can only scan items you allowed in Photos.",
                          systemImage: "photo.badge.exclamationmark")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("Choose accessible photos") { showsLimitedPicker = true }
                        .accessibilityIdentifier("photos.scope.limitedPicker")
                }
                if permission != .notDetermined {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .accessibilityIdentifier("photos.scope.settings")
                }
            } footer: {
                Text("iOS controls photo access separately from your album selection. To include every photo, choose Full Access in Settings. Changing access does not erase your recorded places.")
            }

            if purpose == .importPhotos {
                Section {
                    Button {
                        prepare(.importPhotos)
                    } label: {
                        Label("Import from Photos", systemImage: "photo.on.rectangle.angled")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.controlTint)
                    .foregroundStyle(Theme.controlForeground)
                    .disabled(!selectionIsValid)
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("photos.scope.import")
                }
            }
        }
        .navigationTitle("Photos")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsLimitedPicker) {
            LimitedPhotoAccessPicker {
                showsLimitedPicker = false
                Task { await refreshAccess() }
            }
        }
        .toolbar {
            if purpose == .automationSettings {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { prepare(.save) }
                        .disabled(!selectionIsValid)
                }
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            if permission == .notDetermined {
                permission = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            }
            await refreshAccess()
        }
        .confirmationDialog("Update photo selection?", isPresented: Binding(
            get: { pendingAction != nil },
            set: { if !$0 { pendingAction = nil } }
        ), titleVisibility: .visible) {
            Button("Use for future imports") { apply(.futureImportsOnly) }
            Button("Rebuild from this selection") { apply(.rebuild) }
            Button("Cancel", role: .cancel) { pendingAction = nil }
        } message: {
            Text("Choose whether existing photo results stay on your map or Mapsake rebuilds its local photo index from this selection.")
        }
        .alert("Photos", isPresented: Binding(
            get: { validationMessage != nil },
            set: { if !$0 { validationMessage = nil } }
        )) {
            Button("OK") { validationMessage = nil }
        } message: {
            Text(validationMessage ?? "")
        }
    }

    private var accessDescription: String {
        switch PhotoAccessLevel(permission) {
        case .full: String(localized: "Full access")
        case .limited: String(localized: "Limited access")
        case .none: String(localized: "No access")
        }
    }

    private func refreshAccess() async {
        permission = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        // Refresh source visibility only. Never apply a new album scope, clear a scan watermark,
        // rebuild the photo index or start an import just because the system picker returned.
        await PhotoAccessSnapshotStore.refresh()
    }

    private func prepare(_ action: PendingAction) {
        guard selectionIsValid else {
            validationMessage = String(localized: "Choose at least one album.")
            return
        }
        let normalized = draft.normalized
        guard normalized != baseline.normalized else {
            finish(action: action, behavior: nil)
            return
        }
        if hasIndexedApplePhotos {
            pendingAction = action
        } else {
            finish(action: action, behavior: .rebuild)
        }
    }

    private func apply(_ behavior: PhotoLibraryScopeChangeBehavior) {
        guard let action = pendingAction else { return }
        pendingAction = nil
        finish(action: action, behavior: behavior)
    }

    private func finish(action: PendingAction, behavior: PhotoLibraryScopeChangeBehavior?) {
        if let behavior {
            let requiresRescan = PhotoLibraryScopeStore.apply(draft, behavior: behavior)
            if requiresRescan { ScannedAssetsStore.reset() }
            baseline = draft.normalized
        }
        let shouldImport = action == .importPhotos || (behavior == .rebuild && hasIndexedApplePhotos)
        if shouldImport {
            Log.imports.info("Starting Photos import from scope editor")
            importer.start(.photos)
        } else {
            dismiss()
        }
    }
}

private struct PhotoAlbumOption: Identifiable, Sendable {
    let id: String
    let title: String
    let photoCount: Int
    let coverAssetID: String?
}

private struct PhotoAlbumPickerView: View {
    @Binding var selection: [PhotoAlbumReference]
    @State private var albums: [PhotoAlbumOption] = []
    @State private var loading = true
    @State private var search = ""

    private var selectedIDs: Set<String> { Set(selection.map(\.id)) }
    private var filtered: [PhotoAlbumOption] {
        guard !search.isEmpty else { return albums }
        return albums.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        Group {
            if loading {
                ProgressView("Loading albums…")
            } else if albums.isEmpty {
                ContentUnavailableView("No albums found", systemImage: "rectangle.stack.badge.minus",
                                       description: Text("Create an album in Photos, then return here to select it."))
            } else {
                List {
                    Section {
                        ForEach(filtered) { album in
                            Button { toggle(album) } label: {
                                HStack(spacing: 12) {
                                    PhotoAlbumThumbnail(assetID: album.coverAssetID)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(album.title).foregroundStyle(.primary)
                                        Text("\(album.photoCount) photos")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if selectedIDs.contains(album.id) {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.orange)
                                    }
                                }
                            }
                            .accessibilityIdentifier("photos.album.\(album.id)")
                        }
                    } footer: {
                        Text("A photo in more than one selected album is imported only once.")
                    }
                }
            }
        }
        .navigationTitle("Select Albums")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "Search albums")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Clear") { selection = [] }
                    .disabled(selection.isEmpty)
                Button("Select All") {
                    selection = albums.map { PhotoAlbumReference(id: $0.id, title: $0.title) }
                }
            }
        }
        .task {
            albums = await Self.loadAlbums()
            refreshUnavailableSelections()
            loading = false
        }
    }

    private func toggle(_ album: PhotoAlbumOption) {
        if let index = selection.firstIndex(where: { $0.id == album.id }) {
            selection.remove(at: index)
        } else {
            selection.append(PhotoAlbumReference(id: album.id, title: album.title))
        }
    }

    /// Preserve a previously selected album that PhotoKit cannot currently resolve (for example,
    /// while an iCloud album is unavailable) so merely opening this page can never narrow scope.
    private func refreshUnavailableSelections() {
        let known = Set(albums.map(\.id))
        let unavailable = selection.filter { !known.contains($0.id) }.map {
            PhotoAlbumOption(id: $0.id,
                             title: String.localizedStringWithFormat(
                                String(localized: "%@ (unavailable)"), $0.title),
                             photoCount: 0,
                             coverAssetID: nil)
        }
        albums.append(contentsOf: unavailable)
    }

    private nonisolated static func loadAlbums() async -> [PhotoAlbumOption] {
        await Task.detached(priority: .userInitiated) {
            let options = PHFetchOptions()
            // PhotoKit otherwise omits images copied to the device through Finder/iTunes.
            options.includeAssetSourceTypes = [.typeUserLibrary, .typeiTunesSynced]
            options.includeHiddenAssets = false
            var found: [String: PhotoAlbumOption] = [:]
            func append(_ result: PHFetchResult<PHAssetCollection>) {
                result.enumerateObjects { collection, _, _ in
                    guard let title = collection.localizedTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !title.isEmpty else { return }
                    let assets = PHAsset.fetchAssets(in: collection, options: options)
                    guard assets.count > 0 else { return }
                    found[collection.localIdentifier] = PhotoAlbumOption(
                        id: collection.localIdentifier,
                        title: title,
                        photoCount: assets.count,
                        coverAssetID: assets.lastObject?.localIdentifier
                    )
                }
            }
            append(PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil))
            append(PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .any, options: nil))
            return found.values.sorted {
                $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        }.value
    }
}

private struct PhotoAlbumThumbnail: View {
    let assetID: String?
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "photo.on.rectangle.angled")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 50, height: 50)
        .background(.quaternary)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: assetID) { image = await loadImage() }
    }

    private func loadImage() async -> UIImage? {
        guard let assetID,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else {
            return nil
        }
        return await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 120, height: 120),
                contentMode: .aspectFill,
                options: options
            ) { result, info in
                // PhotoKit may deliver a quick degraded thumbnail before the requested image.
                // Waiting for the final callback also guarantees this continuation resumes once.
                if info?[PHImageResultIsDegradedKey] as? Bool == true { return }
                continuation.resume(returning: result)
            }
        }
    }
}
