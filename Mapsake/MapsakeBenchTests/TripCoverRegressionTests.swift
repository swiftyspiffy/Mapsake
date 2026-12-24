//
//  TripCoverRegressionTests.swift
//  MapsakeBenchTests
//

import XCTest
@testable import Mapsake

final class TripCoverRegressionTests: XCTestCase {
    func testLegacySavedTripDecodesWithCenteredCoverFallback() throws {
        let id = UUID()
        let stop = UUID()
        let json = """
        {
          "id":"\(id.uuidString)",
          "stopIDs":["\(stop.uuidString)"],
          "title":"Legacy",
          "notes":"",
          "createdAt":0,
          "updatedAt":0
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(SavedTrip.self, from: json)

        XCTAssertNil(decoded.coverPosition)
    }

    func testCoverPositionRoundTripsThroughSavedTripJSON() throws {
        let expected = TripCoverPosition(
            focalX: 0.2, focalY: 0.8, zoom: 2.25,
            quarterTurns: 3, straightenDegrees: -12.5
        )
        let trip = SavedTrip(stopIDs: [UUID()], coverPosition: expected)

        let decoded = try JSONDecoder().decode(
            SavedTrip.self,
            from: JSONEncoder().encode(trip)
        )

        XCTAssertEqual(decoded.coverPosition, expected)
    }

    func testLegacyCoverPositionDecodesWithNoRotation() throws {
        let data = Data(#"{"focalX":0.2,"focalY":0.8,"zoom":2.25}"#.utf8)

        let decoded = try JSONDecoder().decode(TripCoverPosition.self, from: data)

        XCTAssertEqual(decoded.focalX, 0.2)
        XCTAssertEqual(decoded.focalY, 0.8)
        XCTAssertEqual(decoded.zoom, 2.25)
        XCTAssertEqual(decoded.quarterTurns, 0)
        XCTAssertEqual(decoded.straightenDegrees, 0)
    }

    func testCoverPositionNormalizesRotationAndFramingBounds() {
        let normalized = TripCoverPosition(
            focalX: -3, focalY: 8, zoom: 12,
            quarterTurns: -5, straightenDegrees: 80
        ).normalized

        XCTAssertEqual(normalized.focalX, 0)
        XCTAssertEqual(normalized.focalY, 1)
        XCTAssertEqual(normalized.zoom, 4)
        XCTAssertEqual(normalized.quarterTurns, 3)
        XCTAssertEqual(normalized.straightenDegrees, 45)
    }

    func testCoverLayoutAlwaysFillsCanvasAndClampsOffsets() {
        let canvas = CGSize(width: 360, height: 640)
        let layout = TripCoverLayout.render(
            imageSize: CGSize(width: 4000, height: 2000),
            canvasSize: canvas,
            position: TripCoverPosition(focalX: -4, focalY: 9, zoom: 8)
        )

        XCTAssertGreaterThanOrEqual(layout.renderedSize.width, canvas.width)
        XCTAssertGreaterThanOrEqual(layout.renderedSize.height, canvas.height)
        XCTAssertLessThanOrEqual(abs(layout.offset.x), (layout.renderedSize.width - canvas.width) / 2 + 0.001)
        XCTAssertLessThanOrEqual(abs(layout.offset.y), (layout.renderedSize.height - canvas.height) / 2 + 0.001)
    }

    func testCenteredLegacyPositionHasZeroOffset() {
        let layout = TripCoverLayout.render(
            imageSize: CGSize(width: 1200, height: 800),
            canvasSize: CGSize(width: 360, height: 640),
            position: nil
        )
        XCTAssertEqual(layout.offset.x, 0, accuracy: 0.001)
        XCTAssertEqual(layout.offset.y, 0, accuracy: 0.001)
    }

    func testRotatedLayoutsCoverEveryCanvasCorner() {
        let canvases = [
            CGSize(width: 360, height: 640),
            CGSize(width: 640, height: 360),
            CGSize(width: 500, height: 500),
        ]
        let images = [
            CGSize(width: 4_000, height: 2_000),
            CGSize(width: 2_000, height: 4_000),
            CGSize(width: 3_000, height: 3_000),
        ]
        let positions = [
            TripCoverPosition(focalX: 0.5, focalY: 0.5, zoom: 1,
                              quarterTurns: 0, straightenDegrees: -45),
            TripCoverPosition(focalX: 0.15, focalY: 0.8, zoom: 2.3,
                              quarterTurns: 1, straightenDegrees: -17),
            TripCoverPosition(focalX: 0.85, focalY: 0.2, zoom: 3.8,
                              quarterTurns: 2, straightenDegrees: 22),
            TripCoverPosition(focalX: 0.5, focalY: 0.5, zoom: 1,
                              quarterTurns: 3, straightenDegrees: 45),
        ]

        for canvas in canvases {
            for image in images {
                for position in positions {
                    let layout = TripCoverLayout.render(
                        imageSize: image, canvasSize: canvas, position: position
                    )
                    assertCanvasCovered(layout: layout, canvasSize: canvas)
                }
            }
        }
    }

    func testRotatedDragMovesInScreenSpace() {
        let image = CGSize(width: 4_000, height: 3_000)
        let canvas = CGSize(width: 360, height: 640)
        let original = TripCoverPosition(
            focalX: 0.5, focalY: 0.5, zoom: 3,
            quarterTurns: 1, straightenDegrees: 18
        )
        let before = TripCoverLayout.render(imageSize: image, canvasSize: canvas, position: original)

        let moved = TripCoverLayout.moving(
            original, by: CGSize(width: 24, height: -31),
            imageSize: image, canvasSize: canvas
        )
        let after = TripCoverLayout.render(imageSize: image, canvasSize: canvas, position: moved)

        XCTAssertEqual(after.offset.x - before.offset.x, 24, accuracy: 0.01)
        XCTAssertEqual(after.offset.y - before.offset.y, -31, accuracy: 0.01)
        assertCanvasCovered(layout: after, canvasSize: canvas)
    }

    func testQuarterTurnsKeepTheSelectedSubjectCentered() {
        let image = CGSize(width: 4_000, height: 3_000)
        let canvas = CGSize(width: 360, height: 640)
        let focalX = 0.42
        let focalY = 0.57

        for turns in 0..<4 {
            let position = TripCoverPosition(
                focalX: focalX, focalY: focalY, zoom: 4,
                quarterTurns: turns, straightenDegrees: 11
            )
            let layout = TripCoverLayout.render(imageSize: image, canvasSize: canvas, position: position)
            let source = CGPoint(
                x: (focalX - 0.5) * layout.renderedSize.width,
                y: (focalY - 0.5) * layout.renderedSize.height
            )
            let radians = layout.rotationDegrees * .pi / 180
            let screen = CGPoint(
                x: source.x * cos(radians) - source.y * sin(radians) + layout.offset.x,
                y: source.x * sin(radians) + source.y * cos(radians) + layout.offset.y
            )

            XCTAssertEqual(screen.x, 0, accuracy: 0.01)
            XCTAssertEqual(screen.y, 0, accuracy: 0.01)
        }
    }

    private func assertCanvasCovered(
        layout: TripCoverRenderLayout,
        canvasSize: CGSize,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let radians = -layout.rotationDegrees * .pi / 180
        let corners = [
            CGPoint(x: -canvasSize.width / 2, y: -canvasSize.height / 2),
            CGPoint(x: canvasSize.width / 2, y: -canvasSize.height / 2),
            CGPoint(x: -canvasSize.width / 2, y: canvasSize.height / 2),
            CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2),
        ]
        for corner in corners {
            let translated = CGPoint(
                x: corner.x - layout.offset.x,
                y: corner.y - layout.offset.y
            )
            let imagePoint = CGPoint(
                x: translated.x * cos(radians) - translated.y * sin(radians),
                y: translated.x * sin(radians) + translated.y * cos(radians)
            )
            XCTAssertLessThanOrEqual(
                abs(imagePoint.x), layout.renderedSize.width / 2 + 0.01,
                file: file, line: line
            )
            XCTAssertLessThanOrEqual(
                abs(imagePoint.y), layout.renderedSize.height / 2 + 0.01,
                file: file, line: line
            )
        }
    }
}
