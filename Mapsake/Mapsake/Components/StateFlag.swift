//
//  StateFlag.swift
//  Mapsake
//
//  Region id (e.g. "US.CA") -> a bundled state/province flag image, styled with a gentle wave so it
//  reads like a flag (curved top + bottom edges, a soft ripple sheen) instead of a hard rectangle,
//  echoing the look of the country flag emoji. Flags live in Flags.xcassets under sanitized names
//  (the dot becomes a dash: "US-CA"), and cover only regions that have an official flag (US + Canada
//  + Mexico + major Europe), so this returns nil for the rest (the caller draws nothing there).
//  Unlike the country flag emoji, these are real raster images, so they render in the Simulator too.
//  The catalog is bundled only in the main app, so the App Clip / tvOS get nil for every region.
//

import UIKit
import CoreLocation

/// Memoized region-flag lookups (including misses) so map redraws don't hammer the asset catalog or
/// re-render the wave. The stored image is the styled (waved) version, shared by the globe + flat map.
private final class StateFlagCache: @unchecked Sendable {
    static let shared = StateFlagCache()
    /// NSCache so the ~220 full-size waved flags (tens of MB when all materialized) auto-evict
    /// under memory pressure; an evicted flag just re-renders its wave on the next draw.
    private let images = NSCache<NSString, UIImage>()
    /// Regions with no flag art (string set, tiny) so misses stay memoized separately.
    private var misses: Set<String> = []
    private let lock = NSLock()

    func image(_ code: String) -> UIImage? {
        if let hit = images.object(forKey: code as NSString) { return hit }
        lock.lock()
        if misses.contains(code) { lock.unlock(); return nil }
        lock.unlock()
        let raw = UIImage(named: code.replacingOccurrences(of: ".", with: "-"))
        guard let styled = raw.map({ Self.waved($0) }) else {
            lock.lock(); misses.insert(code); lock.unlock()
            return nil
        }
        images.setObject(styled, forKey: code as NSString)
        return styled
    }

    /// Render a flag image with a subtle waving-flag effect: each vertical strip is shifted up/down
    /// along a sine curve (so the top + bottom edges curve and the stripes ripple), with a soft
    /// light/shadow sheen on the crests + troughs for a touch of depth. Transparent padding is added
    /// above + below so the wave isn't clipped; the result is cached, so this runs once per flag.
    private static func waved(_ image: UIImage) -> UIImage {
        let w = max(image.size.width, 1), h = max(image.size.height, 1)
        let amp = h * 0.06                 // wave height (6% of the flag) -> a gentle ripple
        let pad = amp + 1
        let outSize = CGSize(width: w, height: h + pad * 2)
        let fmt = UIGraphicsImageRendererFormat.preferred()
        fmt.opaque = false
        fmt.scale = image.scale
        return UIGraphicsImageRenderer(size: outSize, format: fmt).image { rctx in
            let cg = rctx.cgContext
            let strips = 48
            let stripW = w / CGFloat(strips)
            for i in 0..<strips {
                let x = CGFloat(i) * stripW
                let dy = sin((x / w) * .pi * 2 * 1.25) * amp        // ~1.25 waves across the flag
                let column = CGRect(x: x, y: 0, width: stripW + 1, height: outSize.height)
                cg.saveGState()
                cg.clip(to: column)
                image.draw(in: CGRect(x: 0, y: pad + dy, width: w, height: h))
                // Sheen: lighten raised strips (crests), darken dipped ones (troughs), clipped to the flag.
                let sheen = -dy / amp                                // +1 at a crest, -1 in a trough
                let tint: UIColor = sheen >= 0 ? .white : .black
                cg.setFillColor(tint.withAlphaComponent(0.14 * min(1, abs(sheen))).cgColor)
                cg.fill(CGRect(x: x, y: pad + dy, width: stripW + 1, height: h))
                cg.restoreGState()
            }
        }
    }
}

/// The styled (waved) flag image for a region id like "US.CA", or nil if that region has no flag art.
func stateFlagImage(_ regionCode: String) -> UIImage? {
    StateFlagCache.shared.image(regionCode)
}

/// Unwarped subdivision artwork for boundary fills. The waved variant remains reserved for small
/// floating annotations, where its extra depth reads cleanly.
func stateFlatFlagImage(_ regionCode: String) -> UIImage? {
    UIImage(named: regionCode.replacingOccurrences(of: ".", with: "-"))
}

/// Whether any state-flag art is bundled at all (false in the App Clip / tvOS, which omit the
/// catalog). Lets a caller skip all the per-region anchor work when nothing could render.
var stateFlagsAvailable: Bool { stateFlagImage("US.CA") != nil }

/// Great-circle angular separation between two coordinates, in degrees. Used to thin out region
/// flags on the globe (which has no flat-map-style pixel collision test) so dense clusters like the
/// US states don't stack: place the largest regions first and skip any within a small angle of one.
func greatCircleDegrees(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
    let la1 = a.latitude * .pi / 180, la2 = b.latitude * .pi / 180
    let dLat = la2 - la1, dLon = (b.longitude - a.longitude) * .pi / 180
    let hav = sin(dLat / 2) * sin(dLat / 2) + cos(la1) * cos(la2) * sin(dLon / 2) * sin(dLon / 2)
    return 2 * asin(min(1, sqrt(hav))) * 180 / .pi
}
