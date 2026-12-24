//
//  LocaleForensics.swift
//  Mapsake
//
//  "Why does this place exist on my map?" tooling. Given one of the user's marked places, it
//  finds the cached photos that resolve to it (the same gazetteer resolution the importer uses),
//  so a user can see exactly which photos caused a place to appear, inspect their metadata, and
//  fix it (exclude the place, or disable a contributing device).
//
//  Resolving every cached photo would be far too slow on a 100k+ library (each is a SQLite
//  nearest-city query), so candidates are bounding-box prefiltered around the selected place
//  first; only the survivors are resolved and matched exactly.
//

import Foundation
import CoreLocation
import OSLog

/// One photo that contributes to a marked place, with the metadata needed to judge it.
struct ContributingPhoto: Identifiable, Sendable {
    let assetID: String
    let meta: PhotoMeta
    var id: String { assetID }
}

/// The result of a forensic lookup.
struct LocaleForensicsResult {
    let mark: PlaceMark
    let photos: [ContributingPhoto]
    let candidatesScanned: Int
    let capped: Bool

    var deviceBreakdown: [(device: String, count: Int)] {
        var m: [String: Int] = [:]
        for p in photos { m[p.meta.device ?? PhotoMetadataStore.unknownDevice, default: 0] += 1 }
        return m.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
    }
    var dateRange: (Date, Date)? {
        let dates = photos.compactMap(\.meta.date)
        guard let lo = dates.min(), let hi = dates.max() else { return nil }
        return (lo, hi)
    }
    var withAltitude: Int { photos.filter { $0.meta.altitude != nil }.count }
    var withSpeed: Int { photos.filter { $0.meta.speed != nil }.count }
    var screenshots: Int { photos.filter { $0.meta.screenshot }.count }
    var edited: Int { photos.filter { $0.meta.edited }.count }
}

enum LocaleForensics {
    nonisolated static func resolvedCity(
        for kind: PlaceKind, latitude: Double, longitude: Double
    ) -> GazetteerPlace? {
        let gazetteer = GazetteerService.shared
        return kind == .city
            ? gazetteer.preferredPhotoCity(lat: latitude, lon: longitude)
            : gazetteer.nearestCity(lat: latitude, lon: longitude)
    }

    /// Deterministic, read-only prefilter shared by trip galleries and regression benchmarks.
    /// Date and geography filters run before the safety cap so an old lifetime library cannot
    /// crowd the requested trip occurrence out of the resolver queue.
    nonisolated static func scopedCandidates(
        _ cache: [String: PhotoMeta],
        coordinateBounds: (minLat: Double, maxLat: Double, minLon: Double, maxLon: Double)? = nil,
        from startDate: Date? = nil,
        through endDate: Date? = nil,
        maxResolve: Int = 12_000,
        calendar: Calendar = .current
    ) -> (candidates: [(id: String, meta: PhotoMeta)], capped: Bool) {
        let dateBounds: (lower: Date, upper: Date)? = {
            guard let startDate, let endDate else { return nil }
            let lower = calendar.startOfDay(for: min(startDate, endDate))
            let upperDay = calendar.startOfDay(for: max(startDate, endDate))
            let upper = calendar.date(byAdding: .day, value: 1, to: upperDay) ?? upperDay
            return (lower, upper)
        }()
        var candidates: [(id: String, meta: PhotoMeta)] = []
        candidates.reserveCapacity(min(cache.count, maxResolve + 1))
        for (id, meta) in cache {
            if let dateBounds {
                guard let date = meta.date,
                      date >= dateBounds.lower, date < dateBounds.upper else { continue }
            }
            if let coordinateBounds,
               !(meta.lat >= coordinateBounds.minLat && meta.lat <= coordinateBounds.maxLat
                 && meta.lon >= coordinateBounds.minLon && meta.lon <= coordinateBounds.maxLon) {
                continue
            }
            candidates.append((id, meta))
        }
        candidates.sort {
            let lhs = $0.meta.date ?? .distantPast
            let rhs = $1.meta.date ?? .distantPast
            return lhs == rhs ? $0.id < $1.id : lhs > rhs
        }
        let capped = candidates.count > maxResolve
        if capped { candidates = Array(candidates.prefix(maxResolve)) }
        return (candidates, capped)
    }

    /// Photos contributing to `mark`, found by resolving bbox-prefiltered candidates and matching
    /// the place at the mark's level. `maxResolve` caps how many candidates we run through the
    /// gazetteer (a pathological all-world bbox is truncated rather than hanging). The per-photo
    /// nearest-city resolution runs in a DETACHED task (the gazetteer is nonisolated and internally
    /// locked); only the bbox lookup stays on the main actor, so the UI never freezes.
    @MainActor
    static func contributors(
        to mark: PlaceMark,
        from startDate: Date? = nil,
        through endDate: Date? = nil,
        maxResolve: Int = 12_000
    ) async -> LocaleForensicsResult {
        let cache = PhotoMetadataStore.load()
        let kind = mark.kind
        let targetID = mark.gazetteerID ?? ""
        let targetISO = mark.countryISO2.map(normalizedISO2) ?? ""
        let regionCode = mark.regionCode

        // 1) Bounding box for the place, to cheaply prefilter the cache before any DB queries.
        let box = boundingBox(for: mark)

        // 2) Prefilter cached photos to the requested occurrence and box before applying the cap.
        // Trip galleries used to cap a lifetime of photos first, which could omit every photo from
        // a recent trip in a large country. The normal place-forensics call has no date scope.
        let scoped = scopedCandidates(
            cache, coordinateBounds: box, from: startDate, through: endDate,
            maxResolve: maxResolve)
        let candidates = scoped.candidates
        let capped = scoped.capped
        let scanned = candidates.count
        let toResolve = candidates

        // 3) Resolve each candidate off-main and keep the ones that match the mark at its level.
        var hits: [ContributingPhoto] = await Task.detached(priority: .userInitiated) {
            let gaz = GazetteerService.shared
            var out: [ContributingPhoto] = []
            for (id, m) in toResolve {
                if Task.isCancelled { break }
                // City photo marks are created with the metropolitan-aware resolver. Using the
                // strict nearest-town resolver here omitted district photos from galleries (for
                // example, a Rome trip could show only 25 of 45 indexed photos). Keep inspection
                // and trip-photo lookup on the exact same attribution path as photo import.
                let city = resolvedCity(
                    for: kind, latitude: m.lat, longitude: m.lon)
                guard let city else { continue }
                let iso = city.countryISO2.map(normalizedISO2) ?? ""
                let matches: Bool
                switch kind {
                case .country: matches = !targetID.isEmpty && (iso == normalizedISO2(targetID) || iso == targetISO)
                case .region: matches = city.regionCode == (regionCode ?? targetID)
                case .city: matches = city.rawID == targetID
                case .continent: matches = gaz.continentByISO2[iso] == targetID
                case .airport:
                    // Match the same tight airport radius the photo importer uses. The old country
                    // fallback made an airport gallery contain every photo in that country, which
                    // also made an airport-specific favorite meaningless.
                    matches = gaz.nearestAirport(lat: m.lat, lon: m.lon)?.rawID == targetID
                case .custom:
                    matches = !iso.isEmpty && iso == targetISO
                }
                if matches { out.append(ContributingPhoto(assetID: id, meta: m)) }
            }
            return out
        }.value
        hits.sort { ($0.meta.date ?? .distantPast) > ($1.meta.date ?? .distantPast) }
        Log.imports.info("Forensics: \(mark.name, privacy: .public) ← \(hits.count) of \(scanned) candidate photos")
        return LocaleForensicsResult(mark: mark, photos: hits, candidatesScanned: scanned, capped: capped)
    }

    /// A bounding box to prefilter candidates. Countries use the polygon bounds; finer places use
    /// the mark coordinate ± a margin; a continent returns nil (scan all, capped).
    @MainActor
    private static func boundingBox(for mark: PlaceMark) -> (minLat: Double, maxLat: Double, minLon: Double, maxLon: Double)? {
        let store = CountryGeometryStore.shared
        store.loadIfNeeded(); store.loadAnchorsIfNeeded()
        switch mark.kind {
        case .country:
            let iso = mark.countryISO2.map(normalizedISO2) ?? (mark.gazetteerID.map(normalizedISO2) ?? "")
            if let b = store.countryBounds[iso] { return (b.minLat - 1, b.maxLat + 1, b.minLon - 1, b.maxLon + 1) }
            return nil
        case .region:
            // Use the region's true polygon extent: a fixed margin around the centroid clips photos near
            // the edge of a large/elongated state (e.g. west-edge North Dakota, or all of Quebec), which
            // showed as a marked region with "no photos linked". Fall back to centroid + a wide margin
            // when the region has no polygon (the admin-1 coverage gaps), then country bounds.
            store.loadStatesIfNeeded(); store.loadStateAnchorsIfNeeded()
            if let code = mark.regionCode ?? mark.gazetteerID, let b = store.stateBounds[code] {
                return (b.minLat - 0.5, b.maxLat + 0.5, b.minLon - 0.5, b.maxLon + 0.5)
            }
            if let lat = mark.latitude, let lon = mark.longitude {
                return (lat - 6, lat + 6, lon - 6, lon + 6)
            }
            let iso = mark.countryISO2.map(normalizedISO2) ?? ""
            if let b = store.countryBounds[iso] { return (b.minLat - 1, b.maxLat + 1, b.minLon - 1, b.maxLon + 1) }
            return nil
        case .city, .airport, .custom:
            if let lat = mark.latitude, let lon = mark.longitude {
                return (lat - 1.5, lat + 1.5, lon - 1.5, lon + 1.5)
            }
            // No coordinate: fall back to the country bounds.
            let iso = mark.countryISO2.map(normalizedISO2) ?? ""
            if let b = store.countryBounds[iso] { return (b.minLat - 1, b.maxLat + 1, b.minLon - 1, b.maxLon + 1) }
            return nil
        case .continent:
            return nil
        }
    }

    /// A plain-text forensic report for sharing with the developer.
    static func report(_ r: LocaleForensicsResult) -> String {
        let df = Date.FormatStyle.dateTime.year().month().day().hour().minute()
        func dstr(_ d: Date?) -> String { d.map { $0.formatted(df) } ?? "—" }
        var out = ["--- locale forensics ---"]
        out.append("place: \(r.mark.name) [\(r.mark.kind.rawValue)] id=\(r.mark.gazetteerID ?? "—") iso=\(r.mark.countryISO2 ?? "—")")
        out.append("source: \(r.mark.source.rawValue)")
        out.append("contributing photos: \(r.photos.count) (of \(r.candidatesScanned) candidates\(r.capped ? ", capped" : ""))")
        if let (lo, hi) = r.dateRange { out.append("date range: \(dstr(lo)) to \(dstr(hi))") }
        out.append("with altitude: \(r.withAltitude), with speed: \(r.withSpeed), screenshots: \(r.screenshots), edited: \(r.edited)")
        out.append("devices:")
        for d in r.deviceBreakdown { out.append("  \(d.device): \(d.count)") }
        out.append("photos:")
        for p in r.photos.prefix(500) {
            let m = p.meta
            let flags = [m.screenshot ? "screenshot" : nil, m.edited ? "edited" : nil].compactMap { $0 }.joined(separator: ",")
            out.append("  \(p.assetID) | \(dstr(m.date)) | \(m.device ?? "unknown") | "
                       + "lat \(String(format: "%.4f", m.lat)) lon \(String(format: "%.4f", m.lon)) | "
                       + "alt \(m.altitude.map { String(Int($0)) } ?? "—")m | "
                       + "spd \(m.speed.map { String(format: "%.1f", $0) } ?? "—")m/s"
                       + (flags.isEmpty ? "" : " | \(flags)"))
        }
        if r.photos.count > 500 { out.append("  … and \(r.photos.count - 500) more") }
        return out.joined(separator: "\n")
    }
}
