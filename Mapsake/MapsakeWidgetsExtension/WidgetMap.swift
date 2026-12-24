//
//  WidgetMap.swift
//  MapsakeWidgetsExtension
//
//  Loads the bundled country (and admin-1 state) geometry once and draws a flat world map
//  cropped to the chosen region, filling marked countries in their lens color. When the user
//  has states/provinces enabled, those countries are drawn by individual state instead.
//

import SwiftUI
import MapKit
import WidgetKit
import OSLog

private let widgetMapLog = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "Mapsake", category: "widget-map")

fileprivate struct WidgetCountryExtent {
    let center: CLLocationCoordinate2D
    let latitudeSpan: Double
    let longitudeSpan: Double
}

final class WidgetGeometry {
    static let shared = WidgetGeometry()
    let rings: [String: [[CLLocationCoordinate2D]]]
    /// admin-1 region code ("US.CA") -> rings, for state-level fills.
    let stateRings: [String: [[CLLocationCoordinate2D]]]
    /// iso2 -> continent name ("Europe", "Africa", …) from the geojson, for region filtering.
    let continentByISO: [String: String]
    /// Used to keep countries smaller than a widget pixel visible as a minimum-size marker.
    fileprivate let countryExtents: [String: WidgetCountryExtent]

    private struct ISOProp: Decodable { let iso_a2: String?; let continent: String? }
    private struct StateProp: Decodable { let code: String? }

    private init() {
        var map: [String: [[CLLocationCoordinate2D]]] = [:]
        var continents: [String: String] = [:]
        if let url = Bundle.main.url(forResource: "countries-widget", withExtension: "geojson"),
           let data = try? Data(contentsOf: url),
           let objects = try? MKGeoJSONDecoder().decode(data) {
            for case let feature as MKGeoJSONFeature in objects {
                guard let pd = feature.properties,
                      let props = try? JSONDecoder().decode(ISOProp.self, from: pd),
                      let iso = props.iso_a2, iso.count == 2 else { continue }
                let rings = Self.rings(of: feature)
                if !rings.isEmpty {
                    map[iso, default: []].append(contentsOf: rings)
                    if let c = props.continent { continents[iso] = c }
                }
            }
        } else {
            widgetMapLog.error("Country geometry is missing or unreadable")
        }
        rings = map
        continentByISO = continents
        countryExtents = map.compactMapValues { polygons in
            guard let first = polygons.first?.first else { return nil }
            var minLatitude = first.latitude, maxLatitude = first.latitude
            var minLongitude = first.longitude, maxLongitude = first.longitude
            for polygon in polygons {
                for coordinate in polygon {
                    minLatitude = min(minLatitude, coordinate.latitude)
                    maxLatitude = max(maxLatitude, coordinate.latitude)
                    minLongitude = min(minLongitude, coordinate.longitude)
                    maxLongitude = max(maxLongitude, coordinate.longitude)
                }
            }
            return WidgetCountryExtent(
                center: CLLocationCoordinate2D(
                    latitude: (minLatitude + maxLatitude) / 2,
                    longitude: (minLongitude + maxLongitude) / 2),
                latitudeSpan: maxLatitude - minLatitude,
                longitudeSpan: maxLongitude - minLongitude)
        }

        // States are loaded lazily on first access (see `states`), not here, so widgets that don't
        // use state fills never pay the ~2MB decode.
        stateRings = [:]
    }

    /// Lazily-decoded admin-1 state geometry, keyed by region code ("US.CA").
    static let states: [String: [[CLLocationCoordinate2D]]] = {
        var map: [String: [[CLLocationCoordinate2D]]] = [:]
        guard let url = Bundle.main.url(forResource: "states-widget", withExtension: "geojson"),
              let data = try? Data(contentsOf: url),
              let objects = try? MKGeoJSONDecoder().decode(data) else {
            widgetMapLog.error("State geometry is missing or unreadable; keeping country fallbacks")
            return map
        }
        for case let feature as MKGeoJSONFeature in objects {
            guard let pd = feature.properties,
                  let code = (try? JSONDecoder().decode(StateProp.self, from: pd))?.code, !code.isEmpty
            else { continue }
            let rings = WidgetGeometry.rings(of: feature)
            if !rings.isEmpty { map[code, default: []].append(contentsOf: rings) }
        }
        return map
    }()

    private static func rings(of feature: MKGeoJSONFeature) -> [[CLLocationCoordinate2D]] {
        var out: [[CLLocationCoordinate2D]] = []
        for geometry in feature.geometry {
            if let p = geometry as? MKPolygon { out.append(coords(p)) }
            else if let m = geometry as? MKMultiPolygon { for p in m.polygons { out.append(coords(p)) } }
        }
        return out
    }

    private static func coords(_ p: MKPolygon) -> [CLLocationCoordinate2D] {
        var c = [CLLocationCoordinate2D](repeating: .init(), count: p.pointCount)
        p.getCoordinates(&c, range: NSRange(location: 0, length: p.pointCount))
        return c
    }

    /// A padded crop for a single-country widget. Very wide, date-line-spanning geometry falls
    /// back to the world crop so Russia, Fiji, and similar countries are never clipped incorrectly.
    func bbox(forCountry iso2: String) -> (Double, Double, Double, Double) {
        guard let extent = countryExtents[iso2.uppercased()], extent.longitudeSpan < 160 else {
            return (-180, -58, 180, 84)
        }
        let longitudeSpan = max(10, extent.longitudeSpan * 1.32)
        let latitudeSpan = max(8, extent.latitudeSpan * 1.32)
        var minLongitude = extent.center.longitude - longitudeSpan / 2
        var maxLongitude = extent.center.longitude + longitudeSpan / 2
        let minLatitude = max(-85, extent.center.latitude - latitudeSpan / 2)
        let maxLatitude = min(85, extent.center.latitude + latitudeSpan / 2)
        if minLongitude < -180 {
            maxLongitude += -180 - minLongitude
            minLongitude = -180
        }
        if maxLongitude > 180 {
            minLongitude -= maxLongitude - 180
            maxLongitude = 180
        }
        return (minLongitude, minLatitude, maxLongitude, maxLatitude)
    }
}

struct WidgetMap: View {
    let fill: [String: Color]
    let land: Color
    let bbox: (Double, Double, Double, Double)   // minLon, minLat, maxLon, maxLat
    /// When set (a continent name like "Europe"), only that continent's countries
    /// are drawn — so a region widget doesn't show neighboring continents in its bbox.
    var regionContinent: String? = nil
    /// region code ("US.CA") -> color, drawn on top of countries (states/provinces).
    var stateColors: [String: Color] = [:]
    /// Generalized Maplight geohash-4 cells. Empty renders the ordinary lens map.
    var maplightCells: [String] = []
    /// When present, shade the hemisphere where the sun is below the horizon.
    var nightDate: Date? = nil
    var nightColor: Color = .black
    var nightOpacity: Double = 0.62
    @Environment(\.widgetRenderingMode) private var renderingMode

    /// Which part of the map a canvas draws. Full color draws everything in one pass.
    private enum Layer { case all, land, marked }

    var body: some View {
        if renderingMode == .accented {
            // Clear and Tinted Home Screens render every non-accent pixel in one tint and keep only
            // opacity, so land and marked countries would merge. Draw land faintly and the marked
            // places as the accent group, which the system tints with the Home Screen color.
            ZStack {
                canvas(.land)
                canvas(.marked).widgetAccentable()
            }
        } else {
            canvas(.all)
        }
    }

    private func canvas(_ layer: Layer) -> some View {
        Canvas { ctx, size in
            let (minLon, minLat, maxLon, maxLat) = bbox
            let w = maxLon - minLon, h = maxLat - minLat
            guard w > 0, h > 0 else { return }
            let scale = min(size.width / w, size.height / h)
            let offX = (size.width - w * scale) / 2
            let offY = (size.height - h * scale) / 2
            func pt(_ c: CLLocationCoordinate2D) -> CGPoint {
                CGPoint(x: offX + (c.longitude - minLon) * scale,
                        y: offY + (maxLat - c.latitude) * scale)
            }
            func fillRings(_ polys: [[CLLocationCoordinate2D]], _ color: Color) {
                for ring in polys where ring.count > 2 {
                    var path = Path()
                    for (i, c) in ring.enumerated() {
                        let p = pt(c)
                        if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                    }
                    path.closeSubpath()
                    ctx.fill(path, with: .color(color))
                }
            }
            // Countries.
            for (iso, polys) in WidgetGeometry.shared.rings {
                if let rc = regionContinent, WidgetGeometry.shared.continentByISO[iso] != rc { continue }
                switch layer {
                case .all: fillRings(polys, fill[iso] ?? land)
                case .land: fillRings(polys, .white.opacity(0.3))
                case .marked: if fill[iso] != nil { fillRings(polys, .white) }
                }
            }
            guard layer != .land else { return }
            // States/provinces on top (only present when the user enabled them for those countries).
            if !stateColors.isEmpty {
                for (code, stateColor) in stateColors {
                    let color = layer == .marked ? Color.white : stateColor
                    let rings = WidgetGeometry.states[code] ?? []
                    for ring in rings where ring.count > 2 {
                        var path = Path()
                        for (index, coordinate) in ring.enumerated() {
                            let point = pt(coordinate)
                            if index == 0 { path.move(to: point) }
                            else { path.addLine(to: point) }
                        }
                        path.closeSubpath()
                        ctx.fill(path, with: .color(color))
                        if layer == .all {
                            ctx.stroke(path, with: .color(.white.opacity(0.46)), lineWidth: 0.65)
                        }
                    }
                }
            }
            // Vatican City, Singapore, and other very small countries can be much smaller than one
            // pixel on a world widget. Keep their real polygon and add a minimum-size marker only
            // when that polygon would otherwise disappear at the current crop and scale.
            for (iso, fillColor) in fill {
                let color = layer == .marked ? Color.white : fillColor
                guard let extent = WidgetGeometry.shared.countryExtents[iso],
                      regionContinent == nil
                        || WidgetGeometry.shared.continentByISO[iso] == regionContinent,
                      extent.center.longitude >= minLon, extent.center.longitude <= maxLon,
                      extent.center.latitude >= minLat, extent.center.latitude <= maxLat,
                      max(extent.latitudeSpan, extent.longitudeSpan) * scale < 2 else { continue }
                let center = pt(extent.center)
                ctx.fill(
                    Path(ellipseIn: CGRect(
                        x: center.x - 2.25, y: center.y - 2.25, width: 4.5, height: 4.5)),
                    with: .color(color))
            }
            if !maplightCells.isEmpty {
                for cell in maplightCells {
                    let coordinate = WidgetGeohash.center(cell)
                    guard coordinate.longitude >= minLon, coordinate.longitude <= maxLon,
                          coordinate.latitude >= minLat, coordinate.latitude <= maxLat else { continue }
                    let center = pt(coordinate)
                    let radius = max(2.5, 4.5 * scale)
                    ctx.fill(
                        Path(ellipseIn: CGRect(
                            x: center.x - radius, y: center.y - radius,
                            width: radius * 2, height: radius * 2)),
                        with: .radialGradient(
                            Gradient(colors: layer == .marked
                                     ? [.white.opacity(0.95), .white.opacity(0.08)]
                                     : [.orange.opacity(0.95), .orange.opacity(0.08)]),
                            center: center, startRadius: 0, endRadius: radius))
                }
            }
            // A night shade cannot darken a single-tint accented layer, so it is full color only.
            if let nightDate, layer == .all {
                ctx.fill(
                    WidgetSolarShade.nightPath(at: nightDate, project: pt),
                    with: .color(nightColor.opacity(nightOpacity)))
            }
        }
    }
}

private enum WidgetSolarShade {
    static func nightPath(
        at date: Date, project: (CLLocationCoordinate2D) -> CGPoint
    ) -> Path {
        let subsolar = subsolarPoint(at: date)
        let declination = subsolar.latitude * .pi / 180
        let sine = sin(declination)
        let safeSine = abs(sine) >= 0.000_001 ? sine : (sine < 0 ? -0.000_001 : 0.000_001)
        let cosine = cos(declination)
        var boundary: [CLLocationCoordinate2D] = []
        boundary.reserveCapacity(181)
        for longitude in stride(from: -180, through: 180, by: 2) {
            var hourAngle = (Double(longitude) - subsolar.longitude) * .pi / 180
            while hourAngle < -.pi { hourAngle += 2 * .pi }
            while hourAngle > .pi { hourAngle -= 2 * .pi }
            let latitude = atan(-cosine * cos(hourAngle) / safeSine) * 180 / .pi
            boundary.append(CLLocationCoordinate2D(
                latitude: max(-90, min(90, latitude)), longitude: Double(longitude)))
        }

        var path = Path()
        guard let first = boundary.first else { return path }
        path.move(to: project(first))
        for coordinate in boundary.dropFirst() { path.addLine(to: project(coordinate)) }
        let pole = subsolar.latitude >= 0 ? -90.0 : 90.0
        path.addLine(to: project(CLLocationCoordinate2D(latitude: pole, longitude: 180)))
        path.addLine(to: project(CLLocationCoordinate2D(latitude: pole, longitude: -180)))
        path.closeSubpath()
        return path
    }

    private static func subsolarPoint(at date: Date) -> CLLocationCoordinate2D {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = Double(calendar.ordinality(of: .day, in: .year, for: date) ?? 1)
        var hours = (date.timeIntervalSince1970 / 3_600).truncatingRemainder(dividingBy: 24)
        if hours < 0 { hours += 24 }
        let latitude = -23.44 * cos((360.0 / 365.0) * (day + 10) * .pi / 180)
        var longitude = -15 * (hours - 12)
        while longitude < -180 { longitude += 360 }
        while longitude > 180 { longitude -= 360 }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

private enum WidgetGeohash {
    static let alphabet = Array("0123456789bcdefghjkmnpqrstuvwxyz")
    static let lookup = Dictionary(uniqueKeysWithValues: alphabet.enumerated().map { ($1, $0) })

    static func center(_ hash: String) -> CLLocationCoordinate2D {
        var lat = (-90.0, 90.0), lon = (-180.0, 180.0), even = true
        for character in hash {
            guard let value = lookup[character] else { continue }
            for bit in stride(from: 4, through: 0, by: -1) {
                let upper = value & (1 << bit) != 0
                if even {
                    let mid = (lon.0 + lon.1) / 2
                    if upper { lon.0 = mid } else { lon.1 = mid }
                } else {
                    let mid = (lat.0 + lat.1) / 2
                    if upper { lat.0 = mid } else { lat.1 = mid }
                }
                even.toggle()
            }
        }
        return CLLocationCoordinate2D(
            latitude: (lat.0 + lat.1) / 2, longitude: (lon.0 + lon.1) / 2)
    }
}
