//
//  Maplight.swift
//  Mapsake
//
//  Maplight's portable, privacy-preserving data model. Photo coordinates are quantized to a
//  geohash-6 cell before they reach these types. SwiftData / CloudKit therefore see only the
//  approximate origin, source flags, and earliest capture day, never raw coordinates or pixels.
//

import Foundation
import SwiftData

nonisolated enum MaplightRadius: Int, CaseIterable, Codable, Identifiable, Sendable {
    case five = 5
    case ten = 10
    case fifteen = 15

    var id: Int { rawValue }
    var kilometers: Double { Double(rawValue) }
    var label: String { "\(rawValue) km" }
}

nonisolated enum MaplightSource: UInt8, CaseIterable, Codable, Identifiable, Sendable {
    case photos = 1
    case immich = 2
    case drive = 4
    case addedPlaces = 8

    var id: UInt8 { rawValue }
    var title: String {
        switch self {
        case .photos: String(localized: "Apple Photos")
        case .immich: String(localized: "Immich")
        case .drive: String(localized: "Google Drive")
        case .addedPlaces: String(localized: "Added places")
        }
    }
    var systemImage: String {
        switch self {
        case .photos: "photo.stack.fill"
        case .immich: "server.rack"
        case .drive: "externaldrive.connected.to.line.below"
        case .addedPlaces: "mappin.and.ellipse"
        }
    }
}

nonisolated struct MaplightOrigin: Codable, Hashable, Sendable, Identifiable {
    /// Exactly six lower-case geohash characters. This is the only persisted location.
    var geohash: String
    /// OR-ed `MaplightSource.rawValue` flags.
    var sourceMask: UInt8
    /// UTC day number since 1970. nil means the source supplied no capture date.
    var earliestDay: Int32?

    var id: String { geohash }
    var sources: Set<MaplightSource> {
        Set(MaplightSource.allCases.filter { sourceMask & $0.rawValue != 0 })
    }
    var earliestDate: Date? {
        earliestDay.map { Date(timeIntervalSince1970: TimeInterval($0) * 86_400) }
    }
    var coordinate: MaplightCoordinate { MaplightGeohash.center(of: geohash) }

    init(geohash: String, sourceMask: UInt8, earliestDay: Int32?) {
        self.geohash = String(geohash.lowercased().prefix(6))
        self.sourceMask = sourceMask
        self.earliestDay = earliestDay
    }

    init(latitude: Double, longitude: Double, source: MaplightSource, date: Date?) {
        geohash = MaplightGeohash.encode(latitude: latitude, longitude: longitude, precision: 6)
        sourceMask = source.rawValue
        earliestDay = date.map(MaplightDay.number)
    }

    func merging(_ other: MaplightOrigin) -> MaplightOrigin {
        precondition(geohash == other.geohash)
        let day: Int32?
        switch (earliestDay, other.earliestDay) {
        case let (a?, b?): day = min(a, b)
        case let (a?, nil): day = a
        case let (nil, b?): day = b
        case (nil, nil): day = nil
        }
        return MaplightOrigin(geohash: geohash, sourceMask: sourceMask | other.sourceMask,
                              earliestDay: day)
    }
}

nonisolated struct MaplightCoordinate: Codable, Hashable, Sendable {
    var latitude: Double
    var longitude: Double
}

nonisolated enum MaplightDay {
    static func number(_ date: Date) -> Int32 {
        let day = floor(date.timeIntervalSince1970 / 86_400)
        return Int32(clamping: Int64(day))
    }

    static func endOfYear(_ year: Int, calendar: Calendar = Calendar(identifier: .gregorian)) -> Int32? {
        var comps = DateComponents()
        comps.calendar = calendar
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        comps.year = year + 1
        comps.month = 1
        comps.day = 1
        guard let next = comps.date else { return nil }
        return number(next.addingTimeInterval(-1))
    }
}

/// A deterministic compact payload used by `MaplightChunk`. Layout:
/// `MPL1`, count UInt32, then count × (six ASCII geohash bytes, source byte, day Int32).
/// `Int32.min` represents an undated origin. Entries are sorted by geohash.
nonisolated enum MaplightChunkCodec {
    static let version = 1
    private static let magic = Data([0x4d, 0x50, 0x4c, 0x31]) // MPL1

    static func encode(_ origins: [MaplightOrigin]) -> Data {
        let merged = MaplightOriginMerge.union(origins).sorted { $0.geohash < $1.geohash }
        var data = magic
        append(UInt32(clamping: merged.count), to: &data)
        for origin in merged {
            let hash = Array(origin.geohash.utf8.prefix(6))
            data.append(contentsOf: hash)
            if hash.count < 6 { data.append(contentsOf: repeatElement(0, count: 6 - hash.count)) }
            data.append(origin.sourceMask)
            append(UInt32(bitPattern: origin.earliestDay ?? Int32.min), to: &data)
        }
        return data
    }

    static func decode(_ data: Data?) -> [MaplightOrigin] {
        guard let data, data.count >= 8, data.prefix(4) == magic else { return [] }
        let bytes = [UInt8](data)
        let count = Int(readUInt32(bytes, 4))
        guard count >= 0, data.count == 8 + count * 11 else { return [] }
        var out: [MaplightOrigin] = []
        out.reserveCapacity(count)
        var offset = 8
        for _ in 0..<count {
            let hashBytes = Array(bytes[offset..<(offset + 6)])
            guard let hash = String(bytes: hashBytes, encoding: .ascii),
                  hash.count == 6, hash.allSatisfy(MaplightGeohash.isValidCharacter) else { return [] }
            let mask = bytes[offset + 6]
            let rawDay = Int32(bitPattern: readUInt32(bytes, offset + 7))
            out.append(MaplightOrigin(geohash: hash, sourceMask: mask,
                                      earliestDay: rawDay == Int32.min ? nil : rawDay))
            offset += 11
        }
        return MaplightOriginMerge.union(out)
    }

    private static func append(_ value: UInt32, to data: inout Data) {
        data.append(UInt8((value >> 24) & 0xff))
        data.append(UInt8((value >> 16) & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
        data.append(UInt8(value & 0xff))
    }

    private static func readUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset + 3 < bytes.count else { return 0 }
        return UInt32(bytes[offset]) << 24
            | UInt32(bytes[offset + 1]) << 16
            | UInt32(bytes[offset + 2]) << 8
            | UInt32(bytes[offset + 3])
    }
}

nonisolated enum MaplightOriginMerge {
    static func union<S: Sequence>(_ origins: S) -> [MaplightOrigin] where S.Element == MaplightOrigin {
        var byHash: [String: MaplightOrigin] = [:]
        for origin in origins where origin.geohash.count == 6 {
            if let current = byHash[origin.geohash] {
                byHash[origin.geohash] = current.merging(origin)
            } else {
                byHash[origin.geohash] = origin
            }
        }
        return byHash.values.sorted { $0.geohash < $1.geohash }
    }
}

/// Builds the read-only Maplight view of the user's selected evidence. Photo discoveries remain in
/// their permanent chunks; manual and imported places are derived live so changing this setting
/// never writes, promotes, deletes, or otherwise alters a `PlaceMark`.
enum MaplightInsightOrigins {
    static func selected(
        photoOrigins: [MaplightOrigin], marks: [PlaceMark], source: PassportInsightSource
    ) -> [MaplightOrigin] {
        var origins = source.includesPhotos ? photoOrigins : []
        if source.includesAddedPlaces { origins.append(contentsOf: addedPlaces(from: marks)) }
        return MaplightOriginMerge.union(origins)
    }

    static func addedPlaces(from marks: [PlaceMark]) -> [MaplightOrigin] {
        let eligible = marks.filter { mark in
            guard mark.source != .photo, mark.status != .next,
                  let latitude = mark.latitude, let longitude = mark.longitude,
                  latitude.isFinite, longitude.isFinite,
                  (-90...90).contains(latitude), (-180...180).contains(longitude)
            else { return false }
            return mark.kind == .country || mark.kind == .region || mark.kind == .city
                || mark.kind == .airport || mark.kind == .custom
        }
        let specificCountries = Set(eligible.compactMap { mark -> String? in
            guard mark.kind != .country else { return nil }
            return mark.countryISO2?.uppercased()
        })
        let leafRegions = Set(eligible.compactMap { mark -> String? in
            guard mark.kind == .city || mark.kind == .airport || mark.kind == .custom else {
                return nil
            }
            return mark.regionCode?.uppercased()
        })

        return eligible.compactMap { mark in
            if mark.kind == .country,
               let iso = (mark.countryISO2 ?? mark.gazetteerID)?.uppercased(),
               specificCountries.contains(iso) { return nil }
            if mark.kind == .region,
               let region = (mark.regionCode ?? mark.gazetteerID)?.uppercased(),
               leafRegions.contains(region) { return nil }
            guard let latitude = mark.latitude, let longitude = mark.longitude else { return nil }
            return MaplightOrigin(
                latitude: latitude, longitude: longitude, source: .addedPlaces,
                date: mark.presenceDays.min() ?? mark.startDate)
        }
    }

}

/// CloudKit-compatible additive model. A logical chunk is `(profileID, generationID, tileKey)`.
/// CloudKit can deliver duplicates after concurrent offline writes; reconciliation unions their
/// payloads and retains the lexicographically smallest UUID for deterministic convergence.
@Model
final class MaplightChunk {
    var id: UUID = UUID()
    var profileID: UUID = UUID()
    var generationID: UUID = UUID()
    /// Geohash prefix (currently three characters), grouping nearby origins into a small record.
    var tileKey: String = ""
    var encodedOrigins: Data?
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now

    init(id: UUID = UUID(), profileID: UUID, generationID: UUID, tileKey: String,
         origins: [MaplightOrigin], createdAt: Date = .now, updatedAt: Date = .now) {
        self.id = id
        self.profileID = profileID
        self.generationID = generationID
        self.tileKey = tileKey
        encodedOrigins = MaplightChunkCodec.encode(origins)
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var origins: [MaplightOrigin] {
        get { MaplightChunkCodec.decode(encodedOrigins) }
        set { encodedOrigins = MaplightChunkCodec.encode(newValue); updatedAt = .now }
    }

    var logicalKey: String { "\(profileID.uuidString)|\(generationID.uuidString)|\(tileKey)" }
}

nonisolated struct MaplightMergedChunk: Sendable {
    var id: UUID
    var origins: [MaplightOrigin]
    var createdAt: Date
    var updatedAt: Date
}

nonisolated enum MaplightChunkMerge {
    static func merged(_ chunks: [(id: UUID, origins: [MaplightOrigin], createdAt: Date, updatedAt: Date)])
        -> MaplightMergedChunk? {
        guard let first = chunks.first else { return nil }
        return MaplightMergedChunk(
            id: chunks.map(\.id).min { $0.uuidString < $1.uuidString } ?? first.id,
            origins: MaplightOriginMerge.union(chunks.flatMap(\.origins)),
            createdAt: chunks.map(\.createdAt).min() ?? first.createdAt,
            updatedAt: chunks.map(\.updatedAt).max() ?? first.updatedAt)
    }
}

/// Lossless, versioned backup representation. Older backups omit it; future versions can reject or
/// migrate explicitly instead of guessing at payload semantics.
nonisolated struct MaplightPortableSnapshot: Codable, Sendable {
    static let currentVersion = 1
    var version: Int = currentVersion
    var generationID: UUID
    var radius: MaplightRadius
    var origins: [MaplightOrigin]
    var exportedAt: Date

    init(generationID: UUID, radius: MaplightRadius, origins: [MaplightOrigin],
         exportedAt: Date = .now) {
        self.generationID = generationID
        self.radius = radius
        self.origins = MaplightOriginMerge.union(origins)
        self.exportedAt = exportedAt
    }
}

nonisolated struct MaplightSourceBreakdown: Codable, Hashable, Sendable {
    var source: MaplightSource
    var origins: Int
}

nonisolated struct MaplightCountryCoverage: Codable, Hashable, Sendable {
    var iso2: String
    var squareKilometers: Double
}

nonisolated struct MaplightYearSnapshot: Codable, Hashable, Sendable, Identifiable {
    var year: Int
    var squareKilometers: Double
    var landPercent: Double
    var countries: Int
    var origins: Int
    var id: Int { year }
}

nonisolated struct MaplightCoverageSnapshot: Codable, Hashable, Sendable {
    static let empty = MaplightCoverageSnapshot(
        generationID: MaplightDefaults.initialGeneration, radius: .ten, cutoffDay: nil,
        landSquareKilometers: 0, earthLandPercent: 0, countries: [],
        continents: [:], originCount: 0, sourceBreakdown: [], timeline: [],
        generalizedCells: [], calculatedAt: .distantPast)

    var generationID: UUID
    var radius: MaplightRadius
    var cutoffDay: Int32?
    var landSquareKilometers: Double
    var earthLandPercent: Double
    var countries: [MaplightCountryCoverage]
    var continents: [String: Double]
    var originCount: Int
    var sourceBreakdown: [MaplightSourceBreakdown]
    var timeline: [MaplightYearSnapshot]
    /// Geohash-4 only, for widgets, Watch, and explicitly enabled public links.
    var generalizedCells: [String]
    var calculatedAt: Date

    var countriesLit: Int { countries.filter { $0.squareKilometers > 0 }.count }
}

nonisolated enum MaplightDefaults {
    /// Every install starts in the same logical generation. Only an explicit clear/rebuild mints a
    /// new UUID, so fresh devices converge before configuration sync has arrived.
    static let initialGeneration = UUID(uuidString: "4D41504C-4947-4854-8000-000000000001")!
}

nonisolated enum MaplightGeohash {
    private static let alphabet = Array("0123456789bcdefghjkmnpqrstuvwxyz")
    private static let lookup = Dictionary(uniqueKeysWithValues: alphabet.enumerated().map { ($1, $0) })

    static func isValidCharacter(_ character: Character) -> Bool { lookup[character] != nil }

    static func encode(latitude: Double, longitude: Double, precision: Int) -> String {
        let target = max(1, min(12, precision))
        var lat = (-90.0, 90.0)
        var lon = (-180.0, 180.0)
        let inputLat = min(90, max(-90, latitude))
        let inputLon = normalizedLongitude(longitude)
        var even = true
        var bit = 0
        var value = 0
        var result = ""
        result.reserveCapacity(target)

        while result.count < target {
            if even {
                let mid = (lon.0 + lon.1) / 2
                if inputLon >= mid { value |= 1 << (4 - bit); lon.0 = mid } else { lon.1 = mid }
            } else {
                let mid = (lat.0 + lat.1) / 2
                if inputLat >= mid { value |= 1 << (4 - bit); lat.0 = mid } else { lat.1 = mid }
            }
            even.toggle()
            if bit < 4 {
                bit += 1
            } else {
                result.append(alphabet[value])
                bit = 0
                value = 0
            }
        }
        return result
    }

    static func center(of hash: String) -> MaplightCoordinate {
        let bounds = bounds(of: hash)
        return MaplightCoordinate(latitude: (bounds.minLatitude + bounds.maxLatitude) / 2,
                                  longitude: normalizedLongitude((bounds.minLongitude + bounds.maxLongitude) / 2))
    }

    static func bounds(of hash: String) -> (minLatitude: Double, maxLatitude: Double,
                                            minLongitude: Double, maxLongitude: Double) {
        var lat = (-90.0, 90.0)
        var lon = (-180.0, 180.0)
        var even = true
        for character in hash.lowercased() {
            guard let value = lookup[character] else { break }
            for mask in [16, 8, 4, 2, 1] {
                if even {
                    let mid = (lon.0 + lon.1) / 2
                    if value & mask != 0 { lon.0 = mid } else { lon.1 = mid }
                } else {
                    let mid = (lat.0 + lat.1) / 2
                    if value & mask != 0 { lat.0 = mid } else { lat.1 = mid }
                }
                even.toggle()
            }
        }
        return (lat.0, lat.1, lon.0, lon.1)
    }

    static func normalizedLongitude(_ longitude: Double) -> Double {
        var value = longitude.truncatingRemainder(dividingBy: 360)
        if value >= 180 { value -= 360 }
        if value < -180 { value += 360 }
        return value
    }
}
