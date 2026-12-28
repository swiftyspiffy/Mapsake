//
//  ConstellationEngineBench.swift
//  MapsakeBenchTests
//
//  Constellation engine benchmarks: the full thread pipeline (aggregates, multi-signal gate,
//  scoring, greedy merge, layout) over a deterministic synthetic index, the force-directed 3D
//  layout alone, and the index JSON codec (save + decode) round trip. The Debug-only
//  ConstellationFixtures.makeEngineFixture() is not compiled in the Bench configuration, so
//  this file builds its own scaled Input the same way: motif pair groups with near-identical
//  768-dim prints (the real Vision print size) plus filler places that dilute the baselines.
//

import XCTest
@testable import Mapsake

final class ConstellationEngineBench: XCTestCase {

    // MARK: Shared deterministic engine input (built once per process)

    private static var cachedInput: ConstellationEngine.Input?

    private static func engineInput() -> ConstellationEngine.Input {
        if let cachedInput { return cachedInput }
        let input = makeEngineInput()
        cachedInput = input
        return input
    }

    /// Mirrors the shape of ConstellationFixtures.makeEngineFixture(), scaled to a medium
    /// library: 42 motif pair groups (two far-apart anchor places sharing a distinctive motif
    /// label and a near-identical print direction, so V and S both clear) plus 66 filler places
    /// (a non-motif label and mutually near-orthogonal prints, so they only dilute the
    /// asset-weighted baselines the lifts divide by). 150 places, 24 assets each, 3,600 assets.
    private static func makeEngineInput() -> ConstellationEngine.Input {
        let dim = 768
        let groupCount = 42
        let fillerCount = 66
        let assetsPerPlace = 24
        let day: TimeInterval = 86_400
        var rng = BenchFixtures.SplitMix64(seed: 0xC0_57E1)

        func normalized(_ values: [Float]) -> [Float] {
            let norm = max(1e-6, values.reduce(0) { $0 + $1 * $1 }.squareRoot())
            return values.map { $0 / norm }
        }
        func unitVector() -> [Float] {
            normalized((0..<dim).map { _ in Float(rng.signedUnit()) })
        }
        func perturbed(_ base: [Float]) -> [Float] {
            let amp = Float(0.1) / Float(dim).squareRoot()
            return normalized(base.map { $0 + Float(rng.signedUnit()) * amp })
        }

        // One representative raw Vision label per motif (byLabel maps it straight back).
        let motifLabels = ConstellationMotif.allCases.map { $0.labelIDs[0] }
        var places: [String: ConstellationPlace] = [:]
        var assets: [String: ConstellationIndex.IndexedAsset] = [:]
        var prints: [String: [Float]] = [:]

        for g in 0..<groupCount {
            let base = unitVector()
            let printA = perturbed(base)
            let printB = perturbed(base)
            let label = motifLabels[g % motifLabels.count]
            let light: LightClass = g % 3 == 0 ? .blueHour : .day
            for p in 0..<2 {
                let a = BenchFixtures.anchors[(g + p * 17) % BenchFixtures.anchors.count]
                let placeKey = "bench:eng-g\(g)-p\(p)"
                places[placeKey] = ConstellationPlace(key: placeKey, name: "\(a.city) G\(g)",
                                                      countryISO2: a.iso2, lat: a.lat, lon: a.lon)
                for i in 0..<assetsPerPlace {
                    let key = "bench-eng-g\(g)-p\(p)-\(i)"
                    let dayOffset: Double = Double((g * 11 + p * 5 + i * 37) % 1_460)
                    let date = Date(timeIntervalSince1970: 1_580_000_000 + dayOffset * day)
                    let labels: [ConstellationIndex.LabelHit] = [
                        ConstellationIndex.LabelHit(id: label, c: 0.8),
                        ConstellationIndex.LabelHit(id: "texture_bench", c: 0.4),
                    ]
                    let palette: [UInt32] = [0x336699, 0x224466, 0x112233]
                    assets[key] = ConstellationIndex.IndexedAsset(
                        placeKey: placeKey, date: date, labels: labels,
                        palette: palette, light: light, hasPrint: true)
                    prints[key] = i % 2 == 0 ? printA : printB
                }
            }
        }
        for f in 0..<fillerCount {
            let a = BenchFixtures.anchors[f % BenchFixtures.anchors.count]
            let placeKey = "bench:eng-fill\(f)"
            places[placeKey] = ConstellationPlace(key: placeKey, name: "Filler \(f)",
                                                  countryISO2: a.iso2,
                                                  lat: a.lat + Double(f / BenchFixtures.anchors.count + 1) * 1.7,
                                                  lon: a.lon - 1.1)
            let base = unitVector()
            let printA = perturbed(base)
            let printB = perturbed(base)
            for i in 0..<assetsPerPlace {
                let key = "bench-eng-fill\(f)-\(i)"
                let undated = i % 6 == 5
                let dayOffset: Double = Double((f * 13 + i * 41) % 1_460)
                let date: Date? = undated ? nil : Date(timeIntervalSince1970: 1_580_000_000 + dayOffset * day)
                let labels: [ConstellationIndex.LabelHit] = [
                    ConstellationIndex.LabelHit(id: "texture_bench", c: 0.8),
                ]
                let palette: [UInt32] = [0x445566]
                assets[key] = ConstellationIndex.IndexedAsset(
                    placeKey: placeKey, date: date, labels: labels, palette: palette,
                    light: undated ? .unknown : .day, hasPrint: true)
                prints[key] = i % 2 == 0 ? printA : printB
            }
        }
        let printTable = prints
        return ConstellationEngine.Input(assets: assets, places: places,
                                         loadPrint: { printTable[$0] })
    }

    // MARK: Scenarios

    func testCheckpointsResumeAndCompactWithoutRestoringRemovedAssets() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores)
        ConstellationIndex.reset()
        defer { ConstellationIndex.reset() }
        let place = ConstellationPlace(key: "city:1", name: "Example", countryISO2: "US", lat: 1, lon: 2)
        func commit(_ id: String, _ light: LightClass) {
            let asset = ConstellationIndex.IndexedAsset(placeKey: place.key, date: nil, labels: [],
                                                         palette: [], light: light, hasPrint: false)
            ConstellationIndex.merge(assets: [id: asset], places: [place.key: place],
                                     printRevision: 1, asCheckpoint: true)
        }
        let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                    appropriateFor: nil, create: true)
            .appendingPathComponent("constellation")
        let snapshot = directory.appendingPathComponent("index.json")
        let batches = directory.appendingPathComponent("batches")
        commit("first", .day)
        let original = try Data(contentsOf: snapshot)
        commit("second", .night)
        commit("second", .blueHour)
        XCTAssertEqual(try Data(contentsOf: snapshot), original)

        ConstellationIndex.releaseMemoryCaches()
        XCTAssertEqual(ConstellationIndex.indexedAssetKeys(currentPrintRevision: 1), ["first", "second"])
        XCTAssertEqual(ConstellationIndex.loadAssets()["second"]?.light, .blueHour)
        XCTAssertEqual(ConstellationIndex.loadPlaces()[place.key], place)
        let files = try FileManager.default.contentsOfDirectory(at: batches, includingPropertiesForKeys: nil)
        let leftovers = try files.map { ($0, try Data(contentsOf: $0)) }
        ConstellationIndex.remove(["second"])
        // Simulate termination after replacing the snapshot, before retiring its batches.
        try FileManager.default.createDirectory(at: batches, withIntermediateDirectories: true)
        for (url, data) in leftovers { try data.write(to: url) }
        ConstellationIndex.releaseMemoryCaches()
        XCTAssertEqual(ConstellationIndex.indexedAssetKeys(currentPrintRevision: 1), ["first"])

        commit("third", .day)
        ConstellationIndex.compact()
        ConstellationIndex.releaseMemoryCaches()
        XCTAssertFalse(FileManager.default.fileExists(atPath: batches.path))
        XCTAssertEqual(ConstellationIndex.indexedAssetKeys(currentPrintRevision: 1), ["first", "third"])

        commit("fourth", .day)
        ConstellationIndex.writePrint([1, 2], for: "first", revision: 1)
        ConstellationIndex.prepareForExtraction(printRevision: 2)
        ConstellationIndex.releaseMemoryCaches()
        XCTAssertTrue(ConstellationIndex.loadAssets().isEmpty)
        XCTAssertNil(ConstellationIndex.printVector(for: "first"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: batches.path))
    }

    /// The index codec round trip: merge (encode + atomic write) and cold decode of a synthetic
    /// medium index through the real on-disk store, so the file is reset before and after.
    func test_codec() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores,
                          "skipped on a real device: this scenario seeds/resets persistent app stores")
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let input = Self.engineInput()

        ConstellationIndex.reset()
        defer { ConstellationIndex.reset() }

        Bench.measure("constellation.codec.save@\(tier.rawValue)", op: "constellation.index.save",
                      tier: tier, iterations: 10) {
            ConstellationIndex.merge(assets: input.assets, places: input.places, printRevision: 1)
        }

        var decodedAssets = 0
        Bench.measure("constellation.codec.decode@\(tier.rawValue)", op: "constellation.index.decode",
                      tier: tier, iterations: 10) {
            ConstellationIndex.releaseMemoryCaches()
            decodedAssets = ConstellationIndex.loadAssets().count
        }

        XCTAssertEqual(decodedAssets, input.assets.count, "decode should round-trip every asset")
        XCTAssertEqual(ConstellationIndex.loadPlaces().count, input.places.count)
        let sampleKey = try XCTUnwrap(input.assets.keys.sorted().first)
        let decoded = try XCTUnwrap(ConstellationIndex.loadAssets()[sampleKey])
        XCTAssertEqual(decoded.placeKey, input.assets[sampleKey]?.placeKey,
                       "round trip must preserve asset content")
    }

    /// The full engine pipeline over the synthetic input (the re-score users hit whenever
    /// scoring changes or curation edits force a recompute).
    func test_engine() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let input = Self.engineInput()

        var output: ConstellationEngine.Output?
        Bench.measure("constellation.engine@\(tier.rawValue)", op: "constellation.engine",
                      tier: tier, iterations: 5, warmup: 1) {
            output = ConstellationEngine.run(input)
        }

        let result = try XCTUnwrap(output, "the engine should produce an output")
        XCTAssertEqual(result.placesConsidered, input.places.count,
                       "every fixture place holds enough assets to participate")
        XCTAssertGreaterThan(result.pairsAccepted, 0, "motif pair groups should clear the gate")
        XCTAssertFalse(result.threads.isEmpty, "the fixture should produce threads")
        XCTAssertTrue(result.threads.allSatisfy { (2...5).contains($0.placeKeys.count) })
        XCTAssertFalse(result.layout.isEmpty, "the engine output should include a layout")
    }

    /// The force-directed 3D layout alone (300 fixed iterations over the thread node set),
    /// isolated from the scoring pass that normally precedes it.
    func test_layout() throws {
        let tier = BenchFixtures.Tier.medium
        try XCTSkipUnless(BenchTiers.includes(tier), "medium tier disabled for this run")
        let input = Self.engineInput()
        let output = ConstellationEngine.run(input)
        XCTAssertFalse(output.threads.isEmpty, "layout needs threads to place")
        let seed = ConstellationLayout.hash(threadIDs: output.threads.map(\.id).sorted())

        var layout: [String: ConstellationPoint] = [:]
        Bench.measure("constellation.layout@\(tier.rawValue)", tier: tier,
                      iterations: 5, warmup: 1) {
            layout = ConstellationLayout.compute(threads: output.threads,
                                                 places: input.places,
                                                 seedMaterial: seed)
        }

        let nodes = Set(output.threads.flatMap(\.placeKeys))
        XCTAssertEqual(Set(layout.keys), nodes, "layout should cover exactly the thread nodes")
        XCTAssertTrue(layout.values.allSatisfy { $0.length <= 1.001 },
                      "normalized layout stays inside the unit ball")
        XCTAssertEqual(layout, output.layout,
                       "the same threads and seed must produce the same layout")
    }
}
