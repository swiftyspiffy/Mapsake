//
//  MapsakeToolsView.swift
//  Mapsake
//
//  Native counterparts for the free mapsake.app tools. These views are read-only until the user
//  explicitly enters an existing Mapsake add flow; website input remains disposable UI state.
//

import MapKit
import OSLog
import SwiftUI

extension Notification.Name {
    static let closeToolsForAtlas = Notification.Name("mapsake.closeToolsForAtlas")
}

struct MapsakeToolsView: View {
    let initialLaunch: ToolLaunch?
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.dismiss) private var dismiss
    @State private var selectedLaunch: ToolLaunch?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(MapsakeTool.listedCases) { tool in
                        Button {
                            Log.ui.info("Opening travel tool: \(tool.rawValue, privacy: .public)")
                            selectedLaunch = ToolLaunch(tool: tool)
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(tool.title).font(.headline)
                                    Text(tool.detail).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: tool.symbol)
                                    .foregroundStyle(appState.accent)
                                    .frame(width: 30)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("tools.\(tool.rawValue)")
                    }
                } footer: {
                    Text("Travel tools for planning and exploring. Opening or calculating never changes your places, dates, notes, photos, trips, or stamps.")
                }
            }
            .navigationTitle("Tools")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .sheet(item: $selectedLaunch) { launch in
            MapsakeToolPresentation(launch: launch)
                .environment(appState)
                .environment(marks)
        }
        .task {
            // A website/deep-link request can select a tool in the same update cycle that presents
            // this hub. Yield once so SwiftUI installs the sheet before installing its child sheet.
            // Unlike the old bound NavigationStack path, this cannot race column restoration.
            guard selectedLaunch == nil, let initialLaunch else { return }
            await Task.yield()
            selectedLaunch = initialLaunch
        }
        .onReceive(NotificationCenter.default.publisher(for: .closeToolsForAtlas)) { _ in
            selectedLaunch = nil
            dismiss()
        }
    }
}

/// Each native tool gets one presentation root. Some destinations intentionally own their own
/// NavigationStack; presenting them as a pushed child of another bound stack caused SwiftUI's
/// NavigationColumnState to trap on iOS 27. A modal root also lets every tool close independently.
private struct MapsakeToolPresentation: View {
    let launch: ToolLaunch
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            switch launch.tool {
            case .photoExplorer, .photoMapMaker, .photoLocationFinder:
                PhotoExplorerView()
                    .environment(appState)
            case .passportNFC:
                NavigationStack {
                    ScrollView {
                        PassportChipSection()
                            .padding()
                            .frame(maxWidth: 640)
                            .frame(maxWidth: .infinity)
                    }
                    .background(Theme.background)
                    .navigationTitle("Passport NFC")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                    }
                }
            case .flightDistanceCalculator:
                NavigationStack {
                    FlightDistanceToolView(input: launch.flight)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { dismiss() }
                            }
                        }
                }
            case .visitedAreasMap:
                PlacesBrowserView(initialKind: .region, status: appState.currentStatus)
                    .environment(appState)
                    .environment(marks)
            case .mapRadiusCalculator:
                NavigationStack {
                    MapRadiusToolView()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { dismiss() }
                            }
                        }
                }
            case .worldClock, .meetingPlanner, .sunMoon, .multiCityClock, .compass, .currencyConverter, .tipCalculator:
                NavigationStack {
                    TravelToolDestination(tool: launch.tool)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                        }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tools.destination.\(launch.tool.rawValue)")
    }
}

private struct FlightDistanceToolView: View {
    let input: FlightToolInput?
    @State private var airports: [FlightToolAirport] = []
    @State private var query = ""
    @State private var results: [FlightToolAirport] = []
    @State private var unit: FlightDistanceUnit = .miles
    @State private var roundTrip = false
    @State private var departure = Date()
    @State private var showTimeZones = false
    @State private var zones: [String: TimeZone] = [:]
    @State private var zonesLoading = false
    @State private var selectedLeg = 0
    @FocusState private var airportSearchFocused: Bool
    @Environment(\.locale) private var locale

    private var route: FlightRouteProjection {
        FlightDistanceProjection.route(airports: airports, roundTrip: roundTrip)
    }

    var body: some View {
        List {
            Section {
                FlightRouteAtlasMap(route: route, date: departure, showTimeZones: $showTimeZones)
                    .frame(height: 260)
                    .listRowInsets(EdgeInsets())
                if route.legs.isEmpty {
                    Text("Choose at least two airports.").foregroundStyle(.secondary)
                } else {
                    LabeledContent("Estimated total") {
                        Text(verbatim: distanceText(route.totalKilometers))
                            .font(.title3.monospacedDigit().weight(.bold))
                    }
                    NavigationLink {
                        FlightRouteAtlasView(route: route, unit: unit, date: departure,
                                             showTimeZones: $showTimeZones)
                    } label: {
                        Label("Open route map", systemImage: "globe.americas.fill")
                    }
                    .accessibilityIdentifier("tools.flight.openMap")
                }
            } header: {
                Text("Route")
            } footer: {
                Text("Distances are great-circle estimates between bundled airport coordinates, not recorded tracks or loyalty-program credit.")
            }

            Section("Airports") {
                ForEach(Array(airports.enumerated()), id: \.element.id) { index, airport in
                    HStack(spacing: 12) {
                        Text("\(index + 1)").font(.caption.bold())
                            .frame(width: 26, height: 26)
                            .background(.secondary.opacity(0.16), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: "\(airport.iata)  \(airport.name)")
                                .font(.subheadline.weight(.semibold))
                            Text(verbatim: airport.city).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) { airports.remove(at: index) } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove airport")
                    }
                }
                TextField("IATA, ICAO, airport, or city", text: $query)
                    .accessibilityIdentifier("tools.flight.airportSearch")
                    .focused($airportSearchFocused)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .onChange(of: query) { _, value in
                        results = FlightDistanceProjection.search(value)
                            .filter { candidate in !airports.contains { $0.id == candidate.id } }
                    }
                ForEach(results) { airport in
                    Button { add(airport) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: "\(airport.iata)  \(airport.name)")
                                .foregroundStyle(.primary)
                            Text(verbatim: airport.city).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("tools.flight.add.\(airport.id)")
                }
            }

            Section("Options") {
                Picker("Units", selection: $unit) {
                    ForEach(FlightDistanceUnit.allCases) { value in
                        Text(value.title).tag(value)
                    }
                }
                Toggle("Round trip", isOn: $roundTrip)
            }

            if !route.legs.isEmpty {
                if showTimeZones {
                    Section {
                        ForEach(route.airports) { airport in
                            LabeledContent(airport.iata) {
                                if zonesLoading {
                                    ProgressView()
                                } else if let zone = zones[airport.id] {
                                    VStack(alignment: .trailing, spacing: 3) {
                                        Text(verbatim: FlightTimeZoneEngine.clock(departure, in: zone, locale: locale))
                                            .accessibilityIdentifier("tools.flight.clock.\(airport.id)")
                                        Text(verbatim: AtlasTimeZoneEngine.offsetText(
                                            minutes: zone.secondsFromGMT(for: departure) / 60))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                } else {
                                    Text("Time zone unavailable for this airport.")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Picker("Leg", selection: $selectedLeg) {
                            ForEach(Array(route.legs.enumerated()), id: \.offset) { index, leg in
                                Text(verbatim: "\(leg.from.iata) → \(leg.to.iata)").tag(index)
                            }
                        }
                    } header: {
                        Text("Airport clocks")
                    } footer: {
                        Text("All clocks show the same selected departure instant. Actual offsets include daylight saving time.")
                    }
                    if !zonesLoading, route.legs.indices.contains(selectedLeg) {
                        FlightArrivalPlanner(leg: route.legs[selectedLeg], zones: zones, departure: $departure)
                    }
                }
                Section("Legs") {
                    ForEach(route.legs) { leg in
                        LabeledContent("\(leg.from.iata) to \(leg.to.iata)",
                                       value: distanceText(leg.kilometers))
                    }
                }
            }
        }
        .navigationTitle("Flight Distance")
        .navigationBarTitleDisplayMode(.inline)
        .task { loadInputOnce() }
        .task(id: "\(showTimeZones):\(airports.map(\.id).joined(separator: ","))") {
            selectedLeg = 0
            guard showTimeZones, !airports.isEmpty else { zones = [:]; zonesLoading = false; return }
            zonesLoading = true
            let snapshot = airports
            let result = await Task.detached(priority: .userInitiated) {
                FlightTimeZoneEngine.airportZones(snapshot)
            }.value
            guard !Task.isCancelled else { return }
            zones = result
            zonesLoading = false
        }
        .onChange(of: route.legs.count) { _, count in selectedLeg = min(selectedLeg, max(0, count - 1)) }
        .accessibilityIdentifier("tools.flightDistance")
    }

    private func loadInputOnce() {
        guard airports.isEmpty, let input else { return }
        var resolved: [FlightToolAirport] = []
        for code in input.airportCodes {
            if let airport = FlightDistanceProjection.airport(iata: code) {
                resolved.append(airport)
            }
        }
        airports = resolved
        unit = input.unit
        roundTrip = input.roundTrip
    }

    private func add(_ airport: FlightToolAirport) {
        guard airports.count < 12, !airports.contains(where: { $0.id == airport.id }) else { return }
        airports.append(airport)
        query = ""
        results = []
        airportSearchFocused = false
    }

    private func distanceText(_ kilometers: Double) -> String {
        "\(Int(unit.value(kilometers: kilometers).rounded()).formatted()) \(unit.rawValue)"
    }
}

private struct MapRadiusToolView: View {
    @Environment(AppState.self) private var appState
    private struct Center: Equatable {
        let latitude: Double
        let longitude: Double
        let name: String
        var coordinate: CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
    }

    @State private var center: Center?
    @State private var camera: MapCameraPosition = .automatic
    @State private var query = ""
    @State private var results: [GazetteerPlace] = []
    @State private var latitudeText = ""
    @State private var longitudeText = ""
    @State private var coordinateError = false
    @State private var unit: FlightDistanceUnit = .miles
    @State private var distance = 10.0

    private let presets = [5.0, 10.0, 15.0, 25.0, 50.0, 100.0]

    private var measurement: MapRadiusMeasurement {
        MapRadiusProjection.measurement(distance: distance, unit: unit)
    }

    var body: some View {
        List {
            Section {
                radiusMap
                    .frame(height: 290)
                    .listRowInsets(EdgeInsets())
                if let center,
                   let projection = MapRadiusAtlasProjection.make(
                    latitude: center.latitude, longitude: center.longitude,
                    measurement: measurement) {
                    Button {
                        appState.pendingAtlasRadius = AtlasRadiusRequest(
                            centerName: center.name,
                            latitude: projection.latitude,
                            longitude: projection.longitude,
                            radiusMeters: projection.radiusMeters)
                        NotificationCenter.default.post(name: .closeToolsForAtlas, object: nil)
                        Task { @MainActor in
                            // Dismiss the calculator's own MKMapView before revealing Atlas. Two
                            // simultaneous MapKit surfaces caused the radius handoff's measured
                            // memory spike; the request itself is already safely stored above.
                            try? await Task.sleep(for: .milliseconds(350))
                            appState.pendingNavigation = .tab(
                                .atlas, lens: appState.currentStatus)
                        }
                    } label: {
                        Label("Show radius on Atlas", systemImage: "globe.americas.fill")
                    }
                    .accessibilityIdentifier("tools.radius.showAtlas")
                }
            } header: {
                Text("Interactive map radius")
            } footer: {
                Text("Tap the map or choose an offline search result to set the center. The circle is a straight-line surface radius, not driving distance or travel time.")
            }

            Section("Center") {
                HStack {
                    TextField("City, landmark, or airport", text: $query)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .onSubmit(search)
                        .accessibilityIdentifier("tools.radius.search")
                    Button("Search", action: search)
                        .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                ForEach(results) { place in
                    Button { select(place) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(place.name).foregroundStyle(.primary)
                            if !place.subtitle.isEmpty {
                                Text(place.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                HStack {
                    TextField("Latitude", text: $latitudeText)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("tools.radius.latitude")
                    TextField("Longitude", text: $longitudeText)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("tools.radius.longitude")
                    Button("Use") { useCoordinates() }
                }
                if coordinateError {
                    Text("Enter a latitude from -90 to 90 and a longitude from -180 to 180.")
                        .font(.caption).foregroundStyle(.red)
                }
                if let center {
                    LabeledContent("Selected center", value: center.name)
                }
            }

            Section("Radius") {
                Picker("Units", selection: $unit) {
                    ForEach(FlightDistanceUnit.allCases) { value in
                        Text(value.title).tag(value)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("tools.radius.units")

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(presets, id: \.self) { preset in
                            Button { distance = preset } label: {
                                Text("\(Int(preset)) \(unit.rawValue)")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 11).padding(.vertical, 7)
                                    .background(distance == preset ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Slider(value: $distance, in: 1...500, step: 1) {
                    Text("Radius")
                } minimumValueLabel: {
                    Text("1")
                } maximumValueLabel: {
                    Text("500")
                }
                .accessibilityIdentifier("tools.radius.slider")
                Stepper(value: $distance, in: 1...500, step: 1) {
                    LabeledContent("Radius", value: displayDistance(measurement.radiusKilometers))
                }
            }

            Section("Measurements") {
                LabeledContent("Diameter", value: displayDistance(measurement.diameterKilometers))
                LabeledContent("Circumference", value: displayDistance(measurement.circumferenceKilometers))
                LabeledContent("Area", value: displayArea(measurement.areaSquareKilometers))
                    .accessibilityIdentifier("tools.radius.area")
            }
        }
        .navigationTitle("Map Radius")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: distance) { _, _ in fitRadius() }
        .onChange(of: unit) { oldUnit, newUnit in
            let kilometers = oldUnit.kilometers(from: distance)
            distance = min(500, max(1, newUnit.value(kilometers: kilometers)))
            fitRadius()
        }
    }

    private var radiusMap: some View {
        MapReader { proxy in
            Map(position: $camera) {
                if let center {
                    MapCircle(
                        center: center.coordinate,
                        radius: measurement.radiusKilometers * 1_000
                    )
                    .foregroundStyle(Color.accentColor.opacity(0.16))
                    .stroke(Color.accentColor, lineWidth: 3)
                    Marker(center.name, coordinate: center.coordinate)
                        .tint(.orange)
                }
            }
            .mapStyle(.standard(elevation: .realistic))
            .onTapGesture { point in
                guard let coordinate = proxy.convert(point, from: .local) else { return }
                setCenter(
                    latitude: coordinate.latitude,
                    longitude: coordinate.longitude,
                    name: String(localized: "Map point"))
            }
            .overlay {
                if center == nil {
                    ContentUnavailableView(
                        "Choose a center",
                        systemImage: "mappin.and.ellipse",
                        description: Text("Tap anywhere on the map or search below."))
                        .allowsHitTesting(false)
                }
            }
            .accessibilityIdentifier("tools.radius.map")
        }
    }

    private func search() {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { results = []; return }
        results = GazetteerService.shared.search(needle, limit: 10).filter {
            $0.latitude != nil && $0.longitude != nil
        }
    }

    private func select(_ place: GazetteerPlace) {
        guard let latitude = place.latitude, let longitude = place.longitude else { return }
        setCenter(latitude: latitude, longitude: longitude, name: place.name)
        query = place.name
        results = []
    }

    private func useCoordinates() {
        let latitudeValue = latitudeText.replacingOccurrences(of: ",", with: ".")
        let longitudeValue = longitudeText.replacingOccurrences(of: ",", with: ".")
        guard let latitude = Double(latitudeValue), let longitude = Double(longitudeValue),
              (-90...90).contains(latitude), (-180...180).contains(longitude) else {
            coordinateError = true
            return
        }
        setCenter(
            latitude: latitude, longitude: longitude,
            name: String(localized: "Coordinates"))
    }

    private func setCenter(latitude: Double, longitude: Double, name: String) {
        center = Center(latitude: latitude, longitude: longitude, name: name)
        latitudeText = latitude.formatted(.number.precision(.fractionLength(5)))
        longitudeText = longitude.formatted(.number.precision(.fractionLength(5)))
        coordinateError = false
        fitRadius()
    }

    private func fitRadius() {
        guard let center else { return }
        let latitudeSpan = min(150, max(0.04, measurement.radiusKilometers / 35))
        let longitudeScale = max(0.2, cos(center.latitude * .pi / 180))
        camera = .region(MKCoordinateRegion(
            center: center.coordinate,
            span: MKCoordinateSpan(
                latitudeDelta: latitudeSpan,
                longitudeDelta: min(180, latitudeSpan / longitudeScale))))
    }

    private func displayDistance(_ kilometers: Double) -> String {
        let value = unit.value(kilometers: kilometers)
        return "\(value.formatted(.number.precision(.fractionLength(value < 10 ? 1 : 0)))) \(unit.rawValue)"
    }

    private func displayArea(_ squareKilometers: Double) -> String {
        let scale = unit.value(kilometers: 1)
        let value = squareKilometers * scale * scale
        return "\(value.formatted(.number.precision(.fractionLength(value < 10 ? 1 : 0)))) \(unit.rawValue)²"
    }
}

private struct MapRadiusAtlasView: View {
    let centerName: String
    let projection: MapRadiusAtlasProjection
    let unit: FlightDistanceUnit
    @State private var camera: MapCameraPosition

    init(centerName: String, projection: MapRadiusAtlasProjection,
         unit: FlightDistanceUnit) {
        self.centerName = centerName
        self.projection = projection
        self.unit = unit
        let radiusKilometers = projection.radiusMeters / 1_000
        let latitudeSpan = min(170, max(0.04, radiusKilometers / 35))
        let longitudeScale = max(0.2, cos(projection.latitude * .pi / 180))
        _camera = State(initialValue: .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(
                latitude: projection.latitude, longitude: projection.longitude),
            span: MKCoordinateSpan(
                latitudeDelta: latitudeSpan,
                longitudeDelta: min(180, latitudeSpan / longitudeScale)))))
    }

    var body: some View {
        let coordinate = CLLocationCoordinate2D(
            latitude: projection.latitude, longitude: projection.longitude)
        Map(position: $camera, interactionModes: [.pan, .zoom, .rotate]) {
            MapCircle(center: coordinate, radius: projection.radiusMeters)
                .foregroundStyle(Color.accentColor.opacity(0.16))
                .stroke(Color.accentColor, lineWidth: 3)
            Marker(centerName, coordinate: coordinate).tint(.orange)
        }
        .mapStyle(.standard(elevation: .flat))
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle("Atlas Radius")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Text(radiusLabel)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .padding()
        }
        .accessibilityIdentifier("tools.radius.atlas")
    }

    private var radiusLabel: String {
        let value = unit.value(kilometers: projection.radiusMeters / 1_000)
        return "\(String(localized: "Radius")) \(value.formatted(.number.precision(.fractionLength(value < 10 ? 1 : 0)))) \(unit.rawValue)"
    }
}

private struct FlightRouteAtlasView: View {
    let route: FlightRouteProjection
    let unit: FlightDistanceUnit
    let date: Date
    @Binding var showTimeZones: Bool

    var body: some View {
        FlightRouteAtlasMap(route: route, date: date, showTimeZones: $showTimeZones)
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("Atlas Flight Route")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                Text("\(route.legs.count) legs · \(Int(unit.value(kilometers: route.totalKilometers).rounded()).formatted()) \(unit.rawValue)")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding()
            }
    }
}

private struct FlightRouteAtlasMap: View {
    let route: FlightRouteProjection
    let date: Date
    @Binding var showTimeZones: Bool
    @Environment(AppState.self) private var appState
    @State private var presentation: FlightRouteMapPresentation = .globe
    @State private var colors: [String: UIColor] = [:]
    @State private var loading = false

    var body: some View {
        @Bindable var appState = appState
        VStack(spacing: 0) {
            Picker("Map style", selection: $presentation) {
                Label("2D Map", systemImage: "map").tag(FlightRouteMapPresentation.map)
                Label("Globe", systemImage: "globe.americas.fill")
                    .tag(FlightRouteMapPresentation.globe)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
            .accessibilityIdentifier("tools.flight.mapStyle")
            HStack {
                Toggle("Time zones", isOn: $showTimeZones)
                    .toggleStyle(.switch)
                    .accessibilityIdentifier("tools.flight.timeZones")
                if loading { ProgressView().controlSize(.small) }
                if showTimeZones {
                    Menu {
                        Toggle("Standard time colors", isOn: $appState.timeZoneStandardColors)
                    } label: {
                        Image(systemName: "slider.horizontal.3").frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Time zone options")
                }
            }
            .padding(.horizontal).padding(.vertical, 8)
            .layoutPriority(1)
            .background(.ultraThinMaterial)
            FlightTimeZoneMap(route: route, presentation: presentation, colors: showTimeZones ? colors : [:])
                .id(presentation)
                .accessibilityIdentifier("tools.flight.map")
        }
        .task(id: "\(showTimeZones):\(date.timeIntervalSince1970):\(appState.timeZoneStandardColors)") {
            guard showTimeZones else { colors = [:]; loading = false; return }
            loading = true
            await Task.detached(priority: .userInitiated) {
                TimeZoneGeometryStore.shared.loadIfNeeded()
            }.value
            guard !Task.isCancelled else { return }
            colors = AtlasTimeZoneEngine.colors(zones: TimeZoneGeometryStore.shared.zones,
                                                at: date, useStandardTime: appState.timeZoneStandardColors)
            loading = false
        }
    }
}
