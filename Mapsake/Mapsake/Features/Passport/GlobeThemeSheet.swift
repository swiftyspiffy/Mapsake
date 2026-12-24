//
//  GlobeThemeSheet.swift
//  Mapsake
//
//  The globe personalization controls, presented right from the passport globe card (the "Theme"
//  button on it) so it's clear they style THIS globe and the other showpiece surfaces, not the live
//  MapKit Atlas. Map theme, a custom theme editor, the atmosphere glow color, and how brightly
//  marked places glow.
//

import SwiftUI

struct GlobeThemeSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var appState = appState
        NavigationStack {
            Form {
                Section {
                    Picker(selection: $appState.globeTheme) {
                        ForEach(GlobeTheme.allCases) { theme in
                            Text(theme.label).tag(theme)
                        }
                    } label: {
                        Label("Map theme", systemImage: "globe.americas.fill")
                    }
                    .pickerStyle(.menu)
                    .mapsakeSensoryFeedback(.selection, trigger: appState.globeTheme)
                    NavigationLink {
                        ThemeEditorView()
                    } label: {
                        Label("Customize theme", systemImage: "paintbrush.pointed.fill")
                    }
                    ColorPicker(selection: $appState.atmosphereColor, supportsOpacity: false) {
                        Label("Atmosphere glow", systemImage: "sun.haze.fill")
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Marked glow", systemImage: "sparkles")
                        Slider(value: $appState.globeGlowIntensity, in: 0.3...1.6)
                            .mapsakeSensoryFeedback(.selection, trigger: appState.globeGlowIntensity)
                    }
                } header: {
                    Text("Globe theme")
                } footer: {
                    Text("These styles apply to your passport globe, place stories, and shareable maps. The live Atlas keeps Apple's satellite imagery.")
                }
            }
            .navigationTitle("Globe theme")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
    }
}
