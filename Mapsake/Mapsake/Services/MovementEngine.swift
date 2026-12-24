import Foundation
import CryptoKit

/// Deliberately device-local and excluded from settings import/iCloud preference sync.
nonisolated enum MovementFeature {
    static let defaultsKey = "labs.movement"
    static let defaultEnabled = true
    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: defaultsKey) == nil ? defaultEnabled : defaults.bool(forKey: defaultsKey)
    }
}

nonisolated enum MovementCodec {
    enum Failure: Error { case invalid, oversized }
    static func encode(_ packet: MovementPacket) throws -> (Data, String) {
        guard packet.version == 1, !packet.samples.isEmpty,
              packet.samples.count <= MovementDefaults.maxSamples,
              packet.samples.allSatisfy(\.valid),
              zip(packet.samples, packet.samples.dropFirst()).allSatisfy({ $0.date < $1.date })
        else { throw Failure.invalid }
        guard packet.deviceID.count <= 128, !packet.deviceID.isEmpty,
              (packet.measures?.count ?? 0) <= 4096,
              packet.measures?.allSatisfy({ m in
                  m.start.timeIntervalSince1970.isFinite && m.end.timeIntervalSince1970.isFinite &&
                  m.start >= packet.samples.first!.date && m.end <= packet.samples.last!.date &&
                  (-86_400...86_400).contains(m.offset) &&
                  m.start <= m.end && m.meters.isFinite && m.meters >= 0 && m.meters <= 350 * m.end.timeIntervalSince(m.start) + 1000 && m.seconds.isFinite &&
                  m.seconds >= 0 && m.seconds <= m.end.timeIntervalSince(m.start) + 0.001 &&
                  m.ascent.isFinite && m.ascent >= 0 && m.ascent <= 350 * m.end.timeIntervalSince(m.start) + 1000 && (m.steps.map { (0...1_000_000).contains($0) } ?? true)
              }) ?? true else { throw Failure.invalid }
        let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
        let data = try encoder.encode(packet)
        guard data.count <= MovementDefaults.maxBytes else { throw Failure.oversized }
        return (data, checksum(data))
    }
    static func decode(_ data: Data, digest: String) throws -> MovementPacket {
        guard data.count <= MovementDefaults.maxBytes, checksum(data) == digest else { throw Failure.invalid }
        let packet = try PropertyListDecoder().decode(MovementPacket.self, from: data)
        _ = try encode(packet)
        return packet
    }
    static func checksum(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

nonisolated enum MovementEngine {
    static func distance(_ a: MovementSample, _ b: MovementSample) -> Double {
        let radians = Double.pi / 180
        let lat = (b.latitude - a.latitude) * radians
        let lon = (b.longitude - a.longitude) * radians
        let h = pow(sin(lat / 2), 2) + cos(a.latitude * radians) * cos(b.latitude * radians) * pow(sin(lon / 2), 2)
        return 6_371_000 * 2 * asin(sqrt(min(1, max(0, h))))
    }
    static func accept(_ sample: MovementSample, after previous: MovementSample?, now: Date) -> Bool {
        guard sample.valid, sample.date <= now.addingTimeInterval(30),
              sample.date >= now.addingTimeInterval(-86_400) else { return false }
        guard let previous else { return true }
        let seconds = sample.date.timeIntervalSince(previous.date)
        guard seconds > 0 else { return false }
        let meters = distance(previous, sample)
        // Reject isolated impossible jumps, retaining a break on the next valid observation.
        if seconds < 120 && meters > max(previous.accuracy + sample.accuracy, 100) && meters / seconds > 350 { return false }
        if seconds < 30 && meters < min(10, max(previous.accuracy, sample.accuracy)) && sample.mode == previous.mode && !sample.visit { return false }
        return true
    }
    static func measure(_ a: MovementSample, _ b: MovementSample) -> MovementMeasure {
        let seconds = b.date.timeIntervalSince(a.date)
        let meters = distance(a, b)
        let precise = !a.reducedAccuracy && !b.reducedAccuracy && max(a.accuracy, b.accuracy) <= 100
        let motorized = [MovementMode.vehicle, .car, .train, .ferry, .plane].contains(a.mode) || [MovementMode.vehicle, .car, .train, .ferry, .plane].contains(b.mode)
        let measuredSlow = a.speed.map { speed in b.speed.map { max(speed, $0) < 0.7 } ?? false } ?? false
        let activityMoving = [MovementMode.walking, .running, .cycling].contains(a.mode) || [MovementMode.walking, .running, .cycling].contains(b.mode)
        let stopped = precise && !motorized && meters <= max(25, min(100, a.accuracy + b.accuracy)) &&
            (a.visit && b.visit || seconds <= 120 && (a.stationary && b.stationary || !activityMoving && measuredSlow && meters / max(1, seconds) < 0.7))
        let gap = b.gapBefore == true || seconds <= 0 || !precise || meters / max(1, seconds) > 350 || seconds > 120 && !stopped
        let mode: MovementMode = stopped ? .stationary : (a.mode == b.mode ? a.mode : .unknown)
        var ascent = 0.0
        if !gap, mode != .stationary, let x = a.altitude, let y = b.altitude,
           let ax = a.verticalAccuracy, let bx = b.verticalAccuracy, ax >= 0, bx >= 0, max(ax, bx) <= 10 {
            ascent = max(0, y - x - max(ax, bx))
        }
        return MovementMeasure(start: a.date, end: b.date, offset: a.offset, mode: gap ? .unknown : mode,
                               meters: gap || stopped ? 0 : meters, seconds: gap ? 0 : seconds,
                               ascent: ascent, steps: b.steps, gap: gap)
    }
    /// Build within one source first, then arbitrate overlapping coverage. Never sum two devices.
    static func timeline(_ packets: [MovementPacket], edits: [MovementEdit] = []) -> [MovementLeg] {
        var candidates: [MovementLeg] = []
        for (device, batches) in Dictionary(grouping: packets, by: \.deviceID) {
            let points = batches.flatMap(\.samples).sorted { $0.date < $1.date }
            var unique: [MovementSample] = []
            for p in points where p.valid {
                if let last = unique.last, last.date == p.date {
                    let interrupted = p.gapBefore == true || last.gapBefore == true
                    if (p.reducedAccuracy ? 1_000_000 : 0) + p.accuracy < (last.reducedAccuracy ? 1_000_000 : 0) + last.accuracy { unique[unique.count - 1] = p }
                    if interrupted { unique[unique.count - 1].gapBefore = true }
                } else { unique.append(p) }
            }
            let summarized = batches.filter { batch in
                guard let measures = batch.measures else { return false }
                // A trusted CLVisit interval can span paused GPS delivery, but precise movement
                // outside its radius or motorized evidence must invalidate that claimed stay.
                if batch.samples.allSatisfy(\.visit), measures.contains(where: { $0.mode == .stationary }),
                   let anchor = batch.samples.first, let end = batch.samples.last?.date {
                    return !unique.contains { point in
                        point.date > anchor.date && point.date < end && !point.reducedAccuracy && point.accuracy <= 100 &&
                        (distance(anchor, point) > 100 || [MovementMode.vehicle, .car, .train, .ferry, .plane].contains(point.mode))
                    }
                }
                return true
            }
            let compactedMeasures = summarized.flatMap { $0.measures ?? [] }
            var measures = zip(unique, unique.dropFirst()).map(measure)
            if !summarized.isEmpty {
                measures.removeAll { m in summarized.contains { m.start >= ($0.samples.first?.date ?? .distantFuture) && m.end <= ($0.samples.last?.date ?? .distantPast) } }
                measures.append(contentsOf: compactedMeasures)
                measures.sort { $0.start < $1.start }
            }
            var pointIndex = 0
            let cuts = edits.flatMap { [$0.start, $0.end] + ($0.splitAt.map { [$0] } ?? []) }
            measures = measures.flatMap { original in
                let boundaries = ([original.start] + cuts.filter { $0 > original.start && $0 < original.end } + [original.end]).sorted()
                return zip(boundaries, boundaries.dropFirst()).map { interval in clipped(original, from: interval.0, to: interval.1) }
            }
            for m in measures {
                while pointIndex + 1 < unique.count && unique[pointIndex + 1].date <= m.start { pointIndex += 1 }
                let edgePoints = unique.isEmpty ? [] : [unique[pointIndex]] + (pointIndex + 1 < unique.count ? [unique[pointIndex + 1]] : [])
                let applicable = edits.filter { $0.start < m.end && $0.end > m.start }
                if applicable.contains(where: \.deleted) { continue }
                var mode = applicable.last(where: { $0.mode != nil })?.mode ?? m.mode
                if mode == .unknown && !m.gap && m.meters / max(1, m.seconds) >= 8 { mode = .vehicle }
                let edit = applicable.last
                let split = applicable.contains { $0.splitAt.map { $0 > m.start && $0 <= m.end } ?? false }
                let merge = applicable.contains(where: \.merge)
                let splitBefore = edits.contains { $0.splitAt == m.start }
                if let i = candidates.indices.last, candidates[i].deviceID == device, candidates[i].end == m.start,
                   !split, !splitBefore, (candidates[i].mode == mode || merge), candidates[i].gap == m.gap,
                   (mode != .stationary || edgePoints.allSatisfy { p in candidates[i].points.first.map { distance($0, p) <= 100 } ?? false }),
                   candidates[i].excluded == (edit?.excluded ?? false), candidates[i].name == edit?.name {
                    candidates[i].end = m.end; candidates[i].meters += m.meters
                    candidates[i].seconds += m.seconds; candidates[i].ascent += m.ascent
                    candidates[i].measures.append(m)
                    if let steps = m.steps { candidates[i].steps = (candidates[i].steps ?? 0) + steps }
                    if let p = edgePoints.last, candidates[i].points.last?.date != p.date { candidates[i].points.append(p) }
                } else {
                    candidates.append(MovementLeg(deviceID: device, start: m.start, end: m.end, mode: mode,
                        points: edgePoints, meters: m.meters, seconds: m.seconds, ascent: m.ascent, steps: m.steps,
                        gap: m.gap, compacted: batches.contains(where: \.compacted),
                        confidence: edgePoints.map(\.confidence).min() ?? 0,
                        excluded: edit?.excluded ?? false, corrected: edit?.mode != nil, name: edit?.name, measures: [m]))
                }
            }
        }
        // Interval arbitration splits at every boundary, retaining both sources in storage.
        let boundaries = Set(candidates.flatMap { [$0.start, $0.end] }).sorted()
        var result: [MovementLeg] = []
        var active: [MovementLeg] = []
        let sorted = candidates.sorted { $0.start < $1.start }
        let splitBoundaries = Set(edits.compactMap(\.splitAt))
        var next = 0
        for (start, end) in zip(boundaries, boundaries.dropFirst()) {
            active.removeAll { $0.end <= start }
            while next < sorted.count && sorted[next].start <= start { active.append(sorted[next]); next += 1 }
            let covering = active.filter { $0.end >= end }
            guard let best = covering.min(by: { rank($0) < rank($1) }) else { continue }
            var part = best
            part.start = start; part.end = end
            part.measures = best.measures.filter { $0.start < end && $0.end > start }.map { clipped($0, from: start, to: end) }
            part.meters = part.measures.reduce(0) { $0 + $1.meters }
            part.seconds = part.measures.reduce(0) { $0 + $1.seconds }
            part.ascent = part.measures.reduce(0) { $0 + $1.ascent }
            part.steps = part.measures.contains { $0.steps != nil } ? part.measures.reduce(0) { $0 + ($1.steps ?? 0) } : nil
            part.points = best.points.filter { $0.date >= start && $0.date <= end }
            if part.points.isEmpty { part.points = Array(best.points.prefix(1)) }
            append(part, to: &result, splitBoundaries: splitBoundaries)
        }
        return result
    }
    /// Daily query windows are an implementation boundary, not a new physical stop or trip.
    static func append(_ part: MovementLeg, to result: inout [MovementLeg], splitBoundaries: Set<Date>, pointBudget: Int? = nil) {
        if let i = result.indices.last, result[i].deviceID == part.deviceID, result[i].end == part.start,
           !splitBoundaries.contains(part.start),
           (part.mode != .stationary || part.points.allSatisfy { p in result[i].points.first.map { distance($0, p) <= 100 } ?? false }),
           result[i].mode == part.mode, result[i].gap == part.gap, result[i].excluded == part.excluded, result[i].name == part.name {
            result[i].end = part.end; result[i].meters += part.meters; result[i].seconds += part.seconds
            result[i].ascent += part.ascent
            result[i].compacted = result[i].compacted || part.compacted
            result[i].corrected = result[i].corrected || part.corrected
            result[i].confidence = min(result[i].confidence, part.confidence)
            result[i].measures.append(contentsOf: part.measures)
            if let steps = part.steps { result[i].steps = (result[i].steps ?? 0) + steps }
            result[i].points.append(contentsOf: part.points.filter { $0.date != result[i].points.last?.date })
        } else { result.append(part) }
        if let budget = pointBudget, let i = result.indices.last, result[i].points.count > budget {
            let points = result[i].points
            let step = Int(ceil(Double(points.count) / Double(budget)))
            result[i].points = points.enumerated().filter { $0.offset % step == 0 || $0.offset == points.count - 1 }.map(\.element)
        }
    }
    static func clipped(_ m: MovementMeasure, from start: Date, to end: Date) -> MovementMeasure {
        var result = m; result.start = max(start, m.start); result.end = min(end, m.end)
        let ratio = max(0, result.end.timeIntervalSince(result.start)) / max(1, m.end.timeIntervalSince(m.start))
        result.meters *= ratio; result.seconds *= ratio; result.ascent *= ratio
        result.steps = m.steps.map { steps in
            let length = max(1, m.end.timeIntervalSince(m.start))
            let from = max(0, result.start.timeIntervalSince(m.start)) / length
            let through = min(1, result.end.timeIntervalSince(m.start) / length)
            return Int(floor(Double(steps) * through)) - Int(floor(Double(steps) * from))
        }
        return result
    }
    private static func rank(_ leg: MovementLeg) -> Double {
        (leg.gap ? 1_000_000 : 0) + (leg.compacted ? 1000 : 0) +
        (leg.points.map(\.accuracy).max() ?? 10000) + (leg.deviceID.hasPrefix("phone") ? 0 : 0.001)
    }
    static func compact(_ packet: MovementPacket) -> MovementPacket {
        guard !packet.compacted, packet.samples.count > 2 else { return packet }
        var result = packet; result.compacted = true
        var summaries: [MovementMeasure] = []
        for edge in zip(packet.samples, packet.samples.dropFirst()).map(measure) {
            var cursor = edge.start
            while cursor < edge.end {
                let zeroStop = edge.mode == .stationary && edge.steps == nil
                let end = edge.gap || zeroStop ? edge.end : min(edge.end, Date(timeIntervalSince1970: (floor(cursor.timeIntervalSince1970 / 60) + 1) * 60))
                let part = clipped(edge, from: cursor, to: end)
                if let i = summaries.indices.last, summaries[i].end == cursor, summaries[i].mode == part.mode,
                   summaries[i].offset == part.offset, summaries[i].gap == part.gap,
                   (zeroStop && summaries[i].steps == nil || floor(summaries[i].start.timeIntervalSince1970 / 60) == floor(cursor.timeIntervalSince1970 / 60)) {
                    summaries[i].end = end; summaries[i].meters += part.meters; summaries[i].seconds += part.seconds; summaries[i].ascent += part.ascent
                    if let steps = part.steps { summaries[i].steps = (summaries[i].steps ?? 0) + steps }
                } else { summaries.append(part) }
                cursor = end
            }
        }
        result.measures = summaries
        // One-minute evidence and every boundary survive; sub-minute collinear points can go.
        var kept = [packet.samples[0]]
        for i in 1..<(packet.samples.count - 1) {
            let a = packet.samples[i - 1], b = packet.samples[i], c = packet.samples[i + 1]
            if b.date.timeIntervalSince(kept.last!.date) >= 60 || b.mode != a.mode || b.mode != c.mode ||
               b.stationary != a.stationary || b.visit || measure(a, b).gap || measure(b, c).gap ||
               distance(a, b) + distance(b, c) - distance(a, c) > 10 { kept.append(b) }
        }
        kept.append(packet.samples.last!); result.samples = kept
        return result
    }
}
