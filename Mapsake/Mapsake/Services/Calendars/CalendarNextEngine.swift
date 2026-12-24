#if !os(tvOS) && !APPCLIP
import Foundation
import OSLog

/// Offline detection only. A place-name mention in an arbitrary title is never sufficient
/// for automatic recording. Ambiguous names remain choices in the no-write preview.
nonisolated enum CalendarNextEngine {
    static func suggestions(events: [CalendarNextEvent], options: CalendarNextOptions,
                            home: [(Double, Double)] = [], now: Date = .now) -> [CalendarNextSuggestion] {
        Log.measure("calendarNext.resolve") {
            let interval = options.interval(now: now)
            var seen = Set<String>()
            var result: [CalendarNextSuggestion] = []
            var resolutionCache: [String: [CalendarNextSuggestion]] = [:]
            for event in events.sorted(by: { $0.source.rawValue < $1.source.rawValue }) {
                if Task.isCancelled { return [] }
                guard !event.cancelled, !event.declined, !event.virtual,
                      event.start >= interval.start, event.start < interval.end,
                      event.end >= event.start, event.end > now,
                      options.includeRecurring || !event.recurring else { continue }
                let resolutionKey = CalendarNextIdentity.digest([event.title, event.location,
                    event.latitude.map(String.init(describing:)) ?? "", event.longitude.map(String.init(describing:)) ?? ""])
                let matches: [CalendarNextSuggestion]
                if let cached = resolutionCache[resolutionKey] {
                    matches = cached.map { .init(event: event, slot: $0.slot, places: $0.places, certain: $0.certain) }
                } else {
                    matches = resolve(event, options: options); resolutionCache[resolutionKey] = matches
                }
                for suggestion in matches {
                    let filtered = suggestion.places.filter { place in
                        guard options.ignoreHome, let lat = place.latitude, let lon = place.longitude else { return true }
                        return !home.contains { distance(lat, lon, $0.0, $0.1) < 50 }
                    }
                    guard !filtered.isEmpty || suggestion.places.isEmpty else { continue }
                    // Never promote an ambiguous match merely because a home filter hid another choice.
                    let value = CalendarNextSuggestion(event: event, slot: suggestion.slot,
                        places: filtered, certain: suggestion.certain && !event.tentative)
                    if seen.insert(value.id).inserted { result.append(value) }
                }
            }
            return result.sorted {
                $0.event.start == $1.event.start ? $0.id < $1.id : $0.event.start < $1.event.start
            }
        }
    }

    static func resolve(_ event: CalendarNextEvent, options: CalendarNextOptions) -> [CalendarNextSuggestion] {
        let gaz = GazetteerService.shared
        // Require an explicit route, not any three-letter English word resembling an IATA code.
        if let route = CalendarEventPlaceSuggestions.airportRoute(in: event.title + " " + event.location) {
            return (options.includeDepartures ? [("departure", route.from), ("arrival", route.to)] : [("arrival", route.to)])
                .map { CalendarNextSuggestion(event: event, slot: $0.0, places: [$0.1], certain: route.certain) }
        }
        if let lat = event.latitude, let lon = event.longitude,
           lat.isFinite, lon.isFinite, (-90...90).contains(lat), (-180...180).contains(lon) {
            if let airport = gaz.nearestAirport(lat: lat, lon: lon, withinKm: 2) {
                return [.init(event: event, slot: "location", places: [airport], certain: false)]
            }
            if let city = gaz.nearestCity(lat: lat, lon: lon), let a = city.latitude, let b = city.longitude,
               distance(lat, lon, a, b) < 20 {
                // A nearby settlement is a useful suggestion, not proof of the intended city.
                return [.init(event: event, slot: "location", places: [city], certain: false)]
            }
        }
        let text = String(event.location.prefix(512)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains("://") else { return [] }
        let components = text.components(separatedBy: CharacterSet(charactersIn: ",;\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let country = components.compactMap { gaz.countryISO2(forName: $0) }.last
        var matches: [GazetteerPlace] = []
        var unresolvedPrefix = false
        // Work from the specific venue toward its city, region, or country. Full addresses that
        // cannot be resolved locally stay in review, rather than sending calendar text to a server.
        for component in components {
            let query = normalized(component)
            let found = gaz.search(component, limit: 40).filter {
                [.airport, .city, .region, .country].contains($0.kind)
                    && (normalized($0.name) == query || normalized(PlaceNameLocalization.name(
                        $0.name, kind: $0.kind, countryISO2: $0.countryISO2, locale: .current)) == query
                        || ($0.kind == .airport && $0.rawID.uppercased() == component.uppercased()))
                    && (country == nil || $0.countryISO2 == country || $0.rawID == country)
            }
            if !found.isEmpty { matches = found; break }
            unresolvedPrefix = true
        }
        var identities = Set<String>()
        matches = matches.filter { identities.insert("\($0.kind.rawValue):\($0.rawID)").inserted }
        if matches.isEmpty || matches.allSatisfy({ $0.kind == .airport }) {
            // Titles can identify a destination while the location names only its departure.
            // These hints remain uncertain and never enter automatic additions.
            let hints = CalendarEventPlaceSuggestions.places(for: event)
            var seen = Set<String>()
            matches = (hints + matches).filter { seen.insert("\($0.kind.rawValue):\($0.rawID)").inserted }
            guard !matches.isEmpty || !text.isEmpty else { return [] }
            return [.init(event: event, slot: "location", places: matches, certain: false)]
        }
        // A flight event often stores only its departure airport as its location. Without an
        // explicit route, ask rather than automatically interpreting that airport as a destination.
        return [.init(event: event, slot: "location", places: matches,
                      certain: matches.count == 1 && matches.first?.kind != .airport
                        && !(unresolvedPrefix && matches.first?.kind != .city))]
    }

    static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func distance(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
        let r = Double.pi / 180
        let h = pow(sin((c - a) * r / 2), 2) + cos(a * r) * cos(c * r) * pow(sin((d - b) * r / 2), 2)
        return 6371 * 2 * asin(sqrt(min(1, max(0, h))))
    }
}
#endif
