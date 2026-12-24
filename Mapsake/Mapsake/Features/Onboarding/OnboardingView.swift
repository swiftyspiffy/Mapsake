//
//  OnboardingView.swift
//  Mapsake
//
//  A first-run path centered on the app's immediate value: build a private map from Photos.
//  Alternative imports stay available without competing with the primary action.
//

import SwiftUI
import OSLog

struct OnboardingView: View {
    @AppStorage("hasOnboarded") private var hasOnboarded = false
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(ImportCoordinator.self) private var importer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showBuild = false
    @State private var appear = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.08, green: 0.15, blue: 0.28), .black],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 24) {
                    Image("app_logo")
                        .resizable()
                        .frame(width: 104, height: 104)
                        .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
                        .shadow(color: .blue.opacity(0.5), radius: 26)
                        .scaleEffect(reduceMotion || appear ? 1 : 0.76)
                        .opacity(appear ? 1 : 0)
                        .animation(reduceMotion ? .easeIn(duration: 0.2)
                                                : .spring(response: 0.6, dampingFraction: 0.68), value: appear)

                    VStack(spacing: 12) {
                        brand
                            .font(.title3.weight(.semibold))
                        Text("Your private travel map is already in your photos.")
                            .font(.largeTitle.bold())
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("See your first places in under a minute. Mapsake reads photo dates and locations on this device, then turns them into a living atlas.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(spacing: 10) {
                        proofRow("iphone.gen3", "Processed on this device")
                        proofRow("person.crop.circle.badge.xmark", "Private by default")
                        proofRow("gift.fill", "Free, with every feature")
                    }
                    .padding(16)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20, style: .continuous))

                    VStack(spacing: 12) {
                        Button(action: startPhotoImport) {
                            Label("Build from my Photos", systemImage: "photo.stack.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.controlTint)
                        .foregroundStyle(Theme.controlForeground)

                        Button {
                            Log.app.info("Onboarding: other import sources")
                            showBuild = true
                        } label: {
                            Label("Other ways to start", systemImage: "square.and.arrow.down")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            appState.afterCover = .addPlace
                            hasOnboarded = true
                        } label: {
                            Label("Add a place", systemImage: "mappin.and.ellipse")
                                .frame(maxWidth: .infinity).padding(.vertical, 5)
                        }
                        .buttonStyle(.bordered)

                        Button("Explore Mapsake first", action: finishWithoutImport)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 34)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { appear = true }
        .fullScreenCover(isPresented: $showBuild) {
            BuildMapView() { hasOnboarded = true }
                .environment(appState)
                .environment(marks)
                .environment(importer)
        }
    }

    private var brand: Text {
        Text("Welcome to ").foregroundColor(.white.opacity(0.82))
            + Text(verbatim: "Mapsake").foregroundColor(.white)
            + Text(verbatim: ".").foregroundColor(appState.accent(for: .visited))
    }

    private func proofRow(_ icon: String, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(appState.accent(for: .visited))
                .frame(width: 24)
            Text(title).font(.subheadline.weight(.semibold))
            Spacer()
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        }
    }

    private func startPhotoImport() {
        Log.app.info("Onboarding: start Photos map")
        hasOnboarded = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            importer.start(.photos)
        }
    }

    private func finishWithoutImport() {
        hasOnboarded = true
        appState.tourPending = true
        Log.app.info("Onboarding finished: explore first")
    }
}

#Preview {
    OnboardingView()
        .environment(AppState())
        .environment(MarkController())
        .environment(ImportCoordinator())
}
