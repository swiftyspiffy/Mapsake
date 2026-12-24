//
//  PassportSubregions.swift
//  Mapsake
//
//  When the Passport region dropdown is set to a single continent, the "How much of the world I've
//  seen" card breaks that continent down into named sub-regions instead of one bar: geographic groups
//  of countries (Southeast Asia, the Balkans, West Africa, ...) plus admin-1 coverage for North
//  America (US States, Canadian Provinces, Mexican States). Each sub-region shows how many of its
//  members are in the current lens (visited / lived / next).
//

import Foundation

/// One sub-region row in the continent breakdown: how many members reached out of the total.
struct PassportSubregion: Identifiable {
    let name: String
    let visited: Int
    let total: Int
    var id: String { name }
    /// Clamped so an extra admin-1 (e.g. a US territory beyond the listed 50) never exceeds 100%.
    var fraction: Double { total > 0 ? min(1, Double(visited) / Double(total)) : 0 }
    var shown: Int { min(visited, total) }
}

enum PassportSubregions {
    /// Members of a sub-region: either a set of ISO2 countries, or an admin-1 family (region ids that
    /// share a prefix, like "US.") with a fixed denominator.
    private enum Members {
        case iso(Set<String>)
        case admin1(prefix: String, total: Int)
    }
    private struct Spec { let name: LocalizedStringResource; let members: Members }

    /// Curated sub-regions per continent code (AF/AS/EU/NA/SA/OC).
    private static let byContinent: [String: [Spec]] = [
        "AS": [
            Spec(name: "Middle East", members: .iso(["BH","IR","IQ","IL","JO","KW","LB","OM","PS","QA","SA","SY","AE","YE","CY"])),
            Spec(name: "Central Asia", members: .iso(["KZ","KG","TJ","TM","UZ"])),
            Spec(name: "South Asia", members: .iso(["AF","BD","BT","IN","LK","MV","NP","PK"])),
            Spec(name: "Southeast Asia", members: .iso(["BN","KH","ID","LA","MY","MM","PH","SG","TH","TL","VN"])),
            Spec(name: "East Asia", members: .iso(["CN","JP","KP","KR","MN","TW"])),
        ],
        "EU": [
            Spec(name: "British Isles", members: .iso(["GB","IE"])),
            Spec(name: "Iberia", members: .iso(["ES","PT","AD"])),
            Spec(name: "Western Europe", members: .iso(["FR","BE","NL","LU","MC"])),
            Spec(name: "Central Europe", members: .iso(["DE","AT","CH","LI","PL","CZ","SK","HU"])),
            Spec(name: "Southern Europe", members: .iso(["IT","MT","SM","VA"])),
            Spec(name: "The Nordics", members: .iso(["DK","FI","IS","NO","SE"])),
            Spec(name: "The Baltics", members: .iso(["EE","LV","LT"])),
            Spec(name: "The Balkans", members: .iso(["AL","BA","BG","HR","GR","XK","ME","MK","RO","RS","SI"])),
            Spec(name: "Eastern Europe", members: .iso(["UA","BY","MD","RU"])),
        ],
        "NA": [
            Spec(name: "US States", members: .admin1(prefix: "US.", total: 50)),
            Spec(name: "Canadian Provinces", members: .admin1(prefix: "CA.", total: 13)),
            Spec(name: "Mexican States", members: .admin1(prefix: "MX.", total: 32)),
            Spec(name: "Central America", members: .iso(["BZ","CR","SV","GT","HN","NI","PA"])),
            Spec(name: "The Caribbean", members: .iso(["AG","BS","BB","CU","DM","DO","GD","HT","JM","KN","LC","VC","TT"])),
        ],
        "SA": [
            Spec(name: "Andean States", members: .iso(["BO","CO","EC","PE","VE"])),
            Spec(name: "Southern Cone", members: .iso(["AR","CL","PY","UY"])),
            Spec(name: "Brazil", members: .iso(["BR"])),
            Spec(name: "The Guianas", members: .iso(["GY","SR"])),
        ],
        "AF": [
            Spec(name: "North Africa", members: .iso(["DZ","EG","LY","MA","TN","SD","MR"])),
            Spec(name: "West Africa", members: .iso(["BJ","BF","CV","CI","GM","GH","GN","GW","LR","ML","NE","NG","SN","SL","TG"])),
            Spec(name: "Central Africa", members: .iso(["AO","CM","CF","TD","CG","CD","GQ","GA","ST"])),
            Spec(name: "East Africa", members: .iso(["BI","DJ","ER","ET","KE","RW","SO","SS","TZ","UG"])),
            Spec(name: "Southern Africa", members: .iso(["BW","SZ","LS","MW","MZ","NA","ZA","ZM","ZW","MG","MU","SC"])),
        ],
        "OC": [
            Spec(name: "Australia & NZ", members: .iso(["AU","NZ"])),
            Spec(name: "Melanesia", members: .iso(["FJ","PG","SB","VU"])),
            Spec(name: "Polynesia", members: .iso(["WS","TO","TV"])),
            Spec(name: "Micronesia", members: .iso(["FM","KI","MH","NR","PW"])),
        ],
    ]

    /// Whether a continent has a curated breakdown (so the card can fall back to the old grid otherwise).
    static func hasBreakdown(_ continent: String) -> Bool { byContinent[continent] != nil }

    /// The breakdown for a continent in the given lens. `visitedCountries` are ISO2 codes reached;
    /// `visitedRegions` are admin-1 ids (e.g. "US.CA") reached. Sub-regions with no members reached
    /// still show (at 0) so the card reads as a complete map of the continent.
    static func breakdown(continent: String, visitedCountries: Set<String>,
                          visitedRegions: Set<String>) -> [PassportSubregion] {
        (byContinent[continent] ?? []).map { spec in
            let localizedName = String(localized: spec.name)
            switch spec.members {
            case .iso(let set):
                return PassportSubregion(name: localizedName, visited: set.intersection(visitedCountries).count, total: set.count)
            case .admin1(let prefix, let total):
                let n = visitedRegions.filter { $0.hasPrefix(prefix) }.count
                return PassportSubregion(name: localizedName, visited: n, total: total)
            }
        }
    }
}
