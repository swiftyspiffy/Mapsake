import SwiftUI
import SwiftData
import Combine
import UIKit
import OSLog

struct TVAtlasView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(TVPhotoLibrary.self) private var media
    @Environment(TVReadModel.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("tv.reduceMotion") private var tvReduceMotion = false
    @Environment(\.scenePhase) private var scenePhase
    @Query private var chunks: [MaplightChunk]
    @AppStorage("tv.ambientTimeout") private var ambientTimeout = 180
    @State private var lens = "visited"
    @State private var globe = true
    @State private var layer = "status"
    @State private var exploring = false
    @State private var rotation = SIMD2<Float>(0.15, 0)
    @State private var distance: Float = 3.4
    @State private var pan = CGSize.zero
    @State private var zoom: CGFloat = 1
    @State private var mapSize = CGSize.zero
    @State private var selectionToken = 0
    @State private var resetToken = 0
    @State private var selectedCountry = ""
    @State private var showingCountry = false
    @State private var lastActivity = Date()
    @State private var ambient = false
    @State private var visible = false
    private var maplight: MaplightCoverageSnapshot { library.maplight }
    @FocusState private var mapFocused: Bool
    @FocusState private var exploreFocused: Bool
    private var statuses: [TravelStatus] { lens == "combined" ? TravelStatus.allCases : [TravelStatus(rawValue: lens) ?? .visited] }
    private var countries: Set<String> { statuses.reduce(into: Set<String>()) { $0.formUnion(marks.countryCodes(status: $1)) } }
    private var origins: [MaplightOrigin] {
        guard let id = marks.profile?.id else { return [] }
        return MaplightOriginMerge.union(chunks.filter { $0.profileID == id && $0.generationID == appState.maplightGenerationID }.flatMap(\.origins))
    }
    private var colors: [String: Color] {
        if layer != "status" {
            let metric: DataMapMetric = layer == "photos" ? .photos : (layer == "days" ? .time : .recency)
            let counts = Dictionary(grouping: media.photos.compactMap(\.country).map(normalizedISO2), by: { $0 }).mapValues(\.count)
            let values = DataMapMetric.values(marks.marks.filter { statuses.contains($0.status) }, metric, photoCounts: counts)
            return DataMapMetric.normalized(values, metric).mapValues(DataMapMetric.heatColor)
        }
        var result: [String: Color] = [:]
        for status in [TravelStatus.next, .visited, .lived] where statuses.contains(status) {
            for code in marks.countryCodes(status: status) { result[code] = appState.accent(for: status) }
        }
        return result
    }
    var body: some View {
        VStack(spacing: 26) {
            HStack(spacing: 28) {
                Picker("Lens", selection: $lens) {
                    ForEach(TravelStatus.allCases) { Text($0.localizedTitle).tag($0.rawValue) }
                    Text("Combined").tag("combined")
                    Text("Maplight").tag("maplight")
                }.pickerStyle(.segmented)
                Picker("View", selection: $globe) { Text("Globe").tag(true); Text("Flat map").tag(false) }
                    .pickerStyle(.segmented).frame(width: 440)
            }.disabled(exploring)
            if exploring { Color.clear } else { mapSurface }
            if layer != "status" && lens != "maplight" {
                HStack {
                    Text(layer == "photos" ? "Fewer photos" : (layer == "days" ? "Less time" : "Older"))
                    LinearGradient(colors: [.blue, .orange], startPoint: .leading, endPoint: .trailing).frame(width: 300, height: 12).clipShape(Capsule())
                    Text(layer == "photos" ? "More photos" : (layer == "days" ? "More time" : "Recent"))
                }.font(.body).accessibilityElement(children: .combine)
            }
            HStack(spacing: 22) {
                Button("Explore map") { exploring = true; mapFocused = true; lastActivity = .now }
                    .accessibilityIdentifier("tv.atlas.explore").focused($exploreFocused)
                Button("Zoom") { toggleZoom() }
                Button("Reset") { rotation = SIMD2(0.15, 0); distance = 3.4; pan = .zero; zoom = 1; resetToken += 1 }
                Picker("Map layers", selection: $layer) {
                    Text("Lens").tag("status")
                    Text("Photo count").tag("photos")
                    Text("Time Spent").tag("days")
                    Text("Recency").tag("recency")
                }
                NavigationLink { TVPlaceBrowser(status: TravelStatus(rawValue: lens)) } label: {
                    Label("\(appState.countedCount(countries)) countries", systemImage: "globe")
                }
            }.font(.body).disabled(exploring)
            if lens == "maplight" {
                HStack(spacing: 38) {
                    Text("\(maplight.landSquareKilometers.formatted(.number.precision(.fractionLength(0)))) km² uncovered")
                    Text("\(maplight.countriesLit) countries")
                    Text("\(maplight.originCount) origins")
                    NavigationLink { TVMaplightDetailView() } label: { Label("Details", systemImage: "info.circle") }
                }.font(.title3).disabled(exploring)
            }
        }
        .padding(50).background(TVBackdrop())
        .onExitCommand(perform: explorationExitAction)
        .background(TVActivityMonitor { lastActivity = .now })
        .onAppear { visible = true; lastActivity = .now }
        .onDisappear { visible = false }
        .onChange(of: lens) { lastActivity = .now }
        .onChange(of: globe) { lastActivity = .now }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in
            guard visible, scenePhase == .active, ambientTimeout > 0, !ambient, !exploring,
                  !marks.marks.isEmpty, Date.now.timeIntervalSince(lastActivity) >= Double(ambientTimeout) else { return }
            ambient = true
        }
        .fullScreenCover(isPresented: $exploring, onDismiss: {
            showingCountry = false
            exploreFocused = true
        }) {
            // A dedicated surface prevents the native sidebar from taking Left.
            // Keep country navigation in that surface so focus has one presentation owner.
            NavigationStack {
                mapSurface.padding(TVDesign.margin).background(TVBackdrop())
                    .onAppear { mapFocused = true }
                    .navigationDestination(isPresented: $showingCountry) {
                        TVCountryView(iso2: selectedCountry)
                    }
            }
            .preferredColorScheme(colorScheme)
        }
        .fullScreenCover(isPresented: $ambient, onDismiss: { lastActivity = .now }) { TVAmbientView(standalone: true) }

    }
    private var mapSurface: some View {
        ZStack(alignment: .bottomLeading) {
            map
                .contentShape(Rectangle())
                .focusable(exploring).focused($mapFocused)
                .accessibilityIdentifier("tv.atlas.map")
                .onMoveCommand { direction in
                    guard exploring else { return }
                    lastActivity = .now
                    switch direction {
                    case .left: rotation.y -= 0.12; pan.width += 55
                    case .right: rotation.y += 0.12; pan.width -= 55
                    case .up: rotation.x = min(1.4, rotation.x + 0.1); pan.height += 40
                    case .down: rotation.x = max(-1.4, rotation.x - 0.1); pan.height -= 40
                    default: break
                    }
                    clampPan()
                }
                .onTapGesture { selectCountry() }
                .onGeometryChange(for: CGSize.self) { $0.size } action: { mapSize = $0; clampPan() }
                .onExitCommand(perform: explorationExitAction)
                .onPlayPauseCommand { if exploring { toggleZoom() } }
                .overlay(alignment: .bottomLeading) {
                    if marks.marks.isEmpty && lens != "maplight" && !exploring {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("No places yet").font(.title2.weight(.bold))
                            Text("Sign in to the same iCloud account you use on your iPhone. New places can take a few minutes to sync to Apple TV.")
                                .font(.body).foregroundStyle(.secondary)
                        }.padding(24).frame(maxWidth: 640)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
                            .padding(24).allowsHitTesting(false)
                    }
                }
            if exploring {
                Image(systemName: "plus.circle").font(.system(size: 44)).foregroundStyle(.white)
                    .shadow(color: .black, radius: 3).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false).accessibilityHidden(true)
                Text("Use the arrows to explore. Select opens the country at the crosshair. Play/Pause changes zoom. Back returns to the controls.")
                    .font(.body).padding(22).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22)).padding(24)
            }
        }
        .frame(maxHeight: .infinity).clipShape(RoundedRectangle(cornerRadius: 32))
    }

    @ViewBuilder private var map: some View {
        if lens == "maplight" {
            if globe {
                RealisticGlobeView(theme: .nightLights, rotationDuration: reduceMotion || tvReduceMotion || !appState.globeAutoRotate ? 0 : 120,
                    interactive: false, maplightOrigins: origins, maplightRadius: appState.maplightRadius,
                    remoteRotation: exploring ? rotation : nil, remoteDistance: distance,
                    remoteSelection: selectionToken, remoteReset: resetToken, onSelectCountry: openCountry)
            } else { TVMaplightCanvas(origins: origins, radius: appState.maplightRadius).scaleEffect(zoom).offset(pan) }
        } else if globe {
            RealisticGlobeView(highlighted: countries, accent: UIColor(appState.accent), colors: colors.mapValues { UIColor($0) },
                theme: appState.globeTheme, rotationDuration: reduceMotion || tvReduceMotion || !appState.globeAutoRotate ? 0 : 120, interactive: false,
                atmosphereColor: appState.atmosphereColor, glowIntensity: appState.globeGlowIntensity,
                remoteRotation: exploring ? rotation : nil, remoteDistance: distance,
                    remoteSelection: selectionToken, remoteReset: resetToken, onSelectCountry: openCountry)
        } else {
            WorldMapCanvas(visited: countries, colors: colors,
                           stateColors: Dictionary(marks.marks.filter { statuses.contains($0.status) }.compactMap { mark in
                               mark.regionCode.map { ($0, appState.accent(for: mark.status)) }
                           }, uniquingKeysWith: { a, _ in a }),
                           labelMode: appState.mapLabelMode, theme: appState.globeTheme)
                .scaleEffect(zoom).offset(pan)
        }
    }
    private func toggleZoom() {
        distance = distance < 3 ? 3.4 : 2
        zoom = zoom == 1 ? 2 : 1
        clampPan()
        lastActivity = .now
    }
    private func clampPan() {
        let scale = min(mapSize.width / 360, mapSize.height / 180) * zoom
        let maxX = max(0, (360 * scale - mapSize.width) / 2)
        let maxY = max(0, (180 * scale - mapSize.height) / 2)
        pan.width = max(-maxX, min(maxX, pan.width))
        pan.height = max(-maxY, min(maxY, pan.height))
    }
    private func selectCountry() {
        guard exploring else { return }
        Log.atlas.info("TV atlas country selection requested")
        lastActivity = .now
        if globe { selectionToken += 1; return }
        let scale = min(mapSize.width / 360, mapSize.height / 180) * zoom
        guard scale > 0 else { return }
        let lat = Double(pan.height / scale), lon = Double(-pan.width / scale)
        if let code = CountryGeometryStore.shared.countryISO2Containing(lat: lat, lon: lon) { openCountry(code) }
    }
    private var explorationExitAction: (() -> Void)? {
        guard exploring, !showingCountry else { return nil }
        return { exitExploration() }
    }
    private func exitExploration() {
        mapFocused = false
        exploring = false
    }
    private func openCountry(_ code: String) {
        Log.atlas.info("TV atlas country detail requested")
        selectedCountry = code
        mapFocused = false
        showingCountry = true
    }
}
