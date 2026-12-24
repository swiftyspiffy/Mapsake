import SwiftUI
import Observation
import OSLog

@MainActor @Observable
final class TVConstellationModel {
    private(set) var threads: [ConstellationThread] = []
    private(set) var places: [String: ConstellationPlace] = [:]
    private(set) var layout: [String: ConstellationPoint] = [:]
    private(set) var progress = 0
    private(set) var total = 0
    private(set) var failed = 0
    private(set) var running = false
    private(set) var analyzed = false
    private var work: Task<Void, Never>?
    private var generation = 0

    func clear() {
        generation += 1; work?.cancel(); work = nil
        threads = []; places = [:]; layout = [:]; running = false; analyzed = false
    }
    func cancel() { generation += 1; work?.cancel(); work = nil; running = false }
    func analyze(_ photos: [TVPhoto]) {
        cancel()
        let ticket = generation
        running = true; progress = 0; failed = 0
        work = Task {
            let result = await Task.detached(priority: .utility) {
                let spots = photos.compactMap { photo -> (id: String, meta: PhotoMeta)? in
                    guard let lat = photo.latitude, let lon = photo.longitude else { return nil }
                    return (photo.id, PhotoMeta(lat: lat, lon: lon, date: photo.date, device: nil,
                        altitude: nil, speed: nil, screenshot: false, edited: false))
                }
                return ConstellationPlanner.plan(spots: spots, alreadyIndexed: [])
            }.value
            guard !Task.isCancelled, ticket == generation else { return }
            let candidates = result.firstPass + result.longTail
            total = candidates.count
            var assets: [String: ConstellationIndex.IndexedAsset] = [:]
            var prints: [String: [Float]] = [:]
            for photo in candidates {
                guard !Task.isCancelled, ticket == generation else { return }
                if let image = await TVPhotoRequest.load(photo.key) {
                    var features = await ConstellationExtractor.features(from: image.image, orientation: image.orientation,
                                                                         revision: ConstellationExtractor.printRevision)
                    features.asset.placeKey = photo.placeKey
                    features.asset.date = photo.meta.date
                    features.asset.light = LightClass.classify(lat: photo.meta.lat, lon: photo.meta.lon, date: photo.meta.date)
                    assets[photo.key] = features.asset
                    if let vector = features.print { prints[photo.key] = vector }
                } else { failed += 1 }
                progress += 1
            }
            guard !Task.isCancelled, ticket == generation else { return }
            let indexed = assets, vectors = prints
            let output = await Task.detached(priority: .utility) {
                Log.measure("constellation.engine") {
                    ConstellationEngine.run(.init(assets: indexed, places: result.places, loadPrint: { vectors[$0] }))
                }
            }.value
            guard !Task.isCancelled, ticket == generation else { return }
            threads = output.threads; places = result.places; layout = output.layout
            running = false; analyzed = true
            Log.constellations.info("tvOS constellation analysis finished: \(output.threads.count) threads")
        }
    }
}

struct TVConstellationsView: View {
    @Environment(TVPhotoLibrary.self) private var media
    @Environment(TVConstellationModel.self) private var model
    @State private var motif = "all"
    @State private var placeLimit = 60
    @FocusState private var focused: String?
    private var threads: [ConstellationThread] {
        model.threads.filter { thread in
            guard motif != "all" else { return true }
            if case .motif(let value) = thread.family { return value.rawValue == motif }
            return false
        }
    }
    var body: some View {
        TVPage(title: "Constellations", subtitle: String(localized: "Visual echoes between distant places")) {
            if !media.authorized {
                NavigationLink { TVPhotosView() } label: { Label("Set up Photos", systemImage: "photo") }
            } else {
                HStack(spacing: 32) {
                    if model.running {
                        ProgressView(value: Double(model.progress), total: Double(max(1, model.total)))
                        Text("\(model.progress) of \(model.total)")
                        Button("Cancel") { model.cancel() }
                    } else {
                        Button(model.analyzed ? "Analyze again" : "Find connections") { model.analyze(media.photos) }
                            .accessibilityIdentifier("tv.constellations.analyze")
                    }
                    Picker("Motif", selection: $motif) {
                        Text("All").tag("all")
                        ForEach(ConstellationMotif.allCases) { Text(verbatim: $0.displayName).tag($0.rawValue) }
                    }
                }
                Text("Photos are analyzed on this Apple TV. iCloud images may download during analysis.")
                    .font(.callout).foregroundStyle(.secondary)
                if model.failed > 0 { Text("\(model.failed) photos could not be loaded. Analyze again to retry.").foregroundStyle(.secondary) }
                if !threads.isEmpty {
                    TVConstellationSky(threads: threads, places: model.places, layout: model.layout, selected: focused)
                        .frame(height: 440)
                    LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                        ForEach(threads) { thread in
                            NavigationLink {
                                TVConstellationDetail(thread: thread, places: model.places)
                            } label: {
                                TVTile(title: title(thread.family),
                                       subtitle: thread.placeKeys.compactMap { model.places[$0]?.localizedName }.joined(separator: " · "),
                                       icon: "sparkles", value: thread.placeKeys.count.formatted(), color: .purple)
                            }.buttonStyle(.card).focused($focused, equals: thread.id)
                                .accessibilityIdentifier("tv.constellations.thread.\(thread.id)")
                        }
                    }
                    TVSection(title: "Places") {
                        let places = model.places.values.sorted { $0.localizedName.localizedStandardCompare($1.localizedName) == .orderedAscending }
                        LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                            ForEach(places.prefix(placeLimit)) { place in
                                NavigationLink { TVConstellationPlaceView(place: place) } label: {
                                    TVTile(title: place.localizedName, icon: "mappin.and.ellipse", color: .purple)
                                }.buttonStyle(.card)
                            }
                        }
                        if places.count > placeLimit { Button("Show more") { placeLimit += 60 } }
                    }
                } else if model.analyzed && !model.running {
                    TVEmptyState(title: "No connections yet", message: "Connections need several photos from distant places with visual or thematic similarities.", icon: "sparkles")
                }
            }
        }
        .onDisappear { model.cancel() }
    }
    private func title(_ family: ThreadFamily) -> String {
        switch family {
        case .motif(let motif): motif.displayName
        case .light(let light): light.displayName
        case .visualEcho: String(localized: "Visual echoes")
        case .ritual: String(localized: "Travel rituals")
        }
    }
}

private struct TVConstellationSky: View {
    @Environment(\.colorScheme) private var scheme
    let threads: [ConstellationThread]
    let places: [String: ConstellationPlace]
    let layout: [String: ConstellationPoint]
    let selected: String?
    @State private var yaw = 0.0
    @State private var pitch = 0.0
    @State private var zoom = 1.0
    @State private var globe = false
    @State private var exploring = false
    @FocusState private var exploreFocused: Bool
    var body: some View {
        VStack(spacing: 24) {
            HStack(spacing: 24) {
                Button("Explore") { exploring = true }
                    .focused($exploreFocused).accessibilityIdentifier("tv.constellations.explore")
                Toggle("Globe", isOn: $globe)
                Button("Reset") { yaw = 0; pitch = 0; zoom = 1; globe = false }
                Text("Use the arrow buttons to explore. Play/Pause changes zoom. Back returns to controls.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            chart
                .clipShape(RoundedRectangle(cornerRadius: 32))
        }
        .fullScreenCover(isPresented: $exploring, onDismiss: { exploreFocused = true }) {
            TVConstellationExplorer(threads: threads, places: places, layout: layout, selected: selected,
                                    yaw: $yaw, pitch: $pitch, zoom: $zoom, globe: globe)
        }
    }
    private var chart: some View {
        TVConstellationChart(threads: threads, places: places, layout: layout, selected: selected,
                             yaw: yaw, pitch: pitch, zoom: zoom, globe: globe)
            .background(scheme == .dark ? Color(red: 0.025, green: 0.035, blue: 0.09) : Color.indigo.opacity(0.06))
    }
}

/// A dedicated exploration surface keeps the page's scroll and focus navigation
/// from taking directional input away from the sky.
private struct TVConstellationExplorer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("tv.reduceMotion") private var tvReduceMotion = false
    @FocusState private var focused: Bool
    let threads: [ConstellationThread]
    let places: [String: ConstellationPlace]
    let layout: [String: ConstellationPoint]
    let selected: String?
    @Binding var yaw: Double
    @Binding var pitch: Double
    @Binding var zoom: Double
    let globe: Bool
    var body: some View {
        VStack(spacing: 28) {
            Text("Constellations").font(.largeTitle.bold())
            TVConstellationChart(threads: threads, places: places, layout: layout, selected: selected,
                                 yaw: yaw, pitch: pitch, zoom: zoom, globe: globe)
                .contentShape(Rectangle()).focusable().focused($focused)
                .accessibilityLabel("Constellations").accessibilityIdentifier("tv.constellations.sky")
                .onMoveCommand { direction in
                    switch direction {
                    case .left: yaw -= 0.15
                    case .right: yaw += 0.15
                    case .up: pitch = min(.pi / 2, pitch + 0.15)
                    case .down: pitch = max(-.pi / 2, pitch - 0.15)
                    default: break
                    }
                }
                .onPlayPauseCommand { zoom = zoom >= 1.8 ? 1 : zoom + 0.4 }
                .onExitCommand { dismiss() }
                .animation(systemReduceMotion || tvReduceMotion ? nil : .easeOut(duration: 0.18), value: yaw)
            Text("Use the arrow buttons to explore. Play/Pause changes zoom. Back returns to controls.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(TVDesign.margin).background(TVBackdrop())
        .onAppear { focused = true }
    }
}

/// Also rendered as the Passport sky card, so the gallery reflects the same analysis.
struct TVConstellationChart: View {
    let threads: [ConstellationThread]
    let places: [String: ConstellationPlace]
    let layout: [String: ConstellationPoint]
    var selected: String? = nil
    var yaw = 0.0
    var pitch = 0.0
    var zoom = 1.0
    var globe = false
    var body: some View {
            Canvas { context, size in
                let keys = Set(threads.flatMap(\.placeKeys))
                let radius = min(size.width, size.height) * 0.34 * zoom
                func projected(_ key: String) -> (point: CGPoint, depth: Double) {
                    let p = globe ? places[key].map(ConstellationLayout.geoSphere) ?? .zero : layout[key] ?? .zero
                    let x = p.x * cos(yaw) + p.z * sin(yaw)
                    let z = -p.x * sin(yaw) + p.z * cos(yaw)
                    let y = p.y * cos(pitch) - z * sin(pitch)
                    let depth = p.y * sin(pitch) + z * cos(pitch)
                    let perspective = 3 / (3 - depth)
                    return (CGPoint(x: size.width / 2 + x * radius * perspective,
                                    y: size.height / 2 - y * radius * perspective), depth)
                }
                for thread in threads {
                    var path = Path()
                    for (index, key) in thread.placeKeys.enumerated() {
                        if index == 0 { path.move(to: projected(key).point) }
                        else { path.addLine(to: projected(key).point) }
                    }
                    context.stroke(path, with: .color(thread.id == selected ? .orange : .purple.opacity(0.45)),
                                   lineWidth: thread.id == selected ? 4 : 1.5)
                }
                let activeKeys = Set(threads.first(where: { $0.id == selected })?.placeKeys ?? [])
                for key in keys.sorted(by: { projected($0).depth < projected($1).depth }) {
                    let p = projected(key)
                    let selected = activeKeys.contains(key)
                    let r = (selected ? 9.0 : 5.0) * (1 + p.depth * 0.3)
                    context.fill(Path(ellipseIn: CGRect(x: p.point.x - r, y: p.point.y - r, width: r * 2, height: r * 2)),
                                 with: .color(selected ? .orange : .primary.opacity(0.55 + (p.depth + 1) * 0.2)))
                    // Keep a dense sky readable; label only the focused thread once it gets crowded.
                    if (keys.count <= 14 || selected), let name = places[key]?.localizedName {
                        context.draw(Text(verbatim: name).font(.system(size: 22, weight: .medium)),
                                     at: CGPoint(x: p.point.x, y: p.point.y + 28))
                    }
                }
            }
    }
}

private struct TVConstellationDetail: View {
    @Environment(TVPhotoLibrary.self) private var media
    let thread: ConstellationThread
    let places: [String: ConstellationPlace]
    @State private var cinema = false
    private var photos: [TVPhoto] {
        let identifiers = thread.pairs.flatMap { [$0.assetKeyA, $0.assetKeyB] }
        let byID = Dictionary(uniqueKeysWithValues: media.photos.map { ($0.id, $0) })
        var seen = Set<String>()
        return identifiers.filter { seen.insert($0).inserted }.compactMap { byID[$0] }
    }
    var body: some View {
        TVPage(title: "Constellations", subtitle: thread.placeKeys.compactMap { places[$0]?.localizedName }.joined(separator: " · ")) {
            LazyVGrid(columns: TVDesign.columns, spacing: 24) {
                ForEach(Array(thread.whyChips.enumerated()), id: \.offset) { _, chip in
                    TVConnectionEvidence(chip: chip).font(.title3).padding(24)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                }
            }
            Button("Play cinema") { cinema = true }.disabled(photos.isEmpty)
            ForEach(Array(thread.pairs.enumerated()), id: \.offset) { _, pair in
                HStack(spacing: 30) {
                    exemplar(pair.assetKeyA, place: pair.placeKeyA)
                    exemplar(pair.assetKeyB, place: pair.placeKeyB)
                }
            }
        }.fullScreenCover(isPresented: $cinema) {
            TVConstellationCinema(thread: thread, places: places)
        }
    }
    private func exemplar(_ id: String, place: String) -> some View {
        Button { cinema = true } label: {
            VStack(alignment: .leading, spacing: 20) {
                TVPhotoImage(assetID: id).frame(height: 360)
                Text(verbatim: places[place]?.localizedName ?? "").font(.title2).padding(20)
            }.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26))
        }.buttonStyle(.card)
    }
}

private struct TVConstellationPlaceView: View {
    @Environment(TVConstellationModel.self) private var model
    let place: ConstellationPlace
    var body: some View {
        TVPage(title: "Constellations", subtitle: place.localizedName) {
            TVGeographicMap(places: [GazetteerPlace(rawID: place.key, kind: .city, name: place.localizedName,
                subtitle: "", countryISO2: place.countryISO2, regionCode: nil, continentCode: nil,
                latitude: place.lat, longitude: place.lon)]).frame(height: 360)
            LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                ForEach(model.threads.filter { $0.placeKeys.contains(place.key) }) { thread in
                    NavigationLink { TVConstellationDetail(thread: thread, places: model.places) } label: {
                        TVTile(title: thread.placeKeys.filter { $0 != place.key }.compactMap { model.places[$0]?.localizedName }.joined(separator: " · "),
                               icon: "sparkles", color: .purple)
                    }.buttonStyle(.card)
                }
            }
        }
    }
}

private struct TVConnectionEvidence: View {
    let chip: WhyChip
    var body: some View {
        switch chip {
        case .motif(let motif): Label(motif.displayName, systemImage: motif.systemImage)
        case .light(let light): Label(light.displayName, systemImage: light.systemImage)
        case .season(let season):
            switch season {
            case 0: Text("Spring")
            case 1: Text("Summer")
            case 2: Text("Autumn")
            default: Text("Winter")
            }
        case .ritualWeek: Label("Same week every year", systemImage: "calendar")
        case .distanceKm(let km):
            let distance = Measurement(value: Double(km), unit: UnitLength.kilometers)
                .formatted(.measurement(width: .abbreviated, usage: .road))
            Text("\(distance) apart")
        case .yearSpan(let first, let last): Text("\(String(first)) to \(String(last))")
        }
    }
}
