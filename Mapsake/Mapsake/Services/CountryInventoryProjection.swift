import Foundation

/// Read-only presentation values. Country-count preferences never rewrite stored visits.
struct CountryInventoryEntry: Identifiable {
    let iso2: String
    let name: String
    let photoCount: Int
    let days: Int
    let placeCount: Int
    let lastDate: Date?
    var tripVisits: [SavedTripVisitProjection.Visit] = []
    var id: String { iso2 }
}

enum CountryInventoryProjection {
    static func countedEntries(
        _ entries: [CountryInventoryEntry], mode: CountMode, overrides: [String: Bool]
    ) -> [CountryInventoryEntry] {
        Log.measure("places.countryInventoryCounting") {
            entries.filter { WorldCount.counts($0.iso2, mode: mode, overrides: overrides) }
        }
    }

    /// Call only when travel data changes. Filtering/counting this small result does not need
    /// another traversal of the photo history. The caller selects the desired travel lens.
    static func entries(
        marks: [PlaceMark], selected: Set<String>,
        tripVisits: [UUID: [SavedTripVisitProjection.Visit]] = [:],
        calendar: Calendar = .current
    ) -> [CountryInventoryEntry] {
        Log.measure("places.countryInventory") {
            let recorded = ProfileCountryListProjection.recordedCountryCodes(selected: selected)
            var byCountry: [String: [PlaceMark]] = [:]
            for mark in marks {
                guard let iso = CanonicalPlaceResolver.effectiveCountryISO2(mark),
                      recorded.contains(iso) else { continue }
                byCountry[iso, default: []].append(mark)
            }
            return recorded.sorted().map { iso in
                let group = byCountry[iso] ?? []
                var visits: [UUID: SavedTripVisitProjection.Visit] = [:]
                for mark in group {
                    for visit in tripVisits[mark.id] ?? [] { visits[visit.tripID] = visit }
                }
                return CountryInventoryEntry(
                    iso2: iso,
                    name: ProfileCountryListProjection.displayName(for: iso),
                    photoCount: group.reduce(0) { $0 + $1.photoCount },
                    days: VisitDuration.country(group, calendar: calendar).total,
                    placeCount: group.filter { [.city, .region, .airport].contains($0.kind) }.count,
                    lastDate: (group.compactMap { $0.endDate ?? $0.startDate } + visits.values.map(\.end)).max(),
                    tripVisits: visits.values.sorted {
                        $0.start == $1.start ? $0.tripID.uuidString < $1.tripID.uuidString : $0.start > $1.start
                    })
            }
        }
    }
}
