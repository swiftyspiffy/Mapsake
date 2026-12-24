import Foundation

nonisolated struct PhotoUserAnnotation: Codable, Equatable, Sendable {
    var note: String?
    var generalFavorite: Bool
    var tags: [String]
    /// Zero means unrated. User-facing ratings are one through five stars.
    var rating: Int
    var colorLabel: PhotoColorLabel?
    /// Stable location key -> display name. A photo can be featured for a city without also being
    /// featured for its enclosing region and country.
    var favoriteLocations: [String: String]
    /// Best-effort stable Photos identity for backup restore on another Apple device. Immich ids
    /// are already stable and do not need a second identifier.
    var cloudIdentifier: String?
    var updatedAt: Date

    init(note: String? = nil, generalFavorite: Bool = false, tags: [String] = [],
         rating: Int = 0, colorLabel: PhotoColorLabel? = nil,
         favoriteLocations: [String: String] = [:], cloudIdentifier: String? = nil,
         updatedAt: Date = .now) {
        self.note = note
        self.generalFavorite = generalFavorite
        self.tags = tags
        self.rating = min(max(rating, 0), 5)
        self.colorLabel = colorLabel
        self.favoriteLocations = favoriteLocations
        self.cloudIdentifier = cloudIdentifier
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case note, generalFavorite, tags, rating, colorLabel, favoriteLocations, cloudIdentifier, updatedAt
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        generalFavorite = try c.decodeIfPresent(Bool.self, forKey: .generalFavorite) ?? false
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        rating = min(max(try c.decodeIfPresent(Int.self, forKey: .rating) ?? 0, 0), 5)
        colorLabel = try c.decodeIfPresent(PhotoColorLabel.self, forKey: .colorLabel)
        favoriteLocations = try c.decodeIfPresent([String: String].self, forKey: .favoriteLocations) ?? [:]
        cloudIdentifier = try c.decodeIfPresent(String.self, forKey: .cloudIdentifier)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .now
    }
}

nonisolated enum PhotoColorLabel: String, CaseIterable, Codable, Identifiable, Sendable {
    case red, orange, yellow, green, blue, purple

    var id: String { rawValue }
    var title: String {
        switch self {
        case .red: String(localized: "Red")
        case .orange: String(localized: "Orange")
        case .yellow: String(localized: "Yellow")
        case .green: String(localized: "Green")
        case .blue: String(localized: "Blue")
        case .purple: String(localized: "Purple")
        }
    }
}

nonisolated struct PhotoSavedSearch: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var query: String
    var filters: PhotoSearchFilters
    var createdAt: Date

    init(id: UUID = UUID(), name: String, query: String, filters: PhotoSearchFilters,
         createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.query = query
        self.filters = filters
        self.createdAt = createdAt
    }
}

nonisolated struct PhotoSearchHistoryEntry: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var query: String
    var filters: PhotoSearchFilters
    var searchedAt: Date

    init(id: UUID = UUID(), query: String, filters: PhotoSearchFilters, searchedAt: Date = .now) {
        self.id = id
        self.query = query
        self.filters = filters
        self.searchedAt = searchedAt
    }
}

nonisolated struct PhotoLibraryBackup: Codable, Equatable, Sendable {
    var photos: [String: PhotoUserAnnotation]
    var locationNotes: [String: String]
    var savedSearches: [PhotoSavedSearch]
    var searchHistory: [PhotoSearchHistoryEntry]

    init(photos: [String: PhotoUserAnnotation] = [:], locationNotes: [String: String] = [:],
         savedSearches: [PhotoSavedSearch] = [], searchHistory: [PhotoSearchHistoryEntry] = []) {
        self.photos = photos
        self.locationNotes = locationNotes
        self.savedSearches = savedSearches
        self.searchHistory = searchHistory
    }

    private enum CodingKeys: String, CodingKey { case photos, locationNotes, savedSearches, searchHistory }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        photos = try c.decodeIfPresent([String: PhotoUserAnnotation].self, forKey: .photos) ?? [:]
        locationNotes = try c.decodeIfPresent([String: String].self, forKey: .locationNotes) ?? [:]
        savedSearches = try c.decodeIfPresent([PhotoSavedSearch].self, forKey: .savedSearches) ?? []
        searchHistory = try c.decodeIfPresent([PhotoSearchHistoryEntry].self, forKey: .searchHistory) ?? []
    }
}

nonisolated struct PhotoLocationContext: Hashable, Sendable {
    let key: String
    let name: String
    let kind: String

    @MainActor
    init(mark: PlaceMark) {
        let stableID: String
        if mark.kind == .country {
            stableID = mark.countryISO2.map(normalizedISO2(_:)) ?? normalizedISO2(mark.gazetteerID ?? mark.name)
        } else {
            stableID = mark.gazetteerID ?? Self.coordinateFallback(
                name: mark.name, latitude: mark.latitude, longitude: mark.longitude)
        }
        key = "\(mark.kind.rawValue):\(stableID)"
        name = mark.name
        kind = mark.kind.rawValue
    }

    init(place: GazetteerPlace) {
        let stableID = place.rawID.isEmpty
            ? Self.coordinateFallback(name: place.name, latitude: place.latitude, longitude: place.longitude)
            : place.rawID
        key = "\(place.kind.rawValue):\(stableID)"
        name = place.name
        kind = place.kind.rawValue
    }

    init(key: String, name: String, kind: String) {
        self.key = key
        self.name = name
        self.kind = kind
    }

    private static func coordinateFallback(name: String, latitude: Double?, longitude: Double?) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .replacingOccurrences(of: " ", with: "-")
        return "\(folded):\(latitude ?? 0):\(longitude ?? 0)"
    }
}

