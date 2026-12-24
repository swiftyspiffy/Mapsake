//
//  AboutSettingsView.swift
//  Mapsake
//
//  The About hub (Settings > About Mapsake): what's new, the guided tour, the Journal,
//  attributions, Advanced diagnostics, and the version footer. Pushed inside
//  the Settings NavigationStack; the tour button dismisses the WHOLE Settings sheet via
//  the closure the root passes down (a pushed view's own dismiss would only pop).
//

import OSLog
import SwiftUI
import UIKit

struct AboutSettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openURL) private var openURL
    let dismissSettings: () -> Void
    @State private var showWhatsNew = false

    private struct SocialProfile: Identifiable {
        let id: String
        let name: String
        let handle: String
        let symbol: String
        let appURL: URL?
        let webURL: URL
    }

    private let socialProfiles = [
        SocialProfile(
            id: "instagram",
            name: "Instagram",
            handle: "@mapsakeapp",
            symbol: "camera.fill",
            appURL: URL(string: "instagram://user?username=mapsakeapp"),
            webURL: URL(string: "https://www.instagram.com/mapsakeapp/")!
        ),
        SocialProfile(
            id: "facebook",
            name: "Facebook",
            handle: "mapsake",
            symbol: "person.2.fill",
            appURL: nil,
            webURL: URL(string: "https://www.facebook.com/mapsake")!
        ),
        SocialProfile(
            id: "x",
            name: "X",
            handle: "@mapsakeapp",
            symbol: "at",
            appURL: URL(string: "twitter://user?screen_name=mapsakeapp"),
            webURL: URL(string: "https://x.com/mapsakeapp")!
        ),
    ]

    var body: some View {
        List {
            Section {
                Button { showWhatsNew = true } label: {
                    HStack {
                        Label("What's new", systemImage: "sparkles")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button {
                    appState.startTourRequested = true
                    dismissSettings()
                } label: {
                    HStack {
                        Label("Take the tour", systemImage: "map.circle.fill")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                NavigationLink {
                    JournalView()
                } label: {
                    Label("Mapsake Journal", systemImage: "newspaper.fill")
                }
                NavigationLink {
                    DeveloperProfileView()
                } label: {
                    Label("Developer", systemImage: "person.crop.circle")
                }
                .accessibilityIdentifier("about.developer")
                NavigationLink {
                    AttributionsView()
                } label: {
                    Label("Data & attributions", systemImage: "info.circle")
                }
                Link(destination: URL(string: "https://mapsake.app/privacy")!) {
                    Label("Privacy Policy", systemImage: "hand.raised.square.fill")
                }
                NavigationLink {
                    AdvancedView()
                } label: {
                    Label("Advanced", systemImage: "gearshape.2")
                }
                ZStack {
                    Link(destination: URL(string: "https://mapsake.app")!) {
                        Text("mapsake.app")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(appState.accent)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    HStack {
                        Text("v\(FeedbackService.appVersion)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
                .listRowBackground(Color.clear)
            }

            Section("Follow Mapsake") {
                MapsakeRepositoryLink()

                ForEach(socialProfiles) { profile in
                    Button {
                        open(profile)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: profile.symbol)
                                .frame(width: 24)
                                .foregroundStyle(appState.accent)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(verbatim: profile.name)
                                    .foregroundStyle(.primary)
                                Text(verbatim: profile.handle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("About Mapsake")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showWhatsNew) {
            if let release = WhatsNew.latest {
                WhatsNewView(release: release).environment(appState)
            }
        }
    }

    private func open(_ profile: SocialProfile) {
        if let appURL = profile.appURL, UIApplication.shared.canOpenURL(appURL) {
            Log.ui.info("Opening Mapsake \(profile.id, privacy: .public) profile in its app")
            UIApplication.shared.open(appURL)
        } else {
            Log.ui.info("Opening Mapsake \(profile.id, privacy: .public) profile on the web")
            openURL(profile.webURL)
        }
    }
}

private struct MapsakeRepositoryLink: View {
    var body: some View {
        Link(destination: URL(string: "https://github.com/swiftyspiffy/Mapsake")!) {
            DeveloperLinkLabel(title: String(localized: "Mapsake on GitHub"),
                               detail: String(localized: "View the app’s source code"), logo: "logo_github")
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the Mapsake project on GitHub.")
        .accessibilityIdentifier("about.github")
    }
}

private struct DeveloperProfileView: View {
    @State private var copied = false

    var body: some View {
        List {
            Section {
                VStack(spacing: 9) {
                    Image("developerProfile")
                        .resizable().scaledToFill().frame(width: 112, height: 112)
                        .clipShape(Circle()).overlay(Circle().stroke(.white, lineWidth: 3))
                        .accessibilityHidden(true)
                    Text(verbatim: "Cole").font(.system(.title, design: .rounded, weight: .bold))
                    Text("Developer of Mapsake").font(.headline).foregroundStyle(Color.mint)
                }
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .listRowBackground(
                    LinearGradient(colors: [Color(red: 0.07, green: 0.15, blue: 0.30),
                                            Color(red: 0.03, green: 0.27, blue: 0.32)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay(alignment: .trailing) {
                            Image(systemName: "globe.europe.africa.fill")
                                .font(.system(size: 260)).foregroundStyle(.white.opacity(0.08))
                                .offset(x: 78, y: 32).accessibilityHidden(true)
                        }
                        .clipped()
                )
            }

            Section {
                Link(destination: URL(string: "https://mapsake.app")!) {
                    Label("mapsake.app", systemImage: "globe")
                }
                if HostedServices.enabled {
                    NavigationLink {
                        FeedbackView(preselectedCategory: .other)
                    } label: {
                        Label("Send feedback", systemImage: "bubble.left.and.bubble.right")
                    }
                    .accessibilityIdentifier("developer.feedback")
                } else {
                    Link(destination: URL(string: "mailto:swiftyspiffy@gmail.com?subject=Mapsake%20feedback")!) {
                        Label("Send feedback", systemImage: "envelope")
                    }
                    .accessibilityIdentifier("developer.feedback.email")
                }
                LabeledContent("Version", value: FeedbackService.appVersion)
            }

            Section("Connect with Cole") {
                social(String(localized: "Email"), "swiftyspiffy@gmail.com", "mailto:swiftyspiffy@gmail.com",
                       symbol: "envelope.fill", color: .pink)
                social("GitHub", "swiftyspiffy", "https://github.com/swiftyspiffy", logo: "logo_github")
                social("Instagram", "@swiftyspiffy", "https://instagram.com/swiftyspiffy",
                       symbol: "camera.fill", color: .purple)
                social("X", "@swiftyspiffy", "https://x.com/swiftyspiffy", logo: "logo_x")
                social("Twitch", "swiftyspiffy", "https://twitch.tv/swiftyspiffy", logo: "logo_twitch", color: .purple)
                Button {
                    UIPasteboard.general.string = "swiftyspiffy"
                    copied = true
                } label: {
                    DeveloperLinkLabel(title: "Discord", detail: copied ? String(localized: "Copied") : "swiftyspiffy",
                                       logo: "logo_discord", color: .indigo, action: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("developer.discord")
                .accessibilityHint("Copy Discord username")
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(2))
                    if !Task.isCancelled { copied = false }
                }
            }
        }
        .navigationTitle("Developer")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func social(_ name: String, _ handle: String, _ address: String, logo: String? = nil,
                        symbol: String = "", color: Color = .black) -> some View {
        Link(destination: URL(string: address)!) {
            DeveloperLinkLabel(title: name, detail: handle, logo: logo, symbol: symbol, color: color)
        }
        .buttonStyle(.plain)
    }
}

private struct DeveloperLinkLabel: View {
    @Environment(AppState.self) private var appState
    let title: String
    let detail: String
    let logo: String?
    var symbol: String = ""
    var color: Color = .black
    var action: String = "arrow.up.right"

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(color)
                if let logo {
                    ServiceIcon(logo).frame(width: 19, height: 19).foregroundStyle(.white)
                } else {
                    Image(systemName: symbol).foregroundStyle(.white)
                }
            }
            .frame(width: 38, height: 38)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title).font(.headline)
                Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Image(systemName: action).foregroundStyle(appState.accent).accessibilityHidden(true)
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}
