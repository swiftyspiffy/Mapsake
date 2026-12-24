//
//  MarksBench.swift
//  MapsakeBenchTests
//
//  MarkController benchmarks: the full reload + dedupe + code-cache rebuild that runs on every
//  mutation, and the photo-map derivation that rebuilds photo-sourced marks from the metadata
//  cache (the real large-library hot path).
//

import SwiftData
import XCTest
@testable import Mapsake

final class MarksBench: XCTestCase {

    /// Full reload (fetch + dedupe + rebuildCodeCaches) on a seeded store.
    func test_reload() {
        let sizes: [(BenchFixtures.Tier, Int)] = [(.small, 10), (.medium, 5)]
        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            let world = BenchWorld.seededMarks(tier: tier)
            XCTAssertGreaterThan(world.marks.countryCodes(status: .visited).count, 5)
            Bench.measure("marks.reload@\(tier.rawValue)", op: "marks.reload", tier: tier,
                          iterations: iterations, warmup: 1) {
                world.marks.reload()
            }
        }
    }

    /// Photo-mark derivation from the metadata cache: per-photo polygon binning + filters +
    /// min-count thresholds (the heavy inside of MarkController.rebuildPhotoMap). The stress
    /// tier is THE field case (an 82k-photo library froze launch); it only runs in the
    /// per-milestone stress flavor. Split cold/warm: cold resets the persisted
    /// GeoCellCache inside the measured body (the once-per-app-update rebuild); warm reuses it
    /// (every later filter change / Places-browser open). Seeds real app-container stores, so
    /// it resets them all.
    func test_rebuildPhotoMap_derive() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores,
                          "skipped on a real device: this scenario seeds/resets persistent app stores")
        let sizes: [(BenchFixtures.Tier, Int)] = [(.medium, 3), (.stress, 2)]
        // Geometry + gazetteer are warm by now (GeometryBench runs first alphabetically).
        CountryGeometryStore.shared.loadIfNeeded()
        CountryGeometryStore.shared.loadStatesIfNeeded()

        for (tier, iterations) in sizes where BenchTiers.includes(tier) {
            PhotoMetadataStore.reset()
            _ = PhotoMetadataStore.merge(BenchFixtures.photoMetadataPayload(tier: tier))
            defer { PhotoMetadataStore.reset() }
            GeoCellCache.reset()
            defer { GeoCellCache.reset() }

            var derived: ImportEngine.PhotoMarkDerivation?
            Bench.measure("marks.derivePhotoMarks.cold@\(tier.rawValue)", op: "import.rebuildPhotoMarks",
                          tier: tier, iterations: iterations, warmup: 0) {
                GeoCellCache.reset()   // every iteration pays the full cold derivation
                derived = ImportEngine.derivePhotoMarks()
            }
            let cold = try XCTUnwrap(derived, "cold derivation should produce a result")
            XCTAssertGreaterThan(cold.cachedAssetCount, tier.photoCount / 2)
            XCTAssertFalse(cold.filtered.isEmpty, "fixture photos should derive some places")

            // The last cold iteration persisted the cell cache; these runs reuse it.
            Bench.measure("marks.derivePhotoMarks.warm@\(tier.rawValue)", op: "import.rebuildPhotoMarks",
                          tier: tier, iterations: iterations, warmup: 1) {
                derived = ImportEngine.derivePhotoMarks()
            }
            let warm = try XCTUnwrap(derived, "warm derivation should produce a result")
            XCTAssertEqual(warm.filtered.count, cold.filtered.count,
                           "the cell cache must be semantically transparent")
        }
    }
}
