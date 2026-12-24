//
//  FriendsDiagnostics.swift
//  Mapsake
//
//  Builds the opt-in "everything about my Friends" diagnostic for a feedback report, so the developer
//  can debug the most common Friends failures (my friend can't see my map, I can't see theirs, a mutual
//  add never completed, a stale snapshot) WITHOUT a back-and-forth. It gathers, in one JSON blob:
//
//   • MY identity + share state: my share code (on the Profile AND the recovery copy in the iCloud
//     Keychain, plus whether they agree), whether I've ever published, my last-published signature,
//     home-sharing + avatar flags, and the (separate) public-web-share state.
//   • MY friends: every `Friend` row (incoming/outgoing, share code, in-roster?, notify prefs, legacy
//     CKShare fields) plus a summary of each cached snapshot (lens/kind/status counts, achievements,
//     avatar/home presence, byte size) — the metadata, never the friend's photos.
//   • LIVE CloudKit (best-effort, opt-in): my iCloud account status, whether MY `SharedMap` is actually
//     published (and how it compares to my cache), the raw `FriendRequest`s targeting my code (with the
//     handled/already-friend state), and a per-friend reachability check of their `SharedMap`.
//   • The local activity feed + the synced-Keychain roster + the handled-request bookkeeping.
//
//  The network section calls through `FriendShareService` (which logs + tolerates failures); on the
//  Simulator (no iCloud) it just records "noAccount" and fast failures, which is itself useful. Run it
//  off the Send path's critical section (it's `async`) so the UI can show a "Preparing …" stage. iOS /
//  iPadOS / Mac Catalyst (main app) only.
//

import Foundation
import SwiftData
import OSLog

@MainActor
enum FriendsDiagnostics {
    /// Bound the live per-friend `SharedMap` re-fetches so a user with a huge friend list doesn't make
    /// the report take forever; the reachability check is most useful for the first handful anyway.
    private static let maxLiveFriendFetches = 30
    /// Cap the embedded feed events (the store keeps up to 600); the counts cover the rest.
    private static let maxFeedEvents = 150

    /// Build the Friends diagnostics JSON. `includeNetwork` does the (opt-in) live CloudKit reads;
    /// pass `false` to keep it fully offline (local state only).
    static func snapshotJSON(marks: MarkController, context: ModelContext, includeNetwork: Bool = true) async -> String {
        let iso = ISO8601DateFormatter()
        func dstr(_ d: Date?) -> Any { d.map { iso.string(from: $0) } ?? NSNull() }
        func round3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }

        // MARK: My identity + share state (local)
        let profile = marks.profile
        let myCode = profile?.shareCode
        let keychainCode = Keychain.get("friends.shareCode", synced: true)
        let handled = UserDefaults.standard.stringArray(forKey: "friends.handledRequests") ?? []
        let handledSet = Set(handled)

        let me: [String: Any] = [
            "hasProfile": profile != nil,
            "displayName": profile?.displayName ?? NSNull(),
            "shareCodeMatchesKeychain": (myCode != nil && myCode == keychainCode),
            "hasShared": (myCode != nil),
            "shareHomeWithFriends": profile?.shareHomeWithFriends ?? false,
            "hasHome": (profile?.homeLatitude != nil && profile?.homeLongitude != nil),
            "homeName": profile?.homeName ?? NSNull(),
            "hasAvatar": (profile?.avatarData != nil),
            "lastPublishedSignature": UserDefaults.standard.string(forKey: "friends.lastPublishedSignature") ?? NSNull(),
            // Public web sharing is a SEPARATE feature, but its state is often relevant to a "sharing" report.
            "publicShareOn": profile?.isPublicShareOn ?? false,
        ]

        // MARK: My friends (local)
        let friends = ((try? context.fetch(FetchDescriptor<Friend>())) ?? [])
            .sorted { $0.addedAt < $1.addedAt }
        let roster = FriendRoster.load()
        let rosterCodes = Set(roster.map(\.code))

        var friendJSON: [[String: Any]] = []
        var incomingCount = 0, outgoingCount = 0, withCode = 0, withSnapshot = 0
        for f in friends {
            if f.isIncoming { incomingCount += 1 }
            if f.isOutgoing { outgoingCount += 1 }
            if let c = f.shareCode, !c.isEmpty { withCode += 1 }
            let snap = f.sharedProfile
            if snap != nil { withSnapshot += 1 }

            var cached: [String: Any] = ["hasSnapshot": snap != nil,
                                         "snapshotBytes": f.cachedStatsJSON?.utf8.count ?? 0]
            if let s = snap {
                var byKind: [String: Int] = [:], byStatus: [String: Int] = [:], dated = 0
                for m in s.marks {
                    byKind[m.kind, default: 0] += 1
                    byStatus[m.status, default: 0] += 1
                    if m.startDate != nil { dated += 1 }
                }
                cached["displayName"] = s.displayName
                cached["lenses"] = s.lenses
                cached["markCount"] = s.marks.count
                cached["byKind"] = byKind
                cached["byStatus"] = byStatus
                cached["achievementUnlocks"] = s.achievementUnlocks?.count ?? 0
                cached["datedMarks"] = dated
                cached["hasAvatar"] = (s.avatar != nil)
                cached["hasHome"] = (s.homeCoordinate != nil)
                cached["exportedAt"] = iso.string(from: s.exportedAt)
            }

            friendJSON.append([
                "id": f.id.uuidString,
                "displayName": f.displayName,
                "addedAt": iso.string(from: f.addedAt),
                "colorHue": round3(f.colorHue),
                "isIncoming": f.isIncoming,
                "isOutgoing": f.isOutgoing,
                "inRoster": f.shareCode.map { rosterCodes.contains($0) } ?? false,
                "cached": cached,
                "notify": [
                    "visited": f.notifyVisited, "lived": f.notifyLived, "next": f.notifyNext,
                    "cooldownHours": f.notifyCooldownHours,
                    "lastNotifiedAt": dstr(f.lastNotifiedAt),
                ] as [String: Any],
                "legacy": [
                    "cloudShareURL": f.cloudShareURL ?? NSNull(),
                    "shareZoneName": f.shareZoneName ?? NSNull(),
                    "shareRecordName": f.shareRecordName ?? NSNull(),
                    "shareVisited": f.shareVisited, "shareLived": f.shareLived, "shareNext": f.shareNext,
                ] as [String: Any],
            ])
        }

        // MARK: Live CloudKit (opt-in, best-effort)
        var cloud: [String: Any] = ["queried": includeNetwork]
        if includeNetwork {
            let svc = FriendShareService.shared
            cloud["containerID"] = svc.containerIdentifier
            cloud["accountStatus"] = await svc.accountStatusString()

            // Is MY map actually published, and how does it compare to what I have cached locally?
            if let code = myCode {
                var mine: [String: Any] = [:]
                do {
                    let p = try await svc.fetchSharedMap(code: code)
                    mine["found"] = true
                    mine["displayName"] = p.displayName
                    mine["lenses"] = p.lenses
                    mine["markCount"] = p.marks.count
                    mine["exportedAt"] = iso.string(from: p.exportedAt)
                    mine["hasAvatar"] = (p.avatar != nil)
                    mine["hasHome"] = (p.homeCoordinate != nil)
                } catch {
                    mine["found"] = false
                    mine["error"] = error.localizedDescription
                }
                cloud["myPublishedMap"] = mine
            } else {
                cloud["myPublishedMap"] = ["found": false, "note": "no share code yet (never shared)"] as [String: Any]
            }

            // Raw FriendRequests targeting my code (before the handled-set filter), so we can see pending
            // mutual adds that haven't completed.
            if let code = myCode {
                let reqs = await svc.incomingRequests(forMyCode: code)
                cloud["incomingRequests"] = [
                    "count": reqs.count,
                    "unhandledCount": reqs.filter { !handledSet.contains($0.recordName) }.count,
                    "requests": reqs.prefix(50).map { r -> [String: Any] in
                        [
                            "recordName": r.recordName,
                            "fromName": r.fromName,
                            "handled": handledSet.contains(r.recordName),
                            "alreadyFriend": friends.contains { $0.isIncoming && $0.shareCode == r.fromCode },
                        ]
                    },
                ] as [String: Any]
            }

            // Per-friend reachability: can I still fetch each friend's SharedMap, and does it differ from
            // my cached copy (a stale cache vs. a genuinely-unreachable map are very different bugs).
            var fetched = 0
            for (i, f) in friends.enumerated() {
                guard fetched < maxLiveFriendFetches, let code = f.shareCode, !code.isEmpty else { continue }
                fetched += 1
                var live: [String: Any] = [:]
                do {
                    let p = try await svc.fetchSharedMap(code: code)
                    live["reachable"] = true
                    live["displayName"] = p.displayName
                    live["markCount"] = p.marks.count
                    live["exportedAt"] = iso.string(from: p.exportedAt)
                    if let cachedSnap = f.sharedProfile {
                        live["differsFromCached"] = (p.marks != cachedSnap.marks
                            || p.displayName != cachedSnap.displayName
                            || p.achievementUnlocks != cachedSnap.achievementUnlocks)
                    }
                } catch {
                    live["reachable"] = false
                    live["error"] = error.localizedDescription
                }
                friendJSON[i]["live"] = live
            }
            cloud["liveFriendFetches"] = fetched
            if withCode > maxLiveFriendFetches { cloud["liveFriendFetchesTruncated"] = true }
        }

        // MARK: Local activity feed
        let feedEvents = FriendFeedStore.recent()   // newest first
        var byFriend: [String: Int] = [:]
        for e in feedEvents { byFriend[e.friendName, default: 0] += 1 }
        let recentFeed = feedEvents.prefix(maxFeedEvents).map { e -> [String: Any] in
            var row: [String: Any] = [
                "friendName": e.friendName,
                "friendShareCode": e.friendShareCode,
                "detectedAt": iso.string(from: e.detectedAt),
            ]
            if e.isAchievement {
                row["type"] = "achievement"
                row["achievementTitle"] = e.achievementTitle ?? NSNull()
            } else {
                row["type"] = "place"
                row["placeName"] = e.placeName ?? NSNull()
                row["countryISO2"] = e.countryISO2 ?? NSNull()
                row["kind"] = e.kind ?? NSNull()
                row["status"] = e.status ?? NSNull()
            }
            return row
        }

        // MARK: Assemble
        let root: [String: Any] = [
            "schema": 1,
            "generatedAt": iso.string(from: Date()),
            "link": ["host": FriendLink.host],
            "me": me,
            "summary": [
                "friendsTotal": friends.count,
                "incoming": incomingCount,
                "outgoing": outgoingCount,
                "withShareCode": withCode,
                "withCachedSnapshot": withSnapshot,
                "rosterCount": roster.count,
                "handledRequestCount": handled.count,
                "feedEvents": feedEvents.count,
            ],
            "cloud": cloud,
            "handledRequests": [
                "count": handled.count,
                "recordNames": Array(handled.prefix(200)),
            ] as [String: Any],
            "roster": [
                "count": roster.count,
                "entries": roster.map { ["code": $0.code, "name": $0.name, "hue": round3($0.hue)] as [String: Any] },
            ] as [String: Any],
            "friends": friendJSON,
            "feed": [
                "totalEvents": feedEvents.count,
                "byFriend": byFriend,
                "earliest": dstr(feedEvents.last?.detectedAt),
                "latest": dstr(feedEvents.first?.detectedAt),
                "recent": recentFeed,
                "recentTruncated": feedEvents.count > maxFeedEvents,
            ],
        ]

        guard JSONSerialization.isValidJSONObject(root),
              let data = try? JSONSerialization.data(withJSONObject: SupportPrivacy.diagnostic(root, friends: true), options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            Log.sync.error("Friends diagnostics serialization failed")
            return "{\"schema\":1,\"error\":\"serialization failed\"}"
        }
        Log.sync.info("Friends diagnostics built: \(data.count, privacy: .public) bytes, \(friends.count, privacy: .public) friend(s), network=\(includeNetwork, privacy: .public)")
        return str
    }
}
