//
//  CountryFlag.swift
//  Mapsake
//
//  ISO2 → flag emoji via regional indicator symbols. (Renders on device; the
//  Simulator shows tofu boxes.) Alias codes that turn up in imported data are
//  canonicalized first, and anything that isn't a real 2-letter country falls back to a
//  neutral flag rather than the broken boxed-letter placeholders.
//

import Foundation
import UIKit

/// Canonicalize a country code so strays from imports line up with the gazetteer + flag emoji.
nonisolated func normalizedISO2(_ code: String) -> String {
    let up = code.uppercased()
    switch up {
    case "KS": return "XK"   // Kosovo
    case "UK": return "GB"   // United Kingdom
    default: return up
    }
}

nonisolated func countryFlag(_ iso2: String) -> String {
    let code = normalizedISO2(iso2)
    // Only a real 2-letter ISO code forms a flag. Anything else (a region id like "US.CA", a
    // city geonameid, or a code with no flag emoji) gets a neutral flag instead of boxed letters.
    guard code.count == 2, code.allSatisfy({ $0.isLetter && $0.isASCII }) else { return "🏳️" }
    let base: UInt32 = 127397
    var scalars = String.UnicodeScalarView()
    for v in code.unicodeScalars {
        if let s = UnicodeScalar(base + v.value) { scalars.append(s) }
    }
    return String(scalars)
}

/// Flat, scalable flag artwork for geometry clipping. The image catalog is intentionally separate
/// from the emoji path so the longstanding lightweight billboard remains the default.
@MainActor
func countryFlagImage(_ iso2: String) -> UIImage? {
    let code = normalizedISO2(iso2)
    guard code.count == 2 else { return nil }
    return UIImage(named: "country-flag-\(code)")
}
