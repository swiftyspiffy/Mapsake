//
//  PassportMRZParser.swift
//  Mapsake
//
//  Extracts a passport's identity-page fields from OCR. The machine-readable zone (MRZ, the two
//  "P<USA..." lines at the bottom, ICAO TD3) is standardized and OCR-friendly, so it is the reliable
//  source for document type, issuing country, passport number, nationality, date of birth, expiry, and
//  the holder's name. Place of birth and date of issue are NOT in the MRZ, so those are read best-effort
//  from the visually printed, labeled fields. Everything is editable on the review screen, so a partial
//  or imperfect read is never a dead end. All on-device; nothing leaves the phone.
//

import Foundation
import OSLog

/// Parsed identity-page fields. Every field optional: we surface whatever we could read with confidence.
struct PassportScanResult: Sendable {
    var docType: String?
    var issuingISO2: String?
    var passportNumber: String?
    var nationalityISO2: String?
    var surname: String?
    var givenNames: String?
    var dateOfBirth: Date?
    var dateOfExpiration: Date?
    var placeOfBirth: String?
    var dateOfIssue: Date?
    /// nil when no complete TD3 access fields were found; otherwise all three ICAO check digits.
    var mrzAccessChecksPassed: Bool?
    /// Exact 24-character BAC/PACE access key from checked TD3 fields. It remains in memory only
    /// until the NFC attempt ends and is never logged or persisted.
    var mrzAccessKey: String?

    var hasAnything: Bool {
        docType != nil || issuingISO2 != nil || passportNumber != nil || nationalityISO2 != nil ||
        surname != nil || givenNames != nil || dateOfBirth != nil || dateOfExpiration != nil ||
        placeOfBirth != nil || dateOfIssue != nil
    }
}

enum PassportMRZParser {

    static func parse(tokens: [RecognizedToken]) -> PassportScanResult {
        let lines = tokens.map(\.text)
        var result = PassportScanResult()

        // --- MRZ (the reliable structured source) ---
        if let mrz = findMRZ(in: lines) {
            parseMRZ(line1: mrz.0, line2: mrz.1, into: &result)
        }

        // --- Visual labeled fields the MRZ doesn't carry ---
        result.placeOfBirth = result.placeOfBirth ?? visualValue(after: placeOfBirthLabels, in: lines)
        if result.dateOfIssue == nil, let s = visualValue(after: issueLabels, in: lines) {
            result.dateOfIssue = parseVisualDate(s)
        }
        Log.stamps.info("Passport scan parsed (mrz \(result.passportNumber != nil ? "yes" : "no", privacy: .public), fields \(result.hasAnything ? "found" : "none", privacy: .public))")
        return result
    }

    // MARK: MRZ

    /// Reduce an OCR line to MRZ alphabet (A-Z, 0-9, <), uppercased, spaces dropped.
    private static func mrzClean(_ s: String) -> String {
        s.uppercased().unicodeScalars.reduce(into: "") { acc, u in
            let c = Character(u)
            if c.isLetter && c.isASCII { acc.append(c) }
            else if c.isNumber { acc.append(c) }
            else if c == "<" { acc.append(c) }
            else if c == " " { /* drop */ }
        }
    }

    /// Find the two TD3 MRZ lines: long, mostly MRZ-alphabet, the name line carrying "<<" and the data
    /// line carrying a 6-digit date run. Tolerant of OCR length drift and hole-punched characters.
    private static func findMRZ(in lines: [String]) -> (String, String)? {
        let candidates = lines.map(mrzClean).filter { $0.count >= 24 && $0.contains("<") }
        guard candidates.count >= 1 else { return nil }
        let nameLine = candidates.first { $0.contains("<<") }
        let dataLine = candidates.first { line in
            line != nameLine && rangeMatch(line, #"[0-9]{6}"#)
        }
        if let nameLine, let dataLine { return (nameLine, dataLine) }
        return nil
    }

    private static func parseMRZ(line1: String, line2: String, into r: inout PassportScanResult) {
        // Line 1: <type><type2><iso3 country><surname<<given<names...>
        if let m = firstMatch(line1, #"^([A-Z])[A-Z<]([A-Z]{3})(.*)$"#), m.count == 4 {
            if m[1] != "<" { r.docType = m[1] }
            r.issuingISO2 = CountryCodes.iso2(fromISO3: m[2]) ?? r.issuingISO2
            let nameField = m[3]
            let parts = nameField.components(separatedBy: "<<")
            if let first = parts.first { r.surname = mrzName(first) }
            if parts.count > 1 { r.givenNames = mrzName(parts[1]) }
        }

        // Line 2: <docNo(9)><check><nat iso3(3)><dob(6)><check><sex><expiry(6)>...
        if line2.count >= 27 {
            let numberField = slice(line2, 0, 9)
            let birthField = slice(line2, 13, 19)
            let expiryField = slice(line2, 21, 27)
            let num = numberField.replacingOccurrences(of: "<", with: "")
            if !num.isEmpty { r.passportNumber = num }
            let nat = slice(line2, 10, 13)
            if let iso2 = CountryCodes.iso2(fromISO3: nat) { r.nationalityISO2 = iso2 }
            r.dateOfBirth = r.dateOfBirth ?? mrzDate(birthField, kind: .birth)
            r.dateOfExpiration = r.dateOfExpiration ?? mrzDate(expiryField, kind: .expiry)
            if line2.count >= 28 {
                let numberCheck = slice(line2, 9, 10)
                let birthCheck = slice(line2, 19, 20)
                let expiryCheck = slice(line2, 27, 28)
                let checksPassed = numberCheck == PassportChipAccess.checkDigit(numberField)
                    && birthCheck == PassportChipAccess.checkDigit(birthField)
                    && expiryCheck == PassportChipAccess.checkDigit(expiryField)
                r.mrzAccessChecksPassed = checksPassed
                if checksPassed {
                    r.mrzAccessKey = numberField + numberCheck + birthField + birthCheck
                        + expiryField + expiryCheck
                }
            }
        }
        // Fallback when offsets were thrown off (e.g. hole-punched digits): pull the date groups directly.
        if r.dateOfBirth == nil || r.dateOfExpiration == nil {
            let groups = allMatches(line2, #"[0-9]{6}"#)
            if r.dateOfBirth == nil, groups.indices.contains(0) { r.dateOfBirth = mrzDate(groups[0], kind: .birth) }
            if r.dateOfExpiration == nil, groups.indices.contains(1) { r.dateOfExpiration = mrzDate(groups[1], kind: .expiry) }
        }
        if r.nationalityISO2 == nil, let nat = firstMatch(line2, #"[A-Z]{3}"#)?.first {
            r.nationalityISO2 = CountryCodes.iso2(fromISO3: nat)
        }
    }

    /// "EXAMPLE" / "TEST<USER" -> title-cased "Example" / "Test User".
    private static func mrzName(_ raw: String) -> String? {
        let words = raw.replacingOccurrences(of: "<", with: " ")
            .split(separator: " ").map { $0.capitalized }
        let joined = words.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return joined.isEmpty ? nil : joined
    }

    private enum DateKind { case birth, expiry }

    /// MRZ YYMMDD -> Date. No century in the MRZ, so a birth date that would be in the future rolls back to
    /// the 1900s; an expiry far in the future likewise (passports are valid at most ~10 years).
    private static func mrzDate(_ yymmdd: String, kind: DateKind) -> Date? {
        guard yymmdd.count == 6, yymmdd.allSatisfy(\.isNumber),
              let yy = Int(slice(yymmdd, 0, 2)), let mm = Int(slice(yymmdd, 2, 4)), let dd = Int(slice(yymmdd, 4, 6)),
              (1...12).contains(mm), (1...31).contains(dd) else { return nil }
        // Build in the local calendar (the app stores/displays local dates); forcing UTC here shifted the
        // displayed day by one in western time zones.
        let cal = Calendar(identifier: .gregorian)
        let currentYear = cal.component(.year, from: Date())
        var year = 2000 + yy
        switch kind {
        case .birth: if year > currentYear { year -= 100 }
        case .expiry: if year > currentYear + 15 { year -= 100 }
        }
        return cal.date(from: DateComponents(year: year, month: mm, day: dd))
    }

    // MARK: Visual labeled fields (place of birth, date of issue)

    private static let placeOfBirthLabels = ["place of birth", "lieu de naissance", "lugar de nacimiento"]
    private static let issueLabels = ["date of issue", "date de delivrance", "fecha de expedicion"]

    /// The value printed under a labeled field: find the label line and return the next non-label line.
    private static func visualValue(after labels: [String], in lines: [String]) -> String? {
        let folded = lines.map { $0.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current) }
        for (i, line) in folded.enumerated() where labels.contains(where: { line.contains($0) }) {
            for j in (i + 1)..<lines.count {
                let candidate = lines[j].trimmingCharacters(in: .whitespacesAndNewlines)
                let f = folded[j]
                // Skip another label line (the next field's caption).
                if isLabelLine(f) { continue }
                if !candidate.isEmpty { return candidate }
            }
        }
        return nil
    }

    private static func isLabelLine(_ folded: String) -> Bool {
        let markers = ["/", "nom", "apellidos", "prenoms", "nombres", "nationalit", "date of", "place of",
                       "lieu", "lugar", "naissance", "nacimiento", "delivrance", "expedicion", "expiration",
                       "caducidad", "endorsements", "mentions", "anotaciones", "authority", "autorite", "sexe"]
        return markers.contains { folded.contains($0) }
    }

    private static func parseVisualDate(_ s: String) -> Date? {
        let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let fmts = ["d MMM yyyy", "dd MMM yyyy", "d MMMM yyyy", "dd MMMM yyyy"]
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for f in fmts {
            df.dateFormat = f
            if let d = df.date(from: cleaned) { return d }
        }
        // Last resort: any date the system detector finds in the string.
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) {
            let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
            var found: Date?
            detector.enumerateMatches(in: cleaned, range: range) { res, _, _ in if found == nil { found = res?.date } }
            return found
        }
        return nil
    }

    // MARK: Small regex/string helpers

    private static func slice(_ s: String, _ from: Int, _ to: Int) -> String {
        guard from < s.count else { return "" }
        let start = s.index(s.startIndex, offsetBy: from)
        let end = s.index(s.startIndex, offsetBy: min(to, s.count))
        return String(s[start..<end])
    }

    private static func rangeMatch(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }

    /// First full-match capture groups (index 0 = whole match) for an anchored pattern.
    private static func firstMatch(_ s: String, _ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
    }

    /// All non-overlapping matches of a pattern.
    private static func allMatches(_ s: String, _ pattern: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }
}
