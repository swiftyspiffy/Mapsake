//
//  ManageDataView.swift
//  Mapsake
//
//  Full data ownership in one place: export your places + profile + settings as JSON (lossless),
//  CSV, Excel, a viewable HTML page, a shareable PDF, or a raw owned-data ZIP. Friends and logs are never
//  part of a backup. Replaces the old loose export/restore buttons (and their flickering share
//  sheet) with a stable, single screen.
//

import SwiftUI
import OSLog
import SwiftData
#if targetEnvironment(macCatalyst)
import CoreTransferable
import UniformTypeIdentifiers
#endif

struct ManageDataView: View {
    @Environment(AppState.self) private var appState
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var maplightChunks: [MaplightChunk]
    @Query(filter: #Predicate<SyncedConfigurationRecord> { $0.key.starts(with: "personal.") }) private var configurationRecords: [SyncedConfigurationRecord]

    @State private var shareItem: ShareableFile?
    #if targetEnvironment(macCatalyst)
    @State private var macExport: MacDataExport?
    @State private var showMacExport = false
    #endif
    @State private var rawArchiveToClean: URL?
    @State private var pendingExport: DataExportFormat?
    @State private var authorizedExport: DataExportFormat?
    @State private var showDeleteConfirm = false
    @State private var deleting = false
    @State private var deleteFailed = false
    @State private var syncStatus = DataSyncStatus.shared
    @State private var rawExportInProgress = false
    @State private var pdfExportInProgress = false
    @State private var exportError: String?
    @State private var showPDFOptions = false
    @State private var pdfOptions = PDFTravelReportOptions.default

    private var accent: Color { appState.accent }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    ICloudSyncStatusView()
                } label: {
                    Label {
                        Text(syncStatus.title).font(.headline)
                    } icon: {
                        Image(systemName: syncStatus.symbol)
                            .foregroundStyle(syncStatus.needsAttention ? Color.orange
                                : (syncStatus.modelStoreMode == .cloud && syncStatus.accountState == .available
                                    ? Color.green : Color.orange))
                    }
                }
                .accessibilityIdentifier("manageData.iCloudStatus")
            } header: {
                Text("iCloud sync")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Syncs through iCloud: places and notes, private Maplight origins, profile picture, banner and homes, friends, public-link settings, passports, trips, parks and heritage marks, exclusions, Photo Explorer organization and searches, and app settings.")
                    Text("Stays on this device: your photos, rebuilt photo indexes, cached thumbnails, and resized trip-cover images.")
                    Text("JSON backups include profile media and homes, Maplight history, trips, parks and heritage marks, and Photo Explorer organization.")
                }
            }

            if appState.movementEnabled {
                Section {
                    NavigationLink { MovementView() } label: { Label("Movement history", systemImage: "figure.walk") }
                } footer: {
                    Text("Movement history uses its own full ZIP backup. JSON, HTML, CSV, Excel, and PDF place exports omit routes and private stop names.")
                }
            }
            Section {
                exportRow("JSON", "Lossless backup, the one to keep", "doc.text") { requestExport(.json) }
                exportRow("CSV", "A row per place, for spreadsheets", "tablecells") { requestExport(.csv) }
                #if canImport(ZIPFoundation)
                exportRow("Excel", "An .xlsx workbook", "tablecells.fill") { requestExport(.excel) }
                #endif
                exportRow("HTML", "A web page you can open and read", "globe") { requestExport(.html) }
                exportRow("PDF", "A polished travel story to share", "doc.richtext.fill") {
                    showPDFOptions = true
                }
                exportRow("Raw ZIP", "Mapsake-created files for ownership or debugging", "archivebox.fill") {
                    requestExport(.rawZip)
                }
            } header: {
                Text("Export")
            } footer: {
                Text("JSON and HTML include your places, notes, profile media and homes, Maplight history, trips, app settings, photo favorites, and organization. Raw ZIP contains only Mapsake-created files from its data folders and may include private records or diagnostics. The app binary, Apple Photos, Keychain items, uncached iCloud records, system logs, and Apple-owned container metadata are not copied.")
            }

            Section {
                NavigationLink {
                    StorageConsumptionView()
                } label: {
                    Label("Storage Consumption", systemImage: "internaldrive.fill")
                }
                .accessibilityIdentifier("manageData.storage")
            } header: {
                Text("Storage")
            } footer: {
                Text("See the app, travel database, profile media, passport data, indexes, caches, and temporary exports separately. Only explicitly regenerable files can be cleaned here.")
            }

            Section {
                NavigationLink {
                    BatchFileImportView()
                } label: {
                    Label("JSON, CSV, Excel, HTML, GPX", systemImage: "square.and.arrow.down")
                        .accessibilityIdentifier("manageData.import")
                }
            } header: {
                Text("Import")
            } footer: {
                Text("Adds places that aren't already on your map. A JSON or HTML backup also restores Maplight, trips, home, and settings.")
            }

            Section {
                NavigationLink {
                    DuplicatePlaceRepairView()
                } label: {
                    Label("Review duplicate places", systemImage: "square.on.square")
                }
                NavigationLink {
                    ProvenanceReviewView()
                } label: {
                    Label("Review sources and provenance", systemImage: "list.bullet.clipboard")
                }
                NavigationLink {
                    BulkPlaceEditView()
                } label: {
                    Label("Bulk edit places", systemImage: "checklist.checked")
                }
                NavigationLink {
                    ChangeHistoryView()
                } label: {
                    Label("Change History", systemImage: "clock.arrow.circlepath")
                }
            } header: {
                Text("Data safety")
            } footer: {
                Text("Reviews only compatible duplicates. Different dates or notes are never combined, and a verified JSON backup is required before applying changes.")
            }

            Section {
                NavigationLink {
                    HiddenPhotosView()
                } label: {
                    Label("Manage hidden photos", systemImage: "photo.badge.eye.slash")
                }
                NavigationLink {
                    HiddenTripsView()
                } label: {
                    Label("Manage hidden trips", systemImage: "eye.slash")
                }
            } header: {
                Text("Hidden items")
            } footer: {
                Text("Remove inaccessible photo records from Mapsake, or restore trips hidden from Travel History. Mapsake never deletes photos from Apple Photos.")
            }

            Section {
                Button(role: .destructive) { showDeleteConfirm = true } label: {
                    Label("Delete all data", systemImage: "trash")
                }
            } footer: {
                Text("Deletes your place records, Maplight and Movement history, and private passport-chip keepsakes. Export backups first if you might want them back.")
            }
        }
        .navigationTitle("Manage data")
        .disabled(deleting)
        .overlay { if deleting { ProgressView() } }
        .navigationBarTitleDisplayMode(.inline)
        .task { await syncStatus.refresh() }
        #if targetEnvironment(macCatalyst)
        .fileExporter(isPresented: $showMacExport, item: macExport,
                      defaultFilename: macExport?.fileName,
                      onCompletion: finishMacExport,
                      onCancellation: cancelMacExport)
        #else
        .sheet(item: $shareItem, onDismiss: {
            TemporaryFileStore.remove(rawArchiveToClean)
            rawArchiveToClean = nil
        }) { ActivityView(items: [$0.url]) }
        #endif
        .sheet(isPresented: $showPDFOptions) {
            PDFExportOptionsView(options: $pdfOptions) {
                showPDFOptions = false
                requestExport(.pdf)
            }
            .environment(appState)
        }
        .sheet(item: $pendingExport, onDismiss: finishAuthorizedExport) { format in
            ExportPINAuthorizationView(
                format: format.rawValue,
                appLock: AppLockController.shared,
                onAuthorized: {
                    authorizedExport = format
                    pendingExport = nil
                })
        }
        .alert("Delete all data?", isPresented: $showDeleteConfirm) {
            Button("Delete", role: .destructive) {
                guard !deleting else { return }
                deleting = true
                Task {
                    defer { deleting = false }
                    do {
                        try await MovementCoordinator.shared.deleteHistory()
                        try ImportedRouteStore.deleteAll(context: context)
                        marks.deleteAll()
                        SavedTripStore.shared.reset()
                        for chunk in maplightChunks { context.delete(chunk) }
                        context.saveLogging()
                        MaplightSnapshotStore.reset()
                        AchievementUnlocks.clearMaplight()
                        PassportChipVaultStore.reset()
                        appState.maplightGenerationID = UUID()
                    } catch { deleteFailed = true; Log.data.error("Full data deletion deferred after Movement cleanup failed") }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes every place you've marked, your Maplight and Movement history, and private passport-chip keepsakes. Movement recording pauses on this device. This can't be undone.")
        }
        .alert("Movement needs attention", isPresented: $deleteFailed) {
            Button("OK") {}
        } message: { Text("Try again after closing other storage-heavy apps.") }
        .alert("Export could not be created", isPresented: Binding(
            get: { exportError != nil }, set: { if !$0 { exportError = nil } }
        )) {
            Button("OK", role: .cancel) { exportError = nil }
        } message: {
            Text(exportError ?? String(localized: "Try again after closing other storage-heavy apps."))
        }
        .overlay {
            if rawExportInProgress || pdfExportInProgress {
                VStack(spacing: 10) {
                    ProgressView()
                    if pdfExportInProgress {
                        Text("Creating your travel story")
                            .font(.subheadline.weight(.semibold))
                        Text("Your saved travel data remains unchanged.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Packaging raw app data")
                            .font(.subheadline.weight(.semibold))
                        Text("No records are decoded, changed, or rewritten.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(22)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            }
        }
    }

    private func exportRow(
        _ title: String, _ subtitle: LocalizedStringKey, _ icon: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title3).frame(width: 30).foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "square.and.arrow.up").font(.subheadline).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("manageData.export.\(title.lowercased())")
    }

    // MARK: Export payloads

    private var profileDTO: BackupService.ProfileDTO? {
        guard let p = marks.profile else { return nil }
        return BackupService.ProfileDTO(
            displayName: p.displayName, homeName: p.homeName, homeSubtitle: p.homeSubtitle,
            homeCountryISO2: p.homeCountryISO2, homeRegionCode: p.homeRegionCode,
            homeLatitude: p.homeLatitude, homeLongitude: p.homeLongitude,
            shareHomeWithFriends: p.shareHomeWithFriends,
            avatarData: p.avatarData, bannerData: p.bannerData,
            additionalHomes: try? p.decodedAdditionalHomes(),
            additionalHomesData: p.additionalHomesData)
    }

    private var settingsDTO: BackupService.SettingsDTO {
        BackupService.SettingsDTO(
            visitedColor: appState.visitedColor.hexRGBA, livedColor: appState.livedColor.hexRGBA,
            nextColor: appState.nextColor.hexRGBA, countMode: appState.countMode.rawValue,
            countryCountOverrides: appState.countryCountOverrides,
            themeMode: appState.themeMode.rawValue, mapLabelMode: appState.mapLabelMode.rawValue,
            mapFlagPresentation: appState.mapFlagPresentation.rawValue,
            hideUnmarkedFlags: appState.hideUnmarkedFlags,
            hideStatusOnBoundaryFlags: appState.hideStatusOnBoundaryFlags,
            timeZoneStandardColors: appState.timeZoneStandardColors,
            atlasGranularity: appState.atlasGranularity.rawValue,
            language: appState.language.rawValue, globeAutoRotate: false,
            showAtlasLensSelector: appState.showAtlasLensSelector,
            countryFlagMaximumDistance: appState.countryFlagMaximumDistance,
            regionFlagMaximumDistance: appState.regionFlagMaximumDistance,
            statesWorldwide: appState.statesWorldwide, statesContinents: Array(appState.statesContinents),
            statesCountries: Array(appState.statesCountries),
            transcontinentalChoices: appState.transcontinentalChoices,
            shareMaplightTotalsWithFriends: appState.shareMaplightTotalsWithFriends)
    }

    private var maplightBackup: MaplightPortableSnapshot? {
        guard let profileID = marks.profile?.id else { return nil }
        return MaplightPortableSnapshot(
            generationID: appState.maplightGenerationID, radius: appState.maplightRadius,
            origins: MaplightRepository.origins(
                chunks: maplightChunks, profileID: profileID,
                generationID: appState.maplightGenerationID))
    }

    private func jsonData() -> Data {
        BackupService.exportJSON(marks: marks.marks, profileName: marks.profile?.displayName ?? String(localized: "Me"),
                                 profile: profileDTO, settings: settingsDTO,
                                 photoLibrary: PhotoLibraryUserStore.shared.backupSnapshot,
                                 trips: SavedTripStore.shared.trips,
                                 maplight: maplightBackup,
                                 personalRecords: TravelPersonalization.winners(configurationRecords).values.map(BackupService.PersonalRecordDTO.init))
    }
    private func htmlData() -> Data {
        BackupService.exportHTML(marks: marks.marks, profileName: marks.profile?.displayName ?? String(localized: "Me"),
                                 profile: profileDTO, settings: settingsDTO,
                                 photoLibrary: PhotoLibraryUserStore.shared.backupSnapshot,
                                 trips: SavedTripStore.shared.trips,
                                 maplight: maplightBackup,
                                 personalRecords: TravelPersonalization.winners(configurationRecords).values.map(BackupService.PersonalRecordDTO.init))
    }

    private func share(_ data: Data, _ fileName: String) {
        // Set ONCE to a stable-id item (the old code minted a new id every render, re-presenting forever).
        presentExport(BackupService.writeTemp(data, fileName: fileName), fileName: fileName)
        Log.app.info("Manage data: exported \(fileName, privacy: .public) (\(data.count) bytes)")
    }

    private func presentExport(_ url: URL, fileName: String) {
        #if targetEnvironment(macCatalyst)
        do {
            macExport = try MacDataExport(url: url, fileName: fileName)
            showMacExport = true
        } catch {
            TemporaryFileStore.remove(url)
            rawArchiveToClean = nil
            exportError = error.localizedDescription
            Log.app.error("Manage data: preparing native Mac export failed: \(error.localizedDescription, privacy: .public)")
        }
        #else
        shareItem = ShareableFile(url: url)
        #endif
    }

    #if targetEnvironment(macCatalyst)
    private func finishMacExport(_ result: Result<URL, Error>) {
        switch result {
        case .success:
            if macExport?.fileName == "mapsake-backup.json" {
                UserDefaults.standard.set(Date.now, forKey: "dataHealth.lastBackupAt")
            }
            Log.app.info("Manage data: native Mac export saved")
        case .failure(let error):
            exportError = error.localizedDescription
            Log.app.error("Manage data: native Mac export failed: \(error.localizedDescription, privacy: .public)")
        }
        cleanMacExport()
    }

    private func cancelMacExport() {
        Log.app.info("Manage data: native Mac export cancelled")
        cleanMacExport()
    }

    private func cleanMacExport() {
        TemporaryFileStore.remove(macExport?.directory)
        macExport = nil
        rawArchiveToClean = nil
    }
    #endif

    private func requestExport(_ format: DataExportFormat) {
        if AppLockController.shared.shouldProtectExports {
            pendingExport = format
            Log.app.info("Manage data: waiting for PIN before \(format.rawValue, privacy: .public) export")
        } else {
            performExport(format)
        }
    }

    private func finishAuthorizedExport() {
        guard let format = authorizedExport else { return }
        authorizedExport = nil
        performExport(format)
    }

    private func performExport(_ format: DataExportFormat) {
        switch format {
        case .json:
            share(jsonData(), "mapsake-backup.json")
            #if !targetEnvironment(macCatalyst)
            UserDefaults.standard.set(Date.now, forKey: "dataHealth.lastBackupAt")
            #endif
        case .csv: share(BackupService.exportCSV(marks: marks.marks), "mapsake.csv")
        #if canImport(ZIPFoundation)
        case .excel: share(BackupService.exportXLSX(marks: marks.marks), "mapsake.xlsx")
        #else
        case .excel: break
        #endif
        case .html: share(htmlData(), "mapsake.html")
        case .pdf:
            pdfExportInProgress = true
            Log.app.info("Manage data: PDF travel story rendering started")
            let countedCountryCodes = ProfileCountryListProjection.countryCodes(
                selected: marks.countryCodes(status: appState.currentStatus),
                mode: appState.countMode, overrides: appState.countryCountOverrides)
            let snapshot = PDFTravelReportSnapshot(
                profileName: marks.profile?.displayName ?? String(localized: "Me"),
                generatedAt: .now,
                marks: marks.marks.map(PDFTravelReportMark.init),
                indexedPhotoCount: PhotoMetadataStore.sharedViewableSpots().count,
                countedCountryCodes: countedCountryCodes)
            let colors = PDFTravelReportColors(
                visitedHex: appState.visitedColor.hexRGBA,
                livedHex: appState.livedColor.hexRGBA,
                nextHex: appState.nextColor.hexRGBA)
            let options = pdfOptions
            Task {
                let data = await Task.detached(priority: .userInitiated) {
                    PDFTravelReportRenderer.render(
                        snapshot: snapshot, options: options, colors: colors)
                }.value
                guard !data.isEmpty else {
                    pdfExportInProgress = false
                    exportError = String(localized: "The PDF travel story could not be rendered.")
                    Log.app.error("Manage data: PDF travel story renderer returned no data")
                    return
                }
                share(data, "mapsake-travel-story.pdf")
                pdfExportInProgress = false
                Log.app.info("Manage data: PDF travel story ready")
            }
        case .rawZip:
            createRawArchive()
        }
    }

    private func createRawArchive() {
        rawExportInProgress = true
        Task {
            // An export must not sweep unrelated pending import copies while taking a snapshot.
            let output = TemporaryFileStore.makeURL(prefix: "mapsake-raw-data", pathExtension: "zip",
                                                    cleanupExpiredFiles: false)
            do {
                let root = try FileManager.default.url(
                    for: .documentDirectory, in: .userDomainMask,
                    appropriateFor: nil, create: true).deletingLastPathComponent()
                let shared = FileManager.default.containerURL(
                    forSecurityApplicationGroupIdentifier: "group.org.example.Mapsake")
                let roots = RawDataArchiveService.ownedDataRoots(
                    appContainer: root, sharedContainer: shared)
                try await Task.detached(priority: .utility) {
                    try RawDataArchiveService.createArchive(roots: roots, output: output)
                }.value
                rawArchiveToClean = output
                presentExport(output, fileName: "mapsake-raw-data.zip")
                Log.app.info("Manage data: raw byte-preserving archive ready")
            } catch {
                TemporaryFileStore.remove(output)
                exportError = error.localizedDescription
            }
            rawExportInProgress = false
        }
    }

}

private enum DataExportFormat: String, Identifiable {
    case json = "JSON", csv = "CSV", excel = "Excel", html = "HTML", pdf = "PDF", rawZip = "Raw ZIP"
    var id: String { rawValue }
}

private struct PDFExportOptionsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Binding var options: PDFTravelReportOptions
    let onExport: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Mapsake Travel Story").font(.headline)
                            Text("A one-page travel story made for sharing")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "doc.richtext.fill")
                            .font(.title2).foregroundStyle(appState.accent)
                    }
                }
                Section("Include") {
                    Toggle("At-a-glance summary", isOn: $options.summary)
                    Toggle("Country visits", isOn: $options.countryVisits)
                    Toggle("Regions, cities, and airports", isOn: $options.regionsCitiesAirports)
                    Toggle("Travel timeline", isOn: $options.travelTimeline)
                    Toggle("Parks & Heritage", isOn: $options.parksHeritage)
                    Toggle("Photo statistics", isOn: $options.photoStatistics)
                }
                Section {
                    Toggle("Notes", isOn: $options.notes)
                    Toggle("GPS coordinates", isOn: $options.coordinates)
                    Toggle("Data sources", isOn: $options.dataSources)
                } header: {
                    Text("Private details")
                } footer: {
                    Text("Private details are off by default. Your selections are summarized on one shareable page; Mapsake never expands the PDF into a full data dump.")
                }
            }
            .navigationTitle("PDF travel story")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create PDF", action: onExport).fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.large])
    }
}

struct ExportPINAuthorizationView: View {
    let format: String
    let appLock: AppLockController
    let onAuthorized: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""

    var body: some View {
        NavigationStack {
            AppLockPINPad(
                pin: $pin,
                title: Text("Authorize export"),
                detail: Text("Enter your Mapsake PIN before creating the \(format) export."),
                actionTitle: "Export",
                action: verify)
                .overlay(alignment: .bottom) {
                    if let errorMessage = appLock.errorMessage {
                        Text(verbatim: errorMessage)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.red)
                            .padding(.bottom, 18)
                            .accessibilityLabel(Text(verbatim: errorMessage))
                    }
                }
                .navigationTitle("Protected export")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(appLock.isAuthenticating)
        .onAppear { appLock.errorMessage = nil }
        .onDisappear { appLock.errorMessage = nil }
    }

    private func verify() {
        if appLock.verifyPINForExport(pin) {
            pin = ""
            onAuthorized()
        } else {
            pin = ""
        }
    }
}

struct DuplicatePlaceRepairView: View {
    @Environment(MarkController.self) private var marks
    @Environment(\.modelContext) private var context
    @State private var preview: DuplicatePlaceRepair.Preview?
    @State private var backupFile: ShareableFile?
    @State private var authorizeBackupExport = false
    @State private var backupExportAuthorized = false
    @State private var backupReady = false
    @State private var confirmApply = false
    @State private var result: String?
    @State private var errorText: String?

    var body: some View {
        List {
            if let preview {
                if preview.protectedCrossSourceGroups > 0 {
                    Section {
                        Label(
                            "\(preview.protectedCrossSourceGroups) matching place groups come from different sources and will not be combined.",
                            systemImage: "lock.shield.fill")
                    } header: {
                        Text("Protected source matches")
                    } footer: {
                        Text("A photo, file import, and manual entry are independent evidence. Mapsake can present matching places together, but keeps every stored row so its source, dates, notes, and trip references remain recoverable.")
                    }
                }
                if preview.groups.isEmpty {
                    ContentUnavailableView("No compatible duplicates", systemImage: "checkmark.seal",
                                           description: Text("Mapsake did not find same-source duplicate rows it could safely combine."))
                } else {
                    Section("Review") {
                        ForEach(preview.groups) { group in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(group.name).font(.headline)
                                    Text(group.status.title).font(.caption).foregroundStyle(.secondary)
                                    Text(group.sources.sorted { $0.rawValue < $1.rawValue }
                                        .map(\.provenanceTitle).joined(separator: " + "))
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(group.rowCount) copies").foregroundStyle(.secondary)
                            }
                        }
                    }
                    if preview.skippedConflicts > 0 {
                        Section("Protected") {
                            Label("\(preview.skippedConflicts) groups have conflicting details or separate saved-trip references and will not be changed.",
                                  systemImage: "lock.shield")
                        }
                    }
                    Section {
                        Button { requestSafetyBackupExport() } label: {
                            Label(backupReady ? "JSON backup ready" : "Export JSON backup first",
                                  systemImage: backupReady ? "checkmark.circle.fill" : "square.and.arrow.up")
                        }
                        Button(role: .destructive) { confirmApply = true } label: {
                            Label("Combine \(preview.rowsRemoved) duplicate rows", systemImage: "square.stack.3d.down.right")
                        }
                        .disabled(!backupReady)
                    } footer: {
                        Text("The backup contains every place before repair. Only exact duplicates from the same source can be combined. Cross-source and conflicting records stay protected.")
                    }
                }
            } else {
                ProgressView("Reviewing without changing data")
            }
            if let result { Section { Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(.green) } }
        }
        .navigationTitle("Duplicate places")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            preview = DuplicatePlaceRepair.preview(
                marks.marks, savedTrips: SavedTripStore.shared.trips
            )
        }
        .sheet(item: $backupFile) { ActivityView(items: [$0.url]) }
        .sheet(isPresented: $authorizeBackupExport, onDismiss: finishAuthorizedBackupExport) {
            ExportPINAuthorizationView(
                format: DataExportFormat.json.rawValue,
                appLock: AppLockController.shared,
                onAuthorized: {
                    backupExportAuthorized = true
                    authorizeBackupExport = false
                })
        }
        .alert("Combine reviewed duplicates?", isPresented: $confirmApply) {
            Button("Combine", role: .destructive) { applyRepair() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only the reviewed compatible rows will be combined. Your JSON backup is ready if you need to restore them.")
        }
        .alert("Couldn't repair duplicates", isPresented: Binding(
            get: { errorText != nil }, set: { if !$0 { errorText = nil } }
        )) { Button("OK", role: .cancel) {} } message: { Text(errorText ?? "") }
    }

    private func requestSafetyBackupExport() {
        guard AppLockController.shared.shouldProtectExports else {
            exportSafetyBackup()
            return
        }
        authorizeBackupExport = true
        Log.app.info("Duplicate repair: waiting for PIN before safety-backup export")
    }

    private func finishAuthorizedBackupExport() {
        guard backupExportAuthorized else { return }
        backupExportAuthorized = false
        exportSafetyBackup()
    }

    private func exportSafetyBackup() {
        let data = BackupService.exportJSON(
            marks: marks.marks, profileName: marks.profile?.displayName ?? String(localized: "Me"),
            profile: nil, settings: nil, photoLibrary: PhotoLibraryUserStore.shared.backupSnapshot,
            trips: SavedTripStore.shared.trips
        )
        guard BackupService.verifiesJSONBackup(data, marks: marks.marks) else {
            errorText = String(localized: "Mapsake could not verify the safety backup. Nothing was changed.")
            return
        }
        backupFile = ShareableFile(url: BackupService.writeTemp(data, fileName: "mapsake-before-duplicate-repair.json"))
        backupReady = true
        UserDefaults.standard.set(Date.now, forKey: "dataHealth.lastBackupAt")
    }

    private func applyRepair() {
        guard backupReady, let preview else { return }
        do {
            let removed = try DuplicatePlaceRepair.apply(preview, context: context)
            marks.reload()
            self.preview = DuplicatePlaceRepair.preview(
                marks.marks, savedTrips: SavedTripStore.shared.trips
            )
            result = String(localized: "Combined \(removed) duplicate rows. Your backup remains available from the share sheet.")
        } catch {
            errorText = error.localizedDescription
        }
    }
}

private struct HiddenPhotosView: View {
    @AppStorage(PhotoAccessSnapshotStore.revisionKey) private var photoAccessRevision = 0
    @State private var records: [HiddenPhotoRecord] = []
    @State private var pendingRemoval: HiddenPhotoRecord?

    var body: some View {
        Group {
            if records.isEmpty {
                ContentUnavailableView(
                    "No hidden photos",
                    systemImage: "photo.badge.checkmark",
                    description: Text("Photos that Mapsake indexed but can no longer access will appear here.")
                )
            } else {
                List(records) { record in
                    HStack(spacing: 12) {
                        Image(systemName: "photo.badge.eye.slash")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(record.meta.date?.formatted(.dateTime.year().month().day().hour().minute())
                                 ?? String(localized: "Unknown date"))
                                .font(.headline)
                            Text(record.meta.device ?? String(localized: "Unknown device"))
                                .font(.caption).foregroundStyle(.secondary)
                            Text(verbatim: String(format: "%.4f, %.4f", record.meta.lat, record.meta.lon))
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Button(role: .destructive) { pendingRemoval = record } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove hidden photo record")
                    }
                }
            }
        }
        .navigationTitle("Hidden photos")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: photoAccessRevision) {
            let loaded = await Task.detached(priority: .utility) {
                HiddenPhotoManager.records()
            }.value
            guard !Task.isCancelled else { return }
            records = loaded
        }
        .alert("Remove this photo record?", isPresented: Binding(
            get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }
        ), presenting: pendingRemoval) { record in
            Button("Remove from Mapsake", role: .destructive) { remove(record) }
            Button("Cancel", role: .cancel) { pendingRemoval = nil }
        } message: { _ in
            Text("This permanently removes the cached location and metadata from Mapsake and excludes the photo from future imports. The photo in Apple Photos is not changed.")
        }
    }

    private func remove(_ record: HiddenPhotoRecord) {
        pendingRemoval = nil
        Task {
            await Task.detached(priority: .userInitiated) {
                PhotoIndexCoordinator.remove([record.id], permanentlyExclude: true,
                                             reason: "hidden photos manager")
            }.value
            records.removeAll { $0.id == record.id }
        }
    }
}

private struct HiddenTripsView: View {
    @Environment(MarkController.self) private var marks
    @State private var store = SavedTripStore.shared

    private var trips: [Trip] {
        let byID = Dictionary(marks.marks.map { ($0.id, $0) }, uniquingKeysWith: { current, candidate in
            candidate.updatedAt > current.updatedAt ? candidate : current
        })
        return store.trips.filter(\.isHiddenFromHistory).compactMap { saved in
            let stops = saved.stopIDs.compactMap { byID[$0] }
            return stops.isEmpty ? nil : Trip(stops: stops, saved: saved)
        }
        .sorted { $0.start > $1.start }
    }

    var body: some View {
        Group {
            if trips.isEmpty {
                ContentUnavailableView(
                    "No hidden trips",
                    systemImage: "calendar.badge.checkmark",
                    description: Text("Trips hidden from Travel History will appear here.")
                )
            } else {
                List(trips) { trip in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(trip.title).font(.headline)
                            Text(trip.dateRangeText).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Restore") {
                            guard let id = trip.saved?.id else { return }
                            store.setHiddenFromHistory(false, tripID: id)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
        .navigationTitle("Hidden trips")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#if targetEnvironment(macCatalyst)
/// Transfer the existing export file without loading another in-memory copy.
private struct MacDataExport: Transferable {
    let url: URL
    let fileName: String
    let directory: URL

    init(url source: URL, fileName: String) throws {
        // Catalyst's save panel takes the transferred file's actual basename.
        // Keep uniqueness in a managed parent directory, outside the saved name.
        let directory = TemporaryFileStore.makeURL(prefix: "mac-export", pathExtension: "")
        let destination = directory.appendingPathComponent(fileName)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: source, to: destination)
        } catch {
            TemporaryFileStore.remove(directory)
            throw error
        }
        self.url = destination
        self.fileName = fileName
        self.directory = directory
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .data) { export in
            SentTransferredFile(export.url)
        }
        .suggestedFileName { $0.fileName }
    }
}
#endif
