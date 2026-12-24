//
//  AchievementUnlocks.swift
//  Mapsake
//
//  Remembers when each achievement was first earned, so badges can show "Unlocked · <date>".
//  Stamped the first time the app sees an achievement as unlocked (so the date is the day you
//  crossed it while using the app). Cleared by the factory reset.
//

import Foundation

enum AchievementUnlocks {
    private static let key = "achievement.unlocks"   // [id: timeIntervalSince1970]

    /// id → date for everything earned so far.
    static func dates() -> [String: Date] {
        let raw = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        return raw.mapValues { Date(timeIntervalSince1970: $0) }
    }

    /// Stamp any newly-unlocked ids with `now`; returns the full id → date map.
    @discardableResult
    static func record(unlockedIDs: [String], now: Date = Date()) -> [String: Date] {
        var raw = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        var changed = false
        for id in unlockedIDs where raw[id] == nil {
            raw[id] = now.timeIntervalSince1970
            changed = true
        }
        if changed { UserDefaults.standard.set(raw, forKey: key) }
        return raw.mapValues { Date(timeIntervalSince1970: $0) }
    }

    /// Seed historical Maplight and photo-history unlocks from capture dates instead of producing
    /// a confetti burst the first time an existing library is indexed.
    static func seed(_ dates: [String: Date]) {
        var raw = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        var changed = false
        for (id, date) in dates where raw[id] == nil {
            raw[id] = date.timeIntervalSince1970
            changed = true
        }
        if changed { UserDefaults.standard.set(raw, forKey: key) }
    }

    static func clearMaplight() {
        var raw = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        raw = raw.filter { !$0.key.hasPrefix("maplight-") }
        UserDefaults.standard.set(raw, forKey: key)
    }

    static func reset() {
        UserDefaults.standard.removeObject(forKey: key)
        AchievementExplorerSnapshotStore.reset()
    }
}
