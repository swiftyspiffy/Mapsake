import SwiftUI

/// Passport lens — the three statuses plus a combined view (lived > visited > next).
enum PassportLens: String, CaseIterable, Identifiable {
    case visited, lived, next, combined
    var id: String { rawValue }
    var title: String { localizedLabel }
    /// Localized label for the lens picker / passport header.
    var localizedTitle: LocalizedStringKey {
        switch self {
        case .visited: "Visited"
        case .lived: "Lived"
        case .next: "Next"
        case .combined: "Combined"
        }
    }
    /// The localized label as a resolved String (for the all-caps card header, which uppercases it).
    var localizedLabel: String {
        switch self {
        case .visited: String(localized: "Visited")
        case .lived: String(localized: "Lived")
        case .next: String(localized: "Next")
        case .combined: String(localized: "Combined")
        }
    }
    /// Per-lens full passport header ("Your Visited Passport") so each language reads grammatically.
    var passportHeaderTitle: LocalizedStringKey {
        switch self {
        case .visited: "Your Visited Passport"
        case .lived: "Your Lived Passport"
        case .next: "Your Next Passport"
        case .combined: "Your Combined Passport"
        }
    }
    var travelStatus: TravelStatus? {
        switch self {
        case .visited: .visited
        case .lived: .lived
        case .next: .next
        case .combined: nil
        }
    }
    func accent(_ appState: AppState) -> Color {
        travelStatus.map { appState.accent(for: $0) } ?? appState.accent(for: .visited)
    }
    var verb: String {
        switch self {
        case .visited: String(localized: "I've been to")
        case .lived: String(localized: "I've lived in")
        case .next: String(localized: "I'm headed to")
        case .combined: String(localized: "I've explored")
        }
    }
}

/// Passport region filter — the whole world or one continent.
enum PassportRegion: String, CaseIterable, Identifiable {
    case world, africa, asia, europe, northAmerica, oceania, southAmerica
    var id: String { rawValue }
    var continentCode: String? {
        switch self {
        case .world: nil
        case .africa: "AF"
        case .asia: "AS"
        case .europe: "EU"
        case .northAmerica: "NA"
        case .oceania: "OC"
        case .southAmerica: "SA"
        }
    }
    var title: String {
        switch self {
        case .world: String(localized: "World")
        case .africa: String(localized: "Africa")
        case .asia: String(localized: "Asia")
        case .europe: String(localized: "Europe")
        case .northAmerica: String(localized: "North America")
        case .oceania: String(localized: "Oceania")
        case .southAmerica: String(localized: "South America")
        }
    }
    /// Headline noun ("of the world" / "of Europe").
    var denomTitle: String { self == .world ? String(localized: "the world") : title }

    /// Translate the entire sentence: joining a translated preposition and region loses
    /// contractions and grammatical case (for example, Italian "di il mondo").
    func seenHeadline(percent: Int) -> LocalizedStringKey {
        switch self {
        case .world: "I've seen \(percent)% of the world"
        case .africa: "I've seen \(percent)% of Africa"
        case .asia: "I've seen \(percent)% of Asia"
        case .europe: "I've seen \(percent)% of Europe"
        case .northAmerica: "I've seen \(percent)% of North America"
        case .oceania: "I've seen \(percent)% of Oceania"
        case .southAmerica: "I've seen \(percent)% of South America"
        }
    }

    /// A complete region label, including its localized preposition and grammatical case.
    var fractionLabel: LocalizedStringKey {
        switch self {
        case .world: "of the world"
        case .africa: "of Africa"
        case .asia: "of Asia"
        case .europe: "of Europe"
        case .northAmerica: "of North America"
        case .oceania: "of Oceania"
        case .southAmerica: "of South America"
        }
    }

    func fractionCaption(percent: Int) -> String {
        switch self {
        case .world: String(localized: "\(percent)% of the world")
        case .africa: String(localized: "\(percent)% of Africa")
        case .asia: String(localized: "\(percent)% of Asia")
        case .europe: String(localized: "\(percent)% of Europe")
        case .northAmerica: String(localized: "\(percent)% of North America")
        case .oceania: String(localized: "\(percent)% of Oceania")
        case .southAmerica: String(localized: "\(percent)% of South America")
        }
    }

    func countriesCaption(count: Int, percent: Int) -> LocalizedStringKey {
        switch self {
        case .world: "\(count) countries · \(percent)% of the world"
        case .africa: "\(count) countries · \(percent)% of Africa"
        case .asia: "\(count) countries · \(percent)% of Asia"
        case .europe: "\(count) countries · \(percent)% of Europe"
        case .northAmerica: "\(count) countries · \(percent)% of North America"
        case .oceania: "\(count) countries · \(percent)% of Oceania"
        case .southAmerica: "\(count) countries · \(percent)% of South America"
        }
    }

    /// Geographic crop window for the map cards when a single continent is selected (nil = world).
    var mapBounds: MapBounds? {
        switch self {
        case .world: nil
        case .africa: MapBounds(minLat: -36, maxLat: 38, minLon: -19, maxLon: 52)
        case .asia: MapBounds(minLat: -11, maxLat: 78, minLon: 26, maxLon: 180)
        case .europe: MapBounds(minLat: 34, maxLat: 72, minLon: -25, maxLon: 45)
        case .northAmerica: MapBounds(minLat: 7, maxLat: 75, minLon: -170, maxLon: -52)
        case .oceania: MapBounds(minLat: -50, maxLat: 0, minLon: 110, maxLon: 180)
        case .southAmerica: MapBounds(minLat: -56, maxLat: 13, minLon: -82, maxLon: -34)
        }
    }
}

struct PassportData {
    let lensTitle: String       // localized lens label (used uppercased on the headline card)
    let regionTitle: String     // headline noun: "the world" / "Europe"
    var accent: Color           // var so the per-card color editor can recolor a copy
    let profileName: String
    let countries: Int
    let percent: Int            // % of the region
    let total: Int              // region denominator (country count)
    let continents: Int
    let continentsTotal: Int
    let regions: Int
    let cities: Int
    let airports: Int
    let flags: [String]
    let iso: [String]
    let colors: [String: Color]?   // combined per-country colors (nil = single lens)
    let verb: String
    /// The three lens accents (visited, lived, next) for the color-coded brand footer.
    var brandColors: [Color] = [TravelStatus.visited.defaultAccent,
                                TravelStatus.lived.defaultAccent,
                                TravelStatus.next.defaultAccent]
    /// When the Passport is scoped to a continent, the map cards crop to it (nil = whole world).
    var cropBounds: MapBounds? = nil
    /// Per-lens full share header ("Your Visited Passport"), localized; overridden for Compare/achievements.
    var passportHeaderTitle: LocalizedStringKey = "Your Passport"
    /// Per-lens country counts within the current region, for the colorful stat cards
    /// ("Visited / Not visited / Want to visit"). Default 0 so older builders still compile.
    var visitedCount: Int = 0
    var livedCount: Int = 0
    var nextCount: Int = 0
    /// Off-the-beaten-path summary for the lens's country set (nil if none have a rarity score).
    var rarity: RaritySummary? = nil
    /// Preserve the semantic region for grammatical, fully localized share-card captions.
    var region: PassportRegion = .world
    /// Countries not yet visited in the region (total minus visited).
    var notVisitedCount: Int { max(0, total - visitedCount) }
}

extension PassportData {
    /// A world / Visited snapshot, for share entry points outside the Passport tab (the import
    /// celebration and the achievement celebration), so they reuse the same share cards.
    @MainActor
    static func visitedWorld(_ marks: MarkController, _ appState: AppState) -> PassportData {
        let visited = marks.countryCodes(status: .visited)
        let iso = visited.sorted()
        return PassportData(
            lensTitle: String(localized: "Visited"), regionTitle: String(localized: "the world"),
            accent: appState.accent(for: .visited),
            profileName: marks.profile?.displayName ?? String(localized: "Me"),
            countries: appState.countedCount(visited), percent: appState.worldPercent(visited),
            total: appState.worldDenominator, continents: appState.continentCount(visited),
            continentsTotal: 7,
            regions: marks.count(kind: .region, status: .visited),
            cities: marks.count(kind: .city, status: .visited),
            airports: marks.count(kind: .airport, status: .visited),
            flags: iso.map(countryFlag), iso: iso, colors: nil, verb: String(localized: "I've been to"),
            brandColors: [appState.accent(for: .visited), appState.accent(for: .lived), appState.accent(for: .next)],
            passportHeaderTitle: "Your Visited Passport",
            visitedCount: appState.countedCount(visited),
            livedCount: appState.countedCount(marks.countryCodes(status: .lived)),
            nextCount: appState.countedCount(marks.countryCodes(status: .next)),
            rarity: RaritySummary.build(countryISOs: visited))
    }
}

/// Card palette for share rendering. The in-app scroll always uses `.dark`; the
/// share screen lets the user toggle light/dark.
struct ShareTheme {
    let bg: [Color]
    let text: Color
    let subtext: Color
    let mapLand: Color
    let isLight: Bool
    /// A user-chosen card background gradient (the card color editor). When set, it overrides both
    /// the canonical `bg` and the vivid gradient, so a recolored card looks the same in-tab + shared.
    var bgOverride: [Color]? = nil

    static let dark = ShareTheme(
        bg: [Color(white: 0.11), Color(white: 0.04)],
        text: .white, subtext: .white.opacity(0.55),
        mapLand: Color(white: 0.22), isLight: false)
    static let light = ShareTheme(
        bg: [Color(white: 0.99), Color(white: 0.92)],
        text: Color(white: 0.08), subtext: Color(white: 0.42),
        mapLand: Color(white: 0.80), isLight: true)

    /// A copy with selected fields overridden (used by the per-card color editor).
    func with(bgOverride: [Color]? = nil, text: Color? = nil, subtext: Color? = nil) -> ShareTheme {
        ShareTheme(bg: bg, text: text ?? self.text, subtext: subtext ?? self.subtext,
                   mapLand: mapLand, isLight: isLight, bgOverride: bgOverride ?? self.bgOverride)
    }
}

enum ShareCardKind: String, Identifiable, CaseIterable {
    case map, stats, stamps, continents, timeSpent, achievements, rarity
    var id: String { rawValue }
    var title: String {
        switch self {
        case .map: String(localized: "Map and Stats")
        case .stats: String(localized: "By the Numbers")
        case .stamps: String(localized: "Passport Stamps")
        case .continents: String(localized: "Continents")
        case .timeSpent: String(localized: "Time Spent")
        case .achievements: String(localized: "Achievements")
        case .rarity: String(localized: "Rarity")
        }
    }
    /// Every card renders in both light and dark, so the share screen always offers the toggle.
    var supportsLight: Bool { true }
}

/// Granularity for the Time Spent card.
enum LocaleGranularity: String, CaseIterable, Identifiable {
    case continent, country, region, city, airport
    var id: String { rawValue }
    var title: String {
        switch self {
        case .continent: String(localized: "Continents")
        case .country: String(localized: "Countries")
        case .region: String(localized: "Regions")
        case .city: String(localized: "Cities")
        case .airport: String(localized: "Airports")
        }
    }
    var kind: PlaceKind? {
        switch self {
        case .continent: nil   // aggregated, not a mark kind
        case .country: .country
        case .region: .region
        case .city: .city
        case .airport: .airport
        }
    }
}

/// One row in the Time Spent card: a place and how many days were spent there.
struct TopLocale: Identifiable {
    let id: String
    let name: String
    let days: Int
    let iso: String?    // for a flag, when it's a country
}

