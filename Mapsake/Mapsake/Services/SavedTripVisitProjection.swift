import Foundation

enum SavedTripVisitProjection {
    struct Visit: Identifiable, Equatable {
        let tripID: UUID
        let title: String
        let start: Date
        let end: Date
        var id: UUID { tripID }
    }

    /// Saved trip dates describe the trip, not a correction to every stop's original visit.
    /// Keep them as read-only additional context, with no mutation of marks or saved sidecars.
    static func byMarkID(marks: [PlaceMark], savedTrips: [SavedTrip],
                         calendar: Calendar = .current) -> [UUID: [Visit]] {
        Log.measure("places.savedTripVisits") {
            var eligible: [UUID: PlaceMark] = [:]
            for mark in marks where mark.status != .next { eligible[mark.id] = mark }
            var result: [UUID: [Visit]] = [:]
            for trip in savedTrips where !trip.isHiddenFromHistory {
                guard let start = trip.startDate ?? trip.endDate,
                      let end = trip.endDate ?? trip.startDate, start <= end else { continue }
                let excluded = Set(trip.excludedStopIDs ?? [])
                let visit = Visit(tripID: trip.id, title: trip.title, start: start, end: end)
                for id in Set(trip.stopIDs).subtracting(excluded) {
                    guard let mark = eligible[id] else { continue }
                    if let ownStart = mark.startDate, let ownEnd = mark.endDate ?? mark.startDate,
                       calendar.isDate(ownStart, inSameDayAs: start),
                       calendar.isDate(ownEnd, inSameDayAs: end) { continue }
                    result[id, default: []].append(visit)
                }
            }
            return result.mapValues { visits in
                visits.sorted {
                    if $0.start != $1.start { return $0.start > $1.start }
                    return $0.tripID.uuidString < $1.tripID.uuidString
                }
            }
        }
    }
}
