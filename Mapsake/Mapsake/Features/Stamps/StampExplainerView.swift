//
//  StampExplainerView.swift
//  Mapsake
//
//  Explains how passport stamps work. Two styles: `.firstRun` (shown before the first scan and from the
//  wall/gallery menu: we reference your photo, deleting the original removes the stamp) and `.flow` (the
//  gallery's empty state: create a passport book, add stamps, we link each to its place). Making the
//  "delete the source -> the stamp goes away" contract explicit up front keeps it a deliberate choice.
//

import SwiftUI

struct StampExplainerView: View {
    enum Style { case firstRun, flow }

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    var style: Style = .firstRun
    /// nil when shown purely as info; set to the start action on a first-run / empty-state gate.
    var onStart: (() -> Void)?

    private var accent: Color { appState.accent }

    private var title: LocalizedStringKey {
        style == .flow ? "How passport stamps work" : "Scan your passport stamps"
    }
    private var ctaLabel: LocalizedStringKey {
        style == .flow ? "Get started" : "Start scanning"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Image(systemName: style == .flow ? "books.vertical.fill" : "checkmark.seal.fill")
                        .font(.system(size: 48))
                        .foregroundStyle(accent)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)

                    Text(title)
                        .font(.title2.bold())
                        .frame(maxWidth: .infinity, alignment: .center)

                    if style == .flow {
                        point("book.closed.fill", "Add your passport book",
                              "Start with the passport in your pocket. Scan its photo page and we'll fill in the details, or add one by hand.")
                        point("camera.viewfinder", "Scan your stamps",
                              "Photograph each stamp. We read what we can and suggest the country, the date, and even the airport. You confirm with a tap.")
                        point("map.fill", "We place every stamp",
                              "Each stamp is linked to its country, and where we can, the region, city, or airport you entered through, and added to your map.")
                        point("externaldrive.badge.icloud", "Your photos stay yours",
                              "Mapsake keeps only a reference to the photo in your library. It never stores a copy of your passport.")
                    } else {
                        point("camera.viewfinder", "Point your camera at a stamp",
                              "We read what we can and suggest the country. You confirm with a tap, so a hard-to-read stamp is never a dead end.")
                        point("externaldrive.badge.icloud", "Your photo stays in your library",
                              "Mapsake keeps only a reference to the photo in your library (Photos, Immich, or Google Drive). It never stores a copy of your passport.")
                        point("trash", "Delete the photo, remove the stamp",
                              "Because the stamp links to the original, deleting that photo from your library removes the stamp here too.")
                    }
                }
                .padding(24)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background)
            .navigationTitle("How stamps work")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if onStart == nil {
                    ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let onStart {
                    Button {
                        dismiss()
                        onStart()
                    } label: {
                        Text(ctaLabel)
                            .font(.headline)
                            .frame(maxWidth: .infinity).padding(.vertical, 14)
                            .background(Theme.controlTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundStyle(Theme.controlForeground)
                    }
                    .buttonStyle(.pressable)
                    .padding(.horizontal, 24).padding(.bottom, 12)
                    .frame(maxWidth: 520).frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func point(_ icon: String, _ title: LocalizedStringKey, _ body: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(accent)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(body).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}
