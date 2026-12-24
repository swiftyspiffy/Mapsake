//
//  CountryDiagnostics.swift
//  Mapsake
//
//  Builds the opt-in "why is each country (not) showing?" diagnostic for a feedback report. For every
//  cached photo it records the METADATA ONLY (coordinates, date, capture device, GPS altitude/speed,
//  screenshot/edited flags) — never the image — binned into the country the IMPORTER would resolve it to
//  (nearest gazetteer city, so the buckets match how places were actually marked), plus whether each
//  photo passes the current Record photo-filters and, if not, WHY. Each country also carries its marks
//  (with source) and blacklist/threshold state. So the developer can answer questions like:
//   • "Why is Belarus showing visited?"            -> the marks + the photos (coords/device/date) there
//   • "I visited Svalbard but it's not showing"    -> photos there, or none, or all filtered out
//   • "I took photos in Venezuela with an iPhone 13 but it's not showing" -> that country's photos by
//                                                     device + the filter reason each was dropped
//
//  Heavy (point-in-polygon over the whole cache) — call OFF the main thread. `marks` is a snapshot
//  taken on the main actor. iOS / iPadOS / Mac Catalyst (main app) only.
//

import Foundation
import OSLog

nonisolated enum CountryDiagnostics {
    /// A Sendable snapshot of one mark, taken on the main actor and passed into the off-main build.
    struct MarkInfo: Sendable {
        let iso2: String        // normalized country ISO2 this mark rolls up to
        let kind: String        // country / region / city / airport
        let status: String      // visited / lived / next
        let source: String      // photo / imported / manual
        let name: String
        let start: Date?
        let end: Date?
    }

    /// Cap the per-country photo list so a home country with tens of thousands of photos doesn't bloat
    /// the file; the surprising countries the diagnostic is for have only a handful.
    private static let maxPhotosPerCountry = 1000
    private static let maxUnresolved = 1000

    static func snapshotJSON(marks: [MarkInfo]) -> String {
        let cache = PhotoMetadataStore.load()
        let gaz = GazetteerService.shared

        // Current Record photo-filters (mirrors PhotoMetadataStore.filteredSpots exactly).
        let disabled = RecordSettings.disabledDevices
        let altOn = RecordSettings.altitudeEnabled, maxAlt = RecordSettings.maxAltitudeMeters
        let spdOn = RecordSettings.speedEnabled, maxSpd = RecordSettings.maxSpeedMetersPerSec
        let exScreens = RecordSettings.excludeScreenshots, exEdited = RecordSettings.excludeEdited
        let excluded = PhotoMetadataStore.excludedAssetIDs
        let blacklist = RecordSettings.blacklist
        let minCountry = RecordSettings.minCount(.country)

        /// nil = passes the filters; otherwise the reason it's dropped.
        func reason(_ id: String, _ m: PhotoMeta) -> String? {
            if excluded.contains(id) { return "manuallyExcluded" }
            if exScreens && m.screenshot { return "screenshot" }
            if exEdited && m.edited { return "edited" }
            if disabled.contains(m.device ?? PhotoMetadataStore.unknownDevice) { return "deviceDisabled" }
            if altOn, let a = m.altitude, a > maxAlt { return "altitudeTooHigh" }
            if spdOn, let s = m.speed, s > maxSpd { return "speedTooFast" }
            return nil
        }

        // Country per ~0.1deg cell, memoized. Resolve the SAME way the photo importer does — the nearest
        // gazetteer city's country (ImportEngine.resolve / nearestCity) — NOT raw point-in-polygon, so
        // the per-country buckets match how places were actually marked (correct at borders + enclaves,
        // and a too-remote photo with no nearby city resolves to nothing, exactly as the import sees it).
        var cellISO: [Int: String] = [:]
        func countryOf(_ m: PhotoMeta) -> String {
            let cell = Int((m.lat * 10).rounded()) * 100_000 + Int((m.lon * 10).rounded())
            if let v = cellISO[cell] { return v }
            let iso = gaz.nearestCity(lat: m.lat, lon: m.lon)?.countryISO2.map(normalizedISO2) ?? ""
            cellISO[cell] = iso
            return iso
        }

        let names = Locale(identifier: "en_US")
        func countryName(_ iso: String) -> String { names.localizedString(forRegionCode: iso) ?? iso }
        let iso = ISO8601DateFormatter()
        func dateStr(_ d: Date?) -> Any { d.map { iso.string(from: $0) } ?? NSNull() }
        func numOrNull(_ v: Double?) -> Any { v.map { ($0 * 100).rounded() / 100 } ?? NSNull() }

        // Marks grouped by the country they roll up to.
        var marksByCountry: [String: [MarkInfo]] = [:]
        for m in marks where !m.iso2.isEmpty { marksByCountry[m.iso2, default: []].append(m) }

        // Per-country aggregation.
        struct Bucket {
            var total = 0, passing = 0
            var reasons: [String: Int] = [:]
            var truncated = 0
            var photos: [[String: Any]] = []
        }
        var buckets: [String: Bucket] = [:]
        var unresolved: [[String: Any]] = []
        var unresolvedTotal = 0
        var located = 0

        for (id, m) in cache {
            let iso2 = countryOf(m)
            let why = reason(id, m)
            let row: [String: Any] = [
                "id": id,
                "source": id.hasPrefix("immich:") ? "immich" : "photos",
                "lat": (m.lat * 100000).rounded() / 100000,
                "lon": (m.lon * 100000).rounded() / 100000,
                "date": dateStr(m.date),
                "device": m.device ?? NSNull(),
                "altitude": numOrNull(m.altitude),
                "speed": numOrNull(m.speed),
                "screenshot": m.screenshot,
                "edited": m.edited,
                "passes": why == nil,
                "reason": why ?? NSNull(),
            ]
            if iso2.isEmpty {
                unresolvedTotal += 1
                if unresolved.count < maxUnresolved { unresolved.append(row) }
                continue
            }
            located += 1
            var b = buckets[iso2] ?? Bucket()
            b.total += 1
            if why == nil { b.passing += 1 } else { b.reasons[why!, default: 0] += 1 }
            if b.photos.count < maxPhotosPerCountry { b.photos.append(row) } else { b.truncated += 1 }
            buckets[iso2] = b
        }

        // Every country that has photos OR a mark.
        let isoSet = Set(buckets.keys).union(marksByCountry.keys)
        var countries: [[String: Any]] = []
        for iso2 in isoSet.sorted() {
            let b = buckets[iso2] ?? Bucket()
            let ms = marksByCountry[iso2] ?? []
            let markJSON: [[String: Any]] = ms.map {
                ["kind": $0.kind, "status": $0.status, "source": $0.source, "name": $0.name,
                 "start": dateStr($0.start), "end": dateStr($0.end)]
            }
            countries.append([
                "iso2": iso2,
                "name": countryName(iso2),
                "marked": !ms.isEmpty,
                "marks": markJSON,
                "blacklisted": blacklist["country:\(iso2)"] != nil,
                "photoTotal": b.total,
                "photoPassing": b.passing,
                "minCountryThreshold": minCountry,
                "passesThreshold": b.passing >= minCountry,
                "excludedBreakdown": b.reasons,
                "photos": b.photos,
                "photosTruncated": b.truncated,
            ])
        }

        let root: [String: Any] = [
            "schema": 1,
            "generatedAt": iso.string(from: Date()),
            "filters": [
                "altitudeEnabled": altOn, "maxAltitudeMeters": maxAlt,
                "speedEnabled": spdOn, "maxSpeedMetersPerSec": maxSpd,
                "excludeScreenshots": exScreens, "excludeEdited": exEdited,
                "disabledDevices": Array(disabled).sorted(),
                "minCountryPhotos": minCountry,
                "excludedAssetCount": excluded.count,
                "blacklistedPlaces": blacklist,
            ],
            "summary": [
                "cachedPhotos": cache.count,
                "locatedToCountry": located,
                "unresolved": unresolvedTotal,
                "countriesWithPhotos": buckets.count,
                "markedCountries": marksByCountry.keys.count,
            ],
            "countries": countries,
            "unresolvedPhotos": unresolved,
        ]

        guard JSONSerialization.isValidJSONObject(root),
              let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            Log.imports.error("Country diagnostics serialization failed")
            return "{\"schema\":1,\"error\":\"serialization failed\"}"
        }
        Log.imports.info("Country diagnostics built: \(data.count, privacy: .public) bytes, \(countries.count, privacy: .public) countries, \(cache.count, privacy: .public) photos")
        return str
    }
}
