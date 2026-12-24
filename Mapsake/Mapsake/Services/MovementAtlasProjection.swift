import Foundation
import SwiftData
import OSLog

/// Display-only, bounded routes from the same corrected timeline used by Movement history.
/// Separate paths preserve deletion barriers, recording gaps, and antimeridian crossings.
nonisolated enum MovementAtlasProjection {
    static let maximumPaths = 256
    static let maximumPoints = 128

    static func paths(_ legs: [MovementLeg]) -> [MovementAtlasPath] {
        Log.measure("movement.atlas") {
            var result: [MovementAtlasPath] = []
            for leg in legs where !leg.gap && !leg.excluded {
                var run: [PhotoRouteCoordinate] = []
                var part = 0
                func flush() {
                    defer { run = []; part += 1 }
                    guard run.count > 1 else { return }
                    let stride = max(1, Int(ceil(Double(run.count - 1) / Double(maximumPoints - 1))))
                    var points = run.enumerated().filter { $0.offset % stride == 0 }.map(\.element)
                    if points.last != run.last, let last = run.last { points.append(last) }
                    result.append(.init(id: "\(leg.id):\(leg.points.first?.date.timeIntervalSince1970 ?? 0):\(part)", coordinates: points))
                }
                for point in leg.points {
                    guard point.valid, point.accuracy <= 1_000 else { flush(); continue }
                    let coordinate = PhotoRouteCoordinate(latitude: point.latitude, longitude: point.longitude)
                    if let prior = run.last, abs(prior.longitude - coordinate.longitude) > 180 {
                        let target = coordinate.longitude + (prior.longitude > 0 ? 360 : -360)
                        let boundary = prior.longitude > 0 ? 180.0 : -180.0
                        let ratio = (boundary - prior.longitude) / (target - prior.longitude)
                        let latitude = prior.latitude + ratio * (coordinate.latitude - prior.latitude)
                        run.append(.init(latitude: latitude, longitude: boundary)); flush()
                        run.append(.init(latitude: latitude, longitude: -boundary))
                    }
                    run.append(coordinate)
                }
                flush()
            }
            // Uniformly retain routes across the supplied history, never stitch omitted legs.
            guard result.count > maximumPaths else { return result }
            return (0..<maximumPaths).map { result[$0 * (result.count - 1) / (maximumPaths - 1)] }
        }
    }

    static func load(_ container: ModelContainer, now: Date = .now) throws -> [MovementAtlasPath] {
        let context = ModelContext(container)
        var request = FetchDescriptor<MovementChunk>(sortBy: [SortDescriptor(\.start)])
        request.fetchLimit = 1
        guard let start = try context.fetch(request).first?.start, start <= now else { return [] }
        var result: [MovementAtlasPath] = []
        try MovementRepository.streamTimeline(container, from: start, to: now, reuseSettings: true) { legs in
            try Task.checkCancellation()
            result.append(contentsOf: paths(legs))
            if result.count > maximumPaths * 2 {
                result = result.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
            }
        }
        if result.count > maximumPaths {
            result = (0..<maximumPaths).map { result[$0 * (result.count - 1) / (maximumPaths - 1)] }
        }
        Log.movement.info("Projected \(result.count, privacy: .public) private Atlas routes")
        return result
    }
}
