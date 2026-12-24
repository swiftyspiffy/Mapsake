//
//  CanonicalPlaceResolver.swift
//  Mapsake
//
//  Read-only compatibility for older/manual rows that predate canonical gazetteer identifiers.
//  Resolution never rewrites a PlaceMark. Ambiguous matches remain unresolved.
//

import Foundation

enum CanonicalPlaceResolver {
    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var resolvedBySignature: [String: GazetteerPlace] = [:]
    nonisolated(unsafe) private static var unresolvedSignatures = Set<String>()

    static func place(for mark: PlaceMark) -> GazetteerPlace? {
        let gazetteer = GazetteerService.shared
        if let id = mark.gazetteerID, !id.isEmpty {
            // PlaceMark is intentionally a self-contained gazetteer snapshot. Reconstructing it
            // directly avoids both database work and any chance that a later bundled gazetteer
            // revision changes user-visible metadata during a read.
            return GazetteerPlace(from: mark)
        }
        guard let iso = canonicalCountryISO2(
            rawIdentifier: mark.countryISO2,
            fallbackName: mark.kind == .country ? mark.name : nil
        ) else { return nil }
        let signature = "\(mark.kind.rawValue)|\(iso)|\(fold(mark.name))"
        cacheLock.lock()
        if let cached = resolvedBySignature[signature] {
            cacheLock.unlock()
            return cached
        }
        if unresolvedSignatures.contains(signature) {
            cacheLock.unlock()
            return nil
        }
        cacheLock.unlock()

        let resolved: GazetteerPlace?
        if mark.kind == .country {
            resolved = gazetteer.country(iso2: iso)
        } else if mark.kind == .region {
            resolved = uniqueMatch(name: mark.name, kind: .region, iso: iso, gazetteer: gazetteer)
        } else if mark.kind == .city || mark.kind == .custom {
            resolved = gazetteer.cityNamed(mark.name, inCountry: iso)
                ?? uniqueMatch(name: mark.name, kind: .city, iso: iso, gazetteer: gazetteer)
        } else {
            resolved = nil
        }

        cacheLock.lock()
        if let resolved {
            resolvedBySignature[signature] = resolved
        } else {
            unresolvedSignatures.insert(signature)
        }
        cacheLock.unlock()
        return resolved
    }

    /// Stable identity for the physical place only. Unlike `placeIdentity`, this deliberately
    /// ignores lens and dates so read-only features can recognize a photo-derived Visited row as
    /// the same location as a manual Lived row without merging or rewriting either record.
    static func locationIdentity(_ mark: PlaceMark) -> String {
        "\(mark.kindRaw)|\(identityPlacePart(mark))"
    }

    static func placeIdentity(_ mark: PlaceMark, includeDates: Bool = true) -> String {
        let placePart = identityPlacePart(mark)
        let dates = includeDates
            ? "|\(mark.startDate?.timeIntervalSinceReferenceDate ?? -1)|\(mark.endDate?.timeIntervalSinceReferenceDate ?? -1)"
            : ""
        return "\(mark.kindRaw)|\(mark.statusRaw)|\(placePart)\(dates)"
    }

    private static func identityPlacePart(_ mark: PlaceMark) -> String {
        if let id = mark.gazetteerID, !id.isEmpty {
            return "g:\(id)"
        } else if let canonical = place(for: mark) {
            return "g:\(canonical.rawID)"
        } else {
            return "n:\(fold(mark.name))|\(mark.countryISO2.map(normalizedISO2(_:)) ?? "")|\(mark.regionCode ?? "")"
        }
    }

    static func effectiveCountryISO2(_ mark: PlaceMark) -> String? {
        canonicalCountryISO2(
            rawIdentifier: mark.countryISO2,
            fallbackName: mark.kind == .country ? mark.name : nil
        ) ?? place(for: mark)?.countryISO2.flatMap {
            canonicalCountryISO2(rawIdentifier: $0, fallbackName: nil)
        }
    }

    /// Resolve legacy rows whose `countryISO2` field contains a localized country name instead of
    /// an ISO code. Older imports could persist values such as "CROATIA", "Slowenien", or
    /// "Österreich" in that field. Presentation canonicalizes them without rewriting the user's
    /// record, so aliases collapse into the same country everywhere while backups remain exact.
    static func canonicalCountryISO2(
        rawIdentifier: String?, fallbackName: String?
    ) -> String? {
        let gazetteer = GazetteerService.shared
        if let rawIdentifier {
            let raw = rawIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { return nil }
            let normalized = normalizedISO2(raw)
            // Nearly every stored row already has a two-letter ISO identifier. Keep this hot path
            // allocation- and database-free; localized legacy names only need the slower lookup.
            if normalized.unicodeScalars.count == 2,
               normalized.unicodeScalars.allSatisfy({ (65...90).contains(Int($0.value)) }) {
                return normalized
            }
            if let resolved = gazetteer.countryISO2(forName: raw) {
                return normalizedISO2(resolved)
            }
        }
        if let fallbackName,
           let resolved = gazetteer.countryISO2(forName: fallbackName) {
            return normalizedISO2(resolved)
        }
        // Preserve an unresolved identifier in presentation instead of silently hiding a legacy
        // record. It will retain the neutral flag and remains available for export or correction.
        return rawIdentifier.map(normalizedISO2(_:)).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func effectiveRegionCode(_ mark: PlaceMark) -> String? {
        if let code = mark.regionCode, !code.isEmpty { return code }
        return place(for: mark)?.regionCode
    }

    private static func uniqueMatch(
        name: String, kind: PlaceKind, iso: String, gazetteer: GazetteerService
    ) -> GazetteerPlace? {
        let aliases: [String: String] = [
            "city|RS|belgrad": "Belgrade",
            "region|AT|salzburg": "State of Salzburg",
            "region|GR|zentralmakedonien": "Central Macedonia",
            "region|HR|zagreb": "Zagreb",
        ]
        let key = "\(kind.rawValue)|\(iso)|\(fold(name))"
        let query = aliases[key] ?? name
        let candidates = gazetteer.search(query, limit: 80).filter {
            $0.kind == kind && $0.countryISO2.map(normalizedISO2(_:)) == iso
        }
        let exact = candidates.filter { fold($0.name) == fold(query) }
        if exact.count == 1 { return exact[0] }
        return candidates.count == 1 ? candidates[0] : nil
    }

    private static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
