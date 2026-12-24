//
//  AmbientAtlasView.swift
//  Mapsake
//
//  Ambient Atlas: your world as living artwork. The glowing globe drifts slowly while moments
//  fade through: place spotlights, stats, achievements, your Travel DNA archetype, and (on
//  iPhone/iPad/Mac) memory photos from your library. A clock keeps it useful on a desk or a
//  docked iPad. The screen stays awake while visible; tap anywhere to leave.
//

import OSLog
import SwiftUI

struct AmbientAtlasView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(TravelDNAModel.self) private var dna
    @Environment(\.dismiss) private var dismiss

    @State private var moments: [AmbientMoment] = []
    @State private var index = 0
    @State private var photo: (image: UIImage, place: String)?
    @State private var photoSpots: [(id: String, lat: Double, lon: Double)] = []

    private var accent: Color { appState.accent(for: .visited) }

    /// One overlay view of the map the ambient globe cycles through: the three lenses, the
    /// combined overlay, and the data heatmaps (photos / latest visits / time spent).
    private struct MapMode {
        let title: String
        let fills: [String: UIColor]
        let heat: Bool   // heatmaps always render filled; lens modes honor the user's fill style
        var maplight = false
    }
    @State private var mapModes: [MapMode] = []
    @State private var modeIndex = 0
    private var currentMode: MapMode? {
        mapModes.isEmpty ? nil : mapModes[min(modeIndex, mapModes.count - 1)]
    }

    /// Every populated view of the map, lenses first, then the heatmaps.
    private func buildMapModes() -> [MapMode] {
        var modes: [MapMode] = []
        let maplight = MaplightSnapshotStore.load()
        if maplight.originCount > 0 {
            modes.append(MapMode(
                title: String(localized: "Maplight"), fills: [:], heat: false, maplight: true))
        }
        func lensFills(_ status: TravelStatus) -> [String: UIColor] {
            let fill = UIColor(appState.accent(for: status))
            return Dictionary(uniqueKeysWithValues: marks.countryCodes(status: status).map { ($0, fill) })
        }
        let visited = lensFills(.visited), lived = lensFills(.lived), next = lensFills(.next)
        if !visited.isEmpty { modes.append(MapMode(title: String(localized: "Visited"), fills: visited, heat: false)) }
        if !lived.isEmpty { modes.append(MapMode(title: String(localized: "Lived"), fills: lived, heat: false)) }
        if !next.isEmpty { modes.append(MapMode(title: String(localized: "Next"), fills: next, heat: false)) }
        if [visited, lived, next].filter({ !$0.isEmpty }).count >= 2 {
            // Combined: lived wins over visited wins over next, matching the Atlas.
            var combined = next
            combined.merge(visited) { _, new in new }
            combined.merge(lived) { _, new in new }
            modes.append(MapMode(title: String(localized: "Combined"), fills: combined, heat: false))
        }
        let metrics: [(DataMapMetric, String)] = [
            (.photos, String(localized: "Photos by country")),
            (.recency, String(localized: "Latest visits")),
            (.time, String(localized: "Time spent by country")),
        ]
        for (metric, title) in metrics {
            let colors = DataMapMetric.colors(marks.marks, metric)
            if !colors.isEmpty {
                modes.append(MapMode(title: title, fills: colors.mapValues { UIColor($0) }, heat: true))
            }
        }
        return modes
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            // The real Apple Maps globe (same as the live Atlas): satellite Earth with the space
            // backdrop, marked countries as lens-colored overlays, and the built-in gentle idle
            // spin. Non-interactive + hit-testing off so the dismiss tap always reaches us.
            // (Imagery streams from the network; the overlays and chrome work offline. tvOS keeps
            // the offline SceneKit globe since MapKitAtlasView is not in that target.)
            MapKitAtlasView(colorByCountry: currentMode?.fills ?? [:],
                            fillStyle: (currentMode?.heat ?? false) ? .fill : appState.atlasFillStyle,
                            labelMode: .none,
                            showDetailLabels: false,
                            maplightOrigins: currentMode?.maplight == true
                                ? MaplightSnapshotStore.load().generalizedCells.map {
                                    MaplightOrigin(geohash: $0, sourceMask: 0, earliestDay: nil)
                                } : [],
                            maplightRadius: currentMode?.maplight == true ? appState.maplightRadius : nil,
                            autoRotate: true,
                            interactive: false)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack {
                HStack(alignment: .top) {
                    momentView
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(Date.now, style: .time)
                            .font(.system(size: 34, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.85))
                        if let mode = currentMode {
                            Text(mode.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white.opacity(0.6))
                                .id(mode.title)
                                .transition(.opacity)
                        }
                    }
                    .shadow(color: .black.opacity(0.6), radius: 6)
                }
                Spacer()
                HStack(alignment: .bottom) {
                    photoView
                    Spacer()
                    (Text(verbatim: "Mapsake").foregroundColor(.white.opacity(0.55))
                     + Text(verbatim: ".").foregroundColor(accent))
                        .font(.footnote.weight(.semibold))
                }
            }
            .padding(28)
        }
        .contentShape(Rectangle())
        .onTapGesture { dismiss() }
        .statusBarHidden()
        .task {
            UIApplication.shared.isIdleTimerDisabled = true
            Log.ui.info("Ambient Atlas entered")
            moments = AmbientMoments.build(marks, appState)
            let maplight = MaplightSnapshotStore.load()
            if maplight.originCount > 0 {
                moments.insert(
                    AmbientMoment(
                        icon: "light.beacon.max.fill", flag: nil,
                        headline: String(localized: "Maplight"),
                        caption: String(localized:
                            "\(maplight.landSquareKilometers.formatted(.number.precision(.fractionLength(0)))) km² illuminated")),
                    at: min(1, moments.count))
            }
            await PhotoCountIndex.prewarm()   // the photos heatmap aggregates the whole cache
            mapModes = buildMapModes()
            Log.ui.info("Ambient Atlas: \(mapModes.count) map modes to rotate")
            if let archetype = dna.result?.primary?.name {
                moments.insert(AmbientMoment(icon: "waveform.path.ecg", flag: nil,
                                             headline: archetype,
                                             caption: String(localized: "Your Travel DNA")), at: 1)
            }
            // The strongest constellations, woven from the visual index (iOS-side only:
            // AmbientMoments.swift is shared into tvOS, these types are not).
            let constellationStore = ConstellationThreadStore.load()
            let constellationPlaces = ConstellationIndex.loadPlaces()
            for (n, thread) in constellationStore.threads.prefix(3).enumerated() {
                let headline: String = switch thread.family {
                case .motif(let m): m.displayName
                case .visualEcho: String(localized: "A visual echo")
                case .ritual: String(localized: "Same week every year")
                case .light(let l): l.displayName
                }
                let names = thread.placeKeys.prefix(3)
                    .compactMap { constellationPlaces[$0]?.name }
                    .joined(separator: " · ")
                moments.insert(AmbientMoment(icon: "sparkles", flag: nil,
                                             headline: headline, caption: names),
                               at: min(moments.count, 2 + n * 4))
            }
            photoSpots = PhotoMetadataStore.viewableSpots(PhotoMetadataStore.load())
                .filter { $0.meta.date != nil }
                .shuffled()
                .prefix(60)
                .map { ($0.id, $0.meta.lat, $0.meta.lon) }
            await cycle()
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    /// Advance the moment every ~12 seconds, refreshing the memory photo every other beat.
    private func cycle() async {
        var beat = 0
        while !Task.isCancelled {
            if beat.isMultiple(of: 2) { await loadPhoto() }
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled else { return }
            beat += 1
            withAnimation(.easeInOut(duration: 1.2)) {
                index = moments.isEmpty ? 0 : (index + 1) % moments.count
                if beat.isMultiple(of: 2), mapModes.count > 1 {
                    modeIndex = (modeIndex + 1) % mapModes.count
                    Log.ui.debug("Ambient map mode -> \(mapModes[modeIndex].title)")
                }
            }
        }
    }

    private func loadPhoto() async {
        guard !photoSpots.isEmpty else { return }
        let spot = photoSpots.randomElement()!
        guard let image = await PhotoImageLoader.fullImage(spot.id) else { return }
        let gaz = GazetteerService.shared
        let place = gaz.nearestCity(lat: spot.lat, lon: spot.lon)
            .map {
                [$0.name, $0.countryISO2.map { PlaceNameLocalization.countryName(iso2: $0) }]
                    .compactMap { $0 }.joined(separator: ", ")
            }
        withAnimation(.easeInOut(duration: 1.2)) {
            photo = (image, place ?? "")
        }
    }

    @ViewBuilder
    private var momentView: some View {
        if !moments.isEmpty {
            let moment = moments[min(index, moments.count - 1)]
            HStack(spacing: 12) {
                if let flag = moment.flag {
                    Text(flag).font(.system(size: 40))
                } else if let icon = moment.icon {
                    Image(systemName: icon)
                        .font(.title)
                        .foregroundStyle(accent)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(moment.headline)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                    if let caption = moment.caption {
                        Text(caption)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }
            }
            .id(moment.id)
            .shadow(color: .black.opacity(0.6), radius: 6)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var photoView: some View {
        if let photo {
            VStack(alignment: .leading, spacing: 6) {
                Image(uiImage: photo.image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 210, height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: .black.opacity(0.5), radius: 14)
                if !photo.place.isEmpty {
                    Text(photo.place)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
            }
            .id(photo.image)
            .transition(.opacity)
        }
    }
}
