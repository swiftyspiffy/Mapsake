//
//  PublicPreviewCard.swift
//  Mapsake
//
//  The 1200x630 social-preview (og:image) for a public map link. Rendered deterministically by the
//  app (the website never has the user's data to draw it) and uploaded to CloudKit alongside the
//  snapshot; mapsake.app proxies it as the link's og:image. Reuses the flat map
//  (`WorldMapCanvas`) so it matches the in-app look. Synchronous on the main actor, like the other
//  share-card renders (PassportShareView.renderImage).
//

import SwiftUI

/// A flat world map with the user's marked countries colored per lens, plus a name + headline.
struct PublicPreviewCard: View {
    let displayName: String
    let headline: String          // e.g. "47 countries · 21% of the world"
    let visited: Set<String>      // union of marked country ISO2s (the fill set)
    let colors: [String: Color]   // iso2 -> lens accent

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [Color(white: 0.12), Color(white: 0.04)],
                           startPoint: .top, endPoint: .bottom)
            WorldMapCanvas(visited: visited, land: Color(white: 0.20),
                           visitedColor: .orange, background: .clear,
                           colors: colors, fill: true)
                .padding(.horizontal, 40)
                .padding(.top, 24)
                .padding(.bottom, 120)
            // Headline block.
            VStack(alignment: .leading, spacing: 6) {
                Text(displayName)
                    .font(.system(size: 54, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text(headline)
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .padding(40)
            // Brand mark, bottom-trailing.
            VStack { Spacer(); HStack { Spacer()
                HStack(spacing: 4) {
                    Text("Mapsake").font(.system(size: 26, weight: .heavy, design: .rounded))
                    Circle().fill(Color(red: 0.96, green: 0.62, blue: 0.20)).frame(width: 9, height: 9)
                }
                .foregroundStyle(.white.opacity(0.85))
                .padding(40)
            } }
        }
        .frame(width: 1200, height: 630)
    }
}

enum PublicPreviewRenderer {
    /// Build + render the preview card from the live data, returning JPEG bytes for CloudKit upload.
    @MainActor
    static func renderJPEG(marks: MarkController, appState: AppState, lenses: Set<TravelStatus>) -> Data {
        let chosen = lenses.isEmpty ? Set(TravelStatus.allCases) : lenses
        var colors: [String: Color] = [:]
        var union: Set<String> = []
        // Iterate next → lived → visited so visited wins the color where a country is in several lenses.
        for lens in [TravelStatus.next, .lived, .visited] where chosen.contains(lens) {
            let codes = marks.countryCodes(status: lens)
            union.formUnion(codes)
            for c in codes { colors[c] = appState.accent(for: lens) }
        }
        let count = appState.countedCount(union)
        let percent = appState.worldPercent(union)
        let headline = String(localized: "\(count) countries · \(percent)% of the world")
        let card = PublicPreviewCard(displayName: marks.profile?.displayName ?? String(localized: "Me"),
                                     headline: headline, visited: union, colors: colors)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 1          // the card is already 1200x630 points
        renderer.isOpaque = true
        let image = renderer.uiImage ?? UIImage()
        return image.jpegData(compressionQuality: 0.8) ?? Data()
    }
}
