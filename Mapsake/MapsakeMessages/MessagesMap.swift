//
//  MessagesMap.swift
//  MapsakeMessages
//
//  Self-contained art for the iMessage extension: a tiny equirectangular world map drawn from the
//  bundled country polygons (so we can render the user's actual filled map as a sticker / card, not
//  just flags), plus a passport-stamp sticker and a stat badge. Geometry loads once via
//  MKGeoJSONDecoder, mirroring the watch's WatchMap. Everything renders to a UIImage via ImageRenderer.
//

import SwiftUI
import MapKit

// MARK: - Geometry (bundled countries-110m.geojson)

final class MessagesGeometry {
    static let shared = MessagesGeometry()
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

// MARK: - Mini world map (filled per lens)

/// An equirectangular world map: each country filled by `fills[iso]`, the rest in `base`.
struct MiniMap: View {
    let fills: [String: Color]
    var base: Color = Color(white: 0.22)

    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width / 360, size.height / 180)
            let offX = (size.width - 360 * s) / 2
            let offY = (size.height - 180 * s) / 2
            for (iso, polys) in MessagesGeometry.shared.rings {
                let color = fills[iso] ?? base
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
    }
}

// MARK: - Sticker / card art

/// A square map sticker: the filled world on a dark rounded tile with a small stat caption.
struct MapStickerTile: View {
    let fills: [String: Color]
    let caption: String
    let accent: Color

    var body: some View {
        VStack(spacing: 10) {
            MiniMap(fills: fills)
                .frame(width: 300, height: 150)
            HStack(spacing: 7) {
                Circle().fill(accent).frame(width: 12, height: 12)
                Text(caption)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 340, height: 250)
        .background(
            RoundedRectangle(cornerRadius: 36, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.12), .black], startPoint: .top, endPoint: .bottom))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 36, style: .continuous)
                .strokeBorder(accent.opacity(0.45), lineWidth: 2)
        )
    }
}

/// A passport-style ink stamp for one country: a double ring in the lens color, the flag, and the
/// country code, tilted a touch for a hand-stamped feel.
struct PassportStamp: View {
    let iso: String
    let accent: Color

    private var tilt: Double {
        // Deterministic per country so a sticker doesn't jump each render: -10...+10 degrees.
        let h = iso.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return Double(h % 21) - 10
    }

    var body: some View {
        ZStack {
            Circle().strokeBorder(accent, lineWidth: 7)
            Circle().strokeBorder(accent.opacity(0.55), lineWidth: 2).padding(11)
            VStack(spacing: 2) {
                Text(flagEmoji(iso)).font(.system(size: 74))
                Text(iso).font(.system(size: 24, weight: .heavy, design: .rounded))
                    .foregroundStyle(accent)
                    .tracking(2)
            }
        }
        .frame(width: 200, height: 200)
        .padding(10)
        .rotationEffect(.degrees(tilt))
    }
}

/// A bold stat badge: a big value over a label, on the lens color.
struct StatBadge: View {
    let value: String
    let label: String
    let accent: Color

    var body: some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 52, weight: .heavy, design: .rounded))
                .foregroundStyle(.white).minimumScaleFactor(0.5).lineLimit(1)
            Text(label.uppercased()).font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.9)).tracking(1)
        }
        .padding(.horizontal, 18)
        .frame(width: 220, height: 200)
        .background(
            RoundedRectangle(cornerRadius: 40, style: .continuous)
                .fill(LinearGradient(colors: [accent, accent.opacity(0.78)], startPoint: .topLeading, endPoint: .bottomTrailing))
        )
    }
}

// MARK: - Fills helpers (shared by stickers + cards)

enum MapFills {
    /// Combined fill across all lenses, precedence lived > visited > next (later writes win).
    static func combined(_ snap: MessagesSnapshot) -> [String: Color] {
        var m: [String: Color] = [:]
        for iso in snap.countries("next") { m[iso] = snap.color("next") }
        for iso in snap.countries("visited") { m[iso] = snap.color("visited") }
        for iso in snap.countries("lived") { m[iso] = snap.color("lived") }
        return m
    }
    /// Single-lens fill.
    static func lens(_ snap: MessagesSnapshot, _ lens: String) -> [String: Color] {
        let c = snap.color(lens)
        return Dictionary(snap.countries(lens).map { ($0, c) }, uniquingKeysWith: { a, _ in a })
    }
}
