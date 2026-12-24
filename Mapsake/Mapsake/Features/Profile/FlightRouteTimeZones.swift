import MapKit
import OSLog
import SwiftUI

/// Disposable calculations only. No model context, user defaults, CloudKit writes, or disk cache.
nonisolated enum FlightTimeZoneEngine {
    // Format to a string before passing to Text: SwiftUI's date Text overload can replace a
    // supplied format style's time zone with the environment's zone (including bench UTC).
    static func clock(_ date: Date, in zone: TimeZone, locale: Locale = .current) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened,
                                       locale: locale, timeZone: zone))
    }

    struct Arrival: Equatable, Sendable {
        let departure: Date
        let arrival: Date
        let departureOffsetMinutes: Int
        let arrivalOffsetMinutes: Int
    }

    static func airportZones(_ airports: [FlightToolAirport]) -> [String: TimeZone] {
        guard !airports.isEmpty else { return [:] }
        return Log.measure("tools.flightTimeZones") {
            let store = TimeZoneGeometryStore.shared
            store.loadIfNeeded()
            var result: [String: TimeZone] = [:]
            // The tool supports at most twelve stops. Invalid/unknown locations stay unknown.
            for airport in airports.prefix(12) {
                guard airport.latitude.isFinite, airport.longitude.isFinite,
                      airport.countryISO2?.count == 2,
                      (-90...90).contains(airport.latitude), (-180...180).contains(airport.longitude),
                      let id = store.timeZoneIdentifier(latitude: airport.latitude, longitude: airport.longitude),
                      !id.hasPrefix("Etc/"),
                      let zone = TimeZone(identifier: id) else { continue }
                result[airport.id] = zone
            }
            return result
        }
    }

    static func arrival(departure: Date, durationMinutes: Double,
                        origin: TimeZone?, destination: TimeZone?) -> Arrival? {
        guard departure.timeIntervalSince1970.isFinite, durationMinutes.isFinite,
              (0...2_160).contains(durationMinutes), let origin, let destination else { return nil }
        // Duration is elapsed time, not wall-clock arithmetic. DST and the date line can change
        // the displayed day/offset, never the actual number of hours spent flying.
        let arrival = departure.addingTimeInterval(durationMinutes * 60)
        return Arrival(departure: departure, arrival: arrival,
                       departureOffsetMinutes: origin.secondsFromGMT(for: departure) / 60,
                       arrivalOffsetMinutes: destination.secondsFromGMT(for: arrival) / 60)
    }
}

/// Small tool-only map: immutable route geometry and color-batched zone polygons are retained
/// across SwiftUI updates. A timer, Photos scan, personal-store query, and per-frame work are not
/// needed to show a selected departure instant. The normal Atlas remains untouched.
struct FlightTimeZoneMap: UIViewRepresentable {
    let route: FlightRouteProjection
    let presentation: FlightRouteMapPresentation
    let colors: [String: UIColor]

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.preferredConfiguration = presentation == .globe
            ? MKHybridMapConfiguration(elevationStyle: .realistic)
            : MKStandardMapConfiguration(elevationStyle: .flat)
        map.showsCompass = true
        map.showsScale = true
        map.isPitchEnabled = presentation == .globe
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.update(map, route: route, colors: colors)
    }

    static func dismantleUIView(_ map: MKMapView, coordinator: Coordinator) {
        map.delegate = nil
        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        private var previousRoute: FlightRouteProjection?
        private var previousColors: [String: UIColor] = [:]
        private var zoneOverlays: [TimeZoneMultiPolygon] = []
        private var routeOverlays: [MKGeodesicPolyline] = []

        func update(_ map: MKMapView, route: FlightRouteProjection, colors: [String: UIColor]) {
            if previousColors != colors {
                map.removeOverlays(zoneOverlays)
                zoneOverlays = AtlasTimeZoneEngine.overlayGroups(
                    zones: TimeZoneGeometryStore.shared.zones, colors: colors).map { group in
                        let polygons = group.zones.flatMap(\.rings).map { ring in
                            MKPolygon(coordinates: ring, count: ring.count)
                        }
                        let overlay = TimeZoneMultiPolygon(polygons)
                        overlay.fillUIColor = group.color
                        return overlay
                    }
                // Zones below routes/airport labels. Keep routes legible with zones enabled.
                map.addOverlays(zoneOverlays, level: .aboveRoads)
                previousColors = colors
                Log.atlas.info("Flight time-zone layer updated: \(self.zoneOverlays.count, privacy: .public) color batches")
            }
            guard previousRoute != route else { return }
            map.removeOverlays(routeOverlays)
            map.removeAnnotations(map.annotations)
            routeOverlays = route.legs.compactMap { leg in
                guard leg.kilometers.isFinite, leg.kilometers > 0 else { return nil }
                let points = [leg.from, leg.to].map {
                    CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                }
                guard points.allSatisfy(CLLocationCoordinate2DIsValid) else { return nil }
                return MKGeodesicPolyline(coordinates: points, count: points.count)
            }
            map.addOverlays(routeOverlays, level: .aboveLabels)
            map.addAnnotations(route.airports.map { airport in
                let pin = MKPointAnnotation()
                pin.coordinate = CLLocationCoordinate2D(latitude: airport.latitude, longitude: airport.longitude)
                pin.title = airport.iata
                pin.subtitle = airport.name
                return pin
            })
            if let first = routeOverlays.first {
                let bounds = routeOverlays.dropFirst().reduce(first.boundingMapRect) { $0.union($1.boundingMapRect) }
                map.setVisibleMapRect(bounds, edgePadding: UIEdgeInsets(top: 45, left: 35, bottom: 40, right: 35), animated: false)
            }
            previousRoute = route
            Log.atlas.info("Flight route map updated: \(route.legs.count, privacy: .public) read-only legs")
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let zone = overlay as? TimeZoneMultiPolygon {
                let renderer = MKMultiPolygonRenderer(multiPolygon: zone)
                MapKitAtlasView.Coordinator.applyTimeZoneStyle(renderer, color: zone.fillUIColor)
                return renderer
            }
            if let line = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: line)
                renderer.strokeColor = .systemOrange
                renderer.lineWidth = 4
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            let pin = (mapView.dequeueReusableAnnotationView(withIdentifier: "flight.airport") as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: "flight.airport")
            pin.annotation = annotation
            pin.glyphImage = UIImage(systemName: "airplane")
            pin.markerTintColor = .systemOrange
            pin.titleVisibility = .visible
            pin.canShowCallout = true
            return pin
        }
    }
}

struct FlightArrivalPlanner: View {
    let leg: FlightRouteLeg
    let zones: [String: TimeZone]
    @Binding var departure: Date
    @State private var durationMinutes = 120.0
    @Environment(\.locale) private var locale

    var body: some View {
        if let origin = zones[leg.from.id], let destination = zones[leg.to.id] {
            Section {
                DatePicker("Departure at \(leg.from.iata)", selection: $departure)
                    .environment(\.timeZone, origin)
                    .accessibilityIdentifier("tools.flight.departure")
                Stepper(value: $durationMinutes, in: 0...2_160, step: 15) {
                    LabeledContent("Flight duration", value: Duration.seconds(durationMinutes * 60)
                        .formatted(.time(pattern: .hourMinute)))
                }
                .accessibilityIdentifier("tools.flight.duration")
                if let estimate = FlightTimeZoneEngine.arrival(
                    departure: departure, durationMinutes: durationMinutes,
                    origin: origin, destination: destination) {
                    LabeledContent("Arrival at \(leg.to.iata)") {
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(verbatim: FlightTimeZoneEngine.clock(
                                estimate.arrival, in: destination, locale: locale))
                                .accessibilityIdentifier("tools.flight.arrivalClock")
                            Text(verbatim: AtlasTimeZoneEngine.offsetText(minutes: estimate.arrivalOffsetMinutes))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("tools.flight.arrival")
                }
            } header: {
                Text("Arrival time")
            } footer: {
                Text("Enter the scheduled flight duration. Time zones change the local arrival clock, not the flight duration. Boundaries are approximate; verify times with your airline.")
            }
        } else {
            Text("Time zone unavailable for this airport.")
                .foregroundStyle(.secondary)
        }
    }
}
