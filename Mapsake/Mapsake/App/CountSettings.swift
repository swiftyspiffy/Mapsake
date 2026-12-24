//
//  CountSettings.swift
//  Mapsake
//
//  How "countries" and "continents" are counted, configurable in Settings →
//  Country count. Every dependency or special-status entity is individually selectable;
//  transcontinental choices decide which continent(s) straddling countries belong to.
//

import Foundation

/// How flags are rendered on Atlas maps. This lives with the shared display settings because
/// iOS, tvOS, and configuration sync all decode the same persisted value.
enum MapFlagPresentation: String, CaseIterable, Identifiable, Codable, Sendable {
    case emoji
    case boundary

    var id: String { rawValue }
    var title: String {
        switch self {
        case .emoji: String(localized: "Flag emoji")
        case .boundary: String(localized: "Fill boundaries with flags")
        }
    }
}

enum CountMode: String, CaseIterable, Identifiable, Codable {
    case un, unPlus, all
    var id: String { rawValue }
    var title: String {
        switch self {
        case .un: String(localized: "UN members (195)")
        case .unPlus: String(localized: "UN + Kosovo, Taiwan (197)")
        case .all: String(localized: "UN + all territories")
        }
    }
    var denominator: Int {
        switch self {
        case .un: 195
        case .unPlus: 197
        case .all: 252   // every country/territory in the bundled atlas
        }
    }
}

/// A country that straddles two continents and how it can be attributed.
struct Transcontinental: Identifiable {
    let iso2: String
    let name: String
    let continents: [String]   // its two candidate continent codes
    let defaultChoice: String  // "both" or a continent code
    var id: String { iso2 }
    var localizedName: String {
        Locale.current.localizedString(forRegionCode: iso2) ?? name
    }
}

/// One country-like entity whose inclusion in country totals is a user choice. Stable identifiers
/// are ISO 3166-1 alpha-2 where one exists. The small `X*` namespace is presentation-only for
/// widely reported breakaways or Antarctic claims without an ISO code; it never changes a stored
/// PlaceMark or pretends an unrecognized code came from a user's import.
struct OptionalCountryEntity: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let defaultIncluded: Bool
    let category: Category
    /// Needed only for country-like entities without a gazetteer country row.
    let continentCode: String?

    enum Category: String, Sendable {
        case specialStatus, dependency, breakaway, claim
    }

    var localizedName: String {
        switch id {
        case "EH": return String(localized: "Western Sahara (Sahrawi Arab Democratic Republic)")
        case "XA": return String(localized: "Abkhazia")
        case "XO": return String(localized: "South Ossetia")
        case "XT": return String(localized: "Transnistria")
        case "XN": return String(localized: "Northern Cyprus")
        case "XS": return String(localized: "Somaliland")
        case "XR": return String(localized: "Ross Dependency")
        case "XP": return String(localized: "Peter I Island")
        case "XQ": return String(localized: "Queen Maud Land")
        case "XAD": return String(localized: "Akrotiri and Dhekelia")
        case "XBAT": return String(localized: "British Antarctic Territory")
        case "XAC": return String(localized: "Ashmore and Cartier Islands")
        case "XCS": return String(localized: "Coral Sea Islands")
        case "XAAT": return String(localized: "Australian Antarctic Territory")
        case "XCP": return String(localized: "Clipperton Island")
        case "XBN": return String(localized: "Bajo Nuevo Bank")
        case "XSE": return String(localized: "Serranilla Bank")
        case "XBAK": return String(localized: "Baker Island")
        case "XHOW": return String(localized: "Howland Island")
        case "XJAR": return String(localized: "Jarvis Island")
        case "XJOH": return String(localized: "Johnston Atoll")
        case "XKIN": return String(localized: "Kingman Reef")
        case "XMID": return String(localized: "Midway Atoll")
        case "XNAV": return String(localized: "Navassa Island")
        case "XWAK": return String(localized: "Wake Island")
        default: break
        }
        if id.count == 2, !id.hasPrefix("X"),
           let localized = Locale.current.localizedString(forRegionCode: id) {
            return localized
        }
        return name
    }
}

enum WorldCount {
    /// "both" sentinel for a transcontinental choice.
    static let both = "both"

    /// Territories / dependencies / defunct entries that aren't UN members or observers.
    static let territories: Set<String> = [
        "AI","AN","AQ","AS","AW","AX","BL","BM","BQ","BV","CC","CK","CS","CW","CX","EH","FK","FO",
        "GF","GG","GI","GL","GP","GS","GU","HK","HM","IM","IO","JE","KY","MF","MO","MP","MQ","MS",
        "NC","NF","NU","PF","PM","PN","PR","RE","SH","SJ","SX","TC","TF","TK","UM","VG","VI","WF","YT",
    ]
    static let kosovoTaiwan: Set<String> = ["XK", "TW"]

    /// Current dependencies and country-like entities shown as individual, alphabetized choices.
    /// Defaults follow the broad UN/United States/German consensus: Palestine and Kosovo count;
    /// dependencies, Antarctic claims, and entities without broad recognition do not. Taiwan stays
    /// an explicit opt-in because neither the United States nor Germany recognizes it as a state.
    static let optionalEntities: [OptionalCountryEntity] = {
        let explicit: [String: (String, Bool, OptionalCountryEntity.Category, String?)] = [
            "PS": ("Palestine", true, .specialStatus, "AS"),
            "XK": ("Kosovo", true, .specialStatus, "EU"),
            "TW": ("Taiwan", false, .specialStatus, "AS"),
            "EH": ("Western Sahara (Sahrawi Arab Democratic Republic)", false, .specialStatus, "AF"),
            "AQ": ("Antarctica", false, .specialStatus, "AN"),
            "XA": ("Abkhazia", false, .breakaway, "AS"),
            "XO": ("South Ossetia", false, .breakaway, "AS"),
            "XT": ("Transnistria", false, .breakaway, "EU"),
            "XN": ("Northern Cyprus", false, .breakaway, "AS"),
            "XS": ("Somaliland", false, .breakaway, "AF"),
            "XR": ("Ross Dependency", false, .claim, "AN"),
            "XP": ("Peter I Island", false, .claim, "AN"),
            "XQ": ("Queen Maud Land", false, .claim, "AN"),
            // The source list also contains entities without their own ISO 3166-1 code. Stable
            // Mapsake-only identifiers keep them selectable without fabricating a country code in
            // the gazetteer or rewriting any imported/manually entered PlaceMark.
            "XAD": ("Akrotiri and Dhekelia", false, .dependency, "AS"),
            "XBAT": ("British Antarctic Territory", false, .claim, "AN"),
            "XAC": ("Ashmore and Cartier Islands", false, .dependency, "OC"),
            "XCS": ("Coral Sea Islands", false, .dependency, "OC"),
            "XAAT": ("Australian Antarctic Territory", false, .claim, "AN"),
            "XCP": ("Clipperton Island", false, .dependency, "NA"),
            "XBN": ("Bajo Nuevo Bank", false, .claim, "NA"),
            "XSE": ("Serranilla Bank", false, .claim, "NA"),
            "XBAK": ("Baker Island", false, .dependency, "OC"),
            "XHOW": ("Howland Island", false, .dependency, "OC"),
            "XJAR": ("Jarvis Island", false, .dependency, "OC"),
            "XJOH": ("Johnston Atoll", false, .dependency, "OC"),
            "XKIN": ("Kingman Reef", false, .dependency, "OC"),
            "XMID": ("Midway Atoll", false, .dependency, "OC"),
            "XNAV": ("Navassa Island", false, .dependency, "NA"),
            "XWAK": ("Wake Island", false, .dependency, "OC"),
        ]
        // Obsolete Netherlands Antilles and Serbia and Montenegro are excluded. They remain in the
        // legacy set so old backup/count payloads decode exactly as before, but are not offered as
        // current political choices.
        let dependencyCodes = territories.subtracting(["AN", "CS"]).subtracting(explicit.keys)
        var values = dependencyCodes.map { code -> OptionalCountryEntity in
            let name = Locale(identifier: "en_US").localizedString(forRegionCode: code) ?? code
            return OptionalCountryEntity(
                id: code, name: name, defaultIncluded: false, category: .dependency,
                continentCode: nil)
        }
        values.append(contentsOf: explicit.map { code, value in
            OptionalCountryEntity(
                id: code, name: value.0, defaultIncluded: value.1, category: value.2,
                continentCode: value.3)
        })
        return Dictionary(grouping: values, by: \.id).compactMap { _, group in group.first }
            .sorted { $0.name < $1.name }
    }()

    static let optionalEntityByID = Dictionary(
        uniqueKeysWithValues: optionalEntities.map { ($0.id, $0) })

    /// Fresh installs use the political-status defaults above. Existing installs can instead
    /// materialize their previous Total mode once, keeping every displayed count unchanged.
    static var defaultOverrides: [String: Bool] {
        Dictionary(uniqueKeysWithValues: optionalEntities.map { ($0.id, $0.defaultIncluded) })
    }

    /// An explicit preference action, never an upgrade migration. Keep disputed/claim choices,
    /// transcontinental attribution and unknown future preference keys unchanged.
    static func territoryOverrides(included: Bool, preserving overrides: [String: Bool]) -> [String: Bool] {
        var result = overrides
        for entity in optionalEntities where entity.category == .dependency {
            result[entity.id] = included
        }
        return result
    }

    static func legacyOverrides(mode: CountMode) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: optionalEntities.map { entity in
            let included = entity.id.hasPrefix("X") && entity.id != "XK"
                ? entity.defaultIncluded : counts(entity.id, mode: mode)
            return (entity.id, included)
        })
    }

    static let transcontinentals: [Transcontinental] = [
        Transcontinental(iso2: "RU", name: "Russia", continents: ["EU", "AS"], defaultChoice: both),
        Transcontinental(iso2: "TR", name: "Turkey", continents: ["EU", "AS"], defaultChoice: both),
        Transcontinental(iso2: "CY", name: "Cyprus", continents: ["EU", "AS"], defaultChoice: "EU"),
        Transcontinental(iso2: "AZ", name: "Azerbaijan", continents: ["EU", "AS"], defaultChoice: "EU"),
        Transcontinental(iso2: "GE", name: "Georgia", continents: ["EU", "AS"], defaultChoice: "EU"),
        Transcontinental(iso2: "AM", name: "Armenia", continents: ["EU", "AS"], defaultChoice: "EU"),
        Transcontinental(iso2: "KZ", name: "Kazakhstan", continents: ["EU", "AS"], defaultChoice: "AS"),
        Transcontinental(iso2: "EG", name: "Egypt", continents: ["AF", "AS"], defaultChoice: "AF"),
        Transcontinental(iso2: "GL", name: "Greenland", continents: ["EU", "NA"], defaultChoice: "EU"),
    ]

    static func transcontinental(_ iso: String) -> Transcontinental? {
        transcontinentals.first { $0.iso2 == iso }
    }

    /// Does this country count under the given Total mode?
    static func counts(_ iso: String, mode: CountMode) -> Bool {
        switch mode {
        case .un: !territories.contains(iso) && !kosovoTaiwan.contains(iso)
        case .unPlus: !territories.contains(iso)
        case .all: true
        }
    }

    static func countedCountries(_ visited: Set<String>, mode: CountMode) -> Set<String> {
        visited.filter { counts($0, mode: mode) }
    }

    /// Inclusion using the 1.12 item-level controls. Unknown ISO countries continue to follow the
    /// legacy mode so importing an older backup never silently drops a record from presentation.
    static func counts(
        _ iso: String, mode: CountMode, overrides: [String: Bool]
    ) -> Bool {
        let code = normalizedISO2(iso)
        guard let entity = optionalEntityByID[code] else { return counts(code, mode: mode) }
        if let override = overrides[code] { return override }
        // Preserve the exact legacy UN / UN+ / All result until this particular row is changed.
        // The X* presentation-only breakaways did not exist in that legacy denominator and use
        // their conservative defaults instead of being mistaken for ordinary ISO countries.
        if code.hasPrefix("X"), code != "XK" { return entity.defaultIncluded }
        return counts(code, mode: mode)
    }

    static func countedCountries(
        _ visited: Set<String>, mode: CountMode, overrides: [String: Bool]
    ) -> Set<String> {
        visited.filter { counts($0, mode: mode, overrides: overrides) }
    }

    static func denominator(mode: CountMode, overrides: [String: Bool]) -> Int {
        // 195 already contains Palestine. All other optional rows add to it when enabled.
        var total = 195
        if !counts("PS", mode: mode, overrides: overrides) { total -= 1 }
        for entity in optionalEntities where entity.id != "PS"
            && counts(entity.id, mode: mode, overrides: overrides) {
            total += 1
        }
        return max(1, total)
    }

    /// Continent(s) a country is attributed to, honoring the transcontinental choice.
    static func continents(of iso: String, base: [String: String], choices: [String: String]) -> [String] {
        if let t = transcontinental(iso) {
            let choice = choices[iso] ?? t.defaultChoice
            return choice == both ? t.continents : [choice]
        }
        if let c = base[iso], !c.isEmpty { return [c] }
        if let c = optionalEntityByID[iso]?.continentCode { return [c] }
        return []
    }

    /// Distinct continents touched by a visited set (counted countries only).
    static func continents(for visited: Set<String>, mode: CountMode,
                           base: [String: String], choices: [String: String]) -> Set<String> {
        var out = Set<String>()
        for iso in countedCountries(visited, mode: mode) {
            out.formUnion(continents(of: iso, base: base, choices: choices))
        }
        return out
    }

    static func continents(
        for visited: Set<String>, mode: CountMode, overrides: [String: Bool],
        base: [String: String], choices: [String: String]
    ) -> Set<String> {
        var out = Set<String>()
        for iso in countedCountries(visited, mode: mode, overrides: overrides) {
            out.formUnion(continents(of: iso, base: base, choices: choices))
        }
        return out
    }

    struct ContinentStat: Identifiable {
        let code: String; let name: String; let visited: Int; let total: Int
        var id: String { code }
    }

    /// Per-continent visited/total, applying the count mode + transcontinental rules.
    static func breakdown(visited: Set<String>, mode: CountMode, base: [String: String],
                          names: [String: String], choices: [String: String]) -> [ContinentStat] {
        let counted = countedCountries(visited, mode: mode)
        var total: [String: Int] = [:]
        var vis: [String: Int] = [:]
        for (iso, _) in base where counts(iso, mode: mode) {
            for c in continents(of: iso, base: base, choices: choices) { total[c, default: 0] += 1 }
        }
        for iso in counted {
            for c in continents(of: iso, base: base, choices: choices) { vis[c, default: 0] += 1 }
        }
        return total.keys.map {
            ContinentStat(code: $0, name: names[$0] ?? $0, visited: vis[$0] ?? 0, total: total[$0] ?? 0)
        }
        .filter { $0.total > 0 && $0.code != "AN" }   // hide Antarctica (no countries to "visit")
        .sorted { $0.visited > $1.visited }
    }

    static func breakdown(
        visited: Set<String>, mode: CountMode, overrides: [String: Bool],
        base: [String: String], names: [String: String], choices: [String: String]
    ) -> [ContinentStat] {
        let counted = countedCountries(visited, mode: mode, overrides: overrides)
        var total: [String: Int] = [:]
        var vis: [String: Int] = [:]
        let candidateIDs = Set(base.keys).union(optionalEntities.map(\.id))
        for iso in candidateIDs where counts(iso, mode: mode, overrides: overrides) {
            for continent in continents(of: iso, base: base, choices: choices) {
                total[continent, default: 0] += 1
            }
        }
        for iso in counted {
            for continent in continents(of: iso, base: base, choices: choices) {
                vis[continent, default: 0] += 1
            }
        }
        return total.keys.map {
            ContinentStat(
                code: $0, name: names[$0] ?? $0,
                visited: vis[$0] ?? 0, total: total[$0] ?? 0)
        }
        .filter { $0.total > 0 && $0.code != "AN" }
        .sorted {
            if $0.visited != $1.visited { return $0.visited > $1.visited }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}
