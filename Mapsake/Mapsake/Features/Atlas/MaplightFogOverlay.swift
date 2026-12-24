//
//  MaplightFogOverlay.swift
//  Mapsake
//
//  Immutable MapKit overlay + renderer for Maplight. The renderer can be invoked concurrently by
//  MapKit, so it owns only value-type geometry and CGColor values captured at construction time.
//

import MapKit
import UIKit

final class MaplightFogOverlay: NSObject, MKOverlay {
    let coordinate = CLLocationCoordinate2D(latitude: 0, longitude: 0)
    let boundingMapRect = MKMapRect.world
    let origins: [MaplightCoordinate]
    let radiusKilometers: Double
    let fogColor: CGColor
    let increasedContrast: Bool

    init(origins: [MaplightOrigin], radius: MaplightRadius, fogColor: UIColor,
         increasedContrast: Bool) {
        self.origins = origins.map(\.coordinate)
        radiusKilometers = radius.kilometers
        self.fogColor = fogColor.cgColor
        self.increasedContrast = increasedContrast
    }
}

final class MaplightFogRenderer: MKOverlayRenderer {
    private let points: [(point: MKMapPoint, latitude: Double)]
    private let radiusMeters: Double
    private let fogColor: CGColor
    private let increasedContrast: Bool
    private let clearingGradient: CGGradient?
    private let rimColor: CGColor
    private let glowColor: CGColor

    init(overlay: MaplightFogOverlay) {
        points = overlay.origins.map {
            let coordinate = CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
            return (MKMapPoint(coordinate), $0.latitude)
        }
        radiusMeters = overlay.radiusKilometers * 1_000
        fogColor = overlay.fogColor
        increasedContrast = overlay.increasedContrast
        clearingGradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [
                UIColor.black.withAlphaComponent(increasedContrast ? 1 : 0.98).cgColor,
                UIColor.black.withAlphaComponent(0.98).cgColor,
                UIColor.black.withAlphaComponent(0).cgColor
            ] as CFArray,
            locations: [0, 0.72, 1])
        rimColor = UIColor(
            red: 1, green: 0.67, blue: 0.23,
            alpha: increasedContrast ? 0.82 : 0.55).cgColor
        glowColor = UIColor(red: 1, green: 0.55, blue: 0.16, alpha: 0.48).cgColor
        super.init(overlay: overlay)
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let drawRect = rect(for: mapRect)
        let scale = max(zoomScale, 0.000_001)
        let minimumMapRadius = 1.35 / scale
        var tinyClearings: [CGRect] = []
        tinyClearings.reserveCapacity(min(points.count, 4_096))

        context.saveGState()
        context.setShouldAntialias(true)
        context.setBlendMode(.normal)
        context.setFillColor(fogColor)
        context.fill(drawRect)

        let worldWidth = MKMapRect.world.size.width
        let visibleMinX = mapRect.minX
        let visibleMaxX = mapRect.maxX

        for entry in points {
            let metersPerPoint = max(0.000_001, MKMetersPerMapPointAtLatitude(entry.latitude))
            let mapRadius = radiusMeters / metersPerPoint
            let visibleRadius = max(mapRadius, minimumMapRadius)
            for shift in [-worldWidth, 0, worldWidth] {
                let shiftedX = entry.point.x + shift
                guard shiftedX + visibleRadius >= visibleMinX,
                      shiftedX - visibleRadius <= visibleMaxX,
                      entry.point.y + visibleRadius >= mapRect.minY,
                      entry.point.y - visibleRadius <= mapRect.maxY else { continue }

                let mapCircle = MKMapRect(
                    x: shiftedX - mapRadius, y: entry.point.y - mapRadius,
                    width: mapRadius * 2, height: mapRadius * 2)
                let geographicCircle = rect(for: mapCircle)
                let center = CGPoint(x: geographicCircle.midX, y: geographicCircle.midY)
                // A true 5–15 km circle is sub-pixel on a whole-Earth view. Keep the calculations
                // geographically exact, but give the visual clearing a small floor so discoveries
                // still read as light on the globe. The floor disappears naturally as the user
                // zooms in and the geographic circle becomes larger.
                let geographicRadius = max(geographicCircle.width, geographicCircle.height) / 2
                let radius = max(geographicRadius, minimumMapRadius)
                let circle = CGRect(
                    x: center.x - radius, y: center.y - radius,
                    width: radius * 2, height: radius * 2)

                // At globe scale thousands of true 5–15 km circles are smaller than four screen
                // points. Keep them in two cheap direct-ellipse passes per MapKit tile instead of
                // allocating thousands of gradients or tessellating one enormous compound path.
                // Once zoomed in, keep the soft per-origin gradient.
                if radius * scale < 4 {
                    tinyClearings.append(circle)
                    continue
                }

                context.saveGState()
                context.setBlendMode(.destinationOut)
                if let clearingGradient {
                    context.drawRadialGradient(
                        clearingGradient, startCenter: center, startRadius: 0,
                        endCenter: center, endRadius: radius,
                        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                }
                context.restoreGState()

                context.saveGState()
                context.setBlendMode(.normal)
                context.setStrokeColor(rimColor)
                context.setShadow(
                    offset: .zero, blur: (increasedContrast ? 2 : 4) / scale,
                    color: glowColor)
                context.setLineWidth((increasedContrast ? 1.5 : 1.1) / scale)
                context.strokeEllipse(in: circle.insetBy(
                    dx: 0.6 / scale, dy: 0.6 / scale))
                context.restoreGState()
            }
        }

        if !tinyClearings.isEmpty {
            context.saveGState()
            context.setBlendMode(.destinationOut)
            context.setFillColor(
                UIColor.black.withAlphaComponent(increasedContrast ? 1 : 0.96).cgColor)
            for circle in tinyClearings { context.fillEllipse(in: circle) }
            context.restoreGState()

            context.saveGState()
            context.setBlendMode(.normal)
            context.setStrokeColor(rimColor)
            context.setLineWidth((increasedContrast ? 1.2 : 0.85) / scale)
            for circle in tinyClearings { context.strokeEllipse(in: circle) }
            context.restoreGState()
        }
        context.restoreGState()
    }
}
