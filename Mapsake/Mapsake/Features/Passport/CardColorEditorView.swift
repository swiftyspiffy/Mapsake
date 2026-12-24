//
//  CardColorEditorView.swift
//  Mapsake
//
//  The per-card color editor (the paintbrush button on each passport card). Pick the background
//  fade, text, and highlight colors, or tap a preset; the change is saved per card in AppState and
//  applied both in the tab and in the shared image. A live preview shows the colors as you edit.
//

import SwiftUI

struct CardColorEditorView: View {
    let kind: PassportCardKind
    let baseTheme: ShareTheme
    let baseAccent: Color

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var fadeTop: Color
    @State private var fadeBottom: Color
    @State private var text: Color
    @State private var accent: Color
    @State private var suppressSave = false   // skip save() while seeding / resetting programmatically

    init(kind: PassportCardKind, baseTheme: ShareTheme, baseAccent: Color) {
        self.kind = kind
        self.baseTheme = baseTheme
        self.baseAccent = baseAccent
        let def = CardColors.defaultFade(kind: kind, base: baseTheme, accent: baseAccent)
        _fadeTop = State(initialValue: def.top)
        _fadeBottom = State(initialValue: def.bottom)
        _text = State(initialValue: baseTheme.text)
        _accent = State(initialValue: baseAccent)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    preview
                    presetRow
                    VStack(spacing: 4) {
                        colorRow("Background top", $fadeTop)
                        Divider()
                        colorRow("Background bottom", $fadeBottom)
                        Divider()
                        colorRow("Text", $text)
                        Divider()
                        colorRow("Highlight", $accent)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    Button(role: .destructive) { reset() } label: {
                        Label("Reset to default", systemImage: "arrow.uturn.backward")
                    }
                }
                .padding()
                .frame(maxWidth: 540)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background)
            .navigationTitle("\(kind.title) colors")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .onAppear { suppressSave = true; seedFromOverride(); DispatchQueue.main.async { suppressSave = false } }
            .onChange(of: fadeTop) { _, _ in save() }
            .onChange(of: fadeBottom) { _, _ in save() }
            .onChange(of: text) { _, _ in save() }
            .onChange(of: accent) { _, _ in save() }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("78%").font(.system(size: 52, weight: .heavy, design: .rounded)).foregroundStyle(accent)
            Text("of the world").font(.title3.weight(.semibold)).foregroundStyle(text)
            Text("42 countries, 4 continents").font(.subheadline).foregroundStyle(text.opacity(0.7))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .background(LinearGradient(colors: [fadeTop, fadeBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(accent.opacity(0.3)))
    }

    private var presetRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(CardColors.presets) { p in
                    Button { apply(p) } label: {
                        VStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(LinearGradient(colors: [p.top, p.bottom], startPoint: .top, endPoint: .bottom))
                                .frame(width: 54, height: 54)
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.2)))
                                .overlay(Circle().fill(p.accent).frame(width: 12, height: 12).padding(6), alignment: .bottomTrailing)
                            Text(p.name).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private func colorRow(_ title: String, _ binding: Binding<Color>) -> some View {
        ColorPicker(title, selection: binding, supportsOpacity: false)
            .padding(.vertical, 6)
    }

    private func apply(_ p: CardColorPreset) {
        fadeTop = p.top; fadeBottom = p.bottom; text = p.text; accent = p.accent
    }

    private func seedFromOverride() {
        guard let o = appState.cardOverride(kind) else { return }
        if let c = o.fadeTop.flatMap({ Color(hexRGBA: $0) }) { fadeTop = c }
        if let c = o.fadeBottom.flatMap({ Color(hexRGBA: $0) }) { fadeBottom = c }
        if let c = o.text.flatMap({ Color(hexRGBA: $0) }) { text = c }
        if let c = o.accent.flatMap({ Color(hexRGBA: $0) }) { accent = c }
    }

    private func save() {
        guard !suppressSave else { return }
        appState.setCardOverride(
            CardColorOverride(fadeTop: fadeTop.hexRGBA, fadeBottom: fadeBottom.hexRGBA,
                              text: text.hexRGBA, accent: accent.hexRGBA),
            for: kind)
    }

    private func reset() {
        suppressSave = true
        appState.setCardOverride(nil, for: kind)
        let def = CardColors.defaultFade(kind: kind, base: baseTheme, accent: baseAccent)
        fadeTop = def.top; fadeBottom = def.bottom; text = baseTheme.text; accent = baseAccent
        DispatchQueue.main.async { suppressSave = false }
    }
}
