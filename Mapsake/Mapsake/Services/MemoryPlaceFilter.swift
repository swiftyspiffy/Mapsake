import Foundation

enum MemoryPlaceFilter {
    /// Chooses the dates that remain visible after the optional Lived filter. Photo-only dates are
    /// retained because they are not associated with any place the user marked as Lived. A mixed
    /// date remains visible with its Visited/Next places; a Lived-only date is omitted entirely.
    nonisolated static func includedDayKeys(
        photoDays: Set<Date>,
        placeStatuses: [Date: Set<TravelStatus>],
        excludeLived: Bool
    ) -> Set<Date> {
        let allDays = photoDays.union(placeStatuses.keys)
        guard excludeLived else { return allDays }
        return Set(allDays.filter { day in
            guard let statuses = placeStatuses[day], !statuses.isEmpty else { return true }
            return statuses.contains { $0 != .lived }
        })
    }

    /// Exact physical places marked in the Lived lens, independent of source and dates. Manual and
    /// photo-derived rows intentionally remain separate in storage; this is a read-only projection.
    static func livedLocationKeys(in marks: [PlaceMark]) -> Set<String> {
        Set(marks.lazy
            .filter { $0.status == .lived }
            .map(CanonicalPlaceResolver.locationIdentity(_:)))
    }

    /// Remove every row for an exact place marked Lived. This catches the safe-storage shape where
    /// one manual Lived row coexists with a photo-derived Visited row for the same gazetteer place.
    static func placesExcludingLived(
        _ places: [PlaceMark], livedLocationKeys: Set<String>
    ) -> [PlaceMark] {
        places.filter {
            $0.status != .lived
                && !livedLocationKeys.contains(CanonicalPlaceResolver.locationIdentity($0))
        }
    }

    /// Preserve the day as Lived when all its rows were excluded, even if photo metadata exists for
    /// that day. A truly photo-only day has no place-status entry and remains visible.
    static func statusesAfterExcludingLived(
        _ places: [PlaceMark], livedLocationKeys: Set<String>
    ) -> Set<TravelStatus> {
        let effective = placesExcludingLived(places, livedLocationKeys: livedLocationKeys)
        return effective.isEmpty && !places.isEmpty ? [.lived] : Set(effective.map(\.status))
    }

}
