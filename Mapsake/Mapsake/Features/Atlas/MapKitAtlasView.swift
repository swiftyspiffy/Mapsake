//
//  MapKitAtlasView.swift
//  Mapsake
//
//  The Atlas globe + flat map, rebuilt on MapKit so it streams Apple's satellite imagery at every
//  zoom: a 3D globe (with stars) when zoomed out, real street/terrain detail when zoomed in. Marked
//  countries / regions are drawn as MKMultiPolygon overlays on top of the real Earth, either as
//  translucent fills or glowing outlines. This single view REPLACES the SceneKit GlobeView and the
//  interactive WorldMapCanvas for the live Atlas and a friend's map (with MapKit, globe and flat map
//  are the same surface at different zoom). Offscreen / share surfaces keep the procedural globe.
//

import SwiftUI
import MapKit
import CoreLocation
import UIKit
import Photos
import OSLog

/// An MKMultiPolygon that carries the lens color it should be drawn in, so the delegate's
/// `rendererFor` can fill / stroke it without a side table.
final class ColoredMultiPolygon: MKMultiPolygon {
    var fillUIColor: UIColor = .clear
    /// Asset-catalog identifier used to clip a flat flag into this geometry. Nil keeps the
    /// longstanding lens-only renderer. This is display metadata and never reaches MarksStore.
    var boundaryFlagCode: String?
    var boundaryFlagIsRegion = false
}

/// Draws one scalable flag across the full geographic bounds, clipped to every polygon and hole,
/// then reapplies the user's lens as a translucent tint and glow. The SVG remains vector-backed in
/// the asset catalog, so a close zoom does not expose a low-resolution bitmap.
final class FlagFilledMultiPolygonRenderer: MKMultiPolygonRenderer {
    let flagImage: UIImage
    private let flagCGImage: CGImage?
    private var drawingPath: CGPath?
    private let styleLock = NSLock()
    private var storedLensColor: UIColor
    private var storedAtlasStyle: AtlasFillStyle
    var lensColor: UIColor {
        get { styleLock.withLock { storedLensColor } }
        set { styleLock.withLock { storedLensColor = newValue } }
    }
    var atlasStyle: AtlasFillStyle {
        get { styleLock.withLock { storedAtlasStyle } }
        set { styleLock.withLock { storedAtlasStyle = newValue } }
    }

    init(overlay: ColoredMultiPolygon, flagImage: UIImage, style: AtlasFillStyle) {
        self.flagImage = flagImage
        flagCGImage = flagImage.cgImage
        storedLensColor = overlay.fillUIColor
        storedAtlasStyle = style
        // `init(multiPolygon:)` is a convenience initializer. Calling it from a subclass routes
        // back through the subclass's unavailable inherited `init(overlay:)` implementation and
        // traps at runtime. Initialize the MapKit renderer through its designated initializer.
        super.init(overlay: overlay)
        // MapKit draws tiles concurrently. Never replace its shared path inside draw(): another
        // tile can be reading/releasing that path at the same time. Geometry is immutable for
        // this overlay, so prepare and retain an immutable copy before publishing the renderer.
        super.createPath()
        drawingPath = path?.copy()
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard let path = drawingPath, let cgImage = flagCGImage else {
            super.draw(mapRect, zoomScale: zoomScale, in: context)
            return
        }
        // The main-thread lens/style controls can change during a background tile draw. Capture
        // one safely retained value snapshot, then keep the expensive drawing fully parallel.
        let (lensColor, atlasStyle) = styleLock.withLock { (storedLensColor, storedAtlasStyle) }
        let components = AtlasBoundaryFlagStyle.components(
            presentation: .boundary, flagAvailable: true, lensColor: lensColor)
        let bounds = rect(for: overlay.boundingMapRect)

        context.saveGState()
        context.addPath(path)
        context.clip(using: .evenOdd)
        context.setAlpha(components.flagAlpha)
        context.interpolationQuality = .high
        // UIKit and Core Graphics use opposite vertical image coordinates.
        context.translateBy(x: bounds.minX, y: bounds.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(cgImage, in: CGRect(origin: .zero, size: bounds.size))
        context.restoreGState()

        context.saveGState()
        context.addPath(path)
        context.setFillColor(lensColor.withAlphaComponent(components.lensAlpha).cgColor)
        context.fillPath(using: .evenOdd)
        context.restoreGState()

        context.saveGState()
        context.addPath(path)
        let stroke = lensColor.cgColor.alpha > 0.001
            ? lensColor : UIColor.label.withAlphaComponent(0.52)
        context.setStrokeColor(stroke.cgColor)
        context.setLineWidth(components.strokeWidth / max(zoomScale, 0.000_001))
        if atlasStyle == .outline, lensColor.cgColor.alpha > 0.001 {
            context.setShadow(
                offset: .zero, blur: 3.5 / max(zoomScale, 0.000_001),
                color: lensColor.withAlphaComponent(0.72).cgColor)
        }
        context.strokePath()
        context.restoreGState()
    }
}

/// A single world-wide stroke overlay used by the 2D map's Political Boundaries option. Keeping
/// every country in one overlay avoids 200+ extra MapKit overlay objects and makes toggling cheap.
final class PoliticalBordersOverlay: MKMultiPolygon {}

/// One display-only IANA zone. Geometry is cached for the lifetime of the map while its fill color
/// changes in place as local hours advance.
final class TimeZoneMultiPolygon: MKMultiPolygon {
    var timeZoneID = ""
    var memberSignature = 0
    var fillUIColor: UIColor = .clear
}

/// One bounded, visible leg of the read-only Photo Routes layer. Each overlay contains only two
/// points, which keeps direction rendering and viewport diffs cheap even for a large photo index.
final class MovementAtlasOverlay: MKPolyline { var routeKey = "" }

final class PhotoRouteOverlay: MKPolyline {
    var routeKey = ""
    var tint: UIColor = .systemBlue
    var routeStyle = PhotoRouteStyle.default
}

final class PhotoRouteLabelAnnotation: MKPointAnnotation {
    var routeKey = ""
    var text = ""
    var tint: UIColor = .systemBlue
}

final class PhotoRouteRenderer: MKGradientPolylineRenderer {
    override init(overlay: any MKOverlay) {
        super.init(overlay: overlay)
        guard let route = overlay as? PhotoRouteOverlay else { return }
        let low = route.routeStyle.directionShading
            ? route.tint.withAlphaComponent(0.28) : route.tint.withAlphaComponent(0.92)
        setColors([low, route.tint.withAlphaComponent(0.96)], locations: [0, 1])
        lineWidth = route.routeStyle.lineWidth
        lineCap = .round
        lineJoin = .round
        switch route.routeStyle.lineStyle {
        case .solid: lineDashPattern = nil
        case .dashed: lineDashPattern = [10, 7]
        case .dotted: lineDashPattern = [2, 6]
        }
    }

    convenience init(route: PhotoRouteOverlay) {
        self.init(overlay: route)
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        super.draw(mapRect, zoomScale: zoomScale, in: context)
        // MKGradientPolylineRenderer's initializer can internally dispatch through init(overlay:).
        // Derive our display-only metadata from the overlay instead of storing an uninitialized
        // subclass property, which previously trapped as soon as MapKit requested a renderer.
        guard let route = overlay as? PhotoRouteOverlay,
              route.routeStyle.arrowStyle != .none, polyline.pointCount >= 2 else { return }
        let points = polyline.points()
        let start = point(for: points[polyline.pointCount - 2])
        let end = point(for: points[polyline.pointCount - 1])
        let dx = end.x - start.x, dy = end.y - start.y
        let length = hypot(dx, dy)
        let minimum = 22 / max(zoomScale, 0.000_001)
        guard length > minimum else { return }
        let angle = atan2(dy, dx)
        let size = 9 / max(zoomScale, 0.000_001)
        let wing = CGFloat.pi * 0.78
        let left = CGPoint(
            x: end.x + cos(angle + wing) * size,
            y: end.y + sin(angle + wing) * size)
        let right = CGPoint(
            x: end.x + cos(angle - wing) * size,
            y: end.y + sin(angle - wing) * size)

        context.saveGState()
        context.setStrokeColor(route.tint.cgColor)
        context.setFillColor(route.tint.cgColor)
        context.setLineWidth(max(1.5, route.routeStyle.lineWidth) / max(zoomScale, 0.000_001))
        context.setLineCap(.round)
        context.beginPath()
        context.move(to: left)
        context.addLine(to: end)
        context.addLine(to: right)
        if route.routeStyle.arrowStyle == .arrowhead {
            context.closePath()
            context.drawPath(using: .fillStroke)
        } else {
            context.strokePath()
        }
        context.restoreGState()
    }
}

enum AtlasBaseMapStyle: String, CaseIterable, Identifiable {
    case globe
    case standard

    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .globe: "Globe"
        case .standard: "2D Map"
        }
    }
    var systemImage: String {
        switch self {
        case .globe: "globe.americas.fill"
        case .standard: "map"
        }
    }
}

/// A home / friend pin annotation, carrying its pre-rendered teardrop image and the vertical
/// offset that lands the tip on the coordinate.
final class PinAnnotation: MKPointAnnotation {
    var image: UIImage?
    var centerOffsetY: CGFloat = 0
}

/// A photo location: an asset id + where it was taken. Pins are drawn from these and a tapped pin
/// reports the asset ids of the photos clustered around it.
struct PhotoSpot: Identifiable, @unchecked Sendable {
    let id: String                       // photo asset id (bare local, or "immich:<id>")
    let coordinate: CLLocationCoordinate2D
    let date: Date?
}

/// A marked city rendered by the Atlas. `markID` opens the exact source record, while `id` is the
/// cross-lens place identity used to keep combined-mode annotations stable.
struct MarkedCityPin: Identifiable {
    let id: String
    let markID: UUID
    let coordinate: CLLocationCoordinate2D
    let name: String
    let kind: PlaceKind
    let tint: UIColor
    var symbol: String? = nil
    var assetSymbol: String? = nil
}

/// Read-only World Clock city rendered in Atlas Time Zones. It intentionally carries no PlaceMark
/// UUID, so selecting an offline-catalog city can never enter an edit or persistence flow.
struct AtlasClockCityPin: Identifiable {
    let id: String
    let coordinate: CLLocationCoordinate2D
    let name: String
    let selected: Bool
}

/// Tappable city annotation. Nearby city annotations share a clustering identifier so MapKit can
/// adapt their density to the current zoom.
final class CityAnnotation: MKPointAnnotation {
    var markID = UUID()
    var tint: UIColor = .systemBlue
}

final class ClockCityAnnotation: MKPointAnnotation {
    var cityID = ""
    var selected = false
}

final class TimeZoneSliceAnnotation: MKPointAnnotation {
    var offsetMinutes = 0
    var timeText = ""
    var offsetText = ""
}

/// Fitting the same close cluster can leave its markers clustered on a short viewport.
/// A further tap must keep zooming in, rather than returning to the same fitted extent.
enum AtlasClusterZoomPolicy {
    static func repeatedFitDistance(currentWidth: Double, fittedWidth: Double,
                                    currentDistance: Double) -> Double? {
        guard currentWidth.isFinite, fittedWidth.isFinite, currentDistance.isFinite,
              currentWidth > 0, fittedWidth > 0, currentDistance > 0,
              fittedWidth >= currentWidth * 0.95 else { return nil }
        return min(currentDistance, max(100, currentDistance * 0.5))
    }
}

/// MapKit can temporarily report a zero-sized `MKMarkerAnnotationView` even while its marker layer
/// is visible. Never expose that zero rect to VoiceOver or UI event synthesis: keep the target
/// centered on the annotation and at least as large as Apple's standard interactive target.
enum CityMarkerAccessibilityPolicy {
    static let minimumTargetSize: CGFloat = 44

    static func targetBounds(for bounds: CGRect, hitSlop: CGFloat) -> CGRect {
        var target = bounds.insetBy(dx: -hitSlop, dy: -hitSlop)
        if target.width < minimumTargetSize {
            target.origin.x = bounds.midX - minimumTargetSize / 2
            target.size.width = minimumTargetSize
        }
        if target.height < minimumTargetSize {
            target.origin.y = bounds.midY - minimumTargetSize / 2
            target.size.height = minimumTargetSize
        }
        return target
    }

    static func activationPoint(for screenFrame: CGRect) -> CGPoint {
        CGPoint(x: screenFrame.midX, y: screenFrame.midY)
    }
}

enum CityMarkerHitPolicy {
    /// A map marker's coordinate sits at the tip, below the visible glyph. Accept a nearby map tap
    /// as a marker tap when MapKit's private marker subview cannot be resolved reliably.
    static let proximityRadius: CGFloat = 56
    static let visualCenterOffsetY: CGFloat = 18

    static func proximityDistance(markerPoint: CGPoint, tapPoint: CGPoint) -> CGFloat {
        hypot(markerPoint.x - tapPoint.x,
              markerPoint.y - visualCenterOffsetY - tapPoint.y)
    }
}

enum AtlasMapAccessibilityPolicy {
    static func elementsHidden(isActive: Bool, covered: Bool) -> Bool {
        !isActive || covered
    }
}

enum AtlasRenderMeasurementPolicy {
    static func shouldBegin(
        interactive: Bool, surfaceActive: Bool,
        mapVisible: Bool, initialContentApplied: Bool,
        userInitiatedVisibleReset: Bool = false
    ) -> Bool {
        interactive && mapVisible && initialContentApplied
            && (surfaceActive || userInitiatedVisibleReset)
    }
}

struct AtlasCameraState: Equatable, Codable {
    let latitude: CLLocationDegrees
    let longitude: CLLocationDegrees
    let distance: CLLocationDistance
    let pitch: CGFloat
    let heading: CLLocationDirection

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
    var isValid: Bool {
        latitude.isFinite && longitude.isFinite && distance.isFinite && pitch.isFinite && heading.isFinite
            && (-90...90).contains(latitude) && (-180...180).contains(longitude)
            && distance > 0 && (0...90).contains(pitch)
    }

    init(camera: MKMapCamera) {
        latitude = camera.centerCoordinate.latitude
        longitude = camera.centerCoordinate.longitude
        distance = camera.centerCoordinateDistance
        pitch = camera.pitch
        heading = camera.heading
    }
}

/// MapKit can retain a large satellite-tile working set when connectivity is degraded without
/// immediately producing an iOS memory warning. Downshift only the reloadable base-map presentation
/// before that working set threatens the process; saved places, overlays, search results, and the
/// user's selected Atlas style remain untouched. Reopening Atlas naturally retries the chosen style.
enum AtlasResourceMode: Int, Comparable, Sendable {
    case normal
    case reduced
    case critical

    static func < (lhs: AtlasResourceMode, rhs: AtlasResourceMode) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Process-lifetime presentation state for the one interactive Atlas. A SwiftUI tab recreation
/// must not retry a renderer that already crossed the same memory or thermal limit. This contains
/// no user data and intentionally resets only when the process exits.
@MainActor
final class AtlasProcessResourceState {
    static let shared = AtlasProcessResourceState()
    private(set) var mode: AtlasResourceMode = .normal

    @discardableResult
    func promote(to requested: AtlasResourceMode) -> AtlasResourceMode {
        mode = max(mode, requested)
        return mode
    }
}

enum AtlasMemoryPressurePolicy {
    // Shed optional labels/artwork and slow ambient motion before a large renderer spike.
    // The owner sequences any required replacement without changing the selected projection.
    static let residentLimitMB = 280.0
    static let criticalResidentLimitMB = 360.0

    static func recommendedMode(
        residentMB: Double, current: AtlasResourceMode,
        thermal: ProcessInfo.ThermalState,
        interactive: Bool, surfaceActive: Bool
    ) -> AtlasResourceMode {
        guard interactive, surfaceActive else { return current }
        let requested: AtlasResourceMode
        if residentMB >= criticalResidentLimitMB || thermal == .serious || thermal == .critical {
            requested = .critical
        } else if residentMB >= residentLimitMB {
            requested = .reduced
        } else {
            requested = .normal
        }
        return max(current, requested)
    }

    static func shouldConstrain(
        residentMB: Double, alreadyConstrained: Bool,
        interactive: Bool, surfaceActive: Bool
    ) -> Bool {
        interactive && surfaceActive && !alreadyConstrained && residentMB >= residentLimitMB
    }

}

/// Select a cheaper reloadable map presentation before a very large photo library makes MapKit,
/// its metadata projection, and decoded bubble artwork compete for the same memory headroom.
/// This affects only the current process presentation; the user's chosen Globe/2D setting and
/// every saved travel record remain unchanged.
enum AtlasPhotoLibraryResourcePolicy {
    nonisolated static let reducedSourceCount = 20_000
    static let criticalSourceCount = 60_000

    static func recommendedMode(
        sourceCount: Int, current: AtlasResourceMode
    ) -> AtlasResourceMode {
        let requested: AtlasResourceMode
        if sourceCount >= criticalSourceCount {
            requested = .critical
        } else if sourceCount >= reducedSourceCount {
            requested = .reduced
        } else {
            requested = .normal
        }
        return max(current, requested)
    }
}

/// The concrete MapKit presentation selected for an Atlas surface. Keep this typed and observable
/// so UI verification can distinguish a rendered globe from a flat map instead of merely waiting
/// for any MapKit frame.
enum AtlasMapConfigurationKind: String, Equatable {
    case flatStandard
    case realisticHybridGlobe
    case realisticImageryGlobe

    var rendersGlobe: Bool { self != .flatStandard }
}

/// Maps the user's projection choice to a MapKit configuration. Resource pressure may remove
/// optional labels, buildings, and POIs, but must never substitute a flat map for a globe selected
/// by the user. The projection choice is a visible contract, not an expendable cache detail.
enum AtlasMapConfigurationPolicy {
    static func kind(
        baseMapStyle: AtlasBaseMapStyle,
        showDetailLabels: Bool,
        resourceMode: AtlasResourceMode,
        interactive: Bool
    ) -> AtlasMapConfigurationKind {
        _ = interactive
        guard baseMapStyle == .globe else { return .flatStandard }
        if resourceMode != .normal { return .realisticImageryGlobe }
        return showDetailLabels ? .realisticHybridGlobe : .realisticImageryGlobe
    }

    /// Compatibility entry point retained for tests and decorative callers that only need the
    /// original two-level policy. Critical escalation is selected through `resourceMode:`.
    static func kind(
        baseMapStyle: AtlasBaseMapStyle,
        showDetailLabels: Bool,
        memoryConstrained: Bool,
        interactive: Bool
    ) -> AtlasMapConfigurationKind {
        kind(
            baseMapStyle: baseMapStyle, showDetailLabels: showDetailLabels,
            resourceMode: memoryConstrained ? .reduced : .normal,
            interactive: interactive)
    }

    /// A resource-tier promotion adjusts optional work on the mounted map and is intentionally not
    /// an input here. Assigning a new `preferredConfiguration` while MapKit still owns the previous
    /// terrain graph caused the measured 929 MB Photo Memories spike.
    static func requiresReplacement(
        appliedBaseMapStyle: AtlasBaseMapStyle?,
        appliedDetailLabels: Bool?,
        requestedBaseMapStyle: AtlasBaseMapStyle,
        requestedDetailLabels: Bool
    ) -> Bool {
        appliedBaseMapStyle != requestedBaseMapStyle
            || appliedDetailLabels != requestedDetailLabels
    }
}

/// Ambient camera motion is optional work. Preserve it at full cadence in the ordinary Atlas,
/// reduce tile churn after the first resource promotion, and keep a very low cadence at critical
/// pressure so an enabled user preference remains visibly honored.
enum AtlasAutoRotationPressurePolicy {
    static func framesPerSecond(base: Int, resourceMode: AtlasResourceMode) -> Int {
        switch resourceMode {
        case .normal: base
        case .reduced: min(base, 2)
        case .critical: min(base, 1)
        }
    }
}

/// MapKit's own animated camera transition can keep the globe renderer active after foregrounding.
/// Ambient rotation uses tiny direct steps so the map can become genuinely idle between updates.
enum AtlasAmbientCameraPolicy {
    static let animatesSteps = false
}

/// A retained MapKit surface keeps its camera and terrain cache across a scene suspension, but its
/// custom polygon renderers must be detached before UIKit freezes the render queues. Otherwise an
/// interrupted `MKMultiPolygonRenderer` pass can resume as a continuous redraw loop.
enum AtlasBackgroundPresentationPolicy {
    static let restoreDelaySeconds: TimeInterval = 0.12

    /// UIKit can publish `didBecomeActive` before SwiftUI updates the Atlas's `isActive` input.
    /// Whichever path observes the active surface first must restore detached overlays.
    static func shouldScheduleRestore(
        presentationDetached: Bool, surfaceActive: Bool
    ) -> Bool {
        presentationDetached && surfaceActive
    }
}

/// MapKit's hybrid globe performs label and POI work before its first visible frame. Start with
/// the same realistic imagery, then restore the requested detail after the first Atlas content
/// frame. This is transient presentation state and never changes the saved appearance setting.
enum AtlasInitialMapConfigurationPolicy {
    static func kind(requested: AtlasMapConfigurationKind) -> AtlasMapConfigurationKind {
        requested == .realisticHybridGlobe ? .realisticImageryGlobe : requested
    }
}

enum AtlasPhotoViewportRefreshPolicy {
    static let delay: Duration = .milliseconds(220)
    static let delaySeconds: TimeInterval = 0.22

    /// A settled-camera debounce executes only its newest request. Exposed so the captured
    /// 10,000-callback stress case remains a regression test rather than a UI timing assertion.
    static func completedRefreshCount(forRequests count: Int) -> Int {
        count > 0 ? 1 : 0
    }
}

/// A search intentionally loads close-range tiles. MapKit retains that renderer cache even after a
/// camera reset, which made a single Atlas search permanently add more than 100 MB. Resetting after
/// search is an explicit transition back to the world, so release the old display-only surface before
/// constructing its replacement. This policy never applies to ordinary user pan/zoom resets.
enum AtlasSearchResetSurfacePolicy {
    static let remountDelaySeconds: TimeInterval = 0.2

    static func shouldRebuild(hadSearchFocus: Bool) -> Bool {
        hadSearchFocus
    }
}

enum AtlasAnnotationActionPolicy {
    static let duplicateWindow: CFTimeInterval = 0.75

    static func suppressesDuplicate(
        elapsed: CFTimeInterval, previousKey: String, candidateKey: String
    ) -> Bool {
        _ = previousKey
        _ = candidateKey
        return elapsed < duplicateWindow
    }
}

/// A pan should never turn its final finger lift into a blank-map selection. A deliberate marker
/// tap is different: once every manipulation recognizer has ended, accepting the visible marker
/// immediately keeps clustered and auto-moving maps responsive without reopening the pan bug.
enum AtlasTapSuppressionPolicy {
    static let postPanBlankMapDelay: CFTimeInterval = 0.3

    static func shouldSuppress(
        activeGestureCount: Int,
        secondsSincePan: CFTimeInterval,
        hitAnnotation: Bool
    ) -> Bool {
        activeGestureCount > 0
            || (!hitAnnotation && secondsSincePan < postPanBlankMapDelay)
    }
}

/// Keep MapKit's live city-marker set small enough for smooth navigation. This affects only the
/// current presentation: every saved city remains in `MarksStore` and the detail viewport swaps in
/// the appropriate local slice after a pan, zoom, search, or radius handoff.
enum AtlasCityPopulationPolicy {
    static let detailDistance: CLLocationDistance = 12_000_000
    static let overviewLimit = 120
    static let detailLimit = 240

    static func limit(cameraDistance: CLLocationDistance) -> Int {
        cameraDistance < detailDistance ? detailLimit : overviewLimit
    }

    static func usesViewport(cameraDistance: CLLocationDistance) -> Bool {
        cameraDistance < detailDistance
    }
}

enum AtlasFlagPopulationPolicy {
    struct Candidate: Equatable, Sendable {
        let code: String
        let latitude: Double
        let longitude: Double
        let area: Double
    }

    static let overviewLimit = 18

    static func countryCodes(
        candidates: [Candidate], marked: Set<String>,
        density: AtlasFlagVisibilityPolicy.CountryDensity,
        awaitingInitialContentRender: Bool,
        showUnmarked: Bool,
        viewport: AtlasFlagViewport?
    ) -> Set<String> {
        guard density != .hidden else { return [] }
        if !showUnmarked { return marked.intersection(Set(candidates.map(\.code))) }
        var source = candidates
        if awaitingInitialContentRender {
            source = candidates.filter { marked.contains($0.code) }
        } else if density == .full, let viewport {
            source = candidates.filter {
                marked.contains($0.code)
                    || viewport.contains(latitude: $0.latitude, longitude: $0.longitude)
            }
        }
        return sampledCountryCodes(source: source, density: density)
    }

    static func countryCodes(
        all: Set<String>, marked: Set<String>, awaitingInitialContentRender: Bool
    ) -> Set<String> {
        awaitingInitialContentRender ? marked.intersection(all) : all
    }

    static func countryCodes(
        candidates: [Candidate], marked: Set<String>,
        density: AtlasFlagVisibilityPolicy.CountryDensity,
        awaitingInitialContentRender: Bool
    ) -> Set<String> {
        guard density != .hidden else { return [] }
        var source = candidates
        if awaitingInitialContentRender {
            source = candidates.filter { marked.contains($0.code) }
        }
        return sampledCountryCodes(source: source, density: density)
    }

    private static func sampledCountryCodes(
        source: [Candidate], density: AtlasFlagVisibilityPolicy.CountryDensity
    ) -> Set<String> {
        guard !source.isEmpty else { return [] }
        guard density == .overview, source.count > overviewLimit else {
            return Set(source.map(\.code))
        }

        // Farthest-point sampling keeps the overview globally distributed and stable as the globe
        // rotates. Largest-area first avoids starting on a microstate; no user data is mutated.
        let ordered = source.sorted {
            if $0.area == $1.area { return $0.code < $1.code }
            return $0.area > $1.area
        }
        var selected = [ordered[0]]
        var remaining = Array(ordered.dropFirst())
        while selected.count < overviewLimit, !remaining.isEmpty {
            let nextIndex = remaining.indices.max { lhs, rhs in
                nearestAngularDistance(remaining[lhs], to: selected)
                    < nearestAngularDistance(remaining[rhs], to: selected)
            }!
            selected.append(remaining.remove(at: nextIndex))
        }
        return Set(selected.map(\.code))
    }

    private static func nearestAngularDistance(_ candidate: Candidate, to selected: [Candidate]) -> Double {
        selected.map { angularDistance(candidate, $0) }.min() ?? .greatestFiniteMagnitude
    }

    private static func angularDistance(_ lhs: Candidate, _ rhs: Candidate) -> Double {
        let latitude1 = lhs.latitude * .pi / 180
        let latitude2 = rhs.latitude * .pi / 180
        let longitude = (lhs.longitude - rhs.longitude) * .pi / 180
        let cosine = sin(latitude1) * sin(latitude2)
            + cos(latitude1) * cos(latitude2) * cos(longitude)
        return acos(min(1, max(-1, cosine)))
    }
}

nonisolated struct AtlasFlagViewport: Equatable, Sendable {
    let minimumLatitude: Double
    let maximumLatitude: Double
    let westernLongitude: Double
    let easternLongitude: Double
    let crossesDateLine: Bool

    func contains(latitude: Double, longitude: Double) -> Bool {
        guard latitude >= minimumLatitude, latitude <= maximumLatitude else { return false }
        if crossesDateLine {
            return longitude >= westernLongitude || longitude <= easternLongitude
        }
        return longitude >= westernLongitude && longitude <= easternLongitude
    }
}

enum AtlasAutoRotationResumePolicy {
    enum Action: Equatable, Sendable { case stopped, startNow, afterIdle }
    /// A short grace period after returning to Atlas or uncovering it lets the new surface settle
    /// before optional camera work resumes. Initial launch and an explicit Reset still spin now.
    static let surfaceActivationDelay: TimeInterval = 10
    static let idleDelay: TimeInterval = 20

    static func action(
        enabled: Bool, surfaceActive: Bool, covered: Bool, manipulated: Bool
    ) -> Action {
        guard enabled, surfaceActive, !covered else { return .stopped }
        return manipulated ? .afterIdle : .startNow
    }
}

/// Marker view with an explicit activation hook. MapKit usually reports selection through its
/// delegate, but its internal recognizers can win over the Atlas coordinate recognizer. Handling
/// the view's completed touch and accessibility activation makes a city tap deterministic.
final class CityMarkerAnnotationView: MKMarkerAnnotationView {
    /// Keep the visible marker compact while giving fingers a standard, forgiving target. This also
    /// covers the few points a marker can move between touch targeting and the idle globe stopping.
    // The globe can advance a few points between an accessibility query and the delivered touch.
    // Keep the target comfortably above 44 pt so a visible city remains tappable while auto-moving.
    fileprivate static let hitSlop: CGFloat = 18

    var onActivate: (() -> Void)?
    var onTouchDown: (() -> Void)?
    var onTouchUp: (() -> Void)?

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        installActivationRecognizer()
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        installActivationRecognizer()
    }

    private func installActivationRecognizer() {
        isEnabled = true
        isUserInteractionEnabled = true
        accessibilityTraits.insert(.button)
        let tap = UITapGestureRecognizer(target: self, action: #selector(activateFromTap))
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)
    }

    @objc private func activateFromTap() {
        onActivate?()
    }

    override var accessibilityFrame: CGRect {
        get {
            guard window != nil else { return super.accessibilityFrame }
            let target = CityMarkerAccessibilityPolicy.targetBounds(
                for: bounds, hitSlop: Self.hitSlop)
            return UIAccessibility.convertToScreenCoordinates(target, in: self)
        }
        set { super.accessibilityFrame = newValue }
    }

    override var accessibilityActivationPoint: CGPoint {
        get { CityMarkerAccessibilityPolicy.activationPoint(for: accessibilityFrame) }
        set { super.accessibilityActivationPoint = newValue }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        CityMarkerAccessibilityPolicy.targetBounds(
            for: bounds, hitSlop: Self.hitSlop).contains(point)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        onTouchDown?()
        super.touchesBegan(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        // Route the completed touch through this exact marker. MapKit's private selection
        // recognizers do not consistently deliver didSelect for a moving clustered map, while the
        // marker view itself still receives the touch lifecycle.
        onActivate?()
        onTouchUp?()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        onTouchUp?()
    }

    override func accessibilityActivate() -> Bool {
        guard let onActivate else { return super.accessibilityActivate() }
        onActivate()
        return true
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onActivate = nil
        onTouchDown = nil
        onTouchUp = nil
    }
}

/// A tiny dot at a spot where the user took a photo (only shown zoomed in); carries its asset id.
final class PhotoDotAnnotation: MKPointAnnotation {
    var image: UIImage?
    var assetID: String = ""
}

/// A zoom-dependent group for the explicit Photos overlay. It carries a bounded list of source
/// identifiers so tapping a bubble can reuse the existing private photo viewer.
final class PhotoBubbleAnnotation: MKPointAnnotation {
    var clusterID = ""
    var count = 0
    var representativeAssetID = ""
    var assetIDs: [String] = []
    var diameter: CGFloat = 60
}

/// A photo bubble must own its tap just as reliably as a city marker. MapKit's selection delegate
/// can lose a completed tap while it is regrouping annotations after a camera update, so route the
/// view's gesture and accessibility activation directly to the coordinator as well.
final class PhotoBubbleAnnotationView: MKAnnotationView {
    var onActivate: (() -> Void)?

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        installActivationRecognizer()
    }

    required init?(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
        installActivationRecognizer()
    }

    private func installActivationRecognizer() {
        isEnabled = true
        isUserInteractionEnabled = true
        accessibilityTraits.insert(.button)
        let tap = UITapGestureRecognizer(target: self, action: #selector(activateFromTap))
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)
    }

    @objc private func activateFromTap() { onActivate?() }

    override func accessibilityActivate() -> Bool {
        guard let onActivate else { return super.accessibilityActivate() }
        onActivate()
        return true
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onActivate = nil
    }
}

/// Photos may deliver a degraded preview followed by a final image. Resume an async caller once,
/// even when that happens, so optional bubble artwork cannot crash the Atlas.
private final class PhotoBubbleImageContinuation: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<UIImage?, Never>?

    init(_ continuation: CheckedContinuation<UIImage?, Never>) {
        self.continuation = continuation
    }

    func finish(_ image: UIImage?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: image)
    }
}

/// Keeps a dense Photos overlay from starting hundreds of PhotoKit or Immich thumbnail requests
/// together. Cancelled callers still take and immediately return a permit, so the queue cannot
/// deadlock during rapid pan/zoom gestures.
private actor PhotoBubbleThumbnailGate {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private var available = 4
    private var waiters: [Waiter] = []

    func acquire() async -> Bool {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                enqueue(id: id, continuation: continuation)
            }
        } onCancel: {
            Task { await self.cancel(id: id) }
        }
    }

    private func enqueue(
        id: UUID, continuation: CheckedContinuation<Bool, Never>
    ) {
        if Task.isCancelled {
            continuation.resume(returning: false)
            return
        }
        if available > 0 {
            available -= 1
            continuation.resume(returning: true)
            return
        }
        waiters.append(Waiter(id: id, continuation: continuation))
    }

    private func cancel(id: UUID) {
        if let index = waiters.firstIndex(where: { $0.id == id }) {
            waiters.remove(at: index).continuation.resume(returning: false)
        }
    }

    func release() {
        if waiters.isEmpty {
            available = min(4, available + 1)
        } else {
            waiters.removeFirst().continuation.resume(returning: true)
        }
    }
}

enum PhotoBubbleThumbnailCachePolicy {
    static let countLimit = 96
    static let totalCostLimitBytes = 24 * 1_024 * 1_024

    static func estimatedCostBytes(width: Int, height: Int) -> Int {
        max(0, width) * max(0, height) * 4
    }
}

/// A country / region flag annotation (a small rendered flag image floated at the centroid).
final class FlagAnnotation: MKPointAnnotation {
    var image: UIImage?
    var priority: MKFeatureDisplayPriority = .defaultHigh
    /// Present only for country flags. Region flags remain decorative.
    var countryISO2: String?
    /// Region/province flags are only shown when zoomed in (toggled on the fly), so they're tagged.
    var isRegion = false
}

/// MKMapView that reports the first touch landing and the last touch lifting, at the view level (not
/// via a gesture recognizer, so it can't compete with MapKit's own pan/pinch). Used to pause the idle
/// spin the instant a finger touches the globe.
final class AtlasMapView: MKMapView {
    var onTouchDown: (() -> Void)?
    var onTouchUp: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        onTouchDown?()
        super.touchesBegan(touches, with: event)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        onTouchUp?()
    }
    // A drag hands the touch to MapKit's pan (touchesCancelled); we don't resume there because the
    // pan already set `manipulated`, which keeps the spin paused until Reset.
}

struct MapKitAtlasView: UIViewRepresentable {
    /// Marked countries -> fill color (the lens accent). Drawn as overlays; unmarked land is the real
    /// Earth showing through. Empty draws no country overlays.
    var colorByCountry: [String: UIColor] = [:]
    /// Marked admin-1 regions -> fill color, drawn on top of their country (the country having been
    /// excluded from `colorByCountry` by the caller, so they don't double-fill).
    var colorByState: [String: UIColor] = [:]
    /// Display-only Parks & Heritage catalog id -> color. Geometry comes from the bundled ODbL
    /// boundary resource and never participates in place lookup or persisted mark resolution.
    var parkBoundaryColors: [String: UIColor] = [:]
    /// Marked cities for the Cities detail mode. MapKit clusters them at broad zooms and expands the
    /// clusters naturally as the user zooms closer.
    var cityPins: [MarkedCityPin] = []
    /// Clustered clocks for Atlas Time Zones. The caller enforces the bounded display budget.
    var clockCityPins: [AtlasClockCityPin] = []
    /// Filled (translucent) vs outlined (glowing border) treatment for the overlays.
    var fillStyle: AtlasFillStyle = .fill
    /// Country overlay labels: Flags floats a tappable flag on every country; None/Names add no
    /// billboard (country names then come from Apple's base labels, if `showDetailLabels`).
    var labelMode: MapLabelMode = .flags
    /// Floating emoji remain the default. Boundary mode clips scalable flag art into the same
    /// country/region geometry while retaining the lens tint and outline.
    var flagPresentation: MapFlagPresentation = .emoji
    /// Limit either flag treatment to places present in Visited, Lived, or Next.
    var hideUnmarkedFlags: Bool = false
    var hideStatusOnBoundaryFlags: Bool = false
    /// The union of all three travel lenses. Nil preserves the focused-map behavior for callers
    /// that only supply one color dictionary; Atlas supplies the full union explicitly.
    var flagMarkedCountryCodes: Set<String>? = nil
    var flagMarkedRegionCodes: Set<String>? = nil
    /// Apple's base map labels (country / region / city names, roads, points of interest) via the
    /// hybrid satellite configuration. Off = pure imagery (no labels). The "Map details" setting.
    var showDetailLabels: Bool = true
    /// Satellite globe or the flat 2D street map.
    var baseMapStyle: AtlasBaseMapStyle = .globe
    /// Emphasize country borders on the flat 2D map without changing its base configuration.
    var politicalBoundaries: Bool = false
    /// IANA zone id -> current local-hour color. A non-empty dictionary enables the time-zone
    /// overlay; ordinary country/state overlays remain absent while this mode is active.
    var timeZoneColors: [String: UIColor] = [:]
    /// Explicit mode state, separate from the asynchronously loaded zone palette. Without this,
    /// the idle camera briefly used the ordinary Atlas cadence while the first time-zone geometry
    /// load was in flight, making the cold Time Zones journey substantially more expensive than
    /// subsequent opens.
    var timeZoneModeActive = false
    /// One current time/UTC-offset label per distinct visible time slice.
    var timeZoneSliceLabels: [AtlasTimeZoneSliceLabel] = []
    var selectedTimeZoneOffset: Int? = nil
    /// Float region/province flags (US, Canada, Mexico, major Europe) when zoomed in; MapKit declutters.
    var showStateFlags: Bool = false
    /// User-configurable camera thresholds. Country flags stay off at whole-world distance by
    /// default, avoiding visual clutter and a large annotation rasterization pass while panning.
    var countryFlagMaximumDistance: CLLocationDistance =
        AtlasFlagVisibilityPolicy.countryDefaultMaximumDistance
    var regionFlagMaximumDistance: CLLocationDistance =
        AtlasFlagVisibilityPolicy.regionDefaultMaximumDistance
    /// Whether a country's region flags should float: gated by the States & provinces scope, so flags
    /// only appear for the countries you've enabled there. Defaults to all (callers that don't scope).
    var statesEnabledFor: (String) -> Bool = { _ in true }
    /// Changes when the States & provinces scope changes, so region-flag annotations rebuild.
    var statesScopeKey: String = ""
    /// Spots the user took photos, dropped as tiny dots ONCE zoomed in past ~city level (they'd
    /// clutter the globe). Built from the photo metadata cache by the caller; empty draws none.
    var photoSpots: [PhotoSpot] = []
    /// The bubble-specific value projection is built beside `photoSpots` on a utility executor.
    /// Keeping it here prevents each camera callback from allocating another 44,000-element array
    /// on the main actor.
    var photoBubblePoints: [PhotoBubblePoint] = []
    /// Whether photo-spot dots are enabled (the "Photo pins" setting).
    var showPhotoPins: Bool = false
    /// Explicit, zoom-dependent photo-thumbnail clusters. Unlike tiny photo pins this is a map mode
    /// the user turns on deliberately, and it works on both the standard map and globe.
    var showPhotoBubbles: Bool = false
    /// Camera distance (meters) below which photo dots appear (the user-adjustable "Pin zoom" setting).
    var photoPinDistance: CLLocationDistance = 3_500_000
    /// Chronological, pre-projected photo legs. The coordinator renders only the small subset that
    /// intersects the current 2D viewport and shares the photo-pin zoom threshold.
    var importedRoutePaths: [ImportedRoutePath] = []
    var movementPaths: [MovementAtlasPath] = []
    var movementProjectionRevision: Int = 0
    var photoRouteSegments: [PhotoRouteSegment] = []
    var preparedPhotoRouteSegments: [PreparedPhotoRouteSegment] = []
    var photoProjectionRevision: Int = 0
    var photoRouteStyle: PhotoRouteStyle = .default
    var photoRouteLocale: Locale = .current
    /// False removes Mapsake-owned MapKit camera, overlay, and annotation transitions.
    var mapMotionEnabled: Bool = true
    /// False disables MapKit's implicit presentation transitions for route overlays and labels.
    var photoRouteMotionEnabled: Bool = true
    /// Maplight replaces every ordinary Atlas overlay/annotation with a private fog-and-clearings
    /// renderer. nil radius means the ordinary Lenses/Data Atlas is active.
    var maplightOrigins: [MaplightOrigin] = []
    var maplightRadius: MaplightRadius? = nil
    var maplightFogColor: UIColor = UIColor(white: 0.025, alpha: 0.76)
    var maplightIncreasedContrast: Bool = false
    /// Optional read-only radius from the calculator. It is rendered on this same Atlas surface so
    /// lenses, 2D/3D switching, live location, and the user's existing places remain available.
    var distanceRadius: AtlasRadiusRequest? = nil
    /// Gently spins the globe when idle (the "spin the globe" setting); any touch pauses it.
    var autoRotate: Bool = true
    /// Temporarily stop the idle spin (a sheet covers the map). Unlike toggling `autoRotate`,
    /// resuming preserves the pan/Reset/idle-drift state instead of force-restarting the spin.
    var spinPaused: Bool = false
    /// False for a retained off-screen tab or an inactive/background scene. Stops both optional
    /// camera motion and the frame-observation link without dismantling the user's map state.
    var isActive: Bool = true
    /// Native MapKit blue-dot display. The caller only enables this while the Atlas is visible and
    /// authorized; MapKit owns the transient coordinate and Mapsake never persists it.
    var showsLiveLocation: Bool = false
    /// The user's home, pinned with their avatar (nil = none).
    var homeCoordinate: CLLocationCoordinate2D? = nil
    var homeAvatar: UIImage? = nil
    /// Friends' shared homes, each pinned with their avatar / tint.
    var friendPins: [MapPin] = []
    /// Initial camera distance in meters (larger = more globe). Friend maps pass a closer value so
    /// they open framed a touch tighter than the full-screen Atlas.
    var initialDistance: CLLocationDistance = 42_000_000
    /// When false, the map is a non-interactive decorative globe (no gestures, no tap, no Reset),
    /// e.g. the place-story hero. The idle spin still honors `autoRotate`.
    var interactive: Bool = true
    /// Frame the initial camera on this coordinate instead of the default world view (used by the
    /// place-story hero to open centered on the place's country).
    var focusCoordinate: CLLocationCoordinate2D? = nil
    /// Camera preserved if the owning SwiftUI hierarchy genuinely dismantles the Atlas surface.
    /// This is transient presentation state; Mapsake never persists it or writes travel records.
    var restoredCamera: AtlasCameraState? = nil
    var restoredCameraToken: Int = 0
    var onCameraChanged: ((AtlasCameraState) -> Void)? = nil
    var onSuspendCamera: ((AtlasCameraState) -> Void)? = nil
    /// Process-scoped resource tier. Both constrained tiers keep the requested projection while
    /// removing optional detail and reducing or stopping ambient motion. This is transient
    /// presentation state and never touches user data.
    var resourceMode: AtlasResourceMode = .normal
    var onRequestResourceModeRebuild: ((AtlasResourceMode) -> Void)? = nil
    /// A replacement surface fulfills the same visible map-style action that an in-place MapKit
    /// mutation would. Benchmark builds use its fully rendered initial-content frame to advance
    /// the shared render revision; production behavior and travel data are unchanged.
    var reportsInitialContentAsMutation: Bool = false
    /// Bump after changing focusCoordinate to move an already-mounted Atlas. Decorative callers can
    /// keep the default zero token and retain the existing initial-only behavior.
    var focusToken: Int = 0
    var focusDistance: CLLocationDistance = 2_500_000
    /// A tapped point reports its coordinate and the map-scale tap radius so the Atlas can open the
    /// place there or offer nearby choices.
    var onSelectCoordinate: ((CLLocationCoordinate2D, CLLocationDistance) -> Void)? = nil
    /// A tapped marked-city annotation reports its exact PlaceMark id.
    var onSelectCity: ((UUID) -> Void)? = nil
    var onSelectCityCluster: (([UUID], @escaping () -> Void) -> Void)? = nil
    /// A tapped Atlas Time Zones city reports its read-only gazetteer id.
    var onSelectClockCity: ((String) -> Void)? = nil
    var onSelectTimeZoneOffset: ((Int) -> Void)? = nil
    /// A tapped country flag reports its ISO code without changing the user's marks.
    var onSelectCountry: ((String) -> Void)? = nil
    /// Tapping a photo pin reports the asset ids clustered around it + the tapped coordinate (so the
    /// Atlas can show those photos titled with the place there).
    var onSelectPhotoSpots: (([String], CLLocationCoordinate2D) -> Void)? = nil
    /// Called the first time the user pans/zooms (so the Atlas can show Reset + stop the idle spin).
    var onManipulated: (() -> Void)? = nil
    /// True while the user is manipulating the map (so a parent ScrollView can pause scrolling).
    var onInteracting: ((Bool) -> Void)? = nil
    /// Bumping this re-frames to the default globe view and resumes the idle spin (the Reset button).
    var resetToken: Int = 0

    static let defaultCenter = CLLocationCoordinate2D(latitude: 20, longitude: 0)

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = AtlasMapView()
        // Pause the idle spin the instant a finger lands (before any gesture recognizes), so the first
        // drag moves the globe instead of being eaten by the spin's per-frame camera set. A clean
        // release (a tap) resumes it; a drag sets `manipulated`, which keeps it paused until Reset.
        // Done at the touch (view) level, NOT via a gesture recognizer, so it never competes with
        // MapKit's pan/pinch in the recognizer arbitration.
        map.onTouchDown = { [weak coordinator = context.coordinator] in coordinator?.pauseForTouch() }
        map.onTouchUp = { [weak coordinator = context.coordinator] in coordinator?.resumeSpinIfIdle() }
        map.delegate = context.coordinator
        map.showsUserLocation = showsLiveLocation
        map.showsCompass = false
        map.accessibilityElementsHidden = AtlasMapAccessibilityPolicy.elementsHidden(
            isActive: isActive, covered: spinPaused)
        // A non-interactive decorative globe (the place-story hero) disables all map gestures.
        map.isScrollEnabled = interactive
        map.isZoomEnabled = interactive
        map.isRotateEnabled = interactive
        map.isPitchEnabled = interactive
        map.pointOfInterestFilter = .includingAll
        applyConfiguration(map, coordinator: context.coordinator, initialPresentation: interactive)

        let center = focusCoordinate ?? restoredCamera?.coordinate ?? Self.defaultCenter
        let cam = MKMapCamera(
            lookingAtCenter: center,
            fromDistance: focusCoordinate == nil ? (restoredCamera?.distance ?? initialDistance) : initialDistance,
            pitch: focusCoordinate == nil ? (restoredCamera?.pitch ?? 0) : 0,
            heading: focusCoordinate == nil ? (restoredCamera?.heading ?? 0) : 0)
        map.setCamera(cam, animated: false)
        context.coordinator.map = map
        context.coordinator.defaultDistance = initialDistance
        if interactive {
            // Non-consuming recognizers detect the first manipulation (Reset + idle-spin pause) and a
            // tap to open a place. They recognize simultaneously with MapKit's own gestures and never
            // swallow touches, so the native pan/pinch/rotate/tilt keep working.
            let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleManipulation(_:)))
            let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleManipulation(_:)))
            let rotate = UIRotationGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleManipulation(_:)))
            for g in [pan, pinch, rotate] as [UIGestureRecognizer] {
                g.delegate = context.coordinator
                g.cancelsTouchesInView = false
                map.addGestureRecognizer(g)
            }
            let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
            tap.delegate = context.coordinator
            tap.cancelsTouchesInView = false
            map.addGestureRecognizer(tap)
        }

        // Give bare MapKit an uncontested first frame. All Mapsake annotations, overlays, and the idle
        // camera spin are applied from mapViewDidFinishRenderingMap on the following main-loop turn.
        // Applying a timed "fallback" before that callback made slow physical devices render the full
        // Atlas before showing even one frame.
        context.coordinator.autoRotateOn = autoRotate
        // Track frame rate / hitches while a LIVE (interactive) map is on screen. The decorative,
        // non-interactive heroes (place story) are skipped so their idle spin doesn't pollute the data.
        context.coordinator.isSurfaceActive = isActive
        if interactive {
            if isActive {
                PerformanceMonitor.shared.beginFrameContext("atlas")
                context.coordinator.frameContext = "atlas"
            }
            PerfStore.shared.markLaunch("atlasReady")   // first interactive-atlas creation, to bracket launch
        }
        #if DEBUG || BENCH
        PerfStore.shared.markEvent("atlasSurfaceCreated")
        if interactive { BenchProbe.shared.atlasSurfaceCreated() }
        #endif
        onCameraChanged?(AtlasCameraState(camera: map.camera))
        Log.atlas.info("MapKit atlas created (distance \(Int(initialDistance), privacy: .public)m)")
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let coord = context.coordinator
        coord.parent = self
        coord.resourceMode = max(coord.resourceMode, resourceMode)
        let configurationChanged = AtlasMapConfigurationPolicy.requiresReplacement(
            appliedBaseMapStyle: coord.appliedBaseMapStyle,
            appliedDetailLabels: coord.appliedDetailLabels,
            requestedBaseMapStyle: baseMapStyle,
            requestedDetailLabels: showDetailLabels)
        let overlaysChanged = coord.didApplyInitialContent && coord.overlaySignature != overlaySignature
        let fillChanged = coord.appliedFillStyle != fillStyle
        let annotationsChanged = coord.didApplyInitialContent
            && coord.annotationSignature != annotationSignature
        let resetChanged = resetToken != coord.lastResetToken
        let focusChanged = focusToken != coord.lastFocusToken
        let photosChanged = coord.didApplyInitialContent && coord.photoSignature != photoSignature
        let visibleMapContentChanged = configurationChanged || overlaysChanged
            || fillChanged || annotationsChanged
        if visibleMapContentChanged {
            // Do not make MapKit animate its camera while it is also rebuilding tiles, overlays,
            // or marker clusters. Holding ambient motion until the normal idle-resume deadline
            // makes scope/style changes easier to inspect and avoids stacking two render loops.
            coord.pauseAutoRotationForContentMutation()
        }
        if configurationChanged || overlaysChanged || fillChanged || annotationsChanged
            || resetChanged || focusChanged || photosChanged {
            coord.beginMutationToRenderMeasurement(
                userInitiatedVisibleReset: resetChanged,
                replacingPendingVisibleAction: resetChanged)
        }
        if configurationChanged {
            // Remove renderer-owned optional content before changing MapKit's base configuration.
            // Keeping photo thumbnails, route renderers, and boundary textures attached while
            // switching Globe/2D made the retired terrain graph retain copies of that content.
            // Everything here is a read-only projection and is rebuilt below from unchanged state.
            if coord.didApplyInitialContent {
                coord.prepareForConfigurationChange(map)
            }
            if interactive, map.window != nil, mapMotionEnabled {
                // Capturing a full Metal-backed MKMapView synchronously caused the navigation and
                // globe-panning hitch reported on Pro hardware. A short native alpha transition is
                // cheap, does not allocate a full-screen bitmap, and still masks the tile swap.
                applyConfiguration(map, coordinator: coord)
                map.alpha = 0.88
                UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                    map.alpha = 1
                }
            } else {
                applyConfiguration(map, coordinator: coord)
            }
            if coord.didApplyInitialContent {
                coord.overlaySignature = overlaySignature
                coord.annotationSignature = annotationSignature
                coord.photoSignature = photoSignature
                coord.rebuildOverlays()
                coord.rebuildAnnotations()
                coord.updatePhotoPins()
                coord.updatePhotoBubbles()
                coord.updatePhotoRoutes()
            }
        }
        if coord.didApplyInitialContent, coord.overlaySignature != overlaySignature {
            coord.overlaySignature = overlaySignature
            coord.rebuildOverlays()
        }
        if coord.appliedFillStyle != fillStyle {
            coord.appliedFillStyle = fillStyle
            coord.restyleOverlays()
        }
        if coord.didApplyInitialContent, coord.annotationSignature != annotationSignature {
            coord.annotationSignature = annotationSignature
            coord.rebuildAnnotations()
        }
        if autoRotate != coord.autoRotateOn {
            coord.setAutoRotate(autoRotate)
        }
        if isActive != coord.isSurfaceActive {
            coord.setSurfaceActive(isActive)
        }
        if map.showsUserLocation != showsLiveLocation {
            map.showsUserLocation = showsLiveLocation
        }
        if spinPaused != coord.spinPausedForCover {
            coord.setSpinPaused(spinPaused)
        }
        let mapAccessibilityHidden = AtlasMapAccessibilityPolicy.elementsHidden(
            isActive: isActive, covered: spinPaused)
        if map.accessibilityElementsHidden != mapAccessibilityHidden {
            // A modal browser owns accessibility while it covers Atlas. Keeping MapKit's dense,
            // moving annotation tree exposed behind the sheet made VoiceOver and UI queries force
            // unnecessary main-thread layout work.
            map.accessibilityElementsHidden = mapAccessibilityHidden
        }
        coord.refreshEnergyCadence()
        if resetToken != coord.lastResetToken {
            coord.lastResetToken = resetToken
            if !coord.didApplyInitialContent {
                coord.initialContentFulfillsVisibleReset = true
            }
            coord.resetView()
        }
        if focusToken != coord.lastFocusToken {
            coord.lastFocusToken = focusToken
            coord.focusView()
        }
        if coord.didApplyInitialContent, coord.photoSignature != photoSignature {
            coord.photoSignature = photoSignature
            coord.updatePhotoPins()
            coord.updatePhotoBubbles()
            coord.updatePhotoRoutes()
        }
        if configurationChanged || overlaysChanged || fillChanged || annotationsChanged
            || resetChanged || focusChanged || photosChanged {
            coord.armMutationRenderFallback()
        }
        // A saved view changes overlays and may still be covered by its selection sheet.
        // Consume its camera intent only after the map is visible and those changes are applied;
        // an animation started behind the sheet can be canceled by its dismissal/layout pass.
        if coord.lastRestoredCameraToken != restoredCameraToken {
            Log.atlas.info("Saved camera pending: active=\(isActive), covered=\(spinPaused), available=\(restoredCamera != nil)")
        }
        if coord.lastRestoredCameraToken != restoredCameraToken, isActive, !spinPaused {
            coord.lastRestoredCameraToken = restoredCameraToken
            if let camera = restoredCamera, camera.isValid {
                map.setCamera(MKMapCamera(lookingAtCenter: camera.coordinate, fromDistance: camera.distance,
                    pitch: camera.pitch, heading: camera.heading), animated: false)
                coord.markManipulated()
                Log.atlas.info("MapKit applied saved Atlas camera after presentation updates")
            }
        }

    }

    static func dismantleUIView(_ map: MKMapView, coordinator: Coordinator) {
        #if DEBUG || BENCH
        PerfStore.shared.markEvent("atlasSurfaceDismantled")
        if coordinator.parent.interactive { BenchProbe.shared.atlasSurfaceDismantled() }
        #endif
        Log.atlas.info("MapKit atlas dismantling (interactive \(coordinator.parent.interactive, privacy: .public))")
        if coordinator.parent.interactive {
            let state = AtlasCameraState(camera: map.camera)
            let callback = coordinator.parent.onSuspendCamera
            DispatchQueue.main.async { callback?(state) }
        }
        coordinator.prepareForDismantle(map)
        coordinator.map = nil
        if let ctx = coordinator.frameContext {
            PerformanceMonitor.shared.endFrameContext(ctx)
            coordinator.frameContext = nil
        }
    }

    /// Drop reloadable Atlas artwork under memory pressure. It re-renders lazily and never owns
    /// travel records or other user-authored state.
    static func releaseFlagCaches() {
        Coordinator.flagCache.removeAll()
        Coordinator.scaledFlagCache.removeAll()
        Coordinator.photoBubbleImageCache.removeAllObjects()
        Log.atlas.debug("Atlas artwork caches released (memory pressure)")
    }

    /// Standard (the flat "2D map": roads, cities, POIs) vs satellite. For satellite, "Map details" on
    /// -> hybrid (labels over imagery); off -> pure imagery. Realistic elevation gives the 3D globe (the
    /// sphere-in-space view depends on it because flat elevation renders a 2D map instead).
    private func applyConfiguration(
        _ map: MKMapView, coordinator: Coordinator, initialPresentation: Bool = false
    ) {
        let requestedKind = AtlasMapConfigurationPolicy.kind(
            baseMapStyle: baseMapStyle,
            showDetailLabels: showDetailLabels,
            resourceMode: coordinator.resourceMode,
            interactive: interactive)
        let kind = initialPresentation
            ? AtlasInitialMapConfigurationPolicy.kind(requested: requestedKind)
            : requestedKind
        coordinator.shouldRestoreDetailedConfiguration = kind != requestedKind
        if !initialPresentation {
            coordinator.deferredDetailedConfiguration?.cancel()
            coordinator.deferredDetailedConfiguration = nil
        }
        let cfg: MKMapConfiguration
        switch kind {
        case .flatStandard:
            cfg = MKStandardMapConfiguration(
                elevationStyle: .flat,
                emphasisStyle: coordinator.usesMemorySafeConfiguration ? .muted : .default)
        case .realisticHybridGlobe:
            cfg = MKHybridMapConfiguration(elevationStyle: .realistic)
        case .realisticImageryGlobe:
            cfg = MKImageryMapConfiguration(elevationStyle: .realistic)
        }
        map.preferredConfiguration = cfg
        map.pointOfInterestFilter = coordinator.usesMemorySafeConfiguration
            ? .excludingAll : .includingAll
        map.showsBuildings = !coordinator.usesMemorySafeConfiguration
        coordinator.appliedDetailLabels = showDetailLabels
        coordinator.appliedBaseMapStyle = baseMapStyle
        coordinator.appliedResourceMode = coordinator.resourceMode
        #if DEBUG || BENCH
        BenchProbe.shared.updateAtlasConfiguration(kind.rawValue)
        #endif
        Log.atlas.debug(
            "MapKit config -> \(kind.rawValue, privacy: .public), details=\(showDetailLabels, privacy: .public), resource=\(coordinator.resourceMode.rawValue, privacy: .public)")
    }

    // MARK: Change-gating signatures

    /// Overlays diff-rebuild when the marked set OR the colors change. The fill STYLE is handled
    /// separately (a cheap renderer restyle, not a geometry rebuild), so it's not in this signature.
    /// Int Hasher instead of joined strings: same gating semantics, no per-body-eval
    /// string building. Values are only ever compared within one process.
    var overlaySignature: Int {
        var h = Hasher()
        if let maplightRadius {
            h.combine("maplight")
            h.combine(maplightRadius.rawValue)
            h.combine(maplightIncreasedContrast)
            for origin in maplightOrigins { h.combine(origin.geohash) }
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            maplightFogColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            h.combine(Int(red * 255)); h.combine(Int(green * 255))
            h.combine(Int(blue * 255)); h.combine(Int(alpha * 255))
        } else {
            h.combine(baseMapStyle.rawValue)
            h.combine(politicalBoundaries)
            h.combine(labelMode.rawValue)
            h.combine(flagPresentation.rawValue)
            h.combine(hideUnmarkedFlags)
            h.combine(hideStatusOnBoundaryFlags)
            if hideUnmarkedFlags {
                for code in effectiveFlagMarkedCountryCodes.sorted() { h.combine(code) }
                for code in effectiveFlagMarkedRegionCodes.sorted() { h.combine(code) }
            }
            h.combine(Int(countryFlagMaximumDistance))
            h.combine(Int(regionFlagMaximumDistance))
            h.combine(showStateFlags)
            if showStateFlags { h.combine(statesScopeKey) }
            Self.combineColors(&h, timeZoneColors)
            Self.combineColors(&h, colorByCountry)
            Self.combineColors(&h, colorByState)
            Self.combineColors(&h, parkBoundaryColors)
            if let distanceRadius {
                h.combine(distanceRadius.id)
                h.combine(distanceRadius.latitude); h.combine(distanceRadius.longitude)
                h.combine(distanceRadius.radiusMeters)
            }
        }
        return h.finalize()
    }
    /// Annotations rebuild when home / friend / city pins or the floated flags change.
    var annotationSignature: Int {
        var h = Hasher()
        if maplightRadius != nil { h.combine("maplight"); return h.finalize() }
        if let home = homeCoordinate {
            h.combine(home.latitude); h.combine(home.longitude); h.combine(homeAvatar != nil)
        }
        for pin in friendPins.sorted(by: { $0.id < $1.id }) {
            h.combine(pin.id)
            h.combine(pin.coordinate.latitude); h.combine(pin.coordinate.longitude)
            h.combine(pin.avatar != nil)
        }
        for pin in cityPins.sorted(by: { $0.id < $1.id }) {
            h.combine(pin.id); h.combine(pin.markID)
            h.combine(pin.coordinate.latitude); h.combine(pin.coordinate.longitude)
            h.combine(pin.name); h.combine(pin.symbol); h.combine(pin.assetSymbol)
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            pin.tint.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            h.combine(Int(red * 255)); h.combine(Int(green * 255)); h.combine(Int(blue * 255))
        }
        for pin in clockCityPins.sorted(by: { $0.id < $1.id }) {
            h.combine(pin.id)
            h.combine(pin.coordinate.latitude); h.combine(pin.coordinate.longitude)
            h.combine(pin.name); h.combine(pin.selected)
        }
        for label in timeZoneSliceLabels.sorted(by: { $0.offsetMinutes < $1.offsetMinutes }) {
            h.combine(label.offsetMinutes)
            h.combine(label.coordinate.latitude); h.combine(label.coordinate.longitude)
            h.combine(label.timeText); h.combine(label.offsetText)
        }
        h.combine(selectedTimeZoneOffset)
        h.combine(flagPresentation.rawValue)
        h.combine(hideUnmarkedFlags)
        if labelMode == .flags, flagPresentation == .emoji {
            for iso in effectiveFlagMarkedCountryCodes.sorted() { h.combine(iso) }
            if showStateFlags {
                for code in effectiveFlagMarkedRegionCodes.sorted() { h.combine(code) }
            }
        }
        h.combine(Int(countryFlagMaximumDistance))
        if showStateFlags {
            h.combine(statesScopeKey)
            h.combine(Int(regionFlagMaximumDistance))
        }
        return h.finalize()
    }

    private var effectiveFlagMarkedCountryCodes: Set<String> {
        flagMarkedCountryCodes ?? Set(colorByCountry.keys)
    }

    private var effectiveFlagMarkedRegionCodes: Set<String> {
        flagMarkedRegionCodes ?? Set(colorByState.keys)
    }
    /// Photo dots refresh when the toggle flips or the point set changes (the zoom gating is handled
    /// live in the coordinator on region change).
    var photoSignature: Int {
        var h = Hasher()
        h.combine(maplightRadius == nil && showPhotoPins)
        h.combine(maplightRadius == nil && showPhotoBubbles)
        h.combine(photoSpots.count); h.combine(Int(photoPinDistance))
        h.combine(photoBubblePoints.count)
        h.combine(photoProjectionRevision)
        h.combine(movementProjectionRevision)
        h.combine(importedRoutePaths.map(\.id))
        h.combine(movementPaths.count)
        h.combine(!photoRouteSegments.isEmpty)
        h.combine(photoRouteSegments.count)
        h.combine(photoRouteSegments.first?.id)
        h.combine(photoRouteSegments.last?.id)
        h.combine(photoRouteStyle.lineStyle.rawValue)
        h.combine(photoRouteStyle.arrowStyle.rawValue)
        h.combine(photoRouteStyle.labelStyle.rawValue)
        h.combine(photoRouteStyle.maximumGap.rawValue)
        h.combine(photoRouteStyle.maximumLegDistanceMeters)
        h.combine(photoRouteStyle.colorHex)
        h.combine(photoRouteStyle.directionShading)
        h.combine(photoRouteStyle.lineWidth)
        h.combine(photoRouteLocale.identifier)
        return h.finalize()
    }

    /// Hash the complete rendered color, including opacity. Selection can change only alpha;
    /// ignoring it leaves old map tiles in place even while annotations show the new selection.
    private static func combineColors(_ h: inout Hasher, _ dict: [String: UIColor]) {
        for key in dict.keys.sorted() {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            dict[key]!.getRed(&r, green: &g, blue: &b, alpha: &a)
            h.combine(key)
            h.combine(Int(r * 255)); h.combine(Int(g * 255)); h.combine(Int(b * 255))
            h.combine(Int(a * 255))
        }
    }

    // MARK: - Coordinator

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: MapKitAtlasView
        weak var map: MKMapView?
        var overlaySignature = 0
        var annotationSignature = 0
        var photoSignature = 0
        private var photoRouteOverlays: [String: PhotoRouteOverlay] = [:]
        private var photoRouteLabels: [String: PhotoRouteLabelAnnotation] = [:]
        private var photoBubbleAnnotations: [String: PhotoBubbleAnnotation] = [:]
        private var photoBubbleProjectionTask: Task<Void, Never>?
        private var photoBubbleThumbnailTasks: [String: Task<Void, Never>] = [:]
        private var photoBubbleGeneration = 0
        var appliedDetailLabels: Bool?
        var appliedBaseMapStyle: AtlasBaseMapStyle?
        var appliedResourceMode: AtlasResourceMode?
        var appliedFillStyle: AtlasFillStyle?
        /// Vertex count per overlay key, maintained on add/remove for the perf data counts.
        var overlayVertexByKey: [String: Int] = [:]
        /// Annotations this coordinator owns, keyed ("home", "friend:<id>", "city:<id>",
        /// "flag:<ISO>") with an identity string; the diff only touches changed entries.
        var managedAnnotations: [String: (identity: String, annotation: MKAnnotation)] = [:]
        /// Large photo-derived libraries can contain thousands of city marks. Add them in bounded
        /// main-run-loop batches so switching to Cities presents immediately instead of blocking
        /// interaction while MapKit clusters the entire set. A generation cancels stale batches.
        private var annotationBatchGeneration = 0
        private var annotationPopulationStart: ContinuousClock.Instant?
        /// Unmarked country flags are useful read-only entry points, but asking MapKit to rasterize
        /// every flag inside the first-content window adds avoidable launch hitches. Populate them
        /// shortly after the marked Atlas has rendered instead.
        private var deferredCountryFlags: DispatchWorkItem?
        fileprivate var deferredDetailedConfiguration: DispatchWorkItem?
        fileprivate var shouldRestoreDetailedConfiguration = false
        private static let annotationBatchSize = 250
        private var cityViewportRefresh: DispatchWorkItem?
        private var flagViewportRefresh: DispatchWorkItem?
        /// The frozen-frame image fading out over a config swap (see updateUIView's crossfade).
        weak var configFadeOverlay: UIImageView?
        /// A frozen complete globe held above MapKit while a new Maplight renderer prepares its
        /// tiles. Without it, MapKit exposes the tile-by-tile fog assembly as large globe wedges.
        weak var maplightFadeOverlay: UIImageView?
        private var maplightTransitionID = 0
        private var maplightTransitionPending = false
        /// Cached overlays keyed by "C:<iso2>" / "S:<code>" so a lens / data-mode / color change only
        /// recolors the existing geometry (cheap) instead of rebuilding every MKMultiPolygon (the old
        /// path rebuilt ~471 polygons from scratch on every switch, costing 35-117ms on the main thread).
        var overlaysByKey: [String: ColoredMultiPolygon] = [:]
        var timeZoneOverlaysByID: [String: TimeZoneMultiPolygon] = [:]
        var maplightOverlay: MaplightFogOverlay?
        var politicalBordersOverlay: PoliticalBordersOverlay?
        var distanceRadiusOverlay: MKCircle?
        private var appliedDistanceRadiusID: UUID?
        /// Custom Atlas content is NOT built until MapKit's first frame renders. Flags, city pins,
        /// country polygons, and the idle camera spin all compete with MapKit's initial render.
        var didFirstRender = false
        /// The first-render callback schedules initial content for the following main-loop turn so
        /// MapKit can present the completed bare frame before we synchronously add Atlas content.
        var didApplyInitialContent = false
        /// `atlasOverlaysApplied` means the content was handed to MapKit. This second flag remains
        /// set until MapKit confirms a fully rendered frame containing that content.
        var awaitingInitialContentRender = false
        private var initialContentRenderStart: ContinuousClock.Instant?
        private var mutationRenderStart: ContinuousClock.Instant?
        private var mutationFallbackLink: CADisplayLink?
        private var mutationFallbackTicks = 0
        #if DEBUG || BENCH
        /// Dense replacement surfaces (for example Parks & Heritage) can keep MapKit's
        /// `fullyRendered` flag false while remote tiles settle even though their local overlays
        /// have already reached the display. Reuse the two-frame mutation fallback for the
        /// replacement's first content frame so UI completion never depends on network tiles.
        private var initialContentMutationPending = false
        private var didReportInitialContentAsMutation = false
        #endif
        /// A searched Atlas reset remounts its MapKit surface. The new coordinator receives the
        /// reset token before initial content exists, so its first completed content frame fulfills
        /// the same observable completion contract as an in-place camera reset.
        var initialContentFulfillsVisibleReset = false
        var defaultDistance: CLLocationDistance = 42_000_000
        var lastResetToken = 0
        var lastFocusToken = 0
        var lastRestoredCameraToken = 0
        /// The performance frame-tracking context this map opened (nil for non-interactive heroes), so
        /// dismantle can balance the begin. See PerformanceMonitor.beginFrameContext.
        var frameContext: String?

        // Idle spin.
        private var displayLink: CADisplayLink?
        /// Timestamp of the last camera mutation. The display link is only a low-frequency wakeup;
        /// this timestamp prevents every wakeup from forcing MapKit to rerender terrain.
        private var lastSpinTimestamp: CFTimeInterval = 0
        #if BENCH
        private var benchSpinTicks = 0
        private var lastBenchSpinCountPublish: CFTimeInterval = 0
        #endif
        var autoRotateOn = false
        var isSurfaceActive = true
        var resourceMode: AtlasResourceMode = .normal
        var usesMemorySafeConfiguration: Bool { resourceMode != .normal }
        private var manipulated = false
        /// Pending "resume spinning after the user stops touching" work (cancelled on a new touch).
        private var idleResume: DispatchWorkItem?
        /// Whether region/province flags are currently shown (toggled by zoom; see regionDidChange).
        private var regionFlagsVisible = false
        private var countryFlagDensity: AtlasFlagVisibilityPolicy.CountryDensity = .hidden

        // onInteracting bookkeeping (a two-finger pan+pinch+twist only toggles false on the last end).
        private var activeGestureIDs: Set<ObjectIdentifier> = []
        private var activeGestures: Int { activeGestureIDs.count }
        /// When the user last panned/pinched (monotonic clock); taps within a short window are ignored
        /// so panning never accidentally opens a place.
        private var lastUserPan: CFTimeInterval = 0
        /// The custom tap recognizer and MapKit's selection delegate can both report the same marker.
        /// Keep the first action and suppress the duplicate callback from the other path.
        private var lastAnnotationAction: (key: String, time: CFTimeInterval)?
        /// Debounces the accessibility pass until MapKit has finished reclustering. Running this once
        /// per settled camera/annotation change avoids exposing hidden members without adding work to
        /// each individual `didAdd` callback.
        private var cityAccessibilityUpdate: DispatchWorkItem?
        /// Camera changes can arrive continuously during native pan/zoom and ambient globe motion.
        /// Photo overlays already move with the map, so only recompute their viewport membership
        /// after the camera settles instead of rescanning a large library for every callback.
        private var photoViewportRefresh: DispatchWorkItem?
        private var backgroundPresentationRestore: DispatchWorkItem?
        private var presentationOverlaysDetached = false

        init(_ parent: MapKitAtlasView) {
            self.parent = parent
            resourceMode = parent.resourceMode
            super.init()
            NotificationCenter.default.addObserver(
                self, selector: #selector(energyStateChanged(_:)),
                name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
            NotificationCenter.default.addObserver(
                self, selector: #selector(energyStateChanged(_:)),
                name: .NSProcessInfoPowerStateDidChange, object: nil)
            NotificationCenter.default.addObserver(
                self, selector: #selector(performanceSampled(_:)),
                name: .mapsakePerformanceSample, object: nil)
            NotificationCenter.default.addObserver(
                self, selector: #selector(sceneDidEnterBackground(_:)),
                name: UIApplication.didEnterBackgroundNotification, object: nil)
            NotificationCenter.default.addObserver(
                self, selector: #selector(sceneDidBecomeActive(_:)),
                name: UIApplication.didBecomeActiveNotification, object: nil)
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
            displayLink?.invalidate()
            mutationFallbackLink?.invalidate()
            backgroundPresentationRestore?.cancel()
        }

        func beginMutationToRenderMeasurement(
            userInitiatedVisibleReset: Bool = false,
            replacingPendingVisibleAction: Bool = false
        ) {
            guard AtlasRenderMeasurementPolicy.shouldBegin(
                interactive: parent.interactive,
                surfaceActive: parent.isActive,
                mapVisible: map?.window != nil,
                initialContentApplied: didApplyInitialContent,
                userInitiatedVisibleReset: userInitiatedVisibleReset
            ) else { return }
            // A Reset can arrive while a search-sheet dismissal is still settling. Replace that
            // earlier focus measurement so the benchmark observes the user's final, visible action
            // instead of leaving a stale display-link callback attached to the superseded camera.
            if replacingPendingVisibleAction {
                cancelMutationRenderMeasurement()
            }
            if mutationRenderStart == nil { mutationRenderStart = ContinuousClock().now }
        }

        private func cancelMutationRenderMeasurement() {
            mutationFallbackLink?.invalidate()
            mutationFallbackLink = nil
            mutationFallbackTicks = 0
            mutationRenderStart = nil
        }

        /// MapKit reliably reports the initial fully-rendered frame, but it may omit that delegate
        /// callback for overlay-only and annotation-only updates. Two display-link commits are the
        /// fallback: they prove the main run loop presented frames after the mutation without an
        /// arbitrary sleep. A real fully-rendered callback still wins when MapKit supplies one.
        func armMutationRenderFallback() {
            guard mutationRenderStart != nil, mutationFallbackLink == nil else { return }
            mutationFallbackTicks = 0
            let link = CADisplayLink(target: self, selector: #selector(mutationFallbackTick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            mutationFallbackLink = link
        }

        @objc private func mutationFallbackTick(_ link: CADisplayLink) {
            mutationFallbackTicks += 1
            if mutationFallbackTicks >= 2 { finishMutationRenderMeasurement() }
        }

        private func finishMutationRenderMeasurement() {
            mutationFallbackLink?.invalidate()
            mutationFallbackLink = nil
            mutationFallbackTicks = 0
            guard let start = mutationRenderStart else { return }
            mutationRenderStart = nil
            let duration = elapsedMS(since: start)
            PerfStore.shared.recordOp("AtlasMutationToRender", ms: duration)
            if parent.interactive { PerfStore.shared.markEvent("atlas.renderMS", value: duration) }
            #if DEBUG || BENCH
            if initialContentMutationPending {
                initialContentMutationPending = false
                didReportInitialContentAsMutation = true
            }
            BenchProbe.shared.atlasDidRenderMutation()
            #endif
        }

        private func elapsedMS(since start: ContinuousClock.Instant) -> Double {
            let duration = ContinuousClock().now - start
            return Double(duration.components.seconds) * 1_000
                + Double(duration.components.attoseconds) / 1e15
        }

        // MARK: Overlays

        private func beginMaplightTransition() {
            guard parent.mapMotionEnabled, parent.interactive,
                  let map, map.window != nil else { return }
            maplightTransitionID += 1
            maplightTransitionPending = true

            if let cover = maplightFadeOverlay {
                cover.layer.removeAllAnimations()
                cover.alpha = 1
            } else {
                let frozen = UIGraphicsImageRenderer(bounds: map.bounds).image { _ in
                    map.drawHierarchy(in: map.bounds, afterScreenUpdates: false)
                }
                let cover = UIImageView(image: frozen)
                cover.frame = map.bounds
                cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                cover.isUserInteractionEnabled = false
                map.addSubview(cover)
                maplightFadeOverlay = cover
            }

            let transitionID = maplightTransitionID
            // A safety net for configurations where MapKit does not emit a fully-rendered callback
            // for overlay-only changes. The optimized renderer normally completes first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                guard let self, self.maplightTransitionID == transitionID else { return }
                self.finishMaplightTransition()
            }
        }

        private func finishMaplightTransition() {
            guard maplightTransitionPending else { return }
            maplightTransitionPending = false
            guard let cover = maplightFadeOverlay else { return }
            guard parent.mapMotionEnabled else {
                cover.removeFromSuperview()
                if maplightFadeOverlay === cover { maplightFadeOverlay = nil }
                return
            }
            UIView.animate(
                withDuration: 0.24, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]
            ) {
                cover.alpha = 0
            } completion: { [weak self, weak cover] _ in
                cover?.removeFromSuperview()
                if self?.maplightFadeOverlay === cover { self?.maplightFadeOverlay = nil }
            }
        }

        private func cancelMaplightTransition() {
            maplightTransitionID += 1
            maplightTransitionPending = false
            maplightFadeOverlay?.removeFromSuperview()
            maplightFadeOverlay = nil
        }

        /// Diff the overlays against the desired (country + state) set: build geometry ONCE per place
        /// (cached in `overlaysByKey`), then only add genuinely-new places, remove ones that left, and
        /// recolor the rest in place. Geometry is invariant across lens / data-mode / color switches, so
        /// the common case (a recolor) costs a handful of cheap renderer updates instead of rebuilding
        /// every MKMultiPolygon from raw rings.
        func rebuildOverlays() {
            guard let map else { return }
            Log.measure("AtlasOverlaysRebuild") {
                if let radius = parent.maplightRadius {
                    beginMaplightTransition()
                    removeDistanceRadius(from: map)
                    removePoliticalBorders(from: map)
                    removeTimeZoneOverlays(from: map)
                    if !overlaysByKey.isEmpty {
                        map.removeOverlays(Array(overlaysByKey.values))
                        overlaysByKey.removeAll()
                        overlayVertexByKey.removeAll()
                    }
                    if let maplightOverlay { map.removeOverlay(maplightOverlay) }
                    let overlay = MaplightFogOverlay(
                        origins: parent.maplightOrigins, radius: radius,
                        fogColor: parent.maplightFogColor,
                        increasedContrast: parent.maplightIncreasedContrast)
                    maplightOverlay = overlay
                    map.addOverlay(overlay, level: .aboveRoads)
                    return
                }
                if let maplightOverlay {
                    map.removeOverlay(maplightOverlay)
                    self.maplightOverlay = nil
                }
                cancelMaplightTransition()
                updateDistanceRadius(on: map)
                let store = CountryGeometryStore.shared
                store.loadIfNeeded()
                updatePoliticalBorders(on: map, store: store)

                if !parent.timeZoneColors.isEmpty {
                    if !overlaysByKey.isEmpty {
                        map.removeOverlays(Array(overlaysByKey.values))
                        overlaysByKey.removeAll()
                        overlayVertexByKey.removeAll()
                    }
                    updateTimeZoneOverlays(on: map)
                    if parent.interactive {
                        PerfStore.shared.updateDataCounts([
                            "atlasTimeZoneOverlays": timeZoneOverlaysByID.count,
                            "atlasTimeZoneVertices": TimeZoneGeometryStore.shared.pointCount,
                        ])
                        #if DEBUG || BENCH
                        BenchProbe.shared.updateAtlasContent(overlays: timeZoneOverlaysByID.count)
                        #endif
                    }
                    return
                }
                removeTimeZoneOverlays(from: map)

                // Desired key -> color. Boundary flags add only a bounded, deterministic sample at
                // world scale, then progressively reveal the complete catalog as the user zooms.
                var desired: [String: UIColor] = [:]
                desired.reserveCapacity(
                    parent.colorByCountry.count + parent.colorByState.count
                        + parent.parkBoundaryColors.count)
                for (iso, color) in parent.colorByCountry { desired["C:\(iso)"] = color }
                if !parent.colorByState.isEmpty {
                    store.loadStatesIfNeeded()
                    for (code, color) in parent.colorByState { desired["S:\(code)"] = color }
                }
                for (id, color) in parent.parkBoundaryColors { desired["P:\(id)"] = color }
                let boundaryFlagsEnabled = parent.labelMode == .flags
                    && parent.flagPresentation == .boundary
                    && parent.cityPins.isEmpty && parent.clockCityPins.isEmpty
                let countryFlagCodes: Set<String>
                var regionFlagCodes: Set<String> = []
                if boundaryFlagsEnabled, countryFlagDensity != .hidden {
                    store.loadAnchorsIfNeeded()
                    let candidateCountryCodes = AtlasFlagPopulationPolicy.countryCodes(
                        candidates: store.countryAnchors.map { code, anchor in
                            AtlasFlagPopulationPolicy.Candidate(
                                code: code, latitude: anchor.center.latitude,
                                longitude: anchor.center.longitude, area: anchor.area)
                        },
                        marked: parent.effectiveFlagMarkedCountryCodes, density: countryFlagDensity,
                        awaitingInitialContentRender: awaitingInitialContentRender,
                        showUnmarked: !parent.hideUnmarkedFlags,
                        viewport: Self.flagViewport(for: map.visibleMapRect))
                    // Keep the travel tint when bundled artwork is unavailable. An appearance
                    // preference must never make a recorded territory vanish from the map.
                    countryFlagCodes = Set(candidateCountryCodes.filter { countryFlagImage($0) != nil })
                    for iso in countryFlagCodes {
                        desired["C:\(iso)", default: .clear] = desired["C:\(iso)"] ?? .clear
                    }
                    if parent.showStateFlags,
                       AtlasFlagVisibilityPolicy.showsRegionFlags(
                        cameraDistance: map.camera.centerCoordinateDistance,
                        maximumDistance: parent.regionFlagMaximumDistance),
                       stateFlagsAvailable {
                        store.loadStatesIfNeeded()
                        store.loadStateAnchorsIfNeeded()
                        let candidates: [AtlasFlagPopulationPolicy.Candidate] =
                            store.stateAnchors.compactMap { element in
                                let (code, anchor) = element
                                guard parent.statesEnabledFor(Self.countryOf(code)) else { return nil }
                                return AtlasFlagPopulationPolicy.Candidate(
                                    code: code, latitude: anchor.center.latitude,
                                    longitude: anchor.center.longitude, area: anchor.area)
                            }
                        let visibleCodes = AtlasFlagPopulationPolicy.countryCodes(
                            candidates: candidates, marked: parent.effectiveFlagMarkedRegionCodes,
                            density: .full, awaitingInitialContentRender: awaitingInitialContentRender,
                            showUnmarked: !parent.hideUnmarkedFlags,
                            viewport: Self.flagViewport(for: map.visibleMapRect))
                        regionFlagCodes = Set(visibleCodes.filter { stateFlatFlagImage($0) != nil })
                        for code in regionFlagCodes {
                            desired["S:\(code)", default: .clear] = desired["S:\(code)"] ?? .clear
                        }
                    }
                } else {
                    countryFlagCodes = []
                }

                // Remove overlays that are no longer marked.
                var toRemove: [ColoredMultiPolygon] = []
                for (key, mp) in overlaysByKey where desired[key] == nil {
                    toRemove.append(mp)
                    overlaysByKey[key] = nil
                    overlayVertexByKey[key] = nil
                }
                if !toRemove.isEmpty { map.removeOverlays(toRemove) }

                // Add new places (build geometry once) + recolor existing ones in place.
                var toAdd: [ColoredMultiPolygon] = []
                var toRefresh: [ColoredMultiPolygon] = []
                var added = 0, recolored = 0
                for (key, storedColor) in desired {
                    let expectedFlagCode: String? = key.hasPrefix("C:")
                        && countryFlagCodes.contains(String(key.dropFirst(2)))
                        ? String(key.dropFirst(2))
                        : (key.hasPrefix("S:")
                           && regionFlagCodes.contains(String(key.dropFirst(2)))
                           ? String(key.dropFirst(2)) : nil)
                    let expectedIsRegion = key.hasPrefix("S:") && expectedFlagCode != nil
                    let color = parent.hideStatusOnBoundaryFlags && expectedFlagCode != nil
                        ? UIColor.clear : storedColor
                    if let mp = overlaysByKey[key] {
                        let rendererKindChanged = mp.boundaryFlagCode != expectedFlagCode
                            || mp.boundaryFlagIsRegion != expectedIsRegion
                        if mp.fillUIColor != color {
                            mp.fillUIColor = color
                            if let r = map.renderer(for: mp) as? FlagFilledMultiPolygonRenderer {
                                r.lensColor = color
                                r.setNeedsDisplay()
                            } else if let r = map.renderer(for: mp) as? MKMultiPolygonRenderer {
                                Self.applyStyle(r, color: color, style: parent.fillStyle)
                                r.setNeedsDisplay()
                            }
                            recolored += 1
                        }
                        if rendererKindChanged {
                            mp.boundaryFlagCode = expectedFlagCode
                            mp.boundaryFlagIsRegion = expectedIsRegion
                            toRefresh.append(mp)
                        }
                    } else {
                        // Use the store's CACHED Douglas-Peucker-simplified rings (thinned once per
                        // place), so lens/heatmap churn never re-simplifies the dense 10m geometry.
                        let rings: [[CLLocationCoordinate2D]]
                        if key.hasPrefix("C:") {
                            rings = store.overlayRings(iso2: String(key.dropFirst(2)))
                        } else if key.hasPrefix("S:") {
                            rings = store.overlayStateRings(code: String(key.dropFirst(2)))
                        } else {
                            rings = FeaturedDestinationBoundaryStore.rings(
                                for: String(key.dropFirst(2)))
                        }
                        if let mp = Self.multiPolygon(rings, color: color) {
                            mp.boundaryFlagCode = expectedFlagCode
                            mp.boundaryFlagIsRegion = expectedIsRegion
                            overlaysByKey[key] = mp
                            overlayVertexByKey[key] = mp.polygons.reduce(0) { $0 + $1.pointCount }
                            toAdd.append(mp)
                            added += 1
                        }
                    }
                }
                if !toRefresh.isEmpty {
                    map.removeOverlays(toRefresh)
                    map.addOverlays(toRefresh, level: .aboveRoads)
                }
                if !toAdd.isEmpty { map.addOverlays(toAdd, level: .aboveRoads) }   // under labels, over imagery
                Log.atlas.debug("MapKit overlays diff: +\(added, privacy: .public) -\(toRemove.count, privacy: .public) ~\(recolored, privacy: .public), \(self.overlaysByKey.count, privacy: .public) total")
                // Scale counts for the perf dataset: an AtlasOverlaysRebuild timing is only
                // interpretable against how many overlays/vertices it pushed into MapKit.
                // Interactive atlas only: a place-story hero (one country) or a friend map would
                // otherwise overwrite the user's real scale with its own tiny set.
                if parent.interactive {
                    // Per-key vertex counts are bookkept on add/remove: summing ~130 Ints
                    // replaces walking every polygon of every overlay on each rebuild.
                    PerfStore.shared.updateDataCounts(["atlasOverlays": overlaysByKey.count,
                                                       "atlasOverlayVertices": overlayVertexByKey.values.reduce(0, +),
                                                       "atlasParkBoundaries": parent.parkBoundaryColors.count])
                    #if DEBUG || BENCH
                    BenchProbe.shared.updateAtlasContent(overlays: overlaysByKey.count)
                    #endif
                }
            }
        }

        private func updateDistanceRadius(on map: MKMapView) {
            guard let request = parent.distanceRadius, request.isValid else {
                removeDistanceRadius(from: map)
                return
            }
            if appliedDistanceRadiusID == request.id, distanceRadiusOverlay != nil { return }
            removeDistanceRadius(from: map)
            let circle = MKCircle(center: request.coordinate, radius: request.radiusMeters)
            distanceRadiusOverlay = circle
            appliedDistanceRadiusID = request.id
            map.addOverlay(circle, level: .aboveLabels)
            let rect = circle.boundingMapRect.insetBy(
                dx: -circle.boundingMapRect.width * 0.18,
                dy: -circle.boundingMapRect.height * 0.18)
            map.setVisibleMapRect(
                rect, edgePadding: UIEdgeInsets(top: 120, left: 42, bottom: 220, right: 42),
                animated: parent.mapMotionEnabled)
            Log.atlas.info("Atlas radius overlay applied without changing place data")
        }

        private func removeDistanceRadius(from map: MKMapView) {
            if let distanceRadiusOverlay { map.removeOverlay(distanceRadiusOverlay) }
            distanceRadiusOverlay = nil
            appliedDistanceRadiusID = nil
        }

        private func updateTimeZoneOverlays(on map: MKMapView) {
            let zones = TimeZoneGeometryStore.shared.zones
            guard !zones.isEmpty else { return }
            let groups = AtlasTimeZoneEngine.overlayGroups(
                zones: zones, colors: parent.timeZoneColors)
            let desiredByID = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0) })
            var toRemove: [TimeZoneMultiPolygon] = []
            for (id, overlay) in timeZoneOverlaysByID {
                guard let group = desiredByID[id],
                      overlay.memberSignature == group.memberSignature else {
                    toRemove.append(overlay)
                    timeZoneOverlaysByID[id] = nil
                    continue
                }
            }
            if !toRemove.isEmpty { map.removeOverlays(toRemove) }

            var toAdd: [TimeZoneMultiPolygon] = []
            for group in groups {
                if let overlay = timeZoneOverlaysByID[group.id] {
                    guard overlay.fillUIColor != group.color else { continue }
                    overlay.fillUIColor = group.color
                    if let renderer = map.renderer(for: overlay) as? MKMultiPolygonRenderer {
                        Self.applyTimeZoneStyle(renderer, color: group.color)
                        renderer.setNeedsDisplay()
                    }
                    continue
                }
                let polygons = group.zones.flatMap { zone in
                    zone.rings.filter { $0.count > 2 }
                        .map { MKPolygon(coordinates: $0, count: $0.count) }
                }
                guard !polygons.isEmpty else { continue }
                let overlay = TimeZoneMultiPolygon(polygons)
                overlay.timeZoneID = group.id
                overlay.memberSignature = group.memberSignature
                overlay.fillUIColor = group.color
                timeZoneOverlaysByID[group.id] = overlay
                toAdd.append(overlay)
            }
            if !toAdd.isEmpty { map.addOverlays(toAdd, level: .aboveRoads) }
            Log.atlas.info("Atlas time-zone overlays ready (\(self.timeZoneOverlaysByID.count, privacy: .public) color batches for \(zones.count, privacy: .public) zones)")
        }

        private func removeTimeZoneOverlays(from map: MKMapView) {
            guard !timeZoneOverlaysByID.isEmpty else { return }
            map.removeOverlays(Array(timeZoneOverlaysByID.values))
            timeZoneOverlaysByID.removeAll()
            PerfStore.shared.updateDataCounts([
                "atlasTimeZoneOverlays": 0, "atlasTimeZoneVertices": 0,
            ])
        }

        private func updatePoliticalBorders(on map: MKMapView, store: CountryGeometryStore) {
            guard parent.baseMapStyle == .standard, parent.politicalBoundaries else {
                removePoliticalBorders(from: map)
                return
            }
            if let politicalBordersOverlay {
                if !map.overlays.contains(where: { $0 === politicalBordersOverlay }) {
                    map.addOverlay(politicalBordersOverlay, level: .aboveLabels)
                }
                return
            }
            let overlay: PoliticalBordersOverlay? = Log.measure("AtlasPoliticalBordersBuild") {
                let polygons = store.ringsByISO2.keys.sorted().flatMap { iso in
                    store.overlayRings(iso2: iso)
                        .filter { $0.count > 2 }
                        .map { MKPolygon(coordinates: $0, count: $0.count) }
                }
                guard !polygons.isEmpty else { return nil }
                return PoliticalBordersOverlay(polygons)
            }
            guard let overlay else {
                Log.atlas.error("Political map borders could not be built")
                return
            }
            politicalBordersOverlay = overlay
            map.addOverlay(overlay, level: .aboveLabels)
            Log.atlas.info("Political map borders added (\(overlay.polygons.count, privacy: .public) polygons)")
        }

        private func removePoliticalBorders(from map: MKMapView) {
            guard let overlay = politicalBordersOverlay,
                  map.overlays.contains(where: { $0 === overlay }) else { return }
            map.removeOverlay(overlay)
            Log.atlas.debug("Political map borders hidden")
        }

        /// Re-apply the fill STYLE (fill vs outline) to the existing overlays' renderers without
        /// touching geometry. Triggered by the fill-style toggle.
        func restyleOverlays() {
            guard let map else { return }
            for mp in overlaysByKey.values {
                if let r = map.renderer(for: mp) as? FlagFilledMultiPolygonRenderer {
                    r.atlasStyle = parent.fillStyle
                    r.setNeedsDisplay()
                } else if let r = map.renderer(for: mp) as? MKMultiPolygonRenderer {
                    Self.applyStyle(r, color: mp.fillUIColor, style: parent.fillStyle)
                    r.setNeedsDisplay()
                }
            }
        }

        /// Apply the lens color + fill style to a multipolygon renderer (shared by the delegate's
        /// `rendererFor`, the in-place recolor, and the restyle).
        static func applyStyle(_ r: MKMultiPolygonRenderer, color: UIColor, style: AtlasFillStyle) {
            switch style {
            case .fill:
                r.fillColor = color.withAlphaComponent(0.5)
                r.strokeColor = color.withAlphaComponent(0.95)
                r.lineWidth = 1
            case .outline:
                r.fillColor = color.withAlphaComponent(0.06)   // a whisper of fill so the area still reads
                r.strokeColor = color
                r.lineWidth = 2.6
            }
        }

        static func applyTimeZoneStyle(_ renderer: MKMultiPolygonRenderer, color: UIColor) {
            // Preserve the selected-offset opacity supplied by the presentation engine.
            // Replacing alpha here made every timezone look selected on the actual map.
            renderer.fillColor = color.withAlphaComponent(0.84 * color.cgColor.alpha)
            renderer.strokeColor = UIColor.black.withAlphaComponent(0.30 * color.cgColor.alpha)
            renderer.lineWidth = 0.75
        }

        private static func multiPolygon(_ rings: [[CLLocationCoordinate2D]], color: UIColor) -> ColoredMultiPolygon? {
            let polys = rings.filter { $0.count > 2 }.map { MKPolygon(coordinates: $0, count: $0.count) }
            guard !polys.isEmpty else { return nil }
            let mp = ColoredMultiPolygon(polys)
            mp.fillUIColor = color
            return mp
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let circle = overlay as? MKCircle, circle === distanceRadiusOverlay {
                let renderer = MKCircleRenderer(circle: circle)
                renderer.fillColor = UIColor.systemBlue.withAlphaComponent(0.14)
                renderer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.92)
                renderer.lineWidth = 3
                return renderer
            }
            if let route = overlay as? MovementAtlasOverlay {
                let renderer = MKPolylineRenderer(polyline: route)
                renderer.strokeColor = .systemOrange; renderer.lineWidth = 3
                renderer.lineCap = .round; renderer.lineJoin = .round
                return renderer
            }
            if let route = overlay as? PhotoRouteOverlay {
                return PhotoRouteRenderer(route: route)
            }
            if let maplight = overlay as? MaplightFogOverlay {
                return MaplightFogRenderer(overlay: maplight)
            }
            if let borders = overlay as? PoliticalBordersOverlay {
                let renderer = MKMultiPolygonRenderer(multiPolygon: borders)
                renderer.fillColor = .clear
                renderer.strokeColor = UIColor.label.withAlphaComponent(0.52)
                renderer.lineWidth = 0.8
                return renderer
            }
            if let timeZone = overlay as? TimeZoneMultiPolygon {
                let renderer = MKMultiPolygonRenderer(multiPolygon: timeZone)
                Self.applyTimeZoneStyle(renderer, color: timeZone.fillUIColor)
                return renderer
            }
            guard let poly = overlay as? ColoredMultiPolygon else { return MKOverlayRenderer(overlay: overlay) }
            if let code = poly.boundaryFlagCode {
                let image = poly.boundaryFlagIsRegion
                    ? stateFlatFlagImage(code) : countryFlagImage(code)
                if let image {
                    return FlagFilledMultiPolygonRenderer(
                        overlay: poly, flagImage: image, style: parent.fillStyle)
                }
            }
            let r = MKMultiPolygonRenderer(multiPolygon: poly)
            Self.applyStyle(r, color: poly.fillUIColor, style: parent.fillStyle)
            return r
        }

        /// When MapKit first finishes rendering a frame, let the callback unwind so that bare frame can
        /// be presented, then add all custom Atlas content on the following main-loop turn.
        func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) {
            // Capture whether a Maplight transition was already pending before this callback. The
            // first-render branch below can add a new overlay during the callback; that new overlay
            // must wait for the next completed MapKit frame.
            let canFinishMaplight = fullyRendered && maplightTransitionPending
            // Launch milestones describe the MAIN interactive atlas only: a friend's map or a
            // place-story hero created later must not stamp them (first-wins would record its
            // creation time as a bogus launch value).
            if parent.interactive { PerfStore.shared.markLaunch("atlasFirstRender") }
            if !didFirstRender {
                didFirstRender = true
                DispatchQueue.main.async { [weak self] in
                    self?.applyInitialContentAfterFirstFrame()
                }
            }
            if fullyRendered, awaitingInitialContentRender {
                awaitingInitialContentRender = false
                if let start = initialContentRenderStart {
                    let duration = elapsedMS(since: start)
                    PerfStore.shared.recordOp("AtlasInitialContentToRender", ms: duration)
                    if parent.interactive { PerfStore.shared.markEvent("atlas.initialRenderMS", value: duration) }
                    initialContentRenderStart = nil
                }
                if parent.interactive { PerfStore.shared.markLaunch("atlasContentRendered") }
                #if DEBUG || BENCH
                if initialContentFulfillsVisibleReset
                    || (parent.reportsInitialContentAsMutation
                        && !didReportInitialContentAsMutation) {
                    initialContentFulfillsVisibleReset = false
                    if parent.reportsInitialContentAsMutation {
                        didReportInitialContentAsMutation = true
                        initialContentMutationPending = false
                    }
                    if mutationRenderStart != nil {
                        finishMutationRenderMeasurement()
                    } else {
                        BenchProbe.shared.atlasDidRenderMutation()
                    }
                }
                #else
                initialContentFulfillsVisibleReset = false
                #endif
                scheduleDeferredCountryFlags()
                scheduleDeferredDetailedConfiguration()
                // Do not compete with MapKit's first content frame. Ambient motion begins only
                // after the user's places and overlays are actually rendered, preserving the
                // preference while keeping launch work bounded on slower devices.
                if autoRotateOn, !spinPausedForCover, isSurfaceActive { startSpin() }
            }
            if fullyRendered, mutationRenderStart != nil {
                finishMutationRenderMeasurement()
            }
            if canFinishMaplight { finishMaplightTransition() }
        }

        private func applyInitialContentAfterFirstFrame() {
            guard didFirstRender, !didApplyInitialContent, map != nil else { return }
            didApplyInitialContent = true
            awaitingInitialContentRender = true
            initialContentRenderStart = ContinuousClock().now

            annotationSignature = parent.annotationSignature
            rebuildAnnotations()
            photoSignature = parent.photoSignature
            updatePhotoPins()
            updatePhotoBubbles()
            updatePhotoRoutes()
            overlaySignature = parent.overlaySignature
            rebuildOverlays()

            #if DEBUG || BENCH
            if parent.reportsInitialContentAsMutation,
               !didReportInitialContentAsMutation,
               mutationRenderStart == nil {
                initialContentMutationPending = true
                mutationRenderStart = initialContentRenderStart
                armMutationRenderFallback()
            }
            #endif

            // The user-visible "globe appears → my places appear" gap; first-wins keeps later map
            // instances from replacing the launch measurement.
            if parent.interactive { PerfStore.shared.markLaunch("atlasOverlaysApplied") }
            Log.atlas.info("MapKit initial Atlas content applied after first frame")
        }

        // MARK: Annotations (home + friend + city pins, floated flags)

        private func renderedCityPins(on map: MKMapView) -> [MarkedCityPin] {
            let pins = parent.cityPins
            let cameraDistance = map.camera.centerCoordinateDistance
            let limit = AtlasCityPopulationPolicy.limit(cameraDistance: cameraDistance)
            guard pins.count > limit else { return pins }

            let candidates: [MarkedCityPin]
            if AtlasCityPopulationPolicy.usesViewport(cameraDistance: cameraDistance) {
                let visible = map.visibleMapRect
                let padded = visible.insetBy(
                    dx: -visible.width * 0.35,
                    dy: -visible.height * 0.35)
                let worldWidth = MKMapRect.world.width
                candidates = pins.filter { pin in
                    let point = MKMapPoint(pin.coordinate)
                    return padded.contains(point)
                        || padded.contains(MKMapPoint(x: point.x - worldWidth, y: point.y))
                        || padded.contains(MKMapPoint(x: point.x + worldWidth, y: point.y))
                }
            } else {
                // At globe distance a stable world-wide sample avoids churn during idle rotation.
                candidates = pins
            }

            // An empty close viewport means there are no saved cities here. Falling back to a
            // worldwide marker sample made a radius/search result allocate hundreds of unrelated
            // marker views and briefly doubled Atlas memory.
            let source = candidates
            guard source.count > limit else { return source }
            let step = Double(source.count) / Double(limit)
            return (0..<limit).map { index in
                source[min(Int(Double(index) * step), source.count - 1)]
            }
        }

        private func scheduleCityViewportRefresh() {
            cityViewportRefresh?.cancel()
            guard parent.cityPins.count > AtlasCityPopulationPolicy.overviewLimit else { return }
            let work = DispatchWorkItem { [weak self] in self?.rebuildAnnotations() }
            cityViewportRefresh = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
        }

        private func scheduleFlagViewportRefresh() {
            flagViewportRefresh?.cancel()
            guard countryFlagDensity == .full,
                  parent.labelMode == .flags,
                  !parent.hideUnmarkedFlags else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if self.parent.flagPresentation == .boundary {
                    self.rebuildOverlays()
                } else {
                    self.rebuildAnnotations()
                }
            }
            flagViewportRefresh = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
        }

        private static func flagViewport(for rawRect: MKMapRect) -> AtlasFlagViewport? {
            guard !rawRect.isNull, !rawRect.isEmpty else { return nil }
            let padded = rawRect.insetBy(
                dx: -rawRect.width * 0.35, dy: -rawRect.height * 0.35)
            let northWest = MKMapPoint(x: padded.minX, y: padded.minY).coordinate
            let southEast = MKMapPoint(x: padded.maxX, y: padded.maxY).coordinate
            let west = normalizedFlagLongitude(northWest.longitude)
            let east = normalizedFlagLongitude(southEast.longitude)
            return AtlasFlagViewport(
                minimumLatitude: max(-90, southEast.latitude),
                maximumLatitude: min(90, northWest.latitude),
                westernLongitude: west, easternLongitude: east,
                crossesDateLine: west > east)
        }

        private static func normalizedFlagLongitude(_ longitude: Double) -> Double {
            var value = longitude.truncatingRemainder(dividingBy: 360)
            if value < -180 { value += 360 }
            if value >= 180 { value -= 360 }
            return value
        }

        func rebuildAnnotations() {
            guard let map else { return }
            countryFlagDensity = AtlasFlagVisibilityPolicy.countryDensity(
                cameraDistance: map.camera.centerCoordinateDistance,
                maximumDistance: parent.countryFlagMaximumDistance)
            annotationBatchGeneration &+= 1
            annotationPopulationStart = nil
            let batchGeneration = annotationBatchGeneration
            Log.measure("AtlasAnnotationsRebuild") {
                // Incremental id-keyed diff: a lens switch used to remove and re-add every
                // pin and all ~131 country flags; now only annotations whose identity changed are
                // touched (mirrors the photo-pin diff). Photo dots and region flags are managed by
                // their own code paths and are never swept here.
                let store = CountryGeometryStore.shared
                let cityByKey = Dictionary(uniqueKeysWithValues: renderedCityPins(on: map).map {
                    ("city:\($0.id)", $0)
                })
                let clockByKey = Dictionary(uniqueKeysWithValues: parent.clockCityPins.map {
                    ("clock:\($0.id)", $0)
                })
                let sliceByKey = Dictionary(uniqueKeysWithValues: parent.timeZoneSliceLabels.map {
                    ("timeSlice:\($0.offsetMinutes)", $0)
                })

                var desired: [String: String] = [:]   // key -> identity
                if parent.maplightRadius == nil, let home = parent.homeCoordinate {
                    desired["home"] = "\(home.latitude),\(home.longitude):\(parent.homeAvatar != nil)"
                }
                for pin in parent.maplightRadius == nil ? parent.friendPins : [] {
                    desired["friend:\(pin.id)"] =
                        "\(pin.coordinate.latitude),\(pin.coordinate.longitude):\(pin.avatar != nil):\(pin.name)"
                }
                if parent.maplightRadius == nil {
                    for (key, pin) in cityByKey {
                        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
                        pin.tint.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
                        desired[key] =
                            "\(pin.markID.uuidString):\(pin.coordinate.latitude),\(pin.coordinate.longitude):"
                            + "\(pin.name):\(pin.symbol ?? ""):\(pin.assetSymbol ?? ""):\(Int(red * 255)),\(Int(green * 255)),\(Int(blue * 255))"
                    }
                    for (key, pin) in clockByKey {
                        desired[key] =
                            "\(pin.coordinate.latitude),\(pin.coordinate.longitude):\(pin.name):\(pin.selected)"
                    }
                    for (key, label) in sliceByKey {
                        desired[key] = "\(label.coordinate.latitude),\(label.coordinate.longitude):"
                            + "\(label.timeText):\(label.offsetText):\(parent.selectedTimeZoneOffset == label.offsetMinutes)"
                    }
                }
                // City and clock modes already have dense, directly tappable annotations. Keeping
                // every country flag mounted there adds clutter and pushes a 500-city refresh into
                // extra main-run-loop batches. Country/region modes retain the complete flag atlas,
                // including unmarked countries that open read-only preparation details.
                if parent.maplightRadius == nil, parent.labelMode == .flags,
                   parent.flagPresentation == .emoji,
                   countryFlagDensity != .hidden, cityByKey.isEmpty, clockByKey.isEmpty {
                    store.loadIfNeeded()
                    store.loadAnchorsIfNeeded()
                    // Flags are also entry points to read-only country preparation details. Show
                    // marked flags in the initial content frame, then every bundled country once
                    // the launch frame is complete. The later population is presentation-only.
                    let flagCodes = AtlasFlagPopulationPolicy.countryCodes(
                        candidates: store.countryAnchors.map { code, anchor in
                            AtlasFlagPopulationPolicy.Candidate(
                                code: code, latitude: anchor.center.latitude,
                                longitude: anchor.center.longitude, area: anchor.area)
                        },
                        marked: parent.effectiveFlagMarkedCountryCodes,
                        density: countryFlagDensity,
                        awaitingInitialContentRender: awaitingInitialContentRender,
                        showUnmarked: !parent.hideUnmarkedFlags,
                        viewport: Self.flagViewport(for: map.visibleMapRect))
                    for iso in flagCodes {
                        desired["flag:\(iso)"] = iso
                    }
                }

                var toRemove: [MKAnnotation] = []
                for (key, entry) in managedAnnotations where desired[key] != entry.identity {
                    toRemove.append(entry.annotation)
                    managedAnnotations[key] = nil
                }
                if !toRemove.isEmpty { map.removeAnnotations(toRemove) }

                var toAdd: [MKAnnotation] = []
                for (key, identity) in desired where managedAnnotations[key] == nil {
                    var annotation: MKAnnotation?
                    if key == "home", let home = parent.homeCoordinate {
                        let (img, offY) = Self.pinImage(avatar: parent.homeAvatar,
                                                        tint: UIColor(red: 0.90, green: 0.26, blue: 0.31, alpha: 1))
                        let a = PinAnnotation(); a.coordinate = home; a.image = img; a.centerOffsetY = offY
                        annotation = a
                    } else if key.hasPrefix("friend:"),
                              let pin = parent.friendPins.first(where: { "friend:\($0.id)" == key }) {
                        let (img, offY) = Self.pinImage(avatar: pin.avatar, tint: UIColor(pin.tint))
                        let a = PinAnnotation(); a.coordinate = pin.coordinate; a.image = img; a.centerOffsetY = offY
                        a.title = pin.name
                        annotation = a
                    } else if key.hasPrefix("city:"), let pin = cityByKey[key] {
                        let a = CityAnnotation()
                        a.coordinate = pin.coordinate
                        a.title = pin.name
                        a.markID = pin.markID
                        a.tint = pin.tint
                        annotation = a
                    } else if key.hasPrefix("clock:"), let pin = clockByKey[key] {
                        let a = ClockCityAnnotation()
                        a.coordinate = pin.coordinate
                        a.title = pin.name
                        a.cityID = pin.id
                        a.selected = pin.selected
                        annotation = a
                    } else if key.hasPrefix("timeSlice:"), let label = sliceByKey[key] {
                        let a = TimeZoneSliceAnnotation()
                        a.coordinate = label.coordinate
                        a.offsetMinutes = label.offsetMinutes
                        a.timeText = label.timeText
                        a.offsetText = label.offsetText
                        annotation = a
                    } else if key.hasPrefix("flag:") {
                        let iso = String(key.dropFirst(5))
                        if let anchor = store.countryAnchors[iso], let img = Self.flagImage(countryFlag(iso)) {
                            let a = FlagAnnotation()
                            a.coordinate = anchor.center
                            a.image = img
                            a.priority = .defaultHigh
                            a.countryISO2 = iso
                            annotation = a
                        }
                    }
                    if let annotation {
                        managedAnnotations[key] = (identity, annotation)
                        toAdd.append(annotation)
                    }
                }
                // The city layer is already hard-capped and MapKit accepts that bounded
                // array without an intermediate run-loop pause. Keep smaller batches for mixed
                // annotations and flags, whose image work benefits from yielding between groups.
                let cityOnly = !toAdd.isEmpty && toAdd.allSatisfy { $0 is CityAnnotation }
                let deferredFlagsOnly = !awaitingInitialContentRender && !toAdd.isEmpty
                    && toAdd.allSatisfy { $0 is FlagAnnotation }
                let batchSize = cityOnly ? AtlasCityPopulationPolicy.detailLimit
                    : deferredFlagsOnly ? 64 : Self.annotationBatchSize
                if toAdd.count >= batchSize {
                    annotationPopulationStart = ContinuousClock().now
                }
                addAnnotationBatch(
                    toAdd, startingAt: 0, batchSize: batchSize,
                    generation: batchGeneration, on: map)
                setRegionFlagsVisible(
                    parent.flagPresentation == .emoji && parent.showStateFlags
                    && AtlasFlagVisibilityPolicy.showsRegionFlags(
                        cameraDistance: map.camera.centerCoordinateDistance,
                        maximumDistance: parent.regionFlagMaximumDistance))
                Log.atlas.debug("MapKit annotations diff: +\(toAdd.count, privacy: .public) -\(toRemove.count, privacy: .public), \(self.managedAnnotations.count, privacy: .public) total")
                if parent.interactive {
                    #if DEBUG || BENCH
                    BenchProbe.shared.updateAtlasContent(annotations: managedAnnotations.count)
                    #endif
                }
            }
        }

        private func addAnnotationBatch(
            _ annotations: [MKAnnotation], startingAt index: Int,
            batchSize: Int, generation: Int, on map: MKMapView
        ) {
            guard generation == annotationBatchGeneration else { return }
            guard index < annotations.count else {
                if let start = annotationPopulationStart {
                    annotationPopulationStart = nil
                    PerfStore.shared.recordOp(
                        "AtlasAnnotationPopulation", ms: elapsedMS(since: start))
                }
                scheduleCityAccessibilityUpdate(on: map)
                return
            }

            let end = min(index + batchSize, annotations.count)
            map.addAnnotations(Array(annotations[index..<end]))
            guard end < annotations.count else {
                if let start = annotationPopulationStart {
                    annotationPopulationStart = nil
                    PerfStore.shared.recordOp(
                        "AtlasAnnotationPopulation", ms: elapsedMS(since: start))
                }
                scheduleCityAccessibilityUpdate(on: map)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self, weak map] in
                guard let self, let map else { return }
                self.addAnnotationBatch(
                    annotations, startingAt: end, batchSize: batchSize,
                    generation: generation, on: map)
            }
        }

        func cancelAnnotationBatches() {
            annotationBatchGeneration &+= 1
            annotationPopulationStart = nil
            deferredCountryFlags?.cancel()
            deferredCountryFlags = nil
            deferredDetailedConfiguration?.cancel()
            deferredDetailedConfiguration = nil
            cityViewportRefresh?.cancel()
            cityViewportRefresh = nil
            flagViewportRefresh?.cancel()
            flagViewportRefresh = nil
        }

        /// Explicitly sever MapKit's renderer graph before SwiftUI releases the representable.
        /// Merely dropping the wrapper can leave overlay renderers, marker views, deferred work,
        /// and Metal/tile surfaces alive into the next foreground map. All removed content is a
        /// read-only projection and is rebuilt from the unchanged source snapshot on remount.
        func prepareForDismantle(_ map: MKMapView) {
            isSurfaceActive = false
            backgroundPresentationRestore?.cancel()
            backgroundPresentationRestore = nil
            cancelAnnotationBatches()
            cancelMutationRenderMeasurement()
            cancelMaplightTransition()
            cityAccessibilityUpdate?.cancel()
            cityAccessibilityUpdate = nil
            photoViewportRefresh?.cancel()
            photoViewportRefresh = nil
            idleResume?.cancel()
            idleResume = nil
            stopSpin()
            map.layer.removeAllAnimations()
            map.showsUserLocation = false
            if let atlasMap = map as? AtlasMapView {
                atlasMap.onTouchDown = nil
                atlasMap.onTouchUp = nil
            }
            map.delegate = nil
            map.removeOverlays(map.overlays)
            map.removeAnnotations(map.annotations.filter { !($0 is MKUserLocation) })
            managedAnnotations.removeAll(keepingCapacity: false)
            overlaysByKey.removeAll(keepingCapacity: false)
            overlayVertexByKey.removeAll(keepingCapacity: false)
            timeZoneOverlaysByID.removeAll(keepingCapacity: false)
            movementOverlays.removeAll(keepingCapacity: false)
            importedRouteOverlays.removeAll(keepingCapacity: false)
            photoRouteOverlays.removeAll(keepingCapacity: false)
            photoRouteLabels.removeAll(keepingCapacity: false)
            photoBubbleProjectionTask?.cancel()
            photoBubbleProjectionTask = nil
            photoBubbleThumbnailTasks.values.forEach { $0.cancel() }
            photoBubbleThumbnailTasks.removeAll(keepingCapacity: false)
            photoBubbleGeneration &+= 1
            photoBubbleAnnotations.removeAll(keepingCapacity: false)
            maplightOverlay = nil
            politicalBordersOverlay = nil
            distanceRadiusOverlay = nil
            configFadeOverlay?.removeFromSuperview()
            maplightFadeOverlay?.removeFromSuperview()
        }

        /// Detach display-only content before an explicit Globe/2D change so MapKit cannot retain
        /// it in both its outgoing and incoming renderer graphs. Unlike dismantling, the map,
        /// delegate, camera, and frame diagnostics remain alive.
        func prepareForConfigurationChange(_ map: MKMapView) {
            cancelAnnotationBatches()
            cityAccessibilityUpdate?.cancel()
            cityAccessibilityUpdate = nil
            photoViewportRefresh?.cancel()
            photoViewportRefresh = nil
            photoBubbleProjectionTask?.cancel()
            photoBubbleProjectionTask = nil
            photoBubbleThumbnailTasks.values.forEach { $0.cancel() }
            photoBubbleThumbnailTasks.removeAll(keepingCapacity: false)
            photoBubbleGeneration &+= 1
            map.removeOverlays(map.overlays)
            map.removeAnnotations(map.annotations.filter { !($0 is MKUserLocation) })
            managedAnnotations.removeAll(keepingCapacity: false)
            overlaysByKey.removeAll(keepingCapacity: false)
            overlayVertexByKey.removeAll(keepingCapacity: false)
            timeZoneOverlaysByID.removeAll(keepingCapacity: false)
            movementOverlays.removeAll(keepingCapacity: false)
            importedRouteOverlays.removeAll(keepingCapacity: false)
            photoRouteOverlays.removeAll(keepingCapacity: false)
            photoRouteLabels.removeAll(keepingCapacity: false)
            photoBubbleAnnotations.removeAll(keepingCapacity: false)
            maplightOverlay = nil
            politicalBordersOverlay = nil
            distanceRadiusOverlay = nil
            photoDotsPresent = false
            MapKitAtlasView.releaseFlagCaches()
        }

        /// Preserve the expensive MKMapView/terrain surface while releasing only Mapsake's
        /// reproducible presentation overlays before suspension. No model, photo, trip, mark, or
        /// preference is read or written by this lifecycle path.
        private func detachPresentationOverlaysForSuspension() {
            guard !presentationOverlaysDetached, let map else { return }
            presentationOverlaysDetached = true
            backgroundPresentationRestore?.cancel()
            backgroundPresentationRestore = nil
            cancelMutationRenderMeasurement()
            cancelMaplightTransition()
            map.layer.removeAllAnimations()
            map.removeOverlays(map.overlays)
            overlaysByKey.removeAll(keepingCapacity: false)
            overlayVertexByKey.removeAll(keepingCapacity: false)
            timeZoneOverlaysByID.removeAll(keepingCapacity: false)
            movementOverlays.removeAll(keepingCapacity: false)
            importedRouteOverlays.removeAll(keepingCapacity: false)
            photoRouteOverlays.removeAll(keepingCapacity: false)
            maplightOverlay = nil
            politicalBordersOverlay = nil
            distanceRadiusOverlay = nil
            appliedDistanceRadiusID = nil
            #if DEBUG || BENCH
            if parent.interactive { BenchProbe.shared.updateAtlasContent(overlays: 0) }
            #endif
            PerfStore.shared.markEvent("atlasPresentationOverlaysDetached")
        }

        private func schedulePresentationOverlayRestore() {
            guard AtlasBackgroundPresentationPolicy.shouldScheduleRestore(
                presentationDetached: presentationOverlaysDetached,
                surfaceActive: isSurfaceActive
            ) else { return }
            backgroundPresentationRestore?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.isSurfaceActive, self.map?.window != nil else { return }
                self.presentationOverlaysDetached = false
                self.backgroundPresentationRestore = nil
                self.rebuildOverlays()
                self.updatePhotoRoutes()
                PerfStore.shared.markEvent("atlasPresentationOverlaysRestored")
            }
            backgroundPresentationRestore = work
            DispatchQueue.main.asyncAfter(
                deadline: .now() + AtlasBackgroundPresentationPolicy.restoreDelaySeconds,
                execute: work)
        }

        private func scheduleDeferredCountryFlags() {
            deferredCountryFlags?.cancel()
            guard parent.interactive, parent.maplightRadius == nil, parent.labelMode == .flags,
                  parent.cityPins.isEmpty, parent.clockCityPins.isEmpty,
                  let map,
                  AtlasFlagVisibilityPolicy.countryDensity(
                    cameraDistance: map.camera.centerCoordinateDistance,
                    maximumDistance: parent.countryFlagMaximumDistance) != .hidden else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.deferredCountryFlags = nil
                if self.parent.flagPresentation == .boundary {
                    self.rebuildOverlays()
                } else {
                    self.rebuildAnnotations()
                }
            }
            deferredCountryFlags = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75, execute: work)
        }

        private func scheduleDeferredDetailedConfiguration() {
            deferredDetailedConfiguration?.cancel()
            guard shouldRestoreDetailedConfiguration, map != nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self, let map = self.map, self.isSurfaceActive,
                      self.shouldRestoreDetailedConfiguration else { return }
                self.deferredDetailedConfiguration = nil
                self.parent.applyConfiguration(map, coordinator: self)
            }
            deferredDetailedConfiguration = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75, execute: work)
        }

        /// Build the region/province flag annotations: a small flag at every region (with bundled flag
        /// art) whose COUNTRY is enabled in States & provinces, so adding a country there makes its
        /// region flags appear. Resized small (the source PNGs are large); MapKit declutters them.
        private func regionFlagAnnotations() -> [FlagAnnotation] {
            guard parent.flagPresentation == .emoji,
                  parent.showStateFlags, stateFlagsAvailable else { return [] }
            let store = CountryGeometryStore.shared
            store.loadStatesIfNeeded()
            store.loadStateAnchorsIfNeeded()
            var out: [FlagAnnotation] = []
            let candidates: [AtlasFlagPopulationPolicy.Candidate] =
                store.stateAnchors.compactMap { element in
                let (code, anchor) = element
                guard parent.statesEnabledFor(Self.countryOf(code)) else { return nil }
                return AtlasFlagPopulationPolicy.Candidate(
                    code: code, latitude: anchor.center.latitude,
                    longitude: anchor.center.longitude, area: anchor.area)
            }
            let visibleCodes = AtlasFlagPopulationPolicy.countryCodes(
                candidates: candidates, marked: parent.effectiveFlagMarkedRegionCodes, density: .full,
                awaitingInitialContentRender: awaitingInitialContentRender,
                showUnmarked: !parent.hideUnmarkedFlags,
                viewport: map.flatMap { Self.flagViewport(for: $0.visibleMapRect) })
            for code in visibleCodes {
                guard let anchor = store.stateAnchors[code] else { continue }
                let img: UIImage
                if let cached = Self.scaledFlagCache[code] {
                    img = cached
                } else if let raw = stateFlagImage(code) {
                    let scaled = Self.scaled(raw, toHeight: 22)
                    Self.scaledFlagCache[code] = scaled
                    img = scaled
                } else { continue }
                let a = FlagAnnotation()
                a.coordinate = anchor.center
                a.image = img
                // High enough to win the declutter against Apple's base POI labels (so enabling region
                // flags actually shows them), but they still thin against each other when clustered.
                a.priority = .defaultHigh
                a.isRegion = true
                out.append(a)
            }
            return out
        }

        /// "US.CA" -> "US".
        private static func countryOf(_ regionCode: String) -> String {
            String(regionCode.split(separator: ".").first ?? "")
        }

        /// Show/hide the region flags as the camera crosses the zoom threshold (region flags only read
        /// once you're zoomed past country level; on the globe they'd just clutter).
        private func setRegionFlagsVisible(_ visible: Bool) {
            guard visible != regionFlagsVisible, let map else { return }
            regionFlagsVisible = visible
            let existing = map.annotations.compactMap { $0 as? FlagAnnotation }.filter { $0.isRegion }
            map.removeAnnotations(existing)
            if visible { map.addAnnotations(regionFlagAnnotations()) }
            Log.atlas.debug("MapKit region flags \(visible ? "shown" : "hidden", privacy: .public)")
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            parent.onCameraChanged?(AtlasCameraState(camera: mapView.camera))
            guard didApplyInitialContent else { return }
            let newCountryFlagDensity = AtlasFlagVisibilityPolicy.countryDensity(
                cameraDistance: mapView.camera.centerCoordinateDistance,
                maximumDistance: parent.countryFlagMaximumDistance)
            if newCountryFlagDensity != countryFlagDensity {
                countryFlagDensity = newCountryFlagDensity
                if parent.flagPresentation == .boundary {
                    rebuildOverlays()
                } else {
                    rebuildAnnotations()
                }
            }
            let regionFlagsShouldShow = parent.showStateFlags
                && AtlasFlagVisibilityPolicy.showsRegionFlags(
                    cameraDistance: mapView.camera.centerCoordinateDistance,
                    maximumDistance: parent.regionFlagMaximumDistance)
            if parent.flagPresentation == .boundary {
                if regionFlagsVisible != regionFlagsShouldShow {
                    regionFlagsVisible = regionFlagsShouldShow
                    rebuildOverlays()
                }
            } else {
                setRegionFlagsVisible(regionFlagsShouldShow)
            }
            schedulePhotoViewportRefresh()
            scheduleCityAccessibilityUpdate(on: mapView)
            scheduleCityViewportRefresh()
            scheduleFlagViewportRefresh()
        }
        // MARK: Photo pins (dots at photo spots, only when zoomed in)

        private func schedulePhotoViewportRefresh() {
            photoViewportRefresh?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.isSurfaceActive else { return }
                self.updatePhotoPins()
                self.updatePhotoBubbles()
                self.updatePhotoRoutes()
            }
            photoViewportRefresh = work
            DispatchQueue.main.asyncAfter(
                deadline: .now() + AtlasPhotoViewportRefreshPolicy.delaySeconds,
                execute: work)
        }

        /// Cap rendered dots (sampled across what's visible) so a dense city stays smooth.
        static let maxPhotoPins = 600
        private static let photoDot = makePhotoDot()

        /// Show photo dots for the points in view (sampled to `maxPhotoPins`) when enabled AND zoomed
        /// in past `photoPinDistance`; otherwise clear them. Recomputed on every region change.
        /// Whether photo dots are currently on the map, so the every-region-change call can bail
        /// without enumerating the full annotation list in the common zoomed-out case.
        private var photoDotsPresent = false

        func updatePhotoPins() {
            guard let map else { return }
            let zoomedIn = map.camera.centerCoordinateDistance < parent.photoPinDistance
            guard parent.maplightRadius == nil, parent.showPhotoPins,
                  !parent.photoSpots.isEmpty, zoomedIn else {
                if photoDotsPresent {
                    map.removeAnnotations(map.annotations.compactMap { $0 as? PhotoDotAnnotation })
                    photoDotsPresent = false
                }
                return
            }
            let existing = map.annotations.compactMap { $0 as? PhotoDotAnnotation }
            let rect = map.visibleMapRect
            var visible = parent.photoSpots.filter { rect.contains(MKMapPoint($0.coordinate)) }
            if visible.count > Self.maxPhotoPins {   // thin a dense view evenly
                let step = Double(visible.count) / Double(Self.maxPhotoPins)
                visible = (0..<Self.maxPhotoPins).map { visible[Int(Double($0) * step)] }
            }
            // Diff by asset id: drop dots that left the view, add only genuinely-new ones. This keeps
            // existing dots put while panning (no re-pop) and lets `didAdd` animate just the new ones.
            let wantIDs = Set(visible.map(\.id))
            let haveIDs = Set(existing.map(\.assetID))
            let toRemove = existing.filter { !wantIDs.contains($0.assetID) }
            if !toRemove.isEmpty { map.removeAnnotations(toRemove) }
            let toAdd = visible.filter { !haveIDs.contains($0.id) }
            if !toAdd.isEmpty {
                map.addAnnotations(toAdd.map { s in
                    let a = PhotoDotAnnotation(); a.coordinate = s.coordinate; a.image = Self.photoDot; a.assetID = s.id; return a
                })
            }
            photoDotsPresent = !wantIDs.isEmpty
            Log.atlas.debug("MapKit photo pins: +\(toAdd.count, privacy: .public) -\(toRemove.count, privacy: .public), \(wantIDs.count, privacy: .public) shown")
        }

        // MARK: Photos overlay (zoom-dependent thumbnail bubbles)

        fileprivate static let photoBubbleImageCache: NSCache<NSString, UIImage> = {
            let cache = NSCache<NSString, UIImage>()
            cache.countLimit = PhotoBubbleThumbnailCachePolicy.countLimit
            cache.totalCostLimit = PhotoBubbleThumbnailCachePolicy.totalCostLimitBytes
            return cache
        }()

        func updatePhotoBubbles() {
            guard let map else { return }
            photoBubbleProjectionTask?.cancel()
            photoBubbleGeneration &+= 1
            let generation = photoBubbleGeneration
            guard parent.maplightRadius == nil, parent.showPhotoBubbles,
                  !parent.photoBubblePoints.isEmpty else {
                clearPhotoBubbles(from: map)
                return
            }

            let distance = map.camera.centerCoordinateDistance
            let viewport = Self.photoBubbleViewport(for: map.visibleMapRect)
            let points = parent.photoBubblePoints
            photoBubbleProjectionTask = Task { [weak self, weak map] in
                let clusters = await Task.detached(priority: .utility) {
                    PhotoBubbleProjection.clusters(
                        points: points, cameraDistance: distance, viewport: viewport)
                }.value
                guard let self, let map, !Task.isCancelled,
                      generation == self.photoBubbleGeneration else { return }
                self.applyPhotoBubbleClusters(clusters, cameraDistance: distance, to: map)
            }
        }

        private func applyPhotoBubbleClusters(
            _ clusters: [PhotoBubbleCluster], cameraDistance: CLLocationDistance,
            to map: MKMapView
        ) {
            let diameter = CGFloat(PhotoBubbleProjection.bubbleDiameter(
                cameraDistance: cameraDistance))
            let desired = Dictionary(uniqueKeysWithValues: clusters.map { ($0.id, $0) })
            let removals = photoBubbleAnnotations.compactMap { id, annotation in
                desired[id] == nil ? annotation : nil
            }
            for annotation in removals {
                photoBubbleAnnotations[annotation.clusterID] = nil
                photoBubbleThumbnailTasks[annotation.clusterID]?.cancel()
                photoBubbleThumbnailTasks[annotation.clusterID] = nil
            }
            if !removals.isEmpty { map.removeAnnotations(removals) }

            var additions: [PhotoBubbleAnnotation] = []
            for cluster in clusters {
                if let annotation = photoBubbleAnnotations[cluster.id] {
                    let representativeChanged = annotation.representativeAssetID
                        != cluster.representativeAssetID
                    annotation.coordinate = CLLocationCoordinate2D(
                        latitude: cluster.latitude, longitude: cluster.longitude)
                    annotation.count = cluster.count
                    annotation.assetIDs = cluster.assetIDs
                    annotation.representativeAssetID = cluster.representativeAssetID
                    annotation.diameter = diameter
                    if let view = map.view(for: annotation) {
                        view.image = Self.photoBubbleImage(
                            thumbnail: Self.photoBubbleImageCache.object(
                                forKey: cluster.representativeAssetID as NSString),
                            count: cluster.count, diameter: diameter)
                        if representativeChanged {
                            schedulePhotoBubbleThumbnail(for: annotation, view: view)
                        }
                    }
                    continue
                }
                let annotation = PhotoBubbleAnnotation()
                annotation.clusterID = cluster.id
                annotation.coordinate = CLLocationCoordinate2D(
                    latitude: cluster.latitude, longitude: cluster.longitude)
                annotation.count = cluster.count
                annotation.assetIDs = cluster.assetIDs
                annotation.representativeAssetID = cluster.representativeAssetID
                annotation.diameter = diameter
                photoBubbleAnnotations[cluster.id] = annotation
                additions.append(annotation)
            }
            if !additions.isEmpty { map.addAnnotations(additions) }
            PerfStore.shared.updateDataCounts([
                "atlasPhotoBubbleSourcePoints": pointsCountForDiagnostics,
                "atlasPhotoBubbles": clusters.count,
            ])
            #if DEBUG || BENCH
            BenchProbe.shared.updatePhotoBubbles(
                sourcePoints: pointsCountForDiagnostics, bubbles: clusters.count)
            #endif
            Log.atlas.debug(
                "Photos overlay: \(clusters.count, privacy: .public) bubbles from \(self.parent.photoBubblePoints.count, privacy: .public) points")
        }

        private var pointsCountForDiagnostics: Int { parent.photoBubblePoints.count }

        private static func photoBubbleViewport(for rawRect: MKMapRect) -> PhotoBubbleViewport? {
            let world = MKMapRect.world
            if rawRect.width >= world.width * 0.90 { return nil }
            let rect = rawRect.insetBy(
                dx: -rawRect.width * 0.18, dy: -rawRect.height * 0.18)
            let northWest = MKMapPoint(x: rect.minX, y: rect.minY).coordinate
            let southEast = MKMapPoint(x: rect.maxX, y: rect.maxY).coordinate
            let west = normalizedLongitude(northWest.longitude)
            let east = normalizedLongitude(southEast.longitude)
            return PhotoBubbleViewport(
                minimumLatitude: max(-90, min(northWest.latitude, southEast.latitude)),
                maximumLatitude: min(90, max(northWest.latitude, southEast.latitude)),
                westernLongitude: west, easternLongitude: east,
                crossesDateLine: west > east)
        }

        private static func normalizedLongitude(_ raw: Double) -> Double {
            var value = raw.truncatingRemainder(dividingBy: 360)
            if value < -180 { value += 360 }
            if value >= 180 { value -= 360 }
            return value
        }

        private func clearPhotoBubbles(from map: MKMapView) {
            photoBubbleProjectionTask?.cancel()
            photoBubbleProjectionTask = nil
            photoBubbleThumbnailTasks.values.forEach { $0.cancel() }
            photoBubbleThumbnailTasks.removeAll(keepingCapacity: true)
            guard !photoBubbleAnnotations.isEmpty else { return }
            map.removeAnnotations(Array(photoBubbleAnnotations.values))
            photoBubbleAnnotations.removeAll(keepingCapacity: true)
            PerfStore.shared.updateDataCounts(["atlasPhotoBubbles": 0])
            #if DEBUG || BENCH
            BenchProbe.shared.updatePhotoBubbles(
                sourcePoints: parent.photoBubblePoints.count, bubbles: 0)
            #endif
        }

        private static let photoBubbleThumbnailGate = PhotoBubbleThumbnailGate()

        private static func loadPhotoBubbleThumbnail(assetID: String) async -> UIImage? {
            if let cached = photoBubbleImageCache.object(forKey: assetID as NSString) {
                return cached
            }
            guard await photoBubbleThumbnailGate.acquire() else { return nil }
            if let cached = photoBubbleImageCache.object(forKey: assetID as NSString) {
                await photoBubbleThumbnailGate.release()
                return cached
            }
            let image = await loadPhotoBubbleThumbnailUnthrottled(assetID: assetID)
            await photoBubbleThumbnailGate.release()
            if let image {
                let width = image.cgImage?.width ?? Int(image.size.width * image.scale)
                let height = image.cgImage?.height ?? Int(image.size.height * image.scale)
                photoBubbleImageCache.setObject(
                    image, forKey: assetID as NSString,
                    cost: PhotoBubbleThumbnailCachePolicy.estimatedCostBytes(
                        width: width, height: height))
            }
            return image
        }

        private static func loadPhotoBubbleThumbnailUnthrottled(
            assetID: String
        ) async -> UIImage? {
            let image: UIImage?
            if PhotoMetadataStore.isImmich(assetID) {
                if let client = ImmichConfig.client(),
                   let data = await client.thumbnail(
                    assetID: PhotoMetadataStore.immichAssetID(assetID)) {
                    image = UIImage(data: data)
                } else {
                    image = nil
                }
            } else {
                guard PhotoAccessSnapshotStore.allows(assetID),
                      let asset = PHAsset.fetchAssets(
                        withLocalIdentifiers: [assetID], options: nil).firstObject else {
                    return nil
                }
                image = await withCheckedContinuation { continuation in
                    let oneShot = PhotoBubbleImageContinuation(continuation)
                    let options = PHImageRequestOptions()
                    options.isNetworkAccessAllowed = true
                    options.deliveryMode = .highQualityFormat
                    options.resizeMode = .fast
                    PHImageManager.default().requestImage(
                        for: asset, targetSize: CGSize(width: 180, height: 180),
                        contentMode: .aspectFill, options: options
                    ) { result, info in
                        let cancelled = info?[PHImageCancelledKey] as? Bool ?? false
                        let error = info?[PHImageErrorKey] as? Error
                        let degraded = info?[PHImageResultIsDegradedKey] as? Bool ?? false
                        if cancelled || error != nil { oneShot.finish(nil) }
                        else if !degraded { oneShot.finish(result) }
                    }
                }
            }
            return image
        }

        private static func photoBubbleImage(
            thumbnail: UIImage?, count: Int, diameter: CGFloat
        ) -> UIImage {
            let size = CGSize(width: diameter + 6, height: diameter + 14)
            return UIGraphicsImageRenderer(size: size).image { context in
                let circle = CGRect(x: 3, y: 3, width: diameter, height: diameter)
                context.cgContext.setShadow(
                    offset: CGSize(width: 0, height: 3), blur: 7,
                    color: UIColor.black.withAlphaComponent(0.38).cgColor)
                let path = UIBezierPath(ovalIn: circle)
                UIColor.secondarySystemBackground.setFill()
                path.fill()
                context.cgContext.saveGState()
                path.addClip()
                if let thumbnail {
                    thumbnail.draw(in: circle)
                } else {
                    UIColor.systemGray5.setFill()
                    UIRectFill(circle)
                    let iconSize = max(16, diameter * 0.36)
                    let icon = UIImage(systemName: "photo.fill")?.withTintColor(.secondaryLabel)
                    icon?.draw(in: CGRect(
                        x: circle.midX - iconSize / 2, y: circle.midY - iconSize / 2,
                        width: iconSize, height: iconSize))
                }
                context.cgContext.restoreGState()
                context.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
                UIColor.white.withAlphaComponent(0.95).setStroke()
                path.lineWidth = 2.5
                path.stroke()
                if count > 1 {
                    let text = count > 999 ? "999+" : "\(count)"
                    let font = UIFont.systemFont(ofSize: 11, weight: .bold)
                    let attributes: [NSAttributedString.Key: Any] = [
                        .font: font, .foregroundColor: UIColor.white,
                    ]
                    let textSize = (text as NSString).size(withAttributes: attributes)
                    let badge = CGRect(
                        x: size.width - textSize.width - 14, y: diameter - 8,
                        width: textSize.width + 11, height: 20)
                    UIColor.black.withAlphaComponent(0.78).setFill()
                    UIBezierPath(roundedRect: badge, cornerRadius: 10).fill()
                    (text as NSString).draw(
                        at: CGPoint(x: badge.minX + 5.5, y: badge.minY + 3),
                        withAttributes: attributes)
                }
            }
        }

        private func schedulePhotoBubbleThumbnail(
            for bubble: PhotoBubbleAnnotation, view: MKAnnotationView
        ) {
            let expectedID = bubble.representativeAssetID
            let clusterID = bubble.clusterID
            photoBubbleThumbnailTasks[clusterID]?.cancel()
            photoBubbleThumbnailTasks[clusterID] = Task { [weak self, weak view, weak bubble] in
                let thumbnail = await Self.loadPhotoBubbleThumbnail(assetID: expectedID)
                defer {
                    if bubble?.representativeAssetID == expectedID {
                        self?.photoBubbleThumbnailTasks[clusterID] = nil
                    }
                }
                guard let thumbnail, !Task.isCancelled,
                      let view, let bubble,
                      (view.annotation as? PhotoBubbleAnnotation) === bubble,
                      bubble.representativeAssetID == expectedID else { return }
                view.image = Self.photoBubbleImage(
                    thumbnail: thumbnail, count: bubble.count,
                    diameter: bubble.diameter)
            }
        }

        // MARK: Photo Routes (chronological arrows, 2D or globe + close zoom only)

        private var movementOverlays: [String: MovementAtlasOverlay] = [:]

        func updateMovementRoutes() {
            guard let map else { return }
            let visible = map.visibleMapRect.insetBy(dx: -map.visibleMapRect.width * 0.1, dy: -map.visibleMapRect.height * 0.1)
            let paths = parent.maplightRadius == nil ? parent.movementPaths : []
            let desired = Dictionary(paths.filter {
                Self.routeMapRect($0.boundingCoordinates).intersects(visible)
            }.map { ("\(parent.movementProjectionRevision):\($0.id)", $0.coordinates) }, uniquingKeysWith: { _, latest in latest })
            let removed = movementOverlays.filter { desired[$0.key] == nil }
            map.removeOverlays(Array(removed.values))
            for key in removed.keys { movementOverlays[key] = nil }
            for (key, path) in desired where movementOverlays[key] == nil {
                var coordinates = path.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                guard coordinates.count > 1 else { continue }
                let overlay = MovementAtlasOverlay(coordinates: &coordinates, count: coordinates.count)
                overlay.routeKey = key; movementOverlays[key] = overlay
                map.addOverlay(overlay, level: .aboveRoads)
            }
        }

        private var importedRouteOverlays: [String: PhotoRouteOverlay] = [:]
        func updateImportedRoutes() {
            guard let map else { return }
            let rect = map.visibleMapRect.insetBy(dx: -map.visibleMapRect.width * 0.08, dy: -map.visibleMapRect.height * 0.08)
            let metersPerPixel = map.visibleMapRect.width / max(1, map.bounds.width)
                * MKMetersPerMapPointAtLatitude(map.centerCoordinate.latitude)
            let level = ImportedRouteGeometry.displayLevel(metersPerPixel: metersPerPixel,
                cameraDistance: map.camera.centerCoordinateDistance, viewportHeight: Double(map.bounds.height))
            let styleKey = parent.photoSignature
            let desired = Dictionary(uniqueKeysWithValues: parent.importedRoutePaths.filter {
                ImportedRouteGeometry.intersects($0.bounds, viewport: rect)
            }.map { ("\(styleKey):\($0.id):\(level)", $0.levels[level]) })
            let removed = importedRouteOverlays.filter { desired[$0.key] == nil }
            map.removeOverlays(Array(removed.values))
            for key in removed.keys { importedRouteOverlays[key] = nil }
            for (key, path) in desired where importedRouteOverlays[key] == nil {
                var coordinates = path.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                guard coordinates.count > 1 else { continue }
                let overlay = PhotoRouteOverlay(coordinates: &coordinates, count: coordinates.count)
                overlay.routeKey = key
                overlay.routeStyle = parent.photoRouteStyle
                overlay.tint = Color(hexRGBA: parent.photoRouteStyle.colorHex).map { UIColor($0) } ?? .systemBlue
                importedRouteOverlays[key] = overlay
                map.addOverlay(overlay, level: .aboveRoads)
            }
        }

        static let maximumPhotoRouteLegs = 180
        static let maximumPhotoRouteLabels = 28

        func updatePhotoRoutes() {
            updateImportedRoutes()
            updateMovementRoutes()
            guard let map else { return }
            #if DEBUG || BENCH
            if parent.interactive {
                BenchProbe.shared.updatePhotoRouteCamera(map.camera.centerCoordinateDistance,
                    latitude: map.camera.centerCoordinate.latitude, longitude: map.camera.centerCoordinate.longitude,
                    pitch: Double(map.camera.pitch), heading: map.camera.heading)
            }
            #endif
            let zoomedIn = map.camera.centerCoordinateDistance < parent.photoPinDistance
            guard parent.maplightRadius == nil, !parent.photoRouteSegments.isEmpty, zoomedIn else {
                clearPhotoRoutes(from: map)
                return
            }

            let visibleRect = map.visibleMapRect.insetBy(
                dx: -map.visibleMapRect.width * 0.08,
                dy: -map.visibleMapRect.height * 0.08)
            let prepared = parent.preparedPhotoRouteSegments.count == parent.photoRouteSegments.count
                ? parent.preparedPhotoRouteSegments
                : PhotoRouteProjection.prepareForDisplay(parent.photoRouteSegments)
            var visible = prepared.compactMap { prepared
                -> PreparedPhotoRouteSegment? in
                guard prepared.paths.contains(where: {
                    Self.routeMapRect($0).intersects(visibleRect)
                })
                else { return nil }
                return prepared
            }
            if visible.count > Self.maximumPhotoRouteLegs {
                let stride = Double(visible.count) / Double(Self.maximumPhotoRouteLegs)
                visible = (0..<Self.maximumPhotoRouteLegs).map {
                    visible[Int(Double($0) * stride)]
                }
            }

            let tint = Color(hexRGBA: parent.photoRouteStyle.colorHex).map { UIColor($0) }
                ?? .systemBlue
            let styleKey = parent.photoSignature
            var desiredOverlays: [String: (PhotoRouteSegment, [PhotoRouteCoordinate])] = [:]
            for prepared in visible {
                let segment = prepared.segment
                for (part, path) in prepared.paths.enumerated()
                    where Self.routeMapRect(path).intersects(visibleRect) {
                    desiredOverlays["\(styleKey):\(segment.id):\(part)"] = (segment, path)
                }
            }

            let overlayRemovals = photoRouteOverlays.compactMap { key, overlay in
                desiredOverlays[key] == nil ? overlay : nil
            }
            for overlay in overlayRemovals { photoRouteOverlays[overlay.routeKey] = nil }
            if !overlayRemovals.isEmpty {
                updatePhotoRoutePresentation {
                    map.removeOverlays(overlayRemovals)
                }
            }

            var overlayAdditions: [PhotoRouteOverlay] = []
            for (key, value) in desiredOverlays where photoRouteOverlays[key] == nil {
                var coordinates = value.1.map {
                    CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                }
                guard coordinates.count > 1 else { continue }
                let overlay = PhotoRouteOverlay(
                    coordinates: &coordinates, count: coordinates.count)
                overlay.routeKey = key
                overlay.tint = tint
                overlay.routeStyle = parent.photoRouteStyle
                photoRouteOverlays[key] = overlay
                overlayAdditions.append(overlay)
            }
            if !overlayAdditions.isEmpty {
                updatePhotoRoutePresentation {
                    map.addOverlays(overlayAdditions, level: .aboveRoads)
                }
            }

            let labelStride = max(1, Int(ceil(
                Double(visible.count) / Double(Self.maximumPhotoRouteLabels))))
            var desiredLabels: [String: (PhotoRouteCoordinate, String)] = [:]
            if parent.photoRouteStyle.labelStyle != .none {
                for (index, value) in visible.enumerated() where index % labelStride == 0 {
                    let segment = value.segment
                    let midpoint = value.midpoint
                    guard visibleRect.contains(MKMapPoint(CLLocationCoordinate2D(
                        latitude: midpoint.latitude, longitude: midpoint.longitude))),
                          let label = PhotoRouteLabelFormatter.label(
                            for: segment, style: parent.photoRouteStyle.labelStyle,
                            locale: parent.photoRouteLocale) else { continue }
                    desiredLabels["\(styleKey):label:\(segment.id)"] = (midpoint, label)
                }
            }

            let labelRemovals = photoRouteLabels.compactMap { key, label in
                desiredLabels[key] == nil ? label : nil
            }
            for label in labelRemovals { photoRouteLabels[label.routeKey] = nil }
            if !labelRemovals.isEmpty {
                updatePhotoRoutePresentation {
                    map.removeAnnotations(labelRemovals)
                }
            }
            var labelAdditions: [PhotoRouteLabelAnnotation] = []
            for (key, value) in desiredLabels where photoRouteLabels[key] == nil {
                let label = PhotoRouteLabelAnnotation()
                label.routeKey = key
                label.text = value.1
                label.tint = tint
                label.coordinate = CLLocationCoordinate2D(
                    latitude: value.0.latitude, longitude: value.0.longitude)
                photoRouteLabels[key] = label
                labelAdditions.append(label)
            }
            if !labelAdditions.isEmpty {
                updatePhotoRoutePresentation {
                    map.addAnnotations(labelAdditions)
                }
            }

            if parent.interactive {
                PerfStore.shared.updateDataCounts([
                    "atlasPhotoRouteSourceLegs": parent.photoRouteSegments.count,
                    "atlasPhotoRouteVisibleLegs": photoRouteOverlays.count,
                    "atlasPhotoRouteLabels": photoRouteLabels.count,
                ])
                #if DEBUG || BENCH
                BenchProbe.shared.updatePhotoRoutes(
                    sourceLegs: parent.photoRouteSegments.count,
                    visibleLegs: photoRouteOverlays.count)
                #endif
            }
            Log.atlas.debug("Photo Routes: \(self.photoRouteOverlays.count, privacy: .public) path(s), \(self.photoRouteLabels.count, privacy: .public) label(s)")
        }

        private func updatePhotoRoutePresentation(_ updates: () -> Void) {
            if parent.photoRouteMotionEnabled {
                updates()
            } else {
                UIView.performWithoutAnimation(updates)
            }
        }

        private func clearPhotoRoutes(from map: MKMapView) {
            if !photoRouteOverlays.isEmpty { map.removeOverlays(Array(photoRouteOverlays.values)) }
            if !photoRouteLabels.isEmpty { map.removeAnnotations(Array(photoRouteLabels.values)) }
            photoRouteOverlays.removeAll(keepingCapacity: true)
            photoRouteLabels.removeAll(keepingCapacity: true)
            // Source metadata can be valid while zoom gating intentionally shows no routes.
            // Report it even if this renderer has not displayed an overlay yet (including after
            // a memory-pressure replacement), rather than diagnosing it as a missing library.
            guard parent.interactive else { return }
            PerfStore.shared.updateDataCounts([
                "atlasPhotoRouteSourceLegs": parent.photoRouteSegments.count,
                "atlasPhotoRouteVisibleLegs": 0, "atlasPhotoRouteLabels": 0,
            ])
            #if DEBUG || BENCH
            BenchProbe.shared.updatePhotoRoutes(
                sourceLegs: parent.photoRouteSegments.count, visibleLegs: 0)
            #endif
        }

        private static func routeMapRect(_ path: [PhotoRouteCoordinate]) -> MKMapRect {
            var rect = MKMapRect.null
            for coordinate in path {
                let point = MKMapPoint(CLLocationCoordinate2D(
                    latitude: coordinate.latitude, longitude: coordinate.longitude))
                rect = rect.union(MKMapRect(
                    x: point.x, y: point.y, width: 1, height: 1))
            }
            return rect
        }

        /// Animate freshly-added photo dots in with a small spring pop + fade, so they don't just appear.
        func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
            // Clustering can finish after regionDidChange's first visibility pass. Refresh when
            // MapKit actually installs the newly separated annotation views as well.
            if views.contains(where: { $0.annotation is CityAnnotation
                || $0.annotation is ClockCityAnnotation || $0.annotation is MKClusterAnnotation }) {
                scheduleCityAccessibilityUpdate(on: mapView)
            }
            for v in views where v.annotation is PhotoDotAnnotation
                || v.annotation is PhotoBubbleAnnotation {
                guard parent.mapMotionEnabled else {
                    v.alpha = 1
                    v.transform = .identity
                    continue
                }
                v.alpha = 0
                v.transform = CGAffineTransform(scaleX: 0.1, y: 0.1)
                UIView.animate(withDuration: 0.34, delay: 0, usingSpringWithDamping: 0.6,
                               initialSpringVelocity: 0.4, options: [.curveEaseOut, .allowUserInteraction]) {
                    v.alpha = 1
                    v.transform = .identity
                }
            }
        }

        private func scheduleCityAccessibilityUpdate(on mapView: MKMapView) {
            cityAccessibilityUpdate?.cancel()
            guard !parent.cityPins.isEmpty || !parent.clockCityPins.isEmpty else { return }
            let work = DispatchWorkItem { [weak self, weak mapView] in
                guard let self, let mapView else { return }
                self.updateCityAccessibility(on: mapView)
            }
            cityAccessibilityUpdate = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }

        private func clusteredCityIdentifiers(on mapView: MKMapView) -> Set<ObjectIdentifier> {
            // MapKit can retain a retired cluster in annotations after its member pins separate.
            // Only a cluster actually displayed in this viewport may hide those member targets.
            Set(mapView.annotations.compactMap { $0 as? MKClusterAnnotation }
                .filter { cluster in
                    guard let view = mapView.view(for: cluster), view.superview != nil,
                          !view.isHidden, view.alpha > 0.01 else { return false }
                    return mapView.bounds.intersects(view.convert(view.bounds, to: mapView))
                }
                .flatMap(\.memberAnnotations)
                .filter { $0 is CityAnnotation || $0 is ClockCityAnnotation }
                .map(ObjectIdentifier.init))
        }

        private func updateCityAccessibility(on mapView: MKMapView) {
            let clusteredCities = clusteredCityIdentifiers(on: mapView)
            for city in mapView.annotations
                .filter({ $0 is CityAnnotation || $0 is ClockCityAnnotation }) {
                guard let view = mapView.view(for: city) else { continue }
                let frame = view.convert(view.bounds, to: mapView)
                let visible = !clusteredCities.contains(ObjectIdentifier(city))
                    && mapView.bounds.intersects(frame)
                view.isAccessibilityElement = visible
                view.accessibilityElementsHidden = !visible
            }
            for label in mapView.annotations.compactMap({ $0 as? TimeZoneSliceAnnotation }) {
                guard let view = mapView.view(for: label) else { continue }
                let frame = view.convert(view.bounds, to: mapView)
                let visible = mapView.bounds.intersects(frame)
                view.isAccessibilityElement = visible
                view.accessibilityElementsHidden = !visible
            }
        }

        /// A small warm dot with a white ring + soft shadow, legible on both bright and dark imagery.
        private static func makePhotoDot() -> UIImage {
            let d: CGFloat = 9, pad: CGFloat = 2.5
            let size = CGSize(width: d + pad * 2, height: d + pad * 2)
            let format = UIGraphicsImageRendererFormat(); format.opaque = false
            return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
                let cg = ctx.cgContext
                let rect = CGRect(x: pad, y: pad, width: d, height: d)
                cg.setShadow(offset: .zero, blur: 2.2, color: UIColor(white: 0, alpha: 0.6).cgColor)
                UIColor(red: 1.0, green: 0.82, blue: 0.27, alpha: 1).setFill()
                UIBezierPath(ovalIn: rect).fill()
                cg.setShadow(offset: .zero, blur: 0, color: nil)
                let ring = UIBezierPath(ovalIn: rect.insetBy(dx: 0.6, dy: 0.6))
                ring.lineWidth = 1.2; UIColor.white.setStroke(); ring.stroke()
            }
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let cluster = annotation as? MKClusterAnnotation {
                let v = (mapView.dequeueReusableAnnotationView(withIdentifier: "cityCluster")
                    as? CityMarkerAnnotationView)
                    ?? CityMarkerAnnotationView(annotation: annotation, reuseIdentifier: "cityCluster")
                v.annotation = annotation
                let cityMembers = cluster.memberAnnotations.compactMap { $0 as? CityAnnotation }
                let clockMembers = cluster.memberAnnotations.compactMap { $0 as? ClockCityAnnotation }
                v.markerTintColor = cityMembers.first?.tint
                    ?? (clockMembers.contains(where: \.selected) ? .systemYellow : .systemIndigo)
                v.glyphText = "\(cityMembers.count + clockMembers.count)"
                v.glyphImage = nil
                v.canShowCallout = false
                v.titleVisibility = .hidden
                v.subtitleVisibility = .hidden
                v.displayPriority = .required
                v.isAccessibilityElement = true
                v.accessibilityElementsHidden = false
                v.accessibilityLabel = clockMembers.isEmpty
                    ? String(localized: "Cities") : String(localized: "Clock cities")
                v.accessibilityValue = "\(cityMembers.count + clockMembers.count)"
                v.accessibilityIdentifier = clockMembers.isEmpty
                    ? "atlas.cityCluster" : "atlas.timeZone.cityCluster"
                v.onActivate = { [weak self, weak mapView, weak cluster] in
                    guard let self, let mapView, let cluster else { return }
                    _ = self.performAnnotationAction(cluster, on: mapView)
                    mapView.deselectAnnotation(cluster, animated: false)
                }
                v.onTouchDown = { [weak self] in self?.pauseForTouch() }
                v.onTouchUp = { [weak self] in self?.resumeSpinIfIdle() }
                return v
            }
            if let city = annotation as? CityAnnotation {
                let v = (mapView.dequeueReusableAnnotationView(withIdentifier: "markedCity")
                    as? CityMarkerAnnotationView)
                    ?? CityMarkerAnnotationView(annotation: annotation, reuseIdentifier: "markedCity")
                v.annotation = annotation
                v.markerTintColor = city.tint
                v.glyphText = nil
                let pin = parent.cityPins.first(where: { $0.markID == city.markID })
                let kind = pin?.kind ?? .city
                if let asset = pin?.assetSymbol, let image = UIImage(named: asset) {
                    v.glyphImage = image.withRenderingMode(.alwaysTemplate)
                } else {
                    v.glyphImage = UIImage(systemName: pin?.symbol
                        ?? (kind == .custom ? "mappin" : kind.systemImage))
                }
                v.canShowCallout = false
                v.titleVisibility = .adaptive
                v.displayPriority = .defaultHigh
                v.clusteringIdentifier = "marked-cities"
                // MapKit may create thousands of member views while it is still clustering a large
                // library. Keep members out of the accessibility tree until the settled visibility
                // pass exposes only the on-screen, non-clustered cities. Otherwise VoiceOver and
                // UI automation must traverse every hidden cluster member.
                v.isAccessibilityElement = false
                v.accessibilityElementsHidden = true
                v.accessibilityLabel = city.title ?? String(localized: "Cities")
                v.accessibilityIdentifier = "atlas.city"
                v.onActivate = { [weak self, weak mapView, weak city] in
                    guard let self, let mapView, let city else { return }
                    _ = self.performAnnotationAction(city, on: mapView)
                    mapView.deselectAnnotation(city, animated: false)
                }
                v.onTouchDown = { [weak self] in self?.pauseForTouch() }
                v.onTouchUp = { [weak self] in self?.resumeSpinIfIdle() }
                return v
            }
            if let city = annotation as? ClockCityAnnotation {
                let v = (mapView.dequeueReusableAnnotationView(withIdentifier: "clockCity")
                    as? CityMarkerAnnotationView)
                    ?? CityMarkerAnnotationView(annotation: annotation, reuseIdentifier: "clockCity")
                v.annotation = annotation
                v.markerTintColor = city.selected ? .systemYellow : .systemIndigo
                v.glyphText = nil
                v.glyphImage = UIImage(systemName: "clock.fill")
                v.canShowCallout = false
                v.titleVisibility = .adaptive
                v.displayPriority = city.selected ? .required : .defaultHigh
                v.clusteringIdentifier = "clock-cities"
                v.isAccessibilityElement = false
                v.accessibilityElementsHidden = true
                v.accessibilityLabel = city.title ?? String(localized: "Clock cities")
                v.accessibilityIdentifier = "atlas.timeZone.city.\(city.cityID)"
                v.onActivate = { [weak self, weak mapView, weak city] in
                    guard let self, let mapView, let city else { return }
                    _ = self.performAnnotationAction(city, on: mapView)
                    mapView.deselectAnnotation(city, animated: false)
                }
                v.onTouchDown = { [weak self] in self?.pauseForTouch() }
                v.onTouchUp = { [weak self] in self?.resumeSpinIfIdle() }
                return v
            }
            if let label = annotation as? TimeZoneSliceAnnotation {
                let v = mapView.dequeueReusableAnnotationView(withIdentifier: "timeZoneSlice")
                    ?? MKAnnotationView(annotation: annotation, reuseIdentifier: "timeZoneSlice")
                v.annotation = annotation
                v.image = Self.timeZoneSliceImage(time: label.timeText, offset: label.offsetText,
                                                selected: parent.selectedTimeZoneOffset == label.offsetMinutes)
                v.canShowCallout = false
                v.isEnabled = true
                v.accessibilityTraits = .button
                v.displayPriority = .required
                v.collisionMode = .rectangle
                // The settled viewport pass exposes only labels actually on screen. Off-map slice
                // labels otherwise remain in MapKit's accessibility tree and are expensive noise.
                v.isAccessibilityElement = false
                v.accessibilityElementsHidden = true
                v.accessibilityLabel = "\(label.timeText), \(label.offsetText)"
                v.accessibilityIdentifier = "atlas.timeZone.slice.\(label.offsetMinutes)"
                return v
            }
            if let label = annotation as? PhotoRouteLabelAnnotation {
                let v = mapView.dequeueReusableAnnotationView(withIdentifier: "photoRouteLabel")
                    ?? MKAnnotationView(annotation: annotation, reuseIdentifier: "photoRouteLabel")
                v.annotation = annotation
                v.image = Self.photoRouteLabelImage(text: label.text, tint: label.tint)
                v.canShowCallout = false
                v.isEnabled = false
                v.displayPriority = .defaultLow
                v.collisionMode = .rectangle
                v.isAccessibilityElement = true
                v.accessibilityLabel = String(localized: "Photo route")
                v.accessibilityValue = label.text
                v.accessibilityIdentifier = "atlas.photoRoute.label"
                return v
            }
            if let pin = annotation as? PinAnnotation {
                let v = mapView.dequeueReusableAnnotationView(withIdentifier: "pin")
                    ?? MKAnnotationView(annotation: annotation, reuseIdentifier: "pin")
                v.annotation = annotation
                v.image = pin.image
                v.centerOffset = CGPoint(x: 0, y: pin.centerOffsetY)
                v.canShowCallout = false
                v.isEnabled = false   // decorative: let touches/drags pass through to the map
                v.displayPriority = .required
                return v
            }
            if let dot = annotation as? PhotoDotAnnotation {
                let v = mapView.dequeueReusableAnnotationView(withIdentifier: "photodot")
                    ?? MKAnnotationView(annotation: annotation, reuseIdentifier: "photodot")
                v.annotation = annotation
                v.image = dot.image
                v.canShowCallout = false
                v.isEnabled = false              // decorative: taps fall through to the map
                v.displayPriority = .defaultLow  // MapKit declutters dense clusters
                return v
            }
            if let bubble = annotation as? PhotoBubbleAnnotation {
                let v = mapView.dequeueReusableAnnotationView(withIdentifier: "photoBubble")
                    as? PhotoBubbleAnnotationView
                    ?? PhotoBubbleAnnotationView(annotation: annotation, reuseIdentifier: "photoBubble")
                v.annotation = annotation
                v.image = Self.photoBubbleImage(
                    thumbnail: Self.photoBubbleImageCache.object(
                        forKey: bubble.representativeAssetID as NSString),
                    count: bubble.count, diameter: bubble.diameter)
                v.canShowCallout = false
                v.isEnabled = true
                v.displayPriority = .required
                v.collisionMode = .circle
                v.isAccessibilityElement = true
                v.accessibilityLabel = String(localized: "Photo memories")
                v.accessibilityValue = String(localized: "\(bubble.count) photos")
                v.accessibilityIdentifier = "atlas.photoBubble"
                v.onActivate = { [weak self, weak mapView, weak bubble] in
                    guard let self, let mapView, let bubble else { return }
                    _ = self.performAnnotationAction(bubble, on: mapView)
                    mapView.deselectAnnotation(bubble, animated: false)
                }
                schedulePhotoBubbleThumbnail(for: bubble, view: v)
                return v
            }
            if let flag = annotation as? FlagAnnotation {
                let v = mapView.dequeueReusableAnnotationView(withIdentifier: "flag")
                    ?? MKAnnotationView(annotation: annotation, reuseIdentifier: "flag")
                v.annotation = annotation
                v.image = flag.image
                v.canShowCallout = false
                // The map tap recognizer routes country taps explicitly. Keep the annotation view
                // disabled so panning can still begin over a flag.
                v.isEnabled = false
                v.displayPriority = flag.priority
                if let iso = flag.countryISO2 {
                    v.isAccessibilityElement = true
                    v.accessibilityLabel = Locale.current.localizedString(forRegionCode: iso) ?? iso
                    v.accessibilityIdentifier = "atlas.countryFlag.\(iso)"
                }
                return v
            }
            return nil
        }

        private static func photoRouteLabelImage(text: String, tint: UIColor) -> UIImage {
            let preferred = UIFont.preferredFont(forTextStyle: .caption2)
            let font = UIFont.systemFont(ofSize: preferred.pointSize, weight: .semibold)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: UIColor.label,
            ]
            let textSize = (text as NSString).size(withAttributes: attributes)
            let size = CGSize(
                width: min(190, ceil(textSize.width) + 16),
                height: ceil(textSize.height) + 9)
            let format = UIGraphicsImageRendererFormat.default()
            format.opaque = false
            return UIGraphicsImageRenderer(size: size, format: format).image { context in
                let rect = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
                context.cgContext.setShadow(
                    offset: CGSize(width: 0, height: 1), blur: 3,
                    color: UIColor.black.withAlphaComponent(0.24).cgColor)
                let capsule = UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2)
                UIColor.secondarySystemBackground.withAlphaComponent(0.94).setFill()
                capsule.fill()
                context.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
                tint.withAlphaComponent(0.75).setStroke()
                capsule.lineWidth = 1
                capsule.stroke()
                let clipped = (text as NSString)
                clipped.draw(
                    in: CGRect(
                        x: 8, y: (size.height - textSize.height) / 2,
                        width: size.width - 16, height: textSize.height),
                    withAttributes: attributes)
            }
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let annotation = view.annotation,
                  performAnnotationAction(annotation, on: mapView) else { return }
            mapView.deselectAnnotation(annotation, animated: false)
        }

        /// Open a city or expand a cluster, whichever input path reported it. Returns true when the
        /// annotation belonged to this feature.
        private func performAnnotationAction(_ annotation: MKAnnotation, on mapView: MKMapView) -> Bool {
            let key: String
            if let city = annotation as? CityAnnotation {
                key = "city:\(city.markID.uuidString)"
            } else if let city = annotation as? ClockCityAnnotation {
                key = "clock:\(city.cityID)"
            } else if let slice = annotation as? TimeZoneSliceAnnotation {
                key = "timeSlice:\(slice.offsetMinutes)"
            } else if let flag = annotation as? FlagAnnotation,
                      let iso = flag.countryISO2 {
                key = "country:\(iso)"
            } else if let bubble = annotation as? PhotoBubbleAnnotation {
                key = "photoBubble:\(bubble.clusterID)"
            } else if let cluster = annotation as? MKClusterAnnotation,
                      cluster.memberAnnotations.contains(where: {
                          $0 is CityAnnotation || $0 is ClockCityAnnotation
                      }) {
                key = "cluster:\(ObjectIdentifier(cluster).hashValue)"
            } else {
                return false
            }
            let now = CACurrentMediaTime()
            // A single physical tap is observed by the marker recognizer, MapKit's selection
            // delegate, and the Atlas fallback recognizer. After the first route changes SwiftUI
            // state, a later route can resolve the same screen point to a nearby annotation. Treat
            // every action inside this short window as the same tap, not only matching city keys,
            // so the intended marker cannot be immediately overwritten by its neighbor.
            if let lastAnnotationAction, AtlasAnnotationActionPolicy.suppressesDuplicate(
                elapsed: now - lastAnnotationAction.time,
                previousKey: lastAnnotationAction.key, candidateKey: key
            ) {
                return true
            }
            lastAnnotationAction = (key, now)

            if let city = annotation as? CityAnnotation {
                Log.atlas.info("Marked city annotation tapped")
                parent.onSelectCity?(city.markID)
                return true
            }
            if let city = annotation as? ClockCityAnnotation {
                Log.atlas.info("Clock city annotation tapped")
                parent.onSelectClockCity?(city.cityID)
                return true
            }
            if let slice = annotation as? TimeZoneSliceAnnotation {
                parent.onSelectTimeZoneOffset?(slice.offsetMinutes)
                return true
            }
            if let flag = annotation as? FlagAnnotation,
               let iso = flag.countryISO2 {
                Log.atlas.info("Country flag tapped: \(iso, privacy: .public)")
                parent.onSelectCountry?(iso)
                return true
            }
            if let bubble = annotation as? PhotoBubbleAnnotation {
                Log.atlas.info("Photo bubble tapped: \(bubble.count, privacy: .public) photos")
                parent.onSelectPhotoSpots?(bubble.assetIDs, bubble.coordinate)
                return true
            }
            guard let cluster = annotation as? MKClusterAnnotation else { return false }
            let cityIDs = cluster.memberAnnotations.compactMap { ($0 as? CityAnnotation)?.markID }
            if cityIDs.count > 1, cityIDs.count <= 12, let choose = parent.onSelectCityCluster {
                choose(cityIDs) { [weak self, weak mapView] in
                    guard let self, let mapView else { return }
                    self.zoomCluster(cluster, on: mapView)
                }
                Log.atlas.info("Opened crowded-place chooser")
                return true
            }
            zoomCluster(cluster, on: mapView)
            return true
        }

        private func zoomCluster(_ cluster: MKClusterAnnotation, on mapView: MKMapView) {
            var rect = cluster.memberAnnotations.reduce(MKMapRect.null) {
                $0.union(MKMapRect(origin: MKMapPoint($1.coordinate), size: MKMapSize(width: 1, height: 1)))
            }
            let padding = max(10_000, max(rect.width, rect.height) * 0.35)
            rect = rect.insetBy(dx: -padding, dy: -padding)
            markManipulated()
            let insets = UIEdgeInsets(top: 100, left: 60, bottom: 180, right: 60)
            let fitted = mapView.mapRectThatFits(rect, edgePadding: insets)
            if let distance = AtlasClusterZoomPolicy.repeatedFitDistance(
                currentWidth: mapView.visibleMapRect.width, fittedWidth: fitted.width,
                currentDistance: mapView.camera.centerCoordinateDistance) {
                let camera = MKMapCamera(lookingAtCenter: cluster.coordinate, fromDistance: distance,
                                         pitch: mapView.camera.pitch, heading: mapView.camera.heading)
                mapView.setCamera(camera, animated: parent.mapMotionEnabled)
                Log.atlas.info("Marked city cluster zoomed further (\(cluster.memberAnnotations.count, privacy: .public) places)")
            } else {
                mapView.setVisibleMapRect(rect, edgePadding: insets, animated: parent.mapMotionEnabled)
            }
            Log.atlas.info("Marked city cluster expanded (\(cluster.memberAnnotations.count, privacy: .public) cities)")
        }

        // MARK: Tap to open

        @objc func handleTap(_ g: UITapGestureRecognizer) {
            guard let map else { return }
            // Nothing should activate while a manipulation is still in progress. The short
            // post-pan delay is applied only after marker hit-testing below so a deliberate tap on
            // a visible annotation remains responsive as soon as the user's fingers are lifted.
            let secondsSincePan = CACurrentMediaTime() - lastUserPan
            if AtlasTapSuppressionPolicy.shouldSuppress(
                activeGestureCount: activeGestures,
                secondsSincePan: secondsSincePan,
                hitAnnotation: true
            ) { return }
            let pt = g.location(in: map)
            // Route annotation hits directly, then stop before resolving the coordinate underneath
            // the marker. MapKit's selection delegate remains a fallback for accessibility actions.
            var hitView: UIView? = map.hitTest(pt, with: nil)
            while let hit = hitView {
                if let annotationView = hit as? MKAnnotationView {
                    if let annotation = annotationView.annotation {
                        let handled = performAnnotationAction(annotation, on: map)
                        map.deselectAnnotation(annotation, animated: false)
                        if !handled, annotation is FlagAnnotation {
                            break
                        }
                    }
                    return
                }
                hitView = hit.superview
            }
            // MapKit sometimes returns one of its private marker subviews from hitTest without an
            // MKAnnotationView in that view's ancestor chain. Fall back to the visible annotation
            // frames so the marker still owns the tap instead of the coordinate underneath it.
            let clusteredCities = clusteredCityIdentifiers(on: map)
            let nearbyCityAnnotation = map.annotations.compactMap { annotation
                -> (annotation: MKAnnotation, score: CGFloat)? in
                if (annotation is CityAnnotation || annotation is ClockCityAnnotation),
                   clusteredCities.contains(ObjectIdentifier(annotation)) { return nil }
                guard annotation is CityAnnotation || annotation is ClockCityAnnotation
                        || annotation is TimeZoneSliceAnnotation
                        || (annotation as? MKClusterAnnotation)?.memberAnnotations
                            .contains(where: {
                                $0 is CityAnnotation || $0 is ClockCityAnnotation
                            }) == true,
                      let view = map.view(for: annotation),
                      view.superview != nil, !view.isHidden, view.alpha > 0.01 else { return nil }
                let targetBounds = CityMarkerAccessibilityPolicy.targetBounds(
                    for: view.bounds,
                    hitSlop: CityMarkerAnnotationView.hitSlop)
                let frame = view.convert(targetBounds, to: map)
                if frame.contains(pt) {
                    return (annotation, hypot(frame.midX - pt.x, frame.midY - pt.y))
                }
                // MapKit occasionally exposes a visible marker through accessibility while its
                // private hit-test view is stale after clustering or a pan. The map coordinate is
                // still authoritative; use a finger-sized proximity fallback so the tap cannot
                // fall through and select the place underneath the marker.
                let markerPoint = map.convert(annotation.coordinate, toPointTo: map)
                let proximity = CityMarkerHitPolicy.proximityDistance(
                    markerPoint: markerPoint, tapPoint: pt)
                guard proximity <= CityMarkerHitPolicy.proximityRadius else { return nil }
                return (annotation, CityMarkerHitPolicy.proximityRadius + proximity)
            }.min { $0.score < $1.score }?.annotation
            if let nearbyCityAnnotation {
                _ = performAnnotationAction(nearbyCityAnnotation, on: map)
                map.deselectAnnotation(nearbyCityAnnotation, animated: false)
                return
            }
            // A pan ending with almost no movement can be reported as a tap by MapKit. Preserve
            // the delay for photo dots, places, and other blank-map coordinate actions while still
            // allowing the explicit annotation paths above.
            if AtlasTapSuppressionPolicy.shouldSuppress(
                activeGestureCount: activeGestures,
                secondsSincePan: secondsSincePan,
                hitAnnotation: false
            ) { return }
            // First: did they tap on (or near) a photo pin? If so, gather the asset ids of every photo
            // dot within a small radius and show those photos instead of opening the place.
            if parent.maplightRadius == nil, parent.showPhotoPins, !parent.photoSpots.isEmpty,
               map.camera.centerCoordinateDistance < parent.photoPinDistance {
                let rect = map.visibleMapRect
                let ids = parent.photoSpots
                    .filter { rect.contains(MKMapPoint($0.coordinate)) }
                    .compactMap { s -> (String, CGFloat)? in
                        let p = map.convert(s.coordinate, toPointTo: map)
                        let d = hypot(p.x - pt.x, p.y - pt.y)
                        return d <= Self.photoTapRadius ? (s.id, d) : nil
                    }
                    .sorted { $0.1 < $1.1 }
                    .prefix(100)   // cap a dense cluster: nearest 100 photos keep the sheet + viewer bounded
                    .map { $0.0 }
                if !ids.isEmpty {
                    Log.atlas.info("MapKit photo pin tapped: \(ids.count, privacy: .public) photo(s)")
                    parent.onSelectPhotoSpots?(ids, map.convert(pt, toCoordinateFrom: map))
                    return
                }
            }
            let coord = map.convert(pt, toCoordinateFrom: map)
            let mapPointsPerPoint = map.visibleMapRect.size.width / max(Double(map.bounds.width), 1)
            let metersPerPoint = mapPointsPerPoint * MKMetersPerMapPointAtLatitude(coord.latitude)
            let choiceRadiusKm = min(
                max(metersPerPoint * Double(Self.placeChoiceTapRadius) / 1_000, 1.5),
                35)
            Log.atlas.debug("MapKit tap at \(coord.latitude, privacy: .public),\(coord.longitude, privacy: .public)")
            parent.onSelectCoordinate?(coord, choiceRadiusKm)
        }
        /// Tap slop (points) for hitting a photo dot.
        static let photoTapRadius: CGFloat = 26
        /// Radius around a blank-map tap that can reasonably represent the user's finger target.
        static let placeChoiceTapRadius: CGFloat = 32

        // MARK: Manipulation / Reset

        /// A finger landed: pause spin and cancel any pending idle resume.
        func pauseForTouch() {
            idleResume?.cancel()
            stopSpin()
        }

        /// Keep the camera steady while a visible Atlas layer is being rebuilt. This changes only
        /// presentation state: the user's auto-rotation preference remains enabled and resumes
        /// through the same bounded idle policy used after a pan.
        func pauseAutoRotationForContentMutation() {
            guard didApplyInitialContent, autoRotateOn, isSurfaceActive,
                  !spinPausedForCover else { return }
            manipulated = true
            idleResume?.cancel()
            stopSpin()
            scheduleIdleResume()
        }

        /// A touch lifted: a clean tap resumes the spin immediately; after a drag, schedule a resume so
        /// the globe starts spinning again once the user leaves it idle (and it's still zoomed out).
        func resumeSpinIfIdle() {
            if autoRotateOn && !manipulated { startSpin() }
            else if autoRotateOn { scheduleIdleResume() }
        }

        /// Resume spinning after a few seconds of no interaction, but only while zoomed out to the
        /// globe (spinning a zoomed-in view the user is examining would be jarring).
        private func scheduleIdleResume(
            after delay: TimeInterval = AtlasAutoRotationResumePolicy.idleDelay
        ) {
            idleResume?.cancel()
            guard autoRotateOn else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.autoRotateOn, self.activeGestures == 0,
                      let map = self.map, map.camera.centerCoordinateDistance > 8_000_000 else { return }
                self.manipulated = false
                self.startSpin()
            }
            idleResume = work
            DispatchQueue.main.asyncAfter(
                deadline: .now() + delay,
                execute: work)
        }

        private func scheduleSurfaceResume() {
            manipulated = true
            scheduleIdleResume(after: AtlasAutoRotationResumePolicy.surfaceActivationDelay)
        }

        @objc func handleManipulation(_ g: UIGestureRecognizer) {
            let id = ObjectIdentifier(g)
            switch g.state {
            case .began:
                lastUserPan = CACurrentMediaTime()
                if activeGestures == 0 { parent.onInteracting?(true) }
                activeGestureIDs.insert(id)
                markManipulated()
            case .changed:
                guard activeGestureIDs.contains(id) else { return }
                lastUserPan = CACurrentMediaTime()
            case .ended, .cancelled, .failed:
                // Pan/pinch/rotate recognizers commonly fail during an ordinary tap. A recognizer
                // that never began is not a manipulation and must not suppress the map's tap
                // handler or decrement another simultaneously active gesture.
                guard activeGestureIDs.remove(id) != nil else { return }
                lastUserPan = CACurrentMediaTime()
                if activeGestures == 0 {
                    parent.onInteracting?(false)
                    scheduleIdleResume()
                }
            default:
                break
            }
        }

        fileprivate func markManipulated() {
            idleResume?.cancel()
            stopSpin()
            // A temporary content/foreground pause also sets `manipulated`. A real gesture
            // must still tell Atlas to expose Reset, including the first pan after a fold.
            manipulated = true
            parent.onManipulated?()
            Log.atlas.debug("Atlas camera manipulation registered")
        }

        func resetView() {
            manipulated = false
            if let circle = distanceRadiusOverlay, let map {
                let rect = circle.boundingMapRect.insetBy(
                    dx: -circle.boundingMapRect.width * 0.18,
                    dy: -circle.boundingMapRect.height * 0.18)
                map.setVisibleMapRect(
                    rect, edgePadding: UIEdgeInsets(top: 120, left: 42, bottom: 220, right: 42),
                    animated: parent.mapMotionEnabled)
                Log.atlas.info("MapKit Atlas reset to radius extent")
            } else {
                let projection: AtlasProjectionKind = parent.baseMapStyle == .globe ? .globe : .standard
                let command = AtlasCameraResetPolicy.command(projection: projection)
                let cam = MKMapCamera(
                    lookingAtCenter: CLLocationCoordinate2D(
                        latitude: command.centerLatitude, longitude: command.centerLongitude),
                    fromDistance: parent.interactive ? command.distance : defaultDistance,
                    pitch: command.pitch, heading: command.heading)
                map?.setCamera(cam, animated: parent.mapMotionEnabled)
                Log.atlas.info("MapKit Atlas reset to default extent")
            }
            // Resume the idle spin after the re-frame animation settles.
            if autoRotateOn {
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + (parent.mapMotionEnabled ? 0.6 : 0)
                ) { [weak self] in
                    guard let self, self.autoRotateOn, !self.manipulated else { return }
                    self.startSpin()
                }
            }
        }

        func focusView() {
            guard let map, let coordinate = parent.focusCoordinate else { return }
            // Search focuses a close geographic view. Stop ambient world rotation before the
            // camera begins loading those tiles and leave it paused while zoomed in.
            idleResume?.cancel()
            stopSpin()
            manipulated = true
            let camera = MKMapCamera(
                lookingAtCenter: coordinate,
                fromDistance: max(40_000, parent.focusDistance), pitch: 0, heading: 0)
            map.setCamera(camera, animated: parent.mapMotionEnabled)
            Log.atlas.info("MapKit Atlas focused on search result")
        }

        // MARK: Idle spin

        func setAutoRotate(_ on: Bool) {
            autoRotateOn = on
            if on {
                manipulated = false   // turning the setting on is an explicit intent to spin again
                if !spinPausedForCover, isSurfaceActive { startSpin() }
            } else {
                // A retained TabView can receive one last MapKit callback after Atlas is hidden.
                // It is not user-visible render latency and must not leak into the next journey.
                cancelMutationRenderMeasurement()
                idleResume?.cancel()
                stopSpin()
            }
        }

        /// A sheet covering the map: stop the display link without touching the user's pan/idle
        /// state; on uncover, resume exactly where the spin semantics left off.
        var spinPausedForCover = false
        func setSpinPaused(_ paused: Bool) {
            spinPausedForCover = paused
            switch AtlasAutoRotationResumePolicy.action(
                enabled: autoRotateOn, surfaceActive: isSurfaceActive,
                covered: paused, manipulated: manipulated) {
            case .stopped:
                idleResume?.cancel()
                stopSpin()
                if paused { Log.atlas.debug("Idle spin paused (map covered)") }
            case .startNow:
                // Returning from a modal is not an explicit request to animate. Give MapKit and
                // the newly revealed controls a short quiet window, then honor auto-rotation.
                scheduleSurfaceResume()
            case .afterIdle:
                scheduleIdleResume()
            }
        }

        func setSurfaceActive(_ active: Bool) {
            isSurfaceActive = active
            // Do not toggle MKMapView.isHidden across a scene suspension. On affected iOS 26
            // releases, hidden -> visible creates a second tile/terrain renderer several seconds
            // after foregrounding. The app's window is already off screen in the background; stop
            // all optional work and interaction while letting this one map retain its render graph.
            map?.isUserInteractionEnabled = active
            if active {
                if parent.interactive, frameContext == nil {
                    PerformanceMonitor.shared.beginFrameContext("atlas")
                    frameContext = "atlas"
                }
                // SwiftUI's scene-phase update can arrive after UIKit's didBecomeActive callback.
                // Restore here too so either ordering returns the retained surface with content.
                schedulePresentationOverlayRestore()
                switch AtlasAutoRotationResumePolicy.action(
                    enabled: autoRotateOn, surfaceActive: active,
                    covered: spinPausedForCover, manipulated: manipulated) {
                case .stopped: break
                case .startNow: scheduleSurfaceResume()
                case .afterIdle: scheduleIdleResume()
                }
            } else {
                idleResume?.cancel()
                stopSpin()
                if let frameContext {
                    PerformanceMonitor.shared.endFrameContext(frameContext)
                    self.frameContext = nil
                }
            }
            Log.atlas.debug("Atlas surface active=\(active, privacy: .public)")
        }

        @objc private func energyStateChanged(_ notification: Notification) {
            _ = notification
            if !Thread.isMainThread {
                DispatchQueue.main.async { [weak self] in self?.applyEnergyStateChange() }
                return
            }
            applyEnergyStateChange()
        }

        @objc private func sceneDidEnterBackground(_ notification: Notification) {
            _ = notification
            detachPresentationOverlaysForSuspension()
            setSurfaceActive(false)
        }

        @objc private func sceneDidBecomeActive(_ notification: Notification) {
            _ = notification
            if parent.isActive {
                setSurfaceActive(true)
                schedulePresentationOverlayRestore()
            }
        }

        private func applyEnergyStateChange() {
            PerfStore.shared.markEvent("atlasEnergyPolicyFPS", value: Double(spinFramesPerSecond))
            refreshEnergyCadence()
            Log.atlas.info(
                "Atlas energy policy changed (thermal \(PerformanceMonitor.thermalName(), privacy: .public), lowPower \(ProcessInfo.processInfo.isLowPowerModeEnabled, privacy: .public))")
        }

        private var trimmedPhotoCaches = false

        @objc private func performanceSampled(_ notification: Notification) {
            let residentMB = notification.userInfo?["residentMB"] as? Double ?? 0
            // Critical mode is sticky. A large tile or photo spike can happen long
            // after that transition, so handle it independently, once per excursion.
            if residentMB < 800 { trimmedPhotoCaches = false }
            if residentMB >= 1024, !trimmedPhotoCaches, parent.interactive, isSurfaceActive {
                trimmedPhotoCaches = true
                Self.photoBubbleImageCache.removeAllObjects()
                PerfStore.shared.markEvent("atlas.photoCacheTrim", value: residentMB)
                DispatchQueue.global(qos: .utility).async {
                    PhotoSearchIndexStore.releaseMemoryCache()
                    PhotoMetadataStore.releaseMemoryCaches()
                }
            }
            let requested = AtlasMemoryPressurePolicy.recommendedMode(
                residentMB: residentMB,
                current: resourceMode,
                thermal: ProcessInfo.processInfo.thermalState,
                interactive: parent.interactive,
                surfaceActive: isSurfaceActive
            )
            guard requested > resourceMode, let map else { return }

            resourceMode = requested
            idleResume?.cancel()
            stopSpin()
            map.layer.removeAllAnimations()
            // Never assign `preferredConfiguration` for resource pressure. Even on the same
            // MKMapView, MapKit can retain both Metal terrain graphs until its tile work settles.
            // These direct switches shed optional work without changing projection or renderer.
            map.pointOfInterestFilter = .excludingAll
            map.showsBuildings = false
            appliedResourceMode = requested
            MapKitAtlasView.releaseFlagCaches()
            PerfStore.shared.markEvent(
                requested == .critical ? "atlasCriticalMap" : "atlasMemorySafeMap",
                value: residentMB)
            Log.atlas.error(
                "Atlas promoted resource mode to \(requested.rawValue, privacy: .public) at \(Int(residentMB), privacy: .public) MB")
            if requested > parent.resourceMode {
                let requestRebuild = parent.onRequestResourceModeRebuild
                DispatchQueue.main.async { requestRebuild?(requested) }
            }
        }

        func refreshEnergyCadence() {
            guard autoRotateOn, !spinPausedForCover, isSurfaceActive, !manipulated else {
                stopSpin()
                return
            }
            if let displayLink {
                let fps = spinFramesPerSecond
                if fps == 0 { stopSpin() } else { applySpinCadence(to: displayLink, fps: fps) }
            } else {
                startSpin()
            }
        }

        private var spinFramesPerSecond: Int {
            AtlasAutoRotationPressurePolicy.framesPerSecond(
                base: AppEnergyPolicy.atlasSpinFramesPerSecond(
                    thermal: ProcessInfo.processInfo.thermalState,
                    lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                    timeZones: parent.timeZoneModeActive),
                resourceMode: resourceMode)
        }

        private var spinCameraInterval: TimeInterval {
            AppEnergyPolicy.atlasSpinCameraIntervalSeconds(
                thermal: ProcessInfo.processInfo.thermalState,
                lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                timeZones: parent.timeZoneModeActive,
                resourceMode: resourceMode)
        }

        private func startSpin() {
            guard didApplyInitialContent, isSurfaceActive, !spinPausedForCover,
                  map?.window != nil else { return }
            stopSpin()
            let fps = spinFramesPerSecond
            guard fps > 0 else { return }
            lastSpinTimestamp = 0
            let link = CADisplayLink(target: self, selector: #selector(spinStep(_:)))
            applySpinCadence(to: link, fps: fps)
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        /// Keeping the link itself at this deliberately low cadence avoids needless ProMotion
        /// wakeups. `spinStep` spaces the substantially more expensive camera mutations farther out.
        private func applySpinCadence(to link: CADisplayLink, fps: Int) {
            let rate = Float(max(1, fps))
            link.preferredFrameRateRange = CAFrameRateRange(
                minimum: rate, maximum: rate, preferred: rate)
        }

        /// Advance by one small step only after the renderer has had a substantial idle window.
        /// `animated: true` can leave MapKit's globe display link continuously active after a scene
        /// resume, even after its camera animation visually finishes. A one-degree direct update is
        /// subtle at world scale and, critically, lets the renderer become idle between steps.
        @objc private func spinStep(_ link: CADisplayLink) {
            guard let map, map.window != nil, autoRotateOn, !manipulated,
                  isSurfaceActive, !spinPausedForCover else { stopSpin(); return }
            let elapsed = link.timestamp - lastSpinTimestamp
            guard lastSpinTimestamp == 0 || elapsed >= spinCameraInterval else { return }
            lastSpinTimestamp = link.timestamp
            #if BENCH
            benchSpinTicks += 1
            // Publish once per second, not once per frame, so the benchmark can gate camera-wake
            // frequency without its counter becoming a meaningful workload of its own.
            if link.timestamp - lastBenchSpinCountPublish >= 1 {
                PerfStore.shared.updateDataCounts(["atlasSpinTicks": benchSpinTicks])
                lastBenchSpinCountPublish = link.timestamp
            }
            #endif
            let cam = map.camera
            var lon = cam.centerCoordinate.longitude + 1.0
            if lon > 180 { lon -= 360 }
            cam.centerCoordinate = CLLocationCoordinate2D(latitude: cam.centerCoordinate.latitude, longitude: lon)
            map.setCamera(cam, animated: AtlasAmbientCameraPolicy.animatesSteps)
        }

        func stopSpin() {
            displayLink?.invalidate()
            displayLink = nil
        }

        // MARK: Gesture delegate

        /// Our detection recognizers fire alongside MapKit's internal ones.
        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        // MARK: Pin art (the teardrop / avatar head, sized for an annotation view)

        /// A compact, high-contrast clock placed once per distinct current UTC offset. Keeping the
        /// label as one rendered annotation avoids a SwiftUI hosting view for every zone and makes
        /// the minute clock refresh a bounded operation.
        private static func timeZoneSliceImage(time: String, offset: String, selected: Bool = false) -> UIImage {
            let size = CGSize(width: 70, height: 44)
            let format = UIGraphicsImageRendererFormat()
            format.opaque = false
            return UIGraphicsImageRenderer(size: size, format: format).image { context in
                let rect = CGRect(origin: .zero, size: size).insetBy(dx: 1.5, dy: 1.5)
                let path = UIBezierPath(roundedRect: rect, cornerRadius: 10)
                context.cgContext.setShadow(
                    offset: CGSize(width: 0, height: 1), blur: 3,
                    color: UIColor(white: 0, alpha: 0.45).cgColor)
                UIColor(white: 0.08, alpha: 0.84).setFill()
                path.fill()
                context.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
                UIColor(white: 1, alpha: selected ? 1 : 0.24).setStroke()
                path.lineWidth = selected ? 2 : 0.75
                path.stroke()

                let centered = NSMutableParagraphStyle()
                centered.alignment = .center
                let timeText = NSAttributedString(
                    string: time,
                    attributes: [
                        .font: UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold),
                        .foregroundColor: UIColor.white,
                        .paragraphStyle: centered,
                    ])
                let offsetText = NSAttributedString(
                    string: offset,
                    attributes: [
                        .font: UIFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .semibold),
                        .foregroundColor: UIColor(white: 1, alpha: 0.78),
                        .paragraphStyle: centered,
                    ])
                timeText.draw(in: CGRect(x: 3, y: 5, width: size.width - 6, height: 15))
                offsetText.draw(in: CGRect(x: 3, y: 21, width: size.width - 6, height: 11))
            }
        }

        /// A map pin image + the centerOffset.y that lands its tip on the coordinate. With no avatar:
        /// a classic teardrop (the `tint` color) with a white center. With an avatar: the same tail
        /// but a circular photo (ringed in the tint) as the head. Mirrors GlobeView's pin art at a
        /// point size suited to an MKAnnotationView.
        private static func pinImage(avatar: UIImage?, tint: UIColor) -> (image: UIImage, centerOffsetY: CGFloat) {
            let r: CGFloat = avatar == nil ? 13 : 16     // head radius
            let drop: CGFloat = 16                        // head center -> tip
            let pad: CGFloat = 6
            let w = r * 2 + pad * 2
            let h = r + drop + pad * 2
            let format = UIGraphicsImageRendererFormat()
            format.opaque = false
            let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { ctx in
                let cg = ctx.cgContext
                let center = CGPoint(x: w / 2, y: pad + r)
                let tip = CGPoint(x: w / 2, y: pad + r + drop)
                cg.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 3, color: UIColor(white: 0, alpha: 0.5).cgColor)
                let tri = UIBezierPath()
                tri.move(to: CGPoint(x: center.x - r * 0.72, y: center.y + r * 0.30))
                tri.addLine(to: CGPoint(x: center.x + r * 0.72, y: center.y + r * 0.30))
                tri.addLine(to: tip)
                tri.close()
                tint.setFill(); tri.fill()
                if let avatar {
                    tint.setFill()
                    UIBezierPath(ovalIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)).fill()
                    cg.setShadow(offset: .zero, blur: 0, color: nil)
                    let inner = r - 2.5
                    let rect = CGRect(x: center.x - inner, y: center.y - inner, width: inner * 2, height: inner * 2)
                    cg.saveGState()
                    UIBezierPath(ovalIn: rect).addClip()
                    let fill = max(rect.width / max(avatar.size.width, 1), rect.height / max(avatar.size.height, 1))
                    let ds = CGSize(width: avatar.size.width * fill, height: avatar.size.height * fill)
                    avatar.draw(in: CGRect(x: rect.midX - ds.width / 2, y: rect.midY - ds.height / 2, width: ds.width, height: ds.height))
                    cg.restoreGState()
                } else {
                    tint.setFill()
                    UIBezierPath(ovalIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)).fill()
                    cg.setShadow(offset: .zero, blur: 0, color: nil)
                    let dotR = r * 0.42
                    UIColor.white.setFill()
                    UIBezierPath(ovalIn: CGRect(x: center.x - dotR, y: center.y - dotR, width: dotR * 2, height: dotR * 2)).fill()
                }
            }
            // Tip sits below the image center by (r/2 + drop/2); raise the view so the tip is on the point.
            return (img, -(r / 2 + drop / 2))
        }

        /// Scale an image to a target height (preserving aspect). The bundled region/province flag
        /// PNGs are large; MKAnnotationView draws an image at its native point size, so they must be
        /// shrunk or they render enormous.
        private static func scaled(_ image: UIImage, toHeight target: CGFloat) -> UIImage {
            let s = target / max(image.size.height, 1)
            let size = CGSize(width: image.size.width * s, height: target)
            let format = UIGraphicsImageRendererFormat()
            format.opaque = false
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        }

        /// Render a flag emoji to a small transparent image for a flag annotation.
        /// Rendered flag billboards, keyed by emoji (flags never change; ~131 entries x ~24KB).
        /// Every annotation rebuild used to re-render all of them from scratch.
        fileprivate static var flagCache: [String: UIImage] = [:]
        /// The 22pt-scaled region flags, keyed by region code (the waved source is immutable).
        static var scaledFlagCache: [String: UIImage] = [:]

        private static func flagImage(_ emoji: String) -> UIImage? {
            guard !emoji.isEmpty else { return nil }
            if let cached = flagCache[emoji] { return cached }
            let rendered = renderFlagImage(emoji)
            if let rendered { flagCache[emoji] = rendered }
            return rendered
        }

        private static func renderFlagImage(_ emoji: String) -> UIImage? {
            let font = UIFont.systemFont(ofSize: 17)
            let attrs: [NSAttributedString.Key: Any] = [.font: font]
            let str = NSAttributedString(string: emoji, attributes: attrs)
            let size = str.size()
            let pad: CGFloat = 3
            let format = UIGraphicsImageRendererFormat()
            format.opaque = false
            return UIGraphicsImageRenderer(size: CGSize(width: ceil(size.width) + pad * 2,
                                                        height: ceil(size.height) + pad * 2), format: format).image { ctx in
                let cg = ctx.cgContext
                cg.setShadow(offset: CGSize(width: 0, height: 0.5), blur: 1.5, color: UIColor(white: 0, alpha: 0.55).cgColor)
                str.draw(at: CGPoint(x: pad, y: pad))
            }
        }
    }
}
