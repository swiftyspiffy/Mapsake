//
//  SettingsView.swift
//  Mapsake
//
//  Presented from the Profile cog. The first screen stays deliberately short: four stable category
//  rows, with every existing destination one level deeper and searchable directly.
//

import SwiftUI
import StoreKit
import UIKit
import OSLog

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState

    @State private var searchText = ""

    var body: some View {
        NavigationStack {
            List {
                if searchText.isEmpty {
                    Section {
                        ForEach(SettingsNavigationCatalog.categories) { category in
                            NavigationLink {
                                SettingsCategoryView(
                                    category: category,
                                    dismissSettings: { dismiss() })
                            } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: category.icon)
                                        .font(.title3.weight(.semibold))
                                        .foregroundStyle(appState.accent)
                                        .frame(width: 42, height: 42)
                                        .background(
                                            appState.accent.opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(category.title)
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                        Text(category.subtitle)
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .padding(.vertical, 5)
                                }
                            }
                            .accessibilityIdentifier("settings.category.\(category.id)")
                            .accessibilityElement(children: .combine)
                        }
                    }
                } else {
                    SettingsSearchResultsView(query: searchText)
                }
            }
            .frameContext("settings")
            .searchable(text: $searchText, prompt: "Search Settings")
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .recentChangesPresentation()
    }
}

private struct SettingsCategoryView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openURL) private var openURL

    let category: SettingsNavigationCategory
    let dismissSettings: () -> Void

    @State private var showRate = false
    @State private var syncStatus = DataSyncStatus.shared

    var body: some View {
        List {
            Section {
                ForEach(category.featureIDs, id: \.self) { featureID in
                    if (appState.movementEnabled || !["movementData", "movementDashboard"].contains(featureID)),
                       let feature = SettingsNavigationCatalog.feature(featureID) {
                        NavigationLink {
                            SettingsFeatureDestinationView(featureID: feature.id)
                        } label: {
                            HStack {
                                Label(feature.title, systemImage: feature.icon)
                                Spacer()
                                if feature.id == "manageData", syncStatus.needsAttention {
                                    Image(systemName: "exclamationmark.icloud.fill")
                                        .foregroundStyle(.orange)
                                        .accessibilityLabel("iCloud sync needs attention")
                                }
                            }
                        }
                        .accessibilityIdentifier(destinationIdentifier(feature.id))
                    }
                }

                if category.id == "customize" {
                    NavigationLink {
                        AtlasControlsSettingsView()
                    } label: {
                        Label("Controls", systemImage: "switch.2")
                    }
                    .accessibilityIdentifier("settings.controls")
                    NavigationLink {
                        SettingsToolsView()
                    } label: {
                        Label("Search, import, export, or reset settings", systemImage: "slider.horizontal.3")
                    }
                    .accessibilityIdentifier("settings.tools")
                }

                if category.id == "support" {
                    Button { showRate = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "star.fill")
                                .foregroundStyle(.yellow)
                                .frame(width: 26)
                            (Text("Rate ").foregroundColor(.primary)
                             + Text(verbatim: "Mapsake").foregroundColor(.primary)
                             + Text(verbatim: ".").foregroundColor(appState.accent))
                                .font(.body)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        AboutSettingsView(dismissSettings: dismissSettings)
                    } label: {
                        Label("About Mapsake", systemImage: "info.circle")
                    }
                }
            }
        }
        .frameContext("settings.\(category.id)")
        .navigationTitle(category.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showRate) {
            RateThanksView(accent: appState.accent) {
                showRate = false
                openURL(FeedbackService.writeReviewURL)
            }
        }
    }

    private func destinationIdentifier(_ featureID: String) -> String {
        switch featureID {
        case "photoRoutes": "settings.photoRoutes.open"
        case "dataHealth": "settings.dataHealth"
        case "provenance": "settings.provenance"
        case "bulkEdit": "settings.bulkEdit"
        case "changeHistory": "settings.changeHistory"
        default: "settings.destination.\(featureID)"
        }
    }
}

/// Thank the user before the rating prompt.
private struct RateThanksView: View {
    let accent: Color
    let onRate: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "heart.fill")
                .font(.system(size: 38))
                .foregroundStyle(.pink)
                .symbolEffect(.bounce, options: .nonRepeating)
            Text("Thanks for your rating and review on the app store, it means a lot!")
                .font(.headline)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
            Button(action: onRate) {
                Text("Rate!")
                    .primaryCTA(fill: accent)
            }
            .buttonStyle(.pressableSoft)
            .padding(.horizontal, 16).padding(.top, 4)
            Button("Maybe later") { dismiss() }
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(24)
        .presentationDetents([.height(300)])
        .presentationDragIndicator(.visible)
        .presentationBackground(.regularMaterial)
    }
}

#Preview {
    SettingsView()
        .environment(AppState())
        .environment(MarkController())
        .environment(ProManager())
        .preferredColorScheme(.dark)
}

struct AtlasControlsSettingsView: View {
    @Environment(AppState.self) private var appState
    var body: some View {
        @Bindable var appState = appState
        List {
            Section {
                Toggle("Travel lens selector", isOn: $appState.showAtlasLensSelector)
                    .accessibilityIdentifier("settings.controls.lenses")
            } header: { Text("Controls") } footer: {
                Text("Show Visited, Lived, Next, and Combined controls on Atlas. When hidden, Atlas shows all three together.")
            }
            Section {
                NavigationLink { RatingCriteriaSettingsView() } label: { Label("Rating criteria", systemImage: "star.bubble") }
                    .accessibilityIdentifier("settings.controls.ratingCriteria")
            }
        }
        .navigationTitle("Controls")
        .onChange(of: appState.showAtlasLensSelector) { _, _ in
            Log.ui.info("Atlas lens control preference changed")
            ConfigurationSyncSignal.changed(immediately: true)
        }
    }
}
