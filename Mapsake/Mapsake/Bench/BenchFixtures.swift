//
//  BenchFixtures.swift
//  Mapsake
//
//  Deterministic datasets for the performance benchmark suite.
//  Everything here is generated arithmetically from a fixed seed: two runs on any machine produce
//  byte-identical fixtures, so benchmark timings compare across commits. Compiled into Debug and
//  Bench configurations only.
//

#if DEBUG || BENCH
import Foundation
import OSLog
import SwiftData

/// Deterministic fixture generator. `nonisolated`: fixtures are value types built on whatever
/// thread asks (test main thread, detached seeding), no UI or actor state involved.
nonisolated enum BenchFixtures {

    enum DataProfile: String, Sendable {
        case standard
        case manualOnly
        case empty
    }

    // MARK: Tiers

    /// Fixture scales. `stress` mirrors the largest real-world report we have (for example:
    /// an 82k-photo library).
    enum Tier: String, CaseIterable, Sendable {
        case small, medium, stress

        var countryCount: Int   { switch self { case .small: 20;  case .medium: 60;   case .stress: 120 } }
        var regionCount: Int    { switch self { case .small: 60;  case .medium: 200;  case .stress: 600 } }
        var cityCount: Int      { switch self { case .small: 120; case .medium: 800;  case .stress: 8_000 } }
        var airportCount: Int   { switch self { case .small: 30;  case .medium: 120;  case .stress: 300 } }
        var photoCount: Int     { switch self { case .small: 1_000; case .medium: 10_000; case .stress: 82_000 } }
        var friendCount: Int    { switch self { case .small: 2;   case .medium: 8;    case .stress: 20 } }
        var feedEventCount: Int { switch self { case .small: 100; case .medium: 1_000; case .stress: 5_000 } }
    }

    // MARK: Deterministic RNG

    /// SplitMix64: tiny, fast, deterministic. Never use SystemRandomNumberGenerator here.
    struct SplitMix64: RandomNumberGenerator {
        private var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
        /// Uniform double in [0, 1).
        mutating func unit() -> Double { Double(next() >> 11) * (1.0 / 9_007_199_254_740_992.0) }
        /// Uniform double in [-1, 1).
        mutating func signedUnit() -> Double { unit() * 2 - 1 }
    }

    /// Fixed epoch for all fixture dates (2024-06-15T12:00:00Z): fixtures must not depend on "now".
    static let baseDate = Date(timeIntervalSince1970: 1_718_452_800)

    /// A valid, tiny PNG used by Profile UI journeys. Keeping it inline makes the crop/navigation
    /// regression deterministic and avoids touching the simulator photo library.
    static let profileMediaPNG = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Wk4sAAAAASUVORK5CYII="
    )!

    // MARK: Anchors

    /// Country anchors that drive coordinate generation: (iso2, admin-1 region code, city name,
    /// lat, lon). Hardcoded so fixtures never drift with gazetteer rebuilds. The first entries
    /// deliberately include tricky border areas the region-attribution work targeted (Lithuania /
    /// Belarus, Montenegro / Bosnia, Moldova).
    static let anchors: [(iso2: String, region: String, city: String, lat: Double, lon: Double)] = [
        ("LT", "LT.VL", "Vilnius", 54.687, 25.280),
        ("BY", "BY.MI", "Minsk", 53.904, 27.561),
        ("ME", "ME.16", "Podgorica", 42.441, 19.263),
        ("BA", "BA.SRP", "Banja Luka", 44.772, 17.191),
        ("MD", "MD.57", "Chisinau", 47.010, 28.864),
        ("US", "US.CA", "San Francisco", 37.774, -122.419),
        ("US", "US.NY", "New York", 40.713, -74.006),
        ("MX", "MX.09", "Mexico City", 19.433, -99.133),
        ("CA", "CA.08", "Toronto", 43.653, -79.383),
        ("BR", "BR.27", "Sao Paulo", -23.551, -46.633),
        ("AR", "AR.07", "Buenos Aires", -34.604, -58.382),
        ("GB", "GB.ENG", "London", 51.507, -0.128),
        ("FR", "FR.11", "Paris", 48.857, 2.352),
        ("DE", "DE.16", "Berlin", 52.520, 13.405),
        ("ES", "ES.29", "Madrid", 40.417, -3.704),
        ("PT", "PT.14", "Lisbon", 38.722, -9.139),
        ("IT", "IT.07", "Rome", 41.903, 12.496),
        ("CH", "CH.ZH", "Zurich", 47.377, 8.541),
        ("AT", "AT.09", "Vienna", 48.208, 16.373),
        ("PL", "PL.78", "Warsaw", 52.230, 21.012),
        ("CZ", "CZ.52", "Prague", 50.076, 14.438),
        ("UA", "UA.12", "Kyiv", 50.450, 30.523),
        ("GR", "GR.ESYE31", "Athens", 37.984, 23.728),
        ("TR", "TR.34", "Istanbul", 41.008, 28.978),
        ("EG", "EG.11", "Cairo", 30.044, 31.236),
        ("ZA", "ZA.06", "Cape Town", -33.925, 18.424),
        ("KE", "KE.05", "Nairobi", -1.292, 36.822),
        ("IN", "IN.16", "Mumbai", 19.076, 72.878),
        ("TH", "TH.40", "Bangkok", 13.756, 100.502),
        ("VN", "VN.44", "Hanoi", 21.028, 105.804),
        ("JP", "JP.40", "Tokyo", 35.677, 139.650),
        ("KR", "KR.11", "Seoul", 37.567, 126.978),
        ("CN", "CN.23", "Shanghai", 31.230, 121.474),
        ("AU", "AU.02", "Sydney", -33.869, 151.209),
        ("NZ", "NZ.E7", "Auckland", -36.849, 174.763),
        ("IS", "IS.39", "Reykjavik", 64.147, -21.943),
        ("NO", "NO.12", "Oslo", 59.913, 10.752),
        ("SE", "SE.26", "Stockholm", 59.329, 18.069),
        ("FI", "FI.13", "Helsinki", 60.170, 24.938),
        ("NL", "NL.07", "Amsterdam", 52.368, 4.904),
    ]

    /// Real bundled gazetteer identifiers for a globally distributed subset of anchor cities.
    /// Only the first matching city occurrence uses these IDs; the remaining high-volume rows
    /// keep their synthetic IDs so benchmark cardinality and workload shape stay unchanged.
    static let worldClockCityIDs: [String: String] = [
        "New York": "5128581",
        "Toronto": "6167865",
        "Sao Paulo": "3448439",
        "Berlin": "2950159",
        "Cape Town": "3369157",
        "Tokyo": "1850147",
        "Sydney": "2147714",
    ]

    /// Extra ISO2 codes (beyond the anchors) so the stress tier reaches 120 marked countries.
    static let extraISO2: [String] = [
        "IE", "BE", "LU", "DK", "EE", "LV", "SK", "HU", "RO", "BG", "HR", "SI", "RS", "MK", "AL",
        "XK", "CY", "MT", "AD", "MC", "SM", "LI", "MA", "TN", "DZ", "LY", "SN", "GH", "NG", "ET",
        "TZ", "UG", "RW", "MZ", "NA", "BW", "ZW", "ZM", "MG", "MU", "SA", "AE", "QA", "KW", "BH",
        "OM", "JO", "LB", "IL", "IQ", "IR", "PK", "BD", "LK", "NP", "MM", "KH", "LA", "MY", "SG",
        "ID", "PH", "TW", "HK", "MO", "MN", "KZ", "UZ", "KG", "TJ", "TM", "AF", "GE", "AM", "AZ",
        "RU", "PE", "CL", "CO", "VE", "EC", "BO", "PY", "UY", "GY", "SR", "PA", "CR", "NI", "HN",
        "SV", "GT", "BZ", "CU", "JM", "HT", "DO", "PR", "BS", "BB", "TT", "FJ", "PG", "WS", "TO",
    ]

    /// A visually balanced supplement used only by the App Store preview fixture. The regular
    /// medium tier stays fixed for benchmark comparisons; these lightweight country marks make
    /// the recorded globe feel traveled without adding more photo-index or feed-event work.
    static let previewSupplementISO2: [String] = [
        // Africa
        "MA", "TN", "DZ", "SN", "GH", "NG", "ET", "TZ", "UG", "RW", "MZ", "NA", "BW", "ZW", "ZM", "MG", "MU",
        // Middle East and Asia
        "SA", "AE", "QA", "OM", "JO", "IL", "PK", "LK", "NP", "MY", "SG", "ID", "PH", "TW", "MN", "KZ", "GE", "AM", "AZ", "RU",
        // South and Central America, the Caribbean, and the Pacific
        "PE", "CL", "CO", "VE", "EC", "BO", "PY", "UY", "PA", "CR", "GT", "CU", "JM", "DO", "PR", "BS", "BB", "TT", "FJ", "PG", "WS", "TO",
    ]

    /// The marked-country list for a tier (anchor countries first, then extras).
    static func countryCodes(tier: Tier) -> [String] {
        let anchorISO2 = anchors.map(\.iso2)
        var seen = Set<String>()
        var out: [String] = []
        for c in anchorISO2 + extraISO2 where seen.insert(c).inserted { out.append(c) }
        return Array(out.prefix(tier.countryCount))
    }

    // MARK: SwiftData seeding

    /// A throwaway store with the exact app schema.
    @MainActor
    static func makeInMemoryContainer() -> ModelContainer {
        MapsakeApp.makeInMemoryContainer()
    }

    /// Only for replacing the synthetic UI fixture or an in-memory test world. The UI caller is
    /// simulator-gated; none of this file is present in a Release archive.
    @MainActor
    static func clearSeededWorld(in context: ModelContext) {
        for mark in (try? context.fetch(FetchDescriptor<PlaceMark>())) ?? [] {
            context.delete(mark)
        }
        for profile in (try? context.fetch(FetchDescriptor<Profile>())) ?? [] {
            context.delete(profile)
        }
        for record in (try? context.fetch(FetchDescriptor<SyncedConfigurationRecord>())) ?? [] where record.key.hasPrefix(TravelPersonalization.prefix) {
            context.delete(record)
        }
        context.saveLogging("replace synthetic benchmark world")
    }

    /// Seed a deterministic marked world (profile + country/region/city/airport PlaceMarks)
    /// into `context`. Returns the profile. Counts follow the tier.
    @MainActor
    @discardableResult
    static func seed(
        into context: ModelContext, tier: Tier, dataProfile: DataProfile = .standard
    ) -> Profile {
        let profile = Profile(displayName: "Bench User")
        profile.homeName = "Berlin"
        profile.homeCountryISO2 = "DE"
        try? profile.replaceAdditionalHomes([
            ProfileHome(
                name: "Toronto", subtitle: nil, countryISO2: "CA",
                regionCode: "CA.08", latitude: 43.653, longitude: -79.383),
            ProfileHome(
                name: "Tokyo", subtitle: nil, countryISO2: "JP",
                regionCode: "JP.40", latitude: 35.677, longitude: 139.650),
            ProfileHome(
                name: "Sydney", subtitle: nil, countryISO2: "AU",
                regionCode: "AU.02", latitude: -33.869, longitude: 151.209),
        ])
        context.insert(profile)

        var rng = SplitMix64(seed: 0xBE9C)
        let countries = countryCodes(tier: tier)
        let day: TimeInterval = 86_400

        for (i, iso2) in countries.enumerated() {
            let start = baseDate.addingTimeInterval(-Double(30 + i * 11) * day)
            let presenceDays = (0..<(2 + i % 9)).map {
                start.addingTimeInterval(Double($0) * day)
            }
            context.insert(PlaceMark(
                status: i % 9 == 0 ? .next : (i % 7 == 0 ? .lived : .visited),
                kind: .country,
                gazetteerID: iso2,
                name: "Country \(iso2)",
                countryISO2: iso2,
                startDate: start,
                endDate: start.addingTimeInterval(Double(2 + i % 9) * day),
                note: dataProfile == .manualOnly && i % 4 == 0
                    ? "Manual country note \(i)" : nil,
                presenceDays: presenceDays,
                photoCount: dataProfile == .manualOnly ? 0 : (i % 5 == 0 ? 0 : (i * 13) % 400),
                source: dataProfile == .manualOnly ? .manual : (i % 3 == 0 ? .imported : .manual)))
        }
        if optionalEntityFixtureRequested {
            supplementOptionalEntityWorld(in: context, save: false)
        }
        // Regions/cities/airports cycle through the anchors so hierarchy fields stay plausible.
        for i in 0..<tier.regionCount {
            let a = anchors[i % anchors.count]
            context.insert(PlaceMark(
                // Exercise every Atlas lens at every geography. Keeping all fixture regions in
                // Visited made a Visited -> Combined switch a legitimate no-op in region mode,
                // which left the endurance benchmark unable to distinguish a stale map from an
                // unchanged map. Two deterministic sentinels preserve the established visited
                // workload and total cardinality while proving the other lenses really render.
                status: i == 0 ? .next : (i == 1 ? .lived : .visited), kind: .region,
                gazetteerID: "\(a.region)#\(i / anchors.count)",
                name: "Region \(i)",
                latitude: a.lat + rng.signedUnit(), longitude: a.lon + rng.signedUnit(),
                countryISO2: a.iso2, regionCode: a.region,
                startDate: baseDate.addingTimeInterval(-Double(i) * day),
                note: dataProfile == .manualOnly && i % 9 == 0
                    ? "Manual region note \(i)" : nil,
                photoCount: dataProfile == .manualOnly ? 0 : (i * 7) % 120,
                source: dataProfile == .manualOnly ? .manual : .photo))
        }
        for i in 0..<tier.cityCount {
            let a = anchors[i % anchors.count]
            let worldClockID = i < anchors.count ? worldClockCityIDs[a.city] : nil
            context.insert(PlaceMark(
                status: i == 0 ? .next : (i == 1 ? .lived : .visited), kind: .city,
                gazetteerID: worldClockID ?? "bench-city-\(i)",
                name: worldClockID == nil ? "City \(i)" : a.city,
                latitude: a.lat + rng.signedUnit() * 0.8, longitude: a.lon + rng.signedUnit() * 0.8,
                countryISO2: a.iso2, regionCode: a.region,
                startDate: baseDate.addingTimeInterval(-Double(i % 700) * day),
                note: dataProfile == .manualOnly && i % 11 == 0
                    ? "Manual city note \(i)" : nil,
                photoCount: dataProfile == .manualOnly ? 0 : (i * 3) % 60,
                source: dataProfile == .manualOnly ? .manual : .photo))
        }
        for i in 0..<tier.airportCount {
            let a = anchors[i % anchors.count]
            context.insert(PlaceMark(
                status: .visited, kind: .airport,
                gazetteerID: "bench-apt-\(i)",
                name: "Airport \(i)",
                latitude: a.lat + 0.1, longitude: a.lon - 0.1,
                countryISO2: a.iso2, regionCode: a.region,
                startDate: baseDate.addingTimeInterval(-Double(i % 300) * day),
                note: dataProfile == .manualOnly && i % 13 == 0
                    ? "Manual airport note \(i)" : nil,
                photoCount: dataProfile == .manualOnly ? 0 : (i * 2) % 10,
                source: dataProfile == .manualOnly ? .manual : .imported))
        }
        context.saveLogging("bench fixture seed")
        Log.app.info("BenchFixtures seeded tier \(tier.rawValue, privacy: .public), profile \(dataProfile.rawValue, privacy: .public): \(countries.count) countries, \(tier.regionCount) regions, \(tier.cityCount) cities, \(tier.airportCount) airports")
        return profile
    }

    /// Adds the exact optional-country regression fixtures without rebuilding the surrounding
    /// benchmark world. UI suites share one simulator install, so a later test can request these
    /// records after the standard fixture has already been seeded. This helper is additive and
    /// idempotent; it never replaces or edits an existing mark.
    @MainActor
    static func supplementOptionalEntityWorld(
        in context: ModelContext, save: Bool = true, force: Bool = false
    ) {
        guard force || optionalEntityFixtureRequested else { return }
        let requested = ["GL", "SJ", "XT", "VG", "HK", "MO", "FO", "PR"]
        let existing: Set<String> = Set(((try? context.fetch(FetchDescriptor<PlaceMark>())) ?? []).compactMap { mark -> String? in
            guard mark.kind == .country, mark.status == .visited else { return nil }
            return mark.countryISO2.map(normalizedISO2(_:))
        })
        let day: TimeInterval = 86_400
        for (index, code) in requested.enumerated() where !existing.contains(code) {
            context.insert(PlaceMark(
                status: .visited, kind: .country, gazetteerID: code,
                name: WorldCount.optionalEntityByID[code]?.name ?? code,
                countryISO2: code,
                startDate: baseDate.addingTimeInterval(-Double(500 + index) * day),
                presenceDays: [baseDate.addingTimeInterval(-Double(500 + index) * day)],
                photoCount: 0, source: .manual))
        }
        if save { context.saveLogging("optional country inventory benchmark fixture") }
    }

    private static var optionalEntityFixtureRequested: Bool {
        UserDefaults.standard.bool(forKey: "benchOptionalEntities")
            || ProcessInfo.processInfo.arguments.contains("-benchOptionalEntities")
    }

    /// Adds only country-level marks, keeping the App Store tour broad and colorful while the
    /// underlying medium fixture remains fast enough for smooth Simulator capture.
    @MainActor
    static func supplementAppPreviewWorld(in context: ModelContext, tier: Tier) {
        let existing = Set(countryCodes(tier: tier))
        let day: TimeInterval = 86_400
        for (offset, iso2) in previewSupplementISO2.filter({ !existing.contains($0) }).enumerated() {
            let start = baseDate.addingTimeInterval(-Double(900 + offset * 13) * day)
            let presenceDays = (0..<(3 + offset % 8)).map {
                start.addingTimeInterval(Double($0) * day)
            }
            context.insert(PlaceMark(
                status: offset % 13 == 0 ? .next : (offset % 11 == 0 ? .lived : .visited),
                kind: .country,
                gazetteerID: iso2,
                name: "Country \(iso2)",
                countryISO2: iso2,
                startDate: start,
                endDate: start.addingTimeInterval(Double(3 + offset % 8) * day),
                presenceDays: presenceDays,
                photoCount: 12 + (offset * 17) % 240,
                source: offset % 3 == 0 ? .imported : .manual
            ))
        }
        context.saveLogging("app preview world supplement")
        Log.app.info("App preview world supplemented with \(self.previewSupplementISO2.count, privacy: .public) balanced country marks")
    }

    // MARK: Photo fixtures

    /// Deterministic photo points spread around the anchors (roughly log-normal per anchor, with
    /// deliberate border clusters near the tricky anchor pairs). Used for cluster/region benches.
    static func photoPoints(tier: Tier) -> [LocatedPoint] {
        var rng = SplitMix64(seed: 0x9107_0BE9)
        var out: [LocatedPoint] = []
        out.reserveCapacity(tier.photoCount)
        let day: TimeInterval = 86_400
        for i in 0..<tier.photoCount {
            let a = anchors[i % anchors.count]
            // ~85% cluster tightly around the anchor city, 15% roam the country (±1.5 deg).
            let spread = rng.unit() < 0.85 ? 0.08 : 1.5
            out.append(LocatedPoint(
                lat: a.lat + rng.signedUnit() * spread,
                lon: a.lon + rng.signedUnit() * spread,
                date: baseDate.addingTimeInterval(-Double((i * 37) % 1_460) * day + Double(i % 86_000)),
                city: nil, state: nil, country: nil))
        }
        return out
    }

    /// Deterministic photo-metadata cache payload (asset id -> PhotoMeta), mirroring what the
    /// Photos importer caches. A slice carries high altitude/speed (in-flight shots) and
    /// screenshot/edited flags so the record filters have something to drop.
    static func photoMetadataPayload(tier: Tier) -> [String: PhotoMeta] {
        var rng = SplitMix64(seed: 0xCAFE_F00D)
        var out: [String: PhotoMeta] = [:]
        out.reserveCapacity(tier.photoCount)
        let devices = ["iPhone 15 Pro", "iPhone 13 mini", "iPad Pro (11-inch)", "Canon EOS R6"]
        let day: TimeInterval = 86_400
        for i in 0..<tier.photoCount {
            let a = anchors[i % anchors.count]
            let spread = rng.unit() < 0.85 ? 0.08 : 1.5
            let inFlight = i % 50 == 49   // 2% shot from a plane
            out["bench-\(String(format: "%06d", i))"] = PhotoMeta(
                lat: a.lat + rng.signedUnit() * spread,
                lon: a.lon + rng.signedUnit() * spread,
                date: baseDate.addingTimeInterval(-Double((i * 37) % 1_460) * day + Double(i % 86_000)),
                device: devices[i % devices.count],
                altitude: inFlight ? 10_000 + rng.unit() * 1_500 : 5 + rng.unit() * 300,
                speed: inFlight ? 230 + rng.unit() * 30 : rng.unit() * 2,
                screenshot: i % 40 == 7,
                edited: i % 25 == 3)
        }
        // A deterministic in-boundary asset lets the park detail UI exercise its real Photos tab
        // without PhotoKit or network access. It replaces one generated point, preserving tier size.
        if tier.photoCount > 0 {
            out["bench-000000"] = PhotoMeta(
                lat: 44.60, lon: -110.50, date: baseDate,
                device: "iPhone 15 Pro", altitude: 2_350, speed: 0,
                screenshot: false, edited: false)
        }
        return out
    }

    /// Constellation planner spots derived from the photo payload (same shape the indexer feeds
    /// the planner: asset id + meta).
    static func constellationSpots(tier: Tier) -> [(id: String, meta: PhotoMeta)] {
        photoMetadataPayload(tier: tier)
            .sorted { $0.key < $1.key }
            .map { (id: $0.key, meta: $0.value) }
    }
}
#endif
