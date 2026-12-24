//
//  StampGalleryShareCards.swift
//  Mapsake
//
//  Beautiful, shareable collage cards for a continent's or a country's passport stamps, fed through the
//  existing PassportShareView (so IG / Photos / Messages / Copy / light-dark all come for free). Stamp
//  images load asynchronously but ImageRenderer is synchronous, so GalleryShareView preloads the thumbnails
//  into memory first, then hands the resolved [UUID: UIImage] to a card that renders synchronously.
//  iOS / iPad / Mac only.
//

#if !os(tvOS) && !APPCLIP
import SwiftUI
import UIKit

/// What a gallery share targets.
enum GalleryShareTarget: Identifiable {
    case continent(code: String, name: String)
    case country(iso2: String)
    var id: String {
        switch self {
        case .continent(let code, _): "c:\(code)"
        case .country(let iso2): "k:\(iso2)"
        }
    }
}

extension PassportData {
    /// A minimal stand-in so stamp collages can ride PassportShareView. `iso` is left empty so the
    /// rotating-globe reel button stays hidden; the header is overridden via `headerTitle`.
    @MainActor
    static func stampGallery(accent: Color, brandColors: [Color]) -> PassportData {
        PassportData(lensTitle: "", regionTitle: "", accent: accent, profileName: "Me",
                     countries: 0, percent: 0, total: 0, continents: 0, continentsTotal: 7,
                     regions: 0, cities: 0, airports: 0, flags: [], iso: [], colors: nil, verb: "",
                     brandColors: brandColors, passportHeaderTitle: "Passport Stamps")
    }
}

/// Presents PassportShareView for a continent / country stamp collage, after preloading the stamp images.
struct GalleryShareView: View {
    let target: GalleryShareTarget
    /// The pool to filter from (the whole gallery, or a single stack's stamps).
    let stamps: [PassportStamp]

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var images: [UUID: UIImage] = [:]
    @State private var loading = true

    private let gaz = GazetteerService.shared
    private var cap: Int { if case .continent = target { 12 } else { 9 } }

    /// Stamps for this target, newest first (the store's order).
    private var targetStamps: [PassportStamp] {
        switch target {
        case .continent(let code, _):
            return stamps.filter { (gaz.continentByISO2[normalizedISO2($0.countryISO2)] ?? "") == code }
        case .country(let iso2):
            return stamps.filter { normalizedISO2($0.countryISO2) == normalizedISO2(iso2) }
        }
    }

    private var title: String {
        switch target {
        case .continent(_, let name): name
        case .country(let iso2): PlaceNameLocalization.countryName(iso2: iso2)
        }
    }

    private var accent: Color {
        switch target {
        case .continent(let code, _): ContinentPalette.color(for: code)
        case .country(let iso2): ContinentPalette.color(for: gaz.continentByISO2[normalizedISO2(iso2)] ?? "")
        }
    }

    private var brandColors: [Color] {
        [appState.accent(for: .visited), appState.accent(for: .lived), appState.accent(for: .next)]
    }

    var body: some View {
        Group {
            if loading {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.06, green: 0.07, blue: 0.13), .black],
                                   startPoint: .top, endPoint: .bottom).ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large).tint(.white)
                        Text("Preparing your stamps…").font(.subheadline).foregroundStyle(.white)
                    }
                    VStack { HStack { Button { dismiss() } label: { Image(systemName: "xmark").padding() }.tint(.white); Spacer() }; Spacer() }
                }
                .environment(\.colorScheme, .dark)
            } else {
                PassportShareView(
                    kind: .stamps,
                    data: .stampGallery(accent: accent, brandColors: brandColors),
                    breakdown: [],
                    cardOverride: { theme in AnyView(card(theme)) },
                    headerTitle: title)
                .environment(appState)
            }
        }
        .task { await preload() }
    }

    @ViewBuilder
    private func card(_ theme: ShareTheme) -> some View {
        let shown = Array(targetStamps.prefix(cap))
        let extra = max(0, targetStamps.count - shown.count)
        switch target {
        case .continent(let code, let name):
            ContinentStampsCard(name: name, code: code, stamps: shown, extra: extra,
                                countryCount: distinctCountries, totalStamps: targetStamps.count,
                                images: images, accent: accent, brandColors: brandColors, theme: theme)
        case .country(let iso2):
            CountryStampsCard(iso2: iso2, name: title, stamps: shown, extra: extra,
                              totalStamps: targetStamps.count, images: images,
                              accent: accent, brandColors: brandColors, theme: theme)
        }
    }

    private var distinctCountries: Int {
        Set(targetStamps.map { normalizedISO2($0.countryISO2) }).count
    }

    private func preload() async {
        var dict: [UUID: UIImage] = [:]
        for s in targetStamps.prefix(cap) {
            if let img = await StampImageLoader.thumbnail(for: s) { dict[s.id] = img }
        }
        images = dict
        loading = false
    }
}

// MARK: - Cards

struct ContinentStampsCard: View {
    let name: String
    let code: String
    let stamps: [PassportStamp]
    let extra: Int
    let countryCount: Int
    let totalStamps: Int
    let images: [UUID: UIImage]
    let accent: Color
    let brandColors: [Color]
    var theme: ShareTheme = .dark

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: continentIcon(code)).font(.title2).foregroundStyle(.white)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.title2.bold()).foregroundStyle(.white)
                    Text(verbatim: "\(countriesCountText(countryCount)) · \(stampsCountText(totalStamps))")
                        .font(.caption).foregroundStyle(.white.opacity(0.8))
                }
            }
            StampCollage(stamps: stamps, extra: extra, images: images, columns: 3, showFlags: true)
            passportBrandFooter(brandColors, theme)
        }
        .passportCardVivid(accent, theme: theme)
    }
}

struct CountryStampsCard: View {
    let iso2: String
    let name: String
    let stamps: [PassportStamp]
    let extra: Int
    let totalStamps: Int
    let images: [UUID: UIImage]
    let accent: Color
    let brandColors: [Color]
    var theme: ShareTheme = .dark

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text(countryFlag(iso2)).font(.system(size: 34))
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.title2.bold()).foregroundStyle(theme.text)
                    Text(stampsCountText(totalStamps))
                        .font(.caption).foregroundStyle(theme.subtext)
                }
            }
            StampCollage(stamps: stamps, extra: extra, images: images, columns: 3, showFlags: false)
            passportBrandFooter(brandColors, theme)
        }
        .passportCard(accent, theme: theme)
    }
}

/// A grid of square stamp tiles laid out in non-lazy rows (so ImageRenderer captures every tile), with a
/// trailing "+N more" tile when capped.
private struct StampCollage: View {
    let stamps: [PassportStamp]
    let extra: Int
    let images: [UUID: UIImage]
    let columns: Int
    let showFlags: Bool

    var body: some View {
        let items = rows()
        VStack(spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 8) {
                    ForEach(row) { cell in tile(cell) }
                    if row.count < columns {
                        ForEach(0..<(columns - row.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func tile(_ cell: Cell) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.10))
            switch cell.kind {
            case .stamp(let stamp):
                if let img = images[stamp.id] {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Image(systemName: "seal.fill").font(.title2).foregroundStyle(.white.opacity(0.55))
                }
            case .more(let n):
                Text("+\(n)").font(.headline.bold()).foregroundStyle(.white)
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(alignment: .bottomLeading) {
            if showFlags, case .stamp(let stamp) = cell.kind {
                Text(countryFlag(stamp.countryISO2)).font(.caption2).padding(2)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 4)).padding(3)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.12)))
    }

    private struct Cell: Identifiable {
        enum Kind { case stamp(PassportStamp); case more(Int) }
        let id: String
        let kind: Kind
    }

    private func rows() -> [[Cell]] {
        var cells: [Cell] = stamps.map { Cell(id: $0.id.uuidString, kind: .stamp($0)) }
        if extra > 0 { cells.append(Cell(id: "more", kind: .more(extra))) }
        return stride(from: 0, to: cells.count, by: columns).map { Array(cells[$0..<min($0 + columns, cells.count)]) }
    }
}
#endif
