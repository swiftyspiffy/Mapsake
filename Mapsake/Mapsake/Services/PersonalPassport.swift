import Foundation

struct PersonalGoalSnapshot: Identifiable, Equatable, Sendable {
    var id: UUID
    var title: String
    var kind: String
    var target: Int
    var progress: Int
    var endDate: Date
    var state: TravelGoalState = .active
}
struct PersonalRatingPlace: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var score: Double
}
struct PersonalRatingSnapshot: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var icon: String
    var score: Double
    var placeCount: Int
    var places: [PersonalRatingPlace]
}
struct PersonalPassportSnapshot: Equatable, Sendable {
    var goals: [PersonalGoalSnapshot] = []
    var ratings: [PersonalRatingSnapshot] = []
    var historicalGoals: [PersonalGoalSnapshot] = []

    static func legacyPlaceName(kind: PlaceKind, id: String) -> String {
        switch kind {
        case .country: return PlaceNameLocalization.countryName(iso2: id)
        case .region: return GazetteerService.shared.region(code: id)?.localizedName ?? id
        case .city: return GazetteerService.shared.clockCities(cityIDs: [id]).first?.place.localizedName ?? id
        case .airport: return GazetteerService.shared.airport(iata: id)?.localizedName ?? id
        case .continent: return GazetteerService.shared.continent(code: id)?.localizedName ?? id
        case .custom: return id
        }
    }

    static func build(records: [SyncedConfigurationRecord], marks: [PlaceMark], now: Date = .now) -> Self {
        Log.measure("personalization.passport") {
            let winners = TravelPersonalization.winners(records)
            let preferences = TravelPersonalization.decode(RatingPreferences.self, record: winners[RatingPreferences.key]) ?? RatingPreferences()
            let goals = winners.filter { $0.key.hasPrefix(TravelPersonalization.prefix + "goal.") }.values.compactMap {
                TravelPersonalization.decode(TravelGoal.self, record: $0)
            }.sorted { $0.endDate == $1.endDate ? $0.id.uuidString < $1.id.uuidString : $0.endDate < $1.endDate }
            var names: [String: String] = [:]
            // Sort to keep duplicate place snapshots deterministic across reloads.
            for mark in marks.sorted(by: { $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt }) {
                let id = mark.gazetteerID ?? mark.id.uuidString
                let key = TravelPersonalization.ratingKey(kind: mark.kind, id: id)
                if names[key] == nil { names[key] = mark.name }
            }
            var overall: [PersonalRatingPlace] = []
            var criteriaPlaces: [String: [PersonalRatingPlace]] = [:]
            var criterionOrder: [RatingCriterion] = []
            var seen = Set<String>()
            for criterion in preferences.activeCriteria(for: .city) + preferences.activeCriteria(for: .airport) {
                if seen.insert(criterion.scoreKey).inserted { criterionOrder.append(criterion) }
            }
            for (key, record) in winners where key.hasPrefix(TravelPersonalization.prefix + "rating.") {
                let components = key.dropFirst((TravelPersonalization.prefix + "rating.").count).split(separator: ".", maxSplits: 1)
                guard components.count == 2, let kind = PlaceKind(rawValue: String(components[0])),
                      let rating = TravelPersonalization.decode(PlaceRating.self, record: record) else { continue }
                let criteria = preferences.activeCriteria(for: kind)
                guard let score = rating.normalizedScore(criteria: criteria) else { continue }
                let name = rating.placeName ?? names[key] ?? legacyPlaceName(kind: kind, id: String(components[1]))
                overall.append(PersonalRatingPlace(id: key, name: name, score: score))
                for criterion in criteria {
                    guard let value = rating.score(for: criterion) else { continue }
                    criteriaPlaces[criterion.scoreKey, default: []].append(PersonalRatingPlace(id: key, name: name, score: Double(value) / Double(criterion.scale)))
                }
            }
            func snapshot(id: String, title: String, icon: String, places: [PersonalRatingPlace]) -> PersonalRatingSnapshot {
                PersonalRatingSnapshot(id: id, title: title, icon: icon,
                    score: places.reduce(0) { $0 + $1.score } / Double(places.count), placeCount: places.count,
                    places: Array(places.sorted { $0.score == $1.score ? $0.id < $1.id : $0.score > $1.score }.prefix(3)))
            }
            var ratings: [PersonalRatingSnapshot] = []
            if !overall.isEmpty {
                ratings.append(snapshot(id: "aggregate", title: String(localized: "Overall experience"), icon: "sparkles", places: overall))
                for criterion in criterionOrder {
                    guard let places = criteriaPlaces[criterion.scoreKey], !places.isEmpty else { continue }
                    ratings.append(snapshot(id: criterion.scoreKey, title: criterion.title, icon: criterion.icon, places: places))
                }
            }
            let snapshots = goals.map { goal in
                let progress = goal.contributingIdentities(marks, now: now).count
                return PersonalGoalSnapshot(id: goal.id, title: goal.title, kind: goal.kind,
                    target: max(1, goal.target), progress: progress, endDate: goal.endDate,
                    state: goal.state(progress: progress, now: now))
            }
            return Self(goals: snapshots.filter { $0.state == .active }, ratings: ratings,
                historicalGoals: snapshots.filter { $0.state != .active }.sorted { $0.endDate > $1.endDate })
        }
    }
}
