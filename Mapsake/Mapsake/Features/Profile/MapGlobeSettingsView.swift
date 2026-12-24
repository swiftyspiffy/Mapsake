//
//  MapGlobeSettingsView.swift
//  Mapsake
//
//  The Map & Globe hub (Settings > Map & Globe): atlas labels, states and provinces,
//  map detail, globe spin, the Ambient Atlas launcher, photo pins with their zoom slider,
//  country fill style, and how countries are counted. Pushed inside the Settings stack.
//

import SwiftUI

struct MapGlobeSettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(TravelDNAModel.self) private var dna
    @State private var showAmbient = false
    @AppStorage("worldClock.atlasFavoritesFirst") private var atlasFavoritesFirst = true

    /// Maps the Photo-pins zoom slider (0 = pins appear when zoomed out, 1 = only when zoomed in close)
    /// to/from the camera-distance threshold on a log scale, so the slider feels even across zooms.
    private var pinZoomBinding: Binding<Double> {
        let maxD = 16_000_000.0, minD = 250_000.0
        return Binding(
            get: { log(min(max(appState.photoPinZoom, minD), maxD) / maxD) / log(minD / maxD) },
            set: { appState.photoPinZoom = maxD * pow(minD / maxD, $0) }
        )
    }

    var body: some View {
        @Bindable var appState = appState
        List {
            atlasSection
            Section {
                Toggle("Use standard-time colors", isOn: $appState.timeZoneStandardColors)
                    .accessibilityIdentifier("settings.map.timeZoneStandardColors")
                Toggle("Favorite cities first", isOn: $atlasFavoritesFirst)
                    .accessibilityIdentifier("settings.map.timeZoneFavoritesFirst")
            } header: {
                Text("Time zones")
            } footer: {
                Text("Color zones by their standard UTC offset, like a printed time-zone map. City clocks and clock labels always show the current local time, including daylight saving time.")
            }
            countingSection
        }
        .navigationTitle("Map & Globe")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: atlasFavoritesFirst) { _, _ in ConfigurationSyncSignal.changed() }
        .fullScreenCover(isPresented: $showAmbient) {
            AmbientAtlasView()
                .environment(appState)
                .environment(marks)
                .environment(dna)
        }
    }

    private var atlasSection: some View {
        @Bindable var appState = appState
        return Section {
            Picker(selection: $appState.mapLabelMode) {
                ForEach(MapLabelMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            } label: {
                Label("Label atlas", systemImage: "textformat")
            }
            .pickerStyle(.menu)
            .mapsakeSensoryFeedback(.selection, trigger: appState.mapLabelMode)
            if appState.mapLabelMode == .flags {
                Picker("Flag style", selection: $appState.mapFlagPresentation) {
                    ForEach(MapFlagPresentation.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .pickerStyle(.navigationLink)
                .mapsakeSensoryFeedback(.selection, trigger: appState.mapFlagPresentation)
                .accessibilityIdentifier("settings.map.flagPresentation")
                Toggle("Only show flags for my places", isOn: $appState.hideUnmarkedFlags)
                    .mapsakeSensoryFeedback(.selection, trigger: appState.hideUnmarkedFlags)
                    .accessibilityIdentifier("settings.map.hideUnmarkedFlags")
                if appState.mapFlagPresentation == .boundary {
                    Toggle("Hide travel shading over flags", isOn: $appState.hideStatusOnBoundaryFlags)
                        .accessibilityIdentifier("settings.map.hideStatusOnBoundaryFlags")
                }
                VStack(alignment: .leading, spacing: 5) {
                    LabeledContent("Country flag distance") {
                        Text(flagDistance(appState.countryFlagMaximumDistance))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: $appState.countryFlagMaximumDistance,
                        in: AtlasFlagVisibilityPolicy.allowedRange, step: 500_000
                    ) {
                        Text("Country flag distance")
                    } minimumValueLabel: {
                        Image(systemName: "mappin").font(.caption2)
                    } maximumValueLabel: {
                        Image(systemName: "globe").font(.caption2)
                    }
                    .accessibilityIdentifier("settings.map.countryFlagDistance")
                }
                VStack(alignment: .leading, spacing: 5) {
                    LabeledContent("Region flag distance") {
                        Text(flagDistance(appState.regionFlagMaximumDistance))
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: $appState.regionFlagMaximumDistance,
                        in: 500_000...12_000_000, step: 250_000
                    ) {
                        Text("Region flag distance")
                    } minimumValueLabel: {
                        Image(systemName: "mappin").font(.caption2)
                    } maximumValueLabel: {
                        Image(systemName: "map").font(.caption2)
                    }
                    .accessibilityIdentifier("settings.map.regionFlagDistance")
                }
            }
            NavigationLink {
                StatesScopeView()
            } label: {
                Label("States & provinces", systemImage: "map")
            }
            Toggle(isOn: $appState.mapDetailLabels) {
                Label("Map details", systemImage: "text.magnifyingglass")
            }
            .mapsakeSensoryFeedback(.selection, trigger: appState.mapDetailLabels)
            Button { showAmbient = true } label: {
                Label("Ambient Atlas", systemImage: "sparkles.tv")
            }
            Toggle(isOn: $appState.showPhotoPins) {
                Label("Photo pins", systemImage: "mappin.and.ellipse")
            }
            .mapsakeSensoryFeedback(.selection, trigger: appState.showPhotoPins)
            if appState.showPhotoPins {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Show pins when zoomed in").font(.subheadline)
                    Slider(value: pinZoomBinding, in: 0...1) {
                        Text("Pin zoom level")
                    } minimumValueLabel: {
                        Image(systemName: "globe").font(.caption2)
                    } maximumValueLabel: {
                        Image(systemName: "mappin").font(.caption2)
                    }
                    .tint(appState.accent)
                }
            }
            Picker(selection: $appState.atlasFillStyle) {
                ForEach(AtlasFillStyle.allCases) { style in
                    Text(style.label).tag(style)
                }
            } label: {
                Label("Country style", systemImage: "paintpalette")
            }
            .pickerStyle(.menu)
            .mapsakeSensoryFeedback(.selection, trigger: appState.atlasFillStyle)
        } header: {
            Text("Globe")
        } footer: {
            Text("Flag emoji float above the Atlas. Boundary flags clip crisp flag artwork into countries and enabled states or provinces while preserving the Visited, Lived, and Next color glow. You can limit either style to places in your travel maps. Globe and map skins, atmosphere, and showpiece glow live on the globe card in Passport.")
        }
    }

    private func flagDistance(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                    numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    private var countingSection: some View {
        Section("Counting") {
            NavigationLink {
                CountryCountView()
            } label: {
                Label("Country count", systemImage: "globe.americas")
            }
        }
    }
}

struct PhotoRouteSettingsView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var appState = appState
        List {
            Section {
                PhotoRouteSettingsPreview(style: appState.photoRouteStyle)
                    .frame(height: 150)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                Toggle("Show Photo Routes", isOn: $appState.showPhotoRoutes)
                    .accessibilityIdentifier("settings.photoRoutes.enabled")
            } footer: {
                Text("Photo Routes appears on the 2D map and 3D globe after you zoom in far enough to see photo dots. It reads filtered photo dates and locations without changing your photos, trips, or saved places.")
            }

            if appState.showPhotoRoutes {
                Section("Route appearance") {
                    Picker("Line style", selection: $appState.photoRouteLineStyle) {
                        ForEach(PhotoRouteLineStyle.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Arrow style", selection: $appState.photoRouteArrowStyle) {
                        ForEach(PhotoRouteArrowStyle.allCases) { Text($0.label).tag($0) }
                    }
                    ColorPicker("Route color", selection: $appState.photoRouteColor, supportsOpacity: false)
                    Toggle("Shade toward travel direction", isOn: $appState.photoRouteDirectionShading)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Line width")
                        Slider(value: $appState.photoRouteLineWidth, in: 1.5...6, step: 0.5) {
                            Text("Line width")
                        }
                    }
                }

                Section {
                    Picker("Group routes by", selection: $appState.photoRouteGroupingMode) {
                        ForEach(PhotoRouteGroupingMode.allCases) { Text($0.label).tag($0) }
                    }
                    .accessibilityIdentifier("settings.photoRoutes.grouping")
                    Picker("Labels", selection: $appState.photoRouteLabelStyle) {
                        ForEach(PhotoRouteLabelStyle.allCases) { Text($0.label).tag($0) }
                    }
                    Stepper(
                        value: maximumDistanceBinding,
                        in: 1...maximumDisplayDistance,
                        step: 10
                    ) {
                        LabeledContent("Maximum arrow distance") {
                            Text(verbatim: maximumDistanceLabel)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("settings.photoRoutes.maximumDistance")
                    if appState.photoRouteGroupingMode == .timeGaps {
                        Picker("Start a new route after", selection: $appState.photoRouteMaximumGap) {
                            ForEach(PhotoRouteMaximumGap.allCases) { Text($0.label).tag($0) }
                        }
                    }
                } header: {
                    Text("Route information")
                } footer: {
                    if appState.photoRouteGroupingMode == .trips {
                        Text("Trips connect photos only inside the trips already shown in Travel History. Longer legs start a new route instead of drawing one arrow across distant places. Labels automatically declutter and only the most useful nearby legs are shown.")
                    } else {
                        Text("A time or distance gap starts a new route instead of drawing a misleading line between separate journeys. Labels automatically declutter and only the most useful nearby legs are shown.")
                    }
                }

                Section {
                    Button("Restore Photo Route Defaults") {
                        let defaults = PhotoRouteStyle.default
                        appState.photoRouteLineStyle = defaults.lineStyle
                        appState.photoRouteArrowStyle = defaults.arrowStyle
                        appState.photoRouteLabelStyle = defaults.labelStyle
                        appState.photoRouteMaximumGap = defaults.maximumGap
                        appState.photoRouteMaximumDistanceMeters =
                            PhotoRouteDistancePolicy.defaultMaximumMeters(
                                measurementSystem: photoRouteDistanceUnitSystem)
                        appState.photoRouteGroupingMode = .timeGaps
                        appState.photoRouteColor = Color(hexRGBA: defaults.colorHex) ?? .blue
                        appState.photoRouteDirectionShading = defaults.directionShading
                        appState.photoRouteLineWidth = defaults.lineWidth
                    }
                }
            }
        }
        .navigationTitle("Photo Routes")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var measurementSystem: MeasurementSystem { RecordSettings.measurementSystem }
    private var photoRouteDistanceUnitSystem: PhotoRouteDistanceUnitSystem {
        measurementSystem == .imperial ? .imperial : .metric
    }

    private var maximumDistanceBinding: Binding<Double> {
        Binding(
            get: {
                PhotoRouteDistancePolicy.displayValue(
                    meters: appState.photoRouteMaximumDistanceMeters,
                    measurementSystem: photoRouteDistanceUnitSystem)
            },
            set: {
                appState.photoRouteMaximumDistanceMeters = PhotoRouteDistancePolicy.meters(
                    fromDisplayValue: $0, measurementSystem: photoRouteDistanceUnitSystem)
            })
    }

    private var maximumDisplayDistance: Double {
        floor(PhotoRouteDistancePolicy.displayValue(
            meters: PhotoRouteDistancePolicy.maximumMeters,
            measurementSystem: photoRouteDistanceUnitSystem))
    }

    private var maximumDistanceLabel: String {
        let value = PhotoRouteDistancePolicy.displayValue(
            meters: appState.photoRouteMaximumDistanceMeters,
            measurementSystem: photoRouteDistanceUnitSystem)
        return "\(Int(value.rounded())) \(PhotoRouteDistancePolicy.unitSymbol(for: photoRouteDistanceUnitSystem))"
    }
}

private struct PhotoRouteSettingsPreview: View {
    let style: PhotoRouteStyle

    var body: some View {
        Canvas { context, size in
            let points = [
                CGPoint(x: size.width * 0.12, y: size.height * 0.70),
                CGPoint(x: size.width * 0.46, y: size.height * 0.38),
                CGPoint(x: size.width * 0.84, y: size.height * 0.58),
            ]
            var path = Path()
            path.move(to: points[0])
            path.addCurve(
                to: points[1], control1: CGPoint(x: size.width * 0.23, y: size.height * 0.66),
                control2: CGPoint(x: size.width * 0.34, y: size.height * 0.40))
            path.addCurve(
                to: points[2], control1: CGPoint(x: size.width * 0.59, y: size.height * 0.35),
                control2: CGPoint(x: size.width * 0.72, y: size.height * 0.55))
            let color = Color(hexRGBA: style.colorHex) ?? .blue
            let dash: [CGFloat] = switch style.lineStyle {
            case .solid: []
            case .dashed: [10, 7]
            case .dotted: [2, 6]
            }
            context.stroke(
                path,
                with: style.directionShading
                    ? .linearGradient(
                        Gradient(colors: [color.opacity(0.28), color]),
                        startPoint: points[0], endPoint: points[2])
                    : .color(color),
                style: StrokeStyle(
                    lineWidth: style.lineWidth, lineCap: .round, lineJoin: .round,
                    dash: dash))
            for point in points {
                context.fill(Path(ellipseIn: CGRect(
                    x: point.x - 5, y: point.y - 5, width: 10, height: 10)),
                    with: .color(color))
                context.stroke(Path(ellipseIn: CGRect(
                    x: point.x - 5, y: point.y - 5, width: 10, height: 10)),
                    with: .color(.white), lineWidth: 1.5)
            }
            if style.arrowStyle != .none {
                var arrow = Path()
                arrow.move(to: points[2])
                arrow.addLine(to: CGPoint(x: points[2].x - 13, y: points[2].y - 9))
                arrow.move(to: points[2])
                arrow.addLine(to: CGPoint(x: points[2].x - 14, y: points[2].y + 6))
                context.stroke(arrow, with: .color(color),
                               style: StrokeStyle(lineWidth: style.lineWidth, lineCap: .round))
            }
            if style.labelStyle != .none {
                let label = Text("42 km · 3 hr").font(.caption2.bold()).foregroundColor(.primary)
                context.draw(label, at: CGPoint(x: size.width * 0.49, y: size.height * 0.18))
            }
        }
        .padding(10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 22))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Photo Route preview")
    }
}
