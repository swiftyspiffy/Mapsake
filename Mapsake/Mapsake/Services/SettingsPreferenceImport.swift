import Foundation
import CoreFoundation
import SwiftUI

/// A settings document is not a travel backup. Validate its entire feature-scoped payload before
/// offering a review; applying it never opens a model context or accesses a travel-data store.
enum SettingsPreferenceImport {
    static let maximumBytes = 2 * 1_024 * 1_024

    struct Review: Identifiable {
        let id = UUID()
        let featureID: String
        let values: [String: Any]

        func apply(to defaults: UserDefaults = .standard) {
            for (key, value) in values { defaults.set(value, forKey: key) }
        }
    }

    enum InvalidDocument: LocalizedError {
        case invalid
        var errorDescription: String? {
            String(localized: "Choose a settings export for this feature. The file is invalid, too large, or contains unsupported settings. Nothing was changed.")
        }
    }

    static func review(_ data: Data, featureID: String) throws -> Review {
        guard data.count <= maximumBytes,
              let feature = SettingsSafetyCatalog.features.first(where: { $0.id == featureID }),
              let document = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              document["feature"] as? String == featureID,
              let settings = document["settings"] as? [String: Any],
              Set(document.keys).isSubset(of: ["feature", "settings"]),
              Set(settings.keys).isSubset(of: feature.preferenceKeys) else {
            throw InvalidDocument.invalid
        }
        var values: [String: Any] = [:]
        for (key, value) in settings { values[key] = try validatedValue(value, for: key) }
        return Review(featureID: featureID, values: values)
    }

    static func read(_ url: URL, featureID: String) throws -> Review {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try review(handle.read(upToCount: maximumBytes + 1) ?? Data(), featureID: featureID)
    }

    /// Used for both reviewed file imports and the small portable-preference sync records.
    static func validatedValue(_ value: Any, for key: String) throws -> Any {
        guard SettingsSafetyCatalog.isSafePreferenceKey(key) else { throw InvalidDocument.invalid }
        let booleanKeys: Set<String> = [
            "globe.autoRotate", "atlas.showLensSelector", "map.detailLabels", "map.hideUnmarkedFlags",
            "map.hideStatusOnBoundaryFlags", "map.timeZoneStandardColors", "map.stateFlags",
            "map.photoPins", "states.worldwide", "map.photoRoutes", "map.photoRoutes.shading",
            "wiki.enabled", "oec.enabled", "weather.enabled", "travelGames.wikipediaTriviaEnabled",
            "worldClock.atlasFavoritesFirst",
        ]
        if booleanKeys.contains(key) || AccessibilityMotionPolicy.preferenceKeys.contains(key) {
            guard let number = value as? NSNumber,
                  CFGetTypeID(number) == CFBooleanGetTypeID() else { throw InvalidDocument.invalid }
            return number.boolValue
        }
        switch key {
        case BelowHorizonStyle.defaultsKey: return try enumString(value, BelowHorizonStyle.self)
        case "theme.mode": return try enumString(value, ThemeMode.self)
        case "map.labelMode": return try enumString(value, MapLabelMode.self)
        case "map.flagPresentation": return try enumString(value, MapFlagPresentation.self)
        case "atlas.fillStyle": return try enumString(value, AtlasFillStyle.self)
        case "count.mode": return try enumString(value, CountMode.self)
        case "map.photoRoutes.grouping": return try enumString(value, PhotoRouteGroupingMode.self)
        case "map.photoRoutes.line": return try enumString(value, PhotoRouteLineStyle.self)
        case "map.photoRoutes.arrow": return try enumString(value, PhotoRouteArrowStyle.self)
        case "map.photoRoutes.label": return try enumString(value, PhotoRouteLabelStyle.self)
        case "map.photoRoutes.gap": return try enumString(value, PhotoRouteMaximumGap.self)
        case "weather.temperatureUnit": return try enumString(value, WeatherTemperatureUnit.self)
        case WorldClockFavorites.orderDefaultsKey: return try enumString(value, WorldClockFavoriteOrder.self)
        case "accent.visited", "accent.lived", "accent.next", "map.photoRoutes.color":
            guard let text = value as? String, text.count == 8,
                  text.allSatisfy(\.isHexDigit) else { throw InvalidDocument.invalid }
            return text
        case "map.countryFlagMaximumDistance", "map.regionFlagMaximumDistance", "map.photoPinZoom":
            return try number(value, within: 1...100_000_000)
        case "map.photoRoutes.maxDistanceMeters": return try number(value, within: 0...100_000_000)
        case "map.photoRoutes.width": return try number(value, within: 0.5...20)
        case WorldClockFavorites.defaultsKey:
            guard let ids = value as? [String], validStrings(ids) else { throw InvalidDocument.invalid }
            return WorldClockFavorites.normalized(ids)
        case "states.continents", "states.countries", "count.trans", "count.entities",
             WidgetCustomizationStore.defaultsKey:
            guard let object = value as? [String: Any], object.count == 2,
                  object["encoding"] as? String == "base64", let text = object["value"] as? String,
                  let data = Data(base64Encoded: text), data.count <= maximumBytes else {
                throw InvalidDocument.invalid
            }
            let decoder = JSONDecoder()
            switch key {
            case "states.continents", "states.countries":
                guard let strings = try? decoder.decode([String].self, from: data),
                      validStrings(strings) else { throw InvalidDocument.invalid }
            case "count.trans":
                guard let choices = try? decoder.decode([String: String].self, from: data),
                      choices.count <= 1_000, validStrings(Array(choices.keys)),
                      validStrings(Array(choices.values)) else { throw InvalidDocument.invalid }
            case "count.entities":
                guard let choices = try? decoder.decode([String: Bool].self, from: data),
                      choices.count <= 1_000, validStrings(Array(choices.keys)) else { throw InvalidDocument.invalid }
            default:
                guard let widgets = try? decoder.decode(WidgetCustomizationPreferences.self, from: data),
                      validStrings(widgets.travelClockPlaceIDs) else { throw InvalidDocument.invalid }
                for style in [widgets.mapStats, widgets.travelClock, widgets.achievements,
                              widgets.travelStats, widgets.nextDestination] {
                    for color in [style.backgroundTop, style.backgroundBottom, style.unvisitedLand,
                                  style.accent, style.text] {
                        guard color.count == 8, color.allSatisfy(\.isHexDigit) else { throw InvalidDocument.invalid }
                    }
                }
            }
            return data
        default: throw InvalidDocument.invalid
        }
    }

    private static func validStrings(_ strings: [String]) -> Bool {
        strings.count <= 10_000 && strings.allSatisfy { !$0.isEmpty && $0.utf8.count <= 256 }
    }

    private static func enumString<T: RawRepresentable>(_ value: Any, _ type: T.Type) throws -> String
    where T.RawValue == String {
        guard let text = value as? String, T(rawValue: text) != nil else { throw InvalidDocument.invalid }
        return text
    }

    private static func number(_ value: Any, within bounds: ClosedRange<Double>) throws -> Double {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, bounds.contains(number.doubleValue) else { throw InvalidDocument.invalid }
        return number.doubleValue
    }
}

extension AppState {
    /// Refresh only reviewed keys. Missing keys in an older export never reset newer preferences.
    func applyRestoredPreferences(_ values: [String: Any]) {
        for (key, value) in values {
            switch key {
            case "theme.mode": if let text = value as? String, let mode = ThemeMode(rawValue: text) { themeMode = mode }
            case "accent.visited": if let text = value as? String, let color = Color(hexRGBA: text) { visitedColor = color }
            case "accent.lived": if let text = value as? String, let color = Color(hexRGBA: text) { livedColor = color }
            case "accent.next": if let text = value as? String, let color = Color(hexRGBA: text) { nextColor = color }
            case "atlas.showLensSelector": if let flag = value as? Bool { showAtlasLensSelector = flag }
            case "globe.autoRotate": globeAutoRotate = false
            case "map.detailLabels": if let flag = value as? Bool { mapDetailLabels = flag }
            case "map.labelMode": if let text = value as? String, let mode = MapLabelMode(rawValue: text) { mapLabelMode = mode }
            case "map.flagPresentation": if let text = value as? String, let mode = MapFlagPresentation(rawValue: text) { mapFlagPresentation = mode }
            case "map.hideUnmarkedFlags": if let flag = value as? Bool { hideUnmarkedFlags = flag }
            case "map.hideStatusOnBoundaryFlags": if let flag = value as? Bool { hideStatusOnBoundaryFlags = flag }
            case "map.timeZoneStandardColors": if let flag = value as? Bool { timeZoneStandardColors = flag }
            case "atlas.fillStyle": if let text = value as? String, let mode = AtlasFillStyle(rawValue: text) { atlasFillStyle = mode }
            case "map.stateFlags": if let flag = value as? Bool { showStateFlags = flag }
            case "map.countryFlagMaximumDistance": if let number = value as? Double { countryFlagMaximumDistance = AtlasFlagVisibilityPolicy.clamped(number) }
            case "map.regionFlagMaximumDistance": if let number = value as? Double { regionFlagMaximumDistance = AtlasFlagVisibilityPolicy.clamped(number) }
            case "map.photoPins": if let flag = value as? Bool { showPhotoPins = flag }
            case "map.photoPinZoom": if let number = value as? Double { photoPinZoom = number }
            case "states.worldwide": if let flag = value as? Bool { statesWorldwide = flag }
            case "states.continents": if let data = value as? Data, let strings = try? JSONDecoder().decode([String].self, from: data) { statesContinents = Set(strings) }
            case "states.countries": if let data = value as? Data, let strings = try? JSONDecoder().decode([String].self, from: data) { statesCountries = Set(strings) }
            case "count.mode": if let text = value as? String, let mode = CountMode(rawValue: text) { countMode = mode }
            case "count.trans": if let data = value as? Data, let choices = try? JSONDecoder().decode([String: String].self, from: data) { transcontinentalChoices = choices }
            case "count.entities": if let data = value as? Data, let choices = try? JSONDecoder().decode([String: Bool].self, from: data) { countryCountOverrides = choices }
            case "map.photoRoutes": if let flag = value as? Bool { showPhotoRoutes = flag }
            case "map.photoRoutes.grouping": if let text = value as? String, let mode = PhotoRouteGroupingMode(rawValue: text) { photoRouteGroupingMode = mode }
            case "map.photoRoutes.line": if let text = value as? String, let mode = PhotoRouteLineStyle(rawValue: text) { photoRouteLineStyle = mode }
            case "map.photoRoutes.arrow": if let text = value as? String, let mode = PhotoRouteArrowStyle(rawValue: text) { photoRouteArrowStyle = mode }
            case "map.photoRoutes.label": if let text = value as? String, let mode = PhotoRouteLabelStyle(rawValue: text) { photoRouteLabelStyle = mode }
            case "map.photoRoutes.gap": if let text = value as? String, let mode = PhotoRouteMaximumGap(rawValue: text) { photoRouteMaximumGap = mode }
            case "map.photoRoutes.maxDistanceMeters": if let number = value as? Double { photoRouteMaximumDistanceMeters = number }
            case "map.photoRoutes.color": if let text = value as? String, let color = Color(hexRGBA: text) { photoRouteColor = color }
            case "map.photoRoutes.shading": if let flag = value as? Bool { photoRouteDirectionShading = flag }
            case "map.photoRoutes.width": if let number = value as? Double { photoRouteLineWidth = number }
            case "wiki.enabled": if let flag = value as? Bool { wikiInfoEnabled = flag }
            case "oec.enabled": if let flag = value as? Bool { oecInfoEnabled = flag }
            case "weather.enabled": if let flag = value as? Bool { weatherInfoEnabled = flag }
            case "weather.temperatureUnit": if let text = value as? String, let unit = WeatherTemperatureUnit(rawValue: text) { weatherTemperatureUnit = unit }
            default: break // @AppStorage / preference-store consumers observe their own keys.
            }
        }
    }
}
