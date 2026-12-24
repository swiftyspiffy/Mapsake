//
//  DrawPlacesView.swift
//  Mapsake
//
//  A non-destructive map drawing tool for bulk manual entry. Areas and routes are previews;
//  selected places are inserted only after one explicit Add action and one SwiftData save.
//

import SwiftUI
import CoreLocation
#if os(iOS)
import UIKit
#endif

nonisolated enum DrawMode: String, CaseIterable, Identifiable, Sendable {
    case area, route
    var id: String { rawValue }
}

nonisolated enum DrawRouteStyle: String, CaseIterable, Identifiable, Sendable {
    case freehand, segments
    var id: String { rawValue }
}

nonisolated enum DrawInputMode: String, Hashable, Sendable {
    case area, freehandRoute, segmentRoute
}

nonisolated enum DrawPreferences {
    static let modeKey = "draw.mode"
    static let routeStyleKey = "draw.routeStyle"
    static let minimumPopulationKey = "draw.minimumPopulation"
    static let routeDistanceKey = "draw.routeDistanceKm"
    static let populationOptions = [0, 10_000, 25_000, 50_000, 100_000,
                                    250_000, 500_000, 1_000_000, 5_000_000]

    private static let defaults = UserDefaults.standard

    static var mode: DrawMode {
        get { DrawMode(rawValue: defaults.string(forKey: modeKey) ?? "") ?? .area }
        set { defaults.set(newValue.rawValue, forKey: modeKey) }
    }

    static var routeStyle: DrawRouteStyle {
        get { DrawRouteStyle(rawValue: defaults.string(forKey: routeStyleKey) ?? "") ?? .freehand }
        set { defaults.set(newValue.rawValue, forKey: routeStyleKey) }
    }

    static var minimumPopulation: Int {
        get {
            guard defaults.object(forKey: minimumPopulationKey) != nil else { return 100_000 }
            let value = defaults.integer(forKey: minimumPopulationKey)
            return populationOptions.contains(value) ? value : 100_000
        }
        set { defaults.set(populationOptions.contains(newValue) ? newValue : 100_000,
                           forKey: minimumPopulationKey) }
    }

    static var routeDistanceKilometers: Double {
        get {
            guard defaults.object(forKey: routeDistanceKey) != nil else { return 100 }
            return min(500, max(10, defaults.double(forKey: routeDistanceKey)))
        }
        set { defaults.set(min(500, max(10, (newValue / 10).rounded() * 10)),
                           forKey: routeDistanceKey) }
    }

    static func reset() {
        for key in [modeKey, routeStyleKey, minimumPopulationKey, routeDistanceKey] {
            defaults.removeObject(forKey: key)
        }
    }
}

nonisolated struct DrawPlaceCandidate: Identifiable, Hashable, Sendable {
    let place: GazetteerPlace
    let population: Int?
    var id: String { place.id }
}

struct DrawPlacesView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.dismiss) private var dismiss
    @Environment(\.recordFlowDismiss) private var recordFlowDismiss

    @State private var mode = DrawPreferences.mode
    @State private var routeStyle = DrawPreferences.routeStyle
    @State private var minimumPopulation = DrawPreferences.minimumPopulation
    @State private var routeDistanceKilometers = DrawPreferences.routeDistanceKilometers

    @State private var areas: [[CLLocationCoordinate2D]] = []
    @State private var draftArea: [CLLocationCoordinate2D] = []
    @State private var freehandRoute: [CLLocationCoordinate2D] = []
    @State private var draftRoute: [CLLocationCoordinate2D] = []
    @State private var segmentRoute: [CLLocationCoordinate2D] = []
    @State private var viewport = DrawMapViewport.identity

    @State private var candidates: [DrawPlaceCandidate] = []
    @State private var selectedIDs: Set<String> = []
    @State private var selectionsByMode: [DrawInputMode: Set<String>] = [:]
    @State private var candidateIDsByMode: [DrawInputMode: Set<String>] = [:]
    @State private var isResolving = false
    @State private var saveError: String?
    @State private var resolveToken = UUID()
    @State private var hasTravelDates = false
    @State private var travelStart = Date.now
    @State private var travelEnd = Date.now
    @State private var dateConflictCount = 0

    private var activeInput: DrawInputMode {
        switch (mode, routeStyle) {
        case (.area, _): .area
        case (.route, .freehand): .freehandRoute
        case (.route, .segments): .segmentRoute
        }
    }

    private var countries: [DrawPlaceCandidate] { candidates.filter { $0.place.kind == .country } }
    private var cities: [DrawPlaceCandidate] { candidates.filter { $0.place.kind == .city } }
    private var selectedPlaces: [GazetteerPlace] {
        candidates.filter { selectedIDs.contains($0.id) }.map(\.place)
    }

    private var hasGeometry: Bool {
        switch activeInput {
        case .area: areas.contains { $0.count >= 3 }
        case .freehandRoute: freehandRoute.count >= 2
        case .segmentRoute: segmentRoute.count >= 2
        }
    }

    var body: some View {
        GeometryReader { geometry in
            if geometry.size.width > geometry.size.height {
                landscapeLayout(size: geometry.size)
            } else {
                portraitLayout
            }
        }
        .navigationTitle("Draw places")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if !candidates.isEmpty {
                Button { requestAddSelected() } label: {
                    Group {
                        if selectedPlaces.count == 1 { Text("Add 1 place") }
                        else { Text("Add \(selectedPlaces.count) places") }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.controlTint)
                .foregroundStyle(Theme.controlForeground)
                .disabled(selectedPlaces.isEmpty || isResolving)
                .frame(maxWidth: 520)
                .padding()
                .frame(maxWidth: .infinity)
                .background(.bar)
                .accessibilityIdentifier("add.draw.commit")
            }
        }
        .alert("Places could not be added", isPresented: Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) {
            Button("OK", role: .cancel) { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
        .confirmationDialog(
            "Some selected places already have dates",
            isPresented: Binding(
                get: { dateConflictCount > 0 },
                set: { if !$0 { dateConflictCount = 0 } }
            ),
            titleVisibility: .visible
        ) {
            Button("Keep their existing dates") {
                dateConflictCount = 0
                addSelected(existingDatePolicy: .preserveExisting)
            }
            Button("Replace dates for all selected places", role: .destructive) {
                dateConflictCount = 0
                addSelected(existingDatePolicy: .replaceExisting)
            }
            Button("Cancel", role: .cancel) { dateConflictCount = 0 }
        } message: {
            Text("\(dateConflictCount) selected places already have different travel dates. Choose once for this entire drawing session. Notes, imported days, photo counts, and ancestor dates are always preserved.")
        }
        .onChange(of: mode) { _, value in
            DrawPreferences.mode = value
            inputDidChange()
        }
        .onChange(of: routeStyle) { _, value in
            DrawPreferences.routeStyle = value
            if mode == .route { inputDidChange() }
        }
        .onChange(of: minimumPopulation) { _, value in
            DrawPreferences.minimumPopulation = value
            resolveCurrent()
        }
        .onChange(of: routeDistanceKilometers) { _, value in
            DrawPreferences.routeDistanceKilometers = value
            if mode == .route { resolveCurrent() }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            DrawPlacesOrientation.enterLandscapeIfPossible()
        }
        .onDisappear { DrawPlacesOrientation.restoreSupportedOrientations() }
    }

    private var portraitLayout: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                mapColumn
                resultColumn
            }
            .padding()
        }
    }

    private func landscapeLayout(size: CGSize) -> some View {
        HStack(alignment: .top, spacing: 18) {
            mapColumn.frame(maxWidth: .infinity, alignment: .top)
            ScrollView {
                resultColumn.padding(.trailing).padding(.bottom)
            }
            .frame(width: min(400, max(300, size.width * 0.37)))
        }
        .padding(.leading)
        .padding(.top)
    }

    private var mapColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Drawing mode", selection: $mode) {
                Text("Area").tag(DrawMode.area)
                Text("Route").tag(DrawMode.route)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("add.draw.mode")

            if mode == .route {
                Picker("Route style", selection: $routeStyle) {
                    Text("Freehand").tag(DrawRouteStyle.freehand)
                    Text("Segments").tag(DrawRouteStyle.segments)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("add.draw.routeStyle")
            }

            settings

            Text(instructions)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            LassoWorldMap(
                activeInput: activeInput,
                areas: areas,
                draftArea: $draftArea,
                freehandRoute: freehandRoute,
                draftRoute: $draftRoute,
                segmentRoute: $segmentRoute,
                viewport: $viewport,
                routeDistanceKilometers: routeDistanceKilometers,
                selectedCountries: Set(countries.filter { selectedIDs.contains($0.id) }
                    .compactMap { $0.place.countryISO2 }),
                accent: appState.accent(for: appState.currentStatus),
                onAreaFinished: appendArea,
                onFreehandFinished: finishFreehandRoute,
                onSegmentChanged: segmentRouteChanged)
                .accessibilityIdentifier("add.draw.map")

            drawingActions
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Minimum city population")
                Spacer()
                Picker("Minimum city population", selection: $minimumPopulation) {
                    ForEach(DrawPreferences.populationOptions, id: \.self) { population in
                        if population == 0 {
                            Text("Any population").tag(population)
                        } else {
                            Text("\(population.formatted())+").tag(population)
                        }
                    }
                }
                .labelsHidden()
                .accessibilityIdentifier("add.draw.minimumPopulation")
            }

            if mode == .route {
                HStack {
                    Text("Distance from route")
                    Spacer()
                    Text(distanceLabel).monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: $routeDistanceKilometers, in: 10...500, step: 10)
                    .accessibilityLabel("Distance from route")
                    .accessibilityValue(distanceLabel)
                    .accessibilityIdentifier("add.draw.routeDistance")
            }
        }
    }

    private var drawingActions: some View {
        HStack(spacing: 14) {
            Label {
                Text(verbatim: geometryCount)
            } icon: {
                Image(systemName: activeInput == .area ? "scribble.variable" : "point.topleft.down.to.point.bottomright.curvepath")
            }
            .foregroundStyle(hasGeometry
                ? AnyShapeStyle(appState.accent(for: appState.currentStatus))
                : AnyShapeStyle(.secondary))
            .accessibilityLabel(geometryCountLabel)
            .accessibilityValue(Text(verbatim: geometryCount))
            .accessibilityIdentifier("add.draw.geometryCount")

            Spacer()

            if canUndo {
                Button { undo() } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward").labelStyle(.iconOnly)
                }
                .accessibilityIdentifier("add.draw.undo")
            }

            if viewport != .identity {
                Button { viewport = .identity } label: {
                    Label("Reset view", systemImage: "arrow.counterclockwise").labelStyle(.iconOnly)
                }
                .accessibilityIdentifier("add.draw.resetView")
            }

            Button("Clear") { clearCurrent() }
                .disabled(!hasGeometry && draftArea.isEmpty && draftRoute.isEmpty && candidates.isEmpty)
                .accessibilityIdentifier("add.draw.clear")
        }
    }

    @ViewBuilder private var resultColumn: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label(appState.currentStatus.title, systemImage: appState.currentStatus.systemImage)
                    .foregroundStyle(appState.accent(for: appState.currentStatus))
                Spacer()
            }

            if isResolving {
                HStack { ProgressView(); Text("Finding cities…") }.frame(maxWidth: .infinity)
            } else if hasGeometry && candidates.isEmpty {
                ContentUnavailableView(
                    "No places found",
                    systemImage: "map",
                    description: Text(noResultsDescription))
            } else if !candidates.isEmpty {
                review
            }
        }
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Review selection").font(.title3.bold())
            dateEditor
            if !countries.isEmpty { candidateGroup("Countries", candidates: countries) }
            if !cities.isEmpty { candidateGroup("Cities", candidates: cities) }
            Text("Only checked places are added. Adding a city also adds missing region and country ancestors. Existing details are preserved unless you choose to replace conflicting dates.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var dateEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Add travel dates", isOn: $hasTravelDates)
                .font(.headline)
                .accessibilityIdentifier("add.draw.hasDates")
            if hasTravelDates {
                DatePicker("Start", selection: $travelStart, displayedComponents: .date)
                    .onChange(of: travelStart) { _, value in
                        if travelEnd < value { travelEnd = value }
                    }
                    .accessibilityIdentifier("add.draw.startDate")
                DatePicker("End", selection: $travelEnd, in: travelStart...,
                           displayedComponents: .date)
                    .accessibilityIdentifier("add.draw.endDate")
                VisitDurationPreview(start: travelStart, end: travelEnd)
                Text("Dates apply to the places you checked, not automatically added ancestors. If existing dates conflict, Mapsake will ask once before saving.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func candidateGroup(_ title: LocalizedStringKey,
                                candidates: [DrawPlaceCandidate]) -> some View {
        DisclosureGroup {
            LazyVStack(spacing: 0) {
                ForEach(candidates) { candidate in
                    Toggle(isOn: selectionBinding(candidate)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(candidate.place.localizedName)
                            if let population = candidate.population {
                                Text("Population \(population.formatted())")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if !candidate.place.localizedSubtitle.isEmpty {
                                Text(candidate.place.localizedSubtitle)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 7)
                    Divider()
                }
            }
        } label: {
            Text(title) + Text(verbatim: " (\(candidates.count))")
        }
    }

    private func selectionBinding(_ candidate: DrawPlaceCandidate) -> Binding<Bool> {
        Binding(
            get: { selectedIDs.contains(candidate.id) },
            set: { selected in
                if selected { selectedIDs.insert(candidate.id) }
                else { selectedIDs.remove(candidate.id) }
                selectionsByMode[activeInput] = selectedIDs
            })
    }

    private var instructions: LocalizedStringKey {
        switch activeInput {
        case .area:
            "Draw a closed area with one finger. Pinch or drag with two fingers to zoom and pan. You can draw multiple areas."
        case .freehandRoute:
            "Trace one route with one finger. Draw again to replace it. Pinch or drag with two fingers to zoom and pan."
        case .segmentRoute:
            "Tap to add connected waypoints. Drag any waypoint to readjust the route. Pinch or drag with two fingers to zoom and pan."
        }
    }

    private var noResultsDescription: LocalizedStringKey {
        if minimumPopulation > 0 {
            return "Try lowering the minimum population or drawing a larger area or wider route."
        }
        return "Clear the drawing and try a larger area or wider route."
    }

    private var distanceLabel: String {
        if RecordSettings.measurementSystem == .imperial {
            return "\(Int((routeDistanceKilometers * 0.621371).rounded())) mi"
        }
        return "\(Int(routeDistanceKilometers.rounded())) km"
    }

    private var geometryCount: String {
        switch activeInput {
        case .area: "\(areas.count)"
        case .freehandRoute: freehandRoute.count >= 2 ? "1" : "0"
        case .segmentRoute: "\(segmentRoute.count)"
        }
    }

    private var geometryCountLabel: LocalizedStringKey {
        switch activeInput {
        case .area: "Drawn areas"
        case .freehandRoute: "Drawn routes"
        case .segmentRoute: "Route waypoints"
        }
    }

    private var canUndo: Bool {
        switch activeInput {
        case .area: !areas.isEmpty
        case .freehandRoute: !freehandRoute.isEmpty
        case .segmentRoute: !segmentRoute.isEmpty
        }
    }

    private func appendArea(_ area: [CLLocationCoordinate2D]) {
        guard area.count >= 3 else { return }
        draftArea = []
        areas.append(area)
        resolveCurrent()
    }

    private func finishFreehandRoute(_ route: [CLLocationCoordinate2D]) {
        guard route.count >= 2 else { return }
        draftRoute = []
        freehandRoute = route
        candidateIDsByMode[.freehandRoute] = []
        selectionsByMode[.freehandRoute] = []
        resolveCurrent()
    }

    private func segmentRouteChanged(_ route: [CLLocationCoordinate2D]) {
        segmentRoute = route
        resolveCurrent()
    }

    private func inputDidChange() {
        resolveToken = UUID()
        candidates = []
        selectedIDs = selectionsByMode[activeInput] ?? []
        isResolving = false
        resolveCurrent()
    }

    private func undo() {
        switch activeInput {
        case .area:
            if !areas.isEmpty { areas.removeLast() }
        case .freehandRoute:
            freehandRoute = []
        case .segmentRoute:
            if !segmentRoute.isEmpty { segmentRoute.removeLast() }
        }
        draftArea = []
        draftRoute = []
        resolveCurrent()
    }

    private func clearCurrent() {
        switch activeInput {
        case .area: areas = []
        case .freehandRoute: freehandRoute = []
        case .segmentRoute: segmentRoute = []
        }
        draftArea = []
        draftRoute = []
        viewport = .identity
        clearResolvedState(for: activeInput)
    }

    private func clearResolvedState(for input: DrawInputMode) {
        candidates = []
        selectedIDs = []
        selectionsByMode[input] = []
        candidateIDsByMode[input] = []
        isResolving = false
        resolveToken = UUID()
    }

    private func resolveCurrent() {
        let input = activeInput
        let areaSnapshot = areas
        let routeSnapshot: [CLLocationCoordinate2D]
        switch input {
        case .area: routeSnapshot = []
        case .freehandRoute: routeSnapshot = freehandRoute
        case .segmentRoute: routeSnapshot = segmentRoute
        }
        let enoughGeometry = input == .area
            ? areaSnapshot.contains(where: { $0.count >= 3 })
            : routeSnapshot.count >= 2
        guard enoughGeometry else {
            clearResolvedState(for: input)
            return
        }

        isResolving = true
        let population = minimumPopulation
        let distance = routeDistanceKilometers
        let token = UUID()
        resolveToken = token
        Task {
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled, resolveToken == token else { return }
            let resolved = await Task.detached(priority: .userInitiated) {
                switch input {
                case .area:
                    DrawPlacesResolver.candidates(
                        inside: areaSnapshot, minimumPopulation: population)
                case .freehandRoute, .segmentRoute:
                    DrawPlacesResolver.candidates(
                        near: routeSnapshot, distanceKilometers: distance,
                        minimumPopulation: population)
                }
            }.value
            guard resolveToken == token, activeInput == input else { return }
            let resolvedIDs = Set(resolved.map(\.id))
            let priorCandidateIDs = candidateIDsByMode[input] ?? []
            let priorSelection = selectionsByMode[input] ?? []
            let nextSelection = priorSelection.intersection(resolvedIDs)
                .union(resolvedIDs.subtracting(priorCandidateIDs))
            candidateIDsByMode[input] = resolvedIDs
            selectionsByMode[input] = nextSelection
            candidates = resolved
            selectedIDs = nextSelection
            isResolving = false
        }
    }

    private var selectedDateRange: MarkDateRange? {
        guard hasTravelDates else { return nil }
        let calendar = Calendar.current
        return MarkDateRange(
            start: calendar.startOfDay(for: travelStart),
            end: calendar.startOfDay(for: max(travelStart, travelEnd))
        )
    }

    private func requestAddSelected() {
        guard let range = selectedDateRange else {
            addSelected(existingDatePolicy: .preserveExisting)
            return
        }
        let conflicts = marks.dateConflictCount(
            for: selectedPlaces, status: appState.currentStatus, range: range
        )
        if conflicts > 0 {
            dateConflictCount = conflicts
        } else {
            addSelected(existingDatePolicy: .preserveExisting)
        }
    }

    private func addSelected(existingDatePolicy: ExistingMarkDatePolicy) {
        do {
            try marks.ensureMarkedAtomically(
                all: selectedPlaces, appState.currentStatus,
                dateRange: selectedDateRange,
                existingDatePolicy: existingDatePolicy
            )
            if let recordFlowDismiss { recordFlowDismiss() } else { dismiss() }
        } catch {
            saveError = error.localizedDescription
        }
    }
}

struct DrawMapViewport: Equatable {
    var scale: CGFloat
    var offset: CGSize
    static let identity = DrawMapViewport(scale: 1, offset: .zero)
}

private struct LassoWorldMap: View {
    let activeInput: DrawInputMode
    let areas: [[CLLocationCoordinate2D]]
    @Binding var draftArea: [CLLocationCoordinate2D]
    let freehandRoute: [CLLocationCoordinate2D]
    @Binding var draftRoute: [CLLocationCoordinate2D]
    @Binding var segmentRoute: [CLLocationCoordinate2D]
    @Binding var viewport: DrawMapViewport
    let routeDistanceKilometers: Double
    let selectedCountries: Set<String>
    let accent: Color
    let onAreaFinished: ([CLLocationCoordinate2D]) -> Void
    let onFreehandFinished: ([CLLocationCoordinate2D]) -> Void
    let onSegmentChanged: ([CLLocationCoordinate2D]) -> Void

    private var displayedRoute: [CLLocationCoordinate2D] {
        switch activeInput {
        case .area: []
        case .freehandRoute: draftRoute.isEmpty ? freehandRoute : draftRoute
        case .segmentRoute: segmentRoute
        }
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                ZStack {
                    WorldMapCanvas(
                        visited: selectedCountries,
                        land: Color.secondary.opacity(0.28),
                        visitedColor: accent,
                        background: Color.blue.opacity(0.10))
                    Canvas { context, size in
                        for area in areas { draw(area, closed: true, context: &context, size: size) }
                        draw(draftArea, closed: false, context: &context, size: size)
                        if displayedRoute.count >= 2 {
                            drawCorridor(displayedRoute, context: &context, size: size)
                            draw(displayedRoute, closed: false, context: &context, size: size)
                        }
                        if activeInput == .segmentRoute {
                            for waypoint in segmentRoute {
                                drawWaypoint(waypoint, context: &context, size: size)
                            }
                        }
                    }
                }
                .scaleEffect(viewport.scale)
                .offset(viewport.offset)

                #if os(iOS)
                DrawMapGestureLayer(
                    activeInput: activeInput,
                    viewport: $viewport,
                    draftArea: $draftArea,
                    draftRoute: $draftRoute,
                    segmentRoute: $segmentRoute,
                    onAreaFinished: onAreaFinished,
                    onFreehandFinished: onFreehandFinished,
                    onSegmentChanged: onSegmentChanged)
                #endif
            }
            .contentShape(Rectangle())
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.quaternary))
        }
        .aspectRatio(2, contentMode: .fit)
        .accessibilityHint("Draw with one finger. Zoom or pan with two fingers.")
    }

    private func path(_ coordinates: [CLLocationCoordinate2D], in size: CGSize) -> Path {
        var path = Path()
        guard let first = coordinates.first else { return path }
        path.move(to: project(first, in: size))
        for coordinate in coordinates.dropFirst() { path.addLine(to: project(coordinate, in: size)) }
        return path
    }

    private func draw(_ coordinates: [CLLocationCoordinate2D], closed: Bool,
                      context: inout GraphicsContext, size: CGSize) {
        guard coordinates.count > 1 else { return }
        var line = path(coordinates, in: size)
        if closed && coordinates.count > 2 {
            line.closeSubpath()
            context.fill(line, with: .color(accent.opacity(0.16)))
        }
        context.stroke(line, with: .color(accent),
                       style: StrokeStyle(lineWidth: max(0.75, 3 / viewport.scale),
                                          lineCap: .round, lineJoin: .round))
    }

    private func drawCorridor(_ coordinates: [CLLocationCoordinate2D],
                              context: inout GraphicsContext, size: CGSize) {
        let diameterPixels = routeDistanceKilometers * 2 / (180 * 111.195) * size.height
        context.stroke(path(coordinates, in: size), with: .color(accent.opacity(0.16)),
                       style: StrokeStyle(lineWidth: max(4 / viewport.scale, diameterPixels),
                                          lineCap: .round, lineJoin: .round))
    }

    private func drawWaypoint(_ coordinate: CLLocationCoordinate2D,
                              context: inout GraphicsContext, size: CGSize) {
        let center = project(coordinate, in: size)
        let radius = max(3, 6 / viewport.scale)
        let rect = CGRect(x: center.x - radius, y: center.y - radius,
                          width: radius * 2, height: radius * 2)
        context.fill(Path(ellipseIn: rect), with: .color(.white))
        context.stroke(Path(ellipseIn: rect), with: .color(accent),
                       lineWidth: max(1, 2 / viewport.scale))
    }

    private func project(_ coordinate: CLLocationCoordinate2D, in size: CGSize) -> CGPoint {
        CGPoint(x: (coordinate.longitude + 180) / 360 * size.width,
                y: (90 - coordinate.latitude) / 180 * size.height)
    }
}

#if os(iOS)
private struct DrawMapGestureLayer: UIViewRepresentable {
    let activeInput: DrawInputMode
    @Binding var viewport: DrawMapViewport
    @Binding var draftArea: [CLLocationCoordinate2D]
    @Binding var draftRoute: [CLLocationCoordinate2D]
    @Binding var segmentRoute: [CLLocationCoordinate2D]
    let onAreaFinished: ([CLLocationCoordinate2D]) -> Void
    let onFreehandFinished: ([CLLocationCoordinate2D]) -> Void
    let onSegmentChanged: ([CLLocationCoordinate2D]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        context.coordinator.install(on: view)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.currentViewport = viewport
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: DrawMapGestureLayer
        var currentViewport: DrawMapViewport
        private var drawing: [CLLocationCoordinate2D] = []
        private var activeWaypointIndex: Int?
        private weak var pinchGesture: UIPinchGestureRecognizer?
        private weak var navigationPanGesture: UIPanGestureRecognizer?

        init(_ parent: DrawMapGestureLayer) {
            self.parent = parent
            currentViewport = parent.viewport
        }

        func install(on view: UIView) {
            let drawingPan = UIPanGestureRecognizer(target: self, action: #selector(draw(_:)))
            drawingPan.minimumNumberOfTouches = 1
            drawingPan.maximumNumberOfTouches = 1
            drawingPan.delegate = self
            view.addGestureRecognizer(drawingPan)

            let waypointTap = UITapGestureRecognizer(target: self, action: #selector(addWaypoint(_:)))
            waypointTap.numberOfTouchesRequired = 1
            waypointTap.delegate = self
            view.addGestureRecognizer(waypointTap)

            let navigationPan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
            navigationPan.minimumNumberOfTouches = 2
            navigationPan.maximumNumberOfTouches = 2
            navigationPan.delegate = self
            view.addGestureRecognizer(navigationPan)
            navigationPanGesture = navigationPan

            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
            pinch.delegate = self
            view.addGestureRecognizer(pinch)
            pinchGesture = pinch
        }

        @objc private func draw(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            if parent.activeInput == .segmentRoute {
                moveWaypoint(gesture, in: view)
                return
            }
            switch gesture.state {
            case .began:
                drawing = [coordinate(at: gesture.location(in: view), in: view.bounds.size)]
                publishDraft()
            case .changed:
                let next = coordinate(at: gesture.location(in: view), in: view.bounds.size)
                if shouldAppend(next) { drawing.append(next); publishDraft() }
            case .ended:
                if parent.activeInput == .area, drawing.count >= 3 {
                    parent.onAreaFinished(drawing)
                } else if parent.activeInput == .freehandRoute, drawing.count >= 2 {
                    parent.onFreehandFinished(drawing)
                }
                drawing = []
                parent.draftArea = []
                parent.draftRoute = []
            case .cancelled, .failed:
                drawing = []
                parent.draftArea = []
                parent.draftRoute = []
            default: break
            }
        }

        @objc private func addWaypoint(_ gesture: UITapGestureRecognizer) {
            guard parent.activeInput == .segmentRoute, let view = gesture.view,
                  gesture.state == .ended else { return }
            var route = parent.segmentRoute
            route.append(coordinate(at: gesture.location(in: view), in: view.bounds.size))
            parent.segmentRoute = route
            parent.onSegmentChanged(route)
        }

        private func moveWaypoint(_ gesture: UIPanGestureRecognizer, in view: UIView) {
            switch gesture.state {
            case .began:
                activeWaypointIndex = closestWaypoint(
                    to: gesture.location(in: view), in: view.bounds.size)
            case .changed:
                guard let index = activeWaypointIndex, parent.segmentRoute.indices.contains(index) else { return }
                var route = parent.segmentRoute
                route[index] = coordinate(at: gesture.location(in: view), in: view.bounds.size)
                parent.segmentRoute = route
            case .ended:
                if activeWaypointIndex != nil { parent.onSegmentChanged(parent.segmentRoute) }
                activeWaypointIndex = nil
            case .cancelled, .failed:
                activeWaypointIndex = nil
            default: break
            }
        }

        @objc private func pan(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view, gesture.state == .changed else { return }
            let translation = gesture.translation(in: view)
            currentViewport.offset.width += translation.x
            currentViewport.offset.height += translation.y
            currentViewport = clamped(currentViewport, in: view.bounds.size)
            parent.viewport = currentViewport
            gesture.setTranslation(.zero, in: view)
        }

        @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
            guard let view = gesture.view, gesture.state == .changed else { return }
            let oldScale = currentViewport.scale
            let newScale = min(8, max(1, oldScale * gesture.scale))
            let anchor = gesture.location(in: view)
            let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            let worldX = (anchor.x - center.x - currentViewport.offset.width) / oldScale
            let worldY = (anchor.y - center.y - currentViewport.offset.height) / oldScale
            currentViewport.scale = newScale
            currentViewport.offset = CGSize(
                width: anchor.x - center.x - worldX * newScale,
                height: anchor.y - center.y - worldY * newScale)
            currentViewport = clamped(currentViewport, in: view.bounds.size)
            parent.viewport = currentViewport
            gesture.scale = 1
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            let navigationGestures = [pinchGesture, navigationPanGesture]
            return navigationGestures.contains { $0 === gestureRecognizer }
                && navigationGestures.contains { $0 === otherGestureRecognizer }
        }

        private func publishDraft() {
            if parent.activeInput == .area { parent.draftArea = drawing }
            else { parent.draftRoute = drawing }
        }

        private func shouldAppend(_ coordinate: CLLocationCoordinate2D) -> Bool {
            guard drawing.count < 2_048, let previous = drawing.last else { return true }
            let threshold = 0.25 / max(1, currentViewport.scale)
            return abs(coordinate.latitude - previous.latitude)
                + abs(coordinate.longitude - previous.longitude) > threshold
        }

        private func closestWaypoint(to point: CGPoint, in size: CGSize) -> Int? {
            var best: (Int, CGFloat)?
            for (index, coordinate) in parent.segmentRoute.enumerated() {
                let projected = screenPoint(for: coordinate, in: size)
                let distance = hypot(projected.x - point.x, projected.y - point.y)
                if distance <= 30, distance < (best?.1 ?? .greatestFiniteMagnitude) {
                    best = (index, distance)
                }
            }
            return best?.0
        }

        private func screenPoint(for coordinate: CLLocationCoordinate2D, in size: CGSize) -> CGPoint {
            let base = CGPoint(x: (coordinate.longitude + 180) / 360 * size.width,
                               y: (90 - coordinate.latitude) / 180 * size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            return CGPoint(
                x: center.x + (base.x - center.x) * currentViewport.scale + currentViewport.offset.width,
                y: center.y + (base.y - center.y) * currentViewport.scale + currentViewport.offset.height)
        }

        private func coordinate(at point: CGPoint, in size: CGSize) -> CLLocationCoordinate2D {
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let baseX = (point.x - center.x - currentViewport.offset.width) / currentViewport.scale + center.x
            let baseY = (point.y - center.y - currentViewport.offset.height) / currentViewport.scale + center.y
            let x = min(size.width, max(0, baseX))
            let y = min(size.height, max(0, baseY))
            return CLLocationCoordinate2D(
                latitude: 90 - Double(y / max(1, size.height)) * 180,
                longitude: Double(x / max(1, size.width)) * 360 - 180)
        }

        private func clamped(_ viewport: DrawMapViewport, in size: CGSize) -> DrawMapViewport {
            let horizontalLimit = max(0, (viewport.scale - 1) * size.width / 2)
            let verticalLimit = max(0, (viewport.scale - 1) * size.height / 2)
            return DrawMapViewport(
                scale: viewport.scale,
                offset: CGSize(
                    width: min(horizontalLimit, max(-horizontalLimit, viewport.offset.width)),
                    height: min(verticalLimit, max(-verticalLimit, viewport.offset.height))))
        }
    }
}
#endif

@MainActor private enum DrawPlacesOrientation {
    private static var previousOrientation: UIInterfaceOrientation?

    static func enterLandscapeIfPossible() {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        guard UIDevice.current.userInterfaceIdiom == .phone,
              let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
              scene.traitCollection.horizontalSizeClass == .compact
        else { return }
        previousOrientation = scene.interfaceOrientation
        scene.windows.first(where: \.isKeyWindow)?.rootViewController?
            .setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape)) { _ in }
        #endif
    }

    static func restoreSupportedOrientations() {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        guard let previousOrientation else { return }
        self.previousOrientation = nil
        guard UIDevice.current.userInterfaceIdiom == .phone,
              let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
              scene.traitCollection.horizontalSizeClass == .compact
        else { return }
        let orientations: UIInterfaceOrientationMask
        switch previousOrientation {
        case .landscapeLeft: orientations = .landscapeLeft
        case .landscapeRight: orientations = .landscapeRight
        default: orientations = .portrait
        }
        scene.windows.first(where: \.isKeyWindow)?.rootViewController?
            .setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations)) { _ in }
        #endif
    }
}

nonisolated enum DrawPlacesResolver {
    private static let earthRadiusKilometers = 6_371.0088
    private static let resultLimit = 500

    static func places(inside areas: [[CLLocationCoordinate2D]]) -> [GazetteerPlace] {
        candidates(inside: areas, minimumPopulation: 0).map(\.place)
    }

    static func places(inside polygon: [CLLocationCoordinate2D]) -> [GazetteerPlace] {
        candidates(inside: [polygon], minimumPopulation: 0).map(\.place)
    }

    static func candidates(inside areas: [[CLLocationCoordinate2D]],
                           minimumPopulation: Int) -> [DrawPlaceCandidate] {
        let validAreas = areas.filter { $0.count >= 3 }
        guard !validAreas.isEmpty else { return [] }
        let geometry = CountryGeometryStore.shared
        geometry.loadIfNeeded()
        geometry.loadAnchorsIfNeeded()
        let gazetteer = GazetteerService.shared

        var countryIDs = Set<String>()
        var cityPointsByID: [Int: GazetteerCityPoint] = [:]
        for polygon in validAreas {
            let minLat = polygon.map(\.latitude).min() ?? -90
            let maxLat = polygon.map(\.latitude).max() ?? 90
            let minLon = polygon.map(\.longitude).min() ?? -180
            let maxLon = polygon.map(\.longitude).max() ?? 180
            for coordinate in polygon {
                if let iso = geometry.countryISO2Containing(coordinate) { countryIDs.insert(iso) }
            }
            for (iso, anchor) in geometry.countryAnchors where contains(anchor.center, polygon: polygon) {
                countryIDs.insert(iso)
            }
            for (iso, rings) in geometry.ringsByISO2 where !countryIDs.contains(iso) {
                if rings.lazy.joined().contains(where: {
                    $0.latitude >= minLat && $0.latitude <= maxLat
                        && $0.longitude >= minLon && $0.longitude <= maxLon
                        && contains($0, polygon: polygon)
                }) { countryIDs.insert(iso) }
            }
            for city in gazetteer.cityPoints(
                minimumLatitude: minLat, maximumLatitude: maxLat,
                minimumLongitude: minLon, maximumLongitude: maxLon,
                minimumPopulation: max(0, minimumPopulation))
            where contains(CLLocationCoordinate2D(latitude: city.latitude,
                                                  longitude: city.longitude), polygon: polygon) {
                cityPointsByID[city.rowID] = city
            }
        }

        let countries = gazetteer.countries()
            .filter { countryIDs.contains(normalizedISO2($0.countryISO2 ?? $0.rawID)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .map { DrawPlaceCandidate(place: $0, population: nil) }
        let rankedPoints = cityPointsByID.values.sorted(by: cityRank).prefix(resultLimit)
        let cities = gazetteer.rankedCities(for: Array(rankedPoints)).map {
            DrawPlaceCandidate(place: $0.place, population: $0.population)
        }
        return countries + cities
    }

    static func candidates(near route: [CLLocationCoordinate2D],
                           distanceKilometers corridorKilometers: Double,
                           minimumPopulation: Int) -> [DrawPlaceCandidate] {
        guard route.count >= 2 else { return [] }
        let radius = min(500, max(10, corridorKilometers))
        let gazetteer = GazetteerService.shared
        var qualifyingByID: [Int: GazetteerCityPoint] = [:]
        for index in 1..<route.count {
            let start = route[index - 1]
            let end = route[index]
            for box in boundingBoxes(from: start, to: end, paddingKm: radius) {
                for city in gazetteer.cityPoints(
                    minimumLatitude: box.minLat, maximumLatitude: box.maxLat,
                    minimumLongitude: box.minLon, maximumLongitude: box.maxLon,
                    minimumPopulation: max(0, minimumPopulation)) {
                    guard qualifyingByID[city.rowID] == nil else { continue }
                    let coordinate = CLLocationCoordinate2D(
                        latitude: city.latitude, longitude: city.longitude)
                    if distanceKilometers(from: coordinate, toSegmentFrom: start, to: end) <= radius {
                        qualifyingByID[city.rowID] = city
                    }
                }
            }
        }
        let qualifying = qualifyingByID.values.sorted(by: cityRank).prefix(resultLimit)
        return gazetteer.rankedCities(for: Array(qualifying)).map {
            DrawPlaceCandidate(place: $0.place, population: $0.population)
        }
    }

    static func contains(_ coordinate: CLLocationCoordinate2D,
                         polygon: [CLLocationCoordinate2D]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var previous = polygon[polygon.count - 1]
        for current in polygon {
            let crosses = (current.latitude > coordinate.latitude)
                != (previous.latitude > coordinate.latitude)
            if crosses {
                let longitude = (previous.longitude - current.longitude)
                    * (coordinate.latitude - current.latitude)
                    / (previous.latitude - current.latitude) + current.longitude
                if coordinate.longitude < longitude { inside.toggle() }
            }
            previous = current
        }
        return inside
    }

    static func distanceKilometers(from point: CLLocationCoordinate2D,
                                   to route: [CLLocationCoordinate2D]) -> Double {
        guard route.count >= 2 else { return .greatestFiniteMagnitude }
        var best = Double.greatestFiniteMagnitude
        for index in 1..<route.count {
            best = min(best, distanceKilometers(
                from: point, toSegmentFrom: route[index - 1], to: route[index]))
        }
        return best
    }

    private static func cityRank(_ lhs: GazetteerCityPoint,
                                 _ rhs: GazetteerCityPoint) -> Bool {
        if lhs.population != rhs.population { return lhs.population > rhs.population }
        return lhs.rowID < rhs.rowID
    }

    private struct BoundingBox {
        let minLat: Double
        let maxLat: Double
        let minLon: Double
        let maxLon: Double
    }

    private static func boundingBoxes(from start: CLLocationCoordinate2D,
                                      to end: CLLocationCoordinate2D,
                                      paddingKm: Double) -> [BoundingBox] {
        let latitudePadding = paddingKm / 111.195
        let minLat = max(-90, min(start.latitude, end.latitude) - latitudePadding)
        let maxLat = min(90, max(start.latitude, end.latitude) + latitudePadding)
        let extremeLatitude = min(89.5, max(abs(minLat), abs(maxLat)))
        let longitudePadding = min(180, latitudePadding
            / max(0.01, cos(extremeLatitude * .pi / 180)))
        var startLon = normalizedLongitude(start.longitude)
        var endLon = normalizedLongitude(end.longitude)
        let delta = endLon - startLon
        if delta > 180 { endLon -= 360 }
        else if delta < -180 { endLon += 360 }
        let lower = min(startLon, endLon) - longitudePadding
        let upper = max(startLon, endLon) + longitudePadding
        if upper - lower >= 360 {
            return [BoundingBox(minLat: minLat, maxLat: maxLat, minLon: -180, maxLon: 180)]
        }
        if lower < -180 {
            return [
                BoundingBox(minLat: minLat, maxLat: maxLat, minLon: lower + 360, maxLon: 180),
                BoundingBox(minLat: minLat, maxLat: maxLat, minLon: -180, maxLon: upper),
            ]
        }
        if upper > 180 {
            return [
                BoundingBox(minLat: minLat, maxLat: maxLat, minLon: lower, maxLon: 180),
                BoundingBox(minLat: minLat, maxLat: maxLat, minLon: -180, maxLon: upper - 360),
            ]
        }
        return [BoundingBox(minLat: minLat, maxLat: maxLat, minLon: lower, maxLon: upper)]
    }

    private static func distanceKilometers(from point: CLLocationCoordinate2D,
                                           toSegmentFrom start: CLLocationCoordinate2D,
                                           to end: CLLocationCoordinate2D) -> Double {
        let segmentLength = angularDistance(start, end)
        if segmentLength < 1e-12 { return angularDistance(point, start) * earthRadiusKilometers }
        let pointDistance = angularDistance(start, point)
        let startBearing = bearing(from: start, to: end)
        let pointBearing = bearing(from: start, to: point)
        let angle = normalizedAngle(pointBearing - startBearing)
        let crossTrack = asin(clamp(sin(pointDistance) * sin(angle), -1, 1))
        let alongTrack = atan2(sin(pointDistance) * cos(angle), cos(pointDistance))
        if alongTrack >= 0, alongTrack <= segmentLength {
            return abs(crossTrack) * earthRadiusKilometers
        }
        return min(angularDistance(point, start), angularDistance(point, end))
            * earthRadiusKilometers
    }

    private static func angularDistance(_ lhs: CLLocationCoordinate2D,
                                        _ rhs: CLLocationCoordinate2D) -> Double {
        let lat1 = lhs.latitude * .pi / 180
        let lat2 = rhs.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = normalizedAngle((rhs.longitude - lhs.longitude) * .pi / 180)
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * atan2(sqrt(max(0, a)), sqrt(max(0, 1 - a)))
    }

    private static func bearing(from start: CLLocationCoordinate2D,
                                to end: CLLocationCoordinate2D) -> Double {
        let lat1 = start.latitude * .pi / 180
        let lat2 = end.latitude * .pi / 180
        let dLon = normalizedAngle((end.longitude - start.longitude) * .pi / 180)
        return atan2(sin(dLon) * cos(lat2),
                     cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon))
    }

    private static func normalizedAngle(_ value: Double) -> Double {
        var result = value.truncatingRemainder(dividingBy: 2 * .pi)
        if result > .pi { result -= 2 * .pi }
        if result < -.pi { result += 2 * .pi }
        return result
    }

    private static func normalizedLongitude(_ value: Double) -> Double {
        var result = (value + 180).truncatingRemainder(dividingBy: 360)
        if result < 0 { result += 360 }
        return result - 180
    }

    private static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(upper, max(lower, value))
    }
}
