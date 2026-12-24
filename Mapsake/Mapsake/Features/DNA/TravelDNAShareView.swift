//
//  TravelDNAShareView.swift
//  Mapsake
//
//  The Travel DNA share matrix: Story 9:16 and Square 1:1, each in Vivid and Classic, rendered
//  at full resolution through the same ImageRenderer + SocialShare pipeline as the passport
//  shares, with the familiar light/dark toggle and share targets. Reached from both the
//  dedicated screen and the Passport card.
//

import MessageUI
import OSLog
import SwiftUI

struct TravelDNAShareView: View {
    @Environment(AppState.self) private var appState
    @Environment(TravelDNAModel.self) private var dna
    @Environment(\.dismiss) private var dismiss

    @State private var format: DNAShareFormat = .story
    @State private var vivid = true
    @State private var light = false
    @State private var toast: String?
    @State private var activityImage: UIImage?
    @State private var showMessages = false
    @State private var shareTapped = 0

    private var baseTheme: ShareTheme { light ? .light : .dark }
    /// DNA cards have no paint editor (all colors derive from the lens palette), so the share
    /// renders straight from the base theme + visited accent.
    private var style: CardStyle {
        CardStyle(theme: baseTheme, accent: appState.accent(for: .visited))
    }
    private var screenBG: [Color] {
        light ? [Color(white: 0.97), Color(white: 0.88)] : [Color(red: 0.06, green: 0.07, blue: 0.13), .black]
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: screenBG, startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(spacing: 0) {
                header
                chips.padding(.top, 14)
                Spacer(minLength: 8)
                preview
                Spacer(minLength: 8)
                themeToggle.padding(.bottom, 18)
                shareRow.padding(.bottom, 12)
            }
            .padding(.horizontal, 20)
            if let toast { toastView(toast) }
        }
        .sheet(isPresented: $showMessages) {
            MessageComposeView(image: renderImage(format),
                               body: ShareAttribution.downloadURL(.travelDNA).absoluteString,
                               onComplete: { if $0 { ReviewPrompt.reached(.keepsakeShared) } })
        }
        .sheet(isPresented: Binding(get: { activityImage != nil }, set: { if !$0 { activityImage = nil } })) {
            if let img = activityImage {
                ActivityView(items: ShareAttribution.activityItems(img, campaign: .travelDNA),
                             onComplete: { if $0 { ReviewPrompt.reached(.keepsakeShared) } })
            }
        }
        .onAppear { Log.dna.info("Travel DNA share opened") }
    }

    private var header: some View {
        ZStack {
            VStack(spacing: 1) {
                Text("Share Travel DNA").font(.headline)
                Text("View and Share").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(light ? Color.black.opacity(0.06) : Color.white.opacity(0.12), in: Circle())
                }
                Spacer()
            }
        }
        .foregroundStyle(light ? Color(white: 0.1) : .white)
        .padding(.top, 8)
    }

    /// Format (Story 9:16 / Square 1:1) and style (Vivid / Classic) toggles.
    private var chips: some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                chip(String(localized: "Story 9:16"), active: format == .story) { format = .story }
                chip(String(localized: "Square 1:1"), active: format == .square) { format = .square }
            }
            HStack(spacing: 6) {
                chip(String(localized: "Vivid"), active: vivid) { vivid = true }
                chip(String(localized: "Classic"), active: !vivid) { vivid = false }
            }
        }
    }

    private func chip(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        let accent = style.accent
        return Button { withAnimation(.snappy) { action() } } label: {
            Text(label)
                .font(.system(size: 12.5, weight: .semibold))
                .padding(.horizontal, 13).padding(.vertical, 7)
                .background(active ? accent.opacity(0.16) : (light ? Color.black.opacity(0.05) : Color.white.opacity(0.07)),
                            in: Capsule())
                .overlay(Capsule().strokeBorder(active ? accent : .clear, lineWidth: 1))
                .foregroundStyle(active ? accent : (light ? Color(white: 0.3) : .white.opacity(0.68)))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var preview: some View {
        if let result = dna.result, !result.forming {
            let scale = (format == .story ? 212.0 : 292.0) / format.size.width
            card(result, format)
                .clipShape(RoundedRectangle(cornerRadius: 24 / scale, style: .continuous))
                .scaleEffect(scale)
                .frame(width: format.size.width * scale, height: format.size.height * scale)
                .animation(.snappy, value: format)
                .animation(.snappy, value: vivid)
        } else {
            Text("Your Travel DNA is still forming")
                .font(.subheadline)
                .foregroundStyle(light ? Color(white: 0.3) : .white.opacity(0.7))
        }
    }

    private func card(_ result: TravelDNAResult, _ format: DNAShareFormat) -> DNAShareCard {
        DNAShareCard(result: result,
                     accent: style.accent,
                     brandColors: [appState.accent(for: .visited),
                                   appState.accent(for: .lived),
                                   appState.accent(for: .next)],
                     format: format, vivid: vivid, theme: style.theme)
    }

    private var themeToggle: some View {
        Button { withAnimation(.snappy) { light.toggle() } } label: {
            Label(light ? "Dark" : "Light", systemImage: light ? "moon.fill" : "sun.max.fill")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18).padding(.vertical, 10)
                .background(light ? Color.black.opacity(0.06) : Color.white.opacity(0.12), in: Capsule())
        }
        .foregroundStyle(light ? Color(white: 0.1) : .white)
        .mapsakeSensoryFeedback(.selection, trigger: light)
    }

    private var shareRow: some View {
        HStack(spacing: 0) {
            shareButton("IG Stories", InstagramLogo()) {
                let story = renderImage(.story)
                if !SocialShare.instagramStories(story) { activityImage = story }
            }
            shareButton("Messages", MessagesLogo()) {
                if MFMessageComposeViewController.canSendText() { showMessages = true }
                else { activityImage = renderImage(format) }
            }
            shareButton("Photos", photosIcon) {
                SocialShare.saveToPhotos(renderImage(format)) { ok in
                    showToast(ok ? String(localized: "Saved to Photos") : String(localized: "Couldn't save to Photos"))
                }
            }
            shareButton("Copy", iconCircle("doc.on.doc.fill", Color(red: 0.20, green: 0.50, blue: 0.95))) {
                UIPasteboard.general.image = renderImage(format)
                showToast(String(localized: "Copied to clipboard"))
            }
            shareButton("More", iconCircle("ellipsis", Color(white: 0.32))) {
                activityImage = renderImage(format)
            }
        }
    }

    private func shareButton<Icon: View>(_ title: LocalizedStringKey, _ icon: Icon, action: @escaping () -> Void) -> some View {
        Button { shareTapped += 1; action() } label: {
            VStack(spacing: 7) {
                icon.frame(width: 52, height: 52)
                Text(title).font(.caption2.weight(.medium))
                    .foregroundStyle(light ? Color(white: 0.15) : .white)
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

    private func showToast(_ text: String) {
        withAnimation { toast = text }
        Task { @MainActor in try? await Task.sleep(for: .seconds(2)); withAnimation { toast = nil } }
    }

    /// Full-resolution render (3x: 1080x1920 story, 1080x1080 square) through ImageRenderer,
    /// exactly like the passport share pipeline.
    @MainActor
    private func renderImage(_ format: DNAShareFormat) -> UIImage {
        guard let result = dna.result else { return UIImage() }
        return Log.measure("dna.shareRender") {
            let renderer = ImageRenderer(content: card(result, format))
            renderer.scale = 3
            renderer.isOpaque = true
            return renderer.uiImage ?? UIImage()
        }
    }
}
