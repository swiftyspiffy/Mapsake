//
//  AppearanceSettingsView.swift
//  Mapsake
//
//  The Appearance hub (Settings > Appearance): lens colors (palettes + per-lens pickers),
//  the app theme (folded in from the old ThemeView push), the app icon, and the language
//  row that deep-links to iOS Settings. Pushed inside the Settings NavigationStack.
//

import SwiftUI
import UIKit
import OSLog

struct AppearanceSettingsView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var appState = appState
        List {
            lensColorsSection
            themeSection
            iconAndLanguageSection
        }
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var lensColorsSection: some View {
        @Bindable var appState = appState
        return Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(LensPalette.all) { p in
                        Button { appState.applyLensPalette(p) } label: {
                            VStack(spacing: 6) {
                                HStack(spacing: 3) {
                                    Circle().fill(p.visited).frame(width: 16, height: 16)
                                    Circle().fill(p.lived).frame(width: 16, height: 16)
                                    Circle().fill(p.next).frame(width: 16, height: 16)
                                }
                                Text(p.name).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
            ColorPicker(selection: $appState.visitedColor, supportsOpacity: false) {
                lensLabel(.visited, appState.visitedColor)
            }
            ColorPicker(selection: $appState.livedColor, supportsOpacity: false) {
                lensLabel(.lived, appState.livedColor)
            }
            ColorPicker(selection: $appState.nextColor, supportsOpacity: false) {
                lensLabel(.next, appState.nextColor)
            }
            if !appState.usesDefaultColors {
                Button("Reset to default colors") { appState.resetColors() }
            }
        } header: {
            Text("Lens colors")
        } footer: {
            Text("These colors recolor the whole app, including the atlas map and globe.")
        }
    }

    private var themeSection: some View {
        @Bindable var appState = appState
        return Section {
            Picker(selection: $appState.themeMode) {
                ForEach(ThemeMode.allCases) { mode in
                    Label(mode.label, systemImage: mode.icon).tag(mode)
                }
            } label: {
                Label("Theme", systemImage: "circle.lefthalf.filled")
            }
            .pickerStyle(.menu)
            .mapsakeSensoryFeedback(.selection, trigger: appState.themeMode)
            .onChange(of: appState.themeMode) { _, mode in
                Log.app.info("Theme set to \(mode.rawValue, privacy: .public)")
            }
        } footer: {
            Text("System follows your device's appearance. Light and dark also apply to the maps and globe.")
        }
    }

    private var iconAndLanguageSection: some View {
        Section {
            NavigationLink {
                AppIconView()
            } label: {
                Label("App Icon", systemImage: "app.badge")
            }
            Button {
                Log.app.info("Opening iOS Settings for language selection")
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                HStack {
                    Label("Language", systemImage: "globe")
                    Spacer()
                    Image(systemName: "arrow.up.forward.app")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .tint(.primary)
        }
    }

    private func lensLabel(_ status: TravelStatus, _ color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: status.systemImage)
                .foregroundStyle(color)
                .frame(width: 24)
            Text(status.localizedTitle)
        }
    }
}
