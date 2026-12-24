//
//  ConstellationLayout.swift
//  Mapsake
//
//  The precomputed constellation layout, now in THREE dimensions: a small force-directed
//  simulation run ONCE at scoring time (never live). Nodes start at their real geographic
//  positions ON THE UNIT SPHERE (a globe of your places) with seeded jitter; springs pull
//  threaded places together (stronger threads sit closer) and everything repels weakly,
//  settling into a floating constellation cloud. The 3D sky renders each node at
//  lerp(spherePosition, cloudPosition, t): the Earth-to-Constellation dissolve is one scalar,
//  and the reveal is literally the globe of your life exploding into a constellation.
//  Fully deterministic: fixed iteration count and timestep, seeded jitter (seed = the
//  thread-set hash), nodes processed in sorted key order. No RNG at render time.
//

import Foundation
import CryptoKit

/// A 3D layout position (unit-ish coordinates, y up). Codable so the store persists it.
nonisolated struct ConstellationPoint: Codable, Hashable, Sendable {
    var x: Double
    var y: Double
    var z: Double

    static let zero = ConstellationPoint(x: 0, y: 0, z: 0)
    var length: Double { (x * x + y * y + z * z).squareRoot() }

    static func lerp(_ a: ConstellationPoint, _ b: ConstellationPoint, _ t: Double) -> ConstellationPoint {
        ConstellationPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t, z: a.z + (b.z - a.z) * t)
    }
}

nonisolated enum ConstellationLayout {
    /// Bump to force a re-layout on devices holding a stored layout (curation state survives;
    /// only node positions recompute). v2: stronger repulsion + longer rests to pull the
    /// bubbles apart for deep zooming.
    static let layoutVersion = 2
    static let iterations = 300
    static let timestep = 0.02
    static let damping = 0.85

    /// Stable hash of the thread set (drives layout caching + the jitter seed).
    static func hash(threadIDs: [String]) -> String {
        let digest = SHA256.hash(data: Data(threadIDs.sorted().joined(separator: ",").utf8))
        return digest.map { String(format: "%02x", $0) }.prefix(16).joined()
    }

    /// Geographic position on the unit sphere (y up, lon 0 toward +z).
    static func geoSphere(_ place: ConstellationPlace) -> ConstellationPoint {
        let lat = place.lat * .pi / 180
        let lon = place.lon * .pi / 180
        return ConstellationPoint(x: cos(lat) * sin(lon), y: sin(lat), z: cos(lat) * cos(lon))
    }

    static func compute(threads: [ConstellationThread],
                        places: [String: ConstellationPlace],
                        seedMaterial: String) -> [String: ConstellationPoint] {
        let nodeKeys = Array(Set(threads.flatMap(\.placeKeys))).sorted()
        guard !nodeKeys.isEmpty else { return [:] }
        let index = Dictionary(uniqueKeysWithValues: nodeKeys.enumerated().map { ($0.element, $0.offset) })

        // Springs: consecutive place pairs within each thread; stronger threads want shorter rest.
        struct Spring { let i: Int; let j: Int; let rest: Double; let k: Double }
        var springs: [Spring] = []
        for t in threads {
            for n in 1..<t.placeKeys.count {
                guard let i = index[t.placeKeys[n - 1]], let j = index[t.placeKeys[n]] else { continue }
                let rest = min(0.9, max(0.35, 1.4 / (1 + t.score)))
                springs.append(Spring(i: i, j: j, rest: rest, k: 2.2))
            }
        }

        // Seeded start: sphere positions + jitter so coincident places separate in depth too.
        var rng = SplitMix64(seed: seedFrom(seedMaterial))
        var pos: [ConstellationPoint] = nodeKeys.map { key in
            let geo = places[key].map(geoSphere) ?? .zero
            return ConstellationPoint(x: geo.x + (rng.nextUnit() - 0.5) * 0.2,
                                      y: geo.y + (rng.nextUnit() - 0.5) * 0.2,
                                      z: geo.z + (rng.nextUnit() - 0.5) * 0.2)
        }
        var vel = [ConstellationPoint](repeating: .zero, count: pos.count)

        for _ in 0..<iterations {
            var force = [ConstellationPoint](repeating: .zero, count: pos.count)
            // Weak all-pairs repulsion (n is tens of nodes; O(n^2) is nothing).
            for i in 0..<pos.count {
                for j in (i + 1)..<pos.count {
                    var dx = pos[i].x - pos[j].x
                    var dy = pos[i].y - pos[j].y
                    var dz = pos[i].z - pos[j].z
                    var d2 = dx * dx + dy * dy + dz * dz
                    if d2 < 1e-6 { dx = 1e-3; dy = 1e-3; dz = 1e-3; d2 = 3e-6 }
                    let f = 0.045 / d2
                    let d = d2.squareRoot()
                    force[i].x += f * dx / d; force[i].y += f * dy / d; force[i].z += f * dz / d
                    force[j].x -= f * dx / d; force[j].y -= f * dy / d; force[j].z -= f * dz / d
                }
            }
            // Springs.
            for s in springs {
                let dx = pos[s.j].x - pos[s.i].x
                let dy = pos[s.j].y - pos[s.i].y
                let dz = pos[s.j].z - pos[s.i].z
                let d = max(1e-4, (dx * dx + dy * dy + dz * dz).squareRoot())
                let f = s.k * (d - s.rest)
                force[s.i].x += f * dx / d; force[s.i].y += f * dy / d; force[s.i].z += f * dz / d
                force[s.j].x -= f * dx / d; force[s.j].y -= f * dy / d; force[s.j].z -= f * dz / d
            }
            for i in 0..<pos.count {
                vel[i].x = (vel[i].x + force[i].x * timestep) * damping
                vel[i].y = (vel[i].y + force[i].y * timestep) * damping
                vel[i].z = (vel[i].z + force[i].z * timestep) * damping
                pos[i].x += vel[i].x * timestep
                pos[i].y += vel[i].y * timestep
                pos[i].z += vel[i].z * timestep
            }
        }

        // Normalize: center on the centroid, scale so the farthest node sits at radius 1.
        let n = Double(pos.count)
        let cx = pos.reduce(0) { $0 + $1.x } / n
        let cy = pos.reduce(0) { $0 + $1.y } / n
        let cz = pos.reduce(0) { $0 + $1.z } / n
        var centered = pos.map { ConstellationPoint(x: $0.x - cx, y: $0.y - cy, z: $0.z - cz) }
        let maxR = max(0.001, centered.map(\.length).max() ?? 1)
        centered = centered.map { ConstellationPoint(x: $0.x / maxR, y: $0.y / maxR, z: $0.z / maxR) }
        var out: [String: ConstellationPoint] = [:]
        for (i, key) in nodeKeys.enumerated() { out[key] = centered[i] }
        return out
    }

    // MARK: Seeded randomness (deterministic; Hasher is process-randomized so it can't be used)

    private static func seedFrom(_ material: String) -> UInt64 {
        let digest = SHA256.hash(data: Data(material.utf8))
        return digest.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
    }

    struct SplitMix64 {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        mutating func nextUnit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    }
}
