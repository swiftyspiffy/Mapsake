import Foundation

struct MetricExplanationRow: Identifiable, Equatable {
    var id: String
    var name: String
    var included: Bool
    var reason: String
    var value: String? = nil
    var kind: PlaceKind? = nil
    var markID: UUID? = nil
    var countryISO2: String? = nil
    var status: TravelStatus? = nil
}

struct MetricExplanation: Identifiable {
    let id = UUID()
    var title: String
    var scope: String
    var headline: String
    var detail: String
    var rows: [MetricExplanationRow]
}

@MainActor
enum MetricExplanationProjection {
    static func countries(recorded: Set<String>, visible: Set<String>, denominator: Int,
                          mode: CountMode, overrides: [String: Bool], scope: String,
                          status: TravelStatus? = nil) -> MetricExplanation {
        Log.measure("metrics.countries") {
            let counted = WorldCount.countedCountries(visible, mode: mode, overrides: overrides)
            let rows = recorded.union(visible).sorted().map { iso in
                let inScope = visible.contains(iso), included = counted.contains(iso)
                return MetricExplanationRow(id: iso, name: PlaceNameLocalization.countryName(iso2: iso),
                    included: included,
                    reason: !inScope ? String(localized: "Outside these filters") :
                        included ? String(localized: "Included in totals") : String(localized: "Excluded by your country-count preferences"),
                    kind: .country, countryISO2: iso, status: status)
            }
            return MetricExplanation(title: String(localized: "Country count"), scope: scope,
                headline: String(localized: "\(counted.count) of \(denominator)"),
                detail: String(localized: "Each country counts once. Your country-count preferences determine the total and which recorded territories are included."), rows: rows)
        }
    }

    static func goal(_ goal: TravelGoal, marks: [PlaceMark], now: Date = .now) -> MetricExplanation {
        Log.measure("metrics.goal") {
            let included = goal.contributingIdentities(marks, now: now)
            let matching = marks.filter { $0.kind.rawValue == goal.kind }
            let groups = Dictionary(grouping: matching) { $0.gazetteerID?.uppercased() ?? $0.id.uuidString }
            let rows = groups.map { id, values -> MetricExplanationRow in
                let sorted = values.sorted { $0.id.uuidString < $1.id.uuidString }
                let representative = sorted.first!
                let counts = included.contains(id)
                let reason: String
                if counts { reason = String(localized: "A new place within the goal period") }
                else if goal.baseline.contains(id) { reason = String(localized: "Already recorded when this goal began") }
                else if values.allSatisfy({ $0.status == .next }) { reason = String(localized: "Planned places do not count as visits") }
                else if representative.gazetteerID == nil { reason = String(localized: "This record has no matching place identity") }
                else { reason = String(localized: "Outside the goal period") }
                return MetricExplanationRow(id: id, name: representative.localizedName, included: counts,
                    reason: reason, kind: representative.kind, markID: representative.id)
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return MetricExplanation(title: goal.title,
                scope: goal.startDate.formatted(date: .abbreviated, time: .omitted) + " – " + goal.endDate.formatted(date: .abbreviated, time: .omitted),
                headline: String(localized: "\(included.count) of \(max(1, goal.target))"),
                detail: String(localized: "Goals count distinct new places you visit or live in during their own date range. Repeat visits count once. Existing baseline places and Next are excluded."), rows: rows)
        }
    }

    static func rating(_ snapshot: PersonalRatingSnapshot, records: [SyncedConfigurationRecord],
                       marks: [PlaceMark]) -> MetricExplanation {
        Log.measure("metrics.ratings") {
            let winners = TravelPersonalization.winners(records)
            let preferences = TravelPersonalization.decode(RatingPreferences.self, record: winners[RatingPreferences.key]) ?? RatingPreferences()
            var byKey: [String: PlaceMark] = [:]
            for mark in marks.sorted(by: { $0.updatedAt > $1.updatedAt }) {
                let key = TravelPersonalization.ratingKey(kind: mark.kind, id: mark.gazetteerID ?? mark.id.uuidString)
                if byKey[key] == nil { byKey[key] = mark }
            }
            var rows: [MetricExplanationRow] = []
            var includedScores: [Double] = []
            for (key, record) in winners.sorted(by: { $0.key < $1.key }) where key.hasPrefix(TravelPersonalization.prefix + "rating.") && !record.isTombstone {
                let parts = key.dropFirst((TravelPersonalization.prefix + "rating.").count).split(separator: ".", maxSplits: 1)
                guard parts.count == 2, let kind = PlaceKind(rawValue: String(parts[0])),
                      let rating = TravelPersonalization.decode(PlaceRating.self, record: record) else { continue }
                let criteria = preferences.activeCriteria(for: kind)
                let score: Double?
                if snapshot.id == "aggregate" { score = rating.normalizedScore(criteria: criteria) }
                else if let criterion = criteria.first(where: { $0.scoreKey == snapshot.id }), let value = rating.score(for: criterion) {
                    score = Double(value) / Double(criterion.scale)
                } else { score = nil }
                if let score { includedScores.append(score) }
                let name = rating.placeName ?? byKey[key]?.localizedName ?? PersonalPassportSnapshot.legacyPlaceName(kind: kind, id: String(parts[1]))
                rows.append(MetricExplanationRow(id: key, name: name, included: score != nil,
                    reason: score == nil ? String(localized: "No saved score for the active criteria") : String(localized: "Included in the average"),
                    value: score.map { ($0 * 100).formatted(.number.precision(.fractionLength(0))) + "%" },
                    kind: kind, markID: byKey[key]?.id))
            }
            return MetricExplanation(title: snapshot.title, scope: String(localized: "All rated places"),
                headline: includedScores.isEmpty ? String(localized: "Unrated") :
                    (includedScores.reduce(0, +) / Double(includedScores.count) * 100).formatted(.number.precision(.fractionLength(0))) + "%",
                detail: String(localized: "Star scores are normalized to their scale. Each rated place has equal weight in the overall average. Missing and inactive scores are excluded, never treated as zero."), rows: rows)
        }
    }
}

struct RatingSettingsImpact: Equatable {
    var beforeScore: Double?
    var afterScore: Double?
    var beforeCount = 0
    var afterCount = 0
    var affectedCount = 0
    var unreadableCount = 0
    var unavailableScoreCount = 0
    var recoveredScoreCount = 0

    @MainActor static func build(records: [SyncedConfigurationRecord], proposed: RatingPreferences) -> Self {
        Log.measure("ratings.settingsImpact") {
            let winners = TravelPersonalization.winners(records)
            let current = TravelPersonalization.decode(RatingPreferences.self, record: winners[RatingPreferences.key]) ?? RatingPreferences()
            var result = Self(), beforeTotal = 0.0, afterTotal = 0.0
            for (key, record) in winners where key.hasPrefix(TravelPersonalization.prefix + "rating.") && !record.isTombstone {
                let parts = key.dropFirst((TravelPersonalization.prefix + "rating.").count).split(separator: ".", maxSplits: 1)
                guard parts.count == 2, let kind = PlaceKind(rawValue: String(parts[0])) else { continue }
                guard let rating = TravelPersonalization.decode(PlaceRating.self, record: record) else { result.unreadableCount += 1; continue }
                let oldCriteria = current.activeCriteria(for: kind), newCriteria = proposed.activeCriteria(for: kind)
                let oldScores = Dictionary(uniqueKeysWithValues: oldCriteria.compactMap { c in rating.score(for: c).map { (c.scoreKey, $0) } })
                let newScores = Dictionary(uniqueKeysWithValues: newCriteria.compactMap { c in rating.score(for: c).map { (c.scoreKey, $0) } })
                result.unavailableScoreCount += Set(oldScores.keys).subtracting(newScores.keys).count
                result.recoveredScoreCount += Set(newScores.keys).subtracting(oldScores.keys).count
                let before = rating.normalizedScore(criteria: oldCriteria)
                let after = rating.normalizedScore(criteria: newCriteria)
                if let before { beforeTotal += before; result.beforeCount += 1 }
                if let after { afterTotal += after; result.afterCount += 1 }
                if oldScores != newScores { result.affectedCount += 1 }
            }
            result.beforeScore = result.beforeCount == 0 ? nil : beforeTotal / Double(result.beforeCount)
            result.afterScore = result.afterCount == 0 ? nil : afterTotal / Double(result.afterCount)
            return result
        }
    }
}
