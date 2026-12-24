import SwiftUI
import OSLog

/// Keeps at most two full-size images alive. Pair order and saliency match the companion cinema.
struct TVConstellationCinema: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("tv.reduceMotion") private var tvReduceMotion = false
    private var reduceMotion: Bool { systemReduceMotion || tvReduceMotion }
    @Environment(TVPhotoLibrary.self) private var media
    let thread: ConstellationThread
    let places: [String: ConstellationPlace]
    @State private var index = 0
    @State private var image: UIImage?
    @State private var previous: UIImage?
    @State private var anchor = UnitPoint.center
    @State private var opacity = 1.0
    @State private var zoomed = false
    @State private var playing = true
    @State private var loading = false
    @State private var failed = false
    @State private var retry = 0
    private var beats: [(asset: String, place: String)] {
        thread.pairs.prefix(4).flatMap { [($0.assetKeyA, $0.placeKeyA), ($0.assetKeyB, $0.placeKeyB)] }
    }
    private var duration: Double { reduceMotion ? 2.2 : 3.6 }
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()
                if let previous { layer(previous, size: geometry.size) }
                if let image {
                    layer(image, size: geometry.size)
                        .scaleEffect(zoomed && !reduceMotion ? 1.12 : 1.02, anchor: anchor)
                        .opacity(opacity)
                }
                if loading { ProgressView().tint(.white) }
                if failed {
                    VStack(spacing: 24) {
                        Label("Photo unavailable", systemImage: "photo.badge.exclamationmark")
                        Button("Retry") { retry += 1 }
                    }.padding(40).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26))
                }
                VStack(spacing: 24) {
                    Spacer()
                    if beats.indices.contains(index), let place = places[beats[index].place] {
                        Text(verbatim: place.localizedName).font(.title.weight(.semibold)).shadow(radius: 8)
                        if let date = media.photos.first(where: { $0.id == beats[index].asset })?.date {
                            Text(date, format: .dateTime.year()).font(.title3).shadow(radius: 8)
                        }
                    }
                    HStack(spacing: 24) {
                        Button { advance(-1) } label: { Label("Previous", systemImage: "chevron.left") }
                        Button { playing.toggle() } label: { Label(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill") }
                        Button { advance(1) } label: { Label("Next", systemImage: "chevron.right") }
                        Text("\(index + 1) of \(beats.count)").monospacedDigit()
                        Button("Done") { dismiss() }
                    }.padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28))
                }.padding(64)
            }.clipped()
        }
        .ignoresSafeArea().preferredColorScheme(.dark)
        .buttonStyle(TVControlButtonStyle())
        .onPlayPauseCommand { playing.toggle() }
        .onExitCommand { dismiss() }
        .onChange(of: media.revision) { image = nil; previous = nil; dismiss() }
        .task(id: "\(index)|\(retry)") {
            guard media.authorized, beats.indices.contains(index) else { return }
            loading = true; failed = false
            let loaded = await TVPhotoRequest.load(beats[index].asset, edge: 3840)
            guard !Task.isCancelled, media.authorized else { return }
            guard let loaded else { loading = false; failed = true; return }
            let focal = reduceMotion ? nil : await ConstellationSaliency.anchor(loaded.image, orientation: loaded.orientation)
            guard !Task.isCancelled, media.authorized else { return }
            previous = image
            image = UIImage(cgImage: loaded.image, scale: 1, orientation: loaded.uiOrientation)
            anchor = focal ?? .center; zoomed = false; opacity = 0; loading = false
            withAnimation(.easeInOut(duration: reduceMotion ? 0.2 : 0.9)) { opacity = 1 }
            if !reduceMotion { withAnimation(.linear(duration: duration + 1.2)) { zoomed = true } }
            Log.constellations.debug("tvOS cinema loaded beat \(index)")
        }
        .task(id: "\(index)|\(playing)|\(loading)|\(failed)") {
            guard playing, !loading, !failed, image != nil else { return }
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            advance(1)
        }
    }
    private func layer(_ image: UIImage, size: CGSize) -> some View {
        Image(uiImage: image).resizable().scaledToFill().frame(width: size.width, height: size.height).clipped()
    }
    private func advance(_ delta: Int) {
        guard !beats.isEmpty else { return }
        index = (index + delta + beats.count) % beats.count
    }
}
