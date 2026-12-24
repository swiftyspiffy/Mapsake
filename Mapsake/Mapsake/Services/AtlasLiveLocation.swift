//
//  AtlasLiveLocation.swift
//  Mapsake
//
//  Permission and lifecycle policy for the optional native MapKit user-location dot. Mapsake
//  never receives, saves, uploads, or converts the device coordinate into travel history.
//

import CoreLocation
import Foundation

nonisolated enum AtlasLiveLocationPolicy {
    static func isAuthorized(_ status: CLAuthorizationStatus) -> Bool {
        status == .authorizedWhenInUse || status == .authorizedAlways
    }

    static func shouldDisplay(
        enabled: Bool,
        isAtlasActive: Bool,
        isScreenshotMode: Bool,
        authorizationStatus: CLAuthorizationStatus
    ) -> Bool {
        enabled
            && isAtlasActive
            && !isScreenshotMode
            && isAuthorized(authorizationStatus)
    }
}

@Observable
@MainActor
final class AtlasLiveLocationAccess: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private(set) var authorizationStatus: CLAuthorizationStatus

    override init() {
        authorizationStatus = manager.authorizationStatus
        super.init()
        manager.delegate = self
    }

    func refreshAuthorization() {
        authorizationStatus = manager.authorizationStatus
    }

    func requestWhenInUseAuthorization() {
        manager.requestWhenInUseAuthorization()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationStatus = manager.authorizationStatus
    }
}
