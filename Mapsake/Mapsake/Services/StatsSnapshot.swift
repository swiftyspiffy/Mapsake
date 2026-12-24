//
//  StatsSnapshot.swift
//  Mapsake
//
//  A compact, shareable summary of a profile's travels — the unit of comparison
//  between friends. v0 shares it as a small JSON file (privacy-first, explicit);
//  the same payload will ride CloudKit private sharing for live compare later.
//

import Foundation

struct StatsSnapshot: Codable, Identifiable {
    var id = UUID()
    var profileName: String
    var exportedAt: Date
    var visitedCountries: Int
    var livedCountries: Int
    var nextCountries: Int
    var continents: Int
    var visitedCountryISO2: [String]

    @MainActor
    static func mine(marks: MarkController, profileName: String) -> StatsSnapshot {
        func iso(_ status: TravelStatus) -> [String] {
            marks.countryCodes(status: status).sorted()
        }
        let visited = iso(.visited)
        return StatsSnapshot(
            profileName: profileName,
            exportedAt: .now,
            visitedCountries: visited.count,
            livedCountries: iso(.lived).count,
            nextCountries: iso(.next).count,
            continents: GazetteerService.shared.continents(forCountries: visited).count,
            visitedCountryISO2: visited
        )
    }

    func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(self)) ?? Data()
    }

    static func decode(from data: Data) -> StatsSnapshot? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(StatsSnapshot.self, from: data)
    }

    static func decode(json: String?) -> StatsSnapshot? {
        guard let json, let data = json.data(using: .utf8) else { return nil }
        return decode(from: data)
    }
}
