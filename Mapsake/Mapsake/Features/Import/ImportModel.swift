//
//  ImportModel.swift
//  Mapsake
//
//  Source-agnostic bulk import that drives the celebration flow:
//   importing (spinning globe + flags pop as countries are detected)
//   → review (country timeline, edit/delete dates)
//   → reveal (scratch the map) → celebrate (confetti + world %).
//
//  Photos points get spatially clustered + reverse-geocoded; Immich points arrive
//  already reverse-geocoded. Both aggregate to one CountryVisit per country.
//

import Foundation
import SwiftData
import Photos
import CoreLocation
import OSLog

struct TemplatedImportSource: Equatable, Sendable {
    var url: URL
    var template: ImportTemplate
}

enum ImportSource: Equatable, Identifiable {
    case photos
    case immich
    case visited(URL)
    /// Been's sectioned plain-text data export.
    case been(URL)
    case flighty(URL)
    case flightRadar(URL)
    case foreFlight(URL)
    case tripIt(URL)
    case tripsy(URL)
    case polarsteps(URL)
    case airbnb(URL)
    case nomadList(String)
    /// A pasted Skratch share link (share.skratch.world/<code>); we fetch + import its countries.
    case skratch(String)
    /// Explicitly selected Google Drive photo IDs (read EXIF metadata only).
    case googleDrive([String])
    /// Locations-only import. No Yandex id enters the Apple Photos/Immich media index.
    case yandexDisk(YandexDiskSelection)
    /// A backup file (.json/.html lossless, or .csv/.xlsx places) opened from Files / another app.
    case backup(URL)
    /// Multiple generic local/downloaded documents combined into one country review and commit.
    case backupBatch([URL])
    /// A structured file interpreted with a user-created declarative mapping. The template flow
    /// already performs a dry run; ImportModel repeats it before review so the committed payload
    /// can never differ silently from the file currently on disk.
    case templated(URL, ImportTemplate)
    /// Multiple structured sources, each interpreted with its own file-type-specific template.
    case templatedBatch([TemplatedImportSource])

    var id: String {
        switch self {
        case .photos: "photos"
        case .immich: "immich"
        case .visited(let u): "visited:\(u.path)"
        case .been(let u): "been:\(u.path)"
        case .flighty(let u): "flighty:\(u.path)"
        case .flightRadar(let u): "flightradar:\(u.path)"
        case .foreFlight(let u): "foreflight:\(u.path)"
        case .tripIt(let u): "tripit:\(u.path)"
        case .tripsy(let u): "tripsy:\(u.path)"
        case .polarsteps(let u): "polarsteps:\(u.path)"
        case .airbnb(let u): "airbnb:\(u.path)"
        case .nomadList(let n): "nomad:\(n)"
        case .skratch(let s): "skratch:\(s)"
        case .googleDrive(let ids): "gdrive:\(ids.joined(separator: ","))"
        case .yandexDisk(let selection): "yandex:" + selection.checkpointIdentity
        case .backup(let u): "backup:\(u.path)"
        case .backupBatch(let urls): "backupBatch:\(urls.map(\.path).joined(separator: "|"))"
        case .templated(let u, let template): "templated:\(template.id.uuidString):\(u.path)"
        case .templatedBatch(let documents):
            "templatedBatch:\(documents.map { "\($0.template.id.uuidString):\($0.url.path)" }.joined(separator: "|"))"
        }
    }

    var title: String {
        switch self {
        case .photos: String(localized: "Photos")
        case .immich: "Immich"
        case .visited: "Visited"
        case .been: "Been"
        case .flighty: "Flighty"
        case .flightRadar: "FlightRadar24"
        case .foreFlight: "ForeFlight"
        case .tripIt: "TripIt"
        case .tripsy: "Tripsy"
        case .polarsteps: "Polarsteps"
        case .airbnb: "Airbnb"
        case .nomadList: "Nomads"
        case .skratch: "Skratch"
        case .googleDrive: "Google Drive"
        case .yandexDisk: "Yandex Disk"
        case .backup: String(localized: "Backup")
        case .backupBatch: String(localized: "Files and URLs")
        case .templated(_, let template): template.name
        case .templatedBatch: String(localized: "Files and URLs")
        }
    }

    /// Locale-independent provenance text retained in persisted import-batch metadata. Display
    /// localization must never make an export or backup differ solely because the UI language did.
    var stableTitle: String {
        switch self {
        case .photos: "Photos"
        case .immich: "Immich"
        case .visited: "Visited"
        case .been: "Been"
        case .flighty: "Flighty"
        case .flightRadar: "FlightRadar24"
        case .foreFlight: "ForeFlight"
        case .tripIt: "TripIt"
        case .tripsy: "Tripsy"
        case .polarsteps: "Polarsteps"
        case .airbnb: "Airbnb"
        case .nomadList: "Nomads"
        case .skratch: "Skratch"
        case .googleDrive: "Google Drive"
        case .yandexDisk: "Yandex Disk"
        case .backup: "Backup"
        case .backupBatch: "Files and URLs"
        case .templated(_, let template): template.name
        case .templatedBatch: "Files and URLs"
        }
    }

    /// The persisted import-batch note. Remote AI origin checks read it to detect a Google Drive
    /// import even after the photo cache was reset, so the wording must stay stable.
    var batchNote: String { "Imported from \(stableTitle)" }

    /// Phrase used on the progress screen ("Mapping locations from your …").
    var sourceNoun: String {
        switch self {
        case .photos: String(localized: "photos")
        case .immich: String(localized: "Immich library")
        case .visited: String(localized: "Visited export")
        case .been: String(localized: "Been export")
        case .flighty: String(localized: "Flighty flights")
        case .flightRadar: String(localized: "FlightRadar24 flights")
        case .foreFlight: String(localized: "ForeFlight flights")
        case .tripIt: "TripIt"
        case .tripsy: String(localized: "Tripsy backup")
        case .polarsteps: String(localized: "Polarsteps trips")
        case .airbnb: String(localized: "Airbnb stays")
        case .nomadList: String(localized: "Nomads trips")
        case .skratch: String(localized: "Skratch map")
        case .googleDrive: String(localized: "Google Drive photos")
        case .yandexDisk: String(localized: "Yandex Disk photos")
        case .backup: String(localized: "backup file")
        case .backupBatch: String(localized: "selected sources")
        case .templated(_, let template): template.name
        case .templatedBatch: String(localized: "selected sources")
        }
    }

    /// A privacy-bounded label for the Lock Screen and Dynamic Island. User-created template names,
    /// file names, URLs, account names, folder ids, and all place information are intentionally
    /// excluded from the ActivityKit payload.
    var liveActivityTitle: String {
        switch self {
        case .photos: String(localized: "Photos import")
        case .immich: String(localized: "Immich import")
        case .visited: String(localized: "Visited import")
        case .been: String(localized: "Been import")
        case .flighty: String(localized: "Flighty import")
        case .flightRadar: String(localized: "FlightRadar24 import")
        case .foreFlight: String(localized: "ForeFlight import")
        case .tripIt: "TripIt"
        case .tripsy: String(localized: "Tripsy import")
        case .polarsteps: String(localized: "Polarsteps import")
        case .airbnb: String(localized: "Airbnb import")
        case .nomadList: String(localized: "Nomads import")
        case .skratch: String(localized: "Skratch import")
        case .googleDrive: String(localized: "Google Drive import")
        case .yandexDisk: String(localized: "Yandex Disk import")
        case .backup, .backupBatch, .templated, .templatedBatch:
            String(localized: "File import")
        }
    }

    /// How marks from this source are tagged. Only genuine photo-derived sources are `.photo`
    /// (so the photo-map rebuild can prune them); file/service imports are `.imported` and stay put.
    var entrySource: EntrySource {
        switch self {
        case .photos, .immich, .googleDrive: return .photo
        default: return .imported
        }
    }

    /// Stable identity for sources whose next successful import replaces their prior snapshot.
    var snapshotSourceID: String? {
        switch self {
        case .nomadList(let user):
            let clean = user.trimmingCharacters(in: CharacterSet(charactersIn: " @")).lowercased()
            return clean.isEmpty ? nil : "nomads:\(clean)"
        default: return nil
        }
    }

    var managedTemporaryURLs: [URL] {
        let urls: [URL] = switch self {
        case .visited(let u), .been(let u), .flighty(let u), .flightRadar(let u), .foreFlight(let u),
             .tripIt(let u), .tripsy(let u), .polarsteps(let u), .airbnb(let u), .backup(let u): [u]
        case .backupBatch(let urls): urls
        case .templated(let u, _): [u]
        case .templatedBatch(let documents): documents.map(\.url)
        default: []
        }
        return urls.filter(TemporaryFileStore.isManaged)
    }
}

struct CountryVisit: Identifiable {
    static let unmatchedISO2 = "__unmatched__"

    let iso2: String
    var name: String
    var startDate: Date?
    var endDate: Date?
    var placeCount: Int
    var include: Bool = true

    var id: String { iso2 }
    var flag: String { iso2 == Self.unmatchedISO2 ? "📍" : countryFlag(iso2) }

    var dateText: String {
        guard let s = startDate else { return String(localized: "No dates") }
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day().year()
        if let e = endDate, !Calendar.current.isDate(e, inSameDayAs: s) {
            let md = Date.FormatStyle.dateTime.month(.abbreviated).day()
            return "\(s.formatted(md)) – \(e.formatted(style))"
        }
        return s.formatted(style)
    }
}

@Observable
@MainActor
final class ImportModel {
    enum Phase: Equatable {
        case idle, requesting, importing, airbnbChoice, airbnbMissing, review, reveal, celebrate, denied, empty, error
    }

    let source: ImportSource
    var phase: Phase = .idle { didSet { publishActivitySnapshot() } }
    /// True while the import cover is showing a "Test imports is on" confirmation (Advanced toggle) and
    /// waiting for the user to confirm before scanning. Set by the coordinator; cleared on confirm.
    var awaitingTestConfirm = false
    var progress: Double = 0 { didSet { publishActivitySnapshot() } }
    var totalItems = 0
    /// Live "X of Y" counts during the long photo metadata-read phase (evidence of progress).
    var scanProcessed = 0 { didSet { publishActivitySnapshot() } }
    var scanTotal = 0 { didSet { publishActivitySnapshot() } }
    var detectedCountries: [String] = []   // ISO2, in reveal order — drives the popping flags
    var countryVisits: [CountryVisit] = []
    var flightLog: FlightLog?
    private(set) var updatingFlights = false
    private var restoredFlights = false
    private var excludedFlightCountries: Set<String> = []

    func restoreFlights(in context: ModelContext) async {
        guard !restoredFlights, var log = flightLog, !log.stops.isEmpty else { return }
        restoredFlights = true
        do {
            try log.restore(in: context)
            if log.stops.map(\.choice) != flightLog?.stops.map(\.choice) {
                await updateFlights(log)
            }
        } catch {
            errorText = error.localizedDescription
            phase = .error
        }
    }

    func updateFlights(_ log: FlightLog) async {
        guard !updatingFlights else { return }
        updatingFlights = true
        defer { updatingFlights = false }
        excludedFlightCountries.formUnion(Set(aggregate(resolved).map(\.iso2)).subtracting(countryVisits.map(\.iso2)))
        let places = log.places
        let updated = await Task.detached(priority: .userInitiated) { ImportEngine.resolve(places) }.value
        flightLog = log
        resolved = updated
        lensLocales = [(.visited, updated)]
        countryVisits = aggregate(updated).filter { !excludedFlightCountries.contains($0.iso2) }
        detectedCountries = countryVisits.map(\.iso2)
    }
    var errorText: String?
    /// When `phase == .empty` for a Photos import, true means every located photo was already
    /// imported (the incremental scan skipped them all) rather than the library having no
    /// geotagged media at all. Lets the empty screen say "you're all caught up" and offer a full
    /// re-scan instead of implying the import is broken.
    var photosAllCaughtUp = false
    private(set) var airbnbArchive: AirbnbParser.Archive?
    private(set) var airbnbMatches: AirbnbParser.Matches?
    private(set) var airbnbSummary: String?
    /// Flat CSV/XLSX imports can omit GPS. These counts explain what the offline name resolver did
    /// before the review screen appears.
    var resolvedImportLocations = 0
    var unresolvedImportLocations = 0
    var backupMergeSummary: BackupService.BackupMergeSummary?

    var routesOnlyBackupReview: Bool { backupDTOs.isEmpty && hasRouteBackup }
    private var hasRouteBackup: Bool { backupFiles.contains(where: \.containsRouteRecords) }

    var reviewActionTitle: String {
        if routesOnlyBackupReview { return String(localized: "Restore backup") }
        let included = Set(countryVisits.filter(\.include).map(\.iso2))
        let count = backupDTOs.filter {
            guard let iso = $0.countryISO2, !iso.isEmpty else {
                return included.contains(CountryVisit.unmatchedISO2)
            }
            return included.contains(iso)
        }.count
        if !tripItGroups.isEmpty { return String(localized: "Import \(count) places") }
        switch source {
        case .been:
            return String(localized: "Add \(count) Been places")
        case .backup, .backupBatch, .templated, .templatedBatch:
            return String(localized: "Restore \(count) reviewed places")
        default:
            return String(localized: "Reveal my map")
        }
    }

    /// All granular locales (country + region + city + airport) resolved from the parsed
    /// places, deduped. The per-country review toggles which of these get committed.
    private var resolved: [ResolvedLocale] = []

    /// Locales to commit, grouped by the lens (status) they belong to. Normal sources put
    /// everything under `.visited`; Skratch splits across visited / next / lived.
    private var lensLocales: [(status: TravelStatus, locales: [ResolvedLocale])] = []

    // Celebrate stats (computed from the user's total marks after commit).
    var importedCount = 0
    var outcome: ImportOutcome?
    private var skippedSourceItems: Int?
    var worldCountries = 0
    var worldContinents = 0
    var worldPercent = 0
    var worldDenominator = 195

    private let clusterThresholdKm = ImportEngine.clusterThresholdKm
    /// When the importing work began, for the estimated-time-remaining readout.
    private var startedAt: Date?
    /// Photo asset ids scanned in this run, persisted on commit so repeat scans skip them.
    private var newlyScannedIDs: [String] = []
    private var sourceIndexChanged = false
    private(set) var hasAuthoritativeEmptySnapshot = false
    @ObservationIgnored var activitySnapshotDidChange: ((ImportActivitySnapshot) -> Void)?

    // Import models can be released by XCTest or a cancelled/background task after their owning
    // UI has gone away. Make teardown executor-independent so Swift does not synthesize the
    // back-deployed MainActor deinitializer that double-frees task-local state on optimized iOS
    // simulator/device runtimes. The observer owns no travel data and is cleared before members
    // are destroyed.
    nonisolated deinit {
        activitySnapshotDidChange = nil
    }

    var activitySnapshot: ImportActivitySnapshot {
        let activityPhase: ImportActivityPhase
        switch phase {
        case .idle, .requesting, .airbnbChoice: activityPhase = .preparing
        case .importing: activityPhase = .importing
        case .airbnbMissing, .review, .reveal, .celebrate: activityPhase = .ready
        case .empty: activityPhase = .noChanges
        case .denied: activityPhase = .permissionNeeded
        case .error: activityPhase = .failed
        }
        return ImportActivitySnapshot.project(
            phase: activityPhase,
            progress: progress,
            processed: scanProcessed,
            total: scanTotal)
    }

    private func publishActivitySnapshot() {
        activitySnapshotDidChange?(activitySnapshot)
    }

    /// Whole-number percentage for the progress label.
    var progressPercent: Int { Int((progress * 100).rounded()) }

    /// "X of Y photos" while indexing, so the user sees concrete movement (nil when not scanning).
    var progressDetail: String? {
        guard scanTotal > 0, phase == .importing else { return nil }
        return String(localized: "\(min(scanProcessed, scanTotal).formatted()) of \(scanTotal.formatted()) photos")
    }

    /// A gentle heads-up for large / iCloud libraries, shown under the photos progress bar. Big
    /// libraries take a while because each photo is read on this device (nothing is uploaded; an
    /// iCloud-optimized original simply resolves with less detail rather than being downloaded).
    var largeLibraryNote: String? {
        guard source == .photos, phase == .importing, scanTotal > 1500 else { return nil }
        return String(localized: "Reading \(scanTotal.formatted()) photos on this device. Large libraries (especially ones kept in iCloud) can take an hour or more. You can keep this open in the background.")
    }

    /// A rough "about … left" from elapsed time and progress (nil when unknown/too quick).
    var etaText: String? {
        guard let startedAt, progress > 0.03, progress < 0.999 else { return nil }
        let elapsed = Date().timeIntervalSince(startedAt)
        let remaining = elapsed / progress * (1 - progress)
        guard remaining >= 1 else { return nil }
        return String(localized: "about \(Self.formatDuration(remaining)) left")
    }

    /// Smart duration: seconds, then minutes, then hours (with minutes), then days (with hours),
    /// so a very large library reads "about 2h 10m left" rather than "about 130m left".
    static func formatDuration(_ seconds: TimeInterval, locale: Locale = .current) -> String {
        let total = Int(seconds.rounded())
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        formatter.zeroFormattingBehavior = .dropAll
        if total < 60 { formatter.allowedUnits = [.second] }
        else if total < 3_600 { formatter.allowedUnits = [.minute] }
        else if total < 86_400 { formatter.allowedUnits = [.hour, .minute] }
        else { formatter.allowedUnits = [.day, .hour] }
        var calendar = Calendar.current
        calendar.locale = locale
        formatter.calendar = calendar
        return formatter.string(from: TimeInterval(total)) ?? total.formatted()
    }

    /// `public` so the ImportCoordinator (which owns the model's lifetime) can construct it.
    init(source: ImportSource) { self.source = source }

    // MARK: Flow

    func start() async {
        Log.imports.info("Import start: source=\(self.source.title, privacy: .public)")
        startedAt = Date()
        progress = 0
        // Track frame rate / hitches for the whole import run (imports are a known slowness suspect).
        PerformanceMonitor.shared.beginFrameContext("import")
        defer { PerformanceMonitor.shared.endFrameContext("import") }
        switch source {
        case .photos: await runPhotos()
        case .immich: await runImmich()
        case .visited(let url): phase = .importing; await finish(with: VisitedCSVParser.parse(url))
        case .been(let url): await runBeen(url)
        case .flighty(let url), .flightRadar(let url):
            phase = .importing
            let log = FlightLog(url, radar: source == .flightRadar(url))
            flightLog = log
            await finish(with: log.places)
        case .foreFlight(let url): phase = .importing; await finish(with: ForeFlightParser.parse(url))
        case .tripIt(let url): await runBackups([url])
        case .tripsy(let url):
            phase = .importing
            let places = await Task.detached { TripsyParser.parse(url) }.value
            await finish(with: places)
        case .polarsteps(let url):
            phase = .importing
            let places = await Task.detached { PolarstepsParser.parse(url) }.value
            await finish(with: places)
        case .airbnb(let url):
            phase = .importing
            let archive = await CancellableImportWork.run { AirbnbParser.read(url) }
            guard !Task.isCancelled else { return }
            guard let archive, !archive.stays.isEmpty else {
                errorText = String(localized: "No confirmed stays with valid dates were found. Choose the original Airbnb ZIP in JSON, HTML, or Excel format.")
                phase = .error
                return
            }
            // Older exports with no listing IDs can only be matched offline.
            guard !archive.listingIDs.isEmpty else {
                await prepareAirbnbReview(.init(archive, listings: [:], method: .offline))
                return
            }
            airbnbArchive = archive
            phase = .airbnbChoice
        case .nomadList(let user): await runNomads(user)
        case .skratch(let link): await runSkratch(link)
        case .googleDrive(let photos): await runGoogleDrive(photos)
        case .yandexDisk(let selection): await runYandexDisk(selection)
        case .backup(let url): await runBackup(url)
        case .backupBatch(let urls): await runBackups(urls)
        case .templated(let url, let template): await runTemplated(url, template: template)
        case .templatedBatch(let documents): await runTemplatedBatch(documents)
        }
    }

    func locateAirbnbStays(using method: AirbnbListingLookup.Method, fetch: AirbnbListingLookup.Fetch? = nil) async {
        guard phase == .airbnbChoice, let archive = airbnbArchive, !Task.isCancelled else { return }
        phase = .importing
        airbnbArchive = nil
        startedAt = Date()
        let listings = await AirbnbListingLookup.locations(for: archive, method: method, fetch: fetch) { [weak self] fraction in
            self?.progress = fraction * 0.8
        }
        guard !Task.isCancelled else { return }
        await prepareAirbnbReview(.init(archive, listings: listings, method: method))
    }

    private func prepareAirbnbReview(_ matches: AirbnbParser.Matches) async {
        guard !matches.missing.isEmpty else {
            await finishAirbnb(matches, manual: [:])
            return
        }
        Log.imports.info("Airbnb: \(matches.missing.count) stays need a location")
        airbnbMatches = matches
        phase = .airbnbMissing
    }

    func reviewAirbnbStays(manual: [Int: GazetteerPlace]) async {
        guard phase == .airbnbMissing, let matches = airbnbMatches, !Task.isCancelled else { return }
        let missing = Set(matches.missing)
        let selected = manual.filter { missing.contains($0.key) && [.city, .country].contains($0.value.kind) }
        guard matches.online + matches.offline + selected.count > 0 else { return }
        airbnbMatches = nil
        phase = .importing
        startedAt = Date()
        await finishAirbnb(matches, manual: selected)
    }

    private func finishAirbnb(_ matches: AirbnbParser.Matches, manual: [Int: GazetteerPlace]) async {
        let places = await CancellableImportWork.run {
            matches.archive.places(listings: matches.listings, manual: manual)
        }
        guard !Task.isCancelled else { return }
        let skipped = matches.missing.count - manual.count
        airbnbSummary = String(localized: "Airbnb listings \(matches.online) · Search matches \(matches.offline) · Added manually \(manual.count) · Skipped \(skipped)")
        skippedSourceItems = skipped
        Log.imports.info("Airbnb: \(manual.count) locations added manually, \(skipped) skipped")
        await finish(with: places)
    }

    private func runNomads(_ user: String) async {
        phase = .importing
        do {
            let places = try await NomadListParser.fetchSnapshot(username: user)
            hasAuthoritativeEmptySnapshot = places.isEmpty
            await finish(with: places)
        } catch {
            errorText = "Couldn't refresh that Nomads profile."
            phase = .error
        }
    }

    // TripIt uses the file merge preview but never imports settings or profile data.
    private(set) var tripItGroups: [TripItImport.Group] = []
    private(set) var tripItSkipped = 0

    var reviewedTripItGroups: [SavedTrip] {
        let included = Set(countryVisits.filter(\.include).map(\.iso2))
        let ids = Set(backupDTOs.filter { included.contains($0.countryISO2 ?? "") }.map(\.id))
        return tripItGroups.compactMap { $0.saved(including: ids) }
    }

    private func includeTripIt(_ report: TripItImport.Report) {
        tripItGroups.append(contentsOf: report.groups)
        tripItSkipped += report.unmatched + report.skipped
    }

    // Original backup and third-party rows share the same reviewed place merge.
    private var backupDTOs: [BackupService.MarkDTO] = []
    private var backupFiles: [BackupService.BackupFile] = []

    private var matchesCanonicalDatedRows: Bool {
        if case .been = source { return true }
        return false
    }

    func prepareBackupMergePreview(existing: [PlaceMark]) {
        guard !backupDTOs.isEmpty else { backupMergeSummary = nil; return }
        backupMergeSummary = BackupService.mergePlan(
            backupDTOs, existing: existing,
            matchingCanonicalDatedRows: matchesCanonicalDatedRows
        ).summary
    }

    private func runBackup(_ url: URL) async {
        await runBackups([url])
    }

    /// Been has its own picker and source identity. Validate its signature before entering the
    /// generic lossless DTO review path so an unrelated text file can never be accepted as Been.
    private func runBeen(_ url: URL) async {
        phase = .importing
        let isBeenExport = await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url) else { return false }
            return BackupService.parseBeenExport(data)?.isEmpty == false
        }.value
        guard isBeenExport else {
            ShareInbox.removeImportedFileIfOwned(url)
            errorText = String(localized: "That isn't a Been plain-text data export.")
            phase = .error
            return
        }
        await runBackups([url])
    }

    private func runBackups(_ urls: [URL]) async {
        phase = .importing
        guard !urls.isEmpty else { phase = .empty; return }
        defer { urls.forEach { ShareInbox.removeImportedFileIfOwned($0) } }

        let tripItOnly: Bool
        if case .tripIt = source { tripItOnly = true } else { tripItOnly = false }
        let parsed: [BackupService.ParsedImportDocument?] = await CancellableImportWork.run(priority: .userInitiated) {
            if tripItOnly { return urls.map { TripItImport.read($0) } }
            return BackupService.parseImportDocuments(urls)
        }
        guard !Task.isCancelled else { return }
        if tripItOnly, parsed[0]?.marks.isEmpty != false {
            errorText = String(localized: "No dated places found. Choose the full TripIt JSON export.")
            phase = .error
            return
        }
        let invalidIndexes = parsed.indices.filter {
            parsed[$0]?.marks.isEmpty != false && parsed[$0]?.backup?.containsRouteRecords != true
        }
        guard invalidIndexes.isEmpty else {
            let names = invalidIndexes.prefix(3).map { urls[$0].lastPathComponent }.joined(separator: ", ")
            errorText = invalidIndexes.count == 1
                ? String(localized: "\(names) didn't contain any places Mapsake could import.")
                : String(localized: "\(invalidIndexes.count) files couldn't be imported: \(names)")
            phase = .error
            return
        }

        let documents = parsed.compactMap { $0 }
        for report in documents.compactMap(\.tripIt) { includeTripIt(report) }
        if !tripItGroups.isEmpty { skippedSourceItems = tripItSkipped }
        let flatDTOs = documents.filter { $0.backup == nil && $0.tripIt == nil }.flatMap(\.marks)
        var resolvedFlat: [BackupService.MarkDTO] = []
        if !flatDTOs.isEmpty {
            let resolution = await Task.detached(priority: .userInitiated) {
                BackupService.resolveImportedLocations(flatDTOs)
            }.value
            resolvedFlat = resolution.marks
            resolvedImportLocations = resolution.resolvedCoordinates
            unresolvedImportLocations = resolution.unresolvedCoordinates
        }

        let losslessDTOs = documents.filter { $0.backup != nil || $0.tripIt != nil }.flatMap(\.marks)
        backupDTOs = losslessDTOs + resolvedFlat
        backupFiles = documents.compactMap(\.backup)
        countryVisits = aggregateDTOs(backupDTOs)
        totalItems = backupDTOs.count
        Log.imports.info("Batch parsed: \(urls.count) file(s), \(self.backupDTOs.count) marks in \(self.countryVisits.count) countries (restores=\(self.backupFiles.count), nameResolved=\(self.resolvedImportLocations), unmatched=\(self.unresolvedImportLocations))")
        guard !countryVisits.isEmpty || hasRouteBackup else { phase = .empty; return }
        await revealCountries()
        phase = .review
    }

    /// Revalidate and parse a templated source, then join the same reviewed, no-write-before-
    /// confirmation path as every other import. The first dry run happens in ImportTemplateFlowView;
    /// this second pass protects against a coordinated file changing between preview and import.
    private func runTemplated(_ url: URL, template: ImportTemplate) async {
        phase = .importing
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let dryRun = try await Task.detached(priority: .userInitiated) {
                try ImportTemplateEngine.dryRun(url: url, template: template)
            }.value
            guard dryRun.canImport else {
                errorText = dryRun.diagnostics.first(where: { $0.severity == .error })?.title
                    ?? String(localized: "The file no longer matches this import template.")
                phase = .error
                Log.imports.error("Template import blocked during confirmation revalidation")
                return
            }
            backupDTOs = dryRun.marks
            skippedSourceItems = dryRun.skippedRows
            backupFiles = []
            resolvedImportLocations = dryRun.resolvedCoordinates
            unresolvedImportLocations = dryRun.unresolvedCoordinates
            countryVisits = aggregateDTOs(dryRun.marks)
            totalItems = dryRun.marks.count
            Log.imports.info("Template import revalidated: \(dryRun.marks.count) mark(s), \(dryRun.diagnostics.count) diagnostic(s)")
            guard !countryVisits.isEmpty else { phase = .empty; return }
            await revealCountries()
            phase = .review
        } catch {
            errorText = error.localizedDescription
            phase = .error
            Log.imports.error("Template import failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Validate and parse a mixed batch using the template assigned to each source. Structurally
    /// standard templates try Mapsake's lossless backup parser first, then use their declarative
    /// mappings for standard-template documents that are not full backups. Every source succeeds
    /// before the review can begin.
    private func runTemplatedBatch(_ documents: [TemplatedImportSource]) async {
        phase = .importing
        guard !documents.isEmpty else { phase = .empty; return }
        defer { documents.map(\.url).forEach { ShareInbox.removeImportedFileIfOwned($0) } }

        var combined: [BackupService.MarkDTO] = []
        var fullBackups: [BackupService.BackupFile] = []
        var resolvedCount = 0
        var unresolvedCount = 0
        var knownSkipped: Int? = 0

        for (index, document) in documents.enumerated() {
            if document.template.hasStandardDefinition && document.template.fileType != .gpx {
                let parsed = await Task.detached(priority: .userInitiated) {
                    BackupService.parseImportDocument(
                        document.url,
                        preferredExtension: document.template.fileType.fileExtensions.first
                    )
                }.value
                if let parsed, !parsed.marks.isEmpty || parsed.backup?.containsRouteRecords == true {
                    knownSkipped = nil
                    if let report = parsed.tripIt {
                        includeTripIt(report)
                        combined.append(contentsOf: parsed.marks)
                    } else if let backup = parsed.backup {
                        combined.append(contentsOf: parsed.marks)
                        fullBackups.append(backup)
                    } else {
                        let resolution = await Task.detached(priority: .userInitiated) {
                            BackupService.resolveImportedLocations(parsed.marks)
                        }.value
                        combined.append(contentsOf: resolution.marks)
                        resolvedCount += resolution.resolvedCoordinates
                        unresolvedCount += resolution.unresolvedCoordinates
                    }
                    continue
                }
                Log.imports.debug("Standard batch source \(index + 1) is not a lossless backup; using its selected template")
            }

            do {
                let dryRun = try await Task.detached(priority: .userInitiated) {
                    try ImportTemplateEngine.dryRun(url: document.url, template: document.template)
                }.value
                guard dryRun.canImport else {
                    let diagnostic = dryRun.diagnostics.first(where: { $0.severity == .error })?.title
                        ?? String(localized: "The file no longer matches this import template.")
                    errorText = String(localized: "Import failed for \(document.url.lastPathComponent): \(diagnostic)")
                    phase = .error
                    Log.imports.error("Templated batch source \(index + 1) failed template validation")
                    return
                }
                combined.append(contentsOf: dryRun.marks)
                if let count = knownSkipped { knownSkipped = count + dryRun.skippedRows }
                resolvedCount += dryRun.resolvedCoordinates
                unresolvedCount += dryRun.unresolvedCoordinates
            } catch {
                errorText = String(localized: "Import failed for \(document.url.lastPathComponent): \(error.localizedDescription)")
                phase = .error
                Log.imports.error("Templated batch source \(index + 1) failed: \(error.localizedDescription, privacy: .public)")
                return
            }
        }

        backupDTOs = combined
        backupFiles = fullBackups
        resolvedImportLocations = resolvedCount
        unresolvedImportLocations = unresolvedCount
        skippedSourceItems = knownSkipped ?? (tripItGroups.isEmpty ? nil : tripItSkipped)
        countryVisits = aggregateDTOs(combined)
        totalItems = combined.count
        Log.imports.info("Templated batch parsed: \(documents.count) source(s), \(combined.count) marks, \(fullBackups.count) lossless backup(s)")
        guard !countryVisits.isEmpty || hasRouteBackup else { phase = .empty; return }
        await revealCountries()
        phase = .review
    }

    /// Commit a backup losslessly. Existing non-empty manual values are never overwritten; exact-ID
    /// conflicts become separately recoverable records instead of disappearing.
    private func commitBackup(into marks: MarkController, context: ModelContext, appState: AppState) {
        let included = Set(countryVisits.filter(\.include).map(\.iso2))
        let includesUnmatched = included.contains(CountryVisit.unmatchedISO2)
        let dtos = backupDTOs.filter { dto in
            guard let iso = dto.countryISO2, !iso.isEmpty else { return includesUnmatched }
            return included.contains(iso)
        }
        let plan = BackupService.mergePlan(
            dtos, existing: marks.marks,
            matchingCanonicalDatedRows: matchesCanonicalDatedRows
        )
        do {
            let summary = try plan.apply(context: context, profile: marks.profile)
            backupMergeSummary = summary
            // Sidecars/settings are applied only after every PlaceMark mutation commits.
            if !tripItGroups.isEmpty {
                try TripItImport.saveGroups(tripItGroups, rows: dtos, context: context, store: .shared)
            }
            for file in backupFiles {
                try BackupService.apply(file, appState: appState, profile: marks.profile, context: context)
            }
            marks.reload(deduplicating: false)
            importedCount = summary.changed
            let result = ImportOutcome(source: source.stableTitle,
                added: Set(plan.insertedIDs).count, updated: plan.updatedIDs.count,
                unchanged: summary.unchanged, skippedSourceItems: skippedSourceItems,
                needsAttention: unresolvedImportLocations, addedIDs: plan.insertedIDs, updatedIDs: plan.updatedIDs)
            outcome = result
            ImportOutcomeStore.shared.record(result)
            Log.imports.info("Backup commit: inserted \(summary.inserted), additive \(summary.additiveUpdates), recovered conflicts \(summary.recoveredConflicts), unchanged \(summary.unchanged)")
        } catch {
            // Place rows may already be committed when a sidecar fails. Do not claim the entire
            // operation rolled back or show a successful import that will vanish after restart.
            marks.reload(deduplicating: false)
            errorText = String(localized: "The backup could not be fully saved. Keep your backup and retry. Some places may already have been restored.")
            phase = .error
            Log.imports.error("Backup restore incomplete: \(error.localizedDescription, privacy: .public)")
            return
        }
        let codes = marks.countryCodes(status: .visited)
        worldCountries = appState.countedCount(codes)
        worldContinents = appState.continentCount(codes)
        worldPercent = appState.worldPercent(codes)
        worldDenominator = appState.worldDenominator
    }

    /// Aggregate backup DTOs into per-country review rows (for the reveal + celebration).
    private func aggregateDTOs(_ dtos: [BackupService.MarkDTO]) -> [CountryVisit] {
        let gaz = GazetteerService.shared
        var map: [String: CountryVisit] = [:]
        for dto in dtos {
            let iso = dto.countryISO2?.isEmpty == false ? dto.countryISO2! : CountryVisit.unmatchedISO2
            let name = iso == CountryVisit.unmatchedISO2
                ? String(localized: "Other")
                : (gaz.countryName(forISO2: iso) ?? dto.name)
            if var v = map[iso] {
                v.placeCount += 1
                if let s = dto.startDate { v.startDate = [v.startDate, s].compactMap { $0 }.min() }
                if let e = dto.endDate { v.endDate = [v.endDate, e].compactMap { $0 }.max() }
                map[iso] = v
            } else {
                map[iso] = CountryVisit(iso2: iso, name: name, startDate: dto.startDate, endDate: dto.endDate, placeCount: 1)
            }
        }
        return map.values.sorted { $0.name < $1.name }
    }

    /// Fetch a Skratch shared map and import its countries across all three lenses
    /// (visited -> visited, want-to-visit -> next, lived -> lived). Shows the standard import UI.
    private func runSkratch(_ link: String) async {
        phase = .importing
        guard let result = await SkratchParser.fetch(link) else {
            errorText = "Couldn't read that Skratch link. On Skratch, open your Passport, tap Share, then Copy, and paste the link here."
            phase = .error
            return
        }
        func countryLocales(_ isos: [String]) -> [ResolvedLocale] {
            isos.map { iso in
                ResolvedLocale(kind: .country, gazetteerID: iso,
                               name: GazetteerService.shared.countryName(forISO2: iso) ?? iso,
                               countryISO2: iso, regionCode: nil,
                               continentCode: GazetteerService.shared.continentByISO2[iso],
                               lat: nil, lon: nil, firstDate: nil, lastDate: nil, photoCount: 0)
            }
        }
        let v = countryLocales(result.visited), n = countryLocales(result.next), l = countryLocales(result.lived)
        lensLocales = [(.visited, v), (.next, n), (.lived, l)]
        let all = v + n + l
        guard !all.isEmpty else { phase = .empty; return }
        resolved = v                                   // primary lens for the celebration world stats
        countryVisits = aggregate(all)                 // union of all lenses, for the reveal + review
        totalItems = all.count
        await revealCountries()
        phase = .review
    }

    #if !os(tvOS) && canImport(UIKit)
    /// Read located photos from the granted Google Drive folders (EXIF GPS + time only, no image
    /// download), then resolve them offline through the same gazetteer path as the Photos import.
    private func runYandexDisk(_ selection: YandexDiskSelection) async {
        phase = .importing
        do {
            let client = try YandexDiskAuth.shared.client(for: selection.accountID)
            let photos = try await client.scan(selection, checkpoint: .shared) { processed, located in
                await MainActor.run {
                    self.scanProcessed = processed; self.totalItems = located
                    self.progress = min(0.5, Double(processed) / 800 * 0.5)
                }
            }
            try Task.checkCancellation()
            let points = photos.compactMap { photo -> LocatedPoint? in
                guard photo.isLocated, let lat = photo.latitude, let lon = photo.longitude else { return nil }
                return LocatedPoint(lat: lat, lon: lon, date: photo.date, city: nil, state: nil, country: nil)
            }
            totalItems = points.count
            guard !points.isEmpty else { ImportCheckpointRepository.shared.clear(); phase = .empty; return }
            let places = ImportEngine.clustersToPlaces(ImportEngine.photoCityClusters(points)).map {
                InferredPlace(name: $0.name, subtitle: $0.subtitle, kind: $0.kind, countryISO2: $0.countryISO2,
                              lat: $0.lat, lon: $0.lon, geoKey: $0.geoKey, photoCount: 0,
                              firstDate: $0.firstDate, lastDate: $0.lastDate, gazetteerID: $0.gazetteerID, days: $0.days)
            }
            // Durable locations-only evidence, not browsable photo counts. Reimports merge the
            // same authoritative places/days without increasing counts or overwriting edits.
            await finish(with: places)
        } catch is CancellationError {
            Log.imports.info("Yandex scan cancelled with a resumable checkpoint")
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? String(localized: "Yandex Disk returned an unexpected response. Please try again.")
            phase = .error
            Log.imports.error("Yandex import failed; credentials and download URLs omitted")
        }
    }

    private func runGoogleDrive(_ fileIDs: [String]) async {
        phase = .importing
        guard let client = await GoogleDriveClient.make() else {
            errorText = "Connect Google Drive first (Record, Add locations from Google Drive)."
            phase = .error
            return
        }
        do {
            let photos = try await client.locatedPhotos(fileIDs: fileIDs) { found in
                self.scanProcessed = found
                self.progress = Double(found) / Double(max(1, fileIDs.count)) * 0.5
            }
            try Task.checkCancellation()
            guard !photos.isEmpty else { phase = .empty; return }
            totalItems = photos.count
            // Persist metadata only, never Drive pixels. Namespacing retains source attribution for
            // Maplight and keeps Apple Photos / Immich entries intact.
            let driveCache = Dictionary(uniqueKeysWithValues: photos.map {
                (PhotoMetadataStore.driveKey($0.id),
                 PhotoMeta(lat: $0.lat, lon: $0.lon, date: $0.date, device: $0.device,
                           altitude: $0.altitude, speed: nil, screenshot: false, edited: false))
            })
            PhotoMetadataStore.merge(driveCache)
            sourceIndexChanged = true
            let points = photos.map {
                LocatedPoint(lat: $0.lat, lon: $0.lon, date: $0.date, city: nil, state: nil, country: nil)
            }
            Log.imports.info("Google Drive: \(photos.count, privacy: .public) located photos fetched")
            let places = ImportEngine.clustersToPlaces(ImportEngine.photoCityClusters(points))
            await finish(with: places, revealAnimation: true)
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? String(localized: "Something went wrong.")
            phase = .error
        }
    }
    #endif

    private func runPhotos() async {
        detectedCountries = []
        phase = .requesting
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        PhotoLibraryAccessMonitor.shared.startAndRefresh()
        guard status == .authorized || status == .limited else { phase = .denied; return }
        phase = .importing
        let checkpoint = ImportCheckpointRepository.shared
        checkpoint.begin(kind: .photos, sourceIdentity: Self.photoCheckpointIdentity())
        let recovered = checkpoint.photoCheckpoint()
        let resumedMetas = recovered.metas
        let resumedAssetIDs = recovered.processedAssetIDs
        scanProcessed = resumedAssetIDs.count
        scanTotal = max(checkpoint.pending?.total ?? 0, resumedAssetIDs.count)
        if !resumedAssetIDs.isEmpty {
            Log.imports.info("Photos import resumed from \(resumedAssetIDs.count, privacy: .public) checkpointed asset(s)")
        }
        // Skip only assets we already hold CURRENT-schema metadata for. A committed asset whose
        // metadata predates a field we now capture (or who has none, e.g. imported before metadata
        // caching existed) is NOT skipped, so it gets re-read and back-filled. (Intersecting with
        // the committed set keeps a scanned-but-cancelled import from being silently consumed.)
        let alreadyScanned = ScannedAssetsStore.load().intersection(PhotoMetadataStore.indexedAssetIDs())
            .union(resumedAssetIDs)
        let (clusters, newIDs, indexChanged) = await scanAndClusterPhotos(
            skip: alreadyScanned, resumedMetas: resumedMetas,
            resumedAssetIDs: resumedAssetIDs, checkpoint: checkpoint
        )
        guard !Task.isCancelled else { return }
        newlyScannedIDs = newIDs
        sourceIndexChanged = indexChanged
        guard !clusters.isEmpty else {
            // Nothing new since last time (or no located photos at all). Tell the two apart: if we
            // skipped already-scanned located assets, the user is simply caught up, not broken.
            ScannedAssetsStore.add(newIDs)
            checkpoint.clear()
            photosAllCaughtUp = !alreadyScanned.isEmpty
            Log.imports.info("Photos import empty: caughtUp=\(self.photosAllCaughtUp, privacy: .public), skipped=\(alreadyScanned.count, privacy: .public)")
            if indexChanged { NotificationCenter.default.post(name: .photoIndexDidChange, object: nil) }
            phase = .empty
            return
        }
        // Resolve every cluster offline via the bundled gazetteer (no network, no rate
        // limit, no cap) so all countries come through, not just the most-photographed.
        let places = clustersToPlaces(clusters)
        await finish(with: places, revealAnimation: true)
        if phase == .empty { checkpoint.clear() }
    }

    /// Forget the scanned-asset watermark and re-run the Photos import from scratch, so a user who
    /// is "all caught up" can force a full re-scan of their whole library from the empty screen.
    func prepareForFullPhotoRescan() {
        guard source == .photos else { return }
        // Phase comes first deliberately. `progress`, `scanProcessed`, and `scanTotal` each publish
        // a Live Activity snapshot; none of those reset snapshots may inherit the old terminal
        // `.empty` phase and accidentally close the activity before the scan begins.
        phase = .requesting
        progress = 0
        scanProcessed = 0
        scanTotal = 0
        photosAllCaughtUp = false
        startedAt = Date()
    }

    func rescanAllPhotos() async {
        guard source == .photos else { return }
        Log.imports.info("Photos import: full re-scan requested (clearing scanned watermark)")
        prepareForFullPhotoRescan()
        ScannedAssetsStore.reset()
        ImportCheckpointRepository.shared.clear()
        await runPhotos()
    }

    private func runImmich() async {
        guard let client = ImmichConfig.client() else {
            errorText = "Connect your Immich server first (Record → Add locations from Immich Server media)."
            phase = .error
            return
        }
        phase = .importing
        let checkpoint = ImportCheckpointRepository.shared
        checkpoint.begin(kind: .immich, sourceIdentity: client.checkpointIdentity)
        do {
            let pending = checkpoint.pending
            let accumulated = checkpoint.immichAssets()
            scanProcessed = pending?.processed ?? 0
            scanTotal = pending?.total ?? 0
            let assets: [ImmichLocatedAsset]
            if pending?.downloadComplete == true {
                assets = accumulated
                progress = 0.5
                Log.imports.info("Immich import resumed from a completed \(assets.count, privacy: .public)-asset checkpoint")
            } else {
                assets = try await client.locatedAssets(
                    startPage: pending?.nextPage ?? 1,
                    scannedAtStart: pending?.processed ?? 0,
                    accumulated: accumulated,
                    progress: { scanned, total in
                        self.scanProcessed = scanned
                        self.scanTotal = total
                        if total > 0 { self.progress = min(0.5, Double(scanned) / Double(total) * 0.5) }
                    },
                    onPage: { pageAssets, nextPage, scanned, total, complete in
                        checkpoint.appendImmichAssets(
                            pageAssets, nextPage: nextPage, processed: scanned,
                            total: total, downloadComplete: complete
                        )
                    }
                )
            }
            guard !Task.isCancelled else { return }
            totalItems = assets.count
            // Cache each Immich asset (namespaced id + coordinate/date) into the same per-asset store
            // the Photos import uses, so the place inspector can show its thumbnail and the photo-map
            // rebuild + per-image exclusion treat Immich exactly like local photos.
            var cache: [String: PhotoMeta] = [:]
            for a in assets where !(a.lat == 0 && a.lon == 0) {
                // Immich exposes the capture device (EXIF model) but not GPS altitude/speed.
                cache[PhotoMetadataStore.immichKey(a.id)] =
                    PhotoMeta(lat: a.lat, lon: a.lon, date: a.date, device: a.device, altitude: nil, speed: nil,
                              screenshot: false, edited: false)
            }
            // Persist off-main: the cache re-encode is multi-MB once a big library is indexed.
            sourceIndexChanged = await Task.detached(priority: .userInitiated) {
                !PhotoIndexCoordinator.replaceImmich(with: cache).isEmpty
            }.value
            Log.imports.info("Immich: \(assets.count, privacy: .public) located assets fetched, \(cache.count, privacy: .public) cached")
            let points = assets.map {
                LocatedPoint(lat: $0.lat, lon: $0.lon, date: $0.date,
                             city: nilIfEmpty($0.city), state: nilIfEmpty($0.state), country: nilIfEmpty($0.country))
            }
            guard !points.isEmpty else {
                if sourceIndexChanged { NotificationCenter.default.post(name: .photoIndexDidChange, object: nil) }
                checkpoint.clear()
                phase = .empty
                return
            }
            // Resolve via the SAME gazetteer cluster path as Photos / Google Drive, so the import and
            // the later cache-based rebuild produce identical places (otherwise the rebuild would prune
            // and recreate them differently).
            await finish(with: ImportEngine.clustersToPlaces(ImportEngine.photoCityClusters(points)))
            if phase == .empty { checkpoint.clear() }
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription
                ?? String(localized: "Couldn't read the response from Immich.")
            phase = .error
        }
    }

    private func finish(with places: [InferredPlace], revealAnimation: Bool = true) async {
        // Reverse-geocode off-main; a multi-thousand-place file import used to stall the UI here.
        resolved = await Task.detached(priority: .userInitiated) { ImportEngine.resolve(places) }.value
        guard !Task.isCancelled else { return }
        lensLocales = [(.visited, resolved)]
        countryVisits = aggregate(resolved)
        if source == .photos {
            let finalCountries = Set(countryVisits.map(\.iso2))
            detectedCountries.removeAll { !finalCountries.contains($0) }
        }
        Log.imports.info("Import finish: \(places.count) places → \(self.resolved.count) locales in \(self.countryVisits.count) countries")
        guard !countryVisits.isEmpty || (flightLog?.stops.isEmpty == false && !resolved.isEmpty) else {
            if case .airbnb = source {
                errorText = String(localized: "No Airbnb stays could be located. Listings may be unavailable or your search history may have no matching dates.")
                phase = .error
            } else {
                phase = .empty
            }
            return
        }
        if revealAnimation {
            await revealCountries()           // paced reveal for instant sources (Immich, files, API)
        } else {
            detectedCountries = countryVisits.map(\.iso2)   // Photos already revealed live during geocoding
            progress = 1
        }
        guard !Task.isCancelled else { return }
        phase = .review
    }

    /// Pace the flag reveal so countries pop in over a few seconds.
    private func revealCountries() async {
        let alreadyVisible = Set(detectedCountries)
        let unrevealed = countryVisits.filter { !alreadyVisible.contains($0.iso2) }
        let n = unrevealed.count
        guard n > 0 else { progress = 1; return }
        let perDelay = max(0.04, min(0.18, 3.5 / Double(n)))
        // Ramp from wherever the bar already is (≈0.5 after a photo/Immich scan, or 0 for
        // sources with no scan phase like Nomads and file imports) up to 1, so it never jumps.
        let start = progress
        for (i, visit) in unrevealed.enumerated() {
            guard !Task.isCancelled else { return }
            detectedCountries.append(visit.iso2)
            progress = start + (1 - start) * Double(i + 1) / Double(n)
            try? await Task.sleep(for: .seconds(perDelay))
        }
        progress = 1
    }

    /// Called only by the owned photo worker, with discoveries rather than partial saved marks.
    func showPhotoCountryPreview(_ countries: [String]) {
        guard source == .photos, phase == .importing, !Task.isCancelled else { return }
        let existing = Set(detectedCountries)
        detectedCountries.append(contentsOf: countries.filter { !existing.contains($0) })
    }

    /// Commit the included countries' full hierarchy (country + region + city + airport)
    /// as visited marks, deduped against existing marks, then compute world stats.
    func commit(into marks: MarkController, context: ModelContext, appState: AppState) {
        switch source {
        case .been, .tripIt, .backup, .backupBatch, .templated, .templatedBatch:
            commitBackup(into: marks, context: context, appState: appState)
            return
        default: break
        }
        let batch = PhotoImportBatch(photoCount: totalItems, note: source.batchNote)
        let included = Set(countryVisits.filter(\.include).map(\.iso2))
        let groups = lensLocales.isEmpty ? [(status: TravelStatus.visited, locales: resolved)] : lensLocales
        var created: [PlaceMark] = []
        var snapshotKeys = Set<String>()
        var historyBeforeByID: [UUID: BackupService.MarkDTO] = [:]
        var historyAffectedRows: [UUID: PlaceMark] = [:]
        var completedPlanIDs = Set<UUID>()
        let historyTrips = SavedTripStore.shared.trips
        for group in groups {
            let filtered = group.locales.filter { included.contains($0.countryISO2) || $0.airportOnly }
            guard !filtered.isEmpty else { continue }
            let groupKeys = Set(filtered.map {
                "\($0.kind.rawValue):\($0.gazetteerID):\(group.status.rawValue)"
            })
            snapshotKeys.formUnion(groupKeys)
            for mark in marks.marks where groupKeys.contains(MarkController.key(mark)) {
                historyBeforeByID[mark.id] = BackupService.MarkDTO(mark)
                historyAffectedRows[mark.id] = mark
            }
            if group.status != .next, !appState.testImportsEnabled {
                for plan in ImportEngine.completedPlans(filtered, existing: marks.marks) {
                    historyBeforeByID[plan.id] = BackupService.MarkDTO(plan)
                    completedPlanIDs.insert(plan.id)
                }
            }
            created += ImportEngine.merge(filtered, into: context, existing: marks.marks,
                                          profile: marks.profile, source: source.entrySource, status: group.status,
                                          completePlans: !appState.testImportsEnabled,
                                          dataOrigin: { if case .googleDrive = source { return .google }; return .independent }())
        }
        if let sourceID = source.snapshotSourceID {
            ImportedSourceSnapshotStore.reconcile(sourceID: sourceID, currentKeys: snapshotKeys,
                                                   created: created, allMarks: marks.marks + created,
                                                   context: context)
        }
        batch.createdMarkIDs = created.map(\.id)
        // Test imports: tag these marks for auto-removal after 10 minutes so a new import source can be
        // tried without polluting the real profile (see the Advanced "Test imports" toggle).
        if appState.testImportsEnabled { TestImportStore.record(markIDs: batch.createdMarkIDs) }
        context.insert(batch)
        do {
            if !appState.testImportsEnabled { try flightLog?.stage(in: context) }
            try context.save()
        } catch {
            context.rollback()
            errorText = String(localized: "The import could not be saved. None of its reviewed changes were applied.")
            phase = .error
            Log.imports.error("Import commit failed atomically: \(error.localizedDescription, privacy: .public)")
            return
        }
        let historyAfter = (Array(historyAffectedRows.values) + created)
            .filter { !completedPlanIDs.contains($0.id) }.map(BackupService.MarkDTO.init)
        let result = ImportOutcome.reviewed(source: source.stableTitle,
            before: Array(historyBeforeByID.values), after: historyAfter,
            skipped: skippedSourceItems, attention: nil)
        outcome = result
        ImportOutcomeStore.shared.record(result)
        TravelChangeHistoryStore.shared.record(TravelChangeHistory.Entry(
            id: UUID(), date: .now,
            title: String(localized: "Imported from \(source.stableTitle)"),
            before: Array(historyBeforeByID.values), after: historyAfter,
            tripsBefore: historyTrips, tripsAfter: SavedTripStore.shared.trips,
            importBatchIDsBefore: [], importBatchIDsAfter: [batch.id]))
        marks.reload()
        // Remember the photo assets we scanned so the next import only processes new ones.
        if !newlyScannedIDs.isEmpty { ScannedAssetsStore.add(newlyScannedIDs) }
        if source == .photos || source == .immich { ImportCheckpointRepository.shared.clear() }
        if case .yandexDisk = source { ImportCheckpointRepository.shared.clear() }
        importedCount = created.count
        if source.entrySource == .photo {
            NotificationCenter.default.post(name: .photoIndexDidChange, object: nil)
        }
        Log.imports.info("Import commit: created \(created.count) marks (country+region+city+airport) from \(self.source.title, privacy: .public)")

        let codes = marks.countryCodes(status: .visited)
        worldCountries = appState.countedCount(codes)
        worldContinents = appState.continentCount(codes)
        worldPercent = appState.worldPercent(codes)
        worldDenominator = appState.worldDenominator
    }

    /// A successful empty replaceable-source response has no review screen to commit from, but it
    /// still authoritatively means that source no longer contributes any places.
    func reconcileEmptySnapshot(into marks: MarkController, context: ModelContext) {
        guard hasAuthoritativeEmptySnapshot, let sourceID = source.snapshotSourceID else { return }
        hasAuthoritativeEmptySnapshot = false
        ImportedSourceSnapshotStore.reconcile(sourceID: sourceID, currentKeys: [], created: [],
                                               allMarks: marks.marks, context: context)
        context.saveLogging()
        marks.reload()
    }

    // MARK: Aggregation

    /// One country summary per country for the review screen, built from the resolved locales.
    private func aggregate(_ locales: [ResolvedLocale]) -> [CountryVisit] {
        let gaz = GazetteerService.shared
        var map: [String: CountryVisit] = [:]
        for loc in locales {
            let iso = loc.countryISO2
            guard !iso.isEmpty else { continue }
            if var visit = map[iso] {
                if loc.kind != .country { visit.placeCount += 1 }
                if let s = loc.firstDate { visit.startDate = min(visit.startDate ?? s, s) }
                if let e = loc.lastDate { visit.endDate = max(visit.endDate ?? e, e) }
                map[iso] = visit
            } else {
                map[iso] = CountryVisit(iso2: iso, name: gaz.countryName(forISO2: iso) ?? iso,
                                        startDate: loc.firstDate, endDate: loc.lastDate,
                                        placeCount: loc.kind == .country ? 0 : 1)
            }
        }
        return map.values.sorted {
            ($0.startDate ?? .distantPast, $0.name) > ($1.startDate ?? .distantPast, $1.name)
        }
    }

    // MARK: Photos source

    /// Enumerate located photos (skipping ones already scanned), then spatially cluster the
    /// new ones. The big PHAsset fetch + enumerate runs OFF the main actor so the UI never
    /// freezes on a huge library; returns the clusters plus the asset ids seen this run.
    private func scanAndClusterPhotos(skip: Set<String>,
                                      resumedMetas: [String: PhotoMeta],
                                      resumedAssetIDs: Set<String>,
                                      checkpoint: ImportCheckpointRepository) async ->
        (clusters: [PhotoCluster], newIDs: [String], indexChanged: Bool) {
        // 1) Enumerate the (possibly huge) library OFF the main actor. fetchAssets +
        //    enumerateObjects over 100k+ assets blocks for several seconds; doing it on the main
        //    actor froze the app right after the import view appeared (the globe kept animating
        //    but nothing responded). Detaching it keeps the app responsive while we collect the
        //    new located assets.
        let snapshot = await Self.locatedNewAssets(skip: skip)
        let newAssets = snapshot.assets
        let newAssetIDs = Set(newAssets.map(\.localIdentifier))
        let validResumedAssetIDs = resumedAssetIDs
            .intersection(snapshot.currentLocatedIDs)
            .subtracting(newAssetIDs)
        let validResumedMetas = resumedMetas.filter { validResumedAssetIDs.contains($0.key) }
        guard !Task.isCancelled, snapshot.isComplete else { return ([], [], false) }
        guard !newAssets.isEmpty || !validResumedMetas.isEmpty else {
            let removed = PhotoLibraryAssetScanner.complete(snapshot)
            checkpoint.update(processed: 0, total: 0, downloadComplete: true)
            return ([], [], !removed.isEmpty)
        }
        // 2) Read + cache each one's metadata (device, altitude/speed, screenshot/edited) so the
        //    Record Settings filters can act on it now and on later rebuilds. This is by far the
        //    dominant phase, so it spans most of the bar (0 → 0.9) — the percentage tracks
        //    "X of Y photos" instead of lagging far behind it (it used to cap at 0.4, so a
        //    half-read 180k library showed ~24%).
        let resumedCount = validResumedAssetIDs.count
        scanTotal = resumedCount + newAssets.count
        scanProcessed = resumedCount
        checkpoint.update(processed: resumedCount, total: scanTotal)
        // Detached: the per-asset EXIF reads are the dominant import phase and must not run as
        // main-actor jobs (readMetas is nonisolated, so it runs wherever the caller puts it).
        // Progress hops back to the main actor explicitly.
        let countryPreview = PhotoImportCountryPreview()
        let worker = Task.detached(priority: .userInitiated) {
            let resumedCountries = await countryPreview.consume(validResumedMetas)
            await self.showPhotoCountryPreview(resumedCountries)
            return await PhotoMetadataStore.readMetas(for: newAssets) { processed, _ in
                Task { @MainActor in
                    let combined = resumedCount + processed
                    self.scanProcessed = combined
                    self.progress = self.scanTotal > 0
                        ? Double(combined) / Double(self.scanTotal) * 0.9 : 0
                }
            } onBatch: { batch, batchAssetIDs, processed, _ in
                let combined = resumedCount + processed
                checkpoint.appendPhotoMetas(
                    batch, processedAssetIDs: batchAssetIDs,
                    processed: combined, total: resumedCount + newAssets.count
                )
            } onPreview: { metadata in
                let countries = await countryPreview.consume(metadata)
                await self.showPhotoCountryPreview(countries)
            }
        }
        let scannedMetas = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled else { return ([], [], false) }
        var metas = validResumedMetas
        metas.merge(scannedMetas) { _, newest in newest }
        checkpoint.update(processed: scanTotal, total: scanTotal, downloadComplete: true)
        let ids = Array(metas.keys)
        // 3) Persist the cache and apply the per-asset filters OFF-MAIN (the cache re-encode is
        //    multi-MB at scale), then cluster the survivors (0.9 → 0.96).
        let processed = await CancellableImportWork.run(priority: .userInitiated) {
            guard !Task.isCancelled else { return (points: [LocatedPoint](), changed: false) }
            let existing = PhotoMetadataStore.load()
            let changed = Set(metas.compactMap { key, value in
                existing[key] == nil || existing[key] == value ? nil : key
            })
            ConstellationIndex.remove(changed)
            ScannedAssetsStore.remove(changed)
            PhotoMetadataStore.merge(metas)
            let removed = PhotoLibraryAssetScanner.complete(snapshot)
            return (points: PhotoMetadataStore.filteredPoints(metas), changed: !changed.isEmpty || !removed.isEmpty)
        }
        guard !Task.isCancelled else { return ([], [], false) }
        let pts = processed.points
        let indexChanged = processed.changed
        totalItems = pts.count
        guard !pts.isEmpty else { return ([], ids, indexChanged) }
        // Grid-bucket clustering is O(n); the old greedy nearest-cluster scan was O(n × clusters),
        // which dragged hard once a large library produced many clusters.
        let clusters = ImportEngine.photoCityClusters(pts)
        progress = 0.96
        Log.imports.info("Photo scan: \(pts.count, privacy: .public) points -> \(clusters.count, privacy: .public) clusters")
        return (clusters.sorted { $0.count > $1.count }, ids, indexChanged)
    }

    private nonisolated static func photoCheckpointIdentity() -> String {
        let configuration = PhotoLibraryScopeStore.configuration()
        let albumIDs = configuration.albums.map(\.id).sorted().joined(separator: ",")
        return "\(configuration.mode.rawValue):\(albumIDs)"
    }

    /// Located image assets not already scanned, gathered on a background task so the big
    /// `PHAsset.fetchAssets` + `enumerateObjects` pass never blocks the main actor.
    private nonisolated static func locatedNewAssets(skip: Set<String>) async -> LocatedPhotoAssetSnapshot {
        await CancellableImportWork.run(priority: .userInitiated) {
            PhotoLibraryAssetScanner.locatedNewAssets(skip: skip)
        }
    }

    /// Turn photo clusters into resolvable places. Each cluster is just a coordinate;
    /// `resolve` expands it into country / region / city offline via the gazetteer.
    private func clustersToPlaces(_ clusters: [PhotoCluster]) -> [InferredPlace] {
        clusters.map { c in
            InferredPlace(name: "", subtitle: "", kind: .city, countryISO2: nil,
                          lat: c.lat, lon: c.lon, geoKey: Self.geoKey(c.lat, c.lon),
                          photoCount: c.count, firstDate: c.minDate, lastDate: c.maxDate, days: Array(c.days))
        }
    }

    // MARK: Immich source

    // MARK: Geo math

    nonisolated static func geoKey(_ lat: Double, _ lon: Double) -> String {
        "geo:\(String(format: "%.3f", lat)),\(String(format: "%.3f", lon))"
    }

    static func distanceKm(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let dLat = (lat2 - lat1) * .pi / 180
        let dLon = (lon2 - lon1) * .pi / 180
        let meanLat = (lat1 + lat2) / 2 * .pi / 180
        let x = dLon * cos(meanLat)
        return sqrt(x * x + dLat * dLat) * 6371.0
    }
}

private func nilIfEmpty(_ s: String?) -> String? { (s?.isEmpty ?? true) ? nil : s }

struct LocatedPoint: Sendable {
    let lat: Double, lon: Double
    let date: Date?
    let city: String?, state: String?, country: String?
}

/// A concrete gazetteer locale to commit as a mark (country / region / city / airport),
/// with its hierarchy filled in and dates/photo counts merged across contributing places.
struct ResolvedLocale: Sendable {
    var airportOnly: Bool { kind == .airport && countryISO2.isEmpty }
    let kind: PlaceKind
    let gazetteerID: String
    let name: String
    let countryISO2: String
    let regionCode: String?
    let continentCode: String?
    let lat: Double?
    let lon: Double?
    var firstDate: Date?
    var lastDate: Date?
    var photoCount: Int
    var days: Set<Date> = []
}

struct PhotoCluster: Sendable {
    var lat: Double, lon: Double, count: Int
    var minDate: Date?, maxDate: Date?
    var days: Set<Date> = []   // distinct startOfDay dates of the photos in this cluster

    init(_ p: LocatedPoint) {
        lat = p.lat; lon = p.lon; count = 1; minDate = p.date; maxDate = p.date
        if let d = p.date { days.insert(Calendar.current.startOfDay(for: d)) }
    }

    mutating func add(_ p: LocatedPoint) {
        let n = Double(count)
        lat = (lat * n + p.lat) / (n + 1)
        lon = (lon * n + p.lon) / (n + 1)
        count += 1
        if let d = p.date {
            minDate = min(minDate ?? d, d); maxDate = max(maxDate ?? d, d)
            days.insert(Calendar.current.startOfDay(for: d))
        }
    }
}

struct InferredPlace: Identifiable, Sendable {
    let id = UUID()
    var airportOnly = false
    let name: String, subtitle: String
    let kind: PlaceKind
    let countryISO2: String?
    /// Known gazetteer id when the parser has one (e.g. an airport's IATA), so the
    /// resolver can create that exact place. nil when only a coordinate/name is known.
    let gazetteerID: String?
    let lat: Double, lon: Double
    let geoKey: String
    let photoCount: Int
    let firstDate: Date?, lastDate: Date?
    /// Distinct calendar days (startOfDay) this place was present, for the time-spent feature.
    let days: [Date]

    nonisolated init(name: String, subtitle: String, kind: PlaceKind, countryISO2: String?,
                     lat: Double, lon: Double, geoKey: String, photoCount: Int, firstDate: Date?, lastDate: Date?,
                     gazetteerID: String? = nil, days: [Date] = []) {
        self.name = name; self.subtitle = subtitle; self.kind = kind
        self.countryISO2 = countryISO2; self.lat = lat; self.lon = lon
        self.geoKey = geoKey; self.photoCount = photoCount
        self.firstDate = firstDate; self.lastDate = lastDate
        self.gazetteerID = gazetteerID; self.days = days
    }

    init(placemark: CLPlacemark, cluster c: PhotoCluster) {
        let country = placemark.country ?? ""
        let admin = placemark.administrativeArea
        let city = placemark.locality
        let kind: PlaceKind
        let name: String
        if let city, !city.isEmpty { kind = .city; name = city }
        else if let admin, !admin.isEmpty { kind = .region; name = admin }
        else { kind = .country; name = country }
        self.init(name: name, subtitle: "", kind: kind, countryISO2: placemark.isoCountryCode,
                  lat: c.lat, lon: c.lon, geoKey: ImportModel.geoKey(c.lat, c.lon),
                  photoCount: c.count, firstDate: c.minDate, lastDate: c.maxDate, days: Array(c.days))
    }
}
