//
//  AppState.swift
//  Mapsake
//
//  Global, observable UI state. The most important piece is `currentStatus`,
//  the active lens (visited / lived / next) that recolors and reframes the app.
//  It also owns the user-customizable lens colors (persisted in UserDefaults).
//

import SwiftUI
import OSLog
import UIKit
import Observation
import CoreLocation

/// A read-only radius presentation request passed from the calculator into the real Atlas.
/// It lives with AppState because AppState is also compiled into the tvOS companion target.
struct AtlasRadiusRequest: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let centerName: String
    let latitude: Double
    let longitude: Double
    let radiusMeters: Double

    init(
        id: UUID = UUID(), centerName: String, latitude: Double, longitude: Double,
        radiusMeters: Double
    ) {
        self.id = id
        self.centerName = centerName
        self.latitude = latitude
        self.longitude = longitude
        self.radiusMeters = radiusMeters
    }

    var isValid: Bool {
        (-90...90).contains(latitude) && (-180...180).contains(longitude)
            && radiusMeters.isFinite && radiusMeters > 0
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// Camera-distance gates shared by every AppState consumer, including companion targets.
enum AtlasFlagVisibilityPolicy {
    enum CountryDensity: Equatable, Sendable {
        case hidden, overview, full
    }

    static let countryDefaultMaximumDistance = 18_000_000.0
    static let regionDefaultMaximumDistance = 5_000_000.0
    static let allowedRange = 500_000.0...42_000_000.0

    /// The preference controls when every flag appears. A small, decluttered overview remains at
    /// globe scale so enabling flags never produces an unexpectedly empty world map.
    static func countryDensity(cameraDistance: Double, maximumDistance: Double) -> CountryDensity {
        guard cameraDistance.isFinite, cameraDistance <= allowedRange.upperBound else { return .hidden }
        return cameraDistance <= clamped(maximumDistance) ? .full : .overview
    }

    static func showsCountryFlags(cameraDistance: Double, maximumDistance: Double) -> Bool {
        countryDensity(cameraDistance: cameraDistance, maximumDistance: maximumDistance) != .hidden
    }

    static func showsRegionFlags(cameraDistance: Double, maximumDistance: Double) -> Bool {
        cameraDistance.isFinite && cameraDistance <= clamped(maximumDistance)
    }

    static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return allowedRange.upperBound }
        return min(allowedRange.upperBound, max(allowedRange.lowerBound, value))
    }
}

/// User-selectable appearance. `system` follows the device setting.
enum ThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: String(localized: "System")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        }
    }
    var icon: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max.fill"
        case .dark: "moon.fill"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// App language picker used by the legacy in-app language override.
enum AppLanguage: String, CaseIterable, Identifiable {
    case english, german, spanish, french, italian, portuguese
    case japanese, korean, russian, ukrainian, simplifiedChinese
    case finnish, bulgarian
    var id: String { rawValue }
    var label: String {
        switch self {
        case .english: "English"
        case .german: "Deutsch"
        case .spanish: "Español"
        case .french: "Français"
        case .italian: "Italiano"
        case .portuguese: "Português (Brasil)"
        case .japanese: "日本語"
        case .korean: "한국어"
        case .russian: "Русский"
        case .ukrainian: "Українська"
        case .simplifiedChinese: "简体中文"
        case .finnish: "Suomi"
        case .bulgarian: "Български"
        }
    }
    var localeCode: String {
        switch self {
        case .english: "en"
        case .german: "de"
        case .spanish: "es"
        case .french: "fr"
        case .italian: "it"
        case .portuguese: "pt"
        case .japanese: "ja"
        case .korean: "ko"
        case .russian: "ru"
        case .ukrainian: "uk"
        case .simplifiedChinese: "zh-Hans"
        case .finnish: "fi"
        case .bulgarian: "bg"
        }
    }
    var isAvailable: Bool { true }

    /// The available language matching the device language, else English.
    static var systemDefault: AppLanguage {
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        return allCases.first {
            ($0.localeCode == code || ($0 == .simplifiedChinese && code == "zh")) && $0.isAvailable
        } ?? .english
    }
}

/// How marked countries are labeled on the atlas (globe + 2D map).
enum MapLabelMode: String, CaseIterable, Identifiable {
    case none, flags, names
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: String(localized: "None")
        case .flags: String(localized: "Flags")
        case .names: String(localized: "Names")
        }
    }
    /// Whether labels should appear at all (used to short-circuit work).
    var isOn: Bool { self != .none }
}

/// The globe's surface style across the whole app: a photoreal satellite daymap (the default), a
/// natural recolor (blue ocean + green land), or the cinematic dark/cream style. Applies to every
/// globe (Atlas, a friend's map, the passport reel, place stories) via `GlobeTextureRenderer.themedTextures`.
enum GlobeTheme: String, CaseIterable, Identifiable {
    case cinematic, realistic, satellite, nightLights, terrain, blueprint, parchment, vaporwave, custom
    var id: String { rawValue }
    var label: String {
        switch self {
        case .cinematic: String(localized: "Cinematic")
        case .realistic: String(localized: "Realistic")
        case .satellite: String(localized: "Satellite")
        case .nightLights: String(localized: "Night Lights")
        case .terrain: String(localized: "Terrain")
        case .blueprint: String(localized: "Blueprint")
        case .parchment: String(localized: "Parchment")
        case .vaporwave: String(localized: "Vaporwave")
        case .custom: String(localized: "Custom")
        }
    }
}

/// The user's editable "Custom" globe palette, persisted as JSON in `AppState`. Its four colors map to
/// the `GlobeTextureRenderer.Palette` used by every showpiece globe / map surface (the live MapKit Atlas
/// keeps Apple imagery). Edited in `ThemeEditorView`; mirrored into `GlobeTextureRenderer.customPalette`.
struct GlobeThemeOverride: Codable, Equatable {
    var ocean: String
    var land: String
    var border: String
    var markedBorder: String

    static let `default` = GlobeThemeOverride(
        ocean: Color(uiColor: GlobeTextureRenderer.Palette.realistic.ocean).hexRGBA,
        land: Color(uiColor: GlobeTextureRenderer.Palette.realistic.land).hexRGBA,
        border: Color(uiColor: GlobeTextureRenderer.Palette.realistic.border).hexRGBA,
        markedBorder: Color(uiColor: GlobeTextureRenderer.Palette.realistic.markedBorder).hexRGBA)

    /// True when the ocean is bright enough that labels should use the light (dark-ink) treatment.
    var isLight: Bool {
        guard let c = Color(hexRGBA: ocean) else { return false }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (0.299 * r + 0.587 * g + 0.114 * b) > 0.6
    }

    var palette: GlobeTextureRenderer.Palette {
        func col(_ hex: String, _ fallback: UIColor) -> UIColor {
            (Color(hexRGBA: hex).map { UIColor($0) }) ?? fallback
        }
        return GlobeTextureRenderer.Palette(
            ocean: col(ocean, GlobeTextureRenderer.Palette.realistic.ocean),
            land: col(land, GlobeTextureRenderer.Palette.realistic.land),
            border: col(border, GlobeTextureRenderer.Palette.realistic.border),
            markedBorder: col(markedBorder, GlobeTextureRenderer.Palette.realistic.markedBorder),
            isLight: isLight)
    }
}

/// How marked countries / regions are drawn over the live (MapKit) Atlas: a translucent colored fill
/// over the satellite imagery (the "scratch map" look), or just a glowing outline so the imagery
/// shows through. Applies only to the live Atlas + a friend's map; the share / passport globes use
/// `GlobeTheme`. Settings → Globe.
enum AtlasFillStyle: String, CaseIterable, Identifiable {
    case fill, outline
    var id: String { rawValue }
    var label: LocalizedStringKey {
        switch self {
        case .fill: "Filled"
        case .outline: "Outlined"
        }
    }
}

/// Which level of the user's marks the live Atlas emphasizes. Country and region modes draw
/// geographic overlays; city mode draws clustered, tappable markers for every marked city.
enum AtlasGranularity: String, CaseIterable, Identifiable, Codable {
    case countries, regions, cities
    var id: String { rawValue }
    var label: LocalizedStringKey {
        switch self {
        case .countries: "Countries"
        case .regions: "Regions"
        case .cities: "Cities"
        }
    }
    var icon: String {
        switch self {
        case .countries: "globe.americas.fill"
        case .regions: "map.fill"
        case .cities: "building.2.fill"
        }
    }
}

/// A navigation request from a deep link, App Intent, or Spotlight result. Tab is a string-keyed
/// enum (not the iOS-only `AppTab`) so it can live on the shared `AppState`.
enum AppNavTab: String, Equatable, Sendable { case atlas, passport, achievements, friends, profile }

enum AppNavigation: Equatable, Sendable {
    case tab(AppNavTab, lens: TravelStatus?)
    case maplight
    case timeZones
    case parks
    case record
    case place(kind: String, id: String, status: TravelStatus)
    case placeRecord(UUID)
    case trip(UUID)
    case achievement(id: String)
    case memories
    case constellations
    case photoExplorer
    case importSource(String)
    case tool(ToolLaunch)
}

@Observable
@MainActor
final class AppState {
    /// The active lens. Changing this recolors the app accent and reframes counts.
    var currentStatus: TravelStatus = .visited

    /// When set, the app presents the import sheet for this source (used by onboarding).
    /// Import is iOS/iPad/Mac only; the tvOS viewer + App Clip never present it.
    #if !os(tvOS) && !APPCLIP
    var pendingImport: ImportSource?
    #endif

    /// A deep-link / intent / Spotlight navigation request the shell should act on, then clear.
    /// String-keyed tab (not AppTab) so this stays free of the iOS-only RootView.
    var pendingNavigation: AppNavigation?
    /// Disposable website/Profile tool launch. Inputs are never persisted or written to travel data.
    var pendingToolLaunch: ToolLaunch?
    /// Read-only radius visualization requested by the native calculator. Atlas consumes this
    /// value without inserting, updating, or deleting any place record.
    var pendingAtlasRadius: AtlasRadiusRequest?
    var importedRouteFocusID: String?
    /// Bumped by the Maplight deep link / Shortcut. Atlas observes it and pages left to Maplight.
    var maplightRequestToken = 0
    /// Hardware-keyboard, menu, App Intent, and deep-link requests for newer Atlas surfaces.
    var timeZoneRequestToken = 0
    var parksRequestToken = 0
    var recordRequestToken = 0

    /// A friend invite token captured by QR scan or Nearby exchange; the shell accepts it (reusing
    /// the same flow as a tapped invite link) then clears it.
    var pendingInviteToken: String?

    #if !APPCLIP
    /// Per-card passport color customizations (keyed by PassportCardKind.rawValue), from the card
    /// color editor. Persisted as JSON; empty = every card uses its default colors.
    var cardOverrides: [String: CardColorOverride] = AppState.loadCardOverrides() {
        didSet { AppState.saveCardOverrides(cardOverrides) }
    }
    func cardOverride(_ kind: PassportCardKind) -> CardColorOverride? { cardOverrides[kind.rawValue] }
    func setCardOverride(_ o: CardColorOverride?, for kind: PassportCardKind) {
        if let o, !o.isEmpty { cardOverrides[kind.rawValue] = o } else { cardOverrides[kind.rawValue] = nil }
    }
    static func loadCardOverrides() -> [String: CardColorOverride] {
        guard let data = UserDefaults.standard.data(forKey: "card.overrides"),
              let m = try? JSONDecoder().decode([String: CardColorOverride].self, from: data) else { return [:] }
        return m
    }
    static func saveCardOverrides(_ m: [String: CardColorOverride]) {
        if let data = try? JSONEncoder().encode(m) { UserDefaults.standard.set(data, forKey: "card.overrides") }
    }
    #endif

    /// A friend (by id) to open automatically once we land on the Friends tab — set when an
    /// incoming CloudKit share is accepted, so tapping an invite link opens that friend's map.
    var pendingFriendOpen: UUID?

    // MARK: New-user feature tour
    /// Armed when onboarding finishes this session (so the guided tour runs once the app settles or
    /// an import completes). Transient, not persisted.
    var tourPending = false
    enum FirstMapAction { case addPlace, otherSources }
    var afterCover: FirstMapAction?
    var showPlaceSearch = false
    /// One-shot request from the Settings "Take the tour" row; RootView starts the tour and clears it.
    var startTourRequested = false
    /// Whether the guided tour has run. Persisted so it doesn't auto-show again (the user can still
    /// replay it from Settings, or via Advanced "Preview as a new user").
    var tourSeen: Bool { didSet { UserDefaults.standard.set(tourSeen, forKey: "tour.seen") } }

    // MARK: Customizable lens colors

    var visitedColor: Color { didSet { persist(visitedColor, .visited) } }
    var livedColor: Color { didSet { persist(livedColor, .lived) } }
    var nextColor: Color { didSet { persist(nextColor, .next) } }

    // MARK: Country counting

    var countMode: CountMode { didSet { UserDefaults.standard.set(countMode.rawValue, forKey: "count.mode") } }
    /// iso2 → "both" or a continent code, for the transcontinental countries.
    var transcontinentalChoices: [String: String] { didSet { persistTrans() } }
    /// Stable country/territory id → included in totals. Existing installs migrate their prior
    /// Total mode once, while fresh installs receive the documented political-status defaults.
    var countryCountOverrides: [String: Bool] { didSet { persistCountryCountOverrides() } }

    // MARK: Appearance

    var themeMode: ThemeMode { didSet { UserDefaults.standard.set(themeMode.rawValue, forKey: "theme.mode") } }
    var language: AppLanguage { didSet { UserDefaults.standard.set(language.rawValue, forKey: "app.language") } }
    /// How marked countries are labeled on the globe + 2D map (None / Flags / Names; None by default).
    var mapLabelMode: MapLabelMode { didSet { UserDefaults.standard.set(mapLabelMode.rawValue, forKey: "map.labelMode") } }
    /// Flags can float as the familiar emoji or be clipped into country/state geometry.
    var mapFlagPresentation: MapFlagPresentation {
        didSet { UserDefaults.standard.set(mapFlagPresentation.rawValue, forKey: "map.flagPresentation") }
    }
    /// Presentation-only filter for people who want flags exclusively on their own places.
    var hideUnmarkedFlags: Bool {
        didSet { UserDefaults.standard.set(hideUnmarkedFlags, forKey: "map.hideUnmarkedFlags") }
    }
    var hideStatusOnBoundaryFlags: Bool {
        didSet { UserDefaults.standard.set(hideStatusOnBoundaryFlags, forKey: "map.hideStatusOnBoundaryFlags") }
    }
    var timeZoneStandardColors: Bool {
        didSet { UserDefaults.standard.set(timeZoneStandardColors, forKey: "map.timeZoneStandardColors") }
    }
    /// Whether the MapKit globe shows Apple's base labels (country/region/city names, roads, points of
    /// interest) via the hybrid satellite map. On by default. The "Map details" setting.
    var mapDetailLabels: Bool { didSet { UserDefaults.standard.set(mapDetailLabels, forKey: "map.detailLabels") } }
    /// Whether the Atlas globe gently auto-rotates when idle. On by default; users who find the
    /// motion distracting (or want a still globe to read) can turn it off.
    var showAtlasLensSelector: Bool = UserDefaults.standard.bool(forKey: "atlas.showLensSelector") {
        didSet { UserDefaults.standard.set(showAtlasLensSelector, forKey: "atlas.showLensSelector") }
    }
    var globeAutoRotate: Bool { didSet { UserDefaults.standard.set(globeAutoRotate, forKey: "globe.autoRotate") } }
    /// The Atlas globe's surface style (Settings → Display). Cinematic (default) or a natural recolor.
    var globeTheme: GlobeTheme { didSet { UserDefaults.standard.set(globeTheme.rawValue, forKey: "globe.theme") } }
    /// The user's editable "Custom" globe palette. Persisted as JSON; mirrored into
    /// `GlobeTextureRenderer.customPalette` so every themed surface renders it.
    var globeThemeOverride: GlobeThemeOverride {
        didSet {
            if let d = try? JSONEncoder().encode(globeThemeOverride) { UserDefaults.standard.set(d, forKey: "globe.custom") }
            GlobeTextureRenderer.customPalette = globeThemeOverride.palette
        }
    }
    /// Rim-glow color of the cinematic showpiece globes (passport globe + reel, import). The live MapKit
    /// Atlas keeps Apple imagery. Settings → Globe.
    var atmosphereColor: Color { didSet { UserDefaults.standard.set(atmosphereColor.hexRGBA, forKey: "globe.atmosphere") } }
    /// How strongly marked countries glow on the showpiece globes (the emission intensity). Settings → Globe.
    var globeGlowIntensity: Double { didSet { UserDefaults.standard.set(globeGlowIntensity, forKey: "globe.glow") } }
    /// How marked countries/regions are drawn over the live MapKit Atlas: translucent fill (default)
    /// or glowing outline. Settings → Globe.
    var atlasFillStyle: AtlasFillStyle { didSet { UserDefaults.standard.set(atlasFillStyle.rawValue, forKey: "atlas.fillStyle") } }
    /// The level emphasized on the Atlas lenses page: country fills, region overlays, or city pins.
    /// This is session UI state so every launch starts with the lighter Countries view.
    var atlasGranularity: AtlasGranularity
    /// Whether to float state/region/province flags (US, Canada, Mexico, major Europe) on the maps when
    /// zoomed in close enough to read them. Off by default; the flag art only covers regions that have an
    /// official flag, so coverage is partial. Settings → Globe.
    var showStateFlags: Bool { didSet { UserDefaults.standard.set(showStateFlags, forKey: "map.stateFlags") } }
    /// Camera-distance gates keep country and region flags legible and avoid building hundreds of
    /// annotations while the whole world is visible. Both are user-adjustable in Maps & Globe.
    var countryFlagMaximumDistance: Double {
        didSet {
            // Never assign this observed property from its own observer. Swift's observation
            // bookkeeping can re-enter the setter and corrupt its registrar. All external
            // decode/import paths clamp before assignment; the slider supplies an allowed value.
            UserDefaults.standard.set(
                AtlasFlagVisibilityPolicy.clamped(countryFlagMaximumDistance),
                forKey: "map.countryFlagMaximumDistance")
        }
    }
    var regionFlagMaximumDistance: Double {
        didSet {
            UserDefaults.standard.set(
                AtlasFlagVisibilityPolicy.clamped(regionFlagMaximumDistance),
                forKey: "map.regionFlagMaximumDistance")
        }
    }
    /// Whether to drop tiny pins at the exact spots your photos were taken, once you zoom the Atlas in
    /// past about city level (they'd just clutter the globe); tap one to see those photos. On by
    /// default. Built from the photo metadata cache and respects the Record photo filters. Settings → Globe.
    var showPhotoPins: Bool { didSet { UserDefaults.standard.set(showPhotoPins, forKey: "map.photoPins") } }
    /// Camera distance (meters) below which photo pins appear; user-adjustable (Settings → Globe).
    /// LARGER = pins show when more zoomed out, smaller = only when zoomed in close. Default 3.5M
    /// (regional). Clamped to a sane range by the slider.
    var photoPinZoom: Double { didSet { UserDefaults.standard.set(photoPinZoom, forKey: "map.photoPinZoom") } }
    /// Device-local Movement visibility. Recording has its own explicit opt-in.
    var movementEnabled: Bool {
        didSet {
            UserDefaults.standard.set(movementEnabled, forKey: MovementFeature.defaultsKey)
            guard oldValue != movementEnabled else { return }
            Log.feature("movement.labs", movementEnabled ? "enabled" : "disabled")
            #if !os(tvOS) && !APPCLIP
            MovementCoordinator.shared.featureAvailabilityChanged()
            #endif
        }
    }
    var showMovementRoutes: Bool {
        didSet {
            UserDefaults.standard.set(showMovementRoutes, forKey: "map.movementRoutes")
            if oldValue != showMovementRoutes { Log.feature("movement.atlasLayer", showMovementRoutes ? "enabled" : "disabled") }
        }
    }
    var showPhotoRoutes: Bool {
        didSet { UserDefaults.standard.set(showPhotoRoutes, forKey: "map.photoRoutes") }
    }
    var photoRouteLineStyle: PhotoRouteLineStyle {
        didSet { UserDefaults.standard.set(photoRouteLineStyle.rawValue, forKey: "map.photoRoutes.line") }
    }
    var photoRouteArrowStyle: PhotoRouteArrowStyle {
        didSet { UserDefaults.standard.set(photoRouteArrowStyle.rawValue, forKey: "map.photoRoutes.arrow") }
    }
    var photoRouteLabelStyle: PhotoRouteLabelStyle {
        didSet { UserDefaults.standard.set(photoRouteLabelStyle.rawValue, forKey: "map.photoRoutes.label") }
    }
    var photoRouteMaximumGap: PhotoRouteMaximumGap {
        didSet { UserDefaults.standard.set(photoRouteMaximumGap.rawValue, forKey: "map.photoRoutes.gap") }
    }
    var photoRouteMaximumDistanceMeters: Double {
        didSet {
            PhotoRouteDistancePolicy.save(
                photoRouteMaximumDistanceMeters, to: UserDefaults.standard)
        }
    }
    var photoRouteGroupingMode: PhotoRouteGroupingMode {
        didSet {
            UserDefaults.standard.set(
                photoRouteGroupingMode.rawValue, forKey: "map.photoRoutes.grouping")
        }
    }
    var photoRouteColor: Color {
        didSet { UserDefaults.standard.set(photoRouteColor.hexRGBA, forKey: "map.photoRoutes.color") }
    }
    var photoRouteDirectionShading: Bool {
        didSet { UserDefaults.standard.set(photoRouteDirectionShading, forKey: "map.photoRoutes.shading") }
    }
    var photoRouteLineWidth: Double {
        didSet { UserDefaults.standard.set(photoRouteLineWidth, forKey: "map.photoRoutes.width") }
    }

    var photoRouteStyle: PhotoRouteStyle {
        PhotoRouteStyle(
            lineStyle: photoRouteLineStyle,
            arrowStyle: photoRouteArrowStyle,
            labelStyle: photoRouteLabelStyle,
            maximumGap: photoRouteMaximumGap,
            maximumLegDistanceMeters: photoRouteMaximumDistanceMeters,
            colorHex: photoRouteColor.hexRGBA,
            directionShading: photoRouteDirectionShading,
            lineWidth: photoRouteLineWidth)
    }
    /// Whether a place's detail may fetch a photo + short summary from Wikipedia. Opt-in (the first
    /// time the user opens a Places list they're asked); off keeps that surface fully offline.
    var wikiInfoEnabled: Bool { didSet { UserDefaults.standard.set(wikiInfoEnabled, forKey: "wiki.enabled") } }
    /// Whether the one-time Wikipedia permission prompt has been shown.
    var wikiInfoAsked: Bool { didSet { UserDefaults.standard.set(wikiInfoAsked, forKey: "wiki.asked") } }
    /// Whether country stories may fetch optional goods-trade and complexity highlights from OEC.
    var oecInfoEnabled: Bool { didSet { UserDefaults.standard.set(oecInfoEnabled, forKey: "oec.enabled") } }
    /// Whether the one-time OEC permission choice has been shown. Kept separate so existing users
    /// can make the new choice without losing their prior Wikipedia preference.
    var oecInfoAsked: Bool { didSet { UserDefaults.standard.set(oecInfoAsked, forKey: "oec.asked") } }
    /// Permission is device-local and never inferred from an existing ECB rate cache.
    var currencyRatesEnabled: Bool { didSet { UserDefaults.standard.set(currencyRatesEnabled, forKey: "currency.frankfurter.enabled") } }
    var currencyRatesAsked: Bool { didSet { UserDefaults.standard.set(currencyRatesAsked, forKey: "currency.frankfurter.asked") } }
    /// Optional current capital-area weather. Off until the user explicitly allows the request.
    var weatherInfoEnabled: Bool { didSet { UserDefaults.standard.set(weatherInfoEnabled, forKey: "weather.enabled") } }
    var weatherInfoAsked: Bool { didSet { UserDefaults.standard.set(weatherInfoAsked, forKey: "weather.asked") } }
    /// Explicit, app-wide country-weather unit. The first launch follows the device measurement
    /// system, then the user's choice remains stable across countries and app restarts.
    var weatherTemperatureUnit: WeatherTemperatureUnit {
        didSet { UserDefaults.standard.set(weatherTemperatureUnit.rawValue, forKey: "weather.temperatureUnit") }
    }
    /// Version of the dedicated country-detail weather prompt shown on this device. This stays
    /// local like the Wikipedia prompt marker and never enters the user's travel-data store.
    var weatherAutoPromptVersion: Int {
        didSet { UserDefaults.standard.set(weatherAutoPromptVersion, forKey: "weather.autoPromptVersion") }
    }
    /// "Screenshot mode": hides every floating Atlas control (lens/mode picker, summary tray, the
    /// record + globe-toggle buttons, the Reset button) so only the heatmap key (when a data heatmap
    /// is on) and the brand header remain, for taking clean marketing/App Store screenshots. Off by
    /// default. Settings → Advanced. The map itself stays interactive so you can frame the shot.
    var atlasScreenshotMode: Bool { didSet { UserDefaults.standard.set(atlasScreenshotMode, forKey: "atlas.screenshotMode") } }

    // MARK: Maplight

    /// Reveal radius follows the user across devices through ConfigurationSyncCoordinator.
    var maplightRadius: MaplightRadius {
        didSet { UserDefaults.standard.set(maplightRadius.rawValue, forKey: "maplight.radius") }
    }
    /// Only this generation is readable. Explicit clear/rebuild replaces it so stale CloudKit
    /// chunks from an older history can never reappear.
    var maplightGenerationID: UUID {
        didSet { UserDefaults.standard.set(maplightGenerationID.uuidString, forKey: "maplight.generation") }
    }
    /// Friends receive totals only, never origins. Off by default.
    var shareMaplightTotalsWithFriends: Bool {
        didSet { UserDefaults.standard.set(shareMaplightTotalsWithFriends, forKey: "maplight.shareFriends") }
    }

    /// "Test imports": while on, any places added by an import are tagged to be auto-removed after 10
    /// minutes (TestImportStore), so a new third-party importer can be tried without polluting the real
    /// profile. Off by default. Settings → Advanced. The key is shared with `ImportCoordinator`, which
    /// reads it directly to confirm before starting an import while test mode is on.
    static let testImportsDefaultsKey = "import.testMode"
    var testImportsEnabled: Bool { didSet { UserDefaults.standard.set(testImportsEnabled, forKey: Self.testImportsDefaultsKey) } }

    // MARK: States & provinces scope
    // Which countries render their marked states/provinces individually (instead of one whole-country
    // fill). Scoped so the world map isn't overwhelmed: a worldwide switch, per-continent toggles,
    // and a per-country list. Defaults to the US + Canada, whose states/provinces people expect.

    /// Render states for every country.
    var statesWorldwide: Bool { didSet { UserDefaults.standard.set(statesWorldwide, forKey: "states.worldwide") } }
    /// Continent codes whose countries render states.
    var statesContinents: Set<String> { didSet { persistStates("states.continents", statesContinents) } }
    /// Individual country ISO2 codes that render states.
    var statesCountries: Set<String> { didSet { persistStates("states.countries", statesCountries) } }

    /// Whether ANY state-level rendering is on (replaces the old single `showStateLevel` toggle).
    var showStateLevel: Bool { statesWorldwide || !statesContinents.isEmpty || !statesCountries.isEmpty }

    /// Whether a given country should render its individual states/provinces under the current scope.
    func statesEnabled(forCountry iso2: String) -> Bool {
        let code = iso2.uppercased()
        if statesWorldwide { return true }
        if statesCountries.contains(code) { return true }
        if let cc = GazetteerService.shared.continentByISO2[code], statesContinents.contains(cc) { return true }
        return false
    }

    /// A signature that changes when the states scope changes (drives Atlas re-render).
    var statesSignature: String {
        "\(statesWorldwide)|\(statesContinents.sorted().joined(separator: ","))|\(statesCountries.sorted().joined(separator: ","))"
    }

    init() {
        visitedColor = Self.stored(.visited) ?? TravelStatus.visited.defaultAccent
        livedColor = Self.stored(.lived) ?? TravelStatus.lived.defaultAccent
        nextColor = Self.stored(.next) ?? TravelStatus.next.defaultAccent
        countMode = CountMode(rawValue: UserDefaults.standard.string(forKey: "count.mode") ?? "") ?? .un
        transcontinentalChoices = Self.loadTrans()
        countryCountOverrides = Self.loadCountryCountOverrides()
        themeMode = ThemeMode(rawValue: UserDefaults.standard.string(forKey: "theme.mode") ?? "") ?? .system
        language = AppLanguage(rawValue: UserDefaults.standard.string(forKey: "app.language") ?? "") ?? AppLanguage.systemDefault
        // New default is Flags. Migrate the old "country names" boolean → Names if it was on.
        let storedLabelMode = UserDefaults.standard.string(forKey: "map.labelMode")
        mapLabelMode = storedLabelMode.flatMap(MapLabelMode.init)
            ?? (UserDefaults.standard.bool(forKey: "map.labels") ? .names : .flags)
        mapFlagPresentation = MapFlagPresentation(
            rawValue: UserDefaults.standard.string(forKey: "map.flagPresentation") ?? "") ?? .emoji
        hideUnmarkedFlags = UserDefaults.standard.bool(forKey: "map.hideUnmarkedFlags")
        hideStatusOnBoundaryFlags = UserDefaults.standard.bool(forKey: "map.hideStatusOnBoundaryFlags")
        timeZoneStandardColors = UserDefaults.standard.bool(forKey: "map.timeZoneStandardColors")
        globeAutoRotate = false
        mapDetailLabels = UserDefaults.standard.object(forKey: "map.detailLabels") as? Bool ?? true
        globeTheme = GlobeTheme(rawValue: UserDefaults.standard.string(forKey: "globe.theme") ?? "") ?? .satellite
        let loadedOverride: GlobeThemeOverride
        if let d = UserDefaults.standard.data(forKey: "globe.custom"),
           let o = try? JSONDecoder().decode(GlobeThemeOverride.self, from: d) {
            loadedOverride = o
        } else {
            loadedOverride = .default
        }
        globeThemeOverride = loadedOverride
        GlobeTextureRenderer.customPalette = loadedOverride.palette
        atmosphereColor = (UserDefaults.standard.string(forKey: "globe.atmosphere").flatMap { Color(hexRGBA: $0) })
            ?? Color(red: 0.35, green: 0.55, blue: 0.95)
        globeGlowIntensity = UserDefaults.standard.object(forKey: "globe.glow") as? Double ?? 0.9
        atlasFillStyle = AtlasFillStyle(rawValue: UserDefaults.standard.string(forKey: "atlas.fillStyle") ?? "") ?? .fill
        atlasGranularity = .countries
        showStateFlags = UserDefaults.standard.bool(forKey: "map.stateFlags")
        countryFlagMaximumDistance = AtlasFlagVisibilityPolicy.clamped(
            UserDefaults.standard.object(forKey: "map.countryFlagMaximumDistance") as? Double
                ?? AtlasFlagVisibilityPolicy.countryDefaultMaximumDistance)
        regionFlagMaximumDistance = AtlasFlagVisibilityPolicy.clamped(
            UserDefaults.standard.object(forKey: "map.regionFlagMaximumDistance") as? Double
                ?? AtlasFlagVisibilityPolicy.regionDefaultMaximumDistance)
        showPhotoPins = UserDefaults.standard.object(forKey: "map.photoPins") as? Bool ?? true
        photoPinZoom = UserDefaults.standard.object(forKey: "map.photoPinZoom") as? Double ?? 3_500_000
        movementEnabled = MovementFeature.isEnabled()
        showMovementRoutes = UserDefaults.standard.bool(forKey: "map.movementRoutes")
        showPhotoRoutes = UserDefaults.standard.bool(forKey: "map.photoRoutes")
        photoRouteLineStyle = PhotoRouteLineStyle(
            rawValue: UserDefaults.standard.string(forKey: "map.photoRoutes.line") ?? "")
            ?? PhotoRouteStyle.default.lineStyle
        photoRouteArrowStyle = PhotoRouteArrowStyle(
            rawValue: UserDefaults.standard.string(forKey: "map.photoRoutes.arrow") ?? "")
            ?? PhotoRouteStyle.default.arrowStyle
        photoRouteLabelStyle = PhotoRouteLabelStyle(
            rawValue: UserDefaults.standard.string(forKey: "map.photoRoutes.label") ?? "")
            ?? PhotoRouteStyle.default.labelStyle
        photoRouteMaximumGap = PhotoRouteMaximumGap(
            rawValue: UserDefaults.standard.string(forKey: "map.photoRoutes.gap") ?? "")
            ?? PhotoRouteStyle.default.maximumGap
        photoRouteMaximumDistanceMeters = PhotoRouteDistancePolicy.load(
            from: UserDefaults.standard,
            measurementSystem: PhotoRouteDistanceUnitSystem.preferred())
        photoRouteGroupingMode = PhotoRouteGroupingMode(
            rawValue: UserDefaults.standard.string(forKey: "map.photoRoutes.grouping") ?? "")
            ?? .timeGaps
        photoRouteColor = UserDefaults.standard.string(forKey: "map.photoRoutes.color")
            .flatMap { Color(hexRGBA: $0) }
            ?? Color(hexRGBA: PhotoRouteStyle.default.colorHex) ?? .blue
        photoRouteDirectionShading = UserDefaults.standard.object(
            forKey: "map.photoRoutes.shading") as? Bool
            ?? PhotoRouteStyle.default.directionShading
        photoRouteLineWidth = UserDefaults.standard.object(forKey: "map.photoRoutes.width") as? Double
            ?? PhotoRouteStyle.default.lineWidth
        wikiInfoEnabled = UserDefaults.standard.bool(forKey: "wiki.enabled")
        wikiInfoAsked = UserDefaults.standard.bool(forKey: "wiki.asked")
        oecInfoEnabled = UserDefaults.standard.bool(forKey: "oec.enabled")
        currencyRatesEnabled = UserDefaults.standard.bool(forKey: "currency.frankfurter.enabled")
        currencyRatesAsked = UserDefaults.standard.bool(forKey: "currency.frankfurter.asked")
        oecInfoAsked = UserDefaults.standard.bool(forKey: "oec.asked")
        weatherInfoEnabled = UserDefaults.standard.bool(forKey: "weather.enabled")
        weatherInfoAsked = UserDefaults.standard.bool(forKey: "weather.asked")
        weatherTemperatureUnit = WeatherTemperatureUnit(
            rawValue: UserDefaults.standard.string(forKey: "weather.temperatureUnit") ?? ""
        ) ?? (Locale.current.measurementSystem == .us ? .fahrenheit : .celsius)
        weatherAutoPromptVersion = UserDefaults.standard.integer(forKey: "weather.autoPromptVersion")
        atlasScreenshotMode = UserDefaults.standard.bool(forKey: "atlas.screenshotMode")
        maplightRadius = MaplightRadius(
            rawValue: UserDefaults.standard.integer(forKey: "maplight.radius")) ?? .ten
        maplightGenerationID = UserDefaults.standard.string(forKey: "maplight.generation")
            .flatMap(UUID.init(uuidString:)) ?? MaplightDefaults.initialGeneration
        shareMaplightTotalsWithFriends = UserDefaults.standard.bool(forKey: "maplight.shareFriends")
        testImportsEnabled = UserDefaults.standard.bool(forKey: Self.testImportsDefaultsKey)
        tourSeen = UserDefaults.standard.bool(forKey: "tour.seen")
        // States scope. Once the new scope keys exist, they're the source of truth. Otherwise
        // migrate the old single boolean (ON → worldwide; explicit OFF → none) or, for a brand-new
        // install (no key at all), default to the US + Canada whose states people expect.
        let d = UserDefaults.standard
        if d.object(forKey: "states.worldwide") != nil || d.data(forKey: "states.countries") != nil {
            statesWorldwide = d.bool(forKey: "states.worldwide")
            statesContinents = Set(Self.loadStates("states.continents"))
            statesCountries = Set(Self.loadStates("states.countries"))
        } else if let legacy = d.object(forKey: "map.stateLevel") as? Bool {
            statesWorldwide = legacy
            statesContinents = []
            statesCountries = []
        } else {
            statesWorldwide = false
            statesContinents = []
            statesCountries = ["US", "CA"]
        }
    }

    private func persistStates(_ key: String, _ set: Set<String>) {
        if let data = try? JSONEncoder().encode(Array(set)) { UserDefaults.standard.set(data, forKey: key) }
    }
    private static func loadStates(_ key: String) -> [String] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let arr = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return arr
    }

    /// Reset the states scope to the factory default (US + Canada). Used by the factory reset.
    func resetStatesScope() {
        statesWorldwide = false
        statesContinents = []
        statesCountries = ["US", "CA"]
    }

    /// The accent for a given lens, honoring any customization.
    func accent(for status: TravelStatus) -> Color {
        switch status {
        case .visited: visitedColor
        case .lived: livedColor
        case .next: nextColor
        }
    }

    /// Convenience accent derived from the active lens.
    var accent: Color { accent(for: currentStatus) }

    /// A short signature that changes when any lens color changes (drives globe rebuilds).
    var colorSignature: String { "\(visitedColor.hexRGBA)\(livedColor.hexRGBA)\(nextColor.hexRGBA)" }

    /// Observed by RootView so user-facing display and counting choices are mirrored to the small
    /// CloudKit configuration store. Transient navigation and developer-only state stay local.
    var syncedSettingsSignature: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #if !os(tvOS) && !APPCLIP
        let cards = (try? encoder.encode(cardOverrides).base64EncodedString()) ?? ""
        #else
        let cards = ""
        #endif
        let globe = (try? encoder.encode(globeThemeOverride).base64EncodedString()) ?? ""
        return [visitedColor.hexRGBA, livedColor.hexRGBA, nextColor.hexRGBA, countMode.rawValue,
                transcontinentalChoices.sorted { $0.key < $1.key }
                    .map { "\($0.key)=\($0.value)" }.joined(separator: ","),
                countryCountOverrides.sorted { $0.key < $1.key }
                    .map { "\($0.key)=\($0.value)" }.joined(separator: ","),
                themeMode.rawValue, mapLabelMode.rawValue, mapFlagPresentation.rawValue,
                String(hideUnmarkedFlags),
                String(hideStatusOnBoundaryFlags), String(timeZoneStandardColors),
                String(mapDetailLabels),
                String(showAtlasLensSelector), String(globeAutoRotate), globeTheme.rawValue, globe, atmosphereColor.hexRGBA,
                String(globeGlowIntensity), atlasFillStyle.rawValue, String(showStateFlags),
                String(countryFlagMaximumDistance), String(regionFlagMaximumDistance),
                String(showPhotoPins), String(photoPinZoom), String(wikiInfoEnabled), String(oecInfoEnabled),
                String(weatherInfoEnabled), weatherTemperatureUnit.rawValue,
                String(maplightRadius.rawValue), maplightGenerationID.uuidString,
                String(shareMaplightTotalsWithFriends),
                String(statesWorldwide), statesContinents.sorted().joined(separator: ","),
                statesCountries.sorted().joined(separator: ","), cards].joined(separator: "|")
    }

    func resetColors() {
        for s in TravelStatus.allCases { UserDefaults.standard.removeObject(forKey: Self.key(s)) }
        visitedColor = TravelStatus.visited.defaultAccent
        livedColor = TravelStatus.lived.defaultAccent
        nextColor = TravelStatus.next.defaultAccent
    }

    var usesDefaultColors: Bool {
        visitedColor.hexRGBA == TravelStatus.visited.defaultAccent.hexRGBA &&
        livedColor.hexRGBA == TravelStatus.lived.defaultAccent.hexRGBA &&
        nextColor.hexRGBA == TravelStatus.next.defaultAccent.hexRGBA
    }

    // MARK: Counting wrappers (apply the Country count settings)

    /// Effective transcontinental choices, filling in defaults for any unset country.
    private var effectiveChoices: [String: String] {
        var m: [String: String] = [:]
        for t in WorldCount.transcontinentals { m[t.iso2] = transChoice(t.iso2) }
        return m
    }

    func transChoice(_ iso: String) -> String {
        transcontinentalChoices[iso] ?? (WorldCount.transcontinental(iso)?.defaultChoice ?? WorldCount.both)
    }

    func setTransChoice(_ iso: String, _ choice: String) { transcontinentalChoices[iso] = choice }

    var worldDenominator: Int {
        WorldCount.denominator(mode: countMode, overrides: countryCountOverrides)
    }

    func countedCount(_ visited: Set<String>) -> Int {
        WorldCount.countedCountries(
            visited, mode: countMode, overrides: countryCountOverrides).count
    }

    func worldPercent(_ visited: Set<String>) -> Int {
        let d = worldDenominator
        guard d > 0 else { return 0 }
        return Int((Double(countedCount(visited)) / Double(d) * 100).rounded())
    }

    func continentSet(_ visited: Set<String>) -> Set<String> {
        WorldCount.continents(
            for: visited, mode: countMode, overrides: countryCountOverrides,
            base: GazetteerService.shared.continentByISO2, choices: effectiveChoices)
    }

    func continentCount(_ visited: Set<String>) -> Int { continentSet(visited).count }

    func continentBreakdown(_ visited: Set<String>) -> [WorldCount.ContinentStat] {
        WorldCount.breakdown(
            visited: visited, mode: countMode, overrides: countryCountOverrides,
            base: GazetteerService.shared.continentByISO2,
            names: GazetteerService.shared.continentNames, choices: effectiveChoices)
    }

    /// Signature that changes when counting settings change (drives view refreshes).
    var countSignature: String {
        countMode.rawValue
            + effectiveChoices.sorted { $0.key < $1.key }.map { "\($0)\($1)" }.joined()
            + countryCountOverrides.sorted { $0.key < $1.key }
                .map { "\($0.key)\($0.value)" }.joined()
    }

    func countryCounts(_ id: String) -> Bool {
        WorldCount.counts(
            id, mode: countMode, overrides: countryCountOverrides)
    }

    func setCountryCount(_ id: String, included: Bool) {
        countryCountOverrides[id] = included
    }

    func setTerritoriesCounted(_ included: Bool) {
        countryCountOverrides = WorldCount.territoryOverrides(included: included, preserving: countryCountOverrides)
        Log.atlas.info("Territory count preferences updated: included=\(included, privacy: .public)")
    }

    private func persistTrans() {
        if let data = try? JSONEncoder().encode(transcontinentalChoices) {
            UserDefaults.standard.set(data, forKey: "count.trans")
        }
    }

    private static func loadTrans() -> [String: String] {
        guard let data = UserDefaults.standard.data(forKey: "count.trans"),
              let m = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return m
    }

    private func persistCountryCountOverrides() {
        if let data = try? JSONEncoder().encode(countryCountOverrides) {
            UserDefaults.standard.set(data, forKey: "count.entities")
        }
    }

    private static func loadCountryCountOverrides() -> [String: Bool] {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: "count.entities"),
           let values = try? JSONDecoder().decode([String: Bool].self, from: data) {
            return values.filter { WorldCount.optionalEntityByID[$0.key] != nil }
        }
        let values: [String: Bool]
        if defaults.bool(forKey: "hasOnboarded") {
            let legacy = CountMode(
                rawValue: defaults.string(forKey: "count.mode") ?? "") ?? .un
            values = WorldCount.legacyOverrides(mode: legacy)
        } else {
            values = WorldCount.defaultOverrides
        }
        if let data = try? JSONEncoder().encode(values) {
            defaults.set(data, forKey: "count.entities")
        }
        return values
    }

    // MARK: Persistence

    private func persist(_ color: Color, _ status: TravelStatus) {
        UserDefaults.standard.set(color.hexRGBA, forKey: Self.key(status))
    }

    private static func key(_ s: TravelStatus) -> String { "accent.\(s.rawValue)" }

    private static func stored(_ s: TravelStatus) -> Color? {
        guard let hex = UserDefaults.standard.string(forKey: key(s)) else { return nil }
        return Color(hexRGBA: hex)
    }
}
