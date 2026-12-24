//
//  AtlasView.swift
//  Mapsake
//
//  The home surface. A manipulable 3D globe with glowing marked countries is the
//  centerpiece; a flat, screen-fitting world map is one tap away. The
//  lens switcher (visited / lived / next / combined) and a summary tray float over it.
//

import SwiftUI
import SwiftData
import OSLog
import CoreLocation
import Photos
import PhotosUI

struct AtlasCountrySelection: Equatable, Sendable {
    let iso: String
    let status: TravelStatus
    let isMarked: Bool

    static func resolve(
        iso: String,
        preferredStatus: TravelStatus,
        markedCountries: [TravelStatus: Set<String>]
    ) -> AtlasCountrySelection {
        let code = normalizedISO2(iso)
        if markedCountries[preferredStatus]?.contains(code) == true {
            return AtlasCountrySelection(iso: code, status: preferredStatus, isMarked: true)
        }
        if let status = TravelStatus.allCases.first(where: {
            markedCountries[$0]?.contains(code) == true
        }) {
            return AtlasCountrySelection(iso: code, status: status, isMarked: true)
        }
        return AtlasCountrySelection(iso: code, status: preferredStatus, isMarked: false)
    }
}

enum AtlasPhotoProjectionActivityPolicy {
    static func shouldProject(
        isSelected: Bool, showPins: Bool, showRoutes: Bool, showBubbles: Bool = false
    ) -> Bool {
        isSelected && (showPins || showRoutes || showBubbles)
    }

    /// A scene background/foreground transition must not throw away and immediately rebuild tens
    /// of thousands of immutable photo points. Release them only when Atlas is no longer selected;
    /// that still prevents Settings changes from materializing the retained off-screen map.
    static func shouldReleaseWhenInactive(isSelected: Bool) -> Bool {
        !isSelected
    }
}

struct AtlasPhotoProjectionRequirements: Equatable, Sendable {
    let showPins: Bool
    let showRoutes: Bool
    let showBubbles: Bool

    var includesSpots: Bool { showPins || showRoutes }
    var includesBubblePoints: Bool { showBubbles }
    var includesRoutePoints: Bool { showRoutes }
}

/// The JSON metadata dictionary is the durable source for photo projections, but retaining that
/// decoded dictionary plus a second filtered snapshot after Atlas has produced its compact points
/// more than doubles the working set for large libraries. Release only those reproducible memos
/// once a large projection completes; the on-disk cache and every user record remain untouched.
nonisolated enum AtlasPhotoSourceMemoryPolicy {
    static let releaseThreshold = AtlasPhotoLibraryResourcePolicy.reducedSourceCount

    static func shouldReleaseDecodedSource(assetCount: Int) -> Bool {
        assetCount >= releaseThreshold
    }
}

/// A photo-backed country/region absent from the travel map because it has a saved
/// "Never include" preference. Photo dots remain useful visual
/// evidence, so Atlas explains the mismatch and offers an explicit, reversible include action
/// instead of silently overriding that durable preference.
struct AtlasPhotoExclusionIssue: Identifiable, Equatable, Sendable {
    let key: String
    let name: String
    let kind: PlaceKind
    let photoCount: Int
    let firstDate: Date?
    let lastDate: Date?
    let presenceDays: Set<Date>
    let countryISO2: String?
    let regionCode: String?
    let continentCode: String?
    let latitude: Double?
    let longitude: Double?
    var photoIDs: Set<String> = []

    var id: String { key }

    /// A region exclusion hides one exact derived row. Restore only that row from the evidence
    /// already gathered for this notice. Its country may include photos from many other regions,
    /// so changing the parent from this partial evidence could lower a valid country photo count.
    /// Broader country/continent exclusions continue through the full authoritative rebuild.
    var targetedRestorationLocales: [ResolvedLocale]? {
        guard kind == .region, let regionCode, let countryISO2 else { return nil }
        let gazetteer = GazetteerService.shared
        guard let region = gazetteer.region(code: regionCode) else { return nil }
        let country = gazetteer.country(iso2: countryISO2)
        guard photoCount >= RecordSettings.minCount(.region) else { return [] }
        let exclusions = Set(RecordSettings.blacklist.keys.filter { $0 != key }
            .map { $0.uppercased() })
        let continent = country?.continentCode ?? continentCode
        guard !exclusions.contains("REGION:\(regionCode.uppercased())"),
              !exclusions.contains("COUNTRY:\(countryISO2.uppercased())"),
              continent.map({ !exclusions.contains("CONTINENT:\($0.uppercased())") }) ?? true
        else { return [] }
        return [ResolvedLocale(
            kind: .region, gazetteerID: regionCode, name: region.name,
            countryISO2: countryISO2, regionCode: regionCode,
            continentCode: region.continentCode ?? country?.continentCode ?? continentCode,
            lat: region.latitude ?? latitude, lon: region.longitude ?? longitude,
            firstDate: firstDate, lastDate: lastDate,
            photoCount: photoCount, days: presenceDays)]
    }
}

nonisolated enum AtlasPhotoExclusionCoverage {
    /// Resolve only geographic parent exclusions. City exclusions do not suppress a region fill,
    /// while country/continent/region exclusions can make valid photo dots appear over an unfilled
    /// map. The same ~2 km memo cells as photo derivation bound polygon work for large libraries.
    static func issues(
        photos: [(id: String, meta: PhotoMeta)], blacklist: [String: String]
    ) -> [AtlasPhotoExclusionIssue] {
        struct Entry {
            let key: String
            let name: String
            let kind: PlaceKind
            let rawID: String
        }
        let entries: [Entry] = blacklist.compactMap { key, name in
            guard let colon = key.firstIndex(of: ":"),
                  let kind = PlaceKind(rawValue: String(key[..<colon])),
                  kind == .country || kind == .region || kind == .continent else { return nil }
            return Entry(
                key: key, name: name, kind: kind,
                rawID: String(key[key.index(after: colon)...]))
        }
        guard !entries.isEmpty, !photos.isEmpty else { return [] }

        func keysByNormalizedID(_ kind: PlaceKind, normalize: (String) -> String)
            -> [String: [String]] {
            entries.filter { $0.kind == kind }.reduce(into: [:]) { result, entry in
                result[normalize(entry.rawID), default: []].append(entry.key)
            }
        }
        // Tolerate legacy/cross-device keys that differ only in case. A diagnostic path must never
        // crash because user preferences contain two spellings of the same identifier.
        let regionKeys = keysByNormalizedID(.region) { $0.uppercased() }
        let countryKeys = keysByNormalizedID(.country, normalize: normalizedISO2(_:))
        let continentKeys = keysByNormalizedID(.continent) { $0.uppercased() }
        let entryByKey = Dictionary(uniqueKeysWithValues: entries.map { ($0.key, $0) })
        let gazetteer = GazetteerService.shared
        let cellDegrees = ImportEngine.geoCellDeg
        let warmCells = GeoCellCache.load()
        var cells: [ImportEngine.GeoCell: CountryAttribution] = [:]
        cells.reserveCapacity(min(photos.count, 16_384))
        struct Evidence {
            var count = 0
            var firstDate: Date?
            var lastDate: Date?
            var days: Set<Date> = []
            var ids: Set<String> = []

            mutating func record(id: String, date: Date?, day: Date?) {
                guard ids.insert(id).inserted else { return }
                count += 1
                if let date {
                    firstDate = min(firstDate ?? date, date)
                    lastDate = max(lastDate ?? date, date)
                }
                if let day { days.insert(day) }
            }
        }
        let calendar = Calendar.current
        struct CachedLocalDay {
            let start: Date
            let end: Date
        }
        var localDaysByUTCDay: [Int: [CachedLocalDay]] = [:]
        func localDayStart(for date: Date) -> Date {
            let utcDay = Int(floor(date.timeIntervalSinceReferenceDate / 86_400))
            if let cached = localDaysByUTCDay[utcDay].flatMap({ days in
                days.first { date >= $0.start && date < $0.end }
            }) {
                return cached.start
            }
            let start = calendar.startOfDay(for: date)
            let end = calendar.date(byAdding: .day, value: 1, to: start)
                ?? start.addingTimeInterval(86_400)
            localDaysByUTCDay[utcDay, default: []].append(
                CachedLocalDay(start: start, end: end))
            return start
        }
        var evidenceByKey: [String: Evidence] = [:]
        func record(_ keys: [String], id: String, date: Date?) {
            guard !keys.isEmpty else { return }
            let day = date.map(localDayStart(for:))
            for key in keys {
                // Mutate the dictionary value in place. Copying a value containing Set<Date> for
                // every matched photo performed a copy-on-write allocation 44,000 times.
                evidenceByKey[key, default: Evidence()].record(id: id, date: date, day: day)
            }
        }

        for item in photos {
            if Task.isCancelled { break }
            let photo = item.meta
            guard (-90...90).contains(photo.lat), (-180...180).contains(photo.lon),
                  abs(photo.lat) > 0.0001 || abs(photo.lon) > 0.0001 else { continue }
            let cell = ImportEngine.GeoCell(
                x: Int((photo.lon / cellDegrees).rounded(.down)),
                y: Int((photo.lat / cellDegrees).rounded(.down)))
            let attribution: CountryAttribution
            if let precise = CountryAttributionResolver.microstateOverride(
                lat: photo.lat, lon: photo.lon) {
                // Match the importer's exact enclave handling before consulting a shared 2 km cell.
                attribution = precise
            } else if let cached = cells[cell] {
                attribution = cached
            } else if let warm = warmCells[cell] {
                attribution = CountryAttribution(iso2: warm.iso, regionCode: warm.region)
                cells[cell] = attribution
            } else {
                attribution = CountryAttributionResolver.resolve(lat: photo.lat, lon: photo.lon)
                    ?? CountryAttribution(iso2: "", regionCode: nil)
                cells[cell] = attribution
            }
            if !regionKeys.isEmpty, let region = attribution.regionCode?.uppercased() {
                record(regionKeys[region] ?? [], id: item.id, date: photo.date)
            }
            if !countryKeys.isEmpty || !continentKeys.isEmpty {
                let country = normalizedISO2(attribution.iso2)
                if !countryKeys.isEmpty {
                    record(countryKeys[country] ?? [], id: item.id, date: photo.date)
                }
                if !continentKeys.isEmpty,
                   let continent = gazetteer.continentByISO2[country]?.uppercased() {
                    record(continentKeys[continent] ?? [], id: item.id, date: photo.date)
                }
            }
        }

        return evidenceByKey.compactMap { key, evidence in
            guard evidence.count > 0, let entry = entryByKey[key],
                  evidence.count >= RecordSettings.minCount(entry.kind) else { return nil }
            let rawID: String
            let countryISO2: String?
            let regionCode: String?
            switch entry.kind {
            case .region:
                rawID = entry.rawID.uppercased()
                regionCode = rawID
                countryISO2 = gazetteer.region(code: rawID)?.countryISO2
                    ?? rawID.split(separator: ".").first.map(String.init)
            case .country:
                rawID = normalizedISO2(entry.rawID)
                countryISO2 = rawID
                regionCode = nil
            case .continent:
                rawID = entry.rawID.uppercased()
                countryISO2 = nil
                regionCode = nil
            default:
                return nil
            }
            let region = regionCode.flatMap { gazetteer.region(code: $0) }
            let country = countryISO2.flatMap { gazetteer.country(iso2: $0) }
            return AtlasPhotoExclusionIssue(
                key: key, name: entry.name, kind: entry.kind,
                photoCount: evidence.count,
                firstDate: evidence.firstDate, lastDate: evidence.lastDate,
                presenceDays: evidence.days,
                countryISO2: countryISO2, regionCode: regionCode,
                continentCode: country?.continentCode
                    ?? countryISO2.flatMap { gazetteer.continentByISO2[$0] },
                latitude: region?.latitude ?? country?.latitude,
                longitude: region?.longitude ?? country?.longitude,
                photoIDs: evidence.ids)
        }.sorted {
            if $0.photoCount != $1.photoCount { return $0.photoCount > $1.photoCount }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }
}

enum AtlasMapSurfaceLifecyclePolicy {
    /// Keep the one mounted renderer across ordinary tab and scene transitions. Replacing a
    /// realistic MKMapView immediately after backgrounding can leave the retired Metal graph alive
    /// while the new one loads, briefly doubling or tripling resident memory. Activity is paused by
    /// the coordinator; SwiftUI still dismantles the surface when its owning hierarchy goes away.
    static func shouldPresent(isSelected: Bool, isActive: Bool) -> Bool {
        isSelected && isActive
    }

    /// Ordinary tab changes retain the renderer for fast navigation. Once the process has already
    /// crossed the reduced-memory threshold, an Atlas that remains offscreen is safe to release:
    /// it is not replaced until the user returns, so outgoing and incoming graphs cannot overlap.
    /// Backgrounding still pauses the mounted surface instead of rebuilding it on activation.
    static func shouldDismantle(
        isSceneActive: Bool, isSelected: Bool, resourceMode: AtlasResourceMode
    ) -> Bool {
        isSceneActive && !isSelected && resourceMode != .normal
    }

    static func shouldDismantle(isSceneActive: Bool) -> Bool {
        shouldDismantle(
            isSceneActive: isSceneActive, isSelected: true, resourceMode: .normal)
    }

    /// Memory-safe presentation is process-scoped. Retrying the full renderer after every tab
    /// change immediately crossed the same limit again and briefly retained both render graphs.
    static func shouldClearMemorySafeMode(isProcessTerminating: Bool) -> Bool {
        isProcessTerminating
    }

    static func shouldCompleteDelayedRebuild(
        isSelected: Bool,
        isActive: Bool,
        mapSurfacePresented: Bool,
        currentGeneration: Int,
        retiringGeneration: Int
    ) -> Bool {
        shouldPresent(isSelected: isSelected, isActive: isActive)
            && !mapSurfacePresented
            && currentGeneration == retiringGeneration
    }
}

enum AtlasMemorySafeSurfacePolicy {
    /// Resource promotion changes optional detail on the existing MKMapView. Replacing the visible
    /// renderer at the pressure boundary briefly owns both graphs and caused build 88 to create five
    /// initial Atlas renders in one short session.
    static func shouldRebuild(
        forceMemorySafeConfiguration: Bool,
        usesMemorySafeConfiguration: Bool
    ) -> Bool {
        _ = forceMemorySafeConfiguration
        _ = usesMemorySafeConfiguration
        return false
    }
}

/// A view-owned task is cancelled/restarted when any lifecycle input changes. A delayed callback
/// capturing AtlasView by value can otherwise retain an old inactive flag and leave the map blank.
struct AtlasMapSurfaceMountRequest: Equatable {
    let isSelected: Bool
    let isActive: Bool
    let isPresented: Bool
    let generation: Int

    var shouldMount: Bool {
        isSelected && isActive && !isPresented
    }
}

/// MapKit can retain the retired Metal/tile graph after an in-place base-configuration change.
/// For a large photo library, briefly owning that graph alongside the new projection costs more
/// than a controlled remount. The old surface is removed first; only a later run-loop turn may
/// create its replacement, so this policy never trades one memory spike for overlapping maps.
enum AtlasMapSurfaceReplacementPolicy {
    static let remountDelaySeconds: TimeInterval = 0.2

    static func shouldReplaceForResourcePromotion(
        current: AtlasResourceMode, requested: AtlasResourceMode,
        isPresented: Bool
    ) -> Bool {
        // Retirement is safe even while the scene is transiently inactive. Deferring it lost the
        // promotion: the recorded tier advanced, but the heavier mounted configuration survived
        // and could never trigger that same promotion again. Recreation remains selected/active-
        // gated by shouldCompleteDelayedRebuild and the view-owned mapSurfaceMountRequest task.
        requested > current && isPresented
    }

    static func shouldReplaceForProjectionChange(
        resourceMode: AtlasResourceMode, hasPhotoProjection: Bool,
        isPresented: Bool, isSelected: Bool, isActive: Bool
    ) -> Bool {
        resourceMode != .normal && hasPhotoProjection
            && isPresented && isSelected && isActive
    }
}

struct AtlasView: View {
    var liveMapEnabled = true
    /// Selection comes from RootView. Observe scene activity here: a lazy Tab closure can retain
    /// its initial inactive environment value and never notify a child that received it as a Bool.
    var isSelected = true
    @Environment(\.scenePhase) private var scenePhase
    private var isActive: Bool { isSelected && isSceneActive }
    private var isSceneActive: Bool { scenePhase == .active }
    var insightSource: PassportInsightSource = .both

    init(
        liveMapEnabled: Bool = true,
        isSelected: Bool = true,
        insightSource: PassportInsightSource = .both
    ) {
        self.liveMapEnabled = liveMapEnabled
        self.isSelected = isSelected
        self.insightSource = insightSource
        // The selected Atlas can be constructed while SwiftUI still reports the cold-launch scene
        // as inactive. Mount that first surface immediately. Later scene transitions pause the
        // same surface so MapKit never overlaps retiring and replacement terrain graphs.
        _mapSurfacePresented = State(initialValue: isSelected)
        let initialResourceMode = AtlasPhotoLibraryResourcePolicy.recommendedMode(
            sourceCount: PhotoMetadataStore.fastEstimatedAssetCount,
            current: AtlasProcessResourceState.shared.mode)
        _mapResourceMode = State(initialValue: initialResourceMode)
    }

    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var accessibilityContrast
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.locale) private var locale
    @Query private var friends: [Friend]
    @Query private var maplightChunks: [MaplightChunk]
    @AppStorage(PhotoAccessSnapshotStore.revisionKey) private var photoAccessRevision = 0
    @AppStorage("atlas.timeZone.showAllPlaces") private var timeZoneShowAllPlaces = false
    @AppStorage("atlas.parks.showAll") private var parksShowAll = false
    @AppStorage("settings.accessibility.routeMotion") private var photoRouteMotion = true
    @AppStorage("settings.accessibility.mapAnimation") private var mapMotion = true
    @AppStorage("atlas.liveLocationEnabled") private var liveLocationEnabled = false

    /// Atlas-only view mode. `combined` overlays all three lenses with precedence
    /// lived > visited > next. The others mirror the global lens.
    enum Lens: String, CaseIterable, Identifiable {
        case visited, lived, next, combined
        var id: String { rawValue }
        var title: String { rawValue }
        /// Localized label for the lens picker (the brand TITLE stays English via Text(verbatim:)).
        var localizedTitle: LocalizedStringKey {
            switch self {
            case .visited: "visited"
            case .lived: "lived"
            case .next: "next"
            case .combined: "combined"
            }
        }
        var travelStatus: TravelStatus? {
            switch self {
            case .visited: .visited
            case .lived: .lived
            case .next: .next
            case .combined: nil
            }
        }
        var icon: String {
            switch self {
            case .visited: TravelStatus.visited.systemImage
            case .lived: TravelStatus.lived.systemImage
            case .next: TravelStatus.next.systemImage
            case .combined: "circle.hexagongrid.fill"
            }
        }
        init(_ status: TravelStatus) {
            switch status {
            case .visited: self = .visited
            case .lived: self = .lived
            case .next: self = .next
            }
        }
    }

    /// The SECOND page of the swipeable control: data-coloring modes that shade marked countries by a
    /// metric (a heatmap) instead of a lens. Atlas-only; they don't change the global lens/accent. The
    /// metric + coloring is the shared `DataMapMetric` (also used by the Passport data-map card).
    typealias MapMode = DataMapMetric

    @State private var lens: Lens = .combined
    @State private var showMapFilters = false
    @State private var importedRoutes = ImportedRouteStore.shared
    @State private var showSavedViews = false
    /// Set on the closed Duo, where Reset, Saved views and Filters move to the trailing rail.
    @State private var trailingRailCenter: CGPoint?
    private var usesTrailingRail: Bool { trailingRailCenter != nil }
    @State private var restoredCameraToken = 0
    @State private var restoredRadiusID: UUID?
    @State private var cameraSnapshot = AtlasCameraSnapshot()
    @State private var clusterChoice: AtlasClusterChoice?
    @State private var controlPage = 1            // 0 = Maplight, 1 = lenses, 2 = data modes
    @State private var mapMode: MapMode = .photos
    @State private var dataMapCache = DataMapPresentationCache()
    @State private var baseMapStyle: AtlasBaseMapStyle = .globe
    @State private var mapSurfacePresented: Bool
    @SceneStorage("atlas.savedCamera") private var savedCameraData: Data?
    private var savedCamera: AtlasCameraState? {
        guard let data = savedCameraData, let camera = try? JSONDecoder().decode(AtlasCameraState.self, from: data), camera.isValid else { return nil }
        return camera
    }
    @State private var suspendedCamera: AtlasCameraState?
    @State private var mapSurfaceGeneration = 0
    @State private var mapResourceMode: AtlasResourceMode
    @State private var politicalBoundaries = false
    @State private var summaryExpanded = true
    @SceneStorage("atlas.mapManipulated") private var mapManipulated = false     // user panned/zoomed the map -> show Reset
    @State private var mapResetToken = 0          // bumped by Reset to re-frame + resume idle motion
    // CLLocationManager initialization is intentionally lazy. Live location defaults off, so a
    // normal launch must not pay for location services or wake related system work.
    @State private var liveLocationAccess: AtlasLiveLocationAccess?
    @State private var showLiveLocationSettings = false
    @AppStorage("movement.discovered") private var movementDiscovered = false
    @State private var showMovement = false
    @State private var showRecord = false   // Record moved off the tab bar into a sheet here
    @State private var showDrawPlaces = false
    @State private var placesTarget: PlacesTarget?   // a tapped summary stat opens the places browser
    @State private var atlasTap: AtlasTap?           // a tapped region/country on the map opens its story
    @State private var pickingAtlasPlace = false     // map taps resolve an unmarked city for manual entry
    @State private var resolvingAtlasPlace = false
    @State private var atlasPlace: GazetteerPlace?
    @State private var atlasPlaceChoices: AtlasPlaceChoices?
    @State private var showAtlasSearch = false
    @State private var showAtlasNavigationSearch = false
    @State private var pendingAtlasSearchSelection: AtlasSearchSelection?
    @State private var atlasPlaceLookupToken: UUID?
    @State private var atlasPlaceLookupFailed = false
    @State private var photoSpots: [PhotoSpot] = []   // photo spots for the "Photo pins" setting
    @State private var photoBubblePoints: [PhotoBubblePoint] = []
    @State private var movementRepository = MovementRepository.shared
    @State private var movementPaths: [MovementAtlasPath] = []
    @State private var movementProjectionRevision = 0
    @State private var loadedMovementRevision: Int?
    private var movementLayerVisible: Bool {
        isActive && !isMaplight && !isSpecialMapMode && !hidesPlacesForRadius
    }
    @State private var movementProjectionError: String?
    @State private var photoRoutes: [PhotoRouteSegment] = []
    @State private var preparedPhotoRoutes: [PreparedPhotoRouteSegment] = []
    @State private var photoJourneyWindowCache = AtlasPhotoJourneyWindowCache()
    @State private var photoSavedTripsRevision: UInt = 0
    @State private var photoProjectionGate = AtlasPhotoProjectionRequestGate()
    @State private var photoProjectionTask: Task<Void, Never>?
    @State private var showPhotoExclusionNotice = false
    @State private var photoExclusionLibraryIDs: Set<String> = []
    @State private var acknowledgingPhotoExclusions = false
    @State private var photoExclusionError: String?
    @State private var photoProjectionRevision = 0
    @State private var excludedPhotoPlaces: [AtlasPhotoExclusionIssue] = []
    @State private var showExcludedPhotoPlaces = false
    @State private var photoBubbleMode = false
    @State private var photoCluster: PhotoPinCluster?    // asset ids of a tapped photo pin -> popup
    @State private var savedTripStore = SavedTripStore.shared
    @State private var maplightOrigins: [MaplightOrigin] = []
    @State private var maplightSnapshot = MaplightCoverageSnapshot.empty
    @State private var showMaplightHistory = false
    @State private var showMaplightSettings = false
    @State private var maplightDetail: MaplightOrigin?
    @State private var timeZoneMode = false
    @State private var preTimeZoneBaseMapStyle: AtlasBaseMapStyle?
    @State private var timeZoneQuery = ""
    @State private var timeZoneDate = Date()
    @State private var timeZoneSelectedCityID: String?
    @State private var timeZoneDismissSearchToken = 0
    @State private var timeZoneSelectedOffset: Int?
    @State private var timeZoneUserEntries: [WorldClockEntry] = []
    @State private var timeZoneAllEntries: [WorldClockEntry] = []
    @State private var timeZoneGeometryReady = false
    @State private var timeZoneLoading = false
    @State private var showTimeZoneBrowser = false
    @State private var parksMode = false
    @State private var parkPinIDs: [UUID: FeaturedDestination] = [:]
    @State private var selectedPark: FeaturedDestination?
    @State private var showParksBrowser = false
    @State private var showRadiusPlaces = true
    @State private var searchFocusCoordinate: CLLocationCoordinate2D?
    @State private var searchFocusDistance: CLLocationDistance = 2_500_000
    @State private var searchFocusToken = 0

    private var isCombined: Bool { lens == .combined }
    private var isMaplight: Bool { !timeZoneMode && !parksMode && controlPage == 0 }
    private var isTimeZoneMode: Bool { timeZoneMode }
    private var isParksMode: Bool { parksMode }
    private var isSpecialMapMode: Bool { isTimeZoneMode || isParksMode }
    private var activeRadius: AtlasRadiusRequest? { appState.pendingAtlasRadius }
    private var hidesPlacesForRadius: Bool { activeRadius != nil && !showRadiusPlaces }
    private var photoRoutesActive: Bool {
        let surface: PhotoRouteSurface = isMaplight ? .maplight
            : (isSpecialMapMode ? .specialMode
               : (baseMapStyle == .standard ? .standardMap : .globe))
        return PhotoRouteVisibility.isEnabled(appState.showPhotoRoutes, on: surface)
    }
    private var current: TravelStatus? { lens.travelStatus }
    private var filled: Set<String> { current.map { marks.countryCodes(status: $0) } ?? [] }

    /// The home pin's coordinate, if the user has set a home location.
    private var homeCoordinate: CLLocationCoordinate2D? {
        guard let lat = marks.profile?.homeLatitude, let lon = marks.profile?.homeLongitude else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    /// The user's profile picture (if set) for the globe home pin's head.
    private var homeAvatar: UIImage? {
        marks.profile?.avatarData.flatMap { UIImage(data: $0) }
    }

    private var additionalHomePins: [MapPin] {
        marks.profile?.additionalHomes.compactMap { home in
            guard let latitude = home.latitude, let longitude = home.longitude else { return nil }
            return MapPin(
                id: "home:\(home.id.uuidString)",
                coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                name: home.name, avatar: homeAvatar,
                tint: Color(red: 0.90, green: 0.26, blue: 0.31))
        } ?? []
    }

    /// Friends who opted into sharing their home, as pins for the user's own maps: their avatar
    /// heads the pin on the globe (a colored teardrop on the flat map), tinted by their color so
    /// each reads apart from your home and from each other. Only friends whose cached snapshot
    /// carries a home coordinate (i.e. they turned the toggle on and re-shared).
    private var friendPins: [MapPin] {
        friends.compactMap { friend in
            // Bind the snapshot once: each `sharedProfile` access walks the decode path, and this
            // runs per friend on every body render.
            guard let sp = friend.sharedProfile, let coord = sp.homeCoordinate else { return nil }
            let avatar = sp.avatar.flatMap { UIImage(data: $0) }
            return MapPin(id: friend.id.uuidString, coordinate: coord, name: friend.displayName,
                          avatar: avatar,
                          tint: Color(hue: friend.colorHue, saturation: 0.7, brightness: 0.85))
        }
    }

    private var combinedTotal: Set<String> {
        marks.countryCodes(status: .visited)
            .union(marks.countryCodes(status: .lived))
            .union(marks.countryCodes(status: .next))
    }

    /// Countries actually reached. Next is a wishlist, so it never counts toward the combined
    /// total or the share of the world (1.19.4).
    private var combinedReached: Set<String> { marks.reachedCountryCodes() }

    private var combinedRegions: Set<String> {
        marks.regionCodes(status: .visited)
            .union(marks.regionCodes(status: .lived))
            .union(marks.regionCodes(status: .next))
    }

    private var timeZoneEntries: [WorldClockEntry] {
        if timeZoneShowAllPlaces { return timeZoneAllEntries }
        return AtlasTimeZoneEngine.filter(timeZoneUserEntries, query: timeZoneQuery, locale: locale)
    }

    private var timeZoneColors: [String: UIColor] {
        guard isTimeZoneMode, timeZoneGeometryReady else { return [:] }
        return AtlasTimeZoneEngine.colors(
            zones: TimeZoneGeometryStore.shared.zones, at: timeZoneDate,
            useStandardTime: appState.timeZoneStandardColors,
            selectedOffsetMinutes: timeZoneSelectedOffset)
    }

    private var timeZoneSliceLabels: [AtlasTimeZoneSliceLabel] {
        guard isTimeZoneMode, timeZoneGeometryReady else { return [] }
        return AtlasTimeZoneEngine.sliceLabels(
            zones: TimeZoneGeometryStore.shared.zones,
            at: timeZoneDate,
            locale: locale)
    }

    private var visibleParkIDs: Set<String> {
        guard !parksShowAll else { return Set(FeaturedDestinationCatalog.destinations.map(\.id)) }
        return Set(FeaturedDestinationCatalog.destinations.compactMap { destination in
            [TravelStatus.visited, .lived].contains { marks.isMarked(destination.place, $0) }
                ? destination.id : nil
        })
    }

    private var parkPins: [MarkedCityPin] {
        // Compute the scope once per projection. Reading this computed property inside the
        // compactMap closure rebuilt the full 170-item Set for every destination (O(n²)) and made
        // the first Parks-mode frame pause for almost a second on a medium library.
        let visibleIDs = visibleParkIDs
        return parkPinIDs.compactMap { uuid, destination in
            guard visibleIDs.contains(destination.id) else { return nil }
            let status = FeaturedDestinationVisitEngine.displayPrecedence.first {
                marks.isMarked(destination.place, $0)
            }
            return MarkedCityPin(
                id: "park:\(destination.id)", markID: uuid,
                coordinate: CLLocationCoordinate2D(
                    latitude: destination.latitude, longitude: destination.longitude),
                name: destination.name, kind: .custom,
                tint: UIColor(status.map { appState.accent(for: $0) } ?? .green),
                symbol: destination.kind.icon,
                assetSymbol: destination.iconAssetName)
        }
    }

    private var parkBoundaryColors: [String: UIColor] {
        guard isParksMode else { return [:] }
        let available = FeaturedDestinationBoundaryStore.boundaryIDs
        let visible = visibleParkIDs
        var colors: [String: UIColor] = [:]
        colors.reserveCapacity(min(available.count, visible.count))
        for destination in FeaturedDestinationCatalog.destinations
            where available.contains(destination.id) && visible.contains(destination.id) {
            let status = FeaturedDestinationVisitEngine.displayPrecedence.first {
                marks.isMarked(destination.place, $0)
            }
            colors[destination.id] = UIColor(status.map { appState.accent(for: $0) } ?? .green)
        }
        return colors
    }

    private func prepareParkPinsIfNeeded() {
        guard parkPinIDs.isEmpty else { return }
        parkPinIDs = Dictionary(uniqueKeysWithValues:
            FeaturedDestinationCatalog.destinations.map { (UUID(), $0) })
    }

    /// Combined country fill, precedence lived > visited > next (later writes win).
    private func combinedCountryColorsUI() -> [String: UIColor] {
        var m: [String: UIColor] = [:]
        for iso in marks.countryCodes(status: .next) { m[iso] = UIColor(appState.accent(for: .next)) }
        for iso in marks.countryCodes(status: .visited) { m[iso] = UIColor(appState.accent(for: .visited)) }
        for iso in marks.countryCodes(status: .lived) { m[iso] = UIColor(appState.accent(for: .lived)) }
        return m
    }
    private var regionsForLens: Set<String> {
        isCombined
            ? marks.regionCodes(status: .visited).union(marks.regionCodes(status: .lived)).union(marks.regionCodes(status: .next))
            : (current.map { marks.regionCodes(status: $0) } ?? [])
    }

    /// Countries represented by at least one marked admin-1 region in the active Atlas lens.
    private var regionCountries: Set<String> {
        Set(regionsForLens.compactMap { $0.split(separator: ".").first.map(String.init) })
    }

    // Region (admin-1) fills, mirroring the country precedence (lived > visited > next). The Atlas
    // granularity control is explicit, so this mode shows every marked region independent of the
    // Settings scope used by region flags and other map surfaces.
    private func stateColorsUI() -> [String: UIColor] {
        guard appState.atlasGranularity == .regions else { return [:] }
        var m: [String: UIColor] = [:]
        let order: [TravelStatus] = isCombined ? [.next, .visited, .lived] : [current].compactMap { $0 }
        for s in order {
            let c = UIColor(appState.accent(for: s))
            for code in marks.regionCodes(status: s) { m[code] = c }
        }
        return m
    }

    /// Marked-country overlays for the selected detail level. Region mode retains a country fill
    /// only where no finer region mark exists; city mode is intentionally pins-only.
    private func countryFills() -> [String: UIColor] {
        guard appState.atlasGranularity != .cities else { return [:] }
        var colors: [String: UIColor]
        if isCombined {
            colors = combinedCountryColorsUI()
        } else if let s = current {
            let accent = UIColor(appState.accent(for: s))
            colors = Dictionary(uniqueKeysWithValues: marks.countryCodes(status: s).map { ($0, accent) })
        } else {
            colors = [:]
        }
        if appState.atlasGranularity == .regions {
            for iso in regionCountries { colors.removeValue(forKey: iso) }
        }
        return colors
    }

    /// Every city mark is eligible, regardless of whether it came from manual entry, Photos, or an
    /// import. Combined mode collapses the same city across lenses using the map's color precedence.
    private var cityPins: [MarkedCityPin] {
        guard appState.atlasGranularity == .cities else { return [] }
        let order: [TravelStatus] = isCombined ? [.next, .visited, .lived] : [current].compactMap { $0 }
        var byPlace: [String: MarkedCityPin] = [:]
        for status in order {
            let tint = UIColor(appState.accent(for: status))
            for mark in marks.marks where (mark.kindRaw == PlaceKind.city.rawValue
                                           || mark.kindRaw == PlaceKind.airport.rawValue
                                           || mark.kindRaw == PlaceKind.custom.rawValue)
                && mark.statusRaw == status.rawValue {
                guard let latitude = mark.latitude, let longitude = mark.longitude,
                      (-90...90).contains(latitude), (-180...180).contains(longitude) else { continue }
                let identity: String
                if let gazetteerID = mark.gazetteerID, !gazetteerID.isEmpty {
                    identity = "g:\(mark.kindRaw):\(gazetteerID)"
                } else {
                    let name = mark.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                    identity = "n:\(name)|\(mark.countryISO2 ?? "")|\(mark.regionCode ?? "")"
                }
                byPlace[identity] = MarkedCityPin(
                    id: identity,
                    markID: mark.id,
                    coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                    name: mark.name,
                    kind: mark.kind,
                    tint: tint)
            }
        }
        return byPlace.values.sorted { $0.id < $1.id }
    }

    // MARK: - Data-mode coloring (page 2: heatmaps over the marked countries, via DataMapMetric)

    private struct HeatData {
        let colors: [String: UIColor]
        let headline: String
        let swatches: [Color]
    }

    /// Everything the data page derives, from ONE aggregation pass. The overlay colors, legend
    /// headline, and swatches used to each re-group the full mark set, tripling the per-render cost.
    private func modeData() -> HeatData {
        let v = dataMapCache.presentation(marks: marks, metric: mapMode).values
        let n = DataMapMetric.normalized(v, mapMode)
        let colors = n.mapValues { UIColor(DataMapMetric.heatColor($0)) }
        let swatches = v.sorted { $0.value < $1.value }.compactMap { n[$0.key].map(DataMapMetric.heatColor) }
        let count = v.count
        let headline: String
        switch mapMode {
        case .photos:
            headline = String(localized: "\(Int(v.values.reduce(0, +))) photos in \(count) countries")
        case .time:
            headline = String(localized: "\(Int(v.values.reduce(0, +))) days in \(count) countries")
        case .recency:
            headline = String(localized: "\(count) countries by latest visit")
        }
        return HeatData(colors: colors, headline: headline, swatches: swatches)
    }

    // MARK: - Photo pins (data) + initial camera framing

    /// Load the photo spots (off the main actor; respects the Record photo filters) when the Photo
    /// pins setting is on; clear them when it's off so we don't hold the points needlessly.
    private func loadPhotoPointsIfNeeded() {
        // TabView retains Atlas while Profile, Settings, and the other tabs are visible. Do not
        // react to Photo Route setting changes by materializing the full photo library behind an
        // off-screen map. The shared source remains untouched and is projected when Atlas becomes
        // selected again. Scene activation can transiently lag behind the selected Atlas during
        // cold launch; tying this compact projection to scene state could invalidate a completed
        // result and leave photo dots or exclusion guidance empty until another setting changed.
        guard AtlasPhotoProjectionActivityPolicy.shouldProject(
            isSelected: isSelected,
            showPins: appState.showPhotoPins,
            showRoutes: appState.showPhotoRoutes,
            showBubbles: photoBubbleMode
        ) else {
            invalidatePhotoProjection()
            photoSpots = []
            photoBubblePoints = []
            photoRoutes = []
            preparedPhotoRoutes = []
            excludedPhotoPlaces = []
            photoProjectionRevision &+= 1
            return
        }
        let gap = appState.photoRouteMaximumGap.seconds
        let maximumDistance = PhotoRouteDistancePolicy.sanitizedMeters(
            appState.photoRouteMaximumDistanceMeters)
        let grouping = appState.photoRouteGroupingMode
        let requirements = AtlasPhotoProjectionRequirements(
            showPins: appState.showPhotoPins,
            showRoutes: appState.showPhotoRoutes,
            showBubbles: photoBubbleMode)
        let journeyWindows: [PhotoRouteJourneyWindow]
        if requirements.includesRoutePoints, grouping == .trips {
            journeyWindows = photoJourneyWindowCache.windows(for: .init(
                marksRevision: marks.revision, savedTripsRevision: photoSavedTripsRevision,
                calendar: .current)) {
                Log.measure("atlas.photoJourneyWindows") {
                    #if os(tvOS)
                    let trips = Trip.group(marks.marks)
                    #else
                    let trips = Trip.assemble(marks: marks.marks, savedTrips: savedTripStore.trips)
                    #endif
                    return trips.filter { $0.start != .distantPast }.map {
                        PhotoRouteJourneyWindow(id: $0.id, start: $0.start, end: $0.end)
                    }
                }
            }
        } else {
            photoJourneyWindowCache.clear()
            journeyWindows = []
        }
        var key = Hasher()
        key.combine(PhotoMetadataStore.projectionFingerprint)
        key.combine(photoAccessRevision)
        // The source fingerprint includes the Record preference revision. Do not decode the
        // entire blacklist or per-photo exclusion set on the main actor just to detect a change.
        key.combine(requirements.showPins)
        key.combine(requirements.showRoutes)
        key.combine(requirements.showBubbles)
        key.combine(gap)
        key.combine(maximumDistance)
        key.combine(grouping.rawValue)
        key.combine(Calendar.current)
        for window in journeyWindows {
            key.combine(window.id); key.combine(window.start); key.combine(window.end)
        }
        guard let generation = photoProjectionGate.begin(key: key.finalize()) else { return }
        photoProjectionTask?.cancel()
        photoProjectionTask = Task {
            let projection = await Self.loadPhotoProjection(
                maximumGap: gap, maximumDistance: maximumDistance, grouping: grouping,
                journeyWindows: journeyWindows, requirements: requirements)
            guard !Task.isCancelled, photoProjectionGate.accepts(generation) else { return }
            photoSpots = requirements.includesSpots ? projection.spots : []
            photoBubblePoints = photoBubbleMode ? projection.bubblePoints : []
            photoRoutes = appState.showPhotoRoutes ? projection.routes : []
            preparedPhotoRoutes = appState.showPhotoRoutes ? projection.preparedRoutes : []
            excludedPhotoPlaces = projection.excludedPlaces
            showPhotoExclusionNotice = projection.showExclusionNotice
            photoExclusionLibraryIDs = projection.knownLibraryIDs
            let sourceCount = PhotoMetadataStore.fastEstimatedAssetCount
            if AtlasPhotoSourceMemoryPolicy.shouldReleaseDecodedSource(assetCount: sourceCount) {
                // `projection` now owns every compact value the visible Atlas needs. The decoded
                // dictionary can be recreated from the unchanged file if another feature asks for
                // it later; holding it here only competes with MapKit's terrain/tile working set.
                PhotoMetadataStore.releaseMemoryCaches()
            }
            // The app can grow from an empty library to tens of thousands of photos without a
            // relaunch. Promote the renderer for every photo projection, not only bubbles, so its
            // lifecycle policy and its actual configuration cannot disagree after an import.
            requestMapResourceModeRebuild(
                AtlasPhotoLibraryResourcePolicy.recommendedMode(
                    sourceCount: sourceCount,
                    current: mapResourceMode))
            photoProjectionRevision &+= 1
        }
    }

    private func invalidatePhotoProjection() {
        photoProjectionGate.invalidate()
        photoProjectionTask?.cancel()
        photoProjectionTask = nil
        photoExclusionLibraryIDs = []
        showPhotoExclusionNotice = false
    }

    private struct PhotoProjection: Sendable {
        var spots: [PhotoSpot] = []
        var bubblePoints: [PhotoBubblePoint] = []
        var routes: [PhotoRouteSegment] = []
        var preparedRoutes: [PreparedPhotoRouteSegment] = []
        var excludedPlaces: [AtlasPhotoExclusionIssue] = []
        var showExclusionNotice = false
        var knownLibraryIDs: Set<String> = []
    }

    private static func loadPhotoProjection(
        maximumGap: TimeInterval, maximumDistance: Double, grouping: PhotoRouteGroupingMode,
        journeyWindows: [PhotoRouteJourneyWindow],
        requirements: AtlasPhotoProjectionRequirements
    ) async -> PhotoProjection {
        let worker = Task.detached(priority: .utility) {
            Log.measure("atlas.photoProjection") { () -> PhotoProjection in
            guard !Task.isCancelled else { return PhotoProjection() }
            // Keep filtering and acknowledgement identities on one immutable source generation.
            // An import finishing during projection must not acknowledge photos not yet displayed.
            let library = PhotoMetadataStore.load()
            let source = PhotoMetadataStore.viewableSpots(library)
            let exclusionIssues = AtlasPhotoExclusionCoverage.issues(
                photos: source, blacklist: RecordSettings.blacklist)
            guard !Task.isCancelled else { return PhotoProjection() }
            let excludedIDs = exclusionIssues.reduce(into: Set<String>()) { $0.formUnion($1.photoIDs) }
            let acknowledgement: PhotoExclusionAcknowledgement
            do {
                acknowledgement = try PhotoExclusionAcknowledgement.load(
                    from: PhotoExclusionAcknowledgementStore.fileURL)
            } catch {
                Log.atlas.error("Could not read excluded-photo acknowledgement: \(error.localizedDescription, privacy: .public)")
                acknowledgement = PhotoExclusionAcknowledgement()
            }
            let showNotice = acknowledgement.shouldShow(excludedIDs: excludedIDs)
            // Keep the known identities from this displayed snapshot, not a later import which the
            // user has not reviewed yet. No extra metadata copy or new photo data is persisted.
            let knownIDs = showNotice ? Set(library.keys) : []
            var spots: [PhotoSpot] = []
            if requirements.includesSpots { spots.reserveCapacity(source.count) }
            var bubblePoints: [PhotoBubblePoint] = []
            if requirements.includesBubblePoints { bubblePoints.reserveCapacity(source.count) }
            var routePoints: [PhotoRoutePoint] = []
            if requirements.includesRoutePoints { routePoints.reserveCapacity(source.count) }
            for item in source {
                if Task.isCancelled { return PhotoProjection() }
                if requirements.includesSpots {
                    spots.append(PhotoSpot(
                        id: item.id,
                        coordinate: CLLocationCoordinate2D(
                            latitude: item.meta.lat, longitude: item.meta.lon),
                        date: item.meta.date))
                }
                if requirements.includesBubblePoints {
                    bubblePoints.append(PhotoBubblePoint(
                        id: item.id, latitude: item.meta.lat,
                        longitude: item.meta.lon, date: item.meta.date))
                }
                if requirements.includesRoutePoints {
                    routePoints.append(PhotoRoutePoint(
                        id: item.id, latitude: item.meta.lat, longitude: item.meta.lon,
                        date: item.meta.date))
                }
            }
            let routes: [PhotoRouteSegment]
            if !requirements.includesRoutePoints {
                routes = []
            } else if grouping == .trips {
                routes = PhotoRouteProjection.segments(
                    points: routePoints, journeyWindows: journeyWindows,
                    maximumLegMeters: maximumDistance)
            } else {
                routes = PhotoRouteProjection.segments(
                    points: routePoints, maximumGap: maximumGap,
                    maximumLegMeters: maximumDistance)
            }
            return PhotoProjection(
                spots: spots, bubblePoints: bubblePoints, routes: routes,
                preparedRoutes: PhotoRouteProjection.prepareForDisplay(routes),
                excludedPlaces: exclusionIssues, showExclusionNotice: showNotice,
                knownLibraryIDs: knownIDs)
            }
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: { worker.cancel() }
    }

    var body: some View {
        // Select the cheaper *3D* imagery globe before MapKit creates its first terrain graph for
        // a large photo library. Waiting for the resident-memory sampler allowed the initial hybrid
        // graph to restore labels/POIs first, and MapKit retained that graph after optional work was
        // disabled. This is a read-only presentation decision.
        let initialPhotoResourceMode = AtlasPhotoLibraryResourcePolicy.recommendedMode(
            sourceCount: PhotoMetadataStore.fastEstimatedAssetCount,
            current: mapResourceMode)
        // One heat aggregation per render, shared by the overlays + the legend (nil off the data page).
        let heat = !isSpecialMapMode && controlPage == 2 ? modeData() : nil
        let clockPins = isTimeZoneMode
            ? AtlasTimeZoneEngine.mapPins(
                from: timeZoneEntries, selectedCityID: timeZoneSelectedCityID)
            : []
        let content = AnyView(AdaptiveAtlasCanvas(usesDarkMap: isMaplight || (!isParksMode && baseMapStyle == .globe)) {
            ZStack {
                RadialGradient(colors: colorScheme == .dark
                               ? [Color(red: 0.05, green: 0.07, blue: 0.12), .black]
                               : [Color(red: 0.92, green: 0.95, blue: 0.99), Color(red: 0.79, green: 0.84, blue: 0.90)],
                               center: .center, startRadius: 5, endRadius: 520)
                    .ignoresSafeArea()

                // One Apple Maps surface for both modes: the satellite globe (zoom out for the 3D Earth,
                // zoom in for streamed street detail), or the standard 2D map (roads, cities, points of
                // interest) when toggled. Marked countries/regions are overlays on top either way.
                if liveMapEnabled && mapSurfacePresented {
                    MapKitAtlasView(
                        colorByCountry: isMaplight || isSpecialMapMode || hidesPlacesForRadius
                            ? [:] : (heat?.colors ?? countryFills()),
                        colorByState: controlPage == 2 || isMaplight || isSpecialMapMode
                            || hidesPlacesForRadius ? [:] : stateColorsUI(),
                        parkBoundaryColors: parkBoundaryColors,
                        cityPins: isParksMode ? parkPins
                            : (controlPage == 1 && !isMaplight && !isSpecialMapMode
                                && !hidesPlacesForRadius ? cityPins : []),
                        clockCityPins: clockPins,
                        fillStyle: appState.atlasFillStyle,
                        labelMode: appState.mapLabelMode,
                        flagPresentation: appState.mapFlagPresentation,
                        hideUnmarkedFlags: appState.hideUnmarkedFlags,
                        hideStatusOnBoundaryFlags: appState.hideStatusOnBoundaryFlags,
                        flagMarkedCountryCodes: combinedTotal,
                        flagMarkedRegionCodes: combinedRegions,
                        showDetailLabels: appState.mapDetailLabels,
                        baseMapStyle: isMaplight ? .globe : (isParksMode ? .standard : baseMapStyle),
                        politicalBoundaries: !isMaplight && (isSpecialMapMode || baseMapStyle == .standard)
                            && politicalBoundaries,
                        timeZoneColors: timeZoneColors,
                        timeZoneModeActive: isTimeZoneMode,
                        timeZoneSliceLabels: timeZoneSliceLabels,
                        selectedTimeZoneOffset: timeZoneSelectedOffset,
                        showStateFlags: controlPage == 1 && appState.atlasGranularity == .regions
                            && !isMaplight && !hidesPlacesForRadius && appState.showStateFlags,
                        countryFlagMaximumDistance: appState.countryFlagMaximumDistance,
                        regionFlagMaximumDistance: appState.regionFlagMaximumDistance,
                        statesEnabledFor: { appState.statesEnabled(forCountry: $0) },
                        statesScopeKey: appState.statesSignature,
                        photoSpots: isMaplight || isSpecialMapMode || hidesPlacesForRadius ? [] : photoSpots,
                        photoBubblePoints: isMaplight || isSpecialMapMode || hidesPlacesForRadius
                            ? [] : photoBubblePoints,
                        showPhotoPins: !pickingAtlasPlace && !isMaplight && !isSpecialMapMode
                            && !photoBubbleMode && (appState.showPhotoPins || photoRoutesActive),
                        showPhotoBubbles: !pickingAtlasPlace && !isMaplight && !isSpecialMapMode
                            && photoBubbleMode,
                        photoPinDistance: appState.photoPinZoom,
                        importedRoutePaths: !isMaplight && !isSpecialMapMode && !hidesPlacesForRadius
                            ? importedRoutes.routes.filter { $0.route.visible }.flatMap(\.paths) : [],
                        movementPaths: appState.movementEnabled && appState.showMovementRoutes && !isMaplight && !isSpecialMapMode && !hidesPlacesForRadius ? movementPaths : [],
                        movementProjectionRevision: movementProjectionRevision,
                        photoRouteSegments: photoRoutesActive ? photoRoutes : [],
                        preparedPhotoRouteSegments: photoRoutesActive ? preparedPhotoRoutes : [],
                        photoProjectionRevision: photoProjectionRevision,
                        photoRouteStyle: appState.photoRouteStyle,
                        photoRouteLocale: locale,
                        mapMotionEnabled: mapMotion && !systemReduceMotion,
                        photoRouteMotionEnabled: mapMotion && photoRouteMotion && !systemReduceMotion,
                        maplightOrigins: maplightOrigins,
                        maplightRadius: isMaplight ? appState.maplightRadius : nil,
                        maplightFogColor: UIColor(
                            colorScheme == .dark
                                ? Color.black.opacity(accessibilityContrast == .increased ? 0.90 : 0.78)
                                : Color(red: 0.025, green: 0.045, blue: 0.09).opacity(
                                    accessibilityContrast == .increased ? 0.86 : 0.72)),
                        maplightIncreasedContrast: accessibilityContrast == .increased,
                        distanceRadius: activeRadius,
                        autoRotate: false,
                        // Pause optional camera work whenever this retained tab is off screen, the app
                        // is inactive, or a sheet covers the map. Add mode also needs a stable target.
                        spinPaused: !isActive || pickingAtlasPlace || showRecord || placesTarget != nil
                            || photoCluster != nil || clusterChoice != nil || showSavedViews || atlasTap != nil || showMaplightHistory
                            || showMaplightSettings || maplightDetail != nil || atlasPlace != nil
                            || atlasPlaceChoices != nil || showAtlasSearch
                            || showAtlasNavigationSearch || showTimeZoneBrowser
                            || showParksBrowser || selectedPark != nil,
                        isActive: isActive,
                        showsLiveLocation: AtlasLiveLocationPolicy.shouldDisplay(
                            enabled: liveLocationEnabled,
                            isAtlasActive: isActive,
                            isScreenshotMode: appState.atlasScreenshotMode,
                            authorizationStatus: liveLocationAccess?.authorizationStatus ?? .notDetermined),
                        homeCoordinate: isMaplight || isSpecialMapMode || hidesPlacesForRadius
                            ? nil : homeCoordinate,
                        homeAvatar: isMaplight || isSpecialMapMode || hidesPlacesForRadius ? nil : homeAvatar,
                        friendPins: isMaplight || isSpecialMapMode || hidesPlacesForRadius
                            ? [] : (additionalHomePins + friendPins),
                        focusCoordinate: searchFocusCoordinate,
                        restoredCamera: suspendedCamera ?? savedCamera,
                        restoredCameraToken: restoredCameraToken,
                        onCameraChanged: { cameraSnapshot.camera = $0 },
                        onSuspendCamera: { [intent = mapResetToken, generation = mapSurfaceGeneration, restoration = restoredCameraToken] camera in
                            guard intent == mapResetToken, generation == mapSurfaceGeneration,
                                  restoration == restoredCameraToken, mapManipulated, camera.isValid else { return }
                            suspendedCamera = camera
                            savedCameraData = try? JSONEncoder().encode(camera)
                        },
                        resourceMode: initialPhotoResourceMode,
                        onRequestResourceModeRebuild: requestMapResourceModeRebuild,
                        reportsInitialContentAsMutation: mapSurfaceGeneration > 0,
                        focusToken: searchFocusToken,
                        focusDistance: searchFocusDistance,
                        onSelectCoordinate: handleMapTap,
                        onSelectCity: { id in
                            if isParksMode, let destination = parkPinIDs[id] {
                                selectedPark = destination
                            } else {
                                handleCityTap(id)
                            }
                        },
                        onSelectCityCluster: { ids, zoom in clusterChoice = AtlasClusterChoice(markIDs: ids, zoom: zoom) },
                        onSelectClockCity: {
                            timeZoneSelectedCityID = $0
                            timeZoneDismissSearchToken &+= 1
                            #if DEBUG || BENCH
                            BenchProbe.shared.updateSelectedClockCity($0)
                            #endif
                        },
                        onSelectTimeZoneOffset: { offset in
                            timeZoneSelectedOffset = timeZoneSelectedOffset == offset ? nil : offset
                        },
                        onSelectCountry: handleCountryTap,
                        onSelectPhotoSpots: { ids, coord in
                            let candidate = PhotoPinCluster(
                                ids: ids, placeName: PhotoPinCluster.placeName(for: coord))
                            guard PhotoBubbleSelectionPolicy.shouldPresent(
                                currentID: photoCluster?.id, candidateID: candidate.id) else { return }
                            photoCluster = candidate
                        },
                        onManipulated: { withAnimation(.snappy) { mapManipulated = true } },
                        resetToken: mapResetToken
                    )
                    .id(mapSurfaceGeneration)
                    .ignoresSafeArea()
                }

                if isMaplight, maplightOrigins.isEmpty, !appState.atlasScreenshotMode {
                    MaplightEmptyView(
                        source: insightSource,
                        photosLimited: PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited,
                        onImport: { showRecord = true },
                        onSelectMorePhotos: { presentLimitedPhotoPicker() },
                        onAllowFullAccess: { openPhotoSettings() })
                }

            }
        } header: {
            VStack(spacing: 10) {
                if !isSpecialMapMode {
                    HStack(alignment: .top, spacing: 6) {
                        brandHeader   // the app name stays visible, even in screenshot mode
                        Spacer(minLength: 8)
                        if !appState.atlasScreenshotMode {
                            if !isMaplight {
                                atlasSearchButton
                            }
                            if appState.movementEnabled { movementButton }
                            recordButton.padding(.trailing, 14)
                        }
                    }
                }
                if isTimeZoneMode && !appState.atlasScreenshotMode {
                    AtlasTimeZoneHeader(
                        query: $timeZoneQuery,
                        selectedCityID: $timeZoneSelectedCityID,
                        showAllPlaces: $timeZoneShowAllPlaces,
                        standardColors: Binding(get: { appState.timeZoneStandardColors },
                                                set: { appState.timeZoneStandardColors = $0 }),
                        selectedOffset: timeZoneSelectedOffset,
                        dismissSearchToken: timeZoneDismissSearchToken,
                        entries: timeZoneEntries,
                        date: timeZoneDate,
                        loading: timeZoneLoading,
                        locale: locale,
                        accent: appState.accent,
                        onBrowse: { showTimeZoneBrowser = true })
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    if let offset = timeZoneSelectedOffset {
                        Button {
                            timeZoneSelectedOffset = nil
                            Log.atlas.debug("Cleared time-zone offset highlight")
                        } label: {
                            Label(AtlasTimeZoneEngine.offsetText(minutes: offset), systemImage: "xmark.circle.fill")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .background(.ultraThinMaterial, in: Capsule())
                        .accessibilityLabel("Clear time zone highlight")
                        .accessibilityIdentifier("atlas.timeZone.clearHighlight")
                    }
                    if appState.timeZoneStandardColors {
                        Text("Standard-time colors. Clocks show current local time.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                } else if isParksMode && !appState.atlasScreenshotMode {
                    parksHeader
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if controlPage == 1 && !isSpecialMapMode && !appState.atlasScreenshotMode && usesTrailingRail {
                    // Closed Duo: Reset, Saved views and Filters live in the trailing rail column.
                    granularityPicker.frame(maxWidth: 540).padding(.horizontal, 16)
                } else if controlPage == 1 && !isSpecialMapMode && !appState.atlasScreenshotMode {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            if mapManipulated { resetButton }
                            granularityPicker.frame(minWidth: 330, maxWidth: 540)
                            savedViewsButton
                            filtersButton
                        }
                        .padding(.horizontal, 20)
                        VStack(spacing: 10) {
                            granularityPicker.frame(maxWidth: 540).padding(.horizontal, 16)
                            atlasActionRow
                        }
                    }
                } else if !appState.atlasScreenshotMode && !usesTrailingRail {
                    atlasActionRow
                }
                if activeRadius != nil && !appState.atlasScreenshotMode {
                    radiusStatusBar
                        .frame(maxWidth: 540)
                        .padding(.horizontal, 16)
                }

            }
        } controls: {
            if !isSpecialMapMode {
                VStack(spacing: 10) {
                // Screenshot mode hides every floating control. The ONE thing it keeps is the heatmap
                // key (the page-2 data legend), so a shaded-by-data map can still be read in the shot.
                if appState.atlasScreenshotMode {
                    if controlPage == 2 {
                        summaryTray(heat)   // == ModeLegend on the data page; nothing on the lens page
                            .transition(.opacity)
                    }
                } else {
                    if controlPage == 1 {
                        liveLocationButton
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            // Keep the button clear of the handle's expanded drag target.
                            .padding(.bottom, 6)
                            .transition(.opacity)
                    }
                    // The handle is the collapse/expand affordance: a vertical drag here shows/hides the
                    // tray. Kept off the picker so it never competes with the horizontal page swipe.
                    Capsule()
                        .fill(.white.opacity(0.35))
                        .frame(width: 38, height: 5)
                        .contentShape(Rectangle().inset(by: -14))
                        .gesture(
                            DragGesture(minimumDistance: 10)
                                .onEnded { value in
                                    withAnimation(.spring(duration: 0.35)) {
                                        if value.translation.height > 24 { summaryExpanded = false }
                                        else if value.translation.height < -24 { summaryExpanded = true }
                                    }
                                }
                        )
                    atlasControls
                    if showPhotoExclusionNotice, !excludedPhotoPlaces.isEmpty {
                        photoExclusionNotice
                    }
                    if pickingAtlasPlace {
                        AtlasPlacePickerPrompt(
                            resolving: resolvingAtlasPlace,
                            onSearch: { showAtlasSearch = true })
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    } else if summaryExpanded {
                        summaryTray(heat)
                            .id(controlPage)   // swap trays with a cross-fade as you page between control sets
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                            .animation(.smooth(duration: 0.32), value: controlPage)
                    }
                }
                }
                .padding(.horizontal)
                .frame(maxWidth: 540)   // keep controls a comfortable width in landscape / on iPad
                .padding(.bottom, 6)
                .tourAnchor(.atlas)
            }
        } trailingRail: {
            trailingRailControls
        })
        let presented = AnyView(content
        // Maplight and the time-zone globe have a dark sky even in Light appearance. Give their
        // floating chrome dark-material semantics, avoiding black clock labels over black space.
        .environment(\.colorScheme,
                     isMaplight || (isTimeZoneMode && baseMapStyle == .globe) ? .dark : colorScheme)
        .background { ImportedRouteObserver() }
        .onChange(of: appState.importedRouteFocusID) { _, _ in focusImportedRoute() }
        .onChange(of: importedRoutes.routes.map(\.id)) { _, _ in focusImportedRoute() }
        .onAppear { focusImportedRoute() }
        .sheet(isPresented: $showMapFilters) { mapFilterSheet }
        .sheet(isPresented: $showSavedViews) { AtlasSavedViews(current: currentSavedView, select: restoreSavedView) }
        .sheet(item: $clusterChoice) { choice in
            NavigationStack {
                List {
                    ForEach(marks.marks.filter { choice.markIDs.contains($0.id) }.sorted { $0.localizedName < $1.localizedName }) { mark in
                        Button {
                            clusterChoice = nil
                            handleCityTap(mark.id)
                        } label: {
                            Label { VStack(alignment: .leading) {
                                Text(mark.localizedName)
                                Text(mark.kind.title + " · " + mark.status.title).font(.caption).foregroundStyle(.secondary)
                                if let dates = PlacesDateRange.string(mark.startDate, mark.endDate) {
                                    Text(dates).font(.caption).foregroundStyle(.secondary)
                                }
                            } } icon: { Image(systemName: mark.kind.systemImage) }
                        }.accessibilityIdentifier("atlas.cluster.place.\(mark.id)")
                    }
                    Button("Zoom in") { clusterChoice = nil; choice.zoom() }
                        .accessibilityIdentifier("atlas.cluster.zoom")
                }
                .navigationTitle("Choose a place")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { clusterChoice = nil } } }
            }.presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showMovement) { MovementView() }
        .onChange(of: appState.movementEnabled) { _, enabled in
            if !enabled { showMovement = false; movementPaths = []; movementProjectionError = nil }
        }
        .sheet(isPresented: $showRecord) {
            RecordView().environment(appState).environment(marks)
        }
        .fullScreenCover(isPresented: $showDrawPlaces) {
            NavigationStack {
                DrawPlacesView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { showDrawPlaces = false }
                        }
                    }
            }
            .environment(appState)
            .environment(marks)
            .environment(\.recordFlowDismiss, { showDrawPlaces = false })
        }
        .sheet(item: $placesTarget) { target in
            PlacesBrowserView(initialKind: target.kind, status: target.status)
                .recentChangesPresentation()
                .environment(appState).environment(marks)
        }
        .sheet(item: $photoCluster) { cluster in
            PhotoSpotSheet(assetIDs: cluster.ids, placeName: cluster.placeName)
        }
        .sheet(item: $atlasTap) { tap in
            atlasTapSheet(tap).recentChangesPresentation()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $atlasPlace, onDismiss: finishAtlasPlaceSelection) { place in
            NavigationStack {
                PlaceDetailView(place: place)
            }
            .recentChangesPresentation()
            .environment(appState)
            .environment(marks)
            .environment(\.recordFlowDismiss, finishAtlasPlaceSelection)
        }
        .sheet(item: $atlasPlaceChoices, onDismiss: finishAtlasPlaceSelection) { choices in
            NavigationStack {
                AtlasPlaceChoiceView(choices: choices.cities)
                    .navigationDestination(for: NearbyGazetteerCity.self) { choice in
                        PlaceDetailView(place: choice.place)
                    }
            }
            .recentChangesPresentation()
            .environment(appState)
            .environment(marks)
            .environment(\.recordFlowDismiss, finishAtlasPlaceSelection)
        }
        .sheet(isPresented: $showAtlasSearch) {
            NavigationStack { AtlasPlaceSearchView() }
                .recentChangesPresentation()
                .environment(appState)
                .environment(marks)
                .environment(\.recordFlowDismiss, { showAtlasSearch = false })
        }
        .sheet(isPresented: $showAtlasNavigationSearch, onDismiss: {
            guard let selection = pendingAtlasSearchSelection else { return }
            pendingAtlasSearchSelection = nil
            applyAtlasSearch(selection)
        }) {
            AtlasNavigationSearchView { selection in
                // Let the keyboard and search sheet finish disappearing before asking MapKit for
                // a detailed tile load. Running both transitions together caused the reported
                // lag and a repeatable 600+ MB transient in the stress fixture.
                pendingAtlasSearchSelection = selection
                showAtlasNavigationSearch = false
            }
        }
        .sheet(isPresented: $showMaplightHistory) {
            MaplightHistoryView(snapshot: maplightSnapshot, origins: maplightOrigins)
        }
        .sheet(isPresented: $showMaplightSettings) {
            MaplightSettingsView(
                onRebuild: { replaceMaplightGeneration(rebuild: true) },
                onErase: { replaceMaplightGeneration(rebuild: false) })
                .environment(appState)
        }
        .sheet(item: $maplightDetail) { origin in
            let metadata = localMetadata(for: origin)
            MaplightOriginDetailView(
                origin: origin, locallyAvailablePhotos: metadata.count,
                latestDate: metadata.compactMap(\.date).max())
        }
        .sheet(isPresented: $showTimeZoneBrowser) {
            AtlasTimeZoneBrowser(
                showAllPlaces: $timeZoneShowAllPlaces,
                userEntries: timeZoneUserEntries,
                userCountryCodes: AtlasTimeZoneEngine.visitedCountryCodes(from: marks.marks))
        }
        .sheet(isPresented: $showParksBrowser) {
            NavigationStack { FeaturedDestinationsView() }
                .environment(marks)
        }
        .sheet(item: $selectedPark) { destination in
            NavigationStack { FeaturedDestinationDetailView(destination: destination) }
                .environment(marks)
        }
        .sheet(isPresented: $showExcludedPhotoPlaces) {
            NavigationStack {
                AtlasPhotoExclusionReviewView(
                    issues: excludedPhotoPlaces, acknowledging: acknowledgingPhotoExclusions,
                    error: $photoExclusionError, onAcknowledge: acknowledgePhotoExclusions
                ) { issue in
                    if issue.targetedRestorationLocales != nil {
                        guard marks.includePhotoBackedRegion(issue) else { return }
                    } else {
                        RecordSettings.removeFromBlacklist(issue.key)
                        PhotoIndexCoordinator.filtersDidChange(
                            reason: "Included photo-backed place from Atlas")
                    }
                    excludedPhotoPlaces.removeAll { $0.key == issue.key }
                    if excludedPhotoPlaces.isEmpty { showExcludedPhotoPlaces = false }
                }
            }
        })
        let tasked = AnyView(presented
        .task(id: "\(appState.movementEnabled):\(appState.showMovementRoutes):\(movementRepository.revision):\(isSceneActive):\(movementLayerVisible)") {
            let revision = movementRepository.revision
            let enabled = appState.movementEnabled && appState.showMovementRoutes && isSceneActive
            // Retain only the bounded route geometry across tabs, never raw movement history.
            if enabled, loadedMovementRevision == revision { return }
            loadedMovementRevision = nil
            movementPaths = []; movementProjectionRevision += 1; movementProjectionError = nil
            guard enabled, movementLayerVisible else { return }
            let container = modelContext.container
            let worker = Task.detached(priority: .utility) {
                try Log.measure("atlas.movementLoad") { try MovementAtlasProjection.load(container) }
            }
            do {
                let routes = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                guard revision == movementRepository.revision else { return }
                loadedMovementRevision = revision
                movementPaths = routes; movementProjectionRevision += 1
            } catch is CancellationError {
            } catch {
                movementProjectionError = String(localized: "Movement routes could not be loaded. Open Movement to check your history.")
                Log.movement.error("Atlas Movement projection failed: \(error.localizedDescription, privacy: .private)")
            }
        }
        .alert("Movement", isPresented: Binding(get: { movementProjectionError != nil }, set: { if !$0 { movementProjectionError = nil } })) {
            Button("OK") { movementProjectionError = nil }
        } message: { Text(movementProjectionError ?? "") }
        .task(id: mapSurfaceMountRequest) {
            await mountMapSurfaceIfNeeded(mapSurfaceMountRequest)
        }
        .task {
            CountryGeometryStore.shared.loadIfNeeded()
            // The photo cache and country index are secondary content. Building them while MapKit
            // compiles its first globe frame added 40-60ms to Atlas creation. Wait until the splash
            // is gone, then populate photo pins without competing with first paint.
            let deadline = ContinuousClock().now.advanced(by: .seconds(5))
            while !PerfStore.shared.hasLaunchMilestone("splashAnimationFinished"),
                  ContinuousClock().now < deadline {
                try? await Task.sleep(for: .milliseconds(25))
            }
            await PhotoCountIndex.prewarm()
            loadPhotoPointsIfNeeded()
        }
        .task(id: TimeZoneClockTaskKey(
            enabled: isTimeZoneMode, marksRevision: marks.revision
        )) {
            guard isTimeZoneMode else { return }
            timeZoneUserEntries = WorldClockEngine.entries(from: marks.marks)
            if timeZoneSelectedCityID == nil {
                timeZoneSelectedCityID = AtlasTimeZoneEngine.orderedClocks(timeZoneUserEntries,
                    favorites: UserDefaults.standard.stringArray(forKey: WorldClockFavorites.defaultsKey) ?? [],
                    favoritesFirst: UserDefaults.standard.object(forKey: "worldClock.atlasFavoritesFirst") as? Bool ?? true,
                    selectedCityID: nil, locale: locale).first?.id
            }
            await Task.detached(priority: .userInitiated) {
                TimeZoneGeometryStore.shared.loadIfNeeded()
            }.value
            guard !Task.isCancelled else { return }
            timeZoneGeometryReady = true
            while !Task.isCancelled {
                timeZoneDate = .now
                let delay = AtlasTimeZoneRefreshPolicy.delayUntilNextMinute(
                    after: timeZoneDate)
                try? await Task.sleep(for: .seconds(delay))
            }
        }
        .task(id: TimeZoneCityTaskKey(
            enabled: isTimeZoneMode,
            showAll: timeZoneShowAllPlaces,
            query: timeZoneQuery
        )) {
            await loadTimeZoneCatalogIfNeeded()
        })
        let lifecycle = AnyView(tasked
        .onAppear(perform: handleAtlasAppear)
        .onDisappear {
            // The tab shell retains this subtree after a switch away; don't let it hold a
            // per-photo array on top of the shared snapshot. Reloaded on reappear.
            photoSpots = []
            photoBubblePoints = []
            photoRoutes = []
            preparedPhotoRoutes = []
            excludedPhotoPlaces = []
            invalidatePhotoProjection()
            photoProjectionRevision &+= 1
        }
        .onChange(of: isActive) { _, active in
            if active {
                loadPhotoPointsIfNeeded()
            } else if AtlasMapSurfaceLifecyclePolicy.shouldDismantle(
                isSceneActive: isSceneActive, isSelected: isSelected,
                resourceMode: mapResourceMode
            ) {
                suspendMapSurfaceForScene()
                if AtlasPhotoProjectionActivityPolicy.shouldReleaseWhenInactive(
                    isSelected: isSelected
                ) {
                    invalidatePhotoProjection()
                    photoSpots = []
                    photoBubblePoints = []
                    photoRoutes = []
                    preparedPhotoRoutes = []
                    excludedPhotoPlaces = []
                    photoProjectionRevision &+= 1
                }
            }
        }
        // The MapKit coordinator also observes UIKit lifecycle notifications and pauses camera,
        // frame, and interaction work synchronously. Keep this parent notification as an
        // idempotent policy hook; ordinary backgrounding must not replace the renderer on return.
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.didEnterBackgroundNotification
        )) { _ in
            if AtlasMapSurfaceLifecyclePolicy.shouldDismantle(
                isSceneActive: false, isSelected: isSelected,
                resourceMode: mapResourceMode
            ) {
                suspendMapSurfaceForScene()
            }
        }
        .onChange(of: isSelected) { _, selected in
            if AtlasMapSurfaceLifecyclePolicy.shouldDismantle(
                isSceneActive: isSceneActive, isSelected: selected,
                resourceMode: mapResourceMode
            ) {
                suspendMapSurfaceForScene()
            }
            guard AtlasPhotoProjectionActivityPolicy.shouldReleaseWhenInactive(
                isSelected: selected
            ) else { return }
            invalidatePhotoProjection()
            photoSpots = []
            photoBubblePoints = []
            photoRoutes = []
            preparedPhotoRoutes = []
            excludedPhotoPlaces = []
            photoProjectionRevision &+= 1
        }
        .onChange(of: appState.showPhotoPins) { _, _ in loadPhotoPointsIfNeeded() }
        .onChange(of: photoBubbleMode) { _, _ in loadPhotoPointsIfNeeded() }
        .onChange(of: baseMapStyle) { _, style in
            recordFilter("base.\(style.rawValue)")
            let hasPhotoProjection = photoBubbleMode || appState.showPhotoPins
                || appState.showPhotoRoutes
            guard AtlasMapSurfaceReplacementPolicy.shouldReplaceForProjectionChange(
                resourceMode: mapResourceMode,
                hasPhotoProjection: hasPhotoProjection,
                isPresented: mapSurfacePresented,
                isSelected: isSelected,
                isActive: isActive
            ) else { return }
            replaceMapSurfaceAfterRelease(reason: "large-library projection change")
        }
        .onChange(of: appState.showPhotoRoutes) { _, enabled in
            if !enabled { photoJourneyWindowCache.clear() }
            loadPhotoPointsIfNeeded()
        }
        .onChange(of: appState.photoRouteMaximumGap) { _, _ in
            if appState.showPhotoRoutes, appState.photoRouteGroupingMode == .timeGaps {
                loadPhotoPointsIfNeeded()
            }
        }
        .onChange(of: appState.photoRouteMaximumDistanceMeters) { _, _ in
            if appState.showPhotoRoutes { loadPhotoPointsIfNeeded() }
        }
        .onChange(of: appState.photoRouteGroupingMode) { _, _ in
            if appState.showPhotoRoutes { loadPhotoPointsIfNeeded() }
        }
        .onChange(of: savedTripStore.trips) { _, _ in
            photoSavedTripsRevision &+= 1
            photoJourneyWindowCache.clear()
            if appState.showPhotoRoutes, appState.photoRouteGroupingMode == .trips {
                loadPhotoPointsIfNeeded()
            }
        }
        .onChange(of: marks.revision) { _, _ in
            if appState.showPhotoRoutes, appState.photoRouteGroupingMode == .trips {
                loadPhotoPointsIfNeeded()
            }
        }
        .onChange(of: photoAccessRevision) { _, _ in
            photoSpots = []
            photoBubblePoints = []
            photoRoutes = []
            preparedPhotoRoutes = []
            photoProjectionRevision &+= 1
            photoCluster = nil
            loadPhotoPointsIfNeeded()
        }
        .onChange(of: appState.showAtlasLensSelector) { _, visible in
            if !visible { lens = .combined }
        }
        .onChange(of: lens) { _, newValue in
            if let s = newValue.travelStatus { appState.currentStatus = s }
            Log.atlas.info("Atlas lens → \(newValue.rawValue, privacy: .public)")
        }
        .onChange(of: controlPage) { _, page in
            let name = page == 0 ? "maplight" : (page == 1 ? "lenses" : "modes")
            if page == 0 { refreshMaplight() }
            Log.atlas.info("Atlas control page → \(name, privacy: .public)")
            if page != 1 { pickingAtlasPlace = false }
        }
        .onChange(of: timeZoneMode) { _, enabled in
            if enabled {
                parksMode = false
                // Time zones work on the same live MapKit surface as the flight planner.
                // Preserve the user's globe/flat choice instead of forcing a flat map.
                if let previous = preTimeZoneBaseMapStyle {
                    baseMapStyle = previous
                    preTimeZoneBaseMapStyle = nil
                }
                pickingAtlasPlace = false
                withAnimation(.snappy) { mapManipulated = false }
            } else {
                if !parksMode {
                    if let previous = preTimeZoneBaseMapStyle { baseMapStyle = previous }
                    preTimeZoneBaseMapStyle = nil
                }
                timeZoneQuery = ""
                timeZoneAllEntries = []
                timeZoneLoading = false
                showTimeZoneBrowser = false
            }
            Log.atlas.info("Atlas time-zone mode -> \(enabled, privacy: .public)")
        }
        .onChange(of: parksMode) { _, enabled in
            if enabled {
                timeZoneMode = false
                if preTimeZoneBaseMapStyle == nil { preTimeZoneBaseMapStyle = baseMapStyle }
                baseMapStyle = .standard
                pickingAtlasPlace = false
                prepareParkPinsIfNeeded()
                withAnimation(.snappy) { mapManipulated = false }
            } else {
                if !timeZoneMode, let previous = preTimeZoneBaseMapStyle {
                    baseMapStyle = previous
                    preTimeZoneBaseMapStyle = nil
                }
                selectedPark = nil
                showParksBrowser = false
            }
            Log.atlas.info("Atlas parks mode -> \(enabled, privacy: .public)")
        })
        let observed = AnyView(lifecycle
        .onChange(of: pickingAtlasPlace) { _, picking in
            if !picking {
                atlasPlace = nil
                atlasPlaceChoices = nil
                atlasPlaceLookupToken = nil
                resolvingAtlasPlace = false
            }
            Log.atlas.info("Atlas place picker \(picking ? "enabled" : "disabled", privacy: .public)")
        }
        .onChange(of: appState.maplightRadius) { _, _ in refreshMaplight() }
        .onChange(of: appState.maplightGenerationID) { _, _ in refreshMaplight() }
        .onChange(of: appState.maplightRequestToken) { _, _ in controlPage = 0; refreshMaplight() }
        .onChange(of: appState.timeZoneRequestToken) { _, _ in
            controlPage = 2
            timeZoneMode = true
        }
        .onChange(of: appState.parksRequestToken) { _, _ in
            controlPage = 2
            parksMode = true
        }
        .onChange(of: appState.pendingAtlasRadius) { _, request in
            guard request != nil else { return }
            if request?.id == restoredRadiusID { restoredRadiusID = nil; return }
            controlPage = 1
            timeZoneMode = false
            parksMode = false
            showRadiusPlaces = true
            withAnimation(.snappy) { mapManipulated = false }
        }
        .onChange(of: appState.showPlaceSearch, initial: true) { _, requested in
            guard requested else { return }
            appState.showPlaceSearch = false
            showAtlasSearch = true
        }
        .onChange(of: appState.recordRequestToken, initial: true) { _, request in
            // A command can select Atlas before this lazily created tab observes it.
            // Consume the pending request once, including its first appearance.
            guard request > 0 else { return }
            appState.recordRequestToken = 0
            Log.atlas.info("Atlas presenting pending record request")
            showRecord = true
        }
        .onChange(of: maplightRefreshSignature) { _, _ in refreshMaplight() }
        .onReceive(NotificationCenter.default.publisher(for: .maplightDidChange)) { _ in refreshMaplight() }
        .onChange(of: appState.atlasGranularity) { _, granularity in
            Log.atlas.info("Atlas granularity → \(granularity.rawValue, privacy: .public)")
        }
        .onChange(of: mapMode) { _, mode in
            Log.atlas.info("Atlas map mode → \(mode.rawValue, privacy: .public)")
        })
        return observed
        // Keep the current camera and Reset available while changing map appearance.
        .onChange(of: baseMapStyle) { _, style in
            Log.atlas.info("Atlas base map style → \(style.rawValue, privacy: .public)")
        }
        .onChange(of: politicalBoundaries) { _, enabled in
            recordFilter(enabled ? "boundaries.on" : "boundaries.off")
            Log.atlas.info("Atlas political boundaries → \(enabled, privacy: .public)")
        }
        .onAppear {
            if liveLocationEnabled {
                ensureLiveLocationAccess().refreshAuthorization()
            }
        }
        .onChange(of: liveLocationAccess?.authorizationStatus) { _, status in
            if liveLocationEnabled, (status == .denied || status == .restricted) {
                showLiveLocationSettings = true
            }
        }
        // A soft tick when the summary tray collapses/expands so the manipulation feels physical.
        .mapsakeSensoryFeedback(.impact(weight: .light), trigger: summaryExpanded)
        .mapsakeSensoryFeedback(.selection, trigger: baseMapStyle)
        .mapsakeSensoryFeedback(.selection, trigger: politicalBoundaries)
        .mapsakeSensoryFeedback(.selection, trigger: controlPage)
        .mapsakeSensoryFeedback(.selection, trigger: timeZoneMode)
        .alert("No city found", isPresented: $atlasPlaceLookupFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try zooming in and tapping a city or town on land.")
        }
        .alert("Location access is off", isPresented: $showLiveLocationSettings) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("Not now", role: .cancel) { liveLocationEnabled = false }
        } message: {
            Text("Allow location access to show your live blue dot on the Atlas. Mapsake never saves this location to your travel history.")
        }
    }

    private struct TimeZoneClockTaskKey: Hashable {
        let enabled: Bool
        let marksRevision: UInt
    }

    private func handleAtlasAppear() {
        mapResourceMode = max(mapResourceMode, AtlasProcessResourceState.shared.mode)
        // Mirror the global lens (unless we're showing the Atlas-only combined view).
        if let status = lens.travelStatus, status != appState.currentStatus {
            lens = Lens(appState.currentStatus)
        }
        if appState.maplightRequestToken > 0 { controlPage = 0 }
        refreshMaplight()
    }

    private func suspendMapSurfaceForScene() {
        guard mapSurfacePresented else { return }
        mapSurfacePresented = false
        Log.atlas.debug("Atlas map surface released for scene inactivity")
    }

    private func requestMapResourceModeRebuild(_ requestedMode: AtlasResourceMode) {
        let currentMode = mapResourceMode
        let promotedMode = AtlasProcessResourceState.shared.promote(to: requestedMode)
        guard promotedMode > currentMode else { return }
        let shouldReplace = AtlasMapSurfaceReplacementPolicy.shouldReplaceForResourcePromotion(
            current: currentMode, requested: promotedMode,
            isPresented: mapSurfacePresented)
        mapResourceMode = promotedMode
        if shouldReplace {
            replaceMapSurfaceAfterRelease(reason: "photo-library resource promotion")
        } else {
            PerfStore.shared.markEvent(
                "atlasResourceModePromotedWhileUnmounted", value: Double(promotedMode.rawValue))
        }
    }

    private func replaceMapSurfaceAfterRelease(reason: String) {
        guard mapSurfacePresented else { return }
        mapSurfacePresented = false
        PerfStore.shared.markEvent("atlasSurfaceRetirementStarted")
        Log.atlas.info("Atlas surface retiring before \(reason, privacy: .public)")
    }

    private var mapSurfaceMountRequest: AtlasMapSurfaceMountRequest {
        AtlasMapSurfaceMountRequest(
            isSelected: isSelected, isActive: isActive,
            isPresented: mapSurfacePresented, generation: mapSurfaceGeneration)
    }

    private func mountMapSurfaceIfNeeded(_ request: AtlasMapSurfaceMountRequest) async {
        Log.atlas.info("Atlas mount request selected=\(request.isSelected) active=\(request.isActive) presented=\(request.isPresented) generation=\(request.generation) sceneActive=\(isSceneActive) applicationActive=\(UIApplication.shared.applicationState == .active)")
        guard request.shouldMount else { return }
        do {
            try await Task.sleep(for: .seconds(AtlasMapSurfaceReplacementPolicy.remountDelaySeconds))
        } catch {
            Log.atlas.info("Atlas mount request cancelled (generation \(request.generation))")
            return
        }
        guard !Task.isCancelled,
              AtlasMapSurfaceLifecyclePolicy.shouldCompleteDelayedRebuild(
                isSelected: request.isSelected, isActive: request.isActive,
                mapSurfacePresented: mapSurfacePresented,
                currentGeneration: mapSurfaceGeneration,
                retiringGeneration: request.generation)
        else {
            Log.atlas.info("Atlas mount request superseded presented=\(mapSurfacePresented) currentGeneration=\(mapSurfaceGeneration) requestedGeneration=\(request.generation)")
            return
        }
        mapSurfaceGeneration &+= 1
        mapSurfacePresented = true
        PerfStore.shared.markEvent("atlasSurfaceReplacementMounted")
        Log.atlas.info("Atlas replacement mounted (generation \(mapSurfaceGeneration))")
    }

    private struct TimeZoneCityTaskKey: Hashable {
        let enabled: Bool
        let showAll: Bool
        let query: String
    }

    private func loadTimeZoneCatalogIfNeeded() async {
        guard isTimeZoneMode, timeZoneShowAllPlaces else {
            timeZoneLoading = false
            timeZoneAllEntries = []
            return
        }
        timeZoneLoading = true
        let needle = timeZoneQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let localeIdentifier = locale.identifier
        if !needle.isEmpty {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
        }
        let rows = await Task.detached(priority: .userInitiated) {
            if needle.isEmpty {
                GazetteerService.shared.significantClockCities(
                    limit: AtlasTimeZoneEngine.maximumMapCityPins)
            } else {
                AtlasTimeZoneEngine.searchCatalog(
                    needle, localeIdentifier: localeIdentifier)
            }
        }.value
        guard !Task.isCancelled else { return }
        timeZoneAllEntries = WorldClockEngine.entries(from: rows)
        if !timeZoneAllEntries.contains(where: { $0.id == timeZoneSelectedCityID }) {
            timeZoneSelectedCityID = timeZoneAllEntries.first?.id
        }
        timeZoneLoading = false
    }

    private func acknowledgePhotoExclusions() {
        guard !acknowledgingPhotoExclusions else { return }
        let knownIDs = photoExclusionLibraryIDs
        guard !knownIDs.isEmpty else { return }
        acknowledgingPhotoExclusions = true
        Task {
            defer { acknowledgingPhotoExclusions = false }
            do {
                let saved = try await Task.detached(priority: .utility) {
                    try PhotoExclusionAcknowledgementStore.acknowledge(libraryIDs: knownIDs)
                }.value
                let currentIDs = excludedPhotoPlaces.reduce(into: Set<String>()) { $0.formUnion($1.photoIDs) }
                showPhotoExclusionNotice = saved.shouldShow(excludedIDs: currentIDs)
                if !showPhotoExclusionNotice { photoExclusionLibraryIDs = [] }
                showExcludedPhotoPlaces = false
            } catch {
                Log.atlas.error("Could not save excluded-photo acknowledgement: \(error.localizedDescription, privacy: .public)")
                photoExclusionError = error.localizedDescription
            }
        }
    }

    private var photoExclusionNotice: some View {
        Button { showExcludedPhotoPlaces = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                let photoCount = excludedPhotoPlaces.reduce(0) { $0 + $1.photoCount }
                Text(photoCount == 1
                     ? String(localized: "1 photo is in an excluded map area")
                     : String(localized: "\(photoCount) photos are in excluded map areas"))
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("Review")
                    .font(.footnote.weight(.semibold))
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(.orange.opacity(0.55), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("atlas.photoExclusions.review")
    }

    @ViewBuilder
    private var atlasControls: some View {
        if controlPage == 1 && appState.showAtlasLensSelector {
            AtlasLensPicker(selection: $lens).padding(.horizontal, 1)
        }
    }

    private var currentSavedView: AtlasSavedView {
        AtlasSavedView(lens: lens.rawValue, page: controlPage, metric: mapMode.rawValue,
            baseMap: baseMapStyle.rawValue, granularity: appState.atlasGranularity.rawValue,
            timeZones: timeZoneMode, parks: parksMode, allParks: parksShowAll,
            allClockCities: timeZoneShowAllPlaces, clockQuery: timeZoneQuery,
            photoPins: appState.showPhotoPins, photoBubbles: photoBubbleMode,
            photoRoutes: appState.showPhotoRoutes, movementRoutes: appState.showMovementRoutes,
            labels: appState.mapLabelMode.rawValue, regionFlags: appState.showStateFlags,
            fill: appState.atlasFillStyle.rawValue, politicalBoundaries: politicalBoundaries,
            camera: cameraSnapshot.camera.flatMap { try? JSONEncoder().encode($0) } ?? savedCameraData,
            radius: activeRadius, showsRadiusPlaces: showRadiusPlaces, clockOffset: timeZoneSelectedOffset)
    }

    private func restoreSavedView(_ view: AtlasSavedView) {
        showSavedViews = false
        lens = Lens(rawValue: view.lens) ?? .combined
        controlPage = (0...2).contains(view.page) ? view.page : 1
        mapMode = MapMode(rawValue: view.metric) ?? .photos
        baseMapStyle = AtlasBaseMapStyle(rawValue: view.baseMap) ?? .globe
        appState.atlasGranularity = AtlasGranularity(rawValue: view.granularity) ?? .countries
        preTimeZoneBaseMapStyle = nil
        timeZoneMode = view.timeZones; parksMode = view.parks
        parksShowAll = view.allParks; timeZoneShowAllPlaces = view.allClockCities; timeZoneQuery = view.clockQuery
        appState.showPhotoPins = view.photoPins && !view.photoBubbles; photoBubbleMode = view.photoBubbles
        appState.showPhotoRoutes = view.photoRoutes; appState.showMovementRoutes = view.movementRoutes
        appState.mapLabelMode = MapLabelMode(rawValue: view.labels) ?? .none
        appState.showStateFlags = view.regionFlags; appState.atlasFillStyle = AtlasFillStyle(rawValue: view.fill) ?? .fill
        politicalBoundaries = view.politicalBoundaries
        searchFocusCoordinate = nil
        restoredRadiusID = view.radius?.id
        appState.pendingAtlasRadius = view.radius.flatMap { $0.isValid ? $0 : nil }
        showRadiusPlaces = view.showsRadiusPlaces ?? true; timeZoneSelectedOffset = view.clockOffset
        // Keep the requested camera in live state as well as scene storage. Scene storage can
        // publish later than this presentation update, so it cannot be the sole camera intent.
        let camera = view.camera.flatMap { try? JSONDecoder().decode(AtlasCameraState.self, from: $0) }
            .flatMap { $0.isValid ? $0 : nil }
        savedCameraData = view.camera; suspendedCamera = camera; mapManipulated = camera != nil
        restoredCameraToken &+= 1
        Log.atlas.info("Applied saved Atlas presentation without changing travel records")
    }

    private var granularityPicker: some View {
        AtlasGranularityPicker(selection: Binding(
            get: { appState.atlasGranularity }, set: { appState.atlasGranularity = $0 }),
            pickingPlace: $pickingAtlasPlace)
    }

    private var savedViewsButton: some View {
        Button { showSavedViews = true } label: {
            Label("Saved views", systemImage: "bookmark").labelStyle(.iconOnly)
                .frame(width: 44, height: 44).background(.regularMaterial, in: Circle())
        }.help("Saved views").accessibilityIdentifier("atlas.savedViews")
    }

    private var filtersButton: some View {
        Button { showMapFilters = true } label: {
            Label("Filters", systemImage: "line.3.horizontal.decrease")
                .font(.subheadline.weight(.semibold)).fixedSize()
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(.regularMaterial, in: Capsule())
                .overlay(alignment: .topTrailing) {
                    if hasAtlasFilters {
                        Circle().fill(appState.accent).frame(width: 8, height: 8)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Map filters").help("Map filters")
        .accessibilityIdentifier("atlas.filters")
    }

    private var hasAtlasFilters: Bool {
        lens != .combined || controlPage != 1 || isSpecialMapMode || activeRadius != nil
            || photoBubbleMode || appState.showPhotoPins || appState.showPhotoRoutes
            || (appState.movementEnabled && appState.showMovementRoutes) || politicalBoundaries
    }

    private var atlasActionRow: some View {
        HStack(spacing: 10) {
            if mapManipulated { resetButton }
            Spacer(minLength: 0)
            savedViewsButton
            filtersButton
        }.padding(.horizontal, 20)
    }

    /// Closed Duo: Filters, Saved views and Reset as one column in the free space of the trailing
    /// system rail, between the status items and the tabs. Hidden in every other layout.
    private var trailingRailControls: some View {
        // Detection uses the canvas's safe-area measurement. Placement uses window coordinates,
        // because the status items and tab rail are fixed to the window, while banners can move
        // the app's safe area. Empty space passes touches to the map.
        Color.clear
            .allowsHitTesting(false)
            .ignoresSafeArea()
            .overlay(alignment: .topLeading) {
                if !appState.atlasScreenshotMode, let center = trailingRailCenter {
                    VStack(spacing: AtlasTrailingRail.spacing) {
                        railButton("Filters", symbol: "line.3.horizontal.decrease", marked: hasAtlasFilters) {
                            showMapFilters = true
                        }
                        .accessibilityLabel("Map filters").help("Map filters")
                        .accessibilityIdentifier("atlas.filters")
                        railButton("Saved views", symbol: "bookmark") { showSavedViews = true }
                            .help("Saved views").accessibilityIdentifier("atlas.savedViews")
                        if mapManipulated {
                            railButton("Reset", symbol: "arrow.counterclockwise") { resetAtlasCamera() }
                                .help("Reset").accessibilityIdentifier("atlas.reset")
                                .mapsakeSensoryFeedback(.impact(weight: .light), trigger: mapResetToken)
                                .transition(.opacity.combined(with: .scale(scale: 0.8)))
                        }
                    }
                    .frame(height: AtlasTrailingRail.columnHeight, alignment: .top)
                    .animation(.snappy, value: mapManipulated)
                    .position(center)
                }
            }
            .onGeometryChange(for: AtlasRailMeasurement.self) { proxy in
                AtlasRailMeasurement(
                    available: AtlasTrailingRail.isAvailable(size: proxy.size, insets: proxy.safeAreaInsets),
                    origin: proxy.frame(in: .global).origin)
            } action: { measurement in
                let window = Self.keyWindowSize
                trailingRailCenter = measurement.available
                    ? window.map { AtlasTrailingRail.localCenter(origin: measurement.origin, window: $0) } : nil
                Log.atlas.debug("Atlas trailing rail controls \(self.trailingRailCenter == nil ? "off" : "on", privacy: .public)")
            }
    }

    /// The scene window the status items and tab rail are laid out against.
    private static var keyWindowSize: CGSize? {
        #if canImport(UIKit)
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.bounds.size }.first
        #else
        nil
        #endif
    }

    private func railButton(_ title: LocalizedStringKey, symbol: String, marked: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).labelStyle(.iconOnly)
                .font(.headline)
                .frame(width: AtlasTrailingRail.buttonSize, height: AtlasTrailingRail.buttonSize)
                .background(.regularMaterial, in: Circle())
                .overlay(alignment: .topTrailing) {
                    if marked { Circle().fill(appState.accent).frame(width: 8, height: 8) }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.pressable)
    }

    private var mapFilterSheet: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Lens.allCases) { value in
                        Button {
                            timeZoneMode = false; parksMode = false; controlPage = 1
                            lens = value
                            recordFilter("lens.\(value.rawValue)")
                            Log.atlas.info("Atlas filter lens selected: \(value.rawValue, privacy: .public)")
                        } label: {
                            filterChoice(value.localizedTitle, icon: value.icon, selected: !isSpecialMapMode && controlPage == 1 && lens == value)
                        }
                        .accessibilityAddTraits(!isSpecialMapMode && controlPage == 1 && lens == value ? .isSelected : [])
                        .accessibilityIdentifier("atlas.filter.lens.\(value.rawValue)")
                    }
                } header: { Text("Travel lens") } footer: {
                    Text("Choose the places to show on your travel map.")
                }
                Section("Map view") {
                    mapFilterRow("Default", description: "Your places, colored by travel lens.", icon: "globe.americas", page: 1)
                    mapFilterRow("Maplight", description: "See the ground you have explored.", icon: "sparkles", page: 0)
                    mapFilterRow("Photos", description: "Color countries by the photos taken there.", icon: "photo.stack", page: 2, mode: .photos)
                    mapFilterRow("Recency", description: "See where your most recent travels took you.", icon: "calendar", page: 2, mode: .recency)
                    mapFilterRow("Time spent", description: "Color countries by how long you stayed.", icon: "clock", page: 2, mode: .time)
                    Button { selectSpecialMap(timeZones: true) } label: {
                        filterChoice("Time Zones", icon: "clock.badge", selected: timeZoneMode)
                    }
                    .accessibilityAddTraits(timeZoneMode ? .isSelected : [])
                    .accessibilityIdentifier("atlas.timeZone.toggle")
                    Button { selectSpecialMap(timeZones: false) } label: {
                        filterChoice("Parks & Heritage", icon: "leaf", selected: parksMode)
                    }
                    .accessibilityAddTraits(parksMode ? .isSelected : [])
                    .accessibilityIdentifier("atlas.parks.toggle")
                }
                mapLayerFilters
                if !isMaplight {
                    Section("Map mode") {
                        Picker("Map mode", selection: $baseMapStyle) {
                            ForEach(AtlasBaseMapStyle.allCases) { style in
                                Label(style.title, systemImage: style.systemImage).tag(style)
                            }
                        }.disabled(isParksMode).accessibilityIdentifier("atlas.baseMap")
                        if isParksMode || baseMapStyle == .standard {
                            Toggle("Political boundaries", isOn: $politicalBoundaries)
                                .accessibilityIdentifier("atlas.politicalBoundaries")
                        }
                    }
                }
                if let radius = activeRadius {
                    Section("Radius") {
                        Text(radius.centerName)
                        Toggle("Show places", isOn: $showRadiusPlaces)
                        Button("Clear radius") { appState.pendingAtlasRadius = nil; showRadiusPlaces = true }
                    }
                }
                Section {
                    Button("Clear filters", action: clearAtlasFilters)
                        .accessibilityIdentifier("atlas.filters.clear")
                }
            }
            .accessibilityIdentifier("atlas.filters.list")
            .navigationTitle("Map filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("Done") { showMapFilters = false }.accessibilityIdentifier("atlas.filters.done")
            } }
        }
        .presentationDetents([.large])
    }

    private var mapLayerFilters: some View {
        Section {
            if appState.movementEnabled {
                Toggle("Movement", isOn: Binding(get: { appState.showMovementRoutes },
                    set: { recordFilter($0 ? "movement.on" : "movement.off"); appState.showMovementRoutes = $0 }))
                    .accessibilityIdentifier("atlas.movement.toggle")
            }
            Toggle("Photo pins", isOn: Binding(get: { appState.showPhotoPins },
                set: { recordFilter($0 ? "pins.on" : "pins.off"); appState.showPhotoPins = $0; if $0 { photoBubbleMode = false } }))
                .accessibilityIdentifier("atlas.photoPins.toggle")
            NavigationLink { ImportedRoutesView() } label: {
                Label("Imported Routes", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
            }.accessibilityIdentifier("atlas.importedRoutes")
            Toggle("Photo Routes", isOn: Binding(get: { appState.showPhotoRoutes },
                set: { recordFilter($0 ? "routes.on" : "routes.off"); appState.showPhotoRoutes = $0 }))
                .accessibilityIdentifier("atlas.photoRoutes.toggle")
            Toggle("Photo memories", isOn: Binding(get: { photoBubbleMode },
                set: { recordFilter($0 ? "memories.on" : "memories.off"); photoBubbleMode = $0; if $0 { appState.showPhotoPins = false } }))
                .accessibilityIdentifier("atlas.photoMemories.toggle")
        } header: { Text("Layers") } footer: {
            if isMaplight || isSpecialMapMode {
                Text("These layers appear in Default, Photos, Recency and Time spent views.")
            }
        }
    }

    private func focusImportedRoute() {
        guard let id = appState.importedRouteFocusID,
              let loaded = importedRoutes.routes.first(where: { $0.id == id }), !loaded.paths.isEmpty else { return }
        let bounds = loaded.paths.flatMap(\.bounds)
        let minLat = bounds.map(\.latitude).min()!, maxLat = bounds.map(\.latitude).max()!
        // Center using a circular longitude mean so date-line crossings fit the nearby ocean.
        let radians = bounds.map { $0.longitude * .pi / 180 }
        let longitude = atan2(radians.reduce(0) { $0 + sin($1) }, radians.reduce(0) { $0 + cos($1) }) * 180 / .pi
        let center = GPXPoint(latitude: (minLat + maxLat) / 2, longitude: longitude)
        let radius = bounds.map { GPXDocument.distance(center, GPXPoint(latitude: $0.latitude, longitude: $0.longitude)) }.max() ?? 1000
        timeZoneMode = false; parksMode = false; controlPage = 1
        appState.pendingAtlasRadius = nil; showRadiusPlaces = true
        showMapFilters = false; showRecord = false
        searchFocusCoordinate = CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude)
        searchFocusDistance = max(2000, radius * 3)
        searchFocusToken &+= 1
        appState.importedRouteFocusID = nil
        Log.atlas.info("Focused imported route")
    }

    private func filterChoice(_ title: LocalizedStringKey, icon: String, selected: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).foregroundStyle(appState.accent).frame(width: 28)
            Text(title).foregroundStyle(.primary)
            Spacer()
            if selected { Image(systemName: "checkmark").foregroundStyle(appState.accent) }
        }.frame(minHeight: 36).contentShape(Rectangle())
    }

    // Only fixed choices, never a search string, place or coordinate.
    private func recordFilter(_ choice: String) {
        PerfStore.shared.markEvent("atlas.filter." + choice, value: PerformanceMonitor.memoryFootprintMB())
    }

    private func selectSpecialMap(timeZones: Bool) {
        recordFilter(timeZones ? (timeZoneMode ? "default" : "timeZones") : (parksMode ? "default" : "parks"))
        pickingAtlasPlace = false
        // Disable the outgoing overlay first so its observer restores the previous base map.
        if (timeZones && timeZoneMode) || (!timeZones && parksMode) {
            timeZoneMode = false; parksMode = false; controlPage = 1
        } else {
            parksMode = !timeZones
            timeZoneMode = timeZones
        }
        showMapFilters = false
        Log.atlas.info("Atlas information view selected: timeZones=\(timeZones)")
    }

    private func clearAtlasFilters() {
        recordFilter("clear")
        timeZoneMode = false; parksMode = false
        controlPage = 1; lens = .combined; mapMode = .photos; pickingAtlasPlace = false
        appState.pendingAtlasRadius = nil; showRadiusPlaces = true
        photoBubbleMode = false; appState.showPhotoPins = false
        appState.showPhotoRoutes = false; appState.showMovementRoutes = false
        politicalBoundaries = false
        Log.atlas.info("Cleared Atlas presentation filters without changing travel records")
    }

    private func mapFilterRow(_ title: LocalizedStringKey, description: LocalizedStringKey,
                              icon: String, page: Int, mode: MapMode? = nil) -> some View {
        let selected = !isSpecialMapMode && controlPage == page && (mode == nil || mode == mapMode)
        return Button {
            timeZoneMode = false; parksMode = false
            recordFilter(mode?.rawValue ?? (page == 0 ? "maplight" : "default"))
            if let mode { mapMode = mode }
            controlPage = page
            showMapFilters = false
            Log.atlas.info("Atlas filter selected: \(page)")
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title3).foregroundStyle(appState.accent).frame(width: 28)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    Text(description).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(appState.accent) }
            }.padding(.vertical, 6).contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("atlas.filter.\(mode?.rawValue ?? String(page))")
    }

    @ViewBuilder
    private func summaryTray(_ heat: HeatData?) -> some View {
        if controlPage == 0 {
            MaplightSummaryTray(
                snapshot: maplightSnapshot,
                source: insightSource,
                onHistory: { showMaplightHistory = true },
                onSettings: { showMaplightSettings = true })
        } else if controlPage == 2 {
            ModeLegend(mode: mapMode, headline: heat?.headline ?? "", swatches: heat?.swatches ?? [])
        } else if isCombined {
            CombinedTray(
                visited: appState.countedCount(marks.countryCodes(status: .visited)),
                lived: appState.countedCount(marks.countryCodes(status: .lived)),
                next: appState.countedCount(marks.countryCodes(status: .next)),
                total: appState.countedCount(combinedReached),
                worldPercent: appState.worldPercent(combinedReached),
                visitedColor: appState.accent(for: .visited),
                livedColor: appState.accent(for: .lived),
                nextColor: appState.accent(for: .next),
                onSelect: { status in placesTarget = PlacesTarget(kind: .country, status: status) }
            )
        } else if let s = current {
            SummaryTray(
                status: s, accent: appState.accent(for: s),
                countries: appState.countedCount(filled),
                worldPercent: appState.worldPercent(filled),
                regions: marks.count(kind: .region, status: s),
                cities: marks.count(kind: .city, status: s),
                airports: marks.count(kind: .airport, status: s),
                onSelect: { kind in placesTarget = PlacesTarget(kind: kind, status: s) }
            )
        }
    }

    private var brandHeader: some View {
        let shadowColor = (colorScheme == .dark ? Color.black : Color.white).opacity(0.5)
        // The brand title is verbatim so it always reads "Mapsake" in every language.
        // The trailing dot picks up the active lens accent (a nod to the logo).
        // Maplight deliberately keeps a dark fog/satellite treatment in both appearances, so the
        // brand must not inherit light-mode black while it floats directly over the globe.
        let title = Text(verbatim: "Mapsake").foregroundColor(isMaplight ? .white : .primary)
            + Text(verbatim: ".").foregroundColor(appState.accent)
        return title
            .lineLimit(1).minimumScaleFactor(0.7)
            .font(.system(.title2, design: .rounded).weight(.bold))
            .layoutPriority(-1)
            .shadow(color: shadowColor, radius: 6)
        .padding(.leading, 20)
        .padding(.top, 8)
        .accessibilityLabel(Text(verbatim: "Mapsake"))
    }

    private var parksHeader: some View {
        HStack(spacing: 10) {
            Label("Parks & Heritage", systemImage: "leaf.fill")
                .font(.headline)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                parksShowAll.toggle()
            } label: {
                Image(systemName: parksShowAll ? "eye.fill" : "checkmark.seal.fill")
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel(parksShowAll ? "Show visited parks" : "Show all parks")
            .accessibilityValue(parksShowAll ? "All" : "Visited")
            .accessibilityIdentifier("atlas.parks.showAll")
            Button {
                showParksBrowser = true
            } label: {
                Image(systemName: "list.bullet")
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel("Browse parks and monuments")
            .accessibilityIdentifier("atlas.parks.browse")
        }
        .padding(.leading, 14)
        .padding(.vertical, 6)
        .padding(.trailing, 8)
        .background(.regularMaterial, in: Capsule())
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .overlay(alignment: .bottomLeading) {
            if !FeaturedDestinationBoundaryStore.attribution.isEmpty {
                Group {
                    if let url = FeaturedDestinationBoundaryStore.licenseURL {
                        Link(destination: url) {
                            Text(verbatim: FeaturedDestinationBoundaryStore.attribution)
                        }
                    } else {
                        Text(verbatim: FeaturedDestinationBoundaryStore.attribution)
                    }
                }
                    .font(.system(size: 8))
                    .foregroundStyle(.secondary)
                    .offset(x: 24, y: 11)
                    .accessibilityLabel("Park boundary data from OpenStreetMap contributors")
            }
        }
    }

    /// What a tap on the map opens, presented in a sheet as the same `PlaceStoryView` the
    /// "Your places" list pushes (a marked region, else the country you touched).
    enum AtlasTap: Identifiable {
        case place(GazetteerPlace, status: TravelStatus, preferredID: UUID? = nil)
        case country(iso: String, status: TravelStatus, isMarked: Bool)
        var id: String {
            switch self {
            case .place(let place, let status, let preferredID): "p-\(place.id)-\(status.rawValue)-\(preferredID?.uuidString ?? "canonical")"
            case .country(let iso, let s, let isMarked):
                "c-\(iso)-\(s.rawValue)-\(isMarked)"
            }
        }
    }

    /// Resolve a tapped coordinate to the finest marked place there and open its story: a marked
    /// admin-1 region if the state geometry is loaded and you've marked it, otherwise the country.
    /// Opening an unmarked place never creates a mark; the story offers explicit status actions.
    private func handleMapTap(_ coord: CLLocationCoordinate2D, choiceRadiusKm: CLLocationDistance) {
        guard !isSpecialMapMode else { return }
        if pickingAtlasPlace {
            resolveAtlasPlace(at: coord, choiceRadiusKm: choiceRadiusKm)
            return
        }
        let store = CountryGeometryStore.shared
        store.loadAnchorsIfNeeded()   // cheap; enables the country bounds fast-path
        if isMaplight {
            maplightDetail = nearestMaplightOrigin(to: coord)
            return
        }
        // City mode only opens its visible markers. Blank-map taps do nothing rather than opening a
        // country that is not highlighted.
        if controlPage == 1, appState.atlasGranularity == .cities { return }
        // The data page and Countries mode color whole countries. Regions mode resolves to a marked
        // region first, matching the visible geography.
        if controlPage == 1, appState.atlasGranularity == .regions,
           let code = store.regionContaining(coord) {
            let regionMarks = marks.marks.filter { $0.gazetteerID == code && $0.kind == .region }
            if let m = regionMarks.first(where: { $0.statusRaw == appState.currentStatus.rawValue }) ?? regionMarks.first {
                Log.atlas.info("Map tap resolved to region \(code, privacy: .public)")
                atlasTap = .place(CanonicalPlaceResolver.place(for: m) ?? GazetteerPlace(from: m), status: m.status, preferredID: m.id); return
            }
            if let place = GazetteerService.shared.region(code: code) {
                atlasTap = .place(place, status: appState.currentStatus)
                Log.atlas.info("Map tap opened unmarked region \(code, privacy: .public)")
                return
            }
        }
        if let iso = CountryAttributionResolver.countryISO2(
            lat: coord.latitude,
            lon: coord.longitude
        ).map(normalizedISO2(_:)) {
            handleCountryTap(iso)
        }
    }

    private func handleCountryTap(_ iso: String) {
        guard !isSpecialMapMode else { return }
        let selection = AtlasCountrySelection.resolve(
            iso: iso,
            preferredStatus: appState.currentStatus,
            markedCountries: Dictionary(uniqueKeysWithValues: TravelStatus.allCases.map {
                ($0, marks.countryCodes(status: $0))
            })
        )
        Log.atlas.info("Atlas opened country \(selection.iso, privacy: .public), marked=\(selection.isMarked, privacy: .public)")
        atlasTap = .country(
            iso: selection.iso, status: selection.status, isMarked: selection.isMarked)
    }

    private func handleCityTap(_ markID: UUID) {
        guard let mark = marks.marks.first(where: {
            $0.id == markID && [.city, .custom, .airport].contains($0.kind)
        }) else {
            Log.atlas.error("City annotation no longer matches a mark")
            return
        }
        if pickingAtlasPlace {
            atlasPlace = Self.contextualizedAtlasCity(GazetteerPlace(from: mark), locale: locale)
            Log.atlas.info("Atlas place picker selected marked city \(mark.name, privacy: .public)")
            return
        }
        Log.atlas.info("Map tap resolved to city \(mark.name, privacy: .public)")
        atlasTap = .place(CanonicalPlaceResolver.place(for: mark) ?? GazetteerPlace(from: mark), status: mark.status, preferredID: mark.id)
    }

    private func resolveAtlasPlace(
        at coordinate: CLLocationCoordinate2D,
        choiceRadiusKm: CLLocationDistance
    ) {
        guard !resolvingAtlasPlace else { return }
        let token = UUID()
        atlasPlaceLookupToken = token
        resolvingAtlasPlace = true
        let latitude = coordinate.latitude
        let longitude = coordinate.longitude
        let localeIdentifier = locale.identifier
        Log.atlas.info("Atlas place picker resolving tapped coordinate")
        Task {
            let choices = await Task.detached(priority: .userInitiated) {
                Self.atlasCities(
                    latitude: latitude,
                    longitude: longitude,
                    choiceRadiusKm: choiceRadiusKm,
                    localeIdentifier: localeIdentifier)
            }.value
            guard pickingAtlasPlace, atlasPlaceLookupToken == token else { return }
            resolvingAtlasPlace = false
            atlasPlaceLookupToken = nil
            if choices.count == 1, let place = choices.first?.place {
                Log.atlas.info("Atlas place picker resolved \(place.name, privacy: .public)")
                atlasPlace = place
            } else if choices.count > 1 {
                Log.atlas.info("Atlas place picker found \(choices.count, privacy: .public) nearby choices")
                atlasPlaceChoices = AtlasPlaceChoices(cities: choices)
            } else {
                Log.atlas.error("Atlas place picker could not resolve a city")
                atlasPlaceLookupFailed = true
            }
        }
    }

    nonisolated static func atlasCities(
        latitude: Double,
        longitude: Double,
        choiceRadiusKm: CLLocationDistance,
        localeIdentifier: String
    ) -> [NearbyGazetteerCity] {
        let store = CountryGeometryStore.shared
        store.loadIfNeeded()
        store.loadStatesIfNeeded()
        guard let attribution = CountryAttributionResolver.resolve(lat: latitude, lon: longitude) else {
            return []
        }
        let iso = normalizedISO2(attribution.iso2)
        let gazetteer = GazetteerService.shared
        let regionCode = attribution.regionCode ?? store.regionContaining(lat: latitude, lon: longitude)
            .flatMap { code in
                normalizedISO2(gazetteer.region(code: code)?.countryISO2 ?? "") == iso ? code : nil
            }
        let locale = Locale(identifier: localeIdentifier)
        let nearby = gazetteer.nearbyCities(
            lat: latitude,
            lon: longitude,
            withinKm: min(max(choiceRadiusKm, 1.5), 35),
            limit: 24)
        if !nearby.isEmpty {
            return nearby.sorted {
                let lhsMatches = normalizedISO2($0.place.countryISO2 ?? "") == iso
                let rhsMatches = normalizedISO2($1.place.countryISO2 ?? "") == iso
                if lhsMatches != rhsMatches { return lhsMatches }
                return $0.distanceKilometers < $1.distanceKilometers
            }.prefix(20).map {
                NearbyGazetteerCity(
                    place: contextualizedAtlasCity($0.place, locale: locale),
                    distanceKilometers: $0.distanceKilometers)
            }
        }
        let city = regionCode.flatMap {
            gazetteer.nearestCity(lat: latitude, lon: longitude, inRegion: $0)
        } ?? gazetteer.nearestCity(lat: latitude, lon: longitude, inCountry: iso)
        return city.map {
            [NearbyGazetteerCity(
                place: contextualizedAtlasCity($0, locale: locale),
                distanceKilometers: 0)]
        } ?? []
    }

    nonisolated private static func contextualizedAtlasCity(
        _ city: GazetteerPlace, locale: Locale
    ) -> GazetteerPlace {
        let gazetteer = GazetteerService.shared
        let region = city.regionCode.flatMap { gazetteer.region(code: $0)?.name }
        let country = city.countryISO2.flatMap {
            let iso = normalizedISO2($0)
            let gazetteerName = gazetteer.countryName(forISO2: iso)
            let localizedName = locale.localizedString(forRegionCode: iso)
            if locale.language.languageCode?.identifier == "en" {
                return gazetteerName ?? localizedName
            }
            return localizedName ?? gazetteerName
        }
        let subtitle = [region, country].compactMap { $0 }.joined(separator: ", ")
        return GazetteerPlace(
            rawID: city.rawID,
            kind: city.kind,
            name: city.name,
            subtitle: subtitle,
            countryISO2: city.countryISO2,
            regionCode: city.regionCode,
            continentCode: city.continentCode,
            latitude: city.latitude,
            longitude: city.longitude)
    }

    private func finishAtlasPlaceSelection() {
        atlasPlace = nil
        atlasPlaceChoices = nil
        atlasPlaceLookupToken = nil
        resolvingAtlasPlace = false
    }

    @ViewBuilder
    private func placesDestination(_ nav: PlacesNav) -> some View {
        switch nav {
        case .mark(let mark):
            PlaceStoryView(mark: mark, status: mark.status)
        case .country(let iso, let status):
            PlaceStoryView(countryISO2: iso, status: status)
        }
    }

    private func atlasTapSheet(_ tap: AtlasTap) -> some View {
        NavigationStack {
            Group {
                switch tap {
                case .place(let place, let status, let preferredID):
                    PlaceStoryView(place: place, status: status, preferredMarkID: preferredID)
                case .country(let iso, let status, _):
                    PlaceStoryView(countryISO2: iso, status: status)
                }
            }
            .navigationDestination(for: PlacesNav.self, destination: placesDestination)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { atlasTap = nil } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.semibold))
                    }
                    .accessibilityLabel("Close")
                }
            }
        }
        .environment(appState)
        .environment(marks)
    }

    private var maplightChunkSignature: String {
        maplightChunks
            .filter {
                $0.profileID == marks.profile?.id
                    && $0.generationID == appState.maplightGenerationID
            }
            .sorted { $0.id.uuidString < $1.id.uuidString }
            .map { "\($0.id.uuidString):\($0.updatedAt.timeIntervalSince1970)" }
            .joined(separator: "|")
    }

    private var maplightRefreshSignature: Int {
        var hash = Hasher()
        hash.combine(maplightChunkSignature)
        hash.combine(insightSource.rawValue)
        hash.combine(marks.revision)
        return hash.finalize()
    }

    private func refreshMaplight() {
        let generationID = appState.maplightGenerationID
        let radius = appState.maplightRadius
        // The normal Atlas never consumes Maplight origins. Building and assigning them during
        // Atlas.onAppear invalidates MapKit while it is compiling the first globe frame, which can
        // push launch presentation back by a full display frame. Derive origins and restore the
        // cached summary only when that page is actually open.
        guard isMaplight else { return }
        maplightSnapshot = MaplightSnapshotStore.load()
        let photoOrigins = marks.profile.map {
            MaplightRepository.origins(
                chunks: maplightChunks, profileID: $0.id, generationID: generationID)
        } ?? []
        let origins = MaplightInsightOrigins.selected(
            photoOrigins: photoOrigins, marks: marks.marks, source: insightSource)
        maplightOrigins = origins
        // Reuse the last derived snapshot for first paint and defer its year-by-year coverage
        // calculation until Maplight is visible. Eager calculation caused 60-215ms splash stalls.
        Task {
            let snapshot = await Task.detached(priority: .utility) {
                MaplightCoverageEngine.calculate(
                    origins: origins, generationID: generationID, radius: radius)
            }.value
            guard generationID == appState.maplightGenerationID,
                  radius == appState.maplightRadius else { return }
            maplightSnapshot = snapshot
            MaplightSnapshotStore.save(snapshot)
        }
    }

    private func replaceMaplightGeneration(rebuild: Bool) {
        guard let profileID = marks.profile?.id else { return }
        let generationID = UUID()
        appState.maplightGenerationID = generationID
        maplightOrigins = []
        maplightSnapshot = MaplightCoverageSnapshot(
            generationID: generationID, radius: appState.maplightRadius, cutoffDay: nil,
            landSquareKilometers: 0, earthLandPercent: 0, countries: [],
            continents: [:], originCount: 0, sourceBreakdown: [], timeline: [],
            generalizedCells: [], calculatedAt: .now)
        MaplightSnapshotStore.save(maplightSnapshot)
        AchievementUnlocks.clearMaplight()
        Task {
            if rebuild {
                _ = await MaplightRepository.discoverFromPhotoCache(
                    context: modelContext, profileID: profileID, generationID: generationID)
            }
            MaplightRepository.pruneInactiveGenerations(
                context: modelContext, profileID: profileID, keeping: generationID)
            refreshMaplight()
        }
    }

    private func nearestMaplightOrigin(to coordinate: CLLocationCoordinate2D) -> MaplightOrigin? {
        let target = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        return maplightOrigins
            .compactMap { origin -> (MaplightOrigin, CLLocationDistance)? in
                let center = origin.coordinate
                let distance = target.distance(from: CLLocation(
                    latitude: center.latitude, longitude: center.longitude))
                return distance <= appState.maplightRadius.kilometers * 1_000
                    ? (origin, distance) : nil
            }
            .min { $0.1 < $1.1 }?.0
    }

    private func localMetadata(for origin: MaplightOrigin) -> [PhotoMeta] {
        PhotoMetadataStore.sharedViewableSpots().compactMap { item in
            guard MaplightGeohash.encode(
                latitude: item.meta.lat, longitude: item.meta.lon, precision: 6
            ) == origin.geohash else { return nil }
            return item.meta
        }
    }

    private func presentLimitedPhotoPicker() {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first,
              let root = scene.windows.first(where: \.isKeyWindow)?.rootViewController else {
            openPhotoSettings()
            return
        }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: root)
    }

    private func openPhotoSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    /// Shown after the user pans/zooms: re-frames the map to the default globe view and resumes the
    /// idle rotation, so a zoomed-in view isn't immediately spun away from.
    private var resetButton: some View {
        Button {
            resetAtlasCamera()
        } label: {
            Label("Reset", systemImage: "arrow.counterclockwise")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(.pressable)
        .accessibilityIdentifier("atlas.reset")
        .mapsakeSensoryFeedback(.impact(weight: .light), trigger: mapResetToken)
    }

    /// Reset is shared by the header row and the closed Duo trailing rail.
    private func resetAtlasCamera() {
        // Reset is the newest camera intent. A search dismissal and this tap can be coalesced
        // into one SwiftUI update; clear and advance the pending focus first so MapKit cannot
        // apply an older search focus immediately after the reset camera.
        let wasSearchFocused = searchFocusCoordinate != nil
        searchFocusCoordinate = nil
        searchFocusToken &+= 1
        mapResetToken &+= 1
        suspendedCamera = nil; savedCameraData = nil
        withAnimation(.snappy) { mapManipulated = false }
        if AtlasSearchResetSurfacePolicy.shouldRebuild(hadSearchFocus: wasSearchFocused) {
            // A detailed search can leave MapKit's high-resolution tile graph resident after
            // returning to the world view. Tear down the searched surface first, then mount one
            // fresh world surface on a later run-loop turn. Stored marks/photos/trips are never
            // changed; the surface is reconstructed entirely from the same read-only snapshot.
            suspendedCamera = nil
            replaceMapSurfaceAfterRelease(reason: "search reset")
        }
    }

    private var atlasSearchButton: some View {
        Button { showAtlasNavigationSearch = true } label: {
            Image(systemName: "magnifyingglass")
                .font(.headline)
                .frame(width: 42, height: 42)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Search the Atlas").help("Search the Atlas")
        .accessibilityIdentifier("atlas.search")
        .padding(.top, 4)
    }

    @ViewBuilder
    private var radiusStatusBar: some View {
        if let radius = activeRadius {
            HStack(spacing: 10) {
                Image(systemName: "circle.dashed")
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 1) {
                    Text(radius.centerName).font(.caption.weight(.semibold)).lineLimit(1)
                    Text(Measurement(value: radius.radiusMeters, unit: UnitLength.meters)
                        .formatted(.measurement(width: .abbreviated, usage: .road)))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Show your places", isOn: $showRadiusPlaces)
                    .labelsHidden()
                    .accessibilityLabel("Show your places")
                Button {
                    appState.pendingAtlasRadius = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close radius")
            }
            .padding(.horizontal, 13).padding(.vertical, 9)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            .accessibilityIdentifier("atlas.radius.status")
        }
    }

    private func applyAtlasSearch(_ selection: AtlasSearchSelection) {
        searchFocusCoordinate = selection.coordinate
        searchFocusDistance = selection.cameraDistance
        searchFocusToken &+= 1
        if let id = selection.featuredDestinationID,
           FeaturedDestinationCatalog.destinations.contains(where: { $0.id == id }) {
            controlPage = 2
            timeZoneMode = false
            parksMode = true
            parksShowAll = true
        }
        withAnimation(.snappy) { mapManipulated = true }
        if let place = selection.place, [.airport, .city, .region, .country].contains(place.kind) {
            let statuses = marks.statuses(for: place)
            let preferred = appState.currentStatus
            let status = statuses.contains(preferred) ? preferred : (statuses.first ?? preferred)
            atlasTap = .place(place, status: status)
            Log.atlas.info("Atlas search opened \(place.kind.rawValue, privacy: .public) \(place.rawID, privacy: .public)")
        }
    }

    /// Opens the Record surface (add / import places) as a sheet — it no longer has its own tab.
    private var movementButton: some View {
        Button { movementDiscovered = true; showMovement = true } label: {
            Image(systemName: "figure.walk")
                .font(.headline).frame(width: 42, height: 42)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(alignment: .topTrailing) {
                    if !movementDiscovered {
                        Circle().fill(appState.accent).frame(width: 8, height: 8)
                            .overlay(Circle().stroke(.background, lineWidth: 2))
                            .accessibilityHidden(true)
                    }
                }
        }.buttonStyle(.pressable).padding(.top, 4)
            .accessibilityLabel("Movement").help("Movement")
            .accessibilityIdentifier("atlas.movementButton")
            .tourAnchor(.movement)
    }

    private var recordButton: some View {
        Button { showRecord = true } label: {
            if marks.marks.isEmpty {
                ViewThatFits(in: .horizontal) {
                    Label("Start your map", systemImage: "plus.circle.fill")
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 14)
                    Image(systemName: "plus.circle.fill").frame(width: 42)
                }
                .font(.subheadline.bold())
                .frame(height: 42)
                .foregroundStyle(Theme.controlForeground)
                .background(Theme.controlTint, in: Capsule())
                .shadow(color: Theme.controlTint.opacity(0.45), radius: 12)
            } else {
                AdaptiveToolbarLabel("Record", symbol: "list.bullet.rectangle.fill")
                    .font(.headline).padding(.horizontal, 6)
                    .background(.ultraThinMaterial, in: Capsule())
            }
        }
        .buttonStyle(.pressable)
        .mapsakeSensoryFeedback(.impact(weight: .medium), trigger: showRecord)
        .accessibilityLabel(marks.marks.isEmpty ? "Start your map" : "Record places")
        .accessibilityIdentifier("atlas.recordButton")
        .accessibilityAction(named: "Draw areas or routes") { showDrawPlaces = true }
        .contextMenu {
            Button { showRecord = true } label: {
                Label("Record", systemImage: "list.bullet.rectangle.fill")
            }
            Button { showDrawPlaces = true } label: {
                Label("Draw areas or routes", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
            }
        }
        .padding(.top, 4)
    }

    private var liveLocationButton: some View {
        Button {
            if liveLocationEnabled {
                liveLocationEnabled = false
                return
            }
            let access = ensureLiveLocationAccess()
            access.refreshAuthorization()
            switch access.authorizationStatus {
            case .notDetermined:
                liveLocationEnabled = true
                access.requestWhenInUseAuthorization()
            case .authorizedAlways, .authorizedWhenInUse:
                liveLocationEnabled = true
            case .denied, .restricted:
                showLiveLocationSettings = true
            @unknown default:
                showLiveLocationSettings = true
            }
        } label: {
            Image(systemName: liveLocationEnabled ? "location.fill" : "location")
                .font(.headline)
                .frame(width: 42, height: 42)
                .background(.ultraThinMaterial, in: Circle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.pressable)
        .mapsakeSensoryFeedback(.selection, trigger: liveLocationEnabled)
        .accessibilityLabel(liveLocationEnabled ? "Hide live location" : "Show live location")
        .accessibilityValue(liveLocationEnabled ? "On" : "Off")
        .accessibilityIdentifier("atlas.liveLocation.toggle")
    }

    private func ensureLiveLocationAccess() -> AtlasLiveLocationAccess {
        if let liveLocationAccess { return liveLocationAccess }
        let access = AtlasLiveLocationAccess()
        liveLocationAccess = access
        return access
    }
}

// MARK: - Photo pin popup

/// A tapped photo pin's asset ids + the place name shown in the popup title ("Kyiv, Ukraine: N").
struct PhotoPinCluster: Identifiable {
    let id: String
    let ids: [String]
    let placeName: String

    init(ids: [String], placeName: String) {
        let unique = Array(Set(ids)).sorted()
        id = PhotoBubbleSelectionPolicy.identity(assetIDs: unique)
        self.ids = unique
        self.placeName = placeName
    }

    /// Reverse-geocode a coordinate to a "City, Country" label (best-effort; empty if unknown).
    @MainActor static func placeName(for coord: CLLocationCoordinate2D) -> String {
        let gaz = GazetteerService.shared
        let city = gaz.nearestCity(lat: coord.latitude, lon: coord.longitude)
        let country = city?.countryISO2.map { PlaceNameLocalization.countryName(iso2: $0) }
        switch (city?.name, country) {
        case let (c?, n?): return "\(c), \(n)"
        case let (c?, nil): return c
        case let (nil, n?): return n
        default: return ""
        }
    }
}

// MARK: - Lens picker (4 segments incl. combined)

private struct AtlasLensPicker: View {
    @Binding var selection: AtlasView.Lens
    @Environment(AppState.self) private var appState

    @Namespace private var pill

    var body: some View {
        HStack(spacing: 5) {
            ForEach(AtlasView.Lens.allCases) { lens in
                let isSelected = lens == selection
                let accent = lens.travelStatus.map { appState.accent(for: $0) } ?? Color.primary
                Button {
                    withAnimation(.snappy) { selection = lens }
                } label: {
                    Label(lens.localizedTitle, systemImage: lens.icon)
                        .labelStyle(.titleAndIcon)
                        .imageScale(.small)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.55)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9).padding(.horizontal, 2)
                        .foregroundStyle(isSelected ? accent : Color.secondary)
                        .background {
                            // The selected pill slides between segments instead of popping.
                            if isSelected {
                                Capsule().fill(accent.opacity(0.18))
                                    .overlay(Capsule().strokeBorder(accent.opacity(0.6), lineWidth: 1))
                                    .matchedGeometryEffect(id: "lenspill", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("atlas.lens.\(lens.rawValue)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(6)
        .background(.ultraThinMaterial, in: Capsule())
        .mapsakeSensoryFeedback(.selection, trigger: selection)
    }
}

// MARK: - Atlas granularity picker

private struct AtlasGranularityPicker: View {
    @Binding var selection: AtlasGranularity
    @Binding var pickingPlace: Bool
    @Environment(AppState.self) private var appState
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 5) {
            ForEach(AtlasGranularity.allCases) { granularity in
                let isSelected = granularity == selection && !pickingPlace
                Button {
                    withAnimation(.snappy) {
                        pickingPlace = false
                        selection = granularity
                    }
                } label: {
                    Label(granularity.label, systemImage: granularity.icon)
                        .labelStyle(.titleAndIcon)
                        .imageScale(.small)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .foregroundStyle(isSelected ? appState.accent : Color.secondary)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(appState.accent.opacity(0.18))
                                    .overlay(Capsule().strokeBorder(appState.accent.opacity(0.6), lineWidth: 1))
                                    .matchedGeometryEffect(id: "granularitypill", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("atlas.granularity.\(granularity.rawValue)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            Button {
                withAnimation(.snappy) { pickingPlace.toggle() }
            } label: {
                Label("Add", systemImage: "mappin.and.ellipse")
                    .labelStyle(.titleAndIcon)
                    .imageScale(.small)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .foregroundStyle(pickingPlace ? appState.accent : Color.secondary)
                    .background {
                        if pickingPlace {
                            Capsule()
                                .fill(appState.accent.opacity(0.18))
                                .overlay(Capsule().strokeBorder(appState.accent.opacity(0.6), lineWidth: 1))
                                .matchedGeometryEffect(id: "granularitypill", in: pill)
                        }
                    }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Pick a place on the Atlas")
            .accessibilityIdentifier("atlas.pickPlace")
            .accessibilityAddTraits(pickingPlace ? .isSelected : [])
        }
        .padding(5)
        .background(.ultraThinMaterial, in: Capsule())
        .mapsakeSensoryFeedback(.selection, trigger: selection)
        .mapsakeSensoryFeedback(.selection, trigger: pickingPlace)
    }
}

private struct AtlasPlacePickerPrompt: View {
    let resolving: Bool
    let onSearch: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if resolving {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "hand.tap.fill")
            }
            Text("Tap the map to choose a city or town.")
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("atlas.placePickerPrompt")
            Spacer(minLength: 0)
            Button(action: onSearch) {
                Image(systemName: "magnifyingglass")
                    .font(.headline)
                    .frame(width: 34, height: 34)
                    .background(.thinMaterial, in: Circle())
            }
            .accessibilityLabel("Search for a place")
            .accessibilityIdentifier("atlas.searchPlace")
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(.ultraThinMaterial, in: Capsule())
    }
}

private struct AtlasPlaceChoices: Identifiable {
    let id = UUID()
    let cities: [NearbyGazetteerCity]
}

private struct AtlasPlaceChoiceView: View {
    @Environment(\.dismiss) private var dismiss
    let choices: [NearbyGazetteerCity]
    @State private var query = ""

    private var filteredChoices: [NearbyGazetteerCity] {
        let needle = query.folding(
            options: [.diacriticInsensitive, .caseInsensitive],
            locale: .current
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return choices }
        return choices.filter {
            "\($0.place.name) \($0.place.subtitle)".folding(
                options: [.diacriticInsensitive, .caseInsensitive],
                locale: .current
            ).contains(needle)
        }
    }

    var body: some View {
        List(filteredChoices) { choice in
            NavigationLink(value: choice) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(choice.place.localizedName)
                            .font(.headline)
                        if !choice.place.localizedSubtitle.isEmpty {
                            Text(choice.place.localizedSubtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    Text(
                        Measurement(
                            value: choice.distanceKilometers,
                            unit: UnitLength.kilometers),
                        format: .measurement(width: .abbreviated, usage: .road)
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 3)
            }
            .accessibilityIdentifier("atlas.placeChoice.\(choice.place.rawID)")
        }
        .accessibilityIdentifier("atlas.placeChoices")
        .navigationTitle("Which place did you mean?")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search nearby places")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.semibold))
                }
                .accessibilityLabel("Close")
            }
        }
    }
}

// MARK: - Data-mode picker (page 2) + page dots

/// The second page of the swipeable control: pick how the map shades countries by data.
private struct AtlasModePicker: View {
    @Binding var selection: AtlasView.MapMode
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 5) {
            ForEach(AtlasView.MapMode.allCases) { mode in
                let isSelected = mode == selection
                let accent = mode.accent
                Button {
                    withAnimation(.snappy) { selection = mode }
                } label: {
                    Label(mode.localizedTitle, systemImage: mode.icon)
                        .labelStyle(.titleAndIcon)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9).padding(.horizontal, 4)
                        .foregroundStyle(isSelected ? accent : Color.secondary)
                        .background {
                            if isSelected {
                                Capsule().fill(accent.opacity(0.18))
                                    .overlay(Capsule().strokeBorder(accent.opacity(0.6), lineWidth: 1))
                                    .matchedGeometryEffect(id: "modepill", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .background(.ultraThinMaterial, in: Capsule())
        .mapsakeSensoryFeedback(.selection, trigger: selection)
    }
}

private struct AtlasSwipeEdgeCue: View {
    enum Direction { case left, right }
    let direction: Direction
    let targetPage: Int
    let action: () -> Void

    private var targetLabel: LocalizedStringKey {
        switch targetPage {
        case 0: "Show Maplight"
        case 2: "Show data maps"
        default: "Show travel lenses"
        }
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: direction == .left ? "chevron.left" : "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(width: 25, height: 34)
                .background(Color.black.opacity(0.48), in: Capsule())
                .shadow(color: .white.opacity(0.55), radius: 7)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(targetLabel)
        .accessibilityIdentifier(
            direction == .left ? "atlas.controlCue.left" : "atlas.controlCue.right")
    }
}

// MARK: - Data-mode legend (page 2 tray)

/// The page-2 tray: the active mode + a one-line headline, with a DISCRETE legend — one swatch per
/// highlighted country, in the exact color it's drawn on the map, sorted low -> high. To stay legible
/// for heavy users, more than `maxSwatches` are downsampled across the sorted set.
private struct ModeLegend: View {
    let mode: AtlasView.MapMode
    let headline: String
    let swatches: [Color]

    private static let maxSwatches = 28

    /// At most `maxSwatches` blocks, sampled evenly across the sorted colors so the ends are kept.
    private var shown: [Color] {
        guard swatches.count > Self.maxSwatches else { return swatches }
        let n = Self.maxSwatches
        return (0..<n).map { swatches[Int(Double($0) / Double(n - 1) * Double(swatches.count - 1))] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(mode.localizedTitle, systemImage: mode.icon)
                    .font(.headline).foregroundStyle(mode.accent)
                Spacer()
                Text(headline)
                    .font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            if !shown.isEmpty {
                VStack(spacing: 5) {
                    HStack(spacing: 1.5) {
                        ForEach(Array(shown.enumerated()), id: \.offset) { _, c in
                            Rectangle().fill(c)
                        }
                    }
                    .frame(height: 12)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    HStack {
                        Text(mode.lowLabel)
                        Spacer()
                        Text(mode.highLabel)
                    }
                    .font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                Text("Nothing to show here yet. Import photos or add visit dates, and your countries will shade in.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card()
    }
}

// MARK: - Summary trays

private struct SummaryTray: View {
    let status: TravelStatus
    let accent: Color
    let countries: Int
    let worldPercent: Int
    let regions: Int
    let cities: Int
    let airports: Int
    var onSelect: (PlaceKind) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(status.localizedTitle, systemImage: status.systemImage)
                    .font(.headline)
                    .foregroundStyle(accent)
                Spacer()
                Text("\(worldPercent)% of the world")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 0) {
                statButton(countries, String(localized: "Countries"), .country)
                    .accessibilityIdentifier("atlas.statsChip")
                cellDivider
                statButton(regions, String(localized: "Regions"), .region)
                cellDivider
                statButton(cities, String(localized: "Cities"), .city)
                cellDivider
                statButton(airports, String(localized: "Airports"), .airport)
            }
        }
        .card()
    }

    private func statButton(_ value: Int, _ label: String, _ kind: PlaceKind) -> some View {
        Button { onSelect(kind) } label: {
            StatCell(value: value, label: label, color: .primary, tappable: true)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(Text(String(localized: "\(value) \(label), view list")))
    }

    private var cellDivider: some View {
        Divider().frame(height: 28).overlay(Theme.hairline)
    }
}

private struct CombinedTray: View {
    let visited: Int
    let lived: Int
    let next: Int
    let total: Int
    let worldPercent: Int
    let visitedColor: Color
    let livedColor: Color
    let nextColor: Color
    var onSelect: (TravelStatus) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 0) {
                statButton(visited, String(localized: "Visited"), .visited, visitedColor)
                divider
                statButton(lived, String(localized: "Lived"), .lived, livedColor)
                divider
                statButton(next, String(localized: "Next"), .next, nextColor)
            }
            Text("\(total) countries · \(worldPercent)%")
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityIdentifier("atlas.summary.total")
        }
        .card()
    }

    private func statButton(_ value: Int, _ label: String, _ status: TravelStatus, _ color: Color) -> some View {
        Button { onSelect(status) } label: {
            StatCell(value: value, label: label, color: color, tappable: true)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(Text(String(localized: "\(value) \(label), view countries")))
    }

    private var divider: some View {
        Divider().frame(height: 28).overlay(Theme.hairline)
    }
}

private struct StatCell: View {
    let value: Int
    let label: String
    var color: Color = .primary
    var tappable: Bool = false

    var body: some View {
        VStack(spacing: 3) {
            Text("\(value)")
                .font(.title2.weight(.bold))
                .foregroundStyle(color)
                .contentTransition(.numericText())
            HStack(spacing: 2) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                if tappable {
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct AtlasPhotoExclusionReviewView: View {
    @Environment(\.dismiss) private var dismiss
    let issues: [AtlasPhotoExclusionIssue]
    let acknowledging: Bool
    @Binding var error: String?
    let onAcknowledge: () -> Void
    let onInclude: (AtlasPhotoExclusionIssue) -> Void

    var body: some View {
        List {
            Section {
                ForEach(issues) { issue in
                    HStack(spacing: 12) {
                        Image(systemName: issue.kind.systemImage)
                            .frame(width: 28, height: 28)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(issue.name).font(.headline)
                            Text(issue.photoCount == 1
                                 ? String(localized: "1 qualifying photo")
                                 : String(localized: "\(issue.photoCount) qualifying photos"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Include") { onInclude(issue) }
                            .buttonStyle(.borderedProminent)
                            .foregroundStyle(Theme.controlForeground)
                            .tint(Theme.controlTint)
                            .accessibilityIdentifier("atlas.photoExclusions.include.\(issue.key)")
                    }
                    .padding(.vertical, 4)
                }
            } footer: {
                Text("These photos pass your photo filters, but their country or region is in Never Include. Including an area rebuilds only photo-derived map results. Your photos and manually added places are not changed.")
            }
            Section {
                Button(action: onAcknowledge) {
                    HStack {
                        Label("Acknowledge these photos", systemImage: "checkmark.circle")
                        Spacer()
                        if acknowledging { ProgressView() }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(acknowledging)
                .accessibilityIdentifier("atlas.photoExclusions.acknowledge")
            } footer: {
                Text("The warning returns only when newly added photos are excluded. Your photos and Never Include settings stay unchanged.")
            }
        }
        .navigationTitle("Photos not on map")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Could not save acknowledgement", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) {
            Button("OK", role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
    }
}

#Preview {
    AtlasView()
        .environment(AppState())
        .environment(MarkController())
        .preferredColorScheme(.dark)
}
