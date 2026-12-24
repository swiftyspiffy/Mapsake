import SwiftUI
import MapKit

struct TVPhotoRoutesView: View {
    @Environment(TVPhotoLibrary.self) private var media
    @Environment(TVReadModel.self) private var library
    @State private var tripID = "all"
    @State private var segments: [PhotoRouteSegment] = []
    @State private var paths: [PreparedPhotoRouteSegment] = []
    @State private var selected = 0
    @State private var playing = false
    @State private var loading = false
    @State private var limit = 60
    @State private var streetMap = false
    private var displayedPaths: [PreparedPhotoRouteSegment] {
        guard segments.indices.contains(selected), !paths.contains(where: { $0.segment.id == segments[selected].id }) else { return paths }
        return paths + PhotoRouteProjection.prepareForDisplay([segments[selected]])
    }
    var body: some View {
        TVPage(title: "Photo Routes") {
            if !media.authorized {
                NavigationLink { TVPhotosView() } label: { Label("Set up Photos", systemImage: "photo") }
            } else {
                Picker("Journey", selection: $tripID) {
                    Text("All journeys").tag("all")
                    ForEach(library.trips) { Text(verbatim: $0.title).tag($0.id) }
                }
                if loading { ProgressView() }
                if !segments.isEmpty {
                    ZStack {
                        if streetMap {
                            Map(initialPosition: .automatic, interactionModes: []) {
                        ForEach(Array(displayedPaths.enumerated()), id: \.offset) { _, prepared in
                            ForEach(Array(prepared.paths.enumerated()), id: \.offset) { _, path in
                                MapPolyline(coordinates: path.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) })
                                    .stroke(prepared.segment.id == segments[selected].id ? .orange : .blue.opacity(0.65), lineWidth: 5)
                            }
                        }
                        Marker("Selected leg", coordinate: .init(latitude: segments[selected].end.latitude, longitude: segments[selected].end.longitude))
                            .tint(.orange)
                    }
                        } else {
                            TVOfflineMap(pins: [MapPin(id: "selected", coordinate: .init(latitude: segments[selected].end.latitude,
                                longitude: segments[selected].end.longitude), name: String(localized: "Selected leg"), tint: .orange)],
                                lines: displayedPaths.flatMap { prepared in prepared.paths.map { path in
                                    TVOfflineMap.Line(points: path.map { .init(latitude: $0.latitude, longitude: $0.longitude) },
                                        color: prepared.segment.id == segments[selected].id ? .orange : .blue.opacity(0.65))
                                } })
                        }
                    }.frame(height: 460).clipShape(RoundedRectangle(cornerRadius: 30))
                        .overlay(alignment: .topTrailing) {
                            Button(streetMap ? "Offline map" : "Street map") { streetMap.toggle() }.padding(20)
                        }
                    HStack(spacing: 28) {
                        Button("Previous") { move(-1) }
                        Button(playing ? "Pause" : "Play") { playing.toggle() }
                        Button("Next") { move(1) }
                        Text("\(selected + 1) of \(segments.count)")
                    }
                    Text(verbatim: tvDateRange(segments[selected].startDate, segments[selected].endDate)).font(.title2)
                    Text("\((segments[selected].distanceMeters / 1000).formatted(.number.precision(.fractionLength(1)))) km")
                    Text("Straight lines connect photo locations inside existing journeys. They do not represent the exact route traveled.")
                        .foregroundStyle(.secondary).font(.callout)
                    if segments.count > paths.count { Text("The overview samples long routes. Every leg is available below.").font(.callout).foregroundStyle(.secondary) }
                    LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                        ForEach(Array(segments.prefix(limit).enumerated()), id: \.element.id) { index, leg in
                            Button { selected = index; playing = false } label: {
                                TVTile(title: tvDateRange(leg.startDate, leg.endDate), icon: "point.topleft.down.to.point.bottomright.curvepath",
                                       value: String(localized: "\((leg.distanceMeters / 1000).formatted(.number.precision(.fractionLength(1)))) km"), color: .blue)
                            }.buttonStyle(.card)
                        }
                    }
                    if segments.count > limit { Button("Show more") { limit += 60 } }
                } else if !loading {
                    TVEmptyState(title: "No photo routes yet", message: "Routes need dated, located photos inside your journeys.", icon: "point.topleft.down.to.point.bottomright.curvepath")
                }
            }
        }
        .task(id: "\(media.revision)|\(tripID)|\(library.lastLoaded?.timeIntervalSince1970 ?? 0)") {
            loading = true; playing = false
            let points = media.photos.compactMap { photo -> PhotoRoutePoint? in
                guard let lat = photo.latitude, let lon = photo.longitude else { return nil }
                return PhotoRoutePoint(id: photo.id, latitude: lat, longitude: lon, date: photo.date)
            }
            let windows = library.trips.filter { tripID == "all" || $0.id == tripID }
                .map { PhotoRouteJourneyWindow(id: $0.id, start: $0.startDate, end: $0.endDate) }
            let value = await Task.detached(priority: .utility) {
                PhotoRouteProjection.segments(points: points, journeyWindows: windows)
            }.value
            guard !Task.isCancelled else { return }
            segments = value; selected = 0
            let sampled = value.count <= 600 ? value : (0..<600).map { value[$0 * value.count / 600] }
            paths = PhotoRouteProjection.prepareForDisplay(sampled)
            loading = false
        }
        .onPlayPauseCommand { if !segments.isEmpty { playing.toggle() } }
        .task(id: playing) {
            guard playing else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                if selected + 1 >= segments.count { playing = false; return }
                move(1)
            }
        }
    }
    private func move(_ delta: Int) {
        guard !segments.isEmpty else { return }
        selected = (selected + delta + segments.count) % segments.count
    }
}
