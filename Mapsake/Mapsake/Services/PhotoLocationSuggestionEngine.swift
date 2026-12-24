//
//  PhotoLocationSuggestionEngine.swift
//  Mapsake
//
//  Finds unlocated Apple Photos whose capture time is bracketed by nearby located photos. Nothing
//  changes until the user confirms one suggestion; confirmed coordinates are written through
//  PhotoKit and then added to Mapsake's derived indexes.
//

import Foundation
import CoreLocation
import OSLog
#if canImport(Photos) && !os(tvOS)
import Photos
#endif

nonisolated struct PhotoLocationSuggestion: Identifiable, Sendable {
    enum Confidence: String, Sendable {
        case high, likely

        var title: String {
            switch self {
            case .high: String(localized: "High confidence")
            case .likely: String(localized: "Likely match")
            }
        }
    }

    var id: String { assetID }
    let assetID: String
    let date: Date
    let latitude: Double
    let longitude: Double
    let placeName: String
    let supportingPhotoCount: Int
    let confidence: Confidence
}

nonisolated enum PhotoLocationSuggestionEngine {
    #if canImport(Photos) && !os(tvOS)
    private struct DatedLocation: Sendable {
        let date: Date
        let latitude: Double
        let longitude: Double
    }

    private struct UnlocatedAsset: Sendable {
        let id: String
        let date: Date
    }

    static func suggestions(from records: [PhotoSearchRecord], limit: Int = 100) async
        -> [PhotoLocationSuggestion] {
        let known = knownLocations(from: records)
        guard !known.isEmpty else { return [] }

        let unlocated: [UnlocatedAsset] = await Task.detached(priority: .userInitiated) {
            let options = PHFetchOptions()
            options.includeHiddenAssets = false
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let assets = PHAsset.fetchAssets(with: .image, options: options)
            var candidates: [UnlocatedAsset] = []
            candidates.reserveCapacity(min(limit * 8, 2_000))
            assets.enumerateObjects { asset, _, _ in
                guard asset.location == nil, let date = asset.creationDate,
                      !asset.mediaSubtypes.contains(.photoScreenshot) else { return }
                candidates.append(UnlocatedAsset(id: asset.localIdentifier, date: date))
            }
            return candidates
        }.value

        return rankedSuggestions(unlocated, known: known, limit: limit)
    }

    #if DEBUG || BENCH
    /// Deterministic benchmark seam for the matching/ranking work after PhotoKit enumeration.
    /// This never reads or mutates the Photos library.
    static func suggestionsForTesting(candidateDates: [(id: String, date: Date)],
                                      from records: [PhotoSearchRecord], limit: Int = 100)
        -> [PhotoLocationSuggestion] {
        let known = knownLocations(from: records)
        let candidates = candidateDates.map { UnlocatedAsset(id: $0.id, date: $0.date) }
        return rankedSuggestions(candidates, known: known, limit: limit)
    }
    #endif

    private static func knownLocations(from records: [PhotoSearchRecord]) -> [DatedLocation] {
        records.compactMap { record -> DatedLocation? in
            guard !record.isImmich, let date = record.meta.date else { return nil }
            return DatedLocation(date: date, latitude: record.meta.lat, longitude: record.meta.lon)
        }.sorted { $0.date < $1.date }
    }

    private static func rankedSuggestions(_ unlocated: [UnlocatedAsset], known: [DatedLocation],
                                          limit: Int) -> [PhotoLocationSuggestion] {
        guard !known.isEmpty else { return [] }
        let raw = Log.measure("photoExplorer.locationSuggestions") {
            unlocated.compactMap { candidate in suggestion(for: candidate, known: known) }
        }
        let sorted = raw.sorted {
            if $0.confidence != $1.confidence { return $0.confidence == .high }
            return $0.date > $1.date
        }
        Log.imports.info("Photo Explorer found \(sorted.count, privacy: .public) safe location suggestion(s)")
        return Array(sorted.prefix(limit))
    }

    static func apply(_ suggestion: PhotoLocationSuggestion) async throws {
        let fetch = PHAsset.fetchAssets(withLocalIdentifiers: [suggestion.assetID], options: nil)
        guard let asset = fetch.firstObject else { throw SuggestionError.photoUnavailable }
        let location = CLLocation(latitude: suggestion.latitude, longitude: suggestion.longitude)
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest(for: asset).location = location
        }

        let refreshed = PHAsset.fetchAssets(withLocalIdentifiers: [suggestion.assetID], options: nil)
        guard let updated = refreshed.firstObject,
              let meta = await PhotoMetadataStore.readMeta(for: updated) else {
            throw SuggestionError.couldNotIndex
        }
        PhotoMetadataStore.merge([suggestion.assetID: meta])
        ScannedAssetsStore.add([suggestion.assetID])
        PhotoSearchIndexStore.reset()
        await MainActor.run {
            NotificationCenter.default.post(name: .photoIndexDidChange, object: nil)
        }
        Log.imports.info("Applied one user-confirmed photo location suggestion")
    }

    private static func suggestion(for candidate: UnlocatedAsset, known: [DatedLocation])
        -> PhotoLocationSuggestion? {
        let insertion = lowerBound(candidate.date, in: known)
        let before = insertion > 0 ? known[insertion - 1] : nil
        let after = insertion < known.count ? known[insertion] : nil
        let sixHours: TimeInterval = 6 * 60 * 60
        let ninetyMinutes: TimeInterval = 90 * 60

        let latitude: Double
        let longitude: Double
        let support: Int
        let confidence: PhotoLocationSuggestion.Confidence
        if let before, let after,
           candidate.date.timeIntervalSince(before.date) <= sixHours,
           after.date.timeIntervalSince(candidate.date) <= sixHours,
           distanceKm(before, after) <= 50 {
            let whole = after.date.timeIntervalSince(before.date)
            let progress = whole > 0 ? candidate.date.timeIntervalSince(before.date) / whole : 0.5
            latitude = before.latitude + (after.latitude - before.latitude) * progress
            let longitudeDelta = normalizedLongitude(after.longitude - before.longitude)
            longitude = normalizedLongitude(before.longitude + longitudeDelta * progress)
            support = 2
            confidence = distanceKm(before, after) <= 10 ? .high : .likely
        } else if let nearest = [before, after].compactMap({ $0 }).min(by: {
            abs($0.date.timeIntervalSince(candidate.date)) < abs($1.date.timeIntervalSince(candidate.date))
        }), abs(nearest.date.timeIntervalSince(candidate.date)) <= ninetyMinutes {
            latitude = nearest.latitude
            longitude = nearest.longitude
            support = 1
            confidence = .likely
        } else {
            return nil
        }

        let gazetteer = GazetteerService.shared
        let city = gazetteer.nearestCity(lat: latitude, lon: longitude)
        let country = city?.countryISO2.map { PlaceNameLocalization.countryName(iso2: $0) }
        let place = [city?.name, country].compactMap { $0 }.joined(separator: ", ")
        return PhotoLocationSuggestion(assetID: candidate.id, date: candidate.date,
                                       latitude: latitude, longitude: longitude,
                                       placeName: place.isEmpty ? String(localized: "Suggested place") : place,
                                       supportingPhotoCount: support, confidence: confidence)
    }

    private static func lowerBound(_ date: Date, in values: [DatedLocation]) -> Int {
        var low = 0, high = values.count
        while low < high {
            let middle = (low + high) / 2
            if values[middle].date < date { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private static func distanceKm(_ lhs: DatedLocation, _ rhs: DatedLocation) -> Double {
        let dLat = (rhs.latitude - lhs.latitude) * .pi / 180
        let dLon = normalizedLongitude(rhs.longitude - lhs.longitude) * .pi / 180
        let meanLat = (lhs.latitude + rhs.latitude) / 2 * .pi / 180
        let x = dLon * cos(meanLat)
        return sqrt(x * x + dLat * dLat) * 6_371
    }

    private static func normalizedLongitude(_ value: Double) -> Double {
        var result = value
        while result > 180 { result -= 360 }
        while result < -180 { result += 360 }
        return result
    }
    #else
    static func suggestions(from records: [PhotoSearchRecord], limit: Int = 100) async
        -> [PhotoLocationSuggestion] { [] }
    #endif
}

private enum SuggestionError: LocalizedError {
    case photoUnavailable, couldNotIndex

    var errorDescription: String? {
        switch self {
        case .photoUnavailable: String(localized: "That photo is no longer available.")
        case .couldNotIndex: String(localized: "The location was saved, but Mapsake could not refresh the photo yet.")
        }
    }
}
