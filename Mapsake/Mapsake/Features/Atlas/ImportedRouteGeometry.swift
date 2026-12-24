import Foundation
import MapKit
import OSLog

nonisolated struct ImportedRoutePath: Identifiable, Sendable {
    var id: String
    var bounds: [PhotoRouteCoordinate]
    var levels: [[PhotoRouteCoordinate]]
}

nonisolated enum ImportedRouteGeometry {
    static let tolerances: [Double] = [1000, 100, 10, 1, 0]
    static func displayLevel(metersPerPixel: Double, cameraDistance: Double, viewportHeight: Double) -> Int {
        // A tilted globe can report a map rectangle reaching the horizon. Keep close paths
        // detailed even when that rectangle greatly overestimates the local pixel scale.
        let cameraScale = cameraDistance.isFinite && cameraDistance > 0
            ? 2 * cameraDistance / max(1, viewportHeight) : Double.greatestFiniteMagnitude
        let scale = min(metersPerPixel, cameraScale)
        return tolerances.firstIndex { $0 <= scale } ?? tolerances.count - 1
    }
    static func paths(_ document: GPXDocument, id: String) -> [ImportedRoutePath] {
        Log.measure("routes.gpxProjection") { preparedPaths(document, id: id) }
    }
    private static func preparedPaths(_ document: GPXDocument, id: String) -> [ImportedRoutePath] {
        var result: [ImportedRoutePath] = []
        for (index, path) in document.paths.enumerated() where path.indices.count >= 2 {
            let coordinates = path.indices.map { PhotoRouteCoordinate(latitude: document.points[$0].latitude, longitude: document.points[$0].longitude) }
            for (part, points) in splitAtDateLine(coordinates).enumerated() where points.count >= 2 {
                let latitudes = points.map(\.latitude), longitudes = points.map(\.longitude)
                result.append(ImportedRoutePath(id: "\(id):\(index):\(part)", bounds: [
                    .init(latitude: latitudes.min()!, longitude: longitudes.min()!),
                    .init(latitude: latitudes.max()!, longitude: longitudes.max()!)],
                    levels: tolerances.map { simplify(points, toleranceMeters: $0) }))
            }
        }
        return result
    }
    static func splitAtDateLine(_ points: [PhotoRouteCoordinate]) -> [[PhotoRouteCoordinate]] {
        guard let first = points.first else { return [] }
        var result: [[PhotoRouteCoordinate]] = [], current = [first]
        for next in points.dropFirst() {
            let previous = current.last!
            if abs(next.longitude - previous.longitude) > 180 {
                let adjusted = next.longitude + (next.longitude < previous.longitude ? 360 : -360)
                if adjusted == previous.longitude {
                    // +180 and -180 describe the same meridian, so there is no crossing
                    // denominator. Keep a continuous edge without generating NaN points.
                    current.append(.init(latitude: next.latitude, longitude: previous.longitude))
                    continue
                }
                let edge = previous.longitude > 0 ? 180.0 : -180.0
                let fraction = (edge - previous.longitude) / (adjusted - previous.longitude)
                let latitude = previous.latitude + fraction * (next.latitude - previous.latitude)
                current.append(.init(latitude: latitude, longitude: edge)); result.append(current)
                current = [.init(latitude: latitude, longitude: -edge)]
            }
            current.append(next)
        }
        result.append(current)
        return result
    }
    static func intersects(_ bounds: [PhotoRouteCoordinate], viewport: MKMapRect) -> Bool {
        var rect = MKMapRect.null
        for coordinate in bounds {
            let point = MKMapPoint(CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude))
            rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
        }
        // MapKit can place a date-line viewport outside the canonical world rectangle.
        return [-MKMapRect.world.width, 0, MKMapRect.world.width].contains { offset in
            rect.intersects(MKMapRect(x: viewport.origin.x + offset, y: viewport.origin.y,
                                     width: viewport.width, height: viewport.height))
        }
    }
    /// Iterative Douglas-Peucker retains corners/endpoints without the holes caused by stride
    /// sampling. These cached display levels never replace the stored GPX points.
    static func simplify(_ coordinates: [PhotoRouteCoordinate], toleranceMeters: Double) -> [PhotoRouteCoordinate] {
        guard coordinates.count > 2, toleranceMeters > 0 else { return coordinates }
        let points = coordinates.map { MKMapPoint(CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)) }
        let latitude = coordinates[coordinates.count / 2].latitude
        let tolerance = toleranceMeters / max(0.000001, MKMetersPerMapPointAtLatitude(latitude))
        let squared = tolerance * tolerance
        var keep: Set<Int> = [0, points.count - 1], work = [(0, points.count - 1)]
        while let (start, end) = work.popLast() {
            guard end > start + 1 else { continue }
            let a = points[start], b = points[end], dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
            var furthest = squared, selected: Int?
            for index in (start + 1)..<end {
                let p = points[index]
                let t = length == 0 ? 0 : min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length))
                let distance = pow(p.x - a.x - t * dx, 2) + pow(p.y - a.y - t * dy, 2)
                if distance > furthest { furthest = distance; selected = index }
            }
            if let selected { keep.insert(selected); work.append((start, selected)); work.append((selected, end)) }
        }
        return keep.sorted().map { coordinates[$0] }
    }
}
