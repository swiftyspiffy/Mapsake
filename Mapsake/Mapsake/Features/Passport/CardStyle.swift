//
//  CardStyle.swift
//  Mapsake
//
//  The per-card color customization model. Each passport card kind can carry a user override
//  (fade colors, text color, highlight/accent), persisted in AppState. `CardColors.resolve` folds
//  an override over the card's defaults into an effective `ShareTheme` + accent, applied identically
//  in the tab and in the shared image. See CardColorEditorView for the editing UI.
//

import SwiftUI

/// Identifies each passport card style so its colors can be customized independently.
enum PassportCardKind: String, CaseIterable, Identifiable {
    case mapBig, mapClassic
    case statsBig, statsClassic
    case stampsGrid, stampsClassic
    case continentGrid, continentClassic
    case timeRanked, timeClassic
    case achProgress, achClassic
    case rarityIndex, rarityClassic
    case dnaVivid, dnaClassic
    case bodyBig, bodyBands, bodyClassic
    case constellationSky, constellationFacts
    case maplightHero, maplightStats
    var id: String { rawValue }

    /// Vivid cards derive their background from the accent; classic cards use the flat theme gradient.
    var isVivid: Bool {
        switch self {
        case .mapBig, .statsBig, .stampsGrid, .continentGrid, .timeRanked, .achProgress,
             .rarityIndex, .dnaVivid, .bodyBig, .constellationSky, .maplightHero: return true
        default: return false
        }
    }
    var title: String {
        switch self {
        case .mapBig, .mapClassic: return String(localized: "Map")
        case .statsBig, .statsClassic: return String(localized: "By the Numbers")
        case .stampsGrid, .stampsClassic: return String(localized: "Stamps")
        case .continentGrid, .continentClassic: return String(localized: "Continents")
        case .timeRanked, .timeClassic: return String(localized: "Time Spent")
        case .achProgress, .achClassic: return String(localized: "Achievements")
        case .rarityIndex, .rarityClassic: return String(localized: "Rarity")
        case .dnaVivid, .dnaClassic: return String(localized: "Travel DNA")
        case .bodyBig, .bodyBands, .bodyClassic: return String(localized: "Body Clock")
        case .constellationSky, .constellationFacts: return String(localized: "Constellations")
        case .maplightHero, .maplightStats: return String(localized: "Maplight")
        }
    }
}

/// A user's color override for one card (hex strings; nil = use the default).
struct CardColorOverride: Codable, Equatable {
    var fadeTop: String?
    var fadeBottom: String?
    var text: String?
    var accent: String?
    var isEmpty: Bool { fadeTop == nil && fadeBottom == nil && text == nil && accent == nil }
}

/// The resolved colors a card renders with.
struct CardStyle {
    let theme: ShareTheme
    let accent: Color
}

struct CardColorPreset: Identifiable {
    let id: String
    let name: String
    let top: Color
    let bottom: Color
    let text: Color
    let accent: Color
}

enum CardColors {
    /// The card's default fade stops (seed values for the editor's color pickers).
    /// The Travel DNA kinds never reach the editor (their pager hides it; DNA colors derive
    /// live from the lens palette), so they take the generic vivid path harmlessly.
    static func defaultFade(kind: PassportCardKind, base: ShareTheme, accent: Color) -> (top: Color, bottom: Color) {
        if kind.isVivid {
            let s = PassportPalette.vividStops(accent, base)
            return (s.first ?? accent, s.last ?? accent)
        }
        return (base.bg.first ?? .black, base.bg.last ?? .black)
    }

    /// Fold a user override over the card's defaults into an effective theme + accent.
    static func resolve(kind: PassportCardKind, base: ShareTheme, accent: Color, override: CardColorOverride?) -> CardStyle {
        let acc = override?.accent.flatMap { Color(hexRGBA: $0) } ?? accent
        var bgOverride: [Color]? = nil
        if let t = override?.fadeTop.flatMap({ Color(hexRGBA: $0) }),
           let b = override?.fadeBottom.flatMap({ Color(hexRGBA: $0) }) {
            bgOverride = [t, b]
        }
        let text = override?.text.flatMap { Color(hexRGBA: $0) }
        return CardStyle(theme: base.with(bgOverride: bgOverride, text: text), accent: acc)
    }

    static let presets: [CardColorPreset] = [
        .init(id: "midnight", name: String(localized: "Midnight"), top: Color(red: 0.05, green: 0.05, blue: 0.18),
              bottom: Color(red: 0.12, green: 0.13, blue: 0.34), text: .white, accent: Color(red: 0.36, green: 0.62, blue: 0.99)),
        .init(id: "sunset", name: String(localized: "Sunset"), top: Color(red: 0.22, green: 0.06, blue: 0.22),
              bottom: Color(red: 0.58, green: 0.18, blue: 0.22), text: .white, accent: Color(red: 0.98, green: 0.62, blue: 0.25)),
        .init(id: "ocean", name: String(localized: "Ocean"), top: Color(red: 0.02, green: 0.16, blue: 0.24),
              bottom: Color(red: 0.05, green: 0.32, blue: 0.42), text: .white, accent: Color(red: 0.30, green: 0.82, blue: 0.80)),
        .init(id: "forest", name: String(localized: "Forest"), top: Color(red: 0.04, green: 0.14, blue: 0.08),
              bottom: Color(red: 0.10, green: 0.28, blue: 0.16), text: .white, accent: Color(red: 0.36, green: 0.84, blue: 0.50)),
        .init(id: "mono", name: String(localized: "Mono"), top: Color(white: 0.12),
              bottom: Color(white: 0.02), text: .white, accent: Color(white: 0.85)),
        .init(id: "paper", name: String(localized: "Paper"), top: Color(white: 0.99),
              bottom: Color(white: 0.90), text: Color(white: 0.10), accent: Color(red: 0.36, green: 0.62, blue: 0.99)),
    ]
}

extension PassportData {
    /// A copy with the accent replaced (used by the per-card color editor).
    func with(accent: Color) -> PassportData { var c = self; c.accent = accent; return c }
}


extension PassportCardKind {
    var section: PassportSectionID {
        switch self {
        case .mapBig, .mapClassic: .map
        case .statsBig, .statsClassic: .stats
        case .stampsGrid, .stampsClassic: .stamps
        case .continentGrid, .continentClassic: .continents
        case .timeRanked, .timeClassic: .timeSpent
        case .achProgress, .achClassic: .achievements
        case .rarityIndex, .rarityClassic: .rarity
        case .dnaVivid, .dnaClassic: .dna
        case .bodyBig, .bodyBands, .bodyClassic: .bodyClock
        case .constellationSky, .constellationFacts: .constellations
        case .maplightHero, .maplightStats: .maplight
        }
    }
}

enum ShareSensitiveField { case name, places, dates }
struct ShareContentOptions: Codable, Equatable, Hashable {
    var name = true
    var places = true
    var dates = true
}
private struct ShareContentOptionsKey: EnvironmentKey {
    static let defaultValue = ShareContentOptions()
}
extension EnvironmentValues {
    var shareContentOptions: ShareContentOptions {
        get { self[ShareContentOptionsKey.self] }
        set { self[ShareContentOptionsKey.self] = newValue }
    }
}
private struct ShareSensitiveModifier: ViewModifier {
    let field: ShareSensitiveField
    @Environment(\.shareContentOptions) private var options
    private var shown: Bool {
        switch field { case .name: options.name; case .places: options.places; case .dates: options.dates }
    }
    @ViewBuilder func body(content: Content) -> some View {
        if shown { content } else { content.hidden().accessibilityHidden(true) }
    }
}
extension View {
    func shareSensitive(_ field: ShareSensitiveField) -> some View {
        modifier(ShareSensitiveModifier(field: field))
    }
}
