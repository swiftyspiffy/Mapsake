//
//  ConstellationFixtures.swift
//  Mapsake
//
//  DEBUG-only self-checks for the Constellations index layer, run at launch beside the
//  Travel DNA fixture checks. Pure and side-effect free (no disk, no PhotoKit): planner
//  determinism, solar-elevation sanity, and the feature-print codec round trip. Logs
//  PASS/FAIL to the "constellations" category.
//

#if DEBUG || BENCH
import Foundation
import OSLog

nonisolated enum ConstellationFixtures {
    static func runSelfCheck() {
        var passes = 0, failures = 0
        func check(_ name: String, _ ok: Bool) {
            if ok { passes += 1 } else { failures += 1; Log.constellations.error("Self-check FAIL: \(name, privacy: .public)") }
        }

        // Solar elevation: the subsolar point sees the sun at ~90; its antipode at ~-90;
        // London at midnight UTC in January is deep night.
        let instant = Date(timeIntervalSince1970: 1_720_000_000)   // 2024-07-03 09:46 UTC
        let sub = SunPosition.subsolar(at: instant)
        let overhead = SunPosition.elevation(lat: sub.lat, lon: sub.lon, at: instant)
        check("elevation overhead ~90", abs(overhead - 90) < 2)
        let antipode = SunPosition.elevation(lat: -sub.lat, lon: sub.lon > 0 ? sub.lon - 180 : sub.lon + 180, at: instant)
        check("elevation antipode ~-90", abs(antipode + 90) < 2)
        let londonMidnightJan = Date(timeIntervalSince1970: 1_704_067_200)   // 2024-01-01 00:00 UTC
        check("London January midnight is night",
              LightClass.classify(elevation: SunPosition.elevation(lat: 51.5, lon: -0.1, at: londonMidnightJan)) == .night)
        check("light bands ordered", LightClass.classify(elevation: 10) == .day
              && LightClass.classify(elevation: 0) == .goldenHour
              && LightClass.classify(elevation: -6) == .blueHour
              && LightClass.classify(elevation: -20) == .night)

        // Planner: deterministic, budget-splitting, watermark-stable.
        var spots: [(id: String, meta: PhotoMeta)] = []
        let day: TimeInterval = 86_400
        // Three synthetic places (Lisbon-ish, Kyoto-ish, remote ocean cell), several days each.
        func add(_ id: String, _ lat: Double, _ lon: Double, dayOffset: Double, minuteOffset: Double = 0, speed: Double? = nil) {
            spots.append((id, PhotoMeta(lat: lat, lon: lon,
                                        date: Date(timeIntervalSince1970: 1_600_000_000 + dayOffset * day + minuteOffset * 60),
                                        device: "iPhone", altitude: nil, speed: speed, screenshot: false, edited: false)))
        }
        for d in 0..<5 {
            for m in 0..<6 {
                add("lisbon-\(d)-\(m)", 38.72, -9.14, dayOffset: Double(d), minuteOffset: Double(m * 30))
                add("kyoto-\(d)-\(m)", 35.01, 135.77, dayOffset: Double(d + 40), minuteOffset: Double(m * 20))
            }
        }
        add("ocean-1", -48.9, -123.4, dayOffset: 90)   // far from any gazetteer city
        add("moving-1", 38.72, -9.14, dayOffset: 200, speed: 30)   // in transit: deprioritized
        let planA = ConstellationPlanner.plan(spots: spots, alreadyIndexed: [], budget: 10)
        let planB = ConstellationPlanner.plan(spots: spots, alreadyIndexed: [], budget: 10)
        check("planner deterministic",
              planA.firstPass.map(\.key) == planB.firstPass.map(\.key)
              && planA.longTail.map(\.key) == planB.longTail.map(\.key))
        check("planner budget split", planA.firstPass.count == 10 && !planA.longTail.isEmpty)
        check("planner reps per day capped",
              planA.firstPass.count + planA.longTail.count <= 2 * 11 + 2)   // <=2 per place-day
        check("planner found 2+ places", planA.places.count >= 2)
        let indexedKeys = Set(planA.firstPass.prefix(4).map(\.key))
        let planC = ConstellationPlanner.plan(spots: spots, alreadyIndexed: indexedKeys, budget: 10)
        // Removing indexed keys must not reshuffle the remaining order: planC's first pass is
        // exactly the original ordered candidates (first pass THEN long tail) minus the indexed
        // ones, refilled to the budget.
        let expected = (planA.firstPass + planA.longTail).filter { !indexedKeys.contains($0.key) }.prefix(10).map(\.key)
        check("planner watermark stable",
              planC.firstPass.first(where: { indexedKeys.contains($0.key) }) == nil
              && planC.firstPass.map(\.key) == Array(expected))

        // Feature-print codec round trip.
        let vector: [Float] = (0..<768).map { Float($0) / 768 }
        let encoded = ConstellationIndex.encodePrint(vector, revision: 2)
        let decoded = ConstellationIndex.decodePrint(encoded)
        check("fp codec round trip", decoded?.revision == 2 && decoded?.floats == vector)
        check("fp codec rejects garbage", ConstellationIndex.decodePrint(Data([1, 2, 3])) == nil)

        // ===== Engine (M-B): synthetic embeddings through gate, scoring, merge, layout =====
        let engineInput = makeEngineFixture()
        let run1 = ConstellationEngine.run(engineInput)
        let run2 = ConstellationEngine.run(engineInput)

        // Exactly two threads: doorways Lisbon+Kyoto, blue-hour Porto+Kyoto. Faro+Loule share a
        // unique motif and identical prints (a perfect pair on every signal) but sit ~20km apart,
        // so distance suppression must keep them out entirely.
        check("engine finds 2 threads", run1.threads.count == 2)
        let motifThread = run1.threads.first { if case .motif(.doorways) = $0.family { return true }; return false }
        let lightThread = run1.threads.first { if case .light(.blueHour) = $0.family { return true }; return false }
        check("motif thread = Lisbon+Kyoto",
              Set(motifThread?.placeKeys ?? []) == Set(["fix:lisbon", "fix:kyoto"]))
        check("light thread = Porto+Kyoto",
              Set(lightThread?.placeKeys ?? []) == Set(["fix:porto", "fix:kyoto"]))
        check("close pair distance-suppressed",
              !run1.threads.contains { $0.placeKeys.contains("fix:faro") || $0.placeKeys.contains("fix:loule") })
        check("threads carry exemplar pairs", run1.threads.allSatisfy { !$0.pairs.isEmpty })
        check("engine deterministic",
              run1.threads.map(\.id) == run2.threads.map(\.id) && run1.layout == run2.layout)

        // Dismissed threads never return (content-stable ids).
        if let dismissID = motifThread?.id {
            var dismissedInput = engineInput
            dismissedInput.dismissed = [dismissID]
            let run3 = ConstellationEngine.run(dismissedInput)
            check("dismissed stays gone",
                  !run3.threads.contains { $0.id == dismissID } && run3.threads.count == 1)
        } else {
            check("dismissed stays gone", false)
        }

        // Layout: deterministic, inside the unit ball, distinct 3D positions per node.
        let nodes = Set(run1.threads.flatMap(\.placeKeys))
        check("layout covers thread nodes", Set(run1.layout.keys) == nodes)
        check("layout in unit ball", run1.layout.values.allSatisfy { $0.length <= 1.001 })
        check("layout nodes distinct",
              Set(run1.layout.values.map { "\($0.x),\($0.y),\($0.z)" }).count == run1.layout.count)

        // Ritual week detection: 3 distinct years within a +-1 week window, both places present.
        var ritualA = ConstellationEngine.PlaceAggregate(
            key: "a", place: ConstellationPlace(key: "a", name: "A", countryISO2: nil, lat: 0, lon: 0))
        ritualA.weekYears = [30: [2019, 2021]]
        var ritualB = ConstellationEngine.PlaceAggregate(
            key: "b", place: ConstellationPlace(key: "b", name: "B", countryISO2: nil, lat: 0, lon: 10))
        ritualB.weekYears = [31: [2023]]
        check("ritual week found", ConstellationEngine.findRitualWeek(ritualA, ritualB) != nil)
        ritualB.weekYears = [40: [2023]]
        check("ritual week rejects far weeks", ConstellationEngine.findRitualWeek(ritualA, ritualB) == nil)

        if failures == 0 {
            Log.constellations.info("Constellation self-check PASS (\(passes) checks)")
        } else {
            Log.constellations.error("Constellation self-check: \(failures) FAILURE(S) of \(passes + failures)")
        }
        // Whitelist design tooling: `-constellationTaxonomyDump 1` logs the full classifier
        // taxonomy at launch (headless; no UI navigation needed).
        if UserDefaults.standard.bool(forKey: "constellationTaxonomyDump") {
            ConstellationMotif.logFullTaxonomy()
        }
    }

    /// Seed the REAL index + thread store from the fixture world, so the sky renders headlessly
    /// in the Simulator with zero photo permission (`-constellationFixture 1`). Photo thumbnails
    /// stay placeholders (the asset keys are synthetic); layout, threads, chips, and cards are real.
    static func seedStoresIfRequested() {
        guard UserDefaults.standard.bool(forKey: "constellationFixture") else { return }
        let input = makeEngineFixture()
        var prints: [String: [Float]] = [:]
        for key in input.assets.keys {
            if let v = input.loadPrint(key) { prints[key] = v }
        }
        for (key, vector) in prints {
            ConstellationIndex.writePrint(vector, for: key, revision: ConstellationExtractor.printRevision)
        }
        ConstellationIndex.merge(assets: input.assets, places: input.places,
                                 printRevision: ConstellationExtractor.printRevision)
        let output = ConstellationEngine.run(input)
        ConstellationThreadStore.applyEngineResult(threads: output.threads, layout: output.layout,
                                                   layoutHash: output.layoutHash,
                                                   scoringVersion: ConstellationEngine.scoringVersion)
        Log.constellations.info("Fixture seed: \(output.threads.count) threads staged for the sky")
    }

    /// Ten synthetic places with hand-built 8-dim embeddings:
    /// - Lisbon + Kyoto: strong "door" labels + near-identical prints -> doorways motif thread.
    /// - Porto + Kyoto: no shared motif (their labels are non-motif) but similar prints and
    ///   blue-hour dominance on both sides -> visual + light thread.
    /// - Faro + Loule: a perfect pair on every signal (unique "snow" motif + identical unique
    ///   prints), but ~20km apart and orthogonal to everyone else -> distance-suppressed.
    /// - Five "filler" places (non-motif labels, daylight, one shared print direction that is
    ///   orthogonal to everyone) dilute the asset-weighted global baselines the v4 lifts divide
    ///   by, the way a real library's background does. Filler pairs share only V -> rejected.
    static func makeEngineFixture() -> ConstellationEngine.Input {
        func unit(_ values: [Float]) -> [Float] {
            let norm = values.map { $0 * $0 }.reduce(0, +).squareRoot()
            return values.map { $0 / max(norm, 1e-6) }
        }
        let doorPrint = unit([1, 0.05, 0, 0, 0, 0, 0, 0])
        let doorPrint2 = unit([0.98, 0.08, 0.02, 0, 0, 0, 0, 0])
        let duskPrint = unit([0, 0, 1, 0.05, 0, 0, 0, 0])
        let duskPrint2 = unit([0.02, 0, 0.97, 0.08, 0, 0, 0, 0])
        let snowPrint = unit([0, 0, 0, 0, 1, 0.05, 0, 0])
        let fillerPrint = unit([0, 0, 0, 0, 0, 0, 1, 0.05])
        var places = [
            ConstellationPlace(key: "fix:lisbon", name: "Lisbon", countryISO2: "PT", lat: 38.72, lon: -9.14),
            ConstellationPlace(key: "fix:porto", name: "Porto", countryISO2: "PT", lat: 41.15, lon: -8.61),
            ConstellationPlace(key: "fix:kyoto", name: "Kyoto", countryISO2: "JP", lat: 35.01, lon: 135.77),
            ConstellationPlace(key: "fix:faro", name: "Faro", countryISO2: "PT", lat: 37.02, lon: -7.93),
            ConstellationPlace(key: "fix:loule", name: "Loule", countryISO2: "PT", lat: 37.14, lon: -8.02),
        ]
        var assets: [String: ConstellationIndex.IndexedAsset] = [:]
        var prints: [String: [Float]] = [:]
        let day: TimeInterval = 86_400
        func addAssets(place: String, tag: String, label: String, conf: Float,
                       light: LightClass, print: [Float], print2: [Float]) {
            for i in 0..<6 {
                let key = "fix-\(tag)-\(i)"
                assets[key] = ConstellationIndex.IndexedAsset(
                    placeKey: place,
                    date: Date(timeIntervalSince1970: 1_500_000_000 + Double(i) * 30 * day),
                    labels: [.init(id: label, c: conf)],
                    palette: [0x336699], light: light, hasPrint: true)
                prints[key] = i % 2 == 0 ? print : print2
            }
        }
        addAssets(place: "fix:lisbon", tag: "lis", label: "door", conf: 0.8,
                  light: .day, print: doorPrint, print2: doorPrint2)
        addAssets(place: "fix:porto", tag: "por", label: "abstract_texture", conf: 0.8,
                  light: .blueHour, print: duskPrint, print2: duskPrint2)
        // Kyoto: doors in daylight AND dusky non-motif shots, so it can join both threads.
        // Door confidence 0.9 keeps Kyoto's smoothed doorway share above 2x the global rate
        // even though only half its photos are doors.
        addAssets(place: "fix:kyoto", tag: "kyo-door", label: "door", conf: 0.9,
                  light: .day, print: doorPrint2, print2: doorPrint)
        addAssets(place: "fix:kyoto", tag: "kyo-dusk", label: "abstract_texture", conf: 0.8,
                  light: .blueHour, print: duskPrint2, print2: duskPrint)
        addAssets(place: "fix:faro", tag: "far", label: "snow", conf: 0.8,
                  light: .day, print: snowPrint, print2: snowPrint)
        addAssets(place: "fix:loule", tag: "lou", label: "snow", conf: 0.8,
                  light: .day, print: snowPrint, print2: snowPrint)
        for (n, coords) in [(52.52, 13.40), (40.71, -74.01), (-33.87, 151.21), (19.43, -99.13), (59.33, 18.07)].enumerated() {
            let key = "fix:filler\(n)"
            places.append(ConstellationPlace(key: key, name: "Filler \(n)", countryISO2: nil,
                                             lat: coords.0, lon: coords.1))
            addAssets(place: key, tag: "fil\(n)", label: "abstract_texture", conf: 0.8,
                      light: .day, print: fillerPrint, print2: fillerPrint)
        }
        let placeMap = Dictionary(uniqueKeysWithValues: places.map { ($0.key, $0) })
        return ConstellationEngine.Input(assets: assets, places: placeMap,
                                         loadPrint: { prints[$0] })
    }
}
#endif
