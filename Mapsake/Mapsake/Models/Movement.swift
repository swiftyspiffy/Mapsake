import Foundation
import SwiftData

/// Immutable capture batches, including both phone and Watch evidence. Raw coordinates only enter
/// the private store and explicit Movement exports, never public/relay projections.
@Model final class MovementChunk {
    var id: UUID = UUID()
    var deviceID: String = ""
    var generation: UUID = MovementDefaults.generation
    var start: Date = Date.now
    var end: Date = Date.now
    var payload: Data = Data()
    var digest: String = ""
    var compacted: Bool = false
    var privacyRevision: Date = Date(timeIntervalSince1970: 0)
    var updatedAt: Date = Date.now
    init(packet: MovementPacket, payload: Data, digest: String) {
        id = packet.id; deviceID = packet.deviceID; generation = packet.generation
        start = packet.samples.first?.date ?? .now; end = packet.samples.last?.date ?? start
        self.payload = payload; self.digest = digest; compacted = packet.compacted
    }
}

/// Append-only changes provide durable corrections, private names, preferences and deletion
/// barriers. A late device upload cannot undo a newer deletion or a user's correction.
@Model final class MovementChange {
    var id: UUID = UUID()
    var key: String = ""
    var kind: String = ""
    var payload: Data = Data()
    var updatedAt: Date = Date.now
    init(key: String, payload: Data, updatedAt: Date = .now) {
        self.key = key; kind = String(key.split(separator: ":").first ?? ""); self.payload = payload; self.updatedAt = updatedAt
    }
}

nonisolated enum MovementDefaults {
    static let generation = UUID(uuidString: "4D4F5645-4D45-4E54-8000-000000000001")!
    static let maxBytes = 256 * 1024
    static let maxSamples = 512
}
nonisolated enum MovementMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case unknown, stationary, walking, running, cycling, vehicle, car, train, ferry, plane
    var id: String { rawValue }
    var title: String {
        switch self {
        case .unknown: String(localized: "Unknown")
        case .stationary: String(localized: "Stopped")
        case .walking: String(localized: "Walking")
        case .running: String(localized: "Running")
        case .cycling: String(localized: "Cycling")
        case .vehicle: String(localized: "Vehicle")
        case .car: String(localized: "Car")
        case .train: String(localized: "Train")
        case .ferry: String(localized: "Ferry")
        case .plane: String(localized: "Plane")
        }
    }
    var icon: String {
        switch self {
        case .unknown: "questionmark.circle"
        case .stationary: "mappin.circle.fill"
        case .walking: "figure.walk"
        case .running: "figure.run"
        case .cycling: "bicycle"
        case .vehicle, .car: "car.fill"
        case .train: "tram.fill"
        case .ferry: "ferry.fill"
        case .plane: "airplane"
        }
    }
}
nonisolated enum MovementQuality: String, Codable, CaseIterable, Identifiable, Sendable {
    case balanced, saver, detailed
    var id: String { rawValue }
    var title: String {
        switch self {
        case .balanced: String(localized: "Balanced")
        case .saver: String(localized: "Battery Saver")
        case .detailed: String(localized: "Detailed")
        }
    }
}
nonisolated struct MovementPreferences: Codable, Sendable {
    var quality: MovementQuality = .balanced
    var automaticVisits = true
    var automaticVisitsSince: Date? = nil
    var retentionDays = 365 // zero means forever
}
nonisolated struct MovementSample: Codable, Hashable, Sendable {
    var date: Date
    var latitude: Double
    var longitude: Double
    var accuracy: Double
    var speed: Double? = nil
    var course: Double? = nil
    var altitude: Double? = nil
    var verticalAccuracy: Double? = nil
    var mode: MovementMode = .unknown
    var confidence: Int = 0
    var offset: Int = 0
    var reducedAccuracy = false
    var stationary = false
    var visit = false
    var steps: Int? = nil
    /// Explicit device-local recording interruption before this observation. Nil in older packets.
    var gapBefore: Bool? = nil
    var valid: Bool {
        latitude.isFinite && longitude.isFinite && accuracy.isFinite && accuracy >= 0 &&
        (-90...90).contains(latitude) && (-180...180).contains(longitude) &&
        date.timeIntervalSince1970.isFinite && (-86_400...86_400).contains(offset) && (0...2).contains(confidence) &&
        [speed, course, altitude, verticalAccuracy].compactMap { $0 }.allSatisfy(\.isFinite) &&
        (speed.map { $0 >= 0 && $0 <= 350 } ?? true) && (steps.map { (0...1_000_000).contains($0) } ?? true)
    }
}
nonisolated struct MovementPacket: Codable, Sendable {
    var version = 1
    var id: UUID = UUID()
    var generation: UUID = MovementDefaults.generation
    var deviceID: String
    var samples: [MovementSample]
    var compacted = false
    /// Per-original-edge measures survive point simplification without inflating route distance.
    var measures: [MovementMeasure]? = nil
}
nonisolated struct MovementMeasure: Codable, Sendable {
    var start: Date
    var end: Date
    var offset: Int
    var mode: MovementMode
    var meters: Double
    var seconds: Double
    var ascent: Double
    var steps: Int?
    var gap: Bool
}
nonisolated struct MovementEdit: Codable, Sendable {
    var start: Date
    var end: Date
    var mode: MovementMode? = nil
    var name: String? = nil
    var excluded = false
    var deleted = false
    var splitAt: Date? = nil
    var merge = false
}
nonisolated struct MovementPrivatePlace: Codable, Sendable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var latitude: Double
    var longitude: Double
    var radius: Double = 100
    var deleted = false
}
nonisolated struct MovementLeg: Identifiable, Sendable {
    var id: String { "\(deviceID):\(start.timeIntervalSince1970)" }
    var deviceID: String
    var start: Date
    var end: Date
    var mode: MovementMode
    var points: [MovementSample]
    var meters: Double = 0
    var seconds: Double = 0
    var ascent: Double = 0
    var steps: Int? = nil
    var gap = false
    var compacted = false
    var confidence = 0
    var excluded = false
    var corrected = false
    var name: String? = nil
    var measures: [MovementMeasure] = []
    var offset: Int { points.first?.offset ?? 0 }
    var isStop: Bool { mode == .stationary && seconds >= 600 && !gap }
}

nonisolated struct MovementVisitLink: Codable, Sendable {
    var markID: UUID
    var placeKey: String
    var start: Date
    var end: Date
    var baseline: Data
}


nonisolated enum MovementPauseSchedule {
    static let deadlineKey = "movement.capture.pauseUntil"
    static let gapKey = "movement.capture.pendingGap"
    static let minimumDateKey = "movement.capture.minimumDate"
    static func tomorrowMorning(now: Date = .now, calendar: Calendar = .current) -> Date? {
        guard let day = calendar.date(byAdding: .day, value: 1, to: now) else { return nil }
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day)
    }
}
