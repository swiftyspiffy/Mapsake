import SwiftUI
import Foundation

enum PlaceRatingCriterion: String, CaseIterable, Identifiable {
    case atmosphere, food, safety, people, activities, accommodations, value, transport
    case efficiency, comfort, cleanliness, amenities
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .atmosphere: "Atmosphere"
        case .food: "Food & drink"
        case .safety: "Safety"
        case .people: "People"
        case .activities: "Things to do"
        case .accommodations: "Accommodations"
        case .value: "Value for money"
        case .transport: "Getting around"
        case .efficiency: "Ease & efficiency"
        case .comfort: "Comfort"
        case .cleanliness: "Cleanliness"
        case .amenities: "Amenities"
        }
    }
    var icon: String {
        switch self {
        case .atmosphere: "sparkles"
        case .food: "fork.knife"
        case .safety: "shield.lefthalf.filled"
        case .people: "person.2.fill"
        case .activities: "ticket.fill"
        case .accommodations: "bed.double.fill"
        case .value: "banknote"
        case .transport: "tram.fill"
        case .efficiency: "clock.fill"
        case .comfort: "chair.lounge.fill"
        case .cleanliness: "bubbles.and.sparkles.fill"
        case .amenities: "cup.and.saucer.fill"
        }
    }
    static func ordered(for kind: PlaceKind) -> [Self] {
        kind == .airport
            ? [.efficiency, .comfort, .safety, .cleanliness, .food, .amenities, .people, .transport, .atmosphere, .value]
            : [.atmosphere, .food, .safety, .people, .activities, .accommodations, .transport, .value]
    }
}

/// Stable identity and a versioned score key preserve every previous name/scale combination.
/// Moving or hiding a criterion never changes its identity or deletes a score.
struct RatingCriterion: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String? = nil
    var maxStars = 5
    var isEnabled = true
    var title: String {
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return name }
        guard let builtin = PlaceRatingCriterion(rawValue: id) else { return String(localized: "New criterion") }
        return String(localized: String.LocalizationValue(builtin.englishTitle))
    }
    var icon: String { PlaceRatingCriterion(rawValue: id)?.icon ?? "star.circle" }
    var scale: Int { min(10, max(1, maxStars)) }
    var scoreKey: String {
        let original = PlaceRatingCriterion(rawValue: id)
        let customName = name?.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping ?? ""
        let isOriginalName = customName.isEmpty || customName == original?.englishTitle
        if isOriginalName && scale == 5 { return id }
        // Encode the components rather than joining unescaped user text with a delimiter.
        let components = [id, isOriginalName ? "" : customName, String(scale)]
        return "v1:" + Data(components.map { "\($0.utf8.count):\($0)" }.joined().utf8).base64EncodedString()
    }
}

struct RatingSection: Codable, Equatable, Identifiable, Sendable {
    var id = UUID().uuidString
    var name: String? = nil
    var isEnabled = true
    var criteria: [RatingCriterion] = []
    var title: String { name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? name! : String(localized: "Your experience") }
}

struct RatingPreferences: Codable, Equatable, Sendable {
    static let key = TravelPersonalization.prefix + "ratingSettings"
    var places = [RatingSection(id: "places", criteria: PlaceRatingCriterion.ordered(for: .city).map { RatingCriterion(id: $0.rawValue) })]
    var airports = [RatingSection(id: "airports", criteria: PlaceRatingCriterion.ordered(for: .airport).map { RatingCriterion(id: $0.rawValue) })]
    func sections(for kind: PlaceKind) -> [RatingSection] { kind == .airport ? airports : places }
    /// Validate both sections before any removal. A stale or invalid modal selection is a no-op.
    @discardableResult
    mutating func updateCriterion(_ criterion: RatingCriterion, sourceID: String, destinationID: String, forAirports: Bool) -> Bool {
        var value = forAirports ? airports : places
        guard let source = value.firstIndex(where: { $0.id == sourceID }),
              let destination = value.firstIndex(where: { $0.id == destinationID && $0.isEnabled }) else { return false }
        if source == destination, let index = value[source].criteria.firstIndex(where: { $0.id == criterion.id }) {
            value[source].criteria[index] = criterion
        } else {
            for index in value.indices { value[index].criteria.removeAll { $0.id == criterion.id } }
            value[destination].criteria.append(criterion)
        }
        if forAirports { airports = value } else { places = value }
        return true
    }

    func activeCriteria(for kind: PlaceKind) -> [RatingCriterion] {
        var seen = Set<String>()
        return sections(for: kind).filter(\.isEnabled).flatMap(\.criteria).filter { $0.isEnabled && seen.insert($0.id).inserted }
    }
}

extension PlaceRatingCriterion {
    var englishTitle: String {
        switch self {
        case .atmosphere: "Atmosphere"
        case .food: "Food & drink"
        case .safety: "Safety"
        case .people: "People"
        case .activities: "Things to do"
        case .accommodations: "Accommodations"
        case .value: "Value for money"
        case .transport: "Getting around"
        case .efficiency: "Ease & efficiency"
        case .comfort: "Comfort"
        case .cleanliness: "Cleanliness"
        case .amenities: "Amenities"
        }
    }
}
