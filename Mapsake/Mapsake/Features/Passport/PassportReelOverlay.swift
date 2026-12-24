//
//  PassportReelOverlay.swift
//  Mapsake
//
//  The stats overlay composited over the rotating-globe reel: a flags row, a headline, a sub-stat
//  line, and the branded wordmark, anchored to the lower third over a soft scrim so it reads over
//  the globe. Rendered once to a transparent UIImage (ImageRenderer, isOpaque = false) and drawn on
//  every video frame by GlobeReelRenderer. Reuses PassportData + ShareTheme + countryFlag.
//

import SwiftUI

struct PassportReelOverlay: View {
    let data: PassportData
    var theme: ShareTheme = .dark

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 12) {
                if !data.flags.isEmpty {
                    Text(data.flags.prefix(16).joined())
                        .font(.system(size: 21))
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                }
                Text(headline)
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .foregroundStyle(theme.text)
                    .multilineTextAlignment(.center)
                Text(subline)
                    .shareSensitive(.places)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(theme.subtext)
                    .multilineTextAlignment(.center)
                wordmark.padding(.top, 2)
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 52)
            .frame(maxWidth: .infinity)
            .background(
                LinearGradient(colors: [theme.bg.last?.opacity(0) ?? .clear,
                                        theme.bg.last?.opacity(0.85) ?? .black.opacity(0.85)],
                               startPoint: .top, endPoint: .bottom)
                .frame(height: 320)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .allowsHitTesting(false)
            )
        }
    }

    /// Per-lens localized headline. PassportData carries only the lens verb (not the lens), so the
    /// verb is matched back against the PassportLens.verb strings to pick the full plural-aware key.
    private var headline: String {
        switch data.verb {
        case String(localized: "I've lived in"): String(localized: "I've lived in \(data.countries) countries")
        case String(localized: "I'm headed to"): String(localized: "I'm headed to \(data.countries) countries")
        case String(localized: "I've explored"): String(localized: "I've explored \(data.countries) countries")
        default: String(localized: "I've been to \(data.countries) countries")
        }
    }

    private var subline: String {
        var parts = [data.region.fractionCaption(percent: data.percent)]
        if data.continents > 0 { parts.append(String(localized: "\(data.continents) continents")) }
        if data.cities > 0 { parts.append(String(localized: "\(data.cities) cities")) }
        return parts.joined(separator: "  ·  ")
    }

    private var wordmark: some View {
        let accent = data.brandColors.first ?? .orange
        return (Text(verbatim: "Mapsake").foregroundColor(theme.text)
                + Text(verbatim: ".").foregroundColor(accent))
            .font(.system(size: 17, weight: .bold, design: .rounded))
    }
}
