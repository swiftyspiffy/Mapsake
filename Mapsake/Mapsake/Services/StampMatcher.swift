//
//  StampMatcher.swift
//  Mapsake
//
//  Turns OCR tokens from a passport stamp into ranked country candidates the user confirms.
//  Tuned for standardized EU / Schengen stamps (country code in a corner oval, a transport glyph,
//  a direction arrow, the port of entry in the local language, and a dd.mm.yy date), but degrades
//  gracefully to whatever it can read. Signals: 3-letter IATA airport codes (suggestions that also
//  yield a point of entry + "plane") -> bare 2-letter ISO country codes on their own line -> country
//  names (gazetteer + a curated endonym/alias table) -> city / port-of-entry names (prefix-tolerant,
//  so a local-language airport name resolves) -> dates. Conservative on purpose: a wrong guess is
//  worse than no guess, so the UI always lets the user confirm or fall back to the manual picker.
//

import Foundation
import CoreGraphics
import OSLog

enum StampEvidence: String, Codable, Hashable, Sendable {
    case airportCode, countryCode, countryName, pointOfEntry
}

/// A proposed country for a scanned stamp, with whatever extra context we could derive.
struct StampCandidate: Identifiable, Codable, Sendable {
    var id = UUID()
    let countryISO2: String
    let countryName: String
    var confidence: Double
    var pointOfEntry: GazetteerPlace?
    var method: EntryMethod?
    var matchedText: String
    var evidence: Set<StampEvidence>
}

/// The result of matching one stamp: ranked candidates plus a parsed date and the raw OCR text.
struct StampMatch: Codable, Sendable {
    var candidates: [StampCandidate]
    var date: Date?
    var rawText: String
}

/// The full place chain implied by a confirmed entry (country -> region -> city -> airport), each
/// optional. Shown on the confirm screen and marked as a group (each level cascades up via
/// `MarkController.ensureMarked`), so picking an airport records the region, city, and country too.
struct EntryChain: Sendable {
    var country: GazetteerPlace?
    var region: GazetteerPlace?
    var city: GazetteerPlace?
    var airport: GazetteerPlace?

    /// All known places, finest first, for marking + linking (country is always included).
    var places: [GazetteerPlace] { [airport, city, region, country].compactMap { $0 } }
    /// The most specific known place (links the stamp + names the entry point).
    var finest: GazetteerPlace? { airport ?? city ?? region ?? country }
}

enum StampMatcher {

    /// Curated endonyms / local-language country names + common stamp wordings that the gazetteer's
    /// English names + its own alias set don't cover. Keys are diacritic-folded + lowercased (see
    /// `fold`). Focused on the most-travelled countries rather than every script.
    static let stampAliases: [String: String] = [
        "espana": "ES", "espagne": "ES",
        "deutschland": "DE", "allemagne": "DE",
        "osterreich": "AT", "autriche": "AT",
        "schweiz": "CH", "suisse": "CH", "svizzera": "CH", "helvetia": "CH",
        "italia": "IT", "italie": "IT",
        "suomi": "FI",
        "magyarorszag": "HU", "magyar": "HU",
        "polska": "PL", "pologne": "PL",
        "ceska": "CZ", "cesko": "CZ", "ceskarepublika": "CZ",
        "hrvatska": "HR",
        "nederland": "NL", "pays bas": "NL",
        "belgique": "BE", "belgie": "BE",
        "sverige": "SE", "suede": "SE",
        "norge": "NO", "norvege": "NO",
        "danmark": "DK",
        "ellada": "GR", "hellas": "GR", "grece": "GR",
        "brasil": "BR", "bresil": "BR",
        "japon": "JP", "nippon": "JP", "nihon": "JP",
        "prathet thai": "TH", "ratchaanachak thai": "TH",
        "republique francaise": "FR", "france": "FR",
        "maroc": "MA", "al maghrib": "MA",
        "misr": "EG",
        "turkiye": "TR", "turkiyecumhuriyeti": "TR",
        "hrvatskarepublika": "HR",
        "shqiperia": "AL",
        "sak'art'velo": "GE", "sakartvelo": "GE",
        "island": "IS", "islande": "IS", "islandia": "IS",
    ]

    /// Local-language STEMS for "airport" (folded). When any appears in a token we infer the crossing was
    /// by plane and bias the port-of-entry resolution toward airports. EU stamps name the airport in the
    /// local language (e.g. Iceland's "KEFLAVIKURFLUGVOLLUR" = Keflavik + "flugvollur" = airport). Stems
    /// (not whole words) so an OCR misread of a faded stamp still matches ("flugvoli" -> "flugvol").
    static let airportStems: [String] = [
        "airport", "flugvol", "flughaf", "aeropuer", "aeropor", "luchthav", "lufthav", "flygplat",
        "lentoasem", "lotnisk", "aerodrom", "havaliman", "repuloter", "flugstod",
    ]

    /// Common stamp / control wordings that must never be resolved as a place name.
    static let poeStopWords: Set<String> = [
        "entry", "exit", "visa", "transit", "immigration", "control", "frontier", "border", "arrival",
        "departure", "admitted", "customs", "police", "entree", "sortie", "controle", "grenze",
        "einreise", "ausreise", "entrada", "salida", "ingresso", "uscita",
    ]

    static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Match a stamp's recognized tokens to candidate countries.
    static func match(tokens: [RecognizedToken]) -> StampMatch {
        let gaz = GazetteerService.shared
        let lines = tokens.map(\.text)
        let rawText = lines.joined(separator: "\n")

        // Accumulate candidates by ISO2, keeping the best signal per country.
        var byCountry: [String: StampCandidate] = [:]
        func consider(iso2: String, name: String?, confidence: Double, matched: String,
                      evidence: StampEvidence, poe: GazetteerPlace? = nil,
                      method: EntryMethod? = nil) {
            let iso = normalizedISO2(iso2)
            guard iso.count == 2 else { return }
            let display = name ?? gaz.countryName(forISO2: iso) ?? iso
            if var existing = byCountry[iso] {
                if existing.evidence.contains(evidence) {
                    if confidence > existing.confidence {
                        existing.confidence = confidence
                        existing.matchedText = matched
                    }
                } else {
                    // Independent clues reinforce each other without ever exceeding certainty.
                    existing.confidence = 1 - ((1 - existing.confidence) * (1 - confidence))
                    existing.evidence.insert(evidence)
                    if confidence >= 0.6 { existing.matchedText = matched }
                }
                if existing.pointOfEntry == nil, let poe { existing.pointOfEntry = poe }
                if existing.method == nil, let method { existing.method = method }
                byCountry[iso] = existing
            } else {
                byCountry[iso] = StampCandidate(countryISO2: iso, countryName: display, confidence: confidence,
                                                pointOfEntry: poe, method: method, matchedText: matched,
                                                evidence: [evidence])
            }
        }

        // Word stream for n-gram country-name matching (letters only).
        let wordTokens: [(word: String, confidence: Double)] = tokens.flatMap { token in
            token.text.split(whereSeparator: { !$0.isLetter }).compactMap { part in
                let word = String(part)
                return word.count >= 2 ? (word, Double(token.confidence)) : nil
            }
        }
        let words = wordTokens.map(\.word)
        let lowerWords = words.map { fold($0) }

        // 1) IATA airport codes: a 3-letter all-caps word that resolves to a real airport.
        for (w, ocrConfidence) in wordTokens
            where w.count == 3 && w.allSatisfy({ $0.isLetter && $0.isASCII }) {
            let code = w.uppercased()
            if let airport = gaz.airport(iata: code), let iso = airport.countryISO2 {
                // A random faded three-letter fragment often happens to be an IATA code. Keep it as
                // a useful suggestion, but require corroboration before automatic selection.
                consider(iso2: iso, name: nil, confidence: 0.62 * ocrConfidence,
                         matched: code, evidence: .airportCode, poe: airport, method: .plane)
            }
        }

        // 2) Bare 2-letter ISO country code on its OWN line: EU stamps put the arrival-country code in a
        // corner oval (e.g. "IS"). Isolation (a line that is exactly two letters) avoids matching the
        // many ISO codes that are also mid-sentence words. Low confidence; the user confirms.
        for token in tokens {
            let line = token.text
            let letters = fold(line).filter { $0.isLetter }
            if letters.count == 2, let c = gaz.country(iso2: letters.uppercased()) {
                consider(iso2: letters.uppercased(), name: c.name,
                         confidence: 0.45 * Double(token.confidence),
                         matched: letters.uppercased(), evidence: .countryCode)
            }
        }

        // 3) Country names: 1-3 word windows, gazetteer + endonym aliases.
        for n in 1...3 {
            guard words.count >= n else { continue }
            for i in 0...(words.count - n) {
                let phraseWords = Array(words[i..<(i + n)])
                let foldedJoined = lowerWords[i..<(i + n)].joined()           // "unitedkingdom"
                let foldedSpaced = lowerWords[i..<(i + n)].joined(separator: " ") // "united kingdom"
                let ocrConfidence = wordTokens[i..<(i + n)].map(\.confidence).min() ?? 0
                if let iso = stampAliases[foldedJoined] ?? stampAliases[foldedSpaced] {
                    consider(iso2: iso, name: nil, confidence: 0.92 * ocrConfidence,
                             matched: phraseWords.joined(separator: " "), evidence: .countryName)
                } else if let iso = gaz.countryISO2(forName: phraseWords.joined(separator: " ")) {
                    consider(iso2: iso, name: nil, confidence: 0.9 * ocrConfidence,
                             matched: phraseWords.joined(separator: " "), evidence: .countryName)
                }
            }
        }

        // 4) Did the stamp name an airport (in any language)? Then the crossing was by plane. Matched on
        // stems so a faded/misread local-language airport name ("...flugvoli") still counts.
        let viaAir = lowerWords.contains { lw in airportStems.contains { lw.contains($0) } }

        // 5) Port-of-entry resolution: resolve a city / airport name to its country, prefix-tolerant so
        // a local-language airport name ("KEFLAVIKURFLUGVOLLUR") matches its gazetteer city ("Keflavik").
        for (w, ocrConfidence) in wordTokens
            where fold(w).count >= 5 && !poeStopWords.contains(fold(w)) {
            if let hit = resolvePOE(w, gaz: gaz), let iso = hit.countryISO2 {
                let isAir = hit.kind == .airport
                consider(iso2: iso, name: nil,
                         confidence: (isAir ? 0.68 : 0.52) * ocrConfidence, matched: w,
                         evidence: .pointOfEntry, poe: hit,
                         method: (isAir || viaAir) ? .plane : nil)
            }
        }

        // 6) If we know it was a flight, default plane on any candidate that still lacks a method.
        if viaAir {
            for key in byCountry.keys where byCountry[key]?.method == nil {
                byCountry[key]?.method = .plane
            }
        }

        let ranked = byCountry.values.sorted {
            $0.confidence != $1.confidence ? $0.confidence > $1.confidence : $0.countryName < $1.countryName
        }
        let date = parseEuropeanDate(in: rawText) ?? parseDate(in: rawText)
        Log.stamps.info("Stamp match: \(ranked.count, privacy: .public) candidate(s), air \(viaAir, privacy: .public), date \(date != nil ? "found" : "none", privacy: .public)")
        return StampMatch(candidates: Array(ranked.prefix(5)), date: date, rawText: rawText)
    }

    /// A country is selected automatically only when the OCR is strong and unambiguous. Exact
    /// country wording can stand alone; airport/city/code clues must agree across signal families.
    static func automaticCountryISO2(in match: StampMatch) -> String? {
        guard let first = match.candidates.first, first.confidence >= 0.82 else { return nil }
        let runnerUp = match.candidates.dropFirst().first?.confidence ?? 0
        guard first.confidence - runnerUp >= 0.15 else { return nil }
        let strongCountryName = first.evidence.contains(.countryName)
        guard strongCountryName || first.evidence.count >= 2 else { return nil }
        return first.countryISO2
    }

    /// Build the country -> region -> city -> airport chain implied by the selected country + point of
    /// entry. From a city we read its admin-1 region (and, when arriving by plane, the nearest airport);
    /// from an airport we read the nearest city + its region. Used by the confirm screen to show the full
    /// deduced location and to mark every level.
    static func resolveChain(iso2: String, poe: GazetteerPlace?, byPlane: Bool) -> EntryChain {
        let gaz = GazetteerService.shared
        var chain = EntryChain()
        chain.country = gaz.country(iso2: iso2)
        guard let poe else { return chain }
        switch poe.kind {
        case .airport:
            chain.airport = poe
            if let lat = poe.latitude, let lon = poe.longitude,
               let city = gaz.nearestCity(lat: lat, lon: lon, inCountry: normalizedISO2(iso2)) {
                chain.city = city
                chain.region = city.regionCode.flatMap { gaz.region(code: $0) }
            }
        case .city:
            chain.city = poe
            chain.region = poe.regionCode.flatMap { gaz.region(code: $0) }
            if byPlane, let lat = poe.latitude, let lon = poe.longitude {
                chain.airport = gaz.nearestAirport(lat: lat, lon: lon, withinKm: 30)
            }
        case .region:
            chain.region = poe
        default:
            break
        }
        return chain
    }

    /// Resolve an OCR word to a gazetteer city / airport, tolerating local-language elaborations. The
    /// FTS index is prefix-matched, so for a long compound word we also try its leading 6-8 chars and
    /// accept a place whose (folded) name is a substantial prefix of the word (Keflavik <- Keflavikur...).
    private static func resolvePOE(_ word: String, gaz: GazetteerService) -> GazetteerPlace? {
        let fw = fold(word)
        guard fw.count >= 5 else { return nil }
        var queries = [word]
        if word.count >= 9 { queries.append(String(word.prefix(8))) }
        if word.count >= 7 { queries.append(String(word.prefix(6))) }
        for q in queries {
            for hit in gaz.search(q, limit: 8) where (hit.kind == .city || hit.kind == .airport) && hit.countryISO2 != nil {
                let hn = fold(hit.name)
                if hn == fw { return hit }
                if hn.count >= 5 && fw.hasPrefix(hn) && fw.count - hn.count >= 3 { return hit }
            }
        }
        return nil
    }

    /// Parse a European day-first numeric date (dd.mm.yy / dd-mm-yyyy / dd/mm/yy), preferred over
    /// NSDataDetector for the dotted format EU stamps use (which a US locale would read month-first).
    /// Bounded to a sane passport range so a misread number doesn't become a date in the year 0204.
    private static func parseEuropeanDate(in text: String) -> Date? {
        guard let re = try? NSRegularExpression(pattern: #"(\d{1,2})[.\-/](\d{1,2})[.\-/](\d{2,4})"#) else { return nil }
        let ns = text as NSString
        let cal = Calendar(identifier: .gregorian)
        let now = Date()
        let currentYY = cal.component(.year, from: now) % 100
        let latest = cal.date(byAdding: .day, value: 2, to: now) ?? now
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let day = Int(ns.substring(with: m.range(at: 1))) ?? 0
            let month = Int(ns.substring(with: m.range(at: 2))) ?? 0
            var year = Int(ns.substring(with: m.range(at: 3))) ?? 0
            guard (1...31).contains(day), (1...12).contains(month) else { continue }
            if year < 100 { year += (year <= currentYY + 1) ? 2000 : 1900 }
            guard year >= 1950,
                  let d = cal.date(from: DateComponents(year: year, month: month, day: day)),
                  d <= latest else { continue }
            return d
        }
        return nil
    }

    /// Extract the most plausible date from the OCR text via NSDataDetector, restricted to a sane
    /// passport range so a misread number doesn't become a date in the year 0204.
    private static func parseDate(in text: String) -> Date? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let cal = Calendar(identifier: .gregorian)
        let now = Date()
        let earliest = cal.date(from: DateComponents(year: 1950)) ?? .distantPast
        let latest = cal.date(byAdding: .day, value: 2, to: now) ?? now
        var best: Date?
        detector.enumerateMatches(in: text, options: [], range: range) { result, _, _ in
            guard let d = result?.date, d >= earliest, d <= latest else { return }
            if best == nil { best = d }
        }
        return best
    }
}
