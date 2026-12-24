//
//  PhotoExplorerIntelligence.swift
//  Mapsake
//
//  Lightweight, private intelligence for Photo Explorer. Natural-language parsing and smart
//  collections run entirely over the persisted metadata index. No photo pixels or queries leave
//  the device, and every collection can be regenerated.
//

import Foundation

nonisolated struct PhotoNaturalLanguageQuery: Sendable {
    enum RelativeDate: Sendable { case thisYear, previousYear }

    var textTokens: [String] = []
    var favoritesOnly = false
    var notesOnly = false
    var screenshotsOnly = false
    var editedOnly = false
    var minimumRating: Int?
    var minimumAltitudeMeters: Double?
    var maximumAltitudeMeters: Double?
    var minimumSpeedMetersPerSecond: Double?
    var maximumSpeedMetersPerSecond: Double?
    var relativeDate: RelativeDate?
    var absoluteYear: Int?
    var source: PhotoSearchSource?

    static func parse(_ rawQuery: String) -> PhotoNaturalLanguageQuery {
        var result = PhotoNaturalLanguageQuery()
        var working = folded(rawQuery)

        let favoritePattern = #"\b(favou?rites?|featured|favoriten|favoritas?|favoritos?|favoris|preferite?|preferiti|избранн(?:ые|ое)|обрані|suosik(?:ki|it|keja)|любими(?:те)?)\b"#
        let favoritePhrases = ["お気に入り", "즐겨찾기", "已收藏", "收藏"]
        if working.range(of: favoritePattern, options: .regularExpression) != nil ||
            containsAny(favoritePhrases, in: working) {
            result.favoritesOnly = true
            working = replacing(favoritePhrases, in: replacing(favoritePattern, in: working))
        }
        let notesPattern = #"\b(with notes?|noted|mit notizen|notizen|con notas?|notas?|avec notes?|com notas?|con note|note|с заметками|з нотатками|muistiinpano(?:t|ja|illa)|с бележки|бележки)\b"#
        let notePhrases = ["メモ付き", "ノート付き", "메모 포함", "메모가 있는", "带备注", "有备注"]
        if working.range(of: notesPattern, options: .regularExpression) != nil ||
            containsAny(notePhrases, in: working) {
            result.notesOnly = true
            working = replacing(notePhrases, in: replacing(notesPattern, in: working))
        }
        let thisYear = ["this year", "dieses jahr", "este ano", "cette annee", "quest'anno",
                        "quest’anno", "в этом году", "цього року", "今年", "올해",
                        "tana vuonna", "talta vuodelta", "тази година"]
        let previousYear = ["last year", "previous year", "letztes jahr", "el ano pasado",
                            "l'annee derniere", "l’annee derniere", "ano passado",
                            "l'anno scorso", "l’anno scorso", "в прошлом году", "минулого року",
                            "昨年", "去年", "작년", "viime vuonna", "viime vuodelta", "миналата година"]
        if containsAny(thisYear, in: working) {
            result.relativeDate = .thisYear
            working = replacing(thisYear, in: working)
        } else if containsAny(previousYear, in: working) {
            result.relativeDate = .previousYear
            working = replacing(previousYear, in: working)
        }

        let screenshotPattern = #"\b(screenshots?|screen\s*shots?|screencaps?|bildschirmfotos?|capturas? de pantalla|captures? d['’]ecran|capturas? de ecra|schermate|скриншоты|знімки екрана|kuvakaappau(?:s|kset)|nayttokuva(?:t)?|екранн(?:а снимка|и снимки))\b"#
        let screenshotPhrases = ["スクリーンショット", "스크린샷", "截图", "螢幕截圖"]
        if working.range(of: screenshotPattern, options: .regularExpression) != nil ||
            containsAny(screenshotPhrases, in: working) {
            result.screenshotsOnly = true
            working = replacing(screenshotPhrases, in: replacing(screenshotPattern, in: working))
        }
        let editedPattern = #"\b(edited|modified|bearbeitet|editadas?|modificadas?|modifiees?|editees?|modificate?|modificati|отредактированные|відредаговані|muokat(?:tu|ut)|редактирани(?:те)?)\b"#
        let editedPhrases = ["編集済み", "편집됨", "편집한", "已编辑", "已編輯"]
        if working.range(of: editedPattern, options: .regularExpression) != nil ||
            containsAny(editedPhrases, in: working) {
            result.editedOnly = true
            working = replacing(editedPhrases, in: replacing(editedPattern, in: working))
        }
        if working.range(of: #"\bimmich\b"#, options: .regularExpression) != nil {
            result.source = .immich
            working = replacing(#"\bimmich\b"#, in: working)
        } else if working.range(of: #"\b(apple photos|photos app|apple fotos)\b"#,
                                options: .regularExpression) != nil {
            result.source = .photos
            working = replacing(#"\b(apple photos|photos app|apple fotos)\b"#, in: working)
        }
        if let match = firstMatch(#"\b(?:(?:at least|mindestens|al menos|au moins|pelo menos|vahintaan|поне)\s+)?([1-5])\s*(?:stars?|star rating|sterne?|estrellas?|etoiles?|estrelas?|tahti|tahtea|звезд(?:а|и))\b"#, in: working),
           let rating = Int(match.values[0]) {
            result.minimumRating = rating
            working = replacing(match.range, in: working)
        } else if let match = firstMatch(#"([1-5])\s*(?:つ星|점|星)"#, in: working),
                  let rating = Int(match.values[0]) {
            result.minimumRating = rating
            working = replacing(match.range, in: working)
        }

        consumeMeasurement(
            pattern: #"\b(above|over|higher than|at least|uber|über|mindestens|mas de|al menos|plus de|au moins|acima de|pelo menos|below|under|less than|up to|unter|hochstens|höchstens|menos de|hasta|moins de|jusqu'a|jusqu’à|abaixo de|ate|até)\s+([0-9]+(?:[\.,][0-9]+)?)\s*(meters?|metres?|meter|metros?|m|feet|foot|ft|fuss|fuß|pies|pieds|pes|pés)\b"#,
            in: &working
        ) { comparison, value, unit in
            let feetUnits: Set<String> = ["feet", "foot", "ft", "fuss", "fuß", "pies", "pieds", "pes", "pés"]
            let meters = feetUnits.contains(unit) ? value / 3.28084 : value
            if isLowerBound(comparison) { result.minimumAltitudeMeters = meters }
            else { result.maximumAltitudeMeters = meters }
        }
        consumeMeasurement(
            pattern: #"\b(above|over|faster than|at least|uber|über|mindestens|mas de|al menos|plus de|au moins|acima de|pelo menos|below|under|slower than|less than|up to|unter|hochstens|höchstens|menos de|hasta|moins de|jusqu'a|jusqu’à|abaixo de|ate|até)\s+([0-9]+(?:[\.,][0-9]+)?)\s*(km/h|kph|mph|meters per second|metres per second|meter pro sekunde|metros por segundo|metres par seconde|m/s)\b"#,
            in: &working
        ) { comparison, value, unit in
            let metersPerSecond: Double
            if unit == "mph" { metersPerSecond = value / 2.23694 }
            else if unit == "km/h" || unit == "kph" { metersPerSecond = value / 3.6 }
            else { metersPerSecond = value }
            if isLowerBound(comparison) { result.minimumSpeedMetersPerSecond = metersPerSecond }
            else { result.maximumSpeedMetersPerSecond = metersPerSecond }
        }

        // Parse a remaining four-digit number as a year only after consuming altitude and speed.
        if let yearMatch = firstMatch(#"\b((?:19|20)\d{2})\b"#, in: working),
           let year = Int(yearMatch.values[0]), year <= Calendar.current.component(.year, from: .now) + 1 {
            result.absoluteYear = year
            working = replacing(yearMatch.range, in: working)
        }

        let stopWords: Set<String> = [
            "a", "all", "an", "and", "at", "by", "find", "for", "from", "images", "in",
            "me", "my", "of", "on", "photo", "photos", "picture", "pictures", "please", "show",
            "shot", "taken", "that", "the", "using", "with", "tag", "tagged",
            "aus", "im", "im jahr", "jahr", "zeige", "mir", "fotos", "bilder", "von", "mit",
            "de", "del", "en", "fotos", "imagenes", "muestra", "mis", "tomadas",
            "d", "des", "du", "en", "photos", "images", "montre", "prises",
            "da", "do", "das", "dos", "em", "fotos", "imagens", "mostre", "minhas",
            "da", "delle", "di", "foto", "immagini", "mostra", "mie", "con",
            "в", "из", "мои", "покажи", "фото", "фотографии", "с",
            "з", "мої", "покажи", "фото", "світлини",
            "nayta", "kuvat", "kuvia", "valokuvat", "valokuvia", "minun", "joissa",
            "снимки", "снимките", "моите", "през",
        ]
        working = replacing(
            ["写真", "画像", "見せて", "사진", "이미지", "보여줘",
             "照片", "图片", "相片", "显示", "顯示"], in: working)
        working = replacing(
            ["の ", "を ", " の", " を", "의 ", " 의", "的 ", " 的"], in: working)
        result.textTokens = working
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && !stopWords.contains($0) }
        return result
    }

    func matches(_ record: PhotoSearchRecord, calendar: Calendar, now: Date) -> Bool {
        if favoritesOnly && !record.isFavorite { return false }
        if notesOnly && !record.hasSearchableNote { return false }
        if screenshotsOnly && !record.meta.screenshot { return false }
        if editedOnly && !record.meta.edited { return false }
        if let minimumRating, record.rating < minimumRating { return false }
        if let minimumAltitudeMeters,
           record.meta.altitude.map({ $0 >= minimumAltitudeMeters }) != true { return false }
        if let maximumAltitudeMeters,
           record.meta.altitude.map({ $0 <= maximumAltitudeMeters }) != true { return false }
        if let minimumSpeedMetersPerSecond,
           record.meta.speed.map({ $0 >= minimumSpeedMetersPerSecond }) != true { return false }
        if let maximumSpeedMetersPerSecond,
           record.meta.speed.map({ $0 <= maximumSpeedMetersPerSecond }) != true { return false }
        if let relativeDate {
            guard let date = record.meta.date else { return false }
            let currentYear = calendar.component(.year, from: now)
            let wanted = relativeDate == .thisYear ? currentYear : currentYear - 1
            if calendar.component(.year, from: date) != wanted { return false }
        }
        if let absoluteYear {
            guard let date = record.meta.date,
                  calendar.component(.year, from: date) == absoluteYear else { return false }
        }
        if let source {
            switch source {
            case .all: break
            case .photos: if record.isImmich { return false }
            case .immich: if !record.isImmich { return false }
            }
        }
        return true
    }

    private struct RegexMatch {
        var range: NSRange
        var values: [String]
    }

    private static func consumeMeasurement(
        pattern: String, in text: inout String,
        apply: (_ comparison: String, _ value: Double, _ unit: String) -> Void
    ) {
        guard let match = firstMatch(pattern, in: text), match.values.count == 3,
              let value = Double(match.values[1].replacingOccurrences(of: ",", with: ".")) else { return }
        apply(match.values[0], value, match.values[2])
        text = replacing(match.range, in: text)
    }

    private static func isLowerBound(_ comparison: String) -> Bool {
        ["above", "over", "higher than", "faster than", "at least", "uber", "über", "mindestens",
         "mas de", "al menos", "plus de", "au moins", "acima de", "pelo menos"].contains(comparison)
    }

    private static func firstMatch(_ pattern: String, in text: String) -> RegexMatch? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        let values = (1..<match.numberOfRanges).compactMap { index -> String? in
            guard let range = Range(match.range(at: index), in: text) else { return nil }
            return String(text[range])
        }
        return RegexMatch(range: match.range, values: values)
    }

    private static func replacing(_ pattern: String, in text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                              withTemplate: " ")
    }

    private static func replacing(_ range: NSRange, in text: String) -> String {
        guard let range = Range(range, in: text) else { return text }
        var copy = text
        copy.replaceSubrange(range, with: " ")
        return copy
    }

    private static func containsAny(_ phrases: [String], in text: String) -> Bool {
        phrases.contains { text.contains($0) }
    }

    private static func replacing(_ phrases: [String], in text: String) -> String {
        phrases.reduce(text) { $0.replacingOccurrences(of: $1, with: " ") }
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
    }
}

nonisolated enum PhotoSmartCollectionKind: String, Codable, Sendable {
    case trip, country, city, camera, year

    var icon: String {
        switch self {
        case .trip: "suitcase.rolling.fill"
        case .country: "globe.americas.fill"
        case .city: "building.2.fill"
        case .camera: "camera.fill"
        case .year: "calendar"
        }
    }
}

nonisolated struct PhotoSmartCollection: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var kind: PhotoSmartCollectionKind
    var title: String
    var subtitle: String
    var value: String
    var count: Int
    var startDate: Date?
    var endDate: Date?

    func matches(_ record: PhotoSearchRecord) -> Bool {
        switch kind {
        case .trip:
            guard record.country == value, let date = record.meta.date,
                  let startDate, let endDate else { return false }
            return date >= startDate && date <= endDate
        case .country: return record.country == value
        case .city: return record.city == value
        case .camera: return (record.meta.device ?? PhotoMeta.unknownDevice) == value
        case .year:
            guard let date = record.meta.date else { return false }
            return Calendar.current.component(.year, from: date) == Int(value)
        }
    }
}

/// One inferred trip plus its already-grouped records. Reusing the group prevents consumers from
/// rescanning an entire large photo library once for every inferred trip.
nonisolated struct PhotoInferredTripGroup: Sendable {
    let collection: PhotoSmartCollection
    let records: [PhotoSearchRecord]
}

nonisolated enum PhotoSmartCollectionEngine {
    static func build(_ records: [PhotoSearchRecord]) -> [PhotoSmartCollection] {
        var collections: [PhotoSmartCollection] = []
        collections.append(contentsOf: grouped(records, kind: .country, value: { $0.country }, minimum: 1))
        collections.append(contentsOf: grouped(records, kind: .city, value: { $0.city }, minimum: 3))
        collections.append(contentsOf: grouped(records, kind: .camera,
                                                value: { $0.meta.device ?? PhotoMeta.unknownDevice },
                                                minimum: 1))
        collections.append(contentsOf: grouped(records, kind: .year, value: {
            $0.meta.date.map { String(Calendar.current.component(.year, from: $0)) }
        }, minimum: 1))
        collections.append(contentsOf: trips(records))
        return collections.sorted {
            if $0.kind == .trip && $1.kind != .trip { return true }
            if $1.kind == .trip && $0.kind != .trip { return false }
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    private static func grouped(
        _ records: [PhotoSearchRecord], kind: PhotoSmartCollectionKind,
        value: (PhotoSearchRecord) -> String?, minimum: Int
    ) -> [PhotoSmartCollection] {
        var groups: [String: (count: Int, first: Date?, last: Date?)] = [:]
        for record in records {
            guard let name = value(record), !name.isEmpty else { continue }
            var group = groups[name] ?? (0, nil, nil)
            group.count += 1
            if let date = record.meta.date {
                group.first = min(group.first ?? date, date)
                group.last = max(group.last ?? date, date)
            }
            groups[name] = group
        }
        return groups.compactMap { name, group in
            guard group.count >= minimum else { return nil }
            let subtitle: String
            switch kind {
            case .country: subtitle = String(localized: "Country collection")
            case .city: subtitle = String(localized: "City collection")
            case .camera: subtitle = String(localized: "Camera collection")
            case .year: subtitle = String(localized: "Year collection")
            case .trip: subtitle = String(localized: "Trip")
            }
            return PhotoSmartCollection(id: "\(kind.rawValue):\(name)", kind: kind, title: name,
                                        subtitle: subtitle, value: name, count: group.count,
                                        startDate: group.first, endDate: group.last)
        }
    }

    /// A trip is a run of photos in one country with no gap longer than fourteen days. Repeated
    /// visits become separate collections, while a normal multi-day trip stays together.
    static func inferredTripGroups(_ records: [PhotoSearchRecord]) -> [PhotoInferredTripGroup] {
        let dated = records.compactMap { record -> (country: String, date: Date, record: PhotoSearchRecord)? in
            guard record.country != nil, let date = record.meta.date else { return nil }
            return (record.country ?? "", date, record)
        }
        guard !dated.isEmpty else { return [] }
        let maximumGap: TimeInterval = 14 * 24 * 60 * 60
        var groups: [PhotoInferredTripGroup] = []
        for (country, visits) in Dictionary(grouping: dated, by: \.country) {
            var current: [PhotoSearchRecord] = []
            var lastDate: Date?
            func finishCurrent() {
                guard current.count >= 4,
                      let start = current.first?.meta.date,
                      let end = current.last?.meta.date else { return }
                let collection = PhotoSmartCollection(
                    id: "trip:\(country):\(start.timeIntervalSinceReferenceDate)", kind: .trip,
                    title: country, subtitle: start.formatted(.dateTime.month(.wide).year()),
                    value: country, count: current.count, startDate: start, endDate: end
                )
                groups.append(PhotoInferredTripGroup(collection: collection, records: current))
            }
            for visit in visits.sorted(by: {
                $0.date == $1.date ? $0.record.id < $1.record.id : $0.date < $1.date
            }) {
                if let lastDate, visit.date.timeIntervalSince(lastDate) > maximumGap {
                    finishCurrent()
                    current = []
                }
                current.append(visit.record)
                lastDate = visit.date
            }
            finishCurrent()
        }
        return groups.sorted {
            if $0.collection.count != $1.collection.count {
                return $0.collection.count > $1.collection.count
            }
            let titleOrder = $0.collection.title.localizedCaseInsensitiveCompare($1.collection.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            return ($0.collection.startDate ?? .distantPast) < ($1.collection.startDate ?? .distantPast)
        }
    }

    private static func trips(_ records: [PhotoSearchRecord]) -> [PhotoSmartCollection] {
        let dated = records.compactMap { record -> (country: String, date: Date)? in
            guard let country = record.country, let date = record.meta.date else { return nil }
            return (country, date)
        }
        guard !dated.isEmpty else { return [] }
        let maximumGap: TimeInterval = 14 * 24 * 60 * 60
        var runs: [(country: String, start: Date, end: Date, count: Int)] = []
        for (country, visits) in Dictionary(grouping: dated, by: \.country) {
            var current: (country: String, start: Date, end: Date, count: Int)?
            for visit in visits.sorted(by: { $0.date < $1.date }) {
                if var run = current, visit.date.timeIntervalSince(run.end) <= maximumGap {
                    run.end = visit.date
                    run.count += 1
                    current = run
                } else {
                    if let current { runs.append(current) }
                    current = (country, visit.date, visit.date, 1)
                }
            }
            if let current { runs.append(current) }
        }
        return runs.compactMap { run in
            guard run.count >= 4 else { return nil }
            return PhotoSmartCollection(
                id: "trip:\(run.country):\(run.start.timeIntervalSinceReferenceDate)", kind: .trip,
                title: run.country, subtitle: run.start.formatted(.dateTime.month(.wide).year()),
                value: run.country, count: run.count, startDate: run.start, endDate: run.end
            )
        }
    }
}
