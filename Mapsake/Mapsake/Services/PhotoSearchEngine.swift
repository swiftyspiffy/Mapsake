//
//  PhotoSearchEngine.swift
//  Mapsake
//
//  Builds the searchable projection over PhotoMetadataStore. The expensive location matches are
//  persisted by PhotoSearchIndexStore; no image bytes are ever included. User notes and favorites
//  can be refreshed over an existing geographic index without repeating those matches.
//

import Foundation

nonisolated struct PhotoSearchRecord: Identifiable, Codable, Sendable {
    let id: String
    let meta: PhotoMeta
    let city: String?
    let region: String?
    let country: String?
    let airport: String?
    let primaryLocation: String
    let secondaryLocation: String
    /// Stable location keys let note changes refresh the search text without resolving geography.
    let locationKeys: [String]
    /// Search text derived only from metadata and geography. User-authored terms are layered on it.
    let baseSearchableText: String
    let note: String?
    let favoriteLocationNames: [String]
    let isFavorite: Bool
    let hasSearchableNote: Bool
    let tags: [String]
    let rating: Int
    let colorLabel: PhotoColorLabel?
    /// Usually empty. Keeping only user terms avoids duplicating the much larger base string on disk.
    let userSearchableText: String

    var isImmich: Bool { id.hasPrefix("immich:") }
}

nonisolated enum PhotoSearchSource: String, CaseIterable, Identifiable, Codable, Sendable {
    case all, photos, immich
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: String(localized: "All sources")
        case .photos: String(localized: "Apple Photos")
        case .immich: String(localized: "Immich")
        }
    }
}

nonisolated enum PhotoSearchDate: String, CaseIterable, Identifiable, Codable, Sendable {
    case anytime, last30Days, thisYear, previousYear
    var id: String { rawValue }
    var title: String {
        switch self {
        case .anytime: String(localized: "Any time")
        case .last30Days: String(localized: "Last 30 days")
        case .thisYear: String(localized: "This year")
        case .previousYear: String(localized: "Last year")
        }
    }
}

nonisolated enum PhotoSearchElevation: String, CaseIterable, Identifiable, Codable, Sendable {
    case any, nearGround, mountains, highAltitude, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .any: String(localized: "Any elevation")
        case .nearGround: String(localized: "Near ground level")
        case .mountains: String(localized: "Mountains")
        case .highAltitude: String(localized: "High altitude")
        case .custom: String(localized: "Custom range")
        }
    }
    var detail: String {
        switch self {
        case .any: String(localized: "Photos with or without elevation information")
        case .nearGround: String(localized: "Below 500 m / 1,640 ft")
        case .mountains: String(localized: "500–3,000 m / 1,640–9,840 ft")
        case .highAltitude: String(localized: "Above 3,000 m / 9,840 ft")
        case .custom: String(localized: "Choose your own minimum and maximum")
        }
    }
}

nonisolated enum PhotoSearchMotion: String, CaseIterable, Identifiable, Codable, Sendable {
    case any, still, moving, fastTravel, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .any: String(localized: "Any motion")
        case .still: String(localized: "Standing still")
        case .moving: String(localized: "On the move")
        case .fastTravel: String(localized: "Fast travel")
        case .custom: String(localized: "Custom range")
        }
    }
    var detail: String {
        switch self {
        case .any: String(localized: "Photos with or without speed information")
        case .still: String(localized: "Stopped or under 4 km/h / 2 mph")
        case .moving: String(localized: "Walking, driving, or riding")
        case .fastTravel: String(localized: "Above 54 km/h / 34 mph")
        case .custom: String(localized: "Choose your own minimum and maximum")
        }
    }
}

nonisolated struct PhotoGeoBounds: Codable, Equatable, Sendable {
    var north: Double
    var south: Double
    var east: Double
    var west: Double

    func contains(latitude: Double, longitude: Double) -> Bool {
        guard latitude >= south, latitude <= north else { return false }
        if west <= east { return longitude >= west && longitude <= east }
        return longitude >= west || longitude <= east
    }
}

nonisolated struct PhotoSearchFilters: Codable, Equatable, Sendable {
    var favoritesOnly = false
    var notesOnly = false
    var source: PhotoSearchSource = .all
    var date: PhotoSearchDate = .anytime
    var elevation: PhotoSearchElevation = .any
    var motion: PhotoSearchMotion = .any
    /// Base metric units keep custom filters independent of the display unit.
    var customElevationMinMeters: Double?
    var customElevationMaxMeters: Double?
    var customSpeedMinMetersPerSecond: Double?
    var customSpeedMaxMetersPerSecond: Double?
    var screenshotsOnly = false
    var editedOnly = false
    var cameras: Set<String> = []
    var tags: Set<String> = []
    var minimumRating = 0
    var colorLabels: Set<PhotoColorLabel> = []
    var geographicBounds: PhotoGeoBounds?

    init() {}

    private enum CodingKeys: String, CodingKey {
        case favoritesOnly, notesOnly, source, date, elevation, motion
        case customElevationMinMeters, customElevationMaxMeters
        case customSpeedMinMetersPerSecond, customSpeedMaxMetersPerSecond
        case screenshotsOnly, editedOnly, cameras, tags, minimumRating, colorLabels, geographicBounds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        favoritesOnly = try c.decodeIfPresent(Bool.self, forKey: .favoritesOnly) ?? false
        notesOnly = try c.decodeIfPresent(Bool.self, forKey: .notesOnly) ?? false
        source = try c.decodeIfPresent(PhotoSearchSource.self, forKey: .source) ?? .all
        date = try c.decodeIfPresent(PhotoSearchDate.self, forKey: .date) ?? .anytime
        elevation = try c.decodeIfPresent(PhotoSearchElevation.self, forKey: .elevation) ?? .any
        motion = try c.decodeIfPresent(PhotoSearchMotion.self, forKey: .motion) ?? .any
        customElevationMinMeters = try c.decodeIfPresent(Double.self, forKey: .customElevationMinMeters)
        customElevationMaxMeters = try c.decodeIfPresent(Double.self, forKey: .customElevationMaxMeters)
        customSpeedMinMetersPerSecond = try c.decodeIfPresent(Double.self, forKey: .customSpeedMinMetersPerSecond)
        customSpeedMaxMetersPerSecond = try c.decodeIfPresent(Double.self, forKey: .customSpeedMaxMetersPerSecond)
        screenshotsOnly = try c.decodeIfPresent(Bool.self, forKey: .screenshotsOnly) ?? false
        editedOnly = try c.decodeIfPresent(Bool.self, forKey: .editedOnly) ?? false
        cameras = try c.decodeIfPresent(Set<String>.self, forKey: .cameras) ?? []
        tags = try c.decodeIfPresent(Set<String>.self, forKey: .tags) ?? []
        minimumRating = min(max(try c.decodeIfPresent(Int.self, forKey: .minimumRating) ?? 0, 0), 5)
        colorLabels = try c.decodeIfPresent(Set<PhotoColorLabel>.self, forKey: .colorLabels) ?? []
        geographicBounds = try c.decodeIfPresent(PhotoGeoBounds.self, forKey: .geographicBounds)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(favoritesOnly, forKey: .favoritesOnly)
        try c.encode(notesOnly, forKey: .notesOnly)
        try c.encode(source, forKey: .source)
        try c.encode(date, forKey: .date)
        try c.encode(elevation, forKey: .elevation)
        try c.encode(motion, forKey: .motion)
        try c.encodeIfPresent(customElevationMinMeters, forKey: .customElevationMinMeters)
        try c.encodeIfPresent(customElevationMaxMeters, forKey: .customElevationMaxMeters)
        try c.encodeIfPresent(customSpeedMinMetersPerSecond, forKey: .customSpeedMinMetersPerSecond)
        try c.encodeIfPresent(customSpeedMaxMetersPerSecond, forKey: .customSpeedMaxMetersPerSecond)
        try c.encode(screenshotsOnly, forKey: .screenshotsOnly)
        try c.encode(editedOnly, forKey: .editedOnly)
        // Sets have no user-visible ordering. Stable arrays prevent unchanged search filters
        // becoming new CloudKit edits on another process/device or after decoding a backup.
        try c.encode(cameras.sorted(), forKey: .cameras)
        try c.encode(tags.sorted(), forKey: .tags)
        try c.encode(minimumRating, forKey: .minimumRating)
        try c.encode(colorLabels.sorted { $0.rawValue < $1.rawValue }, forKey: .colorLabels)
        try c.encodeIfPresent(geographicBounds, forKey: .geographicBounds)
    }

    var activeCount: Int {
        (favoritesOnly ? 1 : 0) + (notesOnly ? 1 : 0)
            + (source == .all ? 0 : 1) + (date == .anytime ? 0 : 1)
            + (elevation == .any ? 0 : 1) + (motion == .any ? 0 : 1)
            + (screenshotsOnly ? 1 : 0) + (editedOnly ? 1 : 0)
            + (cameras.isEmpty ? 0 : 1)
            + (tags.isEmpty ? 0 : 1) + (minimumRating == 0 ? 0 : 1)
            + (colorLabels.isEmpty ? 0 : 1) + (geographicBounds == nil ? 0 : 1)
    }

    mutating func reset() { self = PhotoSearchFilters() }
}

nonisolated enum PhotoSearchEngine {
    #if !os(tvOS)
    static func build(metadata: [String: PhotoMeta], userData: PhotoLibraryBackup) -> [PhotoSearchRecord] {
        build(metadata: metadata, userData: userData, excludedAssetIDs: PhotoMetadataStore.excludedAssetIDs)
    }
    #endif

    static func build(metadata: [String: PhotoMeta], userData: PhotoLibraryBackup,
                      excludedAssetIDs: Set<String>) -> [PhotoSearchRecord] {
        let gazetteer = GazetteerService.shared
        let excluded = excludedAssetIDs
        let calendar = Calendar.current
        let monthNames = calendar.monthSymbols
        var regionNames: [String: String] = [:]
        var countryNames: [String: String] = [:]
        var records: [PhotoSearchRecord] = []
        records.reserveCapacity(metadata.count)

        for (assetID, meta) in metadata where !excluded.contains(assetID) {
            if Task.isCancelled { break }
            let cityPlace = gazetteer.nearestCity(lat: meta.lat, lon: meta.lon)
            let airportPlace = gazetteer.nearestAirport(lat: meta.lat, lon: meta.lon)
            let iso = cityPlace?.countryISO2 ?? airportPlace?.countryISO2
            let regionCode = cityPlace?.regionCode

            let country: String? = iso.map { code in
                if let cached = countryNames[code] { return cached }
                let name = gazetteer.countryName(forISO2: code) ?? code
                countryNames[code] = name
                return name
            }
            let localizedCountry = iso.flatMap { Locale.current.localizedString(forRegionCode: $0) }
            let region: String? = regionCode.map { code in
                if let cached = regionNames[code] { return cached }
                let name = gazetteer.region(code: code)?.name ?? code
                regionNames[code] = name
                return name
            }
            let city = cityPlace?.name
            let airport = airportPlace.map { place in
                place.rawID.isEmpty ? place.name : "\(place.name) (\(place.rawID))"
            }

            var contexts: [PhotoLocationContext] = []
            if let airportPlace { contexts.append(PhotoLocationContext(place: airportPlace)) }
            if let cityPlace { contexts.append(PhotoLocationContext(place: cityPlace)) }
            if let regionCode, let region {
                contexts.append(PhotoLocationContext(key: "region:\(regionCode)", name: region, kind: "region"))
            }
            if let iso, let country {
                contexts.append(PhotoLocationContext(key: "country:\(iso.uppercased())", name: country, kind: "country"))
            }

            let primary = airport ?? city ?? region ?? country ?? String(localized: "Unknown place")
            let secondaryParts = [airport == nil ? region : city, country].compactMap { $0 }
            let secondary = secondaryParts.joined(separator: ", ")

            var terms = [primary, secondary, city, region, country, localizedCountry, airport, meta.device,
                         assetID.hasPrefix("immich:") ? "immich" : "apple photos"]
                .compactMap { $0 }
            if let date = meta.date {
                let components = calendar.dateComponents([.year, .month, .day], from: date)
                if let year = components.year { terms.append(String(year)) }
                if let month = components.month, monthNames.indices.contains(month - 1) {
                    terms.append(monthNames[month - 1])
                }
            }
            if meta.screenshot { terms.append("screenshot") }
            if meta.edited { terms.append("edited") }
            if let altitude = meta.altitude {
                terms.append("\(Int(altitude)) meters \(Int(altitude * 3.28084)) feet elevation altitude")
            }
            if let speed = meta.speed {
                terms.append("\(Int(speed * 3.6)) km/h \(Int(speed * 2.23694)) mph speed motion")
            }
            let baseSearchable = folded(terms.joined(separator: " "))
            records.append(PhotoSearchRecord(
                id: assetID, meta: meta, city: city, region: region, country: country, airport: airport,
                primaryLocation: primary, secondaryLocation: secondary,
                locationKeys: contexts.map(\.key), baseSearchableText: baseSearchable,
                note: nil, favoriteLocationNames: [], isFavorite: false,
                hasSearchableNote: false, tags: [], rating: 0, colorLabel: nil,
                userSearchableText: ""))
        }
        return refreshUserData(in: records, userData: userData)
    }

    /// Reapply the small user-authored layer without repeating nearest-city/airport work. This is
    /// used after a note/favorite edit and when restoring the persisted geographic index.
    static func refreshUserData(in records: [PhotoSearchRecord],
                                userData: PhotoLibraryBackup) -> [PhotoSearchRecord] {
        var refreshed: [PhotoSearchRecord] = []
        refreshed.reserveCapacity(records.count)
        for record in records {
            if Task.isCancelled { break }
            let annotation = userData.photos[record.id]
            let note = annotation?.note?.trimmingCharacters(in: .whitespacesAndNewlines)
            let favoriteNames: [String] = annotation?.favoriteLocations.values.sorted {
                $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
            } ?? []
            let isFavorite = annotation?.generalFavorite == true || !favoriteNames.isEmpty
            let tags = annotation?.tags ?? []
            let rating = annotation?.rating ?? 0
            let colorLabel = annotation?.colorLabel
            let locationNotes = record.locationKeys.compactMap { userData.locationNotes[$0] }
            let hasNote = !(note ?? "").isEmpty || !locationNotes.isEmpty
            var terms = [favoriteNames.joined(separator: " "), locationNotes.joined(separator: " "),
                         tags.joined(separator: " ")]
            if let note { terms.append(note) }
            if isFavorite { terms.append("favorite featured") }
            if hasNote { terms.append("note") }
            if rating > 0 { terms.append("\(rating) star rated rating") }
            if let colorLabel { terms.append("\(colorLabel.rawValue) \(colorLabel.title) label") }
            refreshed.append(PhotoSearchRecord(
                id: record.id, meta: record.meta, city: record.city, region: record.region,
                country: record.country, airport: record.airport,
                primaryLocation: record.primaryLocation, secondaryLocation: record.secondaryLocation,
                locationKeys: record.locationKeys, baseSearchableText: record.baseSearchableText,
                note: note, favoriteLocationNames: favoriteNames, isFavorite: isFavorite,
                hasSearchableNote: hasNote, tags: tags, rating: rating, colorLabel: colorLabel,
                userSearchableText: folded(terms.joined(separator: " "))))
        }
        refreshed.sort {
            if $0.isFavorite != $1.isFavorite { return $0.isFavorite }
            return ($0.meta.date ?? .distantPast) > ($1.meta.date ?? .distantPast)
        }
        return refreshed
    }

    static func filter(_ records: [PhotoSearchRecord], query: String,
                       filters: PhotoSearchFilters, now: Date = .now,
                       interpretedQuery: PhotoNaturalLanguageQuery? = nil) -> [PhotoSearchRecord] {
        let naturalQuery = interpretedQuery ?? PhotoNaturalLanguageQuery.parse(query)
        let tokens = naturalQuery.textTokens
        let calendar = Calendar.current
        let startOfYear = calendar.date(from: calendar.dateComponents([.year], from: now)) ?? .distantPast
        let previousYear = calendar.date(byAdding: .year, value: -1, to: startOfYear) ?? .distantPast
        let last30 = calendar.date(byAdding: .day, value: -30, to: now) ?? .distantPast

        return records.filter { record in
            // Reject inexpensive metadata mismatches before scanning indexed text.
            if filters.favoritesOnly && !record.isFavorite { return false }
            if filters.notesOnly && !record.hasSearchableNote { return false }
            if filters.screenshotsOnly && !record.meta.screenshot { return false }
            if filters.editedOnly && !record.meta.edited { return false }
            if !filters.cameras.isEmpty,
               !filters.cameras.contains(record.meta.device ?? PhotoMeta.unknownDevice) { return false }
            if !filters.tags.isEmpty {
                let recordTags = Set(record.tags.map(folded))
                if filters.tags.map(folded).allSatisfy(recordTags.contains) == false { return false }
            }
            if record.rating < filters.minimumRating { return false }
            if !filters.colorLabels.isEmpty,
               record.colorLabel.map(filters.colorLabels.contains) != true { return false }
            if let bounds = filters.geographicBounds,
               !bounds.contains(latitude: record.meta.lat, longitude: record.meta.lon) { return false }
            switch filters.source {
            case .all: break
            case .photos: if record.isImmich { return false }
            case .immich: if !record.isImmich { return false }
            }
            switch filters.date {
            case .anytime: break
            case .last30Days:
                guard let date = record.meta.date, date >= last30 else { return false }
            case .thisYear:
                guard let date = record.meta.date, date >= startOfYear else { return false }
            case .previousYear:
                guard let date = record.meta.date, date >= previousYear, date < startOfYear else { return false }
            }
            switch filters.elevation {
            case .any: break
            case .nearGround:
                guard let altitude = record.meta.altitude, altitude < 500 else { return false }
            case .mountains:
                guard let altitude = record.meta.altitude, altitude >= 500, altitude < 3_000 else { return false }
            case .highAltitude:
                guard let altitude = record.meta.altitude, altitude >= 3_000 else { return false }
            case .custom:
                guard let altitude = record.meta.altitude,
                      filters.customElevationMinMeters.map({ altitude >= $0 }) ?? true,
                      filters.customElevationMaxMeters.map({ altitude <= $0 }) ?? true else { return false }
            }
            switch filters.motion {
            case .any: break
            case .still:
                guard let speed = record.meta.speed, speed < 1 else { return false }
            case .moving:
                guard let speed = record.meta.speed, speed >= 1, speed < 15 else { return false }
            case .fastTravel:
                guard let speed = record.meta.speed, speed >= 15 else { return false }
            case .custom:
                guard let speed = record.meta.speed,
                      filters.customSpeedMinMetersPerSecond.map({ speed >= $0 }) ?? true,
                      filters.customSpeedMaxMetersPerSecond.map({ speed <= $0 }) ?? true else { return false }
            }
            guard naturalQuery.matches(record, calendar: calendar, now: now) else { return false }
            return tokens.allSatisfy { record.baseSearchableText.contains($0)
                || record.userSearchableText.contains($0) }
        }
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
    }
}
