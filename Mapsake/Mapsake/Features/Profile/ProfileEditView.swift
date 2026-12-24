//
//  ProfileEditView.swift
//  Mapsake
//
//  Edit your local profile: display name and profile picture. Saves to the
//  SwiftData Profile (picture is downscaled and stored as JPEG).
//

import SwiftUI
import SwiftData
import PhotosUI
import UIKit
import OSLog

extension Notification.Name {
    /// Posted when the local profile's name or photo changes, so the app can republish the shared
    /// map and push the new name/photo to friends without waiting for the next foreground.
    static let profileDidChange = Notification.Name("mapsake.profileDidChange")
}

struct ProfileEditView: View {
    @Bindable var profile: Profile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    @State private var draft: ProfileEditDraft
    @State private var pick: PhotosPickerItem?
    @State private var bannerPick: PhotosPickerItem?
    @State private var editorRequest: ProfileMediaEditorRequest?
    @State private var draftRecovery = PersonalDraftController()
    @State private var saveFailed = false
    @State private var profileSource: Data?
    private var savedDraft: ProfileEditDraft {
        ProfileEditDraft(name: profile.displayName, avatar: profile.avatarData, banner: profile.bannerData)
    }

    init(profile: Profile) {
        self.profile = profile
        _profileSource = State(initialValue: EditorDraftSource.data(ProfileEditDraft(name: profile.displayName,
            avatar: profile.avatarData, banner: profile.bannerData)))
        _draft = State(initialValue: ProfileEditDraft(
            name: profile.displayName,
            avatar: profile.avatarData,
            banner: profile.bannerData))
    }

    var body: some View {
        NavigationStack {
            Form {
                profileNameSection
                profilePictureSection
                profileBannerSection
            }
            .mapsakeSensoryFeedback(.selection, trigger: draft.avatar)
            .navigationTitle("Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { save() }.fontWeight(.semibold).disabled(!draftRecovery.canSave)
                }
            }
            .editorDraft($draft, key: "editor.profile.\(profile.id)", source: profileSource,
                controller: draftRecovery, save: save) { $0.name }
            .onChange(of: savedDraft) { _, value in profileSource = EditorDraftSource.data(value) }
            .alert("Could not save", isPresented: $saveFailed) { Button("OK") {} }
            .onChange(of: pick) { _, item in
                Task { await load(item, kind: .avatar) }
            }
            .onChange(of: bannerPick) { _, item in
                Task { await load(item, kind: .banner) }
            }
            .navigationDestination(item: $editorRequest) { request in
                ProfileMediaCropView(
                    kind: request.kind,
                    source: request.source,
                    resetBehavior: request.resetBehavior,
                    onCancel: { editorRequest = nil },
                    onSave: { output in
                        draft.apply(output, for: request.kind)
                        editorRequest = nil
                    })
            }
        }
    }

    private var profileNameSection: some View {
        Section("Name") {
            TextField("Your name", text: $draft.name)
                .textInputAutocapitalization(.words)
        }
    }

    private var profilePictureSection: some View {
        Section("Profile picture") {
            HStack(spacing: 16) {
                avatarView
                VStack(alignment: .leading, spacing: 8) {
                    avatarActions
                }
                Spacer()
            }
            .buttonStyle(.borderless)
        }
    }

    private var profileBannerSection: some View {
        Section {
            bannerView
            HStack {
                PhotosPicker(
                    selection: $bannerPick, matching: .images,
                    preferredItemEncoding: .compatible
                ) {
                    bannerPickerLabel
                }
                .accessibilityIdentifier("profile.banner.choose")
                if draft.banner != nil {
                    Button {
                        beginEditing(
                            .banner, source: draft.banner,
                            resetBehavior: .restoreSavedImage)
                    } label: {
                        Label("Adjust", systemImage: "crop.rotate")
                    }
                    .accessibilityIdentifier("profile.banner.adjust")
                    Spacer()
                    Button(role: .destructive) { draft.banner = nil } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel("Remove banner")
                }
            }
            // A Form row otherwise promotes the PhotosPicker to the row's primary action on some
            // iOS versions, causing taps on Adjust or Remove to reopen the system photo picker.
            .buttonStyle(.borderless)
        } header: {
            Text("Profile banner")
        } footer: {
            Text("Preview, pan, zoom, and rotate each image before it is saved. Profile media syncs with your other Mapsake devices.")
        }
    }

    @ViewBuilder
    private var bannerPickerLabel: some View {
        if draft.banner == nil {
            Label("Choose banner", systemImage: "photo.on.rectangle")
        } else {
            Label("Change banner", systemImage: "photo.on.rectangle")
        }
    }

    @ViewBuilder
    private var bannerView: some View {
        if let banner = draft.banner, let ui = UIImage(data: banner) {
            Image(uiImage: ui).resizable().scaledToFill()
                .frame(maxWidth: .infinity).aspectRatio(8 / 3, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.secondary.opacity(0.12))
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.largeTitle).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity).aspectRatio(8 / 3, contentMode: .fit)
        }
    }

    @ViewBuilder
    private var avatarView: some View {
        if let avatar = draft.avatar, let ui = UIImage(data: avatar) {
            Image(uiImage: ui).resizable().scaledToFill()
                .frame(width: 72, height: 72).clipShape(Circle())
        } else {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 64)).foregroundStyle(.secondary)
                .frame(width: 72, height: 72)
        }
    }

    @ViewBuilder
    private var avatarActions: some View {
        if draft.avatar == nil {
            PhotosPicker(
                selection: $pick, matching: .images,
                preferredItemEncoding: .compatible
            ) {
                Label("Choose photo", systemImage: "photo")
            }
        } else {
            PhotosPicker(
                selection: $pick, matching: .images,
                preferredItemEncoding: .compatible
            ) {
                Label("Change photo", systemImage: "photo")
            }
            Button {
                beginEditing(
                    .avatar, source: draft.avatar,
                    resetBehavior: .restoreSavedImage)
            } label: {
                Label("Adjust photo", systemImage: "crop.rotate")
            }
            .accessibilityIdentifier("profile.avatar.adjust")
            Button(role: .destructive) { draft.avatar = nil } label: {
                Label("Remove photo", systemImage: "trash")
            }
            .font(.subheadline)
        }
    }

    private func load(_ item: PhotosPickerItem?, kind: ProfileMediaKind) async {
        guard let item else { return }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                Log.profile.error("Photo picker returned no bytes for \(kind.rawValue, privacy: .public)")
                return
            }
            beginEditing(kind, source: data, resetBehavior: .selectedImageDefaults)
            if kind == .avatar { pick = nil } else { bannerPick = nil }
        } catch {
            Log.profile.error("Could not load selected \(kind.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    private func beginEditing(
        _ kind: ProfileMediaKind, source: Data?,
        resetBehavior: ProfileMediaEditorRequest.ResetBehavior
    ) {
        guard let source, UIImage(data: source) != nil else {
            Log.profile.error("Could not decode selected \(kind.rawValue, privacy: .public) image")
            return
        }
        editorRequest = ProfileMediaEditorRequest(
            kind: kind, resetBehavior: resetBehavior, source: source)
    }

    private func save() {
        draftRecovery.capture(draft)
        guard draftRecovery.matchesSource(EditorDraftSource.data(savedDraft)) else { return }
        let before = savedDraft
        let trimmed = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.displayName = trimmed.isEmpty ? "Me" : trimmed
        profile.avatarData = draft.avatar
        profile.bannerData = draft.banner
        do { try context.save() } catch {
            profile.displayName = before.name; profile.avatarData = before.avatar; profile.bannerData = before.banner
            saveFailed = true
            Log.profile.error("Profile save failed")
            return
        }
        draftRecovery.complete()
        Log.profile.info("Saved profile: name=\(profile.displayName, privacy: .public), hasAvatar=\(self.draft.avatar != nil)")
        NotificationCenter.default.post(name: .profileDidChange, object: nil)
        dismiss()
    }

    /// Downscale to ≤512px and re-encode as JPEG so we don't store huge originals.
    static func downscaledJPEG(_ data: Data, maxDimension: CGFloat = 512) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let maxSide = max(image.size.width, image.size.height)
        let scale = maxSide > maxDimension ? maxDimension / maxSide : 1
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return resized.jpegData(compressionQuality: 0.85)
    }
}

private struct ProfileMediaCropView: View {
    let kind: ProfileMediaKind
    let source: Data
    let resetBehavior: ProfileMediaEditorRequest.ResetBehavior
    let onCancel: () -> Void
    let onSave: (Data) -> Void

    @State private var zoom: CGFloat = 1
    @State private var committedZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var committedOffset: CGSize = .zero
    @State private var rotation: Double = 0
    @State private var previewSize: CGSize = .zero

    private var image: UIImage? { UIImage(data: source) }
    private var previewAspect: CGFloat { kind == .avatar ? 1 : 8 / 3 }

    var body: some View {
        VStack(spacing: 20) {
            GeometryReader { proxy in
                let width = min(proxy.size.width - 32, 560)
                let height = width / previewAspect
                ZStack {
                    Color.black
                    if let image {
                        let radians = CGFloat(rotation * .pi / 180)
                        let rotatedBounds = CGRect(origin: .zero, size: image.size)
                            .applying(CGAffineTransform(rotationAngle: radians)).standardized.size
                        let baseScale = max(
                            width / max(1, rotatedBounds.width),
                            height / max(1, rotatedBounds.height))
                        Image(uiImage: image)
                            .resizable()
                            .frame(
                                width: image.size.width * baseScale,
                                height: image.size.height * baseScale)
                            .scaleEffect(zoom)
                            .rotationEffect(.degrees(rotation))
                            .offset(offset)
                    }
                }
                .frame(width: width, height: height)
                .clipShape(kind == .avatar
                    ? AnyShape(Circle())
                    : AnyShape(RoundedRectangle(cornerRadius: 18, style: .continuous)))
                .overlay {
                    if kind == .avatar {
                        Circle().strokeBorder(.white.opacity(0.85), lineWidth: 2)
                    } else {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(.white.opacity(0.85), lineWidth: 2)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("profile.mediaCrop.preview")
                .accessibilityLabel("Profile media preview")
                .contentShape(Rectangle())
                .gesture(DragGesture().onChanged { value in
                    offset = CGSize(
                        width: committedOffset.width + value.translation.width,
                        height: committedOffset.height + value.translation.height)
                }.onEnded { _ in committedOffset = offset })
                .simultaneousGesture(MagnifyGesture().onChanged { value in
                    zoom = min(8, max(1, committedZoom * value.magnification))
                }.onEnded { _ in committedZoom = zoom })
                .position(x: proxy.size.width / 2, y: max(120, proxy.size.height / 2))
                .onAppear { previewSize = CGSize(width: width, height: height) }
                .onChange(of: width) { _, newWidth in
                    previewSize = CGSize(width: newWidth, height: newWidth / previewAspect)
                }
            }
            .frame(minHeight: kind == .avatar ? 330 : 250)

            VStack(spacing: 10) {
                LabeledContent("Rotation") {
                    Text("\(Int(rotation.rounded()))°").monospacedDigit()
                        .accessibilityIdentifier("profile.mediaCrop.rotationValue")
                }
                Slider(value: $rotation, in: -180...180, step: 1)
                HStack {
                    Button { rotation -= 90 } label: {
                        Label("Rotate left", systemImage: "rotate.left")
                    }
                    .labelStyle(.iconOnly)
                    .accessibilityIdentifier("profile.mediaCrop.rotateLeft")
                    Spacer()
                    Button { reset() } label: {
                        Label("Reset", systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("profile.mediaCrop.reset")
                    Spacer()
                    Button { rotation += 90 } label: {
                        Label("Rotate right", systemImage: "rotate.right")
                    }
                    .labelStyle(.iconOnly)
                    .accessibilityIdentifier("profile.mediaCrop.rotateRight")
                }
            }
            .padding(.horizontal, 24)
        }
        .navigationTitle(kind == .avatar ? "Adjust profile picture" : "Adjust profile banner")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", action: onCancel)
                    .accessibilityIdentifier("profile.mediaCrop.cancel")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Use Photo") { save() }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("profile.mediaCrop.use")
            }
        }
    }

    private func reset() {
        zoom = 1; committedZoom = 1
        offset = .zero; committedOffset = .zero
        rotation = 0
        Log.profile.info("Reset \(kind.rawValue, privacy: .public) editor using \(resetBehavior == .restoreSavedImage ? "saved image" : "selected image defaults", privacy: .public)")
    }

    private func save() {
        let transform = ProfileMediaTransform.fromPreview(
            scale: zoom,
            offset: offset,
            previewSize: previewSize,
            rotationDegrees: CGFloat(rotation))
        guard let output = ProfileMediaCropEngine.render(source, kind: kind, transform: transform) else {
            return
        }
        onSave(output)
    }
}
