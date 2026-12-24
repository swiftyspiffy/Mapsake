import SwiftUI

@MainActor
struct FriendPassportPresentationBuilder {
    let appState: AppState
    let lens: PassportLens
    let region: PassportRegion
    let year: Int?

    // MARK: Derivations (region + year scoped, from the friend's snapshot)

    func passportData(_ raw: FriendData, lens: PassportLens) -> PassportData {
        let data = raw.scoped(toYear: year)
        let shared = raw.sharedLenses
        let cc = region.continentCode
        func inRegion(_ iso: String) -> Bool { cc == nil || GazetteerService.shared.continentByISO2[iso] == cc }

        let all: Set<String>
        if lens == .combined {
            all = shared.reduce(into: Set<String>()) { $0.formUnion(data.countryCodes(status: $1)) }
        } else if let st = lens.travelStatus {
            all = data.countryCodes(status: st)
        } else {
            all = []
        }
        let iso = all.filter(inRegion).sorted()
        let set = Set(iso)

        let countries: Int, total: Int, percent: Int
        if let cc {
            let stat = appState.continentBreakdown(all).first { $0.code == cc }
            countries = stat?.visited ?? 0
            total = stat?.total ?? 0
            percent = total > 0 ? Int((Double(countries) / Double(total) * 100).rounded()) : 0
        } else {
            countries = appState.countedCount(set)
            total = appState.worldDenominator
            percent = appState.worldPercent(set)
        }

        let statuses: Set<String> = lens.travelStatus.map { [$0.rawValue] } ?? Set(shared.map(\.rawValue))
        var colors: [String: Color]? = nil
        if lens == .combined {
            var m: [String: Color] = [:]
            for s in [TravelStatus.next, .visited, .lived] where shared.contains(s) {
                for c in data.countryCodes(status: s) where inRegion(c) { m[c] = appState.accent(for: s) }
            }
            colors = m
        }

        return PassportData(
            lensTitle: lens.localizedLabel, regionTitle: region.denomTitle, accent: lens.accent(appState),
            profileName: raw.displayName,
            countries: countries, percent: percent, total: total,
            continents: cc == nil ? appState.continentCount(set) : (countries > 0 ? 1 : 0),
            continentsTotal: cc == nil ? 7 : 1,
            regions: data.count(kind: .region, statuses: statuses, continent: cc),
            cities: data.count(kind: .city, statuses: statuses, continent: cc),
            airports: data.count(kind: .airport, statuses: statuses, continent: cc),
            flags: iso.map(countryFlag), iso: iso, colors: colors, verb: lens.verb,
            visitedCount: appState.countedCount(Set(data.countryCodes(status: .visited).filter(inRegion))),
            livedCount: appState.countedCount(Set(data.countryCodes(status: .lived).filter(inRegion))),
            nextCount: appState.countedCount(Set(data.countryCodes(status: .next).filter(inRegion))),
            region: region)
    }

    func breakdown(_ raw: FriendData) -> [WorldCount.ContinentStat] {
        let data = raw.scoped(toYear: year)
        let codes: Set<String>
        if lens == .combined {
            codes = raw.sharedLenses.reduce(into: Set<String>()) { $0.formUnion(data.countryCodes(status: $1)) }
        } else if let st = lens.travelStatus {
            codes = data.countryCodes(status: st)
        } else {
            codes = []
        }
        return appState.continentBreakdown(codes)
    }

    func topLocales(_ g: LocaleGranularity, _ raw: FriendData, limit: Int = 8) -> [TopLocale] {
        let data = raw.scoped(toYear: year)
        let statuses: Set<String> = lens.travelStatus.map { [$0.rawValue] } ?? Set(raw.sharedLenses.map(\.rawValue))
        let marks = data.profile.marks.filter { statuses.contains($0.status) }
        if g == .continent {
            var byCont: [String: Int] = [:]
            for m in marks {
                guard let iso = m.countryISO2, let cc = GazetteerService.shared.continentByISO2[iso] else { continue }
                byCont[cc, default: 0] += m.daysSpent
            }
            let names = GazetteerService.shared.continentNames
            return byCont.compactMap { code, days in
                days <= 0 ? nil : TopLocale(id: code, name: names[code] ?? code, days: days, iso: nil)
            }.sorted { $0.days > $1.days }.prefix(limit).map { $0 }
        }
        guard let kind = g.kind else { return [] }
        var byID: [String: TopLocale] = [:]
        for m in marks where m.kind == kind.rawValue {
            let days = m.daysSpent
            guard days > 0 else { continue }
            let id = m.gazetteerID ?? m.name
            if let e = byID[id], e.days >= days { continue }
            byID[id] = TopLocale(id: id, name: m.name, days: days, iso: m.countryISO2)
        }
        return byID.values.sorted { $0.days > $1.days }.prefix(limit).map { $0 }
    }
}
