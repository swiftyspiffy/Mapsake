import Foundation
import OSLog
import SwiftData

/// Convert itinerary evidence into the same canonical, dated rows used by file review.
/// Grouping lives outside BackupFile. No third-party JSON can restore profile or app settings.
nonisolated enum TripItImport {
    struct Event: Sendable {
        let stop: TripItParser.Stop
        let place: GazetteerPlace?
    }

    struct Group: Identifiable, Sendable {
        let id: UUID
        let title: String
        let notes: String
        let start: Date
        let end: Date
        let stopIDs: [UUID]
        let upcoming: [Event]

        // Dated Next entries also belong to a private itinerary. Match against confirmed
        // rows so a removed country, excluded place or invalid pin can never return as a plan.
        @MainActor func itinerary(including rows: [UUID: BackupService.MarkDTO]) -> TripPlan? {
            let selected = stopIDs.compactMap { rows[$0] }.filter { $0.status == TravelStatus.next.rawValue }
            guard !selected.isEmpty else { return nil }
            let allowed = Set(selected.map { $0.kind + ":" + ($0.gazetteerID ?? "") })
            let events = upcoming.filter { event in
                if let place = event.place { return allowed.contains(place.id) }
                return selected.count == stopIDs.count
            }
            guard let first = events.first?.stop.start else { return nil }
            let calendar = Calendar(identifier: .gregorian)
            let length = calendar.dateComponents([.day], from: first, to: end).day ?? 0
            guard (0..<366).contains(length), events.count <= 1000 else { return nil }
            var plan = TripPlan()
            plan.id = id
            plan.title = String(title.prefix(200))
            plan.firstDay = TripPlanDate(first)
            plan.days = (0...length).map { _ in TripPlanDay() }
            for event in events {
                let item = event.stop
                let index = calendar.dateComponents([.day], from: first, to: item.start).day ?? 0
                guard plan.days.indices.contains(index) else { continue }
                var stop = TripPlanStop()
                stop.kind = item.transport ? .transport : item.lodging ? .accommodation : .other
                stop.title = String((item.detail ?? event.place?.name ?? title).prefix(200))
                stop.place = event.place
                stop.latitude = item.location.latitude
                stop.longitude = item.location.longitude
                stop.minuteOfDay = item.minute
                plan.days[index].stops.append(stop)
            }
            return plan.isValid ? plan : nil
        }

        @MainActor func saved(including ids: Set<UUID>) -> SavedTrip? {
            let stops = stopIDs.filter(ids.contains)
            guard !stops.isEmpty else { return nil }
            // Don't keep itinerary text about countries the user removed in review.
            return SavedTrip(id: id, stopIDs: stops, title: title,
                             notes: stops.count == stopIDs.count ? notes : "",
                             startDate: start, endDate: end, independentDates: true)
        }
    }

    struct Report: Sendable {
        var groups: [Group] = []
        var skipped = 0
        var unmatched = 0
    }

    static func read(_ url: URL, now: Date = .now) -> BackupService.ParsedImportDocument? {
        guard url.isFileURL, let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return document(data, now: now)
    }

    static func document(_ data: Data, now: Date = .now) -> BackupService.ParsedImportDocument? {
        Log.measure("parse.tripit") {
            guard let export = TripItParser.parse(data) else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            let today = calendar.startOfDay(for: now)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = "yyyy-MM-dd"
            var report = Report(skipped: export.skipped)
            var marks: [BackupService.MarkDTO] = []
            var seen = Set<UUID>()
            let memo = ImportEngine.ResolveMemo()
            let exclusions = RecordSettings.blacklist
            for trip in export.journeys {
                guard !Task.isCancelled else { return nil }
                var visited: [InferredPlace] = [], planned: [InferredPlace] = []
                var upcoming: [Event] = []
                var notes: [String] = []
                var unique = Set<String>()
                let primary = trip.stops.first.flatMap { $0.detail == nil ? $0.location : nil }
                let context = primary.flatMap { resolve($0) }
                for stop in trip.stops.sorted(by: { $0.start < $1.start }) {
                    if let detail = stop.detail, !detail.isEmpty {
                        let label = formatter.string(from: stop.start) + "  " + detail
                        if unique.insert(label).inserted { notes.append(label) }
                    }
                    guard !stop.location.isEmpty else {
                        if stop.start > today { upcoming.append(Event(stop: stop, place: nil)) }
                        report.unmatched += 1
                        continue
                    }
                    let match = resolve(stop.location, primary: context)
                    let hasPoint = stop.location.latitude != nil && stop.location.longitude != nil
                    guard match != nil || hasPoint else { report.unmatched += 1; continue }
                    let lat = match?.latitude ?? stop.location.latitude ?? 0
                    let lon = match?.longitude ?? stop.location.longitude ?? 0
                    let future = stop.start > today
                    let end = future ? stop.end : min(stop.end, today)
                    var days: [Date] = []
                    if !future {
                        let count = calendar.dateComponents([.day], from: stop.start, to: end).day ?? 0
                        // A corrupt range spanning decades should never allocate decades of evidence.
                        days = count <= 366 ? (0...max(0, count)).compactMap {
                            calendar.date(byAdding: .day, value: $0, to: stop.start)
                        } : [stop.start]
                    }
                    let place = InferredPlace(name: match?.name ?? "", subtitle: "", kind: match?.kind ?? .city,
                                              countryISO2: match?.countryISO2, lat: lat, lon: lon,
                                              geoKey: ImportModel.geoKey(lat, lon), photoCount: 0,
                                              firstDate: stop.start, lastDate: end,
                                              gazetteerID: match?.rawID, days: days)
                    if future {
                        planned.append(place)
                        upcoming.append(Event(stop: stop, place: match))
                    } else { visited.append(place) }
                }
                var rows: [BackupService.MarkDTO] = []
                for (status, places) in [(TravelStatus.visited, visited), (.next, planned)] where !places.isEmpty {
                    let locales = ImportEngine.resolve(places, memo: memo, exclusions: exclusions, inferNearbyPlaces: false)
                    for locale in locales {
                        var row = BackupService.MarkDTO(row: status.rawValue, kind: locale.kind.rawValue,
                            name: locale.name, subtitle: nil, countryISO2: locale.countryISO2,
                            regionCode: locale.regionCode, continentCode: locale.continentCode,
                            latitude: locale.lat, longitude: locale.lon, startDate: locale.firstDate,
                            endDate: locale.lastDate, note: nil)
                        row.gazetteerID = locale.gazetteerID
                        row.presenceDays = locale.days.isEmpty ? nil : locale.days.sorted()
                        rows.append(row)
                    }
                }
                guard !rows.isEmpty else { report.skipped += 1; continue }
                rows.sort { ($0.startDate ?? .distantPast, $0.kind, $0.name) < ($1.startDate ?? .distantPast, $1.kind, $1.name) }
                let fallback = [trip.title, formatter.string(from: trip.start), formatter.string(from: trip.end),
                                rows.compactMap(\.gazetteerID).sorted().joined(separator: ",")]
                let id = CalendarNextIdentity.uuid("tripit:" + (trip.key ?? CalendarNextIdentity.digest(fallback)))
                guard seen.insert(id).inserted else { report.skipped += 1; continue }
                let title = trip.title.isEmpty ? (rows.first?.name ?? "TripIt") : trip.title
                report.groups.append(Group(id: id, title: title, notes: String(notes.joined(separator: "\n").prefix(8_000)),
                                            start: trip.start, end: trip.end, stopIDs: rows.map(\.id), upcoming: upcoming))
                marks.append(contentsOf: rows)
            }
            Log.imports.info("TripIt: \(report.groups.count) groups, \(marks.count) places, \(report.unmatched) unmatched")
            return BackupService.ParsedImportDocument(marks: marks, backup: nil, tripIt: report)
        }
    }

    @MainActor static func saveGroups(_ tripItGroups: [Group], rows: [BackupService.MarkDTO],
                                      context: ModelContext, store: SavedTripStore) throws {
        let selected = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let past = Set(rows.filter { $0.status == TravelStatus.visited.rawValue }.map(\.id))
        let groups = tripItGroups.compactMap { group -> SavedTrip? in
            guard var trip = group.saved(including: past) else { return nil }
            if let end = trip.endDate { trip.endDate = min(end, Calendar.current.startOfDay(for: .now)) }
            return trip
        }
        if !groups.isEmpty {
            let allMarks = try context.fetch(FetchDescriptor<PlaceMark>())
            let restored = BackupService.resolvedTripMembership(groups, source: rows, existing: allMarks)
            try store.merge(restored)
        }
        let plans = tripItGroups.compactMap { $0.itinerary(including: selected) }
        guard !plans.isEmpty else { return }
        // A previous edit or deletion always wins. The expected revision also guards a sync race.
        var existing = Set(try context.fetch(FetchDescriptor<SyncedConfigurationRecord>()).map(\.key))
        for plan in plans where existing.insert(TripPlanStore.key(plan.id)).inserted {
            try TripPlanStore.save(plan, container: context.container, expected: PersonalizationRevision(nil))
        }
    }

    private static func resolve(_ location: TripItParser.Location, primary: GazetteerPlace? = nil) -> GazetteerPlace? {
        let gaz = GazetteerService.shared
        if let code = location.airport, let airport = code.count == 4 ? gaz.airport(icao: code) : gaz.airport(iata: code) {
            return airport
        }
        let iso = BackupService.normalizedCountryCode(location.country, gazetteer: gaz)
        if let lat = location.latitude, let lon = location.longitude {
            // Use coordinates when ambiguous city names would otherwise pick a larger namesake.
            if let iso { return gaz.nearestCity(lat: lat, lon: lon, inCountry: iso) }
            return nil
        }
        if let city = location.city, !city.isEmpty {
            if let primary, primary.kind == .city, primary.name.compare(city, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame,
               iso == nil || iso == primary.countryISO2 { return primary }
            let region = location.region?.uppercased()
            if let iso, let direct = gaz.cityNamed(city, inCountry: iso),
               region.map({ direct.regionCode == "\(iso).\($0)" }) ?? true { return direct }
            let matches = gaz.search(city, limit: 80).filter {
                $0.kind == .city && $0.name.compare(city, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            }
            // TripIt display locations may end in either a state or a country ("San Francisco, CA").
            if let suffix = region ?? location.country?.uppercased(),
               (region == nil || iso == "US" || iso == nil),
               let us = matches.first(where: { $0.regionCode == "US." + suffix }) { return us }
            let candidates = matches.filter { iso == nil || iso == $0.countryISO2 }
            if candidates.count == 1 { return candidates[0] }
            if iso == nil, let code = gaz.countryISO2(forName: city) { return gaz.country(iso2: code) }
        }
        return iso.flatMap { gaz.country(iso2: $0) }
    }
}
