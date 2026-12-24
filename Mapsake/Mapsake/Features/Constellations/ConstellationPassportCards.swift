//
//  ConstellationPassportCards.swift
//  Mapsake
//
//  The Constellations passport card pair: (a) the vivid sky card, a real SceneKit snapshot of
//  the constellation with the connection counts, and (b) the classic facts card, the strongest
//  connection families with their places. Standard card chrome, so they sit in the pager like
//  every passport card; the share button routes to the dedicated constellation share (the
//  per-card paint editor is hidden, like Travel DNA, because the sky's colors are its own).
//

import SwiftUI

// MARK: - Vivid: the sky itself

struct ConstellationSkyPassportCard: View {
    let data: PassportData
    let snapshot: UIImage?
    let connectionCount: Int
    let placeCount: Int
    var theme: ShareTheme = .dark

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("CONSTELLATIONS")
                .font(.system(size: 11, weight: .bold))
                .kerning(1.6)
                .foregroundStyle(PassportPalette.highlight(data.accent, theme))
            if connectionCount == 0 {
                Text("Your constellation is still forming. Mapsake is studying your photos in the background.")
                    .font(.callout)
                    .foregroundStyle(theme.text.opacity(0.75))
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
            } else {
                Group {
                    if let snapshot {
                        Image(uiImage: snapshot)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .shareSensitive(.places)
                            .accessibilityLabel(Text("CONSTELLATIONS"))
                            .accessibilityIdentifier("passport.constellationRaster")
                    } else {
                        Rectangle().fill(.black.opacity(0.3))
                            .overlay(ProgressView().tint(.white.opacity(0.4)))
                    }
                }
                .frame(height: 190)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                Text("\(connectionCount) connections across \(placeCount) places")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(theme.text.opacity(0.85))
            }
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCardVivid(data.accent, theme: theme)
    }
}

// MARK: - Classic: the strongest connections

struct ConstellationFactsCard: View {
    let data: PassportData
    let threads: [ConstellationThread]
    let places: [String: ConstellationPlace]
    var theme: ShareTheme = .dark

    private var rows: [(symbol: String, title: Text, caption: String)] {
        threads.prefix(4).map { thread in
            let names = thread.placeKeys.prefix(3).compactMap { places[$0]?.name }.joined(separator: " · ")
            let title: Text = switch thread.family {
            case .motif(let m): Text(m.displayName)
            case .visualEcho: Text("A visual echo")
            case .ritual: Text("Same week every year")
            case .light(let l): Text(l.displayName)
            }
            let symbol: String = switch thread.family {
            case .motif(let m): m.systemImage
            case .visualEcho: "sparkles"
            case .ritual: "arrow.triangle.2.circlepath"
            case .light(let l): l.systemImage
            }
            return (symbol, title, names)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("CONSTELLATIONS")
                .font(.system(size: 11, weight: .bold))
                .kerning(1.6)
                .foregroundStyle(PassportPalette.highlight(data.accent, theme))
            if rows.isEmpty {
                Text("Your constellation is still forming. Mapsake is studying your photos in the background.")
                    .font(.callout)
                    .foregroundStyle(theme.text.opacity(0.75))
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 10) {
                            Image(systemName: row.symbol)
                                .font(.subheadline)
                                .foregroundStyle(PassportPalette.highlight(data.accent, theme))
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                row.title
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.text)
                                Text(verbatim: row.caption).shareSensitive(.places)
                                    .font(.caption)
                                    .foregroundStyle(theme.text.opacity(0.65))
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
            passportBrandFooter(data.brandColors, theme)
        }
        .passportCard(data.accent, theme: theme)
    }
}
