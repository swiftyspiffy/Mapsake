//
//  AtlasNavigationSearchView.swift
//  Mapsake
//
//  Atlas navigation search. Results move the camera and open place details. Marking remains an
//  explicit action in those details; choosing a result alone never creates a PlaceMark.
//

import AVFoundation
import CoreLocation
import Speech
import SwiftUI

struct AtlasSearchSelection: Equatable, Sendable {
    let name: String
    let latitude: Double
    let longitude: Double
    let cameraDistance: Double
    let featuredDestinationID: String?
    let place: GazetteerPlace?

    init(name: String, latitude: Double, longitude: Double, cameraDistance: Double,
         featuredDestinationID: String?, place: GazetteerPlace? = nil) {
        self.name = name; self.latitude = latitude; self.longitude = longitude
        self.cameraDistance = cameraDistance; self.featuredDestinationID = featuredDestinationID
        self.place = place
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

struct AtlasNavigationSearchResult: Identifiable, Equatable {
    let id: String
    let name: String
    let subtitle: String
    let symbol: String
    let recentPlace: GazetteerPlace
    let selection: AtlasSearchSelection
}

enum AtlasNavigationSearchEngine {
    @MainActor
    static func results(for query: String) -> [AtlasNavigationSearchResult] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        return Log.measure("AtlasNavigationSearch") {
            var output: [AtlasNavigationSearchResult] = []
            for place in GazetteerService.shared.search(needle, limit: 24) {
                guard let latitude = place.latitude, let longitude = place.longitude else { continue }
                output.append(AtlasNavigationSearchResult(
                    id: "place:\(place.kind.rawValue):\(place.rawID)",
                    name: place.localizedName, subtitle: place.localizedSubtitle,
                    symbol: place.kind.systemImage, recentPlace: place,
                    selection: AtlasSearchSelection(
                        name: place.name, latitude: latitude, longitude: longitude,
                        cameraDistance: distance(for: place.kind),
                        featuredDestinationID: nil, place: place)))
            }
            let folded = needle.folding(
                options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            for destination in FeaturedDestinationCatalog.destinations where
                destination.name.folding(
                    options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                    .contains(folded) {
                output.append(AtlasNavigationSearchResult(
                    id: "destination:\(destination.id)", name: destination.name,
                    subtitle: destination.kind.rowTitle,
                    symbol: destination.iconAssetName ?? destination.kind.icon,
                    recentPlace: destination.place,
                    selection: AtlasSearchSelection(
                        name: destination.name, latitude: destination.latitude,
                        longitude: destination.longitude, cameraDistance: 180_000,
                        featuredDestinationID: destination.id, place: destination.place)))
            }
            var seen = Set<String>()
            return output.filter { seen.insert($0.id).inserted }.prefix(40).map { $0 }
        }
    }

    static func selection(for place: GazetteerPlace) -> AtlasSearchSelection? {
        guard let latitude = place.latitude, let longitude = place.longitude,
              CLLocationCoordinate2DIsValid(.init(latitude: latitude, longitude: longitude)) else { return nil }
        let featuredID = place.kind == .custom && place.rawID.hasPrefix("destination:")
            ? String(place.rawID.dropFirst("destination:".count)) : nil
        let featured = featuredID.flatMap { id in FeaturedDestinationCatalog.destinations.first { $0.id == id } }
        return AtlasSearchSelection(name: place.name, latitude: latitude, longitude: longitude,
            cameraDistance: featured == nil ? distance(for: place.kind) : 180_000,
            featuredDestinationID: featured?.id, place: place)
    }

    private static func distance(for kind: PlaceKind) -> Double {
        switch kind {
        case .continent: 15_000_000
        case .country: 5_000_000
        case .region: 1_400_000
        case .city: 260_000
        case .airport: 140_000
        case .custom: 160_000
        }
    }
}

struct AtlasNavigationSearchView: View {
    let onSelect: (AtlasSearchSelection) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [AtlasNavigationSearchResult] = []
    @State private var voice = AtlasVoiceSearchController()

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    RecentDestinationsSection(onSelect: { place in
                        guard let selection = AtlasNavigationSearchEngine.selection(for: place) else { return }
                        voice.stop()
                        RecentDestinationStore.shared.remember(place)
                        onSelect(selection)
                    }, accepts: { place in
                        guard let latitude = place.latitude, let longitude = place.longitude else { return false }
                        return CLLocationCoordinate2DIsValid(.init(latitude: latitude, longitude: longitude))
                    })
                    ContentUnavailableView(
                        "Search the Atlas", systemImage: "magnifyingglass",
                        description: Text("Find a continent, country, region, city, airport, park, or heritage place."))
                } else if results.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    ForEach(results) { result in
                        Button {
                            voice.stop()
                            RecentDestinationStore.shared.remember(result.recentPlace)
                            onSelect(result.selection)
                        } label: {
                            HStack(spacing: 12) {
                                if result.symbol.hasPrefix("landmark-") {
                                    Image(result.symbol).renderingMode(.template)
                                        .resizable().scaledToFit().frame(width: 27, height: 27)
                                } else {
                                    Image(systemName: result.symbol).frame(width: 27)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(result.name).foregroundStyle(.primary)
                                    if !result.subtitle.isEmpty {
                                        Text(result.subtitle).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }.accessibilityIdentifier("atlas.search.result.\(result.id)")
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search the Atlas")
            .navigationTitle("Atlas Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { voice.stop(); dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await voice.toggle() }
                    } label: {
                        Image(systemName: voice.isListening ? "waveform.circle.fill" : "mic.circle")
                    }
                    .accessibilityLabel(voice.isListening ? "Stop voice search" : "Start voice search")
                    .accessibilityIdentifier("atlas.search.voice")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if voice.isListening {
                    Label("Listening for a place", systemImage: "waveform")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 8)
                }
            }
            .onChange(of: voice.transcript) { _, value in
                if !value.isEmpty { query = value }
            }
            .task(id: query) {
                let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !needle.isEmpty else { results = []; return }
                try? await Task.sleep(for: .milliseconds(140))
                guard !Task.isCancelled else { return }
                results = AtlasNavigationSearchEngine.results(for: needle)
            }
            .onDisappear { voice.stop() }
        }
    }
}

@Observable
@MainActor
final class AtlasVoiceSearchController {
    var transcript = ""
    var isListening = false

    // Constructing AVAudioEngine can activate simulator/device audio services. Keep it absent until
    // the user explicitly grants permission and starts dictation so opening or dismissing search
    // never touches the microphone path.
    private var audioEngine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private(set) var hasInstalledInputTap = false
    private var audioSessionIsActive = false

    func toggle() async {
        if isListening { stop(); return }
        guard await permissionGranted() else { return }
        start()
    }

    func stop() {
        if let audioEngine {
            if audioEngine.isRunning { audioEngine.stop() }
            if hasInstalledInputTap {
                audioEngine.inputNode.removeTap(onBus: 0)
            }
        }
        hasInstalledInputTap = false
        audioEngine = nil
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        isListening = false
        if audioSessionIsActive {
            try? AVAudioSession.sharedInstance().setActive(
                false, options: .notifyOthersOnDeactivation)
            audioSessionIsActive = false
        }
    }

    private func permissionGranted() async -> Bool {
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard speech == .authorized else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    private func start() {
        stop()
        guard let recognizer = SFSpeechRecognizer(locale: .current), recognizer.isAvailable else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        self.request = request
        let audioEngine = AVAudioEngine()
        self.audioEngine = audioEngine
        let node = audioEngine.inputNode
        let format = node.outputFormat(forBus: 0)
        node.installTap(onBus: 0, bufferSize: 1_024, format: format) { buffer, _ in
            request.append(buffer)
        }
        hasInstalledInputTap = true
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                if let result { self?.transcript = result.bestTranscription.formattedString }
                if error != nil || result?.isFinal == true { self?.stop() }
            }
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true)
            audioSessionIsActive = true
            try audioEngine.start()
            isListening = true
        } catch {
            stop()
        }
    }
}
