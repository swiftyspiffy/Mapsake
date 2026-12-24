//
//  AchievementSeen.swift
//  Mapsake
//
//  Tracks which COMPLETED achievements the user has already seen, so the Achievements tab can
//  badge newly-unlocked ones and celebrate them the first time the tab is opened. Stored in
//  UserDefaults. On first use we baseline every currently-unlocked achievement as seen, so an
//  existing user isn't flooded with "new" badges for things they earned long ago.
//

import Foundation

enum AchievementSeen {
    private static let key = "achievement.seen"
    private static let initKey = "achievement.seen.initialized"

    static func seen() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    /// Unlocked achievement ids not yet marked seen (the "new" ones).
    static func unread(unlockedIDs: [String]) -> [String] {
        let s = seen()
        return unlockedIDs.filter { !s.contains($0) }
    }

    static func markSeen(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        var s = seen()
        s.formUnion(ids)
        UserDefaults.standard.set(Array(s), forKey: key)
    }

    /// First run only: treat everything already unlocked as seen, so only FUTURE unlocks are new.
    static func baselineIfNeeded(unlockedIDs: [String]) {
        guard !UserDefaults.standard.bool(forKey: initKey) else { return }
        markSeen(unlockedIDs)
        UserDefaults.standard.set(true, forKey: initKey)
    }

    static func reset() {
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.removeObject(forKey: initKey)
    }
}
