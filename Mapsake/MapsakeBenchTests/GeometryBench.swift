//
//  GeometryBench.swift
//  MapsakeBenchTests
//
//  CountryGeometryStore benchmarks: cold GeoJSON decode, Douglas-Peucker ring simplification,
//  and point-in-polygon hit testing. The quiet host skips the app's geometry prewarm, and no
//  earlier-alphabet bench class touches geometry, so test_0 really measures first touch.
//  Method names are numbered because XCTest runs them alphabetically.
//

import XCTest
import MapKit
@testable import Mapsake

final class GeometryBench: XCTestCase {

    /// Cold decode of countries-10m.geojson (~6.3MB) into rings (once per process).
    func test_0_countriesDecodeCold() {
        let result = Bench.measureCold("geometry.countries.decode.cold@medium",
                                       op: "gazetteer.countries.load") {
            CountryGeometryStore.shared.loadIfNeeded()
        }
        XCTAssertGreaterThan(result.median, 0)
        XCTAssertFalse(CountryGeometryStore.shared.rings(for: "FR").isEmpty, "France should have rings")
    }

    /// Cold decode of states-10m.geojson (~4.9MB, admin-1 polygons).
    func test_1_statesDecodeCold() {
        Bench.measureCold("geometry.states.decode.cold@medium", op: "gazetteer.states.load") {
            CountryGeometryStore.shared.loadStatesIfNeeded()
        }
    }

    /// Douglas-Peucker simplification for 60 marked countries (the Atlas overlay rebuild's
    /// geometry cost, measured uncached via the static simplifier).
    func test_2_overlayRings() {
        let store = CountryGeometryStore.shared
        store.loadIfNeeded()
        let codes = BenchFixtures.countryCodes(tier: .medium)
        let ringsByCode = codes.map { store.rings(for: $0) }.filter { !$0.isEmpty }
        XCTAssertGreaterThan(ringsByCode.count, 40, "most fixture countries should have geometry")
        Bench.measure("geometry.overlayRings@medium", tier: .medium, iterations: 15) {
            for rings in ringsByCode {
                _ = CountryGeometryStore.simplifyRings(rings, epsilon: CountryGeometryStore.overlaySimplifyEpsilon)
            }
        }
    }

    /// Point-in-polygon country attribution for photo-point batches (the per-photo region
    /// binning cost). Iterations are higher than the cost class suggests: this ray cast is
    /// memory-bandwidth-bound and wobbles with heap state, so a tight median needs more samples.
    func test_3_pointInPolygon_batch() {
        let store = CountryGeometryStore.shared
        store.loadIfNeeded()
        let sizes: [(BenchFixtures.Tier, Int, Int)] = [(.small, 1_000, 15), (.medium, 10_000, 7)]
        for (tier, count, iterations) in sizes where BenchTiers.includes(tier) {
            let points = Array(BenchFixtures.photoPoints(tier: tier).prefix(count))
            var hits = 0
            Bench.measure("geometry.pointInPolygon.batch@\(tier.rawValue)", tier: tier,
                          iterations: iterations, warmup: 1) {
                hits = 0
                for p in points {
                    if store.countryISO2Containing(lat: p.lat, lon: p.lon) != nil { hits += 1 }
                }
            }
            XCTAssertGreaterThan(hits, count / 2, "most fixture points should land in a country polygon")
        }
    }

    /// The Political Atlas style builds one world overlay from every simplified country ring.
    func test_4_politicalBordersBuild() {
        let store = CountryGeometryStore.shared
        store.loadIfNeeded()
        var overlay: PoliticalBordersOverlay?
        Bench.measure("atlas.politicalBorders@medium", op: "AtlasPoliticalBordersBuild",
                      tier: .medium, iterations: 3, warmup: 1) {
            let polygons = store.ringsByISO2.keys.sorted().flatMap { iso in
                store.overlayRings(iso2: iso).filter { $0.count > 2 }
                    .map { MKPolygon(coordinates: $0, count: $0.count) }
            }
            overlay = PoliticalBordersOverlay(polygons)
        }
        XCTAssertGreaterThan(overlay?.polygons.count ?? 0, 100)
    }
}
