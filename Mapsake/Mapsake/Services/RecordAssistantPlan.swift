// Value-only review plans. Parsing, resolving and editing a review never write travel data.
#if !os(tvOS) && !APPCLIP
import Foundation
import SwiftData
import OSLog

nonisolated struct RecordAssistantRequest: Codable, Equatable, Sendable {
    enum Operation: String, Codable, Sendable { case add, remove, setHome, clearHome }
    enum Kind: String, Codable, Sendable { case place, country, region, city, airport, park, heritage }
    struct TravelDate: Codable, Equatable, Sendable {
        var year: Int
        var month: Int?
        var day: Int?

        func date() throws -> Date {
            guard (1900...2200).contains(year), (1...12).contains(month ?? 1),
                  (1...31).contains(day ?? 1), day == nil || month != nil else {
                throw RecordAssistantError.invalidDate
            }
            let components = DateComponents(year: year, month: month ?? 1, day: day ?? 1)
            let calendar = Calendar.current
            guard let value = calendar.date(from: components),
                  calendar.component(.year, from: value) == year,
                  calendar.component(.month, from: value) == (month ?? 1),
                  calendar.component(.day, from: value) == (day ?? 1) else {
                throw RecordAssistantError.invalidDate
            }
            return value
        }

        var label: String {
            guard let value = try? date() else { return "" }
            if day != nil { return value.formatted(date: .abbreviated, time: .omitted) }
            if month != nil { return value.formatted(.dateTime.month(.wide).year()) }
            return String(year)
        }
    }

    var operation: Operation
    var kind: Kind = .place
    var name: String = ""
    var country: String? = nil
    var region: String? = nil
    var status: TravelStatus = .visited
    var start: TravelDate? = nil
    var end: TravelDate? = nil
}

enum RecordAssistantError: LocalizedError {
    case unavailable(String), empty, tooLarge, invalidDate, changed, conflict, missingProfile
    var errorDescription: String? {
        switch self {
        case .unavailable(let message): message
        case .empty: String(localized: "Name the places you want to change and try again.")
        case .tooLarge: String(localized: "Try a shorter request with no more than 30 places.")
        case .invalidDate: String(localized: "Check the travel dates and review your request again.")
        case .changed: String(localized: "Your data changed after this preview. Review your request again before approving.")
        case .conflict: String(localized: "This request contains conflicting changes. Update it and review again.")
        case .missingProfile: String(localized: "Your profile is unavailable. Close Record and try again.")
        }
    }
}

@MainActor
enum RecordAssistantPlanner {
    struct HomeState: Equatable {
        var id: UUID
        var name: String?
        var subtitle: String?
        var country: String?
        var region: String?
        var latitude: Double?
        var longitude: Double?
        var additionalHomesData: Data?
        init(_ profile: Profile) {
            id = profile.id; name = profile.homeName; subtitle = profile.homeSubtitle
            country = profile.homeCountryISO2; region = profile.homeRegionCode
            latitude = profile.homeLatitude; longitude = profile.homeLongitude
            additionalHomesData = profile.additionalHomesData
        }
        func apply(to profile: Profile) {
            profile.homeName = name; profile.homeSubtitle = subtitle
            profile.homeCountryISO2 = country; profile.homeRegionCode = region
            profile.homeLatitude = latitude; profile.homeLongitude = longitude
            // Secondary homes and sharing preferences are independent of the primary home.
        }
    }

    struct Snapshot {
        let rows: [BackupService.MarkDTO]
        let home: HomeState?
        let trips: [SavedTrip]
        let blacklist: [String: String]
    }

    struct Resolution: Identifiable {
        let id: Int
        let request: RecordAssistantRequest
        let candidates: [GazetteerPlace]
        var selectedID: String?
        var place: GazetteerPlace? { candidates.first { $0.id == selectedID } }
        var needsChoice: Bool { request.operation != .clearHome && place == nil }
    }

    struct Change: Identifiable {
        enum Action: Equatable { case add, remove }
        let action: Action
        var row: BackupService.MarkDTO
        var automatic: Bool
        var id: UUID { row.id }
    }

    struct Plan {
        let id = UUID()
        let snapshot: Snapshot
        let changes: [Change]
        let homeAfter: HomeState?
        let changesHome: Bool
        let blacklistAfter: [String: String]
        var hasChanges: Bool { !changes.isEmpty || changesHome }
        var linkedTripCount: Int {
            let deleted = Set(changes.filter { $0.action == .remove }.map(\.id))
            return snapshot.trips.filter { !deleted.isDisjoint(with: $0.stopIDs) }.count
        }
    }

    static func snapshot(context: ModelContext, profileID: UUID?) throws -> Snapshot {
        let rows = try context.fetch(FetchDescriptor<PlaceMark>()).map(BackupService.MarkDTO.init)
            .sorted { $0.id.uuidString < $1.id.uuidString }
        guard Set(rows.map(\.id)).count == rows.count else { throw RecordAssistantError.changed }
        let profiles = try context.fetch(FetchDescriptor<Profile>()).filter { $0.id == profileID }
        guard profiles.count <= 1 else { throw RecordAssistantError.changed }
        return Snapshot(rows: rows, home: profiles.first.map(HomeState.init),
                        trips: SavedTripStore.shared.trips, blacklist: RecordSettings.blacklist)
    }

    /// The model supplies names, never coordinates or database IDs. Resolve against real catalogs
    /// and saved records; multiple exact matches always require an explicit human selection.
    static func resolve(_ requests: [RecordAssistantRequest], snapshot: Snapshot) throws -> [Resolution] {
        guard !requests.isEmpty else { throw RecordAssistantError.empty }
        guard requests.count <= 30 else { throw RecordAssistantError.tooLarge }
        return Log.measure("recordAssistant.resolve") {
            requests.enumerated().map { index, request in
                if request.operation == .clearHome {
                    return Resolution(id: index, request: request, candidates: [], selectedID: nil)
                }
                let candidates = candidates(for: request, snapshot: snapshot)
                let exact = candidates.filter { exactName(request.name, place: $0) }
                let selected = exact.count == 1 ? exact[0].id : nil
                return Resolution(id: index, request: request, candidates: candidates,
                                  selectedID: selected)
            }
        }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func exactName(_ text: String, place: GazetteerPlace) -> Bool {
        let name = fold(text)
        if name == fold(place.name) || name == fold(place.localizedName) { return true }
        if place.kind == .airport || place.kind == .country || place.kind == .region {
            return name == fold(place.rawID)
        }
        return false
    }

    private static func matchesKind(_ place: GazetteerPlace, _ kind: RecordAssistantRequest.Kind) -> Bool {
        switch kind {
        case .place: [.country, .region, .city, .airport].contains(place.kind)
        case .country: place.kind == .country
        case .region: place.kind == .region
        case .city: place.kind == .city
        case .airport: place.kind == .airport
        case .park, .heritage: place.kind == .custom && place.rawID.hasPrefix("destination:")
        }
    }

    private static func candidates(for request: RecordAssistantRequest, snapshot: Snapshot) -> [GazetteerPlace] {
        let gazetteer = GazetteerService.shared
        let name = request.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 160 else { return [] }
        // An invalid qualifier must never be dropped, which could target a different country.
        let iso: String?
        if let qualifier = request.country, !qualifier.isEmpty {
            iso = gazetteer.countryISO2(forName: qualifier)
                ?? gazetteer.country(iso2: qualifier)?.countryISO2
            guard iso != nil else { return [] }
        } else { iso = nil }
        var all: [GazetteerPlace] = []
        if request.kind == .park || request.kind == .heritage || request.kind == .place {
            all += FeaturedDestinationCatalog.destinations.filter {
                (request.kind == .place
                 || (request.kind == .park && $0.kind == .nationalPark)
                 || (request.kind == .heritage && $0.kind == .worldHeritage))
                && fold($0.name).contains(fold(name))
            }.map(\.place)
        }
        all += gazetteer.search(name, limit: 120)
        if let iso, let city = gazetteer.cityNamed(name, inCountry: iso) { all.append(city) }
        if request.kind == .country || request.kind == .place,
           let code = gazetteer.countryISO2(forName: name), let country = gazetteer.country(iso2: code) {
            all.append(country)
        }
        if request.kind == .airport || request.kind == .place {
            if let airport = gazetteer.airport(iata: name) ?? gazetteer.airport(icao: name) { all.append(airport) }
        }
        if request.operation == .remove {
            all += snapshot.rows.filter { $0.status == request.status.rawValue }.map { GazetteerPlace(from: $0.makeMark()) }
                .filter { exactName(name, place: $0) }
        }
        var seen = Set<String>()
        return all.filter { place in
            guard (matchesKind(place, request.kind)
                   || (request.kind == .place && place.rawID.hasPrefix("destination:"))),
                  iso == nil || place.countryISO2.map(normalizedISO2(_:)) == iso.map(normalizedISO2(_:)),
                  seen.insert(place.id).inserted else { return false }
            if request.operation == .setHome && ![.city, .region, .country].contains(place.kind) { return false }
            if let region = request.region, !region.isEmpty {
                let code = place.regionCode ?? (place.kind == .region ? place.rawID : "")
                guard let resolved = gazetteer.region(code: code),
                      fold(region) == fold(code) || fold(region) == fold(resolved.name)
                        || fold(region) == fold(resolved.localizedName) else { return false }
            }
            return true
        }.sorted {
            let a = exactName(name, place: $0), b = exactName(name, place: $1)
            return a != b ? a : $0.localizedName.localizedStandardCompare($1.localizedName) == .orderedAscending
        }.prefix(30).map { $0 }
    }

    static func preview(_ resolutions: [Resolution], snapshot: Snapshot, now: Date = .now) throws -> Plan {
        guard !resolutions.isEmpty, !resolutions.contains(where: \.needsChoice) else { throw RecordAssistantError.empty }
        return try Log.measure("recordAssistant.preview") {
            var changes: [Change] = []
            var deleting = Set<UUID>()
            var adding = Set<String>()
            var requestedAdds = Set<String>()
            var homeAfter = snapshot.home
            var homeRequests = 0
            var blacklist = snapshot.blacklist
            let marks = snapshot.rows.map { $0.makeMark() }

            // Collect removals first so conflicting commands are rejected independent of order.
            for resolution in resolutions where resolution.request.operation == .remove {
                guard let place = resolution.place else { throw RecordAssistantError.empty }
                let request = resolution.request
                // Date-filtered deletion needs an exact saved visit selection, not a guessed range.
                guard request.start == nil, request.end == nil else { throw RecordAssistantError.invalidDate }
                let victims = marks.filter { mark in
                    guard mark.status == request.status else { return false }
                    if MarkController.membershipKeys(mark).contains(MarkController.key(place, request.status)) { return true }
                    if place.kind == .country {
                        return CanonicalPlaceResolver.effectiveCountryISO2(mark) == normalizedISO2(place.rawID)
                    }
                    if place.kind == .region {
                        return CanonicalPlaceResolver.effectiveRegionCode(mark)?.uppercased() == place.rawID.uppercased()
                    }
                    return false
                }
                for mark in victims where deleting.insert(mark.id).inserted {
                    changes.append(Change(action: .remove, row: BackupService.MarkDTO(mark), automatic: false))
                }
                if request.status != .next, !victims.isEmpty {
                    let survivors = marks.filter { !deleting.contains($0.id) }
                    if place.kind == .country, !survivors.contains(where: {
                        CanonicalPlaceResolver.effectiveCountryISO2($0) == normalizedISO2(place.rawID)
                    }) {
                        blacklist[RecordSettings.blacklistKey(.country, place.rawID)] = place.name
                    }
                    for mark in victims where ImportExclusionDeletionPolicy.shouldCreateExclusion(deleting: mark, among: [])
                        && !survivors.contains(where: { $0.kindRaw == mark.kindRaw && $0.gazetteerID == mark.gazetteerID }) {
                        if let id = mark.gazetteerID {
                            blacklist[RecordSettings.blacklistKey(mark.kind, id)] = mark.name
                        }
                    }
                }
            }

            for resolution in resolutions where resolution.request.operation != .remove {
                let request = resolution.request
                if request.operation == .setHome || request.operation == .clearHome {
                    homeRequests += 1
                    guard homeRequests == 1 else { throw RecordAssistantError.conflict }
                    guard var home = homeAfter else { throw RecordAssistantError.missingProfile }
                    if request.operation == .clearHome {
                        home.name = nil; home.subtitle = nil; home.country = nil; home.region = nil
                        home.latitude = nil; home.longitude = nil; homeAfter = home
                        continue
                    }
                    guard let place = resolution.place else { throw RecordAssistantError.empty }
                    home.name = place.name; home.subtitle = place.subtitle
                    home.country = place.countryISO2 ?? (place.kind == .country ? place.rawID : nil)
                    home.region = place.regionCode ?? (place.kind == .region ? place.rawID : nil)
                    let center = home.country.flatMap { GazetteerService.shared.countryCenter(forISO2: $0) }
                    home.latitude = place.latitude ?? center?.lat; home.longitude = place.longitude ?? center?.lon
                    homeAfter = home
                }
                guard let place = resolution.place else { throw RecordAssistantError.empty }
                let status: TravelStatus = request.operation == .setHome ? .lived : request.status
                let directKey = MarkController.key(place, status)
                guard requestedAdds.insert(directKey).inserted else { throw RecordAssistantError.conflict }
                let dates = try dateMetadata(request)
                for candidate in [place] + MarkController.resolvedAncestors(of: place) {
                    let key = MarkController.key(candidate, status)
                    if marks.contains(where: { deleting.contains($0.id) && MarkController.membershipKeys($0).contains(key) }) {
                        throw RecordAssistantError.conflict
                    }
                    let existing = marks.filter { MarkController.membershipKeys($0).contains(key) }
                    let direct = candidate.id == place.id
                    // A dated return is a new occurrence; never widen or overwrite an old visit.
                    let repeatVisit = direct && ((dates.start != nil && !existing.contains {
                        $0.startDate == dates.start && ($0.endDate ?? $0.startDate) == dates.end
                    }) || (dates.note != nil && !existing.contains { $0.note == dates.note }))
                    if adding.contains(key) {
                        // A directly named parent can appear after its child in a mixed request.
                        // Promote the existing draft, so its dates and direct provenance survive.
                        if direct, let index = changes.firstIndex(where: {
                            $0.action == .add && $0.row.kind == candidate.kind.rawValue
                                && $0.row.gazetteerID == candidate.rawID && $0.row.status == status.rawValue
                        }) {
                            changes[index].automatic = false
                            changes[index].row.startDate = dates.start
                            changes[index].row.endDate = dates.end
                            changes[index].row.usesVisitDates = dates.start == nil ? nil : true
                            changes[index].row.note = dates.note
                            let days = presenceDays(from: dates.start, to: dates.end)
                            changes[index].row.presenceDays = days.isEmpty ? nil : days
                        }
                        continue
                    }
                    guard existing.isEmpty || repeatVisit else { continue }
                    adding.insert(key)
                    let mark = PlaceMark(status: status, kind: candidate.kind, gazetteerID: candidate.rawID,
                        name: candidate.name, subtitle: candidate.subtitle,
                        latitude: candidate.latitude, longitude: candidate.longitude,
                        countryISO2: candidate.countryISO2, regionCode: candidate.regionCode,
                        continentCode: candidate.continentCode,
                        startDate: direct ? dates.start : nil, endDate: direct ? dates.end : nil,
                        note: direct ? dates.note : nil,
                        presenceDays: direct ? presenceDays(from: dates.start, to: dates.end) : [],
                        source: .manual, createdAt: now, updatedAt: now)
                    if direct, dates.start != nil { mark.usesVisitDates = true }
                    changes.append(Change(action: .add, row: BackupService.MarkDTO(mark), automatic: !direct))
                    blacklist[RecordSettings.blacklistKey(candidate.kind, candidate.rawID)] = nil
                    if let iso = candidate.countryISO2 { blacklist[RecordSettings.blacklistKey(.country, iso)] = nil }
                }
            }
            // An implicit addition under a removed parent would immediately restore its map roll-up.
            for change in changes where change.action == .add {
                for resolution in resolutions where resolution.request.operation == .remove && resolution.request.status.rawValue == change.row.status {
                    guard let parent = resolution.place else { continue }
                    if (parent.kind == .country && change.row.countryISO2 == parent.rawID)
                        || (parent.kind == .region && change.row.regionCode == parent.rawID) {
                        throw RecordAssistantError.conflict
                    }
                }
            }
            Log.marks.info("Prepared on-device Record review with \(changes.count) exact record changes")
            return Plan(snapshot: snapshot, changes: changes, homeAfter: homeAfter,
                        changesHome: homeAfter != snapshot.home, blacklistAfter: blacklist)
        }
    }

    private static func dateMetadata(_ request: RecordAssistantRequest) throws -> (start: Date?, end: Date?, note: String?) {
        guard let start = request.start else {
            guard request.end == nil else { throw RecordAssistantError.invalidDate }
            return (nil, nil, nil)
        }
        let startDate = try start.date()
        let endDate = try request.end?.date() ?? startDate
        guard endDate >= startDate else { throw RecordAssistantError.invalidDate }
        if start.day == nil || (request.end != nil && request.end?.day == nil) {
            let text = request.end.map { "\(start.label) – \($0.label)" } ?? start.label
            return (nil, nil, String(localized: "Travel date: \(text)"))
        }
        return (startDate, endDate, nil)
    }

    /// A dedicated, non-autosaving context makes the mixed batch one transaction. Compare the
    /// complete reviewed snapshot again immediately before saving; no partial results are allowed.
    static func apply(_ plan: Plan, container: ModelContainer,
                      save: (ModelContext) throws -> Void = { try $0.save() }) throws {
        guard plan.hasChanges else { return }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let current = try snapshot(context: context, profileID: plan.snapshot.home?.id)
        guard current.rows == plan.snapshot.rows, current.home == plan.snapshot.home,
              current.trips == plan.snapshot.trips, current.blacklist == plan.snapshot.blacklist else {
            throw RecordAssistantError.changed
        }
        let models = try context.fetch(FetchDescriptor<PlaceMark>())
        let byID = Dictionary(uniqueKeysWithValues: models.map { ($0.id, $0) })
        let profile = try context.fetch(FetchDescriptor<Profile>()).first { $0.id == plan.snapshot.home?.id }
        do {
            for change in plan.changes {
                switch change.action {
                case .remove:
                    guard let mark = byID[change.id] else { throw RecordAssistantError.changed }
                    context.delete(mark)
                case .add:
                    guard byID[change.id] == nil else { throw RecordAssistantError.changed }
                    let mark = change.row.makeMark(); mark.profile = profile; context.insert(mark)
                }
            }
            if plan.changesHome {
                guard let profile, let home = plan.homeAfter else { throw RecordAssistantError.missingProfile }
                home.apply(to: profile)
            }
            try save(context)
        } catch {
            context.rollback()
            Log.feature("record.apply", "failed", detail: RecordAssistantInterpreter.failureCode(error), error: error)
            throw error
        }
        RecordSettings.blacklist = plan.blacklistAfter
        // Existing undo stores exact place records, but cannot restore profile home fields.
        if !plan.changesHome {
            TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
                id: plan.id, date: .now, title: String(localized: "Recorded with Apple Intelligence"),
                before: plan.changes.filter { $0.action == .remove }.map(\.row),
                after: plan.changes.filter { $0.action == .add }.map(\.row),
                tripsBefore: plan.snapshot.trips, tripsAfter: plan.snapshot.trips,
                blacklistBefore: plan.snapshot.blacklist, blacklistAfter: plan.blacklistAfter))
        }
        NotificationCenter.default.post(name: .profileDidChange, object: nil)
        Log.marks.info("Approved Record assistant batch saved with \(plan.changes.count) record changes")
    }
}
#endif
