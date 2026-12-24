//
//  TravelDNACard.swift
//  Mapsake
//
//  The Travel DNA Passport card (vivid + classic pager styles) and the shareable card used by
//  the Story/Square share matrix. Every color derives from the lens palette (trait colors) and
//  the card accent (gradient, eyebrow, brand dot) at render time, so lens recolors and the
//  per-card paint editor recolor everything live.
//

import SwiftUI

// MARK: - Passport pager card

struct TravelDNACard: View {
    let data: PassportData
    let result: TravelDNAResult?
    let theme: ShareTheme
    let vivid: Bool

    private var traitColors: [Color] {
        guard data.brandColors.count >= 3 else { return [data.accent] }
        return TravelDNA.traitColors(visited: data.brandColors[0], lived: data.brandColors[1],
                                     next: data.brandColors[2], count: max(1, result?.present.count ?? 6))
    }

    /// The vivid gradient is always deep (accent toward near-black), so its text is white unless
    /// the paint editor supplied its own background + text.
    private var text: Color { vivid && theme.bgOverride == nil ? .white : theme.text }
    private var subtext: Color { vivid && theme.bgOverride == nil ? .white.opacity(0.75) : theme.subtext }

    var body: some View {
        let forming = result?.forming ?? true
        let content = VStack(alignment: .leading, spacing: 0) {
            HelixCanvas(spec: HelixSpec(
                colors: forming ? Array(repeating: HelixSpec.formingGray, count: 6) : traitColors,
                scores: forming ? Array(repeating: 0.5, count: 6) : (result?.scores ?? []),
                dim: forming, turns: 2.6, pad: 10, amp: 46, scale: 0.7))
                .frame(height: 150)
                .frame(maxWidth: .infinity)
            Group {
                if forming {
                    Text("My Travel DNA is still forming")
                } else {
                    Text("I'm a \(result?.primary?.name ?? "")")
                }
            }
            .font(.system(size: 24, weight: .bold))
            .foregroundStyle(text)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .padding(.top, 8)
            Group {
                if forming {
                    Text("\(min(result?.visitedCountries ?? 0, 3)) of 3 countries")
                } else if let flavor = result?.flavor {
                    Text("with a \(flavor.name) streak")
                }
            }
            .font(.system(size: 13.5))
            .foregroundStyle(subtext)
            .padding(.top, 3)
            .frame(minHeight: 18, alignment: .leading)
            HStack(spacing: 4) {
                ForEach(Array(traitColors.enumerated()), id: \.offset) { _, c in
                    Capsule().fill(forming ? HelixSpec.formingGray.opacity(0.4) : c).frame(height: 6)
                }
            }
            .padding(.top, 14)
            passportBrandFooter(data.brandColors, theme.with(text: text))
                .padding(.top, 16)
        }
        if vivid {
            content
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(dnaVividBackground(data.accent, theme))
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(data.accent.opacity(theme.isLight ? 0.28 : 0.34), lineWidth: 1))
        } else {
            content.passportCard(data.accent, theme: theme)
        }
    }
}

/// The Travel DNA vivid backdrop: the accent mixed toward near-black on a 165 degree axis (the
/// paint editor's background override wins when set). The design's stops sit at 0% / 52% / 135%;
/// the last is beyond the card edge, so the visible bottom is the 52%..135% blend sampled at 100%.
func dnaVividBackground(_ accent: Color, _ theme: ShareTheme) -> LinearGradient {
    let start = UnitPoint(x: 0.37, y: 0), end = UnitPoint(x: 0.63, y: 1)
    if let over = theme.bgOverride {
        return LinearGradient(colors: over, startPoint: start, endPoint: end)
    }
    let s = TravelDNA.vividStops(accent: accent)
    let bottom = TravelDNA.mix(s[1], s[2], (1.0 - 0.52) / (1.35 - 0.52))
    return LinearGradient(stops: [.init(color: s[0], location: 0),
                                  .init(color: s[1], location: 0.52),
                                  .init(color: bottom, location: 1)],
                          startPoint: start, endPoint: end)
}

// MARK: - Share card (Story 9:16 / Square 1:1, Vivid / Classic)

enum DNAShareFormat: String, CaseIterable, Identifiable {
    case story, square
    var id: String { rawValue }
    var title: String {
        switch self {
        case .story: String(localized: "Story")
        case .square: String(localized: "Square")
        }
    }
    /// Logical render size; ImageRenderer at 3x yields 1080x1920 / 1080x1080.
    var size: CGSize {
        switch self {
        case .story: CGSize(width: 360, height: 640)
        case .square: CGSize(width: 360, height: 360)
        }
    }
    var helixTurns: Double { self == .story ? 2.4 : 1.8 }
}

/// The full-bleed shareable card: helix on top, then the TRAVEL DNA eyebrow, "I'm a {archetype}",
/// the trait color strip, and the brand mark. All text flows through the localization pipeline.
struct DNAShareCard: View {
    let result: TravelDNAResult
    let accent: Color
    let brandColors: [Color]
    let format: DNAShareFormat
    let vivid: Bool
    let theme: ShareTheme

    private var traitColors: [Color] {
        guard brandColors.count >= 3 else { return [accent] }
        return TravelDNA.traitColors(visited: brandColors[0], lived: brandColors[1],
                                     next: brandColors[2], count: max(1, result.present.count))
    }
    private var text: Color { vivid && theme.bgOverride == nil ? .white : theme.text }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HelixCanvas(spec: HelixSpec(
                colors: traitColors, scores: result.scores,
                turns: format.helixTurns, pad: 8, amp: 40, scale: 0.65))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text("TRAVEL DNA")
                .font(.system(size: 12, weight: .bold))
                .kerning(1.6)
                .foregroundStyle(accent)
                .padding(.top, 8)
            Text("I'm a \(result.primary?.name ?? "")")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(text)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .padding(.top, 2)
            HStack(alignment: .center, spacing: 12) {
                HStack(spacing: 3) {
                    ForEach(Array(traitColors.enumerated()), id: \.offset) { _, c in
                        Capsule().fill(c).frame(height: 5)
                    }
                }
                (Text(verbatim: "Mapsake").foregroundColor(text)
                 + Text(verbatim: ".").foregroundColor(accent))
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize()
            }
            .padding(.top, 10)
        }
        .padding(20)
        .frame(width: format.size.width, height: format.size.height)
        .background(vivid
            ? AnyShapeStyle(dnaVividBackground(accent, theme))
            : AnyShapeStyle(LinearGradient(colors: theme.bgOverride ?? theme.bg, startPoint: .top, endPoint: .bottom)))
    }
}
