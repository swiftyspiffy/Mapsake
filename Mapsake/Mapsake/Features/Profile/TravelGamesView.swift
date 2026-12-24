//
//  TravelGamesView.swift
//  Mapsake
//
//  Quiet, opt-in games built from the user's on-device travel records and photo metadata.
//  Game sessions never mutate a PlaceMark, photo, or trip.
//

import CoreLocation
import MapKit
import OSLog
import Photos
import SwiftUI
import UIKit

/// A native-feeling game action whose label always contrasts with the app's neutral control fill.
/// Keep game actions on this style instead of relying on `borderedProminent`'s default white label:
/// the control fill is itself white in dark appearance.
struct TravelGamePrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(Theme.controlForeground)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(Theme.controlTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.76 : 1) : 0.42)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

@MainActor
@Observable
final class TravelGamesModel {
    private(set) var catalog = TravelGameCatalog(whereRounds: [], timelinePuzzles: [])
    private(set) var loading = false
    private var task: Task<Void, Never>?
    private static var previousSessionIDs: [TravelGameKind: Set<String>] = [:]

    var hasPlaces: Bool {
        !catalog.wikipediaCandidates.isEmpty || !catalog.outlineRounds.isEmpty
    }

    func load(marks: MarkController) {
        task?.cancel()
        loading = true
        let trips = Trip.assemble(marks: marks.marks, savedTrips: SavedTripStore.shared.trips)
        let snapshots = trips.compactMap { trip -> TravelGameTripSnapshot? in
            guard trip.start != .distantPast else { return nil }
            return TravelGameTripSnapshot(
                id: trip.id, title: trip.title, start: trip.start, end: max(trip.start, trip.end),
                destinationNames: Set(trip.stops.map(\.name).filter { !$0.isEmpty }),
                countryNames: Set(trip.stops.compactMap {
                    $0.countryISO2.map { PlaceNameLocalization.countryName(iso2: $0) }
                }), isSaved: trip.saved != nil
            )
        }
        let places = marks.marks.compactMap { mark -> TravelGamePlaceSnapshot? in
            guard mark.status == .visited || mark.status == .lived else { return nil }
            let iso = CanonicalPlaceResolver.effectiveCountryISO2(mark)
            return TravelGamePlaceSnapshot(
                id: CanonicalPlaceResolver.placeIdentity(mark, includeDates: false),
                name: mark.name, kind: mark.kind, countryISO2: iso,
                countryName: iso.map { PlaceNameLocalization.countryName(iso2: $0) },
                latitude: mark.latitude, longitude: mark.longitude
            )
        }
        let home = marks.profile.flatMap { profile -> CLLocationCoordinate2D? in
            guard let latitude = profile.homeLatitude, let longitude = profile.homeLongitude else { return nil }
            return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
        let userData = PhotoLibraryUserStore.shared.backupSnapshot
        let seed = UInt64.random(in: UInt64.min...UInt64.max)
        task = Task {
            let built = await Task.detached(priority: .userInitiated) {
                let access = PhotoAccessSnapshotStore.policySnapshot()
                let records = PhotoSearchIndexStore.records(userData: userData).filter { access.allows($0.id) }
                return TravelGameEngine.build(
                    records: records, trips: snapshots, home: home, seed: seed, places: places
                )
            }.value
            guard !Task.isCancelled else { return }
            catalog = built
            loading = false
            Log.ui.info("Travel Games ready: \(built.whereRounds.count, privacy: .public) choices, \(built.pinRounds.count, privacy: .public) pins, \(built.timelinePuzzles.count, privacy: .public) timelines, \(built.wikipediaCandidates.count, privacy: .public) trivia places, \(built.outlineRounds.count, privacy: .public) outlines")
        }
    }

    func sessionRequest(
        for kind: TravelGameKind, count: Int, difficulty: TravelGameDifficulty,
        after IDs: Set<String>? = nil
    ) -> TravelGameSessionRequest {
        TravelGameSessionRequest(
            count: count, seed: UInt64.random(in: UInt64.min...UInt64.max),
            excludingIDs: IDs ?? Self.previousSessionIDs[kind, default: []],
            difficulty: difficulty
        )
    }

    func rememberSession(_ kind: TravelGameKind, IDs: Set<String>) {
        Self.previousSessionIDs[kind] = IDs
        Log.ui.info("Travel game session started: \(kind.rawValue, privacy: .public), \(IDs.count, privacy: .public) randomized rounds")
    }
}

struct TravelGamesView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @State private var model = TravelGamesModel()
    @State private var showAddPlaces = false
    @State private var showWikipediaPrompt = false
    @State private var openWikipediaGame = false
    @State private var showGamesFeedback = false
    @AppStorage("travelGames.wikipediaTriviaEnabled") private var wikipediaTriviaEnabled = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                intro
                if model.loading {
                    HStack { Spacer(); ProgressView("Preparing your journeys"); Spacer() }.padding(.vertical, 40)
                } else {
                    gameLink(.whereWasThis, title: String(localized: "Where Was This?"),
                             detail: String(localized: "Guess a destination from a travel photo."), symbol: "questionmark.circle.fill",
                             available: model.catalog.whereRounds.count,
                             unavailable: String(localized: "Add photos from at least two destinations to play.")) { request in
                        WhereWasThisGameView(pool: model.catalog.whereRounds, request: request, model: model)
                    }
                    gameLink(.pinThePhoto, title: String(localized: "Pin the Photo"),
                             detail: String(localized: "Drop a pin where you think the photo was taken."), symbol: "mappin.and.ellipse",
                             available: model.catalog.pinRounds.count,
                             unavailable: String(localized: "Add a location-enabled photo to play.")) { request in
                        PinThePhotoGameView(pool: model.catalog.pinRounds, request: request, model: model)
                    }
                    gameLink(.tripTimeline, title: String(localized: "Put the Trip in Order"),
                             detail: String(localized: "Arrange full-size trip photos from earliest to latest."),
                             symbol: "arrow.up.arrow.down.square", available: model.catalog.timelinePuzzles.count,
                             unavailable: String(localized: "A trip needs at least three accessible dated photos.")) { request in
                        TripTimelineGameView(pool: model.catalog.timelinePuzzles, request: request, model: model)
                    }
                    wikipediaCard
                    gameLink(.countryOutline, title: String(localized: "Country and City Guessing"),
                             detail: String(localized: "Recognize a country, then find the cities you visited."), symbol: "map.fill",
                             available: model.catalog.outlineRounds.count,
                             unavailable: String(localized: "Mark at least two countries as visited or lived to play.")) { request in
                        CountryOutlineGameView(pool: model.catalog.outlineRounds, request: request, model: model)
                    }
                    if !model.hasPlaces {
                        Button { showAddPlaces = true } label: {
                            Label("Add places to unlock location games", systemImage: "plus.circle.fill")
                        }.buttonStyle(TravelGamePrimaryButtonStyle())
                    }
                }
            }
            .frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity).padding()
        }
        .frameContext("travelGames").background(Theme.background)
        .navigationTitle("Travel Games").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showGamesFeedback = true } label: {
                    Label("Suggest", systemImage: "lightbulb.max.fill")
                }
                .accessibilityLabel("Suggest a game or improvement")
            }
        }
        .task { model.load(marks: marks) }
        .sheet(isPresented: $showAddPlaces) {
            ManualAddSheet().environment(appState).environment(marks)
        }
        .sheet(isPresented: $showGamesFeedback) {
            NavigationStack {
                FeedbackView(preselectedCategory: .gamesSuggestion)
                    .environment(marks)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { showGamesFeedback = false }
                        }
                    }
            }
        }
        .navigationDestination(isPresented: $openWikipediaGame) {
            GameSessionSetupView(
                kind: .wikipediaTrivia, title: String(localized: "Wikipedia Trivia"),
                available: model.catalog.wikipediaCandidates.count, model: model
            ) { request in
                WikipediaTriviaGameView(
                    pool: model.catalog.wikipediaCandidates, request: request, model: model
                )
            }
        }
        .alert("Allow Wikipedia trivia?", isPresented: $showWikipediaPrompt) {
            Button("Allow and play") {
                wikipediaTriviaEnabled = true
                openWikipediaGame = true
            }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("Trivia sends only the title of a place you have marked to Wikipedia after you start a game. You can turn this off again in Settings under Features.")
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("Play your journeys", systemImage: "puzzlepiece.extension.fill")
                .font(.title2.bold()).foregroundStyle(appState.accent(for: .visited))
            Text("Games read your travel history without changing it. Photos stay on this device. Network trivia is always opt-in.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func gameLink<Destination: View>(
        _ kind: TravelGameKind, title: String, detail: String,
        symbol: String, available: Int, unavailable: String,
        @ViewBuilder destination: @escaping (TravelGameSessionRequest) -> Destination
    ) -> some View {
        Group {
            if available > 0 {
                NavigationLink {
                    GameSessionSetupView(kind: kind, title: title, available: available,
                                         model: model, destination: destination)
                } label: { gameCardLabel(title, detail, symbol, kind: kind, reason: nil) }
                    .buttonStyle(.plain)
            } else {
                gameCardLabel(title, detail, symbol, kind: kind, reason: unavailable).opacity(0.68)
            }
        }.accessibilityIdentifier(kind == .whereWasThis ? "travelGames.where"
                                  : (kind == .tripTimeline ? "travelGames.timeline"
                                     : "travelGames.\(kind.rawValue)"))
    }

    private var wikipediaCard: some View {
        Button {
            if wikipediaTriviaEnabled { openWikipediaGame = true } else { showWikipediaPrompt = true }
        } label: {
            gameCardLabel(String(localized: "Wikipedia Trivia"), String(localized: "Guess your places from historical, economic, and geographic clues."),
                          "books.vertical.fill", kind: .wikipediaTrivia,
                          reason: model.catalog.wikipediaCandidates.count >= 2
                            ? nil : String(localized: "Mark at least two countries, regions, or cities to play."))
        }
        .buttonStyle(.plain).disabled(model.catalog.wikipediaCandidates.count < 2)
        .opacity(model.catalog.wikipediaCandidates.count < 2 ? 0.68 : 1)
        .accessibilityIdentifier("travelGames.wikipediaTrivia")
    }

    private func gameCardLabel(
        _ title: String, _ detail: String, _ symbol: String, kind: TravelGameKind,
        reason: String?
    ) -> some View {
        let record = TravelGameScoreStore.score(for: kind)
        return HStack(spacing: 14) {
            Image(systemName: symbol).font(.title2).foregroundStyle(appState.accent(for: .visited))
                .frame(width: 50, height: 50)
                .background(appState.accent(for: .visited).opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 15))
            VStack(alignment: .leading, spacing: 4) {
                Text(LocalizedStringKey(title)).font(.headline).foregroundStyle(.primary)
                Text(LocalizedStringKey(detail)).font(.caption).foregroundStyle(.secondary)
                if record.bestTotal > 0 {
                    Text("Best \(record.adjustedScore) • \(record.difficulty.title) \(record.difficulty.multiplierLabel)")
                        .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                if let reason { Text(LocalizedStringKey(reason)).font(.caption2).foregroundStyle(.orange) }
            }
            Spacer(minLength: 4)
            Image(systemName: reason == nil ? "chevron.right" : "lock.fill")
                .font(.caption.bold()).foregroundStyle(.tertiary)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct GameSessionSetupView<Destination: View>: View {
    let kind: TravelGameKind
    let title: String
    let available: Int
    let model: TravelGamesModel
    let destination: (TravelGameSessionRequest) -> Destination
    @State private var length: Int
    @State private var difficulty: TravelGameDifficulty
    @State private var session: TravelGameSessionRequest?

    init(kind: TravelGameKind, title: String, available: Int, model: TravelGamesModel,
         @ViewBuilder destination: @escaping (TravelGameSessionRequest) -> Destination) {
        self.kind = kind; self.title = title; self.available = available
        self.model = model; self.destination = destination
        _length = State(initialValue: TravelGameSessionStore.length(for: kind, available: available))
        _difficulty = State(initialValue: TravelGameDifficultyStore.difficulty(for: kind))
    }

    var body: some View {
        List {
            Section {
                Picker("Difficulty", selection: $difficulty) {
                    ForEach(TravelGameDifficulty.allCases) { value in
                        Text("\(value.title)  \(value.multiplierLabel)").tag(value)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Difficulty")
            } footer: {
                Text("Easy halves the adjusted score, Medium keeps the raw result, and Hard adds a 1.5× challenge bonus. Each game remembers its own difficulty.")
            }
            Section("Session length") {
                sessionButton("Quick", detail: "5 rounds", value: min(5, available))
                sessionButton("Full", detail: "10 rounds", value: min(10, available))
                Stepper(value: $length, in: 1...min(20, available)) {
                    VStack(alignment: .leading) {
                        Text("Custom").font(.headline)
                        Text("\(length) rounds").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                Button {
                    TravelGameSessionStore.setLength(length, for: kind)
                    TravelGameDifficultyStore.setDifficulty(difficulty, for: kind)
                    session = model.sessionRequest(for: kind, count: length, difficulty: difficulty)
                } label: {
                    Label("Start game", systemImage: "play.fill").font(.headline)
                }
                .accessibilityIdentifier("travelGames.start")
            } footer: {
                Text("This choice is remembered for this game and capped to the rounds currently available.")
            }
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $session) { destination($0) }
    }

    private func sessionButton(_ title: LocalizedStringKey, detail: LocalizedStringKey, value: Int) -> some View {
        Button { length = max(1, value) } label: {
            HStack {
                VStack(alignment: .leading) { Text(title).font(.headline); Text(detail).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if length == value { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
            }
        }.buttonStyle(.plain)
    }
}

private struct GameProgressHeader: View {
    let current: Int
    let total: Int
    let score: String
    var body: some View {
        VStack(spacing: 7) {
            HStack {
                Text("Round \(min(current + 1, total)) of \(total)").foregroundStyle(.secondary)
                Spacer(); Text(score).monospacedDigit()
            }.font(.subheadline)
            ProgressView(value: Double(current), total: Double(max(1, total)))
        }
    }
}

private struct GameResultView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("settings.accessibility.confetti") private var confettiEnabled = true
    let title: LocalizedStringKey
    let score: String
    let rawPoints: Int
    let rawTotal: Int
    let difficulty: TravelGameDifficulty
    let best: TravelGameScoreStore.Score
    let comparison: TravelGameScoreStore.Comparison
    let replay: () -> Void

    var body: some View {
        ZStack {
            ContentUnavailableView {
                Label(title, systemImage: comparison == .none ? "checkmark.circle.fill" : "trophy.fill")
            } description: {
                VStack(spacing: 7) {
                    Text(score).font(.title3.bold())
                    Text("Adjusted score: \(difficulty.adjustedScore(points: rawPoints, total: rawTotal)) • \(difficulty.title) \(difficulty.multiplierLabel)")
                        .font(.headline)
                    Text("Best: \(best.adjustedScore) • \(best.difficulty.title) across \(best.playCount) games.")
                    if comparison == .newBest { Text("New best score!").font(.headline).foregroundStyle(appState.accent) }
                    if comparison == .matchedBest { Text("You matched your best!").font(.headline).foregroundStyle(appState.accent) }
                }
            } actions: {
                Button("Play again", action: replay).buttonStyle(TravelGamePrimaryButtonStyle())
            }
            if comparison != .none, confettiEnabled, !reduceMotion {
                ConfettiView().allowsHitTesting(false)
            }
        }
        .mapsakeSensoryFeedback(.success, trigger: comparison)
    }
}

struct WhereWasThisGameView: View {
    @Environment(AppState.self) private var appState
    let pool: [WhereWasThisRound]
    let model: TravelGamesModel
    @State private var request: TravelGameSessionRequest
    @State private var index = 0
    @State private var selectedID: String?
    @State private var points = 0
    @State private var possible = 0
    @State private var result: TravelGameScoreStore.RecordResult?
    @State private var photoState: TravelGamePhotoLoadState = .loading
    @State private var correctCelebration = 0

    init(pool: [WhereWasThisRound], request: TravelGameSessionRequest, model: TravelGamesModel) {
        self.pool = pool; self.model = model
        _request = State(initialValue: request)
    }

    private var rounds: [WhereWasThisRound] {
        TravelGameSessionSampler.sample(
            pool, count: request.count, seed: request.seed,
            excludingIDs: request.excludingIDs, id: \.id
        )
    }

    var body: some View {
        ScrollView {
            Group {
                if index >= rounds.count {
                    GameResultView(title: "Game complete", score: String(localized: "\(points) of \(possible) correct"),
                                   rawPoints: points, rawTotal: possible, difficulty: request.difficulty,
                                   best: result?.score ?? .init(bestPoints: 0, bestTotal: 0, playCount: 0),
                                   comparison: result?.comparison ?? .none, replay: reset)
                } else { roundView(rounds[index]) }
            }.frame(maxWidth: 720).frame(maxWidth: .infinity).padding()
        }.background(Theme.background).navigationTitle("Where Was This?").navigationBarTitleDisplayMode(.inline)
            .onAppear(perform: rememberSession)
            .onChange(of: request.id) { _, _ in rememberSession() }
    }

    private func roundView(_ round: WhereWasThisRound) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            GameProgressHeader(current: index, total: rounds.count, score: String(localized: "\(points) correct"))
            TravelGamePhoto(assetID: round.assetID) { photoState = $0 }
                .aspectRatio(4 / 3, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 18))
            if photoState == .unavailable {
                Label("This photo is no longer accessible.", systemImage: "photo.badge.exclamationmark")
                    .foregroundStyle(.secondary)
                Button("Skip photo", action: advance).buttonStyle(.bordered)
            } else {
                Text(selectedID == nil
                     ? String(localized: "Where was this photo taken?")
                     : String(localized: "Answer")).font(.title3.bold())
                ForEach(round.choices(difficulty: request.difficulty, seed: request.seed)) { option in
                    Button { answer(option, round) } label: {
                        HStack {
                            VStack(alignment: .leading) { Text(option.title).font(.headline); if let s = option.subtitle { Text(s).font(.caption).foregroundStyle(.secondary) } }
                            Spacer()
                            if selectedID != nil, option.id == round.answer.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                            else if selectedID == option.id { Image(systemName: "xmark.circle.fill").foregroundStyle(.red) }
                        }.padding(12).background(answerColor(option, round), in: RoundedRectangle(cornerRadius: 14))
                    }.buttonStyle(.plain).disabled(selectedID != nil || photoState != .loaded)
                }
                if selectedID != nil {
                    metadata(round)
                    Button(index + 1 == rounds.count ? "See score" : "Next photo", action: advance)
                        .buttonStyle(TravelGamePrimaryButtonStyle()).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .correctAnswerCelebration(trigger: correctCelebration)
    }

    private func answer(_ option: TravelGameDestination, _ round: WhereWasThisRound) {
        selectedID = option.id
        possible += 1
        if option.id == round.answer.id { points += 1; correctCelebration += 1 }
    }
    private func answerColor(_ option: TravelGameDestination, _ round: WhereWasThisRound) -> Color {
        guard selectedID != nil else { return .secondary.opacity(0.11) }
        if option.id == round.answer.id { return .green.opacity(0.18) }
        if option.id == selectedID { return .red.opacity(0.16) }
        return .secondary.opacity(0.07)
    }
    private func metadata(_ round: WhereWasThisRound) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(round.answer.subtitle.map { "\(round.answer.title), \($0)" } ?? round.answer.title, systemImage: "mappin.and.ellipse")
            if let date = round.date { Label(date.formatted(.dateTime.month(.wide).day().year()), systemImage: "calendar") }
            if let trip = round.tripTitle { Label(trip, systemImage: "suitcase.rolling.fill") }
            if let camera = round.camera, camera != PhotoMetadataStore.unknownDevice { Label(camera, systemImage: "camera.fill") }
        }.font(.subheadline).padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
    private func advance() {
        if index + 1 == rounds.count {
            if possible > 0 {
                result = TravelGameScoreStore.recordResult(
                    kind: .whereWasThis, points: points, total: possible,
                    difficulty: request.difficulty
                )
            }
        }
        index += 1; selectedID = nil; photoState = .loading
    }
    private func reset() {
        request = model.sessionRequest(for: .whereWasThis, count: request.count,
                                       difficulty: request.difficulty,
                                       after: Set(rounds.map(\.id)))
        index = 0; selectedID = nil; points = 0; possible = 0; result = nil; photoState = .loading
    }
    private func rememberSession() { model.rememberSession(.whereWasThis, IDs: Set(rounds.map(\.id))) }
}

struct PinThePhotoGameView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    let pool: [PinThePhotoRound]
    let model: TravelGamesModel
    @State private var request: TravelGameSessionRequest
    @State private var index = 0
    @State private var guess: CLLocationCoordinate2D?
    @State private var points = 0
    @State private var possible = 0
    @State private var distance: Double?
    @State private var result: TravelGameScoreStore.RecordResult?
    @State private var photoState: TravelGamePhotoLoadState = .loading
    @State private var correctCelebration = 0

    init(pool: [PinThePhotoRound], request: TravelGameSessionRequest, model: TravelGamesModel) {
        self.pool = pool; self.model = model
        _request = State(initialValue: request)
    }

    private var rounds: [PinThePhotoRound] {
        TravelGameSessionSampler.sample(
            pool, count: request.count, seed: request.seed,
            excludingIDs: request.excludingIDs, id: \.id
        )
    }

    var body: some View {
        ScrollView {
            Group {
                if index >= rounds.count {
                    GameResultView(title: "Route complete", score: String(localized: "\(points.formatted()) points"),
                                   rawPoints: points, rawTotal: possible, difficulty: request.difficulty,
                                   best: result?.score ?? .init(bestPoints: 0, bestTotal: 0, playCount: 0),
                                   comparison: result?.comparison ?? .none, replay: reset)
                } else { roundView(rounds[index]) }
            }.frame(maxWidth: 840).frame(maxWidth: .infinity).padding()
        }.background(Theme.background).navigationTitle("Pin the Photo").navigationBarTitleDisplayMode(.inline)
            .onAppear(perform: rememberSession)
            .onChange(of: request.id) { _, _ in rememberSession() }
    }

    private func roundView(_ round: PinThePhotoRound) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            GameProgressHeader(current: index, total: rounds.count, score: String(localized: "\(points.formatted()) points"))
            if verticalSizeClass == .compact {
                HStack(alignment: .top, spacing: 14) {
                    roundPhoto(round).frame(maxWidth: 360)
                    roundControls(round)
                }
            } else {
                roundPhoto(round)
                roundControls(round)
            }
        }
        .correctAnswerCelebration(trigger: correctCelebration)
    }

    private func roundPhoto(_ round: PinThePhotoRound) -> some View {
        TravelGamePhoto(assetID: round.assetID) { photoState = $0 }
            .aspectRatio(16 / 10, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    @ViewBuilder private func roundControls(_ round: PinThePhotoRound) -> some View {
        if photoState == .unavailable {
            VStack(alignment: .leading, spacing: 12) {
                Label("This photo is no longer accessible.", systemImage: "photo.badge.exclamationmark")
                Button("Skip photo", action: advance).buttonStyle(.bordered)
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text(guess == nil
                     ? String(localized: "Tap the map to drop your pin.")
                     : String(localized: "Your guess")).font(.title3.bold())
                WorldGuessMap(
                    guess: $guess,
                    answer: distance == nil ? nil : CLLocationCoordinate2D(latitude: round.latitude, longitude: round.longitude),
                    difficulty: request.difficulty
                )
                .frame(minHeight: 260).clipShape(RoundedRectangle(cornerRadius: 18))
                .allowsHitTesting(photoState == .loaded)
                if let distance {
                    let earned = PinThePhotoScoring.points(
                        distanceKilometers: distance, difficulty: request.difficulty
                    )
                    VStack(alignment: .leading, spacing: 4) {
                        Text(round.destination).font(.headline)
                        Text("\(Int(distance.rounded()).formatted()) km away • \(earned.formatted()) points")
                            .foregroundStyle(.secondary)
                    }
                    Button(index + 1 == rounds.count ? "See score" : "Next photo", action: advance)
                        .buttonStyle(TravelGamePrimaryButtonStyle())
                        .frame(maxWidth: .infinity, alignment: .trailing)
                } else {
                    Button("Lock in pin") { submit(round) }.buttonStyle(TravelGamePrimaryButtonStyle())
                        .disabled(guess == nil || photoState != .loaded)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }
    private func submit(_ round: PinThePhotoRound) {
        guard let guess else { return }
        let value = PinThePhotoScoring.distanceKilometers(
            latitude: guess.latitude, longitude: guess.longitude,
            answerLatitude: round.latitude, answerLongitude: round.longitude
        )
        let earned = PinThePhotoScoring.points(
            distanceKilometers: value, difficulty: request.difficulty
        )
        distance = value
        points += earned
        possible += 1_000
        if earned >= 750 { correctCelebration += 1 }
    }
    private func advance() {
        if index + 1 == rounds.count {
            if possible > 0 {
                result = TravelGameScoreStore.recordResult(
                    kind: .pinThePhoto, points: points, total: possible,
                    difficulty: request.difficulty
                )
            }
        }
        index += 1; guess = nil; distance = nil; photoState = .loading
    }
    private func reset() {
        request = model.sessionRequest(for: .pinThePhoto, count: request.count,
                                       difficulty: request.difficulty,
                                       after: Set(rounds.map(\.id)))
        index = 0; guess = nil; points = 0; possible = 0; distance = nil; result = nil; photoState = .loading
    }
    private func rememberSession() { model.rememberSession(.pinThePhoto, IDs: Set(rounds.map(\.id))) }
}

private struct WorldGuessMap: View {
    @Binding var guess: CLLocationCoordinate2D?
    let answer: CLLocationCoordinate2D?
    let difficulty: TravelGameDifficulty
    @State private var position: MapCameraPosition = .region(MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 12, longitude: 0),
        span: MKCoordinateSpan(latitudeDelta: 150, longitudeDelta: 340)
    ))
    @State private var visibleRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 12, longitude: 0),
        span: MKCoordinateSpan(latitudeDelta: 150, longitudeDelta: 340)
    )
    @State private var showExpanded = false

    var body: some View {
        VStack(spacing: 8) {
            interactiveMap
            HStack(spacing: 10) {
                Button { zoom(by: 1.6) } label: { Label("Zoom out", systemImage: "minus.magnifyingglass") }
                    .labelStyle(.iconOnly)
                Button {
                    guard answer == nil else { return }
                    guess = visibleRegion.center
                } label: {
                    Label(guess == nil ? "Place pin at map center" : "Move pin to map center",
                          systemImage: "mappin.and.ellipse")
                }
                .frame(maxWidth: .infinity)
                .disabled(answer != nil)
                Button { zoom(by: 0.625) } label: { Label("Zoom in", systemImage: "plus.magnifyingglass") }
                    .labelStyle(.iconOnly)
                Button { showExpanded = true } label: { Label("Expand map", systemImage: "arrow.up.left.and.arrow.down.right") }
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.bordered)
        }
        .fullScreenCover(isPresented: $showExpanded) {
            NavigationStack {
                interactiveMap.ignoresSafeArea(edges: .bottom)
                    .navigationTitle("Place your pin")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showExpanded = false }
                        }
                    }
            }
        }
    }

    private var interactiveMap: some View {
        MapReader { proxy in
            Map(position: $position, interactionModes: [.pan, .zoom]) {
                if let answer {
                    MapCircle(center: answer, radius: PinThePhotoScoring.radiusKilometers(
                        forPoints: 250, difficulty: difficulty
                    ) * 1_000)
                    .foregroundStyle(.orange.opacity(0.06)).stroke(.orange.opacity(0.55), lineWidth: 1)
                    MapCircle(center: answer, radius: PinThePhotoScoring.radiusKilometers(
                        forPoints: 500, difficulty: difficulty
                    ) * 1_000)
                    .foregroundStyle(.yellow.opacity(0.06)).stroke(.yellow.opacity(0.65), lineWidth: 1.5)
                    MapCircle(center: answer, radius: PinThePhotoScoring.radiusKilometers(
                        forPoints: 750, difficulty: difficulty
                    ) * 1_000)
                    .foregroundStyle(.green.opacity(0.08)).stroke(.green.opacity(0.75), lineWidth: 2)
                    Marker("Actual location", systemImage: "mappin.circle.fill", coordinate: answer)
                        .tint(.green)
                    if let guess {
                        MapPolyline(coordinates: [guess, answer])
                            .stroke(.orange, style: StrokeStyle(lineWidth: 3, dash: [8, 5]))
                    }
                }
                if let guess {
                    Marker("Your guess", systemImage: "mappin", coordinate: guess).tint(.blue)
                }
            }
            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
            .onTapGesture { point in
                guard answer == nil, let coordinate = proxy.convert(point, from: .local) else { return }
                guess = coordinate
            }
            .onMapCameraChange(frequency: .continuous) { context in
                visibleRegion = context.region
            }
            .overlay {
                if answer == nil {
                    Image(systemName: "plus")
                        .font(.title2.bold()).foregroundStyle(.white)
                        .shadow(color: .black, radius: 2)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityLabel(answer == nil ? "World map for placing your guess" : "Guess result map")
            .accessibilityHint(answer == nil
                ? "Pan and zoom, then use Place pin at map center. Double tap also places a pin."
                : "Shows your guess, the answer, distance line, and scoring radiuses.")
            .accessibilityAction(named: "Move north") { nudge(latitude: 0.2, longitude: 0) }
            .accessibilityAction(named: "Move south") { nudge(latitude: -0.2, longitude: 0) }
            .accessibilityAction(named: "Move east") { nudge(latitude: 0, longitude: 0.2) }
            .accessibilityAction(named: "Move west") { nudge(latitude: 0, longitude: -0.2) }
        }
    }

    private func zoom(by factor: Double) {
        visibleRegion.span.latitudeDelta = min(170, max(0.02, visibleRegion.span.latitudeDelta * factor))
        visibleRegion.span.longitudeDelta = min(360, max(0.02, visibleRegion.span.longitudeDelta * factor))
        position = .region(visibleRegion)
    }

    private func nudge(latitude: Double, longitude: Double) {
        guard answer == nil else { return }
        visibleRegion.center.latitude = min(85, max(-85,
            visibleRegion.center.latitude + visibleRegion.span.latitudeDelta * latitude))
        var lon = visibleRegion.center.longitude + visibleRegion.span.longitudeDelta * longitude
        if lon > 180 { lon -= 360 }
        if lon < -180 { lon += 360 }
        visibleRegion.center.longitude = lon
        position = .region(visibleRegion)
    }
}

struct TripTimelineGameView: View {
    @Environment(AppState.self) private var appState
    let pool: [TripTimelinePuzzle]
    let model: TravelGamesModel
    @State private var request: TravelGameSessionRequest
    @State private var index = 0
    @State private var order: [TripTimelineCard]
    @State private var submitted = false
    @State private var points = 0
    @State private var possible = 0
    @State private var result: TravelGameScoreStore.RecordResult?
    @State private var editMode: EditMode = .active
    @State private var photoStates: [String: TravelGamePhotoLoadState] = [:]
    @State private var correctCelebration = 0

    init(pool: [TripTimelinePuzzle], request: TravelGameSessionRequest, model: TravelGamesModel) {
        self.pool = pool; self.model = model
        _request = State(initialValue: request)
        let initial = TravelGameSessionSampler.sample(
            pool, count: request.count, seed: request.seed,
            excludingIDs: request.excludingIDs, id: \.id
        )
        _order = State(initialValue: initial.first?.cards(
            for: request.difficulty, seed: request.seed
        ).shuffled ?? [])
    }

    private var puzzles: [TripTimelinePuzzle] {
        TravelGameSessionSampler.sample(
            pool, count: request.count, seed: request.seed,
            excludingIDs: request.excludingIDs, id: \.id
        )
    }

    private var currentAnswer: [TripTimelineCard] {
        guard puzzles.indices.contains(index) else { return [] }
        return puzzles[index].cards(for: request.difficulty, seed: request.seed ^ UInt64(index)).answer
    }

    private var photosReady: Bool {
        !order.isEmpty && order.allSatisfy { photoStates[$0.id] == .loaded }
    }

    private var hasUnavailablePhoto: Bool {
        order.contains { photoStates[$0.id] == .unavailable }
    }

    var body: some View {
        Group {
            if index >= puzzles.count {
                GameResultView(title: "Timeline complete", score: String(localized: "\(points) of \(possible) positions correct"),
                               rawPoints: points, rawTotal: possible, difficulty: request.difficulty,
                               best: result?.score ?? .init(bestPoints: 0, bestTotal: 0, playCount: 0),
                               comparison: result?.comparison ?? .none, replay: reset).padding()
            } else {
                List {
                    Section {
                        GameProgressHeader(current: index, total: puzzles.count, score: String(localized: "\(points) correct"))
                        Text(puzzles[index].title).font(.headline)
                        Text(submitted
                             ? puzzles[index].dateRange
                             : String(localized: "Drag the photos into chronological order."))
                            .font(.subheadline).foregroundStyle(.secondary)
                        if submitted {
                            TripResultRatioBar(
                                correct: currentAnswer.indices.filter {
                                    currentAnswer[$0].id == order[$0].id
                                }.count,
                                total: order.count
                            )
                        }
                    }
                    Section("Earliest to latest") {
                        ForEach(Array(order.enumerated()), id: \.element.id) { position, card in
                            VStack(alignment: .leading, spacing: 8) {
                                TravelGamePhoto(assetID: card.assetID) { photoStates[card.id] = $0 }
                                    .aspectRatio(16 / 10, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                                if submitted {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(card.destination).font(.headline)
                                            Text(card.date.formatted(.dateTime.month(.abbreviated).day().year()))
                                                .font(.caption).foregroundStyle(.secondary)
                                            Text(currentAnswer[position].id == card.id
                                                 ? "Correct position"
                                                 : String(localized: "Correct position: \((currentAnswer.firstIndex(where: { $0.id == card.id }) ?? 0) + 1)"))
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(currentAnswer[position].id == card.id ? .green : .red)
                                        }
                                        Spacer()
                                        Image(systemName: currentAnswer[position].id == card.id
                                              ? "checkmark.circle.fill" : "arrow.left.circle")
                                            .foregroundStyle(currentAnswer[position].id == card.id ? .green : .red)
                                    }
                                }
                            }
                            .padding(10)
                            .background(submitted
                                ? (currentAnswer[position].id == card.id
                                   ? Color.green.opacity(0.12) : Color.red.opacity(0.10))
                                : Color.clear,
                                in: RoundedRectangle(cornerRadius: 14))
                        }.onMove { source, destination in if !submitted { order.move(fromOffsets: source, toOffset: destination) } }
                    }
                }
                .environment(\.editMode, $editMode)
                .safeAreaInset(edge: .bottom) {
                    Button(hasUnavailablePhoto && !submitted
                           ? "Skip unavailable trip"
                           : (submitted ? (index + 1 == puzzles.count ? "See score" : "Next trip") : "Check order")) {
                        if hasUnavailablePhoto && !submitted { skipTrip() }
                        else { submitted ? advance() : check() }
                    }
                    .buttonStyle(TravelGamePrimaryButtonStyle())
                    .disabled(!submitted && !hasUnavailablePhoto && !photosReady)
                    .frame(maxWidth: .infinity).padding().background(.bar)
                }
            }
        }
        .correctAnswerCelebration(trigger: correctCelebration)
        .background(Theme.background).navigationTitle("Put the Trip in Order").navigationBarTitleDisplayMode(.inline)
            .onAppear(perform: rememberSession)
            .onChange(of: request.id) { _, _ in rememberSession() }
    }
    private func check() {
        let earned = zip(currentAnswer, order).reduce(0) { $0 + ($1.0.id == $1.1.id ? 1 : 0) }
        points += earned
        possible += order.count
        submitted = true
        if earned > 0 { correctCelebration += 1 }
    }
    private func advance() {
        index += 1
        if index == puzzles.count {
            result = TravelGameScoreStore.recordResult(
                kind: .tripTimeline, points: points, total: possible,
                difficulty: request.difficulty
            )
        } else {
            order = puzzles[index].cards(
                for: request.difficulty, seed: request.seed ^ UInt64(index)
            ).shuffled
            submitted = false
            photoStates = [:]
        }
    }
    private func skipTrip() {
        index += 1
        if index == puzzles.count {
            if possible > 0 {
                result = TravelGameScoreStore.recordResult(
                    kind: .tripTimeline, points: points, total: possible,
                    difficulty: request.difficulty
                )
            }
        } else {
            order = puzzles[index].cards(
                for: request.difficulty, seed: request.seed ^ UInt64(index)
            ).shuffled
            submitted = false
            photoStates = [:]
        }
    }
    private func reset() {
        let next = model.sessionRequest(for: .tripTimeline, count: request.count,
                                        difficulty: request.difficulty,
                                        after: Set(puzzles.map(\.id)))
        let nextPuzzles = TravelGameSessionSampler.sample(
            pool, count: next.count, seed: next.seed,
            excludingIDs: next.excludingIDs, id: \.id
        )
        request = next
        index = 0
        order = nextPuzzles.first?.cards(for: next.difficulty, seed: next.seed).shuffled ?? []
        submitted = false; points = 0; possible = 0; result = nil; photoStates = [:]
    }
    private func rememberSession() { model.rememberSession(.tripTimeline, IDs: Set(puzzles.map(\.id))) }
}

struct WikipediaTriviaGameView: View {
    @Environment(AppState.self) private var appState
    @AppStorage("travelGames.wikipediaTriviaEnabled") private var wikipediaTriviaEnabled = false
    let pool: [WikipediaTriviaCandidate]
    let model: TravelGamesModel
    @State private var request: TravelGameSessionRequest
    @State private var candidateIndex = 0
    @State private var completed = 0
    @State private var points = 0
    @State private var round: WikipediaTriviaRound?
    @State private var selectedID: String?
    @State private var loading = false
    @State private var exhausted = false
    @State private var result: TravelGameScoreStore.RecordResult?
    @State private var usedCandidateIDs: Set<String> = []
    @State private var correctCelebration = 0

    init(pool: [WikipediaTriviaCandidate], request: TravelGameSessionRequest, model: TravelGamesModel) {
        self.pool = pool; self.model = model
        _request = State(initialValue: request)
    }

    private var candidates: [WikipediaTriviaCandidate] {
        TravelGameSessionSampler.sample(
            pool, count: pool.count, seed: request.seed,
            excludingIDs: request.excludingIDs, id: \.id
        )
    }

    private var roundCount: Int { min(request.count, pool.count) }

    var body: some View {
        ScrollView {
            Group {
                if completed >= roundCount {
                    GameResultView(title: "Trivia complete", score: String(localized: "\(points) of \(roundCount) correct"),
                                   rawPoints: points, rawTotal: roundCount, difficulty: request.difficulty,
                                   best: result?.score ?? .init(bestPoints: 0, bestTotal: 0, playCount: 0),
                                   comparison: result?.comparison ?? .none, replay: reset)
                } else if let round { roundView(round) }
                else if loading { ProgressView("Finding a good clue").padding(.vertical, 70) }
                else if exhausted {
                    ContentUnavailableView {
                        Label("Trivia is unavailable", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text("Mapsake could not load a usable Wikipedia clue. No answer was counted wrong.")
                    } actions: {
                        Button("Retry") { candidateIndex = 0; exhausted = false; Task { await loadRound() } }
                        NavigationLink("Wikipedia settings") { FeatureSettingsView().environment(appState) }
                    }
                }
            }.frame(maxWidth: 720).frame(maxWidth: .infinity).padding()
        }
        .correctAnswerCelebration(trigger: correctCelebration)
        .background(Theme.background).navigationTitle("Wikipedia Trivia").navigationBarTitleDisplayMode(.inline)
            .task { rememberSession(); await loadRound() }
            .onChange(of: request.id) { _, _ in rememberSession() }
    }
    private func roundView(_ round: WikipediaTriviaRound) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            GameProgressHeader(current: completed, total: roundCount, score: String(localized: "\(points) correct"))
            Label("Historical, economic, or geographic clue", systemImage: "book.closed.fill")
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(round.question).font(.title3.bold()).padding().frame(maxWidth: .infinity, alignment: .leading)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
            ForEach(round.options) { option in
                Button { answer(option, round) } label: {
                    HStack {
                        Text(option.title).font(.headline); Spacer()
                        if selectedID != nil, option.id == round.answer.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                        else if selectedID == option.id { Image(systemName: "xmark.circle.fill").foregroundStyle(.red) }
                    }.padding(13).background(optionColor(option, round), in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(.plain).disabled(selectedID != nil)
            }
            if selectedID != nil {
                HStack {
                    Text("Source: Wikipedia, \(round.articleTitle)").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if let url = round.articleURL { Link("Read article", destination: url).font(.caption) }
                }
                Button(completed + 1 == roundCount ? "See score" : "Next clue", action: advance)
                    .buttonStyle(TravelGamePrimaryButtonStyle()).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }
    private func answer(_ option: WikipediaTriviaCandidate, _ round: WikipediaTriviaRound) {
        selectedID = option.id
        if option.id == round.answer.id { points += 1; correctCelebration += 1 }
    }
    private func optionColor(_ option: WikipediaTriviaCandidate, _ round: WikipediaTriviaRound) -> Color {
        guard selectedID != nil else { return .secondary.opacity(0.11) }
        if option.id == round.answer.id { return .green.opacity(0.18) }
        if option.id == selectedID { return .red.opacity(0.16) }
        return .secondary.opacity(0.07)
    }
    private func advance() {
        completed += 1; round = nil; selectedID = nil
        if completed == roundCount {
            result = TravelGameScoreStore.recordResult(
                kind: .wikipediaTrivia, points: points, total: roundCount,
                difficulty: request.difficulty
            )
        } else { Task { await loadRound() } }
    }
    private func loadRound() async {
        guard wikipediaTriviaEnabled, !loading else { return }
        loading = true; exhausted = false
        while candidateIndex < candidates.count {
            let candidate = candidates[candidateIndex]; candidateIndex += 1
            let countryISO2 = candidate.kind == .country ? candidate.countryISO2 : nil
            guard let summary = await WikipediaService.summary(
                forTitle: candidate.title, countryISO2: countryISO2) else { continue }
            if let built = WikipediaTriviaEngine.round(
                candidate: candidate, summary: summary, pool: candidates,
                seed: request.seed ^ (UInt64(completed + 1) &* 0x9e37_79b9),
                difficulty: request.difficulty
            ) {
                usedCandidateIDs.insert(candidate.id)
                model.rememberSession(.wikipediaTrivia, IDs: usedCandidateIDs)
                round = built; loading = false; return
            }
        }
        loading = false; exhausted = true
    }
    private func reset() {
        let prior = usedCandidateIDs.isEmpty
            ? Set(candidates.prefix(roundCount).map(\.id)) : usedCandidateIDs
        request = model.sessionRequest(
            for: .wikipediaTrivia, count: request.count,
            difficulty: request.difficulty, after: prior
        )
        candidateIndex = 0; completed = 0; points = 0; round = nil; selectedID = nil
        exhausted = false; result = nil; usedCandidateIDs = []
        Task { await loadRound() }
    }
    private func rememberSession() {
        model.rememberSession(.wikipediaTrivia, IDs: Set(candidates.prefix(roundCount).map(\.id)))
    }
}

struct CountryOutlineGameView: View {
    @Environment(AppState.self) private var appState
    let pool: [CountryOutlineRound]
    let model: TravelGamesModel
    @State private var request: TravelGameSessionRequest
    @State private var index = 0
    @State private var selectedID: String?
    @State private var selectedCityIDs: Set<String> = []
    @State private var citiesSubmitted = false
    @State private var points = 0
    @State private var possible = 0
    @State private var result: TravelGameScoreStore.RecordResult?
    @State private var correctCelebration = 0

    init(pool: [CountryOutlineRound], request: TravelGameSessionRequest, model: TravelGamesModel) {
        self.pool = pool; self.model = model
        _request = State(initialValue: request)
    }

    private var rounds: [CountryOutlineRound] {
        TravelGameSessionSampler.sample(
            pool, count: request.count, seed: request.seed,
            excludingIDs: request.excludingIDs, id: \.id
        )
    }

    var body: some View {
        ScrollView {
            Group {
                if index >= rounds.count {
                    GameResultView(title: "Journey complete", score: String(localized: "\(points) of \(possible) correct"),
                                   rawPoints: points, rawTotal: possible, difficulty: request.difficulty,
                                   best: result?.score ?? .init(bestPoints: 0, bestTotal: 0, playCount: 0),
                                   comparison: result?.comparison ?? .none, replay: reset)
                } else { roundView(rounds[index]) }
            }.frame(maxWidth: 720).frame(maxWidth: .infinity).padding()
        }
        .correctAnswerCelebration(trigger: correctCelebration)
        .background(Theme.background).navigationTitle("Country and City Guessing").navigationBarTitleDisplayMode(.inline)
            .onAppear(perform: rememberSession)
            .onChange(of: request.id) { _, _ in rememberSession() }
    }
    private func roundView(_ round: CountryOutlineRound) -> some View {
        let cityOptions = round.cityOptions(difficulty: request.difficulty, seed: request.seed)
        return VStack(alignment: .leading, spacing: 16) {
            GameProgressHeader(current: index, total: rounds.count, score: String(localized: "\(points) correct"))
            CountryOutlineShape(
                iso2: round.answerISO2,
                rotationDegrees: round.rotation(difficulty: request.difficulty, seed: request.seed)
            )
                .frame(height: 290)
                .padding().background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
                .accessibilityLabel(selectedID == nil ? String(localized: "Unlabeled country outline") : round.answerName)
            Text("Which country is this?").font(.title3.bold())
            ForEach(round.countryOptions(difficulty: request.difficulty, seed: request.seed)) { option in
                Button { answerCountry(option, round) } label: {
                    HStack {
                        Text(option.title).font(.headline); Spacer()
                        if selectedID != nil, option.id == round.answerISO2 { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                        else if selectedID == option.id { Image(systemName: "xmark.circle.fill").foregroundStyle(.red) }
                    }.padding(13).background(outlineOptionColor(option, round), in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(.plain).disabled(selectedID != nil)
            }
            if selectedID != nil {
                if cityOptions.isEmpty {
                    Text("A fair city round is not available for \(round.answerName), so this round ends with the country guess.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    nextButton
                } else {
                    Divider()
                    Text("Which cities have you visited in \(round.answerName)?")
                        .font(.title3.bold())
                    Text("Select every city you recognize from your map. Some choices are places you have not marked.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(cityOptions) { option in
                            Button { toggleCity(option) } label: {
                                HStack(spacing: 6) {
                                    Text(option.destination.title).font(.subheadline.weight(.semibold))
                                        .lineLimit(2).multilineTextAlignment(.leading)
                                    Spacer(minLength: 2)
                                    cityResultIcon(option)
                                }
                                .padding(11).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                                .background(cityColor(option), in: RoundedRectangle(cornerRadius: 13))
                            }
                            .buttonStyle(.plain).disabled(citiesSubmitted)
                        }
                    }
                    if citiesSubmitted {
                        let earned = CountryCityScoring.points(options: cityOptions, selectedIDs: selectedCityIDs)
                        Text("\(earned) of \(CountryCityScoring.possible(options: cityOptions)) city points")
                            .font(.headline).foregroundStyle(earned == CountryCityScoring.possible(options: cityOptions) ? .green : .secondary)
                        nextButton
                    } else {
                        Button("Check cities") { checkCities(cityOptions) }
                            .buttonStyle(TravelGamePrimaryButtonStyle()).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
        }
    }

    private var nextButton: some View {
        Button(index + 1 == rounds.count ? "See score" : "Next country", action: advance)
            .buttonStyle(TravelGamePrimaryButtonStyle()).frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func answerCountry(_ option: TravelGameDestination, _ round: CountryOutlineRound) {
        guard selectedID == nil else { return }
        selectedID = option.id
        possible += 1
        if option.id == round.answerISO2 { points += 1; correctCelebration += 1 }
    }

    private func toggleCity(_ option: CountryCityOption) {
        if selectedCityIDs.contains(option.id) { selectedCityIDs.remove(option.id) }
        else { selectedCityIDs.insert(option.id) }
    }

    private func checkCities(_ options: [CountryCityOption]) {
        let earned = CountryCityScoring.points(options: options, selectedIDs: selectedCityIDs)
        points += earned
        possible += CountryCityScoring.possible(options: options)
        citiesSubmitted = true
        if earned > 0 { correctCelebration += 1 }
    }

    @ViewBuilder private func cityResultIcon(_ option: CountryCityOption) -> some View {
        if citiesSubmitted {
            if option.visited {
                Image(systemName: selectedCityIDs.contains(option.id) ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(selectedCityIDs.contains(option.id) ? .green : .orange)
            } else if selectedCityIDs.contains(option.id) {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
            }
        } else if selectedCityIDs.contains(option.id) {
            Image(systemName: "checkmark.circle.fill")
        }
    }

    private func cityColor(_ option: CountryCityOption) -> Color {
        guard citiesSubmitted else {
            return selectedCityIDs.contains(option.id) ? Color.primary.opacity(0.18) : .secondary.opacity(0.10)
        }
        if option.visited { return selectedCityIDs.contains(option.id) ? .green.opacity(0.18) : .orange.opacity(0.16) }
        if selectedCityIDs.contains(option.id) { return .red.opacity(0.16) }
        return .secondary.opacity(0.07)
    }
    private func outlineOptionColor(_ option: TravelGameDestination, _ round: CountryOutlineRound) -> Color {
        guard selectedID != nil else { return .secondary.opacity(0.11) }
        if option.id == round.answerISO2 { return .green.opacity(0.18) }
        if option.id == selectedID { return .red.opacity(0.16) }
        return .secondary.opacity(0.07)
    }
    private func advance() {
        if index + 1 == rounds.count {
            result = TravelGameScoreStore.recordResult(
                kind: .countryOutline, points: points, total: possible,
                difficulty: request.difficulty
            )
        }
        index += 1; selectedID = nil; selectedCityIDs = []; citiesSubmitted = false
    }
    private func reset() {
        request = model.sessionRequest(for: .countryOutline, count: request.count,
                                       difficulty: request.difficulty,
                                       after: Set(rounds.map(\.id)))
        index = 0; selectedID = nil; selectedCityIDs = []; citiesSubmitted = false
        points = 0; possible = 0; result = nil
    }
    private func rememberSession() { model.rememberSession(.countryOutline, IDs: Set(rounds.map(\.id))) }
}

private struct CountryOutlineShape: View {
    let iso2: String
    let rotationDegrees: Double
    @State private var rings: [[CLLocationCoordinate2D]] = []

    var body: some View {
        Canvas { context, size in
            let projected = projectedRings
            guard let bounds = Self.bounds(for: projected) else { return }
            let availableWidth = size.width * 0.94
            let availableHeight = size.height * 0.94
            let sourceWidth = max(0.000_001, bounds.maxX - bounds.minX)
            let sourceHeight = max(0.000_001, bounds.maxY - bounds.minY)
            let scale = min(availableWidth / sourceWidth, availableHeight / sourceHeight)
            let offsetX = (size.width - sourceWidth * scale) / 2
            let offsetY = (size.height - sourceHeight * scale) / 2

            for ring in projected {
                var path = Path()
                for (index, source) in ring.enumerated() {
                    let point = CGPoint(
                        x: offsetX + (source.x - bounds.minX) * scale,
                        y: offsetY + (source.y - bounds.minY) * scale
                    )
                    index == 0 ? path.move(to: point) : path.addLine(to: point)
                }
                path.closeSubpath()
                context.fill(path, with: .color(.accentColor.opacity(0.72)))
                context.stroke(path, with: .color(.primary.opacity(0.7)), lineWidth: 1.5)
            }
        }.task(id: iso2) {
            rings = await Task.detached(priority: .userInitiated) {
                CountryGeometryStore.shared.loadIfNeeded()
                // Full geometry keeps microstates and small islands visible in the guessing game.
                return CountryGeometryStore.shared.rings(for: iso2)
            }.value
        }
    }

    private var projectedRings: [[CGPoint]] {
        let all = rings.flatMap { $0 }
        guard !all.isEmpty else { return [] }
        let originalLongitudes = all.map(\.longitude)
        let wrappedLongitudes = originalLongitudes.map { $0 < 0 ? $0 + 360 : $0 }
        let originalSpan = (originalLongitudes.max() ?? 0) - (originalLongitudes.min() ?? 0)
        let wrappedSpan = (wrappedLongitudes.max() ?? 0) - (wrappedLongitudes.min() ?? 0)
        let wrapAntimeridian = wrappedSpan < originalSpan

        let unrotated = rings.map { ring in
            ring.map { coordinate in
                CGPoint(
                    x: wrapAntimeridian && coordinate.longitude < 0
                        ? coordinate.longitude + 360 : coordinate.longitude,
                    y: -coordinate.latitude
                )
            }
        }
        guard let bounds = Self.bounds(for: unrotated) else { return [] }
        let center = CGPoint(x: (bounds.minX + bounds.maxX) / 2, y: (bounds.minY + bounds.maxY) / 2)
        let angle = CGFloat(rotationDegrees * .pi / 180)
        let cosine = cos(angle)
        let sine = sin(angle)
        return unrotated.map { ring in
            ring.map { point in
                let x = point.x - center.x
                let y = point.y - center.y
                return CGPoint(
                    x: center.x + x * cosine - y * sine,
                    y: center.y + x * sine + y * cosine
                )
            }
        }
    }

    private static func bounds(for rings: [[CGPoint]]) -> CGRect? {
        guard let first = rings.first?.first else { return nil }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in rings.lazy.flatMap({ $0 }) {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

private enum TravelGamePhotoLoadState: Equatable {
    case loading
    case loaded
    case unavailable
}

private struct TravelGamePhoto: View {
    let assetID: String
    var onStateChange: (TravelGamePhotoLoadState) -> Void = { _ in }
    @State private var image: UIImage?
    @State private var state: TravelGamePhotoLoadState = .loading
    @State private var showFull = false

    var body: some View {
        Button { if image != nil { showFull = true } } label: {
            Rectangle().fill(.secondary.opacity(0.12)).overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else if state == .unavailable {
                    Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 8) {
                        ProgressView().controlSize(.regular)
                        Text("Loading photo…").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.clipped().overlay(alignment: .bottomTrailing) {
                if image != nil { Image(systemName: "arrow.up.left.and.arrow.down.right").padding(8).background(.thinMaterial, in: Circle()).padding(8) }
            }
        }.buttonStyle(.plain)
        .task(id: assetID) {
            state = .loading
            image = nil
            onStateChange(.loading)
            image = await TravelGamePhotoLoader.image(assetID, fullSize: false)
            state = image == nil ? .unavailable : .loaded
            onStateChange(state)
        }
        .fullScreenCover(isPresented: $showFull) { TravelGameFullImageView(assetID: assetID) }
        .accessibilityHint(image == nil ? "" : "Double tap to view full screen")
    }
}

private struct TripResultRatioBar: View {
    let correct: Int
    let total: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                let ratio = total > 0 ? CGFloat(correct) / CGFloat(total) : 0
                ZStack(alignment: .leading) {
                    Capsule().fill(.red.opacity(0.22))
                    Capsule().fill(.green).frame(width: proxy.size.width * ratio)
                }
            }
            .frame(height: 9)
            Text("\(correct) of \(total) positions are correct")
                .font(.caption.weight(.semibold))
                .foregroundStyle(correct == total ? .green : .secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(correct) of \(total) positions are correct")
    }
}

private struct CorrectAnswerCelebrationModifier: ViewModifier {
    let trigger: Int
    @State private var visible = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if visible {
                    ZStack {
                        ForEach(0..<10, id: \.self) { index in
                            Image(systemName: index.isMultiple(of: 2) ? "sparkle" : "star.fill")
                                .foregroundStyle(index.isMultiple(of: 3) ? .yellow : .green)
                                .offset(
                                    x: CGFloat(cos(Double(index) * .pi / 5) * 76),
                                    y: CGFloat(sin(Double(index) * .pi / 5) * 76)
                                )
                        }
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 58, weight: .bold))
                            .foregroundStyle(.white, .green)
                    }
                    .transition(.scale.combined(with: .opacity))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .mapsakeSensoryFeedback(.success, trigger: trigger)
            .onChange(of: trigger) { _, newValue in
                guard newValue > 0 else { return }
                withAnimation(.spring(response: 0.28, dampingFraction: 0.64)) { visible = true }
                Task {
                    try? await Task.sleep(for: .milliseconds(850))
                    withAnimation(.easeOut(duration: 0.2)) { visible = false }
                }
            }
    }
}

private extension View {
    func correctAnswerCelebration(trigger: Int) -> some View {
        modifier(CorrectAnswerCelebrationModifier(trigger: trigger))
    }
}

private struct TravelGameFullImageView: View {
    @Environment(\.dismiss) private var dismiss
    let assetID: String
    @State private var image: UIImage?
    @State private var scale = 1.0
    @State private var offset = CGSize.zero
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let image {
                Image(uiImage: image).resizable().scaledToFit().scaleEffect(scale).offset(offset)
                    .gesture(MagnifyGesture().onChanged { scale = min(5, max(1, $0.magnification)) })
                    .simultaneousGesture(DragGesture().onChanged { if scale > 1 { offset = $0.translation } })
                    .onTapGesture(count: 2) { withAnimation(.snappy) { scale = scale > 1 ? 1 : 2; if scale == 1 { offset = .zero } } }
            } else { ProgressView().tint(.white) }
            Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.largeTitle).foregroundStyle(.white, .black.opacity(0.55)) }
                .padding().accessibilityLabel("Close full image")
        }.task { image = await TravelGamePhotoLoader.image(assetID, fullSize: true) }
    }
}

private enum TravelGamePhotoLoader {
    static func image(_ assetID: String, fullSize: Bool) async -> UIImage? {
        if PhotoMetadataStore.isImmich(assetID) {
            guard let client = ImmichConfig.client(),
                  let data = await client.thumbnail(assetID: PhotoMetadataStore.immichAssetID(assetID)) else { return nil }
            return UIImage(data: data)
        }
        guard PhotoAccessSnapshotStore.allows(assetID),
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions(); options.deliveryMode = .highQualityFormat
        options.resizeMode = fullSize ? .none : .fast; options.isNetworkAccessAllowed = true
        let size = fullSize ? PHImageManagerMaximumSize : CGSize(width: 1_400, height: 1_400)
        return await withCheckedContinuation { continuation in
            var resumed = false
            PHImageManager.default().requestImage(for: asset, targetSize: size,
                contentMode: fullSize ? .aspectFit : .aspectFill, options: options) { image, info in
                    guard !resumed else { return }
                    let degraded = info?[PHImageResultIsDegradedKey] as? Bool ?? false
                    if !degraded { resumed = true; continuation.resume(returning: image) }
                }
        }
    }
}
