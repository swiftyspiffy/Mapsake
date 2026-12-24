//
//  Profile.swift
//  Mapsake
//
//  A local identity — not a cloud account. v1 uses a single default profile,
//  but the model allows multiple later (on-device profiles).
//

import Foundation
import SwiftData

/// A secondary home stored in the Profile's version-tolerant sidecar. Keeping this value type
/// beside the shared Profile model makes the schema compile consistently on every app target.
struct ProfileHome: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var subtitle: String?
    var countryISO2: String?
    var regionCode: String?
    var latitude: Double?
    var longitude: Double?

    init(
        id: UUID = UUID(), name: String, subtitle: String?, countryISO2: String?,
        regionCode: String?, latitude: Double?, longitude: Double?
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.countryISO2 = countryISO2
        self.regionCode = regionCode
        self.latitude = latitude
        self.longitude = longitude
    }
}

enum ProfileHomeCollection {
    static func encode(_ homes: [ProfileHome]) throws -> Data {
        try JSONEncoder().encode(deduplicated(homes))
    }

    static func decode(_ data: Data?) throws -> [ProfileHome] {
        guard let data, !data.isEmpty else { return [] }
        return deduplicated(try JSONDecoder().decode([ProfileHome].self, from: data))
    }

    static func merged(local: [ProfileHome], incoming: [ProfileHome]) -> [ProfileHome] {
        deduplicated(local + incoming)
    }

    private static func deduplicated(_ homes: [ProfileHome]) -> [ProfileHome] {
        var seen = Set<UUID>()
        return homes.filter { seen.insert($0.id).inserted }
    }
}

@Model
final class Profile {
    var id: UUID = UUID()
    var displayName: String = "Me"
    var createdAt: Date = Date.now
    var isActive: Bool = true
    /// Optional profile picture (downscaled JPEG). Additive — safe across migrations.
    var avatarData: Data?
    /// Optional wide profile header (bounded JPEG). Kept on the synced Profile beside the avatar.
    var bannerData: Data?
    /// Additional homes encoded as a small version-tolerant JSON sidecar. The original home fields
    /// remain the primary home and source of truth for older builds and Friends compatibility.
    var additionalHomesData: Data?

    /// The user's stable, opaque Friends share code (a UUID string). Generated once the first
    /// time the user shares their map, then reused so their invite link never changes and the
    /// same code identifies them across all their devices (it lives on the synced Profile). The
    /// code names their public `SharedMap` record. Additive + optional, so safe across migrations.
    var shareCode: String?

    /// Optional home place. Picking a city fills in its region + country; picking a
    /// region fills in its country (the gazetteer record already carries them).
    /// All additive and optional, so safe across migrations.
    var homeName: String?
    var homeSubtitle: String?
    var homeCountryISO2: String?
    var homeRegionCode: String?
    /// Home coordinate, for the atlas pin. From the picked place, else the country centroid.
    var homeLatitude: Double?
    var homeLongitude: Double?

    /// Opt-in: include the home location in the map snapshot shared with friends, so a friend's
    /// Atlas can show a pin where you live. Default OFF (home is private until you turn this on);
    /// it's mutual, so both people must enable it to see each other's homes. Additive + defaulted,
    /// so safe across migrations.
    var shareHomeWithFriends: Bool = false

    // MARK: Public web sharing (share.mapsake.app/m/<id>)
    //
    // Separate from Friends: a PUBLIC, browser-viewable link the user fully controls. The map
    // snapshot still lives in CloudKit (a dedicated `PublicSnapshot` record named by `publicShareId`);
    // mapsake.app holds only the mutable link state (on/off, password hash, expiry, surfaces) in its
    // Postgres, gated by the capability secret `publicManageKey`. All additive + optional/defaulted,
    // so safe across migrations. Nothing is published until `isPublicShareOn` is turned on.

    /// The public link slug AND the recordName of the public CloudKit `PublicSnapshot` record. Stable
    /// once created (random), so the link doesn't change; lives on the synced Profile so any of the
    /// user's devices can manage the same share. `nil` until the user first enables public sharing.
    var publicShareId: String?
    /// Capability secret proving ownership to the mapsake.app management API (Bearer token). Stored on
    /// the user's PRIVATE synced Profile so every device can edit/disable the share. `nil` until created.
    var publicManageKey: String?
    /// Master switch. OFF by default: no record, no row, nothing queryable until the user opts in.
    var isPublicShareOn: Bool = false
    /// Which lenses the public snapshot includes (csv of TravelStatus raw, e.g. "visited,lived").
    /// `nil` ⇒ all lenses. Changing it rebuilds the published snapshot.
    var publicShareLenses: String?
    /// Which surfaces the web viewer shows (csv of PublicShareSurface raw, e.g. "atlas,passport").
    /// `nil` ⇒ all surfaces. A viewer-only concern, so changing it only updates the link state.
    var publicShareSurfaces: String?
    /// When the link stops working (enforced by the website). `nil` ⇒ never expires.
    var publicShareExpiresAt: Date?
    /// Whether a password is required. The plaintext is never stored here (the website keeps only a
    /// bcrypt hash; the device keeps a local copy in the Keychain) — this just drives the UI.
    var publicShareHasPassword: Bool = false
    /// Last time the public snapshot/link state was published, for a cheap "republish if changed" guard.
    var publicShareUpdatedAt: Date?

    /// Optional (not `= []`) because CloudKit requires every relationship to be optional.
    @Relationship(deleteRule: .cascade, inverse: \PlaceMark.profile)
    var marks: [PlaceMark]?

    init(id: UUID = UUID(), displayName: String = "Me", createdAt: Date = .now,
         isActive: Bool = true, avatarData: Data? = nil) {
        self.id = id
        self.displayName = displayName
        self.createdAt = createdAt
        self.isActive = isActive
        self.avatarData = avatarData
    }
}

extension Profile {
    var additionalHomes: [ProfileHome] {
        (try? decodedAdditionalHomes()) ?? []
    }

    func decodedAdditionalHomes() throws -> [ProfileHome] {
        try ProfileHomeCollection.decode(additionalHomesData)
    }

    func replaceAdditionalHomes(_ homes: [ProfileHome]) throws {
        additionalHomesData = try ProfileHomeCollection.encode(homes)
    }

    var primaryHome: ProfileHome? {
        guard let homeName else { return nil }
        return ProfileHome(
            id: id, name: homeName, subtitle: homeSubtitle,
            countryISO2: homeCountryISO2, regionCode: homeRegionCode,
            latitude: homeLatitude, longitude: homeLongitude)
    }

    var allHomes: [ProfileHome] {
        (primaryHome.map { [$0] } ?? []) + additionalHomes
    }
}

@MainActor
extension Profile {
    /// Select the same established identity on every device after CloudKit merges profiles created
    /// by separate fresh installs. The synchronizable Friends share code is the strongest identity
    /// signal; public sharing and filled-in profile fields provide deterministic fallbacks.
    static func preferred(in profiles: [Profile], recoveredShareCode: String?) -> Profile? {
        guard !profiles.isEmpty else { return nil }
        let recovered = recoveredShareCode?.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = profiles.filter { profile in
            guard let recovered, !recovered.isEmpty else { return false }
            return profile.shareCode == recovered
        }
        return (matching.isEmpty ? profiles : matching).sorted(by: preferredOrder).first
    }

    /// Normalize the legacy `isActive` flags once a deterministic profile has been chosen. Older
    /// builds created one active profile per installation, so CloudKit could merge several `true`
    /// rows even though the app has always presented a single identity.
    @discardableResult
    static func normalizeActive(_ selected: Profile, among profiles: [Profile]) -> Bool {
        var changed = false
        for profile in profiles {
            let shouldBeActive = profile.id == selected.id
            if profile.isActive != shouldBeActive {
                profile.isActive = shouldBeActive
                changed = true
            }
        }
        return changed
    }

    private static func preferredOrder(_ lhs: Profile, _ rhs: Profile) -> Bool {
        let left = preferenceScore(lhs)
        let right = preferenceScore(rhs)
        return left == right ? lhs.id.uuidString < rhs.id.uuidString : left > right
    }

    private static func preferenceScore(_ profile: Profile) -> Int {
        var score = 0
        if profile.isPublicShareOn { score += 1_000 }
        if !(profile.publicShareId?.isEmpty ?? true) { score += 250 }
        if !(profile.shareCode?.isEmpty ?? true) { score += 100 }
        if !(profile.avatarData?.isEmpty ?? true) { score += 40 }
        if profile.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "me" {
            score += 20
        }
        if !(profile.homeName?.isEmpty ?? true) { score += 10 }
        return score
    }
}
