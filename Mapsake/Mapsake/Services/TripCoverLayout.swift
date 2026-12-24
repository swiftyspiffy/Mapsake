//
//  TripCoverLayout.swift
//  Mapsake
//
//  Portable, deterministic crop state for Trip Capsule covers.
//

import Foundation
import CoreGraphics

nonisolated struct TripCoverPosition: Codable, Equatable, Sendable {
    var focalX: Double
    var focalY: Double
    var zoom: Double
    var quarterTurns: Int
    var straightenDegrees: Double

    init(focalX: Double, focalY: Double, zoom: Double,
         quarterTurns: Int = 0, straightenDegrees: Double = 0) {
        self.focalX = focalX
        self.focalY = focalY
        self.zoom = zoom
        self.quarterTurns = quarterTurns
        self.straightenDegrees = straightenDegrees
    }

    private enum CodingKeys: String, CodingKey {
        case focalX, focalY, zoom, quarterTurns, straightenDegrees
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        focalX = try values.decode(Double.self, forKey: .focalX)
        focalY = try values.decode(Double.self, forKey: .focalY)
        zoom = try values.decode(Double.self, forKey: .zoom)
        quarterTurns = try values.decodeIfPresent(Int.self, forKey: .quarterTurns) ?? 0
        straightenDegrees = try values.decodeIfPresent(Double.self, forKey: .straightenDegrees) ?? 0
    }

    static let centered = TripCoverPosition(focalX: 0.5, focalY: 0.5, zoom: 1)

    var normalized: TripCoverPosition {
        TripCoverPosition(
            focalX: min(max(focalX, 0), 1),
            focalY: min(max(focalY, 0), 1),
            zoom: min(max(zoom, 1), 4),
            quarterTurns: ((quarterTurns % 4) + 4) % 4,
            straightenDegrees: min(max(straightenDegrees, -45), 45)
        )
    }

    var rotationDegrees: Double {
        let value = normalized
        return Double(value.quarterTurns * 90) + value.straightenDegrees
    }
}

nonisolated struct TripCoverRenderLayout: Equatable {
    let renderedSize: CGSize
    let offset: CGPoint
    let rotationDegrees: Double

    init(renderedSize: CGSize, offset: CGPoint, rotationDegrees: Double = 0) {
        self.renderedSize = renderedSize
        self.offset = offset
        self.rotationDegrees = rotationDegrees
    }
}

nonisolated enum TripCoverLayout {
    static func render(
        imageSize: CGSize,
        canvasSize: CGSize,
        position: TripCoverPosition?
    ) -> TripCoverRenderLayout {
        guard imageSize.width > 0, imageSize.height > 0,
              canvasSize.width > 0, canvasSize.height > 0 else {
            return TripCoverRenderLayout(renderedSize: canvasSize, offset: .zero)
        }
        let position = (position ?? .centered).normalized
        let rotationDegrees = position.rotationDegrees
        let radians = CGFloat(rotationDegrees * .pi / 180)
        let cosine = cos(radians)
        let sine = sin(radians)
        let requiredWidth = abs(cosine) * canvasSize.width + abs(sine) * canvasSize.height
        let requiredHeight = abs(sine) * canvasSize.width + abs(cosine) * canvasSize.height
        let fill = max(requiredWidth / imageSize.width, requiredHeight / imageSize.height)
        let scale = fill * CGFloat(position.zoom)
        let rendered = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        let sourceX = CGFloat(position.focalX - 0.5) * rendered.width
        let sourceY = CGFloat(position.focalY - 0.5) * rendered.height
        let desired = CGPoint(
            x: -(sourceX * cosine - sourceY * sine),
            y: -(sourceX * sine + sourceY * cosine)
        )
        let offset = clampedOffset(
            desired, renderedSize: rendered, canvasSize: canvasSize,
            cosine: cosine, sine: sine
        )
        return TripCoverRenderLayout(
            renderedSize: rendered,
            offset: offset,
            rotationDegrees: rotationDegrees
        )
    }

    static func moving(
        _ position: TripCoverPosition,
        by translation: CGSize,
        imageSize: CGSize,
        canvasSize: CGSize
    ) -> TripCoverPosition {
        let position = position.normalized
        let layout = render(imageSize: imageSize, canvasSize: canvasSize, position: position)
        guard layout.renderedSize.width > 0, layout.renderedSize.height > 0 else { return position }
        let target = CGPoint(
            x: layout.offset.x + translation.width,
            y: layout.offset.y + translation.height
        )
        let radians = CGFloat(layout.rotationDegrees * .pi / 180)
        let cosine = cos(radians)
        let sine = sin(radians)
        let sourceX = -(cosine * target.x + sine * target.y)
        let sourceY = sine * target.x - cosine * target.y
        return TripCoverPosition(
            focalX: 0.5 + Double(sourceX / layout.renderedSize.width),
            focalY: 0.5 + Double(sourceY / layout.renderedSize.height),
            zoom: position.zoom,
            quarterTurns: position.quarterTurns,
            straightenDegrees: position.straightenDegrees
        ).normalized
    }

    /// Clamp a requested screen-space translation along its direction of travel. The valid
    /// translations form a convex polygon, so intersecting the request ray with the four rotated
    /// image edges preserves drag direction while guaranteeing that all canvas corners stay covered.
    private static func clampedOffset(
        _ desired: CGPoint,
        renderedSize: CGSize,
        canvasSize: CGSize,
        cosine: CGFloat,
        sine: CGFloat
    ) -> CGPoint {
        guard desired != .zero else { return .zero }
        let halfImageWidth = renderedSize.width / 2
        let halfImageHeight = renderedSize.height / 2
        let halfCanvasWidth = canvasSize.width / 2
        let halfCanvasHeight = canvasSize.height / 2
        let corners = [
            CGPoint(x: -halfCanvasWidth, y: -halfCanvasHeight),
            CGPoint(x: halfCanvasWidth, y: -halfCanvasHeight),
            CGPoint(x: -halfCanvasWidth, y: halfCanvasHeight),
            CGPoint(x: halfCanvasWidth, y: halfCanvasHeight),
        ]
        var upper: CGFloat = 1

        func intersect(_ start: CGFloat, _ delta: CGFloat, bound: CGFloat) {
            guard abs(delta) > 0.000_000_1 else { return }
            let a = (-bound - start) / delta
            let b = (bound - start) / delta
            upper = min(upper, max(a, b))
        }

        for corner in corners {
            let startX = cosine * corner.x + sine * corner.y
            let deltaX = -(cosine * desired.x + sine * desired.y)
            intersect(startX, deltaX, bound: halfImageWidth)

            let startY = -sine * corner.x + cosine * corner.y
            let deltaY = sine * desired.x - cosine * desired.y
            intersect(startY, deltaY, bound: halfImageHeight)
        }
        let amount = min(max(upper, 0), 1)
        return CGPoint(x: desired.x * amount, y: desired.y * amount)
    }
}
