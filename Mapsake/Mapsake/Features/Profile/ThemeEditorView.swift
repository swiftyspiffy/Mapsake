//
//  ThemeEditorView.swift
//  Mapsake
//
//  The custom-globe-theme editor (Settings → Globe → Customize theme). Pick the ocean, land, border,
//  and marked-outline colors, or start from a built-in palette; the result is saved in AppState as the
//  "Custom" GlobeTheme and applied to every showpiece globe / map surface (passport globe + reel,
//  place-story hero, achievement maps, the flat 2D map). A live preview updates as you edit.
//

import SwiftUI

struct ThemeEditorView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var ocean: Color
    @State private var land: Color
    @State private var border: Color
    @State private var markedBorder: Color
    @State private var suppressSave = false   // skip save() while seeding / resetting programmatically

    init() {
        let d = GlobeThemeOverride.default
        _ocean = State(initialValue: Color(hexRGBA: d.ocean) ?? .blue)
        _land = State(initialValue: Color(hexRGBA: d.land) ?? .green)
        _border = State(initialValue: Color(hexRGBA: d.border) ?? .gray)
        _markedBorder = State(initialValue: Color(hexRGBA: d.markedBorder) ?? .white)
    }

    // Built-in palettes offered as starting points.
    private struct PalettePreset: Identifiable {
        let name: LocalizedStringKey
        let key: String
        let p: GlobeTextureRenderer.Palette
        var id: String { key }
    }
    private let presets: [PalettePreset] = [
        .init(name: "Realistic", key: "realistic", p: .realistic),
        .init(name: "Night Lights", key: "nightLights", p: .nightLights),
        .init(name: "Terrain", key: "terrain", p: .terrain),
        .init(name: "Blueprint", key: "blueprint", p: .blueprint),
        .init(name: "Parchment", key: "parchment", p: .parchment),
        .init(name: "Vaporwave", key: "vaporwave", p: .vaporwave),
    ]

    // A handful of recognizable shapes so the preview reads as a real map.
    private let previewMarked: Set<String> = ["US", "BR", "FR", "ES", "IT", "JP", "AU", "ZA", "IN", "GB"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    preview
                    presetRow
                    VStack(spacing: 4) {
                        colorRow("Ocean", $ocean)
                        Divider()
                        colorRow("Land", $land)
                        Divider()
                        colorRow("Borders", $border)
                        Divider()
                        colorRow("Marked outline", $markedBorder)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    Text("Your custom theme applies to the globe, passport, and showpiece maps. The live Atlas keeps Apple's satellite imagery.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button(role: .destructive) { reset() } label: {
                        Label("Reset to default", systemImage: "arrow.uturn.backward")
                    }
                }
                .padding()
                .frame(maxWidth: 540)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background)
            .navigationTitle("Custom theme")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { applyAndDismiss() } } }
            .onAppear { suppressSave = true; seedFromOverride(); DispatchQueue.main.async { suppressSave = false } }
            .onChange(of: ocean) { _, _ in save() }
            .onChange(of: land) { _, _ in save() }
            .onChange(of: border) { _, _ in save() }
            .onChange(of: markedBorder) { _, _ in save() }
        }
    }

    private var preview: some View {
        WorldMapCanvas(visited: previewMarked,
                       land: land,
                       visitedColor: appState.visitedColor,
                       background: ocean)
            .frame(height: 190)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(markedBorder.opacity(0.5)))
    }

    private var presetRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(presets) { preset in
                    Button { apply(preset.p) } label: {
                        VStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(LinearGradient(colors: [Color(uiColor: preset.p.ocean), Color(uiColor: preset.p.land)],
                                                     startPoint: .top, endPoint: .bottom))
                                .frame(width: 54, height: 54)
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(uiColor: preset.p.markedBorder).opacity(0.8), lineWidth: 1.5))
                            Text(preset.name).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private func colorRow(_ title: LocalizedStringKey, _ binding: Binding<Color>) -> some View {
        ColorPicker(title, selection: binding, supportsOpacity: false)
            .padding(.vertical, 6)
    }

    private func apply(_ p: GlobeTextureRenderer.Palette) {
        ocean = Color(uiColor: p.ocean)
        land = Color(uiColor: p.land)
        border = Color(uiColor: p.border)
        markedBorder = Color(uiColor: p.markedBorder)
    }

    private func seedFromOverride() {
        let o = appState.globeThemeOverride
        if let c = Color(hexRGBA: o.ocean) { ocean = c }
        if let c = Color(hexRGBA: o.land) { land = c }
        if let c = Color(hexRGBA: o.border) { border = c }
        if let c = Color(hexRGBA: o.markedBorder) { markedBorder = c }
    }

    private func save() {
        guard !suppressSave else { return }
        appState.globeThemeOverride = GlobeThemeOverride(
            ocean: ocean.hexRGBA, land: land.hexRGBA,
            border: border.hexRGBA, markedBorder: markedBorder.hexRGBA)
    }

    private func reset() {
        suppressSave = true
        let d = GlobeThemeOverride.default
        appState.globeThemeOverride = d
        ocean = Color(hexRGBA: d.ocean) ?? .blue
        land = Color(hexRGBA: d.land) ?? .green
        border = Color(hexRGBA: d.border) ?? .gray
        markedBorder = Color(hexRGBA: d.markedBorder) ?? .white
        DispatchQueue.main.async { suppressSave = false }
    }

    /// Save, switch the active theme to Custom so the edit is visible, and close.
    private func applyAndDismiss() {
        save()
        appState.globeTheme = .custom
        dismiss()
    }
}
