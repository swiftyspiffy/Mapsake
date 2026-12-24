//
//  TravelGames.swift
//  Mapsake
//
//  Pure, read-only game generation over Mapsake's existing photo index and trip snapshots. Game
//  sessions never mutate travel records; only compact local best scores live in UserDefaults.
//

import CoreLocation
import Foundation
import NaturalLanguage
import OSLog

nonisolated enum TravelGameKind: String, CaseIterable, Sendable {
    case whereWasThis
    case tripTimeline
    case pinThePhoto
    case wikipediaTrivia
    case countryOutline
}

nonisolated enum TravelGameDifficulty: String, CaseIterable, Codable, Identifiable, Sendable {
    case easy, medium, hard

    var id: String { rawValue }
    var title: String {
        switch self {
        case .easy: String(localized: "Easy")
        case .medium: String(localized: "Medium")
        case .hard: String(localized: "Hard")
        }
    }
    var multiplier: Double {
        switch self { case .easy: 0.5; case .medium: 1; case .hard: 1.5 }
    }
    var multiplierLabel: String {
        switch self { case .easy: "0.5×"; case .medium: "1×"; case .hard: "1.5×" }
    }
    var choiceCount: Int {
        switch self { case .easy: 2; case .medium: 4; case .hard: 6 }
    }
    var timelineCardCount: Int {
        switch self { case .easy: 3; case .medium: 4; case .hard: 5 }
    }
    var pinDistanceScaleKilometers: Double {
        switch self { case .easy: 3_000; case .medium: 2_000; case .hard: 1_000 }
    }
    var unvisitedCityFraction: Double {
        switch self { case .easy: 0.25; case .medium: 1.0 / 3.0; case .hard: 0.5 }
    }
    var maximumOutlineRotation: Double {
        switch self { case .easy: 0; case .medium: 25; case .hard: 180 }
    }

    func adjustedScore(points: Int, total: Int) -> Int {
        guard total > 0 else { return 0 }
        let ratio = Double(min(max(0, points), total)) / Double(total)
        return Int((ratio * 100 * multiplier).rounded())
    }
}

nonisolated struct TravelGamePlaceSnapshot: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
    let kind: PlaceKind
    let countryISO2: String?
    let countryName: String?
    let latitude: Double?
    let longitude: Double?
}

nonisolated struct TravelGameTripSnapshot: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let destinationNames: Set<String>
    let countryNames: Set<String>
    let isSaved: Bool
}

nonisolated struct TravelGameDestination: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String?
}

nonisolated struct WhereWasThisRound: Identifiable, Equatable, Sendable {
    let id: String
    let assetID: String
    let answer: TravelGameDestination
    let options: [TravelGameDestination]
    let date: Date?
    let tripTitle: String?
    let camera: String?
    let altitudeMeters: Double?
    let distanceFromHomeKilometers: Double?

    func choices(difficulty: TravelGameDifficulty, seed: UInt64) -> [TravelGameDestination] {
        var rng = TravelGameRNG(seed: seed ^ TravelGameEngine.stableRank(id, seed: seed))
        var distractors = options.filter { $0.id != answer.id }
        distractors.shuffle(using: &rng)
        var selected = [answer] + distractors.prefix(max(1, difficulty.choiceCount - 1))
        selected.shuffle(using: &rng)
        return selected
    }
}

nonisolated struct TripTimelineCard: Identifiable, Equatable, Sendable {
    let id: String
    let assetID: String
    let destination: String
    let date: Date
}

nonisolated struct TripTimelinePuzzle: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let dateRange: String
    let route: String
    let cards: [TripTimelineCard]
    let shuffledCards: [TripTimelineCard]

    func score(_ order: [TripTimelineCard]) -> Int {
        zip(cards, order).reduce(0) { $0 + ($1.0.id == $1.1.id ? 1 : 0) }
    }

    func cards(for difficulty: TravelGameDifficulty, seed: UInt64) -> (answer: [TripTimelineCard], shuffled: [TripTimelineCard]) {
        let count = min(difficulty.timelineCardCount, cards.count)
        let selected = TravelGameEngine.evenlySpaced(cards, limit: count)
        var shuffled = selected
        var rng = TravelGameRNG(seed: seed ^ TravelGameEngine.stableRank(id, seed: seed))
        shuffled.shuffle(using: &rng)
        if shuffled.count > 1, shuffled.map(\.id) == selected.map(\.id) {
            shuffled.append(shuffled.removeFirst())
        }
        return (selected, shuffled)
    }
}

nonisolated struct PinThePhotoRound: Identifiable, Equatable, Sendable {
    let id: String
    let assetID: String
    let latitude: Double
    let longitude: Double
    let destination: String
    let date: Date?
}

nonisolated enum PinThePhotoScoring {
    static func points(distanceKilometers: Double, difficulty: TravelGameDifficulty = .medium) -> Int {
        min(1_000, max(0, Int((1_000 * exp(
            -max(0, distanceKilometers) / difficulty.pinDistanceScaleKilometers
        )).rounded())))
    }

    static func radiusKilometers(forPoints points: Int, difficulty: TravelGameDifficulty) -> Double {
        let ratio = min(1, max(0.001, Double(points) / 1_000))
        return -difficulty.pinDistanceScaleKilometers * log(ratio)
    }

    static func distanceKilometers(
        latitude: Double, longitude: Double, answerLatitude: Double, answerLongitude: Double
    ) -> Double {
        CLLocation(latitude: latitude, longitude: longitude).distance(
            from: CLLocation(latitude: answerLatitude, longitude: answerLongitude)
        ) / 1_000
    }
}

nonisolated struct WikipediaTriviaCandidate: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let title: String
    let kind: PlaceKind
    let countryISO2: String?
}

nonisolated struct WikipediaTriviaRound: Identifiable, Equatable, Sendable {
    let id: String
    let question: String
    let answer: WikipediaTriviaCandidate
    let options: [WikipediaTriviaCandidate]
    let articleTitle: String
    let articleURL: URL?
}

nonisolated enum WikipediaTriviaEngine {
    static func round(
        candidate: WikipediaTriviaCandidate, summary: WikiSummary,
        pool: [WikipediaTriviaCandidate], seed: UInt64,
        difficulty: TravelGameDifficulty = .medium
    ) -> WikipediaTriviaRound? {
        let sentences = sentenceTokens(summary.extract).filter(isUsableSentence)
        let keywords = [
            "history", "founded", "century", "population", "economy", "economic", "export", "import",
            "geography", "river", "mountain", "coast", "capital",
            "geschichte", "gegründet", "jahrhundert", "bevölkerung", "wirtschaft", "geografie", "fluss", "küste",
            "historia", "fundado", "siglo", "población", "economía", "geografía", "río", "montaña", "costa",
            "histoire", "fondé", "siècle", "population", "économie", "géographie", "fleuve", "rivière", "côte",
            "storia", "fondato", "secolo", "popolazione", "economia", "esportazione", "geografia", "fiume",
            "história", "século", "população", "economia", "exportação", "geografia", "rio", "montanha",
            "история", "основан", "население", "экономика", "экспорт", "география", "река", "побережье",
            "історія", "заснован", "століття", "населення", "економіка", "експорт", "географія", "річка",
            "歴史", "設立", "世紀", "人口", "経済", "輸出", "輸入", "地理", "川", "山", "海岸", "首都",
            "역사", "설립", "세기", "인구", "경제", "수출", "수입", "지리", "강", "산", "해안", "수도",
            "历史", "成立", "世纪", "人口", "经济", "出口", "进口", "地理", "河", "山", "海岸", "首都",
        ]
        let sentence = sentences.first { text in
            let lower = text.lowercased()
            return keywords.contains { lower.contains($0) }
        } ?? sentences.first
        guard var question = sentence else { return nil }
        let redactions = Set([candidate.title, summary.title, candidate.countryISO2 ?? ""]
            .filter { !$0.isEmpty })
        for value in redactions.sorted(by: { $0.count > $1.count }) {
            question = replaceWholePhrase(value, in: question, with: String(localized: "this place"))
        }
        question = normalizedQuestion(question)
        guard !fold(question).contains(fold(candidate.title)), isUsableSentence(question) else { return nil }
        var distractors = pool.filter { $0.id != candidate.id && $0.kind == candidate.kind }
        var rng = TravelGameRNG(seed: seed ^ TravelGameEngine.stableRank(candidate.id, seed: seed))
        distractors.shuffle(using: &rng)
        guard !distractors.isEmpty else { return nil }
        var options = [candidate] + distractors.prefix(max(1, difficulty.choiceCount - 1))
        options.shuffle(using: &rng)
        return WikipediaTriviaRound(
            id: candidate.id, question: question, answer: candidate, options: options,
            articleTitle: summary.title, articleURL: summary.pageURL
        )
    }

    private static func sentenceTokens(_ text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var values: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            values.append(String(text[range]))
            return true
        }
        return values
    }

    private static func isUsableSentence(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let letters = trimmed.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        // CJK and Hangul express the same information in substantially fewer characters than
        // space-delimited European scripts. Use a compact-script floor that still rejects labels
        // and fragments without discarding a complete localized clue.
        let compactScript = trimmed.unicodeScalars.contains {
            (0x3040...0x30FF).contains(Int($0.value)) || // Hiragana and Katakana
            (0x3400...0x9FFF).contains(Int($0.value)) || // CJK ideographs
            (0xAC00...0xD7AF).contains(Int($0.value))    // Hangul syllables
        }
        guard trimmed.count >= (compactScript ? 18 : 35),
              letters >= (compactScript ? 12 : 20) else { return false }

        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = trimmed
        var wordCount = 0
        tokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { range, _ in
            if trimmed[range].unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) {
                wordCount += 1
            }
            return true
        }
        // Chinese and Japanese do not require spaces between words. NaturalLanguage usually
        // segments them, but retaining a letter-count fallback keeps trivia usable when an OS
        // tokenizer treats a short clause as one token.
        return wordCount >= 6 || compactScript
    }

    private static func replaceWholePhrase(_ phrase: String, in text: String, with replacement: String) -> String {
        // CJK and Hangul names commonly touch particles or possessive markers with no whitespace.
        // Requiring a Unicode word boundary therefore leaves the answer visible (for example,
        // 北京的 or 서울의). A direct phrase replacement is safe for these distinct scripts.
        let boundarylessScript = phrase.unicodeScalars.contains {
            (0x3040...0x30FF).contains(Int($0.value)) || // Hiragana and Katakana
            (0x3400...0x9FFF).contains(Int($0.value)) || // CJK ideographs
            (0xAC00...0xD7AF).contains(Int($0.value))    // Hangul syllables
        }
        if boundarylessScript {
            return text.replacingOccurrences(
                of: phrase, with: replacement, options: [.caseInsensitive, .diacriticInsensitive])
        }
        let escaped = NSRegularExpression.escapedPattern(for: phrase)
        guard let expression = try? NSRegularExpression(
            pattern: "(?<![\\p{L}\\p{N}])\(escaped)(?![\\p{L}\\p{N}])",
            options: [.caseInsensitive]
        ) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
    }

    private static func normalizedQuestion(_ raw: String) -> String {
        var value = raw.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = value.firstIndex(where: { $0.isLetter }) {
            value.replaceSubrange(index...index, with: String(value[index]).uppercased(with: .current))
        }
        let terminalPattern = #"[.!?…。！？][”’\"')\]]*$"#
        if value.range(of: terminalPattern, options: .regularExpression) == nil {
            value += "."
        }
        return value
    }

    private static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()
    }
}

nonisolated struct CountryOutlineRound: Identifiable, Equatable, Sendable {
    let id: String
    let answerISO2: String
    let answerName: String
    let options: [TravelGameDestination]
    let visitedCities: [TravelGameDestination]
    let unvisitedCities: [TravelGameDestination]

    func countryOptions(difficulty: TravelGameDifficulty, seed: UInt64) -> [TravelGameDestination] {
        var rng = TravelGameRNG(seed: seed ^ TravelGameEngine.stableRank(id, seed: seed))
        let answer = options.first { $0.id == answerISO2 }
        var distractors = options.filter { $0.id != answerISO2 }
        distractors.shuffle(using: &rng)
        var selected = Array(distractors.prefix(max(0, difficulty.choiceCount - 1)))
        if let answer { selected.append(answer) }
        selected.shuffle(using: &rng)
        return selected
    }

    func cityOptions(difficulty: TravelGameDifficulty, seed: UInt64) -> [CountryCityOption] {
        // A city round without a believable unvisited choice reveals every answer. Skip that
        // phase for tiny countries rather than weakening the 25%-to-50% distractor contract.
        guard !visitedCities.isEmpty, !unvisitedCities.isEmpty else { return [] }
        let maximum = 12
        let desiredVisited = min(visitedCities.count, max(1, Int(
            (Double(maximum) * (1 - difficulty.unvisitedCityFraction)).rounded(.down)
        )))
        var rng = TravelGameRNG(seed: seed ^ TravelGameEngine.stableRank("\(id):cities", seed: seed))
        var visited = visitedCities
        visited.shuffle(using: &rng)
        visited = Array(visited.prefix(desiredVisited))
        let desiredTotal = min(maximum, Int(ceil(Double(visited.count) / (1 - difficulty.unvisitedCityFraction))))
        let distractorCount = min(unvisitedCities.count, max(1, desiredTotal - visited.count))
        var unvisited = unvisitedCities
        unvisited.shuffle(using: &rng)
        var result = visited.map { CountryCityOption(destination: $0, visited: true) }
        result += unvisited.prefix(distractorCount).map { CountryCityOption(destination: $0, visited: false) }
        result.shuffle(using: &rng)
        return result
    }

    func rotation(difficulty: TravelGameDifficulty, seed: UInt64) -> Double {
        guard difficulty.maximumOutlineRotation > 0 else { return 0 }
        let rank = TravelGameEngine.stableRank("\(id):rotation", seed: seed)
        let unit = Double(rank % 10_001) / 10_000
        return (unit * 2 - 1) * difficulty.maximumOutlineRotation
    }
}

nonisolated struct CountryCityOption: Identifiable, Equatable, Sendable {
    let destination: TravelGameDestination
    let visited: Bool
    var id: String { destination.id }
}

nonisolated enum CountryCityScoring {
    static func points(options: [CountryCityOption], selectedIDs: Set<String>) -> Int {
        let correct = options.filter { $0.visited && selectedIDs.contains($0.id) }.count
        let mistakes = options.filter { !$0.visited && selectedIDs.contains($0.id) }.count
        return max(0, correct - mistakes)
    }

    static func possible(options: [CountryCityOption]) -> Int {
        options.filter(\.visited).count
    }
}

nonisolated struct TravelGameCatalog: Equatable, Sendable {
    var whereRounds: [WhereWasThisRound]
    var timelinePuzzles: [TripTimelinePuzzle]
    var pinRounds: [PinThePhotoRound] = []
    var wikipediaCandidates: [WikipediaTriviaCandidate] = []
    var outlineRounds: [CountryOutlineRound] = []
}

nonisolated struct TravelGameSessionRequest: Identifiable, Equatable, Hashable, Sendable {
    let id: UUID
    let count: Int
    let seed: UInt64
    let excludingIDs: Set<String>
    let difficulty: TravelGameDifficulty

    init(count: Int, seed: UInt64, excludingIDs: Set<String> = [], difficulty: TravelGameDifficulty = .medium) {
        self.id = UUID()
        self.count = max(1, count)
        self.seed = seed
        self.excludingIDs = excludingIDs
        self.difficulty = difficulty
    }
}

/// Creates a random session while placing everything from the immediately preceding session last.
/// Callers still receive a full session when the library is small, but repeats are avoided whenever
/// enough alternatives exist. A supplied seed keeps this pure and directly testable.
nonisolated enum TravelGameSessionSampler {
    static func sample<Value>(
        _ values: [Value], count: Int, seed: UInt64,
        excludingIDs: Set<String>, id: (Value) -> String
    ) -> [Value] {
        guard !values.isEmpty, count > 0 else { return [] }
        var rng = TravelGameRNG(seed: seed)
        var fresh = values.filter { !excludingIDs.contains(id($0)) }
        var repeats = values.filter { excludingIDs.contains(id($0)) }
        fresh.shuffle(using: &rng)
        repeats.shuffle(using: &rng)
        return Array((fresh + repeats).prefix(min(count, values.count)))
    }
}

nonisolated enum TravelGameEngine {
    private static let catalogLimit = 40
    private static let perDestinationPhotoLimit = 10

    static func build(
        records: [PhotoSearchRecord], trips: [TravelGameTripSnapshot],
        home: CLLocationCoordinate2D?, seed: UInt64,
        places: [TravelGamePlaceSnapshot] = []
    ) -> TravelGameCatalog {
        let eligible = records.filter {
            !$0.meta.screenshot && !$0.id.hasPrefix("drive:")
                && $0.meta.date != nil
                && ($0.city?.isEmpty == false || $0.country?.isEmpty == false)
        }
        return Log.measure("travelGames.build") {
            TravelGameCatalog(
                whereRounds: whereRounds(records: eligible, trips: trips, home: home, seed: seed),
                timelinePuzzles: timelinePuzzles(records: eligible, trips: trips, seed: seed),
                pinRounds: pinRounds(records: eligible, seed: seed),
                wikipediaCandidates: wikipediaCandidates(places: places),
                outlineRounds: outlineRounds(places: places, seed: seed)
            )
        }
    }

    private static func pinRounds(records: [PhotoSearchRecord], seed: UInt64) -> [PinThePhotoRound] {
        let selected: [PhotoSearchRecord]
        if records.count <= catalogLimit {
            selected = records
        } else {
            // Sample across the whole library without ranking or sorting every photo. The UI then
            // draws random, non-repeating sessions from this broad candidate pool.
            let width = Double(records.count) / Double(catalogLimit)
            let phase = Double(seed % 10_000) / 10_000
            selected = (0..<catalogLimit).map { slot in
                records[min(records.count - 1, Int((Double(slot) + phase) * width))]
            }
        }
        return selected.map {
            PinThePhotoRound(
                id: $0.id, assetID: $0.id, latitude: $0.meta.lat, longitude: $0.meta.lon,
                destination: $0.city ?? $0.country ?? $0.primaryLocation, date: $0.meta.date
            )
        }
    }

    private static func wikipediaCandidates(
        places: [TravelGamePlaceSnapshot]
    ) -> [WikipediaTriviaCandidate] {
        var seen = Set<String>()
        return places.compactMap { place in
            guard place.kind == .country || place.kind == .region || place.kind == .city,
                  !place.name.isEmpty, seen.insert(place.id).inserted else { return nil }
            return WikipediaTriviaCandidate(
                id: place.id, title: place.name, kind: place.kind, countryISO2: place.countryISO2
            )
        }
    }

    private static func outlineRounds(
        places: [TravelGamePlaceSnapshot], seed: UInt64
    ) -> [CountryOutlineRound] {
        var countries: [String: String] = [:]
        for place in places {
            guard let iso = place.countryISO2.map(normalizedISO2(_:)),
                  let name = place.countryName, !name.isEmpty else { continue }
            countries[iso] = name
        }
        guard countries.count >= 2 else { return [] }
        let all = countries.map { TravelGameDestination(id: $0.key, title: $0.value, subtitle: nil) }
            .sorted { $0.id < $1.id }
        return all.sorted {
            stableRank($0.id, seed: seed ^ 0x4f55_544c_494e_45) < stableRank($1.id, seed: seed ^ 0x4f55_544c_494e_45)
        }.prefix(catalogLimit).map { answer in
            var rng = TravelGameRNG(seed: seed ^ stableRank(answer.id, seed: seed))
            var distractors = all.filter { $0.id != answer.id }
            distractors.shuffle(using: &rng)
            var options = [answer] + distractors.prefix(5)
            options.shuffle(using: &rng)

            var seenVisitedNames = Set<String>()
            let visitedCities = places.compactMap { place -> TravelGameDestination? in
                guard place.kind == .city,
                      place.countryISO2.map(normalizedISO2(_:)) == answer.id,
                      !place.name.isEmpty else { return nil }
                let nameKey = fold(place.name)
                guard seenVisitedNames.insert(nameKey).inserted else { return nil }
                return TravelGameDestination(id: place.id, title: place.name, subtitle: answer.title)
            }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }

            let unvisitedCities: [TravelGameDestination]
            if visitedCities.isEmpty {
                unvisitedCities = []
            } else {
                unvisitedCities = GazetteerService.shared.cities(inCountry: answer.id, limit: 100)
                    .compactMap { city in
                        let key = fold(city.name)
                        guard !seenVisitedNames.contains(key) else { return nil }
                        return TravelGameDestination(
                            id: "gazetteer:\(city.rawID)", title: city.name, subtitle: answer.title
                        )
                    }
            }
            return CountryOutlineRound(
                id: answer.id, answerISO2: answer.id, answerName: answer.title, options: options,
                visitedCities: visitedCities, unvisitedCities: unvisitedCities
            )
        }
    }

    private static func whereRounds(
        records: [PhotoSearchRecord], trips: [TravelGameTripSnapshot],
        home: CLLocationCoordinate2D?, seed: UInt64
    ) -> [WhereWasThisRound] {
        var destinationByID: [String: TravelGameDestination] = [:]
        var rankedByDestination: [String: [TravelGameRankedRecord]] = [:]
        for record in records {
            guard let destination = destination(for: record) else { continue }
            destinationByID[destination.id] = destinationByID[destination.id] ?? destination
            let ranked = TravelGameRankedRecord(rank: stableRank(record.id, seed: seed), record: record)
            var best = rankedByDestination[destination.id, default: []]
            let insertion = best.firstIndex {
                ranked.rank < $0.rank || (ranked.rank == $0.rank && ranked.record.id < $0.record.id)
            } ?? best.endIndex
            if insertion < perDestinationPhotoLimit {
                best.insert(ranked, at: insertion)
                if best.count > perDestinationPhotoLimit { best.removeLast() }
                rankedByDestination[destination.id] = best
            } else if best.count < perDestinationPhotoLimit {
                best.append(ranked)
                rankedByDestination[destination.id] = best
            }
        }
        let allDestinations = destinationByID.values.sorted { $0.id < $1.id }
        guard allDestinations.count >= 2 else { return [] }

        var rng = TravelGameRNG(seed: seed ^ 0x5748_4552_4557_4153)
        let destinationIDs = rankedByDestination.keys.sorted()
        var candidates: [PhotoSearchRecord] = []
        for offset in 0..<catalogLimit {
            for id in destinationIDs {
                guard candidates.count < catalogLimit,
                      let best = rankedByDestination[id], offset < best.count else { continue }
                candidates.append(best[offset].record)
            }
            if candidates.count == catalogLimit { break }
        }

        return candidates.prefix(catalogLimit).compactMap { record in
            guard let answer = destination(for: record) else { return nil }
            var distractors = allDestinations.filter { $0.id != answer.id }
            distractors.shuffle(using: &rng)
            var options = [answer] + distractors.prefix(5)
            options.shuffle(using: &rng)
            let trip = matchingTrip(for: record, in: trips)
            let distance = home.map {
                CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(
                    from: CLLocation(latitude: record.meta.lat, longitude: record.meta.lon)
                ) / 1_000
            }
            return WhereWasThisRound(
                id: record.id, assetID: record.id, answer: answer, options: options,
                date: record.meta.date, tripTitle: trip?.title, camera: record.meta.device,
                altitudeMeters: record.meta.altitude, distanceFromHomeKilometers: distance
            )
        }
    }

    private static func timelinePuzzles(
        records: [PhotoSearchRecord], trips: [TravelGameTripSnapshot], seed: UInt64
    ) -> [TripTimelinePuzzle] {
        var groups: [(id: String, title: String, records: [PhotoSearchRecord])] = []

        // User-saved trips lead. Require location agreement as well as a date range so a broad
        // overlapping trip cannot absorb unrelated photos from the same month.
        for trip in trips.sorted(by: { ($0.isSaved ? 0 : 1, $0.start) < ($1.isSaved ? 0 : 1, $1.start) }) {
            let matches = records.filter { record in
                guard let date = record.meta.date, date >= trip.start, date <= trip.end else { return false }
                let destinationMatch = record.city.map(trip.destinationNames.contains) ?? false
                let countryMatch = record.country.map(trip.countryNames.contains) ?? false
                return destinationMatch || countryMatch
            }
            if matches.count >= 3 { groups.append((trip.id, trip.title, matches)) }
        }

        // Fill gaps with the same private, metadata-only inferred trips Photo Explorer already uses.
        for inferred in PhotoSmartCollectionEngine.inferredTripGroups(records) {
            let collection = inferred.collection
            groups.append((
                collection.id, "\(collection.title) • \(collection.subtitle)", inferred.records
            ))
        }

        var seenRecordSets = Set<String>()
        var puzzles: [TripTimelinePuzzle] = []
        for group in groups {
            if puzzles.count == catalogLimit { break }
            let ordered = group.records.sorted {
                let lhs = $0.meta.date ?? .distantPast
                let rhs = $1.meta.date ?? .distantPast
                return lhs == rhs ? $0.id < $1.id : lhs < rhs
            }
            let selected = evenlySpaced(ordered, limit: 5)
            guard selected.count >= 3 else { continue }
            let recordSet = selected.map(\.id).sorted().joined(separator: "|")
            guard seenRecordSets.insert(recordSet).inserted else { continue }

            let cards = selected.compactMap { record -> TripTimelineCard? in
                guard let date = record.meta.date else { return nil }
                return TripTimelineCard(
                    id: record.id, assetID: record.id,
                    destination: record.city ?? record.country ?? record.primaryLocation,
                    date: date
                )
            }
            guard cards.count >= 3 else { continue }
            var rng = TravelGameRNG(seed: seed ^ stableRank(group.id, seed: seed))
            var shuffled = cards
            shuffled.shuffle(using: &rng)
            if shuffled.map(\.id) == cards.map(\.id) {
                shuffled.append(shuffled.removeFirst())
            }
            let distinctRoute = cards.reduce(into: [String]()) { route, card in
                if route.last != card.destination { route.append(card.destination) }
            }
            let first = cards[0].date
            let last = cards[cards.count - 1].date
            let dateRange = first == last
                ? first.formatted(.dateTime.month(.abbreviated).day().year())
                : "\(first.formatted(.dateTime.month(.abbreviated).day())) – \(last.formatted(.dateTime.month(.abbreviated).day().year()))"
            puzzles.append(TripTimelinePuzzle(
                id: group.id, title: group.title, dateRange: dateRange,
                route: distinctRoute.joined(separator: " → "), cards: cards,
                shuffledCards: shuffled
            ))
        }
        return puzzles
    }

    private static func matchingTrip(
        for record: PhotoSearchRecord, in trips: [TravelGameTripSnapshot]
    ) -> TravelGameTripSnapshot? {
        guard let date = record.meta.date else { return nil }
        return trips.filter { trip in
            guard date >= trip.start, date <= trip.end else { return false }
            return record.city.map(trip.destinationNames.contains) == true
                || record.country.map(trip.countryNames.contains) == true
        }
        .sorted { lhs, rhs in
            if lhs.isSaved != rhs.isSaved { return lhs.isSaved }
            return lhs.end.timeIntervalSince(lhs.start) < rhs.end.timeIntervalSince(rhs.start)
        }
        .first
    }

    private static func destination(for record: PhotoSearchRecord) -> TravelGameDestination? {
        if let city = record.city, !city.isEmpty {
            return TravelGameDestination(
                id: "city:\(fold(city))|\(fold(record.country ?? ""))",
                title: city, subtitle: record.country
            )
        }
        guard let country = record.country, !country.isEmpty else { return nil }
        return TravelGameDestination(id: "country:\(fold(country))", title: country, subtitle: nil)
    }

    fileprivate static func evenlySpaced<T>(_ values: [T], limit: Int) -> [T] {
        guard values.count > limit else { return values }
        return (0..<limit).map { index in
            values[index * (values.count - 1) / (limit - 1)]
        }
    }

    private static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
    }

    fileprivate static func stableRank(_ value: String, seed: UInt64) -> UInt64 {
        value.utf8.reduce(1_469_598_103_934_665_603 ^ seed) {
            ($0 ^ UInt64($1)) &* 1_099_511_628_211
        }
    }
}

private nonisolated struct TravelGameRankedRecord: Sendable {
    let rank: UInt64
    let record: PhotoSearchRecord
}

private nonisolated struct TravelGameRNG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9e37_79b9_7f4a_7c15 : seed }
    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }
}

nonisolated enum TravelGameScoreStore {
    enum Comparison: Equatable, Sendable { case newBest, matchedBest, none }

    struct RecordResult: Equatable, Sendable {
        var score: Score
        var comparison: Comparison
    }
    struct Score: Equatable, Sendable {
        var bestPoints: Int
        var bestTotal: Int
        var playCount: Int
        var difficulty: TravelGameDifficulty = .medium
        var bestPercent: Int { bestTotal > 0 ? Int((Double(bestPoints) / Double(bestTotal) * 100).rounded()) : 0 }
        var adjustedScore: Int { difficulty.adjustedScore(points: bestPoints, total: bestTotal) }
    }

    private static func prefix(_ kind: TravelGameKind) -> String { "travelGames.\(kind.rawValue)" }

    private static func difficultyPrefix(_ kind: TravelGameKind, _ difficulty: TravelGameDifficulty) -> String {
        "\(prefix(kind)).scores.\(difficulty.rawValue)"
    }

    static func score(for kind: TravelGameKind, defaults: UserDefaults = .standard) -> Score {
        let scores = TravelGameDifficulty.allCases.map { score(for: kind, difficulty: $0, defaults: defaults) }
        let best = scores.filter { $0.bestTotal > 0 }.max { lhs, rhs in
            if lhs.adjustedScore != rhs.adjustedScore { return lhs.adjustedScore < rhs.adjustedScore }
            if lhs.bestPercent != rhs.bestPercent { return lhs.bestPercent < rhs.bestPercent }
            return lhs.bestTotal < rhs.bestTotal
        } ?? Score(bestPoints: 0, bestTotal: 0, playCount: 0)
        let allKey = prefix(kind) + ".scorePlayCount"
        let totalPlays = defaults.object(forKey: allKey) == nil
            ? max(0, defaults.integer(forKey: prefix(kind) + ".playCount"))
            : max(0, defaults.integer(forKey: allKey))
        return Score(bestPoints: best.bestPoints, bestTotal: best.bestTotal,
                     playCount: totalPlays, difficulty: best.difficulty)
    }

    static func score(
        for kind: TravelGameKind, difficulty: TravelGameDifficulty,
        defaults: UserDefaults = .standard
    ) -> Score {
        let key = difficultyPrefix(kind, difficulty)
        let hasNewScore = defaults.object(forKey: key + ".bestTotal") != nil
        let points: Int
        let total: Int
        let plays: Int
        if difficulty == .medium && !hasNewScore {
            let legacy = prefix(kind)
            points = max(0, defaults.integer(forKey: legacy + ".bestPoints"))
            total = max(0, defaults.integer(forKey: legacy + ".bestTotal"))
            plays = max(0, defaults.integer(forKey: legacy + ".playCount"))
        } else {
            points = max(0, defaults.integer(forKey: key + ".bestPoints"))
            total = max(0, defaults.integer(forKey: key + ".bestTotal"))
            plays = max(0, defaults.integer(forKey: key + ".playCount"))
        }
        return Score(bestPoints: min(points, total), bestTotal: total,
                     playCount: plays, difficulty: difficulty)
    }

    @discardableResult
    static func record(
        kind: TravelGameKind, points: Int, total: Int,
        difficulty: TravelGameDifficulty = .medium,
        defaults: UserDefaults = .standard
    ) -> Score {
        guard total > 0 else { return score(for: kind, defaults: defaults) }
        let key = difficultyPrefix(kind, difficulty)
        let oldDifficulty = score(for: kind, difficulty: difficulty, defaults: defaults)
        let clamped = min(max(0, points), total)
        let newPercent = Double(clamped) / Double(total)
        let oldPercent = oldDifficulty.bestTotal > 0
            ? Double(oldDifficulty.bestPoints) / Double(oldDifficulty.bestTotal) : -1
        if newPercent > oldPercent || (newPercent == oldPercent && total > oldDifficulty.bestTotal) {
            defaults.set(clamped, forKey: key + ".bestPoints")
            defaults.set(total, forKey: key + ".bestTotal")
        } else if defaults.object(forKey: key + ".bestTotal") == nil {
            // Materialize a legacy Medium record without deleting or changing its original keys.
            defaults.set(oldDifficulty.bestPoints, forKey: key + ".bestPoints")
            defaults.set(oldDifficulty.bestTotal, forKey: key + ".bestTotal")
        }
        defaults.set(oldDifficulty.playCount + 1, forKey: key + ".playCount")
        let allKey = prefix(kind) + ".scorePlayCount"
        let oldTotalPlays = defaults.object(forKey: allKey) == nil
            ? max(0, defaults.integer(forKey: prefix(kind) + ".playCount"))
            : max(0, defaults.integer(forKey: allKey))
        defaults.set(oldTotalPlays + 1, forKey: allKey)
        return score(for: kind, defaults: defaults)
    }

    @discardableResult
    static func recordResult(
        kind: TravelGameKind, points: Int, total: Int,
        difficulty: TravelGameDifficulty = .medium,
        defaults: UserDefaults = .standard
    ) -> RecordResult {
        let old = score(for: kind, defaults: defaults)
        let clamped = min(max(0, points), max(0, total))
        let newAdjusted = difficulty.adjustedScore(points: clamped, total: total)
        let oldAdjusted = old.bestTotal > 0 ? old.adjustedScore : -1
        let comparison: Comparison
        if newAdjusted > oldAdjusted { comparison = .newBest }
        else if old.bestTotal > 0 && newAdjusted == oldAdjusted { comparison = .matchedBest }
        else { comparison = .none }
        return RecordResult(score: record(kind: kind, points: clamped, total: total,
                                          difficulty: difficulty, defaults: defaults),
                            comparison: comparison)
    }

    static func reset(defaults: UserDefaults = .standard) {
        for kind in TravelGameKind.allCases {
            let legacy = prefix(kind)
            for suffix in [".bestPoints", ".bestTotal", ".playCount"] {
                defaults.removeObject(forKey: legacy + suffix)
            }
            defaults.removeObject(forKey: legacy + ".scorePlayCount")
            for difficulty in TravelGameDifficulty.allCases {
                let key = difficultyPrefix(kind, difficulty)
                for suffix in [".bestPoints", ".bestTotal", ".playCount"] {
                    defaults.removeObject(forKey: key + suffix)
                }
            }
        }
    }
}

nonisolated enum TravelGameSessionStore {
    static func length(
        for kind: TravelGameKind, available: Int, defaults: UserDefaults = .standard
    ) -> Int {
        guard available > 0 else { return 0 }
        let stored = defaults.integer(forKey: "travelGames.\(kind.rawValue).sessionLength")
        return min(available, stored > 0 ? min(stored, 20) : min(5, available))
    }

    static func setLength(_ value: Int, for kind: TravelGameKind, defaults: UserDefaults = .standard) {
        defaults.set(min(20, max(1, value)), forKey: "travelGames.\(kind.rawValue).sessionLength")
    }
}

nonisolated enum TravelGameDifficultyStore {
    static func difficulty(
        for kind: TravelGameKind, defaults: UserDefaults = .standard
    ) -> TravelGameDifficulty {
        defaults.string(forKey: "travelGames.\(kind.rawValue).difficulty")
            .flatMap(TravelGameDifficulty.init(rawValue:)) ?? .medium
    }

    static func setDifficulty(
        _ difficulty: TravelGameDifficulty, for kind: TravelGameKind,
        defaults: UserDefaults = .standard
    ) {
        defaults.set(difficulty.rawValue, forKey: "travelGames.\(kind.rawValue).difficulty")
    }
}
