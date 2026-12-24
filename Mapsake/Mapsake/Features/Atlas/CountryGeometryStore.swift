//
//  CountryGeometryStore.swift
//  Mapsake
//
//  Decodes the bundled countries-10m.geojson once into per-ISO2 coordinate rings
//  for filling visited countries on the map. Exterior rings only (holes ignored —
//  fine for low-zoom fills).
//

import Foundation
import MapKit
import OSLog

/// `nonisolated` + internally locked: geometry is built once (decode, anchors, simplification)
/// under `lock` and read-only afterwards, so the SceneKit texture renderers and import pipeline
/// can use it from background threads without hopping through (or racing) the main actor.
nonisolated final class CountryGeometryStore: @unchecked Sendable {
    static let shared = CountryGeometryStore()

    /// Guards the build-once mutations (loads, anchors, simplification caches).
    private let lock = NSLock()

    private(set) var ringsByISO2: [String: [[CLLocationCoordinate2D]]] = [:]
    /// Admin-1 (state/province) rings keyed by the gazetteer region id (e.g. "US.CA").
    private(set) var ringsByStateCode: [String: [[CLLocationCoordinate2D]]] = [:]
    /// Per-country label anchor: centroid of the largest landmass + that ring's
    /// polygon area (a prominence proxy for level-of-detail labeling). Built lazily.
    private(set) var countryAnchors: [String: (center: CLLocationCoordinate2D, area: Double)] = [:]
    /// Per-state/region label anchor: centroid of the largest piece + its area, keyed by region id
    /// (e.g. "US.CA"). Drives where a state flag floats on the maps. Built lazily from the admin-1 rings.
    private(set) var stateAnchors: [String: (center: CLLocationCoordinate2D, area: Double)] = [:]
    /// Per-country geographic bounding box (all rings), built alongside the anchors. Lets a
    /// cropped map (e.g. the achievement detail) skip any country that would be sliced by the
    /// crop edge instead of clipping it mid-landmass.
    private(set) var countryBounds: [String: (minLat: Double, maxLat: Double, minLon: Double, maxLon: Double)] = [:]
    /// Per-region (admin-1) geographic bounding box, keyed by region id (e.g. "US.ND"). Built alongside
    /// the state anchors. Lets photo-forensics prefilter to a region's true extent instead of a fixed
    /// margin around its centroid (which clips far/elongated regions, e.g. west-edge North Dakota photos
    /// or all of Quebec).
    private(set) var stateBounds: [String: (minLat: Double, maxLat: Double, minLon: Double, maxLon: Double)] = [:]
    private var loaded = false
    private var statesLoaded = false

    private struct Props: Decodable { let iso_a2: String? }
    private struct StateProps: Decodable { let code: String? }

    // MARK: Off-main prewarm

    /// Run every build-once load (countries, anchors, states, state anchors) off the main thread.
    /// Call from a detached task at launch: the store is internally locked, so a main-thread
    /// consumer arriving mid-build simply waits for the build instead of doing it itself, and a
    /// consumer arriving after pays nothing. MKGeoJSONDecoder / MKPolygon are thread-safe to build.
    static func prewarm() {
        shared.loadIfNeeded()
        shared.loadAnchorsIfNeeded()
        shared.loadStatesIfNeeded()
        shared.loadStateAnchorsIfNeeded()
        // Hit-test indexes too: the first photo derivation after launch then starts
        // resolving immediately instead of paying the index build on its own clock.
        _ = shared.countryIndexIfNeeded()
        _ = shared.stateIndexIfNeeded()
        Log.atlas.info("Geometry prewarm done")
    }

    nonisolated private static func decodeCountries() -> [String: [[CLLocationCoordinate2D]]] {
        guard
            let data = try? BundledMapData.load("countries-10m.geojson"),
            let objects = try? MKGeoJSONDecoder().decode(data)
        else {
            Log.atlas.error("Country geometry missing or undecodable")
            return [:]
        }
        var map: [String: [[CLLocationCoordinate2D]]] = [:]
        for case let feature as MKGeoJSONFeature in objects {
            guard
                let propsData = feature.properties,
                let iso2 = (try? JSONDecoder().decode(Props.self, from: propsData))?.iso_a2,
                iso2.count == 2
            else { continue }
            let rings = rings(from: feature)
            if !rings.isEmpty { map[iso2, default: []].append(contentsOf: rings) }
        }
        return map
    }

    nonisolated private static func decodeStates() -> [String: [[CLLocationCoordinate2D]]] {
        guard
            let data = try? BundledMapData.load("states-10m.geojson"),
            let objects = try? MKGeoJSONDecoder().decode(data)
        else { return [:] }
        var map: [String: [[CLLocationCoordinate2D]]] = [:]
        for case let feature as MKGeoJSONFeature in objects {
            guard
                let propsData = feature.properties,
                let code = (try? JSONDecoder().decode(StateProps.self, from: propsData))?.code,
                !code.isEmpty
            else { continue }
            let rings = rings(from: feature)
            if !rings.isEmpty { map[code, default: []].append(contentsOf: rings) }
        }
        return map
    }

    func loadIfNeeded() {
        lock.lock(); defer { lock.unlock() }
        guard !loaded else { return }
        Log.measure("gazetteer.countries.load") {
            ringsByISO2 = Self.decodeCountries()
            Log.atlas.info("Loaded country geometry: \(self.ringsByISO2.count, privacy: .public) countries")
        }
        loaded = true
    }

    /// Lazily decode the (larger) admin-1 geometry the first time states are needed.
    func loadStatesIfNeeded() {
        lock.lock(); defer { lock.unlock() }
        guard !statesLoaded else { return }
        Log.measure("gazetteer.states.load") {
            ringsByStateCode = Self.decodeStates()
        }
        statesLoaded = true
    }

    // MARK: Simplified overlay rings (cached)

    /// Douglas-Peucker-simplified rings per country/region, cached so the costly thinning of the dense
    /// 10m geometry happens ONCE per place — not on every lens / heatmap rebuild. The full-detail
    /// `ringsByISO2` is kept for hit-testing + anchors; only the MapKit fill overlays use these.
    private var simplifiedISO2: [String: [[CLLocationCoordinate2D]]] = [:]
    private var simplifiedState: [String: [[CLLocationCoordinate2D]]] = [:]

    /// ~3km tolerance: sub-pixel at globe/atlas zoom and still below city-scale detail, while cutting
    /// the medium Atlas fixture from ~58k to ~43k rendered vertices. Full-detail rings remain the
    /// source of truth for hit-testing, attribution, imports, and backups.
    static let overlaySimplifyEpsilon = 0.03

    func overlayRings(iso2: String) -> [[CLLocationCoordinate2D]] {
        lock.lock()
        if let c = simplifiedISO2[iso2] { lock.unlock(); return c }
        let full = ringsByISO2[iso2] ?? []
        lock.unlock()
        let s = Self.simplifyRings(full, epsilon: Self.overlaySimplifyEpsilon)
        lock.lock(); simplifiedISO2[iso2] = s; lock.unlock()
        return s
    }

    func overlayStateRings(code: String) -> [[CLLocationCoordinate2D]] {
        lock.lock()
        if let c = simplifiedState[code] { lock.unlock(); return c }
        let full = ringsByStateCode[code] ?? []
        lock.unlock()
        let s = Self.simplifyRings(full, epsilon: Self.overlaySimplifyEpsilon)
        lock.lock(); simplifiedState[code] = s; lock.unlock()
        return s
    }

    /// Simplify every ring, dropping any whose extent is below the tolerance (sub-visible islands —
    /// a big country carries hundreds of tiny island rings, each its own MKPolygon).
    static func simplifyRings(_ rings: [[CLLocationCoordinate2D]], epsilon: Double) -> [[CLLocationCoordinate2D]] {
        var out: [[CLLocationCoordinate2D]] = []
        for ring in rings where ring.count > 2 {
            let s = simplifyRing(ring, epsilon: epsilon)
            if s.count > 2 { out.append(s) }
        }
        // A sovereign microstate or tiny admin region can be smaller than the display tolerance.
        // Never erase the place entirely: retain its largest original ring while still dropping
        // sub-visible islands from larger countries/regions.
        if out.isEmpty, let largest = rings.filter({ $0.count > 2 }).max(by: { $0.count < $1.count }) {
            out = [largest]
        }
        return out
    }

    /// Ramer-Douglas-Peucker (lat/lon treated as planar, fine at this tolerance).
    private static func simplifyRing(_ ring: [CLLocationCoordinate2D], epsilon: Double) -> [CLLocationCoordinate2D] {
        var minLat = ring[0].latitude, maxLat = ring[0].latitude
        var minLon = ring[0].longitude, maxLon = ring[0].longitude
        for c in ring {
            minLat = min(minLat, c.latitude); maxLat = max(maxLat, c.latitude)
            minLon = min(minLon, c.longitude); maxLon = max(maxLon, c.longitude)
        }
        if (maxLat - minLat) < epsilon && (maxLon - minLon) < epsilon { return [] }
        guard ring.count > 6 else { return ring }
        var keep = [Bool](repeating: false, count: ring.count)
        keep[0] = true; keep[ring.count - 1] = true
        var stack = [(Int, Int)]()
        stack.append((0, ring.count - 1))
        while let (a, b) = stack.popLast() {
            var maxD = 0.0, idx = a
            for i in (a + 1)..<b {
                let d = perpendicularDistance(ring[i], ring[a], ring[b])
                if d > maxD { maxD = d; idx = i }
            }
            if maxD > epsilon { keep[idx] = true; stack.append((a, idx)); stack.append((idx, b)) }
        }
        var out: [CLLocationCoordinate2D] = []
        for (i, k) in keep.enumerated() where k { out.append(ring[i]) }
        return out
    }

    private static func perpendicularDistance(_ p: CLLocationCoordinate2D, _ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let dx = b.longitude - a.longitude, dy = b.latitude - a.latitude
        let len2 = dx * dx + dy * dy
        if len2 == 0 {
            let ex = p.longitude - a.longitude, ey = p.latitude - a.latitude
            return (ex * ex + ey * ey).squareRoot()
        }
        let cross = dx * (p.latitude - a.latitude) - dy * (p.longitude - a.longitude)
        return abs(cross) / len2.squareRoot()
    }

    func rings(for iso2: String) -> [[CLLocationCoordinate2D]] {
        ringsByISO2[iso2] ?? []
    }

    /// The admin-1 region id (e.g. "US.CA") whose polygon contains this coordinate, if the state
    /// geometry is loaded. Used to turn a tap on the flat map into the region the user touched.
    func regionContaining(_ c: CLLocationCoordinate2D) -> String? {
        stateIndexIfNeeded().code(lat: c.latitude, lon: c.longitude)
    }

    /// The ISO2 country whose polygon contains this coordinate.
    func countryISO2Containing(_ c: CLLocationCoordinate2D) -> String? {
        countryIndexIfNeeded().code(lat: c.latitude, lon: c.longitude)
    }

    /// lat/lon overload so callers (e.g. the import pipeline) need not import CoreLocation.
    /// Loads the country geometry on demand; returns nil if it can't be decoded.
    func countryISO2Containing(lat: Double, lon: Double) -> String? {
        loadIfNeeded()
        return countryIndexIfNeeded().code(lat: lat, lon: lon)
    }

    /// The admin-1 region id (e.g. "US.MT") whose polygon contains this coordinate, loading the state
    /// geometry on demand. Used by the import pipeline's STATE-border fix (a photo near a state
    /// line whose raw nearest city is across it) and the per-photo region binning.
    func regionContaining(lat: Double, lon: Double) -> String? {
        loadStatesIfNeeded()
        return stateIndexIfNeeded().code(lat: lat, lon: lon)
    }

    // MARK: Hit-test index
    //
    // Point-in-polygon lookups used to iterate the whole rings dictionary in arbitrary hash
    // order with naive per-feature bounds (whose min/max longitudes span the entire world for
    // antimeridian-crossing features like RU and US, so they were never rejected). That made
    // every photo-derivation cell pay full ray casts over the largest ring sets, and made the
    // WINNER for points inside overlapping polygons (capital enclaves: Berlin in Brandenburg,
    // Seoul in Gyeonggi, Kyiv City in its oblast) depend on the per-launch hash seed.
    // The index fixes both: antimeridian-aware per-ring bounds, a 1-degree candidate grid, and
    // candidates ordered by ascending polygon area so the most specific feature (the enclave)
    // deterministically wins.

    /// Ring bounds whose longitude interval may live in antimeridian-shifted space (0..360).
    private struct HitBounds {
        let minLat: Double, maxLat: Double
        let minLon: Double, maxLon: Double
        let shifted: Bool

        func contains(lat: Double, lon: Double) -> Bool {
            guard lat >= minLat, lat <= maxLat else { return false }
            let x = shifted && lon < 0 ? lon + 360 : lon
            return x >= minLon && x <= maxLon
        }
    }

    private struct HitFeature {
        let code: String
        let area: Double   // total |shoelace| area in deg^2: smaller = more specific
        let rings: [[CLLocationCoordinate2D]]
        let ringBounds: [HitBounds]
    }

    // Published once under the store lock and immutable afterward. Returning a shared reference
    // avoids retaining/copying both collection values for every individual coordinate lookup.
    // Polygon order, bounds, ray casting, and the most-specific-feature rule are unchanged.
    private final class HitIndex {
        let features: [HitFeature]   // ascending (area, code): enclaves match before enclosers
        let grid: [Int: [Int]]       // 1-degree cell key -> candidate indices (order preserved)

        init(features: [HitFeature], grid: [Int: [Int]]) {
            self.features = features
            self.grid = grid
        }

        static func cellKey(lat: Double, lon: Double) -> Int {
            let la = Swift.min(179, Swift.max(0, Int(lat.rounded(.down)) + 90))
            let lo = Swift.min(359, Swift.max(0, Int(lon.rounded(.down)) + 180))
            return la * 360 + lo
        }

        func code(lat: Double, lon: Double) -> String? {
            guard let candidates = grid[Self.cellKey(lat: lat, lon: lon)] else { return nil }
            let c = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            for idx in candidates {
                let f = features[idx]
                if CountryGeometryStore.pointInRings(c, f.rings, ringBounds: f.ringBounds) {
                    return f.code
                }
            }
            return nil
        }
    }

    private var countryHitIndex: HitIndex?
    private var stateHitIndex: HitIndex?

    private func countryIndexIfNeeded() -> HitIndex {
        lock.lock(); defer { lock.unlock() }
        if let idx = countryHitIndex { return idx }
        let idx = Self.buildHitIndex(ringsByISO2)
        countryHitIndex = idx
        Log.atlas.info("Country hit-test index built: \(idx.features.count, privacy: .public) features, \(idx.grid.count, privacy: .public) grid cells")
        return idx
    }

    private func stateIndexIfNeeded() -> HitIndex {
        lock.lock(); defer { lock.unlock() }
        if let idx = stateHitIndex { return idx }
        let idx = Self.buildHitIndex(ringsByStateCode)
        stateHitIndex = idx
        Log.atlas.info("State hit-test index built: \(idx.features.count, privacy: .public) features, \(idx.grid.count, privacy: .public) grid cells")
        return idx
    }

    private static func ringHitBounds(_ ring: [CLLocationCoordinate2D]) -> HitBounds? {
        guard let first = ring.first else { return nil }
        var minLat = first.latitude, maxLat = first.latitude
        var rawMin = first.longitude, rawMax = first.longitude
        var shMin = first.longitude < 0 ? first.longitude + 360 : first.longitude
        var shMax = shMin
        for c in ring {
            minLat = Swift.min(minLat, c.latitude); maxLat = Swift.max(maxLat, c.latitude)
            rawMin = Swift.min(rawMin, c.longitude); rawMax = Swift.max(rawMax, c.longitude)
            let sh = c.longitude < 0 ? c.longitude + 360 : c.longitude
            shMin = Swift.min(shMin, sh); shMax = Swift.max(shMax, sh)
        }
        // A ring crossing the antimeridian has a tighter span in shifted space; keeping the
        // smaller interval is what lets the bounds actually reject far-away points.
        if (shMax - shMin) < (rawMax - rawMin) {
            return HitBounds(minLat: minLat, maxLat: maxLat, minLon: shMin, maxLon: shMax, shifted: true)
        }
        return HitBounds(minLat: minLat, maxLat: maxLat, minLon: rawMin, maxLon: rawMax, shifted: false)
    }

    private static func shoelaceArea(_ ring: [CLLocationCoordinate2D]) -> Double {
        guard ring.count > 2 else { return 0 }
        var sum = 0.0
        var j = ring.count - 1
        for i in 0..<ring.count {
            sum += (ring[j].longitude * ring[i].latitude) - (ring[i].longitude * ring[j].latitude)
            j = i
        }
        return abs(sum) / 2
    }

    private static func buildHitIndex(_ ringsByCode: [String: [[CLLocationCoordinate2D]]]) -> HitIndex {
        var features: [HitFeature] = []
        features.reserveCapacity(ringsByCode.count)
        for (code, rings) in ringsByCode {
            var ringBounds: [HitBounds] = []
            ringBounds.reserveCapacity(rings.count)
            var area = 0.0
            for ring in rings {
                ringBounds.append(ringHitBounds(ring)
                    ?? HitBounds(minLat: 1, maxLat: 0, minLon: 1, maxLon: 0, shifted: false))
                area += shoelaceArea(ring)
            }
            features.append(HitFeature(code: code, area: area, rings: rings, ringBounds: ringBounds))
        }
        features.sort { $0.area != $1.area ? $0.area < $1.area : $0.code < $1.code }

        var grid: [Int: [Int]] = [:]
        for (index, feature) in features.enumerated() {
            var cells = Set<Int>()
            for b in feature.ringBounds where b.maxLat >= b.minLat {
                let laLo = Int(b.minLat.rounded(.down)), laHi = Int(b.maxLat.rounded(.down))
                let loLo = Int(b.minLon.rounded(.down)), loHi = Int(b.maxLon.rounded(.down))
                for la in laLo...laHi {
                    for lo in loLo...loHi {
                        // Shifted intervals enumerate in 0..360 space; map back to real longitudes.
                        let realLo = b.shifted && lo >= 180 ? lo - 360 : lo
                        cells.insert(HitIndex.cellKey(lat: Double(la) + 0.5, lon: Double(realLo) + 0.5))
                    }
                }
            }
            for key in cells { grid[key, default: []].append(index) }
        }
        // Feature indices were appended in ascending feature order per cell, so each candidate
        // list is already area-sorted.
        return HitIndex(features: features, grid: grid)
    }

    /// Even-odd ray cast over every ring of a feature (so interior holes correctly subtract).
    /// `ringBounds` lets rings that cannot contain the point be skipped: a point outside a closed
    /// ring crosses it an even number of times, so skipping such rings never changes the parity.
    private static func pointInRings(_ p: CLLocationCoordinate2D, _ rings: [[CLLocationCoordinate2D]],
                                     ringBounds: [HitBounds]? = nil) -> Bool {
        var inside = false
        let x = p.longitude, y = p.latitude
        for (r, ring) in rings.enumerated() where ring.count > 2 {
            if let bounds = ringBounds, r < bounds.count {
                let b = bounds[r]
                // A point outside a closed ring's bounds is exterior to it, and a ray from an
                // exterior point crosses the ring an even number of times: skipping such rings
                // never changes the even-odd parity.
                if y < b.minLat || y > b.maxLat { continue }
                let bx = b.shifted && x < 0 ? x + 360 : x
                if bx > b.maxLon || bx < b.minLon { continue }
            }
            // Carry the previous vertex instead of loading both endpoints again
            // for every edge. Keep the ray-cast arithmetic and parity unchanged.
            var previous = ring[ring.count - 1]
            for current in ring {
                let yi = current.latitude, yj = previous.latitude
                if (yi > y) != (yj > y) {
                    let xint = (previous.longitude - current.longitude) * (y - yi) / (yj - yi) + current.longitude
                    if x < xint { inside.toggle() }
                }
                previous = current
            }
        }
        return inside
    }

    /// Build label anchors (centroid + area of each country's largest ring) and per-country
    /// bounding boxes once.
    func loadAnchorsIfNeeded() {
        lock.lock(); defer { lock.unlock() }
        guard countryAnchors.isEmpty, !ringsByISO2.isEmpty else { return }
        Log.measure("gazetteer.anchors.load") {
            var out: [String: (center: CLLocationCoordinate2D, area: Double)] = [:]
            var bounds: [String: (minLat: Double, maxLat: Double, minLon: Double, maxLon: Double)] = [:]
            for (iso, polys) in ringsByISO2 {
                var best: (center: CLLocationCoordinate2D, area: Double)?
                var b = (minLat: 90.0, maxLat: -90.0, minLon: 180.0, maxLon: -180.0)
                for ring in polys where ring.count > 2 {
                    let ca = Self.centroidArea(ring)
                    if best == nil || ca.area > best!.area { best = ca }
                    for c in ring {
                        b.minLat = min(b.minLat, c.latitude); b.maxLat = max(b.maxLat, c.latitude)
                        b.minLon = min(b.minLon, c.longitude); b.maxLon = max(b.maxLon, c.longitude)
                    }
                }
                if let best { out[iso] = best }
                if b.maxLat >= b.minLat { bounds[iso] = b }
            }
            countryAnchors = out
            countryBounds = bounds
        }
    }

    /// Build per-state anchors (centroid + area of each region's largest piece) once. Requires the
    /// admin-1 geometry to be loaded first (`loadStatesIfNeeded`).
    func loadStateAnchorsIfNeeded() {
        lock.lock(); defer { lock.unlock() }
        guard stateAnchors.isEmpty, !ringsByStateCode.isEmpty else { return }
        var out: [String: (center: CLLocationCoordinate2D, area: Double)] = [:]
        var bounds: [String: (minLat: Double, maxLat: Double, minLon: Double, maxLon: Double)] = [:]
        for (code, polys) in ringsByStateCode {
            var best: (center: CLLocationCoordinate2D, area: Double)?
            var b = (minLat: 90.0, maxLat: -90.0, minLon: 180.0, maxLon: -180.0)
            for ring in polys where ring.count > 2 {
                let ca = Self.centroidArea(ring)
                if best == nil || ca.area > best!.area { best = ca }
                for c in ring {
                    b.minLat = min(b.minLat, c.latitude); b.maxLat = max(b.maxLat, c.latitude)
                    b.minLon = min(b.minLon, c.longitude); b.maxLon = max(b.maxLon, c.longitude)
                }
            }
            if let best { out[code] = best }
            if b.maxLat >= b.minLat { bounds[code] = b }
        }
        stateAnchors = out
        stateBounds = bounds
        Log.atlas.debug("State anchors built: \(out.count, privacy: .public)")
    }

    /// Shoelace centroid + absolute area (deg²) of a closed ring.
    private static func centroidArea(_ ring: [CLLocationCoordinate2D]) -> (center: CLLocationCoordinate2D, area: Double) {
        var area = 0.0, cx = 0.0, cy = 0.0
        for i in 0..<ring.count {
            let j = (i + 1) % ring.count
            let xi = ring[i].longitude, yi = ring[i].latitude
            let xj = ring[j].longitude, yj = ring[j].latitude
            let cross = xi * yj - xj * yi
            area += cross
            cx += (xi + xj) * cross
            cy += (yi + yj) * cross
        }
        area *= 0.5
        guard abs(area) > 1e-9 else {
            let lons = ring.map(\.longitude), lats = ring.map(\.latitude)
            let c = CLLocationCoordinate2D(latitude: (lats.min()! + lats.max()!) / 2,
                                           longitude: (lons.min()! + lons.max()!) / 2)
            return (c, 0)
        }
        let c = CLLocationCoordinate2D(latitude: cy / (6 * area), longitude: cx / (6 * area))
        return (c, abs(area))
    }

    nonisolated private static func rings(from feature: MKGeoJSONFeature) -> [[CLLocationCoordinate2D]] {
        var rings: [[CLLocationCoordinate2D]] = []
        for geometry in feature.geometry {
            switch geometry {
            case let polygon as MKPolygon:
                rings.append(coordinates(of: polygon))
            case let multi as MKMultiPolygon:
                for polygon in multi.polygons { rings.append(coordinates(of: polygon)) }
            default:
                break
            }
        }
        return rings
    }

    nonisolated private static func coordinates(of polygon: MKPolygon) -> [CLLocationCoordinate2D] {
        var coords = [CLLocationCoordinate2D](
            repeating: CLLocationCoordinate2D(), count: polygon.pointCount
        )
        polygon.getCoordinates(&coords, range: NSRange(location: 0, length: polygon.pointCount))
        return coords
    }
}
