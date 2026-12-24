import SwiftUI
import CoreLocation

struct TVGamesView: View {
    @Environment(MarkController.self) private var marks
    @Environment(TVReadModel.self) private var library
    @Environment(TVPhotoLibrary.self) private var media
    @State private var difficulty = TravelGameDifficulty.medium
    @State private var catalog = TravelGameCatalog(whereRounds: [], timelinePuzzles: [])
    @State private var loading = false
    var body: some View {
        TVPage(title: "Travel Games") {
            Picker("Difficulty", selection: $difficulty) {
                ForEach(TravelGameDifficulty.allCases) { Text(verbatim: $0.title).tag($0) }
            }.pickerStyle(.segmented)
            if loading { ProgressView() }
            LazyVGrid(columns: TVDesign.columns, spacing: 32) {
                game("Where Was This?", "photo", .whereWasThis)
                game("Pin the Photo", "mappin.and.ellipse", .pinThePhoto)
                game("Put the Trip in Order", "arrow.left.arrow.right", .tripTimeline)
                game("Wikipedia Trivia", "text.book.closed", .wikipediaTrivia)
                game("Country and City Guessing", "globe", .countryOutline)
            }
            if !media.authorized {
                NavigationLink { TVPhotosView() } label: { Label("Set up photo games", systemImage: "photo.on.rectangle") }
            }
        }
        .task(id: "\(marks.revision)|\(media.revision)|\(library.lastLoaded?.timeIntervalSince1970 ?? 0)") {
            loading = true
            let photos = media.records
            let trips = library.trips.map {
                TravelGameTripSnapshot(id: $0.id, title: $0.title, start: $0.startDate,
                    end: (Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: $0.endDate)) ?? $0.endDate),
                    destinationNames: Set($0.stopNames),
                    countryNames: Set($0.countryISO2.map { PlaceNameLocalization.countryName(iso2: $0) }),
                    isSaved: library.saved($0) != nil)
            }
            let places = marks.marks.filter { $0.status != .next }.map {
                TravelGamePlaceSnapshot(id: $0.id.uuidString, name: $0.localizedName, kind: $0.kind,
                    countryISO2: $0.countryISO2, countryName: $0.countryISO2.map { PlaceNameLocalization.countryName(iso2: $0) },
                    latitude: $0.latitude, longitude: $0.longitude)
            }
            let result = await Task.detached(priority: .utility) {
                TravelGameEngine.build(records: photos, trips: trips, home: nil,
                                       seed: UInt64.random(in: 1...UInt64.max), places: places)
            }.value
            guard !Task.isCancelled else { return }
            catalog = result; loading = false
        }
    }
    private func game(_ title: String.LocalizationValue, _ icon: String, _ kind: TravelGameKind) -> some View {
        NavigationLink { TVGameSession(kind: kind, catalog: catalog, difficulty: difficulty) } label: {
            TVTile(title: String(localized: title), subtitle: String(localized: "Best score: \(TravelGameScoreStore.score(for: kind).bestPercent)%"),
                   icon: icon, color: .purple)
        }.buttonStyle(.card).disabled(loading).accessibilityIdentifier("tv.game.\(kind.rawValue)")
    }
}

struct TVGameSession: View {
    @Environment(TVPhotoLibrary.self) private var media
    @Environment(\.dismiss) private var dismiss
    let kind: TravelGameKind
    let catalog: TravelGameCatalog
    let difficulty: TravelGameDifficulty
    @State private var seed = UInt64.random(in: 1...UInt64.max)
    @State private var round = 0
    @State private var revealed = false
    @State private var answerText = ""
    @State private var score = 0
    @State private var total = 0
    @State private var order: [TripTimelineCard] = []
    @State private var selectedCard: String?
    @State private var trivia: WikipediaTriviaRound?
    @State private var loading = false
    @State private var triviaConsent = false
    @State private var pinLat = 0.0
    @State private var pinLon = 0.0
    @State private var pinActive = false
    @State private var citiesSelected = Set<String>()
    @State private var cityPhase = false
    @FocusState private var pinFocused: Bool
    @FocusState private var pinButtonFocused: Bool

    private var title: LocalizedStringKey {
        switch kind {
        case .whereWasThis: "Where Was This?"
        case .pinThePhoto: "Pin the Photo"
        case .tripTimeline: "Put the Trip in Order"
        case .wikipediaTrivia: "Wikipedia Trivia"
        case .countryOutline: "Country and City Guessing"
        }
    }
    private var available: Int {
        switch kind {
        case .whereWasThis: catalog.whereRounds.count
        case .pinThePhoto: catalog.pinRounds.count
        case .tripTimeline: catalog.timelinePuzzles.count
        case .wikipediaTrivia: catalog.wikipediaCandidates.count
        case .countryOutline: catalog.outlineRounds.count
        }
    }
    private var index: Int { available == 0 ? 0 : Int((seed % UInt64(available) + UInt64(round)) % UInt64(available)) }
    var body: some View {
        TVPage(title: title) {
            if available == 0 {
                TVEmptyState(title: "Not enough travel data", message: "Photo games need dated travel photos. Country games need at least two countries.", icon: "gamecontroller")
            } else if round >= min(5, available) {
                Text("\(score) of \(total)").font(.system(size: 90, weight: .bold, design: .rounded))
                Button("Play again") { seed = .random(in: 1...UInt64.max); round = 0; score = 0; total = 0; reset() }
            } else {
                Text("Round \(round + 1)").font(.title3).foregroundStyle(.secondary)
                content
                if revealed {
                    Text(verbatim: answerText).font(.title2).foregroundStyle(.orange)
                    Button("Next round") {
                        round += 1
                        if round >= min(5, available) {
                            _ = TravelGameScoreStore.recordResult(kind: kind, points: score, total: total, difficulty: difficulty)
                        }
                        reset()
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $pinActive, onDismiss: { pinButtonFocused = true }) {
            VStack(spacing: 28) {
                Text("Move pin").font(.largeTitle.bold())
                pinMap
                Text("Use the arrow buttons to move. Back returns to the controls.").font(.callout)
            }
            .padding(TVDesign.margin).background(TVBackdrop())
            .onAppear { pinFocused = true }
        }
        .onChange(of: media.revision) { dismiss() }
    }
    private var pinMap: some View {
        ZStack {
            WorldMapCanvas(visited: [])
            GeometryReader { geo in
                let scale = min(geo.size.width / 360, geo.size.height / 180)
                Image(systemName: "mappin.circle.fill").font(.system(size: 40)).foregroundStyle(.orange)
                    .accessibilityIdentifier("tv.game.pin")
                    .position(x: (geo.size.width - 360 * scale) / 2 + (pinLon + 180) * scale,
                              y: (geo.size.height - 180 * scale) / 2 + (90 - pinLat) * scale)
            }
        }
            .overlay {
                if pinActive {
                    Color.clear.contentShape(Rectangle()).focusable().focused($pinFocused)
                        .accessibilityLabel("Move pin")
                        .accessibilityIdentifier("tv.game.pinInput")
                        .onMoveCommand { direction in
                            guard !revealed else { return }
                            let step = difficulty == .hard ? 1.0 : 3.0
                            switch direction {
                            case .left: pinLon = pinLon - step < -180 ? 180 : pinLon - step
                            case .right: pinLon = pinLon + step > 180 ? -180 : pinLon + step
                            case .up: pinLat = min(85, pinLat + step)
                            case .down: pinLat = max(-85, pinLat - step)
                            default: break
                            }
                        }
                        .onExitCommand { pinActive = false; pinFocused = false; pinButtonFocused = true }
                        .overlay { RoundedRectangle(cornerRadius: 24).stroke(.orange, lineWidth: 4) }
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch kind {
        case .whereWasThis:
            let item = catalog.whereRounds[index]
            TVPhotoImage(assetID: item.assetID, fullSize: true).frame(height: 440)
            choices(item.choices(difficulty: difficulty, seed: seed), answer: item.answer.id, title: item.answer.title)
        case .countryOutline:
            let item = catalog.outlineRounds[index]
            if cityPhase {
                Text("Which cities have you visited?").font(.title2)
                let options = item.cityOptions(difficulty: difficulty, seed: seed)
                LazyVGrid(columns: TVDesign.columns, spacing: 24) {
                    ForEach(options) { option in
                        Button {
                            if citiesSelected.contains(option.id) { citiesSelected.remove(option.id) }
                            else { citiesSelected.insert(option.id) }
                        } label: {
                            Label(option.destination.title, systemImage: citiesSelected.contains(option.id) ? "checkmark.circle.fill" : "circle")
                        }.disabled(revealed)
                    }
                }
                Button("Check answer") {
                    finish(CountryCityScoring.points(options: options, selectedIDs: citiesSelected),
                           possible: CountryCityScoring.possible(options: options),
                           text: options.filter(\.visited).map(\.destination.title).joined(separator: " · "))
                }.disabled(revealed)
            } else {
                TVCountryOutline(iso2: item.answerISO2).rotationEffect(.degrees(item.rotation(difficulty: difficulty, seed: seed))).frame(height: 360)
                choices(item.countryOptions(difficulty: difficulty, seed: seed), answer: item.answerISO2, title: item.answerName)
                if revealed && !item.cityOptions(difficulty: difficulty, seed: seed).isEmpty {
                    Button("Guess the cities") { cityPhase = true; revealed = false }
                }
            }
        case .tripTimeline:
            let item = catalog.timelinePuzzles[index]
            Text(verbatim: item.title).font(.title2)
            Text("Select two photos to swap their positions.").foregroundStyle(.secondary)
            LazyVGrid(columns: TVDesign.columns, spacing: 26) {
                ForEach(Array(order.enumerated()), id: \.element.id) { offset, card in
                    Button {
                        if let selectedCard, let from = order.firstIndex(where: { $0.id == selectedCard }) {
                            order.swapAt(from, offset); self.selectedCard = nil
                        } else { selectedCard = card.id }
                    } label: {
                        VStack {
                            TVPhotoImage(assetID: card.assetID).frame(height: 220)
                            Text(verbatim: "\(offset + 1)").font(.title)
                        }.padding(10).background(selectedCard == card.id ? Color.orange.opacity(0.4) : .clear)
                    }.buttonStyle(.card).disabled(revealed)
                }
            }
            Button("Check answer") {
                let correct = item.cards(for: difficulty, seed: seed).answer
                let points = zip(correct, order).filter { $0.0.id == $0.1.id }.count
                finish(points, possible: correct.count, text: correct.map(\.destination).joined(separator: " → "))
            }.disabled(revealed)
            .onAppear { if order.isEmpty { order = item.cards(for: difficulty, seed: seed).shuffled } }
        case .pinThePhoto:
            let item = catalog.pinRounds[index]
            HStack(spacing: 32) {
                TVPhotoImage(assetID: item.assetID, fullSize: true).frame(maxWidth: .infinity).frame(height: 380)
                if pinActive { Color.clear.frame(height: 380) }
                else { pinMap.frame(maxWidth: .infinity).frame(height: 380) }
            }
            HStack(spacing: 28) {
                Button("Move pin") { pinActive = true; pinFocused = true }.disabled(revealed).focused($pinButtonFocused)
                Button("Check answer") {
                    let distance = PinThePhotoScoring.distanceKilometers(latitude: pinLat, longitude: pinLon,
                        answerLatitude: item.latitude, answerLongitude: item.longitude)
                    pinActive = false
                    finish(PinThePhotoScoring.points(distanceKilometers: distance, difficulty: difficulty), possible: 1000,
                           text: "\(item.destination) · \(distance.formatted(.number.precision(.fractionLength(0)))) km")
                }.disabled(revealed)
            }.disabled(pinActive)
        case .wikipediaTrivia:
            if let trivia {
                Text(verbatim: trivia.question).font(.title2).fixedSize(horizontal: false, vertical: true)
                choices(trivia.options.map { TravelGameDestination(id: $0.id, title: $0.title, subtitle: nil) },
                        answer: trivia.answer.id, title: trivia.answer.title)
                if revealed, let url = trivia.articleURL { Text(verbatim: url.absoluteString).font(.caption) }
            } else {
                if loading { ProgressView() }
                Text("This game requests clues from Wikipedia.").font(.title3)
                Button("Load question") {
                    triviaConsent = true
                    Task { await loadTrivia() }
                }.disabled(loading)
            }
        }
    }
    private func choices(_ options: [TravelGameDestination], answer: String, title: String) -> some View {
        LazyVGrid(columns: TVDesign.columns, spacing: 26) {
            ForEach(options) { option in
                Button { finish(option.id == answer ? 1 : 0, possible: 1, text: title) } label: {
                    Text(verbatim: option.title).font(.title3).frame(maxWidth: .infinity, minHeight: 70)
                }.disabled(revealed).accessibilityIdentifier("tv.game.answer.\(option.id)")
            }
        }
    }
    private func finish(_ points: Int, possible: Int, text: String) {
        guard !revealed else { return }
        score += points; total += possible; answerText = text; revealed = true
    }
    private func reset() {
        revealed = false; answerText = ""; selectedCard = nil; order = []; cityPhase = false; citiesSelected = []
        trivia = nil; pinLat = 0; pinLon = 0
        if kind == .tripTimeline, available > 0 {
            order = catalog.timelinePuzzles[index].cards(for: difficulty, seed: seed).shuffled
        }
        if kind == .wikipediaTrivia && triviaConsent { Task { await loadTrivia() } }
    }
    private func loadTrivia() async {
        guard available > 0 else { return }
        loading = true
        defer { loading = false }
        let candidate = catalog.wikipediaCandidates[index]
        guard let summary = await WikipediaService.summary(forTitle: candidate.title, countryISO2: candidate.countryISO2) else { return }
        trivia = WikipediaTriviaEngine.round(candidate: candidate, summary: summary,
            pool: catalog.wikipediaCandidates, seed: seed, difficulty: difficulty)
    }
}

struct TVCountryOutline: View {
    let iso2: String
    var body: some View {
        Canvas { context, size in
            let rings = CountryGeometryStore.shared.rings(for: iso2)
            let points = rings.flatMap { $0 }
            guard let minX = points.map(\.longitude).min(), let maxX = points.map(\.longitude).max(),
                  let minY = points.map(\.latitude).min(), let maxY = points.map(\.latitude).max() else { return }
            let scale = min(size.width / max(0.01, maxX - minX), size.height / max(0.01, maxY - minY)) * 0.85
            var path = Path()
            for ring in rings {
                for (index, point) in ring.enumerated() {
                    let pixel = CGPoint(x: size.width / 2 + (point.longitude - (minX + maxX) / 2) * scale,
                                        y: size.height / 2 - (point.latitude - (minY + maxY) / 2) * scale)
                    if index == 0 { path.move(to: pixel) } else { path.addLine(to: pixel) }
                }
                path.closeSubpath()
            }
            context.fill(path, with: .color(.orange), style: FillStyle(eoFill: true))
        }.accessibilityLabel("Country outline")
    }
}
