//
//  AmbientMoments.swift
//  Mapsake
//
//  The rotating "moments" the Ambient Atlas surfaces over the slow globe: place spotlights
//  (flag, name, first-visited year), stat lines, and recent achievements. Shared between the
//  main app's AmbientAtlasView and the tvOS TVAmbientView (target membership), so it only
//  touches types both targets compile: MarkController, AppState, Achievements, the gazetteer.
//

import SwiftUI

struct AmbientMoment: Identifiable {
    let id = UUID()
    let icon: String?          // SF Symbol (nil when flag carries the visual)
    let flag: String?          // emoji flag for place spotlights
    let headline: String
    let caption: String?
}

@MainActor
enum AmbientMoments {
    /// Locale.current cannot change while the process is alive. Keep the small set of spotlight
    /// names already presented by Ambient Atlas so repeated reel rebuilds do not pay Foundation's
    /// region-name lookup cost on the main actor.
    private static var localizedCountryNames: [String: String] = [:]

    /// A shuffled reel of moments, rebuilt whenever the ambient screen appears. Benchmarks disable
    /// shuffling so the same fixture takes the same path on every run.
    static func build(_ marks: MarkController, _ appState: AppState,
                      shuffled: Bool = true) -> [AmbientMoment] {
        var moments: [AmbientMoment] = []
        let gaz = GazetteerService.shared
        let visited = marks.countryCodes(status: .visited)
        let calendar = Calendar.current

        // Place spotlights: a sample of visited countries with their first known year.
        var firstYear: [String: Int] = [:]
        for m in marks.marks where m.statusRaw == TravelStatus.visited.rawValue {
            guard let iso = m.countryISO2, !iso.isEmpty else { continue }
            guard let date = m.startDate ?? m.presenceDays.min() else { continue }
            let year = calendar.component(.year, from: date)
            firstYear[normalizedISO2(iso)] = min(firstYear[normalizedISO2(iso)] ?? year, year)
        }
        let spotlightISOs = shuffled ? Array(visited).shuffled() : visited.sorted()
        for iso in spotlightISOs.prefix(24) {
            let name: String
            if let cached = localizedCountryNames[iso] {
                name = cached
            } else {
                name = PlaceNameLocalization.countryName(iso2: iso)
                localizedCountryNames[iso] = name
            }
            let caption = firstYear[iso].map { String(localized: "First visited \(String($0))") }
            moments.append(AmbientMoment(icon: nil, flag: countryFlag(iso), headline: name, caption: caption))
        }

        // Stat lines.
        if !visited.isEmpty {
            let counted = appState.countedCount(visited)
            let pct = "\(appState.worldPercent(visited))%"
            moments.append(AmbientMoment(icon: "globe.americas.fill", flag: nil,
                                         headline: String(localized: "\(counted) countries"),
                                         caption: String(localized: "\(pct) of the world")))
            moments.append(AmbientMoment(icon: "globe", flag: nil,
                                         headline: String(localized: "\(appState.continentCount(visited)) continents"),
                                         caption: nil))
            let cities = marks.count(kind: .city, status: .visited)
            if cities > 0 {
                moments.append(AmbientMoment(icon: "building.2", flag: nil,
                                             headline: String(localized: "\(cities) cities"),
                                             caption: nil))
            }
        }

        // Recently unlocked achievements.
        let unlocked = Achievements.forUser(marks, appState)
            .filter(\.isUnlocked)
            .sorted { ($0.unlockedAt ?? .distantPast) > ($1.unlockedAt ?? .distantPast) }
        for a in unlocked.prefix(6) {
            moments.append(AmbientMoment(icon: a.icon, flag: nil, headline: a.title,
                                         caption: String(localized: "Achievement unlocked")))
        }

        return shuffled ? moments.shuffled() : moments
    }
}
