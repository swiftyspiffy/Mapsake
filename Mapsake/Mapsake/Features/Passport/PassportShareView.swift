//
//  PassportShareView.swift
//  Mapsake
//
//  A dedicated share screen for a passport card: the card centered,
//  a light/dark toggle (where supported), and native targets — Instagram Stories,
//  Messages, Photos (save), and More (system share sheet).
//

import SwiftUI
import UIKit
import MessageUI
import Photos
import OSLog

struct PassportShareView: View {
    let kind: ShareCardKind
    let data: PassportData
    let breakdown: [WorldCount.ContinentStat]
    let topLocales: [TopLocale]
    let granularity: LocaleGranularity
    let achievements: [Achievement]
    /// When set (a Passport card-pager variant), this themed view is shared instead of the
    /// kind-routed card, so any of the alternate card styles is shareable through this same screen.
    let cardOverride: ((ShareTheme) -> AnyView)?
    /// Optional header title (e.g. "You vs Alex" for the Compare share); defaults to "Your … Passport".
    let headerTitle: String?
    /// Reel mode (the rotating-globe card): render the video on appear and share THAT from the bottom
    /// controls, instead of a still image.
    let autoReel: Bool
    let preferenceFamily: String

    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @Environment(\.locale) private var locale
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var options: ShareExportOptions
    @State private var previewImage: UIImage?
    @State private var renderedOptions: ShareExportOptions?
    @State private var renderFailed = false
    private var light: Bool { options.light }
    @State private var activityImage: UIImage?
    @State private var showMessages = false
    @State private var toast: String?
    @State private var shareTapped = 0
    @State private var generatingReel = false
    @State private var reelProgress = 0.0
    @State private var reelFile: ShareableFile?
    @State private var reelURL: URL?

    init(kind: ShareCardKind, data: PassportData, breakdown: [WorldCount.ContinentStat],
         topLocales: [TopLocale] = [], granularity: LocaleGranularity = .country,
         achievements: [Achievement] = [], initialLight: Bool = false,
         cardOverride: ((ShareTheme) -> AnyView)? = nil, headerTitle: String? = nil,
         autoReel: Bool = false, preferenceFamily: String? = nil) {
        self.kind = kind
        self.data = data
        self.breakdown = breakdown
        self.topLocales = topLocales
        self.granularity = granularity
        self.achievements = achievements
        self.cardOverride = cardOverride
        self.headerTitle = headerTitle
        self.autoReel = autoReel
        let family = preferenceFamily ?? kind.rawValue
        self.preferenceFamily = family
        _options = State(initialValue: ShareExportOptions.load(family: family, initialLight: initialLight))
    }

    private var theme: ShareTheme { light ? .light : .dark }
    private var screenBG: [Color] {
        light ? [Color(white: 0.97), Color(white: 0.88)] : [Color(red: 0.06, green: 0.07, blue: 0.13), .black]
    }
    private var onLight: Bool { light }

    var body: some View {
        ZStack {
            LinearGradient(colors: screenBG, startPoint: .top, endPoint: .bottom).ignoresSafeArea()

            VStack(spacing: 0) {
                header
                Spacer(minLength: 8)
                ScrollView {
                    if autoReel { card.frame(maxWidth: 330).padding(.vertical, 8) }
                    else if let previewImage, renderedOptions == options {
                        Image(uiImage: previewImage).resizable().scaledToFit()
                            .frame(maxWidth: 330).padding(.vertical, 8)
                            .accessibilityLabel("Share image preview")
                            .accessibilityValue(Text("\(Int(previewImage.size.width * previewImage.scale)) by \(Int(previewImage.size.height * previewImage.scale)) pixels"))
                            .accessibilityIdentifier("share.exactPreview")
                    } else if renderFailed {
                        ContentUnavailableView("Couldn't create the image", systemImage: "photo.badge.exclamationmark")
                        Button("Retry") { renderPreview() }
                    } else { ProgressView() }
                }.scrollIndicators(.hidden)
                Spacer(minLength: 8)
                if autoReel {
                    reelStatus.padding(.bottom, 10)
                    videoShareRow.padding(.bottom, 12)
                } else {
                    shareOptions.disabled(generatingReel).padding(.bottom, 12)
                    // The rotating-globe reel renders the user's own map, so it's only for passport cards.
                    if cardOverride == nil && !data.iso.isEmpty { reelButton.padding(.bottom, 12) }
                    shareRow.disabled(previewImage == nil || renderedOptions != options).padding(.bottom, 12)
                }
            }
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)

            if let toast { toastView(toast) }
        }
        // The share canvas chooses its own appearance; native controls must match it
        // even when the presenting app uses the opposite color scheme.
        .preferredColorScheme(light ? .light : .dark)
        .tint(onLight ? Color(white: 0.1) : .white)
        .sheet(isPresented: $showMessages) {
            if let previewImage { MessageComposeView(image: previewImage,
                               body: ShareAttribution.downloadURL(.passport).absoluteString,
                               onComplete: { if $0 { ReviewPrompt.reached(.keepsakeShared) } }) }
        }
        .sheet(isPresented: Binding(get: { activityImage != nil }, set: { if !$0 { activityImage = nil } })) {
            if let img = activityImage {
                ActivityView(items: ShareAttribution.activityItems(img, campaign: .passport),
                             onComplete: reviewAfterCompletedShare)
            }
        }
        .sheet(item: $reelFile) {
            ActivityView(items: ShareAttribution.activityItems($0.url, campaign: .reel),
                         cleanupManagedURLs: false, onComplete: reviewAfterCompletedShare)
        }
        .onAppear { Log.ui.info("Share screen: \(kind.rawValue, privacy: .public)") }
        .task { if autoReel, reelURL == nil { await renderReel() } }
        .task(id: options) { if !autoReel { renderPreview() } }
        .onDisappear {
            TemporaryFileStore.remove(reelURL)
            TemporaryFileStore.remove(reelFile?.url)
        }
    }

    /// Reel-mode status under the card: a progress line while the video renders, then a ready hint.
    private var reelStatus: some View {
        HStack(spacing: 8) {
            if generatingReel {
                ProgressView().tint(onLight ? .black : .white)
                Text("Creating your reel \(Int(reelProgress * 100))%")
            } else if reelURL != nil {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Your reel is ready to share")
            } else {
                Text("Preparing your reel")
            }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(onLight ? Color(white: 0.2) : .white.opacity(0.9))
    }

    // MARK: Pieces

    private var header: some View {
        ZStack {
            VStack(spacing: 1) {
                (headerTitle.map { Text($0) } ?? Text(data.passportHeaderTitle)).font(.headline)
                Text("View and Share").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 48)
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.subheadline.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(onLight ? Color.black.opacity(0.06) : Color.white.opacity(0.12), in: Circle())
                }
                .accessibilityLabel("Close")
                Spacer()
            }
        }
        .foregroundStyle(onLight ? Color(white: 0.1) : .white)
        .padding(.top, 8)
    }

    @ViewBuilder
    private var card: some View {
        if let cardOverride {
            cardOverride(theme)
        } else {
            switch kind {
            case .map: MapShareCard(data: data, theme: theme)
            case .stats: PassportCard(data: data, theme: theme)
            case .stamps: StampsCard(data: data, theme: theme)
            case .continents: ContinentsCard(data: data, stats: breakdown, theme: theme)
            case .timeSpent: TimeSpentCard(data: data, locales: topLocales, theme: theme)
            case .achievements: AchievementsCard(data: data, achievements: achievements, theme: theme)
            case .rarity: RarityCard(data: data, theme: theme, interactive: false)
            }
        }
    }

    private var themeToggle: some View {
        Button { options.light.toggle() } label: {
            Label(light ? String(localized: "Dark") : String(localized: "Light"), systemImage: light ? "moon.fill" : "sun.max.fill")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18).padding(.vertical, 10)
                .background(onLight ? Color.black.opacity(0.06) : Color.white.opacity(0.12), in: Capsule())
        }
        .foregroundStyle(onLight ? Color(white: 0.1) : .white)
        .mapsakeSensoryFeedback(.selection, trigger: light)
    }

    private var shareOptions: some View {
        VStack(spacing: 8) {
            Picker("Image format", selection: $options.format) {
                ForEach(ShareImageFormat.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).accessibilityIdentifier("share.format")
            HStack {
                if kind.supportsLight { themeToggle }
                Menu {
                    Toggle("Show profile name", isOn: $options.content.name)
                    Toggle("Show written place labels", isOn: $options.content.places)
                    Toggle("Show goal deadline", isOn: $options.content.dates)
                } label: { Label("Privacy", systemImage: "eye.slash") }
            }
            Text("Privacy hides written labels. Maps, flags, photos and counts can still reveal places. Private rating notes are always excluded.")
                .font(.caption2).foregroundStyle(.secondary)
            if options.format != .story { Text("Choose Story for Instagram Stories.").font(.caption2).foregroundStyle(.secondary) }
        }
    }

    private var shareRow: some View {
        HStack(alignment: .top, spacing: 0) {
            shareButton("IG Stories", InstagramLogo()) {
                guard let image = previewImage, options.format == .story else { return }
                if !SocialShare.instagramStories(image) { activityImage = image }
            }.disabled(options.format != .story)
            shareButton("Messages", MessagesLogo()) {
                if MFMessageComposeViewController.canSendText() { showMessages = true }
                else { activityImage = previewImage }
            }
            shareButton("Photos", photosIcon) {
                guard let image = previewImage else { return }
                SocialShare.saveToPhotos(image) { ok in
                    showToast(ok ? "Saved to Photos" : "Couldn't save to Photos")
                }
            }
            shareButton("Copy", iconCircle("doc.on.doc.fill", Color(red: 0.20, green: 0.50, blue: 0.95))) {
                UIPasteboard.general.image = previewImage
                showToast("Copied to clipboard")
            }
            shareButton("More", iconCircle("ellipsis", Color(white: 0.32))) {
                activityImage = previewImage
            }
        }
    }

    private func shareButton<Icon: View>(_ title: LocalizedStringKey, _ icon: Icon, action: @escaping () -> Void) -> some View {
        Button {
            guard autoReel || (previewImage != nil && renderedOptions == options) else { return }
            shareTapped += 1; action()
        } label: {
            VStack(spacing: 7) {
                icon.frame(width: 52, height: 52)
                Text(title).font(.caption2.weight(.medium))
                    .foregroundStyle(onLight ? Color(white: 0.15) : .white)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .mapsakeSensoryFeedback(.impact(weight: .light), trigger: shareTapped)
    }

    private var photosIcon: some View {
        ServiceIcon("logo_photos")
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func iconCircle(_ symbol: String, _ color: Color) -> some View {
        ZStack {
            Circle().fill(color)
            Image(systemName: symbol).font(.title3).foregroundStyle(.white)
        }
    }

    private func toastView(_ text: String) -> some View {
        VStack {
            Spacer()
            Text(text).font(.subheadline.weight(.medium)).foregroundStyle(.white)
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(.black.opacity(0.8), in: Capsule())
                .padding(.bottom, 130)
        }
        .transition(.opacity)
    }

    private func showToast(_ text: String.LocalizationValue) {
        withAnimation { toast = String(localized: text) }
        Task { @MainActor in try? await Task.sleep(for: .seconds(2)); withAnimation { toast = nil } }
    }

    private func reviewAfterCompletedShare(_ completed: Bool) {
        if completed { ReviewPrompt.reached(.keepsakeShared) }
    }

    @MainActor
    private func renderPreview() {
        previewImage = nil
        renderedOptions = nil
        renderFailed = false
        let image: UIImage? = Log.measure("share.cardRender") {
            let renderer = ImageRenderer(content: card.frame(width: 390)
                .environment(\.shareContentOptions, options.content)
                .environment(\.locale, locale)
                .environment(\.layoutDirection, layoutDirection)
                .environment(\.dynamicTypeSize, .large))
            renderer.scale = 3
            guard let source = renderer.uiImage, source.size.width > 0, source.size.height > 0 else { return nil }
            let size = CGSize(width: CGFloat(options.format.pixelWidth), height: CGFloat(options.format.pixelHeight))
            let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
            return UIGraphicsImageRenderer(size: size, format: format).image { context in
                let colors = screenBG.map { UIColor($0).cgColor } as CFArray
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                    context.cgContext.drawLinearGradient(gradient, start: .zero,
                        end: CGPoint(x: size.width, y: size.height), options: [])
                }
                let inset: CGFloat = 54
                let ratio = min((size.width - inset * 2) / source.size.width,
                                (size.height - inset * 2) / source.size.height)
                let fitted = CGSize(width: source.size.width * ratio, height: source.size.height * ratio)
                source.draw(in: CGRect(x: (size.width - fitted.width) / 2,
                    y: (size.height - fitted.height) / 2, width: fitted.width, height: fitted.height))
            }
        }
        previewImage = image
        if image != nil { renderedOptions = options }
        renderFailed = image == nil
        if image != nil { options.save(family: preferenceFamily) }
        else { Log.ui.error("Share preview failed to render") }
    }

    private var reelButton: some View {
        Button { shareReel() } label: {
            HStack(spacing: 9) {
                if generatingReel {
                    ProgressView().tint(.white)
                    Text("Creating your reel \(Int(reelProgress * 100))%")
                } else {
                    Image(systemName: "globe.americas.fill")
                    Text("Share as a reel")
                }
            }
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(data.accent.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.pressableSoft)
        .disabled(generatingReel)
        .mapsakeSensoryFeedback(.impact(weight: .medium), trigger: generatingReel)
    }

    /// Render the rotating-globe MP4, then hand it to Reels (if a Meta App ID is set) or the share sheet.
    private func shareReel() {
        guard !generatingReel else { return }
        generatingReel = true
        reelProgress = 0
        Task { @MainActor in
            defer { generatingReel = false }
            let overlay = renderReelOverlay()
            do {
                let url = try await GlobeReelRenderer.makeReel(
                    visited: Set(data.iso),
                    accent: UIColor(data.accent),
                    theme: appState.globeTheme,
                    overlay: overlay,
                    background: screenBG.map { UIColor($0) },
                    atmosphereColor: UIColor(appState.atmosphereColor),
                    glowIntensity: appState.globeGlowIntensity,
                    onProgress: { reelProgress = $0 })
                if !SocialShare.instagramReels(videoURL: url) { reelFile = ShareableFile(url: url) }
                else { TemporaryFileStore.remove(url) }
            } catch {
                Log.ui.error("Reel generation failed: \(error.localizedDescription, privacy: .public)")
                showToast("Couldn't create the reel")
            }
        }
    }

    @MainActor
    private func renderReelOverlay() -> UIImage {
        Log.measure("share.reelOverlay") {
            let renderer = ImageRenderer(content: PassportReelOverlay(data: data, theme: theme).frame(width: 360, height: 640)
                .environment(\.shareContentOptions, options.content)
                .environment(\.locale, locale)
                .environment(\.layoutDirection, layoutDirection))
            renderer.scale = 3
            renderer.isOpaque = false
            return renderer.uiImage ?? UIImage()
        }
    }

    /// Render the rotating-globe MP4 and keep it (reel mode) so the bottom controls can share it.
    private func renderReel() async {
        guard !generatingReel else { return }
        generatingReel = true
        reelProgress = 0
        defer { generatingReel = false }
        let overlay = renderReelOverlay()
        do {
            let url = try await GlobeReelRenderer.makeReel(
                visited: Set(data.iso), accent: UIColor(data.accent), theme: appState.globeTheme,
                overlay: overlay, background: screenBG.map { UIColor($0) },
                atmosphereColor: UIColor(appState.atmosphereColor), glowIntensity: appState.globeGlowIntensity,
                onProgress: { reelProgress = $0 })
            reelURL = url
        } catch {
            Log.ui.error("Reel generation failed: \(error.localizedDescription, privacy: .public)")
            showToast("Couldn't create the reel")
        }
    }

    /// Reel mode: the same five controls, but each shares the rendered video (disabled until ready).
    private var videoShareRow: some View {
        HStack(alignment: .top, spacing: 0) {
            shareButton("IG Stories", InstagramLogo()) {
                if let u = reelURL, !SocialShare.instagramStoriesVideo(u) { reelFile = ShareableFile(url: u) }
            }
            shareButton("Messages", MessagesLogo()) { if let u = reelURL { reelFile = ShareableFile(url: u) } }
            shareButton("Photos", photosIcon) {
                if let u = reelURL {
                    SocialShare.saveVideoToPhotos(u) { ok in showToast(ok ? "Saved to Photos" : "Couldn't save to Photos") }
                }
            }
            shareButton("Copy", iconCircle("doc.on.doc.fill", Color(red: 0.20, green: 0.50, blue: 0.95))) {
                if let u = reelURL { reelFile = ShareableFile(url: u) }
            }
            shareButton("More", iconCircle("ellipsis", Color(white: 0.32))) {
                if let u = reelURL { reelFile = ShareableFile(url: u) }
            }
        }
        .disabled(reelURL == nil)
        .opacity(reelURL == nil ? 0.45 : 1)
    }
}

// MARK: - Native share helpers

enum SocialShare {
    /// Set this to your Meta App ID to enable one-tap "Share to Reels" (Meta's Reels API requires it
    /// on the pasteboard). Empty = fall back to the system share sheet (Save to Photos, IG Feed/Story,
    /// etc.). Video-to-Stories below works without it.
    static var metaAppID = ""

    /// Share an image to Instagram Stories as the background. Returns false if IG isn't available.
    @discardableResult
    static func instagramStories(_ image: UIImage) -> Bool {
        guard let url = URL(string: "instagram-stories://share?source_application=\(Bundle.main.bundleIdentifier ?? "app")"),
              UIApplication.shared.canOpenURL(url), let png = image.pngData() else {
            Log.ui.info("Instagram Stories not available; falling back")
            return false
        }
        UIPasteboard.general.setItems(
            [["com.instagram.sharedSticker.backgroundImage": png]],
            options: [.expirationDate: Date().addingTimeInterval(300)])
        UIApplication.shared.open(url)
        return true
    }

    /// Hand a video straight to Instagram Reels. Requires a Meta App ID (`metaAppID`); returns false
    /// (caller falls back to the share sheet) if it's unset or Instagram isn't installed.
    @discardableResult
    static func instagramReels(videoURL: URL) -> Bool {
        guard !metaAppID.isEmpty,
              let url = URL(string: "instagram-reels://share"),
              UIApplication.shared.canOpenURL(url),
              let video = try? Data(contentsOf: videoURL) else {
            Log.ui.info("Instagram Reels not available; falling back to share sheet")
            return false
        }
        UIPasteboard.general.setItems(
            [["com.instagram.sharedSticker.backgroundVideo": video,
              "com.instagram.sharedSticker.appID": metaAppID]],
            options: [.expirationDate: Date().addingTimeInterval(300)])
        UIApplication.shared.open(url)
        return true
    }

    /// Share a video to Instagram Stories as the background. Works without a Meta App ID.
    @discardableResult
    static func instagramStoriesVideo(_ videoURL: URL) -> Bool {
        guard let url = URL(string: "instagram-stories://share?source_application=\(Bundle.main.bundleIdentifier ?? "app")"),
              UIApplication.shared.canOpenURL(url),
              let video = try? Data(contentsOf: videoURL) else { return false }
        UIPasteboard.general.setItems(
            [["com.instagram.sharedSticker.backgroundVideo": video]],
            options: [.expirationDate: Date().addingTimeInterval(300)])
        UIApplication.shared.open(url)
        return true
    }

    static func saveToPhotos(_ image: UIImage, completion: @escaping (Bool) -> Void) {
        func performSave() {
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            } completionHandler: { ok, error in
                if let error { Log.ui.error("Save to Photos failed: \(error.localizedDescription, privacy: .public)") }
                DispatchQueue.main.async { completion(ok) }
            }
        }
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .authorized || status == .limited { performSave() }
        else {
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { s in
                if s == .authorized || s == .limited { performSave() }
                else { DispatchQueue.main.async { completion(false) } }
            }
        }
    }

    /// Save a rendered MP4 (the reel) to Photos, requesting add-only access first if needed.
    static func saveVideoToPhotos(_ url: URL, completion: @escaping (Bool) -> Void) {
        func performSave() {
            PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)
            } completionHandler: { ok, error in
                if let error { Log.ui.error("Save video to Photos failed: \(error.localizedDescription, privacy: .public)") }
                DispatchQueue.main.async { completion(ok) }
            }
        }
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .authorized || status == .limited { performSave() }
        else {
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { s in
                if s == .authorized || s == .limited { performSave() }
                else { DispatchQueue.main.async { completion(false) } }
            }
        }
    }
}

// MARK: - Messages compose

struct MessageComposeView: UIViewControllerRepresentable {
    let image: UIImage?
    var body: String? = nil
    var onComplete: ((Bool) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let vc = MFMessageComposeViewController()
        vc.messageComposeDelegate = context.coordinator
        vc.body = body
        if let png = image?.pngData() {
            vc.addAttachmentData(png, typeIdentifier: "public.png", filename: "passport.png")
        }
        return vc
    }

    func updateUIViewController(_ vc: MFMessageComposeViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(dismiss: dismiss, onComplete: onComplete) }

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        let dismiss: DismissAction
        let onComplete: ((Bool) -> Void)?
        init(dismiss: DismissAction, onComplete: ((Bool) -> Void)?) {
            self.dismiss = dismiss
            self.onComplete = onComplete
        }
        func messageComposeViewController(_ controller: MFMessageComposeViewController,
                                          didFinishWith result: MessageComposeResult) {
            onComplete?(result == .sent)
            dismiss()
        }
    }
}
