//
//  TVConfigurationSync.swift
//  MapsakeTV
//
//  The TV remains a read-only atlas, but follows the display preferences written by the main app.
//

import Foundation
import SwiftUI

@MainActor
enum TVConfigurationSync {
    private struct DisplaySettings: Decodable {
        var visitedColor: String
        var livedColor: String
        var nextColor: String
        var countMode: String
        var transcontinentalChoices: [String: String]
        var countryCountOverrides: [String: Bool]?
        var themeMode: String
        var mapLabelMode: String
        var mapFlagPresentation: String?
        var mapDetailLabels: Bool
        var globeAutoRotate: Bool
        var globeTheme: String
        var globeThemeOverride: GlobeThemeOverride
        var atmosphereColor: String
        var globeGlowIntensity: Double
        var atlasFillStyle: String
        var showStateFlags: Bool
        var showPhotoPins: Bool
        var photoPinZoom: Double
        var wikiInfoEnabled: Bool
        var maplightRadius: Int?
        var maplightGenerationID: String?
        var shareMaplightTotalsWithFriends: Bool?
        var statesWorldwide: Bool
        var statesContinents: [String]
        var statesCountries: [String]
        var cardOverrides: [String: CardColorOverride]?

        func apply(to state: AppState) {
            if let value = Color(hexRGBA: visitedColor) { state.visitedColor = value }
            if let value = Color(hexRGBA: livedColor) { state.livedColor = value }
            if let value = Color(hexRGBA: nextColor) { state.nextColor = value }
            if let value = CountMode(rawValue: countMode) {
                state.countMode = value
                if countryCountOverrides == nil {
                    state.countryCountOverrides = WorldCount.legacyOverrides(mode: value)
                }
            }
            state.transcontinentalChoices = transcontinentalChoices
            if let countryCountOverrides {
                state.countryCountOverrides = countryCountOverrides.filter {
                    WorldCount.optionalEntityByID[$0.key] != nil
                }
            }
            if let value = ThemeMode(rawValue: themeMode) { state.themeMode = value }
            if let value = MapLabelMode(rawValue: mapLabelMode) { state.mapLabelMode = value }
            if let mapFlagPresentation,
               let value = MapFlagPresentation(rawValue: mapFlagPresentation) {
                state.mapFlagPresentation = value
            }
            state.mapDetailLabels = mapDetailLabels
            state.globeAutoRotate = globeAutoRotate
            if let value = GlobeTheme(rawValue: globeTheme) { state.globeTheme = value }
            state.globeThemeOverride = globeThemeOverride
            if let value = Color(hexRGBA: atmosphereColor) { state.atmosphereColor = value }
            state.globeGlowIntensity = globeGlowIntensity
            if let value = AtlasFillStyle(rawValue: atlasFillStyle) { state.atlasFillStyle = value }
            state.showStateFlags = showStateFlags
            state.showPhotoPins = showPhotoPins
            state.photoPinZoom = photoPinZoom
            state.wikiInfoEnabled = wikiInfoEnabled
            if let maplightRadius, let value = MaplightRadius(rawValue: maplightRadius) {
                state.maplightRadius = value
            }
            if let maplightGenerationID, let value = UUID(uuidString: maplightGenerationID) {
                state.maplightGenerationID = value
            }
            if let shareMaplightTotalsWithFriends {
                state.shareMaplightTotalsWithFriends = shareMaplightTotalsWithFriends
            }
            state.statesWorldwide = statesWorldwide
            state.statesContinents = Set(statesContinents)
            state.statesCountries = Set(statesCountries)
            if let cardOverrides { state.cardOverrides = cardOverrides }
        }
    }

    static func apply(_ records: [SyncedConfigurationRecord], to state: AppState) {
        let candidates = records.filter { $0.key == "settings:display" }
        guard let record = preferred(candidates), !record.isDeleted, let payload = record.payload,
              let settings = try? JSONDecoder().decode(DisplaySettings.self, from: payload) else { return }
        settings.apply(to: state)
    }

    private static func preferred(
        _ records: [SyncedConfigurationRecord]
    ) -> SyncedConfigurationRecord? {
        records.reduce(nil) { best, candidate in
            guard let best else { return candidate }
            if candidate.isInitialSeed != best.isInitialSeed {
                return candidate.isInitialSeed ? best : candidate
            }
            if candidate.isInitialSeed, candidate.isDefaultValue != best.isDefaultValue {
                return candidate.isDefaultValue ? best : candidate
            }
            if candidate.updatedAt != best.updatedAt {
                return candidate.updatedAt > best.updatedAt ? candidate : best
            }
            if candidate.isDeleted != best.isDeleted { return candidate.isDeleted ? candidate : best }
            return candidate.id.uuidString > best.id.uuidString ? candidate : best
        }
    }
}
