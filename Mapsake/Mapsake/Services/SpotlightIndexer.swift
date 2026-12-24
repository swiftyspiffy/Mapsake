//
//  SpotlightIndexer.swift
//  Mapsake
//
//  Indexes the user's marked places and their achievements into Core Spotlight so they're
//  searchable from the iOS/iPadOS/macOS search field and Siri Suggestions. Tapping a result opens
//  the app to that place's story or the achievement detail (see RootView's CSSearchableItemActionType
//  handler + `navigate`). Re-indexed on launch and whenever marks or unlocks change.
//

import Foundation
import CoreSpotlight
import UniformTypeIdentifiers
import OSLog

@MainActor
enum SpotlightIndexer {
    private static let placeDomain = "places"
    private static let achievementDomain = "achievements"
    private static let sep = "|"

    /// Rebuild the whole index from the current marks + achievements. Cheap enough to run on launch
    /// and after mutations (Spotlight de-dupes by identifier; we replace each domain wholesale).
    /// `achievements` lets the caller pass an already-computed catalog; nil computes here.
    /// A plain Sendable snapshot of one indexable item, taken on the main actor (PlaceMark is a
    /// SwiftData model and must not be touched off-main).
    private struct ItemSnapshot: Sendable {
        let uid: String
        let domain: String
        let title: String
        let description: String
        let keywords: [String]
        let startDate: Date?
        let endDate: Date?
    }

    static func reindex(marks: MarkController, appState: AppState, achievements: [Achievement]? = nil) {
        Log.measure("spotlight.reindex") { reindexImpl(marks: marks, appState: appState, achievements: achievements) }
    }

    private static func reindexImpl(marks: MarkController, appState: AppState, achievements: [Achievement]?) {
        var snapshots: [ItemSnapshot] = []
        snapshots.append(ItemSnapshot(
            uid: "maplight", domain: "maplight", title: String(localized: "Maplight"),
            description: String(localized: "Your photos light up the world"),
            keywords: [String(localized: "Maplight"), String(localized: "photo map")],
            startDate: nil, endDate: nil))

        // Places: countries / regions / cities / airports (skip continents and pure roll-ups).
        for m in marks.marks {
            guard let kind = PlaceKind(rawValue: m.kindRaw), kind != .continent else { continue }
            let status = m.status
            let id = m.gazetteerID ?? m.countryISO2 ?? m.name
            let flag = m.countryISO2.map { countryFlag($0) + " " } ?? ""
            let lensWord = status.title
            let kindWord = kind.title
            snapshots.append(ItemSnapshot(
                uid: ["place", status.rawValue, m.kindRaw, id].joined(separator: sep),
                domain: placeDomain,
                title: m.name,
                description: "\(flag)\(lensWord) · \(kindWord)",
                keywords: [m.name, kindWord, lensWord, m.countryISO2].compactMap { $0 },
                startDate: m.startDate, endDate: m.endDate))
        }

        // Achievements (unlocked and in-progress, so searching by name always finds them).
        for a in achievements ?? Achievements.forUser(marks, appState) {
            snapshots.append(ItemSnapshot(
                uid: ["ach", a.id].joined(separator: sep),
                domain: achievementDomain,
                title: a.title,
                description: a.isUnlocked ? "Unlocked · \(a.detail)" : "\(a.progress) of \(a.target) · \(a.detail)",
                keywords: [a.title, "achievement"],
                startDate: nil, endDate: nil))
        }

        // CSSearchableItem construction + the index calls run off-main (CSSearchableIndex is
        // thread-safe); building thousands of attribute sets on the main actor caused post-mark
        // hitches at scale.
        let toIndex = snapshots
        Task.detached(priority: .utility) {
            let index = CSSearchableIndex.default()
            let items = toIndex.map { s -> CSSearchableItem in
                let attrs = CSSearchableItemAttributeSet(contentType: UTType.text)
                attrs.title = s.title
                attrs.contentDescription = s.description
                attrs.keywords = s.keywords
                if let d = s.startDate { attrs.startDate = d }
                if let d = s.endDate { attrs.endDate = d }
                return CSSearchableItem(uniqueIdentifier: s.uid, domainIdentifier: s.domain, attributeSet: attrs)
            }
            index.deleteSearchableItems(withDomainIdentifiers: ["places", "achievements", "maplight"]) { _ in
                index.indexSearchableItems(items) { error in
                    if let error { Log.app.error("Spotlight index failed: \(error.localizedDescription, privacy: .public)") }
                    else { Log.app.info("Spotlight indexed \(items.count) items") }
                }
            }
        }
    }

    /// Route a tapped Spotlight result (its uniqueIdentifier) to the right screen via AppState.
    static func navigate(to identifier: String, appState: AppState) {
        let parts = identifier.components(separatedBy: sep)
        guard let first = parts.first else { return }
        switch first {
        case "maplight":
            appState.pendingNavigation = .maplight
        case "place" where parts.count == 4:
            let status = TravelStatus(rawValue: parts[1]) ?? .visited
            appState.pendingNavigation = .place(kind: parts[2], id: parts[3], status: status)
        case "ach" where parts.count == 2:
            appState.pendingNavigation = .achievement(id: parts[1])
        default:
            Log.app.debug("Unrecognized Spotlight id: \(identifier, privacy: .public)")
        }
    }
}
