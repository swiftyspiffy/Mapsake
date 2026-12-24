//
//  MaplightViews.swift
//  Mapsake
//
//  Compact Maplight controls, progress/history, privacy/reset settings, and origin details.
//

import SwiftUI
import OSLog

struct MaplightControlLabel: View {
    var body: some View {
        Label("Maplight", systemImage: "light.beacon.max.fill")
            .font(.footnote.weight(.bold))
            .foregroundStyle(.orange)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: Capsule())
            .accessibilityIdentifier("atlas.maplight")
    }
}

struct MaplightSummaryTray: View {
    let snapshot: MaplightCoverageSnapshot
    let source: PassportInsightSource
    var onHistory: () -> Void
    var onSettings: () -> Void

    var body: some View {
        VStack(spacing: 13) {
            HStack {
                Label(headline, systemImage: "sparkles")
                    .font(.headline)
                    .foregroundStyle(.orange)
                Spacer()
                Text("Estimated")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            HStack {
                stat(String(format: "%.4f%%", snapshot.earthLandPercent), "Earth land")
                stat(snapshot.landSquareKilometers.formatted(
                    .number.precision(.fractionLength(0))), "km² uncovered")
                stat(snapshot.countriesLit.formatted(), "Countries")
                stat(snapshot.originCount.formatted(), "Origins")
            }
            Divider()
            HStack {
                Button(action: onHistory) {
                    Label("History", systemImage: "clock.arrow.circlepath")
                }
                Spacer()
                Button(action: onSettings) {
                    Label("Maplight Settings", systemImage: "gearshape")
                }
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.plain)
        }
        .card()
    }

    private var headline: LocalizedStringKey {
        switch source {
        case .photos: "Your photos light up the world"
        case .addedPlaces: "Your added places light up the world"
        case .both: "Your travels light up the world"
        }
    }

    private func stat(_ value: String, _ label: LocalizedStringKey) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.subheadline.weight(.bold)).lineLimit(1).minimumScaleFactor(0.65)
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

struct MaplightEmptyView: View {
    let source: PassportInsightSource
    let photosLimited: Bool
    var onImport: () -> Void
    var onSelectMorePhotos: () -> Void
    var onAllowFullAccess: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "light.beacon.max")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.orange)
            Text(headline)
                .font(.headline)
            Text(description)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if source.includesAddedPlaces {
                Button(action: onImport) {
                    Label("Record", systemImage: "mappin.and.ellipse")
                }
                .font(.subheadline.weight(.semibold))
            }
            if source.includesPhotos && photosLimited {
                HStack {
                    Button("Select More Photos", action: onSelectMorePhotos)
                    Button("Allow Full Access", action: onAllowFullAccess)
                }
                .font(.caption.weight(.semibold))
            } else if source == .photos {
                Button(action: onImport) {
                    Label("Import Photos", systemImage: "photo.badge.plus")
                }
                .font(.subheadline.weight(.semibold))
            }
        }
        .padding(18)
        .frame(maxWidth: 340)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.bottom, 255)
    }

    private var headline: LocalizedStringKey {
        switch source {
        case .photos: "Your photos light up the world"
        case .addedPlaces: "Your added places light up the world"
        case .both: "Your travels light up the world"
        }
    }

    private var description: LocalizedStringKey {
        switch source {
        case .photos:
            "Import Apple Photos or Immich metadata to reveal the places in your photo history. Maplight never stores photo pixels or precise coordinates."
        case .addedPlaces:
            "Add places in Record to light up Maplight without using photos. Maplight uses only generalized locations."
        case .both:
            "Add places in Record or import Apple Photos or Immich metadata to light up Maplight. Maplight never stores photo pixels or precise coordinates."
        }
    }
}

struct MaplightHistoryView: View {
    let snapshot: MaplightCoverageSnapshot
    let origins: [MaplightOrigin]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedIndex = 0
    @State private var playing = false
    @State private var reelProgress = 0.0
    @State private var makingReel = false
    @State private var reelFile: ShareableFile?

    private var selected: MaplightYearSnapshot? {
        snapshot.timeline.indices.contains(selectedIndex) ? snapshot.timeline[selectedIndex] : nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                if snapshot.timeline.isEmpty {
                    ContentUnavailableView(
                        "No dated discoveries",
                        systemImage: "calendar.badge.exclamationmark",
                        description: Text("Undated origins remain included in All Time and appear last in a Maplight reel."))
                } else {
                    Spacer()
                    Image(systemName: "globe.americas.fill")
                        .font(.system(size: 112))
                        .foregroundStyle(.orange.gradient)
                        .shadow(color: .orange.opacity(0.45), radius: 25)
                        .symbolEffect(.pulse, options: .repeating, isActive: playing && !reduceMotion)
                    Text(verbatim: selected.map { String($0.year) } ?? "")
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                    if let selected {
                        Text("\(selected.squareKilometers.formatted(.number.precision(.fractionLength(0)))) km² · \(selected.countries) countries · \(selected.origins) origins")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(selectedIndex) },
                            set: { selectedIndex = Int($0.rounded()) }),
                        in: 0...Double(max(0, snapshot.timeline.count - 1)),
                        step: 1)
                    HStack {
                        Text(verbatim: String(snapshot.timeline.first?.year ?? 0))
                        Spacer()
                        Button {
                            playing.toggle()
                            if playing { play() }
                        } label: {
                            Label(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill")
                        }
                        Spacer()
                        Text("All Time")
                    }
                    .font(.caption.weight(.semibold))
                    Button {
                        createReel()
                    } label: {
                        if makingReel {
                            Label("Creating reel \(Int(reelProgress * 100))%", systemImage: "film")
                        } else {
                            Label("Share Maplight Reel", systemImage: "square.and.arrow.up")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.controlTint)
                    .foregroundStyle(Theme.controlForeground)
                    .disabled(makingReel)
                    Spacer()
                }
            }
            .padding()
            .navigationTitle("Maplight History")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { selectedIndex = max(0, snapshot.timeline.count - 1) }
            .onDisappear { playing = false }
            .sheet(item: $reelFile) { file in
                ActivityView(items: [file.url])
            }
        }
    }

    private func play() {
        selectedIndex = 0
        Task { @MainActor in
            while playing && selectedIndex < snapshot.timeline.count - 1 {
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 900 : 550))
                guard playing else { return }
                selectedIndex += 1
            }
            playing = false
        }
    }

    private func createReel() {
        makingReel = true
        Task {
            do {
                let url = try await MaplightReel.make(
                    origins: origins, snapshot: snapshot,
                    onProgress: { reelProgress = $0 })
                reelFile = ShareableFile(url: url)
            } catch {
                Log.maplight.error("Maplight reel failed: \(error.localizedDescription, privacy: .public)")
            }
            makingReel = false
        }
    }
}

struct MaplightSettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    var onRebuild: () -> Void
    var onErase: () -> Void
    @State private var confirmation: Confirmation?

    private enum Confirmation: String, Identifiable {
        case rebuild, erase
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Reveal radius") {
                    Picker("Reveal radius", selection: Bindable(appState).maplightRadius) {
                        ForEach(MaplightRadius.allCases) { radius in
                            Text(verbatim: radius.label).tag(radius)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("Achievements follow this radius and may relock when it shrinks.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Privacy") {
                    Toggle("Share Maplight totals with friends",
                           isOn: Bindable(appState).shareMaplightTotalsWithFriends)
                    Text("Friends receive totals only: never origins, dates, sources, or your footprint.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("History") {
                    Button("Rebuild from current sources") { confirmation = .rebuild }
                    Button("Erase Maplight history", role: .destructive) { confirmation = .erase }
                    Text("Removing a source photo never restores fog. Rebuild or erase starts a new generation so old synced chunks cannot return.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Maplight Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert(item: $confirmation) { item in
                switch item {
                case .rebuild:
                    Alert(
                        title: Text("Rebuild Maplight?"),
                        message: Text("This replaces the permanent history with discoveries from sources available now."),
                        primaryButton: .destructive(Text("Rebuild")) { onRebuild(); dismiss() },
                        secondaryButton: .cancel())
                case .erase:
                    Alert(
                        title: Text("Erase Maplight history?"),
                        message: Text("This clears the footprint and Maplight achievement history on your synced devices."),
                        primaryButton: .destructive(Text("Erase")) { onErase(); dismiss() },
                        secondaryButton: .cancel())
                }
            }
        }
    }
}

struct MaplightOriginDetailView: View {
    let origin: MaplightOrigin
    let locallyAvailablePhotos: Int
    let latestDate: Date?
    @Environment(\.dismiss) private var dismiss

    private var placeName: String {
        let coordinate = origin.coordinate
        let city = GazetteerService.shared.nearestCity(
            lat: coordinate.latitude, lon: coordinate.longitude)
        let country = city?.countryISO2.map { PlaceNameLocalization.countryName(iso2: $0) }
        return [city?.name, country].compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Place", value: placeName.isEmpty
                                   ? String(localized: "Approximate location") : placeName)
                    if let date = origin.earliestDate {
                        LabeledContent("First light", value: date.formatted(date: .abbreviated, time: .omitted))
                    }
                    if let latestDate {
                        LabeledContent("Latest capture", value: latestDate.formatted(date: .abbreviated, time: .omitted))
                    }
                    LabeledContent("Local photos", value: locallyAvailablePhotos.formatted())
                }
                Section("Sources") {
                    ForEach(origin.sources.sorted(by: { $0.rawValue < $1.rawValue })) { source in
                        Label(source.title, systemImage: source.systemImage)
                    }
                }
                if locallyAvailablePhotos == 0 {
                    Section {
                        Text("This permanent discovery remains lit, but its original source is no longer available.")
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    Text("Location is stored as an approximately 1 km geohash cell.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(placeName.isEmpty ? String(localized: "Maplight Discovery") : placeName)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
