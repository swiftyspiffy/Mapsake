import Foundation

struct RatingQueueItem: Identifiable, Equatable {
    var id: String
    var name: String
    var kind: PlaceKind
    var placeID: String
    var visitDate: Date
}

@MainActor
enum RatingQueueProjection {
    static func items(marks: [PlaceMark], records: [SyncedConfigurationRecord], kinds: Set<PlaceKind>) -> [RatingQueueItem] {
        Log.measure("ratings.queue") {
            let winners = TravelPersonalization.winners(records)
            let preferences = TravelPersonalization.decode(RatingPreferences.self, record: winners[RatingPreferences.key]) ?? RatingPreferences()
            var items: [String: RatingQueueItem] = [:]
            for mark in marks where mark.status != .next && kinds.contains(mark.kind) {
                let placeID = mark.gazetteerID ?? mark.id.uuidString
                let key = TravelPersonalization.ratingKey(kind: mark.kind, id: placeID)
                let criteria = preferences.activeCriteria(for: mark.kind)
                guard !criteria.isEmpty else { continue }
                if let record = winners[key], !record.isTombstone {
                    // Unreadable ratings are protected, not advertised as empty and overwritten.
                    guard let rating = TravelPersonalization.decode(PlaceRating.self, record: record),
                          rating.normalizedScore(criteria: criteria) == nil else { continue }
                }
                let date = mark.endDate ?? mark.startDate ?? mark.createdAt
                let item = RatingQueueItem(id: key, name: mark.localizedName, kind: mark.kind, placeID: placeID, visitDate: date)
                if let current = items[key], current.visitDate >= date { continue }
                items[key] = item
            }
            return items.values.sorted {
                $0.visitDate == $1.visitDate ? $0.id < $1.id : $0.visitDate > $1.visitDate
            }
        }
    }
}
