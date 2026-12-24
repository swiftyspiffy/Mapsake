//
//  PassportScanView.swift
//  Mapsake
//
//  Capture or pick a photo of a passport's identity page (a single data page, or both open pages), let
//  the user rotate/crop it, then OCR + parse it (PassportMRZParser) to prefill a passport book. Like the
//  stamp scanner, we keep only a reference to the photo in the user's library (a live capture is saved
//  into a "Mapsake Passports" album); no image bytes are stored. Everything parsed is editable in the
//  book editor, so a partial read is never a dead end. iOS / iPadOS / Mac (pick only) ; not tvOS.
//

#if !os(tvOS) && !APPCLIP
import SwiftUI
import PhotosUI
#if canImport(Photos)
import Photos
#endif
import OSLog

struct PassportScanView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    /// (parsed fields, photo source, asset local id, asset cloud id, captured image for the thumbnail).
    var onComplete: (PassportScanResult, StampSource, String?, String?, UIImage) -> Void

    @State private var showCamera = false
    @State private var showPhotosPicker = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var pendingEdit: EditImage?
    @State private var processing = false
    @State private var errorMessage: String?

    struct EditImage: Identifiable {
        let id = UUID()
        let image: UIImage
        let save: Bool
        let presetLocalID: String?
    }

    private var accent: Color { appState.accent }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                options
                if processing { processingOverlay }
            }
            .navigationTitle("Scan passport")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Cancel") { dismiss() } } }
        }
        #if !targetEnvironment(macCatalyst)
        .fullScreenCover(isPresented: $showCamera) {
            StampCameraPicker { image in
                showCamera = false
                if let image { pendingEdit = EditImage(image: image, save: true, presetLocalID: nil) }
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
        .photosPicker(isPresented: $showPhotosPicker, selection: $pickerItem, matching: .images, photoLibrary: .shared())
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task { await loadPicked(item) }
        }
        .alert("Couldn't scan that", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") {}
        } message: { Text(errorMessage ?? "") }
    }

    private var options: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "person.text.rectangle").font(.system(size: 54)).foregroundStyle(accent)
            Text("Scan your passport page").font(.title3.bold())
            Text("Photograph the identity page, or both open pages, and we'll read the details. Your photo stays in your library; we only keep a reference to it.")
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
                Text("Reading your passport…").font(.subheadline).foregroundStyle(.white)
            }
            .padding(24)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .environment(\.colorScheme, .dark)
        }
    }

    private func loadPicked(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
            errorMessage = String(localized: "That photo couldn't be loaded.")
            return
        }
        let localID = item.itemIdentifier
        pickerItem = nil
        pendingEdit = EditImage(image: image, save: false, presetLocalID: localID)
    }

    private func process(_ image: UIImage, save: Bool, presetLocalID: String?) async {
        processing = true
        defer { processing = false }
        var localID = presetLocalID
        var cloudID: String?
        #if canImport(Photos)
        if save { localID = await StampPhotoSaver.save(image, album: "Mapsake Passports") }
        if let localID { cloudID = StampStore.cloudIdentifier(forLocalID: localID) }
        #endif
        // MRZ reads best without language correction (it must not be "corrected" into words).
        let tokens = await StampScanService.recognizeText(in: image, languageCorrection: false)
        let result = PassportMRZParser.parse(tokens: tokens)
        onComplete(result, .photos, localID, cloudID, image)
        dismiss()
    }
}
#endif
