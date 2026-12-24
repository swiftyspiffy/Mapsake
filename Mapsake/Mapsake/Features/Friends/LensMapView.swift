//
//  LensMapView.swift
//  Mapsake
//
//  The Atlas map, reused for a friend's profile so their map honors the SAME settings the user picked
//  for their own: country fill style, label mode, states & provinces scope, and globe auto-rotation.
//  Backed by the MapKit Atlas surface (zoom out for the 3D satellite globe, in for street detail).
//  Driven by any `TravelDataSource` (a friend's snapshot) + a selected lens (a status, or nil for the
//  combined overlay among the shared lenses). Mirrors AtlasView's fill / state / combined color logic
//  so a friend's map looks and behaves exactly like the user's own.
//

import SwiftUI
import CoreLocation

struct LensMapView: View {
    let source: any TravelDataSource
    /// The selected lens; nil renders the combined overlay (precedence lived > visited > next).
    let status: TravelStatus?
    /// The lenses available to combine (the friend's shared lenses).
    let lenses: [TravelStatus]
    /// Initial camera distance in meters (smaller = closer). Friends open framed a touch tighter than
    /// the full-screen Atlas.
    var initialDistance: CLLocationDistance = 20_000_000
    /// Forwarded from the map: true while the user is manipulating it, so a parent ScrollView can
    /// pause scrolling (scroll by swiping outside the map).
    var onInteracting: ((Bool) -> Void)? = nil

    @Environment(AppState.self) private var appState

    private var isCombined: Bool { status == nil }
    private var activeLenses: [TravelStatus] { isCombined ? lenses : [status].compactMap { $0 } }

    private var regionsForLens: Set<String> {
        activeLenses.reduce(into: Set<String>()) { $0.formUnion(source.regionCodes(status: $1)) }
    }
    private var statedCountries: Set<String> {
        Set(regionsForLens.compactMap { $0.split(separator: ".").first.map(String.init) })
            .filter { appState.statesEnabled(forCountry: $0) }
    }

    var body: some View {
        MapKitAtlasView(
            colorByCountry: countryFills(),
            colorByState: stateColorsUI(),
            fillStyle: appState.atlasFillStyle,
            labelMode: appState.mapLabelMode,
            showDetailLabels: appState.mapDetailLabels,
            showStateFlags: appState.showStateFlags,
            statesEnabledFor: { appState.statesEnabled(forCountry: $0) },
            statesScopeKey: appState.statesSignature,
            autoRotate: appState.globeAutoRotate,
            initialDistance: initialDistance,
            onInteracting: onInteracting
        )
        .task { CountryGeometryStore.shared.loadIfNeeded() }
    }

    // MARK: Fills (mirror AtlasView)

    /// Marked-country fills: the combined per-lens colors, or the selected lens accent for each
    /// marked country (excluding countries drawn by state instead).
    private func countryFills() -> [String: UIColor] {
        if isCombined { return combinedColorsUI() }
        guard let s = status else { return [:] }
        let accent = UIColor(appState.accent(for: s))
        let stated = statedCountries
        var byCountry: [String: UIColor] = [:]
        for iso in source.countryCodes(status: s) where !stated.contains(iso) { byCountry[iso] = accent }
        return byCountry
    }

    private func combinedColorsUI() -> [String: UIColor] {
        var m: [String: UIColor] = [:]
        for s in [TravelStatus.next, .visited, .lived] where lenses.contains(s) {
            for iso in source.countryCodes(status: s) { m[iso] = UIColor(appState.accent(for: s)) }
        }
        for iso in statedCountries { m.removeValue(forKey: iso) }
        return m
    }

    private func stateColorsUI() -> [String: UIColor] {
        guard appState.showStateLevel else { return [:] }
        var m: [String: UIColor] = [:]
        for s in orderedLenses {
            let c = UIColor(appState.accent(for: s))
            for code in source.regionCodes(status: s) where appState.statesEnabled(forCountry: Self.countryOf(code)) { m[code] = c }
        }
        return m
    }

    private var orderedLenses: [TravelStatus] {
        isCombined ? [.next, .visited, .lived].filter { lenses.contains($0) } : activeLenses
    }
    private static func countryOf(_ regionCode: String) -> String { String(regionCode.split(separator: ".").first ?? "") }
}
