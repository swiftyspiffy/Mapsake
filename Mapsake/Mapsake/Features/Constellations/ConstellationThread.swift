//
//  ConstellationThread.swift
//  Mapsake
//
//  The thread model: one discovered connection between 2-5 distant places, with the machine-
//  readable "why" (family + chips) and the exemplar photo pairs that drive the card and the
//  match-cut cinema. Ids are content-derived (SHA256 of the sorted place keys + family), so a
//  recompute that rediscovers the same connection produces the same id and the dismissed-ids
//  filter holds forever.
//

import Foundation
import CryptoKit

/// What kind of connection a thread is. The scoring engine picks the strongest cleared signal.
nonisolated enum ThreadFamily: Codable, Hashable, Sendable {
    case motif(ConstellationMotif)     // both places keep photographing the same thing
    case visualEcho                    // pure feature-print resemblance, no named motif
    case ritual                        // same calendar week across 3+ years
    case light(LightClass)             // the same quality of light, again and again

    /// Stable token used in the thread id (NOT for display).
    var token: String {
        switch self {
        case .motif(let m): "motif:\(m.rawValue)"
        case .visualEcho: "visual"
        case .ritual: "ritual"
        case .light(let l): "light:\(l.rawValue)"
        }
    }
}

/// One reason chip on a thread card. Rendering (localized text, icons) happens in the UI layer;
/// the engine stores only the structured facts.
nonisolated enum WhyChip: Codable, Hashable, Sendable {
    case motif(ConstellationMotif)
    case light(LightClass)
    case season(Int)                   // 0 spring, 1 summer, 2 autumn, 3 winter (hemisphere-corrected)
    case ritualWeek(Int)               // ISO week number the visits keep landing on
    case distanceKm(Int)
    case yearSpan(Int, Int)            // first...last year the connection spans
}

/// One exemplar photo pair for an adjacent place pair in the thread (the match-cut material).
nonisolated struct ThreadPhotoPair: Codable, Hashable, Sendable {
    var assetKeyA: String
    var placeKeyA: String
    var assetKeyB: String
    var placeKeyB: String
    var distance01: Double             // print distance (1 - cosine), lower = more alike
}

nonisolated struct ConstellationThread: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var placeKeys: [String]            // 2...5, engine-ordered (strongest link first)
    var family: ThreadFamily
    var whyChips: [WhyChip]
    var pairs: [ThreadPhotoPair]
    var score: Double
    var discoveredAt: Date

    /// Content-derived id: stable across recomputes so keep/dismiss/seen bookkeeping sticks.
    static func makeID(placeKeys: [String], family: ThreadFamily) -> String {
        let material = placeKeys.sorted().joined(separator: "|") + "#" + family.token
        let digest = SHA256.hash(data: Data(material.utf8))
        return digest.map { String(format: "%02x", $0) }.prefix(16).joined()
    }
}
