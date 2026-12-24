//
//  DeriveEquivalence.swift
//  MapsakeBenchTests
//
//  The derivation-optimization safety net: a FROZEN reference copy of the pre-optimization
//  photo-region derivation (naive per-country bounds, full even-odd ray cast, per-call cell memo)
//  run against the live ImportEngine.derivePhotoMarks over the deterministic fixtures. The two
//  outputs must match place-for-place: derivation writes user-visible marks, so the geometry
//  optimizations (deferred country lookup, antimeridian bounds, ring skipping, candidate grid,
//  persisted cell cache) are only allowed to make it FASTER, never different.
//
//  Overlap rule: running this guard against the PRE-optimization engine exposed that points
//  inside overlapping polygons (capital enclaves: Berlin in Brandenburg, Seoul in Gyeonggi,
//  Kyiv City in its oblast) were resolved by per-launch-random Dictionary order. Both this
//  reference and the engine therefore order candidates by ascending polygon area, so the
//  most specific feature (the enclave) deterministically wins: a Berlin photo marks Berlin.
//  Any remaining diff prints for manual review and fails the test.
//
//  Class name deliberately sorts AFTER GeometryBench: this test loads the full geometry, which
//  would otherwise destroy the cold-decode scenarios that must measure first touch.
//

import CoreLocation
import XCTest
@testable import Mapsake

final class PhotoDeriveEquivalence: XCTestCase {

    // MARK: Frozen reference hit-testing (reference algorithm, sorted candidate order)

    private struct RefBounds {
        let minLat: Double, maxLat: Double, minLon: Double, maxLon: Double
        func contains(_ lat: Double, _ lon: Double) -> Bool {
            lat >= minLat && lat <= maxLat && lon >= minLon && lon <= maxLon
        }
    }

    /// Naive min/max bounds over all rings, exactly as the reference store computed them
    /// (antimeridian flaw included: that flaw only ADDED candidate tests, never changed results).
    private static func naiveBounds(_ rings: [[CLLocationCoordinate2D]]) -> RefBounds? {
        guard let first = rings.first?.first else { return nil }
        var b = RefBounds(minLat: first.latitude, maxLat: first.latitude,
                          minLon: first.longitude, maxLon: first.longitude)
        for ring in rings {
            for c in ring {
                b = RefBounds(minLat: Swift.min(b.minLat, c.latitude),
                              maxLat: Swift.max(b.maxLat, c.latitude),
                              minLon: Swift.min(b.minLon, c.longitude),
                              maxLon: Swift.max(b.maxLon, c.longitude))
            }
        }
        return b
    }

    /// Frozen copy of the engine's even-odd ray cast (ray toward +longitude; no per-ring
    /// bounds, no early-out).
    private static func refPointInRings(_ lat: Double, _ lon: Double,
                                        _ rings: [[CLLocationCoordinate2D]]) -> Bool {
        var inside = false
        for ring in rings where ring.count > 2 {
            var j = ring.count - 1
            for i in 0..<ring.count {
                let yi = ring[i].latitude, yj = ring[j].latitude
                if (yi > lat) != (yj > lat) {
                    let xint = (ring[j].longitude - ring[i].longitude) * (lat - yi) / (yj - yi) + ring[i].longitude
                    if lon < xint { inside.toggle() }
                }
                j = i
            }
        }
        return inside
    }

    /// Total |shoelace| area in squared degrees: the specificity rank for overlap resolution.
    private static func refArea(_ rings: [[CLLocationCoordinate2D]]) -> Double {
        var total = 0.0
        for ring in rings where ring.count > 2 {
            var sum = 0.0
            var j = ring.count - 1
            for i in 0..<ring.count {
                sum += (ring[j].longitude * ring[i].latitude) - (ring[i].longitude * ring[j].latitude)
                j = i
            }
            total += abs(sum) / 2
        }
        return total
    }

    private struct RefGeometry {
        let countryRings: [(iso: String, rings: [[CLLocationCoordinate2D]], bounds: RefBounds)]
        let stateRings: [(code: String, rings: [[CLLocationCoordinate2D]], bounds: RefBounds)]

        func countryISO2(_ lat: Double, _ lon: Double) -> String? {
            for entry in countryRings where entry.bounds.contains(lat, lon) {
                if PhotoDeriveEquivalence.refPointInRings(lat, lon, entry.rings) { return entry.iso }
            }
            return nil
        }

        func region(_ lat: Double, _ lon: Double) -> String? {
            for entry in stateRings where entry.bounds.contains(lat, lon) {
                if PhotoDeriveEquivalence.refPointInRings(lat, lon, entry.rings) { return entry.code }
            }
            return nil
        }
    }

    private static func buildRefGeometry() -> RefGeometry {
        let store = CountryGeometryStore.shared
        store.loadIfNeeded()
        store.loadStatesIfNeeded()
        func build(_ source: [String: [[CLLocationCoordinate2D]]])
            -> [(String, [[CLLocationCoordinate2D]], RefBounds, Double)] {
            source.compactMap { (code, rings) -> (String, [[CLLocationCoordinate2D]], RefBounds, Double)? in
                guard let b = naiveBounds(rings) else { return nil }
                return (code, rings, b, refArea(rings))
            }
            // Ascending (area, code): the most specific containing feature wins (enclave rule).
            .sorted { $0.3 != $1.3 ? $0.3 < $1.3 : $0.0 < $1.0 }
        }
        let countries = build(store.ringsByISO2)
        let states = build(store.ringsByStateCode)
        return RefGeometry(countryRings: countries.map { (iso: $0.0, rings: $0.1, bounds: $0.2) },
                           stateRings: states.map { (code: $0.0, rings: $0.1, bounds: $0.2) })
    }

    // MARK: Frozen reference derivation (verbatim reference resolvePhotoRegions logic)

    private static func refResolvePhotoRegions(_ points: [LocatedPoint],
                                               geometry: RefGeometry) -> [ResolvedLocale] {
        let gaz = GazetteerService.shared
        let blacklist = RecordSettings.blacklist
        let cellDeg = 0.02
        struct Cell: Hashable { let x: Int; let y: Int }
        var cellInfo: [Cell: (iso: String, region: String?)] = [:]
        var regionCache: [String: GazetteerPlace?] = [:]
        var countryCache: [String: GazetteerPlace?] = [:]
        func regionOf(_ code: String) -> GazetteerPlace? {
            if let c = regionCache[code] { return c }
            let r = gaz.region(code: code); regionCache[code] = r; return r
        }
        func countryOf(_ iso: String) -> GazetteerPlace? {
            if let c = countryCache[iso] { return c }
            let c = gaz.country(iso2: iso); countryCache[iso] = c; return c
        }
        var byKey: [String: ResolvedLocale] = [:]
        func bump(_ kind: PlaceKind, _ id: String, _ date: Date?, _ make: () -> ResolvedLocale) {
            let key = "\(kind.rawValue):\(id)"
            if var loc = byKey[key] {
                if let d = date {
                    loc.firstDate = Swift.min(loc.firstDate ?? d, d)
                    loc.lastDate = Swift.max(loc.lastDate ?? d, d)
                    loc.days.insert(Calendar.current.startOfDay(for: d))
                }
                loc.photoCount += 1
                byKey[key] = loc
            } else {
                var loc = make()
                loc.photoCount = 1
                if let d = date { loc.firstDate = d; loc.lastDate = d; loc.days = [Calendar.current.startOfDay(for: d)] }
                byKey[key] = loc
            }
        }
        for p in points {
            if abs(p.lat) < 0.0001 && abs(p.lon) < 0.0001 { continue }
            let cell = Cell(x: Int((p.lon / cellDeg).rounded(.down)), y: Int((p.lat / cellDeg).rounded(.down)))
            let info: (iso: String, region: String?)
            if let precise = CountryAttributionResolver.microstateOverride(lat: p.lat, lon: p.lon) {
                // Vatican attribution is an intentional product correction. Keep it
                // outside the frozen 2 km cell cache so nearby Italian fixture points stay Italian.
                info = (precise.iso2, precise.regionCode)
            } else if let cached = cellInfo[cell] {
                info = cached
            } else {
                let polyReg = geometry.region(p.lat, p.lon)
                let polyCtry = geometry.countryISO2(p.lat, p.lon)?.uppercased()
                let nc: GazetteerPlace? = (polyReg == nil || polyCtry == nil) ? gaz.nearestCity(lat: p.lat, lon: p.lon) : nil
                let regCode = polyReg ?? nc?.regionCode
                var iso = regCode.flatMap { regionOf($0)?.countryISO2 }?.uppercased()
                if iso == nil { iso = polyCtry ?? nc?.countryISO2?.uppercased() }
                info = (iso ?? "", regCode)
                cellInfo[cell] = info
            }
            let iso = info.iso
            guard !iso.isEmpty, blacklist[RecordSettings.blacklistKey(.country, iso)] == nil else { continue }
            let country = countryOf(iso)
            if let cc = country?.continentCode, blacklist[RecordSettings.blacklistKey(.continent, cc)] != nil { continue }
            bump(.country, iso, p.date) {
                ResolvedLocale(kind: .country, gazetteerID: iso,
                               name: country?.name ?? gaz.countryName(forISO2: iso) ?? iso,
                               countryISO2: iso, regionCode: nil, continentCode: country?.continentCode,
                               lat: country?.latitude, lon: country?.longitude,
                               firstDate: nil, lastDate: nil, photoCount: 0)
            }
            if let rc = info.region, !rc.isEmpty,
               blacklist[RecordSettings.blacklistKey(.region, rc)] == nil,
               let region = regionOf(rc) {
                bump(.region, rc, p.date) {
                    ResolvedLocale(kind: .region, gazetteerID: rc, name: region.name,
                                   countryISO2: (region.countryISO2 ?? iso).uppercased(),
                                   regionCode: rc, continentCode: nil,
                                   lat: region.latitude, lon: region.longitude,
                                   firstDate: nil, lastDate: nil, photoCount: 0)
                }
            }
        }
        return Array(byKey.values)
    }

    /// City attribution uses the live adaptive clustering policy; this frozen reference guards
    /// the independent country/region geometry pass and the combined output contract.
    private static func refDerive(_ points: [LocatedPoint], geometry: RefGeometry) -> [ResolvedLocale] {
        let cityAirport = ImportEngine.resolve(ImportEngine.clustersToPlaces(ImportEngine.photoCityClusters(points)))
            .filter { $0.kind == .city || $0.kind == .airport }
        return cityAirport + refResolvePhotoRegions(points, geometry: geometry)
    }

    // MARK: Canonical comparison

    private struct CanonicalPlace: Equatable, CustomStringConvertible {
        let key: String
        let name: String
        let iso: String
        let region: String?
        let photoCount: Int
        let dayCount: Int
        let firstDate: Date?
        let lastDate: Date?
        var description: String {
            "\(key) name=\(name) iso=\(iso) region=\(region ?? "-") photos=\(photoCount) days=\(dayCount)"
        }
    }

    private static func canonicalize(_ locales: [ResolvedLocale]) -> [CanonicalPlace] {
        locales.map {
            CanonicalPlace(key: "\($0.kind.rawValue):\($0.gazetteerID)", name: $0.name,
                           iso: $0.countryISO2, region: $0.regionCode,
                           photoCount: $0.photoCount, dayCount: $0.days.count,
                           firstDate: $0.firstDate, lastDate: $0.lastDate)
        }
        .sorted { $0.key < $1.key }
    }

    // MARK: The test

    func test_derive_matches_reference() throws {
        try XCTSkipUnless(Bench.allowsPersistentStores,
                          "skipped on a real device: this scenario seeds/resets persistent app stores")
        let tier: BenchFixtures.Tier = BenchTiers.includes(.stress) ? .stress : .medium
        try XCTSkipUnless(BenchTiers.includes(tier), "no eligible tier enabled for this run")

        PhotoMetadataStore.reset()
        defer { PhotoMetadataStore.reset() }
        GeoCellCache.reset()
        defer { GeoCellCache.reset() }
        _ = PhotoMetadataStore.merge(BenchFixtures.photoMetadataPayload(tier: tier))

        let geometry = Self.buildRefGeometry()
        XCTAssertGreaterThan(geometry.countryRings.count, 150, "reference geometry should cover the world")

        let cache = PhotoMetadataStore.load()
        let filteredPoints = PhotoMetadataStore.filteredPoints(cache)
        let allPoints = PhotoMetadataStore.allPoints(cache)
        let refFiltered = ImportEngine.applyMinCounts(Self.refDerive(filteredPoints, geometry: geometry))
        let refCovered = filteredPoints.count == allPoints.count
            ? Set(refFiltered.map { "\($0.kind.rawValue):\($0.gazetteerID)" })
            : Set(Self.refDerive(allPoints, geometry: geometry).map { "\($0.kind.rawValue):\($0.gazetteerID)" })

        let live = try XCTUnwrap(ImportEngine.derivePhotoMarks(), "live derivation should produce a result")

        let refCanon = Self.canonicalize(refFiltered)
        let liveCanon = Self.canonicalize(live.filtered)
        if refCanon != liveCanon {
            let refKeys = Dictionary(uniqueKeysWithValues: refCanon.map { ($0.key, $0) })
            let liveKeys = Dictionary(uniqueKeysWithValues: liveCanon.map { ($0.key, $0) })
            for key in Set(refKeys.keys).union(liveKeys.keys).sorted() {
                let r = refKeys[key], l = liveKeys[key]
                if r != l {
                    print("EQUIVALENCE DIFF \(key): reference=\(r?.description ?? "absent") live=\(l?.description ?? "absent")")
                }
            }
        }
        XCTAssertEqual(refCanon, liveCanon,
                       "optimized derivation must produce identical marks (diffs printed above)")
        XCTAssertEqual(refCovered, live.coveredKeys,
                       "covered-keys set must match the reference")
        XCTAssertEqual(live.cachedAssetCount, tier.photoCount)

        // The persisted cell cache must be semantically transparent: the first live run above
        // persisted it, so a second run is fully warm and must produce identical output.
        let warm = try XCTUnwrap(ImportEngine.derivePhotoMarks(), "warm derivation should produce a result")
        XCTAssertEqual(Self.canonicalize(warm.filtered), liveCanon,
                       "warm (cell-cached) derivation must match the cold output")
        XCTAssertEqual(warm.coveredKeys, live.coveredKeys)
    }
}
