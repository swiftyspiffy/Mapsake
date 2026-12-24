//
//  ConstellationIndexInspector.swift
//  Mapsake
//
//  DEBUG-only inspector for the Constellations visual index (Settings > About > Advanced).
//  Shows what's indexed, runs the planner/extractor on demand, validates the motif taxonomy,
//  and draws the cross-place print-distance histogram used to CALIBRATE the thread thresholds
//  against a real library before the sky UI ships. Strings are Text(verbatim:) on purpose:
//  this screen never ships to users, so nothing here may pollute the localization catalog.
//

#if DEBUG
import SwiftUI
import Photos
import OSLog

struct ConstellationIndexInspector: View {
    @State private var assetCount = 0
    @State private var printCount = 0
    @State private var placeCount = 0
    @State private var printRevision = 0
    @State private var motifCounts: [(String, Int)] = []
    @State private var lightCounts: [(String, Int)] = []
    @State private var planSummary = ""
    @State private var engineSummary = ""
    @State private var histogram: [(bucket: String, count: Int, samePlace: Int)] = []
    @State private var taxonomyReport = ""
    @State private var smokeReport = ""
    @State private var working = false
    @State private var progress = ""

    var body: some View {
        List {
            Section {
                row("Indexed assets", "\(assetCount)")
                row("Print files", "\(printCount)")
                row("Places", "\(placeCount)")
                row("Print revision", printRevision == 0 ? "none" : "\(printRevision)")
                if !progress.isEmpty { row("Progress", progress) }
            } header: { Text(verbatim: "Index") }

            Section {
                Button { Task { await runPlan() } } label: { Text(verbatim: "Plan now") }
                Button { Task { await runIndex(100) } } label: { Text(verbatim: "Index next 100") }
                Button { Task { await runIndex(1000) } } label: { Text(verbatim: "Index next 1000") }
                if !planSummary.isEmpty {
                    Text(verbatim: planSummary).font(.caption.monospaced())
                }
            } header: { Text(verbatim: "Pipeline") }
            .disabled(working)

            Section {
                Button { Task { await runEngine() } } label: { Text(verbatim: "Run engine now") }
                if !engineSummary.isEmpty { Text(verbatim: engineSummary).font(.caption.monospaced()) }
                NavigationLink { ConstellationThreadDebugList() } label: { Text(verbatim: "Threads") }
            } header: { Text(verbatim: "Engine") }
            .disabled(working)

            if !motifCounts.isEmpty {
                Section {
                    ForEach(motifCounts, id: \.0) { row($0.0, "\($0.1)") }
                } header: { Text(verbatim: "Motif hits across index") }
            }
            if !lightCounts.isEmpty {
                Section {
                    ForEach(lightCounts, id: \.0) { row($0.0, "\($0.1)") }
                } header: { Text(verbatim: "Light classes") }
            }

            Section {
                Button { Task { await runHistogram() } } label: { Text(verbatim: "Cross-place distance histogram") }
                ForEach(histogram, id: \.bucket) { h in
                    HStack {
                        Text(verbatim: h.bucket).font(.caption.monospaced())
                        Spacer()
                        Text(verbatim: "x\(h.count)  same-place x\(h.samePlace)").font(.caption.monospaced())
                    }
                }
            } header: { Text(verbatim: "Calibration (1 - cosine similarity; lower = more alike)") }
            .disabled(working)

            Section {
                Button { runTaxonomy() } label: { Text(verbatim: "Validate motif taxonomy") }
                Button { dumpTaxonomy() } label: { Text(verbatim: "Dump full taxonomy to log") }
                if !taxonomyReport.isEmpty { Text(verbatim: taxonomyReport).font(.caption.monospaced()) }
            } header: { Text(verbatim: "Taxonomy") }

            Section {
                Button { Task { await runVisionSmoke() } } label: { Text(verbatim: "Vision smoke test (synthetic images)") }
                if !smokeReport.isEmpty { Text(verbatim: smokeReport).font(.caption.monospaced()) }
            } header: { Text(verbatim: "Vision") }
            .disabled(working)

            Section {
                Button(role: .destructive) {
                    ConstellationIndex.reset()
                    refresh()
                } label: { Text(verbatim: "Reset constellation index") }
            }
        }
        .navigationTitle(Text(verbatim: "Constellation index"))
        .onAppear {
            refresh()
            // Headless verification hook: -constellationSmoke auto-runs the plan + Vision smoke
            // test so a Simulator screenshot carries their results without any tapping.
            if UserDefaults.standard.bool(forKey: "constellationSmoke") {
                Task { await runPlan(); await runVisionSmoke(); runTaxonomy() }
            }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(verbatim: k); Spacer(); Text(verbatim: v).foregroundStyle(.secondary) }
    }

    private func refresh() {
        let assets = ConstellationIndex.loadAssets()
        assetCount = assets.count
        printCount = ConstellationIndex.printFileCount()
        placeCount = ConstellationIndex.loadPlaces().count
        printRevision = ConstellationIndex.storedPrintRevision
        var motifs: [ConstellationMotif: Int] = [:]
        var lights: [LightClass: Int] = [:]
        for a in assets.values {
            for m in ConstellationMotif.motifs(in: a.labels) { motifs[m, default: 0] += 1 }
            lights[a.light, default: 0] += 1
        }
        motifCounts = motifs.map { ($0.key.rawValue, $0.value) }.sorted { $0.1 > $1.1 }
        lightCounts = lights.map { ($0.key.rawValue, $0.value) }.sorted { $0.1 > $1.1 }
    }

    private func runPlan() async {
        working = true; defer { working = false }
        let indexed = ConstellationIndex.indexedAssetKeys(currentPrintRevision: ConstellationExtractor.printRevision)
        let summary = await Task.detached(priority: .userInitiated) { () -> String in
            let spots = PhotoMetadataStore.viewableSpots(PhotoMetadataStore.load())
            let plan = ConstellationPlanner.plan(spots: spots, alreadyIndexed: indexed)
            let top = plan.places.values.sorted { $0.key < $1.key }.prefix(8).map(\.name).joined(separator: ", ")
            return "spots \(spots.count) | places \(plan.places.count) | candidates \(plan.totalCandidates) | first \(plan.firstPass.count) | tail \(plan.longTail.count)\n\(top)"
        }.value
        planSummary = summary
    }

    private func runIndex(_ n: Int) async {
        working = true; defer { working = false; refresh() }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { progress = "photos not authorized"; return }
        let indexed = ConstellationIndex.indexedAssetKeys(currentPrintRevision: ConstellationExtractor.printRevision)
        let result = await Task.detached(priority: .userInitiated) { () -> ConstellationExtractor.BatchResult in
            let spots = PhotoMetadataStore.viewableSpots(PhotoMetadataStore.load())
            let plan = ConstellationPlanner.plan(spots: spots, alreadyIndexed: indexed)
            let batch = Array((plan.firstPass + plan.longTail).prefix(n))
            return await ConstellationExtractor.indexAssets(batch, places: plan.places, allowNetwork: true)
        }.value
        progress = "indexed \(result.indexed), cloud-miss \(result.cloudMisses.count), failed \(result.failed)"
    }

    private func runHistogram() async {
        working = true; defer { working = false }
        let rows = await Task.detached(priority: .userInitiated) { () -> [(String, Int, Int)] in
            let assets = ConstellationIndex.loadAssets().filter { $0.value.hasPrint }
            // Up to 60 prints spread across places (deterministic pick: sorted keys, stride).
            let keys = assets.keys.sorted()
            let step = max(1, keys.count / 60)
            let sample = stride(from: 0, to: keys.count, by: step).compactMap { i -> (String, String, [Float])? in
                let k = keys[i]
                guard let v = ConstellationIndex.printVector(for: k) else { return nil }
                return (k, assets[k]?.placeKey ?? "", v)
            }
            var buckets = [Int](repeating: 0, count: 10)          // distance 0.0..1.0 in 0.1 steps
            var samePlaceBuckets = [Int](repeating: 0, count: 10)
            for i in 0..<sample.count {
                for j in (i + 1)..<sample.count {
                    var dot: Float = 0
                    let a = sample[i].2, b = sample[j].2
                    guard a.count == b.count else { continue }
                    for k in 0..<a.count { dot += a[k] * b[k] }
                    let dist = max(0, min(0.999, 1 - dot))
                    let bucket = Int(dist * 10)
                    buckets[bucket] += 1
                    if sample[i].1 == sample[j].1 { samePlaceBuckets[bucket] += 1 }
                }
            }
            return (0..<10).map { (String(format: "%.1f-%.1f", Double($0) / 10, Double($0 + 1) / 10), buckets[$0], samePlaceBuckets[$0]) }
        }.value
        histogram = rows.map { (bucket: $0.0, count: $0.1, samePlace: $0.2) }
    }

    private func runEngine() async {
        working = true; defer { working = false }
        let output = await Task.detached(priority: .userInitiated) {
            ConstellationEngine.recomputeAndStore()
        }.value
        engineSummary = "places \(output.placesConsidered) | pairs \(output.pairsEvaluated) eval, \(output.pairsAccepted) accepted | threads \(output.threads.count)\n\(output.qualitySummary)"
        Log.constellations.info("Engine (inspector): \(self.engineSummary, privacy: .public)")
    }

    /// End-to-end extraction on three in-process synthetic images (sky gradient, food-ish plate,
    /// geometric doorway): proves Vision feature print + classification + palette run in this
    /// environment without needing any photo-library permission.
    private func runVisionSmoke() async {
        working = true; defer { working = false }
        var lines: [String] = []
        let revision = ConstellationExtractor.printRevision
        for (name, image) in Self.syntheticImages() {
            let extracted = await ConstellationExtractor.features(from: image, orientation: .up, revision: revision)
            let top = extracted.asset.labels.prefix(3).map { "\($0.id) \(String(format: "%.2f", $0.c))" }.joined(separator: ", ")
            let palette = extracted.asset.palette.map { String(format: "#%06X", $0) }.joined(separator: " ")
            lines.append("\(name): print \(extracted.print?.count ?? 0)f | \(top.isEmpty ? "no labels" : top) | \(palette)")
        }
        smokeReport = lines.joined(separator: "\n")
        Log.constellations.info("Vision smoke: \(self.smokeReport, privacy: .public)")
    }

    private static func syntheticImages() -> [(String, CGImage)] {
        func draw(_ name: String, _ body: (CGContext, CGSize) -> Void) -> (String, CGImage)? {
            let size = CGSize(width: 256, height: 256)
            let renderer = UIGraphicsImageRenderer(size: size)
            let img = renderer.image { ctx in body(ctx.cgContext, size) }
            guard let cg = img.cgImage else { return nil }
            return (name, cg)
        }
        return [
            draw("gradient") { ctx, size in
                let colors = [UIColor.systemBlue.cgColor, UIColor.systemIndigo.cgColor] as CFArray
                let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil)!
                ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            },
            draw("plate") { ctx, size in
                ctx.setFillColor(UIColor.systemBrown.cgColor)
                ctx.fill(CGRect(origin: .zero, size: size))
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fillEllipse(in: CGRect(x: 40, y: 40, width: 176, height: 176))
                ctx.setFillColor(UIColor.systemRed.cgColor)
                ctx.fillEllipse(in: CGRect(x: 90, y: 90, width: 76, height: 76))
            },
            draw("doorway") { ctx, size in
                ctx.setFillColor(UIColor.systemGray.cgColor)
                ctx.fill(CGRect(origin: .zero, size: size))
                ctx.setFillColor(UIColor.systemOrange.cgColor)
                ctx.fill(CGRect(x: 88, y: 80, width: 80, height: 176))
                ctx.fillEllipse(in: CGRect(x: 88, y: 40, width: 80, height: 80))
            },
        ].compactMap { $0 }
    }

    /// Log every identifier this OS's classifier knows (chunked; ~1300 ids), for whitelist design.
    private func dumpTaxonomy() {
        let count = ConstellationMotif.logFullTaxonomy()
        taxonomyReport = count == 0 ? "supportedIdentifiers failed"
                                    : "dumped \(count) identifiers to log (category constellations)"
    }

    private func runTaxonomy() {
        let unknown = ConstellationMotif.unknownLabelIDs()
        let total = ConstellationMotif.byLabel.count
        taxonomyReport = unknown.isEmpty
            ? "all \(total) label ids known to this OS"
            : "\(unknown.count)/\(total) unknown: \(unknown.joined(separator: ", "))"
    }
}
#endif
