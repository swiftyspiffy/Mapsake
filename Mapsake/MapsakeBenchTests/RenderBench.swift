//
//  RenderBench.swift
//  MapsakeBenchTests
//
//  Offscreen render benchmarks: the equirectangular globe texture rasterization
//  (GlobeTextureRenderer, the cost behind every SceneKit globe surface) and the
//  SunPosition math driving the day/night terminator and photo-light classification.
//

import UIKit
import XCTest
@testable import Mapsake

final class RenderBench: XCTestCase {

    /// Diffuse + emission texture render for a tier's visited-country set. Reduced sizes
    /// (the app renders 4096x2048) keep 3 iterations honest while exercising the same
    /// per-ring path building and Core Graphics fills.
    func test_globeTexture() {
        CountryGeometryStore.shared.loadIfNeeded()
        let accent = UIColor.systemOrange
        let sizes: [(BenchFixtures.Tier, CGFloat)] = [(.small, 1_024), (.medium, 2_048)]
        for (tier, width) in sizes where BenchTiers.includes(tier) {
            let visited = Set(BenchFixtures.countryCodes(tier: tier))
            let size = CGSize(width: width, height: width / 2)
            var textures: GlobeTextureRenderer.Textures?
            Bench.measure("render.globeTexture@\(tier.rawValue)", op: "globe.texture.render",
                          tier: tier, iterations: 3, warmup: 1) {
                textures = GlobeTextureRenderer.render(visited: visited, accent: accent, size: size)
            }
            XCTAssertEqual(textures?.diffuse.size.width, width,
                           "diffuse texture should match the requested width")
            XCTAssertEqual(textures?.emission.size.height, width / 2,
                           "emission texture should match the requested height")
        }
    }

    /// SunPosition subsolar + elevation math over a deterministic year of instants (the
    /// terminator update plus the photo day/night classification cost).
    func test_sunPosition() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        // 365 fixed instants spread across a year, at drifting times of day.
        let dates: [Date] = (0..<365).map {
            Date(timeIntervalSince1970: 1_700_000_000 + Double($0) * 86_400 + Double(($0 * 3_600) % 86_400))
        }
        var lastLat = 0.0
        var lastLon = 0.0
        var aboveHorizon = 0
        Bench.measure("render.sunPosition@\(tier.rawValue)", tier: tier, iterations: 50, batch: 100) {
            aboveHorizon = 0
            for date in dates {
                let sub = SunPosition.subsolar(at: date)
                lastLat = sub.lat
                lastLon = sub.lon
                if SunPosition.elevation(lat: sub.lat, lon: sub.lon, at: date) > 0 { aboveHorizon += 1 }
            }
        }
        XCTAssertLessThanOrEqual(abs(lastLat), 23.45, "subsolar latitude stays within the tropics")
        XCTAssertLessThanOrEqual(abs(lastLon), 180, "subsolar longitude stays normalized")
        XCTAssertEqual(aboveHorizon, dates.count, "the sun is always overhead at the subsolar point")
    }
}
