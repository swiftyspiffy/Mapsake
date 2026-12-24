//
//  ReviewPrompt.swift
//  Mapsake
//
//  Positive-moment signals for the single app-level StoreKit review coordinator.
//  Views report milestones; RootView owns timing, cooldowns, and presentation.
//

import Foundation

enum ReviewMilestone: String, Sendable {
    case mapExpanded
    case achievementUnlocked
    case keepsakeShared
    case returningExplorer
    case tripCapsuleCreated
}

extension Notification.Name {
    static let reviewMilestoneReached = Notification.Name("mapsake.reviewMilestoneReached")
}

enum ReviewPrompt {
    static func ready(_ event: ReviewMilestone, meaningfulDays: Int) -> Bool {
        event == .keepsakeShared || meaningfulDays >= 2
    }

    static func reached(_ milestone: ReviewMilestone) {
        NotificationCenter.default.post(name: .reviewMilestoneReached, object: milestone.rawValue)
    }
}
