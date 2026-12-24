//
//  FeaturedDestinationBoundaryStore.swift
//  Mapsake
//
//  Display-only, bundled Parks & Heritage geometry. It never participates in reverse geocoding,
//  mark resolution, imports, migrations, or persistence.
//

import CoreLocation
import Foundation
import OSLog

nonisolated struct FeaturedDestinationBoundaryBundle: Codable, Sendable {
    struct Feature: Codable, Sendable {
        let id: String
        let source: String
        let rings: [[[Double]]]
    }

    let schemaVersion: Int
    let attribution: String
    let license: String
    let licenseURL: String
    let features: [Feature]
}

enum FeaturedDestinationBoundaryStore {
    private static let bundle: FeaturedDestinationBoundaryBundle = Log.measure("parks.boundaryDecode") {
        guard let data = try? BundledMapData.load("featured-destination-boundaries.json"),
              let decoded = try? JSONDecoder().decode(FeaturedDestinationBoundaryBundle.self, from: data),
              decoded.schemaVersion == 1 else {
            Log.atlas.error("Parks & Heritage boundary bundle could not be decoded")
            return FeaturedDestinationBoundaryBundle(
                schemaVersion: 1, attribution: "", license: "", licenseURL: "", features: [])
        }
        Log.atlas.info("Loaded \(decoded.features.count, privacy: .public) Parks & Heritage boundaries")
        return decoded
    }

    private static let ringsByID: [String: [[CLLocationCoordinate2D]]] = {
        Dictionary(uniqueKeysWithValues: bundle.features.map { feature in
            let rings = feature.rings.map { ring in
                ring.compactMap { point -> CLLocationCoordinate2D? in
                    guard point.count == 2,
                          (-180...180).contains(point[0]), (-90...90).contains(point[1]) else { return nil }
                    return CLLocationCoordinate2D(latitude: point[1], longitude: point[0])
                }
            }.filter { $0.count >= 4 }
            return (feature.id, rings)
        })
    }()

    static var boundaryIDs: Set<String> { Set(ringsByID.keys) }
    static var featureCount: Int { ringsByID.count }
    static var ringCount: Int { ringsByID.values.reduce(0) { $0 + $1.count } }
    static var pointCount: Int { ringsByID.values.flatMap { $0 }.reduce(0) { $0 + $1.count } }
    static var attribution: String { bundle.attribution }
    static var licenseURL: URL? { URL(string: bundle.licenseURL) }

    static func rings(for id: String) -> [[CLLocationCoordinate2D]] {
        ringsByID[id] ?? []
    }
}
