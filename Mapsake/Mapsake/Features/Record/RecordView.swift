//
//  RecordView.swift
//  Mapsake
//
//  Where places get in: add them by hand (search/browse), import from Photos or
//  Immich, or bring a map over from another app. A recent list rounds it out.
//  (Inventory, achievements, data ownership, and settings live under Profile.)
//

import SwiftUI
import UniformTypeIdentifiers
import OSLog

struct RecordView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(ImportCoordinator.self) private var importer
    @Environment(\.dismiss) private var dismiss

    @State private var sheet: RecordSheet?
    @State private var fileTarget: FileTarget?
    @State private var showFileImporter = false
    @State private var nomadPrompt = false
    @AppStorage("nomad.username") private var nomadUser = ""
    @State private var skratchPrompt = false
    @State private var skratchLink = ""
    @State private var pendingPick: FileTarget?
    @State private var pendingDriveFiles: [String]?
    @AppStorage(PhotoLibraryScopeStore.revisionKey) private var photoScopeRevision = 0

    /// One sheet for all Record presentations (multiple `.sheet` on one view is unreliable).
    /// The actual import runs through the app-level ImportCoordinator (so it can be minimized),
    /// not a local sheet case.
    enum RecordSheet: Identifiable {
        case help(HelpApp)
        case automation
        case recordSettings
        case googleDrive
        case yandexDisk
        case scanStamps
        case assistant
        var id: String {
            switch self {
            case .help(let a): "help:\(a.rawValue)"
            case .automation: "automation"
            case .recordSettings: "recordSettings"
            case .googleDrive: "googleDrive"
            case .yandexDisk: "yandexDisk"
            case .scanStamps: "scanStamps"
            case .assistant: "assistant"
            }
        }
    }

    /// Value-based route for pushing the Add-places browser (keeps the whole stack
    /// value-driven, so the continent → country drill-down resolves correctly).
    enum AddRoute: Hashable { case places, tripPlans }

    // HelpApp + FileTarget now live in Features/Import/ImportSources.swift (shared with the
    // first-run "Build visited travel map" screen).

    private var recentMarks: [RecordMarkPresentationRow] {
        RecordMarkPresentation.rows(marks.marks(status: appState.currentStatus))
    }
    private var immichConfigured: Bool { ImmichConfig.isConfigured }

    /// Per-lens empty-state title as a complete phrase so each language reads grammatically.
    private var emptyPlacesTitle: LocalizedStringKey {
        switch appState.currentStatus {
        case .visited: "No visited places yet"
        case .lived: "No lived places yet"
        case .next: "No next places yet"
        }
    }

    /// Current-lens marks as a country → region → city → airport tree (alphabetical),
    /// flattened to (mark, depth) rows for an indented List. Regions nest under their
    /// country, cities under their region, airports deepest; region-less places fall under
    /// the country.
    private var markTree: [(row: RecordMarkPresentationRow, depth: Int)] {
        let all = recentMarks
        func key(_ row: RecordMarkPresentationRow) -> String {
            row.mark.countryISO2 ?? row.mark.gazetteerID ?? ""
        }
        func alpha(_ a: RecordMarkPresentationRow, _ b: RecordMarkPresentationRow) -> Bool {
            a.mark.name.localizedCaseInsensitiveCompare(b.mark.name) == .orderedAscending
        }
        let countries = all.filter { $0.mark.kindRaw == PlaceKind.country.rawValue }
        // Pre-grouped by country (and by region within a country) once: the per-country
        // `filter` passes over all marks made this O(countries × marks) and visibly paused
        // the sheet on large maps.
        let regionsByISO = Dictionary(grouping: all.filter { $0.mark.kindRaw == PlaceKind.region.rawValue }, by: key)
        let citiesByISO = Dictionary(grouping: all.filter { $0.mark.kindRaw == PlaceKind.city.rawValue }, by: key)
        let airportsByISO = Dictionary(grouping: all.filter { $0.mark.kindRaw == PlaceKind.airport.rawValue }, by: key)
        let countryByISO = Dictionary(countries.map { (key($0), $0) }, uniquingKeysWith: { a, _ in a })
        let isoCodes = Set(all.map(key)).subtracting([""])
        let sortedISO = isoCodes.sorted {
            (countryByISO[$0]?.mark.name ?? $0).localizedCaseInsensitiveCompare(
                countryByISO[$1]?.mark.name ?? $1) == .orderedAscending
        }
        var out: [(RecordMarkPresentationRow, Int)] = []
        for code in sortedISO {
            if let cm = countryByISO[code] { out.append((cm, 0)) }
            let regs = (regionsByISO[code] ?? []).sorted(by: alpha)
            let cits = citiesByISO[code] ?? []
            let airs = airportsByISO[code] ?? []
            let citsByRegion = Dictionary(grouping: cits.filter { $0.mark.regionCode != nil }, by: { $0.mark.regionCode! })
            let airsByRegion = Dictionary(grouping: airs.filter { $0.mark.regionCode != nil }, by: { $0.mark.regionCode! })
            var usedCity = Set<UUID>(), usedAir = Set<UUID>()
            for r in regs {
                out.append((r, 1))
                guard let rid = r.mark.gazetteerID else { continue }
                for c in (citsByRegion[rid] ?? []).sorted(by: alpha) {
                    out.append((c, 2)); usedCity.insert(c.mark.id)
                }
                for a in (airsByRegion[rid] ?? []).sorted(by: alpha) {
                    out.append((a, 3)); usedAir.insert(a.mark.id)
                }
            }
            for c in cits.filter({ !usedCity.contains($0.mark.id) }).sorted(by: alpha) { out.append((c, 2)) }
            for a in airs.filter({ !usedAir.contains($0.mark.id) }).sorted(by: alpha) { out.append((a, 3)) }
        }
        return out
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        PhotoLibraryScopeView(purpose: .importPhotos)
                    } label: {
                        photoImportRow
                    }
                    .accessibilityIdentifier("record.photosImport")

                    NavigationLink { ImportedRoutesView() } label: {
                        Label("GPX Routes", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    }.accessibilityIdentifier("record.gpxRoutes")

                    NavigationLink {
                        CalendarNextView(initialSource: .device).environment(marks)
                    } label: {
                        sourceRow(title: "Calendar", logo: "logo_apple_calendar")
                    }
                    .accessibilityIdentifier("record.appleCalendar")

                    NavigationLink {
                        BatchFileImportView()
                    } label: {
                        importRow(title: "JSON, CSV, Excel, HTML, GPX",
                                  subtitle: "Review places from files and web addresses",
                                  logo: "logo_files")
                    }
                    .accessibilityIdentifier("record.batchImport")

                } header: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Device")
                        Text("Import from multiple sources to get as much coverage as possible.")
                            .textCase(nil).font(.callout).foregroundStyle(Theme.explanatoryText)
                    }
                }

                Section {
                    importAppRow("Airbnb", logo: "logo_airbnb") {
                        Log.imports.info("Opening Airbnb import help")
                        sheet = .help(.airbnb)
                    }
                    importAppRow("Been", systemImage: "map.fill") {
                        Log.imports.info("Opening Been import help")
                        sheet = .help(.been)
                    }
                    awaitingApprovalRow("Expedia", logo: "logo_expedia")
                    importAppRow("FlightRadar24", logo: "logo_flightradar24") {
                        Log.imports.info("Opening FlightRadar24 import help")
                        sheet = .help(.flightradar24)
                    }
                    importAppRow("Flighty", logo: "logo_flighty") {
                        Log.imports.info("Opening Flighty import help")
                        sheet = .help(.flighty)
                    }
                    importAppRow("ForeFlight", logo: "logo_foreflight") {
                        Log.imports.info("Opening ForeFlight import help")
                        sheet = .help(.foreflight)
                    }
                    NavigationLink {
                        CalendarNextView(initialSource: .google).environment(marks)
                    } label: {
                        sourceRow(title: "Google Calendar", logo: "logo_google_calendar")
                    }
                    .accessibilityIdentifier("record.googleCalendar")
                    if GoogleDriveConfig.isConfigured {
                        Button { sheet = .googleDrive } label: {
                            importRow(title: "Google Drive",
                                      subtitle: "Choose photos and read location tags") { GoogleDriveLogo() }
                        }
                        .buttonStyle(.pressable)
                        .accessibilityIdentifier("record.googleDrive")
                    }
                    NavigationLink {
                        ImmichSettingsView()
                    } label: {
                        importRow(title: "Immich",
                                  subtitle: immichConfigured ? "Connected, pull located media" : "Connect your self-hosted server",
                                  logo: "logo_immich")
                    }
                    importAppRow("Nomads (NomadList)", logo: "logo_nomadlist") { nomadPrompt = true }
                    importAppRow("Polarsteps", logo: "logo_polarsteps") { openFile(.polarsteps) }
                    importAppRow("Skratch", logo: "logo_skratch") { skratchLink = ""; skratchPrompt = true }
                    importAppRow("TripIt", logo: "logo_tripit") {
                        Log.imports.info("Opening TripIt import help")
                        sheet = .help(.tripIt)
                    }
                    .accessibilityIdentifier("record.tripit")
                    importAppRow("Tripsy", logo: "logo_tripsy") {
                        Log.imports.info("Opening Tripsy import help")
                        sheet = .help(.tripsy)
                    }
                    importAppRow("Visited: Travel Tracker & Map", logo: "logo_visited") {
                        Log.imports.info("Opening Visited import help")
                        sheet = .help(.visited)
                    }
                    importAppRow("Yandex Disk", logo: "logo_yandex_disk") { sheet = .yandexDisk }
                        .accessibilityIdentifier("record.yandex")
                } header: {
                    Text("Third party")
                } footer: {
                    Text("Bring your map from Nomads, Visited, Flighty / FlightRadar24 (flights become countries), TripIt, Tripsy, Polarsteps, or Airbnb. We read your countries, places, and dates, and skip anything we don't recognize.")
                }

                Section {
                    NavigationLink(value: AddRoute.places) {
                        importRow(title: "Manually Add Places",
                                  subtitle: "Search countries, regions, cities & airports",
                                  systemImage: "plus.magnifyingglass")
                    }
                    NavigationLink { ImportOutcomeHistoryView() } label: {
                        Label("Recent import results", systemImage: "checklist")
                    }
                }

                Section("Your \(appState.currentStatus.title) places") {
                    // Bound once: the tree groups + sorts every mark, and evaluating the computed
                    // property per use rebuilt it twice (three times with a delete) per render.
                    let tree = markTree
                    if tree.isEmpty {
                        ContentUnavailableView(emptyPlacesTitle, systemImage: "mappin.slash",
                                               description: Text("Tap Manually Add Places above, or import from Photos."))
                    } else {
                        ForEach(tree, id: \.row.mark.id) { item in
                            NavigationLink(value: PlaceNav.savedMark(
                                GazetteerPlace(from: item.row.mark), id: item.row.mark.id,
                                status: item.row.mark.status
                            )) {
                                RecentMarkRow(row: item.row, depth: item.depth)
                            }
                        }
                        .onDelete { offsets in
                            for i in offsets { marks.delete(tree[i].row.mark) }
                        }
                    }
                }
            }
            .navigationTitle("Record")
            .frameContext("record")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 0) {
                        Button { sheet = .automation } label: {
                            AdaptiveToolbarLabel("Automation", symbol: "wand.and.rays")
                        }
                        .accessibilityLabel("Automatic updates")
                        .accessibilityIdentifier("record.automation")
                        Button { sheet = .scanStamps } label: {
                            AdaptiveToolbarLabel("Stamps", symbol: "seal.fill")
                        }
                        .accessibilityLabel("Scan passport stamps")
                        .accessibilityIdentifier("record.scanStamps")
                        Button { sheet = .assistant } label: {
                            AdaptiveToolbarLabel("Describe", symbol: "apple.intelligence")
                        }
                        .accessibilityLabel("Describe your changes")
                        .accessibilityIdentifier("record.assistant")
                        // Value navigation, like Add places. A presentation flag here re-evaluated
                        // the pushed planner in a loop on the closed Duo display.
                        NavigationLink(value: AddRoute.tripPlans) {
                            AdaptiveToolbarLabel("Next trips", symbol: "calendar.badge.plus")
                        }
                        .accessibilityLabel("Next trips")
                        .accessibilityIdentifier("record.tripPlans")
                    }
                    .buttonStyle(.plain)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { sheet = .recordSettings } label: {
                        AdaptiveToolbarLabel("Photo filters", symbol: "line.3.horizontal.decrease")
                    }
                    .accessibilityLabel("Photo filters")
                    .accessibilityIdentifier("record.photoFilters")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                        .labelStyle(.iconOnly)
                }
            }
            .navigationDestination(for: AddRoute.self) { route in
                switch route {
                case .places: AddPlacesView()
                case .tripPlans:
                    TripPlansView().onAppear { Log.ui.info("Opened Next trips from the Record toolbar") }
                }
            }
            .navigationDestination(for: PlaceNav.self) { nav in
                switch nav {
                case .browse(let place): BrowseDestination(place: place)
                case .detail(let place): PlaceDetailView(place: place)
                case .savedMark(let place, let id, let status):
                    PlaceDetailView(place: place, preferredMarkID: id,
                                    preferredStatus: status)
                }
            }
            .sheet(item: $sheet, onDismiss: handleSheetDismiss) { which in
                switch which {
                case .help(let app):
                    ImportHelpView(
                        appName: app.name,
                        intro: app.intro,
                        steps: app.steps,
                        requestURL: app.requestURL,
                        onChooseFile: { pendingPick = app.fileTarget; sheet = nil }
                    )
                case .automation:
                    AutomationSettingsView().environment(appState).environment(marks)
                case .recordSettings:
                    RecordSettingsView().environment(appState).environment(marks)
                case .yandexDisk:
                    YandexDiskImportView().environment(importer)
                case .googleDrive:
                    GoogleDriveImportView { ids in
                        pendingDriveFiles = ids
                        sheet = nil
                    }
                case .scanStamps:
                    StampScanView().environment(appState).environment(marks)
                case .assistant:
                    RecordAssistantView().environment(appState).environment(marks)
                }
            }
            .fileImporter(isPresented: $showFileImporter,
                          allowedContentTypes: fileTarget?.types ?? [.data]) { handleFile($0) }
            .alert("Import from Nomads", isPresented: $nomadPrompt) {
                TextField("nomads.com username", text: $nomadUser)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Import") {
                    let u = nomadUser.trimmingCharacters(in: .whitespaces)
                    if !u.isEmpty { nomadUser = u; presentImport(.nomadList(u)) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Enter your nomads.com (NomadList) username to pull your trips. We'll remember it for next time.")
            }
            .alert("Import from Skratch", isPresented: $skratchPrompt) {
                TextField("Paste your Skratch share link", text: $skratchLink)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Import") {
                    let link = skratchLink.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !link.isEmpty { presentImport(.skratch(link)) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("On Skratch, open your Passport, tap Share, then Copy. Paste the copied link here and we'll import your countries (visited, want to visit, and lived).")
            }
        }
        .recentChangesPresentation()
        // Publish the sheet dismiss so any pushed detail screen can offer a "Done" that closes the
        // whole flow back to Atlas (instead of backing out one level at a time).
        .environment(\.recordFlowDismiss, { dismiss() })
        .onAppear {
            appState.currentStatus = .visited
            Log.imports.debug("Opened Record in Visited mode")
        }
    }

    // MARK: Rows

    private var photoImportRow: some View {
        HStack(spacing: 12) {
            ServiceIcon("logo_photos").frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("Photos").foregroundStyle(appState.accent)
                Text(PhotoLibraryScopeStore.summary())
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        // Reading the revision makes this row refresh after a device-local scope edit.
        .id(photoScopeRevision)
    }

    private func sourceRow(title: LocalizedStringKey, logo: String) -> some View {
        HStack(spacing: 12) {
            ServiceIcon(logo).frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title).foregroundStyle(appState.accent)
        }
    }

    @ViewBuilder
    private func importRow(title: LocalizedStringKey, subtitle: LocalizedStringKey, systemImage: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(appState.accent)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: systemImage).foregroundStyle(appState.accent)
        }
    }

    /// Import row with a service icon.
    @ViewBuilder
    private func importRow(title: LocalizedStringKey, subtitle: LocalizedStringKey, logo: String) -> some View {
        HStack(spacing: 12) {
            ServiceIcon(logo).frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(appState.accent)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// Import row variant that draws a vector logo (for brands we don't bundle a PNG for).
    @ViewBuilder
    private func importRow<L: View>(title: LocalizedStringKey, subtitle: LocalizedStringKey, @ViewBuilder logo: () -> L) -> some View {
        HStack(spacing: 12) {
            logo().frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(appState.accent)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func importAppRow(_ name: String, logo: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ServiceIcon(logo).frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(name).foregroundStyle(appState.accent)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
    }

    @ViewBuilder
    private func importAppRow(_ name: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .foregroundStyle(.white)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.blue))
                Text(name).foregroundStyle(appState.accent)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
    }

    @ViewBuilder
    private func awaitingApprovalRow(_ name: String, logo: String) -> some View {
        HStack(spacing: 12) {
            ServiceIcon(logo).frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous)).opacity(0.5)
            Text(name).foregroundStyle(.secondary)
            Spacer()
            Text("Awaiting approval").font(.caption).foregroundStyle(.tertiary)
        }
    }

    // MARK: Import plumbing

    private func openFile(_ target: FileTarget) {
        Log.imports.info("Opening file picker for \(String(describing: target), privacy: .public)")
        fileTarget = target
        showFileImporter = true
    }

    private func handleFile(_ result: Result<URL, Error>) {
        guard let target = fileTarget, case let .success(url) = result else {
            Log.imports.debug("File pick cancelled or no target")
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let tmp = TemporaryFileStore.makeURL(fileName: url.lastPathComponent)
        try? FileManager.default.removeItem(at: tmp)
        guard (try? FileManager.default.copyItem(at: url, to: tmp)) != nil else {
            Log.imports.error("Failed to copy picked file \(url.lastPathComponent, privacy: .public)")
            return
        }
        fileTarget = nil
        presentImport(target.source(tmp))
    }

    /// Open the file picker after the help sheet finishes dismissing.
    private func handleSheetDismiss() {
        if let ids = pendingDriveFiles {
            pendingDriveFiles = nil
            presentImport(.googleDrive(ids))
            return
        }
        guard let target = pendingPick else { return }
        pendingPick = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            openFile(target)
        }
    }

    /// Start the import via the app-level coordinator (so it can be minimized + survive). A short
    /// beat lets any file picker / alert finish dismissing first (its cover is dropped mid-dismiss).
    private func presentImport(_ source: ImportSource) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            importer.start(source)
        }
    }
}

private struct RecentMarkRow: View {
    let row: RecordMarkPresentationRow
    var depth: Int = 0
    @Environment(AppState.self) private var appState

    private var mark: PlaceMark { row.mark }

    var body: some View {
        HStack(spacing: 12) {
            // Countries show their real flag emoji; everything else uses a kind glyph.
            if mark.kind == .country {
                Text(countryFlag(mark.countryISO2 ?? mark.gazetteerID ?? ""))
                    .font(.title3)
                    .frame(width: 26)
            } else {
                Image(systemName: mark.kind.systemImage)
                    .frame(width: 26)
                    .foregroundStyle(appState.accent(for: mark.status))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(mark.localizedName)
                    .font(depth == 0 ? .body.weight(.semibold) : .body)
                    .foregroundStyle(depth >= 2 ? .secondary : .primary)
                if let s = mark.localizedSubtitle, !s.isEmpty {
                    Text(s).font(.caption).foregroundStyle(.secondary)
                }
                if row.storedRecordCount > 1 {
                    Text("\(row.storedRecordCount) matching records preserved")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                if row.visitWindows.count > 1 {
                    Text("\(row.visitWindows.count) detected visits")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(mark.kind.title)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.leading, CGFloat(depth) * 18)
    }
}

#Preview {
    RecordView()
        .environment(AppState())
        .environment(MarkController())
        .environment(ProManager())
        .preferredColorScheme(.dark)
}
