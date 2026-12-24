//
//  DNABench.swift
//  MapsakeBenchTests
//
//  Travel DNA benchmark: the full TravelDNA.compute pipeline on a deterministic DNAInput
//  (habitat city-population lookups against the bundled gazetteer, pace/reach/climate math over
//  mark coordinates, the terrain altitude pass over the seeded photo metadata cache, archetype
//  matching, and evidence facts). The DEBUG fixture self-check (TravelDNA.runFixtureChecks) is
//  guarded #if DEBUG only and the Bench configuration compiles with BENCH, not DEBUG, so no
//  fixture-check scenario exists here.
//

import XCTest
@testable import Mapsake

final class DNABench: XCTestCase {

    /// The whole computation at medium scale: one cityPopulation SQLite query per marked city
    /// (habitat), haversine over every located mark (reach), pace/climate medians, the filtered
    /// photo-altitude pass (terrain), nearest-prototype matching, and fact building.
    /// Seeds the real PhotoMetadataStore cache (terrain reads it inside compute), so it resets
    /// it before and after.
    func test_compute() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores,
                          "skipped on a real device: this scenario seeds/resets persistent app stores")
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")

        PhotoMetadataStore.reset()
        _ = PhotoMetadataStore.merge(BenchFixtures.photoMetadataPayload(tier: tier))
        defer { PhotoMetadataStore.reset() }

        // Resolve real gazetteer city ids for the anchor cities once, at setup. Habitat queries
        // the city table by the same raw id a city PlaceMark stores (GazetteerPlace.rawID).
        let gaz = GazetteerService.shared
        let resolved = BenchFixtures.anchors.compactMap { anchor in
            gaz.search(anchor.city, limit: 10).first { $0.kind == .city }?.rawID
        }
        // Pin the workload: a gazetteer rebuild that resolves more/fewer anchor cities must not
        // silently change how much work dna.compute does (that would shift the baseline without
        // any code change). 30 of the 40 anchors must resolve; exactly 30 are used.
        try XCTSkipIf(resolved.count < 30, "gazetteer resolves too few anchor cities (\(resolved.count)/40)")
        let cityIDs = Array(resolved.prefix(30))
        XCTAssertTrue(cityIDs.contains { gaz.cityPopulation(id: $0) != nil },
                      "resolved city ids should carry populations")

        let input = makeInput(tier: tier, cityIDs: cityIDs)
        var computed: TravelDNAResult?
        Bench.measure("dna.compute@\(tier.rawValue)", tier: tier, iterations: 15) {
            computed = TravelDNA.compute(input)
        }

        let result = try XCTUnwrap(computed, "compute should produce a result")
        XCTAssertFalse(result.forming, "60 visited countries should be past the forming state")
        XCTAssertNotNil(result.primary, "compute should match an archetype")
        XCTAssertGreaterThanOrEqual(result.present.count, 5)
        XCTAssertTrue(result.present.contains(.terrain),
                      "seeded photo altitudes should enable the terrain axis")
        XCTAssertTrue(result.scores.allSatisfy { (0...1).contains($0) },
                      "trait scores must stay normalized")
        XCTAssertFalse(result.facts.isEmpty, "evidence facts should be produced")
    }

    /// A deterministic DNAInput at tier scale: real gazetteer city ids tiled to the tier's city
    /// count, fixture photo points standing in for located marks, home on the first anchor, and
    /// a fixed rarity so the path axis is exercised without the rarity pipeline.
    private func makeInput(tier: BenchFixtures.Tier, cityIDs: [String]) -> DNAInput {
        var input = DNAInput()
        input.cityGazetteerIDs = (0..<tier.cityCount).map { cityIDs[$0 % cityIDs.count] }
        input.daysPerCountry = (0..<tier.countryCount).map { Double(2 + ($0 * 7) % 30) }
        let markCount = tier.regionCount + tier.cityCount + tier.airportCount
        input.coordinates = BenchFixtures.photoPoints(tier: tier).prefix(markCount)
            .enumerated()
            .map { DNAInput.Coordinate(lat: $0.element.lat, lon: $0.element.lon, name: "Mark \($0.offset)") }
        input.livedCoordinates = input.coordinates.enumerated()
            .filter { $0.offset % 97 == 0 }
            .map { $0.element }
        let anchor = BenchFixtures.anchors[0]
        input.home = (lat: anchor.lat, lon: anchor.lon)
        input.rarity01 = 0.42
        input.rarityHighlight = (count: 7, tierName: "Rare")
        input.visitedCountries = BenchFixtures.countryCodes(tier: tier).count
        input.fingerprintBase = "bench"
        return input
    }
}
