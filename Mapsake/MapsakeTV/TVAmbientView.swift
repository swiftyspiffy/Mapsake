import SwiftUI

struct TVAmbientView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(TVPhotoLibrary.self) private var media
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("tv.reduceMotion") private var tvReduceMotion = false
    @Environment(\.scenePhase) private var scenePhase
    var standalone = false
    @AppStorage("tv.ambient.scene") private var scene = "globe"
    @AppStorage("tv.ambient.interval") private var interval = 15
    @AppStorage("tv.ambient.captions") private var captions = true
    @State private var moments: [AmbientMoment] = []
    @State private var index = 0
    @State private var playing = true
    @State private var previousIdleSetting = false
    @State private var active = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            backdrop
                .accessibilityHidden(true)
            LinearGradient(colors: [.black.opacity(0.55), .clear, .black.opacity(0.8)],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .top, spacing: 40) {
                    if captions, !moments.isEmpty {
                        let moment = moments[index % moments.count]
                        VStack(alignment: .leading, spacing: 16) {
                            if let flag = moment.flag { Text(verbatim: flag).font(.system(size: 64)) }
                            Text(verbatim: moment.headline).font(.system(size: 48, weight: .bold, design: .rounded))
                            if let caption = moment.caption { Text(verbatim: caption).font(.title3).foregroundStyle(.white.opacity(0.8)) }
                        }.frame(maxWidth: 900, alignment: .leading).id(moment.id)
                    }
                    Spacer()
                    Text(Date.now, style: .time).font(.system(size: 54, weight: .medium, design: .rounded)).monospacedDigit()
                }
                Spacer()
                HStack(spacing: 28) {
                    Picker("Scene", selection: $scene) {
                        Text("Globe").tag("globe")
                        Text("World map").tag("map")
                        Text("Photos").tag("photos")
                        Text("World Clock").tag("clock")
                    }.frame(maxWidth: 400).accessibilityIdentifier("tv.ambient.scene")
                    Button { advance(-1) } label: { Label("Previous", systemImage: "backward.end.fill") }
                    Button { playing.toggle() } label: {
                        Label(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill")
                    }
                    Button { advance(1) } label: { Label("Next", systemImage: "forward.end.fill") }
                    Toggle("Captions", isOn: $captions)
                    if standalone { Button("Done") { dismiss() } }
                }.font(.callout).focusSection()
            }.padding(TVDesign.margin).foregroundStyle(.white)
                // Let Right from the sidebar reach the bottom controls across the empty sky.
                .focusSection()
        }
        .preferredColorScheme(.dark)
        .buttonStyle(TVControlButtonStyle())
        .onPlayPauseCommand { playing.toggle() }
        .modifier(TVAmbientExit(standalone: standalone))
        .onAppear {
            previousIdleSetting = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            active = true
        }
        .onDisappear { active = false; UIApplication.shared.isIdleTimerDisabled = previousIdleSetting }
        .onChange(of: scenePhase) { _, phase in
            UIApplication.shared.isIdleTimerDisabled = active && phase == .active ? true : previousIdleSetting
        }
        .task(id: marks.revision) { moments = AmbientMoments.build(marks, appState) }
        .task(id: "\(playing)|\(interval)|\(scenePhase == .active)") {
            guard playing, scenePhase == .active else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(max(5, interval))) } catch { return }
                if reduceMotion || tvReduceMotion { advance(1) }
                else { withAnimation(.easeInOut(duration: 0.8)) { advance(1) } }
            }
        }
    }
    @ViewBuilder private var backdrop: some View {
        switch scene {
        case "map":
            WorldMapCanvas(visited: marks.countryCodes(status: .visited), visitedColor: appState.accent(for: .visited))
                .padding(80)
        case "photos":
            if media.authorized, !media.photos.isEmpty {
                TVPhotoImage(assetID: media.photos[index % media.photos.count].id, fullSize: true)
                    .id(media.photos[index % media.photos.count].id).transition(.opacity).ignoresSafeArea()
            } else {
                TVEmptyState(title: "No photos available", message: "Open Photos in Explore to allow access and load your library.", icon: "photo")
                    .padding(100)
            }
        case "clock":
            Text(Date.now, style: .time).font(.system(size: 220, weight: .thin, design: .rounded))
                .monospacedDigit().foregroundStyle(.white).minimumScaleFactor(0.5).padding(100)
        default:
            RealisticGlobeView(highlighted: marks.countryCodes(status: .visited),
                accent: UIColor(appState.accent(for: .visited)), theme: appState.globeTheme,
                rotationDuration: playing && !reduceMotion && !tvReduceMotion ? 120 : 0, interactive: false,
                glowIntensity: appState.globeGlowIntensity).ignoresSafeArea()
        }
    }
    private func advance(_ delta: Int) {
        let count = max(moments.count, media.photos.count, 1)
        index = (index + delta + count) % count
    }
}

private struct TVAmbientExit: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    let standalone: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if standalone { content.onExitCommand { dismiss() } }
        else { content }
    }
}
