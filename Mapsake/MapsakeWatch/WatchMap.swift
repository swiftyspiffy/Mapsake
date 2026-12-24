//
//  WatchMap.swift
//  MapsakeWatch
//
//  A tiny equirectangular world map drawn from the bundled country polygons, with
//  visited countries filled. Geometry is loaded once via MKGeoJSONDecoder.
//

import SwiftUI
import MapKit

final class WatchGeometry {
    static let shared = WatchGeometry()
    let rings: [String: [[CLLocationCoordinate2D]]]

    private struct ISOProp: Decodable { let iso_a2: String? }

    private init() {
        var map: [String: [[CLLocationCoordinate2D]]] = [:]
        if let url = Bundle.main.url(forResource: "countries-110m", withExtension: "geojson"),
           let data = try? Data(contentsOf: url),
           let objects = try? MKGeoJSONDecoder().decode(data) {
            for case let feature as MKGeoJSONFeature in objects {
                guard let pd = feature.properties,
                      let iso = (try? JSONDecoder().decode(ISOProp.self, from: pd))?.iso_a2,
                      iso.count == 2 else { continue }
                var rings: [[CLLocationCoordinate2D]] = []
                for geometry in feature.geometry {
                    if let p = geometry as? MKPolygon { rings.append(Self.coords(p)) }
                    else if let m = geometry as? MKMultiPolygon { for p in m.polygons { rings.append(Self.coords(p)) } }
                }
                if !rings.isEmpty { map[iso, default: []].append(contentsOf: rings) }
            }
        }
        rings = map
    }

    private static func coords(_ p: MKPolygon) -> [CLLocationCoordinate2D] {
        var c = [CLLocationCoordinate2D](repeating: .init(), count: p.pointCount)
        p.getCoordinates(&c, range: NSRange(location: 0, length: p.pointCount))
        return c
    }
}

struct WatchMap: View {
    let visitedISO: Set<String>
    let livedISO: Set<String>
    let nextISO: Set<String>
    let visited: Color
    let lived: Color
    let next: Color

    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width / 360, size.height / 180)
            let offX = (size.width - 360 * s) / 2
            let offY = (size.height - 180 * s) / 2
            for (iso, polys) in WatchGeometry.shared.rings {
                let color: Color = if livedISO.contains(iso) {
                    lived
                } else if visitedISO.contains(iso) {
                    visited
                } else if nextISO.contains(iso) {
                    next
                } else {
                    Color(white: 0.25)
                }
                for ring in polys where ring.count > 2 {
                    var path = Path()
                    for (i, c) in ring.enumerated() {
                        let x = offX + (c.longitude + 180) / 360 * 360 * s
                        let y = offY + (90 - c.latitude) / 180 * 180 * s
                        if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    path.closeSubpath()
                    ctx.fill(path, with: .color(color))
                }
            }
        }
        .background(Color.black)
    }
}
