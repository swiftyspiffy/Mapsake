//
//  StampScanView.swift
//  Mapsake
//
//  The capture hub for the passport stamp scanner (presented as a sheet). First run shows the
//  explainer; then the user takes a photo (camera, iOS/iPadOS) or picks one from Photos. The image
//  is OCR'd (StampScanService) and matched (StampMatcher), then we push the review screen. Live
//  captures are saved into a dedicated "Mapsake Stamps" album and referenced like any Photos asset;
//  picked photos are referenced in place. We never copy bytes into our store.
//

import SwiftUI
import PhotosUI
#if canImport(Photos)
import Photos
#endif
import OSLog

struct StampScanView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @AppStorage("stampExplainerSeen") private var explainerSeen = false
    @State private var showExplainer = false
    @State private var showCamera = false
    @State private var showPhotosPicker = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var processing = false
    @State private var pendingReview: PendingReview?
    @State private var editingStamp: PassportStamp?
    @State private var errorMessage: String?
    /// A captured/picked image awaiting the rotate+crop step before OCR.
    @State private var pendingEdit: EditTask?

    /// An image to crop/rotate before processing, carrying how it was sourced.
    struct EditTask: Identifiable {
        let id = UUID()
        let image: UIImage
        let save: Bool            // true for a live capture (save to album), false for a picked photo
        let presetLocalID: String?
    }

    private var accent: Color { appState.accent }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                captureOptions
                if processing { processingOverlay }
            }
            .navigationTitle("Scan a stamp")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showExplainer = true } label: { Image(systemName: "info.circle") }
                        .accessibilityLabel("How stamps work")
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Cancel") { dismiss() } }
            }
            .navigationDestination(item: $pendingReview) { review in
                StampReviewView(review: review,
                                onConfirmed: { editingStamp = $0 },
                                onFinish: { dismiss() })
            }
            .navigationDestination(item: $editingStamp) { stamp in
                StampDetailView(stamp: stamp, isNew: true, onFinish: { dismiss() })
            }
        }
        .sheet(isPresented: $showExplainer) {
            StampExplainerView(onStart: explainerSeen ? nil : { explainerSeen = true })
        }
        #if !targetEnvironment(macCatalyst)
        .fullScreenCover(isPresented: $showCamera) {
            StampCameraPicker { image in
                showCamera = false
                if let image { pendingEdit = EditTask(image: image, save: true, presetLocalID: nil) }
            }
            .ignoresSafeArea()
        }
        #endif
        .fullScreenCover(item: $pendingEdit) { task in
            ImageEditView(image: task.image, onCancel: { pendingEdit = nil }) { edited in
                pendingEdit = nil
                Task { await process(edited, save: task.save, presetLocalID: task.presetLocalID) }
            }
            .environment(appState)
        }
        .photosPicker(isPresented: $showPhotosPicker, selection: $pickerItem,
                      matching: .images, photoLibrary: .shared())
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task { await processPicked(item) }
        }
        .alert("Couldn't scan that", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") {}
        } message: { Text(errorMessage ?? "") }
        .onAppear { if !explainerSeen { showExplainer = true } }
    }

    private var captureOptions: some View {
        VStack(spacing: 18) {
            Spacer()
            if let envelope = try? PersonalDraftStore.shared.load("editor.stamp.review"),
               let draft = try? JSONDecoder().decode(StampReviewDraft.self, from: envelope.payload),
               let image = UIImage(data: draft.image) {
                Button("Resume stamp review") {
                    pendingReview = PendingReview(image: image, match: draft.match, source: draft.source,
                        assetLocalID: draft.localID, assetCloudID: draft.cloudID)
                }.buttonStyle(.borderedProminent).foregroundStyle(Theme.controlForeground)
                    .accessibilityIdentifier("stamps.resumeReview")
            }
            Image(systemName: "doc.viewfinder")
                .font(.system(size: 54)).foregroundStyle(accent)
            Text("Add a stamp")
                .font(.title3.bold())
            Text("Take a photo of a stamp, or pick one from your library. We'll suggest the country.")
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal, 24)

            VStack(spacing: 12) {
                #if !targetEnvironment(macCatalyst)
                Button { showCamera = true } label: {
                    Label("Take a photo", systemImage: "camera.fill")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(Theme.controlTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .foregroundStyle(Theme.controlForeground)
                }
                .buttonStyle(.pressable)
                #endif
                Button { showPhotosPicker = true } label: {
                    Label("Choose from Photos", systemImage: "photo.on.rectangle")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.pressable)
            }
            .padding(.top, 8)
            Spacer()
        }
        .frame(maxWidth: 460).frame(maxWidth: .infinity)
        .padding(24)
    }

    private var processingOverlay: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView().controlSize(.large).tint(.white)
                Text("Reading the stamp…").font(.subheadline).foregroundStyle(.white)
            }
            .padding(24)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .environment(\.colorScheme, .dark)
        }
    }

    // MARK: Processing

    /// A picked Photos asset: load its image + keep its existing local identifier (no copy), then route
    /// through the rotate/crop editor before OCR.
    private func processPicked(_ item: PhotosPickerItem) async {
        processing = true
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else {
            processing = false
            errorMessage = String(localized: "That photo couldn't be loaded.")
            return
        }
        let localID = item.itemIdentifier   // the PHAsset localIdentifier (picker created with .shared())
        pickerItem = nil
        processing = false
        pendingEdit = EditTask(image: image, save: false, presetLocalID: localID)
    }

    /// OCR + match an image and push review. When `save` is true (a live capture) the image is first
    /// written to the Mapsake Stamps album so it becomes a referenceable Photos asset.
    private func process(_ image: UIImage, save: Bool, presetLocalID: String? = nil) async {
        processing = true
        defer { processing = false }

        var localID = presetLocalID
        var cloudID: String?
        #if !os(tvOS) && !APPCLIP && canImport(Photos)
        if save {
            localID = await StampPhotoSaver.save(image)
        }
        if let localID { cloudID = StampStore.cloudIdentifier(forLocalID: localID) }
        #endif

        let tokens = await StampScanService.recognizeText(in: image)
        let match = StampMatcher.match(tokens: tokens)
        Log.stamps.info("Scan produced \(match.candidates.count, privacy: .public) candidate(s)")
        pendingReview = PendingReview(image: image, match: match, source: .photos,
                                      assetLocalID: localID, assetCloudID: cloudID)
    }
}

/// Captured/picked stamp handed to the review screen. Hashable by id (UIImage/StampMatch aren't), so
/// it works with `navigationDestination(item:)`.
struct PendingReview: Identifiable, Hashable {
    let id = UUID()
    let image: UIImage
    let match: StampMatch
    let source: StampSource
    let assetLocalID: String?
    let assetCloudID: String?

    static func == (l: PendingReview, r: PendingReview) -> Bool { l.id == r.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

#if !targetEnvironment(macCatalyst)
/// A still-photo camera capture (iOS/iPadOS). Returns the captured image, or nil if cancelled.
struct StampCameraPicker: UIViewControllerRepresentable {
    let onCapture: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let vc = UIImagePickerController()
        vc.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onCapture: onCapture) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onCapture: (UIImage?) -> Void
        init(onCapture: @escaping (UIImage?) -> Void) { self.onCapture = onCapture }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onCapture(info[.originalImage] as? UIImage)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onCapture(nil) }
    }
}
#endif

#if !os(tvOS) && !APPCLIP && canImport(Photos)
/// Saves a captured stamp into a dedicated "Mapsake Stamps" album so it becomes a referenceable
/// Photos asset (the album keeps passport shots together rather than loose in the camera roll).
enum StampPhotoSaver {
    static let albumName = "Mapsake Stamps"

    /// Save the image into the named album; returns its new PHAsset localIdentifier (nil if denied /
    /// failed). Used for scanned stamps ("Mapsake Stamps") and passport pages ("Mapsake Passports").
    static func save(_ image: UIImage, album albumName: String = albumName) async -> String? {
        guard await ensureAuthorized() else {
            Log.stamps.error("Photo save: Photos write not authorized")
            return nil
        }
        let album = await ensureAlbum(albumName)
        return await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
            var placeholder: PHObjectPlaceholder?
            PHPhotoLibrary.shared().performChanges {
                let req = PHAssetChangeRequest.creationRequestForAsset(from: image)
                placeholder = req.placeholderForCreatedAsset
                if let album, let ph = placeholder,
                   let albumChange = PHAssetCollectionChangeRequest(for: album) {
                    albumChange.addAssets([ph] as NSArray)
                }
            } completionHandler: { ok, err in
                if let err { Log.stamps.error("Stamp save failed: \(err.localizedDescription, privacy: .public)") }
                cont.resume(returning: ok ? placeholder?.localIdentifier : nil)
            }
        }
    }

    /// Overwrite an existing photo's content in place with the edited image (the user can still revert in
    /// Photos). iOS shows a one-time confirmation the first time the app modifies an asset it didn't create.
    /// Returns false on denial / failure / a non-editable asset (the caller then falls back to a new copy).
    static func overwrite(localID: String, with image: UIImage) async -> Bool {
        guard await ensureAuthorized(),
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: nil).firstObject,
              let data = image.jpegData(compressionQuality: 0.92) else { return false }
        let input: PHContentEditingInput? = await withCheckedContinuation { (cont: CheckedContinuation<PHContentEditingInput?, Never>) in
            asset.requestContentEditingInput(with: PHContentEditingInputRequestOptions()) { inp, _ in cont.resume(returning: inp) }
        }
        guard let input, let output = Optional(PHContentEditingOutput(contentEditingInput: input)) else { return false }
        do { try data.write(to: output.renderedContentURL) } catch {
            Log.stamps.error("Overwrite render write failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
        output.adjustmentData = PHAdjustmentData(formatIdentifier: "org.example.Mapsake.stampedit",
                                                 formatVersion: "1", data: Data("stamp-edit".utf8))
        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            PHPhotoLibrary.shared().performChanges {
                let req = PHAssetChangeRequest(for: asset)
                req.contentEditingOutput = output
            } completionHandler: { ok, err in
                if let err { Log.stamps.error("Overwrite failed: \(err.localizedDescription, privacy: .public)") }
                cont.resume(returning: ok)
            }
        }
    }

    private static func ensureAuthorized() async -> Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .authorized || status == .limited { return true }
        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { s in
                cont.resume(returning: s == .authorized || s == .limited)
            }
        }
    }

    /// Find the album, creating it if needed. nil under a limited library that won't let us make one
    /// (the asset still saves, just not into the named album).
    private static func ensureAlbum(_ albumName: String) async -> PHAssetCollection? {
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "title = %@", albumName)
        if let found = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: opts).firstObject {
            return found
        }
        return await withCheckedContinuation { (cont: CheckedContinuation<PHAssetCollection?, Never>) in
            var placeholder: PHObjectPlaceholder?
            PHPhotoLibrary.shared().performChanges {
                let req = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: albumName)
                placeholder = req.placeholderForCreatedAssetCollection
            } completionHandler: { ok, _ in
                guard ok, let id = placeholder?.localIdentifier,
                      let coll = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
                else { cont.resume(returning: nil); return }
                cont.resume(returning: coll)
            }
        }
    }
}
#endif
