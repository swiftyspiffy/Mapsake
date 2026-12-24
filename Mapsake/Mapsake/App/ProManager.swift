//
//  ProManager.swift
//  Mapsake
//
//  Entitlement scaffold for a future transparent lifetime Pro. v0 ships with
//  EVERYTHING unlocked and no StoreKit/purchases — the no-monetization promise.
//  UI calls `isUnlocked(_:)` so flipping on a real purchase later is one change.
//

import Foundation

enum ProFeature: String, CaseIterable {
    case unlimitedPlaces
    case advancedStats
    case collections
    case customMaps
    case photoImport
    case friendCompare
}

@Observable
@MainActor
final class ProManager {
    /// v0: always true. A future StoreKit lifetime purchase would drive this.
    private(set) var isPro = true

    func isUnlocked(_ feature: ProFeature) -> Bool { isPro }
}
