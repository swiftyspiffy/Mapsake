//
//  RewindView.swift
//  Mapsake
//
//  "Rewind": watch your map draw itself in chronological order. Each visited country's first
//  known date (visit dates when known, else when it was added) becomes a reveal event; the map
//  fills in event by event with a scrubbable timeline, running counters, and a shareable video
//  (RewindReel). Everything derives from existing marks; no new data is stored.
//

import CoreLocation
import OSLog
import SwiftUI

// MARK: - Timeline model

// MARK: - Map canvas

/// The replay map: every country as land, with the countries revealed at `index` filled in the
/// accent (the newest reveal fades in). Same equirectangular projection as the flat world map.
struct RewindMapCanvas: View {
    let timeline: RewindTimeline
    let index: Double            // fractional event index, 0 = first event revealed
    let accent: Color
    let land: Color

    var body: some View {
        Canvas(rendersAsynchronously: false) { ctx, size in
            let store = CountryGeometryStore.shared
            store.loadIfNeeded()
            let s = min(size.width / 360, size.height / 180)
            let offX = (size.width - 360 * s) / 2
            let offY = (size.height - 180 * s) / 2

            func path(for iso: String) -> Path {
                var p = Path()
                for ring in store.overlayRings(iso2: iso) where ring.count > 2 {
                    p.move(to: CGPoint(x: offX + (ring[0].longitude + 180) / 360 * 360 * s,
                                       y: offY + (90 - ring[0].latitude) / 180 * 180 * s))
                    for c in ring.dropFirst() {
                        p.addLine(to: CGPoint(x: offX + (c.longitude + 180) / 360 * 360 * s,
                                              y: offY + (90 - c.latitude) / 180 * 180 * s))
                    }
                    p.closeSubpath()
                }
                return p
            }

            var revealAlpha: [String: Double] = [:]
            for (i, event) in timeline.events.enumerated() {
                let d = index - Double(i)
                guard d >= 0 else { break }
                revealAlpha[event.iso] = min(1, 0.25 + d * 0.75)   // newest reveal fades in
            }
            for iso in store.ringsByISO2.keys {
                if let alpha = revealAlpha[iso] {
                    ctx.fill(path(for: iso), with: .color(accent.opacity(alpha)))
                } else {
                    ctx.fill(path(for: iso), with: .color(land))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Screen

struct RewindView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var timeline = RewindTimeline(events: [])
    @State private var year: Int?
    @State private var years: [Int] = []
    @State private var failed = false
    @State private var rendering: Task<Void, Never>?

    init(year: Int? = nil) {
        _year = State(initialValue: year)
    }

    @State private var progress = 0.0          // 0...1 across all events
    @State private var playing = false
    @State private var generating = false
    @State private var videoProgress = 0.0
    @State private var videoURL: URL?
    @State private var shareFile: ShareableFile?

    private var accent: Color { appState.accent(for: .visited) }
    private var land: Color { colorScheme == .dark ? Color(white: 0.22) : Color(white: 0.80) }
    /// Fractional reveal index for the current progress.
    private var eventIndex: Double { progress * Double(max(1, timeline.events.count)) }
    private var currentEvent: RewindEvent? {
        guard !timeline.isEmpty else { return nil }
        let i = min(timeline.events.count - 1, max(0, Int(eventIndex.rounded(.down))))
        return eventIndex >= 0 ? timeline.events[i] : nil
    }
    /// Playback speed: whole replay in 6..24s depending on how much there is to show.
    private var duration: Double { max(6, min(24, Double(timeline.events.count) * 0.45)) }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if !years.isEmpty || year != nil {
                    Picker("Year", selection: $year) {
                        Text("All time").tag(nil as Int?)
                        ForEach(years, id: \.self) { value in
                            Text(verbatim: String(value)).tag(Optional(value))
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(generating)
                    .accessibilityIdentifier("rewind.year")
                }
                if timeline.isEmpty {
                    emptyState
                } else {
                    RewindMapCanvas(timeline: timeline, index: eventIndex, accent: accent, land: land)
                        .aspectRatio(2, contentMode: .fit)
                        .padding(.horizontal, -8)
                    readout
                    controls
                    if let summary = timeline.summary {
                        Text(verbatim: summary)
                            .font(.subheadline.weight(.medium))
                            .multilineTextAlignment(.center)
                    }
                    if timeline.photoCount > 1 {
                        Text("Estimated straight-line distance between dated photos on your map.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    shareSection
                }
            }
            .padding()
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .navigationTitle("Rewind")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task(id: year) {
            TemporaryFileStore.remove(videoURL)
            videoURL = nil
            failed = false
            years = RewindTimeline.years(marks.marks)
            timeline = RewindTimeline.build(marks, year: year)
            playing = false
            if !timeline.isEmpty && !reduceMotion {
                progress = 0
                playing = true
            } else {
                progress = 1
            }
            if let year, !timeline.isEmpty {
                guard let stats = await RewindTimeline.loadPhotoStats(year: year),
                      !Task.isCancelled else { return }
                timeline.photoCount = stats.count
                timeline.photoDistance = stats.metres
            }
        }
        .task(id: playing) {
            // The playback engine: ~30 ticks/s while playing, stops itself at the end.
            guard playing else { return }
            Log.ui.info("Rewind playback started")
            while playing && !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
                guard playing else { return }
                progress = min(1, progress + 0.033 / duration)
                if progress >= 1 { playing = false }
            }
        }
        .sheet(item: $shareFile) {
            ActivityView(items: ShareAttribution.activityItems($0.url, campaign: .rewind),
                         cleanupManagedURLs: false,
                         onComplete: { if $0 { ReviewPrompt.reached(.keepsakeShared) } })
        }
        .onDisappear {
            rendering?.cancel()
            playing = false
            TemporaryFileStore.remove(videoURL)
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label {
                Text("Nothing to rewind yet")
            } icon: {
                Image(systemName: "memories")
                    .foregroundStyle(accent)
            }
        } description: {
            Text("Mark some visited places and Rewind will replay your map in the order it grew.")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    private var readout: some View {
        let counts = timeline.revealed(at: eventIndex)
        return VStack(spacing: 6) {
            Text(verbatim: currentEvent.map { year == nil ? String($0.year) : $0.date.formatted(date: .abbreviated, time: .omitted) } ?? "")
                .lineLimit(1).minimumScaleFactor(0.55)
                .font(.system(size: 42, weight: .bold).monospacedDigit())
                .contentTransition(.numericText())
                .animation(.snappy, value: currentEvent?.year)
            Text(RewindReel.rewindCounters(counts.countries, counts.continents))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            if let event = currentEvent {
                Text(verbatim: "\(countryFlag(event.iso)) \(event.name)")
                    .font(.subheadline)
                    .foregroundStyle(accent)
                    .id(event.id)
                    .transition(.opacity)
                    .animation(.easeOut(duration: 0.25), value: event.id)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var controls: some View {
        HStack(spacing: 14) {
            Button {
                if progress >= 1 { progress = 0 }
                playing.toggle()
            } label: {
                Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playing ? "Pause" : "Play")
            Slider(value: $progress, in: 0...1) { editing in
                if editing { playing = false }
            }
            .tint(accent)
        }
    }

    private var shareSection: some View {
        VStack(spacing: 10) {
            if generating {
                let pct = "\(Int(videoProgress * 100))%"
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Creating your video \(pct)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            } else if let url = videoURL {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Your video is ready")
                        .font(.subheadline.weight(.medium))
                    Spacer(minLength: 0)
                    Button {
                        SocialShare.saveVideoToPhotos(url) { ok in
                            Log.ui.info("Rewind video save: \(ok)")
                        }
                    } label: { Label("Photos", systemImage: "square.and.arrow.down") }
                    Button { shareFile = ShareableFile(url: url) } label: {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                }
                .font(.subheadline)
                .padding(12)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                if failed { Text("Couldn’t create the video. Try again.").font(.footnote) }
                Button {
                    rendering = Task { await renderVideo() }
                } label: {
                    Label("Create a video of your Rewind", systemImage: "film")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Theme.controlTint.opacity(0.15), in: Capsule())
                        .foregroundStyle(Theme.controlTint)
                }
                .buttonStyle(.pressable)
            }
        }
    }

    private func renderVideo() async {
        guard !generating, !timeline.isEmpty else { return }
        failed = false
        generating = true
        videoProgress = 0
        defer { generating = false }
        do {
            let c = TravelDNA.rgba(of: accent)
            let url = try await RewindReel.make(
                timeline: timeline,
                accent: (c.r, c.g, c.b),
                onProgress: { videoProgress = $0 })
            if Task.isCancelled { TemporaryFileStore.remove(url) } else { videoURL = url }
        } catch {
            failed = !Task.isCancelled
            Log.ui.error("Rewind video failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

nonisolated extension RewindTimeline {
    var summary: String? {
        guard year != nil else { return nil }
        var parts = ["\(String(localized: "Days recorded")) \(days)"]
        if photoCount > 0 { parts.append("\(String(localized: "Photos")) \(photoCount)") }
        if photoCount > 1 {
            let distance = Measurement(value: photoDistance / 1000, unit: UnitLength.kilometers)
            parts.append("≈ " + distance.formatted(.measurement(width: .abbreviated, usage: .road)))
        }
        return parts.joined(separator: " · ")
    }

    static func loadPhotoStats(year: Int) async -> (count: Int, metres: Double)? {
        await CancellableImportWork.run {
            guard !Task.isCancelled else { return nil }
            let photos = PhotoMetadataStore.viewableSpots(PhotoMetadataStore.load())
            guard !Task.isCancelled else { return nil }
            let excluded = AtlasPhotoExclusionCoverage.issues(photos: photos, blacklist: RecordSettings.blacklist)
                .reduce(into: Set<String>()) { $0.formUnion($1.photoIDs) }
            guard !Task.isCancelled else { return nil }
            let visible = photos.compactMap { excluded.contains($0.id) ? nil : $0.meta }
            return photoStats(visible, year: year)
        }
    }

    static func photoStats(_ photos: [PhotoMeta], year: Int, calendar: Calendar = .current) -> (count: Int, metres: Double) {
        guard !Task.isCancelled,
              let day = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let interval = calendar.dateInterval(of: .year, for: day) else { return (0, 0) }
        let dated = photos.compactMap { photo -> (Date, CLLocationCoordinate2D)? in
            guard let date = photo.date, date >= interval.start, date < interval.end else { return nil }
            let point = CLLocationCoordinate2D(latitude: photo.lat, longitude: photo.lon)
            return CLLocationCoordinate2DIsValid(point) ? (date, point) : nil
        }.sorted { ($0.0, $0.1.latitude, $0.1.longitude) < ($1.0, $1.1.latitude, $1.1.longitude) }
        var previous: CLLocation?
        var distance = 0.0
        for (_, point) in dated {
            guard !Task.isCancelled else { return (0, 0) }
            let current = CLLocation(latitude: point.latitude, longitude: point.longitude)
            if let previous { distance += current.distance(from: previous) }
            previous = current
        }
        return (dated.count, distance)
    }
}
